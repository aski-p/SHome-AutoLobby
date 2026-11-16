# iPhone client — cloud-built unsigned prototype

**최신 한글판0.1.1:** 화면·안내·오류를 한글화하고 앱 안에 ‘사용법’을 추가했습니다.
단위 테스트10개·UI 테스트1개 및 iPhone Release 빌드가 통과했습니다.
[한글 사용법](../docs/ios-korean-guide.md) · [한글판 빌드 기록](https://github.com/aski-p/SHome-AutoLobby/actions/runs/43847155972).
아래의 nine-test checkpoint는 이전0.1.0 빌드 기록입니다. 실물 BLE/HID/API 검증은 별도입니다.

SwiftUI / iOS 17, CoreBluetooth and CryptoKit source for the **new experimental development-board protocol** in [../docs/ble-protocol.md](../docs/ble-protocol.md). This is not an identified stock Nature80 service, and does not establish that a Nature80 can be modified or connected this way.

**Updated status, 2026-11-16: GitHub macOS build passed and all nine simulator XCTest cases passed.** The unsigned iPhone Release IPA was generated and downloaded. See [cloud-build report](../docs/ios-cloud-build-report.md) and [successful Actions run](https://github.com/aski-p/SHome-AutoLobby/actions/runs/43843940755). Signing, real iPhone installation, live provider calls and physical BLE/HID behavior remain untested. The initial Windows-only grammar checks below preceded this actual cloud build.

## Build on a Mac

1. Install Xcode with an iOS 17+ SDK and XcodeGen 2.38+.
2. In this directory run `xcodegen generate`, then open `Nature80Client.xcodeproj`.
3. Select your own signing team and a unique bundle identifier for an iPhone build. No signing identity is included.
4. Build the `Nature80Client` scheme. The `Nature80ClientTests` target imports the app and exercises wire fixtures, fragmented decoding, malformed headers, ACK mismatch rejection, typing limits, exact-code approval, HTTPS endpoint validation, server demo blocking and approval invalidation.
5. On a Mac, choose an available simulator from `xcodebuild -project Nature80Client.xcodeproj -scheme Nature80Client -showdestinations`, then run:

   ```sh
   xcodebuild -project Nature80Client.xcodeproj -scheme Nature80Client \
     -destination 'platform=iOS Simulator,id=<AVAILABLE-SIMULATOR-UUID>' test
   ```

These commands reproduce the cloud validation on a local Mac. The adapted workflow is in `../.github/workflows/build-ios-ipa.yml`; it ran XcodeGen, simulator XCTest and an unsigned iphoneos Release build. Bluetooth needs a real iPhone and an independently approved development board; simulator tests cover pure logic, not radio/security/HID correctness.

## API configuration and privacy

Enter an HTTPS **origin** such as `https://relay.example.org`; no path, query, embedded credentials or fragment. The app sends `POST /v1/generate` with `Authorization: Bearer <relay-token>` and JSON `{provider:"claude"|"gpt", prompt, language}`. Response JSON is `{blocks:[{language,code}],provider,model,demo?:boolean}`. Only supplied code blocks populate the preview; explanatory response text is not typed. Languages match the relay: auto, python, java, typescript, javascript, swift, c, cpp, rust and go.

Save the relay token using the SecureField. It is stored per HTTPS origin in Keychain with `WhenUnlockedThisDeviceOnly`; it is cleared from the entry field after saving. The token is never reused for a different origin. Delete removes that origin's token. Provider API keys belong on the relay, not in this app or the board. Subscription account OAuth tokens are not accepted as an authentication mechanism.

TLS uses normal iOS certificate validation with ATS enabled and no insecure exception. All redirects are rejected to avoid forwarding the bearer token. Requests use an ephemeral session without cookies or disk cache; response reading is bounded to 1 MiB. Prompts, generated code and previews are held in memory, not logged or persisted by the app. The relay has its own privacy policy and configuration. Do not submit company data, credentials or private identifiers.

The local offline sample **and any relay response with `demo:true`** are visibly marked preview-only; approval and transmission remain disabled. A demo is not reported as a real provider response. The app never automatically starts a generation or creates a Bluetooth central manager at launch.

## Review and transfer

1. Select the provider/language and generate using your approved relay, or use the offline preview without network/BLE.
2. Choose exactly one code block and edit its exact preview. v1 typing accepts 1–16,384 bytes of printable US ASCII, LF and TAB. Unicode/Hangul, CR and other control characters remain visible but block approval. Nothing is silently normalized or translated.
3. Verify the cursor in your personal editor, English US / US ANSI input with Hangul IME off and **Caps Lock OFF**, and disable auto brackets, auto-indent and automatic formatting. The HID ASCII mapping assumes Caps Lock is off; a board cannot observe the state of another keyboard. Check the review toggle, then explicitly approve the exact SHA-256-bound bytes. Edits, provider/language changes or block selection clear approval and review consent.
4. Scan only the custom service, select your physically enrolled development board and complete its authenticated bonding flow. No HID scan, known Nature80 reconnect, vendor report, firmware write or product-ID spoofing is implemented. The board must enforce encrypted, MITM-authenticated bonding and local enrollment; CoreBluetooth does not expose a portable proof of the receiver's security implementation. An advertised UUID/name is not an authentication guarantee.
5. Buffer the approved code. PREPARE, CHUNK and ARM do not type. Each binary frame is fragmented into at most 20-byte writes-with-response. Each fragment awaits its ATT callback; each command then awaits the matching ACK, using stop-and-wait. No command is retried, including CHUNK (the protocol permits safe duplicate CHUNK retries, but this client chooses to abort). Wrong transfer/opcode/sequence/state/error or nonmonotonic typed counts stop the session.
6. After ARM, press the board's physical confirmation button and tap **Start once within 5 seconds**. There is no automatic START or RESUME retry. The app closes an idle armed session after 14 seconds, before the receiver's 15-second watchdog. Buffering and Start are separate actions.
7. Pause as needed. Resume requires renewed consent for the unchanged approved code, a fresh physical confirmation and **Resume once within 5 seconds**. HELLO keepalives while typing/paused poll progress every 4 seconds; a human-key pause is discovered through receiver state.
8. STOP/Abort is always available. If the radio is idle the app sends ABORT, then disconnects; an in-flight command, background/inactive transition, disconnect, cancellation or validation failure uses immediate local disconnect and clears approval. The receiver must release keys on disconnect and must independently enforce its watchdog. New connections never resume a partial transfer. Verify and repair partial text manually before any newly approved transfer.

`COMPLETE` only means the receiver submitted HID reports. It cannot establish that the IDE accepted the text, and the app does not read the PC, cursor, clipboard or editor. Compare the final inserted code yourself. No corporate deployment approval is implied.

## Local static check

In a disposable Python virtual environment install `PyYAML tree-sitter tree-sitter-swift`, then run `python verify_static.py`. This parses Swift grammar and plist/YAML paths and checks ATS/foreground configuration. It cannot resolve Swift types, SDK availability, concurrency diagnostics, XcodeGen output, UI rendering, GATT behavior, pairing/MITM security or physical key release. See [IMPLEMENTATION-REPORT.md](IMPLEMENTATION-REPORT.md) for the exact recorded scope.
