import Combine
import Foundation

/// 记账页面注入的显式保存动作。
typealias DiningExpenseSaveAction = @MainActor (DiningExpenseDraft) async throws -> Void

/// 记账提交期间的页面状态。
enum DiningExpenseSubmissionState: Equatable {
    case editing
    case saving
    case failed
}

/// 持有单份记账草稿，并协调收支方向、分类、金额输入与防重复提交。
@MainActor
final class DiningExpenseEntryFlow: ObservableObject {
    /// 页面及其后续账户子流程共享的同一份草稿。
    @Published private(set) var draft: DiningExpenseDraft

    /// 当前提交状态；失败时保留草稿供用户继续修改或重试。
    @Published private(set) var submissionState: DiningExpenseSubmissionState = .editing

    /// 记账日期使用的公历，仅在界面边界转换年月日。
    private let calendar: Calendar

    /// 由上层注入的本地持久化动作。
    private let saveAction: DiningExpenseSaveAction

    /// 防止 SwiftUI 查询刷新或页面重新出现时重复覆盖用户选择。
    private var hasInitializedDefault = false

    /// 区分新草稿的占位分类与用户已经明确确认的分类。
    private var hasConfirmedCategory: Bool

    /// 用户亲手点选过分类的方向；预选的、「再记一笔」带过来的不算，学习惯时只看点选过的。
    private(set) var pickedCategoryTypes: Set<BookkeepingEntryType> = []

    /// 用户有没有亲手点选过账户；默认账户不算。
    private(set) var hasPickedAccount = false

    /// 预选了最近分类的方向；切到这些方向时不用再确认一次分类。
    private var directionsWithRecentCategory: Set<BookkeepingEntryType> = []

    /// 创建一条带稳定 UUID 的支出流程。
    ///
    /// - Parameters:
    ///   - draft: 需要恢复的既有草稿；为空时以今天创建新草稿。
    ///   - smallLedgerID: 新草稿记到哪本小账本；传了 `draft` 时以草稿里的为准。
    ///   - requiresCategoryConfirmation: 传入的草稿是否仍要用户确认分类；周期记账新建时用它指定规则标识，但分类还没选。
    ///   - now: 新草稿的默认记账日期。
    ///   - calendar: 提供当前时区的日历，内部统一转换为公历。
    ///   - saveAction: 显式保存支出流水与账户金额的动作。
    init(
        draft: DiningExpenseDraft? = nil,
        smallLedgerID: UUID? = nil,
        requiresCategoryConfirmation: Bool = false,
        initialAccountID: UUID? = nil,
        now: Date = .now,
        calendar: Calendar = .current,
        saveAction: @escaping DiningExpenseSaveAction
    ) {
        let gregorianCalendar = TransactionDay.gregorianCalendar(basedOn: calendar)
        self.calendar = gregorianCalendar
        self.saveAction = saveAction
        if let draft {
            self.draft = draft
            self.hasConfirmedCategory = !requiresCategoryConfirmation
        } else {
            self.draft = DiningExpenseDraft(
                accountID: initialAccountID,
                transactionDay: TransactionDay.encode(now, calendar: gregorianCalendar),
                smallLedgerID: smallLedgerID
            )
            self.hasConfirmedCategory = false
        }
        self.hasInitializedDefault = self.draft.accountID != nil
    }

    /// 当前是否正在保存，用于忽略重复完成操作。
    var isSaving: Bool {
        submissionState == .saving
    }

    /// 最近一次保存是否失败。
    var hasSaveError: Bool {
        submissionState == .failed
    }

    /// 当前方向下已确认的分类 key；新草稿在用户选择前返回 `nil`。
    var selectedCategoryKey: String? {
        hasConfirmedCategory ? draft.categoryKey : nil
    }

    /// 草稿是否已经具备明确分类、有效金额和账户选择。
    var canSubmit: Bool {
        hasConfirmedCategory && draft.hasSavableAmount && draft.accountID != nil && !isSaving
    }

    /// 当前 `YYYYMMDD` 草稿值对应的公历日期。
    var transactionDate: Date {
        TransactionDay.date(from: draft.transactionDay, calendar: calendar)
            ?? calendar.startOfDay(for: .now)
    }

    /// 接收系统数字键盘输入，统一小数点格式并按账本币种限制小数位。
    ///
    /// - Parameters:
    ///   - amountText: 文本框当前尝试写入的金额字符。
    ///   - decimalSeparator: 当前系统区域使用的小数分隔符。
    ///   - fractionDigits: 允许的小数位数，取 `BookkeepingCurrency.inputFractionDigits(for:)`；默认是存储精度两位。
    func updateAmountText(_ amountText: String, decimalSeparator: String, fractionDigits: Int = 2) {
        guard !isSaving,
              let normalizedAmountText = AccountAmountParser.normalizedLiveAmountText(
                  amountText,
                  decimalSeparator: decimalSeparator,
                  fractionDigits: fractionDigits
              )
        else { return }

        draft.amountText = normalizedAmountText
        markAsEditing()
    }

    /// 换记账币种：`nil` 回到主货币。已填的金额按新币种的小数位截掉多余的小数（例如换成日元时去掉小数）。
    ///
    /// - Parameters:
    ///   - selection: 选的外币和本机算出的汇率；`nil` 表示主货币。
    ///   - fractionDigits: 新币种的输入小数位数。
    func selectForeignCurrency(_ selection: ForeignCurrencySelection?, fractionDigits: Int) {
        guard !isSaving else { return }
        draft.foreignCurrency = selection
        draft.amountText = AmountExpression.droppingFractionDigits(from: draft.amountText, fractionDigits: fractionDigits)
        markAsEditing()
    }

    /// 写入外币的汇率：本机后来取到了汇率，或用户手改了主货币金额。没选外币时忽略。
    ///
    /// - Parameter rate: 1 原币折合多少主货币。
    func updateExchangeRate(_ rate: Decimal) {
        guard !isSaving, draft.foreignCurrency != nil, rate > 0 else { return }
        draft.foreignCurrency?.rate = ForeignAmount.roundedRate(rate)
        markAsEditing()
    }

    /// 更新可选备注，并在编辑后清除上一次失败提示。
    func updateNote(_ note: String) {
        guard !isSaving else { return }
        draft.note = note
        markAsEditing()
    }

    /// 更新记账日期，仅把公历年月日写回草稿。
    func updateTransactionDate(_ date: Date) {
        guard !isSaving else { return }
        draft.transactionDay = TransactionDay.encode(date, calendar: calendar)
        markAsEditing()
    }

    /// 选择当前方向下的分类，并在编辑后清除上一次失败提示。
    ///
    /// - Parameter key: 用户在分类面板中点选的分类 key。
    func selectCategory(key: String) {
        guard !isSaving else { return }
        hasConfirmedCategory = true
        pickedCategoryTypes.insert(draft.entryType)
        switch draft.entryType {
        case .expense: draft.expenseCategoryKey = key
        case .income: draft.incomeCategoryKey = key
        }
        markAsEditing()
    }

    /// 已选分类在分类管理里连同流水一起删除后，撤销分类选择，让用户重新选择。
    func clearCategory() {
        guard !isSaving, hasConfirmedCategory else { return }
        // 确认标记不是 @Published，手动通知页面刷新分类区域与提交按钮。
        objectWillChange.send()
        hasConfirmedCategory = false
        pickedCategoryTypes.remove(draft.entryType)
        directionsWithRecentCategory.remove(draft.entryType)
    }

    /// 为还没确认过分类的新草稿预选最近用过的分类；恢复的草稿和已经选过分类的草稿不受影响。
    ///
    /// - Parameter recent: 两个方向各自最近使用的分类。
    func applyRecentCategories(_ recent: BookkeepingRecentCategories) {
        guard !hasConfirmedCategory, directionsWithRecentCategory.isEmpty else { return }
        if let key = recent.expenseKey {
            draft.expenseCategoryKey = key
            directionsWithRecentCategory.insert(.expense)
        }
        if let key = recent.incomeKey {
            draft.incomeCategoryKey = key
            directionsWithRecentCategory.insert(.income)
        }
        hasConfirmedCategory = directionsWithRecentCategory.contains(draft.entryType)
    }

    /// 切换收支方向；新方向有最近分类时直接沿用，否则必须重新确认，避免把占位值当成用户选择。
    func selectEntryType(_ entryType: BookkeepingEntryType) {
        guard !isSaving, draft.entryType != entryType else { return }
        draft.entryType = entryType
        hasConfirmedCategory = directionsWithRecentCategory.contains(entryType)
        markAsEditing()
    }

    /// 回填唯一账户 UUID，不重建金额、日期或备注等其他草稿字段。
    func selectAccount(id: UUID?) {
        guard !isSaving else { return }
        hasInitializedDefault = true
        hasPickedAccount = id != nil
        draft.accountID = id
        markAsEditing()
    }

    /// 换一本账；`nil` 是日常。
    func selectSmallLedger(id: UUID?) {
        guard !isSaving else { return }
        draft.smallLedgerID = id
        markAsEditing()
    }

    /// 只为尚未初始化且没有显式选择的新草稿注入一次默认账户。
    func applyInitialDefault(_ accountID: UUID?) {
        guard !hasInitializedDefault, draft.accountID == nil else { return }
        hasInitializedDefault = true
        draft.accountID = accountID
    }

    /// 复制当前草稿并执行一次显式保存；失败时原草稿保持不变。
    ///
    /// - Parameter onSaved: 仅在持久化成功后调用的返回动作。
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

    /// 用户修改草稿后回到可提交状态。
    private func markAsEditing() {
        if submissionState == .failed {
            submissionState = .editing
        }
    }

}
