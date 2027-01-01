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

    /// 「按日期添加」的日历：往回翻一年，每个月都从 1 号开始，而且排在对的星期下面。每周从周日开始。
    @MainActor
    func testAddByDateCalendarShowsWholeMonths() throws {
        try checkAddByDateCalendar(in: launchHomeFixtureInEnglish(), firstWeekday: 1)
    }

    /// 同上，每周从周一开始的地区（英国；中国大陆的系统默认是周日）。
    @MainActor
    func testAddByDateCalendarShowsWholeMonthsFromMonday() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--ui-testing-in-memory", "--ui-testing-home-fixture",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_GB",
        ]
        app.launch()
        try checkAddByDateCalendar(in: app, firstWeekday: 2)
    }

    /// 建一本、打开「按日期添加」，从这个月往回翻 12 个月，逐月核对 1 号到月末的位置。
    @MainActor
    private func checkAddByDateCalendar(in app: XCUIApplication, firstWeekday: Int) throws {
        createLedger("Japan", in: app)
        let add = app.buttons["small-ledger-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()

        let calendar = Calendar(identifier: .gregorian)
        let thisMonth = calendar.dateInterval(of: .month, for: .now)?.start ?? .now
        for offset in 0 ..< 12 {
            guard let first = calendar.date(byAdding: .month, value: -offset, to: thisMonth),
                  let dayCount = calendar.range(of: .day, in: .month, for: first)?.count else { return XCTFail("算不出月份") }
            let month = calendar.component(.year, from: first) * 100 + calendar.component(.month, from: first)
            let leading = (calendar.component(.weekday, from: first) - firstWeekday + 7) % 7
            XCTAssertTrue(app.buttons["small-ledger-day-\(month * 100 + 1)"].waitForExistence(timeout: 5), "\(month) 没有 1 号")
            // 整页只读一次，逐个去问每一天会慢很多
            let frames = Self.dayFrames(in: try app.snapshot())
            guard let origin = frames[month * 100 + 1] else { return XCTFail("\(month) 没有 1 号") }
            let left = origin.minX - CGFloat(leading) * origin.width
            XCTAssertGreaterThanOrEqual(left, 0, "\(month) 的 1 号排错了列")
            for number in 1 ... dayCount {
                guard let frame = frames[month * 100 + number] else { XCTFail("\(month) 没有 \(number) 号"); continue }
                let cell = leading + number - 1
                XCTAssertEqual(frame.minX, left + CGFloat(cell % 7) * origin.width, accuracy: 2, "\(month) 的 \(number) 号排错了列")
                XCTAssertEqual(frame.minY > origin.minY + 1, cell >= 7, "\(month) 的 \(number) 号排错了行")
            }
            keepScreenshot("calendar-\(firstWeekday)-\(month)")
            app.buttons["small-ledger-previous-month"].tap()
        }
    }

    /// 一份界面快照里每一天的位置，键是 `YYYYMMDD`。
    private static func dayFrames(in snapshot: any XCUIElementSnapshot) -> [Int: CGRect] {
        let prefix = "small-ledger-day-"
        var frames: [Int: CGRect] = [:]
        if snapshot.identifier.hasPrefix(prefix), let day = Int(snapshot.identifier.dropFirst(prefix.count)) {
            frames[day] = snapshot.frame
        }
        for child in snapshot.children { frames.merge(dayFrames(in: child)) { first, _ in first } }
        return frames
    }

    /// 三本之间跳着翻：往后翻、隔着一本翻、往回翻、回日常，再连着快翻，最后都停在对的那本。
    @MainActor
    func testTurnsAcrossThreeLedgers() throws {
        let app = launchHomeFixtureInEnglish()
        createLedger("Japan", in: app)
        XCTAssertTrue(app.buttons["small-ledger-more"].waitForExistence(timeout: 5))
        createLedger("Reno", in: app)
        XCTAssertTrue(app.staticTexts["Reno"].firstMatch.waitForExistence(timeout: 5))

        // Reno → Japan → 日常 → Reno → 日常 → Japan
        for name in ["Japan", nil, "Reno", nil, "Japan"] as [String?] {
            turn(to: name, in: app)
            if let name {
                XCTAssertTrue(app.buttons["small-ledger-more"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 5))
            } else {
                XCTAssertTrue(app.staticTexts["home-summary-expense"].waitForExistence(timeout: 5))
                XCTAssertFalse(app.buttons["small-ledger-more"].exists)
            }
        }
    }

    /// 翻开着小账本：只有记账页的话筒跟着它，另外三页的话筒、截图转到的表单都是日常；导出 Excel 可以只选一本。
    @MainActor
    func testOnlyHomeMicFollowsOpenLedgerAndExportPicksOne() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--ui-testing-in-memory", "--ui-testing-home-fixture", "--ui-testing-screenshot-shortcut",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        createLedger("Japan", in: app)
        XCTAssertTrue(app.buttons["small-ledger-more"].waitForExistence(timeout: 5))

        let mic = app.descendants(matching: .any)["voice-mic"].firstMatch
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        XCTAssertEqual(mic.value as? String, "Into Japan")
        for tab in ["Charts", "Accounts", "Profile"] {
            openTab(tab, in: app)
            XCTAssertTrue(mic.waitForExistence(timeout: 5), tab)
            XCTAssertNotEqual(mic.value as? String, "Into Japan", tab)
            keepScreenshot("mic-\(tab)")
        }

        app.buttons["profile-data-settings"].tap()
        let export = app.buttons["settings-excel-export"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        scroll(to: export, in: app, by: { $0.swipeUp() })
        export.tap()
        let ledger = app.buttons["excel-export-ledger"]
        XCTAssertTrue(ledger.waitForExistence(timeout: 5))
        keepScreenshot("export-all")
        ledger.tap()
        app.buttons["Daily"].firstMatch.tap()
        let summary = app.staticTexts["excel-export-summary"]
        let isDaily = NSPredicate(format: "label CONTAINS 'Transfers and account balances are left out'")
        wait(for: [expectation(for: isDaily, evaluatedWith: summary)], timeout: 5)
        keepScreenshot("export-daily")
        app.buttons["excel-export-close"].tap()
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons["profile-bookkeeping-settings"].tap()
        app.buttons["profile-screenshot-shortcut"].tap()
        let invoke = app.buttons["screenshot-shortcut-test-invoke"]
        app.swipeUp()
        XCTAssertTrue(invoke.waitForExistence(timeout: 5))
        invoke.tap()
        XCTAssertTrue(app.buttons["screenshot-entry-close"].waitForExistence(timeout: 5))
        let row = app.buttons["expense-entry-small-ledger"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Daily"), row.label)
        keepScreenshot("screenshot-form")
    }

    /// 在「多账本」里点一本；`nil` 是日常。
    @MainActor
    private func turn(to name: String?, in app: XCUIApplication) {
        openShelf(in: app)
        if let name {
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.tap()
        } else {
            app.buttons["small-ledger-daily"].tap()
        }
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
