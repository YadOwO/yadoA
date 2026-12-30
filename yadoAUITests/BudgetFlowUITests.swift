import XCTest

/// 预算：从「我的」定下每月预算，首页的框跟着变，点框进预算页，拉豆子试花、左右滑看每一天，最后取消。
final class BudgetFlowUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSetsBudgetAndUsesBudgetPage() throws {
        let app = launchBudgetFixture()
        // 没设预算时首页没有预算入口
        XCTAssertTrue(app.staticTexts["home-summary-expense"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["home-budget-link"].exists)
        keepScreenshot("01-home-without-budget")

        openProfileTab(in: app)
        app.buttons["profile-budget"].tap()
        let confirm = app.buttons["budget-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        keepScreenshot("02-ruler")

        // 拖尺子，金额跟着变
        let amount = app.buttons["budget-amount"]
        let before = amount.label
        let ruler = app.descendants(matching: .any)["budget-ruler"]
        XCTAssertTrue(ruler.exists)
        ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.3)))
        XCTAssertNotEqual(amount.label, before)
        keepScreenshot("03-ruler-dragged")

        // 直接输入
        amount.tap()
        let field = app.textFields["budget-amount-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "6000")
        app.toolbars.buttons.element(boundBy: app.toolbars.buttons.count - 1).tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertTrue(amount.label.contains("6,000"), amount.label)
        // 尺子跟着滑过去要一小会儿
        sleep(1)
        keepScreenshot("04-typed")

        // 比尺子长得多的数：换一套刻度，数字不变，接着拖也从这个数开始
        type("250000", in: app)
        sleep(1)
        XCTAssertTrue(amount.label.contains("250,000"), amount.label)
        keepScreenshot("04b-typed-large")
        ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        sleep(1)
        let dragged = Int(amount.label.filter(\.isNumber)) ?? 0
        XCTAssertTrue((200_000 ... 600_000).contains(dragged), amount.label)
        // 一直往右甩：到头就换刻度，没有上限
        for _ in 0 ..< 6 {
            ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.3)).press(
                forDuration: 0.02,
                thenDragTo: ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.3)),
                withVelocity: .fast,
                thenHoldForDuration: 0
            )
        }
        sleep(2)
        XCTAssertGreaterThan(Int(amount.label.filter(\.isNumber)) ?? 0, 3_000_000, amount.label)
        keepScreenshot("04c-flung")
        type("6000", in: app)
        XCTAssertTrue(amount.label.contains("6,000"), amount.label)
        sleep(1)

        confirm.tap()
        XCTAssertTrue(app.staticTexts["Budget set"].waitForExistence(timeout: 2))
        keepScreenshot("05-morphing")
        XCTAssertTrue(app.descendants(matching: .any)["budget-chart"].waitForExistence(timeout: 3))
        sleep(2)
        keepScreenshot("06-overview")

        // 首页的框变成预算，点它进预算页
        openHomeTab(in: app)
        keepScreenshot("07-home-drawing")
        let link = app.buttons["home-budget-link"]
        XCTAssertTrue(link.waitForExistence(timeout: 3))
        // 第一次有预算：框画完以后弹出引导，只弹一次
        let guide = app.buttons["home-budget-guide-dismiss"]
        XCTAssertTrue(guide.waitForExistence(timeout: 6))
        sleep(1)
        keepScreenshot("08-home-guide")
        guide.tap()
        XCTAssertTrue(guide.waitForNonExistence(timeout: 3))
        sleep(1)
        keepScreenshot("08b-home-with-budget")
        link.tap()
        let chart = app.descendants(matching: .any)["budget-chart"]
        XCTAssertTrue(chart.waitForExistence(timeout: 3))
        keepScreenshot("09-unfolding")
        sleep(1)

        // 左右滑看每一天，松手回到今天
        let middle = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6))
        middle.press(forDuration: 0.05, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)))
        XCTAssertTrue(app.descendants(matching: .any)["budget-headline"].exists)
        sleep(1)
        keepScreenshot("10-after-scrub")

        // 非会员点「单独设一个」看功能演示
        app.buttons["budget-category-add"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["membership-preview-categoryBudgets"].waitForExistence(timeout: 3))
        sleep(2)
        keepScreenshot("11-member-demo")
        app.buttons["Close"].firstMatch.tap()

        // 取消预算，回到首页，框恢复原样
        app.buttons["budget-edit"].tap()
        app.buttons["budget-remove"].tap()
        let remove = app.buttons["budget-remove-confirm"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 3))
        remove.tap()
        // 这一页关掉了，提示弹在回到的首页上
        XCTAssertTrue(app.staticTexts["Budget removed"].waitForExistence(timeout: 2))
        keepScreenshot("12-removed")
        XCTAssertTrue(app.staticTexts["home-summary-expense"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["home-budget-link"].exists)
    }

    @MainActor
    func testMemberSetsCategoryBudget() throws {
        let app = launchBudgetFixture(isMember: true)
        openProfileTab(in: app)
        app.buttons["profile-budget"].tap()
        XCTAssertTrue(app.buttons["budget-confirm"].waitForExistence(timeout: 3))
        app.buttons["budget-confirm"].tap()

        let add = app.buttons["budget-category-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 4))
        sleep(1)
        add.tap()
        // 菜单里第一项是排在最前的支出分类：餐饮
        let dining = app.buttons["Dining"].firstMatch
        XCTAssertTrue(dining.waitForExistence(timeout: 3))
        dining.tap()
        XCTAssertTrue(app.buttons["budget-confirm"].waitForExistence(timeout: 3))
        sleep(1)
        keepScreenshot("20-category-ruler")
        app.buttons["budget-confirm"].tap()
        XCTAssertTrue(app.staticTexts["Dining budget set"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["budget-category-dining"].waitForExistence(timeout: 4))
        sleep(2)
        keepScreenshot("21-category-overview")
    }

    /// 中文界面带着预算启动，浅色带圣诞装饰、深色各走一遍，留截图核对样子。
    @MainActor
    func testChineseAppearance() throws {
        for isDark in [false, true] {
            XCUIDevice.shared.appearance = isDark ? .dark : .light
            let app = launchBudgetFixture(
                isMember: true,
                language: "zh-Hans",
                extraArguments: ["--ui-testing-budget-set"] + (isDark ? [] : ["--ui-testing-skin-christmas"])
            )
            let prefix = isDark ? "4" : "3"
            let link = app.buttons["home-budget-link"]
            XCTAssertTrue(link.waitForExistence(timeout: 5))
            let guide = app.buttons["home-budget-guide-dismiss"]
            XCTAssertTrue(guide.waitForExistence(timeout: 6))
            sleep(1)
            keepScreenshot("\(prefix)0-home-guide")
            guide.tap()
            XCTAssertTrue(guide.waitForNonExistence(timeout: 3))
            sleep(1)
            keepScreenshot("\(prefix)0-home")
            link.tap()
            let chart = app.descendants(matching: .any)["budget-chart"]
            XCTAssertTrue(chart.waitForExistence(timeout: 3))
            sleep(2)
            keepScreenshot("\(prefix)1-page")

            // 按着豆子往下拉、停一下，松手弹回去
            let today = Calendar.current.component(.day, from: .now)
            let bean = CGFloat(30 + 333 * Double(today) / 31) / 393
            chart.coordinate(withNormalizedOffset: CGVector(dx: bean, dy: 0.45)).press(
                forDuration: 0.05,
                thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: bean, dy: 0.7)),
                withVelocity: 160,
                thenHoldForDuration: 0.8
            )
            sleep(1)
            app.buttons["budget-edit"].tap()
            sleep(1)
            keepScreenshot("\(prefix)2-ruler")
            app.terminate()
        }
        XCUIDevice.shared.appearance = .light
    }

    // MARK: - 工具

    /// 点大号金额，清空后重新输入，再收起键盘。
    @MainActor
    private func type(_ text: String, in app: XCUIApplication) {
        app.buttons["budget-amount"].tap()
        let field = app.textFields["budget-amount-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 14) + text)
        app.toolbars.buttons.element(boundBy: app.toolbars.buttons.count - 1).tap()
        XCTAssertTrue(app.buttons["budget-amount"].waitForExistence(timeout: 3))
    }

    /// 用预算夹具启动：本月每天一笔支出，没有预算。环境变量 `BUDGET_UI_LANGUAGE` 可以换语言截图。
    @MainActor
    private func launchBudgetFixture(
        isMember: Bool = false,
        language: String = "en",
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "--ui-testing-in-memory",
            "--ui-testing-budget-fixture",
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", language == "en" ? "en_US" : "zh_CN",
            "-home.summary.amountsVisible", "YES",
        ] + extraArguments
        if !isMember {
            app.launchArguments.append("--ui-testing-membership-locked")
        }
        app.launch()
        return app
    }

    @MainActor
    private func openProfileTab(in app: XCUIApplication) {
        app.tabBars.buttons.element(boundBy: app.tabBars.buttons.count - 1).tap()
        XCTAssertTrue(app.buttons["profile-budget"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func openHomeTab(in app: XCUIApplication) {
        app.tabBars.buttons.element(boundBy: 0).tap()
    }

    /// 留一张截图，跑完在测试报告里看。
    @MainActor
    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
