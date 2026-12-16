import SwiftData
import SwiftUI

/// “我的 › 订阅”。
///
/// 顶部切换「概览 | 日历」两种视角。概览人人都有：近期扣费扇形卡叠（在扣费的订阅多于 3 个时才有）、本月三态汇总、
/// 全部订阅穿孔票据、常年分类构成，最底下是收起来的「已结束」一组。日历按自然月查看每日扣费排期与整月流水，只给会员：
/// 非会员点「日历」先看订阅页的会员功能演示，切换停在概览。免费版最多记 3 个（已取消的不算）。
///
/// 两个帮着添加的入口人人都有：「+」里的「截图导入」把截图交给 AI 对话；账本里找到疑似订阅时，最上面写一行，点开是候选清单。
struct UserSubscriptionListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var subscriptions: [UserSubscription]
    @Query private var rules: [RecurringRule]

    /// 顶部模式切换：概览或日历。开合折叠屏时页面不重建，状态原样保留。
    @State private var pageMode: UserSubscriptionPageMode = .overview

    /// 概览顶部扇形卡叠当前选中的卡片下标。
    @State private var selectedUpcomingIndex = 0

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

    var body: some View {
        let now = Date.now
        let today = TransactionDay.encode(now, calendar: calendar)
        let currentMonth = HomeMonth.containing(now, calendar: calendar, locale: locale)
        let activeCalendarMonth = selectedMonthValue.flatMap(HomeMonth.init(value:)) ?? currentMonth

        // 外币订阅按本机最新汇率折算；读汇率表会让汇率更新后列表跟着刷新
        let mainCurrencyCode = ledgerCurrencyCode
        let latestRate: (String) -> Decimal? = { ExchangeRateStore.shared.rate(from: $0, to: mainCurrencyCode) }
        let existingRuleIDs = Set(rules.map(\.id))

        let rows = UserSubscriptionListPresentation.rows(
            subscriptions: subscriptions,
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
                            editSeed = .new()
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
                            editSeed = .new()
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
        }
        .subscriptionScreenshotImport(isPresented: $isScreenshotPickerPresented)
        .sheet(isPresented: $isLedgerCandidatesPresented) {
            NavigationStack {
                UserSubscriptionLedgerCandidatesView(
                    candidates: ledgerCandidates,
                    isAtFreeLimit: isAtFreeLimit,
                    onResolve: resolveLedgerCandidate
                )
            }
        }
        .membershipFeaturePreview(.subscriptions, isPresented: $isPresentingFeaturePreview)
        .sheet(item: $editSeed) { seed in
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
    private func overviewList(
        rows: [UserSubscriptionRowPresentation],
        iconFindings: [SubscriptionIconFinding],
        today: Int,
        currentMonth: HomeMonth,
        latestRate: (String) -> Decimal?
    ) -> some View {
        let upcoming = UserSubscriptionListPresentation.showsUpcomingFan(subscriptions: subscriptions, today: today)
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

        return List {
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
                        selectedIndex: $selectedUpcomingIndex,
                        onOpenSubscription: { openDetail(for: $0) }
                    )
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
        .readableContentWidth(sideMargin: ReadableContentWidth.listSideMargin)
        .onChange(of: upcoming.count) { _, newCount in
            if selectedUpcomingIndex >= newCount {
                selectedUpcomingIndex = max(0, newCount - 1)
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
                isInactive: row.isInactive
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
        .readableContentWidth(sideMargin: ReadableContentWidth.listSideMargin)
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
                    editSeed = .new()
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
    /// 没登录、离线模式下不查；失败静默，列表照旧显示分类图标，下次打开订阅页再试。
    private func refreshServiceIcons() async {
        guard let authStore, authStore.isAuthenticated, privacyAgreement?.isOfflineMode != true else { return }
        let api = SubscriptionIconAPI(accessToken: { try await authStore.accessTokenForAIService() })
        await SubscriptionIconCatalog.shared.refreshIfNeeded(api: api)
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

    /// 打开候选清单；清单里的都算看过了，启动页那一句「账本里像订阅」不再写。
    private func openLedgerCandidates() {
        AppHaptics.play(.tap)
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
                    color: color(in: summary.breakdown),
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
    private func color(in breakdown: CategoryBreakdownPresentation) -> @MainActor (CategoryRankingItem) -> Color {
        let colorScheme = colorScheme
        let differentiateWithoutColor = differentiateWithoutColor
        return { segment in
            guard !differentiateWithoutColor,
                  segment.id != CategoryBreakdownPresentation.remainingID,
                  let index = breakdown.segments.firstIndex(where: { $0.id == segment.id })
            else { return ChartPalette.neutral }
            return ChartPalette.color(slot: index, colorScheme: colorScheme)
        }
    }

    /// 按当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
