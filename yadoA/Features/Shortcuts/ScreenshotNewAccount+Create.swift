import Foundation
import SwiftData

extension ScreenshotNewAccount {
    /// AI 要记的一笔，截图里的卡或钱包账本里还没有时，先记到「不关联账户」：不管的话它会落到默认账户，从现金里扣错钱。
    ///
    /// 和本机识别时一样：用户给这种付款方式定过的照着记、不再问；没写付款方式、只认出是微信或支付宝的，
    /// 服务端把钱包的名字当付款方式带来，这时商家有自己的习惯账户就听商家的。
    ///
    /// - Parameters:
    ///   - calls: AI 这一步的全部操作；只记一笔时才看，几笔的不问。
    ///   - container: 账本容器。
    ///   - locale: 账户名称的语言。
    ///   - habits: 「记住的习惯」。
    /// - Returns: 换好账户的操作，和记上以后要问用户的那张卡或钱包；没有要问的为 nil。
    static func unlinkingMissing(
        in calls: [VoiceToolCall],
        container: ModelContainer,
        locale: Locale,
        habits: BookkeepingHabitStore
    ) -> (calls: [VoiceToolCall], newAccount: ScreenshotNewAccount?) {
        guard calls.count == 1, case .createTransaction(let id, var input) = calls[0], let method = input.paymentMethod,
              BookkeepingCurrency.currentOrFallback(in: container.makeManualSaveContext()) == "CNY"
        else { return (calls, nil) }
        let candidates = ScreenshotLocalBookkeeper.accountCandidates(in: container, locale: locale)
        guard let newAccount = detect(paymentMethod: method, wallet: nil, in: candidates) else { return (calls, nil) }

        func isUsable(_ id: UUID) -> Bool { candidates.contains { $0.id == id } }
        let remembered = habits.accountID(forPaymentMethod: method)
        input.inferredFields.removeAll { $0 == .account }
        if let remembered, remembered == Account.unlinkedID || isUsable(remembered) {
            input.accountId = remembered.uuidString
            return ([.createTransaction(id: id, input: input)], nil)
        }
        let isWalletNameOnly = method == ScreenshotWallet.wechat.methodName || method == ScreenshotWallet.alipay.methodName
        input.inferredFields.append(.account)
        if isWalletNameOnly,
           let merchantID = habits.habit(forMerchant: input.note, isIncome: input.type == .income)?.accountID,
           isUsable(merchantID) {
            input.accountId = merchantID.uuidString
            return ([.createTransaction(id: id, input: input)], nil)
        }
        input.accountId = Account.unlinkedID.uuidString
        return ([.createTransaction(id: id, input: input)], newAccount)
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
