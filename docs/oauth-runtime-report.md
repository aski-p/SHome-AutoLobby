# OpenAI iOS OAuth runtime — 2026-11-16

Implemented only the assigned runtime sources and deterministic unit-test file.
The manager keeps account/client registrations separate, commits a replacement
only after identity validation, required inference scopes and a successful atomic Keychain write, and stores
the stable host ID with the registrations in a device-only, unlocked-only item.
Signing out retains host/client/subject identity and clears session credentials.

The IPv4 listener explicitly binds `127.0.0.1` with an ephemeral port before the
system `ASWebAuthenticationSession` opens. Its callback scheme is `nil`; no
custom-scheme workaround or third-party app client ID is used. The bounded HTTP
parser checks the exact authority and callback path, bodyless GET framing,
duplicate headers/query keys, percent encoding, query size and control characters.
There are four simultaneous connections, five seconds per request and a three
minute attempt deadline. Invalid state does not terminate the pending attempt.
Valid-state OAuth errors do terminate it without exchanging a code. The browser
is canceled programmatically only after a state-valid callback has been captured.
Entering the background cancels the attempt; the app must remain foregrounded.

Discovery is read from the fixed official issuer and validates exact issuer,
authorization and token endpoint values; discovered JWKS/revocation URLs must
remain HTTPS on `auth.openai.com`, without credentials, query or fragment. The
ephemeral HTTP helper refuses redirects, cookies, credential storage and caching,
and consumes response bytes with a fixed size limit. It never emits raw errors,
authorization URLs, codes, credentials or callback contents to logs or UI.

Refresh uses a shared task per registration. Successful rotating credentials,
scope and expiry are saved together. Logout immediately blocks local use, waits
for an already-running rotation to finish and revokes its newest token before
clearing credentials; stale completion after a new authorization cannot restore
an old session. An ambiguous/lost refresh response prevents a claim of confirmed
remote revocation even when revoking the old token returns empty HTTP 200.
An optional uncertainty journal in the same atomic Keychain record is written
before rotation, survives app restart and clears together with a replacement or
local logout, including compatibility with records lacking the new field.
Network/server failures preserve stored
credentials. Documented unusable refresh-grant codes clear tokens while retaining
registration. Logout attempts discovered revocation with bounded retry/backoff,
then clears local tokens and explicitly distinguishes confirmed remote revocation
from local-only logout. Model catalog retrieval uses the root-owned client.

Tests use in-memory storage, synthetic token strings and injected HTTP responses.
They cover parser/security boundaries, discovery origin substitution, failed
identity validation or missing scopes preserving the active account, concurrent refresh sharing,
transient versus terminal refresh errors, scope/expiry gating and confirmed
logout retaining registration. Gated refresh/logout overlap tests exercise newest
token revocation and ambiguous-response status. No real credentials were accessed, browser login
was initiated, inference request was sent, or hardware was operated. A restart
fixture also verifies that a lost rotation response remains unconfirmed.
The first root macOS checkpoint compiled successfully; its gated ambiguous
rotation test exposed a late refresh error overwriting the final logout status.
Refresh/model completions now check captured account, revision, session context
and logout state before updating UI. A late model-error regression covers the
same class of race. These follow-up changes require a fresh root CI run.
Root checkpoint `920005df` subsequently passed 38 unit and two UI tests and built
the unsigned iPhone Release IPA. Its unsigned simulator screenshot displayed the
generic secure-storage-unavailable status; the underlying OSStatus was not
observed. Missing signing/Keychain entitlement is a possible explanation, not a
confirmed cause. Actual Keychain integration remains unverified. A SideStore
installation must be signed with the appropriate app provisioning/entitlements
and validated on a real device; simulator fixture tests do not establish that.

After that checkpoint, initialization recovery was corrected: explicit sign-in
and reauthorization retry the same protected-storage initialization only when it
previously failed. Successful recovery restores the existing host/registrations,
or durably saves a new host only after a successful not-found read. Failed reads
never wipe or replace saved state or enable memory-only credentials. Three
injected regressions cover saved-state recovery, new-host recovery and repeated
failure. This targeted follow-up requires a fresh root CI run.

Windows has no `swift` executable (`swift --version` fails), so this worker could
not compile or execute XCTest. Root macOS CI must supply compilation/test results.
Actual iOS system-browser-to-loopback operation, OS suspension behavior and
subscription token issuance remain **unverified on a real device**. Implementation
and injected tests do not establish platform or account eligibility.

Official references consulted:

- [Registration and sign-in](https://developers.openai.com/siwc/token-sharing-open-source/sign-in.md)
- [Accounts and sessions](https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions.md)
- [Token reference](https://developers.openai.com/siwc/token-sharing-open-source/token-reference.md)
- [Errors and recovery](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery.md)

Coordinator verification after freeze: final commit `6e9f256d7f78e61af9c2e9bc13781238569a095d`, GitHub run43855870742 passed all41 unit tests (16 runtime tests) and2 UI tests, then built and packaged the unsigned iPhone arm64 Release IPA. This supersedes the pending-CI notes above; real-device Keychain/browser/login acceptance remains unverified. See `oauth-build-report.md`.
