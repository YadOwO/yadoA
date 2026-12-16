import Foundation

/// 月历视图中某一天实际发生的一笔订阅扣费票据。
struct UserSubscriptionOccurrencePresentation: Identifiable, Equatable {
    /// 稳定标识（订阅 UUID 加扣费业务日）。
    let id: String

    /// 所属订阅 UUID，点击可打开编辑页，左滑或长按可删除。
    let subscriptionID: UUID

    /// 订阅名称。
    let title: String

    /// 月历小方砖上展示的首字缩写，例如「C」「X」「中」。
    let monogram: String

    /// 分类图标名称。
    let symbolName: String

    /// 扣费业务日 `YYYYMMDD`。
    let chargeDay: Int

    /// 自然月内的日号（1...31）。
    let dayOfMonth: Int

    /// 三态扣费状态（已扣 / 今天扣 / 待扣）。
    let state: UserSubscriptionChargeState

    /// 已扣圆章上的短日期文本，例如 `12.01`。
    let stampDateText: String

    /// 副行说明，例如「12月1日 周二 · 支付宝」。
    let subtitle: String

    /// 是否为试用结束转正的首期扣费。
    let isTrialFirstCharge: Bool

    /// 票据副券金额（主货币与可选原币）。
    let amount: UserSubscriptionTicketAmount

    /// 是否打开了自动记账。
    let hasAutoBookkeeping: Bool
}

/// 订阅月历网格中单日的展示数据。
struct UserSubscriptionCalendarDayCell: Identifiable, Equatable {
    /// 自然月内的日号（1...31）。
    let day: Int

    /// 对应的 `YYYYMMDD` 业务日。
    let transactionDay: Int

    /// 是否为今天。
    let isToday: Bool

    /// 完整日期与星期的本地化标题，例如「12月4日 周五」，供选中日分组标题使用。
    let dayHeaderTitle: String

    /// 无障碍完整朗读日期，例如「2026年12月4日」。
    let spokenDate: String

    /// 落在这一天的全部扣费记录，按名称稳定排序。
    let occurrences: [UserSubscriptionOccurrencePresentation]

    var id: Int { transactionDay }

    /// 这一天扣费的主货币小计。
    var subtotalAmount: Decimal {
        occurrences.reduce(.zero) { $0 + $1.amount.ledgerAmount }
    }

    /// 这一天是否全部扣费都属于「已扣」（`< today`）。
    var isAllPaid: Bool {
        !occurrences.isEmpty && occurrences.allSatisfy { $0.state == .paid }
    }
}

/// 订阅月历整个自然月的展示投影：顶部三态汇总、7 列网格、选中日明细与当月完整流水。
struct UserSubscriptionCalendarMonthPresentation: Equatable {
    /// 当前查看的自然年月。
    let month: HomeMonth

    /// 月历三态金额与笔数汇总。
    let summary: UserSubscriptionMonthSummaryPresentation

    /// 按地区周起始日排列的星期简写。
    let weekdaySymbols: [String]

    /// 1 号前面需要留空的格数（0...6）。
    let leadingBlankCount: Int

    /// 当月每天的格子数据（1 号到月末）。
    let days: [UserSubscriptionCalendarDayCell]

    /// 当月从 1 号到月末按时间排列的全部扣费明细。
    let occurrences: [UserSubscriptionOccurrencePresentation]

    /// 切换到这个月时的默认选中日：本月默认选今天；其他月份优先选第一笔扣费所在日，没有扣费则选 1 号。
    ///
    /// - Parameter today: 今天的 `YYYYMMDD`。
    /// - Returns: 落在当月内的 `YYYYMMDD`。
    func defaultSelectedTransactionDay(today: Int) -> Int {
        if days.contains(where: { $0.transactionDay == today }) {
            return today
        }
        if let firstChargeDay = occurrences.first?.chargeDay {
            return firstChargeDay
        }
        return month.year * 10_000 + month.month * 100 + 1
    }

    /// 取指定业务日对应的单日数据；若不在当月则回退到默认选中日。
    ///
    /// - Parameters:
    ///   - selectedDay: 当前记录的选中日 `YYYYMMDD`。
    ///   - today: 今天的 `YYYYMMDD`。
    /// - Returns: 对应的单日展示数据。
    func resolvedSelectedDayCell(selectedDay: Int?, today: Int) -> UserSubscriptionCalendarDayCell? {
        if let selectedDay, let matched = days.first(where: { $0.transactionDay == selectedDay }) {
            return matched
        }
        let fallback = defaultSelectedTransactionDay(today: today)
        return days.first { $0.transactionDay == fallback } ?? days.first
    }
}

/// 构造订阅月历视图的纯函数投影。
enum UserSubscriptionCalendarPresentation {
    /// 生成指定自然月的订阅月历投影。
    ///
    /// - Parameters:
    ///   - subscriptions: 全部订阅。
    ///   - existingRuleIDs: 本地现有周期记账规则的 UUID 集合。
    ///   - month: 目标自然年月。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - ledgerCurrencyCode: 当前账本主货币代码。
    ///   - latestRate: 最新汇率查询闭包。
    ///   - locale: 语言环境。
    ///   - calendar: 提供周起始日与时区的日历。
    /// - Returns: 月历完整展示数据。
    static func monthPresentation(
        subscriptions: [UserSubscription],
        existingRuleIDs: Set<UUID>,
        month: HomeMonth,
        today: Int,
        ledgerCurrencyCode: String,
        latestRate: (String) -> Decimal? = { _ in nil },
        locale: Locale,
        calendar: Calendar
    ) -> UserSubscriptionCalendarMonthPresentation {
        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar, locale: locale)
        var dateCache = TransactionDay.DateCache(calendar: gregorian, locale: locale)
        let dayWeekdayFormatter = BookkeepingDateFormatting.formatter(
            template: "MMMdEEE",
            locale: locale,
            calendar: gregorian
        )
        let checkInMonth = CheckInCalendarMonth(year: month.year, month: month.month)
        let firstWeekday = calendar.firstWeekday
        let weekdaySymbols = CheckInCalendarMonth.weekdaySymbols(firstWeekday: firstWeekday, locale: locale)
        let leadingBlankCount = checkInMonth?.leadingBlankCount(firstWeekday: firstWeekday) ?? 0
        let dayCount = checkInMonth?.dayCount ?? 30

        var occurrencesByDay: [Int: [UserSubscriptionOccurrencePresentation]] = [:]

        for subscription in subscriptions {
            let days = subscription.chargeDays(inYear: month.year, month: month.month, today: today)
            guard !days.isEmpty else { continue }

            let amount = UserSubscriptionListPresentation.amountPresentation(
                for: subscription,
                ledgerCurrencyCode: ledgerCurrencyCode,
                latestRate: latestRate,
                locale: locale
            )
            let channelTitle = AccountLocalization.string(subscription.channel.titleKey, locale: locale)
            let hasAutoBookkeeping = subscription.recurringRuleID.map(existingRuleIDs.contains) ?? false
            let monogram = Self.monogram(for: subscription.name)
            let isStillTrial = subscription.status == .trial && today < subscription.anchorDay

            for chargeDay in days {
                let dayNumber = chargeDay % 100
                let state = UserSubscriptionChargeState.classify(chargeDay: chargeDay, today: today)
                let isTrialFirstCharge = isStillTrial && chargeDay == subscription.anchorDay
                let dateText = dateCache.date(for: chargeDay)
                    .map { dayWeekdayFormatter.string(from: $0) }
                    ?? UserSubscriptionListPresentation.stampDateText(for: chargeDay)
                let subtitleParts = isTrialFirstCharge
                    ? [dateText, AccountLocalization.string("subscription.upcoming.trial_ends", locale: locale), channelTitle]
                    : [dateText, channelTitle]

                let item = UserSubscriptionOccurrencePresentation(
                    id: "\(subscription.id.uuidString)-\(chargeDay)",
                    subscriptionID: subscription.id,
                    title: subscription.name,
                    monogram: monogram,
                    symbolName: subscription.category.symbolName,
                    chargeDay: chargeDay,
                    dayOfMonth: dayNumber,
                    state: state,
                    stampDateText: UserSubscriptionListPresentation.stampDateText(for: chargeDay),
                    subtitle: subtitleParts.joined(separator: " · "),
                    isTrialFirstCharge: isTrialFirstCharge,
                    amount: amount,
                    hasAutoBookkeeping: hasAutoBookkeeping
                )
                occurrencesByDay[dayNumber, default: []].append(item)
            }
        }

        for dayNumber in occurrencesByDay.keys {
            occurrencesByDay[dayNumber]?.sort { lhs, rhs in
                if lhs.title != rhs.title { return lhs.title < rhs.title }
                return lhs.subscriptionID.uuidString < rhs.subscriptionID.uuidString
            }
        }

        var dayCells: [UserSubscriptionCalendarDayCell] = []
        var allOccurrences: [UserSubscriptionOccurrencePresentation] = []
        dayCells.reserveCapacity(dayCount)

        for dayNumber in 1...dayCount {
            let encodedDay = month.year * 10_000 + month.month * 100 + dayNumber
            let dayOccurrences = occurrencesByDay[dayNumber] ?? []
            allOccurrences.append(contentsOf: dayOccurrences)

            let dateText = dateCache.date(for: encodedDay)
                .map { dayWeekdayFormatter.string(from: $0) }
                ?? "\(month.month)/\(dayNumber)"
            let spokenDate = checkInMonth?.spokenDate(day: dayNumber, locale: locale) ?? dateText

            dayCells.append(
                UserSubscriptionCalendarDayCell(
                    day: dayNumber,
                    transactionDay: encodedDay,
                    isToday: encodedDay == today,
                    dayHeaderTitle: dateText,
                    spokenDate: spokenDate,
                    occurrences: dayOccurrences
                )
            )
        }

        let summary = UserSubscriptionListPresentation.monthSummary(
            subscriptions: subscriptions,
            month: month,
            today: today,
            ledgerCurrencyCode: ledgerCurrencyCode,
            latestRate: latestRate,
            locale: locale,
            calendar: calendar
        )

        return UserSubscriptionCalendarMonthPresentation(
            month: month,
            summary: summary,
            weekdaySymbols: weekdaySymbols,
            leadingBlankCount: leadingBlankCount,
            days: dayCells,
            occurrences: allOccurrences
        )
    }

    /// 提取订阅名称的首字符用于月历迷你纸片：拉丁字母转大写，汉字或符号保留首字。
    ///
    /// - Parameter name: 订阅名称。
    /// - Returns: 单字符文本；名称为空白时返回 `"•"`。
    static func monogram(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "•" }
        return String(first).uppercased()
    }
}
