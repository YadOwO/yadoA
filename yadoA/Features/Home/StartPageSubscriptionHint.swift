import Foundation

/// 启动页最上面要写的订阅扣费：订阅中的（或试用到期转正的）订阅 3 天内扣费、还没记进账本时才有。
///
/// 只在本机算，不联网；会员和非会员都有。规则见 `docs/rules/subscription-rules.md`「启动页的订阅提示」。
struct HomeSubscriptionCharge: Equatable {
    /// 哪天扣。
    enum Day: Equatable {
        /// 今天扣。
        case today

        /// 明天扣。
        case tomorrow

        /// 再过几天扣（2～3 天）。
        case inDays(Int)

        /// 按离今天几天换成哪天：0 是今天，1 是明天，其余是「N 天后」。
        ///
        /// - Parameter offset: 离今天几天。
        init(daysFromToday offset: Int) {
            switch offset {
            case 0: self = .today
            case 1: self = .tomorrow
            default: self = .inDays(offset)
            }
        }

        /// 今天或明天扣：最急的，排在像订阅的支出前面。
        var isTodayOrTomorrow: Bool {
            switch self {
            case .today, .tomorrow: true
            case .inDays: false
            }
        }
    }

    /// 往后看几天：今天之后 3 天内扣费的都算。App Store 的试用要在结束前至少 24 小时取消，3 天够处理。
    static let lookaheadDays = 3

    /// 收起过一条的当天往后看几天：只看今天和明天。
    static let quietLookaheadDays = 1

    /// 哪天扣：几天里都有要扣的，写最近的那天。
    let day: Day

    /// 点这一行打开的订阅：同一天有几个时是排在最前面的那个。
    let subscriptionID: UUID

    /// 排在最前面那个订阅的名称。
    let firstName: String

    /// 这一天要扣费的订阅个数。
    let count: Int

    /// 这一天合计扣多少，按主货币（外币订阅按今天的汇率，和订阅页一样）。
    let totalAmount: Decimal

    /// 这一天要扣的每个订阅各一个键，收起时记下来（`HomeHintDismissals`）。
    let keys: [String]

    /// 收起扣费时用的键：哪个订阅、哪天扣。换了一期或改了扣费日就是新的一条。
    ///
    /// - Parameters:
    ///   - subscriptionID: 哪个订阅。
    ///   - day: 哪天扣，`YYYYMMDD`。
    static func key(subscriptionID: UUID, day: Int) -> String {
        "\(subscriptionID.uuidString)|\(day)"
    }

    /// 算出要写的那一行扣费。
    ///
    /// 只看订阅中和试用中的：扣费日（试用中是试用结束日）在今天起 3 天内的算。打开了自动记账、
    /// 那条周期记账的下一期已经越过这一天的（这一期已经记进账本）不算，收起过的也不算。写最近有要扣的那一天。
    ///
    /// - Parameters:
    ///   - subscriptions: 全部订阅。
    ///   - rules: 全部周期记账，用来看自动记账是不是已经记过这一期。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - ledgerCurrencyCode: 账本币种。
    ///   - dismissedKeys: 收起过的扣费。
    ///   - isQuiet: 今天是不是已经收起过一条；是的话只看今天和明天。
    ///   - latestRate: 查最新汇率：传入原币代码，返回 1 原币折合多少主货币。
    /// - Returns: 要写的那一行；3 天内都没有要扣的时为 `nil`。
    static func make(
        subscriptions: [UserSubscription],
        rules: [RecurringRule],
        today: Int,
        ledgerCurrencyCode: String,
        dismissedKeys: Set<String> = [],
        isQuiet: Bool = false,
        latestRate: (String) -> Decimal? = { _ in nil }
    ) -> HomeSubscriptionCharge? {
        // 今天和之后几天，按离今天从近到远
        var windowDays = [today]
        for _ in 0..<(isQuiet ? quietLookaheadDays : lookaheadDays) {
            guard let last = windowDays.last,
                  let next = RecurringSchedule.day(after: last, frequency: .daily, anchorDay: last)
            else { return nil }
            windowDays.append(next)
        }
        let window = Set(windowDays)
        let nextDueDayByRule = Dictionary(rules.map { ($0.id, $0.nextDueDay) }, uniquingKeysWith: { first, _ in first })
        // 和订阅页同一个顺序，同一天的按名称排
        let candidates = UserSubscriptionListPresentation.sorted(subscriptions, today: today).compactMap { subscription -> (UserSubscription, Int)? in
            guard let chargeDay = subscription.phase(today: today).upcomingChargeDay,
                  window.contains(chargeDay),
                  !dismissedKeys.contains(key(subscriptionID: subscription.id, day: chargeDay))
            else { return nil }
            // 自动记账已经把这一期记进账本：规则的下一期已经越过这一天
            if let ruleID = subscription.recurringRuleID,
               let nextDueDay = nextDueDayByRule[ruleID],
               nextDueDay > chargeDay {
                return nil
            }
            return (subscription, chargeDay)
        }
        for (offset, chargeDay) in windowDays.enumerated() {
            let due = candidates.filter { $0.1 == chargeDay }.map { $0.0 }
            guard let first = due.first else { continue }
            let total = due.reduce(Decimal.zero) { sum, subscription in
                sum + subscription.ledgerAmount(mainCurrencyCode: ledgerCurrencyCode, latestRate: latestRate)
            }
            return HomeSubscriptionCharge(
                day: Day(daysFromToday: offset),
                subscriptionID: first.id,
                firstName: first.name,
                count: due.count,
                totalAmount: total,
                keys: due.map { key(subscriptionID: $0.id, day: chargeDay) }
            )
        }
        return nil
    }
}

/// 「账本里像订阅」那一句：账本里找到的疑似订阅（`UserSubscriptionLedgerDetector`）合起来怎么写。
struct StartPageSubscriptionLedgerHint: Equatable {
    /// 排在最前面（下次扣费最近）那个的名称。
    let firstName: String

    /// 一共几个疑似订阅。
    let count: Int

    /// 写在右边的金额，按账本币种：只有一个时是它每期的价格，几个时是折成每月的合计。
    let amount: Decimal

    /// 金额后面写的周期：只有一个时是它自己的周期，几个时是每月。
    let frequency: RecurringFrequency

    /// 金额是不是折成每月算出来的（读屏念「每月约」）。
    let isMonthlyEstimate: Bool

    /// 把疑似订阅合成一句。
    ///
    /// 只有一个时写它自己的价格和周期（「¥25/月」「¥298/年」）；几个时把每个折成每月再加起来（「¥70/月」）。
    /// 识别只给每周、每月、每季、每年四种周期，万一是别的周期也折成每月。
    ///
    /// - Parameter candidates: 账本里找出来的疑似订阅，按下一次扣费从近到远。
    /// - Returns: 要写的那一句；没有疑似订阅时为 `nil`。
    static func make(candidates: [UserSubscriptionLedgerCandidate]) -> StartPageSubscriptionLedgerHint? {
        guard let first = candidates.first else { return nil }
        if candidates.count == 1, UserSubscriptionSchedule.commonCycles.contains(first.frequency) {
            return StartPageSubscriptionLedgerHint(
                firstName: first.name,
                count: 1,
                amount: first.amount,
                frequency: first.frequency,
                isMonthlyEstimate: false
            )
        }
        let monthlyTotal = candidates.reduce(Decimal.zero) { sum, candidate in
            sum + UserSubscriptionSchedule.monthlyAmount(candidate.amount, frequency: candidate.frequency)
        }
        return StartPageSubscriptionLedgerHint(
            firstName: first.name,
            count: candidates.count,
            amount: monthlyTotal,
            frequency: .monthly,
            isMonthlyEstimate: true
        )
    }
}

/// 启动页（记账页或账户页，看用户选的启动页面）最上面安静的那一行，同时只写一句。
///
/// 按急不急排：今天、明天扣费 ＞ 账本里像订阅的支出 ＞ 2～3 天后扣费。像订阅的那句处理完就不再出现，
/// 所以排在「几天后扣费」前面。规则见 `docs/rules/subscription-rules.md`「启动页的订阅提示」。
enum StartPageSubscriptionHint: Equatable {
    /// 有订阅 3 天内扣费。
    case charge(HomeSubscriptionCharge)

    /// 账本里有像订阅的支出，点开是候选清单。
    case ledgerCandidates(StartPageSubscriptionLedgerHint)

    /// 按优先级挑出要写的那一句。
    ///
    /// 像订阅的支出只在有还没在清单里看过的时才写：点开看过一次或收起过就不再写，等账本里找到新的再写。
    /// 今天已经收起过一条的，只写今天、明天扣费。
    ///
    /// - Parameters:
    ///   - charge: 3 天内最近的扣费；没有时为 `nil`。
    ///   - ledgerCandidates: 账本里找出来的疑似订阅（点过「不是」、已经加成订阅的已经去掉）。
    ///   - seenKeys: 在候选清单里看过的备注键。
    ///   - isQuiet: 今天是不是已经收起过一条。
    /// - Returns: 要写的那一句；都没有时为 `nil`。
    static func make(
        charge: HomeSubscriptionCharge?,
        ledgerCandidates: [UserSubscriptionLedgerCandidate],
        seenKeys: Set<String>,
        isQuiet: Bool = false
    ) -> StartPageSubscriptionHint? {
        if let charge, charge.day.isTodayOrTomorrow {
            return .charge(charge)
        }
        guard !isQuiet else { return nil }
        if ledgerCandidates.contains(where: { !seenKeys.contains($0.key) }),
           let ledger = StartPageSubscriptionLedgerHint.make(candidates: ledgerCandidates) {
            return .ledgerCandidates(ledger)
        }
        return charge.map { .charge($0) }
    }

    /// 按本机的订阅、周期记账和账本里找到的疑似订阅，算出启动页要写的那一句。
    ///
    /// - Parameters:
    ///   - subscriptions: 全部订阅。
    ///   - rules: 全部周期记账。
    ///   - ledgerCandidates: 账本里找出来的疑似订阅。
    ///   - seenKeys: 在候选清单里看过的备注键。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - ledgerCurrencyCode: 账本币种。
    ///   - dismissedChargeKeys: 收起过的扣费。
    ///   - isQuiet: 今天是不是已经收起过一条。
    ///   - latestRate: 查最新汇率：传入原币代码，返回 1 原币折合多少主货币。
    /// - Returns: 要写的那一句；都没有时为 `nil`。
    static func make(
        subscriptions: [UserSubscription],
        rules: [RecurringRule],
        ledgerCandidates: [UserSubscriptionLedgerCandidate],
        seenKeys: Set<String>,
        today: Int,
        ledgerCurrencyCode: String,
        dismissedChargeKeys: Set<String> = [],
        isQuiet: Bool = false,
        latestRate: (String) -> Decimal? = { _ in nil }
    ) -> StartPageSubscriptionHint? {
        let charge = subscriptions.isEmpty ? nil : HomeSubscriptionCharge.make(
            subscriptions: subscriptions,
            rules: rules,
            today: today,
            ledgerCurrencyCode: ledgerCurrencyCode,
            dismissedKeys: dismissedChargeKeys,
            isQuiet: isQuiet,
            latestRate: latestRate
        )
        return make(charge: charge, ledgerCandidates: ledgerCandidates, seenKeys: seenKeys, isQuiet: isQuiet)
    }

    /// 点了「×」：把这一句收起，当天安静下来。扣费下一期再写，像订阅的等账本里找到新的再写。
    ///
    /// - Parameter today: 今天的 `YYYYMMDD`。
    func dismiss(today: Int) {
        switch self {
        case let .charge(charge):
            HomeHintDismissals.shared.dismiss(charge, today: today)
        case .ledgerCandidates:
            UserSubscriptionLedgerFindingsStore.shared.markAllSeen()
            HomeHintDismissals.shared.quiet(on: today)
        }
    }
}
