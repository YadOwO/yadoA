import XCTest

/// iPad 适配截图巡检：在 iPad 模拟器上把主要页面按固定顺序截一圈，供人工看图找问题。
///
/// 这一组测试只做截图，不做业务断言：进不去的页面用 `note` 记录原因后继续下一篇；App 崩溃或退出时记下所在步骤。
/// 平时跑 UI 测试时全部跳过：只有 `docs/ipad/survey.sh` 会设置 `TEST_RUNNER_IPAD_SURVEY=1`，
/// 并通过 `TEST_RUNNER_IPAD_ORIENTATION`（`portrait` 或 `landscape`）指定方向。
/// 语言固定简体中文。截图作为 `XCTAttachment` 保留，名字为 `两位序号-页面英文名`，由脚本导出改名。
final class IPadSurveyUITests: XCTestCase {
    /// 所有巡检启动参数共用的语言与显示偏好。
    private static let baseArguments = [
        "-AppleLanguages", "(zh-Hans)",
        "-AppleLocale", "zh_CN",
        "-home.summary.amountsVisible", "YES"
    ]

    override func setUpWithError() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["IPAD_SURVEY"] == "1",
            "只在 docs/ipad/survey.sh 做 iPad 截图巡检时运行"
        )
        continueAfterFailure = true
    }

    // MARK: - 一级页面与记账页二级页面

    /// 四个一级 Tab，以及记账页的流水编辑/详情、记一笔和记账搜索。
    @MainActor
    func testHomeTabsAndPages() throws {
        let app = launch(["--appstore-scene", "home"])
        let row = firstTransactionRow(in: app)
        guard waitExists(row, timeout: 25) else {
            note("01-home", "启动后没有等到记账流水行")
            return
        }
        shot("01-home", in: app)

        if selectTab("图表", in: app, page: "02-charts") {
            let summary = app.descendants(matching: .any)["chart-summary-card"].firstMatch
            let selector = app.buttons["chart-time-selector"].firstMatch
            if waitExists(summary, timeout: 12) || waitExists(selector, timeout: 5) {
                shot("02-charts", in: app)
            } else {
                note("02-charts", "切到图表 Tab 后没有等到图表内容")
            }
        }

        if selectTab("账户", in: app, page: "03-accounts") {
            let summary = app.descendants(matching: .any)["account-list-summary-card"].firstMatch
            let accountRow = firstAccountRow(in: app)
            if waitExists(summary, timeout: 12) || waitExists(accountRow, timeout: 5) {
                shot("03-accounts", in: app)
            } else {
                note("03-accounts", "切到账户 Tab 后没有等到账户内容")
            }
        }

        if selectTab("我的", in: app, page: "04-profile") {
            let entry = app.buttons["profile-bills"].firstMatch
            if waitExists(entry, timeout: 12) {
                shot("04-profile", in: app)
            } else {
                note("04-profile", "切到我的 Tab 后没有等到我的页入口")
            }
        }

        guard selectTab("记账", in: app, page: "05-transaction") else { return }
        guard waitExists(row, timeout: 12) else {
            note("05-transaction", "切回记账 Tab 后没有流水行")
            return
        }

        // 点一笔流水打开半屏编辑小票，再点「查看详情」进入右栏详情。
        var detailCaptured = false
        if tapAndWait(
            page: "05-transaction-quick-edit",
            source: row,
            target: app.buttons["expense-edit-cancel"].firstMatch,
            in: app
        ) {
            shot("05-transaction-quick-edit", in: app)
            let openDetail = app.buttons["quick-edit-open-detail"].firstMatch
            if scrollSheetToHittable(openDetail, in: app), tap(openDetail, in: app, page: "05-transaction-detail") {
                if waitDetailContent(in: app) {
                    shot("05-transaction-detail", in: app)
                    detailCaptured = true
                } else {
                    note("05-transaction-detail", "点「查看详情」后没有等到流水详情")
                }
            }
        } else {
            note("05-transaction-quick-edit", "点流水后没有等到半屏编辑小票")
        }

        // 小票可能还开着（比如窄高屏幕里「查看详情」在滚动区外）：先取消，避免挡住后面的桌面入口。
        let closeQuickEdit = app.buttons["expense-edit-cancel"].firstMatch
        if waitExists(closeQuickEdit, timeout: 2) {
            if waitHittable(closeQuickEdit, timeout: 2) {
                closeQuickEdit.tap()
            }
            Thread.sleep(forTimeInterval: 0.8)
        }

        // 小票里没走到详情时，再用长按流水的「查看详情」兜底。
        if !detailCaptured {
            if waitHittable(row, timeout: 5) {
                row.press(forDuration: 1.0)
                let detailItem = app.buttons["home-transaction-detail"].firstMatch
                let labelItem = app.buttons["查看详情"].firstMatch
                let item: XCUIElement
                if waitExists(detailItem, timeout: 2) {
                    item = detailItem
                } else if waitExists(labelItem, timeout: 2) {
                    item = labelItem
                } else {
                    item = detailItem
                }
                if waitHittable(item, timeout: 2), tap(item, in: app, page: "05-transaction-detail") {
                    if waitDetailContent(in: app) {
                        shot("05-transaction-detail", in: app)
                        detailCaptured = true
                    }
                }
            }
            if !detailCaptured {
                note("05-transaction-detail", "小票和长按菜单都没能打开流水详情")
            }
        }

        captureDiscardPrompt(in: app)

        let addExpense = app.buttons["home-add-expense"].firstMatch
        if tapAndWait(
            page: "06-expense-entry",
            source: addExpense,
            target: app.descendants(matching: .any)["expense-entry-amount"].firstMatch,
            in: app
        ) {
            shot("06-expense-entry", in: app)
        } else {
            note("06-expense-entry", "点「记一笔」后没有等到记账表单")
        }

        let search = app.buttons["home-search"].firstMatch
        if tapAndWait(
            page: "07-search",
            source: search,
            target: app.searchFields.firstMatch,
            in: app
        ) {
            shot("07-search", in: app)
        } else {
            note("07-search", "点「搜索记账」后没有等到搜索页")
        }
    }

    /// 两栏时右栏的编辑小票改了一半，再点左栏另一笔：应先问要不要放弃修改；截下确认框后放弃，右栏换成另一笔。
    ///
    /// 只在两栏展开时有意义：点流水后左栏的另一行还能点（单栏时小票是弹层，盖住了列表）。
    @MainActor
    private func captureDiscardPrompt(in app: XCUIApplication) {
        let page = "05-transaction-discard-prompt"
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home-transaction-'"))
        let firstRow = rows.element(boundBy: 0)
        let secondRow = rows.element(boundBy: 1)
        guard tapAndWait(
            page: page,
            source: firstRow,
            target: app.buttons["expense-edit-cancel"].firstMatch,
            in: app
        ) else {
            note(page, "点流水后没有等到右栏的编辑小票")
            return
        }
        guard waitHittable(secondRow, timeout: 3) else {
            note(page, "编辑小票打开后左栏的流水点不到（可能没有展开成两栏）")
            return
        }
        let noteField = app.descendants(matching: .any)["quick-edit-note"].firstMatch
        guard tap(noteField, in: app, page: page) else {
            note(page, "编辑小票里找不到备注输入框")
            return
        }
        Thread.sleep(forTimeInterval: 0.6)
        app.typeText("改")
        secondRow.tap()
        let discard = app.alerts.buttons["放弃修改"].firstMatch
        guard waitExists(discard, timeout: 4) else {
            note(page, "改了一半再点左栏另一笔，没有问要不要放弃修改")
            shot(page, in: app)
            return
        }
        shot(page, in: app, settle: 0.8)
        discard.tap()
        Thread.sleep(forTimeInterval: 0.8)
    }

    // MARK: - 账户

    /// 账户详情与新增账户（账户模板列表）。
    @MainActor
    func testAccountPages() throws {
        let app = launch(["--appstore-scene", "home"])
        guard selectTab("账户", in: app, page: "08-account-detail") else { return }
        let row = firstAccountRow(in: app)
        guard waitHittable(row, timeout: 20) else {
            note("08-account-detail", "账户页没有可点的账户行")
            return
        }
        if tapAndWait(
            page: "08-account-detail",
            source: row,
            target: app.staticTexts["account-detail-amount"].firstMatch,
            in: app
        ) {
            shot("08-account-detail", in: app)
        } else {
            note("08-account-detail", "点账户后没有等到账户详情")
        }

        let add = app.buttons["account-list-toolbar-add"].firstMatch
        if tapAndWait(
            page: "09-account-creation",
            source: add,
            target: app.buttons["account-creation-cancel"].firstMatch,
            in: app
        ) {
            shot("09-account-creation", in: app)
            let cancel = app.buttons["account-creation-cancel"].firstMatch
            if waitHittable(cancel, timeout: 3) {
                cancel.tap()
            }
        } else {
            note("09-account-creation", "点添加账户后没有等到账户模板列表")
        }
    }

    /// 账户页「更多」菜单里的转账。
    @MainActor
    func testTransfer() throws {
        let app = launch(["--appstore-scene", "home"])
        guard selectTab("账户", in: app, page: "10-transfer") else { return }
        guard waitExists(firstAccountRow(in: app), timeout: 20) else {
            note("10-transfer", "账户页没有账户内容")
            return
        }

        var more = app.buttons["account-list-more"].firstMatch
        if !waitHittable(more, timeout: 3) {
            more = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "更多", "More")).firstMatch
        }
        guard tap(more, in: app, page: "10-transfer") else {
            note("10-transfer", "找不到账户页「更多」按钮")
            return
        }

        var transferItem = app.buttons["account-list-transfer"].firstMatch
        if !waitExists(transferItem, timeout: 2) {
            transferItem = app.buttons["转账"].firstMatch
        }
        guard tapAndWait(
            page: "10-transfer",
            source: transferItem,
            target: app.buttons["transfer-save"].firstMatch,
            in: app
        ) else {
            note("10-transfer", "「更多」菜单里点不到转账或没有等到转账表单")
            return
        }
        shot("10-transfer", in: app)
    }

    // MARK: - 我的

    /// 订阅列表与订阅详情、账单月报与年报、设置、分类管理。
    @MainActor
    func testProfilePages() throws {
        let app = launch(["--appstore-scene", "home"])
        guard selectTab("我的", in: app, page: "11-subscriptions-list") else { return }
        let billsEntry = app.buttons["profile-bills"].firstMatch
        guard waitExists(billsEntry, timeout: 20) else {
            note("11-subscriptions-list", "我的页没有加载出账单入口")
            return
        }

        // 订阅：空列表时先手动加一条，才能看到列表行和详情。
        let subscriptionsEntry = app.buttons["profile-subscriptions"].firstMatch
        if scrollToHittable(subscriptionsEntry, in: app, side: .sidebar, page: "11-subscriptions-list"),
           tap(subscriptionsEntry, in: app, page: "11-subscriptions-list") {
            let emptyAdd = app.buttons["subscription-empty-add"].firstMatch
            let add = app.buttons["subscription-add"].firstMatch
            if waitExists(emptyAdd, timeout: 10) || waitExists(add, timeout: 4) {
                var row = firstSubscriptionRow(in: app)
                if emptyAdd.exists {
                    let opened = openSubscriptionEditor(from: emptyAdd, in: app)
                    if opened {
                        fillAndSaveSubscription(in: app)
                    }
                    row = firstSubscriptionRow(in: app)
                }
                if waitExists(row, timeout: 12) {
                    shot("11-subscriptions-list", in: app)
                    if scrollToHittable(row, in: app, side: .detail, page: "11-subscription-detail"),
                       tap(row, in: app, page: "11-subscription-detail") {
                        let detailEdit = app.buttons["subscription-detail-edit"].firstMatch
                        let markCancelled = app.buttons["subscription-detail-mark-cancelled"].firstMatch
                        if waitExists(detailEdit, timeout: 12) || waitExists(markCancelled, timeout: 5) {
                            shot("11-subscription-detail", in: app)
                        } else {
                            note("11-subscription-detail", "点订阅后没有等到订阅详情")
                        }
                    }
                } else {
                    note("11-subscriptions-list", "添加订阅后列表里没有出现订阅行，截了当前订阅页")
                    shot("11-subscriptions-list", in: app)
                    note("11-subscription-detail", "没有订阅行可点")
                }
            } else {
                note("11-subscriptions-list", "打开订阅页后没有等到空状态或列表")
                note("11-subscription-detail", "订阅页未打开")
            }
        } else {
            note("11-subscriptions-list", "我的页里找不到或点不到订阅入口")
            note("11-subscription-detail", "订阅页未打开")
        }

        // 账单：月报、年报各一张。
        if scrollToHittable(billsEntry, in: app, side: .sidebar, page: "12-bill-report-month"),
           tap(billsEntry, in: app, page: "12-bill-report-month") {
            if waitExists(app.buttons["bill-year-selector"].firstMatch, timeout: 10) {
                let monthRow = app.buttons.matching(
                    NSPredicate(format: "identifier BEGINSWITH 'bill-row-'")
                ).firstMatch
                if waitExists(monthRow, timeout: 5) {
                    if !monthRow.isHittable {
                        _ = scrollToHittable(monthRow, in: app, side: .detail, page: "12-bill-report-month")
                    }
                    if tap(monthRow, in: app, page: "12-bill-report-month") {
                        if waitExists(app.staticTexts["bill-report-period"].firstMatch, timeout: 12)
                            || waitExists(app.staticTexts["bill-report-summary-text"].firstMatch, timeout: 5) {
                            shot("12-bill-report-month", in: app)
                        } else {
                            note("12-bill-report-month", "点账单月份后没有等到月度报告")
                        }
                    }
                } else {
                    note("12-bill-report-month", "账单页没有可点的月份行")
                }

                // 再点一次「我的 › 账单」把右栏的月报收起，回到账单列表；再点年度报告入口。
                if scrollToHittable(billsEntry, in: app, side: .sidebar, page: "12-bill-report-year"),
                   tap(billsEntry, in: app, page: "12-bill-report-year"),
                   waitExists(app.buttons["bill-year-selector"].firstMatch, timeout: 10) {
                    let yearLink = app.buttons["bill-year-report-link"].firstMatch
                    if scrollToHittable(yearLink, in: app, side: .detail, page: "12-bill-report-year"),
                       tap(yearLink, in: app, page: "12-bill-report-year") {
                        if waitExists(app.staticTexts["bill-report-period"].firstMatch, timeout: 12) {
                            shot("12-bill-report-year", in: app)
                        } else {
                            note("12-bill-report-year", "点年度报告入口后没有等到年度报告")
                        }
                    } else {
                        note("12-bill-report-year", "账单页找不到或点不到年度报告入口")
                    }
                } else {
                    note("12-bill-report-year", "没能回到账单列表")
                }
            } else {
                note("12-bill-report-month", "账单页没有加载出来")
                note("12-bill-report-year", "账单页没有加载出来")
            }
        } else {
            note("12-bill-report-month", "我的页里找不到或点不到账单入口")
            note("12-bill-report-year", "我的页里找不到或点不到账单入口")
        }

        // 分类管理：等工具栏排序按钮或任意一行分类出现都算打开了页面。
        // 入口在右栏的「记账设置」页里。
        let bookkeepingEntry = app.buttons["profile-bookkeeping-settings"].firstMatch
        let categoriesEntry = app.buttons["profile-category-management"].firstMatch
        if scrollToHittable(bookkeepingEntry, in: app, side: .sidebar, page: "14-category-management"),
           tapAndWait(page: "14-category-management", source: bookkeepingEntry, target: categoriesEntry, in: app),
           scrollToHittable(categoriesEntry, in: app, side: .detail, page: "14-category-management") {
            let sortButton = app.buttons["category-management-sort"].firstMatch
            let anyRow = app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH 'category-row-'")
            ).firstMatch
            let titleBar = app.navigationBars["分类管理"].firstMatch
            var opened = false
            for attempt in 1...2 {
                guard tap(categoriesEntry, in: app, page: "14-category-management", timeout: attempt == 1 ? 8 : 4) else {
                    break
                }
                if waitAnyExists([sortButton, anyRow, titleBar], timeout: attempt == 1 ? 10 : 5) {
                    opened = true
                    break
                }
                if app.state != .runningForeground {
                    note("14-category-management", "打开分类管理时 App 退出或崩溃（第 \(attempt) 次尝试）")
                    break
                }
            }
            if opened {
                shot("14-category-management", in: app)
            } else if app.state == .runningForeground {
                note("14-category-management", "点了入口两次都没等到分类管理界面")
            }
        } else {
            note("14-category-management", "记账设置页里找不到或点不到分类管理入口")
        }

        // 设置。
        let settingsEntry = app.buttons["profile-settings"].firstMatch
        if scrollToHittable(settingsEntry, in: app, side: .sidebar, page: "13-settings"),
           tapAndWait(
               page: "13-settings",
               source: settingsEntry,
               target: app.buttons["profile-language"].firstMatch,
               in: app
           ) {
            shot("13-settings", in: app)
        } else {
            note("13-settings", "我的页里点不开设置")
        }
    }

    // MARK: - 场景启动就能到的页面

    /// 会员页（`--appstore-scene membership`）。
    @MainActor
    func testMembershipScene() throws {
        let app = launch(["--appstore-scene", "membership"])
        let close = app.buttons["membership-close"].firstMatch
        let plan = app.buttons["membership-plan-year"].firstMatch
        if !waitExists(close, timeout: 10), !waitExists(plan, timeout: 2) {
            // 自动弹出没触发时，补点一次「我的」页上的会员入口。
            let entry = app.buttons["profile-membership-entry"].firstMatch
            if waitHittable(entry, timeout: 5) {
                entry.tap()
            }
        }
        if waitExists(close, timeout: 10) || waitExists(plan, timeout: 5) {
            shot("15-membership", in: app, settle: 2.0)
        } else {
            note("15-membership", "没有等到会员页")
        }
    }

    /// AI 点数页（`--appstore-scene points`）。
    @MainActor
    func testPointsScene() throws {
        let app = launch(["--appstore-scene", "points"])
        let balance = app.descendants(matching: .any)["ai-points-balance"].firstMatch
        if waitExists(balance, timeout: 15) {
            // 等本地假的 StoreKit 商品价格出来，充值区显示完整。
            _ = waitExists(app.buttons["ai-points-store-buy-60"].firstMatch, timeout: 5)
            shot("16-ai-points", in: app, settle: 2.0)
        } else {
            note("16-ai-points", "没有等到 AI 点数页")
        }
    }

    /// AI 对话页（`--appstore-scene chat`），等脚本回复出来后截图。
    @MainActor
    func testChatScene() throws {
        let app = launch(["--appstore-scene", "chat"])
        let close = app.buttons["voice-chat-close"].firstMatch
        guard waitExists(close, timeout: 20) else {
            note("17-ai-chat", "没有等到 AI 对话页")
            return
        }
        let reply = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "这个月吃饭一共花了")
        ).firstMatch
        if !waitExists(reply, timeout: 25) {
            note("17-ai-chat", "等不到脚本文字回复，按超时时的画面截图")
            Thread.sleep(forTimeInterval: 2)
        }
        shot("17-ai-chat", in: app)
    }

    /// 语音卡片（`--appstore-scene voice`）。
    @MainActor
    func testVoiceScene() throws {
        let app = launch(["--appstore-scene", "voice"])
        let cardClose = app.buttons["voice-card-close"].firstMatch
        let transcript = app.descendants(matching: .any)["voice-transcript"].firstMatch
        guard waitExists(cardClose, timeout: 20) || waitExists(transcript, timeout: 2) else {
            note("18-voice-card", "没有等到语音会话卡片")
            return
        }
        // 脚本记账和删除的结果动画播完后再截。
        Thread.sleep(forTimeInterval: 6)
        shot("18-voice-card", in: app)
    }

    /// 签到：进「每日签到」页，点页顶的签到气泡，等庆祝动画停下来的样子；再截签到页。
    ///
    /// 「我的」页左栏在 iPad 两栏下比较窄，头部签到气泡的 `sideGap >= 72` 不一定满足，页头可能不显示气泡，
    /// 因此先从 AI 点数页的「每日签到」进 CheckInView（那里的气泡没有这个宽度限制）再签到。
    @MainActor
    func testCheckInScene() throws {
        let app = launch(["--appstore-scene", "checkin"])
        let points = app.buttons["profile-ai-points"].firstMatch
        let entry = app.buttons["ai-points-check-in"].firstMatch
        guard waitExists(app.buttons["profile-bills"].firstMatch, timeout: 15) else {
            note("19-check-in", "我的页没有加载出来")
            return
        }
        guard scrollToHittable(points, in: app, side: .sidebar, page: "19-check-in"),
              tapAndWait(page: "19-check-in", source: points, target: entry, in: app),
              tapAndWait(
                  page: "19-check-in",
                  source: entry,
                  target: app.descendants(matching: .any)["check-in-streak"].firstMatch,
                  in: app
              ) else {
            note("19-check-in", "进不去每日签到页")
            return
        }
        shot("19-check-in-page", in: app)

        let badge = app.descendants(matching: .any)["profile-check-in"].firstMatch
        // 屏幕矮（iPad mini）时为了点到「AI 点数」左栏往下滚过，签到气泡在页顶，滚回去再找
        if !waitHittable(badge, timeout: 2), let sidebar = bestScrollView(in: app, side: .sidebar) {
            for _ in 0..<4 where !(badge.exists && badge.isHittable) {
                sidebar.swipeDown()
                Thread.sleep(forTimeInterval: 0.4)
            }
        }
        guard waitHittable(badge, timeout: 10) else {
            note("19-check-in", "签到页里没有等到签到气泡")
            return
        }
        // 首次出现时的签到引导气泡会挡住签到，先关掉。
        let guideDismiss = app.buttons["check-in-guide-dismiss"].firstMatch
        if waitExists(guideDismiss, timeout: 2), guideDismiss.isHittable {
            guideDismiss.tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        badge.tap()
        Thread.sleep(forTimeInterval: 8)
        shot("19-check-in", in: app)
    }

    // MARK: - 全屏和特殊页面

    /// 首次引导：自己往下放，每一幕放到差不多时截一张；iPad 上没有敲两下那一幕。
    /// 引导停下来问权限时，在 AI 记账说明上选「暂不使用」再接着放。
    @MainActor
    func testOnboarding() throws {
        // 当作没同意过 AI 记账说明，保证停下来时先弹小卡，不是系统权限弹窗
        let app = launch(["--ui-testing-onboarding", "-ai.processingConsentUserIDs.2026-12-29", "()"])
        let skip = app.buttons["onboarding-skip"].firstMatch
        guard waitExists(skip, timeout: 25) else {
            note("20-onboarding-1-voice", "开场放完后没有等到「跳过」")
            return
        }
        Thread.sleep(forTimeInterval: 5.5)
        shot("20-onboarding-1-voice", in: app)

        let ask = app.buttons["onboarding-voice-ask"].firstMatch
        let year = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "一直记下去")).firstMatch
        // 藏着的「继续」可能提前就查得到，要看「跳过」消失了才算停下来问；麦克风拒绝过的模拟器上不停，直接放到「一年」
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline, skip.exists, !year.exists {
            Thread.sleep(forTimeInterval: 0.25)
        }
        if !skip.exists, !year.exists {
            guard waitExists(ask, timeout: 5) else {
                note("20-onboarding-2-year", "引导停下来问权限了，但没有等到「继续」按钮")
                return
            }
            // 等按钮滑到位再点
            Thread.sleep(forTimeInterval: 1.5)
            ask.tap()
            let decline = app.buttons["ai-consent-decline"].firstMatch
            guard waitExists(decline, timeout: 5) else {
                note("20-onboarding-2-year", "点「继续」后没有等到 AI 记账说明的小卡")
                return
            }
            decline.tap()
        }
        guard waitExists(year, timeout: 20) else {
            note("20-onboarding-2-year", "没有等到「一直记下去」那一幕")
            return
        }
        Thread.sleep(forTimeInterval: 4)
        shot("20-onboarding-2-year", in: app)

        let finish = app.buttons["onboarding-finish"].firstMatch
        guard waitEnabledHittable(finish, timeout: 30) else {
            note("20-onboarding-3-device", "没有等到最后一幕的按钮")
            return
        }
        Thread.sleep(forTimeInterval: 1)
        shot("20-onboarding-3-device", in: app)

        finish.tap()
        Thread.sleep(forTimeInterval: 2)
        shot("20-onboarding-4-home", in: app)
    }

    /// 中国大陆地区的隐私政策同意卡。
    @MainActor
    func testPrivacyAgreement() throws {
        let app = launch(["--ui-testing-privacy-agreement", "--ui-testing-privacy-agreement-reset"])
        let agree = app.buttons["privacy-agreement-agree"].firstMatch
        if waitExists(agree, timeout: 15) {
            shot("21-privacy-agreement", in: app)
        } else {
            note("21-privacy-agreement", "没有等到隐私政策同意卡")
        }
    }

    /// 应用锁屏。
    @MainActor
    func testAppLock() throws {
        let app = launch(["--ui-testing-home-fixture", "--ui-testing-app-lock"])
        let screen = app.descendants(matching: .any)["app-lock-screen"].firstMatch
        if waitExists(screen, timeout: 15) {
            shot("22-app-lock", in: app)
        } else {
            note("22-app-lock", "没有等到应用锁屏")
        }
    }

    /// 登录页：从「我的」页的「登录 / 注册」按钮进入。
    @MainActor
    func testSignIn() throws {
        let app = launch(["--appstore-scene", "home"])
        guard selectTab("我的", in: app, page: "23-sign-in") else { return }
        let signIn = app.buttons["profile-sign-in"].firstMatch
        if scrollToHittable(signIn, in: app, side: .sidebar, page: "23-sign-in"),
           tapAndWait(
               page: "23-sign-in",
               source: signIn,
               target: app.buttons["sign-in-close"].firstMatch,
               in: app
           ) {
            shot("23-sign-in", in: app, settle: 2.0)
        } else {
            note("23-sign-in", "没有等到登录页")
        }
    }

    /// 备份导出后弹出的系统分享面板：我的 › 数据与同步 › 导出全部数据。
    @MainActor
    func testExportShareSheet() throws {
        let app = launch(["--ui-testing-export-fixture"])
        guard selectTab("我的", in: app, page: "24-export-share") else { return }
        let dataEntry = app.buttons["profile-data-settings"].firstMatch
        guard waitExists(dataEntry, timeout: 15) else {
            note("24-export-share", "我的页没有加载出数据与同步入口")
            return
        }
        let exportEntry = app.buttons["account-management-export-data"].firstMatch
        guard scrollToHittable(dataEntry, in: app, side: .sidebar, page: "24-export-share"),
              tapAndWait(page: "24-export-share", source: dataEntry, target: exportEntry, in: app) else {
            note("24-export-share", "点不开数据与同步")
            return
        }

        guard scrollToHittable(exportEntry, in: app, side: .detail, page: "24-export-share"),
              tap(exportEntry, in: app, page: "24-export-share") else {
            note("24-export-share", "数据与同步页找不到导出全部数据入口")
            return
        }

        var confirm = app.alerts.buttons["account-management-export-confirm"].firstMatch
        if !waitExists(confirm, timeout: 3) {
            confirm = app.buttons["account-management-export-confirm"].firstMatch
        }
        guard waitHittable(confirm, timeout: 5), tap(confirm, in: app, page: "24-export-share") else {
            note("24-export-share", "没有等到导出确认弹窗")
            return
        }

        let activityList = app.descendants(matching: .any)["ActivityListView"].firstMatch
        let appeared = waitExists(activityList, timeout: 12)
        if !appeared {
            // 没识别到系统分享面板标识时，等导出文件生成后再截，后面按画面核对。
            Thread.sleep(forTimeInterval: 4)
            note("24-export-share", "没检测到 ActivityListView，按等待时间截了当前画面")
        }
        shot("24-export-share", in: app, settle: appeared ? 1.5 : 0.5)
    }

    // MARK: - 启动与截图工具

    /// 本次脚本要求的屏幕方向；默认竖屏。
    private var requestedOrientation: UIDeviceOrientation {
        let raw = ProcessInfo.processInfo.environment["IPAD_ORIENTATION"] ?? "portrait"
        return raw.hasPrefix("landscape") ? .landscapeLeft : .portrait
    }

    /// 按脚本传入的方向旋转模拟器，并等旋转动画结束。
    @MainActor
    private func applyOrientation() {
        let target = requestedOrientation
        if XCUIDevice.shared.orientation != target {
            XCUIDevice.shared.orientation = target
        }
        Thread.sleep(forTimeInterval: 0.8)
    }

    /// 用简体中文、隔离内存账本启动 App，并带上额外场景参数。
    ///
    /// - Parameter extras: 额外的启动参数，例如 `--appstore-scene home`。
    /// - Returns: 已启动的应用。
    @MainActor
    private func launch(_ extras: [String] = []) -> XCUIApplication {
        applyOrientation()
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing-in-memory"] + Self.baseArguments + extras
        app.launch()
        if !waitForeground(app, timeout: 15) {
            note("launch", "App 启动后没有进入前台：\(stateText(app.state))")
        }
        return app
    }

    /// 等 App 进入前台。
    @MainActor
    private func waitForeground(_ app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if app.state == .runningForeground { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return app.state == .runningForeground
    }

    /// 截图并作为保留附件加入测试结果。
    ///
    /// - Parameters:
    ///   - name: `两位序号-页面英文名`，脚本按它改名。
    ///   - app: 被测应用；不在前台时只记原因不截。
    ///   - settle: 截图前额外等待的时间，让转场和动画结束。
    @MainActor
    private func shot(_ name: String, in app: XCUIApplication, settle: TimeInterval = 1.5) {
        guard app.state == .runningForeground else {
            note(name, "App 不在前台（\(stateText(app.state))），未截图")
            return
        }
        Thread.sleep(forTimeInterval: settle)
        guard app.state == .runningForeground else {
            note(name, "等待画面稳定时 App 退出（\(stateText(app.state))），未截图")
            return
        }
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        print("IPAD_SURVEY_SHOT \(name)")
    }

    /// 记录一条没截到或异常的文字说明，作为文本附件导出，脚本收集到日志里。
    ///
    /// - Parameters:
    ///   - page: 页面标识或截图名。
    ///   - reason: 原因说明。
    @MainActor
    private func note(_ page: String, _ reason: String) {
        print("IPAD_SURVEY_NOTE \(page): \(reason)")
        let attachment = XCTAttachment(string: "\(page): \(reason)")
        attachment.name = "NOTE-\(page)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// App 状态的简短中文描述。
    private func stateText(_ state: XCUIApplication.State) -> String {
        switch state {
        case .unknown: "未知"
        case .notRunning: "未运行（可能崩溃或退出）"
        case .runningBackgroundSuspended: "后台挂起"
        case .runningBackground: "后台运行"
        case .runningForeground: "前台运行"
        @unknown default: "state=\(state.rawValue)"
        }
    }

    /// 等元素存在。
    @MainActor
    private func waitExists(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        element.waitForExistence(timeout: timeout)
    }

    /// 等一组元素里任意一个出现。
    @MainActor
    private func waitAnyExists(_ elements: [XCUIElement], timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if elements.contains(where: { $0.exists }) { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return elements.contains(where: { $0.exists })
    }

    /// 等元素存在并且可以点击。
    @MainActor
    private func waitHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists, element.isHittable { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return element.exists && element.isHittable
    }

    /// 等按钮出现且可用、可点击（引导页按钮禁用时要等它解锁）。
    @MainActor
    private func waitEnabledHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists, element.isEnabled, element.isHittable { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return element.exists && element.isEnabled && element.isHittable
    }

    /// 点击一个元素；先等它可点。
    @MainActor
    @discardableResult
    private func tap(_ element: XCUIElement, in app: XCUIApplication, page: String, timeout: TimeInterval = 8) -> Bool {
        guard waitHittable(element, timeout: timeout) else {
            if app.state != .runningForeground {
                note(page, "找不到可点的元素时 App 不在前台（\(stateText(app.state))）")
            }
            return false
        }
        element.tap()
        return true
    }

    /// 点入口并等目标出现；第一次没等到会再试一次，两次都不行记原因。
    @MainActor
    private func tapAndWait(
        page: String,
        source: XCUIElement,
        target: XCUIElement,
        in app: XCUIApplication,
        timeout: TimeInterval = 10
    ) -> Bool {
        for attempt in 1...2 {
            guard waitHittable(source, timeout: attempt == 1 ? timeout : 4) else {
                note(page, "找不到可点的入口（第 \(attempt) 次尝试）")
                return false
            }
            source.tap()
            if waitExists(target, timeout: attempt == 1 ? timeout : 5) {
                return true
            }
            if app.state != .runningForeground {
                note(page, "打开时 App 退出或崩溃（\(stateText(app.state))，第 \(attempt) 次尝试）")
                return false
            }
            if attempt == 1 {
                Thread.sleep(forTimeInterval: 1)
            }
        }
        note(page, "点了入口两次都没等到目标界面")
        return false
    }

    /// 点 Tab 栏或工具栏里的 Tab 标题。
    @MainActor
    private func selectTab(_ title: String, in app: XCUIApplication, page: String) -> Bool {
        let tabBarButton = app.tabBars.buttons[title].firstMatch
        if tabBarButton.exists, tabBarButton.isHittable {
            tabBarButton.tap()
            return true
        }
        let button = app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        if waitHittable(button, timeout: 5) {
            button.tap()
            return true
        }
        note(page, "找不到或点不到 Tab「\(title)」")
        return false
    }

    /// 记账页第一行流水按钮。
    @MainActor
    private func firstTransactionRow(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'home-transaction-'")).firstMatch
    }

    /// 账户页第一行账户按钮。
    @MainActor
    private func firstAccountRow(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'account-list-row-'")).firstMatch
    }

    /// 订阅页第一行订阅按钮。
    @MainActor
    private func firstSubscriptionRow(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'subscription-row-'")).firstMatch
    }

    /// 点新增订阅入口打开编辑页；第一次没打开会再试一次。
    @MainActor
    private func openSubscriptionEditor(from button: XCUIElement, in app: XCUIApplication) -> Bool {
        let nameField = app.textFields["subscription-edit-name"].firstMatch
        for attempt in 1...2 {
            guard waitHittable(button, timeout: attempt == 1 ? 6 : 3) else {
                note("11-subscriptions-list", "找不到新增订阅按钮（第 \(attempt) 次尝试）")
                return false
            }
            button.tap()
            if waitHittable(nameField, timeout: 10) {
                return true
            }
            if app.state != .runningForeground {
                note("11-subscriptions-list", "点新增订阅后 App 退出或崩溃（第 \(attempt) 次尝试）")
                return false
            }
            if attempt == 1 {
                Thread.sleep(forTimeInterval: 1)
            }
        }
        note("11-subscriptions-list", "点新增订阅两次都没等到编辑页")
        return false
    }

    /// 在已打开的订阅编辑页里填名称和金额并保存。
    ///
    /// iPad mini 横屏高度较矮，键盘弹起后金额输入框会被键盘盖住、点不到；
    /// 名称输入框提交（回车）会把焦点交给金额并让表单把它滚到键盘上方，再直接向当前焦点输入金额。
    @MainActor
    private func fillAndSaveSubscription(in app: XCUIApplication) {
        let nameField = app.textFields["subscription-edit-name"].firstMatch
        guard waitHittable(nameField, timeout: 5) else { return }
        nameField.tap()
        nameField.typeText("Netflix")
        // 回车把焦点交给金额输入框。
        nameField.typeText("\n")
        Thread.sleep(forTimeInterval: 0.8)

        let amountField = app.textFields["subscription-edit-amount"].firstMatch
        if amountField.exists, amountField.isHittable {
            amountField.tap()
        } else if let scroll = sheetScrollView(in: app) {
            scroll.swipeUp()
            Thread.sleep(forTimeInterval: 0.4)
            if amountField.exists, amountField.isHittable {
                amountField.tap()
            }
        }
        app.typeText("68")

        // 收起键盘，避免盖住底部保存栏。
        let doneZh = app.buttons["完成"].firstMatch
        let doneEn = app.buttons["Done"].firstMatch
        if doneZh.exists, doneZh.isHittable {
            doneZh.tap()
        } else if doneEn.exists, doneEn.isHittable {
            doneEn.tap()
        }
        let save = app.buttons["subscription-edit-save"].firstMatch
        if !waitHittable(save, timeout: 2), let scroll = bestScrollView(in: app, side: .detail) {
            scroll.swipeDown()
            Thread.sleep(forTimeInterval: 0.5)
        }
        guard waitHittable(save, timeout: 4) else {
            note("11-subscriptions-list", "订阅编辑页的保存按钮点不到")
            return
        }
        save.tap()
        Thread.sleep(forTimeInterval: 1.0)
        // 保存没成功时弹层可能还开着，取消掉，免得挡住后面点左栏入口。
        if app.buttons["subscription-edit-save"].firstMatch.exists {
            let cancel = app.buttons["取消"].firstMatch
            if waitHittable(cancel, timeout: 2) {
                cancel.tap()
            }
            Thread.sleep(forTimeInterval: 0.6)
            if app.buttons["subscription-edit-save"].firstMatch.exists {
                app.swipeDown()
                Thread.sleep(forTimeInterval: 0.6)
            }
            note("11-subscriptions-list", "订阅编辑页保存后没有关闭")
        }
    }

    /// 滚动控件可滚动区域，让元素进入可点击位置。左栏、右栏分别找对应的滚动视图。
    ///
    /// - Parameters:
    ///   - element: 要找的元素。
    ///   - app: 被测应用。
    ///   - side: 左栏（一级页面）或右栏（详情）所在的半屏。
    ///   - page: 记录原因用的页面名。
    ///   - maxSwipes: 最多轻扫次数。
    /// - Returns: 元素最终存在且可点击时返回 `true`。
    @MainActor
    private func scrollToHittable(
        _ element: XCUIElement,
        in app: XCUIApplication,
        side: ScrollSide,
        page: String,
        maxSwipes: Int = 8
    ) -> Bool {
        if waitHittable(element, timeout: 1.5) { return true }
        guard let scroll = bestScrollView(in: app, side: side) else {
            note(page, "找不到可滚动的区域")
            return false
        }
        for _ in 0..<maxSwipes {
            let frame = scroll.frame
            if element.exists, element.frame.midY < frame.midY {
                scroll.swipeDown()
            } else {
                scroll.swipeUp()
            }
            Thread.sleep(forTimeInterval: 0.4)
            if element.exists, element.isHittable { return true }
        }
        note(page, "滚动了 \(maxSwipes) 次仍找不到或点不到目标")
        return false
    }

    /// 等流水详情页内容出现（编辑按钮或内容容器）。
    @MainActor
    private func waitDetailContent(in app: XCUIApplication) -> Bool {
        let detail = app.buttons["bookkeeping-detail-edit"].firstMatch
        let content = app.descendants(matching: .any)["bookkeeping-detail-content"].firstMatch
        return waitExists(detail, timeout: 12) || waitExists(content, timeout: 5)
    }

    /// 半屏小票等模态面板里滚动到元素可点。
    ///
    /// iPad 横屏较矮（mini 横屏 744pt）时「查看详情」在模态面板的滚动区下方，无障碍树里要到滚进可视区才出现；
    /// 直接 `app.swipeUp()` 会从面板外起手，所以优先找居中模态面板自己的滚动视图来轻扫。
    @MainActor
    private func scrollSheetToHittable(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        if waitHittable(element, timeout: 2) { return true }
        if let scroll = sheetScrollView(in: app) {
            for _ in 0..<5 {
                scroll.swipeUp()
                Thread.sleep(forTimeInterval: 0.4)
                if element.exists, element.isHittable { return true }
            }
        }
        for _ in 0..<2 {
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.4)
            if element.exists, element.isHittable { return true }
        }
        return element.exists && element.isHittable
    }

    /// 模态面板自己的滚动视图：在屏幕中间、比整屏窄（排除左栏一级页面）。
    @MainActor
    private func sheetScrollView(in app: XCUIApplication) -> XCUIElement? {
        let window = app.windows.firstMatch.frame
        let candidates = app.scrollViews.allElementsBoundByIndex.filter {
            $0.exists
                && $0.frame.minX > window.width * 0.12
                && $0.frame.width < window.width * 0.9
                && $0.frame.height > 80
        }
        return candidates.max { first, second in
            first.frame.width * first.frame.height < second.frame.width * second.frame.height
        }
    }

    /// 滚动区域所在的半屏。
    private enum ScrollSide {
        /// 左栏一级页面。
        case sidebar
        /// 右栏详情页。
        case detail
    }

    /// 按左右半屏选出最大的滚动视图；两栏展开时左栏窄、右栏宽，模态面板居中也能落到右栏。
    @MainActor
    private func bestScrollView(in app: XCUIApplication, side: ScrollSide) -> XCUIElement? {
        let window = app.windows.firstMatch.frame
        let candidates = app.scrollViews.allElementsBoundByIndex.filter {
            $0.exists && $0.frame.width > 80 && $0.frame.height > 120
        }
        guard !candidates.isEmpty else { return nil }
        let filtered: [XCUIElement]
        switch side {
        case .sidebar:
            filtered = candidates.filter { $0.frame.midX < window.midX }
        case .detail:
            filtered = candidates.filter { $0.frame.midX > window.midX * 0.66 }
        }
        let pool = filtered.isEmpty ? candidates : filtered
        return pool.max { first, second in
            let a = first.frame.width * first.frame.height
            let b = second.frame.width * second.frame.height
            return a < b
        }
    }
}
