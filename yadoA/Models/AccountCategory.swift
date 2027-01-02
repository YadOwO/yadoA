import SwiftUI

/// 账户在界面上分的类：账户页和选择账户时的分组、新建账户页的一行、分类排序和资产构成都按它分。
///
/// 和 `AccountType` 基本一一对应，只有信用支付（花呗、白条、月付）例外：它存的类型仍是 `creditCard`，
/// 靠账户模板和银行信用卡分开。不给它单独的类型，是因为旧版本 App 不认识新类型，会把欠款当成资产，净资产就错了。
/// 余额方向、能不能记账这些规则一律看 `AccountType`，不看这里。
enum AccountCategory: String, CaseIterable, Identifiable, Hashable, Sendable {
    case cash
    case debitCard
    case creditCard
    case payLater
    case virtualAccount
    case investment
    case liability
    case receivable
    case customAsset

    /// 列表使用的稳定标识；也是存进 `BookkeepingPreference.accountTypeOrder` 的值，发布后不能改。
    var id: String { rawValue }

    /// 由账户存的类型和模板编号得出分类；未知类型为 `nil`。
    ///
    /// - Parameters:
    ///   - accountType: 账户类型。
    ///   - templateID: 账户存的模板编号。
    init?(accountType: AccountType?, templateID: String?) {
        guard let accountType else { return nil }
        self = switch accountType {
        case .cash: .cash
        case .debitCard: .debitCard
        case .creditCard: AccountTemplate.isPayLater(id: templateID) ? .payLater : .creditCard
        case .virtualAccount: .virtualAccount
        case .investment: .investment
        case .liability: .liability
        case .receivable: .receivable
        case .customAsset: .customAsset
        }
    }

    /// 这一类账户存的类型。
    var accountType: AccountType {
        switch self {
        case .cash: .cash
        case .debitCard: .debitCard
        case .creditCard, .payLater: .creditCard
        case .virtualAccount: .virtualAccount
        case .investment: .investment
        case .liability: .liability
        case .receivable: .receivable
        case .customAsset: .customAsset
        }
    }

    /// 存成这种类型的全部分类：信用卡有两个，其余各一个。
    static func categories(of accountType: AccountType) -> [AccountCategory] {
        allCases.filter { $0.accountType == accountType }
    }

    /// 指定语言环境下的分类名称。
    func title(locale: Locale) -> String {
        self == .payLater
            ? AccountLocalization.string("account.category.payLater.title", locale: locale)
            : accountType.title(locale: locale)
    }

    /// 指定语言环境和地区下的一行说明；不用说明时为 `nil`。
    ///
    /// - Parameters:
    ///   - locale: 用于解析文案的语言环境。
    ///   - region: 两位大写地区代码；大陆以外不提花呗、白条这些当地没有的。
    func subtitle(locale: Locale, region: String?) -> String? {
        guard self == .payLater else { return accountType.subtitle(locale: locale, region: region) }
        return AccountLocalization.string(
            region == "CN" ? "account.category.payLater.subtitle" : "account.category.payLater.subtitle.overseas",
            locale: locale
        )
    }

    /// 分类的 SF Symbol。
    var symbolName: String {
        self == .payLater ? "calendar.badge.clock" : accountType.symbolName
    }

    /// 分类图标的颜色。
    var tint: Color { accountType.tint }

    // MARK: - 机构

    /// 机构随地区变的分类，按「其他国家和地区」页的显示顺序。
    static let regional: [AccountCategory] = [.virtualAccount, .debitCard, .creditCard, .payLater]

    /// 某个地区新建账户时可选的模板；不用选机构的分类为空。
    ///
    /// - Parameter region: 两位大写地区代码，通常取 `AppRegion.code`。
    /// - Returns: 按显示顺序排列的模板，末尾是「其他」；当地没有信用支付时，那一类为空。
    func templates(region: String?) -> [AccountTemplate] {
        accountType.templates(region: region).filter { AccountCategory(accountType: accountType, templateID: $0.id) == self }
    }

    /// 别的地区这一类的机构，不含末尾的「其他」：本地区的列表里已经有「其他」，从别处挑时只列真实的机构。
    func regionalTemplates(region: String) -> [AccountTemplate] {
        templates(region: region).filter { !$0.isOther }
    }

    /// 这个地区要不要列出这一类：当地没有信用支付机构时不列，其余都列。
    func isAvailable(region: String?) -> Bool {
        self != .payLater || !templates(region: region).isEmpty
    }
}

extension Account {
    /// 账户在界面上分的类；未知类型为 `nil`。
    var category: AccountCategory? {
        AccountCategory(accountType: accountType, templateID: templateID)
    }
}
