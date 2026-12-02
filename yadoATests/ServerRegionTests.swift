import Foundation
import Testing
@testable import yadoA

/// 覆盖线上按服务器地区分流：两套线上地址、App Store 地区到服务器地区的映射、存取与退出后重置，以及 dev 环境不受影响。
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
        #expect(mainland.isScreenshotShortcutAvailable == global.isScreenshotShortcutAvailable)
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

    @Test("开发页手动指定的地区优先于 App Store 地区")
    func overrideWinsOverStorefront() {
        #expect(ServerRegion.resolved(storefrontCountryCode: "USA", override: .mainland) == .mainland)
        #expect(ServerRegion.resolved(storefrontCountryCode: "CHN", override: .global) == .global)
        #expect(ServerRegion.resolved(storefrontCountryCode: "CHN", override: nil) == .mainland)
        #expect(ServerRegion.resolved(storefrontCountryCode: nil, override: nil) == .global)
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
}
