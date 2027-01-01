import XCTest

/// 首页小纸条上登错账号的提醒：点开看说明，去设置，以及点「×」收起。
final class AccountMismatchUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 固定写着「会员绑在另一个账号」启动；真的登错账号在自动化里造不出来，用「开发」页的开关。
    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "--ui-testing-in-memory",
            "--ui-testing-home-fixture",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-developer.accountMismatch", "membership",
            "-home.hint.quietDay", "0",
            "-home.hint.mismatchCounts", "{}"
        ]
        app.launch()
        return app
    }

    @MainActor
    func testOpensExplanationAndSettings() {
        let app = launch()
        let hint = app.buttons["home-account-mismatch"]
        XCTAssertTrue(hint.waitForExistence(timeout: 15))
        attachScreenshot(of: app, name: "slip")

        hint.tap()
        let settings = app.buttons["account-mismatch-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["account-mismatch-feedback"].exists)
        attachScreenshot(of: app, name: "sheet")

        settings.tap()
        XCTAssertTrue(app.buttons["settings-rate-app"].waitForExistence(timeout: 5))
        XCTAssertFalse(settings.exists)
    }

    @MainActor
    func testDismissesHint() {
        let app = launch()
        let hint = app.buttons["home-account-mismatch"]
        XCTAssertTrue(hint.waitForExistence(timeout: 15))

        app.buttons["home-hint-dismiss"].tap()
        XCTAssertTrue(hint.waitForNonExistence(timeout: 5))
    }

    /// 存一张截图，跑完可以从结果包里看样子。
    @MainActor
    private func attachScreenshot(of app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
