import Foundation

/// 「我的」页「账单、预算、订阅、周期记账」四格下面的小字：不点进去也知道现在什么情况。
///
/// 只写笔数、个数和百分比，不写金额：「我的」页没有显示金额的开关，写了就等于绕过记账页的眼睛。
struct ProfileToolsPresentation: Equatable {
    /// 一格下面的小字。
    struct Note: Equatable {
        /// 已本地化的文字。
        let text: String

        /// 是否写成账本红；只有这个月花超了才是。
        var isWarning = false
    }

    /// 账单：本月记了几笔，和账单页本月的笔数同一个口径。
    let bills: Note

    /// 预算：用了百分之几；花超了只写「已花超」，超多少到预算页看。
    let budget: Note

    /// 订阅：还在用的几个，已取消的不算。
    let subscriptions: Note

    /// 周期记账：还没结束的几条；订阅自动记账带出来的也列在那一页，一起算。
    let recurringRules: Note

    /// - Parameters:
    ///   - transactions: 本月的收支流水。
    ///   - budgets: 全部预算。
    ///   - subscriptions: 全部订阅。
    ///   - rules: 全部周期记账。
    ///   - now: 现在。
    ///   - calendar: 提供时区的日历。
    ///   - locale: 文案与数字使用的语言环境。
    init(
        transactions: [AccountTransaction],
        budgets: [SpendingBudget],
        subscriptions: [UserSubscription],
        rules: [RecurringRule],
        now: Date = .now,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) {
        let month = BillOverviewPresentation(transactions: transactions, now: now, calendar: calendar, locale: locale)
        bills = Self.countNote(
            month.total.transactionCount, key: "profile.tools.bills.count", emptyKey: "profile.tools.bills.empty", locale: locale
        )
        budget = Self.budgetNote(
            BudgetMonthPresentation(
                budgets: budgets, transactions: transactions, now: now, calendar: calendar, locale: locale
            ).status,
            locale: locale
        )
        self.subscriptions = Self.countNote(
            MembershipLimits.countedSubscriptions(subscriptions),
            key: "profile.tools.subscriptions.count",
            emptyKey: "profile.tools.empty",
            locale: locale
        )
        recurringRules = Self.countNote(
            rules.filter { !$0.isFinished }.count,
            key: "profile.tools.recurring.count",
            emptyKey: "profile.tools.empty",
            locale: locale
        )
    }

    /// 数个数的小字；一个都没有时换成说明，不写「0 个」。
    private static func countNote(_ count: Int, key: String, emptyKey: String, locale: Locale) -> Note {
        guard count > 0 else { return Note(text: AccountLocalization.string(emptyKey, locale: locale)) }
        return Note(text: AccountLocalization.formatted(
            key, value: count.formatted(.number.locale(locale)), locale: locale
        ))
    }

    /// 总预算的小字；没设总预算时写「还没设」。
    ///
    /// 百分比往下取整：还差一点没花完时不会写成 100%。
    private static func budgetNote(_ status: BudgetMonthStatus?, locale: Locale) -> Note {
        guard let status else {
            return Note(text: AccountLocalization.string("profile.tools.budget.empty", locale: locale))
        }
        guard !status.isOver else {
            return Note(text: AccountLocalization.string("profile.tools.budget.over", locale: locale), isWarning: true)
        }
        let percent = status.spentFraction.formatted(
            .percent.precision(.fractionLength(0)).rounded(rule: .down).locale(locale)
        )
        return Note(text: AccountLocalization.formatted("profile.tools.budget.used", value: percent, locale: locale))
    }
}
