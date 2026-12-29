import Foundation

/// 截图记账「给 AI 的补充」：用户自己的记法，AI 认截图时接在默认说明后面一起看。写了就每张都由 AI 整张看，本机规则看不懂这段话。存在本机偏好设置。
///
/// 默认说明（`ScreenshotDefaultPrompts`）不能改，清空补充就是恢复默认；关着「拿不准时交给 AI」时用不上。
enum ScreenshotAINote {
    /// 偏好设置里的键；截图记账页用 `@AppStorage` 读同一个键。
    static let storageKey = "screenshotBookkeeping.aiNote"

    /// 最多写多少字。按 UTF-16 数，与 yado_ai 的 `MAX_SCREENSHOT_NOTE_LENGTH` 同一个数、同一种数法：
    /// 服务端超过就拒收整次请求，表情这类一个顶几个的字不能按一个算。
    static let maxLength = 200

    /// 现在存着的补充；后台记账时现读，不缓存。
    ///
    /// - Parameter defaults: 偏好设置；测试注入临时的一份。
    /// - Returns: 去掉首尾空白、不超过上限的补充，没写时为空。
    static func current(defaults: UserDefaults = .standard) -> String {
        normalized(defaults.string(forKey: storageKey) ?? "")
    }

    /// 存下补充；写空的就删掉，恢复默认。
    ///
    /// - Parameters:
    ///   - note: 用户写的补充。
    ///   - defaults: 偏好设置。
    static func save(_ note: String, defaults: UserDefaults = .standard) {
        let note = normalized(note)
        if note.isEmpty {
            defaults.removeObject(forKey: storageKey)
        } else {
            defaults.set(note, forKey: storageKey)
        }
    }

    /// 保存和发送用的样子：去掉首尾空白，超过上限的结尾去掉。
    static func normalized(_ note: String) -> String {
        clamped(note.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 把超过上限的结尾去掉，不会把一个字切成两半。
    static func clamped(_ note: String) -> String {
        // 一个字至少占 1，先一次去掉肯定放不下的：贴进来一大段时不用一个一个删
        var clamped = String(note.prefix(maxLength))
        while clamped.utf16.count > maxLength {
            clamped.removeLast()
        }
        return clamped
    }

    /// 补充里有没有单独一行写着这条例子。
    static func contains(_ example: String, in note: String) -> Bool {
        note.split(whereSeparator: \.isNewline).contains { $0.trimmingCharacters(in: .whitespaces) == example }
    }

    /// 把一条例子加到补充的最后，另起一行。
    ///
    /// - Parameters:
    ///   - example: 点的那条例子。
    ///   - note: 现在写着的补充。
    /// - Returns: 加好的补充；已经有这一条，或加上就超过上限时为 `nil`。
    static func appending(_ example: String, to note: String) -> String? {
        guard !contains(example, in: note) else { return nil }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let appended = trimmed.isEmpty ? example : "\(trimmed)\n\(example)"
        return appended.utf16.count <= maxLength ? appended : nil
    }

    /// 设置页那一行右边显示的样子：换行并成分号，太长由界面截断。
    static func summary(_ note: String, locale: Locale) -> String {
        let separator = locale.language.languageCode == .chinese ? "；" : "; "
        return normalized(note).split(whereSeparator: \.isNewline).joined(separator: separator)
    }
}
