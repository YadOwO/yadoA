import XCTest

/// 点订阅先到详情页：点订阅页的票据行进入，「我已取消」后顶部的轻提示可以撤销，「编辑」打开编辑页。
final class SubscriptionDetailFlowUITests: XCTestCase {
    @MainActor
    func testTappingSubscriptionOpensDetailAndQuickCancelCanBeUndone() throws {
        let app = launchIsolatedAppInEnglish()
        openSubscriptions(in: app)
        addSubscription(named: "Netflix", amount: "15", in: app)

        // 点票据行：先到详情页，不是编辑页（只有 1 条订阅时不显示近期卡叠）
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "subscription-row-")).firstMatch
        if !row.waitForExistence(timeout: 3) || !row.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 3), app.debugDescription)
        row.tap()
        XCTAssertTrue(app.buttons["subscription-detail-edit"].waitForExistence(timeout: 3), app.debugDescription)
        let markCancelled = app.buttons["subscription-detail-mark-cancelled"]
        XCTAssertTrue(scrollUntilHittable(markCancelled, in: app), app.debugDescription)
        XCTAssertFalse(app.buttons["subscription-edit-save"].exists)

        // 我已取消：按钮收起，顶部出一条带撤销的提示
        markCancelled.tap()
        let undo = app.buttons["subscription-cancelled-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(markCancelled.waitForNonExistence(timeout: 3))

        // 撤销：又回到订阅中，按钮回来
        undo.tap()
        // 退订指引那节重新出现，可能把按钮挤到屏幕外，按需再滑回来
        _ = markCancelled.waitForExistence(timeout: 3)
        XCTAssertTrue(scrollUntilHittable(markCancelled, in: app), app.debugDescription)

        // 右上角编辑打开原来的编辑页
        app.buttons["subscription-detail-edit"].tap()
        XCTAssertTrue(app.buttons["subscription-edit-save"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testLongPressMenuOffersEditAndQuickCancel() throws {
        let app = launchIsolatedAppInEnglish()
        openSubscriptions(in: app)
        addSubscription(named: "Spotify", amount: "11", in: app)

        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "subscription-row-")).firstMatch
        if !row.waitForExistence(timeout: 3) || !row.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 3), app.debugDescription)
        row.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 3), app.debugDescription)
        let cancelItem = app.buttons["I've Cancelled"]
        XCTAssertTrue(cancelItem.exists)
        cancelItem.tap()
        XCTAssertTrue(app.buttons["subscription-cancelled-undo"].waitForExistence(timeout: 3), app.debugDescription)
    }

    /// 详情页是懒加载列表，屏幕外的行不在无障碍树里，往上滑直到能点到。
    /// - Parameters:
    ///   - element: 要找的控件。
    ///   - app: 当前 App。
    ///   - maxSwipes: 最多上滑几次。
    /// - Returns: 控件存在且能点到时返回 `true`。
    @MainActor
    private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 5) -> Bool {
        if element.exists && element.isHittable {
            return true
        }
        for _ in 0..<maxSwipes {
            app.swipeUp()
            if element.exists && element.isHittable {
                return true
            }
        }
        return false
    }

    /// 打开「我的 › 订阅」。
    @MainActor
    private func openSubscriptions(in app: XCUIApplication) {
        let profile = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 5))
        profile.tap()
        let entry = app.buttons["profile-subscriptions"]
        XCTAssertTrue(entry.waitForExistence(timeout: 3))
        entry.tap()
    }

    /// 在空的订阅页手动加一条每月的订阅。
    @MainActor
    private func addSubscription(named name: String, amount: String, in app: XCUIApplication) {
        let add = app.buttons["subscription-empty-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 3), app.debugDescription)
        add.tap()
        let nameField = app.textFields["subscription-edit-name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 3))
        nameField.tap()
        nameField.typeText(name)
        let amountField = app.textFields["subscription-edit-amount"]
        amountField.tap()
        amountField.typeText(amount)
        let save = app.buttons["subscription-edit-save"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 3))
    }
}
