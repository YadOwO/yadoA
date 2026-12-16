import Foundation
import Testing
@testable import yadoA

/// App 名只写在 `app.name` 一条里：其他文案用 `{app}` 占位，取文案时换成当前语言的 App 名，改名时只改一处。
@Suite("App 名占位符")
struct AppNameLocalizationTests {
    /// 三种界面语言。
    private static let localeIDs = ["en", "zh-Hans", "zh-Hant"]

    /// 系统直接读取、没法用占位符的文案，只能写 App 名本身。
    private static let literalKeys: Set<String> = [
        AccountLocalization.appNameKey,
        "shortcut.screenshot.description",
        "shortcut.screenshot.setup.back_tap.detail",
        // 英文分单复数，{app} 替换够不到变体里的文字，只能写名字
        "account.delete.summary.yadoa.synced_records",
        // 控制中心和快捷指令由系统直接显示，用不了 {app} 占位符
        "widget.control.newEntry.description",
        "widget.control.voice.description",
    ]

    @Test("文案里的 {app} 换成当前语言的 App 名", arguments: localeIDs)
    func replacesPlaceholder(localeID: String) {
        let locale = Locale(identifier: localeID)
        let appName = AccountLocalization.string(AccountLocalization.appNameKey, locale: locale)
        #expect(appName != AccountLocalization.appNameKey)
        for key in ["membership.name", "app_lock.locked.title", "settings.about.rateApp", "ai.product.yadoa"] {
            let text = AccountLocalization.string(key, locale: locale)
            #expect(!text.contains(AccountLocalization.appNamePlaceholder), "\(key)：\(text)")
            #expect(text.contains(appName), "\(key)：\(text)")
        }
        #expect(AccountLocalization.string("ai.product.yadoa", locale: locale) == appName)
    }

    @Test("带格式占位的文案也先换 App 名")
    func replacesPlaceholderBeforeFormatting() {
        let locale = Locale(identifier: "zh-Hans")
        let appName = AccountLocalization.string(AccountLocalization.appNameKey, locale: locale)
        let text = String(
            format: AccountLocalization.string("account.delete.summary.yadoa.synced_records", locale: locale),
            locale: locale,
            12
        )
        #expect(text.hasPrefix(appName))
        #expect(text.contains("12"))
    }

    @Test("除了没法用占位符的几条，文案里不直接写 App 名")
    func catalogUsesPlaceholderInsteadOfName() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "yadoA")
            .appending(path: "Localizable.xcstrings")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        let root = try #require(object as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        let appNameEntry = try #require(strings[AccountLocalization.appNameKey] as? [String: Any])
        let names = Self.values(of: appNameEntry)
        #expect(names.count == Self.localeIDs.count)

        var literal: [String] = []
        for (key, value) in strings where !Self.literalKeys.contains(key) {
            guard let entry = value as? [String: Any] else { continue }
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            for (language, localization) in localizations {
                guard let name = names[language] else { continue }
                if Self.texts(in: localization).contains(where: { $0.contains(name) }) {
                    literal.append("\(key)（\(language)）")
                }
            }
        }
        #expect(literal.isEmpty, "这些文案直接写了 App 名，改用 {app}：\(literal.sorted())")
    }

    /// 一条文案各语言的值，按语言代码索引。
    private static func values(of entry: [String: Any]) -> [String: String] {
        let localizations = entry["localizations"] as? [String: Any] ?? [:]
        return localizations.compactMapValues { localization in
            ((localization as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
        }
    }

    /// 一种语言下的全部文字：普通值，加上分单复数、分设备等 `variations` 里任意层级的值。
    private static func texts(in localization: Any) -> [String] {
        guard let node = localization as? [String: Any] else { return [] }
        var result: [String] = []
        if let value = (node["stringUnit"] as? [String: Any])?["value"] as? String {
            result.append(value)
        }
        let variations = node["variations"] as? [String: Any] ?? [:]
        for kind in variations.values {
            for variant in (kind as? [String: Any] ?? [:]).values {
                result.append(contentsOf: texts(in: variant))
            }
        }
        return result
    }
}
