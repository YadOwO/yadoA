import Foundation
import SwiftData

/// 按「期初余额 + 全部流水影响」重算账户余额缓存。
///
/// 各仓库写入时仍对 `Account.balance` 做增量更新；这里给出同一规则的全量版本，
/// 用于导入备份、应用其他设备同步来的流水之后，把余额缓存恢复成与流水一致的值。
/// 规则与仓库保持一致：
/// - 收支按账户类型的 `expenseBalanceEffect` 决定加减；外币账户按原币金额增减（`AccountTransaction.balanceAmount`）；
/// - 转账对转出账户按支出、对转入账户按收入计算；跨币种转账的转入账户按 `counterpartAmount` 增加；
/// - 余额调整只累加 `balanceDelta`，不采用调整时记录的目标余额。
enum AccountBalanceRebuilder {
    /// 计算一组流水对各账户余额的累计影响。
    ///
    /// 字段组合损坏的流水跳过；账户类型未知时无法判断方向，该账户不出现在结果里。
    ///
    /// - Parameters:
    ///   - transactions: 参与计算的流水。
    ///   - accountTypes: 账户 UUID 到已知账户类型的映射。
    ///   - accountCurrencies: 外币账户 UUID 到它余额的币种（`Account.balanceCurrencyCode`）；不在里面的按普通账户算。
    /// - Returns: 账户 UUID 到累计余额影响的映射；没有流水的已知账户为零。
    /// - Throws: 精确十进制计算失败时抛出 `ExpenseRepositoryError.balanceCalculationFailed`。
    static func netEffects(
        of transactions: [AccountTransaction],
        accountTypes: [UUID: AccountType],
        accountCurrencies: [UUID: String] = [:]
    ) throws -> [UUID: Decimal] {
        var effects = accountTypes.mapValues { _ in Decimal.zero }
        for transaction in transactions {
            for change in try balanceChanges(
                of: transaction, accountTypes: accountTypes, accountCurrencies: accountCurrencies
            ) {
                guard let current = effects[change.accountID] else { continue }
                effects[change.accountID] = try adding(change.amount, to: current)
            }
        }
        return effects
    }

    /// 单笔流水对各账户余额的带符号影响；累计影响和账户余额走势都按它计算。
    ///
    /// 字段组合损坏的流水返回空；账户类型未知时无法判断方向，该账户不出现在结果里。
    /// 转账依次给出转出账户（按支出）和转入账户（按收入）两条。
    ///
    /// - Parameters:
    ///   - transaction: 一笔流水。
    ///   - accountTypes: 账户 UUID 到已知账户类型的映射。
    ///   - accountCurrencies: 外币账户 UUID 到它余额的币种；不在里面的按普通账户算，收支用主货币金额。
    /// - Returns: 受影响的账户和余额变化，余额变化与 `Account.balance` 同号（按各账户余额的币种）：
    ///   资产类为余额增减，负债类为欠款增减。
    /// - Throws: 精确十进制计算失败时抛出 `ExpenseRepositoryError.balanceCalculationFailed`。
    static func balanceChanges(
        of transaction: AccountTransaction,
        accountTypes: [UUID: AccountType],
        accountCurrencies: [UUID: String] = [:]
    ) throws -> [(accountID: UUID, amount: Decimal)] {
        guard let payload = try? transaction.validatedPayload() else { return [] }

        func change(
            _ amount: Decimal,
            entryType: BookkeepingEntryType,
            to accountID: UUID
        ) throws -> [(accountID: UUID, amount: Decimal)] {
            guard let type = accountTypes[accountID] else { return [] }
            let signedAmount = try LocalExpenseRepository.updatedBalance(
                .zero,
                by: amount,
                effect: type.expenseBalanceEffect,
                entryType: entryType
            )
            return [(accountID: accountID, amount: signedAmount)]
        }

        /// 收支对所在账户生效的金额：外币账户取原币金额。
        func accountSide(_ amount: Decimal) -> Decimal {
            transaction.balanceAmount(
                amount,
                accountCurrencyCode: accountCurrencies[transaction.accountID] ?? transaction.currencyCode
            )
        }

        switch payload {
        case let .expense(_, amount):
            return try change(accountSide(amount), entryType: .expense, to: transaction.accountID)
        case let .income(_, amount):
            return try change(accountSide(amount), entryType: .income, to: transaction.accountID)
        case let .transfer(toAccountID, amount):
            return try change(amount, entryType: .expense, to: transaction.accountID)
                + change(transaction.transferInAmount(amount), entryType: .income, to: toAccountID)
        case let .balanceAdjustment(_, _, delta):
            guard accountTypes[transaction.accountID] != nil else { return [] }
            return [(accountID: transaction.accountID, amount: delta)]
        }
    }

    /// 一批账户里外币账户的余额币种，交给 `netEffects` / `balanceChanges` 用。
    ///
    /// - Parameter accounts: 账户。
    /// - Returns: 外币账户 UUID 到它余额的币种；普通账户不在里面。
    static func foreignCurrencies(of accounts: some Sequence<Account>) -> [UUID: String] {
        var currencies: [UUID: String] = [:]
        for account in accounts where account.isForeignCurrency {
            currencies[account.id] = account.balanceCurrencyCode
        }
        return currencies
    }

    /// 只重算部分账户时，账户数超过该值就改为读出全部流水重算：逐个账户查询流水不再划算。
    static let scopedRebuildLimit = 32

    /// 在调用方的 context 中把账户余额重算为期初余额加流水影响；不保存。
    ///
    /// 只改动余额确实变化的账户。余额不属于同步内容，所以这一步不会被同步台账记成修改。
    /// 指定的账户不多时只读这些账户和引用它们的流水（作为所属账户或转入账户），不读整张流水表；
    /// 账户多或为 `nil` 时读出全部流水重算。context 里尚未保存的新增、修改和删除都会算进去。
    ///
    /// - Parameters:
    ///   - accountIDs: 需要重算的账户；为 `nil` 时重算全部账户。
    ///   - context: 调用方的 manual-save context。
    /// - Returns: 余额发生变化的账户数量。
    /// - Throws: 读取失败或精确十进制计算失败时抛出错误。
    @discardableResult
    static func rebuild(accountIDs: Set<UUID>? = nil, in context: ModelContext) throws -> Int {
        let accounts: [Account]
        let transactions: [AccountTransaction]
        if let accountIDs, accountIDs.count <= scopedRebuildLimit {
            guard !accountIDs.isEmpty else { return 0 }
            accounts = try self.accounts(ids: accountIDs, in: context)
            guard !accounts.isEmpty else { return 0 }
            transactions = try self.transactions(referencing: Set(accounts.map(\.id)), in: context)
        } else {
            accounts = try context.fetch(FetchDescriptor<Account>())
                .filter { accountIDs?.contains($0.id) ?? true }
            guard !accounts.isEmpty else { return 0 }
            transactions = try context.fetch(FetchDescriptor<AccountTransaction>())
        }

        var accountTypes: [UUID: AccountType] = [:]
        for account in accounts {
            if let type = account.accountType { accountTypes[account.id] = type }
        }
        let effects = try netEffects(
            of: transactions, accountTypes: accountTypes, accountCurrencies: foreignCurrencies(of: accounts)
        )

        var changedCount = 0
        for account in accounts {
            guard let effect = effects[account.id] else { continue }
            let balance = try balance(openingBalance: account.openingBalance, effect: effect)
            if account.balance != balance {
                account.balance = balance
                changedCount += 1
            }
        }
        return changedCount
    }

    /// 读取指定的账户，包括 context 中尚未保存的新增；已在 context 中删除的不算。
    ///
    /// - Parameters:
    ///   - ids: 账户 UUID。
    ///   - context: 调用方的 context。
    /// - Returns: 找到的账户，每个只出现一次。
    /// - Throws: 读取失败时抛出底层错误。
    private static func accounts(ids: Set<UUID>, in context: ModelContext) throws -> [Account] {
        let idList = Array(ids)
        let fetched = try context.fetch(
            FetchDescriptor<Account>(predicate: #Predicate<Account> { account in idList.contains(account.id) })
        )
        // 不依赖查询是否带上未保存的新增：再从 context 的待保存新增里补一遍，按对象去重
        let inserted = context.insertedModelsArray.compactMap { $0 as? Account }.filter { ids.contains($0.id) }
        var seen: Set<ObjectIdentifier> = []
        return (fetched + inserted).filter { account in
            !account.isDeleted && seen.insert(ObjectIdentifier(account)).inserted
        }
    }

    /// 读取当前（含 context 中未保存的修改）作为所属账户或转入账户引用指定账户的流水。
    ///
    /// 逐个账户查询库里的流水，再补上 context 中待保存的新增和修改，最后按内存里的当前字段过滤：
    /// 这样无论查询是否反映未保存的修改，结果都与「读出全部流水再筛选」一致。
    ///
    /// - Parameters:
    ///   - ids: 账户 UUID，数量不超过 `scopedRebuildLimit`。
    ///   - context: 调用方的 context。
    /// - Returns: 引用这些账户的流水，每条只出现一次。
    /// - Throws: 读取失败时抛出底层错误。
    private static func transactions(referencing ids: Set<UUID>, in context: ModelContext) throws -> [AccountTransaction] {
        var candidates: [AccountTransaction] = []
        for id in ids {
            let targetAccountID = id
            candidates += try context.fetch(
                FetchDescriptor<AccountTransaction>(
                    predicate: #Predicate<AccountTransaction> { transaction in
                        transaction.accountID == targetAccountID
                            || transaction.counterpartAccountID == targetAccountID
                    }
                )
            )
        }
        candidates += (context.insertedModelsArray + context.changedModelsArray).compactMap { $0 as? AccountTransaction }

        var seen: Set<ObjectIdentifier> = []
        return candidates.filter { transaction in
            guard !transaction.isDeleted else { return false }
            let isReferencing = ids.contains(transaction.accountID)
                || transaction.counterpartAccountID.map(ids.contains) == true
            return isReferencing && seen.insert(ObjectIdentifier(transaction)).inserted
        }
    }

    /// 由期初余额和流水累计影响得出余额。
    ///
    /// - Parameters:
    ///   - openingBalance: 账户期初余额。
    ///   - effect: 该账户全部流水的累计影响。
    /// - Returns: `openingBalance + effect`。
    /// - Throws: 溢出或精度损失时抛出 `ExpenseRepositoryError.balanceCalculationFailed`。
    static func balance(openingBalance: Decimal, effect: Decimal) throws -> Decimal {
        try adding(effect, to: openingBalance)
    }

    /// 由当前余额倒推期初余额，供缺少期初余额的旧备份使用。
    ///
    /// - Parameters:
    ///   - balance: 记录里的当前余额。
    ///   - effect: 该账户全部流水的累计影响。
    /// - Returns: `balance - effect`。
    /// - Throws: 精确十进制计算失败时抛出 `ExpenseRepositoryError.balanceCalculationFailed`。
    static func openingBalance(fromBalance balance: Decimal, effect: Decimal) throws -> Decimal {
        try adding(-effect, to: balance)
    }

    /// 使用精确十进制加法，拒绝溢出和精度损失。
    private static func adding(_ change: Decimal, to value: Decimal) throws -> Decimal {
        guard let result = value.exactlyAdding(change) else {
            throw ExpenseRepositoryError.balanceCalculationFailed
        }
        return result
    }
}

extension Decimal {
    /// 精确相加；溢出或无法精确表示时返回 nil。
    ///
    /// 不能只看 `NSDecimalAdd` 的返回值：尾数溢出需要舍入时它可能仍返回 `.noError`
    /// （iOS 27 实测最大尾数加 30 被舍入成 …480 却不报错），所以加完再减回去核对。
    ///
    /// - Parameter other: 加数。
    /// - Returns: 精确的和；不精确时为 nil。
    nonisolated func exactlyAdding(_ other: Decimal) -> Decimal? {
        var lhs = self
        var rhs = other
        var sum = Decimal()
        guard NSDecimalAdd(&sum, &lhs, &rhs, .plain) == .noError else { return nil }
        var roundTrip = Decimal()
        var sumCopy = sum
        guard NSDecimalSubtract(&roundTrip, &sumCopy, &rhs, .plain) == .noError, roundTrip == self else {
            return nil
        }
        return sum
    }
}
