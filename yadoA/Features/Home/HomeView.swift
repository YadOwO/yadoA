import Combine
import SwiftData
import SwiftUI

/// 首页入口，展示导航栏月份入口、紧凑汇总和当前月份的只读明细。
struct HomeView: View {
    @Environment(\.locale) private var locale

    /// 用户最近一次选择的收支汇总显隐状态。
    @AppStorage("home.summary.amountsVisible") private var areAmountsVisible = false

    /// 最多取一条收支，仅用于判断账本是否为空；搜索只覆盖收支，空账本时隐藏搜索入口。
    @Query private var anyBookkeepingEntry: [AccountTransaction]

    /// 回到前台时重新决定豆架那一行读哪段流水：App 一直没退出、跨过了月初或活动开始的日子时，不会还停在旧的范围上。
    @Environment(\.scenePhase) private var scenePhase

    /// 全部小账本，先建的在前；翻开的那本从这里找，找不到（在别处删了）就回到日常。
    @Query(sort: \SmallLedger.createdAt) private var smallLedgers: [SmallLedger]

    /// 现在翻开的是哪一本。
    @State private var shelf = SmallLedgerShelf.shared

    /// 是否打开「多账本」。
    @State private var isShelfPresented = false

    /// 正在改名的小账本。
    @State private var renamingLedger: SmallLedgerShelf.OpenLedger?

    /// 正在改「怎么算」的小账本。
    @State private var countingLedger: SmallLedgerShelf.OpenLedger?

    /// 等待确认删除的小账本。
    @State private var ledgerPendingDeletion: SmallLedgerShelf.OpenLedger?

    /// 换一本时的翻页。
    @State private var pageTurner = SmallLedgerPageTurner()

    /// 在「多账本」里点了一本，等弹层落下去再翻；没在等时为 `nil`。
    @State private var pendingTurn: Task<Void, Never>?

    @Environment(\.modelContext) private var modelContext

    #if DEBUG
    /// 「开发」页把这个月当作新年第一罐的开关；拨动后重新决定豆架那一行读哪段流水。
    @AppStorage(BeanJarEditionDebug.storageKey) private var treatsMonthAsNewYearJar = false
    #endif

    /// 长按流水选择“再记一笔”后，带着预填好的草稿进入新增页面。
    private let onRepeatEntry: (DiningExpenseDraft) -> Void

    /// 创建首页。
    ///
    /// - Parameter onRepeatEntry: 选择“再记一笔”后的导航动作。
    init(onRepeatEntry: @escaping (DiningExpenseDraft) -> Void = { _ in }) {
        self.onRepeatEntry = onRepeatEntry
        // 搜索不分账本，账都在小账本里时也要能搜
        var descriptor = AccountTransaction.bookkeepingEntriesDescriptor(includesKeptApart: true)
        descriptor.fetchLimit = 1
        _anyBookkeepingEntry = Query(descriptor)
    }

    var body: some View {
        // 读一下才会跟着重建下面的查询
        let _ = scenePhase
        #if DEBUG
        let _ = treatsMonthAsNewYearJar
        #endif
        let openLedger = openSmallLedger
        ZStack {
            if let openLedger {
                SmallLedgerPage(ledger: openLedger) {
                    countingLedger = SmallLedgerShelf.OpenLedger(id: openLedger.id, name: openLedger.name)
                }
                .id(openLedger.id)
                .transition(.identity)
            } else {
                HomeQueryContent(areAmountsVisible: $areAmountsVisible, onRepeatEntry: onRepeatEntry)
                    .environment(\.smallLedgerNames, Dictionary(
                        smallLedgers.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }
                    ))
                    .transition(.identity)
            }
        }
        .background { SmallLedgerPageAnchor(turner: pageTurner).ignoresSafeArea() }
        .navigationTitle(AppTab.home.title(locale: locale))
        // 标题仅供返回按钮和辅助功能使用，导航栏中部由月份入口占据。
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                SmallLedgerShelfButton(openLedgerName: openLedger?.name) {
                    AppHaptics.play(.tap)
                    isShelfPresented = true
                }
            }
            if let openLedger {
                ToolbarItem(placement: .topBarTrailing) {
                    ledgerMenu(for: SmallLedgerShelf.OpenLedger(id: openLedger.id, name: openLedger.name))
                }
            }
            // 两栏时这两个入口换掉右栏，不在右栏里继续往下推
            if !anyBookkeepingEntry.isEmpty, openLedger == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    TabRouteLink(value: HomeRoute.search, marksSelection: false) {
                        Label(
                            AccountLocalization.string("bookkeeping.search.title", locale: locale),
                            systemImage: "magnifyingglass"
                        )
                    }
                    .accessibilityIdentifier("home-search")
                }
            }
            // 悬浮按钮留给语音记账，手动记一笔放在导航栏最右侧
            ToolbarItem(placement: .topBarTrailing) {
                TabRouteLink(value: HomeRoute.expenseEntry, marksSelection: false) {
                    Label(AccountLocalization.string("expense.entry.action", locale: locale), systemImage: "plus")
                }
                .accessibilityIdentifier("home-add-expense")
            }
        }
        .modifier(SmallLedgerHomeRequests(
            openLedger: openLedger.map { SmallLedgerShelf.OpenLedger(id: $0.id, name: $0.name) },
            ledgers: smallLedgers.map { SmallLedgerShelf.OpenLedger(id: $0.id, name: $0.name) },
            shelf: shelf,
            isShelfPresented: $isShelfPresented,
            onReveal: reveal
        ))
        .sheet(isPresented: $isShelfPresented) {
            SmallLedgerShelfView(openLedgerID: openLedger?.id) { turnAfterShelfCloses(to: $0) }
        }
        .sheet(item: $renamingLedger) { ledger in
            SmallLedgerNameSheet(ledger: ledger) { shelf.open($0) }
        }
        .sheet(item: $countingLedger) { ledger in
            SmallLedgerCountingSheet(ledger: ledger, countsInMonth: countsInMonth(ledger.id))
        }
        .alert(
            deletionTitle,
            isPresented: Binding(
                get: { ledgerPendingDeletion != nil },
                set: { if !$0 { ledgerPendingDeletion = nil } }
            ),
            presenting: ledgerPendingDeletion
        ) { ledger in
            Button(text("smallLedger.delete.action"), role: .destructive) { delete(ledger) }
            Button(text("common.cancel"), role: .cancel) {}
        } message: { ledger in
            Text(deletionMessage(for: ledger))
        }
    }

    /// 现在翻开的小账本；在日常、或那本已经不在时为 `nil`。
    private var openSmallLedger: SmallLedger? {
        guard let id = shelf.openLedger?.id else { return nil }
        return smallLedgers.first { $0.id == id }
    }

    /// 翻到一本；`nil` 是日常。去后面的一本往前翻，去前面的一本倒着翻回来。
    private func turn(to ledger: SmallLedgerShelf.OpenLedger?) {
        pendingTurn?.cancel()
        pendingTurn = nil
        guard ledger?.id != shelf.openLedger?.id else { return }
        let direction = SmallLedgerTurnDirection(
            from: shelf.openLedger?.id, to: ledger?.id, order: smallLedgers.map(\.id)
        )
        pageTurner.turn(direction) { shelf.open(ledger) }
    }

    /// 在「多账本」里点了一本：弹层快落到底时再翻，两个动作接着来，不叠在一起。
    private func turnAfterShelfCloses(to ledger: SmallLedgerShelf.OpenLedger?) {
        pendingTurn?.cancel()
        pendingTurn = Task {
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            turn(to: ledger)
        }
    }

    /// 让一笔流水出现在眼前：它在单独算的小账本里、或眼前翻开的是别的一本时，翻到它所在的那本。
    ///
    /// 算进每月的在日常里也看得到，停在日常时不翻。
    private func reveal(_ transactionID: UUID) {
        guard let transaction = try? modelContext.transaction(id: transactionID) else { return }
        let ledger = transaction.smallLedgerID.flatMap { id in smallLedgers.first { $0.id == id } }
        guard ledger?.id != shelf.openLedger?.id, transaction.isKeptApart || shelf.openLedger != nil else { return }
        turn(to: ledger.map { SmallLedgerShelf.OpenLedger(id: $0.id, name: $0.name) })
    }

    /// 小账本右上角的「…」：改名、怎么算、删除。
    private func ledgerMenu(for ledger: SmallLedgerShelf.OpenLedger) -> some View {
        Menu {
            Button(text("smallLedger.rename"), systemImage: "pencil") { renamingLedger = ledger }
            Button(text("smallLedger.counting.title"), systemImage: "calendar") { countingLedger = ledger }
            Button(text("smallLedger.delete.menu"), systemImage: "trash", role: .destructive) {
                ledgerPendingDeletion = ledger
            }
        } label: {
            Label(text("smallLedger.more"), systemImage: "ellipsis")
        }
        .accessibilityIdentifier("small-ledger-more")
    }

    /// 一本现在算不算进每月；已经不在时按单独算。
    private func countsInMonth(_ id: UUID) -> Bool {
        smallLedgers.first { $0.id == id }?.countsInMonth ?? false
    }

    /// 确认删除的标题；没在删时是空的，弹窗也不显示。
    private var deletionTitle: String {
        guard let ledgerPendingDeletion else { return "" }
        return AccountLocalization.formatted(
            "smallLedger.delete.title", value: ledgerPendingDeletion.name, locale: locale
        )
    }

    /// 删除前说清楚里面的账会怎样。
    private func deletionMessage(for ledger: SmallLedgerShelf.OpenLedger) -> String {
        let count = (try? modelContext.fetchCount(AccountTransaction.smallLedgerEntriesDescriptor(id: ledger.id))) ?? 0
        guard count > 0 else { return text("smallLedger.delete.message.empty") }
        return String(
            format: text(countsInMonth(ledger.id) ? "smallLedger.delete.message.month" : "smallLedger.delete.message.apart"),
            locale: locale,
            count
        )
    }

    /// 删掉一本，里面的账回到日常。
    private func delete(_ ledger: SmallLedgerShelf.OpenLedger) {
        do {
            try LocalSmallLedgerRepository(container: modelContext.container).delete(ledger.id)
            AppHaptics.play(.destructive)
            turn(to: nil)
            AppToastCenter.shared.show(.success(text("smallLedger.toast.deleted")))
        } catch {
            AppHaptics.play(.error)
            AppToastCenter.shared.show(.error(text("smallLedger.save_failed")))
        }
    }

    /// 按应用当前语言解析文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 首页跨账户查询内容，负责把 SwiftData 结果转换为当前月份展示。
private struct HomeQueryContent: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.calendar) private var environmentCalendar
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modelContext) private var modelContext
    /// 语音记账共享状态；卡片上点选的流水通过它交给首页定位。
    @Environment(VoiceBookkeepingState.self) private var voice
    /// 打开二级页面（详情）的动作；只在两栏容器的左栏里有值，预览里为 nil。
    @Environment(\.tabRouteOpen) private var openRoute
    /// 两栏展开时右栏正显示的页面；收成一栏时为 nil。
    @Environment(\.tabRouteSelection) private var selectedRoute
    @Binding private var areAmountsVisible: Bool
    @Query private var categories: [BookkeepingCategory]
    /// 判断流水所在账户是否还能修改，以及删除确认里显示账户名称。
    @Query private var accounts: [Account]

    /// 订阅：3 天内要扣费的，在汇总框下面写一行。
    @Query private var subscriptions: [UserSubscription]

    /// 周期记账：看订阅的自动记账是不是已经把这一期记进账本。
    @Query private var recurringRules: [RecurringRule]

    /// 今天；跨过零点或第二天回到前台时换成新的，首页的豆子、每天约多少跟着走。
    @State private var today = Date.now

    @Environment(\.scenePhase) private var scenePhase

    /// 预算：设了每月总预算时，本月的汇总框就是预算。
    @Query private var budgets: [SpendingBudget]

    /// 月初看上个月有没有支出、活动月份看记了几天，决定写不写「11月这一罐盖好了」；封罐送的点数能领到哪天就读到哪天，平时是空的。
    @Query private var beanShelfEntries: [AccountTransaction]

    /// 在豆架上看过的最晚一罐，看过就不再提醒。
    @AppStorage(BeanShelfHomeHint.seenKey) private var seenBeanJarMonth = 0

    /// 月初那句写过、还没被理会的一罐；一直没理会，以后每个月都不写。
    @AppStorage(BeanShelfHomeHint.offeredKey) private var offeredBeanJarMonth = 0

    /// 「收下 100 点」那句点过「×」的一罐。
    @AppStorage(BeanShelfHomeHint.dismissedGiftKey) private var dismissedJarGiftMonth = 0

    /// 当前账号的点数与礼包，看有没有能开的记账礼包；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var aiPoints: AIPointsStore?

    /// 登录状态，没登录时不查封罐送的点数；预览中没有注入时为 nil。
    @Environment(AuthStore.self) private var authStore: AuthStore?

    /// 点数充值，开礼包时折算价值；预览中没有注入时为 nil。
    @Environment(AIPointsShop.self) private var aiPointsShop: AIPointsShop?

    /// 「记账礼包到了」那一句写过的是哪个月的礼包，`YYYY-MM`。
    @AppStorage(LedgerGiftHomeHint.monthKey) private var ledgerGiftHintMonth = ""

    /// 那一句第一次写出来的时刻（距 1970 年的秒数）。
    @AppStorage(LedgerGiftHomeHint.shownAtKey) private var ledgerGiftHintShownAt = 0.0

    /// 弹过还没领的礼物、或刚弹出就划掉的公告，写在汇总框底下的纸条上；跟着 `AnnouncementStore.hint` 变，存一份是为了带动画地露出和收起。
    @State private var announcementHint: Announcement?

    /// 会员、点数或账本绑在另一个账号上，写在汇总框底下的纸条上；由 `AccountMismatchHost` 算好放进来。
    @State private var accountMismatch: AccountMismatch?

    /// 正在看说明的登错账号提醒，非空时弹出说明。
    @State private var openedAccountMismatch: AccountMismatch?

    /// 正在开的记账礼包，非空时弹出开礼包的整屏。
    @State private var openingLedgerGift: AICheckInGift?

    /// 用户选的启动页面：订阅那一行只写在启动页上，记账页不是启动页时不写。
    @AppStorage(AppStartPage.storageKey) private var startPage: AppStartPage = .home

    /// 是否打开「账本里像订阅」的候选清单。
    @State private var isLedgerFindingsPresented = false

    /// 首页「会员快到期了」小卡上点了「看看」，打开会员页；挂在这一层，小卡收起时会员页不跟着关。
    @State private var isRetentionMembershipPresented = false

    /// 当前已提交的月份；首次出现时按数据选定。放在这一层而不是按月重建的子视图里，iPhone Duo 开合时不丢。
    @State private var selectedMonth: HomeMonth?

    /// 是否打开日历；换月、看某一天都在里面。
    @State private var isCalendarPresented = false

    /// 按住顶部月份弹出的小卡；这一层只传给标题和小卡，自己不读，手指滑动时首页不用重算。
    @State private var monthMenu = HomeMonthMenu()

    /// 是否打开年月滚轮：按住顶部月份、选「其他月份」时用，不经过日历。
    @State private var isMonthPickerPresented = false

    /// 是否正从顶部月份上弹出日历引导。
    @State private var isCalendarGuidePresented = false

    /// 日历引导看过没有，只弹一次；自己打开过日历也算看过。
    @AppStorage(HomeCalendarGuideCard.seenKey) private var didSeeCalendarGuide = false

    /// 预算引导看过没有；设了预算、还没看过时让它先弹。
    @AppStorage(HomeBudgetGuideCard.seenKey) private var didSeeBudgetGuide = false

    /// 在日历里点了一笔、正在半屏小票里修改的流水；小票由日历弹出，收起日历时一并清空。
    @State private var calendarQuickEdit: HomeQuickEditRequest?

    /// 悬浮麦克风按钮占用的底部高度，列表末尾据此留白，保证最后一条流水能滚到按钮上方；麦克风在 Tab Bar 附属栏里时为 0。
    @State private var addButtonClearance: CGFloat = 76

    /// 首页当前是否在导航栈顶部可见；被记账页盖住时不消费新流水提示。
    @State private var isVisible = false

    /// 正在播放变更提示的行，每条提示结束后各自移除；语音记账一次可能有多条。
    @State private var rowMarks: [HomeRowMark] = []

    /// 刚删除、仍在原位置画出残影的流水内容，残影收起后各自移除。
    @State private var deletedRows: [HomeOverviewDeletedRow] = []

    /// 最近一批变更要定位到的流水；每批新建一次，同一笔流水再次变更也会重新定位，到期后清除。
    @State private var scrollRequest: HomeScrollRequest?

    /// 等待确认删除的流水行。
    @State private var deletionCandidate: HomeOverviewRowPresentation?

    /// 是否显示删除确认。
    @State private var isDeleteConfirmationPresented = false

    /// 最近一次删除是否失败。
    @State private var isDeleteFailed = false

    /// 单栏时点了一行后在半屏小票里正在修改的流水；为空时小票收起。两栏时小票放在右栏，不用它。
    @State private var quickEdit: HomeQuickEditRequest?

    /// 小票或日历里要看详情：等它们收起后再打开这笔流水的详情。
    @State private var pendingDetailTransactionID: UUID?

    /// 小组件上点了一笔：记账页可见时取走，弹出这一笔的小票。
    @State private var widgetRouter = WidgetLaunchRouter.shared

    /// 刚新增、修改或删除成功的流水提示通道。
    private let recentEntryHighlight = HomeRecentEntryHighlight.shared

    /// 选择“再记一笔”后的导航动作。
    private let onRepeatEntry: (DiningExpenseDraft) -> Void

    init(areAmountsVisible: Binding<Bool>, onRepeatEntry: @escaping (DiningExpenseDraft) -> Void) {
        _areAmountsVisible = areAmountsVisible
        self.onRepeatEntry = onRepeatEntry
        _categories = Query()
        _beanShelfEntries = Query(BeanShelfHomeHint.descriptor())
    }

    /// 存储中的分类设置与预置默认值合并后的目录。
    private var catalog: BookkeepingCategoryCatalog {
        BookkeepingCategoryCatalog(categories: categories)
    }

    var body: some View {
        // 只有首次出现前 `selectedMonth` 还没定下来时才读库，之后不再计算
        let activeMonth = selectedMonth ?? initialMonth()

        HomeMonthQuery(
            month: activeMonth,
            catalog: catalog,
            accounts: accounts,
            deletedRows: deletedRows
        ) { monthPresentation, monthNavigator, editableTransactionIDs in
            monthContent(
                monthPresentation: monthPresentation,
                monthNavigator: monthNavigator,
                editableTransactionIDs: editableTransactionIDs,
                activeMonth: activeMonth
            )
        }
        .paperPage()
        // 会话卡片浮在明细之上。iPhone 的 iOS 26.1 起麦克风在 Tab Bar 附属栏里，卡片出现在附属栏上方；
        // 其他情况麦克风悬浮在这里且不带整条底栏，居中放置以避开右侧的金额列，卡片出现在它上方。
        // 明细自己按麦克风高度留白，不用 `voiceBookkeepingDock()` 的安全区留白。
        // iPad 上语音区域挂在整个 Tab 的右下角（`voiceCornerDock(isShown:)`），这里不挂，明细也不再自己留白。
        .overlay(alignment: .bottom) {
            if !VoiceMicPlacement.usesCornerDock {
                VoiceBookkeepingDock { height in
                    addButtonClearance = height
                }
            }
        }
        // 按住顶部月份弹出的小卡，盖在明细和语音卡片上面
        .overlay {
            HomeMonthMenuOverlay(
                menu: monthMenu,
                month: activeMonth,
                onSelectMonth: { selectedMonth = $0 },
                onPickOtherMonth: { isMonthPickerPresented = true }
            )
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                HomeMonthSelector(
                    month: activeMonth,
                    today: today,
                    menu: monthMenu,
                    onOpenCalendar: {
                        didSeeCalendarGuide = true
                        isCalendarPresented = true
                    },
                    // 会按住了，引导要说的也就知道了
                    onOpenMenu: { didSeeCalendarGuide = true }
                )
                .popover(isPresented: $isCalendarGuidePresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                    HomeCalendarGuideCard { isCalendarGuidePresented = false }
                        // 真正弹出来才算看过，弹不出来下次还有机会
                        .onAppear { didSeeCalendarGuide = true }
                        .presentationCompactAdaptation(.popover)
                }
            }
        }
        .onAppear {
            if selectedMonth == nil {
                selectedMonth = initialMonth()
            }
            isVisible = true
            recentEntryHighlight.homeDidAppear()
            // 从别的页面返回，带动画滚动会和返回转场叠加
            showRecentEntryHighlightIfNeeded(animated: false)
            // 在别的 Tab 点了卡片上的流水，切过来后再定位；放在最后，定位的月份不被上面的提示改掉
            locatePendingChangeIfNeeded(animated: false)
            // 从小组件上点了一笔、切过来时记账页还没出现，等出现时再弹小票
            openWidgetQuickEditIfNeeded(animated: false)
        }
        .onDisappear {
            isVisible = false
            recentEntryHighlight.homeDidDisappear()
        }
        // 截图记账以全屏模态盖在首页之上，关闭时不会再次触发 onAppear，需要直接响应登记。
        // 语音记账在首页上直接改数据，也走这里，此时用户正看着列表，滚动带动画。
        .onChange(of: recentEntryHighlight.pending) { _, _ in
            showRecentEntryHighlightIfNeeded(animated: true)
        }
        // 在首页上点了卡片上的流水，直接定位
        .onChange(of: voice.pendingLocate) { _, _ in
            locatePendingChangeIfNeeded(animated: true)
        }
        // 记账页本来就开着时点了小组件上的一笔，直接弹小票
        .onChange(of: widgetRouter.pendingQuickEdit) { _, _ in
            openWidgetQuickEditIfNeeded(animated: true)
        }
        // 日历或年月滚轮开着时从小组件打开别的页面，先收起来，免得挡住
        .onChange(of: widgetRouter.pageOpenCount) { _, _ in
            closeCalendarForWidget()
        }
        .sheet(isPresented: $isCalendarPresented, onDismiss: calendarDidClose) {
            HomeCalendarView(
                initialMonth: activeMonth,
                catalog: catalog,
                accounts: accounts,
                rowMarks: rowMarks,
                today: today,
                quickEdit: $calendarQuickEdit,
                onMonthChange: { selectedMonth = $0 },
                makeQuickEdit: { transactionID, field in
                    fetchTransaction(id: transactionID).flatMap { quickEditRequest(for: $0, focus: field) }
                },
                onSaveQuickEdit: { try saveQuickEdit($0) },
                onOpenDetail: openRoute == nil ? nil : { (transactionID: UUID) in
                    pendingDetailTransactionID = transactionID
                    isCalendarPresented = false
                }
            )
        }
        .sheet(isPresented: $isMonthPickerPresented, onDismiss: { openWidgetQuickEditIfNeeded(animated: false) }) {
            NavigationStack {
                HomeMonthPickerView(
                    initialMonth: activeMonth,
                    onCancel: { isMonthPickerPresented = false },
                    onConfirm: { month in
                        isMonthPickerPresented = false
                        selectedMonth = month
                    }
                )
            }
        }
        .alert(
            text("bookkeeping.delete.title"),
            isPresented: $isDeleteConfirmationPresented,
            presenting: deletionCandidate
        ) { row in
            Button(text("bookkeeping.delete.action"), role: .destructive) {
                delete(row)
            }
            Button(text("common.cancel"), role: .cancel) {}
        } message: { row in
            Text(String(
                format: text("bookkeeping.delete.message"),
                locale: locale,
                row.title,
                row.formattedAmount,
                accountName(forTransaction: row.id)
            ))
        }
        .alert(text("bookkeeping.delete.failed"), isPresented: $isDeleteFailed) {
            Button(text("common.close"), role: .cancel) {}
        }
        .sheet(item: $quickEdit, onDismiss: openPendingDetail) { request in
            HomeQuickEditSheet(
                request: request,
                onOpenDetail: openRoute == nil ? nil : {
                    pendingDetailTransactionID = request.draft.id
                    quickEdit = nil
                },
                save: { try saveQuickEdit($0) }
            )
        }
        // 记账页是启动页时在账本里找像订阅的支出，结果写在汇总框下面那一行；点开的候选清单也挂在这里
        .startPageSubscriptionHintHost(
            isEnabled: startPage == .home,
            subscriptions: subscriptions,
            rules: recurringRules,
            isFindingsPresented: $isLedgerFindingsPresented
        )
        .membershipSheet(isPresented: $isRetentionMembershipPresented)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshToday() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            refreshToday()
        }
        .refreshesLedgerGift()
        .modifier(AccountMismatchHost(mismatch: $accountMismatch, opened: $openedAccountMismatch))
        // 罐子封好了才查送的点数领过没有，没领过就在汇总框下面写「收下 100 点」
        .task(id: JarGiftTrigger(
            month: sealedJarGiftMonth,
            isAuthenticated: authStore?.isAuthenticated == true,
            isActive: scenePhase == .active
        )) {
            guard let sealedJarGiftMonth, authStore?.isAuthenticated == true, scenePhase == .active else { return }
            await aiPoints?.refreshJarGift(month: sealedJarGiftMonth)
        }
        .fullScreenCover(item: $openingLedgerGift) { gift in
            CheckInGiftOpeningView(
                gift: gift,
                pointValue: aiPointsShop?.pointValue,
                onOpen: { await aiPoints?.openGift($0) ?? .failure(.notSignedIn) },
                onClose: { openingLedgerGift = nil }
            )
        }
    }

    /// 什么变了要重新查封罐送的点数。
    private struct JarGiftTrigger: Equatable {
        /// 已经封好、还在能领的日子里的活动月份；没有时为 nil。
        let month: String?
        /// 是否登录着。
        let isAuthenticated: Bool
        /// 是否在前台。
        let isActive: Bool
    }

    /// 已经封好、还在能领的日子里的活动月份，`YYYY-MM`；没有时为 nil。
    private var sealedJarGiftMonth: String? {
        BeanShelfHomeHint.sealedEdition(
            entries: beanShelfEntries, today: TransactionDay.encode(.now, calendar: environmentCalendar)
        )?.gift.month
    }

    /// 日子换了才更新 `today`，同一天里回到前台不用重新算首页。
    private func refreshToday() {
        let now = Date.now
        if !environmentCalendar.isDate(now, inSameDayAs: today) { today = now }
    }

    /// 当前月份的汇总和明细；由按月查询的 `HomeMonthQuery` 交来这个月的投影。
    ///
    /// - Parameters:
    ///   - monthPresentation: 当前月份的汇总和按日明细。
    ///   - monthNavigator: 前后最近的有数据月份。
    ///   - editableTransactionIDs: 当前月份里可以修改或删除的流水。
    ///   - activeMonth: 当前展示的月份。
    private func monthContent(
        monthPresentation: HomeOverviewMonthPresentation,
        monthNavigator: HomeMonthNavigator,
        editableTransactionIDs: Set<UUID>,
        activeMonth: HomeMonth
    ) -> some View {
        let budget = BudgetMonthStatus(
            budget: budgets.first(where: \.isTotal)?.amount,
            month: activeMonth,
            spent: monthPresentation.expenseTotal,
            todaySpent: monthPresentation.expenseTotal(on: TransactionDay.encode(today, calendar: environmentCalendar)),
            now: today,
            calendar: environmentCalendar
        )
        let isCalendarGuideDue = isVisible && scenePhase == .active && HomeCalendarGuideCard.isDue(
            didSee: didSeeCalendarGuide,
            recordedDays: monthPresentation.dayGroups.count,
            awaitsBudgetGuide: budget != nil && !didSeeBudgetGuide
        )

        return GeometryReader { geometry in
            VStack(spacing: 0) {
                // 大字号与紧凑高度下汇总可能很高，不适合压在明细上方。
                let usesStackedHeader = dynamicTypeSize.isAccessibilitySize || verticalSizeClass == .compact
                // 提醒平时写在汇总框底下的纸条上；汇总自己滚动时纸条会被挤到看不见的地方，改放在明细最上面
                let hint = topHint(in: activeMonth).map {
                    HomeTopHintRow(
                        hint: $0,
                        areAmountsVisible: areAmountsVisible,
                        isCompact: !usesStackedHeader,
                        onOpenAccountMismatch: {
                            AppHaptics.play(.tap)
                            openedAccountMismatch = $0
                        },
                        onOpenAnnouncement: { AnnouncementStore.shared.reopenHint() },
                        onOpenLedgerGift: { openingLedgerGift = $0 },
                        onOpenLedgerFindings: openLedgerFindings,
                        onDismiss: dismissTopHint
                    )
                }
                let header = HomeOverviewHeader(
                    monthPresentation: monthPresentation,
                    budget: budget,
                    hint: usesStackedHeader ? nil : hint,
                    areAmountsVisible: $areAmountsVisible
                )
                // 关了自动续费的会员到期前 7 天，汇总框上面放一张「留下来」小卡；没有时不占位置
                let retentionBanner = MembershipRetentionBanner {
                    isRetentionMembershipPresented = true
                }
                if usesStackedHeader {
                    // 此时汇总独立滚动，给原有月份手势列表保留空间。
                    ScrollView {
                        VStack(spacing: 0) {
                            retentionBanner
                            // 滚动视图会裁掉超出顶边的内容，给会员印伸出汇总框顶的那一截留出位置；节日装饰更高，这里不挂
                            header
                                .environment(\.appSkin, nil)
                                .padding(.top, 8)
                        }
                    }
                    .readableContentWidth()
                    .frame(maxHeight: geometry.size.height * 0.5)
                }

                HomeOverviewList(
                    monthPresentation: monthPresentation,
                    monthNavigator: monthNavigator,
                    selectedMonth: activeMonth,
                    rowMarks: rowMarks,
                    scrollRequest: scrollRequest,
                    bottomClearance: VoiceMicPlacement.usesCornerDock ? 0 : addButtonClearance,
                    hint: usesStackedHeader ? hint : nil,
                    rowActions: HomeRowActions(
                        editableTransactionIDs: editableTransactionIDs,
                        onEdit: { transactionID, field in
                            beginQuickEdit(transactionID: transactionID, focus: field)
                        },
                        onOpenDetail: openRoute.map { open in
                            { (transactionID: UUID) in open(HomeRoute.transactionDetail(transactionID)) }
                        },
                        onRepeat: { transactionID in
                            repeatEntry(transactionID: transactionID)
                        },
                        onDelete: { row in
                            deletionCandidate = row
                            isDeleteConfirmationPresented = true
                        }
                    ),
                    onSelectMonth: { month in
                        selectedMonth = month
                    }
                )
                // 常规布局下汇总作为明细的顶部栏：流水从它下方滑过并在边缘柔和淡出，而不是被一刀切掉。
                // 宽屏单栏时与明细一样居中排成阅读宽度，见 `readableContentWidth(sideMargin:)`
                .paperTopBar(isEnabled: !usesStackedHeader) {
                    VStack(spacing: 0) {
                        retentionBanner
                        header
                    }
                    .frame(maxWidth: ReadableContentWidth.maxContentWidth)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        // 公告弹层收起来、或打开 App 后取到公告时纸条露出来；领到了、看过了就缩回去
        .onChange(of: AnnouncementStore.shared.hint, initial: true) { _, hint in
            withAnimation(HomeHintMotion.dismissal(reduceMotion: reduceMotion)) {
                announcementHint = hint
            }
        }
        .task(id: isCalendarGuideDue) {
            guard isCalendarGuideDue else { return }
            await presentCalendarGuide()
        }
    }

    /// 首页站稳以后从顶部月份上弹出日历引导。
    ///
    /// 公告、「发现新版本」、截图记账介绍排在它前面，等它们有结论再决定；弹过公告或「发现新版本」就留到以后再弹。
    /// 这时有别的弹层、正在说话、或刚记完一笔还在播提示时不弹，下次回到首页再看；UI 自动化里不弹，免得挡住用例。
    private func presentCalendarGuide() async {
        guard !LaunchPopupTiming.isUITesting,
              (try? await Task.sleep(for: .milliseconds(1200))) != nil
        else { return }
        // 排在前面的弹层还没有结论时先等着；任务被取消时直接退出
        while AnnouncementStore.shared.isDeciding
            || AppUpdateNotice.shared.isChecking
            || AppUpdateNotice.shared.pendingRelease != nil
            || ScreenshotIntroNotice.shared.isPending {
            guard (try? await Task.sleep(for: LaunchPopupTiming.retryInterval)) != nil else { return }
        }
        guard !AnnouncementStore.shared.hasPresentedThisVisit,
              !AppUpdateNotice.shared.hasPresentedThisLaunch,
              // 等的时候可能已经自己打开过日历
              !didSeeCalendarGuide,
              LaunchPopupTiming.isScreenFree,
              !voice.input.isRecording, !voice.input.isFinishing, !voice.isProcessing,
              rowMarks.isEmpty, !monthMenu.isOpen
        else { return }
        isCalendarGuidePresented = true
    }
}

// MARK: - 流水快捷操作

extension HomeQueryContent {
    /// 汇总框下面写哪一句：登错账号最先（付过钱的东西用不上），然后是公告送的礼物（会过期，别处也领不到）、刚弹出就划掉的公告、记账礼包、罐子，最后是订阅；
    /// 今明两天就要扣费的订阅排在它们前面。都没有时为 `nil`。
    ///
    /// 今天已经收起过一条时，只有今明两天就要扣费的还写，别的明天再写。
    ///
    /// - Parameter month: 当前展示的月份。
    private func topHint(in month: HomeMonth) -> HomeTopHint? {
        let charge = subscriptionHint(in: month)
        let today = TransactionDay.encode(.now, calendar: environmentCalendar)
        guard !HomeHintDismissals.shared.isQuiet(on: today) else { return charge.map(HomeTopHint.subscription) }
        if let mismatch = accountMismatchHint(in: month, subscriptionHint: charge) { return .accountMismatch(mismatch) }
        if let announcement = announcementTopHint(in: month, subscriptionHint: charge) { return announcement }
        if let gift = ledgerGiftHint(in: month, subscriptionHint: charge) { return .ledgerGift(gift) }
        if let jar = beanShelfHint(in: month, subscriptionHint: charge) { return .beanShelf(jar) }
        return charge.map(HomeTopHint.subscription)
    }

    /// 点了那一句右边的「×」：收起它，当天不马上换一句出来。收起的只是提醒，礼包还在「每日签到」里，罐子还在豆架上；
    /// 公告送的礼物没有别的入口，只收起今天，明天再写，直到领到或结束；划掉的公告点了「×」就是不想看，不再写。
    ///
    /// - Parameter hint: 正写着的那一句。
    private func dismissTopHint(_ hint: HomeTopHint) {
        AppHaptics.play(.tap)
        let today = TransactionDay.encode(.now, calendar: environmentCalendar)
        withAnimation(HomeHintMotion.dismissal(reduceMotion: reduceMotion)) {
            switch hint {
            case let .accountMismatch(mismatch):
                HomeHintDismissals.shared.dismiss(mismatch, userID: authStore?.userID, today: today)
            case .announcementGift:
                HomeHintDismissals.shared.quiet(on: today)
            case .announcement:
                AnnouncementStore.shared.dismissHint()
                HomeHintDismissals.shared.quiet(on: today)
            case let .ledgerGift(gift):
                LedgerGiftHomeHint.dismiss(month: gift.checkInDate)
                HomeHintDismissals.shared.quiet(on: today)
            case let .beanShelf(jar):
                jar.dismiss()
                HomeHintDismissals.shared.quiet(on: today)
            case let .subscription(subscription):
                subscription.dismiss(today: today)
            }
        }
    }

    /// 汇总框下面那一句订阅提示（扣费或账本里像订阅）；记账页是启动页、看的是本月时才写，都在本机算，离线也有。
    ///
    /// - Parameter month: 正在看的月份。
    /// - Returns: 要写的那一句；记账页不是启动页、不是本月或没有要写的时为 `nil`。
    private func subscriptionHint(in month: HomeMonth) -> StartPageSubscriptionHint? {
        let now = Date.now
        guard startPage == .home,
              month == HomeMonth.containing(now, calendar: environmentCalendar, locale: locale)
        else { return nil }
        let findings = UserSubscriptionLedgerFindingsStore.shared
        let dismissals = HomeHintDismissals.shared
        let today = TransactionDay.encode(now, calendar: environmentCalendar)
        let mainCurrencyCode = ledgerCurrencyCode
        return StartPageSubscriptionHint.make(
            subscriptions: subscriptions,
            rules: recurringRules,
            ledgerCandidates: findings.candidates,
            seenKeys: findings.seenKeys,
            today: today,
            ledgerCurrencyCode: mainCurrencyCode,
            dismissedChargeKeys: dismissals.chargeKeys,
            isQuiet: dismissals.isQuiet(on: today),
            latestRate: { ExchangeRateStore.shared.rate(from: $0, to: mainCurrencyCode) }
        )
    }

    /// 汇总框下面那一句「会员绑在另一个账号」：看的是本月才写，不要求记账页是启动页；今天、明天要扣费的订阅更急，让它先写。
    ///
    /// - Parameters:
    ///   - month: 正在看的月份。
    ///   - subscriptionHint: 这时要写的订阅提示。
    /// - Returns: 要写的那一种；没有、或收起满次数时为 `nil`。
    private func accountMismatchHint(
        in month: HomeMonth,
        subscriptionHint: StartPageSubscriptionHint?
    ) -> AccountMismatch? {
        if case let .charge(charge) = subscriptionHint, charge.day.isTodayOrTomorrow { return nil }
        guard let accountMismatch,
              month == HomeMonth.containing(.now, calendar: environmentCalendar, locale: locale),
              !HomeHintDismissals.shared.isMuted(accountMismatch)
        else { return nil }
        return accountMismatch
    }

    /// 汇总框下面那一句「有一份礼物还没领」，或刚弹出就划掉的公告的标题：看的是本月才写；今天、明天要扣费的订阅更急，让它先写。
    ///
    /// - Parameters:
    ///   - month: 正在看的月份。
    ///   - subscriptionHint: 这时要写的订阅提示。
    /// - Returns: 要写的那一句；没有或不该写时为 `nil`。
    private func announcementTopHint(in month: HomeMonth, subscriptionHint: StartPageSubscriptionHint?) -> HomeTopHint? {
        if case let .charge(charge) = subscriptionHint, charge.day.isTodayOrTomorrow { return nil }
        guard let announcementHint,
              month == HomeMonth.containing(.now, calendar: environmentCalendar, locale: locale)
        else { return nil }
        return announcementHint.gift == nil ? .announcement(title: announcementHint.title) : .announcementGift
    }

    /// 汇总框下面那一句「记账礼包到了」；看的是本月才写，写出来三天没开就不再写，礼包还在「每日签到」里等着。
    ///
    /// 今天、明天要扣费的订阅更急，让它先写；其余的提示让给礼包，打开了就还回去。
    ///
    /// - Parameters:
    ///   - month: 正在看的月份。
    ///   - subscriptionHint: 这时要写的订阅提示。
    /// - Returns: 能开的记账礼包；没有或不该写时为 `nil`。
    private func ledgerGiftHint(in month: HomeMonth, subscriptionHint: StartPageSubscriptionHint?) -> AICheckInGift? {
        if case let .charge(charge) = subscriptionHint, charge.day.isTodayOrTomorrow { return nil }
        let now = Date.now
        guard let gift = aiPoints?.ledgerGift,
              month == HomeMonth.containing(now, calendar: environmentCalendar, locale: locale),
              LedgerGiftHomeHint.isVisible(
                  month: gift.checkInDate, shownMonth: ledgerGiftHintMonth, shownAt: ledgerGiftHintShownAt, now: now
              )
        else { return nil }
        return gift
    }

    /// 汇总框下面那一句「11月这一罐盖好了」，或封好以后「收下 100 点」。看的是本月，或月初打开时停在刚盖好的那个月才写。
    ///
    /// 同时只写一句：今天、明天要扣费的订阅更急，让它先写；其余的订阅提示让给豆架，过三天或看过就还回去。
    /// 点数一直没领时这一句会留着，过了三天或看过以后让所有订阅提示先写。
    ///
    /// - Parameters:
    ///   - month: 正在看的月份。
    ///   - subscriptionHint: 这时要写的订阅提示。
    /// - Returns: 要写的那一句；没有时为 `nil`。
    private func beanShelfHint(in month: HomeMonth, subscriptionHint: StartPageSubscriptionHint?) -> BeanShelfHomeHint? {
        if case let .charge(charge) = subscriptionHint, charge.day.isTodayOrTomorrow { return nil }
        let today = TransactionDay.encode(.now, calendar: environmentCalendar)
        let isSignedIn = authStore?.isAuthenticated == true
        let hint = BeanShelfHomeHint.make(
            entries: beanShelfEntries,
            seenMonth: seenBeanJarMonth,
            offeredMonth: offeredBeanJarMonth,
            dismissedGiftMonth: dismissedJarGiftMonth,
            today: today,
            // 登录失效后 `AIPointsStore` 里可能还留着上一个账号的状态，没登录就不看
            gift: { isSignedIn ? aiPoints?.jarGiftStatus(month: $0) : nil }
        )
        guard let hint,
              month.value == today / 100 || month == hint.month,
              !hint.yieldsToSubscriptions || subscriptionHint == nil
        else { return nil }
        return hint
    }

    /// 打开「账本里像订阅」的候选清单；现在的这些都算看过了，明细上面那一句不再写。
    private func openLedgerFindings() {
        AppHaptics.play(.tap)
        UserSubscriptionLedgerFindingsStore.shared.markAllSeen()
        isLedgerFindingsPresented = true
    }

    /// 首页首次出现时展示的月份；只读当前月和前后最近的各一条，不扫描整个账本。
    private func initialMonth() -> HomeMonth {
        HomeOverviewPresentation.initialMonth(in: modelContext, calendar: environmentCalendar)
    }

    /// 按 UUID 读出一笔流水；首页只查当前月，再记一笔、删除和语音定位的流水可能在别的月份，单独读。
    ///
    /// - Parameter id: 流水 UUID。
    /// - Returns: 流水；已不存在或读取失败时为 `nil`。
    private func fetchTransaction(id: UUID) -> AccountTransaction? {
        var descriptor = BookkeepingSearchPresentation.descriptor(transactionID: id)
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    /// 以这笔流水为模板再记一笔：沿用分类、金额、账户和备注，日期改为今天。
    ///
    /// - Parameter transactionID: 作为模板的流水 UUID。
    private func repeatEntry(transactionID: UUID) {
        guard let transaction = fetchTransaction(id: transactionID),
              let draft = DiningExpenseDraft(
                  repeating: transaction,
                  accounts: accounts,
                  ledgerCurrencyCode: ledgerCurrencyCode,
                  transactionDay: TransactionDay.encode(.now, calendar: environmentCalendar),
                  catalog: catalog
              )
        else { return }
        // 在两栏容器里经过容器打开：右栏还有没保存的内容时先问一句
        if let openRoute {
            openRoute(HomeRoute.repeatEntry(draft))
        } else {
            onRepeatEntry(draft)
        }
    }

    /// 点了一笔可以修改的流水：弹出半屏小票，两栏展开时改在右栏打开同一张小票；这笔流水编辑不了（例如币种和账本不同）时退回进入详情。
    ///
    /// - Parameters:
    ///   - transactionID: 流水 UUID。
    ///   - focus: 行上点的是金额或备注时，小票打开后停在那一项并整段选中；为空时不弹键盘。
    private func beginQuickEdit(transactionID: UUID, focus: BookkeepingEntryFormField?) {
        guard let transaction = fetchTransaction(id: transactionID) else { return }
        guard let request = quickEditRequest(for: transaction, focus: focus) else {
            openRoute?(HomeRoute.transactionDetail(transactionID))
            return
        }
        guard let openRoute, openRoute.isExpanded else {
            quickEdit = request
            return
        }
        // 右栏已经在改这一笔：留着正在改的内容，不重新打开
        if let openedRoute = selectedRoute?.base as? HomeRoute,
           case .editEntry = openedRoute,
           openedRoute.transactionID == transactionID {
            return
        }
        openRoute(HomeRoute.editEntry(request.draft, focus: focus))
    }

    /// 为一笔流水准备半屏小票；这笔流水编辑不了（例如币种和账本不同）时为 `nil`。
    ///
    /// - Parameters:
    ///   - transaction: 要修改的流水。
    ///   - focus: 小票打开后停在哪一项；为空时不弹键盘。
    private func quickEditRequest(
        for transaction: AccountTransaction,
        focus: BookkeepingEntryFormField?
    ) -> HomeQuickEditRequest? {
        DiningExpenseEditDraft(
            transaction: transaction,
            ledgerCurrencyCode: ledgerCurrencyCode,
            catalog: catalog
        ).map { HomeQuickEditRequest(draft: $0, initialFocus: focus) }
    }

    /// 保存小票里的修改；成功后就地播放「划掉旧值、写上新值」，日期改到别处时切过去并滚到这一笔。
    ///
    /// - Parameter draft: 小票提交的草稿。
    /// - Throws: 持久化失败时抛出，小票保留草稿并提示重试。
    private func saveQuickEdit(_ draft: DiningExpenseEditDraft) throws {
        // 保存后流水即被改写，先拷贝修改前的首页行，供首页展示从什么改成了什么。
        let previous = fetchTransaction(id: draft.id)
        let previousDay = previous?.transactionDay
        let previousRow = previous.flatMap {
            HomeOverviewPresentation.row(
                for: $0, locale: locale, calendar: environmentCalendar, catalog: catalog
            )
        }
        let previousLedgerID = previous?.smallLedgerID
        try LocalExpenseRepository(container: modelContext.container).update(draft)
        SmallLedgerMoveNotice.announce(from: previousLedgerID, draft: draft, in: modelContext, locale: locale)
        let entry = HomeRecentEntryHighlight.Entry(
            id: draft.id,
            transactionDay: draft.transactionDay,
            change: .updated(previous: previousRow),
            savedAt: .now
        )
        if previousDay == draft.transactionDay {
            // 用户正看着这一行，就地改写，不滚动列表
            show(entry)
        } else {
            present([entry], animated: true)
        }
    }

    /// 日历收起后，打开它请求的详情页，或接着处理等它让开的小组件点按。
    private func calendarDidClose() {
        calendarQuickEdit = nil
        openPendingDetail()
        openWidgetQuickEditIfNeeded(animated: false)
    }

    /// 小票或日历收起后打开它们请求的详情页。
    private func openPendingDetail() {
        guard let transactionID = pendingDetailTransactionID else { return }
        pendingDetailTransactionID = nil
        openRoute?(HomeRoute.transactionDetail(transactionID))
    }

    /// 确认后删除一笔流水并回滚余额；成功时在原位置划掉，失败时提示。
    ///
    /// - Parameter row: 要删除的流水行。
    private func delete(_ row: HomeOverviewRowPresentation) {
        // 删除后流水对象即失效，先拷贝首页行快照，供首页在原位置画出被划掉的残影。
        let deletedRow = fetchTransaction(id: row.id).flatMap {
            HomeOverviewPresentation.deletedRow(
                for: $0, locale: locale, calendar: environmentCalendar, catalog: catalog
            )
        }
        do {
            try LocalExpenseRepository(container: modelContext.container).delete(id: row.id)
            AppHaptics.play(.destructive)
            if let deletedRow {
                // 用户正看着这一行，直接就地划掉；不走 `present`，避免列表滚动到这一行
                show(HomeRecentEntryHighlight.Entry(
                    id: row.id,
                    transactionDay: deletedRow.transactionDay,
                    change: .deleted(deletedRow),
                    savedAt: .now
                ))
            }
        } catch {
            AppHaptics.play(.error)
            isDeleteFailed = true
        }
    }

    /// 流水所在账户的名称，用于删除确认；账户不存在时为空。
    ///
    /// - Parameter transactionID: 流水 UUID。
    private func accountName(forTransaction transactionID: UUID) -> String {
        guard let accountID = fetchTransaction(id: transactionID)?.accountID else { return "" }
        return Account.displayNames(for: accounts, locale: locale)[accountID] ?? ""
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

extension HomeQueryContent {
    /// 新增或修改提示从出现到完全回到默认样式所需的总时长，之后清除标记。
    private static var highlightLifetime: Duration {
        #if DEBUG
        // 截 App Store 宣传图时提示停住，不按时清除
        if AppStoreScreenshotFixture.holdsHighlights { return .seconds(600) }
        #endif
        return .milliseconds(4500)
    }

    /// 删除残影从出现、划掉到停留结束的时长，之后把这一行从列表中收起。
    private static var deletedRowLifetime: Duration {
        #if DEBUG
        // 截 App Store 宣传图时划掉的那一行留在列表里
        if AppStoreScreenshotFixture.holdsHighlights { return .seconds(600) }
        #endif
        return .milliseconds(1600)
    }

    /// 首页可见时取走刚变更的流水并展示提示。
    ///
    /// - Parameter animated: 是否带动画滚动；切换了月份时列表是新建的，总是直接定位。
    private func showRecentEntryHighlightIfNeeded(animated: Bool) {
        guard isVisible else { return }
        present(recentEntryHighlight.consume(), animated: animated)
    }

    /// 首页可见时取走小组件上点的一笔，弹出它的小票；已经开着一张小票时不换掉它。
    /// 和首页行一样，所属账户已停用、已删除或不能记账的流水改不了，退回进入详情页。
    ///
    /// 下面的明细同时切到这笔所在的月份、滚到汇总下方，补一道「就是这笔」的笔迹（截图记账的灵动岛、通知点进来也走这里）；
    /// 小票是半屏的，滚上去的这一行露在小票上方。
    /// - Parameter animated: 是否带动画滚动；刚切过来时列表才出现，直接定位。
    private func openWidgetQuickEditIfNeeded(animated: Bool) {
        // 在单独算的小账本里的，日常里没有这一行：留给 `HomeView` 翻到那本再弹
        guard isVisible, let transactionID = widgetRouter.pendingQuickEdit,
              fetchTransaction(id: transactionID)?.isKeptApart != true
        else { return }
        isCalendarGuidePresented = false
        monthMenu.close()
        // 年月滚轮开着时同样弹不出小票：先收起来，收完再回到这里
        if isMonthPickerPresented {
            isMonthPickerPresented = false
            return
        }
        // 日历还开着时弹不出小票：先收起日历，收完再回到这里；日历里正改着一笔时不打断它
        if isCalendarPresented, calendarQuickEdit == nil {
            isCalendarPresented = false
            return
        }
        widgetRouter.pendingQuickEdit = nil
        guard !isCalendarPresented else { return }
        guard quickEdit == nil, let transaction = fetchTransaction(id: transactionID) else { return }
        present([HomeRecentEntryHighlight.Entry(
            id: transaction.id,
            transactionDay: transaction.transactionDay,
            change: .updated(previous: nil),
            savedAt: .now
        )], animated: animated)
        let isEditable = HomeOverviewPresentation.editableTransactionIDs(
            transactions: [transaction],
            accounts: accounts,
            ledgerCurrencyCode: ledgerCurrencyCode
        ).contains(transaction.id)
        if isEditable {
            beginQuickEdit(transactionID: transactionID, focus: nil)
        } else {
            openRoute?(HomeRoute.transactionDetail(transactionID))
        }
    }

    /// 小组件要打开别的页面时收起年月滚轮和日历；日历里正改着一笔时不收，免得丢掉改到一半的内容。
    private func closeCalendarForWidget() {
        isCalendarGuidePresented = false
        monthMenu.close()
        isMonthPickerPresented = false
        guard isCalendarPresented, calendarQuickEdit == nil else { return }
        isCalendarPresented = false
    }

    /// 首页可见时取走语音卡片上点选的流水并定位；从别的 Tab 切过来时首页还没出现，等出现时再取。
    ///
    /// - Parameter animated: 是否带动画滚动；刚切过来时列表才出现，直接定位。
    private func locatePendingChangeIfNeeded(animated: Bool) {
        // 在单独算的小账本里的，留给 `HomeView` 翻到那本再定位
        guard isVisible, let change = voice.pendingLocate,
              fetchTransaction(id: change.transactionID)?.isKeptApart != true
        else { return }
        voice.pendingLocate = nil
        locate(change, animated: animated)
    }

    /// 在明细里定位语音卡片上点选的一笔流水：切到它现在所在的月份、滚到汇总下方，并重新播放一次提示。
    ///
    /// 按流水当前的记账日定位，之后的轮次改过日期也能找到；流水已被删除时不做任何事。
    /// - Parameters:
    ///   - change: 卡片上点选的流水变更，删除和已撤销的变更不会走到这里。
    ///   - animated: 是否带动画滚动。
    private func locate(_ change: VoiceEntryChange, animated: Bool) {
        guard let transaction = fetchTransaction(id: change.transactionID) else { return }
        // 修改不再对比旧值：之后的轮次可能又改过，只在标题和金额下补笔迹提示"就是这笔"
        let entry = HomeRecentEntryHighlight.Entry(
            id: transaction.id,
            transactionDay: transaction.transactionDay,
            change: change.kind == .updated ? .updated(previous: nil) : .added,
            savedAt: .now
        )
        present([entry], animated: animated)
    }

    /// 播放一批流水变更的提示：新增标红写对勾、修改划掉旧值换上新值、删除划掉后收起；
    /// 并切到变更最多的月份，把其中排得最靠上的一笔滚到汇总下方，其余几笔出现在它下方。
    ///
    /// - Parameters:
    ///   - entries: 要展示的流水变更。
    ///   - animated: 是否带动画滚动；切换了月份时列表是新建的，总是直接定位。
    private func present(_ entries: [HomeRecentEntryHighlight.Entry], animated: Bool) {
        for entry in entries {
            show(entry)
        }
        // 用户正看着的那几笔（例如两栏时在右栏改了左栏的一行）就地播放，不切月份、不滚动
        guard let focus = HomeEntryFocus(
            entries: entries.filter(\.scrollsIntoView),
            currentMonth: selectedMonth,
            today: HomeMonth.from(date: .now, calendar: environmentCalendar, locale: locale)
        ) else { return }

        let switchesMonth = focus.month != selectedMonth
        selectedMonth = focus.month
        #if DEBUG
        // 截 App Store 宣传图时变更都在今天、本来就在列表最上面，不滚动，日期标题不会被汇总框压住
        if AppStoreScreenshotFixture.holdsHighlights { return }
        #endif
        let request = HomeScrollRequest(
            transactionIDs: focus.transactionIDs,
            isAnimated: animated && !switchesMonth && !reduceMotion
        )
        scrollRequest = request
        Task {
            try? await Task.sleep(for: Self.highlightLifetime)
            // 到期后不再定位，之后切月份、列表重建时不会又跳回这一笔
            if scrollRequest == request {
                scrollRequest = nil
            }
        }
    }

    /// 为一条流水变更播放提示，到期后只移除这一条，不影响同时播放的其他提示。
    private func show(_ entry: HomeRecentEntryHighlight.Entry) {
        // 同一笔流水的旧提示让位给新提示
        rowMarks.removeAll { $0.transactionID == entry.id }
        switch entry.change {
        case .added, .updated:
            let kind: HomeRowMark.Kind
            if case let .updated(previous) = entry.change {
                kind = .updated(previous: previous)
            } else {
                kind = .added
            }
            let mark = HomeRowMark(transactionID: entry.id, kind: kind)
            rowMarks.append(mark)
            Task {
                try? await Task.sleep(for: Self.highlightLifetime)
                rowMarks.removeAll { $0 == mark }
            }
        case let .deleted(row):
            let mark = HomeRowMark(transactionID: entry.id, kind: .deleted)
            rowMarks.append(mark)
            deletedRows.removeAll { $0.row.id == row.row.id }
            deletedRows.append(row)
            Task {
                try? await Task.sleep(for: Self.deletedRowLifetime)
                guard deletedRows.contains(row) else { return }
                // 收起使用列表原生的删除动画；减少动态效果时直接移除。
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                    deletedRows.removeAll { $0 == row }
                    rowMarks.removeAll { $0 == mark }
                }
            }
        }
    }
}

/// 首页或日历里点一行打开半屏小票的请求。
struct HomeQuickEditRequest: Identifiable {
    /// 从这笔流水生成的编辑草稿。
    let draft: DiningExpenseEditDraft

    /// 小票打开时直接停在哪一项；为空时不弹键盘。
    let initialFocus: BookkeepingEntryFormField?

    var id: UUID { draft.id }
}

/// 半屏小票：首页和日历点一笔打开的都是它。
struct HomeQuickEditSheet: View {
    /// 要修改的流水和打开后停在哪一项。
    let request: HomeQuickEditRequest

    /// 小票末尾「查看详情」的动作；为空时不显示这一行。
    let onOpenDetail: (() -> Void)?

    /// 保存修改；失败时抛出，小票保留草稿并提示重试。
    let save: DiningExpenseEditSaveAction

    var body: some View {
        NavigationStack {
            DiningExpenseQuickEditView(
                draft: request.draft,
                configuration: .quickEdit,
                onOpenDetail: onOpenDetail,
                initialFocus: request.initialFocus,
                save: save
            )
        }
        // 半屏：上面还看得到列表；键盘起来时系统把小票整体托到键盘上方
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// 首页和日历按月读取流水的一层：只查当前月和前后最近的各一笔，换月时随新的 `month` 重新查询。
///
/// 选中的月份、提示、滚动请求等状态都留在 `HomeQueryContent`（日历留在 `HomeCalendarView`），这里不存任何状态，
/// 换月或 iPhone Duo 开合时只是换一组查询条件。
struct HomeMonthQuery<Content: View>: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var environmentCalendar
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode

    /// 当前月份的收支，余额调整和转账不在其中。
    @Query private var monthTransactions: [AccountTransaction]

    /// 早于当前月的收支里最晚的一笔，最多一条。
    @Query private var earlierEntries: [AccountTransaction]

    /// 晚于当前月的收支里最早的一笔，最多一条。
    @Query private var laterEntries: [AccountTransaction]

    /// 当前展示的月份。
    private let month: HomeMonth

    /// 解析分类名称与图标的目录。
    private let catalog: BookkeepingCategoryCatalog

    /// 当前账户快照，判断哪些流水还能修改。
    private let accounts: [Account]

    /// 刚删除、仍在原位置画出残影的流水。
    private let deletedRows: [HomeOverviewDeletedRow]

    /// 用这个月的投影、换月导航和可修改流水画出页面内容。
    private let content: (HomeOverviewMonthPresentation, HomeMonthNavigator, Set<UUID>) -> Content

    /// - Parameters:
    ///   - month: 要展示的月份；变化时查询条件跟着换。
    ///   - catalog: 解析分类名称与图标的目录。
    ///   - accounts: 当前账户快照。
    ///   - deletedRows: 需要保留残影的已删除流水。
    ///   - content: 页面内容。
    init(
        month: HomeMonth,
        catalog: BookkeepingCategoryCatalog,
        accounts: [Account],
        deletedRows: [HomeOverviewDeletedRow],
        @ViewBuilder content: @escaping (HomeOverviewMonthPresentation, HomeMonthNavigator, Set<UUID>) -> Content
    ) {
        self.month = month
        self.catalog = catalog
        self.accounts = accounts
        self.deletedRows = deletedRows
        self.content = content
        _monthTransactions = Query(HomeOverviewPresentation.descriptor(for: month))
        _earlierEntries = Query(HomeOverviewPresentation.earlierEntryDescriptor(before: month))
        _laterEntries = Query(HomeOverviewPresentation.laterEntryDescriptor(after: month))
    }

    var body: some View {
        let presentation = HomeOverviewPresentation(
            transactions: monthTransactions,
            calendar: environmentCalendar,
            locale: locale,
            catalog: catalog
        )
        let monthNavigator = HomeOverviewPresentation.monthNavigator(
            around: month,
            // 只算校验通过、真正画得出来的收支，与原先按全部月份判断的口径一致
            monthHasEntries: presentation.availableMonths.contains(month),
            earlierEntryDay: earlierEntries.first?.transactionDay,
            laterEntryDay: laterEntries.first?.transactionDay
        )
        content(
            presentation.presentation(for: month, retaining: deletedRows),
            monthNavigator,
            HomeOverviewPresentation.editableTransactionIDs(
                transactions: monthTransactions,
                accounts: accounts,
                ledgerCurrencyCode: ledgerCurrencyCode
            )
        )
    }
}

#Preview("Home empty") {
    NavigationStack {
        HomeView()
    }
    .environment(AuthStore())
    .environment(SignInPresentation())
    .environment(VoiceBookkeepingState())
    .modelContainer(
        for: [Account.self, AccountTransaction.self, BookkeepingPreference.self],
        inMemory: true
    )
}
