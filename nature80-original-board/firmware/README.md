# Portable engine and conditional Nature80 integration

This directory does **not contain an installable Nature80 firmware image**.
The final target is the user's original Nature80 board. It contains a portable
protocol/HID engine, [original-board ownership policy](nature80/README.md), and
an **optional experimental, unbuilt nRF52840 DK adapter**. No physical device
was accessed, typed into, reset or flashed while producing these files. Nothing
here establishes that Nature80 accepts this service or can run this firmware.

See the [Astra original-board design](../docs/nature80-original-board-astra-design.md)
and [port/recovery gates](../docs/nature80-original-board-astra-implementation-plan.md).
Exact MCU roles, native source/drivers, image acceptance and recovery remain
unverified. The DK is a validation option, not a mandatory replacement target.

`../docs/ble-protocol.md` is the wire contract. Frames use 12 header bytes and at
most 128 payload bytes. ACK and COMPLETE are exactly 21 bytes, including the
9-byte payload. ACK echoes the request transfer ID/sequence. COMPLETE uses
sequence zero and request opcode START. No C structure is serialized directly.

## Portable engine

`include/nk_engine.h` is the platform boundary. Allocate `nk_engine` statically;
it owns a 16KiB text array and bounded frame/chunk storage. There is no heap or
transport/device access in `src/`. Public struct fields support integration
status; do not mutate them to override state or approvals.

Provide all six callbacks in `nk_platform`:

| Callback | Required behavior |
| --- | --- |
| `now_ms` | Monotonic milliseconds, 64 bits |
| `authorized_peer` | Current peer is encrypted, MITM authenticated, bonded **and** locally enrolled; false on unpair/security loss |
| `notifications_enabled` | Current connection has subscribed to TX |
| `hid_send` | One 8-byte report; true only after actual USB transfer completion, with a bounded timeout; never replay a nonzero report |
| `notify` | Consume/copy complete response synchronously, fragmenting to ATT MTU minus 3; false aborts the transfer |

`ctx` is passed through to every callback. The engine is deliberately **not
thread safe**. One worker must own every `nk_*` call. BLE callbacks and ISRs
enqueue copied input/events; urgent cancellation also needs an adapter latch
that `hid_send` checks while waiting. Callbacks must not reenter the engine.

An integration session proceeds as follows:

1. Establish authenticated encrypted bonded enrolled-peer security and TX
   subscription. Call `nk_connected` for this new session.
2. Deliver arbitrary received fragments through `nk_feed`. HELLO, PREPARE,
   contiguous CHUNKs and ARM produce protocol ACKs without text key presses.
3. After ARM, a new physical button press calls `nk_physical_confirm`. The
   confirmation expires after 5 seconds. START with payload `01` consumes it.
4. Call `nk_tick` regularly. Each tick submits at most one press followed by
   its zero release. Only successful completion of both increments `typed`.
5. PAUSE or `nk_human_key` releases keys and clears approval. A new physical
   press plus RESUME payload `01` is required. A physical press before ARM or
   before the pause cannot authorize these actions.
6. ABORT, `nk_emergency_stop`, security loss, notify failure, USB failure,
   timeout or `nk_disconnected` stop/release. No reconnect resumes a transfer.
   Backgrounding/app errors must send ABORT or disconnect. Poll at most every
   10ms; the idle watchdog aborts after 15 seconds without a complete command.

A successful immediate previous CHUNK retry returns the original next sequence
without appending; a conflicting duplicate aborts. Gaps report the expected
sequence. CHUNKs are accepted only in PREPARED, so text cannot change once armed.
Last completed/aborted transfer ID cannot be reused on that connection.

US ANSI printable ASCII plus LF and TAB are accepted. CR, NUL, other controls,
DEL, Unicode and Hangul are rejected at ARM. A mapping produces one HID usage
and optionally left Shift; it cannot change the host IME, cursor, Caps Lock,
editor indentation, auto brackets or formatting. COMPLETE reports submitted HID
transfers, not correct insertion into an IDE. Verify text manually afterwards.

The SHA-256 routine is a corruption check. Authentication is entirely the
platform's responsibility. A fake security callback in a host test does not
establish BLE security.

## Native host checks (no board or USB access)

From the repository root on Linux:

```sh
cmake -S firmware -B firmware/build
cmake --build firmware/build
ctest --test-dir firmware/build --output-on-failure
```

Or compile the harness directly with sanitizers:

```sh
gcc -std=c11 -Wall -Wextra -Werror -pedantic \
  -fsanitize=address,undefined -fno-omit-frame-pointer \
  -Ifirmware/include firmware/tests/test_engine.c \
  firmware/src/nk_engine.c firmware/src/nk_sha256.c \
  -o firmware/tests/test_engine
./firmware/tests/test_engine
```

For external Python `ctypes` checks, both `nk_sha256` and `nk_us_report` are
exported without needing to reproduce the `nk_engine` structure:

```sh
gcc -shared -fPIC -std=c11 -Wall -Wextra -Werror -pedantic \
  -Ifirmware/include firmware/src/nk_engine.c firmware/src/nk_sha256.c \
  -o firmware/tests/libnk_engine.so
```

The test harness uses literal wire and HID expectations, bytewise frame
fragmentation, full capacity transfer, checksum rejection, duplicate/gap cases,
physical consent expiration, human pause, timeout, disconnect, security loss,
notification failure and USB release failure. It does not open a HID device.

## Zephyr adapter (experimental, unbuilt)

The target is **Zephyr v3.7.0**, board `nrf52840dk/nrf52840`, using the legacy
USB HID completion API. `zephyr/west.yml` pins the tag; CMake also requires the
exact version. Updating Zephyr requires adapter review because legacy USB APIs
were scheduled for removal in later releases. This is a compatibility pin,
not a statement that this old tag is appropriate for production deployment.

Default `prj.conf` leaves both `CONFIG_NK_ENABLE_DEV_HARDWARE` and
`CONFIG_NK_ENABLE_USB_TYPING` disabled. The application returns without starting
Bluetooth, loading settings, configuring buttons or enabling USB. Merely
building does not access a device. Default VID/PID zero are inert sentinels;
USB is never enabled with them. Device drivers/UART may initialize at kernel
boot if someone later installs this image; it is not a guarantee of no
electrical peripheral initialization by Zephyr.

Enabling USB requires three explicit compile-time gates and independently
authorized, nonzero VID/PID in both the application and USB stack settings.
The existing keyboard's vendor ID is rejected. Strings identify an independent
development prototype. No assigned USB identity is claimed in this source.

After separate approval for a **separate DK** and review of the checklist below,
local overrides would need all of these values; no usable USB identity is
provided here:

```ini
CONFIG_NK_ENABLE_DEV_HARDWARE=y
CONFIG_NK_ENABLE_USB_TYPING=y
CONFIG_NK_USB_IDENTITY_ASSIGNED=y
# Set CONFIG_NK_USB_ASSIGNED_VID / CONFIG_USB_DEVICE_VID to your authorized VID.
# Set CONFIG_NK_USB_ASSIGNED_PID / CONFIG_USB_DEVICE_PID to your assigned PID.
```

These are deployment configuration instructions, not authorization to install
an image. No flashing, erase, DFU, SWD or Nature80 write commands are included.

The adapter creates the custom service/RX/TX UUIDs in the protocol, requires
authenticated GATT write/CCC permissions plus Secure Connections level 4, checks
the current bond and persisted single-peer allowlist, and fragments notifications.
Settings are loaded before advertising. Enrollment is closed at boot and only
a local SW2 event opens a 30-second pairing window. Passkey entry is required
on the phone, with the six digits shown on the DK UART console. Just Works is
rejected. The successful authenticated bond is persisted as `nk/peer`; an
existing enrolled identity is never silently replaced. Unpairing blocks typing.
There is intentionally no remote enrollment or implemented factory reset.

| DK control | Adapter action |
| --- | --- |
| SW1 (`sw0`) | Fresh physical START/RESUME confirmation after ARM/pause |
| SW2 (`sw1`) | Open initial enrollment window; abort current activity |
| SW3 (`sw2`) | Emergency abort; cancel latch and disconnect |
| SW4 (`sw3`) | Simulated human key activity/pause |

SW4 is a demonstration input. The board **cannot detect activity on a separate
PC keyboard**. A future matrix integration must invoke
`nk_board_human_activity()` at physical key-down. No Nature80 matrix is wired or
inferred here.

BLE/GPIO callbacks enqueue at most 140 copied bytes with a connection generation;
queue overflow latches a stop. The worker rejects old-generation events and
owns all protocol state. USB completion is detected by `int_in_ready`, not only
the `hid_int_ep_write` return value. Each send has a 100ms wait bound. Emergency
flags are checked during waits; cancellation midway through an ambiguous USB
character aborts conservatively. A USB error latches out all further nonzero
reports until reboot. Recovery only attempts zero releases after endpoint
completion; it never replays text. An absent/suspended/failed bus cannot
guarantee that a release reaches the host.

## Build-only prerequisites and integration checklist

Use the [Zephyr 3.7 getting-started guide](https://docs.zephyrproject.org/3.7.0/develop/getting_started/index.html)
for CMake >=3.20.5, Python >=3.10, Ninja, devicetree compiler and an appropriate
[Zephyr SDK](https://docs.zephyrproject.org/3.7.0/develop/toolchains/zephyr_sdk.html).
In a separate SDK workspace, initialize Zephyr with revision `v3.7.0`, run
`west update`, install its Python requirements, and export its CMake package.
Then run **build only**, using an absolute firmware path:

```sh
west build -b nrf52840dk/nrf52840 /absolute/path/to/nature80-ai-keyboard/firmware/zephyr \
  -d build-nk-disabled --pristine
```

None of the following has been demonstrated on a board:

- Build the pinned adapter and resolve actual Kconfig/devicetree/toolchain issues;
  inspect generated `.config`, USB descriptors, partition map and RAM/stack use.
- Review USB identity ownership before enabling USB. Confirm that the DK's USB
  connector and debug UART are correctly distinguished on the exact board.
- Inspect startup and ensure radio/USB/storage stay disabled in the default
  image. The hardware-enabled image requires a separate isolated build.
- Verify physical-only enrollment, passkey MITM, bonding and persisted identity
  resolution across phone RPA rotation/reboot. Reject strangers, Just Works,
  unencrypted peers, stale bonds, security downgrade and missing CCC.
- Verify pairing timeout/rejection cleanup and failure of either bond or custom
  allowlist persistence. A partial enrollment must remain unable to type;
  design a separately reviewed physical factory-reset procedure if required.
- Confirm actual USB completion semantics and buffer lifetime on the pinned
  driver. Inject endpoint busy, disconnect/reset/suspend and late completion.
  Ensure no ambiguous nonzero report is replayed and zero releases are attempted.
- Measure stop latency under radio saturation, full RX queue and blocked USB.
  The 100ms send timeouts and worker sleep are design bounds, not measured
  emergency-stop guarantees. Add an independent hardware watchdog before use.
- Exercise app PAUSE/ABORT/background/disconnect, physical emergency/human input,
  stale/held/bounced confirm buttons, reconnect generations and 15s idle timeout.
- Inspect USB capture for exactly one press/zero release pair per character;
  validate coding symbols, LF/TAB, Caps Lock off, US input and editor settings
  on a separately authorized personal test PC. Compare inserted text afterwards.

Primary API references: [Zephyr GATT](https://docs.zephyrproject.org/3.7.0/connectivity/bluetooth/api/gatt.html),
[connection/auth header](https://github.com/zephyrproject-rtos/zephyr/blob/v3.7.0/include/zephyr/bluetooth/conn.h),
[legacy HID completion header](https://github.com/zephyrproject-rtos/zephyr/blob/v3.7.0/include/zephyr/usb/class/usb_hid.h),
[USB device documentation](https://docs.zephyrproject.org/3.7.0/connectivity/usb/device/usb_device.html),
[DK board documentation](https://docs.zephyrproject.org/3.7.0/boards/nordic/nrf52840dk/doc/index.html).
