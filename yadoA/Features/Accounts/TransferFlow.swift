import Combine
import Foundation

/// 转账页面注入的显式保存动作。
typealias TransferSaveAction = @MainActor (TransferDraft) async throws -> Void

/// 转账提交期间的页面状态。
enum TransferSubmissionState: Equatable {
    case editing
    case saving
    case failed
}

/// 持有转账草稿，协调金额输入、账户选择和防重复提交。
@MainActor
final class TransferFlow: ObservableObject {
    /// 表单生命周期内及失败重试期间共享的同一份草稿。
    @Published private(set) var draft: TransferDraft

    /// 当前提交状态；失败时保留草稿供用户修改或重试。
    @Published private(set) var submissionState: TransferSubmissionState = .editing

    /// 换汇时用户是否自己改过到账金额；改过以后不再按汇率自动填。换了账户时重新按汇率填。
    @Published private(set) var isCounterpartAmountEdited = false

    /// 由上层注入的本地持久化动作。
    private let saveAction: TransferSaveAction

    /// 创建转账流程。
    ///
    /// - Parameters:
    ///   - draft: 已预选当前账户的草稿。
    ///   - saveAction: 原子保存转账和两边余额的动作。
    init(draft: TransferDraft, saveAction: @escaping TransferSaveAction) {
        self.draft = draft
        self.saveAction = saveAction
    }

    /// 当前是否正在保存，用于拒绝重复操作。
    var isSaving: Bool { submissionState == .saving }

    /// 最近一次保存是否失败。
    var hasSaveError: Bool { submissionState == .failed }

    /// 草稿完整且不在保存中时才能提交。
    var canSubmit: Bool { draft.isComplete && !isSaving }

    /// 是否能提交：换汇（两个账户币种不同）时还要填了到账金额。
    ///
    /// - Parameter requiresCounterpartAmount: 两个账户的币种是否不同。
    /// - Returns: 能提交时为 `true`。
    func canSubmit(requiresCounterpartAmount: Bool) -> Bool {
        canSubmit && (!requiresCounterpartAmount || draft.counterpartAmount != nil)
    }

    /// 接收换汇时到账金额的输入，规则同转出金额，小数位按转入账户的币种；之后不再自动填。
    ///
    /// - Parameters:
    ///   - amountText: 文本框当前尝试写入的金额字符。
    ///   - decimalSeparator: 当前系统区域使用的小数分隔符。
    ///   - fractionDigits: 转入账户币种允许的小数位数。
    func updateCounterpartAmountText(_ amountText: String, decimalSeparator: String, fractionDigits: Int) {
        guard !isSaving,
              let normalizedText = AccountAmountParser.normalizedLiveAmountText(
                  amountText,
                  decimalSeparator: decimalSeparator,
                  fractionDigits: fractionDigits
              )
        else { return }
        draft.counterpartAmountText = normalizedText
        isCounterpartAmountEdited = !normalizedText.isEmpty
        markAsEditing()
    }

    /// 按汇率自动填到账金额；用户自己改过就不动。
    ///
    /// - Parameter amountText: 按汇率算出的到账金额字符（英文句点）；算不出来时传空字符串。
    func suggestCounterpartAmount(_ amountText: String) {
        guard !isSaving, !isCounterpartAmountEdited, draft.counterpartAmountText != amountText else { return }
        draft.counterpartAmountText = amountText
    }

    /// 接收系统数字键盘输入，统一小数点并按账本币种限制小数位。
    ///
    /// - Parameters:
    ///   - amountText: 文本框当前尝试写入的金额字符。
    ///   - decimalSeparator: 当前系统区域使用的小数分隔符。
    ///   - fractionDigits: 允许的小数位数，取 `BookkeepingCurrency.inputFractionDigits(for:)`；默认是存储精度两位。
    func updateAmountText(_ amountText: String, decimalSeparator: String, fractionDigits: Int = 2) {
        guard !isSaving,
              let normalizedText = AccountAmountParser.normalizedLiveAmountText(
                  amountText,
                  decimalSeparator: decimalSeparator,
                  fractionDigits: fractionDigits
              )
        else { return }
        draft.amountText = normalizedText
        markAsEditing()
    }

    /// 转出账户换了币种后，把已经输入的转出金额限到新币种允许的小数位；多出的位数直接截掉，不四舍五入。
    ///
    /// - Parameter fractionDigits: 新币种允许的小数位数，取 `BookkeepingCurrency.inputFractionDigits(for:)`。
    func limitAmountFractionDigits(_ fractionDigits: Int) {
        guard !isSaving, let pointIndex = draft.amountText.firstIndex(of: ".") else { return }
        // 草稿里的金额已经统一用英文句点；不允许小数时连小数点一起去掉
        let limitedText = fractionDigits > 0
            ? String(draft.amountText[...pointIndex])
                + String(draft.amountText[draft.amountText.index(after: pointIndex)...].prefix(fractionDigits))
            : String(draft.amountText[..<pointIndex])
        guard limitedText != draft.amountText else { return }
        draft.amountText = limitedText
    }

    /// 选择转出账户；选到当前的转入账户时两边互换，避免出现同一个账户。
    func selectFromAccount(_ accountID: UUID) {
        guard !isSaving else { return }
        if accountID == draft.toAccountID {
            draft.swapAccounts()
        } else {
            draft.fromAccountID = accountID
            resetCounterpartAmount()
        }
        markAsEditing()
    }

    /// 选择转入账户；选到当前的转出账户时两边互换，避免出现同一个账户。
    func selectToAccount(_ accountID: UUID) {
        guard !isSaving else { return }
        if accountID == draft.fromAccountID {
            draft.swapAccounts()
        } else {
            draft.toAccountID = accountID
            resetCounterpartAmount()
        }
        markAsEditing()
    }

    /// 交换转出和转入账户。
    func swapAccounts() {
        guard !isSaving else { return }
        draft.swapAccounts()
        markAsEditing()
    }

    /// 更新记账日。
    func updateTransactionDay(_ transactionDay: Int) {
        guard !isSaving, TransactionDay.isValid(transactionDay) else { return }
        draft.transactionDay = transactionDay
        markAsEditing()
    }

    /// 更新可选备注。
    func updateNote(_ note: String) {
        guard !isSaving else { return }
        draft.note = note
        markAsEditing()
    }

    /// 复制草稿并执行一次显式保存；失败时原草稿保持不变。
    ///
    /// - Parameter onSaved: 仅在转账与两边余额均成功持久化后调用。
    func submit(onSaved: @escaping @MainActor () -> Void) async {
        guard canSubmit else { return }
        let submittedDraft = draft
        submissionState = .saving
        do {
            try await saveAction(submittedDraft)
            submissionState = .editing
            onSaved()
        } catch {
            submissionState = .failed
        }
    }

    /// 换了一边账户：到账金额清掉，重新按汇率自动填。
    private func resetCounterpartAmount() {
        draft.counterpartAmountText = ""
        isCounterpartAmountEdited = false
    }

    /// 用户修改草稿后回到可提交状态。
    private func markAsEditing() {
        if submissionState == .failed {
            submissionState = .editing
        }
    }
}
