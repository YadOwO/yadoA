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

    /// 建这个账户的时刻，和用户定下习惯的时刻比先后。
    var createdAt: Date?

    /// 是不是现金账户：付款截图上的钱不是现金付的，没有依据不能记到这里。
    var isCash = false
}

/// 按截图里的付款方式对账户：先看卡号尾号，再看名字，最后按钱包别名。
///
/// 对得上好几个、或只有名字像而尾号不一样的，挑最像的一个，但算没对准。
/// 用户定过的习惯、对不上时怎么办，在 `ScreenshotAccountDecision`。
nonisolated enum ScreenshotAccountMatcher {
    /// 截图上写着用现金付的：「现金」「现金支付」。带「红包」「抵用券」这类的不算。
    static func isCashPayment(_ paymentMethod: String) -> Bool {
        ["现金", "現金", "现金支付", "現金支付", "现金付款", "現金付款"].contains(baseName(paymentMethod))
    }

    /// 按付款方式对账户；完全对不上为 nil，对得上好几个时挑最像的、`isMatched` 为 false。
    static func matchPayment(
        _ paymentMethod: String,
        in candidates: [ScreenshotAccountCandidate]
    ) -> (id: UUID, isMatched: Bool)? {
        let base = baseName(paymentMethod)
        if let payLater = payLaterGroup(of: base) { return matchPayLater(payLater, named: base, in: candidates) }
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
        for alias in ScreenshotRulesStore.current.account.wallets where alias.keywords.contains(where: { base.contains($0) }) {
            let wallets = candidates.filter { $0.templateID == alias.key }
            if let wallet = wallets.first { return (wallet.id, wallets.count == 1) }
        }
        return nil
    }

    /// 付款方式是哪种信用支付（花呗、白条、月付、分付）；写着银行的、不是信用支付的为 nil。
    private static func payLaterGroup(of base: String) -> ScreenshotRules.Group? {
        guard !base.contains("银行"), let group = ScreenshotRulesStore.current.account.wallets
            .first(where: { group in group.keywords.contains { base.contains($0) } })
        else { return nil }
        return group.key.hasPrefix("creditCard.") ? group : nil
    }

    /// 信用支付只认它自己的账户：「微信分付」欠的钱不在微信里，「美团月付」也不是叫「美团」的那个账户。
    private static func matchPayLater(
        _ group: ScreenshotRules.Group,
        named base: String,
        in candidates: [ScreenshotAccountCandidate]
    ) -> (id: UUID, isMatched: Bool)? {
        if let exact = candidates.first(where: { $0.name == base }) { return (exact.id, true) }
        let sameTemplate = candidates.filter { $0.templateID == group.key }
        let own = sameTemplate.isEmpty
            ? candidates.filter { candidate in group.keywords.contains { candidate.name.contains($0) } }
            : sameTemplate
        return own.first.map { ($0.id, own.count == 1) }
    }

    /// 明确就是这种付款方式的那一个账户；对不上、只是像的，或有好几个分不清时为 nil。
    ///
    /// - Parameters:
    ///   - method: 截图里的付款方式，或只认出是哪个钱包时它的名字（`ScreenshotWallet.methodName`）。
    ///   - candidates: 能记进去的账户。
    static func certainAccount(
        for method: String,
        in candidates: [ScreenshotAccountCandidate]
    ) -> ScreenshotAccountCandidate? {
        let id: UUID?
        if let wallet = ScreenshotWallet(methodName: method) {
            id = wallet.accountID(in: candidates)
        } else {
            let match = matchPayment(method, in: candidates)
            id = match?.isMatched == true ? match?.id : nil
        }
        return candidates.first { $0.id == id }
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
