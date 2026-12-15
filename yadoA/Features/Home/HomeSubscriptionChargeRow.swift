import SwiftUI

/// 首页明细最上面那一行要写的订阅扣费：订阅中的（或试用到期转正的）订阅今天或明天扣费、还没记进账本时才有。
///
/// 只在本机算，不联网；会员和非会员都有。规则见 `docs/rules/subscription-rules.md`「首页的扣费提示」。
struct HomeSubscriptionCharge: Equatable {
    /// 哪天扣。
    enum Day: Equatable {
        /// 今天扣。
        case today

        /// 明天扣。
        case tomorrow
    }

    /// 哪天扣：今天有要扣的就写今天，没有才写明天。
    let day: Day

    /// 点这一行打开的订阅：同一天有几个时是排在最前面的那个。
    let subscriptionID: UUID

    /// 排在最前面那个订阅的名称。
    let firstName: String

    /// 这一天要扣费的订阅个数。
    let count: Int

    /// 这一天合计扣多少，按主货币（外币订阅按今天的汇率，和订阅页一样）。
    let totalAmount: Decimal

    /// 算出首页要写的那一行。
    ///
    /// 只看订阅中和试用中的：扣费日（试用中是试用结束日）是今天或明天的算。打开了自动记账、
    /// 那条周期记账的下一期已经越过这一天的（今天这一期已经记进账本）不算。今天有要扣的优先写今天。
    ///
    /// - Parameters:
    ///   - subscriptions: 全部订阅。
    ///   - rules: 全部周期记账，用来看自动记账是不是已经记过这一期。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - ledgerCurrencyCode: 账本币种。
    ///   - latestRate: 查最新汇率：传入原币代码，返回 1 原币折合多少主货币。
    /// - Returns: 要写的那一行；今天、明天都没有要扣的时为 `nil`。
    static func make(
        subscriptions: [UserSubscription],
        rules: [RecurringRule],
        today: Int,
        ledgerCurrencyCode: String,
        latestRate: (String) -> Decimal? = { _ in nil }
    ) -> HomeSubscriptionCharge? {
        guard let tomorrow = RecurringSchedule.day(after: today, frequency: .daily, anchorDay: today) else { return nil }
        let nextDueDayByRule = Dictionary(rules.map { ($0.id, $0.nextDueDay) }, uniquingKeysWith: { first, _ in first })
        // 和订阅页同一个顺序，同一天的按名称排
        let candidates = UserSubscriptionListPresentation.sorted(subscriptions, today: today).compactMap { subscription -> (UserSubscription, Int)? in
            guard let chargeDay = subscription.phase(today: today).upcomingChargeDay,
                  chargeDay == today || chargeDay == tomorrow
            else { return nil }
            // 自动记账已经把这一期记进账本：规则的下一期已经越过这一天
            if let ruleID = subscription.recurringRuleID,
               let nextDueDay = nextDueDayByRule[ruleID],
               nextDueDay > chargeDay {
                return nil
            }
            return (subscription, chargeDay)
        }
        for (day, chargeDay) in [(Day.today, today), (Day.tomorrow, tomorrow)] {
            let due = candidates.filter { $0.1 == chargeDay }.map { $0.0 }
            guard let first = due.first else { continue }
            let total = due.reduce(Decimal.zero) { sum, subscription in
                sum + subscription.ledgerAmount(mainCurrencyCode: ledgerCurrencyCode, latestRate: latestRate)
            }
            return HomeSubscriptionCharge(
                day: day,
                subscriptionID: first.id,
                firstName: first.name,
                count: due.count,
                totalAmount: total
            )
        }
        return nil
    }
}

/// 首页明细最上面安静的一行：「明天扣费　Netflix　¥68　›」，同一天有几个时写「Netflix 等 2 个」和合计。
///
/// 只用墨色文字，不垫卡片、不加颜色；首页金额藏着（汇总框的眼睛关着）时不写金额。
/// 点一下打开这个订阅，去处是 `HomeRoute.subscription`。
struct HomeSubscriptionChargeRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 要写的扣费。
    let charge: HomeSubscriptionCharge

    /// 首页现在是否显示金额。
    let isAmountVisible: Bool

    var body: some View {
        TabRouteLink(value: HomeRoute.subscription(charge.subscriptionID), marksSelection: false, selectionOutset: 6) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    // 超大字号放不下一行，分行写，名称和金额都能完整显示
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            dayLabel
                            Spacer(minLength: 0)
                            chevron
                        }
                        nameLabel
                        if isAmountVisible {
                            amountLabel
                        }
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        dayLabel
                        nameLabel
                        Spacer(minLength: 8)
                        if isAmountVisible {
                            amountLabel
                        }
                        chevron
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 自己画了右箭头，不再叠系统的
        .navigationLinkIndicatorVisibility(.hidden)
        .accessibilityLabel(Text(spokenText))
        .accessibilityHint(Text(text("home.subscription_charge.hint")))
        .accessibilityIdentifier("home-subscription-charge")
    }

    /// 「今天扣费」「明天扣费」。
    private var dayLabel: some View {
        Text(dayTitle)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    /// 订阅名，几个时写「Netflix 等 2 个」。
    private var nameLabel: some View {
        Text(nameText)
            .font(.subheadline)
            .foregroundStyle(Color.primary)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
    }

    /// 合计金额，和流水一样用衬线数字。
    private var amountLabel: some View {
        Text(amountText)
            .font(.system(.subheadline, design: .serif).monospacedDigit())
            .foregroundStyle(Color.primary)
            .lineLimit(1)
            .fixedSize()
    }

    /// 右边的小箭头。
    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private var dayTitle: String {
        text(charge.day == .today ? "home.subscription_charge.today" : "home.subscription_charge.tomorrow")
    }

    private var nameText: String {
        guard charge.count > 1 else { return charge.firstName }
        return String(format: text("home.subscription_charge.several"), locale: locale, charge.firstName, charge.count)
    }

    private var amountText: String {
        charge.totalAmount.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode)
    }

    /// 读屏念的一句：哪天扣、扣谁，金额显示着时再念金额。
    private var spokenText: String {
        ([dayTitle, nameText] + (isAmountVisible ? [amountText] : [])).joined(separator: ", ")
    }

    /// 按当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
