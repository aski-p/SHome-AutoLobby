# Subscription OAuth integration — 2026-11-16

User explicitly requests subscription-account OAuth, not API-key entry.
Official OpenAI OSS/local-app SIWC flow supports dynamic client registration,
HTTP127.0.0.1 loopback, PKCE, ID-token/JWKS validation and Responses streaming.
Official Claude policy does not permit Claude.ai login in a custom third-party
app. Implement GPT OAuth; display Claude limitation accurately. Keep existing
approved relay mode optional, without claiming it is subscription OAuth.

## Binding interfaces

Independent files, shared contracts, no hardware writes or real login during tests.

Core (`OpenAIOAuthCore.swift`):
- `OpenAIAccount: Codable, Identifiable`: `clientID`, `subject` (String), `email`
  (String?), `idToken`, `accessToken`, `refreshToken` (String?), `scopes` ([String]),
  `expiresAt` (Date), `earliestRefreshAt` (Date?). `id` computed from clientID+subject.
- `OpenAIPendingAuthorization.make(hostID:String, redirectURI:String,
  account:OpenAIAccount?) throws -> Self`; fields `state,nonce,verifier,hostID,
  redirectURI` String, `expectedClientID,expectedSubject` String?;
  `authorizationURL() throws -> URL`, `validateCallback(URL) throws -> OpenAICallback`.
- `OpenAICallback { code:String, clientID:String }`.
- `OpenAIIDTokenValidator.validate(token:String,jwks:Data,clientID:String,
  nonce:String?,expectedSubject:String?,now:Date) throws -> OpenAIIdentity`
  (`subject:String,email:String?`). Validate RS256 signature, kid, issuer,
  audience, expiry/not-before, nonce and expected subject. Bounded DER/JWT parsing.
- Optional stored account hint: implementation may retain ID-token/login hints
  within pending authorization; never log them or put access/refresh in URLs.

Runtime (`OpenAIAuthManager.swift`, `OpenAILoopback.swift`):
- `@MainActor final class OpenAIAuthManager: ObservableObject` publishes
  `accounts:[OpenAIAccount]`, `selectedAccountID:String?`, `status:String`,
  `isBusy:Bool`, `models:[ChatGPTModel]`, `selectedModel:String`.
- `var selectedAccount:OpenAIAccount?`, `var isConnected:Bool` (validated session
  with required inference scopes; no expired token without renew).
- `func signIn()`, `func reauthorizeSelected()`, `func cancelSignIn()`,
  `func selectAccount(_ id:String)`, `func signOut()`; UI actions own async tasks.
- `func accessTokenForGeneration() async throws -> String` refreshes serialized,
  stores rotating tokens atomically, keeps credentials on transient failures.
- `func loadModels() async` fetches catalog through `ChatGPTClient.listModels`.
- `struct ChatGPTModel: Decodable, Identifiable {slug, displayName:String;
  id=slug}` provided by root ChatGPTClient module; server keys slug/display_name.
- `enum OpenAIHTTP {static func session()->URLSession;
  static func data(for:URLRequest,limit:Int) async throws -> (Data,HTTPURLResponse)}`
  ephemeral, bounded, no redirects/no cache/no cookies/no logs; provided runtime.
- Session records and stable host ID in device-only Keychain. Preserve per-account
  client IDs; no credential transfer to relay, firmware or logs.

Inference/UI (`ChatGPTClient.swift`, existing views/model):
- `ChatGPTClient.listModels(accessToken:String) async throws -> [ChatGPTModel]`.
- `ChatGPTClient.generate(accessToken:String,model:String,prompt:String,
  language:String) async throws -> GenerationResponse` official Responses,
  store=false/stream=true/input array, no unsupported max_output_tokens.
- Required scopes include chatgpt.tokens.use.direct and resource.invoke.
- No generated code accepted until terminal response.completed. Existing approval,
  demo blocking, BLE and typing semantics unchanged.
- Korean account picker, official browser button, scope/account status, model
  picker and disconnect; Claude restriction explained. System browser stays
  separate from BLE cancellation. Actual user login requires user interaction.

## Tasks and verification

1. Core and deterministic security tests (independent worker).
2. Loopback/browser/Keychain/refresh manager (independent worker, contract above).
3. Streaming/client/UI integration and tests (root).
4. Fresh security review; GitHub macOS compile + unit/UI tests + unsigned IPA.
5. Report mock vs real tests. Do not claim actual OAuth token issuance without
   user sign-in, or claim Claude subscription login implemented.

Sources (fetched 2026-11-16):
- https://developers.openai.com/siwc/token-sharing-open-source/sign-in
- https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions
- https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference
- https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations
- https://code.claude.com/docs/en/legal-and-compliance#authentication-and-credential-use
