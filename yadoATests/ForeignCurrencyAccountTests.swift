import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 外币账户：余额按账户自己的币种记，收支按原币增减，跨币种转账两边各记各的金额，
/// 汇总、改主货币、备份都按这套规则走。规则见 `docs/rules/multi-currency-rules.md`。
@Suite("外币账户", .serialized)
@MainActor
struct ForeignCurrencyAccountTests {
    /// 测试用的固定汇率：1 EUR = 7.8 CNY，1 USD = 7.2 CNY，EUR 和 USD 之间按这两个换算。
    private static func rate(from: String, to: String) -> Decimal? {
        let perCNY: [String: Decimal] = ["CNY": 1, "EUR": Decimal(string: "7.8")!, "USD": Decimal(string: "7.2")!]
        guard let fromValue = perCNY[from], let toValue = perCNY[to] else { return nil }
        return ForeignAmount.roundedRate(fromValue / toValue)
    }

    /// 建一个 CNY 账本：现金 100 元，和一张余额 €50 的欧元卡。
    private func makeLedger() throws -> (container: ModelContainer, cashID: UUID, euroID: UUID) {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accounts = LocalAccountRepository(container: container, defaults: LedgerTestDefaults.cny)
        let cashID = UUID()
        let euroID = UUID()
        try accounts.save(
            AccountDraft(id: cashID, accountType: .cash, name: "现金", amountText: "100"),
            locale: Locale(identifier: "en_US"),
            now: Date(timeIntervalSince1970: 1_000)
        )
        try accounts.save(
            AccountDraft(id: euroID, accountType: .cash, name: "欧元现金", amountText: "50", foreignCurrencyCode: "EUR"),
            locale: Locale(identifier: "en_US"),
            now: Date(timeIntervalSince1970: 2_000)
        )
        return (container, cashID, euroID)
    }

    private func account(_ id: UUID, in container: ModelContainer) throws -> Account {
        try #require(try container.makeManualSaveContext().account(id: id))
    }

    @Test("建外币账户：账户的 currencyCode 仍是账本币种，余额按外币记；选的币种等于账本币种时是普通账户")
    func createsForeignAccount() throws {
        let ledger = try makeLedger()
        let euro = try account(ledger.euroID, in: ledger.container)
        #expect(euro.currencyCode == "CNY")
        #expect(euro.isForeignCurrency)
        #expect(euro.balanceCurrencyCode == "EUR")
        #expect(euro.balance == 50)
        // 账本币种仍由最早的账户决定，不受外币账户影响
        #expect(try BookkeepingCurrency.current(in: ledger.container.makeManualSaveContext(), defaults: LedgerTestDefaults.cny) == "CNY")

        let plainID = UUID()
        try LocalAccountRepository(container: ledger.container, defaults: LedgerTestDefaults.cny).save(
            AccountDraft(id: plainID, accountType: .cash, name: "零钱", amountText: "1", foreignCurrencyCode: "CNY"),
            locale: Locale(identifier: "en_US")
        )
        let plain = try account(plainID, in: ledger.container)
        #expect(plain.foreignCurrencyCode == nil)
        #expect(!plain.isForeignCurrency)
    }

    @Test("外币账户上按原币记的支出：余额按原币扣，流水的金额是主货币")
    func expenseInAccountCurrencyMovesBalanceByOriginal() throws {
        let ledger = try makeLedger()
        let rate = try #require(Self.rate(from: "EUR", to: "CNY"))
        let draft = DiningExpenseDraft(
            accountID: ledger.euroID,
            amountText: "20",
            transactionDay: 20261210,
            foreignCurrency: ForeignCurrencySelection(currencyCode: "EUR", rate: rate)
        )
        try LocalExpenseRepository(container: ledger.container, exchangeRate: Self.rate).save(draft)

        let euro = try account(ledger.euroID, in: ledger.container)
        #expect(euro.balance == 30)
        let saved = try #require(try ledger.container.makeManualSaveContext().transaction(id: draft.id))
        #expect(saved.amount == 156)
        #expect(saved.foreignAmount?.currencyCode == "EUR")
        #expect(saved.foreignAmount?.amount == 20)
    }

    @Test("记到外币账户上却按主货币记的：按汇率折成账户的币种存成原币，主货币金额不变")
    func mainCurrencyEntryIsFittedToAccountCurrency() throws {
        let ledger = try makeLedger()
        let draft = DiningExpenseDraft(accountID: ledger.euroID, amountText: "78", transactionDay: 20261210)
        try LocalExpenseRepository(container: ledger.container, exchangeRate: Self.rate).save(draft)

        let saved = try #require(try ledger.container.makeManualSaveContext().transaction(id: draft.id))
        #expect(saved.amount == 78)
        #expect(saved.foreignAmount?.currencyCode == "EUR")
        #expect(saved.foreignAmount?.amount == 10)
        #expect(saved.foreignAmount?.convertedAmount(into: "CNY") == 78)
        #expect(try account(ledger.euroID, in: ledger.container).balance == 40)
    }

    @Test("记到外币账户上、本机没有汇率时报错，什么都不写")
    func fittingWithoutRateFails() throws {
        let ledger = try makeLedger()
        let draft = DiningExpenseDraft(accountID: ledger.euroID, amountText: "78", transactionDay: 20261210)
        #expect(throws: ExpenseRepositoryError.exchangeRateUnavailable("EUR")) {
            try LocalExpenseRepository(container: ledger.container, exchangeRate: { _, _ in nil }).save(draft)
        }
        #expect(try account(ledger.euroID, in: ledger.container).balance == 50)
    }

    @Test("删除和改账户时按原币撤回外币账户的余额")
    func deleteAndMoveRestoreForeignBalance() throws {
        let ledger = try makeLedger()
        let repository = LocalExpenseRepository(container: ledger.container, exchangeRate: Self.rate)
        let draft = DiningExpenseDraft(accountID: ledger.euroID, amountText: "78", transactionDay: 20261210)
        try repository.save(draft)
        #expect(try account(ledger.euroID, in: ledger.container).balance == 40)

        // 换到人民币现金：欧元卡退回 €10，现金按主货币扣 78
        let context = ledger.container.makeManualSaveContext()
        let stored = try #require(try context.transaction(id: draft.id))
        var moved = try #require(BookkeepingEntrySnapshot(transaction: stored, ledgerCurrencyCode: "CNY"))
        moved.accountID = ledger.cashID
        moved.foreign = nil
        try repository.apply([.replace(moved)])
        #expect(try account(ledger.euroID, in: ledger.container).balance == 50)
        #expect(try account(ledger.cashID, in: ledger.container).balance == 22)

        try repository.delete(id: draft.id)
        #expect(try account(ledger.cashID, in: ledger.container).balance == 100)
    }

    @Test("跨币种转账：转出扣转出账户的币种，转入加到账金额；删掉后两边都还原")
    func exchangeTransferUsesBothAmounts() throws {
        let ledger = try makeLedger()
        let transfers = LocalTransferRepository(container: ledger.container)
        let draft = TransferDraft(
            fromAccountID: ledger.cashID, toAccountID: ledger.euroID,
            amountText: "78", counterpartAmountText: "9.8", transactionDay: 20261210
        )
        try transfers.save(draft)
        #expect(try account(ledger.cashID, in: ledger.container).balance == 22)
        #expect(try account(ledger.euroID, in: ledger.container).balance == Decimal(string: "59.8"))
        let saved = try #require(try ledger.container.makeManualSaveContext().transaction(id: draft.id))
        #expect(saved.amount == 78)
        #expect(saved.counterpartAmount == Decimal(string: "9.8"))

        // 余额重算和增量结果一致
        let context = ledger.container.makeManualSaveContext()
        #expect(try AccountBalanceRebuilder.rebuild(in: context) == 0)

        try transfers.delete(id: draft.id)
        #expect(try account(ledger.cashID, in: ledger.container).balance == 100)
        #expect(try account(ledger.euroID, in: ledger.container).balance == 50)
    }

    @Test("跨币种转账没填到账金额时不能保存；同币种转账忽略到账金额")
    func exchangeTransferRequiresCounterpartAmount() throws {
        let ledger = try makeLedger()
        let transfers = LocalTransferRepository(container: ledger.container)
        #expect(throws: TransferRepositoryError.invalidDraft) {
            try transfers.save(TransferDraft(
                fromAccountID: ledger.cashID, toAccountID: ledger.euroID, amountText: "78", transactionDay: 20261210
            ))
        }

        let walletID = UUID()
        try LocalAccountRepository(container: ledger.container, defaults: LedgerTestDefaults.cny).save(
            AccountDraft(id: walletID, accountType: .cash, name: "钱包", amountText: "0"),
            locale: Locale(identifier: "en_US")
        )
        let sameCurrency = TransferDraft(
            fromAccountID: ledger.cashID, toAccountID: walletID,
            amountText: "10", counterpartAmountText: "999", transactionDay: 20261210
        )
        try transfers.save(sameCurrency)
        let saved = try #require(try ledger.container.makeManualSaveContext().transaction(id: sameCurrency.id))
        #expect(saved.counterpartAmount == nil)
        #expect(try account(walletID, in: ledger.container).balance == 10)
    }

    @Test("全量重算余额：外币账户按原币累加，没带原币的退回主货币金额")
    func rebuilderUsesOriginalAmountsForForeignAccounts() throws {
        let ledger = try makeLedger()
        let repository = LocalExpenseRepository(container: ledger.container, exchangeRate: Self.rate)
        try repository.save(DiningExpenseDraft(accountID: ledger.euroID, amountText: "78", transactionDay: 20261210))
        try repository.save(DiningExpenseDraft(
            accountID: ledger.euroID, entryType: .income, amountText: "15.6", transactionDay: 20261211
        ))
        // 把缓存的余额弄乱，再全量重算
        let context = ledger.container.makeManualSaveContext()
        let euro = try #require(try context.account(id: ledger.euroID))
        euro.balance = 0
        try AccountBalanceRebuilder.rebuild(in: context)
        // 50 - 10 + 2
        #expect(euro.balance == 42)
    }

    @Test("有流水的账户不能改币种，没有流水的可以")
    func currencyChangeOnlyWithoutTransactions() throws {
        let ledger = try makeLedger()
        let accounts = LocalAccountRepository(container: ledger.container, defaults: LedgerTestDefaults.cny)
        var draft = AccountEditDraft(account: try account(ledger.euroID, in: ledger.container))
        #expect(draft.foreignCurrencyCode == "EUR")
        draft.foreignCurrencyCode = "USD"
        try accounts.update(draft)
        #expect(try account(ledger.euroID, in: ledger.container).balanceCurrencyCode == "USD")

        try LocalExpenseRepository(container: ledger.container, exchangeRate: Self.rate).save(
            DiningExpenseDraft(accountID: ledger.euroID, amountText: "72", transactionDay: 20261210)
        )
        #expect(try accounts.hasTransactions(accountID: ledger.euroID))
        draft.foreignCurrencyCode = nil
        #expect(throws: AccountRepositoryError.accountHasTransactions(ledger.euroID)) {
            try accounts.update(draft)
        }
        #expect(try account(ledger.euroID, in: ledger.container).balanceCurrencyCode == "USD")
    }

    @Test("主货币改成外币账户的币种：它变回普通账户，余额和原币数字不变")
    func ledgerChangeToAccountCurrencyMakesItPlain() throws {
        let ledger = try makeLedger()
        try LocalExpenseRepository(container: ledger.container, exchangeRate: Self.rate).save(
            DiningExpenseDraft(accountID: ledger.euroID, amountText: "78", transactionDay: 20261210)
        )
        let defaults = LedgerTestDefaults.make(currency: "CNY", name: "foreignAccountToEUR")
        try LocalLedgerCurrencyRepository(container: ledger.container, defaults: defaults, exchangeRate: Self.rate)
            .change(to: "EUR")

        let euro = try account(ledger.euroID, in: ledger.container)
        #expect(!euro.isForeignCurrency)
        #expect(euro.foreignCurrencyCode == nil)
        #expect(euro.balanceCurrencyCode == "EUR")
        #expect(euro.balance == 40)
        let entry = try #require(
            try ledger.container.makeManualSaveContext().fetch(FetchDescriptor<AccountTransaction>()).first
        )
        // 原币就是新主货币，变回普通记录，金额换成原币金额
        #expect(entry.amount == 10)
        #expect(entry.foreignAmount == nil)
    }

    @Test("主货币换成第三种币：外币账户仍是外币账户，余额不动，收支的主货币金额按新汇率重算")
    func ledgerChangeKeepsOtherForeignAccounts() throws {
        let ledger = try makeLedger()
        try LocalExpenseRepository(container: ledger.container, exchangeRate: Self.rate).save(
            DiningExpenseDraft(accountID: ledger.euroID, amountText: "78", transactionDay: 20261210)
        )
        let defaults = LedgerTestDefaults.make(currency: "CNY", name: "foreignAccountToUSD")
        try LocalLedgerCurrencyRepository(container: ledger.container, defaults: defaults, exchangeRate: Self.rate)
            .change(to: "USD")

        let euro = try account(ledger.euroID, in: ledger.container)
        #expect(euro.isForeignCurrency)
        #expect(euro.balanceCurrencyCode == "EUR")
        #expect(euro.balance == 40)
        let entry = try #require(
            try ledger.container.makeManualSaveContext().fetch(FetchDescriptor<AccountTransaction>()).first
        )
        // €10 按 1 EUR = 7.8/7.2 USD 折算
        #expect(entry.foreignAmount?.amount == 10)
        #expect(entry.amount == Decimal(string: "10.83"))
    }

    @Test("汇总卡片：外币账户按汇率折成主货币再加，没有汇率的不算并记下个数")
    func summaryConvertsForeignAccounts() throws {
        let ledger = try makeLedger()
        let accounts = try ledger.container.makeManualSaveContext().fetch(FetchDescriptor<Account>())

        let converted = AccountSummaryPresentation.summary(
            for: accounts, locale: Locale(identifier: "en_US"), currencyCode: "CNY"
        ) { Self.rate(from: $0, to: "CNY") }
        #expect(converted.assets == 490)
        #expect(converted.unconvertedAccountCount == 0)

        let missing = AccountSummaryPresentation.summary(
            for: accounts, locale: Locale(identifier: "en_US"), currencyCode: "CNY"
        ) { _ in nil }
        #expect(missing.assets == 100)
        #expect(missing.unconvertedAccountCount == 1)
    }

    @Test("账户详情流水：外币账户上的收支大字写原币、副行写主货币")
    func historyShowsOriginalAmountOnForeignAccount() throws {
        let ledger = try makeLedger()
        let draft = DiningExpenseDraft(accountID: ledger.euroID, amountText: "78", transactionDay: 20261210)
        try LocalExpenseRepository(container: ledger.container, exchangeRate: Self.rate).save(draft)
        let transaction = try #require(try ledger.container.makeManualSaveContext().transaction(id: draft.id))
        let locale = Locale(identifier: "en_US")

        let payload = try transaction.validatedPayload()
        let row = AccountTransactionHistoryPresentation.row(
            for: transaction,
            payload: payload,
            formattedDate: "",
            locale: locale,
            accountID: ledger.euroID,
            accountCurrencyCode: "EUR"
        )
        #expect(row.formattedAmount == Decimal(-10).formattedCurrency(locale: locale, currencyCode: "EUR"))
        #expect(row.subtitle?.contains(Decimal(78).formattedCurrency(locale: locale, currencyCode: "CNY")) == true)
    }

    @Test("备份和同步内容带上外币账户的币种和跨币种转账的到账金额，普通记录不多写键")
    func backupRoundTripsForeignFields() throws {
        let ledger = try makeLedger()
        let transfer = TransferDraft(
            fromAccountID: ledger.cashID, toAccountID: ledger.euroID,
            amountText: "78", counterpartAmountText: "10", transactionDay: 20261210
        )
        try LocalTransferRepository(container: ledger.container).save(transfer)
        let context = ledger.container.makeManualSaveContext()
        let euro = try #require(try context.account(id: ledger.euroID))
        let cash = try #require(try context.account(id: ledger.cashID))
        let transaction = try #require(try context.transaction(id: transfer.id))

        let encoder = BackupFileEncoding.makeEncoder()
        let decoder = BackupFileEncoding.makeDecoder()
        let euroJSON = try encoder.encode(BackupAccount(euro))
        #expect(String(decoding: euroJSON, as: UTF8.self).contains("\"foreignCurrencyCode\""))
        #expect(!String(decoding: try encoder.encode(BackupAccount(cash)), as: UTF8.self).contains("foreignCurrencyCode"))
        let decodedAccount = try decoder.decode(BackupAccount.self, from: euroJSON)
        #expect(try decodedAccount.validatedAccount(balance: 50, openingBalance: 50).balanceCurrencyCode == "EUR")

        let transferJSON = try encoder.encode(BackupTransaction(transaction))
        let decodedTransfer = try decoder.decode(BackupTransaction.self, from: transferJSON)
        #expect(try decodedTransfer.validatedTransaction().counterpartAmount == 10)
    }
}
