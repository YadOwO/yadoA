import XCTest

/// 验证首次引导的操作：自己往下放、轻点快进、按住暂停、放完「说一句」停下来问权限、最后点一次进首页，以及跳过。
///
/// 系统授权框里点「允许」的那条路要真机验收；这里只走「暂不使用」。
final class OnboardingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 除了问权限那一下，什么都不碰也能放到最后一幕，点按钮进首页；账本还空着，首页问第一笔。
    @MainActor
    func testPlaysToTheEndByItself() {
        let app = launchOnboarding()

        XCTAssertTrue(title("One sentence. Recorded.", in: app).waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["onboarding-skip"].waitForExistence(timeout: 5))
        declineVoiceAsk(in: app)
        let finish = app.buttons["onboarding-finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 60))
        waitUntilEnabled(finish)
        finish.tap()

        waitForDisappearance(of: finish)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["home-first-question"].waitForExistence(timeout: 5))
    }

    /// 按住时停在这一幕，松手也不跳；轻点马上停到问权限，这时点别处不往下走，答完才到下一幕。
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
        let ask = app.buttons["onboarding-voice-ask"]
        XCTAssertTrue(ask.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["onboarding-skip"].exists)
        paper.tap()
        XCTAssertTrue(ask.exists)
        XCTAssertTrue(voice.exists)

        declineVoiceAsk(in: app)
        XCTAssertTrue(title("Two taps. Recorded.", in: app).waitForExistence(timeout: 3))
    }

    /// 一年那一幕：横着拖再松手不会快进，之后照样自己往下放。
    @MainActor
    func testDraggingTheYearDoesNotSkip() {
        let app = launchOnboarding()
        let paper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        XCTAssertTrue(title("One sentence. Recorded.", in: app).waitForExistence(timeout: 30))
        paper.tap()
        declineVoiceAsk(in: app)
        XCTAssertTrue(title("Two taps. Recorded.", in: app).waitForExistence(timeout: 3))
        paper.tap()
        let year = title("Keep going, and", in: app)
        XCTAssertTrue(year.waitForExistence(timeout: 3))

        // 标题一出现就拖，不去赶折线画完后那一秒多；这时画面会停住，松手不能快进。拖豆子后多停 2.6 秒由单元测试覆盖
        paper.press(
            forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45)),
            withVelocity: .slow,
            thenHoldForDuration: 3
        )
        XCTAssertTrue(year.exists)
        XCTAssertTrue(app.buttons["onboarding-finish"].waitForExistence(timeout: 15))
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
            // 别的用例同意过 AI 记账说明时会留在模拟器里，这里当作没同意过，保证先弹小卡
            "-ai.processingConsentUserIDs.2026-12-29", "()",
        ]
        // 麦克风恢复成没问过，拒绝过的话引导不会停下来问
        app.resetAuthorizationStatus(for: .microphone)
        app.launch()
        return app
    }

    /// 「说一句」放完后停下来问权限：点「继续」，在 AI 记账说明上选「暂不使用」。
    @MainActor
    private func declineVoiceAsk(in app: XCUIApplication) {
        // 演示期间就能查到还藏着的「继续」，要等「跳过」消失，这时引导才真的停下来问了
        waitForDisappearance(of: app.buttons["onboarding-skip"], timeout: 30)
        let ask = app.buttons["onboarding-voice-ask"]
        XCTAssertTrue(ask.waitForExistence(timeout: 20))
        // 再等按钮滑到位；无障碍位置可能一开始就报终点，没法靠它判断动画放完
        Thread.sleep(forTimeInterval: 1.5)
        ask.tap()
        let decline = app.buttons["ai-consent-decline"]
        XCTAssertTrue(decline.waitForExistence(timeout: 5))
        decline.tap()
        waitForDisappearance(of: decline)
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
    private func waitForDisappearance(of element: XCUIElement, timeout: TimeInterval = 5) {
        let disappeared = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        wait(for: [disappeared], timeout: timeout)
    }
}
