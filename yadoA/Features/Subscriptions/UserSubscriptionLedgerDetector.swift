import Foundation

/// 账本里的一笔支出，只留识别订阅要用的几项；识别算法不碰 SwiftData，方便单元测试。
nonisolated struct UserSubscriptionLedgerExpense: Equatable, Sendable {
    /// 记账日 `YYYYMMDD`。
    let day: Int

    /// 主货币金额。
    let amount: Decimal

    /// 按外币记的那笔的原币金额和汇率；按主货币记的为 `nil`。
    let foreign: ForeignAmount?

    /// 备注，按它把同一个服务的扣费归到一起。
    let note: String

    /// 记在哪个账户。
    let accountID: UUID

    /// 支出分类的键。
    let categoryKey: String?
}

/// 账本里找出来的一个疑似订阅：同一个备注、金额差不多、隔得很规律、最近还在扣。
nonisolated struct UserSubscriptionLedgerCandidate: Identifiable, Equatable, Sendable {
    /// 归组用的备注键；用户点「不是」时记下它，以后不再提。
    let key: String

    /// 订阅名称：最近一笔的备注去掉「12月」这类日期写法，最多 40 个字。
    let name: String

    /// 最近一笔的主货币金额；涨过价的按新价。
    let amount: Decimal

    /// 最近一笔按外币记时的原币金额和汇率；按主货币记的为 `nil`。
    let foreign: ForeignAmount?

    /// 涨价或降价前的每期金额，和 `foreign` 同一种货币（外币时是原币金额）；价格一直没变时为 `nil`。
    let previousAmount: Decimal?

    /// 新价格从哪一笔开始（`YYYYMMDD`）；价格一直没变时为 `nil`。
    let priceChangedDay: Int?

    /// 扣费周期。
    let frequency: RecurringFrequency

    /// 规律里连续记了几笔。
    let occurrenceCount: Int

    /// 最近一笔的记账日。
    let lastChargeDay: Int

    /// 按规律推出的下一次扣费，不早于今天、晚于最近一笔。
    let nextChargeDay: Int

    /// 最近一笔记在哪个账户；打开自动记账时预选它。
    let accountID: UUID

    /// 最近一笔的支出分类；打开自动记账时预选它。
    let categoryKey: String?

    /// 规律里最早的一笔的记账日；加成订阅时预填为开始订阅的日子。
    var firstChargeDay: Int? = nil

    var id: String { key }
}

/// 从账本里找疑似订阅：纯本机计算，不联网、不请求模型。
///
/// 做法就像翻账本找「每期都冒出来的那一笔」：按备注分堆，堆里间隔有规律（约每周、每月、每季、每年）、
/// 金额基本一样、最近一期没断的，算疑似订阅。规则见 `docs/rules/subscription-rules.md`「从账本里找」。
nonisolated enum UserSubscriptionLedgerDetector {
    /// 往前看多少天：按年扣的要看到前年同一期。
    static let lookbackDays = 800

    /// 最多给出几个候选，免得清单太长。
    static let maxCandidates = 10

    /// 这些分类的固定支出（房租、房贷、看病、学费）不算订阅。
    static let excludedCategoryKeys: Set<String> = [
        ExpenseCategory.housing.rawValue,
        ExpenseCategory.medical.rawValue,
        ExpenseCategory.education.rawValue,
    ]

    /// 归组时从备注里去掉的词：只描述扣费方式、不区分服务；长的在前，免得「自动续费」先被「续费」拆开。
    private static let fillerWords: [String] = [
        "连续包月", "连续包季", "连续包年", "連續包月", "連續包季", "連續包年",
        "自动续费", "自動續費", "自动扣费", "自動扣費",
        "会员费", "會員費", "订阅费", "訂閱費",
        "subscription", "membership", "renewal", "monthly", "annual", "yearly",
        "续费", "續費", "会员", "會員", "订阅", "訂閱", "扣费", "扣費",
        "月费", "月費", "季费", "季費", "年费", "年費",
        "包月", "包季", "包年", "月卡", "年卡", "vip",
    ]

    /// 「12月」「2026年」「3号」「第2期」这类日期、期数写法。
    private static let periodPattern = #"第?\d+\s*(年|月|日|号|號|期)份?"#

    /// 只用来数天数的 UTC 公历。
    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    // MARK: - 入口

    /// 找出疑似订阅。
    ///
    /// - Parameters:
    ///   - expenses: 支出流水；周期记账生成的那些由调用方先去掉。
    ///   - existingNames: 已有订阅的名称和在用的周期记账备注；对得上的不再提。
    ///   - dismissedKeys: 用户点过「不是」的备注键。
    ///   - today: 今天的 `YYYYMMDD`。
    /// - Returns: 按下一次扣费从近到远排好的候选，最多 `maxCandidates` 个。
    static func candidates(
        expenses: [UserSubscriptionLedgerExpense],
        existingNames: [String],
        dismissedKeys: Set<String>,
        today: Int
    ) -> [UserSubscriptionLedgerCandidate] {
        guard let todayOrdinal = ordinal(of: today) else { return [] }
        let earliestOrdinal = todayOrdinal - lookbackDays
        let existingKeys = existingNames.map(normalizedKey).filter { !$0.isEmpty }

        var groups: [String: [UserSubscriptionLedgerExpense]] = [:]
        // 记账日和备注在账本里大量重复，换算和归一化的结果按值缓存，每个只算一次
        var ordinalCache: [Int: Int] = [:]
        var keyCache: [String: String] = [:]
        for expense in expenses {
            guard expense.amount > 0, expense.day <= today else { continue }
            let cachedOrdinal = ordinalCache[expense.day] ?? ordinal(of: expense.day)
            ordinalCache[expense.day] = cachedOrdinal
            guard let dayOrdinal = cachedOrdinal, dayOrdinal >= earliestOrdinal,
                  !excludedCategoryKeys.contains(expense.categoryKey ?? "")
            else { continue }
            let key = keyCache[expense.note] ?? normalizedKey(expense.note)
            keyCache[expense.note] = key
            guard key.count >= 2, !dismissedKeys.contains(key) else { continue }
            groups[key, default: []].append(expense)
        }

        let found = groups.compactMap { key, items -> UserSubscriptionLedgerCandidate? in
            guard !matchesExisting(key, existingKeys: existingKeys) else { return nil }
            return candidate(key: key, expenses: items, today: today)
        }
        return Array(
            found.sorted { lhs, rhs in
                lhs.nextChargeDay != rhs.nextChargeDay ? lhs.nextChargeDay < rhs.nextChargeDay : lhs.name < rhs.name
            }
            .prefix(maxCandidates)
        )
    }

    // MARK: - 备注归组

    /// 备注的归组键：转小写、全角转半角，去掉日期写法、扣费方式的词、数字和标点，只留字母和汉字。
    ///
    /// 「Netflix」「netflix 会员」「Netflix12月」都归成 `netflix`。
    /// - Parameter note: 流水备注或订阅名称。
    /// - Returns: 归组键；只剩不到两个字时调用方不再识别。
    static func normalizedKey(_ note: String) -> String {
        var text = (note.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? note).lowercased()
        text = text.replacingOccurrences(of: periodPattern, with: "", options: .regularExpression)
        for word in fillerWords {
            text = text.replacingOccurrences(of: word, with: "")
        }
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        return String(String.UnicodeScalarView(letters))
    }

    /// 备注键和已有订阅、周期记账对得上：完全相同，或较短的一方有三个字以上且被另一方包含（「ChatGPT」和「ChatGPT Plus」）。
    private static func matchesExisting(_ key: String, existingKeys: [String]) -> Bool {
        existingKeys.contains { existing in
            if existing == key { return true }
            let (shorter, longer) = existing.count < key.count ? (existing, key) : (key, existing)
            return shorter.count >= 3 && longer.contains(shorter)
        }
    }

    /// 订阅名称：最近一笔的备注去掉日期写法、合并空白，最多 40 个字；去完是空的就用原备注。
    private static func displayName(from note: String) -> String {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed
            .replacingOccurrences(of: periodPattern, with: "", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        let name = cleaned.isEmpty ? trimmed : cleaned
        return String(name.prefix(LocalUserSubscriptionRepository.nameLengthLimit))
    }

    // MARK: - 一堆里找规律

    /// 识别一堆同备注的支出：先找周期，再看金额，最后看最近是不是还在扣。
    private static func candidate(
        key: String,
        expenses: [UserSubscriptionLedgerExpense],
        today: Int
    ) -> UserSubscriptionLedgerCandidate? {
        // 同一天记了两笔的只留一笔（多半是重复记账）
        var seenDays = Set<Int>()
        let items = expenses
            .sorted { $0.day < $1.day }
            .filter { seenDays.insert($0.day).inserted }
        guard items.count >= 2 else { return nil }

        // 只试常用的四种周期：每两个月、每半年这些在账本里样本太少，容易认错
        for frequency in UserSubscriptionSchedule.commonCycles {
            let periodic = trailingRun(items, frequency: frequency)
            guard periodic.count >= minimumOccurrences(frequency),
                  let priced = priceRun(periodic),
                  priced.run.count >= minimumOccurrences(frequency),
                  let last = priced.run.last,
                  isStillCharging(lastDay: last.day, frequency: frequency, today: today),
                  let nextChargeDay = nextChargeDay(after: priced.run, frequency: frequency, today: today)
            else { continue }
            return UserSubscriptionLedgerCandidate(
                key: key,
                name: displayName(from: last.note),
                amount: last.amount,
                foreign: last.foreign,
                previousAmount: priced.previousAmount,
                priceChangedDay: priced.priceChangedDay,
                frequency: frequency,
                occurrenceCount: priced.run.count,
                lastChargeDay: last.day,
                nextChargeDay: nextChargeDay,
                accountID: last.accountID,
                categoryKey: last.categoryKey,
                firstChargeDay: priced.run.first?.day
            )
        }
        return nil
    }

    /// 至少要连续记几笔才算有规律：按周的 4 笔，按月、按季的 3 笔，按年的 2 笔。
    static func minimumOccurrences(_ frequency: RecurringFrequency) -> Int {
        switch frequency {
        case .weekly: 4
        case .yearly: 2
        default: 3
        }
    }

    /// 允许比规律早晚几天：周付 1 天，月付 4 天，季付 6 天，年付 10 天。
    private static func toleranceDays(_ frequency: RecurringFrequency) -> Int {
        switch frequency {
        case .daily: 0
        case .weekly, .biweekly: 1
        case .monthly, .bimonthly: 4
        case .quarterly, .semiannually: 6
        case .yearly, .biennially, .triennially: 10
        }
    }

    /// 最近一笔之后过了多久就算停了：下一期应扣的日子再宽限几天（周 3 天，月 10 天，季 20 天，年 30 天）。
    private static func graceDays(_ frequency: RecurringFrequency) -> Int {
        switch frequency {
        case .daily: 1
        case .weekly, .biweekly: 3
        case .monthly, .bimonthly: 10
        case .quarterly, .semiannually: 20
        case .yearly, .biennially, .triennially: 30
        }
    }

    /// 从最近一笔往前，取间隔都合规律的那一段；中间漏记一期（隔了两个周期）只容忍一次。
    ///
    /// 退订过又重新订的，只看重新订之后的这一段。
    private static func trailingRun(
        _ items: [UserSubscriptionLedgerExpense],
        frequency: RecurringFrequency
    ) -> [UserSubscriptionLedgerExpense] {
        guard var index = items.indices.last else { return [] }
        var run = [items[index]]
        var hasSkippedPeriod = false
        while index > items.startIndex {
            let earlier = items[index - 1]
            guard let periods = periodsBetween(earlier.day, items[index].day, frequency: frequency) else { break }
            if periods == 2 {
                guard !hasSkippedPeriod else { break }
                hasSkippedPeriod = true
            }
            run.insert(earlier, at: 0)
            index -= 1
        }
        return run
    }

    /// 两笔之间隔了一个还是两个周期（允许早晚几天）；都不是时为 `nil`。
    private static func periodsBetween(_ earlier: Int, _ later: Int, frequency: RecurringFrequency) -> Int? {
        guard let laterOrdinal = ordinal(of: later) else { return nil }
        let tolerance = toleranceDays(frequency)
        var expected = earlier
        for periods in 1...2 {
            guard let next = RecurringSchedule.day(after: expected, frequency: frequency, anchorDay: earlier),
                  let expectedOrdinal = ordinal(of: next)
            else { return nil }
            if abs(laterOrdinal - expectedOrdinal) <= tolerance { return periods }
            expected = next
        }
        return nil
    }

    /// 只留金额对得上的那一段：货币要一致，价格最多变过一次，变化不超过一倍。
    ///
    /// 外币记的比原币金额（折成主货币的金额会随汇率浮动），其余比主货币金额。
    /// - Returns: 留下的一段，以及变价前的价格和变价那一笔的日子；最近一笔都对不上时为 `nil`。
    private static func priceRun(
        _ run: [UserSubscriptionLedgerExpense]
    ) -> (run: [UserSubscriptionLedgerExpense], previousAmount: Decimal?, priceChangedDay: Int?)? {
        guard let last = run.last else { return nil }
        let currency = last.foreign?.currencyCode
        let sameCurrency = Array(run.reversed().prefix { $0.foreign?.currencyCode == currency }.reversed())
        let prices = sameCurrency.map { $0.foreign?.amount ?? $0.amount }
        let changes = prices.indices.dropFirst().filter { prices[$0] != prices[$0 - 1] }
        guard let lastChange = changes.last else {
            return (sameCurrency, nil, nil)
        }
        // 变过不止一次的，只看最近两档价格
        let start = changes.count >= 2 ? changes[changes.count - 2] : sameCurrency.startIndex
        let oldPrice = prices[lastChange - 1]
        let newPrice = prices[lastChange]
        guard oldPrice > 0, newPrice * 2 >= oldPrice, newPrice <= oldPrice * 2 else {
            // 价格跳得太多，多半是不同的东西，只看新价格那一段
            return (Array(sameCurrency[lastChange...]), nil, nil)
        }
        return (Array(sameCurrency[start...]), oldPrice, sameCurrency[lastChange].day)
    }

    /// 最近一笔之后，下一期应扣的日子再宽限几天，今天还没过就算还在扣。
    private static func isStillCharging(lastDay: Int, frequency: RecurringFrequency, today: Int) -> Bool {
        guard let expected = RecurringSchedule.day(after: lastDay, frequency: frequency, anchorDay: lastDay),
              let expectedOrdinal = ordinal(of: expected),
              let todayOrdinal = ordinal(of: today)
        else { return false }
        return todayOrdinal <= expectedOrdinal + graceDays(frequency)
    }

    /// 按规律推出的下一次扣费：不早于今天，也一定晚于最近一笔。
    ///
    /// 按月、季、年扣的，日子取这几笔里最常见的那天（一样多时取最近一笔的），
    /// 这样偶尔晚一两天记的那笔不会把扣费日带偏；按周扣的就按最近一笔往后推。
    private static func nextChargeDay(
        after run: [UserSubscriptionLedgerExpense],
        frequency: RecurringFrequency,
        today: Int
    ) -> Int? {
        guard let last = run.last?.day,
              let dayAfterLast = RecurringSchedule.day(after: last, frequency: .daily, anchorDay: last)
        else { return nil }
        // 排期只取 anchorDay 的「日」：月底没有这天时按月末算，和订阅、周期记账的排期一样
        var scheduleAnchor = last
        var anchor = last
        if frequency != .weekly {
            let usualDay = mostCommonDayOfMonth(run.map(\.day), latest: last)
            scheduleAnchor = last / 100 * 100 + usualDay
            anchor = day(usualDay, inMonthOf: last)
        }
        // 这一期提前扣过了（最近一笔早于常见的那天），从下一期算起
        let start = anchor > last
            ? (RecurringSchedule.day(after: anchor, frequency: frequency, anchorDay: scheduleAnchor) ?? anchor)
            : anchor
        return RecurringSchedule.firstDay(
            onOrAfter: max(today, dayAfterLast),
            from: start,
            frequency: frequency,
            anchorDay: scheduleAnchor
        )
    }

    /// 这几笔里最常见的「几号」；一样多时取最近一笔的那天。
    private static func mostCommonDayOfMonth(_ days: [Int], latest: Int) -> Int {
        var counts: [Int: Int] = [:]
        for day in days { counts[day % 100, default: 0] += 1 }
        let latestDay = latest % 100
        let topCount = counts.values.max() ?? 0
        if counts[latestDay] == topCount { return latestDay }
        return counts.filter { $0.value == topCount }.keys.max() ?? latestDay
    }

    /// 某一天所在月份的第几号；这个月没有这天时取月末。
    ///
    /// - Parameters:
    ///   - dayOfMonth: 几号。
    ///   - day: 取它所在的年月，`YYYYMMDD`。
    private static func day(_ dayOfMonth: Int, inMonthOf day: Int) -> Int {
        let firstOfMonth = day / 100 * 100 + 1
        guard let date = TransactionDay.date(from: firstOfMonth, calendar: utcCalendar),
              let daysInMonth = utcCalendar.range(of: .day, in: .month, for: date)?.count
        else { return day }
        return day / 100 * 100 + min(dayOfMonth, daysInMonth)
    }

    /// `YYYYMMDD` 换成从 1970-01-01 起的天数，用来算两天隔了多久。
    private static func ordinal(of day: Int) -> Int? {
        guard let date = TransactionDay.date(from: day, calendar: utcCalendar) else { return nil }
        return Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
    }
}

/// 用户点过「不是」的疑似订阅，存在本机，以后不再提。
///
/// 只是这台设备上的提示偏好，不同步、不进备份；清空数据后留着也无妨。
struct UserSubscriptionLedgerDismissals {
    /// 存在 UserDefaults 里的键。
    static let storageKey = "subscription.ledgerSuggestions.dismissedKeys"

    /// 最多记多少个，超过时丢掉最早的。
    static let limit = 200

    /// 读写用的存储；测试传入隔离的实例。
    let defaults: UserDefaults

    /// 创建存储。
    ///
    /// - Parameter defaults: 读写用的存储，默认是标准的 UserDefaults。
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 点过「不是」的备注键。
    var keys: Set<String> {
        Set(defaults.stringArray(forKey: Self.storageKey) ?? [])
    }

    /// 记下用户点了「不是」。
    ///
    /// - Parameter key: 候选的备注键。
    func dismiss(_ key: String) {
        var stored = defaults.stringArray(forKey: Self.storageKey) ?? []
        guard !stored.contains(key) else { return }
        stored.append(key)
        defaults.set(Array(stored.suffix(Self.limit)), forKey: Self.storageKey)
    }
}

/// 在候选清单里看过的疑似订阅，存在本机：启动页「账本里像订阅」那一句只在有没看过的时才写，免得天天催。
///
/// 和「不是」一样只是这台设备上的提示偏好，不同步、不进备份；清空数据后留着也无妨。
struct UserSubscriptionLedgerSeenKeys {
    /// 存在 UserDefaults 里的键。
    static let storageKey = "subscription.ledgerSuggestions.seenKeys"

    /// 最多记多少个，超过时丢掉最早的。
    static let limit = UserSubscriptionLedgerDismissals.limit

    /// 读写用的存储；测试传入隔离的实例。
    let defaults: UserDefaults

    /// 创建存储。
    ///
    /// - Parameter defaults: 读写用的存储，默认是标准的 UserDefaults。
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 看过的备注键。
    var keys: Set<String> {
        Set(defaults.stringArray(forKey: Self.storageKey) ?? [])
    }

    /// 记下这几个在清单里看过了。
    ///
    /// - Parameter keys: 候选的备注键，按清单里的顺序。
    func markSeen(_ keys: [String]) {
        var stored = defaults.stringArray(forKey: Self.storageKey) ?? []
        var existing = Set(stored)
        let added = keys.filter { existing.insert($0).inserted }
        guard !added.isEmpty else { return }
        stored.append(contentsOf: added)
        defaults.set(Array(stored.suffix(Self.limit)), forKey: Self.storageKey)
    }
}
