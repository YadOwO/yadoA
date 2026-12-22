import Foundation
import SwiftData

/// 彻底删除账户时，该账户下收支流水的处理方式。
enum AccountTransactionDisposition: Equatable, Sendable {
    /// 保留流水，改记到「不关联账户」；收支统计不变。
    case keep

    /// 把流水一并删除；收支统计里也不再有它们。
    case delete
}

/// 彻底删除账户会影响到的数据，删除页据此说明会发生什么。
struct AccountRemovalImpact: Equatable, Sendable {
    /// 账户下的收支笔数，由用户选择保留还是一并删除；不含余额调整和转账。
    let bookkeepingCount: Int

    /// 和其他账户之间的转账笔数（转入、转出都算），删除后变成对方账户的余额调整。
    let transferCount: Int

    /// 记到这个账户的周期记账规则数（含订阅自动记账建的），删除后改记到「不关联账户」。
    let recurringRuleCount: Int
}

/// 彻底删除账户前，把引用它的流水和周期记账规则处理干净，删除后不留下指向已删账户的数据。
///
/// 规则：
/// - 收支按用户的选择改记到「不关联账户」，或直接删除；
/// - 余额调整只描述这个账户自己的余额，随账户删除；
/// - 转账改成对方账户的一笔余额调整，差额就是原来转入或转出的金额，对方的余额和走势不变；
/// - 周期记账规则改记到「不关联账户」，继续按期记账。
@MainActor
enum AccountRemoval {
    /// 统计彻底删除账户会影响到的收支、转账和周期记账规则。
    ///
    /// - Parameters:
    ///   - accountID: 要删除的账户。
    ///   - context: 读取数据的 context。
    /// - Returns: 各类数据的数量。
    /// - Throws: 读取失败时抛出底层错误。
    static func impact(of accountID: UUID, in context: ModelContext) throws -> AccountRemovalImpact {
        var bookkeepingCount = 0
        var transferCount = 0
        for transaction in try transactions(referencing: accountID, in: context) {
            switch transaction.transactionType {
            case .transfer: transferCount += 1
            case .balanceAdjustment: break
            case .expense, .income, nil: bookkeepingCount += 1
            }
        }
        return AccountRemovalImpact(
            bookkeepingCount: bookkeepingCount,
            transferCount: transferCount,
            recurringRuleCount: try recurringRules(accountID: accountID, in: context).count
        )
    }

    /// 处理引用这个账户的全部流水和周期记账规则；不删除账户本身，也不保存。
    ///
    /// - Parameters:
    ///   - account: 即将删除的账户，必须还在 `context` 里。
    ///   - disposition: 收支流水保留还是删除。
    ///   - locale: 转账改成余额调整时，备注里账户名称使用的语言环境。
    ///   - now: 需要新建「不关联账户」时的创建时间。
    ///   - context: 调用方的 manual-save context。
    /// - Throws: 读取失败或余额计算失败时抛出错误，由调用方回滚。
    static func detachReferences(
        to account: Account,
        transactions disposition: AccountTransactionDisposition,
        locale: Locale,
        now: Date,
        in context: ModelContext
    ) throws {
        let accountID = account.id
        let accountName = Account.displayNames(for: try context.fetch(FetchDescriptor<Account>()), locale: locale)[accountID]
            ?? account.localizedName(locale: locale)

        var entries: [AccountTransaction] = []
        var transfers: [UUID: Set<UUID>] = [:]
        for transaction in try transactions(referencing: accountID, in: context) {
            switch transaction.transactionType {
            case .transfer:
                let otherID = transaction.accountID == accountID ? transaction.counterpartAccountID : transaction.accountID
                if let otherID, otherID != accountID {
                    transfers[otherID, default: []].insert(transaction.id)
                } else {
                    context.delete(transaction)
                }
            case .balanceAdjustment:
                context.delete(transaction)
            case .expense, .income, nil:
                entries.append(transaction)
            }
        }

        for (otherID, transferIDs) in transfers {
            try convertTransfers(transferIDs, toAdjustmentsOf: otherID, removedAccountName: accountName, locale: locale, in: context)
        }

        let rules = try recurringRules(accountID: accountID, in: context)
        // 只在真的有东西要改记时才建「不关联账户」
        if !rules.isEmpty || (disposition == .keep && !entries.isEmpty) {
            _ = try context.unlinkedAccount(locale: locale, now: now)
        }
        for rule in rules {
            rule.accountID = Account.unlinkedID
        }
        for entry in entries {
            switch disposition {
            case .keep: entry.accountID = Account.unlinkedID
            case .delete: context.delete(entry)
            }
        }
    }

    /// 把和被删账户之间的转账改成对方账户的余额调整，流水 ID、日期和保存时间不变。
    ///
    /// 差额与转账对对方余额的影响相同，所以对方的余额不用改，之后重算也得到同一个数。
    /// 调整前后的余额按对方的期初余额和流水顺序推算，和它在那一天的余额一致。
    /// 对方账户已不存在或类型未知时没有余额可以保住，直接删除这些转账。
    ///
    /// - Parameters:
    ///   - transferIDs: 要改写的转账流水。
    ///   - otherID: 对方账户。
    ///   - removedAccountName: 被删账户的名称，写进备注。
    ///   - locale: 备注使用的语言环境。
    ///   - context: 调用方的 manual-save context。
    /// - Throws: 读取失败或余额计算失败时抛出错误。
    private static func convertTransfers(
        _ transferIDs: Set<UUID>,
        toAdjustmentsOf otherID: UUID,
        removedAccountName: String,
        locale: Locale,
        in context: ModelContext
    ) throws {
        // 从早到晚排列，依次累加出每笔转账前后的余额
        let history = try transactions(referencing: otherID, in: context)
            .sorted { AccountTransactionOrdering.newestFirst($1, $0) }
        guard let other = try context.account(id: otherID), let type = other.accountType else {
            for transaction in history where transferIDs.contains(transaction.id) {
                context.delete(transaction)
            }
            return
        }

        let currencies = AccountBalanceRebuilder.foreignCurrencies(of: [other])
        let source = AccountLocalization.formatted("account.transfer.converted_note_format", value: removedAccountName, locale: locale)
        var balance = other.openingBalance
        for transaction in history {
            let before = balance
            for change in try AccountBalanceRebuilder.balanceChanges(
                of: transaction, accountTypes: [otherID: type], accountCurrencies: currencies
            ) where change.accountID == otherID {
                balance = try AccountBalanceRebuilder.balance(openingBalance: balance, effect: change.amount)
            }
            guard transferIDs.contains(transaction.id) else { continue }
            // 字段损坏的转账对余额没有影响，改成调整会是一笔 0 元的非法流水
            guard balance != before else {
                context.delete(transaction)
                continue
            }
            let adjustment = try AccountTransaction.validatingBalanceAdjustment(
                id: transaction.id,
                accountID: otherID,
                balanceBefore: before,
                balanceAfter: balance,
                currencyCode: transaction.currencyCode,
                transactionDay: transaction.transactionDay,
                note: [transaction.note, source].compactMap { $0 }.joined(separator: " · "),
                savedAt: transaction.savedAt
            )
            transaction.overwrite(with: adjustment)
        }
    }

    /// 读取以某个账户为所属账户或转入账户的全部流水。
    private static func transactions(referencing accountID: UUID, in context: ModelContext) throws -> [AccountTransaction] {
        let targetAccountID = accountID
        return try context.fetch(
            FetchDescriptor<AccountTransaction>(
                predicate: #Predicate<AccountTransaction> { transaction in
                    transaction.accountID == targetAccountID
                        || transaction.counterpartAccountID == targetAccountID
                }
            )
        )
    }

    /// 读取记到某个账户的全部周期记账规则，包括暂停和已结束的。
    private static func recurringRules(accountID: UUID, in context: ModelContext) throws -> [RecurringRule] {
        let targetAccountID = accountID
        return try context.fetch(
            FetchDescriptor<RecurringRule>(
                predicate: #Predicate<RecurringRule> { rule in rule.accountID == targetAccountID }
            )
        )
    }
}
