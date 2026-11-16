# Firmware implementation report — 2026-11-16

## Scope and status

- Added portable C11 protocol engine, SHA-256, US ANSI keyboard mapping and a
  native host safety harness. The portable library has no device access.
- Added nRF52840 DK / Zephyr **v3.7.0** adapter source, Kconfig, default disabled
  configuration and pinned manifest. **Adapter unbuilt and hardware untested.**
- No Nature80 or development board was read, opened, occupied, written, reset,
  disconnected, reconfigured or flashed by this firmware task.
- All files changed by this task are below `firmware/`.

## Test evidence and reproducible commands

The host harness was written before the engine. The initial Windows compile
attempt failed because `gcc` was not installed/on PATH; `clang`, `cc` and CMake
were also not found. That is an environment failure, not a behavioral red test;
no local red/green result or Zephyr build is claimed.

The coordinating agent subsequently compiled on Linux PGX with strict C11
warnings and AddressSanitizer/UndefinedBehaviorSanitizer. Its first compiler
run found a C preprocessor-number spacing issue (`0x1e+c`); that was fixed.
The native harness then passed. An independent Python/C mapping comparison
found the `=`, `[` and `]` mapping order regression; exact native expectations
were added and the mapping was fixed.

The coordinating agent then resynced the corrected source and reported a
successful fresh `tools/verify.py` run on PGX: strict C compile and the native
ASan/UBSan harness passed; Python/C crosschecks passed for all 256 input bytes,
SHA-256 padding boundaries, and exact binary ACK/state/HID traces. The wider
project Python suite and 1,704-byte demo also passed in that run. Evidence is
recorded by the coordinating agent in
`/home/aski/nature80-ai-keyboard/evidence/*validation.log` and
`/home/aski/nature80-ai-keyboard/evidence/validation-pgx.json`.
**These are portable host test results only. They do not compile, flash or test
the Zephyr adapter or any keyboard/development board.**

From repository root on Linux (no hardware):

```sh
gcc -std=c11 -Wall -Wextra -Werror -pedantic \
  -fsanitize=address,undefined -fno-omit-frame-pointer \
  -Ifirmware/include firmware/tests/test_engine.c \
  firmware/src/nk_engine.c firmware/src/nk_sha256.c \
  -o firmware/tests/test_engine
./firmware/tests/test_engine
cmake -S firmware -B firmware/build
cmake --build firmware/build
ctest --test-dir firmware/build --output-on-failure
```

The test exercises literal ACK/COMPLETE bytes, fragment boundaries, complete
16KiB transfer, all 256 byte values accepted/rejected by the mapping, exact
representative usages, previous duplicate safety, conflicting duplicate abort,
sequence gaps, size limits, checksum/unsupported rejection, physical consent
and expiry, human pause/resume, emergency/timeout/disconnect, security and
subscription failure, notification failure and ambiguous USB release failure.

## Design boundaries

The platform must implement trusted BLE identity; the engine does not pretend
that a boolean test callback supplies encryption. All engine calls belong to
one worker. In the adapter, GATT/ISR callbacks enqueue bounded input and latch
urgent stops. Bond + persisted allowlist + level-4 security checks gate typing.
Enrollment requires the local physical button and passkey pairing. One peer is
supported; no remote enrollment, remote reset or unreviewed identity replacement.

The default adapter has no application radio/USB/settings/button startup.
USB typing additionally requires compile-time enable + identity authorization
gate + nonzero matching assigned VID/PID; the Nature80 vendor identity is
explicitly blocked. Zero VID/PID placeholders are never enabled for enumeration.

USB send success requires endpoint completion, with 100ms bounded waits.
Nonzero reports are never retried, including after a failed release. USB errors
are latched until reboot, and recovery only sends zeros. Late completion and
security/disconnect/ISR races require real driver tests before enabling hardware.
A failed or absent USB bus cannot guarantee physical delivery of release.

The adapter is a substantive integration starting point, not verified board
firmware. Exact build/API compatibility, persistent settings failures, phone
RPA identity resolution, stop latency, actual USB capture and independent board
watchdog are still open. SW4 only simulates human key activity; another PC
keyboard cannot be sensed. Integrating a real key matrix is a separate task.

The core implements ASCII printable plus LF/TAB only, one key plus optional
left Shift. It cannot control host Caps Lock/IME/editor/cursor. COMPLETE only
means press/release reports completed at the adapter boundary. User review of
inserted code remains necessary.

See `README.md` for API contracts, build prerequisites, official references,
build-only instructions and the detailed hardware integration checklist.
