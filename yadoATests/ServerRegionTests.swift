import Foundation
import Testing
@testable import yadoA

/// 覆盖线上按服务器地区分流：两套线上地址、App Store 地区到服务器地区的映射、读 App Store 地区超时后按手机地区判断、存取与退出后重置，以及 dev 环境不受影响。
@Suite("服务器地区", .serialized)
struct ServerRegionTests {
    /// 每个用例一份隔离的本机存储。
    ///
    /// - Parameter name: 用例名，拼进 suite 名区分。
    private func makeDefaults(_ name: String) throws -> UserDefaults {
        let suiteName = "ServerRegionTests.\(name)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @Test("美国那套沿用原来的线上地址")
    func globalKeepsExistingEndpoints() {
        let global = AuthConfig.prodGlobal
        #expect(global.endpoint == "https://accounts.yado1225.top")
        #expect(global.aiServiceEndpoint == "https://ai-api.yado1225.top")
        #expect(global.syncServiceEndpoint == "https://yadoa-api.yado1225.top")
        #expect(global.hubServiceEndpoint == "https://hub-api.yado1225.top")
        #expect(global.appId == "rgne9x102v0qrifpqakl6")
        #expect(global.redirectUri == "com.yado.yadoa://callback")
    }

    @Test("广州那套用 cn- 域名，应用 ID、回调地址、Apple 连接器和各开关与美国相同")
    func mainlandUsesCNDomains() {
        let global = AuthConfig.prodGlobal
        let mainland = AuthConfig.prodMainland
        #expect(mainland.endpoint == "https://cn-accounts.yado1225.top")
        #expect(mainland.aiServiceEndpoint == "https://cn-ai-api.yado1225.top")
        #expect(mainland.syncServiceEndpoint == "https://cn-yadoa-api.yado1225.top")
        #expect(mainland.hubServiceEndpoint == "https://cn-hub-api.yado1225.top")

        #expect(mainland.appId == global.appId)
        #expect(mainland.redirectUri == global.redirectUri)
        #expect(mainland.appleSocialConnectorID == global.appleSocialConnectorID)
        #expect(mainland.isAITraceConsentAvailable == global.isAITraceConsentAvailable)
        #expect(mainland.isEmailAccountAvailable == global.isEmailAccountAvailable)
        #expect(mainland.isPasswordChangeAvailable == global.isPasswordChangeAvailable)
        #expect(mainland.isOnboardingReplayAvailable == global.isOnboardingReplayAvailable)
        // 截图记账模板只跟 App 的 Bundle ID 有关，和服务器地区无关
        #expect(mainland.screenshotShortcutTemplateURL == global.screenshotShortcutTemplateURL)
        #expect(global.screenshotShortcutTemplateURL.hasPrefix("https://www.icloud.com/shortcuts/"))
        #expect(mainland.screenshotShortcutTemplateURLEnglish == global.screenshotShortcutTemplateURLEnglish)
        #expect(global.screenshotShortcutTemplateURLEnglish.hasPrefix("https://www.icloud.com/shortcuts/"))
        #expect(global.screenshotShortcutTemplateURLEnglish != global.screenshotShortcutTemplateURL)
        #expect(mainland.isVoiceTimingDetailAvailable == global.isVoiceTimingDetailAvailable)
    }

    @Test("线上按地区选地址，dev 环境不管地区都连 dev")
    func valuesFollowEnvironmentAndRegion() {
        #expect(AuthConfig.values(for: .prod, region: .global).endpoint == AuthConfig.prodGlobal.endpoint)
        #expect(AuthConfig.values(for: .prod, region: .mainland).endpoint == AuthConfig.prodMainland.endpoint)
        #expect(AuthConfig.values(for: .prod, region: .mainland).syncServiceEndpoint == AuthConfig.prodMainland.syncServiceEndpoint)
        for region in ServerRegion.allCases {
            let values = AuthConfig.values(for: .dev, region: region)
            #expect(values.endpoint == AuthConfig.dev.endpoint)
            #expect(values.aiServiceEndpoint == AuthConfig.dev.aiServiceEndpoint)
            #expect(values.syncServiceEndpoint == AuthConfig.dev.syncServiceEndpoint)
            #expect(values.hubServiceEndpoint == AuthConfig.dev.hubServiceEndpoint)
        }
    }

    @Test("只有 App Store 地区为中国大陆时连广州，港澳台、其他地区和读不到时连美国")
    func storefrontMapping() {
        #expect(ServerRegion.forStorefront(countryCode: "CHN") == .mainland)
        #expect(ServerRegion.forStorefront(countryCode: "chn") == .mainland)
        #expect(ServerRegion.forStorefront(countryCode: "USA") == .global)
        #expect(ServerRegion.forStorefront(countryCode: "HKG") == .global)
        #expect(ServerRegion.forStorefront(countryCode: "MAC") == .global)
        #expect(ServerRegion.forStorefront(countryCode: "TWN") == .global)
        #expect(ServerRegion.forStorefront(countryCode: "CN") == .global)
        #expect(ServerRegion.forStorefront(countryCode: "") == .global)
        #expect(ServerRegion.forStorefront(countryCode: nil) == .global)
    }

    @Test("开发页手动指定的地区优先于 App Store 地区和手机地区")
    func overrideWinsOverStorefront() {
        #expect(ServerRegion.resolved(storefront: .read("USA"), phoneRegionCode: "US", override: .mainland) == .mainland)
        #expect(ServerRegion.resolved(storefront: .read("CHN"), phoneRegionCode: "CN", override: .global) == .global)
        #expect(ServerRegion.resolved(storefront: .timedOut, phoneRegionCode: "CN", override: .global) == .global)
        #expect(ServerRegion.resolved(storefront: .read("CHN"), phoneRegionCode: "US", override: nil) == .mainland)
    }

    @Test("读到 App Store 地区时只看它，读到空值按美国，不看手机地区")
    func storefrontReadIgnoresPhoneRegion() {
        #expect(ServerRegion.resolved(storefront: .read("USA"), phoneRegionCode: "CN", override: nil) == .global)
        #expect(ServerRegion.resolved(storefront: .read(nil), phoneRegionCode: "CN", override: nil) == .global)
        #expect(ServerRegion.resolved(storefront: .read(nil), phoneRegionCode: nil, override: nil) == .global)
    }

    @Test("读 App Store 地区超时时按手机地区：只有中国大陆连广州")
    func timeoutFallsBackToPhoneRegion() {
        #expect(ServerRegion.resolved(storefront: .timedOut, phoneRegionCode: "CN", override: nil) == .mainland)
        #expect(ServerRegion.resolved(storefront: .timedOut, phoneRegionCode: "cn", override: nil) == .mainland)
        #expect(ServerRegion.resolved(storefront: .timedOut, phoneRegionCode: "US", override: nil) == .global)
        #expect(ServerRegion.resolved(storefront: .timedOut, phoneRegionCode: "HK", override: nil) == .global)
        #expect(ServerRegion.resolved(storefront: .timedOut, phoneRegionCode: "TW", override: nil) == .global)
        #expect(ServerRegion.resolved(storefront: .timedOut, phoneRegionCode: nil, override: nil) == .global)
    }

    @Test("限时内读到 App Store 地区时原样返回")
    func lookUpReturnsCountryCode() async {
        let lookup = await ServerRegion.lookUpStorefront(timeout: .seconds(5)) { "CHN" }
        #expect(lookup == .read("CHN"))
    }

    @Test("限时内读到空值时返回空值，不算超时")
    func lookUpReturnsNil() async {
        let lookup = await ServerRegion.lookUpStorefront(timeout: .seconds(5)) { nil }
        #expect(lookup == .read(nil))
        #expect(ServerRegion.resolved(storefront: lookup, phoneRegionCode: "CN", override: nil) == .global)
    }

    @Test("读取卡住时到点就返回超时，不等读取结束，再按手机地区判断")
    func lookUpTimesOutWithoutWaitingForStuckRead() async {
        let clock = ContinuousClock()
        let start = clock.now
        let lookup = await ServerRegion.lookUpStorefront(timeout: .milliseconds(50)) {
            // 模拟 StoreKit 卡住：远超时限才返回
            try? await Task.sleep(for: .seconds(30))
            return "USA"
        }
        let elapsed = clock.now - start
        #expect(lookup == .timedOut)
        #expect(elapsed < .seconds(5))
        #expect(ServerRegion.resolved(storefront: lookup, phoneRegionCode: "CN", override: nil) == .mainland)
        #expect(ServerRegion.resolved(storefront: lookup, phoneRegionCode: "US", override: nil) == .global)
    }

    @Test("没存过地区的老用户按美国；存下后读回，退出登录重置后回到美国")
    func storedRegionResetsAfterSignOut() throws {
        let defaults = try makeDefaults("reset")
        #expect(ServerRegion.stored(in: defaults) == .global)

        ServerRegion.save(.mainland, to: defaults)
        #expect(ServerRegion.stored(in: defaults) == .mainland)

        ServerRegion.reset(in: defaults)
        #expect(ServerRegion.stored(in: defaults) == .global)
        #expect(defaults.string(forKey: ServerRegion.storageKey) == nil)
    }

    @Test("存的值认不出时按美国")
    func unknownStoredValueFallsBackToGlobal() throws {
        let defaults = try makeDefaults("unknown")
        defaults.set("mars", forKey: ServerRegion.storageKey)
        #expect(ServerRegion.stored(in: defaults) == .global)
    }

    @Test("设置页按存的原始值换算地区，规则与读 UserDefaults 一致；两个地区各有自己的名称")
    func storedRawValueMatchesDefaults() {
        #expect(ServerRegion.stored(rawValue: nil) == .global)
        #expect(ServerRegion.stored(rawValue: "mars") == .global)
        #expect(ServerRegion.stored(rawValue: ServerRegion.mainland.rawValue) == .mainland)
        #expect(ServerRegion.global.settingsLocalizationKey != ServerRegion.mainland.settingsLocalizationKey)
    }

    @Test("重装后按凭证的签发方认回地区：cn-accounts 是广州，accounts 是美国，dev 和认不出的不认")
    func regionFromTokenIssuer() {
        #expect(ServerRegion.forIssuer("https://cn-accounts.yado1225.top/oidc", environment: .prod) == .mainland)
        #expect(ServerRegion.forIssuer("https://accounts.yado1225.top/oidc", environment: .prod) == .global)
        #expect(ServerRegion.forIssuer("https://accounts.yado1225.top", environment: .prod) == .global)
        // 只认前缀加斜杠，不能把别的主机名当成美国
        #expect(ServerRegion.forIssuer("https://accounts.yado1225.top.example.com/oidc", environment: .prod) == nil)
        #expect(ServerRegion.forIssuer("https://dev-accounts.yado1225.top/oidc", environment: .prod) == nil)
        #expect(ServerRegion.forIssuer("https://cn-accounts.yado1225.top/oidc", environment: .dev) == nil)
    }
}
