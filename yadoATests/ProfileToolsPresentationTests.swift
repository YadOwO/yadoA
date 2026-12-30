import Foundation
import Testing
@testable import yadoA

/// 「我的」页账单、预算、订阅、周期记账四个图标的现状，读屏各念什么。
@Suite("我的页常用四项")
@MainActor
struct ProfileToolsPresentationTests {
    private static let hans = Locale(identifier: "zh-Hans")

    /// 固定用上海时区的公历。
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    /// 2026 年 12 月 22 日中午。
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!

    /// 一笔支出。
    private static func expense(_ amount: Decimal, day: Int) throws -> AccountTransaction {
        try AccountTransaction.validatingExpense(
            id: UUID(),
            accountID: UUID(),
            category: .dining,
            amount: amount,
            currencyCode: "CNY",
            transactionDay: day,
            savedAt: now
        )
    }

    /// 每月总预算。
    private static func budget(_ amount: Decimal, categoryKey: String? = nil) -> SpendingBudget {
        SpendingBudget(categoryKey: categoryKey, amount: amount, createdAt: now, updatedAt: now)
    }

    /// 一个订阅。
    private static func subscription(status: UserSubscriptionStatus, recurringRuleID: UUID? = nil) -> UserSubscription {
        UserSubscription(
            id: UUID(),
            name: "Netflix",
            amount: 70,
            frequencyRawValue: RecurringFrequency.monthly.rawValue,
            anchorDay: 20_261_201,
            categoryRawValue: UserSubscriptionCategory.media.rawValue,
            channelRawValue: UserSubscriptionChannel.appStore.rawValue,
            statusRawValue: status.rawValue,
            accessEndDay: nil,
            reminderDaysBefore: nil,
            note: nil,
            recurringRuleID: recurringRuleID,
            createdAt: now,
            updatedAt: now
        )
    }

    /// 一条周期记账。
    private static func rule(id: UUID = UUID(), endDay: Int? = nil) -> RecurringRule {
        RecurringRule(
            id: id, entryTypeRawValue: "expense", accountID: UUID(), categoryKey: "dining", amount: 1, note: nil,
            frequencyRawValue: "monthly", anchorDay: 20_261_101, nextDueDay: 20_270_101, endDay: endDay,
            pausedAt: nil, createdAt: now, updatedAt: now
        )
    }

    private static func notes(
        transactions: [AccountTransaction] = [],
        budgets: [SpendingBudget] = [],
        subscriptions: [UserSubscription] = [],
        rules: [RecurringRule] = []
    ) -> ProfileToolsPresentation {
        ProfileToolsPresentation(
            transactions: transactions,
            budgets: budgets,
            subscriptions: subscriptions,
            rules: rules,
            now: now,
            calendar: calendar,
            locale: hans
        )
    }

    @Test("什么都没有时写说明，不写 0")
    func emptyNotes() {
        let notes = Self.notes()
        #expect(notes.bills.text == "本月还没记")
        #expect(notes.budget.text == "还没设")
        #expect(notes.subscriptions.text == "还没有")
        #expect(notes.recurringRules.text == "还没有")
    }

    @Test("账单写本月记了几笔")
    func billsCountThisMonth() throws {
        let notes = try Self.notes(transactions: [
            Self.expense(32, day: 20_261_201), Self.expense(19.9, day: 20_261_222)
        ])
        #expect(notes.bills.text == "本月 2 笔")
    }

    @Test("预算写用了百分之几，往下取整；差一点没花完不写成 100%")
    func budgetPercentRoundsDown() throws {
        let partial = try Self.notes(transactions: [Self.expense(676, day: 20_261_210)], budgets: [Self.budget(1_000)])
        #expect(partial.budget.text == "用了 67%")

        let almost = try Self.notes(transactions: [Self.expense(999.5, day: 20_261_210)], budgets: [Self.budget(1_000)])
        #expect(almost.budget.text == "用了 99%")

        let exact = try Self.notes(transactions: [Self.expense(1_000, day: 20_261_210)], budgets: [Self.budget(1_000)])
        #expect(exact.budget.text == "用了 100%")
    }

    @Test("花超了说超了百分之几，往上取整；只超一点点不说成 0%")
    func budgetOver() throws {
        let slightly = try Self.notes(transactions: [Self.expense(1_000.01, day: 20_261_210)], budgets: [Self.budget(1_000)])
        #expect(slightly.budget.text == "超了 1%")

        let fifth = try Self.notes(transactions: [Self.expense(1_250, day: 20_261_210)], budgets: [Self.budget(1_000)])
        #expect(fifth.budget.text == "超了 25%")
    }

    @Test("只给分类设了预算、没设总预算时，按没设算")
    func categoryBudgetOnly() {
        let notes = Self.notes(budgets: [Self.budget(500, categoryKey: "dining")])
        #expect(notes.budget.text == "还没设")
    }

    @Test("订阅不算已取消的")
    func subscriptionsSkipCancelled() {
        let notes = Self.notes(subscriptions: [
            Self.subscription(status: .active), Self.subscription(status: .trial), Self.subscription(status: .cancelled)
        ])
        #expect(notes.subscriptions.text == "2 个")
    }

    @Test("周期记账算上订阅带出来的，不算已经结束的，和那一页列出来的对得上")
    func recurringRulesSkipFinished() {
        let ownedID = UUID()
        let notes = Self.notes(
            subscriptions: [Self.subscription(status: .active, recurringRuleID: ownedID)],
            rules: [Self.rule(), Self.rule(id: ownedID), Self.rule(endDay: 20_261_231)]
        )
        #expect(notes.recurringRules.text == "2 条")
    }

    @Test("三种语言都有文案，不会露出文案键")
    func notesAreLocalized() throws {
        for identifier in ["en", "zh-Hans", "zh-Hant"] {
            let notes = try ProfileToolsPresentation(
                transactions: [Self.expense(10, day: 20_261_201)],
                budgets: [Self.budget(100)],
                subscriptions: [Self.subscription(status: .active)],
                rules: [Self.rule()],
                now: Self.now,
                calendar: Self.calendar,
                locale: Locale(identifier: identifier)
            )
            for note in [notes.bills, notes.budget, notes.subscriptions, notes.recurringRules] {
                #expect(!note.text.contains("profile.tools"))
                #expect(!note.text.contains("%@"))
            }
        }
    }
}
