import Foundation

/// 线上包连哪一套服务器：中国大陆的账号在广州（`cn-` 开头的域名），其他地区的账号在美国。
///
/// 两套服务器的账号和数据互不相通，所以地区在**登录时**按 App Store 地区（StoreKit `Storefront`）定下来，
/// 存在本机，到退出登录前都不变：出差、开 VPN、换 App Store 地区都不影响已登录的账号。退出登录或注销后清掉，
/// 下次登录重新判断。本机没存过（含这个功能上线前就已登录的老用户，他们的账号都在美国）一律按 `.global`。
///
/// 只影响线上环境（`AppEnvironment.prod`）；dev 环境只有 Mac mini 上一套服务，地区存了也不起作用，见 `AuthConfig.values(for:region:)`。
/// 和开发页「地区测试」里的 `AppRegion`（模拟手机地区，影响币种、金额写法）是两回事。
nonisolated enum ServerRegion: String, CaseIterable, Sendable {
    /// 美国服务器：中国大陆以外的所有地区，以及读不到 App Store 地区的情况。
    case global

    /// 广州服务器：App Store 地区为中国大陆（`CHN`）的账号。
    case mainland

    /// 本机存放已选定地区的 UserDefaults 键；值是 `rawValue`。
    static let storageKey = "auth.serverRegion"

    /// 当前选定的地区，读 `UserDefaults.standard`。
    static var current: ServerRegion {
        stored(in: .standard)
    }

    /// 读取存下的地区；没存过或存的值认不出时按 `.global`。
    ///
    /// - Parameter defaults: 存放地区的 UserDefaults。
    /// - Returns: 存下的地区。
    static func stored(in defaults: UserDefaults) -> ServerRegion {
        defaults.string(forKey: storageKey).flatMap(ServerRegion.init(rawValue:)) ?? .global
    }

    /// 存下登录时选定的地区。只能在未登录时调用：已登录时换地区，凭证就和服务器对不上了。
    ///
    /// - Parameters:
    ///   - region: 选定的地区。
    ///   - defaults: 存放地区的 UserDefaults。
    static func save(_ region: ServerRegion, to defaults: UserDefaults) {
        defaults.set(region.rawValue, forKey: storageKey)
    }

    /// 退出登录或注销后清掉存下的地区，回到默认的 `.global`，下次登录时重新判断。
    ///
    /// - Parameter defaults: 存放地区的 UserDefaults。
    static func reset(in defaults: UserDefaults) {
        defaults.removeObject(forKey: storageKey)
    }

    /// 按 App Store 地区判断该连哪套服务器。
    ///
    /// - Parameter countryCode: StoreKit `Storefront.countryCode`（ISO 3166-1 三位字母码，大陆是 `CHN`）；读不到时为 nil。
    /// - Returns: `CHN` 为 `.mainland`，其他地区或读不到时为 `.global`。
    static func forStorefront(countryCode: String?) -> ServerRegion {
        countryCode?.trimmingCharacters(in: .whitespaces).uppercased() == "CHN" ? .mainland : .global
    }

    /// 登录时最终采用的地区：开发页手动选过时用手动选的，否则按 App Store 地区判断。
    ///
    /// - Parameters:
    ///   - countryCode: StoreKit `Storefront.countryCode`；读不到时为 nil。
    ///   - override: 开发页手动选的地区；没选时为 nil（正式包恒为 nil）。
    /// - Returns: 本次登录要连的地区。
    static func resolved(storefrontCountryCode countryCode: String?, override: ServerRegion?) -> ServerRegion {
        override ?? forStorefront(countryCode: countryCode)
    }

    #if DEBUG
    /// 开发页手动指定地区时存放的 UserDefaults 键；没存表示登录时按 App Store 地区判断。
    ///
    /// 用来拿 DebugProd 包测大陆那套服务器。退出登录不清掉它，下次登录照样按它来。
    static let debugOverrideStorageKey = "developer.serverRegionOverride"
    #endif

    /// 开发页手动指定的地区；没指定或正式包为 nil。
    static var debugOverride: ServerRegion? {
        #if DEBUG
        UserDefaults.standard.string(forKey: debugOverrideStorageKey).flatMap(ServerRegion.init(rawValue:))
        #else
        nil
        #endif
    }

    /// 开发页显示用的本地化文案键。
    var localizationKey: String {
        switch self {
        case .global: "developer.serverRegion.global"
        case .mainland: "developer.serverRegion.mainland"
        }
    }
}
