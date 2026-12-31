import Foundation
import SwiftData

/// 账户流水无法转换为持久化模型时的领域校验错误。
enum AccountTransactionValidationError: Error, Equatable {
    /// 持久化类型不在当前版本支持的账户流水集合内。
    case unknownType(String)

    /// 类型与支出、余额快照等专属字段组合不匹配。
    case invalidPayload

    /// 支出金额必须大于零（全额退款的可以是零），且最多精确到 CNY 的两位小数。
    case invalidAmount

    /// 余额调整的前后值、差额或 CNY 精度不自洽。
    case invalidBalanceAdjustment

    /// 余额调整的精确十进制差额计算失败。
    case balanceCalculationFailed

    /// 转账缺少转入账户、转入转出是同一个账户，或非转账流水带了转入账户。
    case invalidTransferAccounts

    /// 记账日必须是有效的 `YYYYMMDD` 公历日期。
    case invalidTransactionDay
}

/// 账户范围内持久化流水的稳定类型。
enum AccountTransactionType: String, Sendable {
    /// 支出流水；沿用首版餐饮流水的持久化值以兼容已有本地数据。
    case expense = "diningExpense"

    /// 收入流水。
    case income

    /// 直接设置账户总余额产生的调整流水。
    case balanceAdjustment

    /// 账户之间的转账：挂在转出账户上，同时记录转入账户；不计入收支。
    case transfer
}

/// 预置的支出分类；顺序即默认排序，rawValue 即流水引用的分类 key。
enum ExpenseCategory: String, CaseIterable, Identifiable, Sendable {
    /// 餐饮支出。
    case dining

    /// 购物支出。
    case shopping

    /// 日常用品支出。
    case dailyNecessities

    /// 公共交通与通勤支出。
    case transportation

    /// 游戏、影音等娱乐支出。
    case entertainment

    /// 电话、网络等通讯支出。
    case communication

    /// 服装鞋帽支出。
    case clothing

    /// 房租、房贷等住房支出。
    case housing

    /// 家具、家电等居家支出。
    case household

    /// 医疗与健康服务支出。
    case medical

    /// 学习与教育支出。
    case education

    /// 宠物相关支出。
    case pets

    /// 出行与旅行支出。
    case travel

    /// 汽车相关支出。
    case automotive

    /// 人情往来与礼物支出。
    case socialGifts

    /// 无法归入其他分类的支出。
    case other

    /// SwiftUI 列表使用稳定持久化值作为标识。
    var id: String { rawValue }
}

/// 预置的收入分类；顺序即默认排序，rawValue 即流水引用的分类 key。
enum IncomeCategory: String, CaseIterable, Identifiable, Sendable {
    /// 工资与固定薪酬。
    case salary

    /// 奖金与绩效收入。
    case bonus

    /// 投资收益与分红。
    case investment

    /// 兼职、副业等劳务收入。
    case partTime

    /// 报销款。
    case reimbursement

    /// 退款与退货返款。
    case refund

    /// 礼金、赠与等收入。
    case gifts

    /// 无法归入其他分类的收入。
    case other

    /// SwiftUI 列表使用稳定持久化值作为标识。
    var id: String { rawValue }
}

/// 从 SwiftData 可选字段中严格解码出的账户流水业务载荷。
enum AccountTransactionPayload: Equatable, Sendable {
    /// 带分类 key 的支出金额；key 为预置 rawValue 或自定义分类 key。
    case expense(categoryKey: String, amount: Decimal)

    /// 带分类 key 的收入金额；key 为预置 rawValue 或自定义分类 key。
    case income(categoryKey: String, amount: Decimal)

    /// 余额调整的完整前值、后值与带符号差额。
    case balanceAdjustment(before: Decimal, after: Decimal, delta: Decimal)

    /// 从流水所在账户转到 `toAccountID` 的正数金额。
    case transfer(toAccountID: UUID, amount: Decimal)

    /// 真实收支的方向与正数金额；余额调整和转账不属于收支，返回 `nil`。
    var bookkeepingAmount: (entryType: BookkeepingEntryType, amount: Decimal)? {
        switch self {
        case let .expense(_, amount):
            (.expense, amount)
        case let .income(_, amount):
            (.income, amount)
        case .balanceAdjustment, .transfer:
            nil
        }
    }
}

/// SwiftData 中持久化的类型化账户流水。
@Model
final class AccountTransaction {
    /// 跨启动保持稳定的流水标识。
    @Attribute(.unique) var id: UUID

    /// 流水绑定账户的稳定 UUID。
    var accountID: UUID

    /// `AccountTransactionType.rawValue` 的持久化值。
    var typeRawValue: String

    /// 收支引用的分类 key（预置 rawValue 或 `custom.<uuid>`）；余额调整必须为 `nil`。
    var categoryRawValue: String?

    /// 收支和转账以正数保存的精确金额，有退款的支出是退款之后的金额，全退时为 0；其他类型必须为 `nil`。
    var amount: Decimal?

    /// 余额调整保存时从账户重新读取的调整前余额。
    var balanceBefore: Decimal?

    /// 余额调整后直接设置的目标总余额。
    var balanceAfter: Decimal?

    /// `balanceAfter - balanceBefore` 的带符号差额。
    var balanceDelta: Decimal?

    /// 转账的转入账户；流水本身挂在转出账户上。其他类型必须为 `nil`。
    var counterpartAccountID: UUID?

    /// 账本币种（主货币）的 ISO 4217 代码；外币账户上的流水也写账本币种，账户自己的币种看 `Account.balanceCurrencyCode`。
    ///
    /// 收支的 `amount` 按它算；余额调整和转账的金额按所在账户余额的币种算（外币账户就是外币），见 `docs/rules/multi-currency-rules.md`。
    var currencyCode: String

    /// 用户业务日，使用 `YYYYMMDD` 整数保存。
    var transactionDay: Int

    /// 去除首尾空白后的可选备注；收支展示时以备注为主行，为空时回退到分类名称。
    var note: String?

    /// 流水首次成功保存的时间，用于同一业务日内排序。
    var savedAt: Date

    /// 生成这笔流水的周期记账规则；手动记的流水为 `nil`。规则删除后仍保留原值，只作来源标记。
    var recurringRuleID: UUID?

    /// 外币记账时的原币金额；普通记录为 `nil`。`amount` 仍是折算后的主货币金额。
    var originalAmount: Decimal?

    /// 外币记账时的原币 ISO 4217 代码；普通记录为 `nil`。
    var originalCurrencyCode: String?

    /// 外币记账时锁定的汇率（1 原币折合多少主货币）；普通记录为 `nil`。
    var exchangeRate: Decimal?

    /// 跨币种转账（换汇）时转入账户收到的金额，按转入账户余额的币种记，大于零；同币种转账为 `nil`，转入金额就是 `amount`。
    ///
    /// 转账的 `amount` 是从转出账户扣的金额，按转出账户余额的币种记。只有转账能带它，见 `transferInAmount(_:)`。
    var counterpartAmount: Decimal?

    /// 这笔支出退回来的金额，大于零；没有退款时为 `nil`。
    ///
    /// 币种和用户填的金额一致：外币记录按原币，其余按账本币种。`amount`（和 `originalAmount`）已经是退款之后的数，
    /// 不要再减一次；全退时 `amount` 是 0。读它用 `refund`，规则见 `docs/rules/refund-rules.md`。
    var refundedAmount: Decimal?

    /// 所在小账本的 UUID；在日常里时为 `nil`。
    ///
    /// 照 `SmallLedgerLink` 算出来的本机缓存，不进同步和备份的内容；只经 `ModelContext.assign(_:toSmallLedger:)` 改。
    var smallLedgerID: UUID?

    /// 是否单独算：在一本不算进每月的小账本里，首页、图表、账单、预算、小组件都不读它。
    ///
    /// 查询里不能关联到小账本，所以把结果存在流水上供筛选；和 `smallLedgerID` 一样是本机缓存。
    var isKeptApart: Bool = false

    /// 这笔支出上的退款；没有退款、不是支出或金额不合法时为 `nil`。
    var refund: EntryRefund? {
        guard let refundedAmount = Self.validRefundedAmount(refundedAmount, typeRawValue: typeRawValue),
              let amount
        else { return nil }
        let foreign = foreignAmount
        return EntryRefund(
            amount: refundedAmount,
            paidAmount: (foreign?.amount ?? amount) + refundedAmount,
            currencyCode: foreign?.currencyCode ?? currencyCode
        )
    }

    /// 退款之前付的主货币金额；没有退款时就是 `amount`。导入账单查重、折算到外币账户时用它和原价比。
    ///
    /// - Parameter amount: 收支载荷里的主货币金额（退款之后的）。
    /// - Returns: 加回退款的主货币金额；外币记录按锁定的汇率折算。
    func paidLedgerAmount(_ amount: Decimal) -> Decimal {
        guard let refund else { return amount }
        guard let foreign = foreignAmount else { return refund.paidAmount }
        return ForeignAmount.converting(refund.paidAmount, rate: foreign.rate, into: currencyCode)
    }

    /// 只有支出能带退款；金额要大于零、最多两位小数，否则当作没有退款。
    ///
    /// - Parameters:
    ///   - value: 持久化或备份里的退款金额。
    ///   - typeRawValue: 流水类型的持久化值。
    /// - Returns: 合法的退款金额。
    static func validRefundedAmount(_ value: Decimal?, typeRawValue: String) -> Decimal? {
        guard typeRawValue == AccountTransactionType.expense.rawValue,
              let value, value > 0, AccountAmountParser.hasCNYPrecision(value)
        else { return nil }
        return value
    }

    /// 外币记账的原币信息；三个字段不全或不合法、或原币就是流水自己的币种时为 `nil`，按普通记录处理。
    var foreignAmount: ForeignAmount? {
        guard let foreign = ForeignAmount(
            amount: originalAmount,
            currencyCode: originalCurrencyCode,
            rate: exchangeRate,
            // 全退的外币支出原币金额是 0，币种和汇率还要留着，改回来时用
            allowsZero: Self.validRefundedAmount(refundedAmount, typeRawValue: typeRawValue) != nil
        ), foreign.currencyCode != currencyCode
        else { return nil }
        return foreign
    }

    /// 写入或清空原币信息；只有收支可以带原币，其他类型和原币等于流水币种时一律清空。
    ///
    /// - Parameter foreign: 原币信息，`nil` 表示普通的主货币记录。
    func setForeignAmount(_ foreign: ForeignAmount?) {
        let isBookkeeping = transactionType == .expense || transactionType == .income
        guard let foreign, isBookkeeping, foreign.currencyCode != currencyCode else {
            originalAmount = nil
            originalCurrencyCode = nil
            exchangeRate = nil
            return
        }
        originalAmount = foreign.amount
        originalCurrencyCode = foreign.currencyCode
        exchangeRate = foreign.rate
    }

    /// 收支对所在账户余额生效的金额：外币账户上取原币金额（原币就是账户的币种时），其余取主货币金额。
    ///
    /// 外币账户的余额按它自己的币种记，所以收支按原币增减；写入时保证外币账户上的收支都带着账户币种的原币，
    /// 万一没有（例如旧版本改过这笔），退回主货币金额，各端算出来的结果仍然一致。
    /// 仓库增量改余额和 `AccountBalanceRebuilder` 全量重算都按它算。
    /// - Parameters:
    ///   - amount: 收支载荷里的主货币金额（正数，撤销时可以是负数）。
    ///   - accountCurrencyCode: 账户余额的币种（`Account.balanceCurrencyCode`）。
    /// - Returns: 对账户余额生效的金额，正负号和 `amount` 相同。
    func balanceAmount(_ amount: Decimal, accountCurrencyCode: String) -> Decimal {
        guard accountCurrencyCode != currencyCode,
              let foreign = foreignAmount,
              foreign.currencyCode == accountCurrencyCode
        else { return amount }
        return amount < 0 ? -foreign.amount : foreign.amount
    }

    /// 转账时转入账户收到的金额：跨币种转账取 `counterpartAmount`，否则和转出金额相同。
    ///
    /// - Parameter amount: 转账载荷里的转出金额。
    /// - Returns: 转入账户余额增加的金额（按转入账户的币种）。
    func transferInAmount(_ amount: Decimal) -> Decimal {
        guard transactionType == .transfer, let counterpartAmount, counterpartAmount > 0 else { return amount }
        return counterpartAmount
    }

    /// 已知持久化值对应的账户流水类型；未知或损坏值返回 `nil`。
    var transactionType: AccountTransactionType? {
        AccountTransactionType(rawValue: typeRawValue)
    }

    /// 预置支出分类；非支出类型、自定义分类或损坏值返回 `nil`。
    var category: ExpenseCategory? {
        guard transactionType == .expense, let categoryRawValue else { return nil }
        return ExpenseCategory(rawValue: categoryRawValue)
    }

    /// 预置收入分类；非收入类型、自定义分类或损坏值返回 `nil`。
    var incomeCategory: IncomeCategory? {
        guard transactionType == .income, let categoryRawValue else { return nil }
        return IncomeCategory(rawValue: categoryRawValue)
    }

    /// 严格校验并解码当前持久化字段，避免各消费层重复解释可选字段矩阵。
    func validatedPayload() throws -> AccountTransactionPayload {
        try Self.validatedPayload(
            typeRawValue: typeRawValue,
            categoryRawValue: categoryRawValue,
            amount: amount,
            balanceBefore: balanceBefore,
            balanceAfter: balanceAfter,
            balanceDelta: balanceDelta,
            counterpartAccountID: counterpartAccountID,
            refundedAmount: refundedAmount
        )
    }

    /// 直接构造已完成类型字段矩阵校验的持久化流水。
    private init(
        id: UUID,
        accountID: UUID,
        typeRawValue: String,
        categoryRawValue: String?,
        amount: Decimal?,
        balanceBefore: Decimal?,
        balanceAfter: Decimal?,
        balanceDelta: Decimal?,
        counterpartAccountID: UUID?,
        currencyCode: String,
        transactionDay: Int,
        note: String?,
        savedAt: Date
    ) {
        self.id = id
        self.accountID = accountID
        self.typeRawValue = typeRawValue
        self.categoryRawValue = categoryRawValue
        self.amount = amount
        self.balanceBefore = balanceBefore
        self.balanceAfter = balanceAfter
        self.balanceDelta = balanceDelta
        self.counterpartAccountID = counterpartAccountID
        self.currencyCode = currencyCode
        self.transactionDay = transactionDay
        self.note = note
        self.savedAt = savedAt
    }

    /// 校验并清理支出字段，生成尚未插入 context 的账户流水。
    ///
    /// - Parameters:
    ///   - id: 页面草稿生命周期内保持稳定的流水 UUID。
    ///   - accountID: 流水绑定账户的稳定 UUID。
    ///   - categoryKey: 用户选择的支出分类 key。
    ///   - amount: 大于零且最多两位小数的 CNY 支出金额；有退款时是退款之后的金额，全退可以是 0。
    ///   - refundedAmount: 退回来的金额；没有退款传 `nil`。
    ///   - transactionDay: 用户选择的 `YYYYMMDD` 公历记账日。
    ///   - note: 允许为空的备注原始值。
    ///   - savedAt: 注入的保存时间，便于同日排序与确定性测试。
    /// - Returns: 已完成支出专属字段校验和清理的账户流水。
    /// - Throws: 金额、记账日、分类 key 格式或字段组合不符合持久化约束时抛出校验错误。
    static func validatingExpense(
        id: UUID,
        accountID: UUID,
        categoryKey: String,
        amount: Decimal,
        currencyCode: String,
        transactionDay: Int,
        note: String = "",
        savedAt: Date = .now,
        refundedAmount: Decimal? = nil
    ) throws -> AccountTransaction {
        try validatingPersistedFields(
            id: id,
            accountID: accountID,
            typeRawValue: AccountTransactionType.expense.rawValue,
            categoryRawValue: categoryKey,
            amount: amount,
            balanceBefore: nil,
            balanceAfter: nil,
            balanceDelta: nil,
            currencyCode: currencyCode,
            transactionDay: transactionDay,
            note: note,
            savedAt: savedAt,
            refundedAmount: refundedAmount
        )
    }

    /// 使用预置支出分类创建支出，供夹具、预览和测试使用。
    static func validatingExpense(
        id: UUID,
        accountID: UUID,
        category: ExpenseCategory,
        amount: Decimal,
        currencyCode: String,
        transactionDay: Int,
        note: String = "",
        savedAt: Date = .now
    ) throws -> AccountTransaction {
        try validatingExpense(
            id: id,
            accountID: accountID,
            categoryKey: category.rawValue,
            amount: amount,
            currencyCode: currencyCode,
            transactionDay: transactionDay,
            note: note,
            savedAt: savedAt
        )
    }

    /// 校验并清理收入字段，生成尚未插入 context 的账户流水。
    static func validatingIncome(
        id: UUID,
        accountID: UUID,
        categoryKey: String,
        amount: Decimal,
        currencyCode: String,
        transactionDay: Int,
        note: String = "",
        savedAt: Date = .now
    ) throws -> AccountTransaction {
        try validatingPersistedFields(
            id: id,
            accountID: accountID,
            typeRawValue: AccountTransactionType.income.rawValue,
            categoryRawValue: categoryKey,
            amount: amount,
            balanceBefore: nil,
            balanceAfter: nil,
            balanceDelta: nil,
            currencyCode: currencyCode,
            transactionDay: transactionDay,
            note: note,
            savedAt: savedAt
        )
    }

    /// 使用预置收入分类创建收入，供夹具、预览和测试使用。
    static func validatingIncome(
        id: UUID,
        accountID: UUID,
        category: IncomeCategory,
        amount: Decimal,
        currencyCode: String,
        transactionDay: Int,
        note: String = "",
        savedAt: Date = .now
    ) throws -> AccountTransaction {
        try validatingIncome(
            id: id,
            accountID: accountID,
            categoryKey: category.rawValue,
            amount: amount,
            currencyCode: currencyCode,
            transactionDay: transactionDay,
            note: note,
            savedAt: savedAt
        )
    }

    /// 使用餐饮默认分类创建支出，兼容首版调用与测试夹具。
    static func validatingDiningExpense(
        id: UUID,
        accountID: UUID,
        amount: Decimal,
        currencyCode: String,
        transactionDay: Int,
        note: String = "",
        savedAt: Date = .now
    ) throws -> AccountTransaction {
        try validatingExpense(
            id: id,
            accountID: accountID,
            category: .dining,
            amount: amount,
            currencyCode: currencyCode,
            transactionDay: transactionDay,
            note: note,
            savedAt: savedAt
        )
    }

    /// 根据调整前后余额派生差额，生成尚未插入 context 的调整流水。
    ///
    /// - Parameters:
    ///   - id: 调整 Sheet 生命周期内保持稳定的流水 UUID。
    ///   - accountID: 流水绑定账户的稳定 UUID。
    ///   - balanceBefore: 保存边界从账户重新读取的当前余额。
    ///   - balanceAfter: 用户直接设置的目标总余额。
    ///   - transactionDay: 保存当天的 `YYYYMMDD` 公历业务日。
    ///   - note: 允许为空的调整原因原始值。
    ///   - savedAt: 注入的保存时间，便于同日排序与确定性测试。
    /// - Returns: 已自动计算并校验带符号差额的余额调整流水。
    /// - Throws: 快照精度、差额或记账日不符合持久化约束时抛出校验错误。
    static func validatingBalanceAdjustment(
        id: UUID,
        accountID: UUID,
        balanceBefore: Decimal,
        balanceAfter: Decimal,
        currencyCode: String,
        transactionDay: Int,
        note: String = "",
        savedAt: Date = .now
    ) throws -> AccountTransaction {
        let balanceDelta = try calculatedBalanceDelta(
            balanceBefore: balanceBefore,
            balanceAfter: balanceAfter
        )
        return try validatingPersistedFields(
            id: id,
            accountID: accountID,
            typeRawValue: AccountTransactionType.balanceAdjustment.rawValue,
            categoryRawValue: nil,
            amount: nil,
            balanceBefore: balanceBefore,
            balanceAfter: balanceAfter,
            balanceDelta: balanceDelta,
            currencyCode: currencyCode,
            transactionDay: transactionDay,
            note: note,
            savedAt: savedAt
        )
    }

    /// 校验转账字段，生成尚未插入 context 的转账流水。
    ///
    /// - Parameters:
    ///   - id: 转账表单生命周期内保持稳定的流水 UUID。
    ///   - fromAccountID: 转出账户 UUID，流水挂在这个账户上。
    ///   - toAccountID: 转入账户 UUID，不能与转出账户相同。
    ///   - amount: 从转出账户扣的金额，大于零且最多两位小数，按转出账户余额的币种。
    ///   - counterpartAmount: 跨币种转账时转入账户收到的金额（按转入账户的币种）；同币种转账传 `nil`。
    ///   - transactionDay: 用户选择的 `YYYYMMDD` 公历记账日。
    ///   - note: 允许为空的备注原始值。
    ///   - savedAt: 注入的保存时间，便于同日排序与确定性测试。
    /// - Returns: 已完成转账专属字段校验和清理的账户流水。
    /// - Throws: 金额、记账日或转入转出账户不符合约束时抛出校验错误。
    static func validatingTransfer(
        id: UUID,
        fromAccountID: UUID,
        toAccountID: UUID,
        amount: Decimal,
        counterpartAmount: Decimal? = nil,
        currencyCode: String,
        transactionDay: Int,
        note: String = "",
        savedAt: Date = .now
    ) throws -> AccountTransaction {
        if let counterpartAmount {
            guard counterpartAmount > 0, AccountAmountParser.hasCNYPrecision(counterpartAmount) else {
                throw AccountTransactionValidationError.invalidAmount
            }
        }
        let transaction = try validatingPersistedFields(
            id: id,
            accountID: fromAccountID,
            typeRawValue: AccountTransactionType.transfer.rawValue,
            categoryRawValue: nil,
            amount: amount,
            balanceBefore: nil,
            balanceAfter: nil,
            balanceDelta: nil,
            counterpartAccountID: toAccountID,
            currencyCode: currencyCode,
            transactionDay: transactionDay,
            note: note,
            savedAt: savedAt
        )
        transaction.counterpartAmount = counterpartAmount
        return transaction
    }

    /// 验证持久化字段是否严格符合指定流水类型的专属字段矩阵。
    ///
    /// 正常业务写入应使用类型专属工厂；该边界用于让 schema 转换与模型测试
    /// 确认未知类型、字段混用和不自洽快照无法进入持久层。
    static func validatingPersistedFields(
        id: UUID,
        accountID: UUID,
        typeRawValue: String,
        categoryRawValue: String?,
        amount: Decimal?,
        balanceBefore: Decimal?,
        balanceAfter: Decimal?,
        balanceDelta: Decimal?,
        counterpartAccountID: UUID? = nil,
        currencyCode: String,
        transactionDay: Int,
        note: String = "",
        savedAt: Date = .now,
        refundedAmount: Decimal? = nil
    ) throws -> AccountTransaction {
        guard TransactionDay.isValid(transactionDay) else {
            throw AccountTransactionValidationError.invalidTransactionDay
        }
        _ = try validatedPayload(
            typeRawValue: typeRawValue,
            categoryRawValue: categoryRawValue,
            amount: amount,
            balanceBefore: balanceBefore,
            balanceAfter: balanceAfter,
            balanceDelta: balanceDelta,
            counterpartAccountID: counterpartAccountID,
            refundedAmount: refundedAmount
        )
        if let counterpartAccountID {
            guard counterpartAccountID != accountID else {
                throw AccountTransactionValidationError.invalidTransferAccounts
            }
        }

        let transaction = AccountTransaction(
            id: id,
            accountID: accountID,
            typeRawValue: typeRawValue,
            categoryRawValue: categoryRawValue,
            amount: amount,
            balanceBefore: balanceBefore,
            balanceAfter: balanceAfter,
            balanceDelta: balanceDelta,
            counterpartAccountID: counterpartAccountID,
            currencyCode: currencyCode,
            transactionDay: transactionDay,
            note: sanitizedOptionalText(note),
            savedAt: savedAt
        )
        // 不合法的退款不写进去，按没有退款收下
        transaction.refundedAmount = validRefundedAmount(refundedAmount, typeRawValue: typeRawValue)
        return transaction
    }

    /// 校验类型专属字段矩阵并返回不可混用的业务载荷。
    private static func validatedPayload(
        typeRawValue: String,
        categoryRawValue: String?,
        amount: Decimal?,
        balanceBefore: Decimal?,
        balanceAfter: Decimal?,
        balanceDelta: Decimal?,
        counterpartAccountID: UUID?,
        refundedAmount: Decimal?
    ) throws -> AccountTransactionPayload {
        guard let transactionType = AccountTransactionType(rawValue: typeRawValue) else {
            throw AccountTransactionValidationError.unknownType(typeRawValue)
        }
        // 只有转账记录转入账户，其他类型带了就是字段混用。
        guard (transactionType == .transfer) == (counterpartAccountID != nil) else {
            throw AccountTransactionValidationError.invalidTransferAccounts
        }

        switch transactionType {
        case .expense:
            guard let categoryRawValue,
                  BookkeepingCategoryKey.isValid(categoryRawValue, direction: .expense),
                  let amount,
                  balanceBefore == nil,
                  balanceAfter == nil,
                  balanceDelta == nil
            else {
                throw AccountTransactionValidationError.invalidPayload
            }
            // 只有全额退款的支出可以是 0
            let isFullyRefunded = amount == 0
                && validRefundedAmount(refundedAmount, typeRawValue: typeRawValue) != nil
            guard amount > 0 || isFullyRefunded, AccountAmountParser.hasCNYPrecision(amount) else {
                throw AccountTransactionValidationError.invalidAmount
            }
            return .expense(categoryKey: categoryRawValue, amount: amount)

        case .income:
            guard let categoryRawValue,
                  BookkeepingCategoryKey.isValid(categoryRawValue, direction: .income),
                  let amount,
                  balanceBefore == nil,
                  balanceAfter == nil,
                  balanceDelta == nil
            else {
                throw AccountTransactionValidationError.invalidPayload
            }
            guard amount > 0, AccountAmountParser.hasCNYPrecision(amount) else {
                throw AccountTransactionValidationError.invalidAmount
            }
            return .income(categoryKey: categoryRawValue, amount: amount)

        case .balanceAdjustment:
            guard categoryRawValue == nil,
                  amount == nil,
                  let balanceBefore,
                  let balanceAfter,
                  let balanceDelta
            else {
                throw AccountTransactionValidationError.invalidPayload
            }
            guard AccountAmountParser.hasCNYPrecision(balanceBefore),
                  AccountAmountParser.hasCNYPrecision(balanceAfter),
                  AccountAmountParser.hasCNYPrecision(balanceDelta),
                  balanceDelta != 0
            else {
                throw AccountTransactionValidationError.invalidBalanceAdjustment
            }
            let expectedDelta = try calculatedBalanceDelta(
                balanceBefore: balanceBefore,
                balanceAfter: balanceAfter
            )
            guard expectedDelta == balanceDelta else {
                throw AccountTransactionValidationError.invalidBalanceAdjustment
            }
            return .balanceAdjustment(
                before: balanceBefore,
                after: balanceAfter,
                delta: balanceDelta
            )

        case .transfer:
            guard categoryRawValue == nil,
                  let amount,
                  let counterpartAccountID,
                  balanceBefore == nil,
                  balanceAfter == nil,
                  balanceDelta == nil
            else {
                throw AccountTransactionValidationError.invalidPayload
            }
            guard amount > 0, AccountAmountParser.hasCNYPrecision(amount) else {
                throw AccountTransactionValidationError.invalidAmount
            }
            return .transfer(toAccountID: counterpartAccountID, amount: amount)
        }
    }

    /// 使用精确十进制减法派生带符号的余额变化。
    private static func calculatedBalanceDelta(
        balanceBefore: Decimal,
        balanceAfter: Decimal
    ) throws -> Decimal {
        guard let result = balanceAfter.exactlyAdding(-balanceBefore) else {
            throw AccountTransactionValidationError.balanceCalculationFailed
        }
        return result
    }

    /// 将空白备注归一为 `nil`，其余内容去除首尾空白。
    private static func sanitizedOptionalText(_ value: String) -> String? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}

extension AccountTransaction {
    /// 只读取支出和收入、不含余额调整和转账的查询；首页判断账本是否为空和图表统计共用这一口径。
    ///
    /// 默认读「每月收支」的口径：单独算的小账本里的流水（`isKeptApart`）不读。首页、图表、账单、预算、小组件都用默认的；
    /// 搜索、导入查重这类要看到全部流水的，传 `includesKeptApart: true`。
    ///
    /// - Parameter includesKeptApart: 是否连单独算的一起读。
    static func bookkeepingEntriesDescriptor(includesKeptApart: Bool = false) -> FetchDescriptor<AccountTransaction> {
        let expenseType = AccountTransactionType.expense.rawValue
        let incomeType = AccountTransactionType.income.rawValue
        return FetchDescriptor(
            predicate: #Predicate<AccountTransaction> { transaction in
                (transaction.typeRawValue == expenseType || transaction.typeRawValue == incomeType)
                    && (includesKeptApart || transaction.isKeptApart == false)
            }
        )
    }

    /// 只读取业务日落在 `[startDay, endDay]` 闭区间内的收支，供首页月份、图表周期等只看一段时间的页面使用。
    ///
    /// 区间按 `YYYYMMDD` 整数比较，跨月时会把 `20261232` 这类不存在的日期也算进范围；
    /// 这类脏数据仍由各投影的业务日校验排除，查询只负责把读取量压到这一段时间。
    ///
    /// - Parameters:
    ///   - startDay: 包含在内的起始 `YYYYMMDD`。
    ///   - endDay: 包含在内的结束 `YYYYMMDD`。
    ///   - entryType: 只要支出或只要收入；为 `nil` 时两种都要。
    ///   - includesKeptApart: 是否连单独算的小账本里的一起读，默认不读。
    ///   - sortBy: 排序，默认与首页一致的稳定顺序。
    /// - Returns: 可直接交给 `@Query` 或 `ModelContext.fetch` 的描述符。
    static func bookkeepingEntriesDescriptor(
        from startDay: Int,
        through endDay: Int,
        entryType: BookkeepingEntryType? = nil,
        includesKeptApart: Bool = false,
        sortBy: [SortDescriptor<AccountTransaction>] = AccountTransactionOrdering.sortDescriptors
    ) -> FetchDescriptor<AccountTransaction> {
        let (firstType, secondType) = bookkeepingTypeRawValues(for: entryType)
        let lowerDay = startDay
        let upperDay = endDay
        return FetchDescriptor(
            predicate: #Predicate<AccountTransaction> { transaction in
                (transaction.typeRawValue == firstType || transaction.typeRawValue == secondType)
                    && transaction.transactionDay >= lowerDay
                    && transaction.transactionDay <= upperDay
                    && (includesKeptApart || transaction.isKeptApart == false)
            },
            sortBy: sortBy
        )
    }

    /// 业务日早于 `day` 的收支里最晚的一笔，只取一条；用来找“往前最近一个有数据的月份或周期”。
    ///
    /// - Parameters:
    ///   - day: 不包含在内的上界 `YYYYMMDD`。
    ///   - entryType: 只要支出或只要收入；为 `nil` 时两种都要。
    ///   - includesKeptApart: 是否连单独算的小账本里的一起读，默认不读。
    static func latestBookkeepingEntryDescriptor(
        before day: Int,
        entryType: BookkeepingEntryType? = nil,
        includesKeptApart: Bool = false
    ) -> FetchDescriptor<AccountTransaction> {
        let (firstType, secondType) = bookkeepingTypeRawValues(for: entryType)
        let upperDay = day
        var descriptor = FetchDescriptor(
            predicate: #Predicate<AccountTransaction> { transaction in
                (transaction.typeRawValue == firstType || transaction.typeRawValue == secondType)
                    && transaction.transactionDay < upperDay
                    && (includesKeptApart || transaction.isKeptApart == false)
            },
            sortBy: [SortDescriptor(\AccountTransaction.transactionDay, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// 业务日晚于 `day` 的收支里最早的一笔，只取一条；用来找“往后最近一个有数据的月份或周期”。
    ///
    /// - Parameters:
    ///   - day: 不包含在内的下界 `YYYYMMDD`。
    ///   - entryType: 只要支出或只要收入；为 `nil` 时两种都要。
    ///   - includesKeptApart: 是否连单独算的小账本里的一起读，默认不读。
    static func earliestBookkeepingEntryDescriptor(
        after day: Int,
        entryType: BookkeepingEntryType? = nil,
        includesKeptApart: Bool = false
    ) -> FetchDescriptor<AccountTransaction> {
        let (firstType, secondType) = bookkeepingTypeRawValues(for: entryType)
        let lowerDay = day
        var descriptor = FetchDescriptor(
            predicate: #Predicate<AccountTransaction> { transaction in
                (transaction.typeRawValue == firstType || transaction.typeRawValue == secondType)
                    && transaction.transactionDay > lowerDay
                    && (includesKeptApart || transaction.isKeptApart == false)
            },
            sortBy: [SortDescriptor(\AccountTransaction.transactionDay, order: .forward)]
        )
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// 谓词里比较的两个持久化类型值；只要一种方向时两个值相同，`#Predicate` 里不必分支。
    private static func bookkeepingTypeRawValues(
        for entryType: BookkeepingEntryType?
    ) -> (String, String) {
        let expenseType = AccountTransactionType.expense.rawValue
        let incomeType = AccountTransactionType.income.rawValue
        switch entryType {
        case .expense: return (expenseType, expenseType)
        case .income: return (incomeType, incomeType)
        case nil: return (expenseType, incomeType)
        }
    }
}
