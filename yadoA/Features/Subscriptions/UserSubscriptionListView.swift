import SwiftData
import SwiftUI

/// “我的 › 订阅”：顶部切换「概览 | 日历」两种视角，概览看近期扣费扇形卡叠、本月三态汇总、全部订阅穿孔票据和常年分类构成，日历按自然月查看每日扣费排期与整月流水。
struct UserSubscriptionListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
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

    /// 会员：免费版最多记 3 个订阅（已取消的不算），到上限时点「新增」先打开会员功能演示。没注入时不限。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 是否打开订阅不限个数的会员功能演示（免费版记满后点「+」时）。
    @State private var isPresentingFeaturePreview = false

    /// 等待确认删除的订阅候选。
    @State private var deletionCandidate: DeletionCandidate?

    /// 是否显示删除确认。
    @State private var isDeleteConfirmationPresented = false

    /// 最近一次操作是否失败。
    @State private var isOperationFailed = false

    /// 删除确认框所需的最小信息，概览票据与月历票据共用。
    private struct DeletionCandidate: Equatable {
        let id: UUID
        let hasAutoBookkeeping: Bool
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

        Group {
            if rows.isEmpty {
                emptyState
            } else {
                switch pageMode {
                case .overview:
                    overviewList(
                        rows: rows,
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
        .paperPage()
        .navigationTitle(text("subscription.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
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
    private var modeSwitchBar: some View {
        LedgerSwitch(
            label: text("subscription.mode.accessibility"),
            selection: $pageMode,
            options: UserSubscriptionPageMode.allCases.map { mode in
                .init(
                    value: mode,
                    title: text(mode.titleKey),
                    identifier: "subscription-mode-\(mode.rawValue)"
                )
            }
        )
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    // MARK: - 概览模式

    /// 免费版是否已经记满：不是会员、并且算进上限的订阅已有 3 个。已有的照常显示和提醒，只是不能再新增。
    private var isAtFreeLimit: Bool {
        guard let membership else { return false }
        return !MembershipLimits.canAddSubscription(
            existingCount: MembershipLimits.countedSubscriptions(subscriptions),
            isMember: membership.isMember
        )
    }

    /// 概览视图：即将扣费扇形卡叠 + 本月三态实扣卡 + 全部订阅穿孔票据 + 常年总账分类饼图。
    private func overviewList(
        rows: [UserSubscriptionRowPresentation],
        today: Int,
        currentMonth: HomeMonth,
        latestRate: (String) -> Decimal?
    ) -> some View {
        let upcoming = UserSubscriptionListPresentation.upcomingItems(
            subscriptions: subscriptions,
            today: today,
            ledgerCurrencyCode: ledgerCurrencyCode,
            latestRate: latestRate,
            locale: locale,
            calendar: calendar
        )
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

        return List {
            if isAtFreeLimit {
                Section {
                    MembershipLimitCard(kind: .subscriptions)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2))
                }
            }
            if !upcoming.isEmpty {
                Section {
                    UserSubscriptionUpcomingFanView(
                        items: upcoming,
                        selectedIndex: $selectedUpcomingIndex,
                        onOpenSubscription: { openEditor(for: $0) }
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 2, bottom: 10, trailing: 2))
                }
            }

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

            Section {
                ForEach(rows) { row in
                    overviewTicketRow(row)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 5, leading: 2, bottom: 5, trailing: 2))
                }
            } header: {
                sectionHeader(
                    title: text("subscription.section.all"),
                    trailing: String(format: text("subscription.section.count"), locale: locale, rows.count),
                    seed: 611
                )
            }

            if let annualSummary {
                Section {
                    annualSummaryView(annualSummary)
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

    /// 概览里的一张订阅穿孔票据：点开编辑，左滑或长按删除。
    private func overviewTicketRow(_ row: UserSubscriptionRowPresentation) -> some View {
        let candidate = DeletionCandidate(id: row.id, hasAutoBookkeeping: row.hasAutoBookkeeping)
        return Button {
            openEditor(for: row.id)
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
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // 不用 destructive 角色：它会让行先消失，而这里还要等确认，取消后行又会闪回来
            deleteButton(candidate)
                .tint(Color(.ledgerRed))
        }
        .contextMenu {
            deleteButton(candidate)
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

    /// 月历里的一笔单次扣费穿孔票据：点开所属订阅编辑页，左滑或长按删除该订阅。
    private func occurrenceTicketRow(
        _ occurrence: UserSubscriptionOccurrencePresentation,
        identifierPrefix: String
    ) -> some View {
        let candidate = DeletionCandidate(
            id: occurrence.subscriptionID,
            hasAutoBookkeeping: occurrence.hasAutoBookkeeping
        )
        return Button {
            openEditor(for: occurrence.subscriptionID)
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
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            deleteButton(candidate)
                .tint(Color(.ledgerRed))
        }
        .contextMenu {
            deleteButton(candidate)
        }
        .accessibilityIdentifier("\(identifierPrefix)-\(occurrence.id)")
    }

    // MARK: - 常年总账与分类构成

    /// 常年折算合计：有两个以上分类时画手账同款环形饼图，圆心写每月约；只有一类时只写每月约和每年约两列数字。
    @ViewBuilder
    private func annualSummaryView(_ summary: UserSubscriptionSummary) -> some View {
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
                HStack(alignment: .firstTextBaseline) {
                    totalColumn(titleKey: "subscription.summary.monthly", amount: summary.monthlyTotal)
                        .accessibilityIdentifier("subscription-summary-monthly")
                    Spacer(minLength: 16)
                    totalColumn(titleKey: "subscription.summary.yearly", amount: summary.yearlyTotal)
                        .accessibilityIdentifier("subscription-summary-yearly")
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .ledgerFormBorder(seed: 623)
            }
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

    // MARK: - 通用分节标题与状态转换

    /// 与首页、分类管理一致的衬线分节标题加手绘重线，右侧可附笔数或当日小计。
    private func sectionHeader(title: String, trailing: String?, seed: UInt64) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(.headline, design: .serif))
                .foregroundStyle(Color.primary)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.system(.subheadline, design: .serif).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .ledgerHeadingRule(seed: seed)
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

    /// 删除按钮，确认由页面负责。
    private func deleteButton(_ candidate: DeletionCandidate) -> some View {
        Button {
            deletionCandidate = candidate
            isDeleteConfirmationPresented = true
        } label: {
            Label(text("subscription.action.delete"), systemImage: "trash")
        }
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
            Button {
                editSeed = .new()
            } label: {
                Text(text("subscription.add"))
                    .onAccentForeground()
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("subscription-empty-add")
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
}
