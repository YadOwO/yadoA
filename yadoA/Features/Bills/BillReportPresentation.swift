import Foundation

/// 账单报告看的是哪一个月或哪一年。
///
/// 月度报告人人可看；年度报告是会员功能，入口处判断会员，页面本身不再拦。
enum BillReportScope: Hashable {
    /// 某个自然月的月度报告。
    case month(HomeMonth)

    /// 某个自然年的年度报告。
    case year(Int)

    /// 是否是年度报告。
    var isYear: Bool {
        if case .year = self { true } else { false }
    }

    /// 这一期第一天的业务日 `YYYYMMDD`（含）。
    var startDay: Int {
        switch self {
        case let .month(month): month.value * 100 + 1
        case let .year(year): year * 10_000 + 101
        }
    }

    /// 这一期最后一天的业务日 `YYYYMMDD`（含）。
    ///
    /// 月份一律写到 31 号：按整数区间查询时把不存在的日期也算进来，这类脏数据由投影的业务日校验排除，
    /// 与 `AccountTransaction.bookkeepingEntriesDescriptor(from:through:)` 的约定一致。
    var endDay: Int {
        switch self {
        case let .month(month): month.value * 100 + 31
        case let .year(year): year * 10_000 + 1231
        }
    }

    /// 上一期：上个月或上一年，报告拿它做对比。
    var previous: BillReportScope { shifted(by: -1) }

    /// 下一期：下个月或下一年。
    var next: BillReportScope { shifted(by: 1) }

    /// 业务日是否落在这一期里。
    ///
    /// - Parameter day: 业务日 `YYYYMMDD`。
    func contains(day: Int) -> Bool {
        (startDay...endDay).contains(day)
    }

    /// 分类明细页沿用的图表周期：月度报告看一个月，年度报告看一年。
    var chartPeriod: ChartPeriod {
        isYear ? .year : .month
    }

    /// 按自然月或自然年前后移动。
    ///
    /// - Parameter offset: 移动的期数，可为负数。
    /// - Returns: 移动后的周期；月份算不出来时（年份小于 1）停在原处。
    func shifted(by offset: Int) -> BillReportScope {
        switch self {
        case let .month(month):
            let index = month.year * 12 + month.month - 1 + offset
            guard let shifted = HomeMonth(year: index / 12, month: index % 12 + 1) else { return self }
            return .month(shifted)
        case let .year(year):
            return year + offset > 0 ? .year(year + offset) : self
        }
    }
}

/// 某一天花了多少，报告里「花得最多的一天」用。
struct BillReportDayAmount: Equatable {
    /// 业务日 `YYYYMMDD`。
    let day: Int

    /// 这一天的支出合计。
    let amount: Decimal
}

/// 报告里列出的一笔支出（「最大的几笔」）。
struct BillReportEntry: Identifiable, Equatable {
    /// 流水的 UUID，点开推入记账详情。
    let id: UUID

    /// 记在哪个账户上，页面据此写账户名称。
    let accountID: UUID

    /// 业务日 `YYYYMMDD`。
    let transactionDay: Int

    /// 正数金额。
    let amount: Decimal

    /// 分类名称；分享图只写分类，不写备注。
    let categoryTitle: String

    /// 主行、副行文字，与首页流水同一写法。
    let lines: BookkeepingEntryLines

    /// 分类图标。
    let symbolName: String
}

/// 记得最多的一个分类及其笔数。
struct BillReportFrequentCategory: Equatable {
    /// 分类排行项，只用它的名称与图标。
    let item: CategoryRankingItem

    /// 这一期里这个分类记了几笔。
    let count: Int
}

/// 这一期里由订阅自动记账生成的支出。
struct BillReportSubscriptionCharges: Equatable {
    /// 扣费合计。
    let amount: Decimal

    /// 涉及几个订阅（按周期记账规则去重）。
    let subscriptionCount: Int
}

/// 和上一期比，变化最大的一个支出分类。
struct BillReportCategoryChange: Equatable {
    /// 分类排行项，只用它的名称与图标；这一期没有、上一期有的分类也能写出名字。
    let item: CategoryRankingItem

    /// 这一期减上一期，正数是多花了。
    let delta: Decimal
}

/// 没过完的一期和上一期「同期」比：两边都只算到同一天，例如 12 月 1–13 日和 11 月 1–13 日。
struct BillReportSameTime: Equatable {
    /// 这一期到今天为止的收支（不含提前记的、今天之后的账）。
    let current: BillTotals

    /// 上一期到同一天为止的收支；上一期短一些时到它的最后一天。
    let previous: BillTotals
}

/// 月度报告里「花钱的节奏」：这个月和上个月逐日累计的支出。
struct BillReportPace: Equatable {
    /// 这个月每天结束时的累计支出，第 i 项是第 i+1 天；没过完的月份只到今天。
    let current: [Decimal]

    /// 上个月每天结束时的累计支出，整月。
    let previous: [Decimal]

    /// 这个月一共有几天，横轴画到这里。
    let daysInMonth: Int

    /// 没过完的月份照现在的速度估出来的月底累计；已经过完、刚开头两天或没花钱时为 `nil`。
    let projectedTotal: Decimal?

    /// 上个月有没有支出；没有时页面不写对比，只写累计。
    var hasPrevious: Bool {
        (previous.last ?? 0) > 0
    }

    /// 横轴最长画到第几天：两个月里较长的那个。
    var axisDays: Int {
        max(daysInMonth, previous.count)
    }

    /// 估算月底累计：去掉花得最多的一天（房租这类一次性大额），按剩下的日均推到月底。
    ///
    /// - Parameters:
    ///   - cumulative: 这个月到今天为止每天的累计支出。
    ///   - daysInMonth: 这个月一共几天。
    /// - Returns: 估出的月底累计；不足三天、已经到月底或没花钱时为 `nil`，免得一两天的数据推出离谱的数。
    static func projection(cumulative: [Decimal], daysInMonth: Int) -> Decimal? {
        let elapsed = cumulative.count
        guard elapsed >= 3, elapsed < daysInMonth, let spent = cumulative.last, spent > 0 else { return nil }
        let daily = cumulative.indices.map { index in
            cumulative[index] - (index > 0 ? cumulative[index - 1] : 0)
        }
        let biggest = daily.max() ?? 0
        return spent + (spent - biggest) / Decimal(elapsed - 1) * Decimal(daysInMonth - elapsed)
    }
}

/// 年度报告里一个月的收支。
struct BillReportMonth: Identifiable, Equatable {
    /// 自然年月。
    let month: HomeMonth

    /// 这个月的收支。
    let totals: BillTotals

    /// 是否是今天所在、还没过完的月份。
    let isInProgress: Bool

    /// 是否是今天之后的月份。
    let isFuture: Bool

    /// 稳定标识 `YYYYMM`。
    var id: Int { month.value }

    /// 已经过完的月份才参与月均和「最多、最省」的比较。
    var isCompleted: Bool { !isInProgress && !isFuture }
}

/// 年度报告的柱子看哪一项。
enum BillReportMetric: String, CaseIterable, Identifiable, Hashable {
    /// 支出。
    case expense
    /// 收入。
    case income
    /// 结余。
    case balance

    var id: String { rawValue }

    /// 选项标题，沿用账单页的收入、支出、结余文案。
    func title(locale: Locale) -> String {
        AccountLocalization.string("bill.\(rawValue)", locale: locale)
    }

    /// 一个月里这一项的金额；结余可能为负。
    func value(of totals: BillTotals) -> Decimal {
        switch self {
        case .expense: totals.expense
        case .income: totals.income
        case .balance: totals.balance
        }
    }
}

/// 月度、年度报告的纯展示投影：只认通过校验的收支，按业务日归到这一期和上一期。
///
/// 结论都由本机算出、不调用 AI：收支和上一期比、钱花在哪、钱从哪来、几个有意思的数、最大的几笔，
/// 月度多一条逐日累计（花钱的节奏），年度多一排 12 个月。
struct BillReportPresentation {
    /// 「最大的几笔」最多列几笔。
    static let largestExpenseLimit = 3

    /// 看的是哪一期。
    let scope: BillReportScope

    /// 这一期的收支。
    let totals: BillTotals

    /// 上一期的收支，用来对比。
    let previousTotals: BillTotals

    /// 这一期支出按分类的排行。
    let expenseRanking: [CategoryRankingItem]

    /// 这一期收入按分类的排行。
    let incomeRanking: [CategoryRankingItem]

    /// 上一期支出按分类的排行。
    let previousExpenseRanking: [CategoryRankingItem]

    /// 今天是否落在这一期里（还没过完）。
    let isInProgress: Bool

    /// 这一期是否还没开始（今天在它之前）；这时里面只有提前记的账。
    let isUpcoming: Bool

    /// 没过完的一期和上一期同期比；过完、还没开始的一期为 `nil`。
    let sameTime: BillReportSameTime?

    /// 日均按几天算：没过完的一期算到今天，还没开始的为 0，其余按整期天数。
    let elapsedDays: Int

    /// 这一期里有几天记过收支。
    let recordedDays: Int

    /// 支出最多的一天；没有支出时为 `nil`。
    let peakExpenseDay: BillReportDayAmount?

    /// 金额最大的几笔支出，从大到小。
    let largestExpenses: [BillReportEntry]

    /// 这一期的每一笔支出，分享图里一笔一颗豆；按日期排，次序稳定。
    let expenseBeans: [BillShareBean]

    /// 记得最多的支出分类；没有支出时为 `nil`。
    let mostFrequentExpense: BillReportFrequentCategory?

    /// 订阅自动记账的扣费；这一期没有时为 `nil`。
    let subscriptionCharges: BillReportSubscriptionCharges?

    /// 月度报告的逐日累计；年度报告、还没开始的月份、或两个月都没有支出时为 `nil`。
    let pace: BillReportPace?

    /// 年度报告的 12 个月；月度报告为空。
    let months: [BillReportMonth]

    /// 一笔已校验、已归到某一期的收支。
    private struct Entry {
        let id: UUID
        let accountID: UUID
        let day: Int
        let entryType: BookkeepingEntryType
        let amount: Decimal
        let categoryID: String
        let payload: AccountTransactionPayload
        let note: String?
        let recurringRuleID: UUID?
    }

    /// 生成报告。
    ///
    /// - Parameters:
    ///   - transactions: 至少覆盖这一期和上一期的收支；范围外的、余额调整、无效业务日和损坏载荷都会被排除。
    ///   - scope: 看哪一个月或哪一年。
    ///   - subscriptionRuleIDs: 订阅自动记账使用的周期记账规则，这些规则生成的支出算作订阅扣费。
    ///   - now: 判断这一期是否过完、日均按几天算。
    ///   - calendar: 提供时区的日历。
    ///   - locale: 分类名称使用的语言环境。
    ///   - catalog: 分类目录，含自定义分类。
    init(
        transactions: [AccountTransaction],
        scope: BillReportScope,
        subscriptionRuleIDs: Set<UUID> = [],
        now: Date = .now,
        calendar sourceCalendar: Calendar = .current,
        locale: Locale = .current,
        catalog: BookkeepingCategoryCatalog = .presets
    ) {
        let calendar = TransactionDay.gregorianCalendar(basedOn: sourceCalendar, locale: locale)
        let today = TransactionDay.encode(now, calendar: calendar)
        let previousScope = scope.previous
        var dayCache = TransactionDay.DateCache(calendar: calendar)

        var current: [Entry] = []
        var previous: [Entry] = []
        for transaction in transactions {
            let day = transaction.transactionDay
            let isCurrent = scope.contains(day: day)
            guard isCurrent || previousScope.contains(day: day),
                  dayCache.date(for: day) != nil,
                  let payload = try? transaction.validatedPayload(),
                  let bookkeeping = payload.bookkeepingAmount,
                  let categoryID = payload.categoryID
            else { continue }
            let entry = Entry(
                id: transaction.id,
                accountID: transaction.accountID,
                day: day,
                entryType: bookkeeping.entryType,
                amount: bookkeeping.amount,
                categoryID: categoryID,
                payload: payload,
                note: transaction.note,
                recurringRuleID: transaction.recurringRuleID
            )
            if isCurrent {
                current.append(entry)
            } else {
                previous.append(entry)
            }
        }

        let currentExpenses = current.filter { $0.entryType == .expense }
        let previousExpenses = previous.filter { $0.entryType == .expense }

        self.scope = scope
        self.totals = Self.totals(of: current)
        self.previousTotals = Self.totals(of: previous)
        self.expenseRanking = Self.ranking(of: currentExpenses, locale: locale, catalog: catalog)
        self.incomeRanking = Self.ranking(
            of: current.filter { $0.entryType == .income },
            locale: locale,
            catalog: catalog
        )
        self.previousExpenseRanking = Self.ranking(of: previousExpenses, locale: locale, catalog: catalog)

        let daysInPeriod = Self.dayCount(of: scope, calendar: calendar)
        let isInProgress = scope.contains(day: today)
        let isUpcoming = scope.startDay > today
        let elapsedDays = if isInProgress {
            Self.daysElapsed(in: scope, through: today, calendar: calendar, fallback: daysInPeriod)
        } else {
            isUpcoming ? 0 : daysInPeriod
        }
        self.isInProgress = isInProgress
        self.isUpcoming = isUpcoming
        self.elapsedDays = elapsedDays
        if isInProgress {
            // 业务日是 YYYYMMDD 整数，上一期第一天加上同样的偏移就是「同一天」：
            // 11 月 13 日、2025 年 12 月 13 日；上一期没有这一天（例如 2 月 31 日）时自然包含整个上一期
            let previousCutoff = previousScope.startDay + (today - scope.startDay)
            self.sameTime = BillReportSameTime(
                current: Self.totals(of: current.filter { $0.day <= today }),
                previous: Self.totals(of: previous.filter { $0.day <= previousCutoff })
            )
        } else {
            self.sameTime = nil
        }
        self.recordedDays = Set(current.map(\.day)).count

        let dailyExpense = Dictionary(grouping: currentExpenses, by: \.day)
            .mapValues { $0.reduce(Decimal.zero) { $0 + $1.amount } }
        self.peakExpenseDay = dailyExpense
            .max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }
            .map { BillReportDayAmount(day: $0.key, amount: $0.value) }

        self.largestExpenses = currentExpenses
            .sorted {
                if $0.amount != $1.amount { return $0.amount > $1.amount }
                if $0.day != $1.day { return $0.day > $1.day }
                return $0.id.uuidString < $1.id.uuidString
            }
            .prefix(Self.largestExpenseLimit)
            .compactMap { entry -> BillReportEntry? in
                guard let title = entry.payload.categoryTitle(locale: locale, catalog: catalog),
                      let symbolName = entry.payload.categorySymbolName(in: catalog)
                else { return nil }
                return BillReportEntry(
                    id: entry.id,
                    accountID: entry.accountID,
                    transactionDay: entry.day,
                    amount: entry.amount,
                    categoryTitle: title,
                    lines: BookkeepingEntryLines(note: entry.note, categoryTitle: title),
                    symbolName: symbolName
                )
            }

        self.expenseBeans = currentExpenses
            .sorted { $0.day == $1.day ? $0.id.uuidString < $1.id.uuidString : $0.day < $1.day }
            .map { BillShareBean(id: $0.id, amount: $0.amount.doubleValue) }

        self.mostFrequentExpense = Dictionary(grouping: currentExpenses, by: \.categoryID)
            .compactMap { categoryID, entries -> BillReportFrequentCategory? in
                guard let first = entries.first,
                      let item = CategoryRankingItem(
                        categoryID: categoryID,
                        payload: first.payload,
                        amount: entries.reduce(Decimal.zero) { $0 + $1.amount },
                        locale: locale,
                        catalog: catalog
                      )
                else { return nil }
                return BillReportFrequentCategory(item: item, count: entries.count)
            }
            .max {
                if $0.count != $1.count { return $0.count < $1.count }
                if $0.item.amount != $1.item.amount { return $0.item.amount < $1.item.amount }
                return $0.item.id > $1.item.id
            }

        let subscriptionEntries = currentExpenses.filter { entry in
            entry.recurringRuleID.map(subscriptionRuleIDs.contains) ?? false
        }
        self.subscriptionCharges = subscriptionEntries.isEmpty ? nil : BillReportSubscriptionCharges(
            amount: subscriptionEntries.reduce(Decimal.zero) { $0 + $1.amount },
            subscriptionCount: Set(subscriptionEntries.compactMap(\.recurringRuleID)).count
        )

        switch scope {
        case .month where isUpcoming:
            // 还没开始的月份只有提前记的账，没有「节奏」可画
            self.pace = nil
            self.months = []
        case .month:
            let previousDaily = Dictionary(grouping: previousExpenses, by: \.day)
                .mapValues { $0.reduce(Decimal.zero) { $0 + $1.amount } }
            let currentDays = isInProgress ? min(elapsedDays, daysInPeriod) : daysInPeriod
            let currentCumulative = Self.cumulative(dailyExpense, from: scope.startDay, days: currentDays)
            let previousCumulative = Self.cumulative(
                previousDaily,
                from: previousScope.startDay,
                days: Self.dayCount(of: previousScope, calendar: calendar)
            )
            let hasSpending = (currentCumulative.last ?? 0) > 0 || (previousCumulative.last ?? 0) > 0
            self.pace = hasSpending ? BillReportPace(
                current: currentCumulative,
                previous: previousCumulative,
                daysInMonth: daysInPeriod,
                projectedTotal: isInProgress
                    ? BillReportPace.projection(cumulative: currentCumulative, daysInMonth: daysInPeriod)
                    : nil
            ) : nil
            self.months = []
        case let .year(year):
            self.pace = nil
            let byMonth = Dictionary(grouping: current) { $0.day / 100 }
            let currentMonthValue = today / 100
            self.months = (1...12).compactMap { number in
                guard let month = HomeMonth(year: year, month: number) else { return nil }
                return BillReportMonth(
                    month: month,
                    totals: Self.totals(of: byMonth[month.value, default: []]),
                    isInProgress: month.value == currentMonthValue,
                    isFuture: month.value > currentMonthValue
                )
            }
        }
    }

    // MARK: - 派生结论

    /// 收入里存下的比例（结余 ÷ 收入）；没有收入时为 `nil`，结余为负时是负数。
    var savingsRate: Double? {
        guard totals.income > 0 else { return nil }
        return (totals.balance / totals.income).doubleValue
    }

    /// 这一期已经过完；只有过完的一期才和上一期整期比。
    var isCompleted: Bool {
        !isInProgress && !isUpcoming
    }

    /// 上一期有没有收支；没有时页面不写对比。
    var hasPrevious: Bool {
        previousTotals.transactionCount > 0
    }

    /// 日均支出：支出 ÷ `elapsedDays`。
    var dailyAverageExpense: Decimal {
        elapsedDays > 0 ? totals.expense / Decimal(elapsedDays) : 0
    }

    /// 和上一期比变化最大的支出分类；这一期没过完或还没开始、任一期没有支出时为 `nil`（半个月和整月比没有意义）。
    var biggestCategoryChange: BillReportCategoryChange? {
        guard isCompleted, totals.expense > 0, previousTotals.expense > 0 else { return nil }
        let currentByID = Dictionary(uniqueKeysWithValues: expenseRanking.map { ($0.id, $0) })
        let previousByID = Dictionary(uniqueKeysWithValues: previousExpenseRanking.map { ($0.id, $0) })
        return Set(currentByID.keys).union(previousByID.keys)
            .compactMap { id -> BillReportCategoryChange? in
                guard let item = currentByID[id] ?? previousByID[id] else { return nil }
                let delta = (currentByID[id]?.amount ?? 0) - (previousByID[id]?.amount ?? 0)
                return delta == 0 ? nil : BillReportCategoryChange(item: item, delta: delta)
            }
            .max {
                let lhs = abs($0.delta), rhs = abs($1.delta)
                return lhs == rhs ? $0.item.id > $1.item.id : lhs < rhs
            }
    }

    /// 已经过完、记过账的月份；年度报告的月均、最多、最省只看它们。
    var completedMonths: [BillReportMonth] {
        months.filter { $0.isCompleted && $0.totals.transactionCount > 0 }
    }

    /// 支出最多的月份；过完的月份不足两个时为 `nil`。
    var busiestMonth: BillReportMonth? {
        let months = completedMonths
        guard months.count >= 2 else { return nil }
        return months.max { $0.totals.expense == $1.totals.expense ? $0.id > $1.id : $0.totals.expense < $1.totals.expense }
    }

    /// 支出最少的月份；过完的月份不足两个、或与最多的是同一个月时为 `nil`。
    var leanestMonth: BillReportMonth? {
        let months = completedMonths
        guard months.count >= 2 else { return nil }
        let leanest = months.min { $0.totals.expense == $1.totals.expense ? $0.id < $1.id : $0.totals.expense < $1.totals.expense }
        return leanest?.id == busiestMonth?.id ? nil : leanest
    }

    /// 年度柱子的月均：过完、记过账的月份取平均；一个都没有时为 `nil`。
    ///
    /// - Parameter metric: 看支出、收入还是结余。
    func monthlyAverage(of metric: BillReportMetric) -> Decimal? {
        let months = completedMonths
        guard !months.isEmpty else { return nil }
        return months.reduce(Decimal.zero) { $0 + metric.value(of: $1.totals) } / Decimal(months.count)
    }

    /// 某个支出分类这一期比上一期变了多少（比例）；上一期没有这个分类时为 `nil`。
    ///
    /// - Parameter item: 这一期的分类排行项。
    func expenseChangeRatio(for item: CategoryRankingItem) -> Double? {
        guard let previous = previousExpenseRanking.first(where: { $0.id == item.id }) else { return nil }
        return Self.changeRatio(current: item.amount, previous: previous.amount)
    }

    /// 这一期比上一期变了多少（比例），例如 0.12 是多了 12%；上一期为零或负时为 `nil`。
    static func changeRatio(current: Decimal, previous: Decimal) -> Double? {
        guard previous > 0 else { return nil }
        return ((current - previous) / previous).doubleValue
    }

    // MARK: - 计算

    /// 一组收支的合计与笔数。
    private static func totals(of entries: [Entry]) -> BillTotals {
        entries.reduce(into: BillTotals()) { totals, entry in
            switch entry.entryType {
            case .income: totals.add(BillTotals(income: entry.amount, transactionCount: 1))
            case .expense: totals.add(BillTotals(expense: entry.amount, transactionCount: 1))
            }
        }
    }

    /// 按分类汇总并从大到小排好。
    private static func ranking(
        of entries: [Entry],
        locale: Locale,
        catalog: BookkeepingCategoryCatalog
    ) -> [CategoryRankingItem] {
        CategoryRankingItem.ranked(
            Dictionary(grouping: entries, by: \.categoryID).compactMap { categoryID, entries -> CategoryRankingItem? in
                guard let first = entries.first else { return nil }
                return CategoryRankingItem(
                    categoryID: categoryID,
                    payload: first.payload,
                    amount: entries.reduce(Decimal.zero) { $0 + $1.amount },
                    locale: locale,
                    catalog: catalog
                )
            }
        )
    }

    /// 逐日累计：第 i 项是从第一天到第 i+1 天的合计。
    ///
    /// - Parameters:
    ///   - daily: 业务日到当天合计的映射。
    ///   - startDay: 第一天的业务日；月内的业务日逐日加一。
    ///   - days: 累计到第几天。
    private static func cumulative(_ daily: [Int: Decimal], from startDay: Int, days: Int) -> [Decimal] {
        var running = Decimal.zero
        return (0..<max(days, 0)).map { offset in
            running += daily[startDay + offset, default: 0]
            return running
        }
    }

    /// 一期有几天：月份按当月天数，年份按当年天数。
    private static func dayCount(of scope: BillReportScope, calendar: Calendar) -> Int {
        let component: Calendar.Component = scope.isYear ? .year : .month
        guard let start = TransactionDay.date(from: scope.startDay, calendar: calendar),
              let range = calendar.range(of: .day, in: component, for: start)
        else { return scope.isYear ? 365 : 30 }
        return range.count
    }

    /// 从这一期第一天到今天（含）一共几天。
    private static func daysElapsed(
        in scope: BillReportScope,
        through today: Int,
        calendar: Calendar,
        fallback: Int
    ) -> Int {
        guard let start = TransactionDay.date(from: scope.startDay, calendar: calendar),
              let end = TransactionDay.date(from: today, calendar: calendar),
              let days = calendar.dateComponents([.day], from: start, to: end).day
        else { return fallback }
        return max(1, days + 1)
    }
}

extension CategoryRankingItem {
    /// 用一组同分类收支里的任意一笔解析名称和图标，生成排行项。图表、账单报告共用。
    ///
    /// - Parameters:
    ///   - categoryID: 含收支方向前缀的分类标识。
    ///   - payload: 这个分类里任意一笔已校验的载荷，名称和图标按它解析。
    ///   - amount: 这个分类的合计。
    ///   - locale: 分类名称使用的语言环境。
    ///   - catalog: 分类目录。
    init?(
        categoryID: String,
        payload: AccountTransactionPayload,
        amount: Decimal,
        locale: Locale,
        catalog: BookkeepingCategoryCatalog
    ) {
        guard let title = payload.categoryTitle(locale: locale, catalog: catalog),
              let symbolName = payload.categorySymbolName(in: catalog)
        else { return nil }
        self.init(id: categoryID, title: title, symbolName: symbolName, amount: amount)
    }

    /// 排行顺序：金额从大到小，金额相同按标识，结果稳定。
    static func ranked(_ items: [CategoryRankingItem]) -> [CategoryRankingItem] {
        items.sorted { $0.amount == $1.amount ? $0.id < $1.id : $0.amount > $1.amount }
    }
}
