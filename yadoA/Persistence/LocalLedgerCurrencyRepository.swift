import Foundation
import SwiftData

/// 更换账本币种时产生的错误。
enum LedgerCurrencyRepositoryError: Error, Equatable {
    /// 目标币种不在可选币种里。
    case invalidCurrency(String)
}

/// 在主 actor 上把整个账本换成另一种币种的本地仓库。
///
/// 一个账本一种币，换币种只换符号、不换算金额：所有账户和流水的 `currencyCode` 在一次保存里改成新币种，
/// 同时把选择记在本机（账本为空时靠它决定币种）。保存经 `saveOrRollback` 进入同步台账，开了云同步时会传到其他设备。
///
/// 外币记录例外，因为它们的原币才是用户真正填的数：原币正好是新币种的变回普通记录（主货币金额换成原币金额）；
/// 其余的原币不动，主货币金额按新币种的最新汇率重算（本机没有汇率时只换符号），账户余额跟着差额调整。
/// 周期记账规则和订阅同样处理。订阅价格变化里按旧账本币种记的条目（普通订阅的涨价、降价）只换符号、不换算，其他币种的条目不动。
///
/// 外币账户的余额按它自己的币种记，不跟着变：币种正好是新币种的变回普通账户，其余仍是外币账户；
/// 它们上面的收支照上面的规则重算主货币金额，但余额不动（余额只按原币增减）。
@MainActor
final class LocalLedgerCurrencyRepository {
    /// 应用或测试持有的完整本地财务容器；每次保存命令创建新鲜 context。
    private let container: ModelContainer

    /// 保存成功后写入账本币种的本机存储；测试时可注入隔离实例。
    private let defaults: UserDefaults

    /// 测试可注入的保存前故障点；生产环境默认为空操作。
    private let beforeSave: () throws -> Void

    /// 查汇率：1 原币折合多少新币种；为空时用本机的 `ExchangeRateStore.shared`。测试注入固定汇率。
    private let exchangeRate: ((_ from: String, _ to: String) -> Decimal?)?

    /// 使用应用级容器创建账本币种仓库。
    ///
    /// - Parameters:
    ///   - container: 应用或测试持有的完整本地财务容器。
    ///   - defaults: 保存成功后写入账本币种的本机存储。
    ///   - beforeSave: 全部修改完成后、显式保存前执行的故障点。
    ///   - exchangeRate: 重算外币记录时查汇率；默认用本机汇率。
    init(
        container: ModelContainer,
        defaults: UserDefaults = .standard,
        beforeSave: @escaping () throws -> Void = {},
        exchangeRate: ((_ from: String, _ to: String) -> Decimal?)? = nil
    ) {
        self.container = container
        self.defaults = defaults
        self.beforeSave = beforeSave
        self.exchangeRate = exchangeRate
    }

    /// 把全部账户和流水的币种改成 `code`，金额不换算。
    ///
    /// 账户同时把资料更新时间设为 `now`，让同步知道它改过。已经是新币种的记录不动；
    /// 全部在同一个 context 里一次保存，成功后才写本机存的币种。
    ///
    /// - Parameters:
    ///   - code: 目标币种，必须在 `BookkeepingCurrency.selectableCodes()` 里。
    ///   - now: 注入的账户更新时间，便于确定性测试。
    /// - Throws: 币种不可选抛出 `LedgerCurrencyRepositoryError.invalidCurrency`；读取或保存失败时抛出底层错误，
    ///   此时所有记录整体回滚、本机存的币种也不变。
    func change(to code: String, now: Date = .now) throws {
        guard BookkeepingCurrency.isSelectable(code) else {
            throw LedgerCurrencyRepositoryError.invalidCurrency(code)
        }
        let context = container.makeManualSaveContext()
        do {
            // 旧的账本币种要在改账户之前读：它取最早账户的币种，改完就读不到了；订阅价格变化里记的普通订阅价格靠它认出来
            let previousCode = try BookkeepingCurrency.current(in: context, defaults: defaults)
            let accounts = try context.fetch(FetchDescriptor<Account>())
            // 先记下哪些是外币账户：改完币种后，币种等于新币种的外币账户就不再算外币账户了
            let foreignAccountIDs = Set(accounts.filter(\.isForeignCurrency).map(\.id))
            for account in accounts {
                var changed = false
                if account.currencyCode != code {
                    account.currencyCode = code
                    changed = true
                }
                // 外币账户的币种正好是新币种：变回普通账户，余额数字不变
                if account.foreignCurrencyCode != nil, !account.isForeignCurrency {
                    account.foreignCurrencyCode = nil
                    changed = true
                }
                if changed { account.updatedAt = now }
            }
            let accountsByID = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for transaction in try context.fetch(FetchDescriptor<AccountTransaction>())
            where transaction.currencyCode != code {
                // 先在旧币种下读出原币信息，再换符号
                let foreign = transaction.foreignAmount
                transaction.currencyCode = code
                if let foreign {
                    try reconvert(
                        transaction, foreign: foreign, to: code, accountsByID: accountsByID,
                        foreignAccountIDs: foreignAccountIDs
                    )
                }
            }
            for rule in try context.fetch(FetchDescriptor<RecurringRule>()) {
                guard let foreign = rule.foreignAmount else { continue }
                let (amount, updated) = reconverted(foreign, to: code)
                rule.amount = amount ?? rule.amount
                rule.setForeignAmount(updated)
            }
            for subscription in try context.fetch(FetchDescriptor<UserSubscription>()) {
                // 价格变化里按旧账本币种记的普通订阅价格，只换符号、不换算，和流水一样；没有要换的就不写回
                if previousCode != code {
                    let history = subscription.priceHistory
                    let relabeled = history.map { change in
                        change.currencyCode == previousCode
                            ? UserSubscriptionPriceChange(
                                effectiveDay: change.effectiveDay,
                                previousAmount: change.previousAmount,
                                amount: change.amount,
                                currencyCode: code
                            )
                            : change
                    }
                    if relabeled != history {
                        subscription.priceHistory = relabeled
                    }
                }
                guard let foreign = subscription.foreignAmount else { continue }
                let (amount, updated) = reconverted(foreign, to: code)
                subscription.amount = amount ?? subscription.amount
                subscription.setForeignAmount(updated)
            }
        } catch {
            context.rollback()
            throw error
        }
        try context.saveOrRollback(beforeSave: beforeSave)
        defaults.set(code, forKey: BookkeepingCurrency.storageKey)
    }

    /// 一条外币记录换到新币种后的主货币金额和原币信息。
    ///
    /// - Parameters:
    ///   - foreign: 换之前的原币信息。
    ///   - code: 新币种。
    /// - Returns: 新的主货币金额（`nil` 表示保持原数字，只换符号）和原币信息（原币就是新币种时为 `nil`，变回普通记录）。
    private func reconverted(_ foreign: ForeignAmount, to code: String) -> (Decimal?, ForeignAmount?) {
        guard foreign.currencyCode != code else { return (foreign.amount, nil) }
        guard let rate = exchangeRate?(foreign.currencyCode, code)
            ?? ExchangeRateStore.shared.rate(from: foreign.currencyCode, to: code),
            let updated = ForeignAmount(
                amount: foreign.amount, currencyCode: foreign.currencyCode, rate: rate, allowsZero: true
            )
        else { return (nil, foreign) }
        let converted = updated.convertedAmount(into: code)
        // 全额退款的支出原币就是 0，折过来也是 0
        guard converted > 0 || foreign.amount == 0 else { return (nil, foreign) }
        return (converted, updated)
    }

    /// 重算一笔外币流水，并把主货币金额的差额记到它的账户余额上。
    ///
    /// 本机没有汇率时只换符号：主货币金额不动，汇率按「主货币金额 ÷ 原币金额」反算，原币和金额仍然对得上。
    /// 改币种前是外币账户的，余额按原币记、原币没变，所以余额不动。
    private func reconvert(
        _ transaction: AccountTransaction,
        foreign: ForeignAmount,
        to code: String,
        accountsByID: [UUID: Account],
        foreignAccountIDs: Set<UUID>
    ) throws {
        guard let (entryType, oldAmount) = try? transaction.validatedPayload().bookkeepingAmount else { return }
        let (newAmount, updated) = reconverted(foreign, to: code)
        guard let newAmount else {
            // 全额退款的支出两边都是 0，反算不出汇率，原币信息照旧留着
            guard foreign.amount > 0 else {
                transaction.setForeignAmount(foreign)
                return
            }
            transaction.setForeignAmount(
                ForeignAmount.rate(from: foreign.amount, to: oldAmount).flatMap {
                    ForeignAmount(amount: foreign.amount, currencyCode: foreign.currencyCode, rate: $0)
                }
            )
            return
        }
        transaction.amount = newAmount
        transaction.setForeignAmount(updated)
        // 「不关联账户」不算余额；停用的账户余额也照样跟着调整，和删掉一笔它的流水一致
        guard newAmount != oldAmount,
              !foreignAccountIDs.contains(transaction.accountID),
              let account = accountsByID[transaction.accountID],
              !account.isUnlinked,
              let effect = account.accountType?.expenseBalanceEffect
        else { return }
        let restored = try LocalExpenseRepository.updatedBalance(
            account.balance, by: -oldAmount, effect: effect, entryType: entryType
        )
        account.balance = try LocalExpenseRepository.updatedBalance(
            restored, by: newAmount, effect: effect, entryType: entryType
        )
    }
}
