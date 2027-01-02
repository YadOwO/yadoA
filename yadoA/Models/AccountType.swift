import Foundation
import SwiftUI

/// 支出对账户金额的业务影响方向。
enum ExpenseBalanceEffect: Equatable, Sendable {
    /// 资产、余额或价值随支出减少。
    case decreaseValue

    /// 信用卡或负债记录的正数债务随支出增加。
    case increaseDebt

    /// 收支不改变余额，只用于「不关联账户」；账户类型本身不会给出这个值。
    case unchanged
}

/// 账户功能使用的本地化查询边界。
nonisolated enum AccountLocalization {
    /// 已解析语言资源包缓存，避免列表重绘时重复查找 `.lproj`。
    private static let bundleCache = NSCache<NSString, Bundle>()

    /// App 名所在的文案键，各语言的 App 名只写在这一条里。
    static let appNameKey = "app.name"

    /// 文案里代表 App 名的占位符，取文案时换成当前语言的 `app.name`。
    ///
    /// App 改名时只改 `app.name`。系统直接读取、不经过这里的文案没法用占位符，要另外改：
    /// `InfoPlist.xcstrings`（桌面名称、权限说明、备份文件类型名）和快捷指令的描述（`shortcut.screenshot.description`）。
    /// 另外，英文分单复数的 `account.delete.summary.yadoa.synced_records` 也直接写着名字：
    /// `{app}` 替换够不到复数变体里的文字，改名时一起改。
    static let appNamePlaceholder = "{app}"

    /// 按指定语言环境解析稳定的字符串目录键，文案里的 `{app}` 换成 App 名。
    ///
    /// - Parameters:
    ///   - key: `Localizable.xcstrings` 中的稳定键。
    ///   - locale: 用于解析文案的语言环境，默认跟随系统设置。
    /// - Returns: 已本地化的文案；资源缺失时由系统安全回退为键本身。
    static func string(_ key: String, locale: Locale = .current) -> String {
        let localizedBundle = bundle(for: locale)
        let value = localizedBundle.localizedString(forKey: key, value: key, table: nil)
        guard value.contains(appNamePlaceholder) else { return value }
        let appName = localizedBundle.localizedString(forKey: appNameKey, value: appNameKey, table: nil)
        return value.replacingOccurrences(of: appNamePlaceholder, with: appName)
    }

    /// 指定语言环境下界面用的语言，和 `string(_:locale:)` 取的是同一种，例如 `zh-Hans`、`zh-Hant`、`en`。
    ///
    /// 给不在字符串目录里、自带几种语言的名称（服务端下发的机构）选语言用。
    static func language(for locale: Locale) -> String {
        bundle(for: locale).bundleURL.deletingPathExtension().lastPathComponent
    }

    /// 查找并缓存指定语言环境对应的资源包。
    private static func bundle(for locale: Locale) -> Bundle {
        let cacheKey = locale.identifier as NSString
        if let cachedBundle = bundleCache.object(forKey: cacheKey) {
            return cachedBundle
        }

        let availableLocalizations = Bundle.main.localizations.filter { $0 != "Base" }
        let preferredLocalization = Bundle.preferredLocalizations(
            from: availableLocalizations,
            forPreferences: [locale.identifier]
        ).first
        let localizedBundle = preferredLocalization
            .flatMap { Bundle.main.path(forResource: $0, ofType: "lproj") }
            .flatMap(Bundle.init(path:))
            ?? .main
        bundleCache.setObject(localizedBundle, forKey: cacheKey)
        return localizedBundle
    }

    /// 将单个展示名称填入本地化格式字符串。
    ///
    /// - Parameters:
    ///   - key: 包含单个字符串占位符的稳定键。
    ///   - value: 需要插入的本地化展示名称。
    ///   - locale: 用于格式化文案的语言环境。
    /// - Returns: 完成插值的本地化文案。
    static func formatted(
        _ key: String,
        value: String,
        locale: Locale = .current
    ) -> String {
        String(format: string(key, locale: locale), locale: locale, value)
    }
}

/// 应用支持的账户业务类型及其展示契约。
enum AccountType: String, CaseIterable, Identifiable, Hashable, Sendable {
    case cash
    case debitCard
    case creditCard
    case virtualAccount
    case investment
    case liability
    case receivable
    case customAsset

    /// 是否可以作为全局默认记账账户。
    var isEligibleForDefault: Bool {
        switch self {
        case .cash, .debitCard, .creditCard, .virtualAccount:
            true
        case .investment, .liability, .receivable, .customAsset:
            false
        }
    }

    /// 是否允许作为单笔记账或余额调整的已知账户。
    var supportsBookkeeping: Bool { true }

    /// 用作列表和持久化引用的稳定类型标识。
    var id: String { rawValue }

    /// 支出写入时唯一允许使用的金额影响方向。
    var expenseBalanceEffect: ExpenseBalanceEffect {
        switch self {
        case .creditCard, .liability:
            .increaseDebt
        case .cash, .debitCard, .virtualAccount, .investment, .receivable, .customAsset:
            .decreaseValue
        }
    }

    /// 账户类型标题对应的稳定本地化键。
    var titleLocalizationKey: String {
        "account.type.\(rawValue).title"
    }

    /// 当前语言环境下的账户类型标题。
    var title: String {
        title(locale: .current)
    }

    /// 解析指定语言环境下的账户类型标题。
    func title(locale: Locale) -> String {
        AccountLocalization.string(titleLocalizationKey, locale: locale)
    }

    /// 账户类型说明对应的稳定本地化键；无需说明时为 `nil`。
    ///
    /// 大陆以外的地区（包括取不到地区时）虚拟账户换一套说明，不提云闪付，因为这些地区没有它；
    /// 判断规则和 `AccountTemplate.lineup(region:)` 一致，只有 `CN` 用大陆列表。
    /// 花呗、白条这类单独算「信用支付」，说明在 `AccountCategory`。
    ///
    /// - Parameter region: 两位大写地区代码，通常取 `AppRegion.code`。
    /// - Returns: 本地化键。
    func subtitleLocalizationKey(region: String?) -> String? {
        switch self {
        case .cash, .debitCard, .creditCard, .customAsset:
            nil
        case .virtualAccount:
            region == "CN" ? "account.type.virtualAccount.subtitle" : "account.type.virtualAccount.subtitle.overseas"
        case .investment:
            "account.type.investment.subtitle"
        case .liability:
            "account.type.liability.subtitle"
        case .receivable:
            "account.type.receivable.subtitle"
        }
    }

    /// 当前语言环境、当前地区下的账户类型说明。
    var subtitle: String? {
        subtitle(locale: .current, region: AppRegion.code)
    }

    /// 解析指定语言环境和地区下的账户类型说明。
    ///
    /// - Parameters:
    ///   - locale: 用于解析文案的语言环境。
    ///   - region: 两位大写地区代码；大陆以外的地区不提云闪付，见 `subtitleLocalizationKey(region:)`。
    /// - Returns: 本地化说明；无需说明时为 `nil`。
    func subtitle(locale: Locale, region: String?) -> String? {
        subtitleLocalizationKey(region: region).map {
            AccountLocalization.string($0, locale: locale)
        }
    }

    /// 账户类型的默认 SF Symbol；品牌图片不可用时可安全回退到该符号。
    var symbolName: String {
        switch self {
        case .cash: "banknote.fill"
        case .debitCard: "creditcard.fill"
        case .creditCard: "creditcard.trianglebadge.exclamationmark"
        case .virtualAccount: "wallet.bifold.fill"
        case .investment: "chart.line.uptrend.xyaxis"
        case .liability: "arrow.down.right.circle.fill"
        case .receivable: "arrow.up.left.circle.fill"
        case .customAsset: "square.stack.3d.up.fill"
        }
    }

    /// 账户图标使用的系统动态色调，可同时适配浅色与深色外观。
    var tint: Color {
        switch self {
        case .cash: .green
        case .debitCard, .creditCard, .virtualAccount, .investment: .orange
        case .liability: .red
        case .receivable: .blue
        case .customAsset: .indigo
        }
    }

    /// 金额语义对应的稳定本地化键。
    var amountLabelLocalizationKey: String {
        switch self {
        case .cash, .debitCard, .virtualAccount:
            "account.amount.balance"
        case .creditCard, .liability:
            "account.amount.debt"
        case .receivable, .investment, .customAsset:
            "account.amount.value"
        }
    }

    /// 当前语言环境下的金额语义标签。
    var amountLabel: String {
        amountLabel(locale: .current)
    }

    /// 解析指定语言环境下的金额语义标签。
    func amountLabel(locale: Locale) -> String {
        AccountLocalization.string(amountLabelLocalizationKey, locale: locale)
    }

    /// 直接创建账户时预填的名称。
    var defaultAccountName: String {
        defaultAccountName(locale: .current)
    }

    /// 指定语言环境下直接创建账户时预填的名称：现金和虚拟账户预填类型名，用户可以改。
    func defaultAccountName(locale: Locale) -> String {
        switch self {
        case .cash, .virtualAccount: title(locale: locale)
        default: ""
        }
    }

    /// 表单是否展示所属机构。
    var showsInstitution: Bool {
        self == .debitCard || self == .creditCard
    }

    /// 表单是否展示卡号后四位输入项。
    var showsLastFourDigits: Bool {
        self == .debitCard || self == .creditCard
    }

    /// 表单是否允许直接编辑账户名称。
    var showsEditableName: Bool {
        !showsInstitution
    }

    /// 当前账户类型登记过的全部静态模板，包括所有地区的机构，大陆的排在最前面。
    ///
    /// 保存校验、按编号找名称和图标都用它，不看当前地区；新建账户页上列哪些，用 `templates(region:)`。
    var templates: [AccountTemplate] {
        AccountTemplate.all.filter { $0.accountType == self }
    }

    /// 某个地区新建账户时可选的模板。
    ///
    /// - Parameter region: 两位大写地区代码，通常取 `AppRegion.code`。
    /// - Returns: 按显示顺序排列的模板；没有模板的类型为空。
    func templates(region: String?) -> [AccountTemplate] {
        AccountTemplate.templates(for: self, region: region)
    }

    /// 创建该类型账户前是否必须选择模板。
    ///
    /// 这是数据上的约束：保存时账户必须带一个本类型的模板。创建页面上要不要列出模板让用户选，看 `directCreationTemplate`。
    var requiresTemplateSelection: Bool {
        !templates.isEmpty
    }

    /// 创建页面上点了类型后不列模板、直接进表单时自动带上的模板；需要用户选模板的类型为 `nil`。
    ///
    /// 虚拟账户里的常用钱包（大陆是微信、支付宝）已经排到类型列表最前面，点「虚拟账户」就直接新建一个自己起名的账户，记为「其他虚拟账户」模板。
    var directCreationTemplate: AccountTemplate? {
        guard self == .virtualAccount else { return nil }
        return templates.first { $0.id == "virtualAccount.other" }
    }
}

/// 账户创建流程中的静态机构或产品模板。
struct AccountTemplate: Identifiable, Hashable, Sendable {
    /// 跨版本保持稳定的模板标识。
    let id: String

    /// 模板所属的账户类型。
    let accountType: AccountType

    /// 模板名称对应的稳定本地化键。
    let nameLocalizationKey: String

    /// 品牌图片不可用时使用的 SF Symbol。
    let symbolName: String

    /// Asset Catalog 中的可选品牌图片名称。
    let brandImageName: String?

    /// 服务端下发的机构，名称取自它；App 自带的模板为 nil。
    let institution: AccountInstitution?

    /// 要从服务端下载的 logo 文件名，图片在 `AccountInstitutionCatalog`；用 App 自带的图、没有 logo 时为 nil。
    let logoFile: String?

    /// 当前语言环境下的模板名称。
    var name: String {
        name(locale: .current)
    }

    /// 创建账户模板。
    init(
        id: String,
        accountType: AccountType,
        nameLocalizationKey: String,
        symbolName: String,
        brandImageName: String? = nil
    ) {
        self.id = id
        self.accountType = accountType
        self.nameLocalizationKey = nameLocalizationKey
        self.symbolName = symbolName
        self.brandImageName = brandImageName
        institution = nil
        logoFile = nil
    }

    /// 由服务端下发的机构创建模板：名称取自机构，logo 和 App 自带的不一样时用下载的，下载到之前先用自带的。
    ///
    /// - Parameters:
    ///   - institution: 下发的机构。
    ///   - accountType: 模板所属的账户类型，是机构支持的其中一种。
    init(institution: AccountInstitution, accountType: AccountType) {
        let id = "\(accountType.rawValue).\(institution.code)"
        let builtIn = AccountTemplate.builtInTemplate(id: id)
        self.id = id
        self.accountType = accountType
        nameLocalizationKey = builtIn?.nameLocalizationKey ?? "account.template.institution.\(institution.code)"
        symbolName = builtIn?.symbolName
            ?? (institution.isBank ? "building.columns.fill"
                : institution.isPayLater == true ? AccountCategory.payLater.symbolName : accountType.symbolName)
        brandImageName = builtIn?.brandImageName
        logoFile = institution.logo.flatMap { AccountBundledLogos.files.contains($0) ? nil : $0 }
        self.institution = institution
    }

    /// 解析指定语言环境下的模板名称。
    func name(locale: Locale) -> String {
        institution?.names.text(locale: locale) ?? AccountLocalization.string(nameLocalizationKey, locale: locale)
    }

    /// 是否是银行：同一家银行常常既有储蓄卡又有信用卡，账户名称要带上卡种才分得清，见 `Account.displayName`。
    ///
    /// 大陆和海外银行的模板名称键都是 `account.template.bank.<代码>`（含「其他银行」）；
    /// 只发信用卡或做先买后付的机构（花呗、白条、Amex 等）用 `account.template.credit.<代码>`，不算银行，名称不带卡种。
    /// 服务端下发的机构看它自己写的。
    var isBank: Bool {
        institution?.isBank ?? nameLocalizationKey.hasPrefix("account.template.bank.")
    }

    /// 是不是信用支付（花呗、白条、月付这类，没有卡）；服务端下发的机构看它自己写的，没写时按 App 自带的代码认。
    var isPayLater: Bool {
        guard accountType == .creditCard else { return false }
        return institution?.isPayLater ?? Self.builtInPayLaterIDs.contains(id)
    }

    /// 账户的模板编号是不是信用支付。名单还没下载到、模板认不出时也按 App 自带的代码认，账户不会先归到信用卡再跳过来。
    static func isPayLater(id: String?) -> Bool {
        guard let id else { return false }
        return template(id: id)?.isPayLater ?? builtInPayLaterIDs.contains(id)
    }

    /// App 自己知道的信用支付模板编号。
    private static let builtInPayLaterIDs: Set<String> = [
        "creditCard.huabei", "creditCard.baitiao", "creditCard.douyinyuefu", "creditCard.meituanyuefu",
        "creditCard.fenfu", "creditCard.suning", "creditCard.otherpaylater",
        "creditCard.klarna", "creditCard.afterpay", "creditCard.zip"
    ]

    /// 是不是兜底的「其他」，不指某一家机构。
    var isOther: Bool {
        id == "\(accountType.rawValue).other" || id == Self.otherPayLater.id
    }

    /// 账户名称由用户自己填，还是固定显示机构名称：卡固定显示机构名称，只有「其他信用支付」例外，不填名字分不清是哪家。
    var allowsCustomName: Bool {
        accountType.showsEditableName || id == Self.otherPayLater.id
    }

    /// 要不要填卡号后四位：信用支付没有卡。
    var showsLastFourDigits: Bool {
        accountType.showsLastFourDigits && !isPayLater
    }

    /// 选了这个模板后预填的账户名称：「其他信用支付」预填「信用支付」，用户再改成具体的名字。
    func defaultAccountName(locale: Locale) -> String {
        id == Self.otherPayLater.id ? AccountCategory.payLater.title(locale: locale) : name(locale: locale)
    }

    /// 按编号找账户用的模板，并要求模板和账户类型一致，避免过期或损坏的编号配错机构。
    ///
    /// 查的是所有地区的模板，不看当前地区：换了地区以后，老账户照样显示原来的机构名称和图标。
    /// - Parameters:
    ///   - id: 账户存的模板编号；没有模板时为 `nil`。
    ///   - accountType: 账户类型；未知类型为 `nil`。
    /// - Returns: 匹配的模板；编号为空、不认识或类型对不上时为 `nil`。
    static func template(id: String?, matching accountType: AccountType?) -> AccountTemplate? {
        guard let id, let accountType, let match = Self.template(id: id) else { return nil }
        return match.accountType == accountType ? match : nil
    }

    /// 返回指定银行卡类型的中国大陆银行模板，末尾是「其他银行」；其他地区的银行见 `AccountTemplateCatalog.swift`。
    static func banks(for accountType: AccountType) -> [AccountTemplate] {
        let banks: [(code: String, brandImageName: String?)] = [
            ("icbc", "BrandICBC"),
            ("ccb", "BrandCCB"),
            ("abc", "BrandABC"),
            ("boc", "BrandBOC"),
            ("cmb", "BrandCMB"),
            ("bocom", "BrandBOCOM"),
            ("citic", "BrandCITIC"),
            ("spdb", "BrandSPDB"),
            ("ceb", "BrandCEB"),
            ("cgb", "BrandCGB"),
            ("other", nil)
        ]

        return banks.map { code, brandImageName in
            AccountTemplate(
                id: "\(accountType.rawValue).\(code)",
                accountType: accountType,
                nameLocalizationKey: "account.template.bank.\(code)",
                symbolName: "building.columns.fill",
                brandImageName: brandImageName
            )
        }
    }

    /// 中国大陆的信用账户机构模板：信用支付（花呗、白条、各家月付），再加大陆银行。
    ///
    /// 抖音月付、美团月付、微信分付没有自带的 logo，用服务端下发的；下载到之前显示通用图标。
    static let creditInstitutions: [AccountTemplate] = [
        AccountTemplate(id: "creditCard.huabei", accountType: .creditCard, nameLocalizationKey: "account.template.credit.huabei", symbolName: "a.circle.fill", brandImageName: "BrandHuabei"),
        AccountTemplate(id: "creditCard.baitiao", accountType: .creditCard, nameLocalizationKey: "account.template.credit.baitiao", symbolName: "b.circle.fill", brandImageName: "BrandJDBaitiao"),
        AccountTemplate(id: "creditCard.douyinyuefu", accountType: .creditCard, nameLocalizationKey: "account.template.credit.douyinyuefu", symbolName: AccountCategory.payLater.symbolName),
        AccountTemplate(id: "creditCard.meituanyuefu", accountType: .creditCard, nameLocalizationKey: "account.template.credit.meituanyuefu", symbolName: AccountCategory.payLater.symbolName),
        AccountTemplate(id: "creditCard.fenfu", accountType: .creditCard, nameLocalizationKey: "account.template.credit.fenfu", symbolName: AccountCategory.payLater.symbolName),
        AccountTemplate(id: "creditCard.suning", accountType: .creditCard, nameLocalizationKey: "account.template.credit.suning", symbolName: "s.circle.fill", brandImageName: "BrandSuningFinance"),
        otherPayLater
    ] + banks(for: .creditCard)

    /// 「其他信用支付」：名单里没有的（携程拿去花、唯品花等），名称由用户自己填。
    static let otherPayLater = AccountTemplate(
        id: "creditCard.otherpaylater",
        accountType: .creditCard,
        nameLocalizationKey: "account.template.credit.otherpaylater",
        symbolName: AccountCategory.payLater.symbolName
    )

    /// 中国大陆的虚拟账户模板：支付宝、微信，以及各地区共用的「其他虚拟账户」。
    static let virtualAccounts: [AccountTemplate] = [
        AccountTemplate(id: "virtualAccount.alipay", accountType: .virtualAccount, nameLocalizationKey: "account.template.virtual.alipay", symbolName: "a.circle.fill", brandImageName: "BrandAlipay"),
        AccountTemplate(id: "virtualAccount.wechat", accountType: .virtualAccount, nameLocalizationKey: "account.template.virtual.wechat", symbolName: "message.fill", brandImageName: "BrandWeChat"),
        AccountTemplate(id: "virtualAccount.other", accountType: .virtualAccount, nameLocalizationKey: "account.template.virtual.other", symbolName: "wallet.bifold.fill")
    ]

    /// 投资账户可选模板，各地区相同。
    static let investments: [AccountTemplate] = [
        AccountTemplate(id: "investment.stock", accountType: .investment, nameLocalizationKey: "account.template.investment.stock", symbolName: "chart.xyaxis.line"),
        AccountTemplate(id: "investment.fund", accountType: .investment, nameLocalizationKey: "account.template.investment.fund", symbolName: "chart.pie.fill"),
        AccountTemplate(id: "investment.other", accountType: .investment, nameLocalizationKey: "account.template.investment.other", symbolName: "chart.line.uptrend.xyaxis")
    ]
}

/// 账户创建期间尚未持久化的表单草稿。
struct AccountDraft: Identifiable, Equatable, Sendable {
    /// 草稿及未来账户共用的稳定标识。
    let id: UUID

    /// 所选账户类型。
    let accountType: AccountType

    /// 所选静态模板；直接创建的类型没有模板。
    let template: AccountTemplate?

    /// 用户确认或编辑的账户名称。
    var name: String

    /// 用户填写的可选备注。
    var note: String

    /// 银行卡号后四位。
    var lastFourDigits: String

    /// 尚未转换为精确金额的用户输入。
    var amountText: String

    /// 选的外币（建成外币账户，会员功能）；为空或等于账本币种时建普通账户。期初余额按这个币种填。
    var foreignCurrencyCode: String?

    /// 创建账户草稿并按当前语言预填可用名称。
    init(
        id: UUID = UUID(),
        accountType: AccountType,
        template: AccountTemplate? = nil,
        name: String? = nil,
        note: String = "",
        lastFourDigits: String = "",
        amountText: String = "",
        foreignCurrencyCode: String? = nil,
        locale: Locale = .current
    ) {
        self.id = id
        self.accountType = accountType
        self.template = template
        // 直接新建时自动带上的模板（如「其他虚拟账户」）不是用户选的，名字按类型预填
        let templateName = template == accountType.directCreationTemplate ? nil : template?.defaultAccountName(locale: locale)
        self.name = name
            ?? templateName
            ?? accountType.defaultAccountName(locale: locale)
        self.note = note
        self.lastFourDigits = lastFourDigits
        self.amountText = amountText
        self.foreignCurrencyCode = foreignCurrencyCode
    }

    /// 表单能不能改名称：卡固定显示机构名称。
    var allowsCustomName: Bool {
        template?.allowsCustomName ?? accountType.showsEditableName
    }

    /// 表单要不要填卡号后四位。
    var showsLastFourDigits: Bool {
        template?.showsLastFourDigits ?? accountType.showsLastFourDigits
    }

    /// 名称非空且金额没填或可解析为非负值时允许保存。
    var isFormValid: Bool {
        isFormValid(locale: .current)
    }

    /// 使用与最终持久化一致的语言环境校验名称和金额；金额没填按 0 处理。
    ///
    /// - Parameters:
    ///   - locale: 解析金额使用的语言环境。
    ///   - fractionDigits: 金额允许的小数位数，取 `BookkeepingCurrency.inputFractionDigits(for:)`；默认是存储精度两位。
    func isFormValid(locale: Locale, fractionDigits: Int = 2) -> Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedName.isEmpty
            && Self.openingBalance(from: amountText, locale: locale, fractionDigits: fractionDigits) != nil
    }

    /// 解析新建账户的初始余额（或欠款、价值）：余额不是必填项，没填或只有空白时按 0 建。
    ///
    /// 账户创建表单、首次引导和持久化边界共用这条规则。
    /// - Parameters:
    ///   - amountText: 用户填的金额。
    ///   - locale: 解析金额使用的语言环境。
    ///   - fractionDigits: 金额允许的小数位数，无小数的币种传 0；默认是存储精度两位。
    /// - Returns: 初始金额；填了但不是合法的非负金额时返回 `nil`。
    static func openingBalance(from amountText: String, locale: Locale, fractionDigits: Int = 2) -> Decimal? {
        let trimmed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty
            ? 0
            : AccountAmountParser.amount(from: trimmed, locale: locale, fractionDigits: fractionDigits)
    }
}

/// 已有账户资料编辑期间持有的表单草稿。
struct AccountEditDraft: Identifiable, Equatable, Sendable {
    /// 被编辑账户的稳定标识。
    let id: UUID

    /// 当前账户类型；类型未知时编辑页仍允许修改名称和备注。
    let accountType: AccountType?

    /// 所属机构的模板标识。编辑页可以换成同一账户类型的另一家，用 `selectInstitution(_:locale:)` 改。
    private(set) var templateID: String?

    /// 用户编辑后的账户名称。
    var name: String

    /// 用户编辑后的可选备注。
    var note: String

    /// 用户编辑后的银行卡号后四位。
    var lastFourDigits: String

    /// 打开编辑页时账户是否填着卡号后四位。
    private let hadLastFourDigits: Bool

    /// 编辑页「计入净资产」开关：打开为计入，保存时取反写进 `Account.excludedFromNetWorth`。
    var countsTowardNetWorth: Bool

    /// 外币账户的币种；为空表示普通账户（账本币种）。只有账户还没有任何流水时才允许改，由仓库把关。
    var foreignCurrencyCode: String?

    /// 从已持久化账户创建资料草稿，不包含余额，避免绕过余额流水。
    ///
    /// 「计入净资产」和币种取账户当前的值，只改名称、备注的流程（例如语音）保存后不会动它们。
    init(account: Account) {
        id = account.id
        accountType = account.accountType
        templateID = account.templateID
        name = account.name
        note = account.note ?? ""
        lastFourDigits = account.lastFourDigits ?? ""
        hadLastFourDigits = account.lastFourDigits?.isEmpty == false
        countsTowardNetWorth = !account.excludedFromNetWorth
        foreignCurrencyCode = account.isForeignCurrency ? account.foreignCurrencyCode : nil
    }

    /// 当前所属机构的模板；没有模板或找不到时为 `nil`。
    var template: AccountTemplate? {
        AccountTemplate.template(id: templateID, matching: accountType)
    }

    /// 编辑页能不能改名称。
    var allowsCustomName: Bool {
        template?.allowsCustomName ?? accountType?.showsEditableName ?? true
    }

    /// 编辑页要不要填卡号后四位：信用支付没有卡，不填；以前填过的留着这一行，可以清掉。
    var showsLastFourDigits: Bool {
        guard accountType?.showsLastFourDigits == true else { return false }
        return !AccountTemplate.isPayLater(id: templateID) || hadLastFourDigits
    }

    /// 名称非空时允许提交；其他字段由持久化边界负责清理。
    var isFormValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 换成另一家机构，名称跟着换；余额、流水和账户类型不变。
    ///
    /// 只用于固定显示机构名称的银行卡、信用卡；类型对不上的模板忽略（储蓄卡和信用卡的余额方向相反，不能互换）。
    /// 选的就是当前机构时什么都不改，「其他信用支付」里用户自己填的名称得以保留。
    /// - Parameters:
    ///   - template: 选中的机构模板。
    ///   - locale: 名称使用的语言环境。
    mutating func selectInstitution(_ template: AccountTemplate, locale: Locale) {
        guard let accountType, accountType.showsInstitution, template.accountType == accountType,
              template.id != templateID else { return }
        templateID = template.id
        name = template.defaultAccountName(locale: locale)
    }
}
