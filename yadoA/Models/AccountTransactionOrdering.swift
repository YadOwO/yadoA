import Foundation
import SwiftData

/// 首页、搜索和账户详情共享的流水稳定展示顺序。
enum AccountTransactionOrdering {
    /// 业务日倒序、保存时间倒序、UUID 升序的 SwiftData 排序描述符。
    static var sortDescriptors: [SortDescriptor<AccountTransaction>] {
        [
            SortDescriptor(\AccountTransaction.transactionDay, order: .reverse),
            SortDescriptor(\AccountTransaction.savedAt, order: .reverse),
            SortDescriptor(\AccountTransaction.id, order: .forward)
        ]
    }

    /// 最新业务日优先；同日按保存时间倒序，时间相同时按 UUID 字符串升序。
    /// UUID 用于最终判定顺序，避免同一时刻保存的流水在刷新后交换位置。
    nonisolated static func newestFirst(
        _ lhs: AccountTransaction,
        _ rhs: AccountTransaction
    ) -> Bool {
        if lhs.transactionDay != rhs.transactionDay {
            return lhs.transactionDay > rhs.transactionDay
        }
        if lhs.savedAt != rhs.savedAt {
            return lhs.savedAt > rhs.savedAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    /// 返回符合稳定顺序的元素；输入已有序时原样返回，避免对 SwiftData 有序快照重复排序。
    ///
    /// - Parameters:
    ///   - items: 流水或携带流水的投影元素。
    ///   - transaction: 从元素中取出原始流水的访问器。
    /// - Returns: 按 `newestFirst` 排列的元素。
    static func sorted<T>(
        _ items: [T],
        by transaction: (T) -> AccountTransaction
    ) -> [T] {
        guard items.count > 1 else { return items }
        for index in 1..<items.count
        where newestFirst(transaction(items[index]), transaction(items[index - 1])) {
            // 每条只读一次排序键，避免比较时反复读 SwiftData 属性、反复生成 UUID 字符串；顺序与 `newestFirst` 一致。
            let keys = items.map { item -> (day: Int, savedAt: Date, id: String) in
                let record = transaction(item)
                return (record.transactionDay, record.savedAt, record.id.uuidString)
            }
            let order = keys.indices.sorted { lhsIndex, rhsIndex in
                let lhs = keys[lhsIndex]
                let rhs = keys[rhsIndex]
                if lhs.day != rhs.day { return lhs.day > rhs.day }
                if lhs.savedAt != rhs.savedAt { return lhs.savedAt > rhs.savedAt }
                return lhs.id < rhs.id
            }
            return order.map { items[$0] }
        }
        return items
    }
}
