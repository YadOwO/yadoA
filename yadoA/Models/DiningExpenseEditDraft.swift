import Combine
import Foundation

/// 完整编辑一笔收支流水的值类型草稿，不直接修改查询中的持久化模型。
struct DiningExpenseEditDraft: Hashable, Sendable, Identifiable {
    /// 需要更新的流水 UUID。
    let id: UUID

    /// 修改后绑定的账户，单次选择不改变全局默认记账账户。
    var accountID: UUID

    /// 修改后的收支方向。
    var entryType: BookkeepingEntryType

    /// 支出方向下使用的分类 key。
    var expenseCategoryKey: String

    /// 收入方向下使用的分类 key。
    var incomeCategoryKey: String

    /// 系统数字键盘维护的金额字符缓冲区；选了外币时是原币金额，有退款时是退款之前付的钱。
    var amountText: String

    /// 「退了」一栏的字符缓冲区，和 `amountText` 同一种币；`nil` 表示没点开退款，空字符串表示点开了还没填。
    var refundText: String?

    /// 选的外币和汇率；为空表示按主货币记。编辑外币记录时带着当初锁定的汇率。
    var foreignCurrency: ForeignCurrencySelection?

    /// 公历业务日；修改日期只影响归属与展示，不重放历史余额。
    var transactionDay: Int

    /// 可选备注；空白内容在保存时归一为 nil，展示层随之回退到分类名称。
    var note: String

    /// 在哪本小账本；`nil` 是日常。
    var smallLedgerID: UUID?

    /// 创建一份收支流水完整编辑草稿。
    ///
    /// - Parameters:
    ///   - id: 需要更新的流水 UUID。
    ///   - accountID: 修改后绑定的启用账户。
    ///   - entryType: 修改后的收入或支出方向。
    ///   - expenseCategoryKey: 支出分类 key。
    ///   - incomeCategoryKey: 收入分类 key。
    ///   - amountText: 使用英文句点的小数金额字符。
    ///   - transactionDay: 有效的公历业务日。
    ///   - note: 允许为空的备注。
    ///   - foreignCurrency: 选的外币和汇率，默认按主货币记。
    ///   - refundText: 退款金额字符，默认没点开退款。
    ///   - smallLedgerID: 在哪本小账本，默认日常。
    init(
        id: UUID,
        accountID: UUID,
        entryType: BookkeepingEntryType = .expense,
        expenseCategoryKey: String = ExpenseCategory.dining.rawValue,
        incomeCategoryKey: String = IncomeCategory.salary.rawValue,
        amountText: String,
        transactionDay: Int,
        note: String = "",
        foreignCurrency: ForeignCurrencySelection? = nil,
        refundText: String? = nil,
        smallLedgerID: UUID? = nil
    ) {
        self.smallLedgerID = smallLedgerID
        self.refundText = refundText
        self.id = id
        self.accountID = accountID
        self.entryType = entryType
        self.expenseCategoryKey = expenseCategoryKey
        self.incomeCategoryKey = incomeCategoryKey
        self.amountText = amountText
        self.transactionDay = transactionDay
        self.note = note
        self.foreignCurrency = foreignCurrency
    }

    /// 从合法收入或支出初始化完整草稿；余额调整与损坏数据不进入编辑流程。
    ///
    /// - Parameters:
    ///   - transaction: 需要编辑的流水。
    ///   - ledgerCurrencyCode: 当前账本币种；流水币种和它不同时不进入编辑流程。
    ///   - catalog: 解析另一方向默认分类使用的分类目录。
    init?(
        transaction: AccountTransaction,
        ledgerCurrencyCode: String,
        catalog: BookkeepingCategoryCatalog = .presets
    ) {
        guard transaction.currencyCode == ledgerCurrencyCode,
              TransactionDay.isValid(transaction.transactionDay),
              let payload = try? transaction.validatedPayload(),
              let entry = payload.bookkeepingAmount,
              let reference = payload.categoryReference
        else { return nil }
        // 另一方向使用目录的默认分类，用户在编辑时切换方向也能立即得到可选分类。
        var expenseCategoryKey = catalog.defaultKey(for: .expense)
        var incomeCategoryKey = catalog.defaultKey(for: .income)
        switch reference.direction {
        case .expense: expenseCategoryKey = reference.key
        case .income: incomeCategoryKey = reference.key
        }
        // 外币记录编辑的是原币金额，汇率沿用当初锁定的那个
        let foreign = transaction.foreignAmount
        // 有退款的填回付了多少、退了多少
        let refund = transaction.refund
        self.init(
            id: transaction.id,
            accountID: transaction.accountID,
            entryType: entry.entryType,
            expenseCategoryKey: expenseCategoryKey,
            incomeCategoryKey: incomeCategoryKey,
            amountText: AmountExpression.amountText(refund?.paidAmount ?? foreign?.amount ?? entry.amount),
            transactionDay: transaction.transactionDay,
            note: transaction.note ?? "",
            foreignCurrency: foreign.map { ForeignCurrencySelection($0) },
            refundText: refund.map { AmountExpression.amountText($0.amount) },
            smallLedgerID: transaction.smallLedgerID
        )
    }

    /// 复用新增收支的校验工厂，生成用于替换现有字段的已校验值。
    ///
    /// - Parameters:
    ///   - currencyCode: 写进替换值的币种，即当前账本币种。
    ///   - savedAt: 替换值的保存时间。
    func validatedTransaction(currencyCode: String, savedAt: Date) throws -> AccountTransaction {
        try AccountTransaction.validating(draft: savedDraft, currencyCode: currencyCode, savedAt: savedAt)
    }

    /// 换成新增记账的草稿，金额、退款和外币的折算规则都用它那一份。
    private var savedDraft: DiningExpenseDraft {
        DiningExpenseDraft(
            id: id, accountID: accountID, entryType: entryType,
            expenseCategoryKey: expenseCategoryKey, incomeCategoryKey: incomeCategoryKey,
            amountText: amountText, transactionDay: transactionDay, note: note,
            foreignCurrency: foreignCurrency, refundedAmount: refundedAmount, smallLedgerID: smallLedgerID
        )
    }

    /// 按页面统一的英文句点格式解析精确金额；有退款时是退款之前付的钱。
    var amount: Decimal? {
        guard let amount = AccountAmountParser.cnyAmount(fromNormalized: amountText),
              amount > 0
        else { return nil }
        return amount
    }

    /// 退回来的金额；收入、没点开、没填或填了 0 时为 `nil`，保存出来就是没有退款。
    /// 末尾小数点还没输完时（「30.」）按 30 算，避免这时保存丢掉退款。
    var refundedAmount: Decimal? {
        guard entryType == .expense, let refundText else { return nil }
        let completedText = refundText.hasSuffix(".") ? String(refundText.dropLast()) : refundText
        guard let refunded = AccountAmountParser.cnyAmount(fromNormalized: completedText),
              refunded > 0
        else { return nil }
        return refunded
    }

    /// 退款之后实际花的钱，按填的币种；金额不合法、退的比付的多时为 `nil`，全退时为 0。
    var netAmount: Decimal? { savedDraft.netAmount }

    /// 退的比付的多，不能保存。
    var isRefundExceedingAmount: Bool {
        guard let amount, let refundedAmount else { return false }
        return refundedAmount > amount
    }

    /// 选了外币时配上原币金额（退款之后的）的原币信息；按主货币记、没有汇率或金额不合法时为 `nil`。
    var foreignAmount: ForeignAmount? { savedDraft.foreignAmount }

    /// 金额和币种是否已经可以保存：金额合法、退款不超过付的钱，选了外币时还要有汇率。
    var hasSavableAmount: Bool { savedDraft.hasSavableAmount }

    /// 保存出来是否和另一份草稿一样，用于判断有没有需要确认才能丢弃的修改。
    ///
    /// 按保存后的意思比，不按输入框里的字比：`32` 和 `32.00` 是同一个金额，备注前后的空白保存时会去掉，
    /// 另一个收支方向里备着的分类也不会写进流水。逐字比较会把这些当成修改，小票就关不掉了。
    /// - Parameter other: 用来比较的草稿，通常是打开编辑时的那一份。
    /// - Returns: 保存结果相同时为 `true`。
    func hasSameContent(as other: DiningExpenseEditDraft) -> Bool {
        id == other.id
            && accountID == other.accountID
            && entryType == other.entryType
            && categoryKey == other.categoryKey
            && (amount != nil || other.amount != nil ? amount == other.amount : amountText == other.amountText)
            && refundedAmount == other.refundedAmount
            && transactionDay == other.transactionDay
            && trimmedNote == other.trimmedNote
            && foreignCurrency == other.foreignCurrency
            && smallLedgerID == other.smallLedgerID
    }

    /// 当前收支方向下会写进流水的分类。
    private var categoryKey: String {
        entryType == .expense ? expenseCategoryKey : incomeCategoryKey
    }

    /// 去掉首尾空白后的备注，与保存时的清理一致。
    private var trimmedNote: String {
        note.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 完整编辑页使用的提交流程。
typealias DiningExpenseEditSaveAction = @MainActor (DiningExpenseEditDraft) async throws -> Void

/// 收支完整编辑提交期间的页面状态。
enum DiningExpenseEditSubmissionState: Equatable {
    /// 用户正在修改流水字段。
    case editing

    /// 正在执行显式保存。
    case saving

    /// 保存失败，保留草稿供用户重试。
    case failed
}

/// 持有一笔收支流水的完整编辑草稿并协调防重复提交。
@MainActor
final class DiningExpenseEditFlow: ObservableObject {
    /// 当前完整编辑中的草稿。
    @Published private(set) var draft: DiningExpenseEditDraft

    /// 当前提交流程状态。
    @Published private(set) var submissionState: DiningExpenseEditSubmissionState = .editing

    /// 草稿分类已连同流水一起被删除、需要用户重新选择分类的收支方向。
    @Published private(set) var directionsAwaitingCategory: Set<BookkeepingEntryType> = []

    /// 所编辑的流水本身是否已被删除（例如随原分类一起删除），删除后不能再保存。
    @Published private(set) var isTransactionRemoved = false

    /// 用户在本次编辑中亲手点选过分类的收支方向；切换方向时预填的默认分类不算。
    private(set) var pickedCategoryTypes: Set<BookkeepingEntryType> = []

    /// 由上层注入的本地更新动作。
    private let saveAction: DiningExpenseEditSaveAction

    /// 业务日与日期互转使用的公历；与新增流程一致，只取注入日历的时区。
    let calendar: Calendar

    /// 创建一份可测试的完整编辑流程。
    ///
    /// - Parameters:
    ///   - draft: 从已保存流水生成的编辑草稿。
    ///   - calendar: 提供当前时区的日历，内部统一转换为公历。
    ///   - saveAction: 原子更新流水和账户余额的动作。
    init(
        draft: DiningExpenseEditDraft,
        calendar: Calendar = .current,
        saveAction: @escaping DiningExpenseEditSaveAction
    ) {
        self.draft = draft
        self.calendar = TransactionDay.gregorianCalendar(basedOn: calendar)
        self.saveAction = saveAction
    }

    /// 当前是否正在保存。
    var isSaving: Bool {
        submissionState == .saving
    }

    /// 最近一次保存是否失败。
    var hasSaveError: Bool {
        submissionState == .failed
    }

    /// 金额与业务日均有效、当前方向的分类仍然可用、流水仍然存在且没有保存任务时允许提交。
    var canSubmit: Bool {
        draft.hasSavableAmount
            && TransactionDay.isValid(draft.transactionDay)
            && !directionsAwaitingCategory.contains(draft.entryType)
            && !isTransactionRemoved && !isSaving
    }

    /// 通过同一入口修改分类、账户、日期等字段；提交期间保持草稿稳定。
    func update(_ mutation: (inout DiningExpenseEditDraft) -> Void) {
        guard !isSaving else { return }
        mutation(&draft)
        markAsEditing()
    }

    /// 选择当前方向下的分类；若该方向的分类刚被删除，重新选择后恢复可提交。
    ///
    /// - Parameter key: 用户在分类面板中点选的分类 key。
    func selectCategory(key: String) {
        guard !isSaving else { return }
        pickedCategoryTypes.insert(draft.entryType)
        switch draft.entryType {
        case .expense: draft.expenseCategoryKey = key
        case .income: draft.incomeCategoryKey = key
        }
        directionsAwaitingCategory.remove(draft.entryType)
        markAsEditing()
    }

    /// 当前方向的草稿分类在分类管理里连同流水一起删除后，撤销这次选择，要求用户重新选择。
    ///
    /// 草稿里的 key 保持原值，只标记失效，避免把空字符串当成分类写进草稿。
    func clearCategory() {
        guard !isSaving else { return }
        pickedCategoryTypes.remove(draft.entryType)
        directionsAwaitingCategory.insert(draft.entryType)
        markAsEditing()
    }

    /// 所编辑的流水已不存在时调用，此后草稿不再允许提交。
    func markTransactionRemoved() {
        isTransactionRemoved = true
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

    /// 接收「退了」一栏的输入，规则和金额一样。
    ///
    /// - Parameters:
    ///   - refundText: 文本框当前尝试写入的金额字符。
    ///   - decimalSeparator: 当前系统区域使用的小数分隔符。
    ///   - fractionDigits: 允许的小数位数。
    func updateRefundText(_ refundText: String, decimalSeparator: String, fractionDigits: Int) {
        guard !isSaving,
              let normalizedRefundText = AccountAmountParser.normalizedLiveAmountText(
                  refundText,
                  decimalSeparator: decimalSeparator,
                  fractionDigits: fractionDigits
              )
        else { return }

        draft.refundText = normalizedRefundText
        markAsEditing()
    }

    /// 复制当前草稿并执行一次显式更新；失败时保留编辑内容。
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
