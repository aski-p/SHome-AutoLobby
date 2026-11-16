import XCTest
@testable import Nature80Client

final class ProtocolTests: XCTestCase {
    func testLocalizedErrorsKeepReasonAndDoNotExposeNetworkDetails() {
        let reason = "수신 장치의 물리 확인이 필요합니다."
        XCTAssertEqual(ClientError.userMessage(for: ClientError.invalid(reason)), reason)
        let error = URLError(.cannotConnectToHost, userInfo: [
            NSURLErrorFailingURLStringErrorKey: "https://private.example.invalid/secret-path"
        ])
        let message = ClientError.userMessage(for: error)
        XCTAssertFalse(message.contains("private.example.invalid"))
        XCTAssertFalse(message.contains("secret-path"))
        XCTAssertNotEqual(message, error.localizedDescription)
    }

    // Catch byte-order changes, nonzero flags, and accidental UTF-8/text framing.
    func testPrepareWireBytesMatchIndependentFixture() throws {
        let frame = try BLEFrame(opcode: .prepare, transferID: 0x12345678,
                                 sequence: 0x0201, payload: Data([0xaa, 0xbb]))
        XCTAssertEqual(frame.encoded, Data([0x4e, 1, 2, 0, 0x78, 0x56, 0x34, 0x12,
                                           1, 2, 2, 0, 0xaa, 0xbb]))
    }

    // Catch assuming that a notification contains one entire frame.
    func testFragmentedAndCoalescedFramesDecodeWithoutLoss() throws {
        let bytes = Data([0x4e, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                          0x4e, 1, 8, 0, 1, 0, 0, 0, 0, 0, 0, 0])
        var decoder = FrameDecoder()
        XCTAssertTrue(try decoder.append(bytes.prefix(5)).isEmpty)
        let frames = try decoder.append(bytes.dropFirst(5))
        XCTAssertEqual(frames.map(\.opcode), [.hello, .abort])
        XCTAssertEqual(frames.last?.transferID, 1)
    }

    // Catch unchecked payload allocation and accepting an unsupported version.
    func testMalformedHeadersClearPartialBuffer() throws {
        var decoder = FrameDecoder()
        XCTAssertThrowsError(try decoder.append(Data([0x4e, 1, 3, 0, 1, 0, 0, 0,
                                                       0, 0, 129, 0])))
        let valid = Data([0x4e, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(try decoder.append(valid).count, 1)
        XCTAssertThrowsError(try decoder.append(Data([0x4e, 2, 1, 0, 0, 0, 0, 0,
                                                       0, 0, 0, 0])))
    }

    // Catch accepting stale or cross-transfer acknowledgements.
    func testAcknowledgementRejectsWrongTransferOpcodeSequenceAndError() throws {
        let request = try BLEFrame(opcode: .chunk, transferID: 7, sequence: 2,
                                   payload: Data([65]))
        let payload = Data([3, 2, 3, 0, 0, 0, 0, 0, 0])
        let good = try BLEFrame(opcode: .ack, transferID: 7, sequence: 2, payload: payload)
        XCTAssertNoThrow(try Acknowledgement(frame: good).validate(for: request,
                          states: [.prepared], nextSequence: 3))
        for wrong in [
            try BLEFrame(opcode: .ack, transferID: 8, sequence: 2, payload: payload),
            try BLEFrame(opcode: .ack, transferID: 7, sequence: 3, payload: payload),
            try BLEFrame(opcode: .ack, transferID: 7, sequence: 2,
                         payload: Data([4, 2, 3, 0, 0, 0, 0, 0, 0])),
            try BLEFrame(opcode: .ack, transferID: 7, sequence: 2,
                         payload: Data([3, 2, 3, 0, 0, 0, 0, 0, 3]))
        ] {
            XCTAssertThrowsError(try Acknowledgement(frame: wrong).validate(for: request,
                                  states: [.prepared], nextSequence: 3))
        }
    }

    // Catch accidentally allowing Unicode, CR, shell control keys or an empty payload.
    func testTypingLimitsPermitOnlyPrintableASCIIAndLFTab() throws {
        XCTAssertEqual(try ApprovedCode.validate("{}[]()<>;:'\"\\\n\t"),
                       Data("{}[]()<>;:'\"\\\n\t".utf8))
        for code in ["", "한글", "é", "a\r\n", "\0", "\u{1b}", "\u{7f}",
                     String(repeating: "a", count: 16385)] {
            XCTAssertThrowsError(try ApprovedCode.validate(code))
        }
        XCTAssertNoThrow(try ApprovedCode.validate(String(repeating: "a", count: 16384)))
    }

    // Catch approval that can survive an edit or bind to normalization instead of exact bytes.
    func testApprovalBindsExactPreview() throws {
        let approval = try ApprovedCode(code: "print(1)\n")
        XCTAssertTrue(approval.matches("print(1)\n"))
        XCTAssertFalse(approval.matches("print(2)\n"))
        XCTAssertFalse(approval.matches("print(1)"))
    }

    func testRelayEndpointRejectsCleartextAndEmbeddedCredentials() throws {
        XCTAssertThrowsError(try RelayClient.endpoint("http://example.org"))
        XCTAssertThrowsError(try RelayClient.endpoint("https://user:pass@example.org"))
        XCTAssertEqual(try RelayClient.endpoint("https://example.org").absoluteString,
                       "https://example.org/v1/generate")
    }

    // Catch silently treating the server's synthetic offline response as live code.
    @MainActor
    func testDemoResponseCannotBeApprovedOrBuffered() throws {
        let json = Data(#"{"blocks":[{"language":"python","code":"print(1)\n"}],"provider":"claude","model":"offline-demo","demo":true}"#.utf8)
        let response = try JSONDecoder().decode(GenerationResponse.self, from: json)
        XCTAssertEqual(response.demo, true)
        let model = ClientModel() // Does not create a Bluetooth central manager.
        model.provider = .claude
        try model.acceptGeneratedResponse(response)
        XCTAssertTrue(model.isMockPreview)
        model.reviewedSetup = true
        XCTAssertFalse(model.canApprove)
        model.approve()
        XCTAssertNil(model.approval)
        XCTAssertFalse(model.canBuffer)
    }

    // Catch keeping an approval after changing the bytes, provider or selected block.
    @MainActor
    func testEditsProviderAndBlockSelectionInvalidateApproval() throws {
        let json = Data(#"{"blocks":[{"language":"python","code":"print(1)\n"},{"language":"python","code":"print(2)\n"}],"provider":"claude","model":"test-model","demo":false}"#.utf8)
        let response = try JSONDecoder().decode(GenerationResponse.self, from: json)
        let model = ClientModel()
        model.provider = .claude
        try model.acceptGeneratedResponse(response)
        model.reviewedSetup = true
        model.approve()
        XCTAssertNotNil(model.approval)
        model.preview += "# reviewed change\n"
        XCTAssertNil(model.approval)
        XCTAssertFalse(model.reviewedSetup)
        model.reviewedSetup = true
        model.approve()
        XCTAssertNotNil(model.approval)
        model.selectBlock(response.blocks[1].id)
        XCTAssertNil(model.approval)
        model.reviewedSetup = true
        model.approve()
        XCTAssertNotNil(model.approval)
        model.provider = .gpt
        XCTAssertNil(model.approval)
        XCTAssertFalse(model.reviewedSetup)
    }
}
