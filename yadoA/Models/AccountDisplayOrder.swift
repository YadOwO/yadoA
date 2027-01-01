import Foundation

/// 全 App 统一的账户展示顺序：先按账户分类顺序，同一分类内按创建时间先后。
///
/// 账户页、选账户页、转账、停用时选接替账户，以及语音和 AI 对话拿到的账户列表都从这里取顺序，保证各处一致。
/// 分类顺序由用户在「账户分类排序」中调整，默认与添加账户页的分类顺序一致。
struct AccountDisplayOrder: Equatable, Sendable {
    /// 完整的分类顺序，包含全部已知分类且不重复。
    let categories: [AccountCategory]

    /// 默认顺序，与添加账户页的分类顺序一致。
    static let `default` = AccountDisplayOrder(categories: AccountCategory.allCases)

    /// 用排好的分类创建顺序；重复的只保留第一次，缺少的分类按默认顺序补在末尾。
    ///
    /// 信用支付是从信用卡里分出来的：以前排过顺序、存的里面没有它时，紧跟在信用卡后面，不掉到最后。
    /// - Parameter categories: 用户排好的分类，可以不完整。
    init(categories: [AccountCategory]) {
        var seen = Set<AccountCategory>()
        var ordered = categories.filter { seen.insert($0).inserted }
        if !seen.contains(.payLater), let index = ordered.firstIndex(of: .creditCard) {
            ordered.insert(.payLater, at: index + 1)
            seen.insert(.payLater)
        }
        self.categories = ordered + AccountCategory.allCases.filter { !seen.contains($0) }
    }

    /// 由偏好中存储的原始值还原；旧版本不认识的值直接忽略。
    ///
    /// - Parameter storedRawValues: `BookkeepingPreference.accountTypeOrder`。
    init(storedRawValues: [String]?) {
        self.init(categories: (storedRawValues ?? []).compactMap(AccountCategory.init(rawValue:)))
    }

    /// 读取偏好中的分类顺序；没有偏好时使用默认顺序。
    ///
    /// - Parameter preference: canonical 记账偏好。
    init(preference: BookkeepingPreference?) {
        self.init(storedRawValues: preference?.accountTypeOrder)
    }

    /// 从视图 `@Query` 到的偏好记录中读取分类顺序。
    ///
    /// - Parameter preferences: 查询到的全部偏好记录，只取 canonical 单例。
    init(preferences: [BookkeepingPreference]) {
        self.init(preference: BookkeepingPreference.canonical(in: preferences))
    }

    /// 写回偏好时使用的原始值；与默认顺序相同时为 `nil`，以后默认顺序调整时自动跟随。
    var storedRawValues: [String]? {
        self == .default ? nil : categories.map(\.rawValue)
    }

    /// 按统一顺序排列账户，不做筛选；未知类型的账户排在最后。
    ///
    /// - Parameter accounts: 任意顺序的账户。
    /// - Returns: 先按分类、再按创建时间排好的账户。
    func sorted(_ accounts: [Account]) -> [Account] {
        let ranks = Dictionary(uniqueKeysWithValues: categories.enumerated().map { ($0.element, $0.offset) })
        let unknownRank = ranks.count
        return accounts.sorted { lhs, rhs in
            let lhsRank = lhs.category.flatMap { ranks[$0] } ?? unknownRank
            let rhsRank = rhs.category.flatMap { ranks[$0] } ?? unknownRank
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            return Self.creationOrder(lhs, rhs)
        }
    }

    /// 按分类分组；没有账户的分类不出现，未知类型的账户合成一组放在最后。
    ///
    /// - Parameter accounts: 任意顺序的账户，不做筛选。
    /// - Returns: 按统一顺序排好的分组。
    func sections(_ accounts: [Account]) -> [AccountCategorySection] {
        var sections: [AccountCategorySection] = []
        for account in sorted(accounts) {
            if let last = sections.last, last.category == account.category {
                sections[sections.count - 1].accounts.append(account)
            } else {
                sections.append(AccountCategorySection(category: account.category, accounts: [account]))
            }
        }
        return sections
    }

    /// 同一分类内的顺序：先创建的在前；创建时间相同时按 UUID 字符串升序，保证顺序确定。
    nonisolated static func creationOrder(_ lhs: Account, _ rhs: Account) -> Bool {
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt < rhs.createdAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

/// 按账户分类分出的一组账户。
struct AccountCategorySection: Identifiable {
    /// 这一组的分类；旧版本不认识的类型为 `nil`，合成一组。
    let category: AccountCategory?

    /// 组内按统一顺序排好的账户。
    var accounts: [Account]

    /// 列表分组的稳定标识。
    var id: String { category?.rawValue ?? "unknown" }

    /// 分组标题：分类名称，未知类型显示「未知账户」。
    ///
    /// - Parameter locale: 文案使用的语言环境。
    /// - Returns: 已本地化的分组标题。
    func title(locale: Locale) -> String {
        category?.title(locale: locale)
            ?? AccountLocalization.string("account.type.unknown.title", locale: locale)
    }
}
