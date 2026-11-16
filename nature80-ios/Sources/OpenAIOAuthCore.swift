import Foundation
import CryptoKit
import Security

struct OpenAIAccount: Codable, Identifiable {
    var clientID: String
    var subject: String
    var email: String?
    var idToken: String
    var accessToken: String
    var refreshToken: String?
    var scopes: [String]
    var expiresAt: Date
    var earliestRefreshAt: Date?
    var id: String { clientID + ":" + subject }
}

struct OpenAICallback {
    let code: String
    let clientID: String
}

struct OpenAIPendingAuthorization {
    let state: String
    let nonce: String
    let verifier: String
    let hostID: String
    let redirectURI: String
    let expectedClientID: String?
    let expectedSubject: String?
    private let idTokenHint: String?
    private let loginHint: String?

    static func make(hostID: String, redirectURI: String, account: OpenAIAccount?) throws -> Self {
        guard validOpaque(hostID, maximum: 256), validRedirect(redirectURI) != nil else {
            throw ClientError.invalid("로그인 호스트 또는 콜백 주소가 올바르지 않습니다.")
        }
        if let account {
            guard validIssuedClient(account.clientID), !account.subject.isEmpty,
                  account.subject.utf8.count <= 1024, account.idToken.utf8.count <= 65_536,
                  account.email.map({ $0.utf8.count <= 320 && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }) ?? true else {
                throw ClientError.invalid("저장된 ChatGPT 계정 정보를 확인하지 못했습니다.")
            }
        }
        return try Self(state: randomSecret(), nonce: randomSecret(), verifier: randomSecret(), hostID: hostID,
                        redirectURI: redirectURI, expectedClientID: account?.clientID,
                        expectedSubject: account?.subject,
                        idTokenHint: account.flatMap { $0.idToken.isEmpty ? nil : $0.idToken }, loginHint: account?.email)
    }

    func authorizationURL() throws -> URL {
        var components = URLComponents(string: "https://auth.openai.com/api/accounts/authorize")!
        var query = [
            URLQueryItem(name: "client_id", value: expectedClientID ?? "dynamic_agent_client"),
            URLQueryItem(name: "ext_agent_host_id", value: hostID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"),
            URLQueryItem(name: "resource", value: "https://api.openai.com/v1"),
            URLQueryItem(name: "state", value: state), URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: Self.pkceChallenge(for: verifier))
        ]
        if expectedClientID == nil {
            query.append(URLQueryItem(name: "agent_name_hint", value: "Nature80 AI Keyboard"))
        } else {
            if let idTokenHint { query.append(URLQueryItem(name: "id_token_hint", value: idTokenHint)) }
            if let loginHint { query.append(URLQueryItem(name: "login_hint", value: loginHint)) }
        }
        components.queryItems = query
        guard let url = components.url else { throw ClientError.invalid("로그인 주소를 생성하지 못했습니다.") }
        return url
    }

    func validateCallback(_ url: URL) throws -> OpenAICallback {
        let failure = ClientError.invalid("로그인 콜백을 안전하게 확인하지 못했습니다. 다시 로그인해 주세요.")
        guard url.absoluteString.utf8.count <= 32_768,
              url.absoluteString.split(separator: "?", maxSplits: 1).first.map(String.init) == redirectURI,
              let expected = Self.validRedirect(redirectURI),
              let incoming = URLComponents(url: url, resolvingAgainstBaseURL: false),
              incoming.scheme == expected.scheme, incoming.host == expected.host, incoming.port == expected.port,
              incoming.percentEncodedPath == expected.percentEncodedPath,
              incoming.user == nil, incoming.password == nil, incoming.fragment == nil,
              let items = incoming.queryItems, items.count <= 32 else { throw failure }
        var values: [String: String] = [:]
        for item in items {
            guard item.name.utf8.count <= 128, let value = item.value, value.utf8.count <= 16_384,
                  values[item.name] == nil else { throw failure }
            values[item.name] = value
        }
        guard let returnedState = values["state"], Self.constantTimeEqual(returnedState, state) else { throw failure }
        if let error = values["error"] {
            if error == "access_denied" { throw ClientError.invalid("ChatGPT 로그인이 취소되었거나 필요한 권한이 허용되지 않았습니다.") }
            throw ClientError.invalid("ChatGPT 로그인을 완료하지 못했습니다. 다시 시도해 주세요.")
        }
        guard let code = values["code"], !code.isEmpty,
              !code.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw failure }
        let clientID: String
        if let expectedClientID {
            if let returned = values["client_id"], !Self.constantTimeEqual(returned, expectedClientID) { throw failure }
            clientID = expectedClientID
        } else {
            guard let issued = values["client_id"], Self.validIssuedClient(issued) else { throw failure }
            clientID = issued
        }
        return OpenAICallback(code: code, clientID: clientID)
    }

    static func pkceChallenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func randomSecret() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw ClientError.invalid("안전한 로그인 정보를 생성하지 못했습니다.")
        }
        return base64URL(Data(bytes))
    }

    private static func validRedirect(_ uri: String) -> URLComponents? {
        guard uri.utf8.count <= 256, let parts = URLComponents(string: uri),
              parts.scheme == "http", parts.host == "127.0.0.1", let port = parts.port,
              (1...65535).contains(port), parts.percentEncodedPath == "/auth/callback",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              uri == "http://127.0.0.1:\(port)/auth/callback" else { return nil }
        return parts
    }

    private static func validOpaque(_ string: String, maximum: Int) -> Bool {
        let bytes = string.utf8
        return !bytes.isEmpty && bytes.count <= maximum && bytes.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 58, 95].contains($0)
        }
    }

    fileprivate static func validIssuedClient(_ string: String) -> Bool {
        string.hasPrefix("oaiapp_") && string.utf8.count > 7 && validOpaque(string, maximum: 256)
    }

    fileprivate static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let first = Array(lhs.utf8), second = Array(rhs.utf8)
        guard first.count == second.count else { return false }
        return zip(first, second).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    fileprivate static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

struct OpenAIIdentity {
    let subject: String
    let email: String?
}

enum OpenAIIDTokenValidator {
    /// JWKS must come from the fixed OpenAI issuer endpoint. Never fetch a URL supplied by a JWT header.
    static func validate(token: String, jwks: Data, clientID: String, nonce: String?,
                         expectedSubject: String?, now: Date) throws -> OpenAIIdentity {
        do {
            return try validateInternal(token: token, jwks: jwks, clientID: clientID,
                                        nonce: nonce, expectedSubject: expectedSubject, now: now)
        } catch {
            // Security/JSON errors can carry source data. Keep all authentication failures static and localized.
            throw ClientError.invalid("ChatGPT 계정의 서명 또는 로그인 정보를 확인하지 못했습니다. 다시 로그인해 주세요.")
        }
    }

    private static func validateInternal(token: String, jwks: Data, clientID: String, nonce: String?,
                                         expectedSubject: String?, now: Date) throws -> OpenAIIdentity {
        guard token.utf8.count <= 65_536, jwks.count <= 262_144,
              OpenAIPendingAuthorization.validIssuedClient(clientID) else { throw InvalidToken() }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw InvalidToken() }
        let headerData = try decodeURL(String(parts[0]), maximum: 4_096)
        let payloadData = try decodeURL(String(parts[1]), maximum: 32_768)
        let signature = try decodeURL(String(parts[2]), maximum: 1_024)
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: headerData)
        guard header.alg == "RS256", !header.kid.isEmpty, header.kid.utf8.count <= 128,
              header.crit == nil, header.b64 == nil || header.b64 == true else { throw InvalidToken() }
        let keySet = try decoder.decode(KeySet.self, from: jwks)
        guard !keySet.keys.isEmpty, keySet.keys.count <= 32 else { throw InvalidToken() }
        let candidates = keySet.keys.filter { $0.kid == header.kid }
        guard candidates.count == 1, let key = candidates.first, key.kty == "RSA",
              key.alg == nil || key.alg == "RS256", key.use == nil || key.use == "sig",
              key.keyOps == nil || key.keyOps!.contains("verify") else { throw InvalidToken() }
        let modulus = try decodeURL(key.n ?? "", maximum: 1_024)
        let exponent = try decodeURL(key.e ?? "", maximum: 8)
        guard (256...1024).contains(modulus.count), let first = modulus.first, first >= 128,
              modulus.last! & 1 == 1, !exponent.isEmpty, exponent.first != 0,
              exponent.last! & 1 == 1, exponent.count > 1 || exponent[0] >= 3 else { throw InvalidToken() }
        let der = sequence(integer(modulus) + integer(exponent))
        var keyError: Unmanaged<CFError>?
        guard let publicKey = SecKeyCreateWithData(der as CFData, [
            kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits: modulus.count * 8
        ] as CFDictionary, &keyError),
        SecKeyIsAlgorithmSupported(publicKey, .verify, .rsaSignatureMessagePKCS1v15SHA256),
        signature.count == modulus.count else { throw InvalidToken() }
        let message = Data((String(parts[0]) + "." + String(parts[1])).utf8)
        var verificationError: Unmanaged<CFError>?
        guard SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                                    message as CFData, signature as CFData, &verificationError) else { throw InvalidToken() }
        // Decode identity only after successful signature verification; never publish unverified claims.
        let claims = try decoder.decode(Claims.self, from: payloadData)
        let timestamp = now.timeIntervalSince1970
        guard timestamp.isFinite, claims.iss == "https://auth.openai.com",
              !claims.sub.isEmpty, claims.sub.utf8.count <= 1024,
              !claims.sub.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !claims.aud.values.isEmpty, claims.aud.values.count <= 16,
              Set(claims.aud.values).count == claims.aud.values.count,
              claims.aud.values.contains(clientID),
              claims.aud.values.count == 1 || claims.azp == clientID,
              claims.azp == nil || claims.azp == clientID,
              claims.exp > 0, claims.exp < 253_402_300_800, Double(claims.exp) > timestamp,
              claims.iat >= 0, claims.iat < claims.exp, Double(claims.iat) <= timestamp + 60 else { throw InvalidToken() }
        if let nbf = claims.nbf {
            guard nbf >= 0, nbf < claims.exp, Double(nbf) <= timestamp + 60 else { throw InvalidToken() }
        }
        if let nonce {
            guard !nonce.isEmpty, let actual = claims.nonce,
                  OpenAIPendingAuthorization.constantTimeEqual(actual, nonce) else { throw InvalidToken() }
        }
        if let expectedSubject {
            guard OpenAIPendingAuthorization.constantTimeEqual(claims.sub, expectedSubject) else { throw InvalidToken() }
        }
        if let email = claims.email {
            guard email.utf8.count <= 320, !email.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw InvalidToken() }
        }
        return OpenAIIdentity(subject: claims.sub, email: claims.email)
    }

    private struct InvalidToken: Error {}
    private struct Header: Decodable {
        let alg: String
        let kid: String
        let crit: [String]?
        let b64: Bool?
    }
    private struct KeySet: Decodable { let keys: [JWK] }
    private struct JWK: Decodable {
        let kid: String?
        let kty: String
        let n: String?
        let e: String?
        let alg: String?
        let use: String?
        let keyOps: [String]?
        enum CodingKeys: String, CodingKey { case kid, kty, n, e, alg, use; case keyOps = "key_ops" }
    }
    private struct Claims: Decodable {
        let iss: String
        let sub: String
        let aud: Audience
        let exp: Int64
        let iat: Int64
        let nbf: Int64?
        let nonce: String?
        let azp: String?
        let email: String?
    }
    private struct Audience: Decodable {
        let values: [String]
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let single = try? value.decode(String.self) { values = [single] }
            else { values = try value.decode([String].self) }
        }
    }

    private static func decodeURL(_ string: String, maximum: Int) throws -> Data {
        let bytes = string.utf8
        guard !bytes.isEmpty, bytes.count <= (maximum * 4 + 2) / 3,
              bytes.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }),
              bytes.count % 4 != 1 else { throw InvalidToken() }
        var encoded = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - bytes.count % 4) % 4)
        guard let result = Data(base64Encoded: encoded), result.count <= maximum,
              OpenAIPendingAuthorization.base64URL(result) == string else { throw InvalidToken() }
        return result
    }

    // Construct a bounded PKCS#1 RSAPublicKey from unsigned JWK integers. No untrusted DER parser is needed.
    private static func integer(_ unsigned: Data) -> Data {
        var value = unsigned
        if let first = value.first, first & 128 != 0 { value.insert(0, at: 0) }
        return Data([0x02]) + length(value.count) + value
    }
    private static func sequence(_ value: Data) -> Data { Data([0x30]) + length(value.count) + value }
    private static func length(_ count: Int) -> Data {
        if count < 128 { return Data([UInt8(count)]) }
        if count < 256 { return Data([0x81, UInt8(count)]) }
        return Data([0x82, UInt8(count >> 8), UInt8(count & 255)])
    }
}
