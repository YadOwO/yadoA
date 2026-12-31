import Foundation

/// 截图里的付款方式在账本里还没有账户时，能照着建的那张卡或钱包。
///
/// 这件事只有用户知道该怎么办，AI 也判断不了：先记到「不关联账户」，再问一次要不要添加，选过的记进「记住的习惯」。
nonisolated struct ScreenshotNewAccount: Equatable, Sendable {
    /// 截图里写的付款方式，例如「招商银行信用卡(4412)」，按它记住用户的选择；页面没写、只认出是哪个钱包时是钱包的名字。
    var method: String

    /// 能建成哪几种账户模板；只写了银行名、看不出储蓄卡还是信用卡时两种都有，储蓄卡在前。
    var templateIDs: [String]

    /// 是不是银行卡；花呗、微信这类不是。
    var isCard: Bool

    /// 卡号后四位；没写时为 nil。
    var lastFourDigits: String?

    /// 账户模板里没有的银行，建成「其他银行」，银行名写进备注；其余为 nil。
    var note: String?

    /// 看这个付款方式是不是账本里还没有的卡或钱包。
    ///
    /// 只认得出是银行卡、花呗、零钱这类时才算：认错的字（「余额」认成「天额」）不能拿去问用户。
    /// 账本里有可能就是它的账户（名字一样、没填尾号，或对得上好几个）时也不算。
    ///
    /// - Parameters:
    ///   - paymentMethod: 截图里的付款方式；页面没写时为 nil。
    ///   - wallet: 看颜色认出的钱包，页面没写付款方式时才看。
    ///   - candidates: 能记进去的账户。
    ///   - extraCards: 识别规则里没有的银行（服务端下发的机构），key 是完整的模板编号，例如 `debitCard.psbc`。
    /// - Returns: 能照着建的账户；账本里有了，或认不出是什么时为 nil。
    static func detect(
        paymentMethod: String?,
        wallet: ScreenshotWallet?,
        in candidates: [ScreenshotAccountCandidate],
        extraCards: [ScreenshotRules.Group] = []
    ) -> ScreenshotNewAccount? {
        guard let paymentMethod else {
            guard let wallet, !candidates.contains(where: { wallet.isAccount($0) }) else { return nil }
            return ScreenshotNewAccount(method: wallet.methodName, templateIDs: [wallet.templateID], isCard: false)
        }
        let method = paymentMethod.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = ScreenshotAccountMatcher.baseName(method)
        let digits = ScreenshotAccountMatcher.lastFourDigits(in: method)
        guard base.count >= 2 else { return nil }

        let rules = ScreenshotRulesStore.current.account
        let isBank = base.contains("银行")
        if !isBank, let alias = rules.wallets.first(where: { alias in
            alias.keywords.contains { base.contains($0) }
        }) {
            let hasAccount = candidates.contains { candidate in
                candidate.templateID == alias.key || alias.keywords.contains { candidate.name.contains($0) }
            }
            return hasAccount ? nil : ScreenshotNewAccount(method: method, templateIDs: [alias.key], isCard: false)
        }

        let isCredit = base.contains("信用卡")
        let isDebit = base.contains("储蓄卡") || base.contains("借记卡")
        guard isBank || isCredit || isDebit || digits != nil else { return nil }
        let code = rules.banks.first { bank in bank.keywords.contains { base.contains($0) } }?.key
        let types = isCredit ? ["creditCard"] : isDebit ? ["debitCard"] : ["debitCard", "creditCard"]
        // 这家只有储蓄卡、截图写着信用卡时对不上，照旧建成「其他银行」
        let knownIDs: [String] = if let code {
            types.map { "\($0).\(code)" }
        } else {
            types.compactMap { type in
                extraCards.first { card in
                    card.key.hasPrefix("\(type).") && card.keywords.contains { base.contains($0) }
                }?.key
            }
        }
        let templateIDs = knownIDs.isEmpty ? types.map { "\($0).other" } : knownIDs
        let hasAccount = candidates.contains { candidate in
            // 「其他银行」不止一家，不能靠模板认
            ScreenshotAccountMatcher.couldBeCard(
                candidate, named: base, templateIDs: knownIDs, lastFourDigits: digits
            )
        }
        guard !hasAccount else { return nil }
        return ScreenshotNewAccount(
            method: method,
            templateIDs: templateIDs,
            isCard: true,
            lastFourDigits: digits,
            note: knownIDs.isEmpty ? String(base.prefix(30)) : nil
        )
    }
}
