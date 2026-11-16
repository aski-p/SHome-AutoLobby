import Foundation
import Combine
import Security
import AuthenticationServices
import UIKit

enum OpenAIAuthError: LocalizedError {
    case invalidCallback, listenerUnavailable, timedOut, invalidResponse, untrustedDiscovery
    case storage, notConnected, missingPermission, refreshDeferred, accountChanged, terminalGrant, invalidClient
    case network, browserUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidCallback: return "로그인 콜백을 확인하지 못했습니다. 다시 시도해 주세요."
        case .listenerUnavailable: return "안전한 로컬 로그인 수신기를 시작하지 못했습니다."
        case .timedOut: return "로그인 대기 시간이 지났습니다. 앱을 열어 두고 다시 시도해 주세요."
        case .invalidResponse: return "OpenAI 로그인 응답을 안전하게 확인하지 못했습니다."
        case .untrustedDiscovery: return "OpenAI 인증 서버 정보를 확인하지 못했습니다."
        case .storage: return "기기의 보안 저장소를 사용할 수 없습니다. 기기 잠금을 해제한 뒤 다시 시도해 주세요."
        case .notConnected: return "ChatGPT 계정으로 다시 로그인해 주세요."
        case .missingPermission: return "ChatGPT 구독 사용 권한이 없습니다. 계정의 권한을 다시 허용해 주세요."
        case .refreshDeferred: return "아직 토큰을 갱신할 수 없습니다. 잠시 후 다시 시도해 주세요."
        case .accountChanged: return "선택한 ChatGPT 계정이 변경되었습니다. 다시 시도해 주세요."
        case .terminalGrant: return "ChatGPT 세션이 만료되거나 해제되었습니다. 저장된 계정으로 다시 로그인해 주세요."
        case .invalidClient: return "ChatGPT 앱 등록을 확인하지 못했습니다. 계정 등록 설정을 확인해 주세요."
        case .network: return "OpenAI 인증 서버에 연결하지 못했습니다. 저장된 계정은 유지됩니다."
        case .browserUnavailable: return "공식 로그인 창을 열지 못했습니다. 앱을 화면에 열어 두고 다시 시도해 주세요."
        }
    }
}

/// An ephemeral session also used by the Responses client. Never follows a
/// redirect with a bearer token or token-exchange form body.
enum OpenAIHTTP {
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    static func data(for request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) {
        guard limit > 0, limit <= 8_388_608 else { throw OpenAIAuthError.invalidResponse }
        let session = session()
        defer { session.invalidateAndCancel() }
        let (bytes, rawResponse) = try await session.bytes(for: request)
        guard let response = rawResponse as? HTTPURLResponse,
              response.expectedContentLength <= Int64(limit) else { throw OpenAIAuthError.invalidResponse }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw OpenAIAuthError.invalidResponse }
            data.append(byte)
        }
        return (data, response)
    }
}

struct OpenAIStoredState: Codable {
    var hostID: String
    var accounts: [OpenAIAccount]
    var selectedAccountID: String?
    // Optional for compatibility with records written before refresh journaling.
    var uncertainRefreshIDs: [String]? = nil
}

protocol OpenAICredentialStore {
    func read() throws -> OpenAIStoredState?
    func write(_ state: OpenAIStoredState) throws
}

/// One device-only Keychain item makes account selection and rotating token-set
/// replacement atomic. No tokens, account identity, or host ID enter defaults.
struct OpenAIKeychainStore: OpenAICredentialStore {
    private let service = "org.nature80.openai.oauth.v1"
    private let account = "host-and-registrations"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false]
    }

    func read() throws -> OpenAIStoredState? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, data.count <= 1_048_576 else {
            throw OpenAIAuthError.storage
        }
        do { return try JSONDecoder().decode(OpenAIStoredState.self, from: data) }
        catch { throw OpenAIAuthError.storage }
    }

    func write(_ state: OpenAIStoredState) throws {
        let data: Data
        do { data = try JSONEncoder().encode(state) } catch { throw OpenAIAuthError.storage }
        guard data.count <= 1_048_576 else { throw OpenAIAuthError.storage }
        let attributes: [String: Any] = [kSecValueData as String: data,
                                       kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            attributes.forEach { item[$0.key] = $0.value }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw OpenAIAuthError.storage }
    }
}

struct OpenAIDiscovery: Decodable {
    var issuer: String
    var authorizationEndpoint: String
    var tokenEndpoint: String
    var jwksURI: String
    var revocationEndpoint: String?
    enum CodingKeys: String, CodingKey {
        case issuer, authorizationEndpoint = "authorization_endpoint", tokenEndpoint = "token_endpoint"
        case jwksURI = "jwks_uri", revocationEndpoint = "revocation_endpoint"
    }

    func validated() throws -> Self {
        guard issuer == "https://auth.openai.com",
              authorizationEndpoint == "https://auth.openai.com/api/accounts/authorize",
              tokenEndpoint == "https://auth.openai.com/api/accounts/oauth/token" else {
            throw OpenAIAuthError.untrustedDiscovery
        }
        for endpoint in [jwksURI, revocationEndpoint].compactMap({ $0 }) {
            guard let url = URLComponents(string: endpoint), url.scheme == "https", url.host == "auth.openai.com",
                  url.port == nil || url.port == 443, url.user == nil, url.password == nil,
                  url.fragment == nil, url.query == nil, !url.path.isEmpty else {
                throw OpenAIAuthError.untrustedDiscovery
            }
        }
        return self
    }
}

struct OpenAIRuntimeDependencies {
    var request: (URLRequest, Int) async throws -> (Data, HTTPURLResponse) = { request, limit in
        try await OpenAIHTTP.data(for: request, limit: limit)
    }
    var validateIdentity: (String, Data, String, String?, String?, Date) throws -> OpenAIIdentity = {
        try OpenAIIDTokenValidator.validate(token: $0, jwks: $1, clientID: $2, nonce: $3, expectedSubject: $4, now: $5)
    }
    var fetchModels: (String) async throws -> [ChatGPTModel] = { try await ChatGPTClient.listModels(accessToken: $0) }
    var now: () -> Date = Date.init
}

private struct OpenAITokenResponse: Decodable {
    var accessToken: String
    var refreshToken: String?
    var idToken: String?
    var tokenType: String
    var expiresIn: Double
    var scope: String?
    var earliestRefreshAt: Date?
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token", idToken = "id_token"
        case tokenType = "token_type", expiresIn = "expires_in", scope, earliestRefreshAt = "earliest_refresh_at"
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try values.decode(String.self, forKey: .accessToken)
        refreshToken = try values.decodeIfPresent(String.self, forKey: .refreshToken)
        idToken = try values.decodeIfPresent(String.self, forKey: .idToken)
        tokenType = try values.decode(String.self, forKey: .tokenType)
        expiresIn = try values.decode(Double.self, forKey: .expiresIn)
        scope = try values.decodeIfPresent(String.self, forKey: .scope)
        if let seconds = try? values.decode(Double.self, forKey: .earliestRefreshAt), seconds.isFinite, seconds > 0 {
            earliestRefreshAt = Date(timeIntervalSince1970: seconds)
        } else if let value = try values.decodeIfPresent(String.self, forKey: .earliestRefreshAt) {
            guard let date = ISO8601DateFormatter().date(from: value) else { throw OpenAIAuthError.invalidResponse }
            earliestRefreshAt = date
        }
        guard tokenType.lowercased() == "bearer", !accessToken.isEmpty, accessToken.utf8.count <= 65_536,
              !accessToken.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              expiresIn.isFinite, expiresIn > 0, expiresIn <= 86_400,
              (scope?.utf8.count ?? 0) <= 8_192,
              (idToken?.utf8.count ?? 0) <= 65_536,
              (refreshToken?.utf8.count ?? 0) <= 65_536 else { throw OpenAIAuthError.invalidResponse }
    }
    var scopes: [String] { Array(Set((scope ?? "").split(whereSeparator: { $0.isWhitespace }).map(String.init))).sorted() }
}

@MainActor final class OpenAIAuthManager: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var accounts: [OpenAIAccount] = []
    @Published private(set) var selectedAccountID: String?
    @Published private(set) var status = "ChatGPT 계정으로 로그인해 주세요."
    @Published private(set) var isBusy = false
    @Published private(set) var models: [ChatGPTModel] = []
    @Published var selectedModel = ""
    @Published private(set) var isLoadingModels = false

    private let store: OpenAICredentialStore
    private let dependencies: OpenAIRuntimeDependencies
    private var hostID = ""
    private var initializationFailed = false
    private var discovery: OpenAIDiscovery?
    private var authorizationTask: Task<Void, Never>?
    private var authorizationID: UUID?
    private var callbackCaptured = false
    private var loopback: OpenAILoopback?
    private var browser: ASWebAuthenticationSession?
    private var refreshTasks: [String: Task<OpenAIAccount, Error>] = [:]
    // A lost/malformed refresh response may already have rotated on the server.
    // An empty-200 revocation of the old token cannot prove that session ended.
    private var uncertainRefreshes = Set<String>()
    private var revisions: [String: Int] = [:]
    private var sessionContext = UUID()
    private var signingOut = Set<String>()
    private var backgroundObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?
    private var modelLoadID: UUID?
    private var modelLoadContext: UUID?
    private var modelLoadAccountID: String?

    init(store: OpenAICredentialStore = OpenAIKeychainStore(), dependencies: OpenAIRuntimeDependencies = .init()) {
        self.store = store
        self.dependencies = dependencies
        super.init()
        initializeStorage()
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard self?.authorizationID != nil else { return }
                self?.cancelSignIn()
                self?.status = "로그인하는 동안 앱을 화면에 열어 두세요. 다시 로그인해 주세요."
            }
        }
        foregroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.restoreModelsIfNeeded() }
        }
    }

    private func initializeStorage() {
        do {
            let restored: OpenAIStoredState
            if let saved = try store.read() {
                guard !saved.hostID.isEmpty, saved.hostID.utf8.count <= 256,
                      saved.accounts.count <= 64, Set(saved.accounts.map(\.id)).count == saved.accounts.count else {
                    throw OpenAIAuthError.storage
                }
                let uncertain = saved.uncertainRefreshIDs ?? []
                guard uncertain.count <= 64, Set(uncertain).isSubset(of: Set(saved.accounts.map(\.id))) else {
                    throw OpenAIAuthError.storage
                }
                restored = saved
            } else {
                restored = .init(hostID: "urn:uuid:" + UUID().uuidString.lowercased(), accounts: [], selectedAccountID: nil)
                try store.write(restored)
            }
            // Publish only after the entire record was read/validated or the
            // new stable host was durably saved. Failed reads never become nil.
            hostID = restored.hostID
            accounts = restored.accounts
            uncertainRefreshes = Set(restored.uncertainRefreshIDs ?? [])
            selectedAccountID = restored.accounts.contains(where: { $0.id == restored.selectedAccountID }) ? restored.selectedAccountID : nil
            initializationFailed = false
            updateSessionStatus()
        } catch {
            initializationFailed = true
            status = OpenAIAuthError.storage.localizedDescription
        }
    }

    /// Internal so tests can exercise recovery without opening a browser.
    @discardableResult func retryStorageInitialization() -> Bool {
        if initializationFailed { initializeStorage() }
        return !initializationFailed
    }

    deinit {
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
        if let foregroundObserver { NotificationCenter.default.removeObserver(foregroundObserver) }
    }

    var selectedAccount: OpenAIAccount? { accounts.first { $0.id == selectedAccountID } }
    var isConnected: Bool {
        guard !initializationFailed, let account = selectedAccount, !signingOut.contains(account.id),
              hasPermission(account) else { return false }
        return (!account.accessToken.isEmpty && account.expiresAt > dependencies.now()) || !(account.refreshToken ?? "").isEmpty
    }

    func signIn() {
        guard !isBusy, retryStorageInitialization() else { return }
        beginAuthorization(account: nil)
    }
    func reauthorizeSelected() {
        guard !isBusy, retryStorageInitialization() else { return }
        guard let account = selectedAccount else { signIn(); return }
        beginAuthorization(account: account)
    }

    func cancelSignIn() {
        guard authorizationID != nil || authorizationTask != nil || loopback != nil || browser != nil else { return }
        sessionContext = UUID()
        authorizationID = nil
        authorizationTask?.cancel()
        authorizationTask = nil
        loopback?.close()
        loopback = nil
        browser?.cancel()
        browser = nil
        isBusy = false
        status = "로그인을 취소했습니다. 기존 계정은 유지됩니다."
    }

    func selectAccount(_ id: String) {
        guard !isBusy, accounts.contains(where: { $0.id == id }), !signingOut.contains(id) else { return }
        do {
            try persist(accounts: accounts, selected: id)
            sessionContext = UUID()
            models = []
            selectedModel = ""
            updateSessionStatus()
            if isConnected { Task { await loadModels() } }
        } catch { status = message(error) }
    }

    func accessTokenForGeneration() async throws -> String {
        guard !initializationFailed, let account = selectedAccount, !signingOut.contains(account.id) else {
            throw OpenAIAuthError.notConnected
        }
        guard hasPermission(account) else { throw OpenAIAuthError.missingPermission }
        let context = sessionContext
        let revision = revisions[account.id, default: 0]
        let now = dependencies.now()
        let valid = !account.accessToken.isEmpty && account.expiresAt > now
        if valid, account.expiresAt.timeIntervalSince(now) > 60 { return account.accessToken }
        if let earliest = account.earliestRefreshAt, earliest > now {
            if valid { return account.accessToken }
            throw OpenAIAuthError.refreshDeferred
        }
        guard !(account.refreshToken ?? "").isEmpty else {
            if valid { return account.accessToken }
            throw OpenAIAuthError.notConnected
        }
        let task: Task<OpenAIAccount, Error>
        let ownsTask: Bool
        if let existing = refreshTasks[account.id] {
            task = existing
            ownsTask = false
        } else {
            task = Task { @MainActor in try await self.refresh(account, revision: revision, context: context) }
            refreshTasks[account.id] = task
            ownsTask = true
        }
        defer { if ownsTask { refreshTasks[account.id] = nil } }
        do {
            let refreshed = try await task.value
            try Task.checkCancellation()
            guard isCurrentContext(context, accountID: account.id, revision: revision),
                  selectedAccount?.accessToken == refreshed.accessToken else { throw OpenAIAuthError.accountChanged }
            guard hasPermission(refreshed) else { throw OpenAIAuthError.missingPermission }
            return refreshed.accessToken
        } catch {
            if isCurrentContext(context, accountID: account.id, revision: revision) { status = message(error) }
            throw error
        }
    }

    func restoreModelsIfNeeded() async {
        guard isConnected, !isBusy else { return }
        if !models.isEmpty {
            if !models.contains(where: { $0.slug == selectedModel }) { selectedModel = models.first?.slug ?? "" }
            return
        }
        await loadModels()
    }

    func loadModels() async {
        let context = sessionContext
        let accountID = selectedAccountID
        let revision = accountID.map { revisions[$0, default: 0] }
        // Foreground restoration and the view's first task can arrive together.
        // A different account/context may replace an older in-flight catalog.
        guard !(isLoadingModels && modelLoadContext == context && modelLoadAccountID == accountID) else { return }
        let loadID = UUID()
        modelLoadID = loadID
        modelLoadContext = context
        modelLoadAccountID = accountID
        isLoadingModels = true
        defer {
            if modelLoadID == loadID {
                isLoadingModels = false
                modelLoadID = nil
                modelLoadContext = nil
                modelLoadAccountID = nil
            }
        }
        do {
            let token = try await accessTokenForGeneration()
            let catalog = try await dependencies.fetchModels(token)
            guard isCurrentContext(context, accountID: accountID, revision: revision),
                  selectedAccount?.accessToken == token, isConnected else { return }
            models = catalog
            if !catalog.contains(where: { $0.slug == selectedModel }) { selectedModel = catalog.first?.slug ?? "" }
            status = "ChatGPT 계정이 연결되었습니다. 사용할 모델을 선택해 주세요."
        } catch {
            guard isCurrentContext(context, accountID: accountID, revision: revision) else { return }
            models = []
            selectedModel = ""
            status = message(error)
        }
    }

    func signOut() {
        guard let account = selectedAccount, !signingOut.contains(account.id) else { return }
        cancelSignIn()
        sessionContext = UUID()
        signingOut.insert(account.id)
        let runningRefresh = refreshTasks[account.id]
        models = []
        selectedModel = ""
        isBusy = true
        status = "ChatGPT 세션 연결을 해제하고 있습니다."
        Task { @MainActor in
            var newest = account
            var ambiguous = uncertainRefreshes.contains(account.id)
            if let runningRefresh {
                do {
                    // Do not cancel a possibly consumed rotating grant. It may
                    // persist its replacement, but local use is already blocked.
                    newest = try await runningRefresh.value
                    ambiguous = false
                } catch { ambiguous = true }
            }
            revisions[account.id, default: 0] += 1
            refreshTasks.removeValue(forKey: account.id)
            let revocationConfirmed = await revoke(newest)
            let revoked = revocationConfirmed && !ambiguous
            do {
                try clearSession(accountID: account.id)
                status = revoked ? "ChatGPT 세션을 해제했습니다. 계정 등록은 유지됩니다." :
                    "기기에서 로그아웃했습니다. 서버의 세션 해제는 확인하지 못했습니다. ChatGPT 설정에서 앱 연결을 해제할 수 있습니다."
            } catch {
                // Stop local use even when protected storage is unavailable.
                clearSessionInMemory(accountID: account.id)
                status = "기기에서 사용을 중지했지만 보안 저장소 삭제를 확인하지 못했습니다. 기기 잠금을 해제하고 다시 로그아웃해 주세요."
            }
            signingOut.remove(account.id)
            uncertainRefreshes.remove(account.id)
            isBusy = false
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }

    private func beginAuthorization(account: OpenAIAccount?) {
        guard !isBusy else { return }
        guard !initializationFailed else { status = OpenAIAuthError.storage.localizedDescription; return }
        guard UIApplication.shared.applicationState == .active else { status = OpenAIAuthError.browserUnavailable.localizedDescription; return }
        let attempt = UUID()
        sessionContext = UUID()
        authorizationID = attempt
        callbackCaptured = false
        isBusy = true
        status = "공식 ChatGPT 로그인 창을 준비하고 있습니다. 앱을 열어 두세요."
        authorizationTask = Task { @MainActor in
            let receiver = OpenAILoopback()
            loopback = receiver
            defer {
                receiver.close()
                if authorizationID == attempt {
                    authorizationID = nil
                    browser?.cancel()
                    browser = nil
                    loopback = nil
                    authorizationTask = nil
                    isBusy = false
                }
            }
            do {
                let redirect = try await receiver.start()
                try requireAttempt(attempt)
                let pending = try OpenAIPendingAuthorization.make(hostID: hostID, redirectURI: redirect.absoluteString, account: account)
                receiver.arm { [weak self] url in
                    // State must be valid even for OAuth error callbacks. Full
                    // code/client/identity validation still precedes exchange.
                    let states = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "state" }
                    guard states?.count == 1, states?.first?.value == pending.state else { throw OpenAIAuthError.invalidCallback }
                    guard let self, self.authorizationID == attempt else { throw CancellationError() }
                    self.callbackCaptured = true
                }
                let session = ASWebAuthenticationSession(url: try pending.authorizationURL(), callbackURLScheme: nil) { [weak self, weak receiver] _, _ in
                    Task { @MainActor in
                        guard let self, self.authorizationID == attempt, !self.callbackCaptured else { return }
                        receiver?.close(error: CancellationError())
                    }
                }
                session.presentationContextProvider = self
                session.prefersEphemeralWebBrowserSession = true
                browser = session
                guard session.start() else { throw OpenAIAuthError.browserUnavailable }
                status = "공식 창에서 로그인을 완료해 주세요. 앱을 화면에 열어 두세요."
                let callbackURL = try await receiver.callback()
                try requireAttempt(attempt)
                callbackCaptured = true
                // callbackURLScheme:nil leaves the HTTP callback to our local
                // listener. Cancel the browser only after valid state arrived.
                session.cancel()
                browser = nil
                let callback = try pending.validateCallback(callbackURL)
                receiver.close()
                try await completeAuthorization(pending: pending, callback: callback, attempt: attempt)
                try requireAttempt(attempt)
                await loadModels()
            } catch {
                if authorizationID == attempt { status = message(error) }
            }
        }
    }

    /// Kept internal for deterministic validation/storage tests. A live flow
    /// supplies an attempt ID so cancellation cannot commit a late response.
    func completeAuthorization(pending: OpenAIPendingAuthorization, callback: OpenAICallback, attempt: UUID? = nil) async throws {
        let configuration = try await getDiscovery()
        if let attempt { try requireAttempt(attempt) }
        let response = try await tokenRequest(endpoint: configuration.tokenEndpoint, fields: [
            "grant_type": "authorization_code", "client_id": callback.clientID, "code": callback.code,
            "code_verifier": pending.verifier, "redirect_uri": pending.redirectURI, "resource": "https://api.openai.com/v1"
        ])
        let receivedAt = dependencies.now()
        guard let idToken = response.idToken, !idToken.isEmpty else { throw OpenAIAuthError.invalidResponse }
        let jwks = try await getJWKS(configuration)
        let identity = try dependencies.validateIdentity(idToken, jwks, callback.clientID, pending.nonce, pending.expectedSubject, dependencies.now())
        try Task.checkCancellation()
        if let attempt { try requireAttempt(attempt) }
        let account = OpenAIAccount(clientID: callback.clientID, subject: identity.subject, email: identity.email,
                                    idToken: idToken, accessToken: response.accessToken, refreshToken: response.refreshToken,
                                    scopes: response.scopes, expiresAt: receivedAt.addingTimeInterval(response.expiresIn),
                                    earliestRefreshAt: response.earliestRefreshAt)
        guard hasPermission(account) else { throw OpenAIAuthError.missingPermission }
        var next = accounts
        if let index = next.firstIndex(where: { $0.id == account.id }) { next[index] = account }
        else { guard next.count < 64 else { throw OpenAIAuthError.storage }; next.append(account) }
        let wasUncertain = uncertainRefreshes.remove(account.id) != nil
        do { try persist(accounts: next, selected: account.id) }
        catch {
            if wasUncertain { uncertainRefreshes.insert(account.id) }
            throw error
        }
        revisions[account.id, default: 0] += 1
        sessionContext = UUID()
        refreshTasks.removeValue(forKey: account.id)?.cancel()
        models = []
        selectedModel = ""
        updateSessionStatus()
    }

    private func refresh(_ account: OpenAIAccount, revision: Int, context: UUID) async throws -> OpenAIAccount {
        do {
            let configuration = try await getDiscovery()
            // Journal before sending a rotating grant. A process exit or lost
            // response must remain distinguishable after the next app launch.
            let newlyUncertain = uncertainRefreshes.insert(account.id).inserted
            do { try persist(accounts: accounts, selected: selectedAccountID) }
            catch {
                if newlyUncertain { uncertainRefreshes.remove(account.id) }
                throw error
            }
            let response = try await tokenRequest(endpoint: configuration.tokenEndpoint, fields: [
                "grant_type": "refresh_token", "client_id": account.clientID,
                "refresh_token": account.refreshToken ?? "", "resource": "https://api.openai.com/v1"
            ])
            let receivedAt = dependencies.now()
            guard let replacement = response.refreshToken, !replacement.isEmpty else { throw OpenAIAuthError.invalidResponse }
            var updated = account
            if let idToken = response.idToken {
                let jwks = try await getJWKS(configuration)
                let identity = try dependencies.validateIdentity(idToken, jwks, account.clientID, nil, account.subject, dependencies.now())
                updated.idToken = idToken
                updated.email = identity.email ?? account.email
            }
            try Task.checkCancellation()
            guard revisions[account.id, default: 0] == revision,
                  let index = accounts.firstIndex(where: { $0.id == account.id }),
                  accounts[index].refreshToken == account.refreshToken else { throw OpenAIAuthError.accountChanged }
            updated.accessToken = response.accessToken
            updated.refreshToken = replacement
            updated.scopes = response.scope == nil ? account.scopes : response.scopes
            updated.expiresAt = receivedAt.addingTimeInterval(response.expiresIn)
            updated.earliestRefreshAt = response.earliestRefreshAt
            var next = accounts
            next[index] = updated
            uncertainRefreshes.remove(account.id)
            do { try persist(accounts: next, selected: selectedAccountID) }
            catch {
                uncertainRefreshes.insert(account.id)
                throw error
            }
            return updated
        } catch {
            if case OpenAIAuthError.terminalGrant = error,
               revisions[account.id, default: 0] == revision, !signingOut.contains(account.id) {
                do { try clearSession(accountID: account.id) }
                catch { clearSessionInMemory(accountID: account.id) }
                revisions[account.id, default: 0] += 1
                if sessionContext == context, selectedAccountID == account.id {
                    status = OpenAIAuthError.terminalGrant.localizedDescription
                }
            }
            throw error
        }
    }

    private func getDiscovery() async throws -> OpenAIDiscovery {
        if let discovery { return discovery }
        var request = URLRequest(url: URL(string: "https://auth.openai.com/.well-known/openid-configuration")!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await dependencies.request(request, 131_072)
        guard response.statusCode == 200, data.count <= 131_072 else { throw OpenAIAuthError.network }
        let result: OpenAIDiscovery
        do { result = try JSONDecoder().decode(OpenAIDiscovery.self, from: data).validated() }
        catch { throw OpenAIAuthError.untrustedDiscovery }
        discovery = result
        return result
    }

    private func getJWKS(_ configuration: OpenAIDiscovery) async throws -> Data {
        _ = try configuration.validated()
        var request = URLRequest(url: URL(string: configuration.jwksURI)!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await dependencies.request(request, 262_144)
        guard response.statusCode == 200, data.count <= 262_144 else { throw OpenAIAuthError.network }
        return data
    }

    private func tokenRequest(endpoint: String, fields: [String: String]) async throws -> OpenAITokenResponse {
        let request = Self.formRequest(endpoint: endpoint, fields: fields)
        let (data, response) = try await dependencies.request(request, 262_144)
        guard data.count <= 262_144 else { throw OpenAIAuthError.invalidResponse }
        guard response.statusCode == 200 else {
            let error = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let code = error?["error"] as? String
            let terminal: Set<String> = ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"]
            if let code, terminal.contains(code), (400...499).contains(response.statusCode) { throw OpenAIAuthError.terminalGrant }
            if code == "invalid_client", (400...499).contains(response.statusCode) { throw OpenAIAuthError.invalidClient }
            throw OpenAIAuthError.network
        }
        do { return try JSONDecoder().decode(OpenAITokenResponse.self, from: data) }
        catch { throw OpenAIAuthError.invalidResponse }
    }

    private func revoke(_ account: OpenAIAccount) async -> Bool {
        guard let refreshToken = account.refreshToken, !refreshToken.isEmpty else { return false }
        do {
            guard let endpoint = (try await getDiscovery()).revocationEndpoint else { return false }
            let request = Self.formRequest(endpoint: endpoint, fields: ["token": refreshToken, "token_type_hint": "refresh_token", "client_id": account.clientID])
            for attempt in 0..<3 {
                do {
                    let (data, response) = try await dependencies.request(request, 16_384)
                    if response.statusCode == 200, data.isEmpty { return true }
                    if response.statusCode < 500 { return false }
                } catch { if Task.isCancelled { return false } }
                if attempt < 2 { try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 500_000_000) }
            }
        } catch { }
        return false
    }

    private static func formRequest(endpoint: String, fields: [String: String]) -> URLRequest {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let body = fields.sorted(by: { $0.key < $1.key }).map {
            ($0.key.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") + "=" +
            ($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
        var request = URLRequest(url: URL(string: endpoint)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(body.utf8)
        return request
    }

    private func persist(accounts: [OpenAIAccount], selected: String?) throws {
        try store.write(.init(hostID: hostID, accounts: accounts, selectedAccountID: selected,
                              uncertainRefreshIDs: uncertainRefreshes.isEmpty ? nil : uncertainRefreshes.sorted()))
        self.accounts = accounts
        selectedAccountID = selected
    }

    private func cleared(_ account: OpenAIAccount) -> OpenAIAccount {
        var account = account
        account.idToken = ""
        account.accessToken = ""
        account.refreshToken = nil
        account.scopes = []
        account.expiresAt = .distantPast
        account.earliestRefreshAt = nil
        return account
    }

    private func clearSession(accountID: String) throws {
        let wasUncertain = uncertainRefreshes.remove(accountID) != nil
        do { try persist(accounts: accounts.map { $0.id == accountID ? cleared($0) : $0 }, selected: selectedAccountID) }
        catch {
            if wasUncertain { uncertainRefreshes.insert(accountID) }
            throw error
        }
        if selectedAccountID == accountID { models = []; selectedModel = "" }
    }

    private func clearSessionInMemory(accountID: String) {
        uncertainRefreshes.remove(accountID)
        accounts = accounts.map { $0.id == accountID ? cleared($0) : $0 }
        if selectedAccountID == accountID { models = []; selectedModel = "" }
    }

    private func hasPermission(_ account: OpenAIAccount) -> Bool {
        Set(["chatgpt.tokens.use.direct", "resource.invoke"]).isSubset(of: Set(account.scopes))
    }

    private func isCurrentContext(_ context: UUID, accountID: String?, revision: Int?) -> Bool {
        guard context == sessionContext, selectedAccountID == accountID else { return false }
        guard let accountID else { return true }
        return !signingOut.contains(accountID) && revision == revisions[accountID, default: 0]
    }

    private func updateSessionStatus() {
        guard let account = selectedAccount else { status = "ChatGPT 계정으로 로그인해 주세요."; return }
        if account.accessToken.isEmpty && (account.refreshToken ?? "").isEmpty {
            status = "계정 등록이 저장되어 있습니다. 같은 계정으로 다시 로그인해 주세요."
        } else if !hasPermission(account) {
            status = "계정은 확인되었지만 ChatGPT 구독 사용 권한이 없습니다. 권한을 다시 허용해 주세요."
        } else if isConnected { status = "저장된 ChatGPT 계정이 있습니다. 모델 목록을 불러와 주세요." }
        else { status = OpenAIAuthError.notConnected.localizedDescription }
    }

    private func requireAttempt(_ attempt: UUID) throws {
        try Task.checkCancellation()
        guard authorizationID == attempt else { throw CancellationError() }
    }

    private func message(_ error: Error) -> String {
        if error is CancellationError { return "로그인을 취소했습니다. 기존 계정은 유지됩니다." }
        if let error = error as? OpenAIAuthError { return error.localizedDescription }
        if let error = error as? ClientError { return ClientError.userMessage(for: error) }
        // Never surface URLSession/ASWebAuthenticationSession debug text or URLs.
        return OpenAIAuthError.network.localizedDescription
    }
}
