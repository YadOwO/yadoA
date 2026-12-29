import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 在原来那笔支出上记退款：流水的金额是退款之后实际花的，付了多少、退了多少另外留着。
/// 规则见 `docs/rules/refund-rules.md`。
@Suite("支出退款", .serialized)
@MainActor
struct EntryRefundTests {
    private let locale = Locale(identifier: "zh-Hans")
    private let eurRate = Decimal(string: "7.8")!

    /// 建一个 CNY 账本：现金 1000 元。
    private func makeAccount(in container: ModelContainer) throws -> UUID {
        let id = UUID()
        try LocalAccountRepository(container: container, defaults: LedgerTestDefaults.cny).save(
            AccountDraft(id: id, accountType: .cash, name: "现金", amountText: "1000"),
            locale: Locale(identifier: "en_US"),
            now: Date(timeIntervalSince1970: 1_000)
        )
        return id
    }

    /// 记一笔 100 元（或外币 100）的支出，返回它的标识。
    private func saveExpense(
        in container: ModelContainer,
        accountID: UUID,
        foreignCurrency: ForeignCurrencySelection? = nil
    ) throws -> UUID {
        let draft = DiningExpenseDraft(
            accountID: accountID, amountText: "100", transactionDay: 20261226, note: "T 恤",
            foreignCurrency: foreignCurrency
        )
        try LocalExpenseRepository(container: container).save(draft)
        return draft.id
    }

    private func transaction(_ id: UUID, in container: ModelContainer) throws -> AccountTransaction {
        try #require(try container.makeManualSaveContext().transaction(id: id))
    }

    private func balance(_ id: UUID, in container: ModelContainer) throws -> Decimal {
        let account = try #require(try container.makeManualSaveContext().account(id: id))
        return account.balance
    }

    /// 打开这笔的编辑草稿，把「退了」填成 `refundText` 后保存。
    private func refund(_ id: UUID, _ refundText: String?, in container: ModelContainer) throws {
        let stored = try transaction(id, in: container)
        var edit = try #require(DiningExpenseEditDraft(transaction: stored, ledgerCurrencyCode: "CNY"))
        edit.refundText = refundText
        try LocalExpenseRepository(container: container).update(edit)
    }

    @Test("付 100 退 30：流水记 70，余额退回 30，日期不变，再打开时填着 100 和 30")
    func partialRefund() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let id = try saveExpense(in: container, accountID: cash)
        #expect(try balance(cash, in: container) == 900)

        try refund(id, "30", in: container)

        let saved = try transaction(id, in: container)
        #expect(saved.amount == 70)
        #expect(saved.refund == EntryRefund(amount: 30, paidAmount: 100, currencyCode: "CNY"))
        #expect(saved.transactionDay == 20261226)
        #expect(try balance(cash, in: container) == 930)

        let reopened = try #require(DiningExpenseEditDraft(transaction: saved, ledgerCurrencyCode: "CNY"))
        #expect(reopened.amountText == "100")
        #expect(reopened.refundText == "30")
    }

    @Test("全退：流水记 0 但还在，余额全部退回；清空退款后恢复原样")
    func fullRefundAndClear() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let id = try saveExpense(in: container, accountID: cash)

        try refund(id, "100", in: container)
        let refunded = try transaction(id, in: container)
        #expect(refunded.amount == 0)
        #expect(refunded.refund?.isFull == true)
        #expect(try refunded.validatedPayload() == .expense(categoryKey: "dining", amount: 0))
        #expect(try balance(cash, in: container) == 1000)

        try refund(id, "", in: container)
        let restored = try transaction(id, in: container)
        #expect(restored.amount == 100)
        #expect(restored.refund == nil)
        #expect(try balance(cash, in: container) == 900)
    }

    @Test("退的比付的多不能保存；点开没填或填 0 等于没有退款，也不算改过")
    func validatesDraft() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let id = try saveExpense(in: container, accountID: cash)
        let stored = try transaction(id, in: container)
        let original = try #require(DiningExpenseEditDraft(transaction: stored, ledgerCurrencyCode: "CNY"))
        #expect(original.refundText == nil)

        var draft = original
        draft.refundText = "130"
        #expect(draft.isRefundExceedingAmount)
        #expect(!draft.hasSavableAmount)

        draft.refundText = ""
        #expect(draft.hasSavableAmount)
        #expect(draft.hasSameContent(as: original))
        draft.refundText = "0"
        #expect(draft.hasSameContent(as: original))
        draft.refundText = "30"
        #expect(!draft.hasSameContent(as: original))
        #expect(draft.netAmount == 70)

        // 末尾小数点还没输完时按 30 算，不能当成没有退款
        draft.refundText = "30."
        #expect(draft.refundedAmount == 30)
        #expect(draft.netAmount == 70)
        #expect(draft.hasSavableAmount)
        #expect(!draft.hasSameContent(as: original))
        draft.refundText = "0."
        #expect(draft.refundedAmount == nil)
        draft.refundText = "130."
        #expect(!draft.hasSavableAmount)
        draft.refundText = "30"

        // 改成收入后退款不算数
        draft.entryType = .income
        #expect(draft.refundedAmount == nil)
        #expect(draft.netAmount == 100)
    }

    @Test("没有退款的支出仍然不能是 0 元，收入带不了退款")
    func zeroNeedsRefund() throws {
        #expect(throws: AccountTransactionValidationError.invalidAmount) {
            try AccountTransaction.validatingExpense(
                id: UUID(), accountID: UUID(), category: .dining, amount: 0,
                currencyCode: "CNY", transactionDay: 20261226
            )
        }
        #expect(throws: AccountTransactionValidationError.invalidAmount) {
            try AccountTransaction.validatingPersistedFields(
                id: UUID(), accountID: UUID(), typeRawValue: AccountTransactionType.income.rawValue,
                categoryRawValue: "salary", amount: 0, balanceBefore: nil, balanceAfter: nil, balanceDelta: nil,
                currencyCode: "CNY", transactionDay: 20261226, refundedAmount: 10
            )
        }
    }

    @Test("外币支出按原币退：主货币照锁定的汇率算；全退后再改回来，币种和汇率还在")
    func foreignRefund() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let id = try saveExpense(
            in: container, accountID: cash,
            foreignCurrency: ForeignCurrencySelection(currencyCode: "EUR", rate: eurRate)
        )
        #expect(try balance(cash, in: container) == 220)

        try refund(id, "30", in: container)
        let partial = try transaction(id, in: container)
        #expect(partial.amount == 546)
        #expect(partial.originalAmount == 70)
        #expect(partial.refund == EntryRefund(amount: 30, paidAmount: 100, currencyCode: "EUR"))
        #expect(partial.paidLedgerAmount(546) == 780)
        #expect(try balance(cash, in: container) == 454)

        try refund(id, "100", in: container)
        let full = try transaction(id, in: container)
        #expect(full.amount == 0)
        #expect(full.foreignAmount?.currencyCode == "EUR")
        #expect(full.foreignAmount?.rate == eurRate)
        #expect(try balance(cash, in: container) == 1000)

        try refund(id, nil, in: container)
        let restored = try transaction(id, in: container)
        #expect(restored.amount == 780)
        #expect(restored.foreignAmount == ForeignAmount(amount: 100, currencyCode: "EUR", rate: eurRate))
        #expect(try balance(cash, in: container) == 220)
    }

    @Test("有退款的支出改记到外币账户：退款按同样的比例折成账户的币种，全退的也能折")
    func movesRefundToForeignAccount() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let euro = UUID()
        try LocalAccountRepository(container: container, defaults: LedgerTestDefaults.cny).save(
            AccountDraft(id: euro, accountType: .cash, name: "欧元现金", amountText: "50", foreignCurrencyCode: "EUR"),
            locale: Locale(identifier: "en_US"),
            now: Date(timeIntervalSince1970: 2_000)
        )
        // 1 EUR = 8 CNY：付 100 元折 €12.50，退 30 元折 €3.75
        let repository = LocalExpenseRepository(container: container) { from, to in
            from == "CNY" && to == "EUR" ? Decimal(string: "0.125") : nil
        }
        let expectedRefunds: [(text: String, refunded: String, net: String)] = [
            ("30", "3.75", "8.75"), ("100", "12.5", "0"),
        ]
        for expected in expectedRefunds {
            let id = try saveExpense(in: container, accountID: cash)
            try refund(id, expected.text, in: container)
            let before = try balance(euro, in: container)
            let stored = try transaction(id, in: container)
            var moved = try #require(BookkeepingEntrySnapshot(transaction: stored, ledgerCurrencyCode: "CNY"))
            moved.accountID = euro

            try repository.apply([.replace(moved)])

            let saved = try transaction(id, in: container)
            let net = try #require(Decimal(string: expected.net))
            #expect(saved.amount == stored.amount)
            #expect(saved.refund?.amount == Decimal(string: expected.refunded))
            #expect(saved.foreignAmount?.amount == net)
            #expect(try balance(euro, in: container) == before - net)
        }
    }

    @Test("备份和同步内容带上退款，读回来一样；没有退款的不多出字段；退款不合法时当作没有")
    func backupRoundTrip() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let id = try saveExpense(
            in: container, accountID: cash,
            foreignCurrency: ForeignCurrencySelection(currencyCode: "EUR", rate: eurRate)
        )
        let plainJSON = try JSONEncoder().encode(BackupTransaction(transaction(id, in: container)))
        let plainObject = try #require(try JSONSerialization.jsonObject(with: plainJSON) as? [String: Any])
        #expect(plainObject["refundedAmount"] == nil)

        try refund(id, "100", in: container)
        let full = try transaction(id, in: container)
        let json = try JSONEncoder().encode(BackupTransaction(full))
        let restored = try JSONDecoder().decode(BackupTransaction.self, from: json).validatedTransaction()
        #expect(restored.amount == 0)
        #expect(restored.refund == full.refund)
        #expect(restored.foreignAmount == full.foreignAmount)

        let invalid = BackupTransaction(
            id: UUID(), accountID: UUID(), type: AccountTransactionType.expense.rawValue, category: "dining",
            amount: "70", balanceBefore: nil, balanceAfter: nil, balanceDelta: nil,
            currencyCode: "CNY", transactionDay: 20261226, note: nil, savedAt: .distantPast,
            refundedAmount: "abc"
        )
        let accepted = try invalid.validatedTransaction()
        #expect(accepted.amount == 70)
        #expect(accepted.refund == nil)
    }

    @Test("改主货币后，全额退款的外币支出仍然是 0，币种还在")
    func ledgerCurrencyChangeKeepsFullRefund() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let id = try saveExpense(
            in: container, accountID: cash,
            foreignCurrency: ForeignCurrencySelection(currencyCode: "EUR", rate: eurRate)
        )
        try refund(id, "100", in: container)

        try LocalLedgerCurrencyRepository(
            container: container,
            defaults: LedgerTestDefaults.make(currency: "CNY", name: "refundChange"),
            exchangeRate: { from, to in from == "EUR" && to == "USD" ? Decimal(string: "1.1") : nil }
        ).change(to: "USD")

        let changed = try transaction(id, in: container)
        #expect(changed.amount == 0)
        #expect(changed.refund == EntryRefund(amount: 100, paidAmount: 100, currencyCode: "EUR"))
        #expect(changed.foreignAmount?.rate == Decimal(string: "1.1"))
        #expect(try balance(cash, in: container) == 1000)
    }

    @Test("首页行写退款后的金额和「已退」小字，本月支出按退款后的算；再记一笔用原价")
    func presentation() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let id = try saveExpense(in: container, accountID: cash)
        let plain = try transaction(id, in: container)
        let plainRow = try #require(HomeOverviewPresentation.row(for: plain, locale: locale))
        #expect(plainRow.refundText == nil)

        try refund(id, "30", in: container)
        let partial = try transaction(id, in: container)
        let row = try #require(HomeOverviewPresentation.row(for: partial, locale: locale))
        #expect(row.formattedAmount.contains("70"))
        #expect(row.refundText?.contains("30") == true)
        #expect(HomeOverviewRowRevision(previous: plainRow, current: row).isRefundChanged)
        let month = try #require(HomeMonth(year: 2026, month: 12))
        let home = HomeOverviewPresentation(transactions: [partial], locale: locale).presentation(for: month)
        #expect(home.expenseTotal == 70)

        let accounts = try container.makeManualSaveContext().fetch(FetchDescriptor<Account>())
        let repeated = try #require(DiningExpenseDraft(
            repeating: partial, accounts: accounts, ledgerCurrencyCode: "CNY", transactionDay: 20261228
        ))
        #expect(repeated.amountText == "100")
        #expect(repeated.refundedAmount == nil)

        try refund(id, "100", in: container)
        let full = try transaction(id, in: container)
        let fullRow = try #require(HomeOverviewPresentation.row(for: full, locale: locale))
        #expect(fullRow.refundText == AccountLocalization.string("expense.refund.summary.full", locale: locale))
    }

    @Test("导入账单查重按原价比：退过款的那笔不会被当成新的再导一次")
    func billImportComparesPaidAmount() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let id = try saveExpense(in: container, accountID: cash)
        try refund(id, "30", in: container)

        let entries = try BillImportLedgerStore(container: container, defaults: LedgerTestDefaults.cny).readExistingEntries()

        #expect(entries.first?.amount == 100)
    }
}
