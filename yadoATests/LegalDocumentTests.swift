import Foundation
import Testing
@testable import yadoA

@Suite("协议入口")
struct LegalDocumentTests {
    /// 英文环境。
    private let english = Locale(identifier: "en")
    /// 简体中文环境。
    private let simplifiedChinese = Locale(identifier: "zh-Hans")
    /// 繁体中文环境；网站只有简体中文版，繁体界面也打开中文版。
    private let traditionalChinese = Locale(identifier: "zh-Hant")

    @Test("中文界面（含繁体）打开中文版，其他语言打开英文版；路径与网站、App Store Connect 填写的一致")
    func urlFollowsAppLanguage() {
        #expect(LegalDocument.privacy.url(locale: simplifiedChinese).absoluteString
            == "https://my.yadoapp.top/zh/legal/yadoa/privacy/")
        #expect(LegalDocument.terms.url(locale: english).absoluteString
            == "https://my.yadoapp.top/legal/yadoa/terms/")
        #expect(LegalDocument.sharing.url(locale: Locale(identifier: "zh-Hans-CN")).absoluteString
            == "https://my.yadoapp.top/zh/legal/yadoa/sharing/")
        #expect(LegalDocument.terms.url(locale: traditionalChinese).absoluteString
            == "https://my.yadoapp.top/zh/legal/yadoa/terms/")
        #expect(LegalDocument.sharing.url(locale: Locale(identifier: "ja")).absoluteString
            == "https://my.yadoapp.top/legal/yadoa/sharing/")
    }

    @Test("同意文案的链接地址能认回对应文档，其他地址不认")
    func linkURLRoundTrips() {
        for document in LegalDocument.allCases {
            #expect(LegalDocument(linkURL: document.linkURL) == document)
        }
        #expect(LegalDocument(linkURL: URL(string: "https://my.yadoapp.top/legal/yadoa/privacy/")!) == nil)
        #expect(LegalDocument(linkURL: URL(string: "yadoa-legal://unknown")!) == nil)
    }

    @Test("设置页的协议标题都有中英文和繁体中文文案")
    func titlesAreLocalized() {
        for document in LegalDocument.allCases {
            let key = document.titleLocalizationKey
            #expect(AccountLocalization.string(key, locale: english) != key)
            #expect(AccountLocalization.string(key, locale: simplifiedChinese) != key)
            #expect(AccountLocalization.string(key, locale: traditionalChinese) != key)
        }
    }

    @Test("登录页同意文案在中英文和繁体中文下都链到用户协议和隐私政策")
    func signInAgreementLinksBothDocuments() {
        for locale in [english, simplifiedChinese, traditionalChinese] {
            #expect(SignInAgreement.linkedDocuments(locale: locale) == [.terms, .privacy])
            // 解析后不应残留 Markdown 语法
            let plain = String(SignInAgreement.attributedText(locale: locale).characters)
            #expect(!plain.contains("]("))
            #expect(!plain.contains(LegalDocument.linkScheme))
        }
    }

    @Test("隐私政策同意卡文案在中英文和繁体中文下都链到用户协议和隐私政策")
    func privacyAgreementLinksBothDocuments() {
        for locale in [english, simplifiedChinese, traditionalChinese] {
            let documents = LegalDocument.linkedDocuments(in: "privacy.agreement.links", locale: locale)
            #expect(documents.contains(.terms))
            #expect(documents.contains(.privacy))
            let plain = String(LegalDocument.linkedText("privacy.agreement.links", locale: locale).characters)
            #expect(!plain.contains("]("))
        }
    }

    @Test("AI 记账说明的“发给谁”在两个服务器地区、中英文和繁体中文下都只链到第三方信息共享清单")
    func aiConsentRecipientLinksSharingList() {
        for region in ServerRegion.allCases {
            let key = region.aiConsentRecipientLocalizationKey
            for locale in [english, simplifiedChinese, traditionalChinese] {
                #expect(AccountLocalization.string(key, locale: locale) != key)
                #expect(LegalDocument.linkedDocuments(in: key, locale: locale) == [.sharing])
                let plain = String(LegalDocument.linkedText(key, locale: locale).characters)
                #expect(!plain.contains("]("))
            }
        }
    }

    @Test("AI 记账小卡和说明页在大陆三种语言下都写明 DeepSeek，以及它可能拿去改进模型；导入账单那句不提")
    func mainlandAIConsentNamesDeepSeek() {
        let region = ServerRegion.mainland
        for locale in [english, simplifiedChinese, traditionalChinese] {
            for key in [
                region.aiConsentPromptRecipientWithDeepSeekLocalizationKey,
                region.aiConsentRecipientLocalizationKey,
                "ai.consent.prompt.deepseekNote",
            ] {
                #expect(AccountLocalization.string(key, locale: locale).contains("DeepSeek"))
            }
            let billImport = AccountLocalization.string(region.aiConsentPromptRecipientLocalizationKey, locale: locale)
            #expect(!billImport.contains("DeepSeek"))
        }
        // 其他地区经 OpenRouter 转发，接收方没变，还是原来那句
        #expect(
            ServerRegion.global.aiConsentPromptRecipientWithDeepSeekLocalizationKey
                == ServerRegion.global.aiConsentPromptRecipientLocalizationKey
        )
    }
}
