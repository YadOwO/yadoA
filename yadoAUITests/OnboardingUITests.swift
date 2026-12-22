import XCTest

/// 验证首次引导的操作：自己往下放、轻点快进、按住暂停、最后点一次进首页，以及跳过。
final class OnboardingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 什么都不碰也能放到最后一幕，点按钮进首页。
    @MainActor
    func testPlaysToTheEndByItself() {
        let app = launchOnboarding()

        XCTAssertTrue(title("One sentence. Recorded.", in: app).waitForExistence(timeout: 30))
        let finish = app.buttons["onboarding-finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 60))
        waitUntilEnabled(finish)
        finish.tap()

        waitForDisappearance(of: finish)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5))
    }

    /// 按住时停在这一幕，松手也不跳；轻点马上到下一幕。
    @MainActor
    func testHoldPausesAndTapSkipsAhead() {
        let app = launchOnboarding()
        let voice = title("One sentence. Recorded.", in: app)
        XCTAssertTrue(voice.waitForExistence(timeout: 30))
        let paper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))

        // 这一幕不到 9 秒，按住 11 秒还在，说明真的停住了
        paper.press(forDuration: 11)
        XCTAssertTrue(voice.exists)

        paper.tap()
        XCTAssertTrue(title("Two taps. Recorded.", in: app).waitForExistence(timeout: 3))
    }

    /// 跳过直接进首页；「下次启动不再出现」由单元测试覆盖。
    @MainActor
    func testSkipEntersHome() {
        let app = launchOnboarding()
        let skip = app.buttons["onboarding-skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 30))

        skip.tap()

        waitForDisappearance(of: skip)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5))
    }

    /// 用英文启动，从头演示引导。
    @MainActor
    private func launchOnboarding() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-testing-in-memory", "--ui-testing-onboarding",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        return app
    }

    /// 某一幕的标题。
    @MainActor
    private func title(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(identifier: "onboarding-title").matching(NSPredicate(format: "label == %@", text)).firstMatch
    }

    /// 等按钮可以点：它要等说明写完才启用。
    @MainActor
    private func waitUntilEnabled(_ element: XCUIElement) {
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: element)
        wait(for: [enabled], timeout: 10)
    }

    /// 等元素消失。
    @MainActor
    private func waitForDisappearance(of element: XCUIElement) {
        let disappeared = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        wait(for: [disappeared], timeout: 5)
    }
}
