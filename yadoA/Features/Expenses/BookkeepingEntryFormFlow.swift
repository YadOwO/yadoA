import Foundation

/// 记账票据页面对草稿流程的统一要求。
///
/// 新增记账与编辑记账各自保留草稿模型和保存规则，只通过这层契约共用同一套页面。
@MainActor
protocol BookkeepingEntryFormFlow: ObservableObject {
    /// 当前收支方向。
    var formEntryType: BookkeepingEntryType { get }

    /// 当前方向下已确认的分类 key；尚未选择时返回 `nil`。
    var formCategoryKey: String? { get }

    /// 使用英文句点的金额字符缓冲区。
    var formAmountText: String { get }

    /// 当前绑定的账户 UUID；未选择时为 `nil`。
    var formAccountID: UUID? { get }

    /// 当前业务日对应的日期，供系统日期选择器使用。
    var formTransactionDate: Date { get }

    /// 备注原始值；留空时流水展示回退到分类名称。
    var formNote: String { get }

    /// 选的外币和汇率；为空表示按主货币记。
    var formForeignCurrency: ForeignCurrencySelection? { get }

    /// 当前是否正在保存。
    var isSaving: Bool { get }

    /// 最近一次保存是否失败。
    var hasSaveError: Bool { get }

    /// 草稿自身是否满足提交条件；账户是否仍然可用由页面另行确认。
    var canSubmit: Bool { get }

    /// 正在编辑的流水是否已被删除；新增记账始终为 `false`。
    var isEntryRemoved: Bool { get }

    /// 切换收支方向。
    func selectEntryType(_ entryType: BookkeepingEntryType)

    /// 选择当前方向下的分类。
    func selectCategory(key: String)

    /// 已选分类连同流水一起被删除、没有迁移目标时撤销选择。
    func clearCategory()

    /// 接收金额输入，统一小数点格式并按账本币种限制小数位（`fractionDigits` 为 0 时不接受小数点）。
    func updateAmountText(_ amountText: String, decimalSeparator: String, fractionDigits: Int)

    /// 回填用户选中的账户。
    func selectFormAccount(id: UUID)

    /// 修改记账日期。
    func updateTransactionDate(_ date: Date)

    /// 修改备注。
    func updateNote(_ note: String)

    /// 换记账币种：`nil` 回到主货币；已填金额按新币种的小数位截掉多余的小数。
    func selectForeignCurrency(_ selection: ForeignCurrencySelection?, fractionDigits: Int)

    /// 写入外币的汇率（本机后来取到了汇率，或用户手改了主货币金额）；没选外币时忽略。
    func updateExchangeRate(_ rate: Decimal)

    /// 执行一次显式保存，仅在持久化成功后调用 `onSaved`。
    func submit(onSaved: @escaping @MainActor () -> Void) async
}

/// 新增记账流程：分类需要用户明确确认。
extension DiningExpenseEntryFlow: BookkeepingEntryFormFlow {
    var formEntryType: BookkeepingEntryType { draft.entryType }

    var formCategoryKey: String? { selectedCategoryKey }

    var formAmountText: String { draft.amountText }

    var formAccountID: UUID? { draft.accountID }

    var formTransactionDate: Date { transactionDate }

    var formNote: String { draft.note }

    var formForeignCurrency: ForeignCurrencySelection? { draft.foreignCurrency }

    var isEntryRemoved: Bool { false }

    func selectFormAccount(id: UUID) {
        selectAccount(id: id)
    }
}

/// 编辑记账流程：两个方向的分类都保留在草稿里，切换方向后无需重新确认。
extension DiningExpenseEditFlow: BookkeepingEntryFormFlow {
    var formEntryType: BookkeepingEntryType { draft.entryType }

    var formCategoryKey: String? {
        // 当前方向的分类已随流水一起删除时视为未选择，页面会提示重新选择。
        guard !directionsAwaitingCategory.contains(draft.entryType) else { return nil }
        return draft.entryType == .expense ? draft.expenseCategoryKey : draft.incomeCategoryKey
    }

    var formAmountText: String { draft.amountText }

    var formAccountID: UUID? { draft.accountID }

    var formTransactionDate: Date {
        TransactionDay.date(from: draft.transactionDay, calendar: calendar) ?? calendar.startOfDay(for: .now)
    }

    var formNote: String { draft.note }

    var isEntryRemoved: Bool { isTransactionRemoved }

    func selectEntryType(_ entryType: BookkeepingEntryType) {
        update { $0.entryType = entryType }
    }

    func selectFormAccount(id: UUID) {
        update { $0.accountID = id }
    }

    func updateTransactionDate(_ date: Date) {
        update { $0.transactionDay = TransactionDay.encode(date, calendar: calendar) }
    }

    func updateNote(_ note: String) {
        update { $0.note = note }
    }

    var formForeignCurrency: ForeignCurrencySelection? { draft.foreignCurrency }

    func selectForeignCurrency(_ selection: ForeignCurrencySelection?, fractionDigits: Int) {
        update {
            $0.foreignCurrency = selection
            $0.amountText = AmountExpression.droppingFractionDigits(from: $0.amountText, fractionDigits: fractionDigits)
        }
    }

    func updateExchangeRate(_ rate: Decimal) {
        guard draft.foreignCurrency != nil, rate > 0 else { return }
        update { $0.foreignCurrency?.rate = ForeignAmount.roundedRate(rate) }
    }
}
