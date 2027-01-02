import Foundation
import Testing
@testable import yadoA

/// 计划上线的海外地区。
private let overseasRegions = ["HK", "TW", "US", "CA", "GB", "AU", "NZ", "SG", "JP", "KR"]

/// 需要选机构的类型。
private let institutionTypes: [AccountType] = [.debitCard, .creditCard, .virtualAccount]

/// 按地区列出的账户模板：大陆不变，海外换成当地机构，老账户换地区后仍认得。
@Suite("账户模板按地区")
@MainActor
struct AccountTemplateRegionTests {
    @Test("大陆自带的列表和登记的模板一致")
    func mainlandLineupMatchesTemplates() {
        #expect(AccountType.debitCard.templates(region: "CN").map(\.id) == AccountTemplate.banks(for: .debitCard).map(\.id))
        #expect(AccountType.creditCard.templates(region: "CN").map(\.id) == AccountTemplate.creditInstitutions.map(\.id))
        #expect(AccountTemplate.featured(region: "CN").map(\.id) == ["virtualAccount.wechat", "virtualAccount.alipay"])
    }

    @Test("海外地区不出现微信、支付宝和大陆机构", arguments: overseasRegions)
    func overseasRegionsDropMainlandInstitutions(region: String) {
        let mainlandIDs = Set(
            (AccountTemplate.banks(for: .debitCard) + AccountTemplate.creditInstitutions + AccountTemplate.virtualAccounts)
                .map(\.id)
                .filter { !$0.hasSuffix(".other") && $0 != AccountTemplate.otherPayLater.id }
        )
        let listed = institutionTypes.flatMap { $0.templates(region: region) } + AccountTemplate.featured(region: region)
        #expect(listed.allSatisfy { !mainlandIDs.contains($0.id) })
    }

    @Test("海外地区银行和信用机构至少 6 家，末尾再加「其他」", arguments: overseasRegions)
    func overseasRegionsListLocalInstitutions(region: String) {
        for accountType in [AccountType.debitCard, .creditCard] {
            let templates = accountType.templates(region: region)
            #expect(templates.count >= 7)
            #expect(templates.last?.id == "\(accountType.rawValue).other")
            #expect(templates.allSatisfy { $0.accountType == accountType })
            #expect(Set(templates.map(\.id)).count == templates.count)
        }
        #expect(AccountTemplate.featured(region: region).isEmpty == false)
    }

    @Test("每个地区列出的模板都登记过，名称有英文、简体、繁体", arguments: ["CN"] + overseasRegions + ["DE"])
    func everyListedTemplateIsRegisteredAndLocalized(region: String) {
        let listed = AccountType.allCases.flatMap { $0.templates(region: region) }
            + AccountTemplate.featured(region: region)
        for template in listed {
            #expect(AccountTemplate.template(id: template.id) == template)
            for localeID in ["en", "zh-Hans", "zh-Hant"] {
                #expect(template.name(locale: Locale(identifier: localeID)) != template.nameLocalizationKey)
            }
        }
    }

    @Test("账户类型说明按地区换：大陆以外不提花呗、白条、云闪付；信用卡不用说明")
    func typeSubtitlesFollowRegion() {
        let chinese = Locale(identifier: "zh-Hans")
        #expect(AccountCategory.creditCard.subtitle(locale: chinese, region: "CN") == nil)
        #expect(AccountCategory.payLater.subtitle(locale: chinese, region: "CN") == "花呗、白条、抖音月付")
        #expect(AccountType.virtualAccount.subtitleLocalizationKey(region: "CN") == "account.type.virtualAccount.subtitle")
        for region in ["US", nil] as [String?] {
            #expect(AccountCategory.payLater.subtitle(locale: chinese, region: region) == "先买后付")
            #expect(AccountType.virtualAccount.subtitleLocalizationKey(region: region) == "account.type.virtualAccount.subtitle.overseas")
        }
        for region in ["CN", "US", nil] as [String?] {
            #expect(AccountType.investment.subtitleLocalizationKey(region: region) == "account.type.investment.subtitle")
        }
    }

    @Test("没有定制的地区只列跨国钱包，银行和信用卡只有「其他」")
    func otherRegionsUseInternationalLineup() {
        for region in ["DE", "FR", nil] as [String?] {
            #expect(AccountTemplate.featured(region: region).map(\.id) == [
                "virtualAccount.paypal", "virtualAccount.revolut", "virtualAccount.wise",
            ])
            #expect(AccountType.debitCard.templates(region: region).map(\.id) == ["debitCard.other"])
            #expect(AccountType.creditCard.templates(region: region).map(\.id) == ["creditCard.other"])
        }
    }

    @Test("模板编号全局唯一，按编号查不看地区")
    func templateLookupIgnoresRegion() throws {
        #expect(Set(AccountTemplate.all.map(\.id)).count == AccountTemplate.all.count)
        // 大陆建的账户换到美国以后，名称和图标照样认得
        let cmb = try #require(AccountListPresentation.template(id: "debitCard.cmb", accountType: .debitCard))
        #expect(cmb.brandImageName == "BrandCMB")
        // 美国的银行在大陆也认得，类型不对时不认
        #expect(AccountListPresentation.template(id: "creditCard.amex", accountType: .creditCard) != nil)
        #expect(AccountListPresentation.template(id: "creditCard.amex", accountType: .debitCard) == nil)
        // 类型的全部模板包括各地区的机构
        #expect(AccountType.debitCard.templates.map(\.id).contains("debitCard.chase"))
        #expect(AccountType.debitCard.templates.first?.id == "debitCard.icbc")
    }

    @Test("保存校验认所有地区的模板")
    func validationAcceptsTemplatesFromAnyRegion() throws {
        let chase = try #require(AccountTemplate.template(id: "debitCard.chase"))
        let draft = AccountDraft(accountType: .debitCard, template: chase, amountText: "100", locale: Locale(identifier: "en_US"))
        let account = try Account.validating(draft: draft, currencyCode: "USD", locale: Locale(identifier: "en_US"))
        #expect(account.templateID == "debitCard.chase")
        #expect(account.name == "Chase")
    }

    @Test("其他国家和地区：去掉手机所在的地区，大陆排最前，没定制的地区全都能选")
    func otherRegionCodesExcludeCurrentRegion() {
        #expect(AccountTemplate.otherRegionCodes(excluding: "US") == ["CN"] + overseasRegions.filter { $0 != "US" })
        #expect(AccountTemplate.otherRegionCodes(excluding: "CN") == overseasRegions)
        for region in ["DE", nil] as [String?] {
            #expect(AccountTemplate.otherRegionCodes(excluding: region) == ["CN"] + overseasRegions)
        }
        // 每个定制过的地区都有银行和信用卡可挑
        for category in [AccountCategory.debitCard, .creditCard, .virtualAccount] {
            #expect(AccountTemplate.otherRegionCodes(excluding: "DE", categories: [category]).count == 11)
        }
        // 信用支付只有几个地区有
        #expect(AccountTemplate.otherRegionCodes(excluding: "DE", categories: [.payLater]) == ["CN", "GB", "AU", "NZ"])
        // 投资账户各地一样，没有可挑的
        #expect(AccountTemplate.otherRegionCodes(excluding: "DE", categories: [.investment]).isEmpty)
    }

    @Test("从别的地区挑机构时不列「其他」，类型都对", arguments: ["CN"] + overseasRegions)
    func regionalTemplatesDropOther(region: String) {
        for category in AccountCategory.regional {
            let templates = category.regionalTemplates(region: region)
            #expect(templates.isEmpty == !category.isAvailable(region: region))
            #expect(templates.allSatisfy { $0.accountType == category.accountType && !$0.isOther })
            #expect(templates.map(\.id) == Array(category.templates(region: region).map(\.id).dropLast()))
        }
        #expect(AccountCategory.debitCard.regionalTemplates(region: "CN").first?.id == "debitCard.icbc")
        #expect(AccountCategory.virtualAccount.regionalTemplates(region: "CN").map(\.id) == [
            "virtualAccount.wechat", "virtualAccount.alipay",
        ])
    }

    @Test("信用卡只列银行，花呗、白条、月付单独一类，末尾各有「其他」")
    func payLaterIsSeparateFromCreditCards() {
        #expect(AccountCategory.creditCard.templates(region: "CN").map(\.id) == AccountTemplate.banks(for: .creditCard).map(\.id))
        let payLater: [String] = [
            "creditCard.huabei", "creditCard.baitiao", "creditCard.douyinyuefu", "creditCard.meituanyuefu",
            "creditCard.fenfu", "creditCard.suning", "creditCard.otherpaylater",
        ]
        #expect(AccountCategory.payLater.templates(region: "CN").map(\.id) == payLater)
        #expect(AccountCategory.payLater.templates(region: "GB").map(\.id) == ["creditCard.klarna", "creditCard.otherpaylater"])
        for region in ["US", "DE", nil] as [String?] {
            #expect(!AccountCategory.payLater.isAvailable(region: region))
            #expect(AccountCategory.creditCard.isAvailable(region: region))
        }
    }

    @Test("信用支付不填卡号后四位、名称固定；「其他信用支付」自己起名")
    func payLaterForm() throws {
        let locale = Locale(identifier: "zh-Hans")
        let huabei = AccountDraft(accountType: .creditCard, template: AccountTemplate.template(id: "creditCard.huabei"), locale: locale)
        #expect(!huabei.showsLastFourDigits)
        #expect(!huabei.allowsCustomName)

        var other = AccountDraft(accountType: .creditCard, template: .otherPayLater, locale: locale)
        #expect(!other.showsLastFourDigits)
        #expect(other.allowsCustomName)
        #expect(other.name == "信用支付")
        other.name = "携程拿去花"
        let account = try Account.validating(draft: other, currencyCode: "CNY", locale: locale)
        #expect(account.category == .payLater)
        #expect(account.accountType == .creditCard)
        #expect(account.localizedName(locale: locale) == "携程拿去花")

        // 重选当前机构不改自填名称，换成别的机构才跟着换
        var edit = AccountEditDraft(account: account)
        edit.selectInstitution(.otherPayLater, locale: locale)
        #expect(edit.name == "携程拿去花")
        let huabeiTemplate = try #require(AccountTemplate.template(id: "creditCard.huabei"))
        edit.selectInstitution(huabeiTemplate, locale: locale)
        #expect(edit.templateID == "creditCard.huabei")
        #expect(edit.name == huabeiTemplate.name(locale: locale))

        let card = AccountDraft(accountType: .creditCard, template: AccountTemplate.template(id: "creditCard.cmb"), locale: locale)
        #expect(card.showsLastFourDigits)
    }

    @Test("以前建成「其他银行」信用卡的，编辑时能换成抖音月付；填过的尾号还看得到")
    func creditCardCanSwitchToPayLater() throws {
        let locale = Locale(identifier: "zh-Hans")
        let other = try #require(AccountTemplate.template(id: "creditCard.other"))
        let douyin = try #require(AccountTemplate.template(id: "creditCard.douyinyuefu"))
        let account = try Account.validating(
            draft: AccountDraft(accountType: .creditCard, template: other, amountText: "300", locale: locale),
            currencyCode: "CNY", locale: locale
        )
        var draft = AccountEditDraft(account: account)
        #expect(draft.showsLastFourDigits)
        draft.selectInstitution(douyin, locale: locale)
        #expect(!draft.showsLastFourDigits)
        try account.applying(draft)
        #expect(account.category == .payLater)
        #expect(account.localizedName(locale: locale) == "抖音月付")
        #expect(account.balance == 300)

        account.lastFourDigits = "1234"
        #expect(AccountEditDraft(account: account).showsLastFourDigits)
    }

    @Test("地区名称有英文、简体、繁体", arguments: ["CN"] + overseasRegions)
    func regionNamesAreLocalized(region: String) {
        for localeID in ["en", "zh-Hans", "zh-Hant"] {
            let name = AccountTemplate.regionName(region, locale: Locale(identifier: localeID))
            #expect(name != region && !name.hasPrefix("account.region."))
        }
        #expect(AccountTemplate.regionName("CN", locale: Locale(identifier: "zh-Hans")) == "中国大陆")
        #expect(AccountTemplate.regionName("HK", locale: Locale(identifier: "zh-Hant")) == "香港")
    }

    @Test("语音上下文带手机所在地区能选的机构，每类末尾是「其他」")
    func voiceContextListsRegionalTemplates() {
        let english = Locale(identifier: "en")
        let us = VoiceSessionContext.accountTemplateOptions(region: "US", locale: english)
        let usIDs = us.map(\.id)
        #expect(usIDs.contains("debitCard.chase"))
        #expect(usIDs.contains("creditCard.amex"))
        #expect(usIDs.contains("virtualAccount.venmo"))
        #expect(usIDs.contains("investment.stock"))
        #expect(!usIDs.contains("debitCard.cmb"))
        #expect(!usIDs.contains("virtualAccount.wechat"))
        #expect(us.first { $0.id == "debitCard.chase" }?.name == "Chase")
        for type in ["virtualAccount", "debitCard", "creditCard", "investment"] {
            #expect(usIDs.last { $0.hasPrefix("\(type).") } == "\(type).other")
        }
        #expect(Set(usIDs).count == usIDs.count)

        let mainland = VoiceSessionContext.accountTemplateOptions(region: "CN", locale: Locale(identifier: "zh-Hans"))
        #expect(mainland.map(\.id).contains("debitCard.cmb"))
        #expect(mainland.map(\.id).contains("creditCard.huabei"))
        #expect(mainland.allSatisfy { !$0.name.isEmpty && $0.name.count <= VoiceSessionLimits.maxOptionNameLength })
    }
}
