import Foundation
import SwiftData

extension ScreenshotNewAccount {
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
