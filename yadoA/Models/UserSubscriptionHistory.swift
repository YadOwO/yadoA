import Foundation

// 订阅的「历史」：价格变化记录、按排期推算的过去扣费、累计已付。
// 只处理 `YYYYMMDD` 整数和金额，不碰 SwiftData 查询，方便单元测试；规则见 `docs/rules/subscription-rules.md`「详情页」。

/// 订阅的一期价格：金额和它的货币。外币订阅是原币，普通订阅是记录那时的账本币种。
nonisolated struct UserSubscriptionPrice: Equatable, Hashable, Sendable {
    /// 每期金额。
    let amount: Decimal

    /// 金额的 ISO 4217 货币代码。
    let currencyCode: String
}

/// 一次价格变化：从 `effectiveDay` 那一期起，每期从 `previousAmount` 变成 `amount`。
///
/// 只记同一种货币里的变化；换了币种不算涨价，不记。每条自带变化前后的价格，删掉其中一条不影响别的。
/// 存进订阅的 `priceHistoryData`（JSON），同步和备份里是 `BackupSubscription.priceHistory`；金额写成字符串，不经过浮点数。
nonisolated struct UserSubscriptionPriceChange: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// 新价格从哪一期起算的 `YYYYMMDD`：改价那天之后的第一次扣费（试用中是试用结束日）。
    let effectiveDay: Int

    /// 变化前的每期金额。
    let previousAmount: Decimal

    /// 变化后的每期金额。
    let amount: Decimal

    /// 两个金额的货币代码。
    let currencyCode: String

    /// 列表里区分每一条；同一天同一种变化不会有两条。
    var id: String {
        "\(effectiveDay)-\(currencyCode)-\(previousAmount)-\(amount)"
    }

    /// 是涨价还是降价。
    var isIncrease: Bool {
        amount > previousAmount
    }

    /// 两个金额都大于零、最多两位小数，日期有效，货币代码是三个大写字母，而且前后价格不一样。
    @MainActor
    var isValid: Bool {
        TransactionDay.isValid(effectiveDay)
            && previousAmount > 0
            && amount > 0
            && previousAmount != amount
            && AccountAmountParser.hasCNYPrecision(previousAmount)
            && AccountAmountParser.hasCNYPrecision(amount)
            && currencyCode.count == 3
            && currencyCode.allSatisfy { $0.isASCII && $0.isUppercase }
    }

    /// 稳定 JSON 键名。
    enum CodingKeys: String, CodingKey {
        case effectiveDay
        case previousAmount
        case amount
        case currencyCode
    }

    /// 创建一条价格变化。
    init(effectiveDay: Int, previousAmount: Decimal, amount: Decimal, currencyCode: String) {
        self.effectiveDay = effectiveDay
        self.previousAmount = previousAmount
        self.amount = amount
        self.currencyCode = currencyCode
    }

    /// 金额写成十进制字符串（`Decimal.description`），和备份里其他金额一样。
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(effectiveDay, forKey: .effectiveDay)
        try container.encode(previousAmount.description, forKey: .previousAmount)
        try container.encode(amount.description, forKey: .amount)
        try container.encode(currencyCode, forKey: .currencyCode)
    }

    /// 金额按 `en_US_POSIX` 解析；写法不对时抛出，由调用方丢掉这一条。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        effectiveDay = try container.decode(Int.self, forKey: .effectiveDay)
        let posix = Locale(identifier: "en_US_POSIX")
        let previousText = try container.decode(String.self, forKey: .previousAmount)
        let amountText = try container.decode(String.self, forKey: .amount)
        guard let previous = Decimal(string: previousText, locale: posix),
              let amount = Decimal(string: amountText, locale: posix)
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .amount,
                in: container,
                debugDescription: "价格变化的金额不是十进制数"
            )
        }
        previousAmount = previous
        self.amount = amount
        currencyCode = try container.decode(String.self, forKey: .currencyCode)
    }
}

/// 价格变化记录的读写和自动记录规则。
enum UserSubscriptionPriceHistory {
    /// 一条订阅最多留几条，超过时丢掉最早的。
    static let limit = 24

    /// 读出记录：按生效日从早到晚，不合法的丢掉。
    ///
    /// - Parameter data: 订阅里存的 JSON；为空时没有记录。
    /// - Returns: 排好序的记录。
    static func decode(_ data: Data?) -> [UserSubscriptionPriceChange] {
        guard let data, !data.isEmpty else { return [] }
        // 一条坏了不影响其他条：先按松散的 JSON 数组读，再逐条解码
        guard let items = try? JSONDecoder().decode([UserSubscriptionPriceChangeEntry].self, from: data) else { return [] }
        return normalized(items.compactMap(\.change))
    }

    /// 写成 JSON；没有记录时为 `nil`，订阅里这一列保持为空。
    ///
    /// - Parameter changes: 记录。
    /// - Returns: 按键排序的 JSON。
    static func encode(_ changes: [UserSubscriptionPriceChange]) -> Data? {
        let cleaned = normalized(changes)
        guard !cleaned.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(cleaned)
    }

    /// 只留合法的，去掉重复，按生效日排好，最多 `limit` 条。
    ///
    /// - Parameter changes: 记录。
    /// - Returns: 整理后的记录。
    static func normalized(_ changes: [UserSubscriptionPriceChange]) -> [UserSubscriptionPriceChange] {
        var seen = Set<UserSubscriptionPriceChange>()
        let unique = changes.filter { $0.isValid && seen.insert($0).inserted }
        let sorted = unique.enumerated()
            .sorted { lhs, rhs in
                lhs.element.effectiveDay != rhs.element.effectiveDay
                    ? lhs.element.effectiveDay < rhs.element.effectiveDay
                    : lhs.offset < rhs.offset
            }
            .map(\.element)
        return Array(sorted.suffix(limit))
    }

    /// 改了价格以后的记录：同一种货币、金额真的变了才记一条，从 `effectiveDay` 起算。
    ///
    /// 同一期里连着改了几次（比如先改错再改对）只留一条，前价取第一次改之前的；改回原价时这一条去掉。
    /// 换了货币（或者普通订阅换成外币）不记，免得把汇率差当成涨价。
    ///
    /// - Parameters:
    ///   - previous: 改之前的价格。
    ///   - new: 改之后的价格。
    ///   - effectiveDay: 新价格从哪一期起算。
    ///   - history: 原来的记录。
    /// - Returns: 新的记录；没变或不能比较时原样返回。
    static func recording(
        from previous: UserSubscriptionPrice,
        to new: UserSubscriptionPrice,
        effectiveDay: Int,
        into history: [UserSubscriptionPriceChange]
    ) -> [UserSubscriptionPriceChange] {
        guard previous.currencyCode == new.currencyCode,
              previous.amount != new.amount,
              previous.amount > 0,
              new.amount > 0
        else { return history }
        var result = history
        if let index = result.lastIndex(where: { change in
            change.effectiveDay == effectiveDay
                && change.currencyCode == new.currencyCode
                && change.amount == previous.amount
        }) {
            let original = result[index].previousAmount
            result.remove(at: index)
            if original != new.amount {
                result.append(
                    UserSubscriptionPriceChange(
                        effectiveDay: effectiveDay,
                        previousAmount: original,
                        amount: new.amount,
                        currencyCode: new.currencyCode
                    )
                )
            }
        } else {
            result.append(
                UserSubscriptionPriceChange(
                    effectiveDay: effectiveDay,
                    previousAmount: previous.amount,
                    amount: new.amount,
                    currencyCode: new.currencyCode
                )
            )
        }
        return normalized(result)
    }

    /// 某一期扣费时的价格：这一天之后最早生效的那条变化的前价；之后再没变过的就是现在的价格。
    ///
    /// - Parameters:
    ///   - day: 扣费日 `YYYYMMDD`。
    ///   - history: 按生效日排好的记录。
    ///   - current: 现在的价格。
    /// - Returns: 那一期的价格。
    static func price(
        on day: Int,
        history: [UserSubscriptionPriceChange],
        current: UserSubscriptionPrice
    ) -> UserSubscriptionPrice {
        guard let next = history.first(where: { $0.effectiveDay > day }) else { return current }
        return UserSubscriptionPrice(amount: next.previousAmount, currencyCode: next.currencyCode)
    }
}

/// 解码价格变化数组时的一项：这一条坏了是 `nil`，不连累整个数组。本机存的 JSON 和备份、同步内容都用它读。
nonisolated struct UserSubscriptionPriceChangeEntry: Decodable, Sendable {
    /// 解得出来的记录；坏的为 `nil`。
    let change: UserSubscriptionPriceChange?

    init(from decoder: Decoder) throws {
        change = try? UserSubscriptionPriceChange(from: decoder)
    }
}

extension UserSubscription {
    /// 价格变化记录，按生效日从早到晚；读写的是 `priceHistoryData` 里的 JSON。
    var priceHistory: [UserSubscriptionPriceChange] {
        get { UserSubscriptionPriceHistory.decode(priceHistoryData) }
        set { priceHistoryData = UserSubscriptionPriceHistory.encode(newValue) }
    }

    /// 现在每期的价格：外币订阅是原币价格，普通订阅是按账本币种记的金额。
    ///
    /// - Parameter ledgerCurrencyCode: 账本币种。
    /// - Returns: 价格。
    func currentPrice(ledgerCurrencyCode: String) -> UserSubscriptionPrice {
        if let foreign = foreignAmount {
            return UserSubscriptionPrice(amount: foreign.amount, currencyCode: foreign.currencyCode)
        }
        return UserSubscriptionPrice(amount: amount, currencyCode: ledgerCurrencyCode)
    }

    /// 某个价格折成主货币是多少：同币种直接用；外币按最新汇率，查不到时用订阅保存时的汇率，再不行按现在的主货币金额。
    ///
    /// - Parameters:
    ///   - price: 要折算的价格。
    ///   - ledgerCurrencyCode: 主货币代码。
    ///   - latestRate: 查最新汇率：传入原币代码，返回 1 原币折合多少主货币。
    /// - Returns: 主货币金额。
    func ledgerValue(
        of price: UserSubscriptionPrice,
        ledgerCurrencyCode: String,
        latestRate: (String) -> Decimal?
    ) -> Decimal {
        if price.currencyCode == ledgerCurrencyCode { return price.amount }
        let savedRate = foreignAmount.flatMap { $0.currencyCode == price.currencyCode ? $0.rate : nil }
        guard let rate = latestRate(price.currencyCode) ?? savedRate else {
            return ledgerAmount(mainCurrencyCode: ledgerCurrencyCode, latestRate: latestRate)
        }
        let converted = ForeignAmount.converting(price.amount, rate: rate, into: ledgerCurrencyCode)
        return converted > 0 ? converted : ledgerAmount(mainCurrencyCode: ledgerCurrencyCode, latestRate: latestRate)
    }
}

/// 自动记账真正记下的一期：周期记账规则生成的一笔支出。
struct UserSubscriptionPostedCharge: Equatable, Sendable {
    /// 流水 UUID。
    let id: UUID

    /// 记账日 `YYYYMMDD`。
    let day: Int

    /// 主货币金额。
    let amount: Decimal

    /// 按外币记时的原币金额；普通记录为 `nil`。
    let foreign: ForeignAmount?
}

/// 扣费记录里的一期。
struct UserSubscriptionChargeRecord: Identifiable, Equatable, Sendable {
    /// 稳定标识：真实流水用流水 UUID，推算的用日期。
    let id: String

    /// 扣费日 `YYYYMMDD`。
    let day: Int

    /// 折成主货币的金额。
    let ledgerAmount: Decimal

    /// 这一期的价格；和主货币不同时在金额下面写原币。
    let price: UserSubscriptionPrice

    /// 是不是按排期推算的（没开自动记账，或者打开自动记账以前的几期）。
    let isEstimated: Bool
}

/// 详情页的扣费记录和累计已付。
struct UserSubscriptionPaymentSummary: Equatable, Sendable {
    /// 扣费记录，最近的在前。
    let records: [UserSubscriptionChargeRecord]

    /// 累计已付，折成主货币。
    let total: Decimal

    /// 里面有没有推算的部分；有就在金额前写「约」。
    let isEstimated: Bool

    /// 没填开始日，从记账以来（`createdAt`）算起；写「记账以来」。
    let isSinceRecording: Bool

    /// 推算到没推完就停了（超过 `UserSubscriptionChargeHistory.maxRecords`）。
    let isTruncated: Bool
}

/// 按排期推算过去的扣费，合上自动记账真正记下的流水，算出扣费记录和累计已付。
enum UserSubscriptionChargeHistory {
    /// 最多推算多少期，免得每周扣、开始日又填得很早时列表太长。
    static let maxRecords = 600

    /// 某段日子里按排期应该扣费的日子，从早到晚。
    ///
    /// 和月历一样从 `anchorDay` 往前、往后推：订阅中、已取消的，起始日之前按同一周期往回推；
    /// 试用中的 `anchorDay` 是试用结束日，那天之前是试用期，不算扣费。
    /// 曾经是试用的订阅带着 `trialEndDay`：这一天之前的日子（试用期）一律跳过。
    ///
    /// - Parameters:
    ///   - anchorDay: 排期起始的扣费日。
    ///   - frequency: 扣费周期。
    ///   - status: 订阅状态。
    ///   - from: 最早算到哪天（含）。
    ///   - through: 最晚算到哪天（含）。
    ///   - limit: 最多几期，超过时保留最近的。
    ///   - trialEndDay: 试用结束日 `YYYYMMDD`；没试用过或老数据为空。
    /// - Returns: 扣费日。
    static func scheduledDays(
        anchorDay: Int,
        frequency: RecurringFrequency,
        status: UserSubscriptionStatus,
        from: Int,
        through: Int,
        limit: Int = maxRecords,
        trialEndDay: Int? = nil
    ) -> [Int] {
        guard from <= through, TransactionDay.isValid(anchorDay), limit > 0 else { return [] }
        // 无效的试用结束日当作没有，别把全部排期都跳过去
        let trialBound = trialEndDay.flatMap { TransactionDay.isValid($0) ? $0 : nil }
        let lowerBound = max(from, trialBound ?? Int.min)
        var days: [Int] = []
        if status != .trial {
            var backward: [Int] = []
            var cursor = anchorDay
            while let previous = RecurringSchedule.day(before: cursor, frequency: frequency, anchorDay: anchorDay),
                  previous < cursor,
                  previous >= lowerBound {
                if previous <= through {
                    backward.append(previous)
                    if backward.count >= limit { break }
                }
                cursor = previous
            }
            days = backward.reversed()
        }
        let start = max(status == .trial ? max(from, anchorDay) : from, trialBound ?? Int.min)
        var current = RecurringSchedule.firstDay(
            onOrAfter: max(start, anchorDay),
            from: anchorDay,
            frequency: frequency,
            anchorDay: anchorDay
        )
        while current <= through {
            if current >= start {
                days.append(current)
            }
            guard let next = RecurringSchedule.day(after: current, frequency: frequency, anchorDay: anchorDay),
                  next > current
            else { break }
            current = next
            if days.count > limit * 2 { break }
        }
        return Array(days.suffix(limit))
    }

    /// 扣费记录要算到哪天：已取消、到期的算到还能用的最后一天（没填就算到最后一次修改那天），其余算到今天。
    ///
    /// 结果最晚是今天，因为今天以后的几期还没扣，不算已付；累计已付和扣费记录用它。「订了多久」要算到能用的最后一天，用 `durationEndDay`。
    ///
    /// - Parameters:
    ///   - subscription: 订阅。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - calendar: 换算修改时间用的日历。
    /// - Returns: `YYYYMMDD`。
    static func endDay(for subscription: UserSubscription, today: Int, calendar: Calendar) -> Int {
        guard subscription.status == .cancelled else { return today }
        let end = subscription.accessEndDay ?? TransactionDay.encode(subscription.updatedAt, calendar: calendar)
        return min(today, end)
    }

    /// 「订了多久」要算到哪天：已取消的算到还能用的最后一天（没填就算到最后一次修改那天），不截到今天；其余算到今天。
    ///
    /// - Parameters:
    ///   - subscription: 订阅。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - calendar: 换算修改时间用的日历。
    /// - Returns: `YYYYMMDD`。
    static func durationEndDay(for subscription: UserSubscription, today: Int, calendar: Calendar) -> Int {
        guard subscription.status == .cancelled else { return today }
        return subscription.accessEndDay ?? TransactionDay.encode(subscription.updatedAt, calendar: calendar)
    }

    /// 扣费记录和累计已付。
    ///
    /// - 开着自动记账（规则还在）：记下的每一笔都算，是真实的；开始日（没填就是记账以来）到第一笔之前的几期按排期推算补上。
    /// - 没开：从开始日推算到今天；没填开始日就从记账以来（`createdAt`）算，标「记账以来」。
    /// - 推算的每期按价格变化取当时的价格，折成主货币；试用期不算。
    ///
    /// - Parameters:
    ///   - subscription: 订阅。
    ///   - postedCharges: 它的周期记账记下的流水；没开自动记账时传空。
    ///   - hasAutoBookkeeping: 是否开着自动记账（规则还在）。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - ledgerCurrencyCode: 主货币代码。
    ///   - latestRate: 查最新汇率。
    ///   - calendar: 换算创建、修改时间用的日历。
    /// - Returns: 扣费记录和累计已付。
    static func summary(
        for subscription: UserSubscription,
        postedCharges: [UserSubscriptionPostedCharge],
        hasAutoBookkeeping: Bool,
        today: Int,
        ledgerCurrencyCode: String,
        latestRate: (String) -> Decimal?,
        calendar: Calendar
    ) -> UserSubscriptionPaymentSummary {
        let startDay = subscription.startDay
        let fromDay = startDay ?? TransactionDay.encode(subscription.createdAt, calendar: calendar)
        let endDay = endDay(for: subscription, today: today, calendar: calendar)
        let current = subscription.currentPrice(ledgerCurrencyCode: ledgerCurrencyCode)

        var records: [UserSubscriptionChargeRecord] = []
        let real = hasAutoBookkeeping ? postedCharges.filter { $0.day <= today } : []
        for charge in real {
            let price = charge.foreign.map { UserSubscriptionPrice(amount: $0.amount, currencyCode: $0.currencyCode) }
                ?? UserSubscriptionPrice(amount: charge.amount, currencyCode: ledgerCurrencyCode)
            records.append(
                UserSubscriptionChargeRecord(
                    id: charge.id.uuidString,
                    day: charge.day,
                    ledgerAmount: charge.amount,
                    price: price,
                    isEstimated: false
                )
            )
        }

        // 推算的部分：开着自动记账时只补第一笔真实流水之前的
        var isTruncated = false
        if let frequency = subscription.frequency, let status = subscription.status {
            let estimateEnd = real.map(\.day).min().map { min(endDay, $0 - 1) } ?? endDay
            let days = scheduledDays(
                anchorDay: subscription.anchorDay,
                frequency: frequency,
                status: status,
                from: fromDay,
                through: estimateEnd,
                limit: maxRecords + 1,
                trialEndDay: subscription.trialEndDay
            )
            isTruncated = days.count > maxRecords
            let history = subscription.priceHistory
            for day in days.suffix(maxRecords) {
                let price = UserSubscriptionPriceHistory.price(on: day, history: history, current: current)
                records.append(
                    UserSubscriptionChargeRecord(
                        id: "estimated-\(day)",
                        day: day,
                        ledgerAmount: subscription.ledgerValue(
                            of: price,
                            ledgerCurrencyCode: ledgerCurrencyCode,
                            latestRate: latestRate
                        ),
                        price: price,
                        isEstimated: true
                    )
                )
            }
        }

        records.sort { lhs, rhs in
            lhs.day != rhs.day ? lhs.day > rhs.day : lhs.id < rhs.id
        }
        return UserSubscriptionPaymentSummary(
            records: records,
            total: records.reduce(Decimal.zero) { $0 + $1.ledgerAmount },
            isEstimated: records.contains { $0.isEstimated },
            isSinceRecording: startDay == nil,
            isTruncated: isTruncated
        )
    }

    /// 从开始日到今天（已取消的到能用的最后一天）订了多久，按年、月、日拆开。
    ///
    /// - Parameters:
    ///   - startDay: 开始日 `YYYYMMDD`。
    ///   - endDay: 结束日 `YYYYMMDD`。
    ///   - calendar: 公历运算用的日历。
    /// - Returns: 年、月、日；开始日晚于结束日或日期无效时三项都是 0。
    static func duration(from startDay: Int, to endDay: Int, calendar: Calendar) -> DateComponents {
        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar)
        guard startDay <= endDay,
              let start = TransactionDay.date(from: startDay, calendar: gregorian),
              let end = TransactionDay.date(from: endDay, calendar: gregorian)
        else { return DateComponents(year: 0, month: 0, day: 0) }
        return gregorian.dateComponents([.year, .month, .day], from: start, to: end)
    }
}
