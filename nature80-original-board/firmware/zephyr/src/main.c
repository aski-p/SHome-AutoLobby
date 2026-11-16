/* EXPERIMENTAL / UNBUILT. Independent nRF52840 DK only. No Nature80 support.
 * Engine state belongs ONLY to main/worker. BLE/GPIO/USB callbacks copy bounded
 * messages or set atomic cancellation flags; they never call nk_*.
 * Pin: Zephyr v3.7.0, legacy USB API (int_in_ready completion callback).
 */
#include "nk_engine.h"
#include <errno.h>
#include <string.h>
#include <zephyr/kernel.h>
#include <zephyr/device.h>
#include <zephyr/drivers/gpio.h>
#include <zephyr/bluetooth/bluetooth.h>
#include <zephyr/bluetooth/conn.h>
#include <zephyr/bluetooth/gatt.h>
#include <zephyr/bluetooth/hci.h>
#include <zephyr/settings/settings.h>
#include <zephyr/sys/atomic.h>
#include <zephyr/usb/usb_device.h>
#include <zephyr/usb/class/usb_hid.h>

#if defined(CONFIG_NK_ENABLE_USB_TYPING)
BUILD_ASSERT(IS_ENABLED(CONFIG_NK_USB_IDENTITY_ASSIGNED), "Set an independently authorized USB identity first");
BUILD_ASSERT(CONFIG_NK_USB_ASSIGNED_VID != 0 && CONFIG_NK_USB_ASSIGNED_PID != 0, "Zero IDs disable USB");
BUILD_ASSERT(CONFIG_USB_DEVICE_VID == CONFIG_NK_USB_ASSIGNED_VID, "VID mismatch");
BUILD_ASSERT(CONFIG_USB_DEVICE_PID == CONFIG_NK_USB_ASSIGNED_PID, "PID mismatch");
/* Deliberately block the existing keyboard vendor identity. */
BUILD_ASSERT(CONFIG_USB_DEVICE_VID != 0xc815, "Never use the Nature80 identity");
#endif

#define EV_RX 1
#define EV_CONFIRM 2
#define EV_ENROLL 3
#define EV_BONDED 4
#define STOP_EMERGENCY 0
#define STOP_HUMAN 1
#define STOP_LINK 2
#define STOP_USB 3
#define STOP_OVERFLOW 4
struct event { uint8_t kind; uint16_t len; uint32_t generation, at; uint8_t data[NK_FRAME_MAX]; };
K_MSGQ_DEFINE(events,sizeof(struct event),16,4);
K_SEM_DEFINE(usb_complete,0,1);
static nk_engine engine;
static struct k_spinlock link_lock;
static struct bt_conn *link;
static uint32_t generation;
static atomic_t urgent, inflight, usb_configured, usb_seen, usb_fault, enroll_deadline;
static atomic_t bonded_during_window;
static const struct device *hid_dev;
/* Only worker accesses allowlist after settings_load(), before radio starts. */
static bt_addr_le_t enrolled;
static bool enrolled_valid;
static struct gpio_callback buttons_cb[4];
static const struct gpio_dt_spec buttons[]={
    GPIO_DT_SPEC_GET(DT_ALIAS(sw0),gpios), GPIO_DT_SPEC_GET(DT_ALIAS(sw1),gpios),
    GPIO_DT_SPEC_GET(DT_ALIAS(sw2),gpios), GPIO_DT_SPEC_GET(DT_ALIAS(sw3),gpios)};

static struct bt_conn *get_link(uint32_t *gen) {
    k_spinlock_key_t key=k_spin_lock(&link_lock);
    struct bt_conn *c=link?bt_conn_ref(link):NULL; if(gen)*gen=generation;
    k_spin_unlock(&link_lock,key);return c;
}
static uint32_t current_generation(void) {
    k_spinlock_key_t key=k_spin_lock(&link_lock);uint32_t g=generation;k_spin_unlock(&link_lock,key);return g;
}
static bool enrollment_open(void) {
    uint32_t deadline=(uint32_t)atomic_get(&enroll_deadline);
    return deadline && (int32_t)(deadline-k_uptime_get_32())>0;
}
static bool enqueue(struct event *ev) {
    if(k_msgq_put(&events,ev,K_NO_WAIT)==0)return true;
    atomic_set_bit(&urgent,STOP_OVERFLOW);return false;
}
static int load_peer(const char *name,size_t len,settings_read_cb read_cb,void *arg) {
    if(strcmp(name,"peer")!=0)return -ENOENT;
    if(len!=sizeof(enrolled))return -EINVAL;
    ssize_t n=read_cb(arg,&enrolled,sizeof(enrolled));
    if(n!=(ssize_t)sizeof(enrolled))return -EIO;
    enrolled_valid=true;return 0;
}
SETTINGS_STATIC_HANDLER_DEFINE(nk,"nk",NULL,load_peer,NULL,NULL);
struct bond_query { const bt_addr_le_t *addr; bool found; };
static void find_bond(const struct bt_bond_info *info,void *arg) {
    struct bond_query *q=arg;if(bt_addr_le_eq(q->addr,&info->addr))q->found=true;
}
static bool is_bonded(const bt_addr_le_t *addr) {
    struct bond_query q={addr,false};bt_foreach_bond(BT_ID_DEFAULT,find_bond,&q);return q.found;
}
static bool authorized(void *unused) {
    ARG_UNUSED(unused);struct bt_conn *c=get_link(NULL);if(!c)return false;
    const bt_addr_le_t *addr=bt_conn_get_dst(c);
    bool okay=enrolled_valid && bt_conn_get_security(c)>=BT_SECURITY_L4 &&
        bt_addr_le_eq(addr,&enrolled) && is_bonded(addr);
    bt_conn_unref(c);return okay;
}
static uint64_t now_ms(void *unused){ARG_UNUSED(unused);return (uint64_t)k_uptime_get();}

static ssize_t receive(struct bt_conn *,const struct bt_gatt_attr *,const void *,uint16_t,uint16_t,uint8_t);
static void ccc_changed(const struct bt_gatt_attr *attr,uint16_t value){
    ARG_UNUSED(attr);if(value!=BT_GATT_CCC_NOTIFY)atomic_set_bit(&urgent,STOP_LINK);
}
#define UUID_S BT_UUID_128_ENCODE(0x9ee10001,0x7c90,0x4f43,0xb8f6,0x31ed8c6a0001)
#define UUID_RX BT_UUID_128_ENCODE(0x9ee10002,0x7c90,0x4f43,0xb8f6,0x31ed8c6a0001)
#define UUID_TX BT_UUID_128_ENCODE(0x9ee10003,0x7c90,0x4f43,0xb8f6,0x31ed8c6a0001)
static struct bt_uuid_128 service_uuid=BT_UUID_INIT_128(UUID_S);
static struct bt_uuid_128 rx_uuid=BT_UUID_INIT_128(UUID_RX);
static struct bt_uuid_128 tx_uuid=BT_UUID_INIT_128(UUID_TX);
BT_GATT_SERVICE_DEFINE(nk_service,
    BT_GATT_PRIMARY_SERVICE(&service_uuid),
    BT_GATT_CHARACTERISTIC(&rx_uuid.uuid,BT_GATT_CHRC_WRITE,BT_GATT_PERM_WRITE_AUTHEN,NULL,receive,NULL),
    BT_GATT_CHARACTERISTIC(&tx_uuid.uuid,BT_GATT_CHRC_NOTIFY,BT_GATT_PERM_NONE,NULL,NULL,NULL),
    BT_GATT_CCC(ccc_changed,BT_GATT_PERM_READ_AUTHEN|BT_GATT_PERM_WRITE_AUTHEN));
static bool notifications(void *unused) {
    ARG_UNUSED(unused);struct bt_conn *c=get_link(NULL);if(!c)return false;
    bool okay=bt_gatt_is_subscribed(c,&nk_service.attrs[4],BT_GATT_CCC_NOTIFY);bt_conn_unref(c);return okay;
}
static ssize_t receive(struct bt_conn *c,const struct bt_gatt_attr *attr,const void *data,
                       uint16_t len,uint16_t offset,uint8_t flags) {
    ARG_UNUSED(attr);
    if(offset||flags)return BT_GATT_ERR(BT_ATT_ERR_NOT_SUPPORTED);
    if(!len||len>NK_FRAME_MAX)return BT_GATT_ERR(BT_ATT_ERR_INVALID_ATTRIBUTE_LEN);
    if(bt_conn_get_security(c)<BT_SECURITY_L4)return BT_GATT_ERR(BT_ATT_ERR_AUTHENTICATION);
    struct event ev={.kind=EV_RX,.len=len,.at=k_uptime_get_32()};
    k_spinlock_key_t key=k_spin_lock(&link_lock);bool same=(link==c);ev.generation=generation;k_spin_unlock(&link_lock,key);
    if(!same)return BT_GATT_ERR(BT_ATT_ERR_UNLIKELY);
    memcpy(ev.data,data,len);
    if(!enqueue(&ev))return BT_GATT_ERR(BT_ATT_ERR_INSUFFICIENT_RESOURCES);
    return len;
}
static bool send_notification(void *unused,const uint8_t *b,size_t n) {
    ARG_UNUSED(unused);struct bt_conn *c=get_link(NULL);if(!c)return false;
    bool okay=authorized(NULL)&&notifications(NULL);
    uint16_t mtu=bt_gatt_get_mtu(c);size_t cap=mtu>=23?(size_t)mtu-3:0;
    for(size_t at=0;okay && at<n;){size_t z=MIN(cap,n-at);if(!z){okay=false;break;}
        if(bt_gatt_notify(c,&nk_service.attrs[4],b+at,z)){okay=false;break;}at+=z;
    }
    bt_conn_unref(c);return okay;
}

/* Standard boot-shaped descriptor, one modifier byte and six key slots. */
static const uint8_t report_descriptor[]={
    0x05,0x01,0x09,0x06,0xa1,0x01,0x05,0x07,0x19,0xe0,0x29,0xe7,
    0x15,0x00,0x25,0x01,0x75,0x01,0x95,0x08,0x81,0x02,0x95,0x01,
    0x75,0x08,0x81,0x01,0x95,0x06,0x75,0x08,0x15,0x00,0x25,0x65,
    0x05,0x07,0x19,0x00,0x29,0x65,0x81,0x00,0xc0};
static uint8_t usb_report[8] __aligned(4);
static void usb_in_done(const struct device *dev) {
    ARG_UNUSED(dev);atomic_clear(&inflight);k_sem_give(&usb_complete);
}
static const struct hid_ops hid_ops={.int_in_ready=usb_in_done};
static void usb_status(enum usb_dc_status_code code,const uint8_t *param) {
    ARG_UNUSED(param);
    if(code==USB_DC_CONFIGURED){atomic_set(&usb_configured,1);atomic_set(&usb_seen,1);return;}
    if(code==USB_DC_DISCONNECTED||code==USB_DC_RESET||code==USB_DC_SUSPEND){
        atomic_clear(&usb_configured);
        if(atomic_get(&usb_seen)){atomic_set(&usb_fault,1);atomic_set_bit(&urgent,STOP_USB);}
    }
}
static bool send_hid(void *unused,const uint8_t r[8]) {
    ARG_UNUSED(unused);
    if(!IS_ENABLED(CONFIG_NK_ENABLE_USB_TYPING)||!hid_dev||!atomic_get(&usb_configured))return false;
    bool nonzero=false;for(unsigned i=0;i<8;i++)if(r[i])nonzero=true;
    if(nonzero && (atomic_get(&usb_fault)||atomic_get(&urgent)||!authorized(NULL)||!notifications(NULL)))return false;
    /* An ambiguous previous transfer may still complete. Never submit another
     * nonzero report; a zero release can follow only after endpoint is idle. */
    int64_t deadline=k_uptime_get()+100;
    while(atomic_get(&inflight)){
        if(nonzero||k_uptime_get()>=deadline)return false;
        (void)k_sem_take(&usb_complete,K_MSEC(5));
    }
    k_sem_reset(&usb_complete);memcpy(usb_report,r,8);atomic_set(&inflight,1);
    uint32_t written=0;
    if(hid_int_ep_write(hid_dev,usb_report,8,&written)||written!=8){
        /* Keep inflight latched: even an ambiguous short/error return must
         * not let a late callback acknowledge a later report by mistake. */
        atomic_set(&usb_fault,1);return false;
    }
    deadline=k_uptime_get()+100;
    while(k_uptime_get()<deadline){
        if(k_sem_take(&usb_complete,K_MSEC(5))==0){
            if(!atomic_get(&usb_configured)||(nonzero&&atomic_get(&urgent))){atomic_set(&usb_fault,1);return false;}
            return true;
        }
        if(nonzero && atomic_get(&urgent))break;
    }
    atomic_set(&usb_fault,1);return false;
}
static void connected_cb(struct bt_conn *c,uint8_t err) {
    if(err)return;
    k_spinlock_key_t key=k_spin_lock(&link_lock);
    if(link){k_spin_unlock(&link_lock,key);(void)bt_conn_disconnect(c,BT_HCI_ERR_REMOTE_USER_TERM_CONN);return;}
    link=bt_conn_ref(c);generation++;k_spin_unlock(&link_lock,key);
    atomic_set_bit(&urgent,STOP_LINK);
    if(bt_conn_set_security(c,BT_SECURITY_L4))(void)bt_conn_disconnect(c,BT_HCI_ERR_AUTH_FAIL);
}
static void disconnected_cb(struct bt_conn *c,uint8_t reason) {
    ARG_UNUSED(reason);atomic_set_bit(&urgent,STOP_LINK);
    k_spinlock_key_t key=k_spin_lock(&link_lock);struct bt_conn *old=NULL;
    if(link==c){old=link;link=NULL;generation++;}k_spin_unlock(&link_lock,key);if(old)bt_conn_unref(old);
}
static void security_cb(struct bt_conn *c,bt_security_t level,enum bt_security_err err) {
    if(err||level<BT_SECURITY_L4){atomic_set_bit(&urgent,STOP_LINK);(void)bt_conn_disconnect(c,BT_HCI_ERR_AUTH_FAIL);}
}
BT_CONN_CB_DEFINE(connection_callbacks)={.connected=connected_cb,.disconnected=disconnected_cb,.security_changed=security_cb};
static enum bt_security_err pairing_accept(struct bt_conn *c,const struct bt_conn_pairing_feat *const feat) {
    ARG_UNUSED(c);ARG_UNUSED(feat);
    return enrollment_open()?BT_SECURITY_ERR_SUCCESS:BT_SECURITY_ERR_PAIR_NOT_ALLOWED;
}
static void display_passkey(struct bt_conn *c,unsigned int key) {
    if(!enrollment_open()){(void)bt_conn_auth_cancel(c);return;}
    printk("Dev board pairing code (enter on your phone): %06u\n",key);
}
static void cancel_auth(struct bt_conn *c){ARG_UNUSED(c);printk("Pairing display cleared\n");}
static void reject_justworks(struct bt_conn *c){(void)bt_conn_auth_cancel(c);}
static const struct bt_conn_auth_cb auth_callbacks={.pairing_accept=pairing_accept,.passkey_display=display_passkey,.cancel=cancel_auth,.pairing_confirm=reject_justworks};
static void pairing_complete(struct bt_conn *c,bool bonded) {
    if(!bonded||!enrollment_open()||bt_conn_get_security(c)<BT_SECURITY_L4){
        atomic_set_bit(&urgent,STOP_LINK);(void)bt_conn_disconnect(c,BT_HCI_ERR_AUTH_FAIL);return;
    }
    struct event ev={.kind=EV_BONDED,.len=sizeof(bt_addr_le_t),.at=k_uptime_get_32(),.generation=current_generation()};
    memcpy(ev.data,bt_conn_get_dst(c),sizeof(bt_addr_le_t));
    atomic_set(&bonded_during_window,1);(void)enqueue(&ev);
}
static void bond_deleted(uint8_t id,const bt_addr_le_t *peer) {
    ARG_UNUSED(id);ARG_UNUSED(peer);atomic_set_bit(&urgent,STOP_LINK);
}
static struct bt_conn_auth_info_cb auth_info={.pairing_complete=pairing_complete,.bond_deleted=bond_deleted};
static void button_irq(const struct device *port,struct gpio_callback *cb,uint32_t pins) {
    ARG_UNUSED(port);ARG_UNUSED(pins);unsigned i=(unsigned)(cb-buttons_cb);
    if(i==2){atomic_set_bit(&urgent,STOP_EMERGENCY);return;}
    if(i==3){atomic_set_bit(&urgent,STOP_HUMAN);return;}
    struct event ev={.kind=i==0?EV_CONFIRM:EV_ENROLL,.at=k_uptime_get_32(),.generation=current_generation()};(void)enqueue(&ev);
}
/* Integrating a real key matrix MUST call this at physical key-down. The DK
 * sw3 button demonstrates that boundary; it cannot sense another USB keyboard. */
void nk_board_human_activity(void){atomic_set_bit(&urgent,STOP_HUMAN);}
static int setup_buttons(void) {
    for(unsigned i=0;i<ARRAY_SIZE(buttons);i++){
        if(!gpio_is_ready_dt(&buttons[i]))return -ENODEV;
        int rc=gpio_pin_configure_dt(&buttons[i],GPIO_INPUT);if(rc)return rc;
        gpio_init_callback(&buttons_cb[i],button_irq,BIT(buttons[i].pin));
        rc=gpio_add_callback(buttons[i].port,&buttons_cb[i]);if(rc)return rc;
        rc=gpio_pin_interrupt_configure_dt(&buttons[i],GPIO_INT_EDGE_TO_ACTIVE);if(rc)return rc;
    }return 0;
}
static const struct bt_data advertising[]={BT_DATA_BYTES(BT_DATA_FLAGS,BT_LE_AD_GENERAL|BT_LE_AD_NO_BREDR),BT_DATA_BYTES(BT_DATA_UUID128_ALL,UUID_S)};
static const struct bt_data scan_response[]={BT_DATA(BT_DATA_NAME_COMPLETE,CONFIG_BT_DEVICE_NAME,sizeof(CONFIG_BT_DEVICE_NAME)-1)};
int main(void) {
    if(!IS_ENABLED(CONFIG_NK_ENABLE_DEV_HARDWARE)){
        printk("Experimental adapter disabled by default; no application radio/USB/storage startup\n");return 0;
    }
    nk_platform io={NULL,now_ms,authorized,notifications,send_hid,send_notification};nk_init(&engine,&io);
    if(setup_buttons())return -EIO;
    if(bt_conn_auth_cb_register(&auth_callbacks)||bt_conn_auth_info_cb_register(&auth_info))return -EIO;
    if(bt_enable(NULL))return -EIO;
    if(settings_load())return -EIO;
    bt_set_bondable(false);
    if(IS_ENABLED(CONFIG_NK_ENABLE_USB_TYPING)){
        hid_dev=device_get_binding("HID_0");if(!hid_dev||!device_is_ready(hid_dev))return -ENODEV;
        usb_hid_register_device(hid_dev,report_descriptor,sizeof(report_descriptor),&hid_ops);
        if(usb_hid_set_proto_code(hid_dev,1)||usb_hid_init(hid_dev)||usb_enable(usb_status))return -EIO;
    }
    uint32_t seen_generation=UINT32_MAX,phase_entered=0,last_confirm=0,last_enroll=0;
    bool advertising_active=false;
    while(true){
        uint32_t gen;struct bt_conn *c=get_link(&gen);
        if(gen!=seen_generation){
            if(engine.connected)nk_disconnected(&engine);
            seen_generation=gen;/* Any old RX messages are rejected by generation. */
            atomic_clear_bit(&urgent,STOP_LINK);advertising_active=false;
        }
        if(!c&&!advertising_active){
            int rc=bt_le_adv_start(BT_LE_ADV_CONN,advertising,ARRAY_SIZE(advertising),scan_response,ARRAY_SIZE(scan_response));
            advertising_active=(rc==0||rc==-EALREADY);
        }
        if(!enrollment_open())bt_set_bondable(false);
        if(c&&!engine.connected&&authorized(NULL)&&notifications(NULL))nk_connected(&engine);
        if(atomic_test_and_clear_bit(&urgent,STOP_EMERGENCY)||atomic_test_and_clear_bit(&urgent,STOP_OVERFLOW)){
            nk_emergency_stop(&engine);if(c)(void)bt_conn_disconnect(c,BT_HCI_ERR_REMOTE_USER_TERM_CONN);
        }
        if(atomic_test_and_clear_bit(&urgent,STOP_HUMAN)){nk_human_key(&engine);phase_entered=k_uptime_get_32();}
        if(atomic_test_and_clear_bit(&urgent,STOP_USB)||atomic_test_and_clear_bit(&urgent,STOP_LINK)){
            nk_emergency_stop(&engine);if(c)(void)bt_conn_disconnect(c,BT_HCI_ERR_REMOTE_USER_TERM_CONN);
        }
        struct event ev;
        for(unsigned count=0;count<16&&k_msgq_get(&events,&ev,K_NO_WAIT)==0;count++){
            if(ev.generation!=seen_generation)continue;
            uint32_t now=k_uptime_get_32();enum nk_state previous=engine.state;
            if(ev.kind==EV_RX&&engine.connected)nk_feed(&engine,ev.data,ev.len);
            if(ev.kind==EV_CONFIRM&&(uint32_t)(now-ev.at)<=NK_CONFIRM_MS&&
               (int32_t)(ev.at-phase_entered)>0&&(uint32_t)(ev.at-last_confirm)>150){
                nk_physical_confirm(&engine);last_confirm=ev.at;
            }
            if(ev.kind==EV_ENROLL&&(uint32_t)(now-ev.at)<1000&&(uint32_t)(ev.at-last_enroll)>300){
                nk_emergency_stop(&engine);last_enroll=ev.at;
                /* Existing enrolled identity is never silently replaced. A separate
                 * physical factory-reset procedure is intentionally unimplemented. */
                if(!enrolled_valid){atomic_set(&enroll_deadline,(atomic_val_t)(now+30000));bt_set_bondable(true);printk("Enrollment open for 30 seconds\n");}
            }
            if(ev.kind==EV_BONDED&&atomic_cas(&bonded_during_window,1,0)&&enrollment_open()&&!enrolled_valid){
                bt_addr_le_t candidate;memcpy(&candidate,ev.data,sizeof(candidate));
                if(is_bonded(&candidate)&&settings_save_one("nk/peer",&candidate,sizeof(candidate))==0){
                    bt_addr_le_copy(&enrolled,&candidate);enrolled_valid=true;atomic_clear(&enroll_deadline);bt_set_bondable(false);
                }else if(c){(void)bt_conn_disconnect(c,BT_HCI_ERR_AUTH_FAIL);}
            }
            if(previous!=engine.state&&(engine.state==NK_ARMED||engine.state==NK_PAUSED))phase_entered=now;
        }
        nk_tick(&engine);
        /* A late successful press may finish after an ambiguous USB timeout.
         * Only zero release is ever submitted from recovery, never text. */
        if(atomic_get(&usb_fault)&&atomic_get(&usb_configured)&&!atomic_get(&inflight)){
            const uint8_t zero[8]={0};(void)send_hid(NULL,zero);
        }
        if(c)bt_conn_unref(c);k_sleep(K_MSEC(10));
    }
    return 0;
}
