import SwiftUI

/// 演示：钱花在哪、要扣多少、还剩多少，三张卡对应图表页的分类排行、订阅页的票据和账户页的资产汇总。
///
/// 卡片自动往后翻，也可以点标签或左右滑。数字都是示例，第 3 步记下的午饭和打车算在近 7 天里；不读取真实账本。
/// 「要扣多少」原来是「怎么变」（7 天支出折线）：它和「花在哪」都在讲花了多少，2026-12 换成后来才有的订阅。
struct OnboardingInsightStep: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 触感。
    let haptics: OnboardingHaptics

    /// 进入下一行。
    let onContinue: () -> Void

    /// 三张卡。
    enum Beat: Int, CaseIterable, Identifiable {
        /// 花在哪：分类排行。
        case spending
        /// 要扣多少：订阅每月约多少，今天扣的、已扣的、试用中的各一张票据。
        case subscriptions
        /// 还剩多少：净资产与各账户余额。
        case worth

        var id: Int { rawValue }

        /// 标签文案键。
        var titleKey: String {
            switch self {
            case .spending: "onboarding.insight.tab.spending"
            case .subscriptions: "onboarding.insight.tab.subscriptions"
            case .worth: "onboarding.insight.tab.worth"
            }
        }

        /// 下一张；最后一张为 nil。
        var next: Beat? {
            Beat(rawValue: rawValue + 1)
        }
    }

    @State private var selection = Beat.spending

    /// 标题写完后出现卡片。
    @State private var isDetailVisible = false

    /// 已经展开过数字的卡片；第一次翻到时数字滚到位、条和点依次长出来。
    @State private var revealed: Set<Beat> = []

    /// 用户点过标签后不再自动翻。
    @State private var isAutoAdvanceStopped = false

    @Namespace private var tabUnderline

    var body: some View {
        OnboardingPage {
            OnboardingInkText(
                text: text("onboarding.insight.title"),
                haptics: haptics,
                onWritten: { isDetailVisible = true }
            )
            .accessibilityAddTraits(.isHeader)

            tabs
                .padding(.top, 20)
                .onboardingReveal(isDetailVisible)

            TabView(selection: $selection) {
                ForEach(Beat.allCases) { beat in
                    card(for: beat)
                        .padding(.horizontal, 2)
                        .padding(.vertical, 4)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .tag(beat)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 440)
            .padding(.top, 14)
            .onboardingReveal(isDetailVisible, delay: 0.15)
        } actions: {
            Button(text("onboarding.continue"), action: onContinue)
                .buttonStyle(OnboardingPrimaryButtonStyle())
                .onboardingReveal(isDetailVisible, delay: 0.3)
                .disabled(!isDetailVisible)
        }
        .onChange(of: isDetailVisible) { _, isVisible in
            if isVisible { reveal(selection) }
        }
        .onChange(of: selection) { _, beat in
            haptics.selection()
            reveal(beat)
        }
        // 每翻到一张重新计时；停在最后一张，或用户点过标签后不再自动翻
        .task(id: selection) {
            guard !reduceMotion else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, isDetailVisible, !isAutoAdvanceStopped, let next = selection.next else { return }
            withAnimation(.spring(duration: 0.55, bounce: 0.12)) {
                selection = next
            }
        }
    }

    // MARK: - 标签

    /// 三个标签，选中的下面压一道墨线，跟着选中项滑过去。
    private var tabs: some View {
        HStack(spacing: 18) {
            ForEach(Beat.allCases) { beat in
                Button {
                    isAutoAdvanceStopped = true
                    withAnimation(.spring(duration: 0.45, bounce: 0.15)) {
                        selection = beat
                    }
                } label: {
                    tabLabel(for: beat)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == beat ? .isSelected : [])
            }
            Spacer(minLength: 0)
            OnboardingSampleBadge()
        }
    }

    /// 一个标签：选中时文字加粗，下面压一道账本红的墨线。
    private func tabLabel(for beat: Beat) -> some View {
        let isSelected = selection == beat
        return VStack(spacing: 5) {
            Text(text(beat.titleKey))
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            ZStack {
                if isSelected {
                    HandDrawnRule(seed: 81)
                        .stroke(Color(.ledgerRed), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .matchedGeometryEffect(id: "underline", in: tabUnderline)
                }
            }
            .frame(height: 3)
        }
        .fixedSize()
    }

    // MARK: - 卡片

    @ViewBuilder
    private func card(for beat: Beat) -> some View {
        let isRevealed = revealed.contains(beat)
        switch beat {
        case .spending:
            spendingCard(isRevealed: isRevealed)
        case .subscriptions:
            subscriptionsCard(isRevealed: isRevealed)
        case .worth:
            worthCard(isRevealed: isRevealed)
        }
    }

    /// 花在哪：7 天总额加分类排行，排行直接用图表页的组件。
    private func spendingCard(isRevealed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(text("onboarding.insight.spending.caption"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(OnboardingSamples.currency(
                    isRevealed ? OnboardingInsightSamples.weekTotal : Decimal.zero,
                    locale: locale,
                    currencyCode: currencyCode
                ))
                    .font(.system(.title, design: .serif, weight: .medium).monospacedDigit())
                    .contentTransition(.numericText(value: isRevealed ? 1 : 0))
            }
            CategoryRankingView(
                title: text("chart.category.title"),
                items: OnboardingInsightSamples.categories(locale: locale),
                currencyCode: currencyCode
            )
            .opacity(isRevealed ? 1 : 0)
            .offset(y: isRevealed || reduceMotion ? 0 : 10)
        }
        .modifier(OnboardingInsightCardFrame(seed: 5))
    }

    /// 要扣多少：和订阅页同一套写法。上面是每月约、每年约（试用中的不算），下面三张订阅票据：
    /// 今天扣的、这个月已扣的、试用中的；最后一句说明扣费前可以提醒、试用快结束时会问。票据直接用订阅页的组件。
    private func subscriptionsCard(isRevealed: Bool) -> some View {
        let tickets = OnboardingInsightSamples.subscriptions(locale: locale, calendar: calendar, currencyCode: currencyCode)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(text("subscription.summary.monthly"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(OnboardingSamples.currency(
                        isRevealed ? OnboardingInsightSamples.subscriptionMonthlyTotal : Decimal.zero,
                        locale: locale,
                        currencyCode: currencyCode
                    ))
                        .font(.system(.title, design: .serif, weight: .medium).monospacedDigit())
                        .contentTransition(.numericText(value: isRevealed ? 1 : 0))
                }
                Spacer(minLength: 8)
                Text(AccountLocalization.formatted(
                    "subscription.summary.yearly_line",
                    value: OnboardingSamples.currency(OnboardingInsightSamples.subscriptionYearlyTotal, locale: locale, currencyCode: currencyCode),
                    locale: locale
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .opacity(isRevealed ? 1 : 0)
            }

            VStack(spacing: 8) {
                ForEach(Array(tickets.enumerated()), id: \.element.id) { index, ticket in
                    SubscriptionTicketCard(
                        seed: ticket.seed,
                        title: ticket.title,
                        symbolName: ticket.symbolName,
                        subtitle: ticket.subtitle,
                        primaryAmountText: ticket.amountText,
                        secondaryAmountText: nil,
                        status: ticket.status,
                        hasAutoBookkeeping: false
                    )
                    .opacity(isRevealed ? 1 : 0)
                    .offset(y: isRevealed || reduceMotion ? 0 : 8)
                    .animation(.spring(duration: 0.45, bounce: 0.2).delay(0.25 + Double(index) * 0.08), value: isRevealed)
                }
            }

            Text(text("onboarding.insight.subscriptions.note"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(isRevealed ? 1 : 0)
                .animation(.easeOut(duration: 0.4).delay(reduceMotion ? 0 : 0.55), value: isRevealed)
        }
    }

    /// 还剩多少：账户页的资产汇总卡和账户行，净资产 = 资产 − 负债。
    private func worthCard(isRevealed: Bool) -> some View {
        let accounts = OnboardingInsightSamples.accounts(locale: locale, currencyCode: currencyCode)
        return VStack(alignment: .leading, spacing: 12) {
            AccountSummaryCard(
                presentation: OnboardingInsightSamples.summary(
                    isRevealed: isRevealed,
                    locale: locale,
                    currencyCode: currencyCode
                )
            )
                .contentTransition(.numericText())

            VStack(spacing: 0) {
                ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                    AccountListRow(presentation: account)
                        .padding(.vertical, 6)
                        .opacity(isRevealed ? 1 : 0)
                        .offset(y: isRevealed || reduceMotion ? 0 : 8)
                        .animation(.spring(duration: 0.45, bounce: 0.2).delay(0.25 + Double(index) * 0.08), value: isRevealed)
                }
            }
            .padding(.horizontal, 8)
        }
    }

    /// 第一次翻到一张卡时展开数字，金额落定时一下，条和点每长出一个一下。
    private func reveal(_ beat: Beat) {
        guard isDetailVisible, !revealed.contains(beat) else { return }
        withAnimation(.spring(duration: 0.8, bounce: 0.1)) {
            _ = revealed.insert(beat)
        }
        let count = switch beat {
        case .spending: OnboardingInsightSamples.categoryAmounts.count
        case .subscriptions: OnboardingInsightSamples.subscriptionCount
        case .worth: OnboardingInsightSamples.accountCount
        }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            haptics.nudge()
            try? await Task.sleep(for: .milliseconds(150))
            haptics.ripple(count: count, interval: 0.08)
        }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 演示卡片的手画外框，与图表页趋势卡一致。
private struct OnboardingInsightCardFrame: ViewModifier {
    /// 笔迹种子。
    let seed: UInt64

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                HandDrawnBox(cornerRadius: 22, seed: seed)
                    .stroke(Color.primary.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
    }
}

/// 第 4 步的示例数字：7 天一共 408 元，其中今天 60 元正是第 3 步记下的午饭 32 和打车 28。
enum OnboardingInsightSamples {
    /// 「要扣多少」里的一张示例订阅票据。
    struct SubscriptionSample: Identifiable, Equatable {
        /// 稳定标识。
        let id: String
        /// 票据笔迹种子。
        let seed: UInt64
        /// 订阅名称。
        let title: String
        /// 分类图标，和订阅页没有真实图标时一样。
        let symbolName: String
        /// 副行：周期和下次扣费日，或试用到哪天；写法同订阅页。
        let subtitle: String
        /// 右边副券上的金额。
        let amountText: String
        /// 今天扣、已扣章或试用中。
        let status: SubscriptionTicketVisualStatus
    }

    /// 分类与金额，合计 408。
    static let categoryAmounts: [(category: ExpenseCategory, amount: Decimal)] = [
        (.dining, 186), (.shopping, 120), (.transportation, 64), (.dailyNecessities, 38),
    ]

    /// 7 天合计，今天的 60 是第 3 步记下的午饭 32 和打车 28。
    static let weekTotal: Decimal = 408

    /// 示例订阅的金额：今天扣的视频会员、这个月已扣的云盘、试用中的 AI 助手。
    static let subscriptionAmounts: (video: Decimal, cloud: Decimal, trial: Decimal) = (25, 21, 68)

    /// 每月约：和订阅页一样，试用中的不算，25 + 21 = 46。
    static var subscriptionMonthlyTotal: Decimal {
        subscriptionAmounts.video + subscriptionAmounts.cloud
    }

    /// 每年约：都是按月扣的，每月约乘 12，即 552。
    static var subscriptionYearlyTotal: Decimal {
        subscriptionMonthlyTotal * 12
    }

    /// 示例订阅数，决定展开时触感的次数。
    static let subscriptionCount = 3

    /// 示例账户数。
    static let accountCount = 4

    /// 分类排行的数据。
    static func categories(locale: Locale) -> [CategoryRankingItem] {
        categoryAmounts.map { entry in
            let item = BookkeepingCategoryCatalog.presets.resolvedItem(direction: .expense, key: entry.category.rawValue)
            return CategoryRankingItem(id: item.id, title: item.title(locale: locale), symbolName: item.symbolName, amount: entry.amount)
        }
    }

    /// 「要扣多少」的三张示例票据，日期跟着今天走：视频会员今天扣，云盘 10 天前已扣、下个月同一天再扣，AI 助手 3 天后试用结束。
    ///
    /// 名字用通用叫法、图标用订阅分类图标，不出现真实品牌；副行、状态的文案和订阅页同一套。
    /// - Parameters:
    ///   - locale: 文案与金额使用的语言环境。
    ///   - calendar: 推算日期用的日历。
    ///   - currencyCode: 金额的币种。
    ///   - now: 今天，测试时可注入。
    /// - Returns: 按显示顺序排列的票据。
    static func subscriptions(locale: Locale, calendar: Calendar, currencyCode: String, now: Date = .now) -> [SubscriptionSample] {
        func text(_ key: String) -> String {
            AccountLocalization.string(key, locale: locale)
        }
        func date(_ value: Date) -> String {
            BookkeepingDateFormatting.shortDate(value, locale: locale, calendar: calendar)
        }
        func amount(_ value: Decimal) -> String {
            OnboardingSamples.currency(value, locale: locale, currencyCode: currencyCode)
        }
        // 按月扣：「每月 · 某天 扣费」，和订阅页的副行一样
        func monthly(nextCharge: Date) -> String {
            [
                text(RecurringFrequency.monthly.titleKey),
                AccountLocalization.formatted("subscription.row.next_charge", value: date(nextCharge), locale: locale),
            ].joined(separator: " · ")
        }
        let paidDate = calendar.date(byAdding: .day, value: -10, to: now) ?? now
        let cloudNextCharge = calendar.date(byAdding: .month, value: 1, to: paidDate) ?? paidDate
        let trialEnd = calendar.date(byAdding: .day, value: 3, to: now) ?? now
        let paid = calendar.dateComponents([.month, .day], from: paidDate)
        return [
            SubscriptionSample(
                id: "video",
                seed: 61,
                title: text("onboarding.sample.subscription.video"),
                symbolName: UserSubscriptionCategory.media.symbolName,
                subtitle: monthly(nextCharge: now),
                amountText: amount(subscriptionAmounts.video),
                status: .dueToday(label: text("subscription.state.due_today"))
            ),
            SubscriptionSample(
                id: "cloud",
                seed: 67,
                title: text("onboarding.sample.subscription.cloud"),
                symbolName: UserSubscriptionCategory.cloud.symbolName,
                subtitle: monthly(nextCharge: cloudNextCharge),
                amountText: amount(subscriptionAmounts.cloud),
                status: .paidStamp(
                    title: text("subscription.state.paid"),
                    dateText: String(format: "%02d.%02d", paid.month ?? 1, paid.day ?? 1)
                )
            ),
            SubscriptionSample(
                id: "ai",
                seed: 73,
                title: text("onboarding.sample.subscription.ai"),
                symbolName: UserSubscriptionCategory.ai.symbolName,
                subtitle: AccountLocalization.formatted("subscription.row.trial_until", value: date(trialEnd), locale: locale),
                amountText: amount(subscriptionAmounts.trial),
                status: .pill(label: text("subscription.status.trial"))
            ),
        ]
    }

    /// 示例账户：一张储蓄卡、一个钱包、现金，以及一个欠款的信用账户。
    ///
    /// 机构跟着地区换：大陆是招商银行、微信、花呗，其他地区取当地列表里的第一家银行、钱包和信用机构；
    /// 当地没有列出银行或信用机构时显示类型名称。
    /// - Parameters:
    ///   - locale: 文案与金额使用的语言环境。
    ///   - currencyCode: 金额的币种。
    ///   - region: 两位大写地区代码，默认取 `AppRegion.code`。
    /// - Returns: 示例账户行。
    static func accounts(locale: Locale, currencyCode: String, region: String? = AppRegion.code) -> [AccountRowPresentation] {
        let templateIDs = sampleTemplateIDs(region: region)
        return sampleAccounts.map { account in
            let templateID = templateIDs[account.type]
            return AccountListPresentation.row(
                id: account.id,
                accountType: account.type,
                templateID: templateID,
                name: AccountListPresentation.template(id: templateID, accountType: account.type)?.name(locale: locale)
                    ?? account.type.title(locale: locale),
                lastFourDigits: nil,
                balance: account.balance,
                currencyCode: currencyCode,
                locale: locale
            )
        }
    }

    /// 资产汇总；展开前全是 0，展开时滚到位。
    static func summary(isRevealed: Bool, locale: Locale, currencyCode: String) -> AccountSummaryPresentation {
        var assets = Decimal.zero
        var liabilities = Decimal.zero
        for account in sampleAccounts where isRevealed {
            if account.type.expenseBalanceEffect == .increaseDebt {
                liabilities += account.balance
            } else {
                assets += account.balance
            }
        }
        return AccountSummaryPresentation.summary(
            assets: assets,
            liabilities: liabilities,
            locale: locale,
            currencyCode: currencyCode
        )
    }

    /// 示例账户各类型用的模板编号；没有对应机构的类型不在字典里，显示类型名称。
    ///
    /// - Parameter region: 两位大写地区代码。
    /// - Returns: 账户类型到模板编号的映射。
    static func sampleTemplateIDs(region: String?) -> [AccountType: String] {
        let lineup = AccountTemplate.lineup(region: region)
        // 大陆沿用原来的招商银行、微信、花呗
        if lineup.walletCodes.contains("wechat") {
            return [.debitCard: "debitCard.cmb", .virtualAccount: "virtualAccount.wechat", .creditCard: "creditCard.huabei"]
        }
        var ids: [AccountType: String] = [:]
        let bank = lineup.bankCodes.first
        ids[.debitCard] = bank.map { "debitCard.\($0)" }
        ids[.virtualAccount] = lineup.walletCodes.first.map { "virtualAccount.\($0)" }
        // 信用账户避开和储蓄卡同一家，示例里不出现两行同名
        ids[.creditCard] = lineup.creditCodes.first { $0 != bank }.map { "creditCard.\($0)" }
        return ids
    }

    /// 示例账户的字段；资产 13,710，负债 2,300，净资产 11,410。机构按地区取，见 `sampleTemplateIDs(region:)`。
    private static let sampleAccounts: [(id: UUID, type: AccountType, balance: Decimal)] = [
        (UUID(uuidString: "6F1D2C6E-0000-4000-8000-0000000000B1")!, .debitCard, 12_400),
        (UUID(uuidString: "6F1D2C6E-0000-4000-8000-0000000000B2")!, .virtualAccount, 1_050),
        (UUID(uuidString: "6F1D2C6E-0000-4000-8000-0000000000B3")!, .cash, 260),
        (UUID(uuidString: "6F1D2C6E-0000-4000-8000-0000000000B4")!, .creditCard, 2_300),
    ]
}
