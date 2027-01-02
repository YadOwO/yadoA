import Foundation

/// 服务端下发的一句话，三种界面语言各一份；键名和 yado_ai 响应里的一致。
nonisolated struct ServedText: Codable, Hashable, Sendable {
    /// 简体中文。
    var simplified: String

    /// 繁体中文。
    var traditional: String

    /// 英文。
    var english: String

    /// 三种语言是不是都有内容。
    var isComplete: Bool {
        [simplified, traditional, english].allSatisfy { !$0.isEmpty }
    }

    /// 指定语言环境下用哪一份，和界面上其他文案取同一种语言。
    func text(locale: Locale) -> String {
        switch AccountLocalization.language(for: locale) {
        case "zh-Hans": simplified
        case "zh-Hant": traditional
        default: english
        }
    }

    private enum CodingKeys: String, CodingKey {
        case simplified = "zh-Hans"
        case traditional = "zh-Hant"
        case english = "en"
    }
}
