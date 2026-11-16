# OAuth security and code review — 2026-11-16

Review scope: `OpenAIOAuthCore.swift`, `OpenAILoopback.swift`, `OpenAIAuthManager.swift`, `ChatGPTClient.swift`, their integration in `ClientModel.swift`, `ContentView.swift`, and `Nature80ClientApp.swift`, and the three OAuth/client test files. Binding requirements: `docs/oauth-implementation-plan.md`. This is a source review of work in progress; line numbers refer to the reviewed version and may move during fixes.

## Verdict

No open Critical or Important findings from this source review. The two original Important findings below and the subsequent stale-status race were resolved in targeted re-review, most recently against `OpenAIAuthManager.swift` SHA-256 `e714c85b64dcd8d963564d108ea95b8a266722dafeb93b1be4fc122f9a90f3ef`. Core authorization and streaming boundaries are substantially aligned with the binding plan. Build/test acceptance remains separate: the coordinator reported successful compilation, 36 unit tests with one failure in ambiguous-logout status, and two passing UI tests. The status fix below is now present; its new CI result is pending. This review does not claim a passing pipeline. No real account authentication, token issuance, inference, credential-store reads, or hardware activity was performed. Test code was inspected; this reviewer did not run the macOS build or tests.

## Original Important findings — resolved

### 1. A new account without inference permission replaces the working selection

Status: resolved in targeted source re-review. `hasPermission(account)` now throws before account persistence/selection (`ios/Sources/OpenAIAuthManager.swift:498`), so an identity-valid response without required inference scopes leaves the existing account and model selection unchanged. `testValidIdentityWithoutInferenceScopesDoesNotReplaceActiveAccount` (`ios/Tests/OpenAIRuntimeTests.swift:116`) checks the thrown permission error, previous selection, stored token, account count, and continued connection. This test was inspected, not executed by the reviewer.

Original location: `ios/Sources/OpenAIAuthManager.swift:462`, especially the unconditional `persist(accounts: next, selected: account.id)` at then-line 469. The following describes the original defect and recommended correction, retained as review history.

After validating the ID token, `completeAuthorization` always saves and selects the new account. It never checks `hasPermission(account)` before doing so. If account A is active and a new account B returns a valid identity but scopes without `chatgpt.tokens.use.direct` or `resource.invoke`, B becomes selected and the model catalog is cleared. `isConnected` correctly blocks inference afterward, but the incomplete authorization has already displaced A. This violates the plan's scope validation before active selection and preservation of the previous account on an unsuccessful new connection.

Keep A selected until B has the required permission. A verified registration without inference scope can be retained separately for later reauthorization, with a clear permission message, but must not become the active inference account. Add a deterministic test with an existing selected account and an identity-valid, missing-scope token response; assert the previous selection and credentials remain usable and no model fetch uses B.

The [registration and sign-in specification](https://developers.openai.com/siwc/token-sharing-open-source/sign-in) requires validation of identity and granted plan permission; [accounts and sessions](https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions) requires completing validation before activating an account.

### 2. Sign-out can confirm revocation using a stale rotating refresh token

Status: resolved in targeted source re-review. `signOut` immediately blocks local account use, retains and awaits the outstanding refresh without canceling it, then revokes its newest result (`ios/Sources/OpenAIAuthManager.swift:368`). `refresh` permits that replacement to commit during sign-out while retaining revision/token matching checks. Any indeterminate refresh outcome prevents an old-token empty 200 from being presented as confirmed remote revocation. Tests `testLogoutWaitsForRotationAndRevokesNewestToken` and `testAmbiguousRotationCannotClaimRevocationFromOldTokenEmpty200` (`ios/Tests/OpenAIRuntimeTests.swift:144`) use a controlled refresh continuation to check immediate local blocking, delayed revocation, replacement-token selection, and accurate unconfirmed status. These tests were inspected, not executed by the reviewer. A subsequent CI failure exposed the related status-overwrite race documented below; that follow-up fix was also reviewed.

Original location: `ios/Sources/OpenAIAuthManager.swift:351` through then-line 365; related cancellation/commit checks in `refresh` and success handling in `revoke`. The following describes the original defect and recommended correction, retained as review history.

`signOut` snapshots the account, increments its revision, cancels the in-flight refresh task, and immediately revokes the snapshot's refresh token. An account's model reload can refresh without setting `isBusy`, so the UI can invoke sign-out while that refresh is in flight.

Interleaving: the token server accepts refresh token R1 and rotates to R2; before the response commits locally, sign-out cancels that refresh and submits R1 for revocation. The late refresh response is discarded by cancellation/revision checks. An already-invalid R1 can still produce the documented empty HTTP 200 revocation response, which this code reports as confirmed session revocation. The implementation has not established that the latest renewable session R2 was revoked. Whether a server additionally invalidates a token family is server behavior and cannot be assumed from an invalid-token 200 response.

Serialize sign-out with the session's outstanding refresh, prevent new use immediately, and revoke the latest resulting token when available. If cancellation or a transport failure leaves rotation indeterminate, do not claim remote revocation was confirmed; clear locally and give the existing ChatGPT Settings disconnect guidance. Add a controlled in-flight refresh/sign-out regression covering the rotated replacement and indeterminate outcome.

The [accounts and sessions specification](https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions) requires serialized rotation, use of the latest replacement, and an explicit notice if remote revocation cannot be confirmed. It also states that an invalid token can return empty HTTP 200, so status alone does not resolve this race.

## Targeted re-review: uncertainty journal

The optional `OpenAIStoredState.uncertainRefreshIDs` field remains compatible with prior records. On initialization, journal entries are bounded and required to belong to stored registrations (`ios/Sources/OpenAIAuthManager.swift:238`). `refresh` persists the uncertainty marker before sending the rotating grant (`:521`); if that journal write fails, the grant is not sent. Successful validated rotation clears the marker in the same atomic Keychain item update as replacement credentials (`:551`). A lost/malformed response or failed replacement write retains the persisted marker. Account reauthorization and local session clearing remove their marker together with the corresponding credential update, restoring the in-memory marker if persistence fails.

Sign-out reads the restored uncertainty state and cannot report confirmed revocation solely from an old token's 200 after an unresolved earlier rotation. `testRefreshUncertaintySurvivesRestartBeforeLogout` (`ios/Tests/OpenAIRuntimeTests.swift:152`) constructs a second manager over the same synthetic store and checks restored uncertainty, unconfirmed remote status, and atomic local clearing. No new Important defect was found in this journal change. This is source/test inspection; actual Keychain failures and process termination were not exercised.

## CI follow-up: stale async status — resolved in source

The coordinator's first executable run found that `testAmbiguousRotationCannotClaimRevocationFromOldTokenEmpty200` failed its status assertion even though revocation-token and credential-clearing assertions passed. A stale `accessTokenForGeneration` catch could resume after sign-out completed and overwrite the remote-revocation warning; `loadModels` had the same late-error exposure.

The follow-up captures a session-context UUID, account ID, and account revision around async token/model work. Deliberate login, cancellation, selection, and logout reset the context. `isCurrentContext` also checks `!signingOut` (`ios/Sources/OpenAIAuthManager.swift:679`). Token completion/error and model success/error now gate UI publication on that context (`:338`, `:343`, `:355`, `:361`); terminal refresh updates publish only for their originating context. Rotation persistence remains permitted during sign-out so the newest token can still be revoked. This addresses both a completion during logout and a stale completion after the sign-out flag has cleared.

The original overlap regression remains in place. `testLateModelErrorDoesNotOverwriteCompletedLogoutStatus` (`ios/Tests/OpenAIRuntimeTests.swift:175`) additionally holds a model request until logout completes, releases a synthetic network error, and checks that logout status, empty models, and disconnected state remain intact. No further Important issue was found in targeted inspection. Updated CI execution remains pending.

## Reviewed security properties

- Fresh random state, nonce, and PKCE verifier; S256; exact IPv4 loopback scheme/host/path/port; issued client ID reuse and returning-account subject binding.
- RS256 verification against discovered OpenAI JWKS before publishing identity, with issuer, audience/authorized party, expiration, issued-at, not-before, nonce, subject, algorithm, key-use, and size checks. JWT-supplied URLs are unused.
- Loopback is bound to `127.0.0.1`, accepts bodyless GET requests for the exact authority/path, bounds headers/query/connections, rejects duplicate query/header names and malformed encoding, and times out connections. Wrong-state traffic does not terminate the entire attempt. State-validated provider denial reaches core error handling without exchanging a code.
- Keychain uses one atomic, nonsynchronizing, device-only protected item. Access/refresh credentials are sent in HTTPS headers or form bodies; retained ID-token hints go only to the fixed OpenAI authorization endpoint. Reviewed source contains no token logging or relay/firmware credential forwarding.
- Auth/inference networking is ephemeral with cookies, cache, credential storage, and redirects disabled. Discovery and all credential-bearing origins are restricted to OpenAI HTTPS hosts.
- Refresh is shared per account under ordinary concurrent calls and commits rotating credentials together. Transient failures retain credentials; terminal grants clear session secrets while retaining the registration mapping.
- Responses uses the public endpoint, `store=false`, `stream=true`, and account-specific model slugs. Partial, failed, refused, incomplete, or interrupted streams cannot reach the production response consumer without successful terminal completion.
- UI account changes explicitly invalidate approval; new authentication remains separate through identity validation. Demo previews remain blocked from approval/transmission, and BLE stop handling remains separate from browser presentation.
- Claude subscription OAuth is accurately unavailable under the [official authentication policy](https://code.claude.com/docs/en/legal-and-compliance#authentication-and-credential-use); the code does not collect or simulate Claude.ai credentials.

## Verification boundaries and remaining acceptance work

The deterministic tests cover PKCE vectors, signature/claim rejection, callback substitution, malformed loopback requests, identity failure preservation, concurrent refresh, transient/terminal refresh behavior, catalog parsing, request shape, fenced output, and terminal stream completion. Regression tests for both original findings, restart uncertainty, and late model errors are now present and have been inspected. Obtain a passing updated macOS compile/unit/UI pipeline before claiming executable verification succeeds.

Actual iPhone browser-to-loopback feasibility remains explicitly unverified: this uses `ASWebAuthenticationSession` with a nil callback scheme plus `NWListener`, and cancels authorization on real backgrounding. A simulator/unit pass cannot establish that the production iPhone browser reaches the listener while preserving app lifecycle. This is an acceptance-test gap, not a demonstrated defect. User-interactive login must separately verify initial registration, denial/cancellation, returning authorization, refresh, account/workspace separation, model discovery, first completed inference, and confirmed/unconfirmed sign-out reporting. No review claim here implies a real account successfully logged in.
