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
    func testDecodedControlsAndEscapedDuplicateKeys() throws {
        let controls = valid.replacingOccurrences(of: #"print(1)\n"#, with: #"a\n\tb"#)
        XCTAssertEqual(Array(try TaskPlanParser.parse(response(controls).blocks).steps[0].text.utf8), [97, 10, 9, 98])
        let duplicate = valid.replacingOccurrences(of: #""action":"type_text""#,
            with: #""action":"type_text","act\u0069on":"type_text""#)
        XCTAssertThrowsError(try TaskPlanParser.parse(response(duplicate).blocks))
        let second = #",{"id":"two","title":"두 번째","preconditions":["확인"],"action":"key_chord","text":"x"}"#
        let badLater = valid.replacingOccurrences(of: "]}", with: second + "]}")
        XCTAssertThrowsError(try TaskPlanParser.parse(response(badLater).blocks))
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
    @MainActor func testSelectingAnotherStepRequiresNewApprovalAndNeverSends() throws {
        let second = #",{"id":"two","title":"두 번째","preconditions":["다른 커서 확인"],"action":"type_text","text":"next"}"#
        let model = ClientModel()
        try model.acceptGeneratedPlan(response(valid.replacingOccurrences(of: "]}", with: second + "]}")))
        model.reviewedSetup = true; model.approve()
        XCTAssertNotNil(model.approval)
        model.selectBlock(model.blocks[1].id)
        XCTAssertEqual(model.preview, "next")
        XCTAssertEqual(model.selectedTaskStep?.id, "two")
        XCTAssertNil(model.approval)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(model.sentBytes, 0)
    }
    @MainActor func testDemoPlanRemainsPreviewOnly() throws {
        let model = ClientModel()
        let demo = GenerationResponse(blocks: response(valid).blocks, provider: .gpt, model: "demo", demo: true)
        try model.acceptGeneratedPlan(demo)
        model.reviewedSetup = true; model.approve()
        XCTAssertFalse(model.canApprove)
        XCTAssertNil(model.approval)
    }
    @MainActor func testOfflinePlanWorksWithoutGPTButCannotApproveOrSend() {
        let model = ClientModel()
        model.connectionMode = .relay
        model.provider = .claude
        model.loadMockPreview()
        XCTAssertEqual(model.taskPlan?.steps.count, 2)
        XCTAssertTrue(model.modelName.contains("AI 호출 없음"))
        XCTAssertTrue(model.isMockPreview)
        XCTAssertEqual(model.preview, model.taskPlan?.steps.first?.text)
        model.selectBlock(model.blocks[1].id)
        XCTAssertEqual(model.preview, model.taskPlan?.steps[1].text)
        model.reviewedSetup = true
        model.approve(); model.bufferApprovedCode(); model.start()
        XCTAssertNil(model.approval)
        XCTAssertFalse(model.canBuffer)
        XCTAssertEqual(model.sentBytes, 0)
        XCTAssertEqual(model.phase, .idle)
        model.generationKind = .code
        model.loadMockPreview()
        XCTAssertNil(model.taskPlan)
        XCTAssertEqual(model.blocks.first?.language, "python")
        XCTAssertTrue(model.isMockPreview)
    }
    func testPlanRequestIncludesChosenLanguageWithoutChangingCodeDefault() throws {
        let request = try ChatGPTClient.request(accessToken: "fixture", model: "fixture", prompt: "task", language: "swift", kind: .taskPlan)
        let body = try XCTUnwrap(request.httpBody)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let instructions = try XCTUnwrap(object["instructions"] as? String)
        XCTAssertTrue(instructions.contains("Requested programming language: swift"))
        XCTAssertTrue(instructions.contains("type_text"))
    }
}
