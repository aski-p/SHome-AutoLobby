#include "nk_engine.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

/* Observable wire/HID fixtures: would catch missing release, duplicate replay,
 * security checks, stale consent, SHA/sequence checks and incorrect ACK layout. */
typedef struct {
    uint64_t now; bool secure, subscribed; int fail_hid, fail_notify;
    unsigned reports, notifications; uint8_t hid[40000][8], wire[140]; size_t wire_len;
} fake;
static fake f;
static nk_engine e;
static uint64_t clock_ms(void *p) { return ((fake *)p)->now; }
static bool peer(void *p) { return ((fake *)p)->secure; }
static bool subscribed(void *p) { return ((fake *)p)->subscribed; }
static bool hid(void *p, const uint8_t r[8]) {
    fake *q=p; assert(q->reports < 40000); memcpy(q->hid[q->reports++],r,8);
    return !q->fail_hid || (int)q->reports != q->fail_hid;
}
static bool notify(void *p, const uint8_t *b, size_t n) {
    fake *q=p; assert(n<=sizeof(q->wire)); memcpy(q->wire,b,n);
    q->wire_len=n; q->notifications++; return !q->fail_notify;
}
static void setup(void) {
    memset(&f,0,sizeof(f)); f.secure=true; f.subscribed=true; f.now=100;
    nk_platform p={&f,clock_ms,peer,subscribed,hid,notify}; nk_init(&e,&p); nk_connected(&e);
}
static void cmd(uint8_t op,uint32_t id,uint16_t seq,const void *payload,uint16_t n) {
    uint8_t b[140]={0x4e,1,0,0}; b[2]=op;
    b[4]=(uint8_t)id; b[5]=(uint8_t)(id>>8); b[6]=(uint8_t)(id>>16); b[7]=(uint8_t)(id>>24);
    b[8]=(uint8_t)seq; b[9]=(uint8_t)(seq>>8); b[10]=(uint8_t)n; b[11]=(uint8_t)(n>>8);
    assert(n<=128); if(n)memcpy(b+12,payload,n);
    /* One byte fragments also exercise all header/payload boundaries. */
    for(size_t i=0;i<(size_t)n+12;i++)nk_feed(&e,b+i,1);
}
static void prepare(const uint8_t *text,size_t n) {
    uint8_t p[36]={0}; p[0]=(uint8_t)n; p[1]=(uint8_t)(n>>8);
    nk_sha256(text,n,p+4); cmd(NK_PREPARE,0x12345678,0,p,36);
}
static void arm(const char *s) {
    size_t n=strlen(s); prepare((const uint8_t *)s,n);
    uint16_t seq=0; for(size_t i=0;i<n;i+=128){size_t z=n-i;if(z>128)z=128;cmd(NK_CHUNK,0x12345678,seq++,s+i,(uint16_t)z);}
    cmd(NK_ARM,0x12345678,0,NULL,0); assert(e.state==NK_ARMED);
}
static void start(void) { uint8_t yes=1; nk_physical_confirm(&e); cmd(NK_START,0x12345678,9,&yes,1); }
static void sha_vectors(void) {
    static const uint8_t want[32]={0xba,0x78,0x16,0xbf,0x8f,0x01,0xcf,0xea,0x41,0x41,0x40,0xde,0x5d,0xae,0x22,0x23,0xb0,0x03,0x61,0xa3,0x96,0x17,0x7a,0x9c,0xb4,0x10,0xff,0x61,0xf2,0x00,0x15,0xad};
    uint8_t out[32]; nk_sha256((const uint8_t *)"abc",3,out); assert(!memcmp(out,want,32));
    static const uint8_t empty[32]={0xe3,0xb0,0xc4,0x42,0x98,0xfc,0x1c,0x14,0x9a,0xfb,0xf4,0xc8,0x99,0x6f,0xb9,0x24,0x27,0xae,0x41,0xe4,0x64,0x9b,0x93,0x4c,0xa4,0x95,0x99,0x1b,0x78,0x52,0xb8,0x55};
    nk_sha256(NULL,0,out); assert(!memcmp(out,empty,32));
}
static void wire_and_typing(void) {
    setup(); cmd(NK_HELLO,0,0,NULL,0);
    const uint8_t hello[]={0x4e,1,128,0,0,0,0,0,0,0,9,0,1,1,0,0,0,0,0,0,0};
    assert(f.wire_len==21 && !memcmp(f.wire,hello,21));
    arm("A{\n\t"); uint8_t yes=1;
    cmd(NK_START,0x12345678,9,&yes,1); assert(e.state==NK_ARMED && f.wire[20]==NK_CONSENT);
    start(); assert(e.state==NK_TYPING); unsigned before=f.reports;
    for(int i=0;i<4;i++)nk_tick(&e);
    assert(e.state==NK_COMPLETE && e.typed==4 && f.reports==before+8);
    const uint8_t a[8]={2,0,4,0,0,0,0,0}, brace[8]={2,0,0x2f,0,0,0,0,0}, zero[8]={0};
    assert(!memcmp(f.hid[before],a,8)); assert(!memcmp(f.hid[before+2],brace,8));
    for(unsigned i=before+1;i<f.reports;i+=2)assert(!memcmp(f.hid[i],zero,8));
    const uint8_t complete[]={0x4e,1,129,0,0x78,0x56,0x34,0x12,0,0,9,0,5,6,1,0,4,0,0,0,0};
    assert(!memcmp(f.wire,complete,21));
    prepare((const uint8_t *)"a",1); assert(f.wire[20]==NK_PROTOCOL);
}
static void chunks(void) {
    setup(); prepare((const uint8_t *)"ab",2);
    cmd(NK_CHUNK,0x12345678,1,"b",1); assert(e.received==0 && f.wire[20]==NK_SEQUENCE);
    cmd(NK_CHUNK,0x12345678,0,"a",1); cmd(NK_CHUNK,0x12345678,0,"a",1);
    assert(e.received==1 && e.next_seq==1 && f.wire[20]==NK_OK);
    cmd(NK_CHUNK,0x12345678,0,"x",1); assert(e.state==NK_ABORTED && f.wire[20]==NK_SEQUENCE);
    setup(); prepare((const uint8_t *)"ab",2); cmd(NK_CHUNK,0x12345678,0,"ax",2);
    cmd(NK_ARM,0x12345678,0,NULL,0); assert(e.state==NK_ABORTED && f.wire[20]==NK_HASH);
    setup(); prepare((const uint8_t *)"\r",1); cmd(NK_CHUNK,0x12345678,0,"\r",1);
    cmd(NK_ARM,0x12345678,0,NULL,0); assert(f.wire[20]==NK_UNSUPPORTED && e.state==NK_ABORTED);
}
static void safety(void) {
    uint8_t yes=1; setup(); arm("abc"); nk_physical_confirm(&e); f.now+=5001;
    cmd(NK_START,0x12345678,0,&yes,1); assert(e.state==NK_ARMED && f.wire[20]==NK_CONSENT);
    start(); nk_tick(&e); assert(e.typed==1); nk_human_key(&e); assert(e.state==NK_PAUSED);
    cmd(NK_RESUME,0x12345678,0,&yes,1); assert(e.state==NK_PAUSED && f.wire[20]==NK_CONSENT);
    nk_physical_confirm(&e); cmd(NK_RESUME,0x12345678,0,&yes,1); nk_tick(&e); assert(e.typed==2);
    nk_emergency_stop(&e); assert(e.state==NK_ABORTED); unsigned count=f.reports; nk_tick(&e);assert(f.reports==count);
    setup();arm("abc");start();f.now+=15000;cmd(NK_HELLO,0,0,NULL,0);assert(e.state==NK_ABORTED && e.typed==0);
    setup();arm("abc");start();nk_disconnected(&e);assert(e.state==NK_DISCONNECTED);nk_connected(&e);assert(e.state==NK_CONNECTED && e.typed==0);
    setup();arm("abc");start();f.secure=false;nk_tick(&e);assert(e.state==NK_ABORTED && e.typed==0);
    setup();f.subscribed=false;cmd(NK_HELLO,0,0,NULL,0);assert(e.state==NK_ABORTED);
    setup();arm("abc");start();f.fail_hid=(int)f.reports+2;nk_tick(&e);assert(e.state==NK_ABORTED && e.typed==0);
    count=f.reports;nk_tick(&e);assert(f.reports==count);
    setup();arm("abc");f.fail_notify=1;start();assert(e.state==NK_ABORTED && e.typed==0);
}
static void bounds_and_mapping(void) {
    const uint8_t equals[8]={0,0,0x2e,0,0,0,0,0},left[8]={0,0,0x2f,0,0,0,0,0},right[8]={0,0,0x30,0,0,0,0,0};
    uint8_t exact[8];assert(nk_us_report('=',exact)&&!memcmp(exact,equals,8));
    assert(nk_us_report('[',exact)&&!memcmp(exact,left,8));assert(nk_us_report(']',exact)&&!memcmp(exact,right,8));
    uint8_t r[8]; for(unsigned i=0;i<256;i++) {
        bool allowed=(i>=32 && i<=126)||i==9||i==10;
        assert(nk_us_report((uint8_t)i,r)==allowed);
        if(allowed)assert((r[0]==0||r[0]==2) && r[1]==0 && r[2]!=0 && r[3]==0 && r[7]==0);
    }
    setup();uint8_t bad[12]={0x4e,1,3,0,1,0,0,0,0,0,129,0};nk_feed(&e,bad,12);assert(e.state==NK_ABORTED && e.frame_used==0);
    setup();bad[2]=99;bad[10]=0;nk_feed(&e,bad,12);assert(e.state==NK_ABORTED && e.frame_used==0);
    setup();prepare((const uint8_t *)"a",1);cmd(NK_CHUNK,0x12345678,0,NULL,0);assert(e.state==NK_ABORTED && f.wire[20]==NK_LENGTH);
    setup();prepare((const uint8_t *)"a",1);cmd(NK_CHUNK,0x12345678,0,"ab",2);assert(e.state==NK_ABORTED && f.wire[20]==NK_LENGTH);
    setup();prepare((const uint8_t *)"a",1);cmd(NK_CHUNK,7,0,"a",1);assert(e.state==NK_PREPARED && f.wire[20]==NK_STATE);
    setup();uint8_t text[16384];memset(text,'a',sizeof(text));prepare(text,sizeof(text));
    for(uint16_t i=0;i<128;i++)cmd(NK_CHUNK,0x12345678,i,text+i*128,128);
    assert(e.received==16384);cmd(NK_ARM,0x12345678,0,NULL,0);assert(e.state==NK_ARMED);
    start();for(int i=0;i<16384;i++){f.now++;if(i%1000==0)cmd(NK_HELLO,0,0,NULL,0);nk_tick(&e);}
    assert(e.state==NK_COMPLETE && e.typed==16384);
    setup();uint8_t p[36]={1,0x40};cmd(NK_PREPARE,1,0,p,36);assert(f.wire[20]==NK_LENGTH);
}
int main(void) {sha_vectors();wire_and_typing();chunks();safety();bounds_and_mapping();puts("firmware host safety tests passed");return 0;}
