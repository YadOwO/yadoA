import Foundation

/// 某个地区建账户时列出的机构：常用钱包、银行、信用卡发卡机构和首次引导里的快捷账户。
///
/// 只决定「列出哪些」。模板本身（名称、图标）在 `AccountTemplate.all` 里统一登记，不随地区变：
/// 账户靠模板编号找名称和图标，换了地区或出国以后，老账户照样显示原来的机构。
struct AccountTemplateLineup: Sendable {
    /// 常用钱包或储值卡的机构代码，按显示顺序；排在新建账户页最前面，点了直接进表单。
    let walletCodes: [String]

    /// 储蓄卡可选的银行代码，按显示顺序；末尾会自动补上「其他银行」。
    let bankCodes: [String]

    /// 信用账户可选的机构代码（发卡机构、先买后付或银行），按显示顺序；末尾会自动补上「其他」。
    let creditCodes: [String]

    /// 首次引导里现金之后列出的快捷账户模板编号，只放不用再选机构、名字也不用改的钱包或先买后付。
    let onboardingTemplateIDs: [String]
}

extension AccountTemplate {
    // MARK: - 按地区列出

    /// 取某个地区建账户时列出的机构。
    ///
    /// 中国大陆保持原来的微信、支付宝、花呗和国内银行；计划上线的海外地区按当地习惯换成当地的银行和钱包，
    /// 不再出现微信、支付宝；其他地区只列 PayPal 等跨国钱包，银行和信用卡选「其他」。
    /// - Parameter region: 两位大写地区代码，通常取 `AppRegion.code`；取不到地区（`nil`）时和未定制的地区一样处理。
    /// - Returns: 该地区的机构列表。
    static func lineup(region: String?) -> AccountTemplateLineup {
        region.flatMap { regionLineups[$0] } ?? internationalLineup
    }

    /// 新建账户页最前面的常用账户：该地区的钱包，点了直接进表单，不用先选「虚拟账户」。
    ///
    /// - Parameter region: 两位大写地区代码，通常取 `AppRegion.code`。
    /// - Returns: 按显示顺序排列的钱包模板。
    static func featured(region: String?) -> [AccountTemplate] {
        lineup(region: region).walletCodes.compactMap { template(id: "\(AccountType.virtualAccount.rawValue).\($0)") }
    }

    /// 某个地区、某个账户类型在新建账户页上可选的模板；没有模板的类型为空。
    ///
    /// - Parameters:
    ///   - accountType: 账户类型。
    ///   - region: 两位大写地区代码，通常取 `AppRegion.code`。
    /// - Returns: 按显示顺序排列的模板，需要选机构的类型末尾都有「其他」。
    static func templates(for accountType: AccountType, region: String?) -> [AccountTemplate] {
        let lineup = lineup(region: region)
        let codes: [String]
        switch accountType {
        case .debitCard: codes = lineup.bankCodes
        case .creditCard: codes = lineup.creditCodes
        case .virtualAccount: codes = lineup.walletCodes
        case .investment: return investments
        case .cash, .liability, .receivable, .customAsset: return []
        }
        return (codes + [otherCode]).compactMap { template(id: "\(accountType.rawValue).\($0)") }
    }

    // MARK: - 其他国家和地区

    /// 单独定了机构列表的地区，按「其他国家和地区」页的显示顺序：大陆在前，其余按计划上线的顺序。
    static let customizedRegionCodes = ["CN", "HK", "TW", "US", "CA", "GB", "AU", "NZ", "SG", "JP", "KR"]

    /// 账户能挑别处机构的类型：银行、信用卡、钱包随地区变；投资账户各地一样，不用挑。
    static let regionalAccountTypes: [AccountType] = [.virtualAccount, .debitCard, .creditCard]

    /// 「其他国家和地区」页能选的地区：单独定了列表的地区，去掉手机所在的地区。
    ///
    /// 给在两个地方都有账户的人用，例如在美国生活、手里还有国内的招行卡和微信。
    /// - Parameters:
    ///   - region: 手机所在地区（`AppRegion.code`）；不在列表里时所有定了列表的地区都能选。
    ///   - accountType: 只要能列出这种账户的地区；为 `nil` 时不限。不在 `regionalAccountTypes` 里的类型
    ///     （例如投资账户）各地一样，返回空列表。
    /// - Returns: 按显示顺序排列的两位大写地区代码。
    static func otherRegionCodes(excluding region: String?, accountType: AccountType? = nil) -> [String] {
        if let accountType, !regionalAccountTypes.contains(accountType) { return [] }
        return customizedRegionCodes.filter { code in
            code != region && (accountType.map { !regionalTemplates(for: $0, region: code).isEmpty } ?? true)
        }
    }

    /// 地区在「其他国家和地区」页上的名称，例如「中国大陆」「美国」。
    ///
    /// 用自己写的文案而不是系统的地区名：系统简体中文把香港写成「中国香港特别行政区」，太长，也和繁体的叫法对不上。
    /// - Parameters:
    ///   - code: 两位大写地区代码，取自 `customizedRegionCodes`。
    ///   - locale: 界面语言环境。
    /// - Returns: 本地化名称；没写文案的地区退回系统名称，再不行就是代码本身。
    static func regionName(_ code: String, locale: Locale) -> String {
        let key = "account.region.\(code)"
        let name = AccountLocalization.string(key, locale: locale)
        return name != key ? name : (locale.localizedString(forRegionCode: code) ?? code)
    }

    /// 别的地区某个类型的机构，不含末尾的「其他」：本地区的列表里已经有「其他」，从别处挑时只列真实的机构。
    ///
    /// - Parameters:
    ///   - accountType: 账户类型。
    ///   - region: 两位大写地区代码。
    /// - Returns: 按显示顺序排列的模板。
    static func regionalTemplates(for accountType: AccountType, region: String) -> [AccountTemplate] {
        templates(for: accountType, region: region).filter { $0.id != "\(accountType.rawValue).\(otherCode)" }
    }

    // MARK: - 全部模板

    /// 所有地区用到的模板，大陆的排在最前面。
    ///
    /// 保存校验、按编号找名称和图标、语音建账户都查这里，不看当前地区：在哪个地区建的账户，换地区以后都要认得。
    /// 已经发出去的模板编号只能加，不能删也不能改，否则老账户会丢图标、保存校验不过。
    static let all: [AccountTemplate] = {
        let mainland = banks(for: .debitCard) + creditInstitutions + virtualAccounts + investments
        let overseasBanks = overseasBankCodes.flatMap { code in
            [AccountType.debitCard, .creditCard].map { accountType in
                AccountTemplate(
                    id: "\(accountType.rawValue).\(code)",
                    accountType: accountType,
                    nameLocalizationKey: "account.template.bank.\(code)",
                    symbolName: "building.columns.fill",
                    brandImageName: overseasBrandImageName(code)
                )
            }
        }
        let overseasCredit = overseasCreditIssuerCodes.map { code in
            AccountTemplate(
                id: "\(AccountType.creditCard.rawValue).\(code)",
                accountType: .creditCard,
                nameLocalizationKey: "account.template.credit.\(code)",
                symbolName: "creditcard.fill",
                brandImageName: overseasBrandImageName(code)
            )
        }
        let overseasWallets = overseasWalletCodes.map { code in
            AccountTemplate(
                id: "\(AccountType.virtualAccount.rawValue).\(code)",
                accountType: .virtualAccount,
                nameLocalizationKey: "account.template.virtual.\(code)",
                symbolName: AccountType.virtualAccount.symbolName,
                brandImageName: overseasBrandImageName(code)
            )
        }
        return mainland + overseasBanks + overseasCredit + overseasWallets
    }()

    /// 海外机构的官方 logo 在 Asset Catalog `BrandLogos/Overseas` 里，名为 `Brand-<代码>`；没有 logo 的机构用 SF Symbol。
    ///
    /// - Parameter code: 机构代码。
    /// - Returns: 图片名；该机构没有 logo 时为 `nil`。
    private static func overseasBrandImageName(_ code: String) -> String? {
        overseasCodesWithoutLogo.contains(code) ? nil : "Brand-\(code)"
    }

    /// 还没有官方 logo 的海外机构代码，显示通用图标。
    private static let overseasCodesWithoutLogo: Set<String> = []

    /// 按编号查模板，不分地区。
    ///
    /// - Parameter id: 模板编号，例如 `debitCard.chase`。
    /// - Returns: 登记过的模板；不认识的编号为 `nil`。
    static func template(id: String) -> AccountTemplate? {
        templatesByID[id]
    }

    /// 模板编号到模板的索引，账户列表每一行都要查，避免逐个比较。
    private static let templatesByID: [String: AccountTemplate] = Dictionary(
        all.map { ($0.id, $0) },
        uniquingKeysWith: { first, _ in first }
    )

    /// 每个需要选机构的类型都有的兜底模板代码。
    private static let otherCode = "other"

    // MARK: - 海外机构

    /// 海外银行代码：每家都同时登记储蓄卡和信用卡模板，名称键为 `account.template.bank.<代码>`。
    ///
    /// 同一家银行在几个地区都有时共用一个代码（如汇丰、花旗、星展）。
    private static let overseasBankCodes = [
        // 香港
        "hsbc", "hangseng", "bochk", "sc", "bea", "dbs", "citi", "za", "mox",
        // 台湾
        "ctbc", "cathay", "esun", "taishin", "fubon", "mega", "firstbank", "sinopac", "chunghwapost",
        // 美国
        "chase", "bofa", "wellsfargo", "usbank", "capitalone", "pnc", "chime",
        // 加拿大
        "rbc", "td", "scotiabank", "bmo", "cibc", "nbc", "desjardins", "tangerine",
        // 英国
        "barclays", "lloyds", "natwest", "santander", "nationwide", "halifax", "monzo", "starling",
        // 澳大利亚、新西兰
        "commbank", "westpac", "anz", "nab", "ing", "macquarie", "bendigo", "ubank",
        "asb", "bnz", "kiwibank", "tsb",
        // 新加坡
        "posb", "ocbc", "uob", "trust",
        // 日本
        "mufg", "smbc", "mizuho", "yucho", "rakutenbank", "sbi", "resona", "paypaybank",
        // 韩国
        "kb", "shinhan", "woori", "hana", "nh", "ibk", "kakaobank", "tossbank"
    ]

    /// 海外只发信用卡或做先买后付的机构代码，只登记信用账户模板，名称键为 `account.template.credit.<代码>`。
    private static let overseasCreditIssuerCodes = [
        "amex", "discover", "applecard", "barclaycard", "klarna", "afterpay", "zip", "pcfinancial",
        "rakutencard", "smcc", "jcb", "aeon", "epos", "dcard", "saison",
        "shinhancard", "samsungcard", "kbcard", "hyundaicard", "lottecard", "hanacard", "wooricard", "bccard"
    ]

    /// 海外钱包和储值卡代码，只登记虚拟账户模板，名称键为 `account.template.virtual.<代码>`。
    private static let overseasWalletCodes = [
        "octopus", "payme", "bocpay",
        "linepay", "jkopay", "easycard", "ipass",
        "paypal", "venmo", "cashapp", "revolut", "wise",
        "paylah", "grabpay", "shopeepay", "ezlink",
        "paypay", "suica", "rakutenpay", "dbarai",
        "kakaopay", "naverpay", "tosspay"
    ]

    // MARK: - 各地区列表

    /// 中国大陆：沿用原来的列表和顺序。
    private static let mainlandLineup = AccountTemplateLineup(
        walletCodes: ["wechat", "alipay"],
        bankCodes: ["icbc", "ccb", "abc", "boc", "cmb", "bocom", "citic", "spdb", "ceb", "cgb"],
        creditCodes: ["huabei", "baitiao", "suning", "icbc", "ccb", "abc", "boc", "cmb", "bocom", "citic", "spdb", "ceb", "cgb"],
        onboardingTemplateIDs: ["virtualAccount.wechat", "virtualAccount.alipay", "creditCard.huabei"]
    )

    /// 没有单独定制的地区：只列跨国钱包，银行和信用卡选「其他」。
    private static let internationalLineup = AccountTemplateLineup(
        walletCodes: ["paypal", "revolut", "wise"],
        bankCodes: [],
        creditCodes: [],
        onboardingTemplateIDs: ["virtualAccount.paypal"]
    )

    /// 计划上线的地区各自的列表，键为两位大写地区代码。
    private static let regionLineups: [String: AccountTemplateLineup] = [
        "CN": mainlandLineup,
        "HK": AccountTemplateLineup(
            walletCodes: ["octopus", "payme", "bocpay"],
            bankCodes: ["hsbc", "hangseng", "bochk", "sc", "bea", "dbs", "citi", "za", "mox"],
            creditCodes: ["hsbc", "hangseng", "bochk", "sc", "citi", "bea", "dbs", "amex"],
            onboardingTemplateIDs: ["virtualAccount.octopus", "virtualAccount.payme"]
        ),
        "TW": AccountTemplateLineup(
            walletCodes: ["linepay", "jkopay", "easycard", "ipass"],
            bankCodes: ["ctbc", "cathay", "esun", "taishin", "fubon", "mega", "firstbank", "chunghwapost"],
            creditCodes: ["ctbc", "cathay", "esun", "taishin", "fubon", "sinopac", "firstbank", "mega"],
            onboardingTemplateIDs: ["virtualAccount.linepay", "virtualAccount.jkopay", "virtualAccount.easycard"]
        ),
        "US": AccountTemplateLineup(
            walletCodes: ["paypal", "venmo", "cashapp"],
            bankCodes: ["chase", "bofa", "wellsfargo", "citi", "usbank", "capitalone", "pnc", "chime"],
            creditCodes: ["chase", "amex", "citi", "capitalone", "discover", "bofa", "wellsfargo", "applecard"],
            onboardingTemplateIDs: ["virtualAccount.paypal", "virtualAccount.venmo"]
        ),
        "CA": AccountTemplateLineup(
            walletCodes: ["paypal"],
            bankCodes: ["rbc", "td", "scotiabank", "bmo", "cibc", "nbc", "desjardins", "tangerine"],
            creditCodes: ["rbc", "td", "scotiabank", "bmo", "cibc", "amex", "pcfinancial", "tangerine"],
            onboardingTemplateIDs: ["virtualAccount.paypal"]
        ),
        "GB": AccountTemplateLineup(
            walletCodes: ["paypal", "revolut", "wise"],
            bankCodes: ["barclays", "hsbc", "lloyds", "natwest", "santander", "nationwide", "halifax", "monzo", "starling"],
            creditCodes: ["amex", "barclaycard", "hsbc", "lloyds", "natwest", "santander", "capitalone", "klarna"],
            onboardingTemplateIDs: ["virtualAccount.paypal", "virtualAccount.revolut"]
        ),
        "AU": AccountTemplateLineup(
            walletCodes: ["paypal"],
            bankCodes: ["commbank", "westpac", "anz", "nab", "ing", "macquarie", "bendigo", "ubank"],
            creditCodes: ["commbank", "westpac", "anz", "nab", "amex", "afterpay", "zip"],
            onboardingTemplateIDs: ["virtualAccount.paypal", "creditCard.afterpay"]
        ),
        "NZ": AccountTemplateLineup(
            walletCodes: ["paypal"],
            bankCodes: ["anz", "asb", "westpac", "bnz", "kiwibank", "tsb"],
            creditCodes: ["anz", "asb", "westpac", "bnz", "kiwibank", "amex", "afterpay"],
            onboardingTemplateIDs: ["virtualAccount.paypal"]
        ),
        "SG": AccountTemplateLineup(
            walletCodes: ["paylah", "grabpay", "shopeepay", "ezlink"],
            bankCodes: ["dbs", "posb", "ocbc", "uob", "sc", "citi", "hsbc", "trust"],
            creditCodes: ["dbs", "ocbc", "uob", "citi", "sc", "hsbc", "amex", "trust"],
            onboardingTemplateIDs: ["virtualAccount.paylah", "virtualAccount.grabpay"]
        ),
        "JP": AccountTemplateLineup(
            walletCodes: ["paypay", "suica", "rakutenpay", "dbarai"],
            bankCodes: ["mufg", "smbc", "mizuho", "yucho", "rakutenbank", "sbi", "resona", "paypaybank"],
            creditCodes: ["rakutencard", "smcc", "jcb", "aeon", "epos", "dcard", "saison", "amex"],
            onboardingTemplateIDs: ["virtualAccount.paypay", "virtualAccount.suica"]
        ),
        "KR": AccountTemplateLineup(
            walletCodes: ["kakaopay", "naverpay", "tosspay"],
            bankCodes: ["kb", "shinhan", "woori", "hana", "nh", "ibk", "kakaobank", "tossbank"],
            creditCodes: ["shinhancard", "samsungcard", "kbcard", "hyundaicard", "lottecard", "hanacard", "wooricard", "bccard"],
            onboardingTemplateIDs: ["virtualAccount.kakaopay", "virtualAccount.naverpay"]
        )
    ]
}
