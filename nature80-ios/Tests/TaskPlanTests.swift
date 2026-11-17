import XCTest
@testable import Nature80Client

final class TaskPlanTests: XCTestCase {
    private func response(_ json: String) -> GenerationResponse {
        GenerationResponse(blocks: [CodeBlock(language: "json", code: json)], provider: .gpt, model: "fixture", demo: false)
    }
    private let valid = #"{"version":1,"summary":"함수 입력","steps":[{"id":"one","title":"첫 단계","preconditions":["빈 편집기에 커서를 두세요"],"action":"type_text","text":"print(1)\n"}]}"#
    func testPlanPreservesActualModelTextAndPreconditions() throws {
        let plan = try TaskPlanParser.parse(response(valid).blocks)
        XCTAssertEqual(plan.summary, "함수 입력")
        XCTAssertEqual(plan.steps[0].text, "print(1)\n")
        XCTAssertEqual(plan.steps[0].preconditions, ["빈 편집기에 커서를 두세요"])
        XCTAssertEqual(plan.originalJSON, valid)
    }
    func testUnsupportedActionOrSchemaRejectsWholePlan() {
        for bad in [valid.replacingOccurrences(of: "type_text", with: "key_chord"),
                    valid.replacingOccurrences(of: "\"version\":1", with: "\"version\":2"),
                    valid.replacingOccurrences(of: "\"version\":1", with: "\"version\":true"),
                    valid.replacingOccurrences(of: "\"version\":1", with: "\"version\":1,\"version\":1"),
                    valid.replacingOccurrences(of: "\"summary\"", with: "\"unknown\""),
                    valid.replacingOccurrences(of: "print(1)", with: "한글"),
                    valid.replacingOccurrences(of: "print(1)", with: String(repeating: "x", count: 16385))] {
            XCTAssertThrowsError(try TaskPlanParser.parse(response(bad).blocks))
        }
        XCTAssertThrowsError(try TaskPlanParser.parse(response(valid).blocks + response(valid).blocks))
    }
    @MainActor func testStepEditAndAccountChangeInvalidateApprovalAndPlan() throws {
        let model = ClientModel()
        try model.acceptGeneratedPlan(response(valid))
        XCTAssertEqual(model.preview, "print(1)\n")
        model.reviewedSetup = true
        model.approve()
        XCTAssertNotNil(model.approval)
        model.preview += "x"
        XCTAssertNil(model.approval)
        XCTAssertTrue(model.selectedStepWasEdited)
        model.authenticationChanged()
        XCTAssertNil(model.taskPlan)
        XCTAssertTrue(model.preview.isEmpty)
        XCTAssertFalse(model.canApprove)
    }
    @MainActor func testBadReplacementPlanCannotLeaveOldApproval() throws {
        let model = ClientModel()
        try model.acceptGeneratedPlan(response(valid))
        model.reviewedSetup = true; model.approve()
        XCTAssertThrowsError(try model.acceptGeneratedPlan(response(valid.replacingOccurrences(of: "type_text", with: "launch_app"))))
        XCTAssertNil(model.approval)
        XCTAssertNil(model.taskPlan)
        XCTAssertTrue(model.preview.isEmpty)
    }
}
