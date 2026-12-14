import Foundation
import Testing
@testable import yadoA

@Suite("ICP 备案号展示")
struct ICPBeianTests {
    @Test("备案编号与工信部查询链接准确无误")
    func filingMetadataIsExpected() {
        #expect(ICPBeian.number == "湘ICP备2026061638号-1A")
        #expect(ICPBeian.url.absoluteString == "https://beian.miit.gov.cn")
    }

    @Test("中国大陆地区始终展示备案号，港澳台、海外及未知地区未登录大陆服务器时不展示")
    func regionVisibilityRules() {
        #expect(ICPBeian.isShown(region: .chinaMainland, isSignedIn: false, serverRegion: .global))
        #expect(ICPBeian.isShown(region: .chinaMainland, isSignedIn: true, serverRegion: .global))
        #expect(ICPBeian.isShown(region: .chinaMainland, isSignedIn: true, serverRegion: .mainland))

        let hiddenRegions: [Locale.Region?] = [
            .unitedStates,
            Locale.Region("HK"),
            Locale.Region("TW"),
            Locale.Region("MO"),
            Locale.Region("JP"),
            nil,
        ]
        for region in hiddenRegions {
            #expect(!ICPBeian.isShown(region: region, isSignedIn: false, serverRegion: .global))
            #expect(!ICPBeian.isShown(region: region, isSignedIn: true, serverRegion: .global))
        }
    }

    @Test("非大陆系统地区但已登录大陆服务器时展示备案号，未登录时残留的大陆服务器标记不生效")
    func mainlandServerAccountVisibilityRules() {
        #expect(ICPBeian.isShown(region: .unitedStates, isSignedIn: true, serverRegion: .mainland))
        #expect(ICPBeian.isShown(region: Locale.Region("HK"), isSignedIn: true, serverRegion: .mainland))
        #expect(ICPBeian.isShown(region: nil, isSignedIn: true, serverRegion: .mainland))

        #expect(!ICPBeian.isShown(region: .unitedStates, isSignedIn: false, serverRegion: .mainland))
        #expect(!ICPBeian.isShown(region: Locale.Region("TW"), isSignedIn: false, serverRegion: .mainland))
        #expect(!ICPBeian.isShown(region: nil, isSignedIn: false, serverRegion: .mainland))
    }

    @Test("无障碍提示文案在中英文和繁体中文下齐全且未残留键名")
    func hintIsLocalized() {
        let locales: [Locale] = [
            Locale(identifier: "en"),
            Locale(identifier: "zh-Hans"),
            Locale(identifier: "zh-Hant"),
        ]
        for locale in locales {
            let value = AccountLocalization.string(ICPBeian.hintLocalizationKey, locale: locale)
            #expect(value != ICPBeian.hintLocalizationKey)
            #expect(!value.isEmpty)
        }
    }
}
