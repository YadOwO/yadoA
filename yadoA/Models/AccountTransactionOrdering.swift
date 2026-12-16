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

    /// 流水的排序键：把比较用到的业务日、保存时间和 UUID 字符串各读一次存下来。
    /// `newestFirst` 与 `sorted` 共用同一份比较规则，避免两处规则日后分叉。
    nonisolated private struct SortKey {
        /// 业务日，按倒序比较。
        let day: Int
        /// 保存时间，同一业务日内按倒序比较。
        let savedAt: Date
        /// UUID 字符串，业务日和保存时间都相同时按升序比较。
        let id: String

        /// 从流水读取排序键。
        ///
        /// - Parameter transaction: 要参与排序的流水。
        init(_ transaction: AccountTransaction) {
            day = transaction.transactionDay
            savedAt = transaction.savedAt
            id = transaction.id.uuidString
        }

        /// 判断当前键是否应排在另一个键之前：业务日倒序，其次保存时间倒序，最后 UUID 字符串升序。
        ///
        /// - Parameter other: 用来比较的另一个排序键。
        /// - Returns: 当前键应排在 `other` 之前时为 `true`。
        func isNewer(than other: SortKey) -> Bool {
            if day != other.day {
                return day > other.day
            }
            if savedAt != other.savedAt {
                return savedAt > other.savedAt
            }
            return id < other.id
        }
    }

    /// 最新业务日优先；同日按保存时间倒序，时间相同时按 UUID 字符串升序。
    /// UUID 用于最终判定顺序，避免同一时刻保存的流水在刷新后交换位置。
    nonisolated static func newestFirst(
        _ lhs: AccountTransaction,
        _ rhs: AccountTransaction
    ) -> Bool {
        SortKey(lhs).isNewer(than: SortKey(rhs))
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
            let keys = items.map { SortKey(transaction($0)) }
            let order = keys.indices.sorted { keys[$0].isNewer(than: keys[$1]) }
            return order.map { items[$0] }
        }
        return items
    }
}
