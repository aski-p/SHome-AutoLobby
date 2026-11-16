import Foundation
import Security

enum AIProvider: String, CaseIterable, Codable, Identifiable {
    case claude, gpt
    var id: String { rawValue }
    var title: String { self == .claude ? "Claude" : "GPT" }
}

struct CodeBlock: Decodable, Identifiable {
    let id = UUID()
    let language: String
    let code: String
    enum CodingKeys: String, CodingKey { case language, code }
}

struct GenerationResponse: Decodable {
    let blocks: [CodeBlock]
    let provider: AIProvider
    let model: String
    let demo: Bool?
}

private struct GenerationRequest: Encodable {
    let provider: AIProvider
    let prompt: String
    let language: String
}

// Reject all redirects so a relay bearer token cannot follow another origin or downgrade.
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct RelayClient {
    static func endpoint(_ base: String) throws -> URL {
        guard let parts = URLComponents(string: base.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/", let url = parts.url else {
            throw ClientError.invalid("Set an HTTPS relay origin without credentials, path, query or fragment.")
        }
        return url.appendingPathComponent("v1/generate")
    }

    func generate(baseURL: String, provider: AIProvider, prompt: String,
                  language: String) async throws -> GenerationResponse {
        let endpoint = try Self.endpoint(baseURL)
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ClientError.invalid("Enter a question.")
        }
        let token = try RelayTokenStore.read(for: endpoint)
        guard let token, !token.isEmpty else { throw ClientError.invalid("Save this relay's access token in Keychain first.") }
        guard !token.contains("\r"), !token.contains("\n") else { throw ClientError.invalid("Invalid relay token.") }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(GenerationRequest(provider: provider, prompt: prompt, language: language))
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: NoRedirectDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            // Do not surface an untrusted response body, which could contain secrets or prompt text.
            throw ClientError.invalid("Relay request failed. Check the relay configuration and access token.")
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_048_576 else { throw ClientError.invalid("Relay response is too large.") }
            data.append(byte)
        }
        try Task.checkCancellation()
        let result = try JSONDecoder().decode(GenerationResponse.self, from: data)
        guard result.provider == provider, !result.blocks.isEmpty, result.blocks.count <= 64,
              result.blocks.allSatisfy({ !$0.code.isEmpty }) else {
            throw ClientError.invalid("Relay returned an invalid code-block response.")
        }
        return result
    }
}

enum RelayTokenStore {
    private static let service = "org.nature80.experimental.relay"
    // Bind credentials to the HTTPS origin; changing servers never reuses another server's token.
    private static func account(_ endpoint: URL) -> String {
        "https://\(endpoint.host!.lowercased()):\(endpoint.port ?? 443)"
    }
    private static func query(_ endpoint: URL) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account(endpoint)]
    }
    static func read(for endpoint: URL) throws -> String? {
        var attributes = query(endpoint)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let token = String(data: data, encoding: .utf8) else {
            throw ClientError.invalid("Keychain could not read the relay token (\(status)).")
        }
        return token
    }
    static func save(_ token: String, for endpoint: URL) throws {
        guard !token.isEmpty, !token.contains("\r"), !token.contains("\n") else {
            throw ClientError.invalid("Enter a nonempty relay access token without newlines.")
        }
        let attributes = query(endpoint)
        let data = Data(token.utf8)
        let update = SecItemUpdate(attributes as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw ClientError.invalid("Keychain could not update the token (\(update)).") }
        var insert = attributes
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else {
            throw ClientError.invalid("Keychain could not save the relay token.")
        }
    }
    static func delete(for endpoint: URL) throws {
        let status = SecItemDelete(query(endpoint) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ClientError.invalid("Keychain could not delete the relay token (\(status)).")
        }
    }
}
