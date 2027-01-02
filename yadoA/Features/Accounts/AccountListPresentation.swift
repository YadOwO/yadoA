import Foundation
import SwiftData
import SwiftUI

/// 与 SwiftUI 渲染解耦的账户行展示数据，便于验证本地化和未知值降级。
struct AccountRowPresentation: Identifiable, Equatable {
    /// 持久账户的稳定标识。
    let id: UUID

    /// 不可改名的机构账户使用本地化模板标签，其余保留持久化账户名称。
    let name: String

    /// 本地化账户类型及可选掩码后缀。
    let detail: String

    /// 使用账户自身货币代码格式化后的金额。
    let formattedAmount: String

    /// 明确表达余额、金额或债务含义的可见标签；不计入净资产的账户（和物品估值）写「不计入净资产」。
    let amountLabel: String

    /// 同时包含金融语义与金额的无障碍播报文本。
    let amountAccessibilityLabel: String

    /// 金额的上色语义：欠款、透支为负向，其余不上色。
    let amountTone: AmountTone

    /// 是否是当前唯一默认记账账户。
    let isDefault: Bool

    /// 品牌图片或类型降级图标。
    let icon: AccountIconPresentation

    /// 外币账户余额折成主货币的小字「≈ ¥3,580.00」；普通账户或本机没有汇率时为 `nil`。账户页的行写在余额下面。
    var approximateAmount: String? = nil
}

/// 账户列表顶部资产汇总卡片的展示数据。
struct AccountSummaryPresentation: Equatable {
    /// 所有资产账户余额减去所有负债账户余额后的净资产。
    let netAssets: Decimal

    /// 非负债类型账户的余额总和。
    let assets: Decimal

    /// 信用卡和负债类型账户的债务总和。
    let liabilities: Decimal

    /// 当前语言环境下格式化后的净资产。
    let formattedNetAssets: String

    /// 当前语言环境下格式化后的资产总额。
    let formattedAssets: String

    /// 当前语言环境下格式化后的负债总额。
    let formattedLiabilities: String

    /// 包含三项汇总和金额的完整播报文本。
    let accessibilityLabel: String

    /// 本机还没有汇率、没能折成主货币而没算进汇总的外币账户个数；汇总卡片据此加一行说明。
    var unconvertedAccountCount = 0

    /// 净资产为负时用负向色提示，否则保持墨色。
    var netAssetsTone: AmountTone { netAssets < 0 ? .negative : .neutral }

    /// 有欠款时负债总额用负向色，与账户行的欠款一致。
    var liabilitiesTone: AmountTone { liabilities > 0 ? .negative : .neutral }

    /// 从账户列表生成资产、负债和净资产汇总。
    ///
    /// 未知账户类型按资产处理，以避免损坏或未来类型的余额从总览中无提示消失；「不关联账户」不是资产，不计入。
    ///
    /// - Parameters:
    ///   - accounts: 账户；只算 `Account.countsTowardNetWorth` 的，停用的、「不关联账户」和用户关掉「计入净资产」的都排除。
    ///   - additionalAssets: 额外计入资产的金额，只用于计入净资产的芽豆有物物品估值；负债不受影响。
    ///   - locale: 金额与播报文本使用的语言环境。
    ///   - currencyCode: 金额展示使用的账本币种。
    ///   - rate: 查汇率（1 外币折合多少账本币种），外币账户按它折算后再加；为空时用本机的 `ExchangeRateStore.shared`。
    ///     没有汇率的外币账户不算进去，个数记在 `unconvertedAccountCount`。
    static func summary(
        for accounts: [Account],
        additionalAssets: Decimal = .zero,
        locale: Locale = .current,
        currencyCode: String,
        rate: ((_ from: String) -> Decimal?)? = nil
    ) -> AccountSummaryPresentation {
        var assets = additionalAssets
        var liabilities = Decimal.zero
        var unconverted = 0
        let lookup = rate ?? { ExchangeRateStore.shared.rate(from: $0, to: currencyCode) }

        for account in accounts where account.countsTowardNetWorth {
            guard let balance = AccountBalanceConversion.mainBalance(
                of: account, mainCurrencyCode: currencyCode, rate: lookup
            ) else {
                unconverted += 1
                continue
            }
            if account.accountType?.expenseBalanceEffect == .increaseDebt {
                liabilities += balance
            } else {
                assets += balance
            }
        }
        var result = summary(assets: assets, liabilities: liabilities, locale: locale, currencyCode: currencyCode)
        result.unconvertedAccountCount = unconverted
        return result
    }

    /// 由已经汇总好的资产和负债生成展示数据；首次引导的示例账户也用它，和账户页保持同一种写法。
    ///
    /// - Parameters:
    ///   - assets: 资产总额。
    ///   - liabilities: 负债总额，以正数表示欠款。
    ///   - locale: 金额与播报文本使用的语言环境。
    ///   - currencyCode: 金额展示使用的账本币种。
    /// - Returns: 资产、负债和净资产汇总。
    static func summary(
        assets: Decimal,
        liabilities: Decimal,
        locale: Locale = .current,
        currencyCode: String
    ) -> AccountSummaryPresentation {
        let netAssets = assets - liabilities
        let formattedNetAssets = netAssets.formattedCurrency(locale: locale, currencyCode: currencyCode)
        let formattedAssets = assets.formattedCurrency(locale: locale, currencyCode: currencyCode)
        let formattedLiabilities = liabilities.formattedCurrency(locale: locale, currencyCode: currencyCode)
        let accessibilityLabel = String(
            format: AccountLocalization.string(
                "account.summary.accessibility_format",
                locale: locale
            ),
            locale: locale,
            AccountLocalization.string("account.summary.net_assets", locale: locale),
            formattedNetAssets,
            AccountLocalization.string("account.summary.assets", locale: locale),
            formattedAssets,
            AccountLocalization.string("account.summary.liabilities", locale: locale),
            formattedLiabilities
        )

        return AccountSummaryPresentation(
            netAssets: netAssets,
            assets: assets,
            liabilities: liabilities,
            formattedNetAssets: formattedNetAssets,
            formattedAssets: formattedAssets,
            formattedLiabilities: formattedLiabilities,
            accessibilityLabel: accessibilityLabel
        )
    }
}

/// 账户列表查询结果的确定性排序与展示转换边界。
enum AccountListPresentation {
    /// 只保留用户自己的启用账户，并按全 App 统一的账户顺序排列。
    ///
    /// 「不关联账户」不是用户的资产，账户页、转账、默认账户和记账选择框的账户分组都不列它；
    /// 记账选择框另外在最后单独给出这一项。
    /// - Parameters:
    ///   - accounts: 查询到的全部账户。
    ///   - order: 当前账户分类顺序，由 `AccountDisplayOrder(preferences:)` 从记账偏好读取。
    /// - Returns: 排好序的启用账户。
    static func sorted(_ accounts: [Account], order: AccountDisplayOrder) -> [Account] {
        order.sorted(accounts.filter { $0.isActive && !$0.isUnlinked })
    }

    /// 将持久模型安全转换为当前语言环境的行展示数据。
    static func row(
        for account: Account,
        locale: Locale = .current,
        isDefault: Bool = false
    ) -> AccountRowPresentation {
        if account.isUnlinked {
            return unlinkedRow(locale: locale)
        }
        var presentation = row(
            id: account.id,
            accountType: account.accountType,
            templateID: account.templateID,
            name: account.name,
            lastFourDigits: account.lastFourDigits,
            balance: account.balance,
            // 外币账户按它自己的币种显示余额
            currencyCode: account.balanceCurrencyCode,
            countsTowardNetWorth: !account.excludedFromNetWorth,
            locale: locale,
            isDefault: isDefault
        )
        // 账户的 `currencyCode` 就是账本币种
        presentation.approximateAmount = AccountBalanceConversion.approximateText(
            for: account,
            mainCurrencyCode: account.currencyCode,
            locale: locale
        ) { ExchangeRateStore.shared.rate(from: $0, to: account.currencyCode) }
        return presentation
    }

    /// 由账户字段生成行展示数据；首次引导的示例账户不落库，也用它得到与账户页一致的一行。
    ///
    /// - Parameters:
    ///   - id: 账户标识。
    ///   - accountType: 账户类型；未知类型为 `nil`。
    ///   - templateID: 静态模板标识。
    ///   - name: 账户名称。
    ///   - lastFourDigits: 卡号后四位。
    ///   - balance: 当前余额或欠款。
    ///   - currencyCode: ISO 货币代码。
    ///   - countsTowardNetWorth: 账户是否计入净资产；不计入时金额上方的标签换成「不计入净资产」，余额照常显示。
    ///   - locale: 文案与金额使用的语言环境。
    ///   - isDefault: 是否为默认记账账户。
    /// - Returns: 账户行展示数据。
    static func row(
        id: UUID,
        accountType: AccountType?,
        templateID: String?,
        name: String,
        lastFourDigits: String?,
        balance: Decimal,
        currencyCode: String,
        countsTowardNetWorth: Bool = true,
        locale: Locale = .current,
        isDefault: Bool = false
    ) -> AccountRowPresentation {
        let template = template(id: templateID, accountType: accountType)
        let category = AccountCategory(accountType: accountType, templateID: templateID)
        let typeTitle = category?.title(locale: locale)
            ?? AccountLocalization.string("account.type.unknown.title", locale: locale)
        // 与物品估值同一个写法：不计入净资产时标签说明这一点，「余额」「欠款」的含义由类型那一行交代
        let amountLabel = countsTowardNetWorth
            ? accountType?.amountLabel(locale: locale)
                ?? AccountLocalization.string("account.amount.value", locale: locale)
            : AccountLocalization.string("account.amount.not_in_net_worth", locale: locale)
        let formattedAmount = balance.formattedCurrency(locale: locale, currencyCode: currencyCode)
        let detail: String
        // 银行的卡名称里已经有卡种（「招商银行信用卡」），这一行只写尾号，不再重复卡种
        if let suffix = lastFourDigits, template?.isBank == true {
            detail = AccountLocalization.formatted("account.list.last_four_format", value: suffix, locale: locale)
        } else if let suffix = lastFourDigits {
            detail = String(
                format: AccountLocalization.string("account.list.type_suffix_format", locale: locale),
                locale: locale,
                typeTitle,
                suffix
            )
        } else {
            detail = typeTitle
        }
        let accessibilityLabel = String(
            format: AccountLocalization.string("account.list.amount_accessibility_format", locale: locale),
            locale: locale,
            amountLabel,
            formattedAmount
        )

        return AccountRowPresentation(
            id: id,
            name: Account.displayName(accountType: accountType, templateID: templateID, name: name, locale: locale),
            detail: detail,
            formattedAmount: formattedAmount,
            amountLabel: amountLabel,
            amountAccessibilityLabel: accessibilityLabel,
            amountTone: amountTone(accountType: accountType, balance: balance),
            isDefault: isDefault,
            icon: AccountIconPresentation(
                brandImageName: template?.brandImageName,
                symbolName: template?.symbolName ?? category?.symbolName ?? "questionmark.circle.fill",
                tint: accountType?.tint ?? .secondary,
                logoFile: template?.logoFile
            )
        )
    }

    /// 「不关联账户」的行展示：名称按当前语言显示，说明代替类型，不显示金额（它没有余额）。
    ///
    /// 本机还没建这个账户时，记账选择框也用它画出这一项。
    /// - Parameter locale: 文案使用的语言环境。
    /// - Returns: 「不关联账户」的行展示数据。
    static func unlinkedRow(locale: Locale = .current) -> AccountRowPresentation {
        let hint = AccountLocalization.string("account.unlinked.hint", locale: locale)
        return AccountRowPresentation(
            id: Account.unlinkedID,
            name: AccountLocalization.string("account.unlinked.name", locale: locale),
            detail: hint,
            formattedAmount: "",
            amountLabel: "",
            amountAccessibilityLabel: hint,
            amountTone: .neutral,
            isDefault: false,
            icon: AccountIconPresentation(
                brandImageName: nil,
                symbolName: "circle.dashed",
                tint: .secondary
            )
        )
    }

    /// 账户金额的上色规则：只给拉低净资产的金额上负向色，资产余额保持墨色，作为资产与负债的轻提示。
    ///
    /// 负债类账户的正余额是欠款，负余额（溢缴）不上色；资产类（含未知类型，与汇总一致）的负余额是透支。
    ///
    /// - Parameters:
    ///   - accountType: 账户类型；未知类型为 `nil`，按资产处理。
    ///   - balance: 当前余额或欠款。
    /// - Returns: 负向或中性。
    static func amountTone(accountType: AccountType?, balance: Decimal) -> AmountTone {
        amountTone(isDebt: accountType?.expenseBalanceEffect == .increaseDebt, balance: balance)
    }

    /// 同一条上色规则的按方向版本，余额走势里的金额也用它，与账户行保持一致。
    ///
    /// - Parameters:
    ///   - isDebt: 金额是否表示欠款。
    ///   - balance: 余额或欠款。
    /// - Returns: 拉低净资产时为负向，否则中性。
    static func amountTone(isDebt: Bool, balance: Decimal) -> AmountTone {
        let netAssetsEffect = isDebt ? -balance : balance
        return netAssetsEffect < 0 ? .negative : .neutral
    }

    /// 仅接受与持久账户类型一致的当前静态模板，避免过期或损坏 ID 误配品牌。
    ///
    /// 查的是所有地区的模板，不看当前地区：换了地区以后，老账户照样显示原来的机构名称和图标。
    static func template(id: String?, accountType: AccountType?) -> AccountTemplate? {
        AccountTemplate.template(id: id, matching: accountType)
    }
}

/// 欠款填成负数的提示。
///
/// 信用卡、负债的余额表示欠款，正数是欠了多少；不少用户习惯把欠款写成负数，结果被当成「多还的钱」算进资产，
/// 净资产反而偏高。负的欠款也可能是真的溢缴，所以只提示、不自动改：用户可以一键改成正数，也可以确认「确实多还了」，
/// 之后这个账户不再提示。确认过的账户存在本机，不随账本同步。
enum NegativeDebtHint {
    /// 用户确认过「确实多还了」的账户 UUID，逗号分隔，存在本机。
    static let dismissedStorageKey = "account.negativeDebtHint.dismissed"

    /// 这个账户的欠款是否填成了负数：只看信用卡、负债这类余额表示欠款的账户。
    ///
    /// - Parameters:
    ///   - accountType: 账户类型；未知类型按资产处理，不提示。
    ///   - balance: 当前余额或欠款。
    static func isNegativeDebt(accountType: AccountType?, balance: Decimal) -> Bool {
        accountType?.expenseBalanceEffect == .increaseDebt && balance < 0
    }

    /// 需要提示的账户：启用中、计入净资产、欠款为负、用户没有确认过，保持传入的顺序。
    ///
    /// 关掉「计入净资产」的账户不提示：它的欠款不影响净资产，提示里「净资产可能偏高」的说法不成立。
    ///
    /// - Parameters:
    ///   - accounts: 按显示顺序排好的账户。
    ///   - dismissedIDs: 用户确认过「确实多还了」的账户。
    static func accounts(in accounts: [Account], dismissedIDs: Set<UUID>) -> [Account] {
        accounts.filter { account in
            account.countsTowardNetWorth
                && !dismissedIDs.contains(account.id)
                && isNegativeDebt(accountType: account.accountType, balance: account.balance)
        }
    }

    /// 解析本机存的已确认账户；无法解析的片段直接忽略。
    ///
    /// - Parameter stored: 逗号分隔的 UUID 字符串。
    static func dismissedIDs(from stored: String) -> Set<UUID> {
        Set(stored.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    /// 把已确认账户写回本机存储的格式；按字符串排序，同样的集合总是得到同样的值。
    ///
    /// - Parameter ids: 已确认账户。
    static func storedValue(for ids: Set<UUID>) -> String {
        ids.map(\.uuidString).sorted().joined(separator: ",")
    }

    /// 列表顶部提示里的账户名称，例如「“花呗”和“招行信用卡”」。
    ///
    /// - Parameters:
    ///   - names: 要提示的账户名称，按显示顺序排列。
    ///   - locale: 文案使用的语言环境。
    static func quotedNames(_ names: [String], locale: Locale) -> String {
        let quoted = names.map { AccountLocalization.formatted("account.negative_debt.name_quote", value: $0, locale: locale) }
        let formatter = ListFormatter()
        formatter.locale = locale
        return formatter.string(from: quoted) ?? quoted.joined(separator: ", ")
    }
}

/// 将账户数量映射为空/非空状态下唯一主要添加入口的位置。
enum AccountListState {
    /// 空状态是否展示内嵌添加入口。
    static func showsInlineAdd(accountCount: Int) -> Bool { accountCount == 0 }

    /// 非空状态是否在导航栏右上角直接放「＋」添加入口。
    static func showsToolbarAdd(accountCount: Int) -> Bool { accountCount > 0 }

}
