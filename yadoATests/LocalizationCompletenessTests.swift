import Foundation
import Testing

/// 文案目录的完整性：面向用户的每条文案都要有英文、简体、繁体三种。
///
/// App 按语言取文案时不会退回英文，漏了哪种语言，界面上就会直接露出文案键名。
/// 直接读源码里的 `.xcstrings`，和 `SyncChangeTrackerTests` 读源码的做法一样。
@Suite("文案三种语言齐全")
struct LocalizationCompletenessTests {
    /// 每条文案都要有的语言。
    private static let requiredLanguages = ["en", "zh-Hans", "zh-Hant"]

    /// 不需要翻译的条目：只给系统用，不出现在界面上。
    private static let exemptKeys: Set<String> = ["CFBundleName"]

    @Test(
        "每条面向用户的文案都有英文、简体、繁体",
        arguments: [
            "yadoA/Localizable.xcstrings",
            "yadoA/InfoPlist.xcstrings",
            "yadoA/AppShortcuts.xcstrings",
            "yadoAWidgets/Localizable.xcstrings"
        ]
    )
    func everyEntryHasAllLanguages(catalog: String) throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: catalog)
        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data)
        let root = try #require(object as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])

        var missing: [String] = []
        for (key, value) in strings {
            guard let entry = value as? [String: Any], Self.needsTranslation(key: key, entry: entry) else { continue }
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            let absent = Self.requiredLanguages.filter { localizations[$0] == nil }
            if !absent.isEmpty {
                missing.append("\(key)（缺 \(absent.joined(separator: "、"))）")
            }
        }

        #expect(missing.isEmpty, "\(catalog) 里缺语言的文案：\(missing.sorted())")
    }

    @Test("订阅名称输入框占位用中性示例，三种语言都不拿 ChatGPT 举例")
    func subscriptionNamePlaceholderIsNeutral() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "yadoA/Localizable.xcstrings")
        let data = try Data(contentsOf: url)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        let entry = try #require(strings["subscription.edit.name.placeholder"] as? [String: Any])
        let localizations = try #require(entry["localizations"] as? [String: Any])

        var values: [String: String] = [:]
        for language in Self.requiredLanguages {
            let localization = try #require(localizations[language] as? [String: Any])
            let unit = try #require(localization["stringUnit"] as? [String: Any])
            values[language] = try #require(unit["value"] as? String)
        }
        #expect(values["en"] == "Name, e.g. Netflix")
        #expect(values["zh-Hans"] == "名称，例如 爱奇艺 VIP 会员")
        #expect(values["zh-Hant"] == "名稱，例如 Netflix 會員")
        let containsChatGPT = values.values.contains { $0.localizedCaseInsensitiveContains("chatgpt") }
        #expect(!containsChatGPT)
    }

    /// 条目是否需要三种语言：标了不翻译、在豁免名单里，或去掉占位符后没有文字（例如 `%@, %@`）的不需要。
    private static func needsTranslation(key: String, entry: [String: Any]) -> Bool {
        if entry["shouldTranslate"] as? Bool == false || exemptKeys.contains(key) {
            return false
        }
        let withoutPlaceholders = key.replacingOccurrences(
            of: "%(\\d+\\$)?(ll|l)?[@dfsu]",
            with: "",
            options: .regularExpression
        )
        return withoutPlaceholders.contains { $0.isLetter }
    }
}
