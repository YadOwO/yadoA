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
        recordEntry(in: app)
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
        let delete = app.buttons["small-ledger-delete"]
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

    /// 有账的一页上只有花了多少和每一笔：「钱花在哪」点开看排行；名字、算进日常、按日期添加都在「账本设置」里，改完回到那里写着新的样子。
    @MainActor
    func testSettingsLiveBehindMoreButton() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--ui-testing-in-memory", "--ui-testing-home-fixture",
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
        ]
        app.launch()
        createLedger("日本旅行", in: app, screenshot: "settings-00-create")
        recordEntry(in: app)
        // 设一次就不动的都不在页面上
        for id in ["small-ledger-add", "small-ledger-default", "small-ledger-counting", "small-ledger-default-note"] {
            XCTAssertFalse(app.buttons[id].exists, id)
        }
        keepScreenshot("settings-01-page")

        let ranking = app.buttons["small-ledger-ranking"]
        XCTAssertTrue(ranking.label.contains("100%"), ranking.label)
        ranking.tap()
        XCTAssertTrue(app.descendants(matching: .any)["category-ranking"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        keepScreenshot("settings-02-ranking")
        // 点一类看它的每一笔，再点一笔看详情，一路退回来
        app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'category-ranking-expense.'")
        ).firstMatch.tap()
        let item = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'small-ledger-category-result-'")
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        keepScreenshot("settings-02b-category")
        item.tap()
        XCTAssertTrue(app.buttons["bookkeeping-detail-edit"].waitForExistence(timeout: 5))
        keepScreenshot("settings-02c-detail")
        for _ in 0 ..< 2 {
            app.navigationBars.buttons.matching(NSPredicate(format: "identifier == 'BackButton'")).firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.6)
        }
        app.buttons["small-ledger-ranking-close"].tap()
        XCTAssertTrue(app.buttons["small-ledger-ranking-close"].waitForNonExistence(timeout: 5))

        app.buttons["small-ledger-more"].tap()
        let name = app.buttons["small-ledger-rename"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        keepScreenshot("settings-03-sheet")

        // 改名
        name.tap()
        let field = app.textFields["small-ledger-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("二\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(name.label.contains("二"), name.label)

        // 算进日常
        let counting = app.buttons["small-ledger-counting"]
        XCTAssertTrue(counting.label.contains("不算"), counting.label)
        counting.tap()
        let count = app.buttons["small-ledger-count-month"]
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        count.tap()
        Thread.sleep(forTimeInterval: 0.8)
        keepScreenshot("settings-04-counting")
        app.navigationBars["算进日常"].buttons.firstMatch.tap()
        XCTAssertTrue(count.waitForNonExistence(timeout: 5))
        XCTAssertFalse(counting.label.contains("不算"), counting.label)

        // 默认记到这本：关掉弹层回到设置
        app.buttons["small-ledger-default"].tap()
        let on = app.buttons["small-ledger-default-on"]
        XCTAssertTrue(on.waitForExistence(timeout: 5))
        on.tap()
        Thread.sleep(forTimeInterval: 1.3)
        app.buttons["small-ledger-default-close"].tap()
        XCTAssertTrue(on.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["small-ledger-default"].label.contains("到"))
        keepScreenshot("settings-05-changed")

        // 按日期添加：取消回到设置，放好了两层一起收起
        let add = app.buttons["small-ledger-add"]
        add.tap()
        let confirm = app.buttons["small-ledger-add-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        app.navigationBars["按日期添加"].buttons.firstMatch.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(add.isHittable)
        add.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        let month = TransactionDayText.today / 100
        app.buttons["small-ledger-day-\(month * 100 + 1)"].tap()
        app.buttons["small-ledger-day-\(month * 100 + 28)"].tap()
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: confirm)], timeout: 5)
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertTrue(add.waitForNonExistence(timeout: 5))

        // 回到账本：开着「默认记到这本」时多一小行，点了去改
        let note = app.buttons["small-ledger-default-note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        keepScreenshot("settings-06-page-with-note")
        note.tap()
        let off = app.buttons["small-ledger-default-off"]
        XCTAssertTrue(off.waitForExistence(timeout: 5))
        off.tap()
        Thread.sleep(forTimeInterval: 1.3)
        app.buttons["small-ledger-default-close"].tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
    }

    /// 小账本里的每一笔和首页一样：点金额直接改金额，点别处不弹键盘，长按看详情、再记一笔，左滑删除要先问。
    @MainActor
    func testEntriesBehaveLikeHome() throws {
        let app = launchHomeFixtureInEnglish()
        createLedger("Japan", in: app)
        XCTAssertTrue(app.buttons["small-ledger-more"].waitForExistence(timeout: 5))
        recordEntry(in: app)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home-transaction-'"))
        let first = rows.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        let row = app.buttons[first.identifier]
        let total = app.staticTexts["small-ledger-total"]
        Thread.sleep(forTimeInterval: 0.9)
        keepScreenshot("rows-01-just-added")

        // 点金额：小票停在金额上、整段选中，改完原地换成新的
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        let amount = app.textFields["quick-edit-amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "点金额打开直接弹键盘")
        keepScreenshot("rows-02-amount")
        amount.typeText("56")
        app.buttons["quick-edit-save"].tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.7)
        keepScreenshot("rows-03-revising")
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS '56.00'"), evaluatedWith: row)], timeout: 6)

        // 点图标：不弹键盘
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout: 1), "点图标打开不弹键盘")
        app.buttons["expense-edit-cancel"].firstMatch.tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 5))

        // 长按：看详情，返回
        row.press(forDuration: 1)
        let detail = app.buttons["View Details"]
        XCTAssertTrue(detail.waitForExistence(timeout: 3))
        keepScreenshot("rows-04-menu")
        detail.tap()
        XCTAssertTrue(app.navigationBars["Transaction Details"].waitForExistence(timeout: 5))
        // iPad 两栏时详情在右栏，没有返回键
        let back = app.navigationBars["Transaction Details"].buttons["BackButton"]
        if back.exists { back.tap() }
        XCTAssertTrue(app.buttons["small-ledger-more"].waitForExistence(timeout: 5))

        // 长按：再记一笔，还在这本里
        row.press(forDuration: 1)
        let repeatAction = app.buttons["Record Again"]
        XCTAssertTrue(repeatAction.waitForExistence(timeout: 3))
        repeatAction.tap()
        let ledger = app.buttons["expense-entry-small-ledger"]
        XCTAssertTrue(ledger.waitForExistence(timeout: 5))
        XCTAssertTrue(ledger.label.contains("Japan"), ledger.label)
        app.buttons["expense-entry-save"].firstMatch.tap()
        XCTAssertTrue(app.buttons["small-ledger-more"].waitForExistence(timeout: 5))
        wait(for: [expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: rows)], timeout: 5)

        // 左滑删除：取消还在，确认后划掉、收起；两笔都删完回到空的一页
        let delete = app.buttons["Delete Transaction"]
        let alert = app.alerts.firstMatch
        row.swipeLeft()
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        keepScreenshot("rows-05-swipe")
        delete.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        for index in 0 ..< 2 {
            rows.firstMatch.swipeLeft()
            XCTAssertTrue(delete.waitForExistence(timeout: 3))
            delete.tap()
            XCTAssertTrue(alert.waitForExistence(timeout: 3))
            alert.buttons["Delete Transaction"].tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 3))
            Thread.sleep(forTimeInterval: 0.8)
            keepScreenshot("rows-06-struck-\(index)")
            wait(for: [expectation(for: NSPredicate(format: "count == \(1 - index)"), evaluatedWith: rows)], timeout: 5)
        }
        XCTAssertTrue(app.buttons["small-ledger-add"].waitForExistence(timeout: 5))
        XCTAssertFalse(total.exists)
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

    /// 「默认记到这本」：截图进了日常 → 纸条提醒 → 点了直接打开 → 换日子 → 别处的话筒和截图都进这本 → 关掉。
    @MainActor
    func testSavesHereByDefaultForChosenDays() throws {
        let app = XCUIApplication()
        app.launchArguments += [
            "--ui-testing-in-memory", "--ui-testing-home-fixture", "--ui-testing-screenshot-shortcut",
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
        ]
        app.launch()
        createLedger("日本旅行", in: app)
        let row = app.buttons["small-ledger-default"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("关"), row.label)
        keepScreenshot("default-01-empty-off")

        // 记一笔，纸条露在有账的那一页上；截图用夹具里的按钮代替
        recordEntry(in: app)
        openScreenshotSettings(in: app)
        let missed = app.buttons["screenshot-shortcut-test-missed"]
        app.swipeUp()
        XCTAssertTrue(missed.waitForExistence(timeout: 5))
        missed.tap()
        // 二级页没有底部标签，退回「我的」再切
        for _ in 0 ..< 2 { app.navigationBars.buttons.firstMatch.tap() }
        // 刚才往上滑时标签栏收起来了，滑回来
        app.swipeDown()
        openTab("记账", in: app)
        let slip = app.buttons["small-ledger-missed"]
        XCTAssertTrue(slip.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.8)
        keepScreenshot("default-02-slip")
        slip.tap()

        let on = app.buttons["small-ledger-default-on"]
        XCTAssertTrue(on.waitForExistence(timeout: 5))
        wait(for: [expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: on)], timeout: 5)
        Thread.sleep(forTimeInterval: 1.2)
        keepScreenshot("default-03-on")

        // 换成今天到下个月 2 号
        let today = TransactionDayText.today
        app.buttons["small-ledger-day-\(today)"].tap()
        keepScreenshot("default-04-picking")
        app.buttons["small-ledger-next-month"].tap()
        let end = app.buttons["small-ledger-day-\(TransactionDayText.nextMonth * 100 + 2)"]
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        end.tap()
        Thread.sleep(forTimeInterval: 0.5)
        keepScreenshot("default-05-picked")

        // 关了再开，来回两次，最后停在开着
        for name in ["off", "on", "off", "on"] {
            app.buttons["small-ledger-default-\(name)"].tap()
            Thread.sleep(forTimeInterval: 1.3)
        }
        XCTAssertTrue(on.isSelected)
        app.buttons["small-ledger-default-close"].tap()
        XCTAssertTrue(on.waitForNonExistence(timeout: 5))
        let note = app.buttons["small-ledger-default-note"]
        XCTAssertTrue(note.label.contains("到"), note.label)
        XCTAssertTrue(slip.waitForNonExistence(timeout: 5))
        keepScreenshot("default-06-row")

        let form = app.buttons["expense-entry-small-ledger"]

        // 别的页的话筒跟着走；翻回日常时写明是日常
        let mic = app.descendants(matching: .any)["voice-mic"].firstMatch
        openTab("账户", in: app)
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        XCTAssertEqual(mic.value as? String, "记到日本旅行")
        openTab("记账", in: app)
        openShelf(in: app)
        XCTAssertTrue(app.buttons["small-ledger-default-line"].waitForExistence(timeout: 5))
        keepScreenshot("default-07-shelf")
        app.buttons["small-ledger-daily"].tap()
        XCTAssertTrue(app.buttons["small-ledger-more"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(mic.value as? String, "记到日常")
        keepScreenshot("default-08-daily")

        // 从小组件来记一笔：先翻到这本，表单选中它；小组件的链接系统里打不开，用夹具里的按钮走同一个入口
        openScreenshotSettings(in: app)
        app.swipeUp()
        let widget = app.buttons["screenshot-shortcut-test-widget"]
        XCTAssertTrue(widget.waitForExistence(timeout: 5))
        widget.tap()
        XCTAssertTrue(form.waitForExistence(timeout: 8))
        XCTAssertTrue(form.label.contains("日本旅行"), form.label)
        keepScreenshot("default-09-widget-form")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["small-ledger-more"].waitForExistence(timeout: 5))

        // 截图转到的表单默认选中这本
        app.swipeDown()
        openTab("我的", in: app)
        let invoke = app.buttons["screenshot-shortcut-test-invoke"]
        XCTAssertTrue(invoke.waitForExistence(timeout: 5))
        invoke.tap()
        XCTAssertTrue(app.buttons["screenshot-entry-close"].waitForExistence(timeout: 5))
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        XCTAssertTrue(form.label.contains("日本旅行"), form.label)
    }

    /// 在翻开的那本里手动记一笔，等它出现在这本里。
    @MainActor
    private func recordEntry(in app: XCUIApplication) {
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
    }

    /// 今天和下个月，写成日历格子标识里的数字。
    private enum TransactionDayText {
        /// 公历。
        private static let calendar = Calendar(identifier: .gregorian)

        /// 今天，`YYYYMMDD`。
        static var today: Int { month(of: .now) * 100 + calendar.component(.day, from: .now) }

        /// 下个月，`YYYYMM`。
        static var nextMonth: Int {
            let start = calendar.dateInterval(of: .month, for: .now)?.start ?? .now
            return month(of: calendar.date(byAdding: .month, value: 1, to: start) ?? .now)
        }

        /// 日期所在的月，`YYYYMM`。
        private static func month(of date: Date) -> Int {
            calendar.component(.year, from: date) * 100 + calendar.component(.month, from: date)
        }
    }

    /// 在「我的」里打开截图记账的设置页。
    @MainActor
    private func openScreenshotSettings(in app: XCUIApplication) {
        openTab("我的", in: app)
        let settings = app.buttons["profile-bookkeeping-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let screenshot = app.buttons["profile-screenshot-shortcut"]
        XCTAssertTrue(screenshot.waitForExistence(timeout: 5))
        screenshot.tap()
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

    /// 新建一本，等弹层都收起来；给了 `screenshot` 就在新建那一层截一张。
    @MainActor
    private func createLedger(_ name: String, in app: XCUIApplication, screenshot: String? = nil) {
        openShelf(in: app)
        app.buttons["small-ledger-create"].tap()
        let field = app.textFields["small-ledger-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(name)
        if let screenshot { keepScreenshot(screenshot) }
        field.typeText("\n")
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
