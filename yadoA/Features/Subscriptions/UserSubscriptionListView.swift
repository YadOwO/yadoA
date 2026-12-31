import SwiftData
import SwiftUI

/// “我的 › 订阅”。
///
/// 顶部切换「概览 | 日历」两种视角。概览人人都有：近期扣费扇形卡叠（在扣费的订阅多于 3 个时才有）、本月三态汇总、
/// 全部订阅穿孔票据、常年分类构成，最底下是收起来的「已结束」一组。日历按自然月查看每日扣费排期与整月流水，只给会员：
/// 非会员点「日历」先看订阅页的会员功能演示，切换停在概览。免费版最多记 3 个（已取消的不算）。
///
/// 两个帮着添加的入口人人都有：「+」里的「截图导入」把截图交给 AI 对话；账本里找到疑似订阅时，最上面写一行，点开是候选清单。
///
/// 在这页新增的订阅（「+」手动添加、候选清单里「加入」）存好时弹层还盖着，先不在概览里画；弹层收下去以后再插进来：
/// 有卡叠时卡叠先滑到它该在的位置，旁边的卡片让开，新卡从上面落进去、停在它身上，落定时轻震，描红写对勾；
/// 没有卡叠时在「全部订阅」里插进一行，和首页新记一笔一样标红写对勾。
///
/// 进来时卡叠从收着的样子展开。上次看过之后有订阅扣了费（见 `RecurringEntryNews`），今天扣的那张描红写对勾，
/// 「全部订阅」里对应的行也标红；「我的」页图标上的红勾随后收起。
struct UserSubscriptionListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var subscriptions: [UserSubscription]
    @Query private var rules: [RecurringRule]
    /// 最近一周自动记的账，用来认出哪些订阅刚扣过费。
    @Query private var automaticEntries: [AccountTransaction]

    /// 上次看这一页的时刻。
    @AppStorage(RecurringEntryNews.subscriptionSeenKey) private var chargesSeenAt = 0.0

    /// 卡叠是否已经展开过；进这一页时展开一次，滑出屏幕再滑回来不重放。
    @State private var hasOpenedFan = false

    /// 顶部模式切换：概览或日历。开合折叠屏时页面不重建，状态原样保留。
    @State private var pageMode: UserSubscriptionPageMode = .overview

    /// 概览顶部扇形卡叠当前看着的卡片；为 `nil` 时是第一张。按卡片本身记，前面插进卡片时不会换成别的。
    @State private var upcomingSelection: UserSubscriptionUpcomingSelection?

    /// 日历当前查看的自然月（`YYYYMM`）；为 `nil` 时默认今天所在的自然月。
    @State private var selectedMonthValue: Int?

    /// 日历当前选中的业务日（`YYYYMMDD`）；切月后自动落到该月默认选中日。
    @State private var selectedCalendarDay: Int?

    /// 日历里是否正在展示月份滚轮选择器。
    @State private var isMonthPickerPresented = false

    /// 正在打开的新建或编辑页。
    @State private var editSeed: UserSubscriptionEditSeed?

    /// 点订阅打开详情：外层（「我的」、AI 对话、订阅弹层）给的动作，往它们的导航路径里加一页。
    @Environment(\.subscriptionDetailOpen) private var openSubscriptionDetail

    /// 外层没给打开动作时，在当前导航栈里推入的详情。
    @State private var pushedSubscriptionID: UUID?

    /// 页顶的轻提示：长按「我已取消」后带撤销。
    @State private var toast: AppToast?

    /// 会员：非会员最多记 3 个订阅（已取消的不算），到上限时点「新增」先打开会员功能演示；日历只给会员。没注入时不限（预览、测试）。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 是否打开订阅页的会员功能演示（非会员点「日历」，或免费版记满后点「+」时）。
    @State private var isPresentingFeaturePreview = false

    /// 概览底部「已结束」一组是否展开；默认收起。
    @State private var isEndedGroupExpanded = false

    /// 等待确认删除的订阅候选。
    @State private var deletionCandidate: DeletionCandidate?

    /// 是否显示删除确认。
    @State private var isDeleteConfirmationPresented = false

    /// 最近一次操作是否失败。
    @State private var isOperationFailed = false

    /// 与首页、聊天页共享的语音状态，「截图导入」靠它把截图发进 AI 对话；预览里没有注入时不显示这个入口。
    @Environment(VoiceBookkeepingState.self) private var voice: VoiceBookkeepingState?

    /// 隐私政策同意状态：离线模式不联网，不显示「截图导入」，也不查服务图标。
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?

    /// 登录状态：登录后才去查订阅的服务图标；预览里没有注入时不查。
    @Environment(AuthStore.self) private var authStore: AuthStore?

    /// 账本里找到的疑似订阅；打开页面、订阅或周期记账变了时在本机重新算。
    @State private var ledgerCandidates: [UserSubscriptionLedgerCandidate] = []

    /// 是否打开疑似订阅的候选清单。
    @State private var isLedgerCandidatesPresented = false

    /// 是否打开相册选截图。
    @State private var isScreenshotPickerPresented = false

    /// 「截图导入」旁边要不要写「新」字；页面出现时读一次。
    @State private var isScreenshotImportNew = false

    /// 正在看的「刚找到的图标」清单；关上时据此把说了不对的告诉服务端。
    @State private var iconFindingsSession: SubscriptionIconFindingsSession?

    /// 是否打开「刚找到的图标」清单。
    @State private var isIconFindingsPresented = false

    // MARK: 新增后插进来

    /// 「+」打开的新增编辑页要建的订阅标识；编辑页盖着时存好了也先不画。
    @State private var addingSubscriptionID: UUID?

    /// 打开候选清单时已有的订阅；清单盖着时在里面「加入」的先不画，关上后据此找出新加的。
    @State private var subscriptionIDsBeforeCandidates: Set<UUID>?

    /// 弹层已经收下、正等着插进来的订阅。
    @State private var revealingSubscriptionIDs: Set<UUID> = []

    /// 在扣费的订阅从不到 4 个变成 4 个时，卡叠第一次出现：先用原来几张撑出卡叠，再把新卡插进去。
    @State private var stagesUpcomingFan = false

    /// 从上面落进卡叠的那张卡片。
    @State private var droppingUpcomingItemID: String?

    /// 落定后描红写对勾的卡片。
    @State private var markedUpcomingItemID: String?

    /// 「全部订阅」里正标红写对勾的行。
    @State private var markedRowIDs: Set<UUID> = []

    /// 概览是不是往下翻过了；插新卡前据此决定要不要先滚回卡叠。
    @State private var isOverviewScrolledDown = false

    /// 概览列表要滚到的地方；每次请求带新标识，同一处也能再滚一次。
    @State private var overviewScrollRequest: OverviewScrollRequest?

    /// 正在播放的插入动作；又加了一个时取消旧的。
    @State private var revealTask: Task<Void, Never>?

    /// 概览列表要滚到哪里。
    private struct OverviewScrollRequest: Equatable {
        enum Target: Equatable {
            /// 近期扣费卡叠，贴着顶上。
            case upcomingFan
            /// 「全部订阅」里的一行，滚到中间。
            case row(UUID)
        }

        let target: Target
        let token = UUID()
    }

    /// 卡叠那一行在列表里的标识，滚动定位用。
    private static let upcomingFanRowID = "subscription-upcoming-fan-row"

    /// 删除确认框所需的最小信息，概览票据与月历票据共用。
    private struct DeletionCandidate: Equatable {
        let id: UUID
        let hasAutoBookkeeping: Bool
    }

    /// 什么变了要重新在账本里找：订阅（名称）、周期记账、账本币种。
    private struct LedgerScanKey: Equatable {
        let subscriptionNames: [String]
        let ruleNotes: [String?]
        let currencyCode: String
    }

    /// 什么变了要重新查服务图标：订阅名、登录状态、是否离线。
    private struct ServiceIconLookupKey: Equatable {
        let subscriptionNames: [String]
        let isSignedIn: Bool
        let isOffline: Bool
    }

    init() {
        _automaticEntries = Query(RecurringEntryNews.descriptor(now: .now, calendar: .current))
    }

    var body: some View {
        let now = Date.now
        let today = TransactionDay.encode(now, calendar: calendar)
        let currentMonth = HomeMonth.containing(now, calendar: calendar, locale: locale)
        let activeCalendarMonth = selectedMonthValue.flatMap { HomeMonth(value: $0) } ?? currentMonth

        // 外币订阅按本机最新汇率折算；读汇率表会让汇率更新后列表跟着刷新
        let mainCurrencyCode = ledgerCurrencyCode
        let latestRate: (String) -> Decimal? = { ExchangeRateStore.shared.rate(from: $0, to: mainCurrencyCode) }
        let existingRuleIDs = Set(rules.map(\.id))
        // 刚加的订阅在弹层盖着、还没插进来时先不画；日历里不做插入，照常画
        let heldBack = isShowingOverview ? heldBackSubscriptionIDs : []
        let shownSubscriptions = heldBack.isEmpty ? subscriptions : subscriptions.filter { !heldBack.contains($0.id) }

        let rows = UserSubscriptionListPresentation.rows(
            subscriptions: shownSubscriptions,
            existingRuleIDs: existingRuleIDs,
            today: today,
            ledgerCurrencyCode: ledgerCurrencyCode,
            latestRate: latestRate,
            locale: locale,
            calendar: calendar
        )
        // 按名字新查到图标的订阅，顶部说一声；离线模式下不显示图标，也不提
        let iconFindings: [SubscriptionIconFinding] = (privacyAgreement?.allowsNetwork ?? true)
            ? SubscriptionIconFinding.make(
                finds: SubscriptionIconStore.shared.findsToAnnounce(names: subscriptions.map(\.name), now: now),
                rows: rows
            )
            : []

        Group {
            if rows.isEmpty {
                emptyState
            } else {
                // 非会员没有日历：会员到期时正停在日历上也回到概览
                switch canUseCalendar ? pageMode : .overview {
                case .overview:
                    overviewList(
                        subscriptions: shownSubscriptions,
                        rows: rows,
                        iconFindings: iconFindings,
                        today: today,
                        currentMonth: currentMonth,
                        latestRate: latestRate
                    )
                case .calendar:
                    calendarList(
                        existingRuleIDs: existingRuleIDs,
                        month: activeCalendarMonth,
                        currentMonth: currentMonth,
                        today: today,
                        latestRate: latestRate
                    )
                }
            }
        }
        .paperTopBar(isEnabled: !rows.isEmpty) {
            modeSwitchBar
        }
        .appToast($toast)
        .subscriptionDetailFallbackDestination($pushedSubscriptionID)
        .paperPage()
        .navigationTitle(text("subscription.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if canImportScreenshots, !isAtFreeLimit {
                    // 「+」点开是手动添加和截图导入两项；记满了直接打开会员功能演示，和原来一样
                    Menu {
                        Button {
                            startAdding()
                        } label: {
                            Label(text("subscription.add.manual"), systemImage: "square.and.pencil")
                        }
                        .accessibilityIdentifier("subscription-add-manual")
                        Button {
                            openScreenshotPicker()
                        } label: {
                            Label {
                                Text(text("subscription.import.screenshot"))
                                Text(text(isScreenshotImportNew ? "subscription.import.screenshot.detail_new" : "subscription.import.screenshot.detail"))
                            } icon: {
                                Image(systemName: "photo.on.rectangle.angled")
                            }
                        }
                        .disabled(voice?.isProcessing == true)
                        .accessibilityIdentifier("subscription-import-screenshot")
                    } label: {
                        Label(text("subscription.add"), systemImage: "plus")
                    }
                    .accessibilityIdentifier("subscription-add")
                } else {
                    Button {
                        if isAtFreeLimit {
                            isPresentingFeaturePreview = true
                        } else {
                            startAdding()
                        }
                    } label: {
                        Label(text("subscription.add"), systemImage: "plus")
                    }
                    .accessibilityIdentifier("subscription-add")
                }
            }
        }
        .task(id: LedgerScanKey(
            subscriptionNames: subscriptions.map(\.name),
            ruleNotes: rules.filter { !$0.isFinished }.map(\.note),
            currencyCode: ledgerCurrencyCode
        )) {
            refreshLedgerCandidates()
        }
        .task(id: ServiceIconLookupKey(
            subscriptionNames: subscriptions.map(\.name),
            isSignedIn: authStore?.isAuthenticated ?? false,
            isOffline: privacyAgreement?.isOfflineMode ?? false
        )) {
            await refreshServiceIcons()
        }
        .subscriptionWrongIconFollowUp()
        .sheet(isPresented: $isIconFindingsPresented, onDismiss: finishIconFindings) {
            if let session = iconFindingsSession {
                NavigationStack {
                    SubscriptionIconFindingsView(session: session)
                }
            }
        }
        .onAppear {
            if canImportScreenshots {
                isScreenshotImportNew = FeatureNewMarkStore().isNew(.subscriptionScreenshotImport)
            }
            revealRecentCharges()
        }
        // 离开时算看过，回到「我的」正好看见图标上的红勾淡掉；
        // 在这一页新加的订阅当天就记了一笔、看着的时候又补记了，也都算
        .onDisappear { chargesSeenAt = Date.now.timeIntervalSince1970 }
        .subscriptionScreenshotImport(isPresented: $isScreenshotPickerPresented)
        .sheet(isPresented: $isLedgerCandidatesPresented, onDismiss: finishLedgerCandidates) {
            NavigationStack {
                UserSubscriptionLedgerCandidatesView(
                    candidates: ledgerCandidates,
                    isAtFreeLimit: isAtFreeLimit,
                    onResolve: resolveLedgerCandidate
                )
            }
        }
        .membershipFeaturePreview(.subscriptions, isPresented: $isPresentingFeaturePreview)
        .sheet(item: $editSeed, onDismiss: finishAdding) { seed in
            NavigationStack {
                UserSubscriptionEditView(seed: seed, calendar: calendar, locale: locale)
            }
        }
        .sheet(isPresented: $isMonthPickerPresented) {
            NavigationStack {
                HomeMonthPickerView(
                    initialMonth: activeCalendarMonth,
                    onCancel: {
                        isMonthPickerPresented = false
                    },
                    onConfirm: { month in
                        switchCalendarMonth(to: month)
                        isMonthPickerPresented = false
                    }
                )
            }
        }
        .confirmationDialog(
            text("subscription.delete.title"),
            isPresented: $isDeleteConfirmationPresented,
            titleVisibility: .visible,
            presenting: deletionCandidate
        ) { candidate in
            UserSubscriptionDeleteDialog.actions(hasAutoBookkeeping: candidate.hasAutoBookkeeping, locale: locale) { deletesRule in
                delete(candidate.id, deletesRule: deletesRule)
            }
        } message: { candidate in
            Text(text(candidate.hasAutoBookkeeping ? "subscription.delete.message.linked" : "subscription.delete.message"))
        }
        .alert(text("subscription.operation_failed"), isPresented: $isOperationFailed) {
            Button(text("common.close"), role: .cancel) {}
        }
    }

    // MARK: - 顶部模式切换

    /// 固定在导航栏下方的手绘衬线单选切换（概览 | 日历），与分类管理、图表页风格一致。
    ///
    /// 日历只给会员：非会员点「日历」打开订阅页的会员功能演示，切换停在概览（不换页、不震）。
    private var modeSwitchBar: some View {
        LedgerSwitch(
            label: text("subscription.mode.accessibility"),
            selection: pageModeSelection,
            options: UserSubscriptionPageMode.allCases.map { mode in
                .init(
                    value: mode,
                    title: text(mode.titleKey),
                    identifier: "subscription-mode-\(mode.rawValue)",
                    accessibilityHint: mode == .calendar && !canUseCalendar ? text("membership.locked.hint") : nil
                )
            }
        )
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    /// 切换选中的视角：非会员看到的总是概览，点「日历」打开会员功能演示。
    private var pageModeSelection: Binding<UserSubscriptionPageMode> {
        Binding(
            get: { canUseCalendar ? pageMode : .overview },
            set: { mode in
                if mode == .calendar, !canUseCalendar {
                    isPresentingFeaturePreview = true
                } else {
                    pageMode = mode
                }
            }
        )
    }

    /// 能不能看日历：会员，或没注入会员状态时（预览、单元测试）。
    private var canUseCalendar: Bool {
        membership?.isMember ?? true
    }

    // MARK: - 免费版上限

    /// 免费版是否已经记满：不是会员、并且算进上限的订阅已有 3 个。已有的照常显示和提醒，只是不能再新增。
    ///
    /// 记满时概览最上面贴上限提示，点「+」先打开会员功能演示。
    private var isAtFreeLimit: Bool {
        guard let membership else { return false }
        return !MembershipLimits.canAddSubscription(
            existingCount: MembershipLimits.countedSubscriptions(subscriptions),
            isMember: membership.isMember
        )
    }

    // MARK: - 概览模式

    /// 概览视图：提示 → 即将扣费扇形卡叠 → 本月三态实扣卡 → 全部订阅穿孔票据 → 常年总账分类饼图 → 收起来的「已结束」。
    ///
    /// 为了新用户一眼看得清，几块只在有用时出现：在扣费的订阅不到 4 个时不画卡叠（下面的票据就看得全，卡叠只是重复），
    /// 本月没有扣费时不画本月实扣（全是 0），取消后过了能用的日子的订阅收进最底下的「已结束」。
    ///
    /// - Parameter subscriptions: 要画的订阅：刚加、还没插进来的不在里面。
    private func overviewList(
        subscriptions: [UserSubscription],
        rows: [UserSubscriptionRowPresentation],
        iconFindings: [SubscriptionIconFinding],
        today: Int,
        currentMonth: HomeMonth,
        latestRate: (String) -> Decimal?
    ) -> some View {
        // 卡叠第一次出现、新卡插进去之前，先用原来几张撑出卡叠
        let showsFan = stagesUpcomingFan
            || UserSubscriptionListPresentation.showsUpcomingFan(subscriptions: subscriptions, today: today)
        let upcoming = showsFan
            ? UserSubscriptionListPresentation.upcomingItems(
                subscriptions: subscriptions,
                today: today,
                ledgerCurrencyCode: ledgerCurrencyCode,
                latestRate: latestRate,
                locale: locale,
                calendar: calendar
            )
            : []
        let currentMonthSummary = UserSubscriptionListPresentation.monthSummary(
            subscriptions: subscriptions,
            month: currentMonth,
            today: today,
            ledgerCurrencyCode: ledgerCurrencyCode,
            latestRate: latestRate,
            locale: locale,
            calendar: calendar
        )
        let annualSummary = UserSubscriptionListPresentation.summary(
            subscriptions: subscriptions,
            today: today,
            ledgerCurrencyCode: ledgerCurrencyCode,
            latestRate: latestRate,
            locale: locale
        )
        let sections = UserSubscriptionListPresentation.overviewSections(
            rows: rows,
            subscriptions: subscriptions,
            today: today,
            ledgerCurrencyCode: ledgerCurrencyCode,
            latestRate: latestRate,
            calendar: calendar
        )

        return ScrollViewReader { proxy in
            List {
                if !ledgerCandidates.isEmpty {
                    Section {
                        UserSubscriptionLedgerFindingRow(count: ledgerCandidates.count, action: openLedgerCandidates)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 6, trailing: 2))
                    }
                }

                if !iconFindings.isEmpty {
                    Section {
                        SubscriptionIconFindingRow(findings: iconFindings) { openIconFindings(iconFindings) }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 6, trailing: 2))
                    }
                }

                // 免费版记满时贴上限提示，点开是会员功能演示；已有的照常显示和提醒
                if isAtFreeLimit {
                    Section {
                        MembershipLimitCard(kind: .subscriptions)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 6, trailing: 2))
                    }
                }

                if !upcoming.isEmpty {
                    Section {
                        UserSubscriptionUpcomingFanView(
                            items: upcoming,
                            selection: $upcomingSelection,
                            droppingItemID: droppingUpcomingItemID,
                            markedItemID: markedUpcomingItemID,
                            isRevealing: !revealingSubscriptionIDs.isEmpty || droppingUpcomingItemID != nil,
                            hasOpened: $hasOpenedFan,
                            onOpenSubscription: { openDetail(for: $0) }
                        )
                        .id(Self.upcomingFanRowID)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: 2, bottom: 10, trailing: 2))
                    }
                }

                if currentMonthSummary.totalCount > 0 {
                    Section {
                        SubscriptionMonthThreeStateCard(
                            summary: currentMonthSummary,
                            title: AccountLocalization.formatted(
                                "subscription.month.overview_title",
                                value: currentMonthSummary.shortMonthTitle,
                                locale: locale
                            ),
                            seed: 29
                        ) {
                            Text(
                                String(
                                    format: text("subscription.month.count"),
                                    locale: locale,
                                    currentMonthSummary.totalCount
                                )
                            )
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 10, trailing: 2))
                    }
                }

                if !sections.current.isEmpty {
                    Section {
                        ForEach(sections.current) { row in
                            overviewTicketRow(row)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 5, leading: 2, bottom: 5, trailing: 2))
                        }
                    } header: {
                        sectionHeader(
                            title: text("subscription.section.all"),
                            trailing: String(format: text("subscription.section.count"), locale: locale, sections.current.count),
                            seed: 611
                        )
                    }
                }

                if let annualSummary {
                    Section {
                        UserSubscriptionSummaryView(summary: annualSummary)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 10, leading: 2, bottom: 8, trailing: 2))
                    } header: {
                        sectionHeader(
                            title: text("subscription.section.annual"),
                            trailing: nil,
                            seed: 619
                        )
                    } footer: {
                        Text(text("subscription.summary.footer"))
                    }
                }

                if let ended = sections.ended {
                    Section {
                        endedGroupHeader(ended)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2))
                        if isEndedGroupExpanded {
                            ForEach(ended.rows) { row in
                                overviewTicketRow(row)
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                                    .listRowInsets(EdgeInsets(top: 5, leading: 2, bottom: 5, trailing: 2))
                                    .transition(.opacity)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 4, for: .scrollContent)
            .readableListWidth()
            // 只记「往下翻过没有」，越过这条线才更新，不随每一帧滚动重画
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 24
            } action: { _, isScrolledDown in
                isOverviewScrolledDown = isScrolledDown
            }
            .onChange(of: overviewScrollRequest) { _, request in
                guard let request else { return }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) {
                    switch request.target {
                    case .upcomingFan:
                        proxy.scrollTo(Self.upcomingFanRowID, anchor: .top)
                    case let .row(id):
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
    }

    /// 「已结束」一组的标题行：「已结束 N 个 · 取消后已省下 ¥xxx」，点一下展开或收起；省下 0 时不写后半句。
    private func endedGroupHeader(_ group: UserSubscriptionEndedGroup) -> some View {
        let countText = String(format: text("subscription.ended.count"), locale: locale, group.rows.count)
        let title = group.savedAmount > 0
            ? countText + " · " + AccountLocalization.formatted(
                "subscription.ended.saved",
                value: group.savedAmount.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode),
                locale: locale
            )
            : countText
        return Button {
            // 只是展开收起一组，不震；减弱动态效果时也只是行淡入淡出
            withAnimation(.easeOut(duration: 0.2)) {
                isEndedGroupExpanded.toggle()
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isEndedGroupExpanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(text(isEndedGroupExpanded ? "subscription.ended.expanded" : "subscription.ended.collapsed"))
        .accessibilityIdentifier("subscription-ended-toggle")
    }

    /// 概览里的一张订阅穿孔票据：点开详情，左滑删除，长按可以编辑、标成已取消或删除。
    private func overviewTicketRow(_ row: UserSubscriptionRowPresentation) -> some View {
        let candidate = DeletionCandidate(id: row.id, hasAutoBookkeeping: row.hasAutoBookkeeping)
        return Button {
            openDetail(for: row.id)
        } label: {
            SubscriptionTicketCard(
                seed: row.id.handDrawnSeed,
                title: row.title,
                symbolName: row.symbolName,
                subtitle: row.subtitle,
                primaryAmountText: row.formattedAmount,
                secondaryAmountText: row.originalForeignAmountText,
                status: visualStatus(for: row.badge),
                hasAutoBookkeeping: row.hasAutoBookkeeping,
                isInactive: row.isInactive,
                isNewlyAdded: markedRowIDs.contains(row.id)
            )
        }
        .buttonStyle(.plain)
        .subscriptionRowActions(
            locale: locale,
            iconName: row.title,
            onEdit: { openEditor(for: row.id) },
            onMarkCancelled: markCancelledAction(for: row.id)
        ) {
            requestDelete(candidate)
        }
        .accessibilityIdentifier("subscription-row-\(row.id.uuidString)")
    }

    // MARK: - 日历模式

    /// 月历视图：月份切换 + 当月三态汇总 + 7 列手绘月历网格 + 选中日票据 + 当月完整扣费流水。
    private func calendarList(
        existingRuleIDs: Set<UUID>,
        month: HomeMonth,
        currentMonth: HomeMonth,
        today: Int,
        latestRate: (String) -> Decimal?
    ) -> some View {
        let monthPresentation = UserSubscriptionCalendarPresentation.monthPresentation(
            subscriptions: subscriptions,
            existingRuleIDs: existingRuleIDs,
            month: month,
            today: today,
            ledgerCurrencyCode: ledgerCurrencyCode,
            latestRate: latestRate,
            locale: locale,
            calendar: calendar
        )
        let activeDayCell = monthPresentation.resolvedSelectedDayCell(
            selectedDay: selectedCalendarDay,
            today: today
        )
        let activeTransactionDay = activeDayCell?.transactionDay
            ?? monthPresentation.defaultSelectedTransactionDay(today: today)

        return List {
            Section {
                VStack(spacing: 14) {
                    UserSubscriptionCalendarMonthBar(
                        formattedMonth: monthPresentation.summary.fullMonthTitle,
                        isCurrentMonth: month == currentMonth,
                        onPrevious: {
                            if let previous = month.adding(months: -1, calendar: calendar) {
                                switchCalendarMonth(to: previous)
                            }
                        },
                        onNext: {
                            if let next = month.adding(months: 1, calendar: calendar) {
                                switchCalendarMonth(to: next)
                            }
                        },
                        onPickMonth: {
                            isMonthPickerPresented = true
                        },
                        onReturnToCurrentMonth: {
                            switchCalendarMonth(to: currentMonth)
                            selectedCalendarDay = today
                        }
                    )

                    SubscriptionMonthThreeStateCard(
                        summary: monthPresentation.summary,
                        title: AccountLocalization.formatted(
                            "subscription.month.calendar_title",
                            value: monthPresentation.summary.shortMonthTitle,
                            locale: locale
                        ),
                        seed: 37
                    ) {
                        Text(
                            String(
                                format: text("subscription.month.count"),
                                locale: locale,
                                monthPresentation.summary.totalCount
                            )
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }

                    UserSubscriptionCalendarGridView(
                        presentation: monthPresentation,
                        selectedTransactionDay: activeTransactionDay,
                        onSelectDay: { day in
                            selectedCalendarDay = day
                        }
                    )
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 2, leading: 2, bottom: 10, trailing: 2))
            }

            if let dayCell = activeDayCell {
                Section {
                    if dayCell.occurrences.isEmpty {
                        Text(text("subscription.calendar.day_empty"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 8, trailing: 4))
                    } else {
                        ForEach(dayCell.occurrences) { occurrence in
                            occurrenceTicketRow(occurrence, identifierPrefix: "subscription-day-row")
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 5, leading: 2, bottom: 5, trailing: 2))
                        }
                    }
                } header: {
                    let dayTitle = dayCell.isToday
                        ? "\(dayCell.dayHeaderTitle) · \(text("subscription.calendar.today"))"
                        : dayCell.dayHeaderTitle
                    let subtotalText = dayCell.occurrences.isEmpty
                        ? nil
                        : dayCell.subtotalAmount.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode)
                    sectionHeader(title: dayTitle, trailing: subtotalText, seed: 631)
                }
            }

            Section {
                if monthPresentation.occurrences.isEmpty {
                    Text(text("subscription.calendar.month_empty"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 8, trailing: 4))
                } else {
                    ForEach(monthPresentation.occurrences) { occurrence in
                        occurrenceTicketRow(occurrence, identifierPrefix: "subscription-month-row")
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 5, leading: 2, bottom: 5, trailing: 2))
                    }
                }
            } header: {
                sectionHeader(
                    title: AccountLocalization.formatted(
                        "subscription.calendar.month_section",
                        value: monthPresentation.summary.shortMonthTitle,
                        locale: locale
                    ),
                    trailing: String(
                        format: text("subscription.month.count"),
                        locale: locale,
                        monthPresentation.summary.totalCount
                    ),
                    seed: 641
                )
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 4, for: .scrollContent)
        .readableListWidth()
    }

    /// 月历里的一笔单次扣费穿孔票据：点开所属订阅的详情，左滑删除，长按可以编辑、标成已取消或删除该订阅。
    private func occurrenceTicketRow(
        _ occurrence: UserSubscriptionOccurrencePresentation,
        identifierPrefix: String
    ) -> some View {
        let candidate = DeletionCandidate(
            id: occurrence.subscriptionID,
            hasAutoBookkeeping: occurrence.hasAutoBookkeeping
        )
        return Button {
            openDetail(for: occurrence.subscriptionID)
        } label: {
            SubscriptionTicketCard(
                seed: occurrence.id.handDrawnSeed,
                title: occurrence.title,
                symbolName: occurrence.symbolName,
                subtitle: occurrence.subtitle,
                primaryAmountText: occurrence.amount.primaryText,
                secondaryAmountText: occurrence.amount.secondaryForeignText,
                status: visualStatus(for: occurrence),
                hasAutoBookkeeping: occurrence.hasAutoBookkeeping
            )
        }
        .buttonStyle(.plain)
        .subscriptionRowActions(
            locale: locale,
            iconName: occurrence.title,
            onEdit: { openEditor(for: occurrence.subscriptionID) },
            onMarkCancelled: markCancelledAction(for: occurrence.subscriptionID)
        ) {
            requestDelete(candidate)
        }
        .accessibilityIdentifier("\(identifierPrefix)-\(occurrence.id)")
    }

    // MARK: - 通用分节标题与状态转换

    /// 与首页、分类管理一致的衬线分节标题加手绘重线，右侧可附笔数或当日小计；和详情页共用 `SubscriptionSectionHeader`。
    private func sectionHeader(title: String, trailing: String?, seed: UInt64) -> some View {
        SubscriptionSectionHeader(title: title, trailing: trailing, seed: seed)
    }

    /// 把概览行的状态标记转换为穿孔票据的视觉表现。
    private func visualStatus(for badge: UserSubscriptionRowBadge) -> SubscriptionTicketVisualStatus {
        switch badge {
        case .dueToday:
            return .dueToday(label: text("subscription.state.due_today"))
        case let .upcoming(daysUntil):
            let countdown = String(format: text("subscription.upcoming.in_days"), locale: locale, daysUntil)
            return .pill(label: countdown)
        case let .paidThisMonth(stampDateText):
            return .paidStamp(title: text("subscription.state.paid"), dateText: stampDateText)
        case .trial:
            return .pill(label: text("subscription.status.trial"))
        case .none:
            return .plain
        }
    }

    /// 把月历单次扣费的三态转换为穿孔票据的视觉表现。
    private func visualStatus(for occurrence: UserSubscriptionOccurrencePresentation) -> SubscriptionTicketVisualStatus {
        switch occurrence.state {
        case .paid:
            return .paidStamp(title: text("subscription.state.paid"), dateText: occurrence.stampDateText)
        case .dueToday:
            return .dueToday(label: text("subscription.state.due_today"))
        case .pending:
            return .pill(label: text("subscription.state.pending"))
        }
    }

    // MARK: - 动作与空状态

    /// 切换日历月份，并清空旧月份的选中日让新月份自动落到默认日。
    private func switchCalendarMonth(to month: HomeMonth) {
        selectedMonthValue = month.value
        selectedCalendarDay = nil
    }

    /// 打开指定订阅的详情：有外层给的动作就交给它（推在「我的」或 AI 对话的路径上），否则在当前导航栈里推入。
    private func openDetail(for id: UUID) {
        if let openSubscriptionDetail {
            openSubscriptionDetail(id)
        } else {
            pushedSubscriptionID = id
        }
    }

    /// 长按菜单里的「我已取消」：只有订阅中、试用中的有。
    ///
    /// - Parameter id: 订阅 UUID。
    /// - Returns: 点了要做的事；不能取消时为 `nil`，菜单里不出现这一项。
    private func markCancelledAction(for id: UUID) -> (() -> Void)? {
        let today = TransactionDay.encode(.now, calendar: calendar)
        guard let subscription = subscriptions.first(where: { $0.id == id }),
              UserSubscriptionQuickCancel.isAvailable(for: subscription, today: today)
        else { return nil }
        return { markCancelled(id) }
    }

    /// 「我已取消」：标成已取消，页顶弹一条带撤销的提示。
    private func markCancelled(_ id: UUID) {
        do {
            toast = try UserSubscriptionQuickCancel.perform(
                subscriptionID: id,
                container: modelContext.container,
                locale: locale,
                calendar: calendar
            ) {
                isOperationFailed = true
            }
        } catch {
            AppHaptics.play(.error)
            isOperationFailed = true
        }
    }

    /// 打开指定订阅的编辑页。
    private func openEditor(for id: UUID) {
        guard let subscription = subscriptions.first(where: { $0.id == id }) else { return }
        do {
            editSeed = try .edit(subscription, context: modelContext)
        } catch {
            AppHaptics.play(.error)
            isOperationFailed = true
        }
    }

    /// 左滑或长按点了删除：记下候选并弹出确认。
    private func requestDelete(_ candidate: DeletionCandidate) {
        deletionCandidate = candidate
        isDeleteConfirmationPresented = true
    }

    // MARK: - 新增后插进来

    /// 现在看的是不是概览（非会员总是概览）。日历里不做插入。
    private var isShowingOverview: Bool {
        !(canUseCalendar && pageMode == .calendar)
    }

    /// 刚加、还没插进来的订阅：新增编辑页或候选清单还盖着，或者弹层刚收下、正等着插进来。
    private var heldBackSubscriptionIDs: Set<UUID> {
        var ids = revealingSubscriptionIDs
        if let addingSubscriptionID {
            ids.insert(addingSubscriptionID)
        }
        if let before = subscriptionIDsBeforeCandidates {
            ids.formUnion(subscriptions.lazy.map(\.id).filter { !before.contains($0) })
        }
        return ids
    }

    /// 打开空白的新增编辑页，记下要建的订阅：存好以后等弹层收下去再插进来。
    private func startAdding() {
        let seed = UserSubscriptionEditSeed.new()
        addingSubscriptionID = seed.id
        editSeed = seed
    }

    /// 编辑页收下去了（收下的动画已经放完）：新增的存好了就插进来，没存就什么都不做。改已有订阅时不走这里。
    private func finishAdding() {
        guard let id = addingSubscriptionID else { return }
        revealAddedSubscriptions([id])
    }

    /// 候选清单收下去了：在里面「加入」的订阅一起插进来。
    private func finishLedgerCandidates() {
        guard let before = subscriptionIDsBeforeCandidates else { return }
        let added = Set(subscriptions.map(\.id)).subtracting(before)
        subscriptionIDsBeforeCandidates = nil
        revealAddedSubscriptions(added)
    }

    /// 开始把刚存好的订阅插进概览；上一次还没播完时先收尾，没插进来的直接画出来。
    ///
    /// - Parameter ids: 刚新增的订阅；没存的（用户点了取消）会被忽略。
    private func revealAddedSubscriptions(_ ids: Set<UUID>) {
        revealTask?.cancel()
        droppingUpcomingItemID = nil
        markedUpcomingItemID = nil
        stagesUpcomingFan = false
        markedRowIDs = []
        addingSubscriptionID = nil
        let saved = ids.intersection(subscriptions.map(\.id))
        guard !saved.isEmpty, isShowingOverview else {
            revealingSubscriptionIDs = []
            return
        }
        // 同一刻接着先不画，等动画开始时再放出来
        revealingSubscriptionIDs = saved
        revealTask = Task {
            await playReveal(of: saved)
        }
    }

    /// 把弹层收下后的新订阅插进概览：新订阅在卡叠里时插进卡叠，否则在「全部订阅」里插进一行。
    ///
    /// - Parameter saved: 存好了的新订阅。
    private func playReveal(of saved: Set<UUID>) async {
        let today = TransactionDay.encode(.now, calendar: calendar)
        let mainCurrencyCode = ledgerCurrencyCode
        let currentLocale = locale
        let currentCalendar = calendar
        let latestRate: (String) -> Decimal? = { ExchangeRateStore.shared.rate(from: $0, to: mainCurrencyCode) }
        let upcomingItems: ([UserSubscription]) -> [UserSubscriptionUpcomingItem] = { list in
            UserSubscriptionListPresentation.upcomingItems(
                subscriptions: list,
                today: today,
                ledgerCurrencyCode: mainCurrencyCode,
                latestRate: latestRate,
                locale: currentLocale,
                calendar: currentCalendar
            )
        }
        let previousSubscriptions = subscriptions.filter { !saved.contains($0.id) }
        let fanShowsAfter = UserSubscriptionListPresentation.showsUpcomingFan(subscriptions: subscriptions, today: today)
        let items = fanShowsAfter ? upcomingItems(subscriptions) : []

        do {
            if let lead = items.first(where: { saved.contains($0.subscriptionID) }) {
                try await dropIntoUpcomingFan(
                    lead: lead,
                    items: items,
                    previousItems: upcomingItems(previousSubscriptions),
                    fanShowedBefore: UserSubscriptionListPresentation.showsUpcomingFan(
                        subscriptions: previousSubscriptions,
                        today: today
                    ),
                    saved: saved
                )
            } else {
                try await insertAddedRows(saved, today: today, fanShows: fanShowsAfter)
            }
        } catch {
            // 又加了一个、这一次被取消：由新的一次收尾
        }
    }

    /// 新卡插进卡叠：卡叠第一次出现时先用原来几张撑出来（停在插入点）→（往下翻过就滚回卡叠）→ 滑到插入点 →
    /// 旁边的让开、新卡从上面落下、停在它身上 → 落定轻震、描红写对勾 → 褪掉。
    ///
    /// 减弱动态效果时不滚、不滑、不落：直接换到新卡，淡入，红框和对勾照样有。
    ///
    /// - Parameters:
    ///   - lead: 要插进去的新卡；同一次加了好几张（每周扣、候选清单里加了几个）时是最早的那张，其余的只淡入。
    ///   - items: 插进去以后的全部卡片。
    ///   - previousItems: 插进去之前的卡片。
    ///   - fanShowedBefore: 插进去之前有没有卡叠。
    ///   - saved: 存好了的新订阅。
    private func dropIntoUpcomingFan(
        lead: UserSubscriptionUpcomingItem,
        items: [UserSubscriptionUpcomingItem],
        previousItems: [UserSubscriptionUpcomingItem],
        fanShowedBefore: Bool,
        saved: Set<UUID>
    ) async throws {
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.25)) {
                revealingSubscriptionIDs = []
                upcomingSelection = UserSubscriptionUpcomingSelection(item: lead)
            }
            AppHaptics.play(.commit)
            markedUpcomingItemID = lead.id
            markedRowIDs = saved
            try await Task.sleep(for: .milliseconds(1800))
            withAnimation(.easeOut(duration: 0.6)) {
                markedUpcomingItemID = nil
            }
            try await Task.sleep(for: .milliseconds(2000))
            markedRowIDs.subtract(saved)
            return
        }

        // 新卡马上要落进来，卡叠不再自己展开一次
        hasOpenedFan = true
        // 等弹层收下的余韵过去，视线落回页面
        try await Task.sleep(for: .milliseconds(120))
        let needsScrollBack = isOverviewScrolledDown

        let spot = UserSubscriptionListPresentation.upcomingInsertionSpot(
            for: lead,
            in: items,
            previousItems: previousItems
        )
        if let spot, !fanShowedBefore {
            // 在扣费的从 3 个变 4 个，卡叠第一次出现：原来几张先撑出来，停在插入点；
            // 先撑出来再滚，卡叠那一行已经在列表里，滚回去才有目标
            withAnimation(.snappy(duration: 0.4)) {
                stagesUpcomingFan = true
                upcomingSelection = UserSubscriptionUpcomingSelection(item: previousItems[spot])
            }
            try await Task.sleep(for: .milliseconds(450))
        }

        // 往下翻过：滚回卡叠
        if needsScrollBack {
            overviewScrollRequest = OverviewScrollRequest(target: .upcomingFan)
            try await Task.sleep(for: .milliseconds(420))
        }

        if let spot, fanShowedBefore {
            let spotSelection = UserSubscriptionUpcomingSelection(item: previousItems[spot])
            if UserSubscriptionListPresentation.upcomingIndex(for: upcomingSelection, in: previousItems) != spot {
                // 先滑到新卡该在的位置：往哪边滑，就看出它比刚才那张早还是晚
                withAnimation(.snappy(duration: 0.26)) {
                    upcomingSelection = spotSelection
                }
                try await Task.sleep(for: .milliseconds(300))
            }
        }

        // 旁边的让开，新卡从上面落进来，卡叠停在它身上；页码、倒计时、刻度尺跟着到它那天
        droppingUpcomingItemID = lead.id
        withAnimation(.snappy(duration: 0.3)) {
            revealingSubscriptionIDs = []
            stagesUpcomingFan = false
            upcomingSelection = UserSubscriptionUpcomingSelection(item: lead)
        }
        try await Task.sleep(for: UserSubscriptionUpcomingFanView.dropLandingDelay)

        // 落定：轻震一下，描红写对勾；下面「全部订阅」里那一行也标红
        AppHaptics.play(.commit)
        withAnimation(.easeOut(duration: 0.2)) {
            markedUpcomingItemID = lead.id
        }
        markedRowIDs = saved
        try await Task.sleep(for: .milliseconds(1800))
        withAnimation(.easeOut(duration: 0.8)) {
            markedUpcomingItemID = nil
        }
        droppingUpcomingItemID = nil
        try await Task.sleep(for: .milliseconds(2000))
        markedRowIDs.subtract(saved)
    }

    // MARK: 刚扣过费的

    /// 进来时看上次之后有哪些订阅扣了费，指给用户看；从详情页返回时已经算看过，没有新的，不会重放。
    private func revealRecentCharges() {
        let now = Date.now
        let charged = Set(RecurringEntryNews.chargedSubscriptions(
            subscriptions,
            entries: RecurringEntryNews.entries(from: automaticEntries),
            seenAt: chargesSeenAt,
            now: now,
            calendar: calendar
        ))
        guard !charged.isEmpty, isShowingOverview else { return }
        revealTask?.cancel()
        revealTask = Task { await playChargeReveal(of: charged) }
    }

    /// 等推入的转场走完、卡叠展开，再给今天扣的那张描红写对勾，下面「全部订阅」里的行一起标红，停一会儿褪掉。
    ///
    /// 今天扣的那张本来就在卡叠最前面。没有卡叠、或者是前几天扣的时候只标下面的行，那一行可能不在屏幕里，滚过去。
    ///
    /// - Parameter charged: 刚扣过费的订阅。
    private func playChargeReveal(of charged: Set<UUID>) async {
        do {
            try await Task.sleep(for: .milliseconds(reduceMotion ? 450 : 780))
            let today = TransactionDay.encode(.now, calendar: calendar)
            let mainCurrencyCode = ledgerCurrencyCode
            let showsFan = UserSubscriptionListPresentation.showsUpcomingFan(subscriptions: subscriptions, today: today)
            let items = showsFan
                ? UserSubscriptionListPresentation.upcomingItems(
                    subscriptions: subscriptions,
                    today: today,
                    ledgerCurrencyCode: mainCurrencyCode,
                    latestRate: { ExchangeRateStore.shared.rate(from: $0, to: mainCurrencyCode) },
                    locale: locale,
                    calendar: calendar
                )
                : []
            if let card = items.first(where: { $0.daysUntil == 0 && charged.contains($0.subscriptionID) }) {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.26)) {
                    upcomingSelection = UserSubscriptionUpcomingSelection(item: card)
                }
                withAnimation(.easeOut(duration: 0.2)) {
                    markedUpcomingItemID = card.id
                }
            } else if let row = UserSubscriptionListPresentation.sorted(subscriptions, today: today)
                .first(where: { charged.contains($0.id) && $0.phase(today: today) != .expired }) {
                overviewScrollRequest = OverviewScrollRequest(target: .row(row.id))
            }
            markedRowIDs = charged
            // 对勾写到一半时轻震，和首页新记一笔一样只震一下
            try await Task.sleep(for: .milliseconds(300))
            AppHaptics.play(.tap)
            try await Task.sleep(for: .milliseconds(1700))
            withAnimation(.easeOut(duration: 0.8)) {
                markedUpcomingItemID = nil
            }
            try await Task.sleep(for: .milliseconds(1800))
            markedRowIDs.subtract(charged)
            // 宽屏两栏时「我的」一直在左边，这时图标上的红勾才淡掉
            chargesSeenAt = Date.now.timeIntervalSince1970
        } catch {
            // 又加了一个订阅、这一次被取消：由新的一次收尾
        }
    }

    /// 没有卡叠（在扣费的不到 4 个，免费版一直是这样），或者新订阅不在卡叠里（加的就是已取消的）：
    /// 在「全部订阅」里插进一行，和首页新记一笔一样标红写对勾；那一行可能不在屏幕里时滚过去。
    ///
    /// - Parameters:
    ///   - saved: 存好了的新订阅。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - fanShows: 有没有卡叠；有卡叠时它占着上半屏，下面的行多半要滚过去才看得到。
    private func insertAddedRows(_ saved: Set<UUID>, today: Int, fanShows: Bool) async throws {
        if !reduceMotion {
            try await Task.sleep(for: .milliseconds(120))
        }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .snappy(duration: 0.34)) {
            revealingSubscriptionIDs = []
        }
        markedRowIDs = saved

        // 已到期的收在「已结束」里，默认收起，不滚
        let firstRow = UserSubscriptionListPresentation.sorted(subscriptions, today: today)
            .first { saved.contains($0.id) && $0.phase(today: today) != .expired }
        if let firstRow, fanShows || isOverviewScrolledDown {
            try await Task.sleep(for: .milliseconds(60))
            overviewScrollRequest = OverviewScrollRequest(target: .row(firstRow.id))
        }
        // 对勾开始落笔时轻震
        try await Task.sleep(for: .milliseconds(300))
        AppHaptics.play(.commit)
        try await Task.sleep(for: .milliseconds(3200))
        markedRowIDs.subtract(saved)
    }

    /// 还没有订阅时的说明和入口。
    private var emptyState: some View {
        ContentUnavailableView {
            Label {
                Text(text("subscription.empty.title"))
            } icon: {
                HandDrawnSlipIllustration()
            }
        } description: {
            Text(text("subscription.empty.message"))
        } actions: {
            VStack(spacing: 14) {
                Button {
                    startAdding()
                } label: {
                    Text(text("subscription.add"))
                        .onAccentForeground()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("subscription-empty-add")

                if canImportScreenshots {
                    Button {
                        openScreenshotPicker()
                    } label: {
                        Label(text("subscription.import.screenshot"), systemImage: "photo.on.rectangle.angled")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.primary)
                            .overlay(alignment: .topTrailing) {
                                if isScreenshotImportNew {
                                    FeatureNewMark()
                                        .offset(x: 14, y: -8)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .disabled(voice?.isProcessing == true)
                    .accessibilityIdentifier("subscription-empty-import-screenshot")
                }

                if !ledgerCandidates.isEmpty {
                    UserSubscriptionLedgerFindingRow(count: ledgerCandidates.count, action: openLedgerCandidates)
                        .frame(maxWidth: 360)
                        .padding(.top, 22)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
        }
    }

    // MARK: - 帮着添加

    /// 能不能「截图导入」：要有共享的语音状态，且不在离线模式。
    private var canImportScreenshots: Bool {
        voice != nil && (privacyAgreement?.allowsNetwork ?? true)
    }

    /// 在本机账本里重新找疑似订阅；结果变了才更新，出现和消失都带一点动画。
    private func refreshLedgerCandidates() {
        let found = UserSubscriptionLedgerScan.candidates(
            context: modelContext,
            ledgerCurrencyCode: ledgerCurrencyCode,
            subscriptions: subscriptions,
            rules: rules,
            dismissedKeys: UserSubscriptionLedgerDismissals().keys,
            today: TransactionDay.encode(.now, calendar: calendar)
        )
        guard found != ledgerCandidates else { return }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.15)) {
            ledgerCandidates = found
        }
    }

    /// 到时间了先更新本机的图标库名单，再把名单里没有、还没查过的订阅名发给 yado_ai 查服务的真实 App 图标
    /// （只发名字和地区）。
    ///
    /// 名单不用登录也更新，按名字查要登录；离线模式下都不做。失败静默，列表照旧显示分类图标，下次打开订阅页再试。
    private func refreshServiceIcons() async {
        guard privacyAgreement?.allowsNetwork ?? true else { return }
        await SubscriptionIconCatalog.shared.refreshIfNeeded(isSignedIn: authStore?.isAuthenticated ?? false)
        guard let authStore, authStore.isAuthenticated else { return }
        let api = SubscriptionIconAPI(accessToken: { try await authStore.accessTokenForAIService() })
        await SubscriptionIconStore.shared.refresh(
            names: subscriptions.map(\.name),
            region: SubscriptionIconStore.currentRegion,
            api: api
        )
    }

    /// 打开相册选截图；点过一次「截图导入」就不再写「新」字。
    private func openScreenshotPicker() {
        FeatureNewMarkStore().noteUsed(.subscriptionScreenshotImport)
        isScreenshotImportNew = false
        isScreenshotPickerPresented = true
    }

    /// 打开「刚找到的图标」清单；点开过的不再在顶部提。
    private func openIconFindings(_ findings: [SubscriptionIconFinding]) {
        guard !findings.isEmpty else { return }
        AppHaptics.play(.tap)
        iconFindingsSession = SubscriptionIconFindingsSession(findings: findings)
        isIconFindingsPresented = true
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.15)) {
            SubscriptionIconStore.shared.markFindsSeen(Set(findings.map(\.key)))
        }
    }

    /// 「刚找到的图标」清单关上了：把还说着不对的告诉服务端（没登录时只在本机换回）。
    private func finishIconFindings() {
        guard let session = iconFindingsSession else { return }
        iconFindingsSession = nil
        guard let authStore, authStore.isAuthenticated else { return }
        let api = SubscriptionIconAPI(accessToken: { try await authStore.accessTokenForAIService() })
        Task {
            await session.reportRejections(api: api)
        }
    }

    /// 打开候选清单；记下现在有哪些订阅，清单关上后据此找出在里面新加的。清单里的都算看过了，启动页那一句「账本里像订阅」不再写。
    private func openLedgerCandidates() {
        AppHaptics.play(.tap)
        subscriptionIDsBeforeCandidates = Set(subscriptions.map(\.id))
        UserSubscriptionLedgerFindingsStore.shared.markSeen(ledgerCandidates.map(\.key))
        isLedgerCandidatesPresented = true
    }

    /// 候选处理掉了（点了「不是」或已经加成订阅）：记下来以后不再提，从清单里划掉，启动页那一句也跟着去掉。
    private func resolveLedgerCandidate(_ candidate: UserSubscriptionLedgerCandidate) {
        UserSubscriptionLedgerFindingsStore.shared.resolve(candidate)
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.42, bounce: 0.12)) {
            ledgerCandidates.removeAll { $0.key == candidate.key }
        }
    }

    /// 删除订阅，并重排扣费提醒。
    private func delete(_ id: UUID, deletesRule: Bool) {
        do {
            try LocalUserSubscriptionRepository(container: modelContext.container).delete(id: id, deletesRule: deletesRule)
            AppHaptics.play(.selection)
            let container = modelContext.container
            Task {
                await UserSubscriptionReminderScheduler.reschedule(container: container, locale: locale, calendar: calendar)
            }
        } catch {
            AppHaptics.play(.error)
            isOperationFailed = true
        }
    }

    /// 按当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 删除订阅的确认：列表页和编辑页共用。
enum UserSubscriptionDeleteDialog {
    /// 确认里的按钮：打开了自动记账的，问一句要不要连周期记账一起删。
    ///
    /// - Parameters:
    ///   - hasAutoBookkeeping: 是否打开了自动记账。
    ///   - locale: 文案使用的语言环境。
    ///   - onDelete: 确认删除；参数表示是否同时删掉它管理的周期记账。
    @ViewBuilder
    static func actions(
        hasAutoBookkeeping: Bool,
        locale: Locale,
        onDelete: @escaping (Bool) -> Void
    ) -> some View {
        if hasAutoBookkeeping {
            Button(AccountLocalization.string("subscription.delete.with_rule", locale: locale), role: .destructive) {
                onDelete(true)
            }
            .accessibilityIdentifier("subscription-delete-with-rule")
            Button(AccountLocalization.string("subscription.delete.keep_rule", locale: locale)) {
                onDelete(false)
            }
            .accessibilityIdentifier("subscription-delete-keep-rule")
        } else {
            Button(AccountLocalization.string("subscription.action.delete", locale: locale), role: .destructive) {
                onDelete(false)
            }
            .accessibilityIdentifier("subscription-delete-confirm")
        }
        Button(AccountLocalization.string("common.cancel", locale: locale), role: .cancel) {}
    }

    /// 行上的「删除」按钮，左滑和长按菜单里是同一个；点了只弹确认，不直接删。
    ///
    /// - Parameters:
    ///   - locale: 文案使用的语言环境。
    ///   - action: 点了「删除」。
    static func deleteButton(locale: Locale, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(AccountLocalization.string("subscription.action.delete", locale: locale), systemImage: "trash")
        }
    }
}

extension View {
    /// 订阅行的删除入口：左滑或长按出现「删除」，确认框由页面负责。概览和月历的票据共用。
    ///
    /// 长按菜单里还有「图标不对」，只在这一行显示着真实 App 图标时出现，见 `SubscriptionWrongIconButton`。
    ///
    /// - Parameters:
    ///   - locale: 文案使用的语言环境。
    ///   - iconName: 这一行的订阅名，用来找它显示的 App 图标。
    ///   - onDelete: 点了「删除」，由页面弹出确认。
    func subscriptionDeleteActions(locale: Locale, iconName: String, onDelete: @escaping () -> Void) -> some View {
        subscriptionRowActions(locale: locale, iconName: iconName, onEdit: nil, onMarkCancelled: nil, onDelete: onDelete)
    }

    /// 订阅行的左滑和长按菜单：左滑是「删除」；长按依次是「编辑」「我已取消」「图标不对」「删除」，没有的项不出现。
    ///
    /// 删除只弹确认，由页面负责；「我已取消」只有订阅中、试用中的有，见 `UserSubscriptionQuickCancel`。
    ///
    /// - Parameters:
    ///   - locale: 文案使用的语言环境。
    ///   - iconName: 这一行的订阅名，用来找它显示的 App 图标。
    ///   - onEdit: 点了「编辑」；为 `nil` 时不出现。
    ///   - onMarkCancelled: 点了「我已取消」；为 `nil` 时不出现。
    ///   - onDelete: 点了「删除」，由页面弹出确认。
    func subscriptionRowActions(
        locale: Locale,
        iconName: String,
        onEdit: (() -> Void)?,
        onMarkCancelled: (() -> Void)?,
        onDelete: @escaping () -> Void
    ) -> some View {
        swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // 不用 destructive 角色：它会让行先消失，而这里还要等确认，取消后行又会闪回来
            UserSubscriptionDeleteDialog.deleteButton(locale: locale, action: onDelete)
                .tint(Color(.ledgerRed))
        }
        .contextMenu {
            if let onEdit {
                Button(action: onEdit) {
                    Label(AccountLocalization.string("subscription.detail.edit", locale: locale), systemImage: "pencil")
                }
            }
            if let onMarkCancelled {
                Button(action: onMarkCancelled) {
                    Label(AccountLocalization.string("subscription.action.mark_cancelled", locale: locale), systemImage: "checkmark.circle")
                }
            }
            SubscriptionWrongIconButton(name: iconName)
            UserSubscriptionDeleteDialog.deleteButton(locale: locale, action: onDelete)
        }
    }
}

/// 订阅的常年折算合计：两个以上分类有花费时画环形饼图（与图表页、资产分析共用 `ShareDonutBreakdown`），
/// 圆心写每月约、下面一行每年约；只有一类时并排写每月约和每年约两列数字，外面套手绘框。
///
/// 放在概览底部。
struct UserSubscriptionSummaryView: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    /// 合计和饼图数据。
    let summary: UserSubscriptionSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if summary.categoryCount >= 2 {
                ShareDonutBreakdown(
                    breakdown: summary.breakdown,
                    totalTitle: text("subscription.summary.monthly"),
                    color: color(for:),
                    identifierPrefix: "subscription-breakdown"
                )
                Text(AccountLocalization.formatted(
                    "subscription.summary.yearly_line",
                    value: summary.yearlyTotal.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode),
                    locale: locale
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityIdentifier("subscription-summary-yearly")
            } else {
                // 只有一类时两列数字套手绘框，和上面的票据、汇总框一致
                totals
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                    .ledgerFormBorder(seed: 623)
            }
        }
    }

    /// 每月约、每年约两列数字。
    private var totals: some View {
        HStack(alignment: .firstTextBaseline) {
            totalColumn(titleKey: "subscription.summary.monthly", amount: summary.monthlyTotal)
                .accessibilityIdentifier("subscription-summary-monthly")
            Spacer(minLength: 16)
            totalColumn(titleKey: "subscription.summary.yearly", amount: summary.yearlyTotal)
                .accessibilityIdentifier("subscription-summary-yearly")
        }
    }

    /// 一列合计：上面小标题，下面金额。
    private func totalColumn(titleKey: String, amount: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text(titleKey))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(amount.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode))
                .font(.system(.title2, design: .serif).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .combine)
    }

    /// 饼图配色：按从大到小的位置取前三位分类色，合并项和「区分时不仅仅依赖颜色」时用灰色，与资产构成一致。
    private func color(for segment: CategoryRankingItem) -> Color {
        guard !differentiateWithoutColor,
              segment.id != CategoryBreakdownPresentation.remainingID,
              let index = summary.breakdown.segments.firstIndex(where: { $0.id == segment.id })
        else { return ChartPalette.neutral }
        return ChartPalette.color(slot: index, colorScheme: colorScheme)
    }

    /// 按当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
