import Combine
import Foundation

/// 余额调整写入边界的无副作用或成功结果。
enum BalanceAdjustmentSaveResult: Equatable, Sendable {
    /// 已原子保存余额和对应流水。
    case saved(currentBalance: Decimal)

    /// 保存时目标余额已等于实际余额，没有产生任何写入。
    case unchanged(currentBalance: Decimal)
}

/// 余额调整页面注入的显式保存动作。
typealias BalanceAdjustmentSaveAction = @MainActor (
    BalanceAdjustmentDraft
) async throws -> BalanceAdjustmentSaveResult

/// 余额调整提交期间的页面状态。
enum BalanceAdjustmentSubmissionState: Equatable {
    case editing
    case saving
    case failed
}

/// 持有目标总余额草稿，并协调原生金额输入和防重复提交。
@MainActor
final class BalanceAdjustmentFlow: ObservableObject {
    /// Sheet 生命周期内及失败重试期间共享的同一份草稿。
    @Published private(set) var draft: BalanceAdjustmentDraft

    /// 当前提交状态；失败时保留草稿供用户继续修改或重试。
    @Published private(set) var submissionState: BalanceAdjustmentSubmissionState = .editing

    /// 用于页面展示与同值判断的最近已知账户余额。
    @Published private(set) var currentBalance: Decimal

    /// 正在输入的算式，例如 `1000−35`，使用英文句点；余额原来是负数时开头带 `-`。普通金额时为空。
    @Published private(set) var amountExpression: String?

    /// 算式当前的结果，可以是零或负数；没有算式或算不出来时为空。
    @Published private(set) var expressionResult: Decimal?

    /// 由上层注入的本地持久化动作。
    private let saveAction: BalanceAdjustmentSaveAction

    /// 创建目标总余额调整流程。
    ///
    /// - Parameters:
    ///   - draft: 已按当前余额预填的稳定草稿。
    ///   - currentBalance: 打开 Sheet 时最近已知的账户余额。
    ///   - saveAction: 显式保存目标余额与调整流水的动作。
    init(
        draft: BalanceAdjustmentDraft,
        currentBalance: Decimal,
        saveAction: @escaping BalanceAdjustmentSaveAction
    ) {
        self.draft = draft
        self.currentBalance = currentBalance
        self.saveAction = saveAction
    }

    /// 当前是否正在保存，用于拒绝重复操作。
    var isSaving: Bool { submissionState == .saving }

    /// 最近一次保存是否失败。
    var hasSaveError: Bool { submissionState == .failed }

    /// 草稿是否包含有效且相对最近已知余额发生变化的目标值。
    var canSubmit: Bool {
        guard let targetBalance = draft.targetBalance else { return false }
        return targetBalance != currentBalance && !isSaving
    }

    /// 输入框显示的文字：正在输入算式时是算式，否则是带固定负号的目标金额。
    var amountInputText: String {
        amountExpression ?? (draft.sign == .negative ? "-" + draft.amountText : draft.amountText)
    }

    /// 接收输入框的文字：带运算符时按算式处理，结果的正负直接换成对应的正负选择；否则按普通金额处理。
    ///
    /// 负号只能来自正负选择或原来的负余额，不接受用户自己打进来的负号。
    ///
    /// - Parameters:
    ///   - input: 输入框当前的文字。
    ///   - decimalSeparator: 当前系统区域使用的小数分隔符。
    ///   - fractionDigits: 允许的小数位数，取 `BookkeepingCurrency.inputFractionDigits(for:)`。
    func updateAmountInput(_ input: String, decimalSeparator: String, fractionDigits: Int = 2) {
        guard !isSaving else { return }
        let startsNegative = amountExpression?.hasPrefix("-") ?? (draft.sign == .negative)
        let magnitude = startsNegative && input.hasPrefix("-") ? String(input.dropFirst()) : input
        guard !magnitude.contains("-") else { return }

        // 无小数的币种里，旧余额带的小数不能卡住算式：先把小数部分丢掉
        let canonical = AmountExpression.droppingFractionDigits(
            from: AccountAmountParser.canonicalized(magnitude, decimalSeparator: decimalSeparator),
            fractionDigits: fractionDigits
        )
        guard AmountExpression.containsOperator(canonical) else {
            if amountExpression != nil {
                // 运算符删光了，正负回到第一个数原来的样子
                draft.sign = startsNegative ? .negative : .positive
                finishAmountExpression()
            }
            updateAmountText(magnitude, decimalSeparator: decimalSeparator, fractionDigits: fractionDigits)
            return
        }
        guard AmountExpression.isValidInput(canonical, fractionDigits: fractionDigits) else { return }
        amountExpression = (startsNegative ? "-" : "") + canonical
        expressionResult = AmountExpression.signedResult(
            of: canonical,
            startsNegative: startsNegative,
            fractionDigits: fractionDigits
        )
        if let expressionResult {
            draft.amountText = AmountExpression.amountText(abs(expressionResult))
            draft.sign = expressionResult < 0 ? .negative : .positive
        } else {
            // 算不出结果（如除以零）时清空金额，保存按钮随之不可用
            draft.amountText = ""
        }
        markAsEditing()
    }

    /// 结束算式：输入框换成结果。离开金额框时调用。
    func finishAmountExpression() {
        guard amountExpression != nil else { return }
        amountExpression = nil
        expressionResult = nil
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
        if AccountAmountParser.cnyAmount(fromNormalized: normalizedText) == 0 {
            draft.sign = .positive
        }
        markAsEditing()
    }

    /// 更新正负状态；零值不保留负号语义。
    func updateSign(_ sign: BalanceAdjustmentSign) {
        guard !isSaving else { return }
        // 改正负针对的是算完的结果，不是算式里的第一个数
        finishAmountExpression()
        if AccountAmountParser.cnyAmount(fromNormalized: draft.amountText) == 0 {
            draft.sign = .positive
        } else {
            draft.sign = sign
        }
        markAsEditing()
    }

    /// 更新可选调整原因，并清除旧失败提示。
    func updateNote(_ note: String) {
        guard !isSaving else { return }
        draft.note = note
        markAsEditing()
    }

    /// 复制草稿并执行一次显式保存；失败时原草稿保持不变。
    ///
    /// - Parameter onSaved: 仅在余额与流水均成功持久化后调用。
    func submit(onSaved: @escaping @MainActor () -> Void) async {
        guard canSubmit else { return }

        let submittedDraft = draft
        submissionState = .saving
        do {
            switch try await saveAction(submittedDraft) {
            case let .saved(currentBalance):
                self.currentBalance = currentBalance
                submissionState = .editing
                onSaved()
            case let .unchanged(currentBalance):
                self.currentBalance = currentBalance
                submissionState = .editing
            }
        } catch {
            submissionState = .failed
        }
    }

    /// 用户修改草稿后回到可提交状态。
    private func markAsEditing() {
        if submissionState == .failed {
            submissionState = .editing
        }
    }
}
