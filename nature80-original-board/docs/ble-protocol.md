# Nature80 AI Keyboard experimental protocol v1

This is a NEW development-board protocol, not an identified Nature80 service.
Service UUID `9ee10001-7c90-4f43-b8f6-31ed8c6a0001`; RX write-with-response
`9ee10002-7c90-4f43-b8f6-31ed8c6a0001`; TX notify
`9ee10003-7c90-4f43-b8f6-31ed8c6a0001`.

## Wire contract

Every frame has a 12-byte little-endian header: `uint8 magic=0x4e`,
`uint8 version=1`, `uint8 opcode`, `uint8 flags=0`, `uint32 transfer_id`,
`uint16 seq`, `uint16 payload_length`, followed by payload (0..128 bytes).
Never cast an unaligned buffer to a C structure. GATT writes/notifications may
fragment frames arbitrarily (20-byte fragments work at ATT MTU 23). Accumulate
one bounded frame, validate header before allocating, reset on disconnect or
malformed/oversized input. Notifications must be enabled before HELLO.

|Opcode|Value|Payload|
|---|---:|---|
|HELLO|1|empty; transfer_id=0, seq=0|
|PREPARE|2|uint32 total UTF-8 byte length + 32 raw SHA256 bytes|
|CHUNK|3|1..128 bytes, contiguous seq starting at 0|
|ARM|4|empty; verify complete buffer SHA256 and supported characters|
|START|5|single byte 1 indicating explicit approval of this exact preview|
|PAUSE|6|empty|
|RESUME|7|single byte 1 (renewed user consent)|
|ABORT|8|empty|
|ACK|128|9 bytes: request opcode u8, state u8, next_seq u16, typed u32, error u8|
|COMPLETE|129|same 9 bytes as ACK, request opcode=START, state=COMPLETE|

States: DISCONNECTED=0, CONNECTED=1, PREPARED=2, ARMED=3, TYPING=4,
PAUSED=5, COMPLETE=6, ABORTED=7. Errors: OK=0, AUTH=1, STATE=2,
SEQUENCE=3, LENGTH=4, HASH=5, UNSUPPORTED=6, CONSENT=7, TIMEOUT=8,
PROTOCOL=9, USB=10. ACK header echoes the incoming transfer_id/seq.
HELLO ACK reports state/capabilities implicitly fixed by v1: max text 16384
bytes, US ANSI layout, ASCII printable plus LF/TAB only, physical start required.

## State and safety rules

The receiver must require an encrypted, MITM-authenticated bonded connection
to an enrolled peer, with enrollment enabled only by a local physical action.
Software Mock models these three properties explicitly; that is not real BLE security.
An independent dev-board integration must implement the security boundary.
No claims about a Nature80 BLE service or simultaneous wired/BLE mode are made.

PREPARE accepts nonzero fresh transfer_id, 1..16384 bytes in CONNECTED,
COMPLETE or ABORTED. Last completed/aborted transfer ID may not be reused on
the connection. New connection never resumes a partially typed transfer.
It does not emit HID events. CHUNK accepts exactly next_seq; a byte-identical
retry of the immediately preceding chunk is ACKed without appending. Gaps return
SEQUENCE and next_seq without changing the buffer; a conflicting duplicate aborts.
All later commands must match the active transfer ID. ARM rejects non-ASCII,
CR, NUL and other controls even when valid UTF-8: v1 cannot type arbitrary Unicode
or Hangul safely. UI may preview Unicode but must block transmission with a reason.

START requires ARMED, payload=1 AND a fresh physical confirmation within 5 seconds. RESUME
requires PAUSED, payload=1 AND a fresh physical confirmation. Never automatically
retry START/RESUME or replay characters after an ambiguous ACK. CHUNK retries
are safe only before typing. Host/app errors, idle timeout (15 seconds), emergency
stop, unpair, disconnect, backgrounding and human key activity release all keys;
disconnect/timeout/emergency stop abort, human activity pauses. Keepalive HELLO
while TYPING/PAUSED refreshes timeout but never changes state or approval.

Use press/release 8-byte boot keyboard reports, at most one printable key and
left Shift (0x02). ACK typed count advances only after a successful press AND
release. Any USB error aborts without retrying that character. START approval
is invalidated by code edits or provider/block selection. App stop is allowed
at all times; if radio is unavailable, disconnect and receiver watchdog stop.

COMPLETE means HID reports were submitted, not that the IDE received correct
text. User must verify cursor, English US input/IME, and disable auto brackets,
auto-indent and formatting before approval; compare inserted text afterwards.
SHA256 detects accidental corruption, not peer authentication. No CRC can
replace encrypted/authenticated BLE.
