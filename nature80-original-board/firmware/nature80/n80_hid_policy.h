#ifndef N80_HID_POLICY_H
#define N80_HID_POLICY_H
#include <stdbool.h>
#include <stdint.h>

/* Offline, single-owner policy ONLY. No endpoint, queue, IRQ or board driver.
 * The physical report is the existing scanner's boot-report projection.
 * Call activity() for ANY physical key-down (including Fn/consumer/NKRO).
 * A platform must separately preserve every physical transition in its queue.
 * This module cannot cancel a report already handed to a USB controller. */
typedef struct {
    uint8_t physical[8], synthetic[8];
    bool permitted;
} n80_hid_policy;
void n80_hid_init(n80_hid_policy *p);
void n80_hid_activity(n80_hid_policy *p);
void n80_hid_physical(n80_hid_policy *p, const uint8_t report[8]);
/* Call only after engine consent AND all physical keys, including keys not in
 * the boot report, have been released. Does not implement authentication.
 * A failed all-released check revokes permission and clears the AI snapshot. */
bool n80_hid_grant(n80_hid_policy *p, bool all_physical_released);
/* Accepts only the engine's zero release or one key with optional left Shift.
 * True means policy accepted, NEVER that USB delivery completed. */
bool n80_hid_ai(n80_hid_policy *p, const uint8_t report[8]);
/* STOP clears AI ownership while retaining physical keys/modifiers. */
void n80_hid_stop(n80_hid_policy *p);
void n80_hid_snapshot(const n80_hid_policy *p, uint8_t report[8]);
#endif
