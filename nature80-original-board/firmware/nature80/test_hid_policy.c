#include "n80_hid_policy.h"
#include "nk_engine.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static void expect(n80_hid_policy *p, const uint8_t expected[8]) {
    uint8_t actual[8]; n80_hid_snapshot(p, actual);
    assert(memcmp(actual, expected, 8) == 0);
}
int main(void) {
    n80_hid_policy p;
    const uint8_t zero[8] = {0};
    const uint8_t ai[8] = {2,0,4,0,0,0,0,0};
    const uint8_t ctrl[8] = {1,0,0,0,0,0,0,0};
    const uint8_t human[8] = {1,0,6,7,0,0,0,0};
    n80_hid_init(&p);
    assert(!n80_hid_ai(&p, ai));
    assert(!n80_hid_grant(&p, false));
    assert(n80_hid_grant(&p, true));
    assert(n80_hid_ai(&p, ai)); expect(&p, ai);
    assert(!n80_hid_ai(&p, ai)); /* no implicit repeated press */
    n80_hid_physical(&p, human); expect(&p, human);
    assert(!p.permitted);
    assert(n80_hid_ai(&p, zero)); expect(&p, human);
    n80_hid_stop(&p); expect(&p, human);
    assert(!n80_hid_grant(&p, true));
    n80_hid_physical(&p, zero);
    assert(!n80_hid_ai(&p, ai)); /* release never resumes AI */
    assert(n80_hid_grant(&p, true));
    n80_hid_activity(&p); /* Fn/consumer key absent from boot projection */
    assert(!n80_hid_ai(&p, ai));
    n80_hid_physical(&p, ctrl); expect(&p, ctrl);
    assert(n80_hid_ai(&p, zero)); expect(&p, ctrl);
    n80_hid_physical(&p, zero);
    assert(n80_hid_grant(&p, true));
    assert(!n80_hid_ai(&p, ctrl)); /* arbitrary shortcut rejected */
    const uint8_t forbidden[] = {0x29, 0x2a, 0x32};
    for (unsigned i = 0; i < sizeof(forbidden); ++i) {
        uint8_t bad[8] = {0}; bad[2] = forbidden[i];
        assert(!n80_hid_ai(&p, bad));
    }
    assert(!n80_hid_grant(&p, false));
    assert(!p.permitted);
    assert(!n80_hid_ai(&p, ai));
    assert(n80_hid_grant(&p, true));
    /* Every character supported by the existing engine is policy-compatible. */
    unsigned supported = 0;
    for (unsigned c = 0; c < 256; ++c) {
        uint8_t r[8];
        if (!nk_us_report((uint8_t)c, r)) continue;
        ++supported; assert(n80_hid_ai(&p, r)); expect(&p, r);
        assert(n80_hid_ai(&p, zero)); expect(&p, zero);
    }
    assert(supported == 97);
    assert(n80_hid_ai(&p, ai));
    n80_hid_stop(&p); expect(&p, zero);
    assert(!n80_hid_ai(&p, ai));
    printf("PASS: physical precedence, modifier preservation, STOP, no auto-resume, %u engine characters\n", supported);
    printf("Host sizeof(nk_engine)=%zu; sizeof(n80_hid_policy)=%zu (not target ABI)\n", sizeof(nk_engine), sizeof(n80_hid_policy));
    return 0;
}
