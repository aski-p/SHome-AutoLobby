#ifndef NK_ENGINE_H
#define NK_ENGINE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#define NK_TEXT_MAX 16384u
#define NK_FRAME_MAX 140u
#define NK_IDLE_MS 15000u
#define NK_CONFIRM_MS 5000u
enum nk_state { NK_DISCONNECTED, NK_CONNECTED, NK_PREPARED, NK_ARMED, NK_TYPING, NK_PAUSED, NK_COMPLETE, NK_ABORTED };
enum nk_error { NK_OK, NK_AUTH, NK_STATE, NK_SEQUENCE, NK_LENGTH, NK_HASH, NK_UNSUPPORTED, NK_CONSENT, NK_TIMEOUT, NK_PROTOCOL, NK_USB };
enum nk_opcode { NK_HELLO=1, NK_PREPARE, NK_CHUNK, NK_ARM, NK_START, NK_PAUSE, NK_RESUME, NK_ABORT, NK_ACK=128, NK_COMPLETE_OP=129 };
typedef struct {
    void *ctx;
    uint64_t (*now_ms)(void *ctx); /* Monotonic, no backward jumps. */
    bool (*authorized_peer)(void *ctx); /* encrypted AND MITM AND bonded AND enrolled */
    bool (*notifications_enabled)(void *ctx);
    /* Return true only after actual report completion. Bounded wait; NEVER retry
     * a nonzero report. On false, engine sends only a best-effort zero release.
     * Adapter MUST latch cancellation/security loss and reject nonzero reports
     * during a blocking operation. All callbacks run under one engine owner. */
    bool (*hid_send)(void *ctx,const uint8_t report[8]);
    /* Consume/copy entire 21-byte frame synchronously; fragment at ATT MTU-3.
     * Failure aborts. Notification arrival is not IDE delivery confirmation. */
    bool (*notify)(void *ctx,const uint8_t *frame,size_t size);
} nk_platform;
typedef struct {
    nk_platform io;
    enum nk_state state;
    enum nk_error error;
    bool connected, confirmed;
    uint64_t last_rx_ms, confirmed_ms;
    uint32_t transfer_id, last_terminal_id, total, received, typed;
    uint16_t next_seq, previous_len, start_seq;
    uint8_t digest[32], previous[128], text[NK_TEXT_MAX], frame[NK_FRAME_MAX];
    size_t frame_used, frame_target;
} nk_engine;
/* Caller owns lifetime/storage. No heap, no USB/BLE or device access in core.
 * ALL calls must be serialized by one owner; never invoke from BLE/ISR directly.
 * Poll tick <=10ms for stop/idle detection; tick emits at most one character. */
void nk_init(nk_engine *,const nk_platform *);
void nk_connected(nk_engine *);
void nk_disconnected(nk_engine *);
void nk_feed(nk_engine *,const uint8_t *,size_t);
void nk_tick(nk_engine *);
void nk_physical_confirm(nk_engine *); /* fresh press only in ARMED/PAUSED */
void nk_human_key(nk_engine *);
void nk_emergency_stop(nk_engine *);
bool nk_us_report(uint8_t,uint8_t report[8]);
void nk_sha256(const uint8_t *,size_t,uint8_t digest[32]);
#endif
