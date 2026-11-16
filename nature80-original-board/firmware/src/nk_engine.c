#include "nk_engine.h"
#include <string.h>
static uint16_t le16(const uint8_t *b){return (uint16_t)((uint16_t)b[0]|((uint16_t)b[1]<<8));}
static uint32_t le32(const uint8_t *b){return (uint32_t)b[0]|((uint32_t)b[1]<<8)|((uint32_t)b[2]<<16)|((uint32_t)b[3]<<24);}
static void put16(uint8_t *b,uint16_t v){b[0]=(uint8_t)v;b[1]=(uint8_t)(v>>8);}
static void put32(uint8_t *b,uint32_t v){for(unsigned i=0;i<4;i++)b[i]=(uint8_t)(v>>(8*i));}
static void reset_frame(nk_engine *e){e->frame_used=0;e->frame_target=12;}
static bool release(nk_engine *e){const uint8_t zero[8]={0};return e->io.hid_send(e->io.ctx,zero);}
static void stop(nk_engine *e,enum nk_error why){
    e->confirmed=false;e->error=why;e->state=NK_ABORTED;
    if(e->transfer_id)e->last_terminal_id=e->transfer_id;
    memset(e->text,0,sizeof(e->text));reset_frame(e);
    if(!release(e))e->error=NK_USB;
}
static bool guard(nk_engine *e){
    if(!e->connected)return false;
    if(!e->io.authorized_peer(e->io.ctx)){if(e->state!=NK_ABORTED)stop(e,NK_AUTH);return false;}
    if(!e->io.notifications_enabled(e->io.ctx)){if(e->state!=NK_ABORTED)stop(e,NK_PROTOCOL);return false;}
    if(e->state!=NK_ABORTED && e->state!=NK_COMPLETE && e->io.now_ms(e->io.ctx)-e->last_rx_ms>=NK_IDLE_MS){stop(e,NK_TIMEOUT);return false;}
    return true;
}
static void ack(nk_engine *e,uint8_t response,uint8_t op,uint32_t id,uint16_t seq,enum nk_error err){
    uint8_t b[21]={0x4e,1,0,0};b[2]=response;put32(b+4,id);put16(b+8,seq);put16(b+10,9);
    b[12]=op;b[13]=(uint8_t)e->state;put16(b+14,e->next_seq);put32(b+16,e->typed);b[20]=(uint8_t)err;
    if(!e->io.notify(e->io.ctx,b,sizeof(b)))stop(e,NK_PROTOCOL);
}
bool nk_us_report(uint8_t c,uint8_t r[8]){
    memset(r,0,8);uint8_t key=0,mod=0;
    if(c>='a'&&c<='z')key=(uint8_t)(4+c-'a');
    else if(c>='A'&&c<='Z'){key=(uint8_t)(4+c-'A');mod=2;}
    else if(c>='1'&&c<='9')key=(uint8_t)(0x1e + c - '1');
    else if(c=='0')key=0x27;
    else if(c=='\n')key=0x28;
    else if(c=='\t')key=0x2b;
    else {
        static const char plain[]=" -=[]\\;'`,./";
        static const uint8_t keys[]={0x2c,0x2d,0x2e,0x2f,0x30,0x31,0x33,0x34,0x35,0x36,0x37,0x38};
        static const char shifted[]="_+{}|:\"~<>?!@#$%^&*()";
        static const uint8_t shiftkeys[]={0x2d,0x2e,0x2f,0x30,0x31,0x33,0x34,0x35,0x36,0x37,0x38,0x1e,0x1f,0x20,0x21,0x22,0x23,0x24,0x25,0x26,0x27};
        for(size_t i=0;i<sizeof(plain)-1;i++)if(c==(uint8_t)plain[i])key=keys[i];
        for(size_t i=0;i<sizeof(shifted)-1;i++)if(c==(uint8_t)shifted[i]){key=shiftkeys[i];mod=2;}
    }
    r[0]=mod;r[2]=key;return key!=0;
}
void nk_init(nk_engine *e,const nk_platform *p){memset(e,0,sizeof(*e));e->io=*p;e->state=NK_DISCONNECTED;reset_frame(e);}
void nk_connected(nk_engine *e){
    nk_platform p=e->io;nk_init(e,&p);e->connected=true;e->state=NK_CONNECTED;e->last_rx_ms=e->io.now_ms(e->io.ctx);
}
void nk_disconnected(nk_engine *e){stop(e,NK_AUTH);e->connected=false;e->state=NK_DISCONNECTED;}
void nk_emergency_stop(nk_engine *e){stop(e,NK_CONSENT);}
void nk_human_key(nk_engine *e){
    e->confirmed=false;
    if(e->state==NK_TYPING){e->state=NK_PAUSED;if(!release(e))stop(e,NK_USB);}
    else if(!release(e))stop(e,NK_USB);
}
void nk_physical_confirm(nk_engine *e){
    if(guard(e)&&(e->state==NK_ARMED||e->state==NK_PAUSED)){e->confirmed=true;e->confirmed_ms=e->io.now_ms(e->io.ctx);}
}
static void process(nk_engine *e){
    uint8_t op=e->frame[2];uint32_t id=le32(e->frame+4);uint16_t seq=le16(e->frame+8),n=le16(e->frame+10);
    const uint8_t *p=e->frame+12;enum nk_error err=NK_OK;
    if(op==NK_HELLO){if(id||seq||n)err=NK_PROTOCOL;goto done;}
    if(op==NK_PREPARE){
        if(e->state!=NK_CONNECTED&&e->state!=NK_COMPLETE&&e->state!=NK_ABORTED){err=NK_STATE;goto done;}
        if(!id||id==e->last_terminal_id||seq){err=NK_PROTOCOL;goto done;}
        if(n!=36||le32(p)<1||le32(p)>NK_TEXT_MAX){err=NK_LENGTH;goto done;}
        e->transfer_id=id;e->total=le32(p);memcpy(e->digest,p+4,32);e->received=0;e->typed=0;e->next_seq=0;e->previous_len=0;e->confirmed=false;e->state=NK_PREPARED;e->error=NK_OK;
        goto done;
    }
    if(!e->transfer_id||id!=e->transfer_id){err=NK_STATE;goto done;}
    if(op==NK_ABORT){if(n){err=NK_LENGTH;goto done;}stop(e,NK_OK);goto done;}
    if(op==NK_CHUNK){
        if(e->state!=NK_PREPARED){err=NK_STATE;goto done;}
        if(!n){stop(e,NK_LENGTH);err=NK_LENGTH;goto done;}
        if(e->next_seq&&seq==(uint16_t)(e->next_seq-1)){
            if(n!=e->previous_len||memcmp(p,e->previous,n)){stop(e,NK_SEQUENCE);err=NK_SEQUENCE;}goto done;
        }
        if(seq!=e->next_seq){err=NK_SEQUENCE;goto done;}
        if(n>e->total-e->received){stop(e,NK_LENGTH);err=NK_LENGTH;goto done;}
        memcpy(e->text+e->received,p,n);memcpy(e->previous,p,n);e->previous_len=n;e->received+=n;e->next_seq++;goto done;
    }
    if(op==NK_ARM){
        if(e->state!=NK_PREPARED){err=NK_STATE;goto done;}
        if(n||e->received!=e->total){err=NK_LENGTH;goto done;}
        uint8_t hash[32],r[8];nk_sha256(e->text,e->total,hash);
        if(memcmp(hash,e->digest,32)){stop(e,NK_HASH);err=NK_HASH;goto done;}
        for(uint32_t i=0;i<e->total;i++)if(!nk_us_report(e->text[i],r)){stop(e,NK_UNSUPPORTED);err=NK_UNSUPPORTED;goto done;}
        e->confirmed=false;e->state=NK_ARMED;goto done;
    }
    if(op==NK_START||op==NK_RESUME){
        if((op==NK_START&&e->state!=NK_ARMED)||(op==NK_RESUME&&e->state!=NK_PAUSED)){err=NK_STATE;goto done;}
        bool consent=e->confirmed&&e->io.now_ms(e->io.ctx)-e->confirmed_ms<=NK_CONFIRM_MS;e->confirmed=false;
        if(n!=1||p[0]!=1||!consent){err=NK_CONSENT;goto done;}
        e->start_seq=seq;e->state=NK_TYPING;goto done;
    }
    if(op==NK_PAUSE){
        if(n){err=NK_LENGTH;goto done;}if(e->state!=NK_TYPING){err=NK_STATE;goto done;}
        nk_human_key(e);if(e->state==NK_ABORTED)err=NK_USB;goto done;
    }
    err=NK_PROTOCOL;
done:
    ack(e,NK_ACK,op,id,seq,err);
}
void nk_feed(nk_engine *e,const uint8_t *b,size_t n){
    if(!guard(e)){reset_frame(e);return;}
    if(!b&&n){stop(e,NK_PROTOCOL);return;}
    while(n){
        size_t z=e->frame_target-e->frame_used;if(z>n)z=n;memcpy(e->frame+e->frame_used,b,z);e->frame_used+=z;b+=z;n-=z;
        if(e->frame_used<e->frame_target)continue;
        if(e->frame_target==12){
            if(e->frame[0]!=0x4e||e->frame[1]!=1||e->frame[2]<NK_HELLO||e->frame[2]>NK_ABORT||e->frame[3]||le16(e->frame+10)>128){stop(e,NK_PROTOCOL);return;}
            e->frame_target=12+le16(e->frame+10);if(e->frame_target>12)continue;
        }
        e->last_rx_ms=e->io.now_ms(e->io.ctx);process(e);reset_frame(e);
    }
}
void nk_tick(nk_engine *e){
    if(!guard(e)||e->state!=NK_TYPING)return;
    uint8_t r[8];if(e->typed>=e->total||!nk_us_report(e->text[e->typed],r)){stop(e,NK_PROTOCOL);return;}
    if(!e->io.hid_send(e->io.ctx,r)){stop(e,NK_USB);return;}
    if(!release(e)){stop(e,NK_USB);return;}
    e->typed++;
    if(e->typed==e->total){e->state=NK_COMPLETE;e->confirmed=false;e->last_terminal_id=e->transfer_id;memset(e->text,0,sizeof(e->text));ack(e,NK_COMPLETE_OP,NK_START,e->transfer_id,0,NK_OK);}
}
