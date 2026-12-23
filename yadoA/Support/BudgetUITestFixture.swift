#if DEBUG
import Foundation
import SwiftData

/// 仅供 UI 自动化使用的预算数据：本月从 1 号到今天每天一笔支出，前两个月各有几笔，没有预算。
enum BudgetUITestFixture {
    /// 是否启用；只在隔离内存存储下有效。
    static var isEnabled: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("--ui-testing-in-memory") && arguments.contains("--ui-testing-budget-fixture")
    }

    /// 本月每天花多少，天数比它多时从头循环。
    private static let dailyAmounts: [Decimal] = [
        96, 142, 58, 210, 388, 265, 74, 126, 92, 155, 480, 232, 68, 88, 119, 203, 341, 176, 105, 214, 170, 60,
    ]

    /// 写入账户和流水。
    ///
    /// - Parameter container: UI 自动化专用的内存容器。
    /// - Throws: 流水校验或保存失败时抛出。
    static func seed(in container: ModelContainer) throws {
        let now = Date.now
        let calendar = TransactionDay.gregorianCalendar(basedOn: .current)
        let today = TransactionDay.encode(now, calendar: calendar)
        let accountID = UUID()
        let context = ModelContext(container)
        context.autosaveEnabled = false
        context.insert(Account(
            id: accountID,
            typeRawValue: AccountType.cash.rawValue,
            templateID: nil,
            name: "Budget fixture account",
            note: nil,
            lastFourDigits: nil,
            balance: 0,
            currencyCode: BookkeepingCurrency.fallbackCode,
            createdAt: now,
            updatedAt: now
        ))

        /// 记一笔支出。
        func insert(_ amount: Decimal, day: Int, category: ExpenseCategory, order: Int) throws {
            context.insert(try AccountTransaction.validatingExpense(
                id: UUID(),
                accountID: accountID,
                category: category,
                amount: amount,
                currencyCode: BookkeepingCurrency.fallbackCode,
                transactionDay: day,
                savedAt: now.addingTimeInterval(-Double(order))
            ))
        }

        let categories: [ExpenseCategory] = [.dining, .shopping, .transportation]
        for day in 1 ... max(today % 100, 1) {
            try insert(
                dailyAmounts[(day - 1) % dailyAmounts.count],
                day: today / 100 * 100 + day,
                category: categories[day % categories.count],
                order: day
            )
        }
        let month = HomeMonth.containing(now, calendar: calendar)
        for (offset, total) in [(-1, Decimal(5_480)), (-2, Decimal(4_360))] {
            guard let past = month.adding(months: offset, calendar: calendar) else { continue }
            try insert(total, day: past.value * 100 + 10, category: .dining, order: 100 - offset)
        }
        // 直接带着预算启动：总预算、一个还有剩的分类和一个花超的分类
        if ProcessInfo.processInfo.arguments.contains("--ui-testing-budget-set") {
            for (key, amount) in [(nil, Decimal(6_000)), ("dining", Decimal(2_400)), ("shopping", Decimal(1_000))] {
                context.insert(SpendingBudget(categoryKey: key, amount: amount, createdAt: now, updatedAt: now))
            }
        }
        try context.alignOpeningBalancesWithBalances()
        try context.save()
    }
}
#endif
