import Foundation
import SwiftData

/// 一条每月支出预算：不带分类的是每月总预算，带分类的只管那个支出分类。
///
/// 每个月都用同一个数，新的一个月自动从头算，不按月份各存一份；改了预算，从当月起按新的算。
/// 金额按账本币种理解，不另存币种：账本换币种时和流水一样「数字不变、只换符号」。
/// 以后做多账本时，在这里加一个可选的账本标识，没有标识的就是默认账本的预算。
@Model
final class SpendingBudget {
    /// 稳定标识，由管哪一项推出来（见 `id(categoryKey:)`）：两台设备各设各的，同步后也只会剩一条。
    @Attribute(.unique) var id: UUID

    /// 管哪个支出分类（预置 rawValue 或 `custom.<uuid>`）；为 `nil` 表示每月总预算。
    var categoryKey: String?

    /// 每个月打算花多少，大于零，按账本币种。
    var amount: Decimal

    /// 第一次设的时间。
    var createdAt: Date

    /// 最近一次修改的时间。
    var updatedAt: Date

    /// 直接构造已校验过的预算；标识由分类推出，不能自己指定。
    ///
    /// - Parameters:
    ///   - categoryKey: 管哪个支出分类；`nil` 是每月总预算。
    ///   - amount: 每月金额。
    ///   - createdAt: 第一次设的时间。
    ///   - updatedAt: 最近一次修改的时间。
    init(categoryKey: String?, amount: Decimal, createdAt: Date, updatedAt: Date) {
        id = Self.id(categoryKey: categoryKey)
        self.categoryKey = categoryKey
        self.amount = amount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 是不是每月总预算。
    var isTotal: Bool { categoryKey == nil }

    /// 每月总预算的固定标识。
    static let totalID = UUID(uuidString: "6D1B0F5E-3C52-4B7A-9A41-0B7D6E2A9C10")!

    /// 由管哪一项推出稳定标识，各设备上同一个分类的预算标识相同。
    ///
    /// - Parameter categoryKey: 支出分类；`nil` 是每月总预算。
    /// - Returns: 稳定标识。
    static func id(categoryKey: String?) -> UUID {
        guard let categoryKey else { return totalID }
        return BookkeepingCategoryKey.derivedID(name: "yadoA.budget.expense.\(categoryKey)")
    }

    /// 金额能不能当预算：大于零，最多两位小数。
    ///
    /// - Parameter amount: 待检查的金额。
    static func isValid(amount: Decimal) -> Bool {
        amount > 0 && AccountAmountParser.hasCNYPrecision(amount)
    }

    /// 用另一条同标识的预算覆盖全部字段；恢复备份和应用同步记录时用。
    ///
    /// - Parameter other: 已校验、还没插入 context 的预算。
    func overwrite(with other: SpendingBudget) {
        categoryKey = other.categoryKey
        amount = other.amount
        createdAt = other.createdAt
        updatedAt = other.updatedAt
    }
}
