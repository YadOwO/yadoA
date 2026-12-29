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

/// 按截图里的付款方式对账户，规则和 AI 识别时一样：用户亲手定过的最准，其次卡号尾号，再是名字，最后按钱包别名。
///
/// 对得上好几个、或只有名字像而尾号不一样的，挑最像的一个，但算没对准，由调用方问用户。
/// 完全对不上时用默认记账账户；没设默认、又只有一个能记的账户时用它；都不行为 nil，由用户自己选。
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
    ///   - rememberedID: 用户亲手给这种付款方式定过的账户；还能记的话就用它，规则对出别的也听用户的。
    ///   - defaultID: 默认记账账户。
    /// - Returns: 账户 ID 和是不是对准了（没对准的是猜的，或退回了默认账户、唯一账户）；都没有时为 nil。
    static func match(
        paymentMethod: String?,
        candidates: [ScreenshotAccountCandidate],
        rememberedID: UUID? = nil,
        defaultID: UUID?
    ) -> (id: UUID, isMatched: Bool)? {
        if let rememberedID, candidates.contains(where: { $0.id == rememberedID }) {
            return (rememberedID, true)
        }
        if let guess = paymentMethod.flatMap({ matchPayment($0, in: candidates) }) { return guess }
        if let defaultID, candidates.contains(where: { $0.id == defaultID }) {
            return (defaultID, false)
        }
        return candidates.count == 1 ? (candidates[0].id, false) : nil
    }

    /// 只按付款方式对账户；完全对不上为 nil，对得上好几个时挑最像的、`isMatched` 为 false。
    static func matchPayment(
        _ paymentMethod: String,
        in candidates: [ScreenshotAccountCandidate]
    ) -> (id: UUID, isMatched: Bool)? {
        let base = baseName(paymentMethod)
        if let tail = lastFourDigits(in: paymentMethod) {
            let sameTail = candidates.filter { $0.lastFourDigits == tail }
            if sameTail.count == 1 { return (sameTail[0].id, true) }
            if let named = bestNameMatch(base, in: sameTail) { return named }
            if let first = sameTail.first { return (first.id, false) }
            // 填了尾号又不一样的是另一张卡：先看没填尾号的，再退回名字像的，后一种只能算猜的
            let withoutTail = candidates.filter { ($0.lastFourDigits ?? "").isEmpty }
            if let named = bestNameMatch(base, in: withoutTail) { return named }
            if let named = bestNameMatch(base, in: candidates) { return (named.id, false) }
        } else if let named = bestNameMatch(base, in: candidates) {
            return named
        }
        for alias in walletAliases where alias.keywords.contains(where: { base.contains($0) }) {
            let wallets = candidates.filter { $0.templateID == alias.templateID }
            if let wallet = wallets.first { return (wallet.id, wallets.count == 1) }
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
    ///
    /// - Returns: 账户 ID 和是不是只对得上这一个；同样像的有好几个、或储蓄卡和信用卡对不上时，后者为 false。
    static func bestNameMatch(
        _ base: String,
        in candidates: [ScreenshotAccountCandidate]
    ) -> (id: UUID, isMatched: Bool)? {
        guard base.count >= 2 else { return nil }
        if let exact = candidates.first(where: { $0.name == base }) { return (exact.id, true) }
        let contained = candidates.filter { $0.name.count >= 2 && base.contains($0.name) }
        if let longest = contained.map(\.name.count).max() {
            let best = contained.filter { $0.name.count == longest }
            return (best[0].id, best.count == 1 && !isOtherCardType(best[0], than: base))
        }
        let containing = candidates.filter { $0.name.contains(base) }
        guard let shortest = containing.min(by: { $0.name.count < $1.name.count }) else { return nil }
        return (shortest.id, containing.count == 1)
    }

    /// 这个账户有没有可能就是截图里的那张卡：两边都有尾号的看尾号，否则看银行和卡种。
    ///
    /// - Parameters:
    ///   - candidate: 账本里的账户。
    ///   - base: 去掉括号的付款方式，例如「招商银行信用卡」。
    ///   - templateIDs: 这张卡对应的账户模板；界面是英文、繁体时账户名和截图里的写法不一样，要靠它认。
    ///   - lastFourDigits: 截图里的卡号后四位。
    static func couldBeCard(
        _ candidate: ScreenshotAccountCandidate,
        named base: String,
        templateIDs: [String],
        lastFourDigits: String?
    ) -> Bool {
        if let lastFourDigits, let tail = candidate.lastFourDigits, !tail.isEmpty { return tail == lastFourDigits }
        if let templateID = candidate.templateID, templateIDs.contains(templateID) { return true }
        let name = baseName(candidate.name)
        return name.count >= 2 && (base.contains(name) || name.contains(base)) && !isOtherCardType(candidate, than: base)
    }

    /// 付款方式写着信用卡而账户是储蓄卡，或反过来：账户只叫「招商银行」时名字看不出来，要看模板。
    static func isOtherCardType(_ candidate: ScreenshotAccountCandidate, than base: String) -> Bool {
        let template = candidate.templateID ?? ""
        if base.contains("信用卡") { return template.hasPrefix("debitCard.") }
        if base.contains("储蓄卡") || base.contains("借记卡") { return template.hasPrefix("creditCard.") }
        return false
    }
}
