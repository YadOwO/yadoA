import Foundation
import SwiftData

/// 本地转账写入边界产生的错误。
enum TransferRepositoryError: Error, Equatable {
    /// 相同流水 UUID 已存在，拒绝再次联动账户余额。
    case duplicateID(UUID)

    /// 草稿缺少金额或账户，或转入转出是同一个账户，或跨币种转账没填转入金额。
    case invalidDraft

    /// 转出或转入账户不存在。
    case accountNotFound(UUID)

    /// 停用账户不能转账，也不能撤回涉及它的转账。
    case accountDeactivated(UUID)

    /// 未知账户类型无法判断余额方向。
    case unsupportedAccountType(String)

    /// 账户币种和账本币种不一致，不能转账。
    case unsupportedCurrency(String)

    /// 要删除的流水不存在。
    case transactionNotFound(UUID)

    /// 要删除的流水不是转账。
    case notTransfer(UUID)
}

/// 在主 actor 上原子保存或删除转账，并同时联动转出、转入两个账户余额的本地仓库。
///
/// 转账只挂一条流水在转出账户上，转入账户通过 `counterpartAccountID` 关联；
/// 对转出账户按支出、对转入账户按收入计算余额方向，信用卡和负债账户因此自动按“债务增减”处理。
/// 两个账户余额的币种不同（有一边是外币账户）时就是换汇：`amount` 是转出账户扣的钱，
/// `counterpartAmount` 是转入账户收到的钱，各按各的币种。
@MainActor
final class LocalTransferRepository {
    /// 应用或测试持有的完整本地财务容器。
    private let container: ModelContainer

    /// 测试可注入的保存前故障点；生产环境默认为空操作。
    private let beforeSave: () throws -> Void

    /// 使用应用级容器创建转账仓库。
    ///
    /// - Parameters:
    ///   - container: 应用或测试持有的完整本地财务容器。
    ///   - beforeSave: 流水与两边余额均完成内存修改后、显式保存前执行的故障点。
    init(
        container: ModelContainer,
        beforeSave: @escaping () throws -> Void = {}
    ) {
        self.container = container
        self.beforeSave = beforeSave
    }

    /// 校验草稿并通过一次显式保存新增转账、扣减转出账户、增加转入账户。
    ///
    /// - Parameters:
    ///   - draft: 表单提交时复制的稳定草稿。
    ///   - savedAt: 注入的保存时间，供同日流水排序使用。
    /// - Throws: 草稿无效、账户不可用、UUID 重复、金额计算或保存失败时抛出错误。
    func save(_ draft: TransferDraft, savedAt: Date = .now) throws {
        guard draft.isComplete,
              let amount = draft.amount,
              let fromAccountID = draft.fromAccountID,
              let toAccountID = draft.toAccountID
        else {
            throw TransferRepositoryError.invalidDraft
        }
        let context = container.makeManualSaveContext()
        guard try !context.containsTransaction(id: draft.id) else {
            throw TransferRepositoryError.duplicateID(draft.id)
        }
        let (fromAccount, fromType) = try Self.transferAccount(id: fromAccountID, in: context)
        let (toAccount, toType) = try Self.transferAccount(id: toAccountID, in: context)
        // 换汇时转入金额必填；同币种时忽略草稿里的转入金额
        let counterpartAmount: Decimal?
        if fromAccount.balanceCurrencyCode != toAccount.balanceCurrencyCode {
            guard let typed = draft.counterpartAmount else { throw TransferRepositoryError.invalidDraft }
            counterpartAmount = typed
        } else {
            counterpartAmount = nil
        }

        let transaction = try AccountTransaction.validatingTransfer(
            id: draft.id,
            fromAccountID: fromAccountID,
            toAccountID: toAccountID,
            amount: amount,
            counterpartAmount: counterpartAmount,
            currencyCode: fromAccount.currencyCode,
            transactionDay: draft.transactionDay,
            note: draft.note,
            savedAt: savedAt
        )
        context.insert(transaction)
        try Self.apply(
            amount,
            incoming: counterpartAmount ?? amount,
            from: (fromAccount, fromType),
            to: (toAccount, toType)
        )
        try context.saveOrRollback(beforeSave: beforeSave)
    }

    /// 原子删除一笔转账，并把金额退回转出账户、从转入账户扣回。
    ///
    /// - Parameter id: 待删除转账的稳定 UUID；重复提交会报告流水不存在。
    /// - Throws: 流水不存在、不是转账、任一账户不可用或保存失败时抛出错误。
    func delete(id: UUID) throws {
        let context = container.makeManualSaveContext()
        do {
            try Self.delete(id: id, in: context)
        } catch {
            context.rollback()
            throw error
        }
        try context.saveOrRollback(beforeSave: beforeSave)
    }

    /// 在调用方的 context 中删除一笔转账并改回两边余额；不保存。撤销语音转账时与其他反向变更一起提交。
    ///
    /// - Parameters:
    ///   - id: 待删除转账的稳定 UUID。
    ///   - context: 调用方的 manual-save context。
    /// - Throws: 流水不存在、不是转账、任一账户不可用或金额计算失败时抛出错误，由调用方回滚。
    static func delete(id: UUID, in context: ModelContext) throws {
        guard let transaction = try context.transaction(id: id) else {
            throw TransferRepositoryError.transactionNotFound(id)
        }
        guard case let .transfer(toAccountID, amount)? = try? transaction.validatedPayload() else {
            throw TransferRepositoryError.notTransfer(id)
        }
        let from = try transferAccount(id: transaction.accountID, in: context)
        let to = try transferAccount(id: toAccountID, in: context)
        try apply(-amount, incoming: -transaction.transferInAmount(amount), from: from, to: to)
        context.delete(transaction)
    }

    /// 把转账金额同时应用到两个账户；撤销时传入负数金额。
    ///
    /// - Parameters:
    ///   - amount: 转出账户扣的金额（按转出账户的币种）。
    ///   - incoming: 转入账户收到的金额（按转入账户的币种）；同币种时等于 `amount`。
    ///   - from: 转出账户和类型。
    ///   - to: 转入账户和类型。
    private static func apply(
        _ amount: Decimal,
        incoming: Decimal,
        from: (account: Account, type: AccountType),
        to: (account: Account, type: AccountType)
    ) throws {
        from.account.balance = try LocalExpenseRepository.updatedBalance(
            from.account.balance,
            by: amount,
            effect: from.type.expenseBalanceEffect,
            entryType: .expense
        )
        to.account.balance = try LocalExpenseRepository.updatedBalance(
            to.account.balance,
            by: incoming,
            effect: to.type.expenseBalanceEffect,
            entryType: .income
        )
    }

    /// 最终写入前重新校验账户，避免表单打开期间账户被停用、删除或类型变化。
    private static func transferAccount(id: UUID, in context: ModelContext) throws -> (Account, AccountType) {
        guard let account = try context.account(id: id) else {
            throw TransferRepositoryError.accountNotFound(id)
        }
        guard account.isActive else { throw TransferRepositoryError.accountDeactivated(id) }
        guard try account.currencyCode == BookkeepingCurrency.current(in: context) else {
            throw TransferRepositoryError.unsupportedCurrency(account.currencyCode)
        }
        guard account.supportsBookkeeping, let type = account.accountType else {
            throw TransferRepositoryError.unsupportedAccountType(account.typeRawValue)
        }
        return (account, type)
    }
}
