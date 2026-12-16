import Foundation

/// 订阅页顶部的视图模式：概览或月历。
enum UserSubscriptionPageMode: String, CaseIterable, Hashable, Sendable {
    /// 概览：人人都有。近期扣费扇形卡叠、本月三态汇总、全部订阅票据、常年分类构成和收起来的「已结束」。
    case overview

    /// 日历：按自然月查看每天的扣费排期与当月全部扣费明细；只给会员。
    case calendar

    /// 模式名称的本地化键。
    var titleKey: String {
        switch self {
        case .overview: "subscription.mode.overview"
        case .calendar: "subscription.mode.calendar"
        }
    }
}

/// 单笔订阅扣费在时间轴上的三种状态，由业务日自动推算，无需手动打卡。
enum UserSubscriptionChargeState: Equatable, Sendable {
    /// 已扣：扣费日早于今天（`chargeDay < today`）。
    case paid

    /// 今天扣：扣费日就是今天（`chargeDay == today`）。
    case dueToday

    /// 待扣：扣费日晚于今天（`chargeDay > today`），包含本月即将结束试用转正的首期扣费。
    case pending

    /// 按扣费日与今天的关系归类状态。
    ///
    /// - Parameters:
    ///   - chargeDay: 扣费业务日 `YYYYMMDD`。
    ///   - today: 今天业务日 `YYYYMMDD`。
    /// - Returns: 对应的扣费状态。
    static func classify(chargeDay: Int, today: Int) -> UserSubscriptionChargeState {
        if chargeDay < today { return .paid }
        if chargeDay == today { return .dueToday }
        return .pending
    }

    /// 状态短标签的本地化键。
    var titleKey: String {
        switch self {
        case .paid: "subscription.state.paid"
        case .dueToday: "subscription.state.due_today"
        case .pending: "subscription.state.pending"
        }
    }
}

/// 票据副券上的金额展示：主行统一按账本主货币，外币订阅在下方附原币价格。
struct UserSubscriptionTicketAmount: Equatable, Sendable {
    /// 折算为账本主货币后的精确金额，供月度合计累加。
    let ledgerAmount: Decimal

    /// 主货币格式化文本，例如「¥834.31」「¥102.00」。
    let primaryText: String

    /// 外币订阅的原币格式化文本，例如「$124.99」；主货币订阅为 `nil`。
    let secondaryForeignText: String?
}

/// 概览「全部订阅」票据上的状态标记。
enum UserSubscriptionRowBadge: Equatable, Sendable {
    /// 今天扣费，用账本红强调。
    case dueToday

    /// 本月或近期即将扣费，附距离今天的天数（`>= 1`）。
    case upcoming(daysUntil: Int)

    /// 本月已经扣过费且下一次扣费在下个月及以后，盖上带 `MM.dd` 日期的已扣圆章。
    case paidThisMonth(stampDateText: String)

    /// 仍在免费试用期内。
    case trial

    /// 不额外叠加角标（例如远期年付、已取消或已到期，由副行文字说明）。
    case none
}

/// 订阅列表里一张穿孔票据行的展示数据。
struct UserSubscriptionRowPresentation: Identifiable, Equatable {
    /// 订阅 UUID。
    let id: UUID

    /// 订阅名称。
    let title: String

    /// 分类图标。
    let symbolName: String

    /// 副券主金额（账本主货币）。
    let formattedAmount: String

    /// 外币订阅的原币金额小字，例如「$124.99」；普通订阅为 `nil`。
    let originalForeignAmountText: String?

    /// 副行文字：周期、下次扣费日和扣费渠道，或试用、取消的状态。
    let subtitle: String

    /// 票据上的状态标记（今天扣、几天后、本月已扣印章或试用中）。
    let badge: UserSubscriptionRowBadge

    /// 已取消或已到期，整张票据变淡。
    let isInactive: Bool

    /// 是否打开了自动记账（它管理的周期记账还在）。
    let hasAutoBookkeeping: Bool
}

/// 概览顶部「即将扣费」扇形卡叠中的一张竖版票据。
struct UserSubscriptionUpcomingItem: Identifiable, Equatable {
    /// 稳定标识（订阅 UUID 加扣费业务日）。
    let id: String

    /// 对应的订阅 UUID，点击卡片打开它的详情页。
    let subscriptionID: UUID

    /// 订阅名称。
    let title: String

    /// 分类 SF Symbols 图标。
    let symbolName: String

    /// 这一期的扣费业务日 `YYYYMMDD`。
    let chargeDay: Int

    /// 距离今天的天数，`0` 表示今天扣。
    let daysUntil: Int

    /// 顶部倒计时大标题，例如「今天扣」「6 天后」。
    let countdownTitle: String

    /// 顶部副标题，例如「12月10日 周四 · App Store」。
    let headerSubtitle: String

    /// 卡面上的短日期与星期，例如「12月10日 周四」。
    let cardDateText: String

    /// 是否为试用结束转正的首期扣费。
    let isTrialFirstCharge: Bool

    /// 主货币与可选原币金额。
    let amount: UserSubscriptionTicketAmount
}

/// 卡叠当前看着的那张卡片：记卡片本身，加订阅、删订阅、改扣费日以后还能找回来（见 `upcomingIndex(for:in:)`）。
struct UserSubscriptionUpcomingSelection: Equatable {
    /// 卡片标识（订阅 UUID 加扣费业务日）。
    let itemID: String

    /// 卡片对应的订阅；这张卡片没了时先找同一个订阅的其他卡片。
    let subscriptionID: UUID

    /// 卡片的扣费业务日 `YYYYMMDD`；订阅也没了时找这天及以后最近的一张。
    let chargeDay: Int

    /// 记下一张卡片。
    ///
    /// - Parameter item: 选中的卡片。
    init(item: UserSubscriptionUpcomingItem) {
        itemID = item.id
        subscriptionID = item.subscriptionID
        chargeDay = item.chargeDay
    }
}

/// 时间刻度尺上的一个日历日刻度（围绕当前选中卡片的扣费日左右展开）。
struct UserSubscriptionRulerTick: Identifiable, Equatable {
    /// 业务日 `YYYYMMDD`。
    let day: Int

    /// 日号文本，例如「10」。
    let label: String

    /// 是否为当前指针正对的中心刻度。
    let isCenter: Bool

    /// 这一天如果也有待展示的扣费卡片，记录第一张对应的下标，点击刻度可直接跳过去。
    let targetItemIndex: Int?

    var id: Int { day }
}

/// 某个自然月内实际发生扣费的三态（已扣 / 今天扣 / 待扣）汇总。
struct UserSubscriptionMonthSummaryPresentation: Equatable {
    /// 所在的自然年月。
    let month: HomeMonth

    /// 短月份标题，例如「12月」「Dec」。
    let shortMonthTitle: String

    /// 完整年月标题，例如「2026年12月」「December 2026」。
    let fullMonthTitle: String

    /// 当月全部扣费笔数（周付一个月记 4～5 笔）。
    let totalCount: Int

    /// 当月全部扣费折算主货币总额。
    let totalAmount: Decimal

    /// 已扣（`< today`）金额与笔数。
    let paidAmount: Decimal
    let paidCount: Int

    /// 今天扣（`== today`）金额与笔数。
    let dueTodayAmount: Decimal
    let dueTodayCount: Int

    /// 待扣（`> today`）金额与笔数。
    let pendingAmount: Decimal
    let pendingCount: Int
}

/// 概览底部收起来的「已结束」一组：取消后过了能用的日子的订阅，和取消后一共省下的钱。
struct UserSubscriptionEndedGroup: Equatable {
    /// 已结束的订阅行，顺序与列表一致。
    let rows: [UserSubscriptionRowPresentation]

    /// 取消后已省下的钱（主货币）；为 0 时标题不写这半句。
    let savedAmount: Decimal
}

/// 概览里的订阅票据：主列表和底部「已结束」一组。
struct UserSubscriptionOverviewSections: Equatable {
    /// 主列表：订阅中、试用中、还能用的已取消，以及来自更新版本的。
    let current: [UserSubscriptionRowPresentation]

    /// 已结束的一组；没有已结束的订阅时为 `nil`。
    let ended: UserSubscriptionEndedGroup?
}

/// 订阅页底部的常年折算合计和按分类饼图数据。
struct UserSubscriptionSummary: Equatable {
    /// 平均每月的花费：只算订阅中的，年付、季付、周付都折到每个月。
    let monthlyTotal: Decimal

    /// 一年的花费。
    let yearlyTotal: Decimal

    /// 按分类分的每月花费，饼图用；最多画出配色位数那么多类，其余合并。
    let breakdown: CategoryBreakdownPresentation

    /// 有花费的分类数；只有一类时不画饼图。
    let categoryCount: Int
}

/// 把订阅转换为概览卡叠、当月三态汇总、穿孔票据列表与常年分类饼图的展示数据。
enum UserSubscriptionListPresentation {
    /// 近期卡叠向前收集的天数窗口；窗口外若有更远的下次扣费也会保底纳入。
    private static let upcomingWindowDays = 35

    /// 近期卡叠里周付这类重复几期最多凑到的张数；每个订阅的下一期不受它限制，总会在卡叠里。
    private static let maxUpcomingItems = 12

    /// 票据上直接写出「X 天后」的天数上限。
    private static let countdownBadgeMaxDays = 14

    /// 概览顶部卡叠最少要几个在扣费（订阅中、试用中）的订阅才画：少于这个数时下面的票据一眼看得全，卡叠只是重复一遍。
    static let upcomingFanMinimumSubscriptions = 4

    /// 概览顶部要不要画近期扣费卡叠：在扣费的订阅至少 4 个时才画。
    ///
    /// - Parameters:
    ///   - subscriptions: 全部订阅。
    ///   - today: 今天的 `YYYYMMDD`。
    /// - Returns: 是否画卡叠。
    static func showsUpcomingFan(subscriptions: [UserSubscription], today: Int) -> Bool {
        subscriptions.filter { $0.phase(today: today).upcomingChargeDay != nil }.count >= upcomingFanMinimumSubscriptions
    }

    /// 把列表行分成概览主列表和底部「已结束」一组。
    ///
    /// 已取消并且过了能用的日子的（已到期）收进「已结束」；还能用的已取消订阅照旧留在主列表，写「可用至 …」。
    ///
    /// - Parameters:
    ///   - rows: `rows(...)` 排好序的全部列表行。
    ///   - subscriptions: 全部订阅。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - ledgerCurrencyCode: 账本币种，省下的钱按它算。
    ///   - latestRate: 查最新汇率：传入原币代码，返回 1 原币折合多少主货币。
    ///   - calendar: 把添加时间换成业务日用的日历。
    /// - Returns: 主列表和「已结束」一组。
    static func overviewSections(
        rows: [UserSubscriptionRowPresentation],
        subscriptions: [UserSubscription],
        today: Int,
        ledgerCurrencyCode: String,
        latestRate: (String) -> Decimal? = { _ in nil },
        calendar: Calendar
    ) -> UserSubscriptionOverviewSections {
        let ended = subscriptions.filter { $0.phase(today: today) == .expired }
        guard !ended.isEmpty else { return UserSubscriptionOverviewSections(current: rows, ended: nil) }
        let endedIDs = Set(ended.map(\.id))
        let totalSaved = ended.reduce(Decimal.zero) { total, subscription in
            total + savedAmount(
                for: subscription,
                today: today,
                ledgerCurrencyCode: ledgerCurrencyCode,
                latestRate: latestRate,
                calendar: calendar
            )
        }
        return UserSubscriptionOverviewSections(
            current: rows.filter { !endedIDs.contains($0.id) },
            ended: UserSubscriptionEndedGroup(
                rows: rows.filter { endedIDs.contains($0.id) },
                savedAmount: totalSaved
            )
        )
    }

    /// 一个已结束的订阅取消后省下的钱：从 `max(还能用到哪天, 添加那天)` 之后的第一期起，到今天为止（含今天）本该扣的次数，
    /// 乘以最后的价格，按主货币算（外币订阅按今天的汇率，和合计一样）。
    ///
    /// 用添加那天兜底：取消以后才记进来的订阅，只算记进来以后省下的。
    ///
    /// - Parameters:
    ///   - subscription: 订阅；不是已结束（已到期）的、周期不认识的为 0。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - ledgerCurrencyCode: 账本币种。
    ///   - latestRate: 查最新汇率：传入原币代码，返回 1 原币折合多少主货币。
    ///   - calendar: 把添加时间换成业务日用的日历。
    /// - Returns: 省下的钱，不取整，展示时再按币种格式化。
    static func savedAmount(
        for subscription: UserSubscription,
        today: Int,
        ledgerCurrencyCode: String,
        latestRate: (String) -> Decimal? = { _ in nil },
        calendar: Calendar
    ) -> Decimal {
        guard subscription.phase(today: today) == .expired,
              let accessEndDay = subscription.accessEndDay,
              let frequency = subscription.frequency
        else { return 0 }
        let createdDay = TransactionDay.encode(subscription.createdAt, calendar: calendar)
        let count = UserSubscriptionSchedule.chargeCount(
            after: max(accessEndDay, createdDay),
            through: today,
            anchorDay: subscription.anchorDay,
            frequency: frequency
        )
        guard count > 0 else { return 0 }
        return subscription.ledgerAmount(mainCurrencyCode: ledgerCurrencyCode, latestRate: latestRate) * Decimal(count)
    }

    /// 生成穿孔票据列表行：订阅中、试用中的按下一次扣费从近到远，其次是已取消的，已到期的放最后。
    ///
    /// - Parameters:
    ///   - subscriptions: 全部订阅。
    ///   - existingRuleIDs: 本地现有周期记账规则的 UUID，用来判断自动记账是否还在。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - ledgerCurrencyCode: 当前账本币种；主金额统一折算为该币种。
    ///   - latestRate: 查最新汇率：传入原币代码，返回 1 原币折合多少主货币。
    ///   - locale: 语言环境。
    ///   - calendar: 日历。
    /// - Returns: 排好序的票据列表行。
    static func rows(
        subscriptions: [UserSubscription],
        existingRuleIDs: Set<UUID>,
        today: Int,
        ledgerCurrencyCode: String,
        latestRate: (String) -> Decimal? = { _ in nil },
        locale: Locale,
        calendar: Calendar
    ) -> [UserSubscriptionRowPresentation] {
        let currentYear = today / 10_000
        let currentMonth = today / 100 % 100
        return sorted(subscriptions, today: today).map { subscription in
            let phase = subscription.phase(today: today)
            let ticketAmount = amountPresentation(
                for: subscription,
                ledgerCurrencyCode: ledgerCurrencyCode,
                latestRate: latestRate,
                locale: locale
            )
            let badge = rowBadge(
                for: subscription,
                phase: phase,
                today: today,
                currentYear: currentYear,
                currentMonth: currentMonth,
                calendar: calendar
            )
            return UserSubscriptionRowPresentation(
                id: subscription.id,
                title: subscription.name,
                symbolName: subscription.category.symbolName,
                formattedAmount: ticketAmount.primaryText,
                originalForeignAmountText: ticketAmount.secondaryForeignText,
                subtitle: subtitle(for: subscription, phase: phase, locale: locale, calendar: calendar),
                badge: badge,
                isInactive: phase.upcomingChargeDay == nil,
                hasAutoBookkeeping: subscription.recurringRuleID.map(existingRuleIDs.contains) ?? false
            )
        }
    }

    /// 生成概览顶部的「即将扣费」扇形卡叠数据，按扣费日从近到远排列。
    ///
    /// 收集未来 35 天内的全部扣费（周付会列出近期多期）。每条在扣或试用订阅的下一次扣费总在卡叠里，再远也不会被挤掉，
    /// 刚加的订阅因此一定看得到；之后的几期只用来把卡叠凑到 12 张，超出时先去掉最远的。
    /// 同一天扣的几张按添加先后排，后加的排在后面，已有的不挪位置。只有已取消或已到期订阅时返回空数组。
    ///
    /// - Parameters:
    ///   - subscriptions: 全部订阅。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - ledgerCurrencyCode: 当前账本主货币代码。
    ///   - latestRate: 最新汇率查询闭包。
    ///   - locale: 语言环境。
    ///   - calendar: 日历。
    /// - Returns: 按日期排好序的近期扣费卡片数组。
    static func upcomingItems(
        subscriptions: [UserSubscription],
        today: Int,
        ledgerCurrencyCode: String,
        latestRate: (String) -> Decimal? = { _ in nil },
        locale: Locale,
        calendar: Calendar
    ) -> [UserSubscriptionUpcomingItem] {
        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar, locale: locale)
        let todayDate = TransactionDay.date(from: today, calendar: gregorian, locale: locale)
        let windowEndDay: Int = {
            guard let todayDate,
                  let end = gregorian.date(byAdding: .day, value: upcomingWindowDays, to: todayDate)
            else { return today }
            return TransactionDay.encode(end, calendar: gregorian)
        }()

        var dateCache = TransactionDay.DateCache(calendar: gregorian, locale: locale)
        let dayWeekdayFormatter = BookkeepingDateFormatting.formatter(
            template: "MMMdEEE",
            locale: locale,
            calendar: gregorian
        )

        struct RawUpcoming {
            let subscription: UserSubscription
            let chargeDay: Int
            let isTrialFirstCharge: Bool
            /// 是不是这个订阅的下一次扣费（不是之后的重复几期）。
            let isNextCharge: Bool
        }

        var rawItems: [RawUpcoming] = []
        for subscription in subscriptions {
            let phase = subscription.phase(today: today)
            guard let firstChargeDay = phase.upcomingChargeDay,
                  let frequency = subscription.frequency
            else { continue }

            let isTrial = if case .trial = phase { true } else { false }
            let days = UserSubscriptionSchedule.chargeDays(
                from: firstChargeDay,
                count: 6,
                anchorDay: subscription.anchorDay,
                frequency: frequency
            )
            for (offset, day) in days.enumerated() {
                // 第一期总是保底纳入；后续几期只保留在近期窗口内的，避免周付把整组卡叠占满。
                if offset == 0 || day <= windowEndDay {
                    rawItems.append(
                        RawUpcoming(
                            subscription: subscription,
                            chargeDay: day,
                            isTrialFirstCharge: isTrial && offset == 0,
                            isNextCharge: offset == 0
                        )
                    )
                }
            }
        }

        // 卡叠是一条时间线：按扣费日从近到远；同一天的先加的在前，新加的排到同一天最后
        rawItems.sort { lhs, rhs in
            if lhs.chargeDay != rhs.chargeDay { return lhs.chargeDay < rhs.chargeDay }
            if lhs.subscription.createdAt != rhs.subscription.createdAt {
                return lhs.subscription.createdAt < rhs.subscription.createdAt
            }
            return lhs.subscription.id.uuidString < rhs.subscription.id.uuidString
        }

        // 每个订阅的下一期都留着；重复的几期从近到远补，补到 12 张为止
        var repeatSlots = max(0, maxUpcomingItems - rawItems.filter(\.isNextCharge).count)
        let keptItems = rawItems.filter { entry in
            if entry.isNextCharge { return true }
            guard repeatSlots > 0 else { return false }
            repeatSlots -= 1
            return true
        }

        return keptItems.map { entry in
            let daysUntil = max(0, UserSubscriptionSchedule.daysBetween(from: today, to: entry.chargeDay, calendar: gregorian))
            let countdownTitle: String
            if daysUntil == 0 {
                countdownTitle = AccountLocalization.string("subscription.state.due_today", locale: locale)
            } else {
                countdownTitle = String(
                    format: AccountLocalization.string("subscription.upcoming.in_days", locale: locale),
                    locale: locale,
                    daysUntil
                )
            }

            let dateText = dateCache.date(for: entry.chargeDay)
                .map { dayWeekdayFormatter.string(from: $0) }
                ?? stampDateText(for: entry.chargeDay)
            let channelTitle = AccountLocalization.string(entry.subscription.channel.titleKey, locale: locale)
            let headerParts = entry.isTrialFirstCharge
                ? [dateText, AccountLocalization.string("subscription.upcoming.trial_ends", locale: locale), channelTitle]
                : [dateText, channelTitle]

            return UserSubscriptionUpcomingItem(
                id: "\(entry.subscription.id.uuidString)-\(entry.chargeDay)",
                subscriptionID: entry.subscription.id,
                title: entry.subscription.name,
                symbolName: entry.subscription.category.symbolName,
                chargeDay: entry.chargeDay,
                daysUntil: daysUntil,
                countdownTitle: countdownTitle,
                headerSubtitle: headerParts.joined(separator: " · "),
                cardDateText: dateText,
                isTrialFirstCharge: entry.isTrialFirstCharge,
                amount: amountPresentation(
                    for: entry.subscription,
                    ledgerCurrencyCode: ledgerCurrencyCode,
                    latestRate: latestRate,
                    locale: locale
                )
            )
        }
    }

    /// 围绕当前选中卡片的扣费日生成左右各 `radius` 天的时间刻度尺数据。
    ///
    /// - Parameters:
    ///   - items: 全部近期扣费卡片。
    ///   - selectedIndex: 当前选中的卡片下标。
    ///   - radius: 中心刻度左右各展开几天，默认 4 天（共 9 个主刻度）。
    ///   - locale: 数字格式化语言环境。
    ///   - calendar: 日历。
    /// - Returns: 9 个连续日历日刻度；`items` 为空时返回空数组。
    static func rulerTicks(
        items: [UserSubscriptionUpcomingItem],
        selectedIndex: Int,
        radius: Int = 4,
        locale: Locale,
        calendar: Calendar
    ) -> [UserSubscriptionRulerTick] {
        guard !items.isEmpty else { return [] }
        let clampedIndex = min(max(selectedIndex, 0), items.count - 1)
        let centerDay = items[clampedIndex].chargeDay
        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar, locale: locale)
        guard let centerDate = TransactionDay.date(from: centerDay, calendar: gregorian, locale: locale) else {
            return []
        }

        // 同一天有多张卡片时，优先指向当前选中那张，其余天指向该天第一张卡片。
        var firstIndexByDay: [Int: Int] = [:]
        for (index, item) in items.enumerated() where firstIndexByDay[item.chargeDay] == nil {
            firstIndexByDay[item.chargeDay] = index
        }
        firstIndexByDay[centerDay] = clampedIndex

        return (-radius...radius).compactMap { offset in
            guard let date = gregorian.date(byAdding: .day, value: offset, to: centerDate) else { return nil }
            let encoded = TransactionDay.encode(date, calendar: gregorian)
            let dayNumber = encoded % 100
            return UserSubscriptionRulerTick(
                day: encoded,
                label: dayNumber.formatted(.number.locale(locale)),
                isCenter: offset == 0,
                targetItemIndex: firstIndexByDay[encoded]
            )
        }
    }

    /// 卡叠当前选中的是第几张：按记下的那张卡片找，而不是按原来的位置，前面插进或删掉卡片时不会悄悄换成别的。
    ///
    /// 找的顺序：同一张卡片 → 同一个订阅里离原来那天最近的一期（改了扣费日时跟着它走；一样近时取早的）
    /// → 原来那天及以后最近的一张 → 最后一张。
    /// 还没选过时是第一张。
    ///
    /// - Parameters:
    ///   - selection: 记下的选中卡片；还没选过时为 `nil`。
    ///   - items: 当前的近期扣费卡片。
    /// - Returns: 选中卡片的下标；没有卡片时为 0。
    static func upcomingIndex(
        for selection: UserSubscriptionUpcomingSelection?,
        in items: [UserSubscriptionUpcomingItem]
    ) -> Int {
        guard let selection, !items.isEmpty else { return 0 }
        if let exact = items.firstIndex(where: { $0.id == selection.itemID }) {
            return exact
        }
        let sameSubscription = items.indices.filter { items[$0].subscriptionID == selection.subscriptionID }
        if let nearest = nearestChargeIndex(among: sameSubscription, in: items, to: selection.chargeDay) {
            return nearest
        }
        if let next = sameSubscription.first(where: { items[$0].chargeDay >= selection.chargeDay }) ?? sameSubscription.first {
            return next
        }
        return items.firstIndex { $0.chargeDay >= selection.chargeDay } ?? items.count - 1
    }

    /// 在给定的几张卡片里找扣费日离 `day` 最近的一张（按自然日算，跨月跨年也对）；一样近时取早的。
    ///
    /// 改早扣费日后，同一订阅的下一期可能比原来那天早，只找「原来那天及以后」会跳到再往后一期。
    ///
    /// - Parameters:
    ///   - candidates: 候选卡片在 `items` 里的下标，按扣费日从早到晚排。
    ///   - items: 当前的近期扣费卡片。
    ///   - day: 原来选中那张的扣费业务日 `YYYYMMDD`。
    /// - Returns: 最近那张的下标；没有候选或有日期换算失败时为 `nil`，由调用方按旧规则兜底。
    private static func nearestChargeIndex(
        among candidates: [Int],
        in items: [UserSubscriptionUpcomingItem],
        to day: Int
    ) -> Int? {
        let calendar = Calendar(identifier: .gregorian)
        guard let target = TransactionDay.date(from: day, calendar: calendar) else { return nil }
        var nearest: (index: Int, distance: Int)?
        for index in candidates {
            guard let date = TransactionDay.date(from: items[index].chargeDay, calendar: calendar),
                  let days = calendar.dateComponents([.day], from: target, to: date).day
            else { return nil }
            let distance = abs(days)
            // 下标按日期从早到晚，严格小于才替换，一样近时保留早的
            if let current = nearest, current.distance <= distance { continue }
            nearest = (index, distance)
        }
        return nearest?.index
    }

    /// 新卡插进卡叠之前，卡叠先滑到哪一张：插进去以后紧挨在它后面的那张；插在最后时是原来的最后一张。
    ///
    /// 先滑到这里再让开、插进去，滑动的方向就说明了新卡比刚才看着的那张早还是晚。
    ///
    /// - Parameters:
    ///   - lead: 要插进去的新卡（同一次加了好几张时是最早的那张）。
    ///   - items: 插进去以后的全部卡片。
    ///   - previousItems: 插进去之前卡叠里的卡片。
    /// - Returns: 在 `previousItems` 里的下标；原来没有卡片时为 `nil`。
    static func upcomingInsertionSpot(
        for lead: UserSubscriptionUpcomingItem,
        in items: [UserSubscriptionUpcomingItem],
        previousItems: [UserSubscriptionUpcomingItem]
    ) -> Int? {
        guard !previousItems.isEmpty else { return nil }
        let previousIDs = Set(previousItems.map(\.id))
        if let leadIndex = items.firstIndex(where: { $0.id == lead.id }),
           let following = items[(leadIndex + 1)...].first(where: { previousIDs.contains($0.id) }),
           let spot = previousItems.firstIndex(where: { $0.id == following.id }) {
            return spot
        }
        return previousItems.count - 1
    }

    /// 计算某个自然月的实际扣费三态汇总（已扣 / 今天扣 / 待扣）。
    ///
    /// - Parameters:
    ///   - subscriptions: 全部订阅。
    ///   - month: 目标自然年月。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - ledgerCurrencyCode: 当前账本主货币代码。
    ///   - latestRate: 最新汇率查询闭包。
    ///   - locale: 语言环境。
    ///   - calendar: 日历。
    /// - Returns: 该月的已扣、今天扣、待扣金额与笔数汇总。
    static func monthSummary(
        subscriptions: [UserSubscription],
        month: HomeMonth,
        today: Int,
        ledgerCurrencyCode: String,
        latestRate: (String) -> Decimal? = { _ in nil },
        locale: Locale,
        calendar: Calendar
    ) -> UserSubscriptionMonthSummaryPresentation {
        var paidAmount: Decimal = .zero
        var paidCount = 0
        var dueTodayAmount: Decimal = .zero
        var dueTodayCount = 0
        var pendingAmount: Decimal = .zero
        var pendingCount = 0

        for subscription in subscriptions {
            let days = subscription.chargeDays(inYear: month.year, month: month.month, today: today)
            guard !days.isEmpty else { continue }
            let unitAmount = subscription.ledgerAmount(mainCurrencyCode: ledgerCurrencyCode, latestRate: latestRate)
            for day in days {
                switch UserSubscriptionChargeState.classify(chargeDay: day, today: today) {
                case .paid:
                    paidAmount += unitAmount
                    paidCount += 1
                case .dueToday:
                    dueTodayAmount += unitAmount
                    dueTodayCount += 1
                case .pending:
                    pendingAmount += unitAmount
                    pendingCount += 1
                }
            }
        }

        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar, locale: locale)
        let shortMonthTitle: String
        if let firstDate = month.firstDate(calendar: gregorian) {
            shortMonthTitle = BookkeepingDateFormatting.formatter(
                template: "MMM",
                locale: locale,
                calendar: gregorian
            ).string(from: firstDate)
        } else {
            shortMonthTitle = month.formatted(locale: locale, calendar: gregorian)
        }

        return UserSubscriptionMonthSummaryPresentation(
            month: month,
            shortMonthTitle: shortMonthTitle,
            fullMonthTitle: month.formatted(locale: locale, calendar: gregorian),
            totalCount: paidCount + dueTodayCount + pendingCount,
            totalAmount: paidAmount + dueTodayAmount + pendingAmount,
            paidAmount: paidAmount,
            paidCount: paidCount,
            dueTodayAmount: dueTodayAmount,
            dueTodayCount: dueTodayCount,
            pendingAmount: pendingAmount,
            pendingCount: pendingCount
        )
    }

    /// 构造单条订阅在票据副券上的主货币与可选原币金额展示。
    static func amountPresentation(
        for subscription: UserSubscription,
        ledgerCurrencyCode: String,
        latestRate: (String) -> Decimal?,
        locale: Locale
    ) -> UserSubscriptionTicketAmount {
        let ledgerValue = subscription.ledgerAmount(mainCurrencyCode: ledgerCurrencyCode, latestRate: latestRate)
        let foreign = subscription.foreignAmount.flatMap { $0.currencyCode == ledgerCurrencyCode ? nil : $0 }
        return UserSubscriptionTicketAmount(
            ledgerAmount: ledgerValue,
            primaryText: ledgerValue.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode),
            secondaryForeignText: foreign.map { ExchangeRateFormatting.originalAmountText($0, locale: locale) }
        )
    }

    /// 生成 `MM.dd` 形式的短印章日期文本，例如 `12.01`。
    static func stampDateText(for day: Int) -> String {
        String(format: "%02d.%02d", day / 100 % 100, day % 100)
    }

    /// 按列表顺序排列订阅。
    ///
    /// - Parameters:
    ///   - subscriptions: 要排序的订阅。
    ///   - today: 今天的 `YYYYMMDD`。
    /// - Returns: 排好序的订阅。
    static func sorted(_ subscriptions: [UserSubscription], today: Int) -> [UserSubscription] {
        let keyed = subscriptions.map { subscription in
            (subscription: subscription, key: sortKey(subscription.phase(today: today)))
        }
        return keyed.sorted { lhs, rhs in
            if lhs.key.rank != rhs.key.rank { return lhs.key.rank < rhs.key.rank }
            if lhs.key.day != rhs.key.day { return lhs.key.day < rhs.key.day }
            if lhs.subscription.name != rhs.subscription.name { return lhs.subscription.name < rhs.subscription.name }
            return lhs.subscription.id.uuidString < rhs.subscription.id.uuidString
        }
        .map(\.subscription)
    }

    /// 排序依据：先按状态分组，组内按日子从近到远。
    private static func sortKey(_ phase: UserSubscriptionPhase) -> (rank: Int, day: Int) {
        switch phase {
        case let .active(day): (rank: 0, day: day)
        case let .trial(day): (rank: 0, day: day)
        case let .cancelled(accessEndDay): (rank: 1, day: accessEndDay ?? Int.max)
        case .expired: (rank: 2, day: 0)
        case .unknown: (rank: 3, day: 0)
        }
    }

    /// 判断「全部订阅」里某一行票据应展示的状态标记或已扣圆章。
    private static func rowBadge(
        for subscription: UserSubscription,
        phase: UserSubscriptionPhase,
        today: Int,
        currentYear: Int,
        currentMonth: Int,
        calendar: Calendar
    ) -> UserSubscriptionRowBadge {
        switch phase {
        case .trial:
            return .trial
        case let .active(nextChargeDay):
            if nextChargeDay == today {
                return .dueToday
            }
            let daysUntil = UserSubscriptionSchedule.daysBetween(from: today, to: nextChargeDay, calendar: calendar)
            let isNextChargeInCurrentMonth = (nextChargeDay / 10_000 == currentYear)
                && (nextChargeDay / 100 % 100 == currentMonth)
            // 本月还有待扣的一期时优先提示倒计时，避免周付已扣过一期后漏看下半月待扣。
            if isNextChargeInCurrentMonth {
                return .upcoming(daysUntil: max(1, daysUntil))
            }
            let currentMonthPaidDay = subscription
                .chargeDays(inYear: currentYear, month: currentMonth, today: today)
                .last { $0 < today }
            if let currentMonthPaidDay {
                return .paidThisMonth(stampDateText: stampDateText(for: currentMonthPaidDay))
            }
            if daysUntil >= 1, daysUntil <= countdownBadgeMaxDays {
                return .upcoming(daysUntil: daysUntil)
            }
            return .none
        case .cancelled, .expired, .unknown:
            return .none
        }
    }

    /// 合计和饼图：只算订阅中的（试用中、已取消的不算），没有在扣费的订阅时为 `nil`。
    ///
    /// 外币订阅按今天的汇率折成主货币再加。
    ///
    /// - Parameters:
    ///   - subscriptions: 全部订阅。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - ledgerCurrencyCode: 当前账本币种，合计按它算。
    ///   - latestRate: 查最新汇率：传入原币代码，返回 1 原币折合多少主货币。
    ///   - locale: 合并项名称使用的语言环境。
    /// - Returns: 合计和饼图数据。
    static func summary(
        subscriptions: [UserSubscription],
        today: Int,
        ledgerCurrencyCode: String,
        latestRate: (String) -> Decimal? = { _ in nil },
        locale: Locale
    ) -> UserSubscriptionSummary? {
        var yearlyByCategory: [UserSubscriptionCategory: Decimal] = [:]
        for subscription in subscriptions where subscription.phase(today: today).isCharging {
            guard let frequency = subscription.frequency else { continue }
            yearlyByCategory[subscription.category, default: 0] += UserSubscriptionSchedule.yearlyAmount(
                subscription.ledgerAmount(mainCurrencyCode: ledgerCurrencyCode, latestRate: latestRate),
                frequency: frequency
            )
        }
        let yearlyTotal = yearlyByCategory.values.reduce(Decimal.zero, +)
        guard yearlyTotal > 0 else { return nil }

        let items = UserSubscriptionCategory.allCases.compactMap { category -> CategoryRankingItem? in
            guard let yearly = yearlyByCategory[category], yearly > 0 else { return nil }
            return CategoryRankingItem(
                id: category.rawValue,
                title: AccountLocalization.string(category.titleKey, locale: locale),
                symbolName: category.symbolName,
                amount: yearly / 12
            )
        }
        return UserSubscriptionSummary(
            monthlyTotal: yearlyTotal / 12,
            yearlyTotal: yearlyTotal,
            breakdown: CategoryBreakdownPresentation(
                items: items,
                locale: locale,
                maxSegments: ChartPalette.slotCount,
                remainingTitleKey: "chart.category.remaining"
            ),
            categoryCount: items.count
        )
    }

    /// 副行文字；语音结果里订阅那一行的说明也用它。
    static func subtitle(
        for subscription: UserSubscription,
        phase: UserSubscriptionPhase,
        locale: Locale,
        calendar: Calendar
    ) -> String {
        func text(_ key: String) -> String {
            AccountLocalization.string(key, locale: locale)
        }
        func day(_ value: Int) -> String {
            TransactionDay.date(from: value, calendar: calendar, locale: locale)
                .map { BookkeepingDateFormatting.shortDate($0, locale: locale, calendar: calendar) } ?? ""
        }
        let channel = text(subscription.channel.titleKey)
        let parts: [String]
        switch phase {
        case let .active(nextChargeDay):
            parts = [
                subscription.frequency.map { text($0.titleKey) },
                AccountLocalization.formatted("subscription.row.next_charge", value: day(nextChargeDay), locale: locale),
                channel,
            ].compactMap { $0 }
        case let .trial(endDay):
            parts = [
                AccountLocalization.formatted("subscription.row.trial_until", value: day(endDay), locale: locale),
                channel,
            ]
        case let .cancelled(accessEndDay):
            parts = [
                text("subscription.status.cancelled"),
                accessEndDay.map {
                    AccountLocalization.formatted("subscription.row.access_until", value: day($0), locale: locale)
                },
            ].compactMap { $0 }
        case .expired:
            parts = [text("subscription.row.expired")]
        case .unknown:
            parts = [channel]
        }
        return parts.joined(separator: " · ")
    }
}
