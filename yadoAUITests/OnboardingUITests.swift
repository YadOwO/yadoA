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

    /// 一年那一幕：在卡片里横着拖不会快进，停 2.6 秒后照样自己往下放。
    @MainActor
    func testDraggingTheYearDoesNotSkip() {
        let app = launchOnboarding()
        let paper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        XCTAssertTrue(title("One sentence. Recorded.", in: app).waitForExistence(timeout: 30))
        paper.tap()
        XCTAssertTrue(title("Two taps. Recorded.", in: app).waitForExistence(timeout: 3))
        paper.tap()
        let year = title("Keep going, and", in: app)
        XCTAssertTrue(year.waitForExistence(timeout: 3))

        // 折线约 4 秒画完，画完才能拖，按早了只会让画面停住；画完后这一幕还停约 1.7 秒，在这段时间里开始拖
        Thread.sleep(forTimeInterval: 4.3)
        paper.press(
            forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45)),
            withVelocity: .slow,
            thenHoldForDuration: 3
        )
        XCTAssertTrue(year.exists)
        XCTAssertTrue(app.buttons["onboarding-finish"].waitForExistence(timeout: 10))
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

    /// 某一幕的标题，按开头匹配：多行标题里带换行，只传第一行即可。
    @MainActor
    private func title(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(identifier: "onboarding-title").matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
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
