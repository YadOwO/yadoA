import Foundation

/// 总预算在这个月的进度：花了多少、还能花多少、今天还能花多少。首页汇总框和预算页共用。
struct BudgetMonthStatus: Equatable {
    /// 正在算的月份，一定是今天所在的月份。
    let month: HomeMonth

    /// 每月总预算。
    let budget: Decimal

    /// 这个月已经记的支出，和首页「支出」同一个数；提前记在后面几天的也算花掉了。
    let spent: Decimal

    /// 其中记在今天的支出，不含提前记在后面几天的。
    let todaySpent: Decimal

    /// 今天是几号。
    let today: Int

    /// 这个月一共几天。
    let dayCount: Int

    /// 至少记到几号才估「照这个速度几号花完」：月初一笔大的就会把速度算得很吓人。
    private static let firstForecastDay = 5

    /// 还剩多少；花超了是负数。
    var remaining: Decimal { budget - spent }

    /// 是否花超了。
    var isOver: Bool { remaining < 0 }

    /// 到月底还有几天，今天也算。
    var daysLeft: Int { max(dayCount - today + 1, 1) }

    /// 花掉的比例；花超了大于 1。
    var spentFraction: Double { Self.fraction(spent, of: budget) }

    /// 今天在这个月里的位置，最后一天是 1。
    var dayFraction: Double { Double(today) / Double(max(dayCount, 1)) }

    /// 今天，`YYYYMMDD`。
    var dayValue: Int { month.value * 100 + today }

    /// 落到今天是多少，和小组件同一份算法。
    var todayBudget: BudgetToday {
        BudgetToday(budget: budget, spent: spent, todaySpent: todaySpent, today: today, dayCount: dayCount)
    }

    /// 剩下的钱平均到每天约多少，预算页往下拉豆子试花时比较用；今天还能花多少看 `todayBudget`。
    ///
    /// - Parameter extra: 假设今天再花掉多少。
    /// - Returns: 平均到每天的金额，不会是负数。
    func dailyAllowance(afterSpending extra: Decimal = 0) -> Decimal {
        max(remaining - extra, 0) / Decimal(daysLeft)
    }

    /// 照这个月到今天的速度，几号会花完；撑得到月底、已经花超、或月初还估不准时为 `nil`。
    var runsOutDay: Int? {
        guard today >= Self.firstForecastDay, remaining > 0, spent > 0 else { return nil }
        let pace = Self.double(spent) / Double(today)
        let day = Double(today) + Self.double(remaining) / pace
        guard day < Double(dayCount) - 0.8 else { return nil }
        return min(Int(day.rounded(.up)), dayCount)
    }

    /// 首页要画的预算进度。
    ///
    /// - Parameters:
    ///   - budget: 每月总预算；没设时为 `nil`。
    ///   - month: 首页正在看的月份。
    ///   - spent: 这个月的支出合计。
    ///   - todaySpent: 其中记在今天的。
    ///   - now: 现在。
    ///   - calendar: 提供时区的日历。
    /// - Returns: 没设预算、预算不合法或看的不是本月时为 `nil`，首页和没有预算时一样。
    init?(
        budget: Decimal?,
        month: HomeMonth,
        spent: Decimal,
        todaySpent: Decimal,
        now: Date = .now,
        calendar source: Calendar = .current
    ) {
        guard let budget, budget > 0 else { return nil }
        let calendar = TransactionDay.gregorianCalendar(basedOn: source)
        let today = TransactionDay.encode(now, calendar: calendar)
        guard today / 100 == month.value,
              let dayCount = calendar.range(of: .day, in: .month, for: now)?.count
        else { return nil }
        self.month = month
        self.budget = budget
        self.spent = spent
        self.todaySpent = todaySpent
        self.today = today % 100
        self.dayCount = dayCount
    }

    /// 金额占预算的比例，供画线用。
    ///
    /// - Parameters:
    ///   - amount: 金额。
    ///   - budget: 预算；不大于零时返回 0。
    static func fraction(_ amount: Decimal, of budget: Decimal) -> Double {
        budget > 0 ? double(amount / budget) : 0
    }

    /// 只给画线和估算用的浮点数，不参与记账。
    static func double(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }
}

/// 一个分类的预算在这个月的进度。
struct BudgetCategoryStatus: Identifiable, Equatable {
    /// 支出分类 key。
    let key: String

    /// 分类名称。
    let title: String

    /// 每月预算。
    let budget: Decimal

    /// 这个月已经花了多少。
    let spent: Decimal

    var id: String { key }

    /// 还剩多少；花超了是负数。
    var remaining: Decimal { budget - spent }

    /// 是否花超了。
    var isOver: Bool { remaining < 0 }

    /// 花掉的比例；花超了大于 1。
    var spentFraction: Double { BudgetMonthStatus.fraction(spent, of: budget) }
}

/// 预算页这个月要画的内容：总预算的进度、到今天为止每天剩多少，以及各分类预算。
struct BudgetMonthPresentation {
    /// 总预算的进度；没设总预算时为 `nil`。
    let status: BudgetMonthStatus?

    /// 到今天为止每天的支出，下标 0 是 1 号；提前记在今天以后的算在今天。
    let dailySpent: [Decimal]

    /// 到每一天结束时一共花了多少，下标 0 是 0（月初还没花）。
    let cumulative: [Decimal]

    /// 设了预算的分类，按分类管理里的顺序；已删除的分类不出现。
    let categories: [BudgetCategoryStatus]

    /// 还没单独设预算的支出分类，「单独设一个」的菜单用。
    let availableCategories: [BookkeepingCategoryItem]

    /// - Parameters:
    ///   - budgets: 全部预算。
    ///   - savedTotal: 刚存好、查询还没刷新出来的总预算；为 `nil` 时用 `budgets` 里的。
    ///   - transactions: 本月的收支流水。
    ///   - now: 现在。
    ///   - calendar: 提供时区的日历。
    ///   - locale: 分类名称使用的语言环境。
    ///   - catalog: 分类目录。
    init(
        budgets: [SpendingBudget],
        savedTotal: Decimal? = nil,
        transactions: [AccountTransaction],
        now: Date = .now,
        calendar source: Calendar = .current,
        locale: Locale = .current,
        catalog: BookkeepingCategoryCatalog = .presets
    ) {
        let today = TransactionDay.encode(now, calendar: source)
        let monthValue = today / 100
        var daily = [Decimal](repeating: 0, count: max(today % 100, 1))
        var byCategory: [String: Decimal] = [:]
        // 只算记在今天的；`daily` 最后一格还并进了提前记在后面几天的
        var todaySpent: Decimal = 0
        for expense in Self.expenses(in: transactions) where expense.day / 100 == monthValue {
            if expense.day == today { todaySpent += expense.amount }
            let day = min(max(expense.day % 100, 1), daily.count)
            daily[day - 1] += expense.amount
            byCategory[expense.categoryKey, default: 0] += expense.amount
        }
        dailySpent = daily
        cumulative = daily.reduce(into: [0]) { $0.append(($0.last ?? 0) + $1) }

        let month = HomeMonth(value: monthValue) ?? .fallback
        status = BudgetMonthStatus(
            budget: savedTotal ?? budgets.first(where: \.isTotal)?.amount,
            month: month,
            spent: cumulative.last ?? 0,
            todaySpent: todaySpent,
            now: now,
            calendar: source
        )

        let amounts = Dictionary(
            budgets.compactMap { budget in budget.categoryKey.map { ($0, budget.amount) } },
            uniquingKeysWith: { first, _ in first }
        )
        let items = catalog.items(for: .expense)
        categories = items.compactMap { item in
            amounts[item.key].map { amount in
                BudgetCategoryStatus(
                    key: item.key,
                    title: item.title(locale: locale),
                    budget: amount,
                    spent: byCategory[item.key] ?? 0
                )
            }
        }
        availableCategories = items.filter { amounts[$0.key] == nil }
    }

    /// 某一天结束时还剩多少；今天以后按「剩下的钱平均花到月底」算。
    ///
    /// - Parameter day: 几号，0 是月初还没花的时候。
    func remaining(onDay day: Int) -> Decimal {
        guard let status else { return 0 }
        if day <= status.today {
            return status.budget - cumulative[min(max(day, 0), cumulative.count - 1)]
        }
        let span = status.dayCount - status.today
        guard span > 0 else { return max(status.remaining, 0) }
        return max(status.remaining, 0) * Decimal(max(status.dayCount - day, 0)) / Decimal(span)
    }

    /// 逐笔取出有效的支出。
    fileprivate static func expenses(
        in transactions: [AccountTransaction]
    ) -> [(day: Int, categoryKey: String, amount: Decimal)] {
        transactions.compactMap { transaction in
            guard case let .expense(categoryKey, amount) = try? transaction.validatedPayload() else { return nil }
            return (transaction.transactionDay, categoryKey, amount)
        }
    }
}

/// 定预算时的参照：上个月花了多少、前几个月平均花多少。
struct BudgetReference: Equatable {
    /// 上个月的支出；没花过时为 `nil`。
    var lastMonth: Decimal?

    /// 前三个月里有支出的月份平均花多少，取整到个位；不足两个月时为 `nil`。
    var average: Decimal?

    /// 往前看几个月。
    static let monthCount = 3

    /// 要读哪几天的流水。
    ///
    /// - Parameter month: 本月。
    /// - Returns: 从三个月前的 1 号到上个月月底的业务日范围。
    static func dayRange(before month: HomeMonth) -> ClosedRange<Int> {
        let scope = BillReportScope.month(month)
        return scope.shifted(by: -monthCount).startDay ... scope.previous.endDay
    }

    /// - Parameters:
    ///   - transactions: `dayRange(before:)` 里的收支流水。
    ///   - month: 本月。
    ///   - categoryKey: 只看哪个支出分类；`nil` 看全部支出。
    init(transactions: [AccountTransaction], month: HomeMonth, categoryKey: String?) {
        var totals: [Int: Decimal] = [:]
        for expense in BudgetMonthPresentation.expenses(in: transactions)
        where categoryKey == nil || expense.categoryKey == categoryKey {
            totals[expense.day / 100, default: 0] += expense.amount
        }
        if case let .month(previous) = BillReportScope.month(month).previous {
            lastMonth = totals[previous.value]
        }
        if totals.count >= 2 {
            let sum = totals.values.reduce(0, +)
            average = ForeignAmount.rounded(sum / Decimal(totals.count), fractionDigits: 0)
        }
    }

    /// 没有参照。
    init() {}
}
