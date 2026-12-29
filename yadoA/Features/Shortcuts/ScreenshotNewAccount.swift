import Foundation
import SwiftData

/// 截图里的付款方式在账本里还没有账户时，能照着建的那张卡或钱包。
///
/// 这件事只有用户知道该怎么办，AI 也判断不了：先记到「不关联账户」，再问一次要不要添加，选过的记进「记住的习惯」。
struct ScreenshotNewAccount: Equatable {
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

    /// 银行名里的字样对应的账户模板代码，只有中国大陆的银行。
    private static let banks: [(keywords: [String], code: String)] = [
        (["工商银行"], "icbc"), (["建设银行"], "ccb"), (["农业银行"], "abc"), (["中国银行"], "boc"), (["招商银行"], "cmb"),
        (["交通银行"], "bocom"), (["中信银行"], "citic"), (["浦发银行", "浦东发展银行"], "spdb"), (["光大银行"], "ceb"), (["广发银行"], "cgb")
    ]

    /// 看这个付款方式是不是账本里还没有的卡或钱包。
    ///
    /// 只认得出是银行卡、花呗、零钱这类时才算：认错的字（「余额」认成「天额」）不能拿去问用户。
    /// 账本里有可能就是它的账户（名字一样、没填尾号，或对得上好几个）时也不算。
    ///
    /// - Parameters:
    ///   - paymentMethod: 截图里的付款方式；页面没写时为 nil。
    ///   - wallet: 看颜色认出的钱包，页面没写付款方式时才看。
    ///   - candidates: 能记进去的账户。
    /// - Returns: 能照着建的账户；账本里有了，或认不出是什么时为 nil。
    static func detect(
        paymentMethod: String?,
        wallet: ScreenshotWallet?,
        in candidates: [ScreenshotAccountCandidate]
    ) -> ScreenshotNewAccount? {
        guard let paymentMethod else {
            guard let wallet, !candidates.contains(where: { wallet.isAccount($0) }) else { return nil }
            return ScreenshotNewAccount(method: wallet.methodName, templateIDs: [wallet.templateID], isCard: false)
        }
        let method = paymentMethod.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = ScreenshotAccountMatcher.baseName(method)
        let digits = ScreenshotAccountMatcher.lastFourDigits(in: method)
        guard base.count >= 2 else { return nil }

        let isBank = base.contains("银行")
        if !isBank, let alias = ScreenshotAccountMatcher.walletAliases.first(where: { alias in
            alias.keywords.contains { base.contains($0) }
        }) {
            let hasAccount = candidates.contains { candidate in
                candidate.templateID == alias.templateID || alias.keywords.contains { candidate.name.contains($0) }
            }
            return hasAccount ? nil : ScreenshotNewAccount(method: method, templateIDs: [alias.templateID], isCard: false)
        }

        let isCredit = base.contains("信用卡")
        let isDebit = base.contains("储蓄卡") || base.contains("借记卡")
        guard isBank || isCredit || isDebit || digits != nil else { return nil }
        let code = banks.first { bank in bank.keywords.contains { base.contains($0) } }?.code
        let types: [AccountType] = isCredit ? [.creditCard] : isDebit ? [.debitCard] : [.debitCard, .creditCard]
        let templateIDs = types.map { "\($0.rawValue).\(code ?? "other")" }
        let hasAccount = candidates.contains { candidate in
            // 「其他银行」不止一家，不能靠模板认
            ScreenshotAccountMatcher.couldBeCard(
                candidate, named: base, templateIDs: code == nil ? [] : templateIDs, lastFourDigits: digits
            )
        }
        guard !hasAccount else { return nil }
        return ScreenshotNewAccount(
            method: method,
            templateIDs: templateIDs,
            isCard: true,
            lastFourDigits: digits,
            note: code == nil ? String(base.prefix(30)) : nil
        )
    }

    /// 写在问题里的名字：银行卡照截图写，花呗、零钱这类写账户的名字（「微信」）。
    func title(locale: Locale) -> String {
        guard !isCard, let template = templateIDs.first.flatMap({ AccountTemplate.template(id: $0) }) else { return method }
        return template.name(locale: locale)
    }

    /// 照着建一个账户，余额从 0 算起。
    ///
    /// - Parameters:
    ///   - templateID: 用户选的那种，是 `templateIDs` 里的一个。
    ///   - container: 账本容器。
    ///   - locale: 账户名称的语言。
    /// - Returns: 建好的账户；没建成时为 nil。
    func create(templateID: String, in container: ModelContainer, locale: Locale) -> UUID? {
        guard let template = AccountTemplate.template(id: templateID) else { return nil }
        let context = container.makeManualSaveContext()
        let executor = VoiceToolExecutor(
            container: container,
            locale: locale,
            calendar: .current,
            currencyCode: BookkeepingCurrency.currentOrFallback(in: context)
        )
        let (output, change) = executor.createAccount(VoiceCreateAccountInput(
            type: template.accountType.rawValue,
            templateId: template.id,
            name: nil,
            balance: "0",
            lastFourDigits: lastFourDigits,
            note: note,
            inferredFields: [.balance]
        ))
        return output.isSuccess ? change?.accountIDs.first : nil
    }
}
