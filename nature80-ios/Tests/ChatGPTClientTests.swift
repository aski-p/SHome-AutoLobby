import XCTest
@testable import Nature80Client

final class ChatGPTClientTests: XCTestCase {
    func testCompletedResponsesJSONCanBeReadWithoutSSEFraming() throws {
        let response: [String: Any] = ["object": "response", "status": "completed", "error": NSNull(), "output": [
            ["type": "message", "content": [["type": "output_text", "text": "```javascript\nconst sorted = [3, 1, 2].sort((a, b) => a - b);\n```"]]]
        ]]
        let data = try JSONSerialization.data(withJSONObject: response, options: .prettyPrinted)
        var stream = ChatGPTStream()
        for byte in data { try stream.consume(byte) }
        let blocks = try CodeFenceParser.extract(stream.finish())
        XCTAssertEqual(blocks.first?.language, "javascript")
        XCTAssertTrue(blocks.first?.code.contains("a - b") == true)
    }

    func testGenerateAcceptsCompletedJSONFromHTTP200() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CompletedJSONFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        let response = try await ChatGPTClient.generate(accessToken: "fixture-only-token", model: "fixture-model",
                                                       prompt: "synthetic question", language: "javascript", transport: session)
        XCTAssertEqual(response.provider, .gpt)
        XCTAssertEqual(response.blocks.first?.code, "const result = 1;\n")
        XCTAssertEqual(response.demo, false)
    }

    func testGenerateRejectsHTMLAndShowsOnlySafeResponseMetadata() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HTMLFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        do {
            _ = try await ChatGPTClient.generate(accessToken: "fixture-only-token", model: "fixture-model",
                                                prompt: "synthetic question", language: "javascript", transport: session)
            XCTFail("HTML must never become generated code")
        } catch {
            let message = ClientError.userMessage(for: error)
            XCTAssertTrue(message.contains("HTTP 200"))
            XCTAssertTrue(message.contains("text/html"))
            XCTAssertTrue(message.contains("req_fixture_response"))
            XCTAssertFalse(message.contains("fixture-private-prompt"))
            XCTAssertFalse(message.contains("fixture-only-token"))
        }
    }

    func testJSONFallbackRejectsIncompleteErrorAndUnrelatedBodies() throws {
        let responses: [[String: Any]] = [
            ["object": "response", "status": "incomplete", "output": []],
            ["object": "response", "status": "completed", "error": NSNull(), "output": []],
            ["object": "response", "status": "completed", "output": [["type": "message", "content": [["type": "refusal", "refusal": "fixture refusal"]]]]],
            ["object": "response", "status": "failed", "error": ["code": "subscription_sharing_usage_limit_exceeded"]],
            ["detail": "fixture-private-detail"],
            ["object": "chat.completion", "status": "completed", "choices": []]
        ]
        for response in responses {
            var stream = ChatGPTStream()
            let data = try JSONSerialization.data(withJSONObject: response)
            do {
                for byte in data { try stream.consume(byte) }
                _ = try stream.finish()
                XCTFail("A body without completed Responses output must be rejected")
            } catch { }
        }
    }

    func testHTTPFailureShowsStatusWithoutEchoingProviderDetailOrCredentials() {
        let body = Data(#"{"detail":"fixture-secret-token and private prompt"}"#.utf8)
        let message = ChatGPTClient.failure(status: 503, data: body).localizedDescription
        XCTAssertTrue(message.contains("HTTP 503"))
        XCTAssertFalse(message.contains("fixture-secret-token"))
        XCTAssertFalse(message.contains("private prompt"))
        let invalid = Data(#"{"error":{"code":"unsupported_parameter","param":"temperature","message":"private prompt"}}"#.utf8)
        let invalidMessage = ChatGPTClient.failure(status: 400, data: invalid).localizedDescription
        XCTAssertTrue(invalidMessage.contains("HTTP 400"))
        XCTAssertTrue(invalidMessage.contains("unsupported_parameter"))
        XCTAssertTrue(invalidMessage.contains("temperature"))
        XCTAssertFalse(invalidMessage.contains("private prompt"))
        let withID = ChatGPTClient.failure(status: 503, data: body, requestID: "req_fixture_123").localizedDescription
        XCTAssertTrue(withID.contains("req_fixture_123"))
        let unsafe = Data(#"{"error":{"code":"unsafe\nfield","param":"not a field","message":"fixture-secret"}}"#.utf8)
        let safeMessage = ChatGPTClient.failure(status: 400, data: unsafe, requestID: "https://private.invalid/token").localizedDescription
        XCTAssertFalse(safeMessage.contains("unsafe"))
        XCTAssertFalse(safeMessage.contains("fixture-secret"))
        XCTAssertFalse(safeMessage.contains("private.invalid"))
    }

    func testOAuthRequestUsesOfficialStreamWithoutUnsupportedParameters() throws {
        let req = try ChatGPTClient.request(accessToken: "test-only-token", model: "account-model", prompt: "synthetic question", language: "python")
        XCTAssertEqual(req.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer test-only-token")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: req.httpBody!) as? [String: Any])
        XCTAssertEqual(json["store"] as? Bool, false)
        XCTAssertEqual(json["stream"] as? Bool, true)
        XCTAssertNotNil(json["input"] as? [[String: Any]])
        XCTAssertNil(json["max_output_tokens"])
        XCTAssertNil(json["previous_response_id"])
    }

    func testCatalogUsesVisibleSlugsInServerOrder() throws {
        let data = Data(#"{"models":[{"slug":"second","display_name":"Second","visibility":"list"},{"slug":"hidden","display_name":"Hidden","visibility":"hidden"},{"slug":"first","display_name":"First","visibility":"list"}]}"#.utf8)
        XCTAssertEqual(try ChatGPTClient.parseModels(data).map(\.slug), ["second", "first"])
        XCTAssertThrowsError(try ChatGPTClient.parseModels(Data(#"{"data":[]}"#.utf8)))
    }

    func testStreamRequiresTerminalCompletionAndExtractsOnlyCode() throws {
        let delta: [String: Any] = ["type": "response.output_text.delta", "delta": "explanation\n```python\nprint(1)\n```\n"]
        let completed: [String: Any] = ["type": "response.completed", "response": ["status": "completed"]]
        func event(_ value: [String: Any]) throws -> Data {
            var data = Data("data: ".utf8); data.append(try JSONSerialization.data(withJSONObject: value)); data.append(Data("\n\n".utf8)); return data
        }
        var stream = ChatGPTStream()
        for byte in try event(delta) { try stream.consume(byte) }
        XCTAssertThrowsError(try stream.finish())
        for byte in try event(completed) { try stream.consume(byte) }
        let blocks = try CodeFenceParser.extract(stream.finish())
        XCTAssertEqual(blocks.map(\.code), ["print(1)\n"])
        XCTAssertThrowsError(try CodeFenceParser.extract("explanation only"))
        XCTAssertThrowsError(try CodeFenceParser.extract("```py\nx=1"))
    }

    func testFailureAfterPartialTextNeverReturnsCode() throws {
        let data = Data("data: {\"type\":\"response.output_text.delta\",\"delta\":\"partial\"}\n\ndata: {\"type\":\"response.failed\",\"response\":{\"error\":{\"code\":\"subscription_sharing_usage_limit_exceeded\"}}}\n\n".utf8)
        var stream = ChatGPTStream()
        XCTAssertThrowsError(try data.forEach { try stream.consume($0) })
        XCTAssertThrowsError(try stream.finish())
    }

    func testMultipleBlocksAndUnicodePreservedForReview() throws {
        let blocks = try CodeFenceParser.extract("설명\n```py\n# 한글\n```\n~~~java\nint n=1;\n~~~\n")
        XCTAssertEqual(blocks.map(\.language), ["py", "java"])
        XCTAssertEqual(blocks[0].code, "# 한글\n")
        XCTAssertThrowsError(try ApprovedCode.validate(blocks[0].code))
    }
}

// All traffic in these injected sessions is intercepted; no fixture token can
// reach a network service, even if the production URL changes accidentally.
private class ResponsesFixtureProtocol: URLProtocol {
    class var fixtureBody: Data { Data() }
    class var fixtureType: String { "application/json" }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": Self.fixtureType, "x-request-id": "req_fixture_response"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.fixtureBody)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { }
}

private final class CompletedJSONFixtureProtocol: ResponsesFixtureProtocol {
    override class var fixtureBody: Data {
        try! JSONSerialization.data(withJSONObject: [
            "object": "response", "status": "completed", "error": NSNull(),
            "output": [["type": "message", "status": "completed", "content": [[
                "type": "output_text", "text": "```javascript\nconst result = 1;\n```"
            ]]]]
        ])
    }
}

private final class HTMLFixtureProtocol: ResponsesFixtureProtocol {
    override class var fixtureType: String { "text/html; charset=utf-8" }
    override class var fixtureBody: Data { Data("<html>fixture-private-prompt</html>".utf8) }
}
