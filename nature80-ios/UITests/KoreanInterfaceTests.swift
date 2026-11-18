import XCTest

final class KoreanInterfaceTests: XCTestCase {
    func testMacroRehearsalRequiresManualKeyAndMatchesWithoutDevice() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let open = app.buttons["openMacroRehearsal"]
        for _ in 0..<6 {
            if open.isHittable { break }
            app.swipeUp()
        }
        open.tap()
        let action = app.buttons["macroNextAction"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertEqual(action.label, "가상 키보드에 저장")
        action.tap()
        XCTAssertEqual(action.label, "USB 전환 시뮬레이션")
        action.tap()
        XCTAssertEqual(action.label, "가상 매크로 키 누르기")
        XCTAssertFalse(app.staticTexts["macroExactMatch"].exists)
        action.tap()
        let completed = NSPredicate(format: "label == %@", "새 연습 시작")
        expectation(for: completed, evaluatedWith: action)
        waitForExpectations(timeout: 5)
        let match = app.descendants(matching: .any)["macroExactMatch"].firstMatch
        for _ in 0..<6 {
            if match.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(match.exists)
        attach(app, name: "Aura-Macro-Exact-Local-Replay")
        app.buttons["closeMacroRehearsal"].tap()
        XCTAssertTrue(app.buttons["emergencyStopButton"].exists)
    }

    func testDisabledGenerationExplainsMissingPrerequisiteAfterPromptEntry() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let prompt = app.textViews["AI에 보낼 질문"]
        for _ in 0..<15 {
            if prompt.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(prompt.exists)
        prompt.tap()
        prompt.typeText("Write a sorting function")
        app.buttons["dismissPromptKeyboardButton"].tap()
        let generate = app.buttons["generateCodeButton"]
        XCTAssertTrue(generate.exists)
        XCTAssertFalse(generate.isEnabled)
        XCTAssertTrue(app.descendants(matching: .any)["generationBlockReason"].exists)
        attach(app, name: "07-Generation-prerequisite-explained")
    }

    func testEmptyPreviewExplainsThatNoCodeHasBeenGenerated() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let empty = app.staticTexts["아직 제안된 작업 계획이 없습니다."]
        for _ in 0..<15 {
            if empty.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(empty.exists)
        XCTAssertFalse(app.staticTexts["1~16,384바이트의 코드를 선택한 뒤 승인하세요."].exists)
        attach(app, name: "05-Empty-generation-explained")
    }

    func testGenerationFailureIsVisibleWithoutFindingBottomStatus() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["settingsButton"].tap()
        let mode = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "연결 방식")).firstMatch
        for _ in 0..<6 {
            if mode.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(mode.exists)
        mode.tap()
        app.buttons["기존 API 서버"].tap()
        app.buttons["closeSettingsButton"].tap()
        let kind = app.segmentedControls["generationKindPicker"]
        for _ in 0..<12 {
            if kind.isHittable { break }
            app.swipeUp()
        }
        kind.buttons["코드 생성"].tap()
        let prompt = app.textViews["AI에 보낼 질문"]
        for _ in 0..<15 {
            if prompt.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(prompt.exists)
        prompt.tap()
        prompt.typeText("Write a hello function")
        app.buttons["dismissPromptKeyboardButton"].tap()
        let generate = app.buttons["generateCodeButton"]
        for _ in 0..<5 {
            if generate.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(generate.isEnabled)
        generate.tap() // Empty relay origin fails locally, before credentials/network/BLE.
        let alert = app.alerts["코드 생성 실패"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts["https://로 시작하는 서버 주소만 입력하세요. 로그인 정보나 추가 경로는 넣지 마세요."].exists)
        attach(app, name: "06-Generation-error-shown-immediately")
        alert.buttons["확인"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["generationErrorMessage"].exists)
        let approve = app.buttons["approveCodeButton"]
        for _ in 0..<12 {
            if approve.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(approve.exists)
        XCTAssertFalse(approve.isEnabled)
    }

    private func attach(_ app: XCUIApplication, name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
    func testKoreanGuideAndOfflinePreviewDoNotEnableTransmission() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let guide = app.buttons["usageGuideButton"]
        XCTAssertTrue(guide.waitForExistence(timeout: 10))
        attach(app, name: "01-Korean-home")
        guide.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "오프라인 예제")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(identifier: "emergencyStopButton").allElementsBoundByIndex.contains { $0.isHittable && $0.isEnabled })
        attach(app, name: "02-Korean-usage-guide")
        app.buttons["closeUsageGuide"].tap()
        app.buttons["offlineSampleButton"].tap()
        XCTAssertTrue(app.otherElements["offlinePreviewStatus"].exists
                      || app.staticTexts["미리보기 전용 · 키보드 전송 안 함"].exists)
        XCTAssertTrue(app.staticTexts["taskPlanSummary"].exists)
        XCTAssertTrue(app.buttons["inputStepButton-1"].exists)
        let secondStep = app.buttons["inputStepButton-2"]
        for _ in 0..<8 {
            if secondStep.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(secondStep.isHittable)
        secondStep.tap()
        XCTAssertEqual(secondStep.value as? String, "선택됨")
        attach(app, name: "13-Offline-task-plan-two-steps")
        let approve = app.buttons["approveCodeButton"]
        for _ in 0..<12 {
            if approve.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(approve.exists)
        XCTAssertFalse(approve.isEnabled)
        attach(app, name: "03-Offline-preview-approval-disabled")
    }

    func testSubscriptionConnectionControlsDoNotClaimAuthenticationBeforeLogin() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.buttons["settingsButton"].tap()
        let signIn = app.buttons["chatGPTSignInButton"]
        for _ in 0..<5 {
            if signIn.exists { break }
            app.swipeUp()
        }
        XCTAssertTrue(signIn.exists)
        XCTAssertTrue(signIn.isEnabled)
        XCTAssertFalse(app.staticTexts["ChatGPT 구독 사용 중"].exists)
        attach(app, name: "04-ChatGPT-official-sign-in-disconnected")
    }
    func testCodeCopyAndPersistentStopWithoutApproval() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let stop = app.buttons["emergencyStopButton"]
        XCTAssertTrue(stop.isHittable)
        app.buttons["offlineSampleButton"].tap()
        let copy = app.buttons["copyCodeButton"]
        for _ in 0..<8 {
            if copy.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(copy.isHittable)
        copy.tap()
        XCTAssertTrue(app.buttons["copyCodeButton"].label.contains("복사됨"))
        XCTAssertTrue(stop.isHittable)
        let send = app.buttons["sendApprovedCodeButton"]
        for _ in 0..<10 {
            if send.isHittable { break }
            app.swipeUp()
        }
        XCTAssertFalse(send.isEnabled)
        XCTAssertTrue(stop.isEnabled)
        attach(app, name: "08-Copy-and-persistent-stop")
    }

    func testDarkAppearanceAndLargeTextKeepEmergencyActionVisible() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-keyboardAppearance", "dark", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.buttons["emergencyStopButton"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["emergencyStopButton"].isHittable)
        XCTAssertTrue(app.buttons["settingsButton"].isHittable)
        XCTAssertTrue(app.staticTexts["accessibleIntroduction"].isHittable)
        XCTAssertFalse(app.staticTexts["GPT와 작업을 정하고,\n키보드로 실행하세요."].exists)
        attach(app, name: "09-Dark-large-text-home")
        app.buttons["settingsButton"].tap()
        XCTAssertTrue(app.buttons["closeSettingsButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(identifier: "emergencyStopButton").allElementsBoundByIndex.contains { $0.isHittable && $0.isEnabled })
        attach(app, name: "10-Dark-large-text-settings")
    }

    func testAppearanceSelectionPersistsAfterRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        // Restore the real preference even if an assertion fails, without test-only state hooks.
        addTeardownBlock {
            app.terminate()
            app.launch()
            app.buttons["settingsButton"].tap()
            app.buttons["appearancePicker"].tap()
            app.buttons["시스템"].tap()
        }
        app.buttons["settingsButton"].tap()
        app.buttons["appearancePicker"].tap()
        app.buttons["다크"].tap()
        XCTAssertEqual(app.buttons["appearancePicker"].value as? String, "다크")
        app.buttons["closeSettingsButton"].tap()
        attach(app, name: "11-Selected-dark-home")
        app.terminate()
        app.launch()
        app.buttons["settingsButton"].tap()
        XCTAssertEqual(app.buttons["appearancePicker"].value as? String, "다크")
        app.buttons["appearancePicker"].tap()
        app.buttons["라이트"].tap()
        XCTAssertEqual(app.buttons["appearancePicker"].value as? String, "라이트")
        app.buttons["closeSettingsButton"].tap()
        attach(app, name: "12-Selected-light-home")
    }
}
