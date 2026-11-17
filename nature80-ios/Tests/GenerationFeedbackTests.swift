import XCTest
@testable import Nature80Client

final class GenerationFeedbackTests: XCTestCase {
    @MainActor
    func testLocalFailureHasPersistentFeedbackAndCannotApproveEmptyCode() async {
        let model = ClientModel()
        model.generationKind = .code
        model.connectionMode = .relay
        model.prompt = "Write a hello function"
        model.generate() // Invalid empty origin fails before network, Keychain token reads or BLE.
        for _ in 0..<1_000 where model.isGenerating { await Task.yield() }
        XCTAssertFalse(model.isGenerating)
        XCTAssertEqual(model.generationError, "https://로 시작하는 서버 주소만 입력하세요. 로그인 정보나 추가 경로는 넣지 마세요.")
        XCTAssertEqual(model.generationStatus, model.generationError)
        XCTAssertNotNil(model.generationFailureID)
        XCTAssertTrue(model.preview.isEmpty)
        XCTAssertFalse(model.canApprove)
        XCTAssertFalse(model.canBuffer)
    }

    @MainActor
    func testInactiveCancellationHasItsOwnReasonAndNoFailureAlert() async {
        let model = ClientModel()
        model.generationKind = .code
        model.connectionMode = .relay
        model.prompt = "Write a hello function"
        model.generate()
        model.becameInactive()
        for _ in 0..<1_000 where model.isGenerating { await Task.yield() }
        XCTAssertFalse(model.isGenerating)
        XCTAssertTrue(model.generationStatus.contains("앱이 비활성화되어"))
        XCTAssertNil(model.generationError)
        XCTAssertNil(model.generationFailureID)
        XCTAssertFalse(model.canApprove)
    }
}
