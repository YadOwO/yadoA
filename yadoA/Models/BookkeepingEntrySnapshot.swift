import Foundation

/// 一笔收支流水的完整字段快照，与持久化模型脱离，可以跨 context 传递。
///
/// 语音记账用它描述要写入的新流水，也用它在修改、删除前保存原样，供撤销时按原 UUID、
/// 保存时间和备注原样还原。只表达收入和支出，余额调整不使用它。
struct BookkeepingEntrySnapshot: Equatable, Sendable {
    /// 流水的稳定 UUID。
    let id: UUID

    /// 绑定账户的稳定 UUID。
    var accountID: UUID

    /// 收支方向。
    var entryType: BookkeepingEntryType

    /// 当前方向下的分类 key（预置 rawValue 或 `custom.<uuid>`）。
    var categoryKey: String

    /// 大于零、最多两位小数的账本币种金额；外币记账时是折算后的主货币金额，有退款时是退款之后的，全退时为 0。
    var amount: Decimal

    /// 这笔支出退回来的金额，和 `AccountTransaction.refundedAmount` 同一口径；没有退款时为 `nil`。
    var refundedAmount: Decimal?

    /// 外币记账的原币信息；普通记录为 `nil`。只用来显示，余额按 `amount` 计。
    var foreign: ForeignAmount?

    /// `YYYYMMDD` 公历记账日。
    var transactionDay: Int

    /// 可选备注；为 `nil` 时展示层回退到分类名称。
    var note: String?

    /// 首次保存时间，用于同日排序；还原时保持不变，流水回到原来的位置。
    var savedAt: Date

    /// 生成这笔流水的周期记账规则；手动记的流水为 `nil`。撤销语音删除时要原样还原来源。
    var recurringRuleID: UUID?

    /// 在哪本小账本；`nil` 是日常。撤销语音删除时要放回原来那本。
    var smallLedgerID: UUID?

    /// 成员逐一初始化。
    init(
        id: UUID,
        accountID: UUID,
        entryType: BookkeepingEntryType,
        categoryKey: String,
        amount: Decimal,
        transactionDay: Int,
        note: String? = nil,
        savedAt: Date,
        recurringRuleID: UUID? = nil,
        foreign: ForeignAmount? = nil,
        refundedAmount: Decimal? = nil,
        smallLedgerID: UUID? = nil
    ) {
        self.smallLedgerID = smallLedgerID
        self.refundedAmount = refundedAmount
        self.id = id
        self.foreign = foreign
        self.accountID = accountID
        self.entryType = entryType
        self.categoryKey = categoryKey
        self.amount = amount
        self.transactionDay = transactionDay
        self.note = note
        self.savedAt = savedAt
        self.recurringRuleID = recurringRuleID
    }

    /// 从合法的收入或支出流水生成快照；余额调整、币种和账本币种不同或损坏数据返回 `nil`。
    ///
    /// - Parameters:
    ///   - transaction: 需要拷贝的流水。
    ///   - ledgerCurrencyCode: 当前账本币种；流水币种和它不同时不能再按收支处理。
    init?(transaction: AccountTransaction, ledgerCurrencyCode: String) {
        guard transaction.currencyCode == ledgerCurrencyCode,
              let payload = try? transaction.validatedPayload(),
              let entry = payload.bookkeepingAmount,
              let reference = payload.categoryReference
        else { return nil }
        self.init(
            id: transaction.id,
            accountID: transaction.accountID,
            entryType: entry.entryType,
            categoryKey: reference.key,
            amount: entry.amount,
            transactionDay: transaction.transactionDay,
            note: transaction.note,
            savedAt: transaction.savedAt,
            recurringRuleID: transaction.recurringRuleID,
            foreign: transaction.foreignAmount,
            refundedAmount: transaction.refund?.amount,
            smallLedgerID: transaction.smallLedgerID
        )
    }

    /// 复用收支校验工厂生成尚未插入 context 的流水。
    ///
    /// - Parameter currencyCode: 写进流水的币种，即已校验账户的币种（等于账本币种）。
    /// - Returns: 已校验金额、日期、分类 key 格式并清理备注的流水。
    /// - Throws: 字段不符合持久化约束时抛出 `AccountTransactionValidationError`。
    func validatedTransaction(currencyCode: String) throws -> AccountTransaction {
        let transaction = switch entryType {
        case .expense:
            try AccountTransaction.validatingExpense(
                id: id, accountID: accountID, categoryKey: categoryKey, amount: amount,
                currencyCode: currencyCode,
                transactionDay: transactionDay, note: note ?? "", savedAt: savedAt,
                refundedAmount: refundedAmount
            )
        case .income:
            try AccountTransaction.validatingIncome(
                id: id, accountID: accountID, categoryKey: categoryKey, amount: amount,
                currencyCode: currencyCode,
                transactionDay: transactionDay, note: note ?? "", savedAt: savedAt
            )
        }
        transaction.recurringRuleID = recurringRuleID
        transaction.setForeignAmount(foreign)
        // 只是带给仓库的意愿，写入时由 `ModelContext.assign(_:toSmallLedger:)` 核对并建立归属
        transaction.smallLedgerID = smallLedgerID
        return transaction
    }
}

/// 在一次保存内执行的一条收支变更。
enum BookkeepingEntryMutation: Equatable, Sendable {
    /// 按快照新增一笔流水，并把金额计入账户余额。
    case insert(BookkeepingEntrySnapshot)

    /// 用快照的字段替换同 UUID 的已有流水（保存时间保持原值），并修正新旧账户余额。
    case replace(BookkeepingEntrySnapshot)

    /// 删除一笔流水，并撤销它对账户余额的影响。
    case delete(UUID)
}
