import Foundation
import SwiftData

/// 一本小账本（界面上叫「多账本」里的一本）：装一件事的账，例如一趟旅行、一次装修。
///
/// 不建也一直有的那本叫「日常」，不是记录：不在任何小账本里的流水就在日常里。
/// 分类和账户所有账本共用；一笔流水最多在一本小账本里，关系存在 `SmallLedgerLink`。规则见 `docs/rules/small-ledger-rules.md`。
@Model
final class SmallLedger {
    /// 稳定标识，跨设备不变。
    @Attribute(.unique) var id: UUID

    /// 用户起的名字，已去掉首尾空白。
    var name: String

    /// 里面的流水算不算进每月收支：不算时首页、图表、账单、预算、小组件都看不到它们。默认不算。
    var countsInMonth: Bool

    /// 建的时间；列表按它从早到晚排。
    var createdAt: Date

    /// 最近一次改名或改算法的时间。
    var updatedAt: Date

    /// 直接构造已校验过的小账本。
    ///
    /// - Parameters:
    ///   - id: 稳定标识。
    ///   - name: 去掉首尾空白后的名字。
    ///   - countsInMonth: 里面的流水算不算进每月收支。
    ///   - createdAt: 建的时间。
    ///   - updatedAt: 最近一次修改的时间。
    init(id: UUID = UUID(), name: String, countsInMonth: Bool = false, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.name = name
        self.countsInMonth = countsInMonth
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 名字最多几个字；只限制在本机新起的名字，同步来的更长也照样收下。
    static let maxNameLength = 12

    /// 去掉首尾空白后的名字；空的返回 `nil`。
    ///
    /// - Parameter name: 用户输入的原文。
    static func sanitizedName(_ name: String) -> String? {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// 用另一本同标识的小账本覆盖全部字段；恢复备份和应用同步记录时用。
    ///
    /// - Parameter other: 已校验、还没插入 context 的小账本。
    func overwrite(with other: SmallLedger) {
        name = other.name
        countsInMonth = other.countsInMonth
        createdAt = other.createdAt
        updatedAt = other.updatedAt
    }
}

/// 「这笔流水在哪本小账本里」。
///
/// 单独存一条，不写进流水的同步内容：还没升级的旧版 App 改了这笔流水再传上来时，会把它不认识的字段丢掉，
/// 单独一条它只会跳过。流水上的 `smallLedgerID`、`isKeptApart` 是照它算出来的本机缓存。
@Model
final class SmallLedgerLink {
    /// 流水的 UUID，也是这条关系的标识：一笔流水最多在一本里。
    @Attribute(.unique) var id: UUID

    /// 所在小账本的 UUID。
    var smallLedgerID: UUID

    /// 创建一条关系。
    ///
    /// - Parameters:
    ///   - id: 流水的 UUID。
    ///   - smallLedgerID: 所在小账本的 UUID。
    init(id: UUID, smallLedgerID: UUID) {
        self.id = id
        self.smallLedgerID = smallLedgerID
    }

    /// 用另一条同标识的关系覆盖；恢复备份和应用同步记录时用。
    ///
    /// - Parameter other: 还没插入 context 的关系。
    func overwrite(with other: SmallLedgerLink) {
        smallLedgerID = other.smallLedgerID
    }
}
