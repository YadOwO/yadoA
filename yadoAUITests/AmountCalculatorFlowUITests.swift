import XCTest

/// 每个填金额的地方都点一遍键盘上方的加减乘除：算式、结果、离开输入框后的金额都要对。
final class AmountCalculatorFlowUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 新建账户时用算式填余额。
    @MainActor
    func testAccountCreationAmount() throws {
        let app = launchIsolatedAppInEnglish()
        openAccountsTab(in: app)
        app.buttons["account-list-empty-add"].firstMatch.tap()
        createCashAccount(currency: nil, first: "40", operation: "+", second: "5", expected: "45", in: app)
        app.buttons["account-list-toolbar-add"].tap()
        createCashAccount(currency: "EUR", first: "100", operation: "−", second: "30", expected: "70", in: app)
    }

    /// 调整余额时用算式填目标金额。
    @MainActor
    func testBalanceAdjustment() throws {
        let app = launchIsolatedAppInEnglish()
        openAccountsTab(in: app)
        app.buttons["account-list-empty-add"].firstMatch.tap()
        createCashAccount(currency: nil, first: "45", expected: "45", in: app)

        // 调整余额：减成负数，正负选择跟着换；从负数再加回来
        accountRow(containing: "45", in: app).tap()
        let adjust = app.buttons["account-detail-adjust-balance"]
        XCTAssertTrue(adjust.waitForExistence(timeout: 3))
        adjust.tap()
        let target = app.textFields["balance-adjustment-target"]
        XCTAssertTrue(target.waitForExistence(timeout: 3))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        let openedTop = target.frame.minY
        calculate("balance-adjustment", field: target, operation: "−", second: "100")
        keepScreenshot("adjust-negative-expression")
        leaveAndReturn(in: app)
        checkResultRevealed("balance-adjustment")
        keepScreenshot("adjust-negative-expression-returned")
        // 为露出结果滚过的页面，写算式时也要能拖回去看上面的内容，不能被拽住
        let revealedTop = target.frame.minY
        if revealedTop < openedTop - 30 {
            drag(from: app.buttons["balance-adjustment-save"], by: 110, startingAbove: 150)
            XCTAssertGreaterThan(target.frame.minY, revealedTop + 30, "写算式时页面拖不动")
        }
        done(in: app)
        XCTAssertEqual(target.value as? String, "-55")
        XCTAssertTrue(app.buttons["balance-adjustment-sign-negative"].isSelected)
        tap(target, above: app.buttons["balance-adjustment-save"])
        calculate("balance-adjustment", field: target, operation: "+", second: "105")
        app.buttons["balance-adjustment-save"].tap()
        let balance = app.staticTexts["account-detail-amount"]
        // 弹层收起、余额刷新都要一小会儿
        XCTAssertTrue(target.waitForNonExistence(timeout: 5))
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '50'"), object: balance)
        wait(for: [updated], timeout: 5)
    }

    /// 转账时用算式填金额，含换汇的到账金额和中途交换账户。
    @MainActor
    func testTransferAmounts() throws {
        let app = launchIsolatedAppInEnglish()
        openAccountsTab(in: app)
        app.buttons["account-list-empty-add"].firstMatch.tap()
        createCashAccount(currency: nil, first: "45", expected: "45", in: app)
        let add = app.buttons["account-list-toolbar-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.tap()
        createCashAccount(currency: "EUR", first: "70", expected: "70", in: app)

        // 转账：两个账户币种不同，要填到账金额
        var more = app.buttons["account-list-more"]
        if !more.waitForExistence(timeout: 2) { more = app.navigationBars["Accounts"].buttons["More"] }
        more.tap()
        app.buttons["Transfer"].tap()
        let amount = app.textFields["transfer-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        if !app.textFields["transfer-counterpart-amount"].exists {
            pickMissingTransferAccounts(in: app)
        }
        let received = app.textFields["transfer-counterpart-amount"]
        XCTAssertTrue(received.waitForExistence(timeout: 3))
        // 打开时已经自动停在金额框；刚才为选账户收起了键盘才要再点
        if !app.keyboards.firstMatch.exists { amount.tap() }
        amount.typeText("10")
        calculate("transfer", field: amount, operation: "×", second: "2")
        keepScreenshot("transfer-expression")
        done(in: app)
        XCTAssertEqual(amount.value as? String, "20")
        clear(received)
        received.typeText("9")
        calculate("transfer-counterpart", field: received, operation: "÷", second: "3")
        keepScreenshot("transfer-received-expression")
        leaveAndReturn(in: app)
        checkResultRevealed("transfer-counterpart")
        keepScreenshot("transfer-received-expression-returned")
        // 算式写到一半就交换：两个金额按算完的结果互换
        let swap = app.buttons["transfer-swap"]
        // iPhone Duo 屏幕矮，按钮已经滚出上沿，拖回来
        if swap.frame.minY < app.frame.minY + 20 { drag(from: app.buttons["transfer-save"], by: 110, startingAbove: 150) }
        // 页面为露出结果滚了一点，按钮上半截在标题栏下面，点下沿
        swap.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
        XCTAssertEqual(amount.value as? String, "3")
        XCTAssertEqual(received.value as? String, "20")
    }

    /// 修改流水的金额、退款，以及外币的「记入金额」弹层。
    @MainActor
    func testEntryRefundAndConvertedAmount() throws {
        let app = launchBookkeepingSearchFixtureInEnglish()
        app.buttons["home-search"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap()
        search.typeText("火锅")
        let result = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'bookkeeping-search-result-'")
        ).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 3))
        result.tap()
        let edit = app.buttons["bookkeeping-detail-edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        edit.tap()

        let amount = app.textFields["expense-edit-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        clear(amount)
        amount.typeText("50")
        calculate("expense-edit", field: amount, operation: "×", second: "2")
        done(in: app)
        XCTAssertEqual(amount.value as? String, "100")

        app.buttons["expense-edit-add-refund"].tap()
        let refund = app.textFields["expense-edit-refund"]
        XCTAssertTrue(refund.waitForExistence(timeout: 3))
        refund.typeText("12")
        calculate("expense-edit-refund", field: refund, operation: "+", second: "8")
        keepScreenshot("refund-expression")
        done(in: app)
        XCTAssertEqual(refund.value as? String, "20")
        XCTAssertTrue(app.staticTexts["expense-edit-refund-result"].label.contains("80"))

        app.buttons["expense-edit-currency"].tap()
        let dollar = app.buttons["expense-edit-currency-picker-row-USD"].firstMatch
        XCTAssertTrue(dollar.waitForExistence(timeout: 5))
        dollar.tap()
        let conversion = app.buttons["expense-edit-conversion"]
        XCTAssertTrue(conversion.waitForExistence(timeout: 3))
        conversion.tap()
        let converted = app.textFields["expense-edit-converted-input"]
        XCTAssertTrue(converted.waitForExistence(timeout: 3))
        converted.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10) + "700")
        calculate("expense-edit-converted", field: converted, operation: "+", second: "20")
        keepScreenshot("converted-expression")
        app.buttons["expense-edit-converted-save"].tap()
        XCTAssertTrue(converted.waitForNonExistence(timeout: 3))
        XCTAssertTrue(conversion.label.contains("720"), conversion.label)
    }

    /// 首页点金额打开的小票：键盘是自动弹出的，上方也要有加减乘除。
    @MainActor
    func testQuickEditFromHome() throws {
        let app = launchHomeFixtureInEnglish()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home-transaction-'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        let amount = app.textFields["quick-edit-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        amount.typeText("30")
        app.buttons["quick-edit-operator-+"].tap()
        amount.typeText("12")
        XCTAssertTrue(app.staticTexts["quick-edit-amount-result"].waitForExistence(timeout: 2))
        XCTAssertEqual(amount.value as? String, "42")
        keepScreenshot("quick-edit-expression")
    }

    /// 订阅价格。
    @MainActor
    func testSubscriptionPrice() throws {
        let app = launchIsolatedAppInEnglish()
        openTab("Profile", in: app)
        let entry = app.buttons["profile-subscriptions"]
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        entry.tap()
        let add = app.buttons["subscription-empty-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3))
        add.tap()
        let name = app.textFields["subscription-edit-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("Gym")
        let amount = app.textFields["subscription-edit-amount"]
        tap(amount, above: app.buttons["subscription-edit-save"])
        amount.typeText("120")
        calculate("subscription-edit", field: amount, operation: "÷", second: "12")
        keepScreenshot("subscription-expression")
        done(in: app)
        XCTAssertEqual(amount.value as? String, "10")
        XCTAssertTrue(app.buttons["subscription-edit-save"].isEnabled)
    }

    /// 每月预算。
    @MainActor
    func testBudget() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--ui-testing-in-memory", "--ui-testing-budget-fixture",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        openTab("Profile", in: app)
        let entry = app.buttons["profile-budget"]
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        entry.tap()
        let amount = app.buttons["budget-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        amount.tap()
        let field = app.textFields["budget-amount-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 14) + "3000")
        app.buttons["budget-operator-+"].tap()
        field.typeText("1500")
        XCTAssertEqual(field.value as? String, "3000+1500")
        let skip = app.buttons["budget-skip"]
        checkClearsKeyboard(skip.exists ? skip : app.buttons["budget-remove"], operatorKey: app.buttons["budget-operator-+"])
        keepScreenshot("budget-expression")
        done(in: app)
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        XCTAssertTrue(amount.label.contains("4,500"), amount.label)
    }

    // MARK: - 工具

    /// 保存按钮固定在页面底部的金额框：标识前缀对应的保存按钮。
    private static let bottomSaveIdentifiers = [
        "balance-adjustment": "balance-adjustment-save",
        "transfer": "transfer-save",
        "transfer-counterpart": "transfer-save",
        "expense-edit": "expense-edit-save",
        "expense-edit-refund": "expense-edit-save",
        "subscription-edit": "subscription-edit-save",
    ]

    /// 在已有焦点的金额框里点运算符、输入第二个数，确认下面出现结果。
    @MainActor
    private func calculate(_ prefix: String, field: XCUIElement, operation: String, second: String) {
        let app = XCUIApplication()
        let before = field.value as? String ?? ""
        let key = app.buttons["\(prefix)-operator-\(operation)"]
        XCTAssertTrue(key.waitForExistence(timeout: 3), "\(prefix) 键盘上方没有 \(operation)")
        key.tap()
        field.typeText(second)
        // 记账金额框给读屏念的是算好的结果，不是算式
        if prefix != "expense-edit" {
            XCTAssertEqual(field.value as? String, before + operation + second)
        }
        XCTAssertTrue(app.staticTexts["\(prefix)-amount-result"].waitForExistence(timeout: 2), "\(prefix) 没有显示结果")
        checkResultRevealed(prefix)
    }

    /// 底部有保存按钮的页面：保存按钮不被键盘上方的按钮压住，结果不藏在保存按钮后面。
    @MainActor
    private func checkResultRevealed(_ prefix: String) {
        guard let saveIdentifier = Self.bottomSaveIdentifiers[prefix] else { return }
        let app = XCUIApplication()
        let save = app.buttons[saveIdentifier]
        checkClearsKeyboard(save, operatorKey: app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "\(prefix)-operator-")
        ).firstMatch)
        // 结果出现时页面会滚一点，不能藏在保存栏后面
        let result = app.staticTexts["\(prefix)-amount-result"]
        let isRevealed = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in result.frame.maxY <= save.frame.minY }, object: nil
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [isRevealed], timeout: 3), .completed,
            "\(prefix) 的结果 \(result.frame) 被保存按钮 \(save.frame) 挡住"
        )
    }

    /// 切到桌面再回来：键盘会收起再弹出，正在写的算式还在。
    ///
    /// 不能改成直接切到别的 App：那样键盘不会真的收起，测不出结果被挡住（2026-12-30 实测）。
    @MainActor
    private func leaveAndReturn(in app: XCUIApplication) {
        let hasLeft = {
            let expectation = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in app.state != .runningForeground }, object: nil
            )
            return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
        }
        XCUIDevice.shared.press(.home)
        if !hasLeft() {
            // iPhone Duo 模拟器上按桌面键没反应，直接打开桌面
            XCUIApplication(bundleIdentifier: "com.apple.springboard").activate()
            XCTAssertTrue(hasLeft(), "没有切到桌面")
        }
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "回来以后键盘没有再弹出")
    }

    /// 键盘弹着时，底部的按钮要整个露在键盘上方那条按钮的上面，不能被压住。
    @MainActor
    private func checkClearsKeyboard(_ button: XCUIElement, operatorKey: XCUIElement) {
        // 垫高有一小段动画，等它停下
        let clears = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in button.frame.maxY <= operatorKey.frame.minY }, object: nil
        )
        let result = XCTWaiter.wait(for: [clears], timeout: 3)
        XCTAssertEqual(result, .completed, "\(button.frame) 被键盘上方的按钮 \(operatorKey.frame) 压住")
    }

    /// 点键盘上方的「完成」。
    @MainActor
    private func done(in app: XCUIApplication) {
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
    }

    /// 点一个输入框；它藏在底部保存按钮后面时先往上拖出来，不然会点到保存（iPhone Duo 合上时屏幕矮，会这样）。
    @MainActor
    private func tap(_ field: XCUIElement, above save: XCUIElement) {
        if field.frame.maxY > save.frame.minY { drag(from: save, by: -160, startingAbove: 20) }
        XCTAssertLessThanOrEqual(field.frame.maxY, save.frame.minY, "输入框还在保存按钮后面")
        field.tap()
    }

    /// 从保存按钮上方 `distance` 点的地方开始，把页面上下拖一段；`offset` 为负是往上拖。
    @MainActor
    private func drag(from save: XCUIElement, by offset: CGFloat, startingAbove distance: CGFloat) {
        let start = save.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 30, dy: -distance))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: offset)))
    }

    /// 清空一个金额框。
    @MainActor
    private func clear(_ field: XCUIElement) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
    }

    /// 在新建账户页选现金，余额直接填数或用算式填，保存。
    @MainActor
    private func createCashAccount(
        currency: String?, first: String, operation: String? = nil, second: String = "", expected: String,
        in app: XCUIApplication
    ) {
        let cash = app.descendants(matching: .any)["account-creation-type-cash"]
        XCTAssertTrue(cash.waitForExistence(timeout: 3))
        cash.tap()
        if let currency {
            let row = app.descendants(matching: .any)["account-creation-currency"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 3))
            row.tap()
            let option = app.buttons["account-creation-currency-picker-row-\(currency)"].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
        }
        let amount = app.textFields["account-creation-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 3))
        amount.tap()
        amount.typeText(first)
        if let operation {
            calculate("account-creation", field: amount, operation: operation, second: second)
            keepScreenshot("account-creation-\(currency ?? "main")")
        }
        done(in: app)
        XCTAssertEqual(amount.value as? String, expected)
        app.buttons["account-creation-save"].tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 3))
    }

    /// 账户列表里余额含指定数字的一行。
    @MainActor
    private func accountRow(containing text: String, in app: XCUIApplication) -> XCUIElement {
        let row = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'account-list-row-' AND label CONTAINS %@", text)
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        return row
    }

    /// 转账页没有预选好的一边，各选一个不同的账户。
    @MainActor
    private func pickMissingTransferAccounts(in app: XCUIApplication) {
        for (index, identifier) in ["transfer-from", "transfer-to"].enumerated() {
            app.buttons[identifier].tap()
            let options = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'transfer-account-option-'"))
            XCTAssertTrue(options.element(boundBy: index).waitForExistence(timeout: 3))
            options.element(boundBy: index).tap()
        }
    }

    /// 把当前页面留在测试结果里。
    @MainActor
    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
