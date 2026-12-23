import Foundation
import SwiftData

/// 预算写入边界产生的错误。
enum BudgetRepositoryError: Error, Equatable {
    /// 金额不大于零或小数位太多。
    case invalidAmount

    /// 分类不存在或已删除。
    case categoryUnavailable(String)
}

/// 在主 actor 上设、改、取消每月预算。
///
/// 要不要会员由界面判断：总预算人人都能设，分类预算是会员功能；到期后已经设好的照样保留、照样算。
@MainActor
final class LocalBudgetRepository {
    /// 应用或测试持有的完整本地财务容器；每次命令创建新鲜 context。
    private let container: ModelContainer

    /// 内存修改完成后、显式保存前执行的故障点；测试用来模拟保存失败。
    private let beforeSave: () throws -> Void

    /// 创建仓库。
    ///
    /// - Parameters:
    ///   - container: 应用或测试持有的完整本地财务容器。
    ///   - beforeSave: 内存修改完成后、显式保存前执行的故障点。
    init(container: ModelContainer, beforeSave: @escaping () throws -> Void = {}) {
        self.container = container
        self.beforeSave = beforeSave
    }

    /// 设一条预算；已经有了就改金额。
    ///
    /// - Parameters:
    ///   - amount: 每月金额，按账本币种。
    ///   - categoryKey: 管哪个支出分类；`nil` 是每月总预算。
    ///   - now: 本次修改时间。
    /// - Throws: 金额不合法、分类不可用或保存失败时抛出。
    func setBudget(_ amount: Decimal, categoryKey: String?, now: Date = .now) throws {
        guard SpendingBudget.isValid(amount: amount) else { throw BudgetRepositoryError.invalidAmount }
        let context = container.makeManualSaveContext()
        if let categoryKey {
            let catalog = BookkeepingCategoryCatalog(categories: try context.fetch(FetchDescriptor<BookkeepingCategory>()))
            guard catalog.items(for: .expense).contains(where: { $0.key == categoryKey }) else {
                throw BudgetRepositoryError.categoryUnavailable(categoryKey)
            }
        }
        if let budget = try context.spendingBudget(id: SpendingBudget.id(categoryKey: categoryKey)) {
            guard budget.amount != amount else { return }
            budget.amount = amount
            budget.updatedAt = now
        } else {
            context.insert(SpendingBudget(categoryKey: categoryKey, amount: amount, createdAt: now, updatedAt: now))
        }
        try context.saveOrRollback(beforeSave: beforeSave)
    }

    /// 取消一条预算；本来就没有时不做任何事。
    ///
    /// 取消总预算时分类预算留着，以后再设总预算时还在。
    ///
    /// - Parameter categoryKey: 管哪个支出分类；`nil` 是每月总预算。
    /// - Throws: 读取或保存失败时抛出。
    func removeBudget(categoryKey: String?) throws {
        let context = container.makeManualSaveContext()
        guard let budget = try context.spendingBudget(id: SpendingBudget.id(categoryKey: categoryKey)) else { return }
        context.delete(budget)
        try context.saveOrRollback(beforeSave: beforeSave)
    }
}

extension ModelContext {
    /// 按稳定 UUID 读取预算。
    ///
    /// - Parameter id: 预算标识。
    /// - Returns: 找到的预算；不存在时为 `nil`。
    func spendingBudget(id: UUID) throws -> SpendingBudget? {
        let budgetID = id
        var descriptor = FetchDescriptor<SpendingBudget>(
            predicate: #Predicate<SpendingBudget> { budget in budget.id == budgetID }
        )
        descriptor.fetchLimit = 1
        return try fetch(descriptor).first
    }
}
