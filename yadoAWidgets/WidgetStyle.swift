import SwiftUI
import WidgetKit

/// 小组件的纸墨配色（`Assets.xcassets`），和 App 的 `PaperBackground` / `AccentColor` 一致；
/// 深色时纸面比 App 略亮一点，在深色桌面上不至于成一块黑洞。
enum WidgetPalette {
    /// 纸面底色。
    static let paper = Color("WidgetPaper")

    /// 墨色：主按钮、图标、手绘线。
    static let ink = Color("WidgetInk")

    /// 墨色按钮上的字和图标：纸色。
    static let onInk = Color("WidgetOnInk")
}

/// 小组件里的文字：按 App 的界面语言取，不跟系统语言（App 里可以单独设语言）。
enum WidgetText {
    /// 已解析的语言资源包。
    private static let bundleCache = NSCache<NSString, Bundle>()

    /// 取一条文案。
    ///
    /// - Parameters:
    ///   - key: `Localizable.xcstrings` 里的键。
    ///   - locale: App 的界面语言。
    static func string(_ key: String, locale: Locale) -> String {
        bundle(for: locale).localizedString(forKey: key, value: key, table: nil)
    }

    /// 取一条带占位符的文案并填好。
    ///
    /// - Parameters:
    ///   - key: `Localizable.xcstrings` 里的键。
    ///   - locale: App 的界面语言。
    ///   - arguments: 占位符的值。
    static func format(_ key: String, locale: Locale, _ arguments: CVarArg...) -> String {
        String(format: string(key, locale: locale), locale: locale, arguments: arguments)
    }

    /// 「N 笔」：英文区分单复数，中文都一样。
    ///
    /// - Parameters:
    ///   - count: 笔数。
    ///   - locale: App 的界面语言。
    static func entryCount(_ count: Int, locale: Locale) -> String {
        format(count == 1 ? "widget.count.one" : "widget.count.other", locale: locale, count)
    }

    /// 和 App 的 `AccountLocalization` 一样找对应语言的 `.lproj`。
    private static func bundle(for locale: Locale) -> Bundle {
        let cacheKey = locale.identifier as NSString
        if let cached = bundleCache.object(forKey: cacheKey) {
            return cached
        }
        let available = Bundle.main.localizations.filter { $0 != "Base" }
        let preferred = Bundle.preferredLocalizations(from: available, forPreferences: [locale.identifier]).first
        let bundle = preferred
            .flatMap { Bundle.main.path(forResource: $0, ofType: "lproj") }
            .flatMap(Bundle.init(path:))
            ?? .main
        bundleCache.setObject(bundle, forKey: cacheKey)
        return bundle
    }
}

extension WidgetSnapshot {
    /// 按系统这一刻要不要遮隐私内容，决定金额是数字还是「••••」。
    ///
    /// 手机锁着时（锁屏、待机显示）系统给小组件带上 `.privacy`，这时金额写成「••••」；用面容 ID 解锁后才显示数字。
    /// 金额文字另外标了 `privacySensitive`，万一系统没带 `.privacy`，锁着时也会被系统自己遮住。
    ///
    /// - Parameter reasons: 当前环境里的 `redactionReasons`。
    func maskingAmounts(when reasons: RedactionReasons) -> WidgetSnapshot {
        var snapshot = self
        snapshot.hidesAmounts = reasons.contains(.privacy)
        return snapshot
    }

    /// App 的界面语言。
    var locale: Locale {
        Locale(identifier: localeIdentifier)
    }

    /// 金额文字；遮住金额时是「••••」。
    ///
    /// - Parameters:
    ///   - value: 金额，支出为负时带负号，和首页列表一样。
    ///   - code: 币种；为空时用账本主货币。
    func money(_ value: Decimal, currencyCode code: String? = nil) -> String {
        guard !hidesAmounts else { return "••••" }
        return value.formatted(.currency(code: code ?? currencyCode).locale(locale))
    }

    /// 预算小组件里的金额：整数不带小数，和首页、预算页写法一样；遮住金额时是「••••」。
    ///
    /// - Parameter value: 金额，不带正负号。
    func budgetMoney(_ value: Decimal) -> String {
        guard !hidesAmounts else { return "••••" }
        return BudgetToday.money(value, locale: locale, currencyCode: currencyCode)
    }

    /// 锁屏圆形小组件里的短金额：不带货币符号和小数，大了用「1.2万」「1.2K」。
    ///
    /// - Parameter value: 金额。
    func shortAmount(_ value: Decimal) -> String {
        guard !hidesAmounts else { return "••" }
        return value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(locale))
    }

    /// 「12月支出」这样的标题。
    ///
    /// - Parameter figures: 这一刻的数字。
    func monthExpenseTitle(_ figures: Figures) -> String {
        var components = DateComponents()
        components.year = figures.day / 10_000
        components.month = figures.monthNumber
        components.day = 1
        let date = Calendar(identifier: .gregorian).date(from: components) ?? .now
        let monthName = date.formatted(.dateTime.month(.abbreviated).locale(locale))
        return WidgetText.format("widget.month.expense", locale: locale, monthName)
    }

    /// 「今天 ¥86.00 · 3 笔」。
    ///
    /// - Parameter figures: 这一刻的数字。
    func todaySummary(_ figures: Figures) -> String {
        WidgetText.format(
            "widget.today.summary",
            locale: locale,
            money(figures.todayExpense),
            WidgetText.entryCount(figures.todayCount, locale: locale)
        )
    }

    /// 文案。
    func text(_ key: String) -> String {
        WidgetText.string(key, locale: locale)
    }

    /// 带一个占位符的文案。
    ///
    /// - Parameters:
    ///   - key: `Localizable.xcstrings` 里的键。
    ///   - argument: 占位符的值。
    func format(_ key: String, _ argument: CVarArg) -> String {
        WidgetText.format(key, locale: locale, argument)
    }
}

/// 墨色实心圆按钮：麦克风、记一笔。
struct InkCircleIcon: View {
    /// SF Symbol 名称。
    let systemName: String

    /// 直径。
    let diameter: CGFloat

    var body: some View {
        Circle()
            .fill(WidgetPalette.ink)
            .widgetAccentable()
            .frame(width: diameter, height: diameter)
            .overlay {
                Image(systemName: systemName)
                    .font(.system(size: diameter * 0.42, weight: .semibold))
                    .foregroundStyle(WidgetPalette.onInk)
            }
            .accessibilityHidden(true)
    }
}

/// 分类图标：墨色线条图标垫一块随手涂的淡色底，和首页列表一样。
struct CategoryMark: View {
    /// 分类的 SF Symbol 名称。
    let systemName: String

    /// 色块边长。
    let size: CGFloat

    /// 笔迹种子；同一个分类总是同一块底。
    let seed: UInt64

    var body: some View {
        ZStack {
            HandDrawnBlob(seed: seed)
                .fill(WidgetPalette.ink.opacity(0.08))
            Image(systemName: systemName)
                .font(.system(size: size * 0.48, weight: .regular))
                .foregroundStyle(WidgetPalette.ink)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 手绘横线 / 竖线，墨色淡淡的。
struct InkRule: View {
    /// 笔迹种子。
    var seed: UInt64

    /// 走向。
    var axis: Axis = .horizontal

    /// 墨色深浅。
    var opacity: Double = 0.3

    var body: some View {
        HandDrawnRule(seed: seed, axis: axis)
            .stroke(WidgetPalette.ink.opacity(opacity), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
            .frame(width: axis == .vertical ? 3 : nil, height: axis == .horizontal ? 3 : nil)
            .accessibilityHidden(true)
    }
}

extension Font {
    /// 小组件里的金额：New York 衬线、等宽数字，和 App 一致。
    ///
    /// - Parameter size: 字号。
    static func widgetAmount(_ size: CGFloat) -> Font {
        .system(size: size, weight: .regular, design: .serif).monospacedDigit()
    }
}

extension View {
    /// 小组件的纸面背景；染色、透明主屏时系统会把它去掉，只留内容。
    func paperWidgetBackground() -> some View {
        containerBackground(for: .widget) {
            WidgetPalette.paper
        }
    }
}
