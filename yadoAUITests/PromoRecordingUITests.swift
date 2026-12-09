import XCTest

/// 录宣传视频时按分镜操作 App 的脚本，由 `docs/promo/record.sh` 逐个运行；录屏和事件日志由脚本收集。
///
/// 这里不做断言，只保证操作按顺序发生、节奏适合剪辑：每段开头等同步闪屏过去，动作之间留出看清动画的停顿。
/// 平时跑 UI 测试时全部跳过：只有脚本会传 `PROMO_LANG`（`zh` 或 `en`，经 `TEST_RUNNER_PROMO_LANG` 转给测试进程）。
final class PromoRecordingUITests: XCTestCase {
    /// 演示语言：`zh` 简体中文人民币账本，`en` 美式英文美元账本。
    private var language = "en"

    override func setUpWithError() throws {
        let language = ProcessInfo.processInfo.environment["PROMO_LANG"]
        try XCTSkipUnless(language != nil, "只在 docs/promo/record.sh 录宣传视频时运行")
        self.language = language ?? "en"
        continueAfterFailure = false
    }

    // MARK: - 分镜

    /// 按住麦克风说一句话：记午饭和打车、删掉早上的咖啡；松手后看对勾和划线。
    @MainActor
    func testVoice() throws {
        let app = launch(scene: "voice")
        let mic = app.buttons["voice-mic"]
        XCTAssertTrue(mic.waitForExistence(timeout: 15))
        settle()
        mic.press(forDuration: 4.6)
        pause(7)
    }

    /// 把今天的午饭从 32 改成 38（英文 16 改成 19）：详情 → 编辑 → 改金额 → 保存 → 回到首页看旧值被划掉。
    @MainActor
    func testEdit() throws {
        let app = launch(scene: "home")
        let row = transactionRow(in: app, note: text("午饭", "Lunch"))
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        settle()
        row.tap()
        let edit = app.buttons["bookkeeping-detail-edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        pause(1)
        edit.tap()
        let amount = app.textFields["expense-edit-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        pause(0.8)
        // 点在右端，光标落在末尾，删掉原来的金额再输入
        amount.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        pause(0.4)
        amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6))
        pause(0.3)
        amount.typeText(text("38", "19"))
        pause(0.8)
        // 先收起键盘：键盘开着时保存按钮的位置算不准，会点到键盘上
        app.buttons[text("完成", "Done")].firstMatch.tap()
        pause(0.6)
        app.buttons["expense-edit-save"].tap()
        pause(1.2)
        // 保存后回到详情，再返回首页播放修改提示
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.waitForExistence(timeout: 3) { back.tap() }
        pause(5)
    }

    /// 左滑删除昨天的晚饭，确认后看整行被划掉、随后收起。
    @MainActor
    func testDelete() throws {
        let app = launch(scene: "home")
        let row = transactionRow(in: app, note: text("晚饭", "Dinner"))
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        settle()
        // 慢一点拖，左滑露出删除按钮的过程看得清
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
        let deleteTitle = text("删除流水", "Delete Transaction")
        let delete = app.buttons[deleteTitle].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        pause(0.6)
        delete.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        pause(0.9)
        alert.buttons[deleteTitle].tap()
        pause(5)
    }

    /// 滑到本月最底下，继续往上拉过界线翻到上个月。
    @MainActor
    func testMonth() throws {
        let app = launch(scene: "home")
        let list = app.descendants(matching: .any)["home-details-scroll"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        settle()
        // 本月有四十多笔，一路快速划到最底下
        let top = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        for _ in 0..<9 {
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.02, thenDragTo: top, withVelocity: .fast, thenHoldForDuration: 0)
            pause(0.45)
        }
        pause(1.2)
        let from = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
        let to = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.18))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.6)
        pause(3)
    }

    /// 图表页：点趋势图上的几天，再进分类占比点几个扇区，每换一处都有一下。
    @MainActor
    func testChart() throws {
        let app = launch(scene: "charts")
        let chart = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'chart-expense-'")).firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 15))
        settle()
        for x in [0.3, 0.55, 0.8] {
            chart.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.55)).tap()
            pause(0.9)
        }
        let breakdown = app.descendants(matching: .any)["chart-category-breakdown-entry"].firstMatch
        if breakdown.waitForExistence(timeout: 3) {
            breakdown.tap()
            pause(1.5)
            let legends = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH 'category-breakdown-legend-'"))
            for index in 0..<min(3, legends.count) {
                legends.element(boundBy: index).tap()
                pause(0.9)
            }
        }
        pause(1.5)
    }

    /// 「我的」页点签到气泡：点数一跳一跳涨上去，落定时重重一下。
    @MainActor
    func testCheckIn() throws {
        let app = launch(scene: "checkin")
        let badge = app.descendants(matching: .any)["profile-check-in"].firstMatch
        XCTAssertTrue(badge.waitForExistence(timeout: 15))
        settle()
        badge.tap()
        pause(6)
    }

    /// 首次引导开头：墨水写字、豆子落到纸上，再进下一页。
    ///
    /// 引导一出来就开始写字，同步闪屏改成窗口一出来就闪，不盖住豆子落下那一下。
    @MainActor
    func testOnboarding() throws {
        let app = launch(scene: nil, extra: ["--ui-testing-onboarding", "-promoSyncDelay", "0"])
        let enter = app.buttons["onboarding-enter"]
        XCTAssertTrue(enter.waitForExistence(timeout: 20))
        pause(5)
        enter.tap()
        pause(6)
    }

    // MARK: - 工具

    /// 用演示账本启动 App，开启录屏模式。
    ///
    /// - Parameters:
    ///   - scene: `AppStoreScreenshotFixture.Scene` 的名字；为 nil 时不写演示账本。
    ///   - extra: 额外的启动参数。
    /// - Returns: 已启动的应用。
    @MainActor
    private func launch(scene: String?, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["--ui-testing-in-memory", "--promo-record", "-home.summary.amountsVisible", "YES"]
        if let scene { arguments += ["--appstore-scene", scene] }
        arguments += language == "zh"
            ? ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
            : ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchArguments = arguments + extra
        app.launch()
        return app
    }

    /// 首页上备注是这几个字的第一行流水（越新越靠上）。
    @MainActor
    private func transactionRow(in app: XCUIApplication, note: String) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'home-transaction-' AND label CONTAINS %@", note)
        ).firstMatch
    }

    /// 等启动后的同步闪屏（约 1.5 秒时闪 0.25 秒）过去，再停一下让画面稳住。
    private func settle() {
        pause(2.6)
    }

    /// 停一会儿，给动画和剪辑留时间。
    private func pause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

    /// 按演示语言选文字。
    private func text(_ zh: String, _ en: String) -> String {
        language == "zh" ? zh : en
    }
}
