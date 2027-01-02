import Foundation

/// 记账草稿无法转换为待保存流水时的校验错误。
enum DiningExpenseDraftValidationError: Error, Equatable {
    /// 当前草稿尚未选择绑定账户。
    case accountRequired
}

/// 记账草稿当前选择的收支方向。
enum BookkeepingEntryType: String, CaseIterable, Identifiable, Sendable {
    /// 支出记账。
    case expense

    /// 收入记账。
    case income

    /// SwiftUI 选择器使用稳定值作为标识。
    var id: String { rawValue }
}

/// 记账页面生命周期内持有的单份收支草稿；可哈希是为了放进导航路由。
struct DiningExpenseDraft: Hashable, Sendable {
    /// 页面打开时生成且在失败重试期间保持不变的流水 UUID。
    let id: UUID

    /// 当前选择的账户 UUID；未选择时为 `nil`。
    var accountID: UUID?

    /// 当前记账方向，新草稿默认支出以兼容现有流程。
    var entryType: BookkeepingEntryType

    /// 支出方向下选择的分类 key，新草稿默认使用餐饮。
    var expenseCategoryKey: String

    /// 收入方向下选择的分类 key，新草稿默认工资。
    var incomeCategoryKey: String

    /// 系统数字键盘维护的金额字符缓冲区；选了外币时是原币金额。
    var amountText: String

    /// 选的外币和汇率；为空表示按主货币记。
    var foreignCurrency: ForeignCurrencySelection?

    /// 退回来的金额，和 `amountText` 同一种币；没有退款时为 `nil`。新记一笔不填它，只有编辑时经 `DiningExpenseEditDraft` 带进来。
    var refundedAmount: Decimal?

    /// 用户选择的公历记账日，使用 `YYYYMMDD` 整数表达。
    var transactionDay: Int

    /// 允许为空的备注原始值。
    var note: String

    /// 记到哪本小账本；`nil` 是日常。
    var smallLedgerID: UUID?

    /// 创建收支草稿。
    ///
    /// - Parameters:
    ///   - id: 页面生命周期内稳定的流水 UUID。
    ///   - accountID: 可选的绑定账户 UUID。
    ///   - entryType: 收支方向，默认支出。
    ///   - expenseCategoryKey: 支出分类 key，默认餐饮。
    ///   - incomeCategoryKey: 收入分类 key，默认工资。
    ///   - amountText: 系统数字键盘生成的金额字符。
    ///   - transactionDay: `YYYYMMDD` 公历记账日。
    ///   - note: 允许为空的备注。
    ///   - foreignCurrency: 选的外币和汇率，默认按主货币记。
    ///   - refundedAmount: 退回来的金额，默认没有退款。
    ///   - smallLedgerID: 记到哪本小账本，默认日常。
    init(
        id: UUID = UUID(),
        accountID: UUID? = nil,
        entryType: BookkeepingEntryType = .expense,
        expenseCategoryKey: String = ExpenseCategory.dining.rawValue,
        incomeCategoryKey: String = IncomeCategory.salary.rawValue,
        amountText: String = "",
        transactionDay: Int,
        note: String = "",
        foreignCurrency: ForeignCurrencySelection? = nil,
        refundedAmount: Decimal? = nil,
        smallLedgerID: UUID? = nil
    ) {
        self.smallLedgerID = smallLedgerID
        self.refundedAmount = refundedAmount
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

    /// 以一笔已有收支为模板创建“再记一笔”的新草稿：沿用方向、分类、金额、账户、备注和所在的账本，日期改为指定日期。
    ///
    /// - Parameters:
    ///   - transaction: 作为模板的流水；不是合法收支时返回 `nil`。
    ///   - accounts: 当前账户快照；原账户已不能记账时不带账户，由记账页面填入默认账户。
    ///   - ledgerCurrencyCode: 当前账本币种；流水或账户的币种和它不同时不能再记。
    ///   - transactionDay: 新草稿的 `YYYYMMDD` 记账日。
    ///   - catalog: 解析另一方向默认分类使用的分类目录。
    init?(
        repeating transaction: AccountTransaction,
        accounts: [Account],
        ledgerCurrencyCode: String,
        transactionDay: Int,
        catalog: BookkeepingCategoryCatalog = .presets
    ) {
        guard let source = DiningExpenseEditDraft(
            transaction: transaction,
            ledgerCurrencyCode: ledgerCurrencyCode,
            catalog: catalog
        ) else { return nil }
        let isAccountAvailable = accounts.contains {
            $0.id == source.accountID && $0.acceptsBookkeepingEntries(ledgerCurrencyCode: ledgerCurrencyCode)
        }
        self.init(
            accountID: isAccountAvailable ? source.accountID : nil,
            entryType: source.entryType,
            expenseCategoryKey: source.expenseCategoryKey,
            incomeCategoryKey: source.incomeCategoryKey,
            amountText: source.amountText,
            transactionDay: transactionDay,
            note: source.note,
            // 沿用原来的币种，但汇率留空：新的一笔要用现在的汇率，由记账页从本机汇率补上
            foreignCurrency: source.foreignCurrency.map { ForeignCurrencySelection(currencyCode: $0.currencyCode, rate: nil) },
            smallLedgerID: source.smallLedgerID
        )
    }

    /// 当前收支方向下选择的分类 key。
    var categoryKey: String {
        entryType == .expense ? expenseCategoryKey : incomeCategoryKey
    }

    /// 按页面统一后的英文句点格式解析精确金额；有退款时是退款之前付的钱。
    var amount: Decimal? {
        guard let amount = AccountAmountParser.cnyAmount(fromNormalized: amountText),
              amount > 0
        else { return nil }
        return amount
    }

    /// 这笔支出上有效的退款；收入、没填或填了 0 时为 `nil`。
    private var effectiveRefund: Decimal? {
        guard entryType == .expense, let refundedAmount, refundedAmount > 0 else { return nil }
        return refundedAmount
    }

    /// 退款之后实际花的钱，按填的币种；金额不合法、退的比付的多时为 `nil`，全退时为 0。
    var netAmount: Decimal? {
        guard let amount else { return nil }
        guard let effectiveRefund else { return amount }
        return effectiveRefund <= amount ? amount - effectiveRefund : nil
    }

    /// 选了外币时配上原币金额（退款之后的）的原币信息；按主货币记、没有汇率或金额不合法时为 `nil`。
    var foreignAmount: ForeignAmount? {
        foreignCurrency?.foreignAmount(amount: netAmount, allowsZero: effectiveRefund != nil)
    }

    /// 金额和币种是否已经可以保存：金额合法、退款不超过付的钱，选了外币时还要有汇率。
    var hasSavableAmount: Bool {
        netAmount != nil && (foreignCurrency == nil || foreignAmount != nil)
    }

    /// 记进账本的主货币金额：按主货币记时就是填的金额，外币时按汇率折算。
    ///
    /// - Parameter mainCurrencyCode: 主货币代码，决定折算结果保留几位小数。
    /// - Returns: 退款之后的主货币金额，只有全退时是 0；金额不合法、外币缺汇率或折算后舍入成零时为 `nil`。
    func ledgerAmount(mainCurrencyCode: String) -> Decimal? {
        guard foreignCurrency != nil else { return netAmount }
        guard let foreignAmount else { return nil }
        let converted = foreignAmount.convertedAmount(into: mainCurrencyCode)
        return converted > 0 || foreignAmount.amount == 0 ? converted : nil
    }
}

extension AccountTransaction {
    /// 校验记账草稿并生成尚未插入 context 的收支流水。
    ///
    /// - Parameters:
    ///   - draft: 页面提交时复制的记账草稿。
    ///   - currencyCode: 写进流水的币种，即当前账本币种；外币金额按汇率折成它。
    ///   - savedAt: 注入的真实保存时间。
    /// - Returns: 已校验账户选择、金额、日期和备注的流水；选了外币时带上原币信息。
    /// - Throws: 账户未选择或流水字段无效时抛出对应校验错误。
    static func validating(
        draft: DiningExpenseDraft,
        currencyCode: String,
        savedAt: Date = .now
    ) throws -> AccountTransaction {
        guard let accountID = draft.accountID else {
            throw DiningExpenseDraftValidationError.accountRequired
        }
        guard let amount = draft.ledgerAmount(mainCurrencyCode: currencyCode) else {
            throw AccountTransactionValidationError.invalidAmount
        }

        let transaction = switch draft.entryType {
        case .expense:
            try validatingExpense(
                id: draft.id,
                accountID: accountID,
                categoryKey: draft.expenseCategoryKey,
                amount: amount,
                currencyCode: currencyCode,
                transactionDay: draft.transactionDay,
                note: draft.note,
                savedAt: savedAt,
                refundedAmount: draft.refundedAmount
            )
        case .income:
            try validatingIncome(
                id: draft.id,
                accountID: accountID,
                categoryKey: draft.incomeCategoryKey,
                amount: amount,
                currencyCode: currencyCode,
                transactionDay: draft.transactionDay,
                note: draft.note,
                savedAt: savedAt
            )
        }
        transaction.setForeignAmount(draft.foreignAmount)
        // 只是带给仓库的意愿，写入时由 `ModelContext.assign(_:toSmallLedger:)` 核对并建立归属
        transaction.smallLedgerID = draft.smallLedgerID
        return transaction
    }
}
