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
            for (language, text) in Self.values(of: entry) where text.contains(names[language] ?? "\u{0}") {
                literal.append("\(key)（\(language)）")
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
}
