# Nature80 original-board portable policy

This directory targets the eventual **original Nature80 board integration**.
It is offline policy code, not a Nature80 firmware image or a hardware driver.
It has no USB/BLE access, pins, addresses, bootloader commands or device identity.

The current engine releases its own synthetic key with an all-zero report.
`n80_hid_policy` keeps physical and synthetic ownership separate, so that an AI
release/STOP never releases a physically held Ctrl or key. Any physical activity
revokes AI permission; releasing physical keys does not automatically resume AI.
It deliberately chooses exclusive ownership instead of OR-ing modifiers.

Single-owner calls only. A board adapter must latch urgent activity in callbacks,
preserve physical transitions in the existing input queue, wait for actual USB
completion, serialize endpoint access, and handle NKRO/consumer/mouse reports.
`n80_hid_ai()` returning true is **not** a valid `nk_platform.hid_send` completion.
Neither authentication nor consent is implemented here; grant comes after them.
For Fn/consumer/NKRO events call `n80_hid_activity` even if boot snapshot is zero.

Host-only test, from repository root with a C11 compiler:

```sh
cc -std=c11 -Wall -Wextra -Werror -pedantic -Ifirmware/include -Ifirmware/nature80 firmware/nature80/n80_hid_policy.c firmware/nature80/test_hid_policy.c firmware/src/nk_engine.c firmware/src/nk_sha256.c -o /tmp/n80-policy-test
/tmp/n80-policy-test
```

The test checks all 97 characters accepted by `nk_us_report`, held Ctrl and keys,
AI interruption, release/STOP isolation, unsupported modifiers, and no automatic
resume. It cannot prove USB latency, radio behavior or physical board support.
