#if DEBUG
import Foundation

/// 「记住的习惯」页的示例，「开发」页测试用：不用真的记好几笔，就能看到每一种样子。
///
/// 示例走的是真正学习的那几个方法，只是挂在固定的几笔假流水上；清掉时按这几笔认，用户自己定过的不受影响。
@MainActor
enum BookkeepingHabitSamples {
    /// 示例挂着的假流水，账本里没有。
    private static let transactionIDs = (1...9).compactMap {
        UUID(uuidString: "5A3B1E00-0000-4000-8000-00000000000\($0)")
    }

    /// 填进示例：固定的、不固定的、带账户的、收入的、去掉了勾的，还有两种付款方式。重复点不会多出来。
    ///
    /// - Parameters:
    ///   - store: 记住的习惯；总开关关着时填不进去。
    ///   - accountIDs: 能记账的账户，示例用前两个；没有账户时不填带账户的。
    ///   - now: 现在。
    static func fill(_ store: BookkeepingHabitStore, accountIDs: [UUID], now: Date = .now) {
        clear(store)

        /// 选一次分类；`index` 是第几笔假流水，也决定先后。
        func pick(_ note: String, _ categoryKey: String, isIncome: Bool = false, source: BookkeepingHabit.Source, index: Int) {
            store.learnCategory(
                of: entry(note, categoryKey, isIncome: isIncome, accountID: Account.unlinkedID, index: index),
                source: source,
                at: date(index, before: now)
            )
        }

        // 去掉了勾的：用户自己定过同名的就不动它
        if store.habit(forMerchant: "京东", isIncome: false) == nil {
            pick("京东", ExpenseCategory.shopping.rawValue, source: .edited, index: 0)
            if let habit = store.habit(forMerchant: "京东", isIncome: false) {
                store.setHabitEnabled(false, id: habit.id)
            }
        }
        pick("工资", IncomeCategory.salary.rawValue, isIncome: true, source: .manual, index: 1)
        pick("美团", ExpenseCategory.dining.rawValue, source: .edited, index: 2)
        pick("美团", ExpenseCategory.shopping.rawValue, source: .edited, index: 3)
        pick("美团", ExpenseCategory.dining.rawValue, source: .edited, index: 4)
        pick("滴滴", ExpenseCategory.transportation.rawValue, source: .asked, index: 5)
        pick("瑞幸", ExpenseCategory.dining.rawValue, source: .edited, index: 6)

        guard let first = accountIDs.first else { return }
        // 商家的账户要连着选两次才照着记
        for index in [5, 6] {
            store.learnAccount(
                of: entry("滴滴", ExpenseCategory.transportation.rawValue, isIncome: false, accountID: first, index: index),
                source: .asked,
                at: date(index, before: now)
            )
        }
        for (offset, method) in ["中国银行(8888)", "招商银行(9999)"].enumerated() {
            store.learnPaymentMethod(
                method,
                accountID: accountIDs[min(offset, accountIDs.count - 1)],
                transactionID: transactionIDs[7 + offset],
                source: .asked,
                at: date(7 + offset, before: now)
            )
        }
    }

    /// 清掉示例，用户自己定过的留着。
    static func clear(_ store: BookkeepingHabitStore) {
        let samples = Set(transactionIDs)
        for habit in store.habits {
            let origins = habit.categoryPicks.map(\.transactionID) + habit.accountPicks.map(\.transactionID)
            if !origins.isEmpty, origins.allSatisfy({ $0.map(samples.contains) ?? false }) {
                store.delete(id: habit.id)
            }
        }
        for transactionID in transactionIDs {
            store.forget(transactionID: transactionID)
        }
    }

    /// 一笔假流水。
    private static func entry(
        _ note: String,
        _ categoryKey: String,
        isIncome: Bool,
        accountID: UUID,
        index: Int
    ) -> BookkeepingHabitEntry {
        BookkeepingHabitEntry(
            transactionID: transactionIDs[index],
            note: note,
            isIncome: isIncome,
            categoryKey: categoryKey,
            accountID: accountID
        )
    }

    /// 序号越大越靠近现在，一条差一天。
    private static func date(_ index: Int, before now: Date) -> Date {
        now.addingTimeInterval(Double(index - transactionIDs.count) * 86_400)
    }
}
#endif
