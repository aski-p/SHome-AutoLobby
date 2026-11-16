import XCTest
import Network
@testable import Nature80Client

final class OpenAILoopbackIntegrationTests: XCTestCase {
    @MainActor
    func testRealLocalListenerAcceptsOnlyThePendingCallbackWithoutOpeningLogin() async throws {
        let listener = OpenAILoopback()
        let timeout = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
            listener.close(error: OpenAIAuthError.timedOut)
        }
        defer { timeout.cancel(); listener.close() }
        let redirect = try await listener.start()
        let pending = try OpenAIPendingAuthorization.make(hostID: "urn:uuid:00000000-0000-4000-8000-000000000001",
                                                        redirectURI: redirect.absoluteString, account: nil)
        listener.arm { url in _ = try pending.validateCallback(url) }
        var callback = URLComponents(url: redirect, resolvingAgainstBaseURL: false)!
        callback.queryItems = [URLQueryItem(name: "state", value: pending.state),
                               URLQueryItem(name: "code", value: "test-only-code"),
                               URLQueryItem(name: "client_id", value: "oaiapp_test_listener")]
        let port = UInt16(callback.port!)
        let client = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        defer { client.cancel() }
        let request = Data("GET \(callback.percentEncodedPath)?\(callback.percentEncodedQuery!) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n".utf8)
        let send = Task {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                client.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        client.stateUpdateHandler = nil
                        client.send(content: request, completion: .contentProcessed { error in
                            if let error { continuation.resume(throwing: error) }
                            else { continuation.resume() }
                        })
                    case .failed(let error):
                        client.stateUpdateHandler = nil
                        continuation.resume(throwing: error)
                    default: break
                    }
                }
                client.start(queue: .main)
            }
        }
        let received = try await listener.callback()
        try await send.value
        let result = try pending.validateCallback(received)
        XCTAssertEqual(result.code, "test-only-code")
        XCTAssertEqual(result.clientID, "oaiapp_test_listener")
    }
}
