import XCTest

/// 多账本：建一本、翻过去、翻回日常再翻过去；翻页时整页不能跟着崩掉。
final class SmallLedgerFlowUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCreatesLedgerAndTurnsPages() throws {
        let app = launchHomeFixtureInEnglish()
        let name = "Japan"
        createLedger(name, in: app)

        // 建好就翻过去，是一本空的
        let ledgerTitle = app.staticTexts[name].firstMatch
        XCTAssertTrue(app.buttons["small-ledger-more"].waitForExistence(timeout: 5))
        XCTAssertTrue(ledgerTitle.exists)
        XCTAssertTrue(app.buttons["small-ledger-add"].exists)
        keepScreenshot("01-empty-ledger")

        // 翻回日常，再翻过去，来回两趟
        for _ in 0 ..< 2 {
            openShelf(in: app)
            app.buttons["small-ledger-daily"].tap()
            XCTAssertTrue(app.buttons["small-ledger-more"].waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["home-summary-expense"].waitForExistence(timeout: 5))
            openShelf(in: app)
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.tap()
            XCTAssertTrue(app.buttons["small-ledger-more"].waitForExistence(timeout: 5))
        }
        keepScreenshot("02-turned-back")
    }

    /// 有账的一本：记一笔进去、翻走再翻回来、最后删掉，账回到日常。
    @MainActor
    func testRecordsIntoLedgerTurnsPagesAndDeletes() throws {
        let app = launchHomeFixtureInEnglish()
        let name = "Japan"
        createLedger(name, in: app)
        XCTAssertTrue(app.buttons["small-ledger-more"].waitForExistence(timeout: 5))

        // 看着哪本就记到哪本
        app.buttons["home-add-expense"].tap()
        let amount = app.textFields["expense-entry-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap()
        amount.typeText("12.34")
        let done = app.buttons["keyboard-bar-done"]
        if done.exists { done.tap() }
        app.buttons["expense-entry-account"].tap()
        let account = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'expense-account-selection-row-'")
        ).firstMatch
        XCTAssertTrue(account.waitForExistence(timeout: 3))
        account.tap()
        let save = app.buttons["expense-entry-save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        save.tap()
        XCTAssertTrue(app.descendants(matching: .any)["small-ledger-total"].waitForExistence(timeout: 5))
        keepScreenshot("03-ledger-with-entry")

        for _ in 0 ..< 2 {
            openShelf(in: app)
            app.buttons["small-ledger-daily"].tap()
            XCTAssertTrue(app.staticTexts["home-summary-expense"].waitForExistence(timeout: 5))
            openShelf(in: app)
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.tap()
            XCTAssertTrue(app.descendants(matching: .any)["small-ledger-total"].waitForExistence(timeout: 5))
        }

        app.buttons["small-ledger-more"].tap()
        let delete = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete'")).firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        delete.tap()
        let confirm = app.alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        keepScreenshot("04-delete-confirm")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["home-summary-expense"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["small-ledger-more"].exists)
        keepScreenshot("05-back-to-daily")
    }

    /// 打开左上角的「多账本」。
    @MainActor
    private func openShelf(in app: XCUIApplication) {
        let button = app.buttons["home-small-ledgers"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
        XCTAssertTrue(app.buttons["small-ledger-create"].waitForExistence(timeout: 5))
    }

    /// 新建一本，等弹层都收起来。
    @MainActor
    private func createLedger(_ name: String, in app: XCUIApplication) {
        openShelf(in: app)
        app.buttons["small-ledger-create"].tap()
        let field = app.textFields["small-ledger-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name + "\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
    }

    /// 截一张图留在测试结果里。
    @MainActor
    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
