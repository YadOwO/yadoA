import Foundation

/// 手机所在地区。按地区决定的默认值（账本默认币种、正负颜色、要不要先同意隐私政策、语音是否先试粤语、
/// 查新版本用哪个商店）都从这里取，不要直接读 `Locale.current.region`。
///
/// 连 dev 环境的开发包可以在「我的 › 开发 › 地区」换成别的国家或地区，用来看海外用户看到的样子；
/// 只换地区，界面语言不变。DebugProd、正式包（Release）、UI 测试和单元测试里始终是手机的真实地区。
/// 按地区区分的账户模板也从这里取地区（`code`），开发页切地区才能一起看到效果。
nonisolated enum AppRegion {
    /// 开发页选的模拟地区（两位大写国家或地区代码，如 `US`）所用的 `UserDefaults` 键；跟随手机时不存。
    static let overrideStorageKey = "developer.region.override"

    /// 开发页里可选的模拟地区：中国大陆，以及计划上线的海外地区，再加一个用欧元、数字写法不同的德国。
    static let simulatedRegionCodes = ["CN", "HK", "TW", "US", "CA", "GB", "AU", "NZ", "SG", "JP", "KR", "DE"]

    /// 按地区取默认值时用的语言环境：手机的语言环境；开发包选了模拟地区时，把地区换成模拟地区。
    static var locale: Locale {
        applying(to: .current)
    }

    /// 当前生效的两位大写地区代码（如 `CN`、`US`）：手机地区，开发包选了模拟地区时为模拟地区。
    ///
    /// 新建账户和首次引导列哪些银行、钱包（`AccountTemplate.lineup(region:)`）按它决定；
    /// 不能用视图环境里的语言环境取地区，App 内选了界面语言时那里不带地区。取不到两位代码时为 `nil`。
    static var code: String? {
        normalizedCode(locale.region?.identifier)
    }

    /// 当前生效的模拟地区代码：只有连 dev 环境的开发包（Debug）会读本机存的值，其他包和测试进程里始终为 `nil`。
    static var overrideCode: String? {
        effectiveOverride(stored: UserDefaults.standard.string(forKey: overrideStorageKey))
    }

    /// 把本机存的模拟地区换成生效值。
    ///
    /// 根视图用 `@AppStorage(overrideStorageKey)` 观察存的值、再经它换算，切换后马上刷新。
    /// 只在连 dev 环境的开发包里生效：DebugProd 连的是线上数据，正式包更不能受开发设置影响。
    /// - Parameter stored: 本机存的地区代码。
    /// - Returns: dev 环境的 DEBUG 包、非测试进程里格式正确的大写代码；其他情况为 `nil`。
    static func effectiveOverride(stored: String?) -> String? {
        #if DEBUG
        guard AppEnvironment.current == .dev, !isRunningTests else { return nil }
        return normalizedCode(stored)
        #else
        return nil
        #endif
    }

    /// 把模拟地区套到一个语言环境上：语言和文字不变，地区换成模拟地区，跟着地区走的货币、数字写法也一起换。
    ///
    /// 系统会把它记成地区覆盖（例如 `zh_CN@rg=uszzzz`），界面文案仍按原来的语言取。
    /// - Parameters:
    ///   - locale: 原来的语言环境。
    ///   - overrideCode: 模拟地区代码；为 `nil` 或格式不对时原样返回 `locale`。
    /// - Returns: 换过地区的语言环境。
    static func applying(to locale: Locale, overrideCode: String? = overrideCode) -> Locale {
        guard let code = normalizedCode(overrideCode) else { return locale }
        var components = Locale.Components(locale: locale)
        components.region = Locale.Region(code)
        return Locale(components: components)
    }

    /// 某个地区默认用的货币代码，开发页提示「账本币种改成该地区货币」时用。
    ///
    /// - Parameter code: 两位国家或地区代码。
    /// - Returns: 该地区的 ISO 4217 货币代码；系统不认识时为 `nil`。
    static func currencyCode(forRegion code: String) -> String? {
        guard let code = normalizedCode(code) else { return nil }
        var components = Locale.Components(identifier: "en")
        components.region = Locale.Region(code)
        return Locale(components: components).currency?.identifier.uppercased()
    }

    /// 只接受两位 ASCII 字母的地区代码，统一成大写；空串和其他写法都当作没设。
    ///
    /// - Parameter code: 待检查的地区代码。
    /// - Returns: 大写的两位代码；不合法时为 `nil`。
    static func normalizedCode(_ code: String?) -> String? {
        guard let code else { return nil }
        let upper = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard upper.utf8.count == 2, upper.utf8.allSatisfy({ $0 >= 0x41 && $0 <= 0x5A }) else { return nil }
        return upper
    }

    #if DEBUG
    /// 是否在跑测试：单元测试的宿主进程会载入 XCTest、带 `XCTestConfigurationFilePath`，
    /// UI 测试和截图启动带 `--ui-testing-in-memory`。
    /// 这时忽略开发页留下的模拟地区，也不用下载过的机构名单（`AccountInstitutionCatalog`），测试结果不受开发者本机设置影响。
    static var isRunningTests: Bool {
        let processInfo = ProcessInfo.processInfo
        return processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
            || processInfo.arguments.contains("--ui-testing-in-memory")
    }
    #endif
}
