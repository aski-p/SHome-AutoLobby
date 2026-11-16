#include "n80_hid_policy.h"
#include <string.h>

static bool empty(const uint8_t r[8]) {
    for (unsigned i = 0; i < 8; ++i) if (r[i]) return false;
    return true;
}
void n80_hid_init(n80_hid_policy *p) { memset(p, 0, sizeof(*p)); }
void n80_hid_stop(n80_hid_policy *p) {
    p->permitted = false;
    memset(p->synthetic, 0, sizeof(p->synthetic));
}
void n80_hid_activity(n80_hid_policy *p) { n80_hid_stop(p); }
void n80_hid_physical(n80_hid_policy *p, const uint8_t r[8]) {
    memcpy(p->physical, r, 8);
    if (!empty(r)) n80_hid_activity(p);
}
bool n80_hid_grant(n80_hid_policy *p, bool all_released) {
    if (!all_released || !empty(p->physical)) {
        n80_hid_stop(p);
        return false;
    }
    /* Re-grant while a synthetic press is active would disguise its release. */
    if (!empty(p->synthetic)) return false;
    p->permitted = true;
    return true;
}
bool n80_hid_ai(n80_hid_policy *p, const uint8_t r[8]) {
    if (empty(r)) {
        memset(p->synthetic, 0, sizeof(p->synthetic));
        return true;
    }
    if (!p->permitted || !empty(p->physical) || !empty(p->synthetic)) return false;
    if ((r[0] != 0 && r[0] != 2) || r[1] || r[2] < 4 || r[2] > 0x38) return false;
    if (r[2] == 0x29 || r[2] == 0x2a || r[2] == 0x32) return false;
    for (unsigned i = 3; i < 8; ++i) if (r[i]) return false;
    memcpy(p->synthetic, r, 8);
    return true;
}
void n80_hid_snapshot(const n80_hid_policy *p, uint8_t r[8]) {
    memcpy(r, empty(p->physical) ? p->synthetic : p->physical, 8);
}
