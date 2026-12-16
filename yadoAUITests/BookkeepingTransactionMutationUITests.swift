import XCTest

/// 用真实页面验证编辑、删除确认及三个详情入口的一致性。
final class BookkeepingTransactionMutationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSearchEditChangesAccountAndRefreshesDetail() throws {
        let app = launchBookkeepingSearchFixtureInEnglish()
        openSearchFixtureDetail(in: app)
        capture(app, name: "Transaction receipt")
        app.buttons["bookkeeping-detail-edit"].tap()
        XCTAssertTrue(app.navigationBars["Edit Transaction"].waitForExistence(timeout: 3))
        capture(app, name: "Full transaction editor")

        XCTAssertFalse(app.textFields["expense-edit-title"].exists, "编辑页不再有标题输入框")
        replaceText(noteField(in: app), with: "Unsaved draft")
        app.buttons["expense-edit-cancel"].tap()
        let discard = app.buttons["Discard Changes"]
        XCTAssertTrue(discard.waitForExistence(timeout: 3))
        discard.tap()
        XCTAssertTrue(app.navigationBars["Edit Transaction"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["bookkeeping-detail-title"].label.contains("和朋友吃火锅"))
        app.buttons["bookkeeping-detail-edit"].tap()
        XCTAssertTrue(app.buttons["expense-edit-type-income"].waitForExistence(timeout: 3))
        app.buttons["expense-edit-type-income"].tap()
        app.buttons["expense-edit-category"].tap()
        let refund = app.buttons["income-category-refund"]
        XCTAssertTrue(refund.waitForExistence(timeout: 3))
        refund.tap()

        replaceText(app.textFields["expense-edit-amount"], with: "40.50")
        app.buttons["expense-edit-account"].tap()
        let target = app.buttons.matching(
            NSPredicate(
                format: "identifier BEGINSWITH 'expense-account-selection-row-' AND label CONTAINS %@",
                "Home fixture account"
            )
        ).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 3))
        target.tap()
        replaceText(noteField(in: app), with: "Refund confirmed")
        // 备注输入框还开着键盘，键盘会盖住底部保存栏，也会让日期弹层的位置和收起行为不稳定；
        // 选日期前先点键盘工具栏的完成收起它（不能用滑动收起，可能把编辑页一起关掉）。
        let keyboardDone = app.buttons["Done"].firstMatch
        if keyboardDone.waitForExistence(timeout: 2) {
            keyboardDone.tap()
        }
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "选日期前键盘应已收起")
        app.datePickers["expense-edit-date"].tap()
        let day = app.staticTexts["15"].firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 3))
        day.tap()
        // 紧凑日期弹层点选后不会自动收起，盖在表单上时点保存会被静默丢弃；
        // 先关掉弹层（点弹层外区域，找不到时再点一次日期控件），确认保存按钮可点击后再点。
        let dismissRegion = app.buttons["PopoverDismissRegion"]
        if dismissRegion.waitForExistence(timeout: 2) {
            dismissRegion.tap()
        } else {
            app.datePickers["expense-edit-date"].tap()
        }
        XCTAssertTrue(day.waitForNonExistence(timeout: 3), "日期弹层应已收起")
        // 弹层收起后焦点可能回到备注输入框并再次弹出键盘，同样先收起。
        if app.keyboards.firstMatch.exists, keyboardDone.waitForExistence(timeout: 2) {
            keyboardDone.tap()
        }
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "日期弹层收起后键盘应已收起")
        capture(app, name: "After date selection")
        let save = app.buttons["expense-edit-save"]
        let saveHittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == true"),
            object: save
        )
        XCTAssertEqual(XCTWaiter().wait(for: [saveHittable], timeout: 5), .completed, "日期弹层收起后保存按钮应可点击")
        save.tap()
        XCTAssertTrue(app.navigationBars["Edit Transaction"].waitForNonExistence(timeout: 3), "保存后编辑页应关闭")

        XCTAssertTrue(app.navigationBars["Transaction Details"].waitForExistence(timeout: 3))
        let title = app.staticTexts["bookkeeping-detail-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        // 备注即详情主标题，不再单独列一行。
        XCTAssertEqual(title.label, "Note, Refund confirmed")
        XCTAssertTrue(app.staticTexts["bookkeeping-detail-account"].label.contains("Home fixture account"))
        XCTAssertTrue(app.staticTexts["bookkeeping-detail-amount"].label.contains("40.50"))
        XCTAssertTrue(app.staticTexts["bookkeeping-detail-category"].label.contains("Refund"))
        XCTAssertTrue(app.staticTexts["bookkeeping-detail-type"].label.contains("Income"))
        XCTAssertTrue(app.staticTexts["bookkeeping-detail-date"].label.contains("15"))
        XCTAssertFalse(app.descendants(matching: .any)["bookkeeping-detail-note"].exists)
        capture(app, name: "Updated transaction detail")
        app.navigationBars["Transaction Details"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 3))
        openAccountsTab(in: app)
        app.buttons.containing(.staticText, identifier: "Search active account").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["account-detail-amount"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["account-detail-amount"].label.contains("130.00"))
    }

    @MainActor
    func testDeleteCanCancelThenRemovesSearchResult() throws {
        let app = launchBookkeepingSearchFixtureInEnglish()
        openSearchFixtureDetail(in: app)
        app.swipeUp()
        let delete = app.buttons["bookkeeping-detail-delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        delete.tap()
        let confirmation = app.alerts["Delete this transaction?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        capture(app, name: "Delete confirmation")
        confirmation.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Transaction Details"].exists)
        delete.tap()
        confirmation.buttons["Delete Transaction"].tap()
        // 删除后回到搜索页；搜索是二级页面，此时不展示 Tab Bar。
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["No matching entries"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testAccountHistoryUsesSharedDetailAndRefreshesAfterIncomeDeletion() throws {
        let app = launchExportFixtureInEnglish()
        openAccountsTab(in: app)
        app.buttons.containing(.staticText, identifier: "Export active account").firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Account Details"].waitForExistence(timeout: 3))
        app.swipeUp()
        let income = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'account-transaction-detail-' AND label CONTAINS %@",
            "Export fixture income"
        )).firstMatch
        XCTAssertTrue(income.waitForExistence(timeout: 3))
        income.tap()
        XCTAssertTrue(app.navigationBars["Transaction Details"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["bookkeeping-detail-edit"].exists)
        app.swipeUp()
        app.buttons["bookkeeping-detail-delete"].tap()
        app.alerts["Delete this transaction?"].buttons["Delete Transaction"].tap()
        XCTAssertTrue(app.navigationBars["Account Details"].waitForExistence(timeout: 3))
        XCTAssertTrue(income.waitForNonExistence(timeout: 3))
        app.swipeDown()
        XCTAssertTrue(app.staticTexts["account-detail-amount"].label.contains("80.00"))
        let balance = app.staticTexts["account-detail-amount"].label
        XCTAssertTrue(balance.contains("-") || balance.contains("−"))
        capture(app, name: "Account after income deletion")
    }

    /// 打开只有一条匹配记录的搜索详情，避免依赖随机 UUID。
    @MainActor
    private func openSearchFixtureDetail(in app: XCUIApplication) {
        let searchEntry = app.buttons["home-search"]
        XCTAssertTrue(searchEntry.waitForExistence(timeout: 3))
        searchEntry.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("火锅")
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bookkeeping-search-result-'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 3))
        result.tap()
        XCTAssertTrue(app.navigationBars["Transaction Details"].waitForExistence(timeout: 3))
    }

    /// 编辑页的备注输入框；多行输入在不同系统上可能暴露为 textView 或 textField。
    @MainActor
    private func noteField(in app: XCUIApplication) -> XCUIElement {
        app.textViews["expense-edit-note"].exists
            ? app.textViews["expense-edit-note"] : app.textFields["expense-edit-note"]
    }

    /// 优先使用系统编辑菜单全选，避免新系统把 Command-A 忽略后直接插入旧内容前。
    @MainActor
    private func replaceText(_ field: XCUIElement, with text: String) {
        XCTAssertTrue(field.exists)
        field.tap()
        field.press(forDuration: 1)
        let selectAll = XCUIApplication().descendants(matching: .any)["Select All"].firstMatch
        if selectAll.waitForExistence(timeout: 2) {
            selectAll.tap()
        } else {
            field.typeKey("a", modifierFlags: .command)
        }
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text)
    }

    /// 把关键界面留在测试结果里，供视觉检查。
    @MainActor
    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
