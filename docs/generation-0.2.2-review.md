# 0.2.2 focused source review — 2026-11-16

Reviewed the local candidate sources and tests named in the assignment against `docs/generation-0.2.2-report.md`. Candidate reference supplied by the implementer: `ab3b75440523940d9b98041f070746c28cd691c6`; this directory has no local Git metadata. No production files were changed by this review.

## Review result and resolved clarification

**No unresolved Critical or Important finding.** The initially reported P2 concerned a mismatch between the report's wording about completed message output and the deliberate acceptance of omitted message status. The implementer clarified the intended contract: JSON `object=response` plus response-level `status=completed` supplies terminal evidence; message status is optional, and an explicit string status other than `completed` is rejected. That contract is supported by the inspected code and the positive omitted-status unit fixture. It is consistent with the existing SSE path's use of a terminal `response.completed` event and accumulated text. The original P2 is resolved by this contract clarification; the implementation report should state the same rule precisely.

There is no source evidence that omitted message status represents incomplete generation after response-level completion. Generated blocks remain previews until the existing exact-code human approval and separate hardware confirmation. Requiring an additional message status would reject a deliberately supported completed-response variant without evidence that it fixes the user's observed failure.

Optional minor hardening: distinguish an absent message status from a present non-string/null value. Current conditional casting treats both alike. This is malformed-field strictness rather than a demonstrated completion bypass, and is not a release-blocking finding for the clarified scope.

## Other reviewed boundaries

- No Critical finding or confirmed account-mixing regression identified. Model catalog publication checks account, session context, revision, returned access token, and connectivity. A superseded catalog's cleanup cannot clear a newer load's loading state. Foreground and first-view restoration share the per-context/account request guard.
- The generation button and execution entry point use the same computed prerequisite reason. Missing catalog/selection, disconnected/busy authentication, incompatible provider, empty prompt, active generation, and active keyboard transfer have visible gates. Request-level validation remains separate.
- JSON requires `object=response`, top-level `status=completed`, and nonempty extracted output. Explicit message incompletion/refusal, response failure/incompletion, unrelated JSON, and HTML are rejected. JSON, SSE total bytes, SSE line/event size, and extracted text have finite bounds. `error:null` is not treated as an error dictionary.
- User-facing provider diagnostics use fixed messages and bounded character-filtered metadata. Raw provider error messages, HTML bodies, token values, and prompts are not deliberately interpolated. URL/network errors are mapped through existing fixed messages. HTTP fixture sessions intercept every request through URLProtocol, including unexpected URLs.
- OAuth validation, credential storage, rotating-grant persistence, and keyboard approval/physical confirmation paths were inspected for interactions; this patch does not remove those protections.

## Verification limits

This is a source review on Windows, not an iOS test/build result. No provider call, real account authentication, live generation, or physical Nature80 write was performed. The unit/UI suite and iPhone Release build require their pending CI results. In particular, the observed user's HTTP 200 MIME rejection does not establish that the actual body was JSON, nor that this patch fixes live generation for that account.

Coordinator verification after source review: candidate ab3b75440523940d9b98041f070746c28cd691c6 passed all51 unit tests and5 UI tests in run43874861791, then produced the iPhone arm64 Release IPA. Artifact and source checks are recorded in generation-0.2.2-report.md. The reviewer did not execute these tests, and real-account generation remains unverified.
