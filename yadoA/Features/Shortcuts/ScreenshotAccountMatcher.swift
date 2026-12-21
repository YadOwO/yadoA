import Foundation

/// 本机识别时能记进去的一个账户。
nonisolated struct ScreenshotAccountCandidate: Equatable, Sendable {
    /// 账户 ID。
    var id: UUID

    /// App 里显示的名字，例如「招商银行信用卡」「微信」。
    var name: String

    /// 账户模板，例如 `virtualAccount.wechat`。
    var templateID: String?

    /// 卡号后四位。
    var lastFourDigits: String?
}

/// 按截图里的付款方式对账户，规则和 AI 识别时一样：卡号尾号最准，其次名字，再按钱包别名。
///
/// 对不上时用默认记账账户；没设默认、又只有一个能记的账户时用它；都不行为 nil，由用户打开 App 自己选。
nonisolated enum ScreenshotAccountMatcher {
    /// 付款方式里的字样对应的钱包账户模板；「花呗」要排在「支付宝」前面。
    static let walletAliases: [(keywords: [String], templateID: String)] = [
        (["花呗"], "creditCard.huabei"),
        (["白条"], "creditCard.baitiao"),
        (["零钱", "微信"], "virtualAccount.wechat"),
        (["余额宝", "账户余额", "支付宝"], "virtualAccount.alipay")
    ]

    /// 对账户。
    ///
    /// - Parameters:
    ///   - paymentMethod: 截图里的付款方式，例如「招商银行信用卡(4412)」；页面上没有时为 nil。
    ///   - candidates: 能记进去的账户（启用、币种和账本一致，不含「不关联账户」）。
    ///   - defaultID: 默认记账账户。
    /// - Returns: 账户 ID 和是不是对上的（不是对上的就是退回默认账户或唯一账户）；都没有时为 nil。
    static func match(
        paymentMethod: String?,
        candidates: [ScreenshotAccountCandidate],
        defaultID: UUID?
    ) -> (id: UUID, isMatched: Bool)? {
        if let paymentMethod, let matched = matchPayment(paymentMethod, in: candidates) {
            return (matched, true)
        }
        if let defaultID, candidates.contains(where: { $0.id == defaultID }) {
            return (defaultID, false)
        }
        return candidates.count == 1 ? (candidates[0].id, false) : nil
    }

    /// 只按付款方式对账户；对不上为 nil。
    static func matchPayment(_ paymentMethod: String, in candidates: [ScreenshotAccountCandidate]) -> UUID? {
        let base = baseName(paymentMethod)
        if let tail = lastFourDigits(in: paymentMethod) {
            let sameTail = candidates.filter { $0.lastFourDigits == tail }
            if sameTail.count == 1 { return sameTail[0].id }
            if let named = bestNameMatch(base, in: sameTail) { return named }
            if let first = sameTail.first { return first.id }
        }
        if let named = bestNameMatch(base, in: candidates) { return named }
        for alias in walletAliases where alias.keywords.contains(where: { base.contains($0) }) {
            if let wallet = candidates.first(where: { $0.templateID == alias.templateID }) { return wallet.id }
        }
        return nil
    }

    /// 去掉括号里的部分：「招商银行信用卡(4412)」→「招商银行信用卡」，「余额宝(转出资金付款)」→「余额宝」。
    static func baseName(_ text: String) -> String {
        var result = ""
        var depth = 0
        for character in text {
            switch character {
            case "(", "（": depth += 1
            case ")", "）": depth = max(0, depth - 1)
            default: if depth == 0 { result.append(character) }
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// 括号里或「尾号」后面的四位卡号；没有时为 nil。
    static func lastFourDigits(in text: String) -> String? {
        let characters = Array(text)
        for (index, character) in characters.enumerated() where character == "(" || character == "（" {
            let digits = characters[(index + 1)...].prefix { $0.isASCII && $0.isNumber }
            let closeIndex = index + 1 + digits.count
            if digits.count == 4, closeIndex < characters.count, characters[closeIndex] == ")" || characters[closeIndex] == "）" {
                return String(digits)
            }
        }
        if let range = text.range(of: "尾号") {
            let digits = text[range.upperBound...].prefix { $0.isASCII && $0.isNumber }
            if digits.count == 4 { return String(digits) }
        }
        return nil
    }

    /// 名字最像的账户：一样的最好，其次付款方式里包含账户名（取最长的），再次账户名里包含付款方式。
    static func bestNameMatch(_ base: String, in candidates: [ScreenshotAccountCandidate]) -> UUID? {
        guard base.count >= 2 else { return nil }
        if let exact = candidates.first(where: { $0.name == base }) { return exact.id }
        let contained = candidates
            .filter { $0.name.count >= 2 && base.contains($0.name) }
            .max { $0.name.count < $1.name.count }
        if let contained { return contained.id }
        return candidates
            .filter { $0.name.contains(base) }
            .min { $0.name.count < $1.name.count }?
            .id
    }
}
