import Foundation
import Testing
@testable import yadoA

/// 开发页「模拟地区」：只换地区、不换语言，按地区决定的默认值跟着变；测试进程里不受本机留下的设置影响。
@Suite("模拟地区")
@MainActor
struct AppRegionTests {
    private let zhCN = Locale(identifier: "zh_CN")
    private let enUS = Locale(identifier: "en_US")

    @Test("套上模拟地区后地区和货币跟着变，语言不变")
    func applyingReplacesRegionAndKeepsLanguage() {
        let simulated = AppRegion.applying(to: zhCN, overrideCode: "US")
        #expect(simulated.region?.identifier == "US")
        #expect(simulated.currency?.identifier == "USD")
        #expect(simulated.language.languageCode == .chinese)
        // 界面文案仍按简体中文取
        #expect(Bundle.preferredLocalizations(from: ["en", "zh-Hans", "zh-Hant"], forPreferences: [simulated.identifier]) == ["zh-Hans"])
    }

    @Test("金额写法跟着模拟地区：德国用逗号作小数点")
    func applyingChangesNumberFormat() {
        let simulated = AppRegion.applying(to: enUS, overrideCode: "DE")
        let text = Decimal(string: "1234.5")!.formattedCurrency(locale: simulated, currencyCode: "EUR")
        #expect(text.contains("1.234,50"))
    }

    @Test("没选或代码不合法时原样返回")
    func applyingIgnoresMissingOrMalformedCode() {
        #expect(AppRegion.applying(to: zhCN, overrideCode: nil) == zhCN)
        #expect(AppRegion.applying(to: zhCN, overrideCode: "") == zhCN)
        #expect(AppRegion.applying(to: zhCN, overrideCode: "USA") == zhCN)
        #expect(AppRegion.applying(to: zhCN, overrideCode: "1A") == zhCN)
    }

    @Test("地区代码统一成两位大写")
    func normalizedCodeAcceptsOnlyTwoLetters() {
        #expect(AppRegion.normalizedCode("us") == "US")
        #expect(AppRegion.normalizedCode(" jp ") == "JP")
        #expect(AppRegion.normalizedCode(nil) == nil)
        #expect(AppRegion.normalizedCode("") == nil)
        #expect(AppRegion.normalizedCode("USA") == nil)
        #expect(AppRegion.normalizedCode("中国") == nil)
    }

    @Test("地区对应的货币")
    func currencyCodeForRegion() {
        #expect(AppRegion.currencyCode(forRegion: "JP") == "JPY")
        #expect(AppRegion.currencyCode(forRegion: "DE") == "EUR")
        #expect(AppRegion.currencyCode(forRegion: "GB") == "GBP")
        #expect(AppRegion.currencyCode(forRegion: "cn") == "CNY")
        #expect(AppRegion.currencyCode(forRegion: "USA") == nil)
    }

    @Test("开发页可选的每个地区，货币都能选作账本币种")
    func simulatedRegionsHaveSelectableCurrencies() {
        for code in AppRegion.simulatedRegionCodes {
            let currency = AppRegion.currencyCode(forRegion: code)
            #expect(currency.map(BookkeepingCurrency.isSelectable) == true, "\(code) 的货币 \(currency ?? "nil") 不可选")
        }
    }

    @Test("模拟地区决定空账本的默认币种和正负颜色默认值")
    func regionDefaultsFollowSimulatedRegion() {
        let japan = AppRegion.applying(to: zhCN, overrideCode: "JP")
        #expect(BookkeepingCurrency.regionDefault(locale: japan) == "JPY")
        #expect(BookkeepingCurrency.resolve(earliestAccountCode: nil, storedCode: nil, locale: japan) == "JPY")
        // 已有账户时账本币种不跟着地区变
        #expect(BookkeepingCurrency.resolve(earliestAccountCode: "CNY", storedCode: nil, locale: japan) == "CNY")
        #expect(AmountColorConvention.regionDefault(locale: japan) == .positiveGreen)

        let mainland = AppRegion.applying(to: enUS, overrideCode: "CN")
        #expect(AmountColorConvention.regionDefault(locale: mainland) == .positiveRed)
        #expect(PrivacyAgreementStore.requiresAgreement(region: mainland.region))
    }

    @Test("测试进程里忽略本机存的模拟地区")
    func overrideIsIgnoredWhileTesting() {
        #expect(AppRegion.effectiveOverride(stored: "US") == nil)
    }
}
