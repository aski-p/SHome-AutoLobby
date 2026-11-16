import XCTest
import Security
@testable import Nature80Client

final class OpenAIOAuthCoreTests: XCTestCase {
    private let clientID = "oaiapp_test_client"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let redirect = "http://127.0.0.1:54321/auth/callback"

    func testPKCEUsesIndependentRFC7636Vector() {
        XCTAssertEqual(OpenAIPendingAuthorization.pkceChallenge(for:
            "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testFreshRegistrationHasIndependentSecretsAndExactParameters() throws {
        let first = try pending()
        let second = try pending()
        for secret in [first.state, first.nonce, first.verifier] {
            XCTAssertEqual(secret.count, 43)
            XCTAssertTrue(secret.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        }
        XCTAssertEqual(Set([first.state, first.nonce, first.verifier, second.state, second.nonce, second.verifier]).count, 6)
        let url = try first.authorizationURL()
        let query = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
        XCTAssertEqual(url.host, "auth.openai.com")
        XCTAssertEqual(url.path, "/api/accounts/authorize")
        XCTAssertEqual(query["client_id"], "dynamic_agent_client")
        XCTAssertEqual(query["redirect_uri"], redirect)
        XCTAssertEqual(query["ext_agent_host_id"], "urn:uuid:5B84BC92-5461-40B4-A45B-803BA482C647")
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertEqual(query["resource"], "https://api.openai.com/v1")
        XCTAssertNotNil(query["agent_name_hint"])
        XCTAssertEqual(Set(query["scope"]!.split(separator: " ").map(String.init)), Set(["openid", "profile", "email", "offline_access", "resource.invoke", "chatgpt.tokens.use.direct"]))
        XCTAssertNil(query["login_hint"])
        XCTAssertNil(query["id_token_hint"])
    }

    func testReturningRegistrationUsesSameClientAndAssociatedHints() throws {
        let request = try pending(account: account())
        let query = Dictionary(uniqueKeysWithValues: URLComponents(url: try request.authorizationURL(), resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
        XCTAssertEqual(query["client_id"], clientID)
        XCTAssertEqual(query["id_token_hint"], "saved-id-token")
        XCTAssertEqual(query["login_hint"], "person@example.com")
        XCTAssertNil(query["agent_name_hint"])
        XCTAssertFalse(query.values.contains("saved-access-token"))
        XCTAssertFalse(query.values.contains("saved-refresh-token"))
        let callback = try request.validateCallback(callbackURL(request, client: nil))
        XCTAssertEqual(callback.clientID, clientID)
        XCTAssertEqual(request.expectedSubject, "subject-1")
        XCTAssertThrowsError(try request.validateCallback(callbackURL(request, client: "oaiapp_other")))
    }

    func testCallbackRejectsOriginStateDuplicatesAndIncompleteRegistration() throws {
        let request = try pending()
        XCTAssertEqual(try request.validateCallback(callbackURL(request)).clientID, clientID)
        let good = callbackURL(request).absoluteString
        let attacks = [
            good.replacingOccurrences(of: "http:", with: "https:"),
            good.replacingOccurrences(of: "127.0.0.1", with: "localhost"),
            good.replacingOccurrences(of: ":54321", with: ":54322"),
            good.replacingOccurrences(of: "/auth/callback", with: "/callback"),
            good.replacingOccurrences(of: "/auth/callback", with: "/auth/%63allback"),
            good.replacingOccurrences(of: "127.0.0.1", with: "user@127.0.0.1"),
            good + "#fragment", good + "&state=attacker", good + "&%73tate=attacker",
            good + "&code=other", good + "&client_id=oaiapp_other",
            good.replacingOccurrences(of: request.state, with: "wrong"),
            good.replacingOccurrences(of: "code=code", with: "code="),
            good.replacingOccurrences(of: clientID, with: "dynamic_agent_client"),
            good.replacingOccurrences(of: clientID, with: "unissued-client")
        ]
        for attack in attacks { XCTAssertThrowsError(try request.validateCallback(URL(string: attack)!), attack) }
        XCTAssertThrowsError(try request.validateCallback(callbackURL(request, client: nil)))
    }

    func testCallbackErrorValidatesStateAndRedactsAttackerData() throws {
        let request = try pending()
        for state in [request.state, "wrong"] {
            let url = URL(string: redirect + "?state=\(state)&error=access_denied&error_description=secret-token")!
            XCTAssertThrowsError(try request.validateCallback(url)) { error in
                XCTAssertTrue(error is ClientError)
                XCTAssertFalse(error.localizedDescription.contains("secret-token"))
                XCTAssertFalse(error.localizedDescription.contains("http"))
            }
        }
    }

    func testRejectsUnsafeRedirectAndHostBeforeAuthorization() {
        for uri in ["http://localhost:54321/auth/callback", "https://127.0.0.1:54321/auth/callback", "http://127.0.0.1/auth/callback", redirect + "?x=1", redirect + "#x", "http://127.0.0.1:54321/callback"] {
            XCTAssertThrowsError(try OpenAIPendingAuthorization.make(hostID: "host-1", redirectURI: uri, account: nil))
        }
        for host in ["", "bad host", "host&state=evil", String(repeating: "x", count: 257)] {
            XCTAssertThrowsError(try OpenAIPendingAuthorization.make(hostID: host, redirectURI: redirect, account: nil))
        }
    }

    func testValidSignedIdentityAndMultiAudience() throws {
        let fixture = try signingFixture()
        let identity = try validate(signed(claims(), key: fixture.key), jwks: fixture.jwks)
        XCTAssertEqual(identity.subject, "subject-1")
        XCTAssertEqual(identity.email, "person@example.com")
        var multi = claims()
        multi["aud"] = [clientID, "another-client"]
        multi["azp"] = clientID
        XCTAssertNoThrow(try validate(signed(multi, key: fixture.key), jwks: fixture.jwks))
        multi.removeValue(forKey: "azp")
        XCTAssertThrowsError(try validate(signed(multi, key: fixture.key), jwks: fixture.jwks))
        multi["azp"] = "another-client"
        XCTAssertThrowsError(try validate(signed(multi, key: fixture.key), jwks: fixture.jwks))
    }

    func testRejectsSignedButInvalidIdentityClaims() throws {
        let fixture = try signingFixture()
        let mutations: [(String, Any)] = [
            ("nonce", "other"), ("aud", "other"), ("iss", "https://attacker.invalid"),
            ("exp", 1_799_999_999), ("nbf", 1_800_001_000), ("iat", 1_800_001_000),
            ("sub", "other-subject"), ("sub", ""), ("exp", true), ("exp", 1_800_003_600.5)
        ]
        for mutation in mutations {
            var bad = claims()
            bad[mutation.0] = mutation.1
            XCTAssertThrowsError(try validate(signed(bad, key: fixture.key), jwks: fixture.jwks), mutation.0)
        }
        var missing = claims()
        missing.removeValue(forKey: "nonce")
        XCTAssertThrowsError(try validate(signed(missing, key: fixture.key), jwks: fixture.jwks))
        // Refresh validation deliberately has no new nonce, but still verifies every other binding.
        XCTAssertNoThrow(try OpenAIIDTokenValidator.validate(token: signed(missing, key: fixture.key), jwks: fixture.jwks,
            clientID: clientID, nonce: nil, expectedSubject: "subject-1", now: now))
    }

    func testRejectsWrongSignatureAlgorithmKeyAndMalformedInputs() throws {
        let fixture = try signingFixture()
        let other = try signingFixture()
        let token = try signed(claims(), key: fixture.key)
        XCTAssertThrowsError(try validate(token, jwks: other.jwks))
        XCTAssertThrowsError(try validate(signed(claims(), key: fixture.key, algorithm: "HS256"), jwks: fixture.jwks))
        XCTAssertThrowsError(try validate(signed(claims(), key: fixture.key, kid: "missing"), jwks: fixture.jwks))
        let parts = token.split(separator: ".").map(String.init)
        let tampered = parts[0] + "." + encode(try JSONSerialization.data(withJSONObject: ["sub": "attacker"])) + "." + parts[2]
        XCTAssertThrowsError(try validate(tampered, jwks: fixture.jwks))
        for invalid in ["", "a.b.c", token + ".extra", String(repeating: "a", count: 65_537)] {
            XCTAssertThrowsError(try validate(invalid, jwks: fixture.jwks))
        }
        XCTAssertThrowsError(try validate(token, jwks: Data(repeating: 32, count: 262_145)))
        XCTAssertThrowsError(try validate(token, jwks: Data("{\"keys\":[]}".utf8)))
        let object = try JSONSerialization.jsonObject(with: fixture.jwks) as! [String: Any]
        let keys = object["keys"] as! [[String: Any]]
        let duplicate = try JSONSerialization.data(withJSONObject: ["keys": keys + keys])
        XCTAssertThrowsError(try validate(token, jwks: duplicate))
    }

    private func pending(account: OpenAIAccount? = nil) throws -> OpenAIPendingAuthorization {
        try .make(hostID: "urn:uuid:5B84BC92-5461-40B4-A45B-803BA482C647", redirectURI: redirect, account: account)
    }
    private func account() -> OpenAIAccount {
        .init(clientID: clientID, subject: "subject-1", email: "person@example.com", idToken: "saved-id-token",
              accessToken: "saved-access-token", refreshToken: "saved-refresh-token", scopes: [], expiresAt: now, earliestRefreshAt: nil)
    }
    private func callbackURL(_ pending: OpenAIPendingAuthorization, client: String? = "oaiapp_test_client") -> URL {
        var components = URLComponents(string: redirect)!
        components.queryItems = [URLQueryItem(name: "code", value: "code"), URLQueryItem(name: "state", value: pending.state)]
        if let client { components.queryItems!.append(URLQueryItem(name: "client_id", value: client)) }
        return components.url!
    }
    private func claims() -> [String: Any] {
        ["iss": "https://auth.openai.com", "aud": clientID, "sub": "subject-1", "email": "person@example.com",
         "nonce": "expected-nonce", "iat": 1_799_999_990, "nbf": 1_799_999_990, "exp": 1_800_003_600]
    }
    private func validate(_ token: String, jwks: Data) throws -> OpenAIIdentity {
        try OpenAIIDTokenValidator.validate(token: token, jwks: jwks, clientID: clientID,
            nonce: "expected-nonce", expectedSubject: "subject-1", now: now)
    }
    private func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    private func signed(_ claims: [String: Any], key: SecKey, algorithm: String = "RS256", kid: String = "test-key") throws -> String {
        let header = try JSONSerialization.data(withJSONObject: ["alg": algorithm, "kid": kid, "typ": "JWT"], options: [.sortedKeys])
        let payload = try JSONSerialization.data(withJSONObject: claims, options: [.sortedKeys])
        let input = encode(header) + "." + encode(payload)
        var error: Unmanaged<CFError>?
        let signature = try XCTUnwrap(SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(input.utf8) as CFData, &error))
        return input + "." + encode(signature as Data)
    }
    private func signingFixture() throws -> (key: SecKey, jwks: Data) {
        var error: Unmanaged<CFError>?
        let key = try XCTUnwrap(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048,
            kSecPrivateKeyAttrs: [kSecAttrIsPermanent: false]] as CFDictionary, &error))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(key))
        let der = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, &error)) as Data
        // Independent minimal PKCS#1 public-key parser, used only to form the JWKS fixture.
        var offset = 0
        func read(_ expectedTag: UInt8) throws -> Data {
            guard offset < der.count, der[offset] == expectedTag else { throw ClientError.invalid("테스트 키 형식 오류") }
            offset += 1
            let first = Int(der[offset]); offset += 1
            var length = first
            if first & 128 != 0 {
                length = 0
                for _ in 0..<(first & 127) { length = length * 256 + Int(der[offset]); offset += 1 }
            }
            guard offset + length <= der.count else { throw ClientError.invalid("테스트 키 길이 오류") }
            let value = der.subdata(in: offset..<(offset + length)); offset += length
            return value
        }
        _ = try read(0x30)
        offset = der.count - (try sequenceContentsLength(der))
        var modulus = try read(0x02)
        if modulus.first == 0 { modulus.removeFirst() }
        let exponent = try read(0x02)
        return (key, try JSONSerialization.data(withJSONObject: ["keys": [["kty": "RSA", "kid": "test-key", "use": "sig", "alg": "RS256", "n": encode(modulus), "e": encode(exponent)]]]))
    }
    private func sequenceContentsLength(_ data: Data) throws -> Int {
        let first = Int(data[1])
        if first < 128 { return first }
        return data[2..<(2 + (first & 127))].reduce(0) { $0 * 256 + Int($1) }
    }
}
