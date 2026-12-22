import Foundation
import SwiftData
import Testing
@testable import yadoA

@Suite("彻底删除账户", .serialized)
@MainActor
struct AccountRemovalTests {
    @Test("保留流水：收支改记到不关联账户，余额调整随账户删除，其他账户余额不变")
    func keepingEntriesMovesThemToUnlinkedAccount() throws {
        let ledger = try Ledger()
        let expense = try ledger.addExpense("30", accountID: ledger.cardID)
        let other = try ledger.addExpense("5", accountID: ledger.cashID)
        _ = try LocalBalanceAdjustmentRepository(container: ledger.container).save(
            BalanceAdjustmentDraft(accountID: ledger.cardID, amountText: "500", sign: .positive, note: "")
        )

        let plan = try ledger.accounts.disposalPlan(for: ledger.cardID)
        #expect(plan.transactionCount == 2)
        #expect(plan.removalImpact == AccountRemovalImpact(bookkeepingCount: 1, transferCount: 0, recurringRuleCount: 0))
        try ledger.remove(ledger.cardID, transactions: .keep)

        let context = ledger.container.makeManualSaveContext()
        #expect(try context.account(id: ledger.cardID) == nil)
        let moved = try #require(try context.transaction(id: expense))
        #expect(moved.accountID == Account.unlinkedID)
        #expect(moved.amount == 30)
        #expect(try context.account(id: Account.unlinkedID)?.balance == 0)
        #expect(try context.transaction(id: other)?.accountID == ledger.cashID)
        #expect(try context.account(id: ledger.cashID)?.balance == 95)
        #expect(try context.fetchCount(FetchDescriptor<AccountTransaction>()) == 2)
    }

    @Test("流水一起删除：只删这个账户的收支，不建不关联账户")
    func deletingEntriesRemovesOnlyThisAccount() throws {
        let ledger = try Ledger()
        let expense = try ledger.addExpense("30", accountID: ledger.cardID)
        let other = try ledger.addExpense("5", accountID: ledger.cashID)

        try ledger.remove(ledger.cardID, transactions: .delete)

        let context = ledger.container.makeManualSaveContext()
        #expect(try context.transaction(id: expense) == nil)
        #expect(try context.transaction(id: other) != nil)
        #expect(try context.account(id: Account.unlinkedID) == nil)
    }

    @Test("转账改成对方账户的余额调整：转入转出方向正确，前后余额接得上，重算后余额不变",
          arguments: [AccountTransactionDisposition.keep, .delete])
    func transfersBecomeAdjustments(disposition: AccountTransactionDisposition) throws {
        let ledger = try Ledger()
        let incoming = try ledger.transfer("20", from: ledger.cardID, to: ledger.cashID, day: 20261201, note: "取现")
        try ledger.addExpense("5", accountID: ledger.cashID, day: 20261202)
        let outgoing = try ledger.transfer("40", from: ledger.cashID, to: ledger.cardID, day: 20261203)
        // 100 + 20 - 5 - 40
        #expect(try ledger.balance(of: ledger.cashID) == 75)

        try ledger.remove(ledger.cardID, transactions: disposition)

        let context = ledger.container.makeManualSaveContext()
        let first = try #require(try context.transaction(id: incoming))
        #expect(first.accountID == ledger.cashID)
        #expect(first.counterpartAccountID == nil)
        #expect(first.transactionDay == 20261201)
        #expect(try first.validatedPayload() == .balanceAdjustment(before: 100, after: 120, delta: 20))
        #expect(first.note?.hasPrefix("取现 · ") == true)
        let second = try #require(try context.transaction(id: outgoing))
        #expect(second.accountID == ledger.cashID)
        #expect(try second.validatedPayload() == .balanceAdjustment(before: 115, after: 75, delta: -40))

        #expect(try ledger.balance(of: ledger.cashID) == 75)
        #expect(try AccountBalanceRebuilder.rebuild(in: context) == 0)
    }

    @Test("对方是信用卡时，还款变成欠款减少的调整")
    func repaymentKeepsDebt() throws {
        let ledger = try Ledger()
        let creditID = UUID()
        try ledger.accounts.save(
            AccountDraft(
                id: creditID, accountType: .creditCard, template: AccountTemplate.banks(for: .creditCard)[0],
                name: "信用卡", amountText: "300"
            ),
            locale: Locale(identifier: "en_US")
        )
        let repayment = try ledger.transfer("200", from: ledger.cardID, to: creditID, day: 20261201)

        try ledger.remove(ledger.cardID, transactions: .keep)

        let context = ledger.container.makeManualSaveContext()
        #expect(try context.account(id: creditID)?.balance == 100)
        #expect(
            try context.transaction(id: repayment)?.validatedPayload()
                == .balanceAdjustment(before: 300, after: 100, delta: -200)
        )
    }

    @Test("周期记账改记到不关联账户，流水一起删除时也一样")
    func recurringRulesMoveToUnlinkedAccount() throws {
        let ledger = try Ledger()
        let ruleID = UUID()
        let context = ModelContext(ledger.container)
        context.insert(
            RecurringRule(
                id: ruleID, entryTypeRawValue: BookkeepingEntryType.expense.rawValue, accountID: ledger.cardID,
                categoryKey: ExpenseCategory.dining.rawValue, amount: 10, note: nil,
                frequencyRawValue: RecurringFrequency.monthly.rawValue, anchorDay: 20270101, nextDueDay: 20270101,
                endDay: nil, pausedAt: nil, createdAt: .now, updatedAt: .now
            )
        )
        try context.save()
        #expect(try ledger.accounts.disposalPlan(for: ledger.cardID).removalImpact.recurringRuleCount == 1)

        try ledger.remove(ledger.cardID, transactions: .delete)

        let reloaded = ledger.container.makeManualSaveContext()
        #expect(try reloaded.recurringRule(id: ruleID)?.accountID == Account.unlinkedID)
        #expect(try reloaded.account(id: Account.unlinkedID)?.isActive == true)
    }

    @Test("有周期记账的账户不能走可撤销的删除：账户和规则都不变")
    func undoableDeletionRejectsAccountWithRecurringRules() throws {
        let ledger = try Ledger()
        let ruleID = UUID()
        let context = ModelContext(ledger.container)
        context.insert(
            RecurringRule(
                id: ruleID, entryTypeRawValue: BookkeepingEntryType.expense.rawValue, accountID: ledger.cardID,
                categoryKey: ExpenseCategory.dining.rawValue, amount: 10, note: nil,
                frequencyRawValue: RecurringFrequency.monthly.rawValue, anchorDay: 20270101, nextDueDay: 20270101,
                endDay: nil, pausedAt: nil, createdAt: .now, updatedAt: .now
            )
        )
        try context.save()

        #expect(throws: AccountRepositoryError.accountHasTransactions(ledger.cardID)) {
            try ledger.accounts.dispose(ledger.accounts.disposalExpectation(for: ledger.cardID, action: .delete))
        }

        let reloaded = ledger.container.makeManualSaveContext()
        #expect(try reloaded.account(id: ledger.cardID) != nil)
        #expect(try reloaded.recurringRule(id: ruleID)?.accountID == ledger.cardID)
    }

    @Test("已停用的账户不用恢复就能彻底删除")
    func deactivatedAccountCanBeRemoved() throws {
        let ledger = try Ledger()
        let expense = try ledger.addExpense("1000", accountID: ledger.cardID)
        try ledger.accounts.dispose(ledger.accounts.disposalExpectation(for: ledger.cardID, action: .deactivate))

        try ledger.remove(ledger.cardID, transactions: .keep)

        let context = ledger.container.makeManualSaveContext()
        #expect(try context.account(id: ledger.cardID) == nil)
        #expect(try context.transaction(id: expense)?.accountID == Account.unlinkedID)
    }

    @Test("确认期间流水数量变了：拒绝删除，数据不变")
    func changedTransactionCountRequiresNewConfirmation() throws {
        let ledger = try Ledger()
        let plan = try ledger.accounts.disposalPlan(for: ledger.cardID)
        let expense = try ledger.addExpense("30", accountID: ledger.cardID)

        #expect(throws: AccountRepositoryError.expectedStateChanged) {
            try ledger.accounts.dispose(ledger.expectation(for: plan, transactions: .delete))
        }
        let context = ledger.container.makeManualSaveContext()
        #expect(try context.account(id: ledger.cardID) != nil)
        #expect(try context.transaction(id: expense)?.accountID == ledger.cardID)
    }

    @Test("保存失败时账户、流水和转账全部回滚")
    func failedSaveRollsBackEverything() throws {
        struct InjectedFailure: Error {}
        let ledger = try Ledger()
        let expense = try ledger.addExpense("30", accountID: ledger.cardID)
        let transfer = try ledger.transfer("20", from: ledger.cardID, to: ledger.cashID, day: 20261201)
        let failing = LocalAccountRepository(
            container: ledger.container, beforeSave: { throw InjectedFailure() }, defaults: LedgerTestDefaults.cny
        )
        let plan = try failing.disposalPlan(for: ledger.cardID)

        #expect(throws: InjectedFailure.self) {
            try failing.dispose(ledger.expectation(for: plan, transactions: .keep))
        }
        let context = ledger.container.makeManualSaveContext()
        #expect(try context.account(id: ledger.cardID)?.balance == 950)
        #expect(try context.transaction(id: expense)?.accountID == ledger.cardID)
        #expect(try context.transaction(id: transfer)?.transactionType == .transfer)
        #expect(try context.account(id: Account.unlinkedID) == nil)
    }

    @Test("更换机构：名称和模板一起换，余额不变；类型不同的机构不能换")
    func changesInstitutionWithinSameType() throws {
        let ledger = try Ledger()
        let locale = Locale(identifier: "zh-Hans")
        try ledger.addExpense("30", accountID: ledger.cardID)
        let target = AccountTemplate.banks(for: .debitCard)[4]
        var draft = AccountEditDraft(account: try #require(try ledger.accounts.account(id: ledger.cardID)))

        let original = draft
        draft.selectInstitution(AccountTemplate.banks(for: .creditCard)[4], locale: locale)
        #expect(draft == original)

        draft.selectInstitution(target, locale: locale)
        try ledger.accounts.update(draft)

        let account = try #require(try ledger.accounts.account(id: ledger.cardID))
        #expect(account.templateID == target.id)
        #expect(account.name == target.name(locale: locale))
        #expect(account.accountType == .debitCard)
        #expect(account.balance == 970)
    }

    /// 一个 CNY 账本：默认的现金账户 100 元，和一张余额 1000 元的储蓄卡。
    @MainActor
    private struct Ledger {
        let container: ModelContainer
        let accounts: LocalAccountRepository
        let cashID = UUID()
        let cardID = UUID()

        init() throws {
            container = try AccountDataContainer.inMemory().modelContainer
            accounts = LocalAccountRepository(container: container, defaults: LedgerTestDefaults.cny)
            let locale = Locale(identifier: "en_US")
            try accounts.save(
                AccountDraft(id: cashID, accountType: .cash, name: "现金", amountText: "100"), locale: locale
            )
            try accounts.save(
                AccountDraft(
                    id: cardID, accountType: .debitCard, template: AccountTemplate.banks(for: .debitCard)[0],
                    name: "银行卡", amountText: "1000"
                ),
                locale: locale
            )
        }

        @discardableResult
        func addExpense(_ amount: String, accountID: UUID, day: Int = 20261201) throws -> UUID {
            let draft = DiningExpenseDraft(accountID: accountID, amountText: amount, transactionDay: day)
            try LocalExpenseRepository(container: container).save(draft)
            return draft.id
        }

        func transfer(_ amount: String, from: UUID, to: UUID, day: Int, note: String = "") throws -> UUID {
            let draft = TransferDraft(
                fromAccountID: from, toAccountID: to, amountText: amount, transactionDay: day, note: note
            )
            try LocalTransferRepository(container: container).save(draft)
            return draft.id
        }

        func balance(of id: UUID) throws -> Decimal? {
            try container.makeManualSaveContext().account(id: id)?.balance
        }

        func expectation(
            for plan: AccountDisposalPlan,
            transactions: AccountTransactionDisposition
        ) -> AccountDisposalExpectation {
            AccountDisposalExpectation(
                accountID: plan.accountID,
                action: .deletePermanently(transactions: transactions),
                expectedDefaultAccountID: plan.defaultAccountID,
                replacementAccountID: nil,
                allowsNoDefault: false,
                expectedTransactionCount: plan.transactionCount
            )
        }

        func remove(_ id: UUID, transactions: AccountTransactionDisposition) throws {
            try accounts.dispose(expectation(for: accounts.disposalPlan(for: id), transactions: transactions))
        }
    }
}
