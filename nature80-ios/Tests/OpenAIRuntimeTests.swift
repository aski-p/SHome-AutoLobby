import XCTest
import UIKit
@testable import Nature80Client

final class OpenAIRuntimeTests: XCTestCase {
    @MainActor func testRestoredAccountLoadsCatalogWhenAppBecomesActive() async {
        let account = fixtureAccount()
        let store = MemoryOAuthStore(state: .init(hostID: "fixture-host", accounts: [account], selectedAccountID: account.id))
        var fetchCount = 0
        var dependencies = OpenAIRuntimeDependencies()
        dependencies.fetchModels = { token in
            XCTAssertEqual(token, account.accessToken)
            fetchCount += 1
            return [.init(slug: "fixture-model", displayName: "Fixture model")]
        }
        dependencies.request = { _, _ in XCTFail("A valid restored account must not start OAuth"); throw OpenAIAuthError.network }
        let manager = OpenAIAuthManager(store: store, dependencies: dependencies)
        XCTAssertTrue(manager.isConnected)
        XCTAssertTrue(manager.selectedModel.isEmpty)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        for _ in 0..<1_000 where manager.selectedModel.isEmpty { await Task.yield() }
        XCTAssertEqual(fetchCount, 1)
        XCTAssertEqual(manager.selectedModel, "fixture-model")
        XCTAssertEqual(manager.models.map(\.slug), ["fixture-model"])
        XCTAssertEqual(store.state?.accounts.first?.accessToken, account.accessToken)
        let client = ClientModel(auth: manager)
        client.prompt = "Write a sorting function"
        XCTAssertTrue(client.canGenerate)
        manager.selectedModel = ""
        XCTAssertFalse(client.canGenerate)
        await manager.restoreModelsIfNeeded()
        XCTAssertTrue(client.canGenerate)
        XCTAssertEqual(fetchCount, 1, "Repairing a cached selection must not repeat the catalog request")
    }

    @MainActor func testAccountSwitchLoadsNewCatalogWhileOldCatalogIsPending() async {
        let first = fixtureAccount()
        var second = first
        second.clientID = "fixture-other-client"
        second.subject = "fixture-other-subject"
        second.accessToken = "fixture-other-access"
        let store = MemoryOAuthStore(state: .init(hostID: "fixture-host", accounts: [first, second], selectedAccountID: first.id))
        var gate: CheckedContinuation<Void, Never>?
        var dependencies = OpenAIRuntimeDependencies()
        dependencies.fetchModels = { token in
            if token == first.accessToken {
                await withCheckedContinuation { gate = $0 }
                return [.init(slug: "old-model", displayName: "Old model")]
            }
            XCTAssertEqual(token, second.accessToken)
            return [.init(slug: "new-model", displayName: "New model")]
        }
        let manager = OpenAIAuthManager(store: store, dependencies: dependencies)
        let oldLoad = Task { await manager.loadModels() }
        for _ in 0..<1_000 where gate == nil { await Task.yield() }
        guard let release = gate else { oldLoad.cancel(); XCTFail("First catalog did not start"); return }
        manager.selectAccount(second.id)
        for _ in 0..<1_000 where manager.selectedModel != "new-model" { await Task.yield() }
        release.resume()
        await oldLoad.value
        XCTAssertEqual(manager.selectedAccountID, second.id)
        XCTAssertEqual(manager.models.map(\.slug), ["new-model"])
        XCTAssertEqual(manager.selectedModel, "new-model")
        XCTAssertFalse(manager.isLoadingModels)
    }

    @MainActor func testConcurrentCatalogLoadsShareOneRequest() async {
        let account = fixtureAccount()
        let store = MemoryOAuthStore(state: .init(hostID: "fixture-host", accounts: [account], selectedAccountID: account.id))
        var fetchCount = 0
        var dependencies = OpenAIRuntimeDependencies()
        dependencies.fetchModels = { _ in
            fetchCount += 1
            try await Task.sleep(nanoseconds: 20_000_000)
            return [.init(slug: "fixture-model", displayName: "Fixture model")]
        }
        let manager = OpenAIAuthManager(store: store, dependencies: dependencies)
        async let first: Void = manager.loadModels()
        async let second: Void = manager.loadModels()
        _ = await (first, second)
        XCTAssertEqual(fetchCount, 1)
        XCTAssertEqual(manager.selectedModel, "fixture-model")
    }

    @MainActor func testStorageRetryRestoresSavedRegistrationAfterInitialReadFailure() {
        let account = fixtureAccount()
        let store = MemoryOAuthStore(state: .init(hostID: "fixture-stable-host", accounts: [account], selectedAccountID: account.id))
        store.readFailuresRemaining = 1
        let manager = OpenAIAuthManager(store: store)
        XCTAssertFalse(manager.isConnected)
        XCTAssertTrue(manager.accounts.isEmpty)
        XCTAssertEqual(store.writeCount, 0)
        XCTAssertTrue(manager.retryStorageInitialization())
        XCTAssertEqual(manager.selectedAccountID, account.id)
        XCTAssertEqual(manager.selectedAccount?.accessToken, account.accessToken)
        XCTAssertEqual(store.state?.hostID, "fixture-stable-host")
        XCTAssertEqual(store.writeCount, 0, "Read failure must not overwrite an existing registration")
        XCTAssertTrue(manager.isConnected)
        XCTAssertTrue(manager.retryStorageInitialization())
        XCTAssertEqual(store.readCount, 2, "Healthy initialization must not be repeated")
    }

    @MainActor func testStorageRetryPersistsNewHostOnlyAfterSuccessfulRead() {
        let store = MemoryOAuthStore(state: nil)
        store.readFailuresRemaining = 1
        let manager = OpenAIAuthManager(store: store)
        XCTAssertNil(store.state)
        XCTAssertEqual(store.writeCount, 0)
        XCTAssertTrue(manager.retryStorageInitialization())
        let hostID = store.state?.hostID
        XCTAssertTrue(hostID?.hasPrefix("urn:uuid:") == true)
        XCTAssertEqual(store.writeCount, 1)
        XCTAssertTrue(manager.retryStorageInitialization())
        XCTAssertEqual(store.state?.hostID, hostID)
        XCTAssertEqual(store.writeCount, 1)
        XCTAssertEqual(store.readCount, 2)
    }

    @MainActor func testRepeatedStorageFailureKeepsAuthorizationBlockedWithoutFallback() {
        let account = fixtureAccount()
        let store = MemoryOAuthStore(state: .init(hostID: "fixture-stable-host", accounts: [account], selectedAccountID: account.id))
        store.readFailuresRemaining = 3
        let manager = OpenAIAuthManager(store: store)
        XCTAssertFalse(manager.retryStorageInitialization())
        XCTAssertFalse(manager.isConnected)
        XCTAssertTrue(manager.accounts.isEmpty)
        XCTAssertEqual(store.writeCount, 0)
        XCTAssertEqual(store.state?.accounts.first?.accessToken, account.accessToken)
    }

    private func request(_ target: String = "/auth/callback?state=fixture&code=fixture",
                         headers: String = "Host: 127.0.0.1:54321\r\n") -> Data {
        Data("GET \(target) HTTP/1.1\r\n\(headers)\r\n".utf8)
    }

    func testLoopbackParserWaitsForCompleteBoundedHeader() throws {
        let bytes = request()
        XCTAssertNil(try OpenAILoopbackRequestParser.parse(Data(bytes.dropLast()), port: 54321))
        let url = try XCTUnwrap(OpenAILoopbackRequestParser.parse(bytes, port: 54321))
        XCTAssertEqual(url.host, "127.0.0.1")
        XCTAssertEqual(url.port, 54321)
        XCTAssertEqual(url.path, "/auth/callback")
        XCTAssertThrowsError(try OpenAILoopbackRequestParser.parse(Data(repeating: 65, count: 16_385), port: 54321))
    }

    func testLoopbackParserRejectsOtherOriginsMethodsBodiesAndSmuggling() {
        let invalid: [Data] = [
            request("http://127.0.0.1:54321/auth/callback?state=x"),
            request("/callback?state=x"),
            request("/auth/callback?state=%ZZ"),
            request("/auth/callback?state=x#fragment"),
            request(headers: "Host: localhost:54321\r\n"),
            request(headers: "Host: 127.0.0.1:54322\r\n"),
            request(headers: "Host: 127.0.0.1:54321\r\nHost: 127.0.0.1:54321\r\n"),
            request(headers: "Host: 127.0.0.1:54321\r\nTransfer-Encoding: chunked\r\n"),
            request(headers: "Host: 127.0.0.1:54321\r\nContent-Length: 1\r\n"),
            request("/auth/callback?state=x&state=y"),
            Data("POST /auth/callback HTTP/1.1\r\nHost: 127.0.0.1:54321\r\n\r\n".utf8),
            request() + Data("GET / HTTP/1.1\r\n\r\n".utf8)
        ]
        for bytes in invalid {
            XCTAssertThrowsError(try OpenAILoopbackRequestParser.parse(bytes, port: 54321))
        }
    }

    func testDiscoveryRejectsEndpointOriginSubstitution() throws {
        let good = OpenAIDiscovery(issuer: "https://auth.openai.com",
                                  authorizationEndpoint: "https://auth.openai.com/api/accounts/authorize",
                                  tokenEndpoint: "https://auth.openai.com/api/accounts/oauth/token",
                                  jwksURI: "https://auth.openai.com/.well-known/jwks.json",
                                  revocationEndpoint: "https://auth.openai.com/oauth/revoke")
        XCTAssertNoThrow(try good.validated())
        for endpoint in ["https://auth.openai.com.evil.invalid/keys", "http://auth.openai.com/keys",
                         "https://user@auth.openai.com/keys", "https://auth.openai.com:444/keys",
                         "https://auth.openai.com/keys#fragment"] {
            var modified = good
            modified.jwksURI = endpoint
            XCTAssertThrowsError(try modified.validated())
        }
    }

    @MainActor func testFailedIdentityValidationPreservesActiveAccountAndStorage() async throws {
        let account = fixtureAccount()
        let store = MemoryOAuthStore(state: .init(hostID: "urn:uuid:fixture-host", accounts: [account], selectedAccountID: account.id))
        var identityValidationCount = 0
        var dependencies = OpenAIRuntimeDependencies()
        dependencies.request = { request, _ in
            let data: Data
            if request.url?.path == "/.well-known/openid-configuration" {
                data = Self.discoveryFixture
            } else if request.url?.path == "/api/accounts/oauth/token" {
                data = Self.authorizationTokenFixture
            } else {
                data = Data("{\"keys\":[]}".utf8)
            }
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        dependencies.validateIdentity = { _, _, _, _, _, _ in
            identityValidationCount += 1
            throw OpenAIAuthError.invalidResponse
        }
        let manager = OpenAIAuthManager(store: store, dependencies: dependencies)
        let pending = try OpenAIPendingAuthorization.make(hostID: "urn:uuid:fixture-host",
                                                        redirectURI: "http://127.0.0.1:54321/auth/callback", account: nil)
        do {
            try await manager.completeAuthorization(pending: pending, callback: .init(code: "fixture-code", clientID: "fixture-new-client"))
            XCTFail("Invalid identity must not become active")
        } catch { }
        XCTAssertEqual(identityValidationCount, 1)
        XCTAssertEqual(manager.selectedAccountID, account.id)
        XCTAssertEqual(manager.accounts.count, 1)
        XCTAssertEqual(manager.selectedAccount?.accessToken, account.accessToken)
        XCTAssertEqual(store.state?.accounts.first?.accessToken, account.accessToken)
    }

    @MainActor func testConcurrentRefreshUsesOneRotatingGrantAndPersistsTogether() async throws {
        var account = fixtureAccount()
        account.expiresAt = .distantPast
        let store = MemoryOAuthStore(state: .init(hostID: "fixture-host", accounts: [account], selectedAccountID: account.id))
        var grantCount = 0
        var dependencies = OpenAIRuntimeDependencies()
        dependencies.request = { request, _ in
            if request.url?.path == "/.well-known/openid-configuration" {
                return (Self.discoveryFixture, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            grantCount += 1
            await Task.yield()
            return (Self.tokenFixture, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        // A refresh response may omit id_token; this fixture exercises that branch.
        let manager = OpenAIAuthManager(store: store, dependencies: dependencies)
        async let first = manager.accessTokenForGeneration()
        async let second = manager.accessTokenForGeneration()
        let values = try await [first, second]
        XCTAssertEqual(values, ["fixture-next-access", "fixture-next-access"])
        XCTAssertEqual(grantCount, 1)
        XCTAssertEqual(store.state?.accounts.first?.refreshToken, "fixture-next-refresh")
        XCTAssertEqual(store.state?.accounts.first?.accessToken, "fixture-next-access")
        XCTAssertTrue(manager.isConnected)
    }

    @MainActor func testValidIdentityWithoutInferenceScopesDoesNotReplaceActiveAccount() async throws {
        let account = fixtureAccount()
        let store = MemoryOAuthStore(state: .init(hostID: "fixture-host", accounts: [account], selectedAccountID: account.id))
        var dependencies = OpenAIRuntimeDependencies()
        dependencies.request = { request, _ in
            let data: Data
            if request.url?.path == "/.well-known/openid-configuration" { data = Self.discoveryFixture }
            else if request.url?.path == "/api/accounts/oauth/token" {
                data = Data("""
                {"access_token":"fixture-new-access","id_token":"fixture-new-id","token_type":"Bearer","expires_in":3600,"scope":"openid email resource.invoke"}
                """.utf8)
            } else { data = Data("{\"keys\":[]}".utf8) }
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        dependencies.validateIdentity = { _, _, _, _, _, _ in .init(subject: "fixture-new-subject", email: nil) }
        let manager = OpenAIAuthManager(store: store, dependencies: dependencies)
        let pending = try OpenAIPendingAuthorization.make(hostID: "fixture-host", redirectURI: "http://127.0.0.1:54321/auth/callback", account: nil)
        do {
            try await manager.completeAuthorization(pending: pending, callback: .init(code: "fixture-code", clientID: "fixture-new-client"))
            XCTFail("Missing permission must not replace the active account")
        } catch OpenAIAuthError.missingPermission { }
        catch { XCTFail("Expected missingPermission") }
        XCTAssertEqual(manager.selectedAccountID, account.id)
        XCTAssertEqual(manager.accounts.count, 1)
        XCTAssertEqual(store.state?.accounts.first?.accessToken, account.accessToken)
        XCTAssertTrue(manager.isConnected)
    }

    @MainActor func testLogoutWaitsForRotationAndRevokesNewestToken() async throws {
        try await exerciseLogoutDuringRefresh(ambiguous: false)
    }

    @MainActor func testAmbiguousRotationCannotClaimRevocationFromOldTokenEmpty200() async throws {
        try await exerciseLogoutDuringRefresh(ambiguous: true)
    }

    @MainActor func testRefreshUncertaintySurvivesRestartBeforeLogout() async throws {
        var account = fixtureAccount()
        account.expiresAt = .distantPast
        let store = MemoryOAuthStore(state: .init(hostID: "fixture-host", accounts: [account], selectedAccountID: account.id))
        var dependencies = OpenAIRuntimeDependencies()
        dependencies.request = { request, _ in
            let url = request.url!
            if url.path == "/api/accounts/oauth/token" { throw URLError(.networkConnectionLost) }
            let data = url.path == "/.well-known/openid-configuration" ? Self.revocableDiscoveryFixture : Data()
            return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let firstRun = OpenAIAuthManager(store: store, dependencies: dependencies)
        do { _ = try await firstRun.accessTokenForGeneration(); XCTFail("Expected lost response") } catch { }
        XCTAssertEqual(store.state?.uncertainRefreshIDs, [account.id])
        let restarted = OpenAIAuthManager(store: store, dependencies: dependencies)
        restarted.signOut()
        for _ in 0..<1_000 where restarted.isBusy { await Task.yield() }
        XCTAssertFalse(restarted.isBusy)
        XCTAssertTrue(restarted.status.contains("서버의 세션 해제는 확인하지 못했습니다"))
        XCTAssertNil(store.state?.accounts.first?.refreshToken)
        XCTAssertNil(store.state?.uncertainRefreshIDs)
    }

    @MainActor func testLateModelErrorDoesNotOverwriteCompletedLogoutStatus() async {
        let account = fixtureAccount()
        let store = MemoryOAuthStore(state: .init(hostID: "fixture-host", accounts: [account], selectedAccountID: account.id))
        var modelGate: CheckedContinuation<Void, Never>?
        var dependencies = OpenAIRuntimeDependencies()
        dependencies.fetchModels = { _ in
            await withCheckedContinuation { modelGate = $0 }
            throw OpenAIAuthError.network
        }
        dependencies.request = { request, _ in
            let url = request.url!
            let data = url.path == "/.well-known/openid-configuration" ? Self.revocableDiscoveryFixture : Data()
            return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let manager = OpenAIAuthManager(store: store, dependencies: dependencies)
        let loading = Task { await manager.loadModels() }
        for _ in 0..<1_000 where modelGate == nil { await Task.yield() }
        guard let gate = modelGate else { loading.cancel(); XCTFail("Model request did not start"); return }
        manager.signOut()
        for _ in 0..<1_000 where manager.isBusy { await Task.yield() }
        XCTAssertFalse(manager.isBusy)
        let logoutStatus = manager.status
        gate.resume()
        await loading.value
        XCTAssertEqual(manager.status, logoutStatus)
        XCTAssertTrue(manager.models.isEmpty)
        XCTAssertFalse(manager.isConnected)
    }

    @MainActor private func exerciseLogoutDuringRefresh(ambiguous: Bool) async throws {
        var account = fixtureAccount()
        account.expiresAt = .distantPast
        let store = MemoryOAuthStore(state: .init(hostID: "fixture-host", accounts: [account], selectedAccountID: account.id))
        var refreshGate: CheckedContinuation<Void, Never>?
        var revokedTokenBody = ""
        var dependencies = OpenAIRuntimeDependencies()
        dependencies.request = { request, _ in
            let url = request.url!
            let data: Data
            if url.path == "/.well-known/openid-configuration" { data = Self.revocableDiscoveryFixture }
            else if url.path == "/api/accounts/oauth/token" {
                await withCheckedContinuation { refreshGate = $0 }
                if ambiguous { throw URLError(.networkConnectionLost) }
                data = Self.tokenFixture
            } else {
                revokedTokenBody = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
                data = Data()
            }
            return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let manager = OpenAIAuthManager(store: store, dependencies: dependencies)
        let generation = Task { try await manager.accessTokenForGeneration() }
        for _ in 0..<1_000 where refreshGate == nil { await Task.yield() }
        guard let gate = refreshGate else { generation.cancel(); XCTFail("Refresh did not start"); return }
        manager.signOut()
        XCTAssertFalse(manager.isConnected)
        do { _ = try await manager.accessTokenForGeneration(); XCTFail("Logout must immediately block local use") } catch { }
        XCTAssertTrue(revokedTokenBody.isEmpty, "Revocation must wait for an in-flight rotation")
        gate.resume()
        _ = await generation.result
        for _ in 0..<1_000 where manager.isBusy { await Task.yield() }
        XCTAssertFalse(manager.isBusy)
        XCTAssertTrue(revokedTokenBody.contains(ambiguous ? "token=fixture-old-refresh" : "token=fixture-next-refresh"))
        if !ambiguous { XCTAssertFalse(revokedTokenBody.contains("token=fixture-old-refresh")) }
        XCTAssertEqual(manager.status.contains("서버의 세션 해제는 확인하지 못했습니다"), ambiguous)
        XCTAssertEqual(store.state?.accounts.first?.accessToken, "")
        XCTAssertNil(store.state?.accounts.first?.refreshToken)
        XCTAssertFalse(manager.isConnected)
    }

    @MainActor func testTransientRefreshRetainsCredentialsButTerminalGrantClearsSession() async throws {
        for terminal in [false, true] {
            var account = fixtureAccount()
            account.expiresAt = .distantPast
            let store = MemoryOAuthStore(state: .init(hostID: "fixture-host", accounts: [account], selectedAccountID: account.id))
            var dependencies = OpenAIRuntimeDependencies()
            dependencies.request = { request, _ in
                if request.url?.path == "/.well-known/openid-configuration" {
                    return (Self.discoveryFixture, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                return (Data((terminal ? "{\"error\":\"invalid_grant\"}" : "{\"error\":\"temporarily_unavailable\"}").utf8),
                        HTTPURLResponse(url: request.url!, statusCode: terminal ? 400 : 503, httpVersion: nil, headerFields: nil)!)
            }
            let manager = OpenAIAuthManager(store: store, dependencies: dependencies)
            do { _ = try await manager.accessTokenForGeneration(); XCTFail("Expected failure") } catch { }
            XCTAssertEqual(manager.selectedAccount?.clientID, account.clientID)
            XCTAssertEqual(manager.selectedAccount?.subject, account.subject)
            XCTAssertEqual(manager.selectedAccount?.refreshToken, terminal ? nil : account.refreshToken)
            XCTAssertEqual(manager.selectedAccount?.accessToken, terminal ? "" : account.accessToken)
        }
    }

    @MainActor func testScopeAndExpiryGateConnectionWithoutSendingRequests() {
        var account = fixtureAccount()
        account.scopes = ["openid", "resource.invoke"]
        let store = MemoryOAuthStore(state: .init(hostID: "fixture-host", accounts: [account], selectedAccountID: account.id))
        XCTAssertFalse(OpenAIAuthManager(store: store).isConnected)
        account.scopes.append("chatgpt.tokens.use.direct")
        account.expiresAt = .distantPast
        account.refreshToken = nil
        store.state?.accounts = [account]
        XCTAssertFalse(OpenAIAuthManager(store: store).isConnected)
    }

    @MainActor func testConfirmedLogoutClearsTokensAndRetainsHostAndRegistration() async {
        let account = fixtureAccount()
        let store = MemoryOAuthStore(state: .init(hostID: "fixture-host", accounts: [account], selectedAccountID: account.id))
        var revocationCount = 0
        var dependencies = OpenAIRuntimeDependencies()
        dependencies.request = { request, _ in
            if request.url?.path == "/.well-known/openid-configuration" {
                let config = Data("""
                {"issuer":"https://auth.openai.com","authorization_endpoint":"https://auth.openai.com/api/accounts/authorize","token_endpoint":"https://auth.openai.com/api/accounts/oauth/token","jwks_uri":"https://auth.openai.com/.well-known/jwks.json","revocation_endpoint":"https://auth.openai.com/oauth/revoke"}
                """.utf8)
                return (config, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            revocationCount += 1
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.absoluteString, "https://auth.openai.com/oauth/revoke")
            let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
            XCTAssertTrue(body.contains("token=fixture-old-refresh"))
            XCTAssertTrue(body.contains("token_type_hint=refresh_token"))
            XCTAssertTrue(body.contains("client_id=fixture-client"))
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let manager = OpenAIAuthManager(store: store, dependencies: dependencies)
        manager.signOut()
        for _ in 0..<100 where manager.isBusy { await Task.yield() }
        XCTAssertFalse(manager.isBusy)
        XCTAssertEqual(revocationCount, 1)
        XCTAssertEqual(store.state?.hostID, "fixture-host")
        XCTAssertEqual(store.state?.accounts.first?.clientID, account.clientID)
        XCTAssertEqual(store.state?.accounts.first?.subject, account.subject)
        XCTAssertEqual(store.state?.accounts.first?.idToken, "")
        XCTAssertEqual(store.state?.accounts.first?.accessToken, "")
        XCTAssertNil(store.state?.accounts.first?.refreshToken)
        XCTAssertFalse(manager.isConnected)
        XCTAssertFalse(manager.status.contains("확인하지 못했습니다"))
    }

    @MainActor private func fixtureAccount() -> OpenAIAccount {
        OpenAIAccount(clientID: "fixture-client", subject: "fixture-subject", email: nil,
                      idToken: "fixture-retained-id", accessToken: "fixture-old-access", refreshToken: "fixture-old-refresh",
                      scopes: ["resource.invoke", "chatgpt.tokens.use.direct"], expiresAt: Date().addingTimeInterval(3_600), earliestRefreshAt: nil)
    }

    private static let discoveryFixture = Data("""
    {"issuer":"https://auth.openai.com","authorization_endpoint":"https://auth.openai.com/api/accounts/authorize","token_endpoint":"https://auth.openai.com/api/accounts/oauth/token","jwks_uri":"https://auth.openai.com/.well-known/jwks.json"}
    """.utf8)
    private static let revocableDiscoveryFixture = Data("""
    {"issuer":"https://auth.openai.com","authorization_endpoint":"https://auth.openai.com/api/accounts/authorize","token_endpoint":"https://auth.openai.com/api/accounts/oauth/token","jwks_uri":"https://auth.openai.com/.well-known/jwks.json","revocation_endpoint":"https://auth.openai.com/oauth/revoke"}
    """.utf8)
    private static let tokenFixture = Data("""
    {"access_token":"fixture-next-access","refresh_token":"fixture-next-refresh","token_type":"Bearer","expires_in":3600,"scope":"resource.invoke chatgpt.tokens.use.direct offline_access"}
    """.utf8)
    private static let authorizationTokenFixture = Data("""
    {"access_token":"fixture-next-access","refresh_token":"fixture-next-refresh","id_token":"fixture-unverified-id","token_type":"Bearer","expires_in":3600,"scope":"resource.invoke chatgpt.tokens.use.direct offline_access"}
    """.utf8)
}

private final class MemoryOAuthStore: OpenAICredentialStore {
    var state: OpenAIStoredState?
    var readFailuresRemaining = 0
    var readCount = 0
    var writeCount = 0
    init(state: OpenAIStoredState?) { self.state = state }
    func read() throws -> OpenAIStoredState? {
        readCount += 1
        if readFailuresRemaining > 0 {
            readFailuresRemaining -= 1
            throw OpenAIAuthError.storage
        }
        return state
    }
    func write(_ state: OpenAIStoredState) throws {
        writeCount += 1
        self.state = state
    }
}
