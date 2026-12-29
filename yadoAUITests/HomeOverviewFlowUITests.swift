import XCTest

/// 首页月份选择和收支显隐的 UI 自动化覆盖。
final class HomeOverviewFlowUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 下拉跳过空月到更晚月份，上拉返回；一轮手势只能切换一次。
    @MainActor
    func testBoundaryPullSwitchesOneMonthAndCanReturn() throws {
        let app = launchHomeFixtureInEnglish()
        let selector = app.buttons["home-month-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 3))
        let originalMonth = selector.label
        let list = app.descendants(matching: .any)["home-details-scroll"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 3))

        let start = listCoordinate(in: app, list: list, fraction: 0.1)
        let end = listCoordinate(in: app, list: list, fraction: 0.9)
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        let nextMonth = monthLabel(offset: 3)
        XCTAssertTrue(selector.wait(for: \.label, toEqual: nextMonth, timeout: 4))

        let returnStart = listCoordinate(in: app, list: list, fraction: 0.9)
        let returnEnd = listCoordinate(in: app, list: list, fraction: 0.1)
        returnStart.press(forDuration: 0.1, thenDragTo: returnEnd, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(selector.wait(for: \.label, toEqual: originalMonth, timeout: 4))
    }

    /// 把当前月唯一一笔删掉后停在空状态：上拉能去更早的月份，再下拉跳过空月去更晚的月份。
    @MainActor
    func testEmptyMonthAfterDeletionPullsToEarlierMonth() throws {
        let app = launchHomeFixtureInEnglish()
        let selector = app.buttons["home-month-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 3))
        let row = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'home-transaction-'")
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))

        row.swipeLeft()
        let delete = app.buttons["Delete Transaction"]
        XCTAssertTrue(delete.waitForExistence(timeout: 2))
        delete.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 2))
        alert.buttons["Delete Transaction"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["home-details-empty"].firstMatch.waitForExistence(timeout: 5))

        let list = app.descendants(matching: .any)["home-details-scroll"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 2))
        let start = listCoordinate(in: app, list: list, fraction: 0.9)
        let end = listCoordinate(in: app, list: list, fraction: 0.1)
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(selector.wait(for: \.label, toEqual: monthLabel(offset: -2), timeout: 4))

        let returnStart = listCoordinate(in: app, list: list, fraction: 0.1)
        let returnEnd = listCoordinate(in: app, list: list, fraction: 0.9)
        returnStart.press(forDuration: 0.1, thenDragTo: returnEnd, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(selector.wait(for: \.label, toEqual: monthLabel(offset: 3), timeout: 4))
    }

    /// 短列表上的轻微拖动不能因为内容高度不足而误切月份。
    @MainActor
    func testSmallPullKeepsCurrentMonth() throws {
        let app = launchHomeFixtureInEnglish()
        let selector = app.buttons["home-month-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 3))
        let originalMonth = selector.label
        let list = app.descendants(matching: .any)["home-details-scroll"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 3))
        let start = listCoordinate(in: app, list: list, fraction: 0.5)
        let end = start.withOffset(CGVector(dx: 0, dy: -35))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", originalMonth),
            object: selector
        )
        changed.isInverted = true
        wait(for: [changed], timeout: 2)
    }

    /// List 的辅助功能边框延伸到顶部汇总栏下面，也包含底部安全区；
    /// 手势只能从汇总栏下方、麦克风按钮上方的可见明细区域开始，按在汇总栏上拖不动列表。
    @MainActor
    private func listCoordinate(in app: XCUIApplication, list: XCUIElement, fraction: CGFloat) -> XCUICoordinate {
        let frame = list.frame
        let header = app.otherElements["home-fixed-header"].firstMatch
        let top = max(frame.minY, header.exists ? header.frame.maxY : frame.minY) + 12
        let bottom = min(frame.maxY, app.buttons["voice-mic"].frame.minY - 20)
        return list.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: frame.width * 0.5, dy: top - frame.minY + (bottom - top) * fraction)
        )
    }

    /// 与英文夹具一致的当前月偏移标题，包含月份按钮的辅助功能前缀。
    private func monthLabel(offset: Int) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let date = calendar.date(byAdding: .month, value: offset, to: Date())!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.calendar = calendar
        formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        return "Selected month, \(formatter.string(from: date))"
    }

    @MainActor
    func testFixtureShowsHomeDataAndCalendarOpensMonthPicker() throws {
        let app = launchHomeFixtureInEnglish()

        XCTAssertTrue(app.navigationBars["Ledger"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["home-month-selector"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["home-summary-visibility"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["home-add-expense"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["voice-mic"].exists)
        XCTAssertFalse(app.otherElements["home-details-empty"].exists)

        app.buttons["home-month-selector"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["home-calendar-grid"].waitForExistence(timeout: 3))

        app.buttons["home-calendar-month"].tap()
        XCTAssertTrue(app.navigationBars["Select Month"].waitForExistence(timeout: 3))

        let cancel = app.buttons["home-month-picker-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 2))
        cancel.tap()

        let close = app.buttons["home-calendar-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 2))
        close.tap()
        XCTAssertTrue(app.buttons["home-month-selector"].wait(for: \.isHittable, toEqual: true, timeout: 3))
    }

    /// 在日历里翻到别的月份再关掉，首页停在翻到的那个月。
    @MainActor
    func testCalendarFlipsMonthAndHomeFollows() throws {
        let app = launchHomeFixtureInEnglish()
        let selector = app.buttons["home-month-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 3))
        selector.tap()

        let calendarMonth = app.buttons["home-calendar-month"]
        XCTAssertTrue(calendarMonth.waitForExistence(timeout: 3))
        app.buttons["home-calendar-next"].tap()
        let nextMonth = monthLabel(offset: 1)
        XCTAssertTrue(calendarMonth.wait(for: \.label, toEqual: nextMonth, timeout: 3))
        XCTAssertTrue(app.buttons["home-calendar-today"].waitForExistence(timeout: 2))

        app.buttons["home-calendar-close"].tap()
        XCTAssertTrue(selector.wait(for: \.label, toEqual: nextMonth, timeout: 4))
    }

    /// 按住顶部的月份，不进日历直接换到上个月；「其他月份」打开滚轮。
    @MainActor
    func testHoldingMonthTitleSwitchesMonthDirectly() throws {
        let app = launchHomeFixtureInEnglish()
        let selector = app.buttons["home-month-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 3))

        selector.press(forDuration: 0.8)
        let previousMonth = monthLabel(offset: -1)
        let item = app.buttons[previousMonth.replacingOccurrences(of: "Selected month, ", with: "")]
        XCTAssertTrue(item.waitForExistence(timeout: 3))
        item.tap()
        XCTAssertTrue(selector.wait(for: \.label, toEqual: previousMonth, timeout: 4))
        XCTAssertFalse(app.descendants(matching: .any)["home-calendar-grid"].exists)

        selector.press(forDuration: 0.8)
        let other = app.buttons["Other Month…"]
        XCTAssertTrue(other.waitForExistence(timeout: 3))
        other.tap()
        XCTAssertTrue(app.navigationBars["Select Month"].waitForExistence(timeout: 3))
    }

    /// 按住顶部的月份不松手，滑到第二行再松开，直接换到上个月。
    @MainActor
    func testHoldingAndSlidingPicksMonthInOneGesture() throws {
        let app = launchHomeFixtureInEnglish()
        let selector = app.buttons["home-month-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 3))

        // 小卡贴着标题下面 4pt，第一行上面留 7pt，一行 46pt（见 `HomeMonthMenuLayout`）
        let title = selector.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let secondRow = title.withOffset(CGVector(dx: 0, dy: selector.frame.height / 2 + 4 + 7 + 46 * 1.5))
        title.press(forDuration: 0.8, thenDragTo: secondRow, withVelocity: .slow, thenHoldForDuration: 0.2)

        XCTAssertTrue(selector.wait(for: \.label, toEqual: monthLabel(offset: -1), timeout: 4))
        XCTAssertTrue(app.descendants(matching: .any)["home-month-menu"].waitForNonExistence(timeout: 3))
    }

    /// 点日历下面的一笔，弹出和首页一样的半屏小票。
    @MainActor
    func testTappingCalendarEntryOpensQuickEdit() throws {
        let app = launchHomeFixtureInEnglish()
        let selector = app.buttons["home-month-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 3))
        selector.tap()

        // 夹具里本月的一笔记在 8 号，日历默认停在今天
        let day = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'home-calendar-day-' AND identifier ENDSWITH '08'")
        ).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 3))
        day.tap()

        let entry = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'home-calendar-transaction-'")
        ).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        entry.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).tap()
        XCTAssertTrue(app.textFields["quick-edit-amount"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testSummaryVisibilityTogglesWithoutChangingHomeStructure() throws {
        let app = launchHomeFixtureInEnglish()
        let visibility = app.buttons["home-summary-visibility"]
        XCTAssertTrue(visibility.waitForExistence(timeout: 3))
        let expense = app.staticTexts["home-summary-expense"]
        XCTAssertTrue(expense.waitForExistence(timeout: 2))
        let hiddenValue = expense.value as? String
        XCTAssertFalse(hiddenValue?.contains("48.71") == true)

        visibility.tap()

        let visibleValue = NSPredicate(format: "value CONTAINS %@", "48.71")
        let visibleExpectation = XCTNSPredicateExpectation(
            predicate: visibleValue,
            object: expense
        )
        wait(for: [visibleExpectation], timeout: 3)
        XCTAssertTrue(app.buttons["home-month-selector"].exists)
    }

    /// 点行里的分类图标：弹出半屏小票，不弹键盘。
    @MainActor
    func testTappingRowIconOpensQuickEditWithoutKeyboard() throws {
        let app = launchHomeFixtureInEnglish()
        let transaction = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'home-transaction-'")
        ).firstMatch

        XCTAssertTrue(transaction.waitForExistence(timeout: 3))
        transaction.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).tap()

        XCTAssertTrue(app.textFields["quick-edit-amount"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.navigationBars["Transaction Details"].exists, "点一行不再先进详情")
        XCTAssertTrue(app.descendants(matching: .any)["quick-edit-category-strip"].exists)
        XCTAssertTrue(app.buttons["quick-edit-category-more"].exists)
        XCTAssertTrue(app.textViews["quick-edit-note"].exists || app.textFields["quick-edit-note"].exists)
        XCTAssertFalse(app.buttons["quick-edit-type-income"].exists, "收支方向放进「更多」分类面板")
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 1), "点图标打开不弹键盘")
    }

    /// 点行上的金额：小票打开就停在金额上并整段选中，直接输入即替换；完成保存后小票收起，行上是新金额。
    @MainActor
    func testTappingRowAmountOpensQuickEditWithAmountSelected() throws {
        let app = launchHomeFixtureInEnglish()
        let transaction = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'home-transaction-'")
        ).firstMatch

        XCTAssertTrue(transaction.waitForExistence(timeout: 3))
        let identifier = transaction.identifier
        transaction.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()

        let amount = app.textFields["quick-edit-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "点金额打开直接弹键盘")
        amount.typeText("12")
        XCTAssertEqual(amount.value as? String, "12")
        app.buttons["quick-edit-save"].tap()

        XCTAssertTrue(amount.waitForNonExistence(timeout: 3))
        let row = app.buttons[identifier]
        let newAmount = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "12.00"),
            object: row
        )
        wait(for: [newAmount], timeout: 6)
    }

    /// 长按菜单里的「查看详情」仍能进入详情和整页编辑。
    @MainActor
    func testLongPressOpensSharedDetailAndFullEditor() throws {
        let app = launchHomeFixtureInEnglish()
        let transaction = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'home-transaction-'")
        ).firstMatch

        XCTAssertTrue(transaction.waitForExistence(timeout: 3))
        transaction.press(forDuration: 1)
        let detail = app.buttons["View Details"]
        XCTAssertTrue(detail.waitForExistence(timeout: 3))
        detail.tap()

        XCTAssertTrue(app.navigationBars["Transaction Details"].waitForExistence(timeout: 3))
        app.buttons["bookkeeping-detail-edit"].tap()
        XCTAssertTrue(app.navigationBars["Edit Transaction"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.textFields["expense-edit-amount"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.textFields["expense-edit-title"].exists)
        XCTAssertTrue(app.buttons["expense-edit-save"].exists)
        XCTAssertTrue(app.datePickers["expense-edit-date"].exists)
        XCTAssertTrue(app.textViews["expense-edit-note"].exists || app.textFields["expense-edit-note"].exists)
    }

    /// 夹具里已有支出：预选最近分类，不再弹分类面板，点分类区域仍可以换。
    @MainActor
    func testAddExpensePreselectsRecentCategoryAndCanChangeIt() throws {
        let app = launchHomeFixtureInEnglish()
        XCTAssertTrue(app.buttons["home-add-expense"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.tabBars.firstMatch.isHittable)
        app.buttons["home-add-expense"].tap()

        let category = app.buttons["expense-entry-category"]
        XCTAssertTrue(category.waitForExistence(timeout: 3))
        XCTAssertFalse(app.navigationBars["Select Category"].exists)
        XCTAssertTrue(app.tabBars.firstMatch.exists, "记账流程是二级页面，保留 Tab Bar")

        category.tap()
        XCTAssertTrue(app.navigationBars["Select Category"].waitForExistence(timeout: 3))
        let travel = app.buttons["expense-category-travel"]
        XCTAssertTrue(travel.waitForExistence(timeout: 2))
        travel.tap()
        XCTAssertTrue(category.waitForExistence(timeout: 2))

        app.buttons["expense-entry-account"].tap()
        let account = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'expense-account-selection-row-'")
        ).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 2))
        account.tap()

        let amount = app.textFields["expense-entry-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 2))
        amount.tap()
        amount.typeText("12.34")

        let save = app.buttons["expense-entry-save"]
        XCTAssertTrue(save.isEnabled)
        save.tap()

        XCTAssertTrue(app.staticTexts["Travel"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 3))
        XCTAssertEqual(app.tabBars.buttons.count, 4)
    }

    /// 夹具里没有收入：切到收入时还没有最近分类，要先选一个。
    @MainActor
    func testAddIncomeSelectsCategoryAndShowsItOnHome() throws {
        let app = launchHomeFixtureInEnglish()
        XCTAssertTrue(app.buttons["home-add-expense"].waitForExistence(timeout: 3))
        app.buttons["home-add-expense"].tap()

        let income = app.buttons["bookkeeping-entry-type-income"]
        XCTAssertTrue(income.waitForExistence(timeout: 3))
        income.tap()

        XCTAssertTrue(app.navigationBars["Select Income Category"].waitForExistence(timeout: 2))
        let salary = app.buttons["income-category-salary"]
        XCTAssertTrue(salary.waitForExistence(timeout: 2))
        salary.tap()

        app.buttons["expense-entry-account"].tap()
        let account = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'expense-account-selection-row-'")
        ).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 2))
        account.tap()

        let amount = app.textFields["expense-entry-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 2))
        amount.tap()
        amount.typeText("500")

        let save = app.buttons["expense-entry-save"]
        XCTAssertTrue(save.isEnabled)
        save.tap()

        XCTAssertTrue(app.staticTexts["Salary"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 3))
    }

    /// 空账本没有最近分类，第一笔仍要先选分类。
    @MainActor
    func testAddExpenseCannotSaveAfterCancellingInitialCategorySelection() throws {
        let app = launchIsolatedAppInEnglish()
        XCTAssertTrue(app.buttons["home-add-expense"].waitForExistence(timeout: 3))
        app.buttons["home-add-expense"].tap()

        XCTAssertTrue(app.navigationBars["Select Category"].waitForExistence(timeout: 3))
        app.buttons["Cancel"].tap()

        XCTAssertTrue(app.buttons["expense-entry-category"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["expense-entry-save"].isEnabled)
    }

    /// 左滑删除要先确认，取消后流水还在，确认后从列表消失。
    @MainActor
    func testSwipeToDeleteAsksForConfirmation() throws {
        let app = launchHomeFixtureInEnglish()
        let row = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'home-transaction-'")
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        let identifier = row.identifier

        row.swipeLeft()
        let delete = app.buttons["Delete Transaction"]
        XCTAssertTrue(delete.waitForExistence(timeout: 2))
        delete.tap()

        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 2))
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 2))

        app.buttons[identifier].swipeLeft()
        XCTAssertTrue(delete.waitForExistence(timeout: 2))
        delete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 2))
        alert.buttons["Delete Transaction"].tap()

        XCTAssertTrue(app.buttons[identifier].waitForNonExistence(timeout: 4))
    }

    /// 长按“再记一笔”进入新增页面，金额已预填，不再弹分类面板。
    @MainActor
    func testLongPressRepeatsEntryWithPrefilledAmount() throws {
        let app = launchHomeFixtureInEnglish()
        let row = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'home-transaction-'")
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))

        row.press(forDuration: 1)
        let repeatAction = app.buttons["Record Again"]
        XCTAssertTrue(repeatAction.waitForExistence(timeout: 3))
        repeatAction.tap()

        let amount = app.textFields["expense-entry-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertFalse(app.navigationBars["Select Category"].exists)
        XCTAssertEqual(amount.value as? String, "48.71")
        XCTAssertTrue(app.buttons["expense-entry-save"].isEnabled)
    }
}
