import Foundation
import Network

/// A deliberately small HTTP parser. It accepts only an origin-form, bodyless
/// callback request for this listener's exact IPv4 loopback authority.
enum OpenAILoopbackRequestParser {
    static let maximumHeaderBytes = 16_384
    static let maximumQueryBytes = 8_192

    static func parse(_ bytes: Data, port: UInt16) throws -> URL? {
        guard bytes.count <= maximumHeaderBytes else { throw OpenAIAuthError.invalidCallback }
        let terminator = Data([13, 10, 13, 10])
        guard let end = bytes.range(of: terminator) else { return nil }
        guard end.upperBound == bytes.endIndex,
              bytes.allSatisfy({ $0 == 13 || $0 == 10 || (32...126).contains($0) }),
              let header = String(data: bytes, encoding: .ascii) else { throw OpenAIAuthError.invalidCallback }
        let lines = header.components(separatedBy: "\r\n")
        guard let first = lines.first else { throw OpenAIAuthError.invalidCallback }
        let request = first.split(separator: " ", omittingEmptySubsequences: false)
        guard request.count == 3, request[0] == "GET", request[2] == "HTTP/1.1" else {
            throw OpenAIAuthError.invalidCallback
        }
        let target = String(request[1])
        guard target.hasPrefix("/auth/callback?"), !target.contains("#"),
              target.utf8.count <= maximumQueryBytes + 15,
              validPercentEncoding(target) else { throw OpenAIAuthError.invalidCallback }
        var names = Set<String>()
        var host: String?
        for line in lines.dropFirst() where !line.isEmpty {
            guard !line.hasPrefix(" "), !line.hasPrefix("\t"), let colon = line.firstIndex(of: ":") else {
                throw OpenAIAuthError.invalidCallback
            }
            let name = String(line[..<colon]).lowercased()
            guard !name.isEmpty, name.utf8.allSatisfy({
                (97...122).contains($0) || (48...57).contains($0) || $0 == 45
            }), names.insert(name).inserted else { throw OpenAIAuthError.invalidCallback }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name == "host" { host = value }
            if name == "transfer-encoding" || (name == "content-length" && value != "0") {
                throw OpenAIAuthError.invalidCallback
            }
        }
        guard host == "127.0.0.1:\(port)",
              let components = URLComponents(string: "http://127.0.0.1:\(port)\(target)"),
              components.path == "/auth/callback", let items = components.queryItems,
              !items.isEmpty, items.count <= 16 else { throw OpenAIAuthError.invalidCallback }
        var queryNames = Set<String>()
        for item in items {
            guard !item.name.isEmpty, queryNames.insert(item.name).inserted,
                  item.name.utf8.count <= 128, (item.value?.utf8.count ?? 0) <= 4_096,
                  !(item.value ?? "").unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
                throw OpenAIAuthError.invalidCallback
            }
        }
        guard let url = components.url else { throw OpenAIAuthError.invalidCallback }
        return url
    }

    private static func validPercentEncoding(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        var index = 0
        while index < bytes.count {
            if bytes[index] == 37 {
                guard index + 2 < bytes.count, isHex(bytes[index + 1]), isHex(bytes[index + 2]) else { return false }
                index += 3
            } else { index += 1 }
        }
        return true
    }

    private static func isHex(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }
}

/// Never binds 0.0.0.0, localhost, a LAN address, or a custom URL scheme.
/// All continuations and connection bookkeeping belong to the main actor.
@MainActor final class OpenAILoopback {
    private let queue = DispatchQueue(label: "org.nature80.openai.loopback")
    private var listener: NWListener?
    private var port: UInt16?
    private var startup: CheckedContinuation<URL, Error>?
    private var waiting: CheckedContinuation<URL, Error>?
    private var validator: ((URL) throws -> Void)?
    private var captured: URL?
    private var failure: Error?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var connectionTimers: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var lifetime: Task<Void, Never>?

    func start() async throws -> URL {
        guard listener == nil else { throw OpenAIAuthError.listenerUnavailable }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        parameters.allowLocalEndpointReuse = false
        parameters.includePeerToPeer = false
        let newListener = try NWListener(using: parameters)
        listener = newListener
        newListener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection) }
        }
        newListener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready:
                    guard self.failure == nil, let port = self.listener?.port?.rawValue, port != 0,
                          let url = URL(string: "http://127.0.0.1:\(port)/auth/callback") else {
                        self.close(error: OpenAIAuthError.listenerUnavailable)
                        return
                    }
                    self.port = port
                    self.startup?.resume(returning: url)
                    self.startup = nil
                case .failed:
                    self.close(error: OpenAIAuthError.listenerUnavailable)
                default: break
                }
            }
        }
        lifetime = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 180_000_000_000) } catch { return }
            self?.close(error: OpenAIAuthError.timedOut)
        }
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                startup = continuation
                newListener.start(queue: queue)
            }
        }, onCancel: { [weak self] in
            Task { @MainActor in self?.close(error: CancellationError()) }
        })
    }

    func arm(validating: @escaping (URL) throws -> Void) { validator = validating }

    func callback() async throws -> URL {
        if let captured { return captured }
        if let failure { throw failure }
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { waiting = $0 }
        }, onCancel: { [weak self] in
            Task { @MainActor in self?.close(error: CancellationError()) }
        })
    }

    func close(error: Error = CancellationError()) {
        if failure == nil { failure = error }
        lifetime?.cancel()
        lifetime = nil
        listener?.cancel()
        listener = nil
        for timer in connectionTimers.values { timer.cancel() }
        connectionTimers.removeAll()
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        startup?.resume(throwing: error)
        startup = nil
        waiting?.resume(throwing: error)
        waiting = nil
    }

    private func accept(_ connection: NWConnection) {
        guard failure == nil, captured == nil, connections.count < 4 else { connection.cancel(); return }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connectionTimers[id] = Task { @MainActor [weak self, weak connection] in
            do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            if let connection { self?.finish(connection) }
        }
        connection.start(queue: queue)
        receive(connection, accumulated: Data())
    }

    private func receive(_ connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4_096) { [weak self, weak connection] data, _, done, error in
            Task { @MainActor in
                guard let self, let connection, self.connections[ObjectIdentifier(connection)] != nil,
                      let port = self.port else { return }
                var bytes = accumulated
                if let data { bytes.append(data) }
                do {
                    if let url = try OpenAILoopbackRequestParser.parse(bytes, port: port) {
                        guard self.captured == nil, let validator = self.validator else { throw OpenAIAuthError.invalidCallback }
                        try validator(url)
                        self.captured = url
                        self.respond(connection, accepted: true) { [weak self] in
                            guard let self else { return }
                            self.waiting?.resume(returning: url)
                            self.waiting = nil
                        }
                    } else if done || error != nil {
                        self.finish(connection)
                    } else { self.receive(connection, accumulated: bytes) }
                } catch { self.respond(connection, accepted: false, completion: {}) }
            }
        }
    }

    private func respond(_ connection: NWConnection, accepted: Bool, completion: @escaping @MainActor () -> Void) {
        // This response never reflects query parameters, identity, or credentials.
        let body = accepted ? "로그인 응답을 받았습니다. 앱으로 돌아가 주세요." : "올바르지 않은 로그인 응답입니다."
        let response = "HTTP/1.1 \(accepted ? "200 OK" : "400 Bad Request")\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'\r\n\r\n\(body)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self, weak connection] _ in
            Task { @MainActor in
                if let connection { self?.finish(connection) }
                completion()
            }
        })
    }

    private func finish(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        connectionTimers.removeValue(forKey: id)?.cancel()
        connections.removeValue(forKey: id)
        connection.cancel()
    }
}
