import SwiftUI

/// 应用界面语言偏好；跟随系统时保留系统提供的语言与地区环境。
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case simplifiedChinese = "zh-Hans"
    /// 繁体中文，给香港、台湾用户；文案用台湾通行的说法。
    case traditionalChinese = "zh-Hant"
    case english = "en"

    /// 在本机保存的语言偏好键，不修改系统或其他应用的语言。
    static let storageKey = "app.display.language"

    /// 读取已保存的界面语言偏好；未设置或值无法识别时回退到跟随系统。
    ///
    /// - Parameter defaults: 保存偏好的本机存储，测试时可注入隔离实例。
    /// - Returns: 当前生效的语言偏好。
    static func stored(in defaults: UserDefaults = .standard) -> AppLanguage {
        defaults.string(forKey: storageKey).flatMap(AppLanguage.init(rawValue:)) ?? .system
    }

    /// 选择项的稳定标识。
    var id: String { rawValue }

    /// 选择项标题的本地化资源键。
    var titleLocalizationKey: String {
        switch self {
        case .system: "profile.preference.system"
        case .simplifiedChinese: "profile.language.simplified_chinese"
        case .traditionalChinese: "profile.language.traditional_chinese"
        case .english: "profile.language.english"
        }
    }

    /// 根据选择解析语言；系统选项直接使用上层环境，避免缓存旧语言。
    func resolvedLocale(systemLocale: Locale) -> Locale {
        self == .system ? systemLocale : Locale(identifier: rawValue)
    }
}

extension Locale {
    /// 是否是繁体中文：写明了繁体（`zh-Hant`、`zh-Hant-HK`），或没写文字、按地区默认用繁体（`zh-TW`、`zh-HK`、`zh-MO`）。
    ///
    /// 要区分简繁体的地方（语音记账回复语言、语音识别语言）都用它判断，不要各处自己比较文字或地区。
    nonisolated var isTraditionalChinese: Bool {
        guard language.languageCode == .chinese else { return false }
        if let script = language.script {
            return script == .hanTraditional
        }
        // 没写文字时按地区补全，例如 zh-TW 补全为 zh-Hant-TW、zh 补全为 zh-Hans-CN
        return Locale.Language(identifier: language.maximalIdentifier).script == .hanTraditional
    }
}

/// 应用亮暗色偏好；系统选项不强制指定外观。
enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    /// 在本机保存的外观偏好键。
    static let storageKey = "app.display.appearance"

    /// 选择项的稳定标识。
    var id: String { rawValue }

    /// 选择项标题的本地化资源键。
    var titleLocalizationKey: String {
        switch self {
        case .system: "profile.preference.system"
        case .light: "profile.appearance.light"
        case .dark: "profile.appearance.dark"
        }
    }

    /// 系统选项返回空值，让窗口随系统外观变化。
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// 应用启动后首先展示的一级页面偏好；决定冷启动落点，并让对应 Tab 排在底部导航第一位。
enum AppStartPage: String, CaseIterable, Identifiable {
    /// 启动后进入记账页。
    case home
    /// 启动后进入账户列表。
    case accounts

    /// 在本机保存的启动页面偏好键。
    static let storageKey = "app.display.startPage"

    /// 选择项的稳定标识。
    var id: String { rawValue }

    /// 启动页面对应的一级 Tab。
    var tab: AppTab {
        switch self {
        case .home: .home
        case .accounts: .accounts
        }
    }

    /// 选择项标题直接沿用对应 Tab 的本地化资源键，保证与底部导航文案一致。
    var titleLocalizationKey: String { tab.titleLocalizationKey }

    /// 读取已保存的启动页面；未设置或值无法识别时回退到记账页。
    ///
    /// - Parameter defaults: 保存偏好的本机存储，测试时可注入隔离实例。
    /// - Returns: 当前生效的启动页面。
    static func stored(in defaults: UserDefaults = .standard) -> AppStartPage {
        defaults.string(forKey: storageKey).flatMap(AppStartPage.init(rawValue:)) ?? .home
    }
}

/// 全局正负颜色：账单结余、账户欠款、点数增减等带正负含义的金额都按它上色。
enum AmountColorConvention: String, CaseIterable, Identifiable {
    /// 正数红、负数绿，与国内行情的红涨绿跌一致；中国大陆地区的默认值。
    case positiveRed
    /// 正数绿、负数红；其他地区的默认值。
    case positiveGreen

    /// 在本机保存的正负颜色偏好键。
    static let storageKey = "app.display.amountColors"

    /// 用户没选过时按手机地区定的默认值：中国大陆（CN）为正数红，其他地区为正数绿。
    ///
    /// 全部 `@AppStorage(storageKey)` 的初始值都引用它，默认值只在这里计算；用户自己选过的值存在 `UserDefaults` 里，`@AppStorage` 优先读它，不受影响。
    /// - Parameter locale: 取地区的语言环境，默认是 `AppRegion.locale`（开发包可模拟别的地区）。
    /// - Returns: 该地区的默认正负颜色。
    static func regionDefault(locale: Locale = AppRegion.locale) -> AmountColorConvention {
        locale.region?.identifier == "CN" ? .positiveRed : .positiveGreen
    }

    /// 选择项的稳定标识。
    var id: String { rawValue }

    /// 选择项标题的本地化资源键。
    var titleLocalizationKey: String {
        switch self {
        case .positiveRed: "settings.amount_colors.positive_red"
        case .positiveGreen: "settings.amount_colors.positive_green"
        }
    }

    /// 某种正负语义是否用账本红。
    ///
    /// - Parameter tone: 金额的正负语义。
    /// - Returns: 用账本红为 `true`、账本绿为 `false`；中性不上色，返回 `nil`。
    func usesRed(for tone: AmountTone) -> Bool? {
        switch tone {
        case .positive: self == .positiveRed
        case .negative: self == .positiveGreen
        case .neutral: nil
        }
    }

    /// 某种正负语义对应的颜色；中性返回 `nil`，保持调用方原来的文字色。
    ///
    /// - Parameter tone: 金额的正负语义。
    func color(for tone: AmountTone) -> Color? {
        usesRed(for: tone).map { $0 ? Color(.ledgerRed) : Color(.ledgerGreen) }
    }
}

/// 在窗口根部应用显示偏好，使各 Tab 与其弹层共享同一语言和外观。
///
/// 开发包在开发页选了模拟地区时，语言环境里的地区也换成模拟地区（语言不变），金额、日期的写法跟着那个地区走。
struct AppDisplayPreferencesModifier: ViewModifier {
    @Environment(\.locale) private var systemLocale
    @AppStorage(AppLanguage.storageKey) private var language: AppLanguage = .system
    @AppStorage(AppAppearance.storageKey) private var appearance: AppAppearance = .system
    /// 开发页选的模拟地区；正式包里经 `AppRegion.effectiveOverride` 换算后始终不生效。
    @AppStorage(AppRegion.overrideStorageKey) private var regionOverride: String?

    func body(content: Content) -> some View {
        content
            .environment(
                \.locale,
                AppRegion.applying(
                    to: language.resolvedLocale(systemLocale: systemLocale),
                    overrideCode: AppRegion.effectiveOverride(stored: regionOverride)
                )
            )
            .preferredColorScheme(appearance.colorScheme)
    }
}
