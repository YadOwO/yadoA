import Foundation
import SwiftData

/// AI 认截图要记的几笔，写进账本前按用户的习惯和付款截图的规则改好的样子。
struct ScreenshotAIAdjustment {
    /// 改好的操作，顺序不变。
    var calls: [VoiceToolCall]

    /// 每笔新增是怎么定下来的，按工具调用的 id 取；记上以后留着。
    var traces: [String: BookkeepingHabitTrace] = [:]

    /// 先记在「不关联账户」、记上以后要问用户的，一笔一个；一次记了几笔的不问，只在提示里写明。
    var pendings: [ScreenshotPendingAccount] = []
}

/// AI 记截图时，用户定过的一定生效，也不会悄悄记到现金：习惯写在提示词里 AI 不一定照做，所以由 App 写进账本前盖上去，
/// 用的是和手机自己记时同一份规则（`ScreenshotAccountDecision`）。
enum ScreenshotAIEntryRules {
    /// 改好 AI 这一步要做的操作；不是新增流水的原样留着。
    ///
    /// - Parameters:
    ///   - calls: AI 这一步的全部操作，本机认准的几项已经盖好。
    ///   - known: 本机认准的几项；整张交给 AI 看的为 nil。
    ///   - wallet: 本机看颜色认出的钱包；认不出时听 AI 说的（`payPage`）。
    ///   - container: 账本容器。
    ///   - locale: 账户名称的语言。
    ///   - habits: 「记住的习惯」。
    static func adjust(
        _ calls: [VoiceToolCall],
        known: ScreenshotKnownFields?,
        wallet: ScreenshotWallet?,
        container: ModelContainer,
        locale: Locale,
        habits: BookkeepingHabitStore
    ) -> ScreenshotAIAdjustment {
        let context = container.makeManualSaveContext()
        let catalog = VoiceToolExecutor.catalog(in: context)
        let canAddAccount = BookkeepingCurrency.currentOrFallback(in: context) == "CNY"
        let accounts = ScreenshotLocalBookkeeper.accountCandidates(in: container, locale: locale)

        var adjustment = ScreenshotAIAdjustment(calls: [])
        for call in calls {
            guard case .createTransaction(let id, var input) = call else {
                adjustment.calls.append(call)
                continue
            }
            let account = known?.account ?? .decide(
                paymentMethod: input.paymentMethod,
                wallet: wallet ?? input.payPage.flatMap(ScreenshotWallet.init(rawValue:)),
                merchant: input.note,
                isIncome: input.type == .income,
                in: accounts,
                habits: habits,
                suggestion: UUID(uuidString: input.accountId).map {
                    .init(id: $0, isGuessed: input.inferredFields.contains(.account))
                },
                canAddAccount: canAddAccount
            )
            if let accountID = account.accountID {
                input.accountId = accountID.uuidString
                input.inferredFields.removeAll { $0 == .account }
                if account.isGuessed { input.inferredFields.append(.account) }
            }
            if let pending = account.pending { adjustment.pendings.append(pending) }

            var categoryHabit: BookkeepingHabitTrace.Applied<String>?
            if let habit = habits.habit(forMerchant: input.note, isIncome: input.type == .income), let key = habit.categoryKey,
               catalog.item(direction: input.type == .income ? .income : .expense, key: key)?.isDeleted == false {
                input.categoryId = key
                input.suggestedCategoryName = nil
                input.inferredFields.removeAll { $0 == .category }
                categoryHabit = .init(habitID: habit.id, value: key)
            }
            adjustment.traces[id] = account.trace(categoryHabit: categoryHabit, isToPerson: known?.isToPerson ?? false)
            adjustment.calls.append(.createTransaction(id: id, input: input))
        }
        return adjustment
    }
}
