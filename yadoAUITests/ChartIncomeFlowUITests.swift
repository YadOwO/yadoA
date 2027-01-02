import XCTest

/// 验证图表收支切换、周期切换及本地化空数据展示。
final class ChartIncomeFlowUITests: XCTestCase {
    /// 点排行里的一类：看到它在这个月的每一笔，上面写着笔数、合计和占比，点一笔进详情。
    @MainActor
    func testRankingOpensCategoryEntries() throws {
        let app = launchHomeFixtureInEnglish()
        app.buttons["Charts"].firstMatch.tap()
        let row = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'category-ranking-expense.'")
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        for _ in 0 ..< 3 where !row.isHittable { app.swipeUp() }
        row.tap()
        let summary = app.staticTexts["category-entries-summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("100.0% of total"), summary.label)
        app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'category-entries-result-'")
        ).firstMatch.tap()
        XCTAssertTrue(app.buttons["bookkeeping-detail-edit"].waitForExistence(timeout: 5))
    }

    /// 当前月收支分别汇总，收入支持全部周期并可切回支出。
    @MainActor
    func testSwitchesIncomeAcrossPeriodsAndPreservesSelectedMonth() throws {
        let app = launchExportFixtureInEnglish()
        app.tabBars.buttons["Charts"].tap()
        let summary = app.staticTexts["chart-summary-card"]
        XCTAssertTrue(summary.waitForExistence(timeout: 3))
        XCTAssertTrue(summary.label.contains("12.50"))
        let selectedMonth = app.buttons["chart-time-selector"].label

        app.buttons["chart-entry-type-picker-income"].tap()
        XCTAssertTrue(summary.label.contains("Income overview"))
        XCTAssertTrue(summary.label.contains("100.00"))
        XCTAssertFalse(summary.label.contains("12.50"))
        XCTAssertEqual(app.buttons["chart-time-selector"].label, selectedMonth)
        XCTAssertTrue(app.descendants(matching: .any)["chart-income-month"].firstMatch.waitForExistence(timeout: 3))
        attachScreenshot(of: app, name: "Income month - English")

        app.buttons["chart-period-picker-week"].tap()
        XCTAssertTrue(summary.label.contains("100.00"))
        XCTAssertTrue(app.descendants(matching: .any)["chart-income-week"].firstMatch.waitForExistence(timeout: 3))
        app.buttons["chart-period-picker-year"].tap()
        XCTAssertTrue(summary.label.contains("100.00"))
        XCTAssertTrue(app.descendants(matching: .any)["chart-income-year"].firstMatch.waitForExistence(timeout: 3))
        app.buttons["chart-period-picker-month"].tap()
        app.buttons["Previous period"].tap()
        let previousMonth = app.buttons["chart-time-selector"].label
        XCTAssertNotEqual(previousMonth, selectedMonth)
        XCTAssertTrue(summary.label.contains("0.00"))
        app.buttons["chart-entry-type-picker-expense"].tap()
        XCTAssertEqual(app.buttons["chart-time-selector"].label, previousMonth)
        XCTAssertTrue(summary.label.contains("Spending overview"))
        XCTAssertTrue(summary.label.contains("0.00"))
        app.buttons["Next period"].tap()
        XCTAssertTrue(summary.label.contains("12.50"))
    }

    /// 中文环境下，没有收入时显示零值概览和「暂无记录」提示；外观由模拟器设置决定。
    @MainActor
    func testEmptyIncomeInChinese() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--ui-testing-in-memory", "--ui-testing-home-fixture",
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"
        ]
        app.launch()
        app.tabBars.buttons["图表"].tap()
        XCTAssertTrue(app.buttons["chart-entry-type-picker-income"].waitForExistence(timeout: 3))
        app.buttons["chart-entry-type-picker-income"].tap()
        let summary = app.staticTexts["chart-summary-card"]
        XCTAssertTrue(summary.waitForExistence(timeout: 3))
        XCTAssertTrue(summary.label.contains("收入概览"))
        XCTAssertTrue(summary.label.contains("总收入"))
        XCTAssertTrue(summary.label.contains("0.00"))
        XCTAssertTrue(app.staticTexts["chart-period-empty"].waitForExistence(timeout: 3))
        attachScreenshot(of: app, name: "Empty income - Chinese")
    }

    /// 保存实际模拟器页面，便于检查布局与外观。
    @MainActor
    private func attachScreenshot(of app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
