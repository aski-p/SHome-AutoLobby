import XCTest

final class KoreanInterfaceTests: XCTestCase {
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
        XCTAssertTrue(app.staticTexts["오프라인 예제"].waitForExistence(timeout: 5))
        attach(app, name: "02-Korean-usage-guide")
        app.buttons["closeUsageGuide"].tap()
        app.buttons["offlineSampleButton"].tap()
        XCTAssertTrue(app.otherElements["offlinePreviewStatus"].exists
                      || app.staticTexts["미리보기 전용 · 키보드 전송 안 함"].exists)
        let approve = app.buttons["approveCodeButton"]
        for _ in 0..<12 {
            if approve.exists { break }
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
}
