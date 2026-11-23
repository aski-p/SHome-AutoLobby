import Foundation
import CommonCrypto
import Security

struct LobbyError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct LobbyRegistration {
    let raw: String
    let dong: String
    let ho: String
    let password: String
    let uuids: [UUID]
    let model: String?

    static func parse(_ input: String) throws -> LobbyRegistration {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.utf8.count <= 4096 else { throw LobbyError("QR 데이터가 너무 깁니다.") }
        let p = raw.components(separatedBy: ",")
        guard p.count >= 5, let n = Int(p[3]), (1...20).contains(n),
              p.count == n + 4 || p.count == n + 5 else {
            throw LobbyError("등록 QR 형식: 동,호수,비밀번호,UUID개수,UUID목록[,모델명]. UUID는 최대 20개입니다.")
        }
        guard !p[0].isEmpty, !p[1].isEmpty, !p[2].isEmpty,
              !p[0...2].contains(where: { $0.unicodeScalars.contains(where: { $0.value < 32 }) }) else {
            throw LobbyError("동·호수·비밀번호가 없거나 제어 문자가 포함되어 있습니다.")
        }
        var ids: [UUID] = []
        for value in p[4..<(4+n)] {
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count == 36, let id = UUID(uuidString: text),
                  text.replacingOccurrences(of: "-", with: "").uppercased().hasPrefix("534453484F4D45494F54") else {
                throw LobbyError("sHome Lobby 등록 UUID 형식이 아닙니다.")
            }
            guard !ids.contains(id) else { throw LobbyError("QR에 중복 UUID가 있습니다.") }
            ids.append(id)
        }
        return LobbyRegistration(raw: raw, dong: p[0], ho: p[1], password: p[2], uuids: ids,
                                 model: p.count == n + 5 ? p.last : nil)
    }

    // Android saves encrypt(password), then decrypts, trims and percent-decodes before use.
    // Preserve '+' literally, matching the Android decrypt wrapper.
    var wirePassword: String {
        let trimmed = password.trimmingCharacters(in: CharacterSet(charactersIn: Unicode.Scalar(0)!...Unicode.Scalar(32)!))
        let escaped = trimmed.replacingOccurrences(of: "%(?![0-9A-Fa-f]{2})", with: "%25", options: .regularExpression)
        let bytes = Array(escaped.utf8)
        var decoded: [UInt8] = []
        var i = 0
        while i < bytes.count {
            if bytes[i] == 37, i + 2 < bytes.count,
               let b = UInt8(String(decoding: bytes[(i+1)...(i+2)], as: UTF8.self), radix: 16) {
                decoded.append(b); i += 3
            } else { decoded.append(bytes[i]); i += 1 }
        }
        return String(decoding: decoded, as: UTF8.self)
    }
    var authenticationText: String { "\(dong),\(ho),\(wirePassword)" }
}

enum LobbyProtocol {
    static let characteristic = "7A3D8595-429C-405B-8E39-5523E4C4C145"
    // Client compatibility constants recovered from the supplied 2.0.19 APK.
    // These are not resident credentials and are NOT a secure local storage key.
    static let key: [UInt8] = [73, 72, 80, 74, 84, 42, 42, 54, 55, 56, 57, 42, 49, 50, 51, 52]
    static let iv: [UInt8] = [73, 72, 80, 74, 84, 42, 42, 49, 50, 51, 52, 42, 54, 55, 56, 57]

    static func encrypt(_ text: String) throws -> Data {
        guard !text.isEmpty else { return Data() }
        let input = Array(text.utf8)
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        let capacity = output.count
        var written = 0
        let result = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES),
                             CCOptions(kCCOptionPKCS7Padding), key, key.count, iv,
                             input, input.count, &output, capacity, &written)
        guard result == kCCSuccess else { throw LobbyError("인증 암호화 실패 (\(result)).") }
        // Android Base64.DEFAULT uses LF every 76 columns; trim only the final newline.
        let b64 = Data(output.prefix(written)).base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Data(b64.utf8)
    }

    static func validRSSI(_ rssi: Int) -> Bool { (-127 ... -1).contains(rssi) }
    static func shouldOpen(rssi: Int, threshold: Int, enabled: Bool, busy: Bool,
                           blocked: Bool, now: Date, nextAllowed: Date) -> Bool {
        enabled && !busy && !blocked && validRSSI(rssi) && rssi >= -90 && rssi >= threshold && now >= nextAllowed
    }
}

enum RegistrationStore {
    private static let service = "com.aski.autolobby.registration.v6"
    private static let account = "resident-qr"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
    static func load() throws -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, let raw = String(data: data, encoding: .utf8) else {
            throw LobbyError("등록정보를 읽을 수 없습니다. 재부팅했다면 먼저 잠금을 해제하세요. (\(status))")
        }
        return raw
    }
    static func save(_ raw: String) throws {
        let attrs: [String: Any] = [kSecValueData as String: Data(raw.utf8),
             kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var q = query
            attrs.forEach { q[$0.key] = $0.value }
            let added = SecItemAdd(q as CFDictionary, nil)
            guard added == errSecSuccess else { throw LobbyError("Keychain 저장 실패 (\(added)).") }
        } else if status != errSecSuccess { throw LobbyError("Keychain 갱신 실패 (\(status)).") }
    }
    static func delete() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw LobbyError("등록정보 삭제 실패 (\(result)).") }
    }
}
