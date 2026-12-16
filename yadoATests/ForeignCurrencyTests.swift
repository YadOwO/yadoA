import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 外币记账的换算规则：主货币金额按主货币的小数位四舍五入，手改主货币金额后反算的汇率再乘回去得到同一个金额。
@Suite("外币金额换算")
struct ForeignAmountTests {
    @Test("按汇率折成主货币，四舍五入到主货币的小数位；日元取整")
    func convertsAndRounds() throws {
        let toCNY = try #require(ForeignAmount(amount: 20, currencyCode: "EUR", rate: Decimal(string: "7.8123")))
        #expect(toCNY.convertedAmount(into: "CNY") == Decimal(string: "156.25"))

        let toJPY = try #require(
            ForeignAmount(amount: Decimal(string: "15.49"), currencyCode: "USD", rate: Decimal(string: "150.25"))
        )
        #expect(toJPY.convertedAmount(into: "JPY") == 2327)
    }

    @Test("手改主货币金额后汇率反算，再折算回去分毫不差")
    func convertedAmountOverrideRoundTrips() throws {
        let original = try #require(Decimal(string: "33.33"))
        let foreign = try #require(ForeignAmount(amount: original, currencyCode: "EUR", rate: Decimal(string: "7.8")))
        let typed = try #require(Decimal(string: "241.17"))

        let overridden = try #require(foreign.replacingConvertedAmount(typed))

        #expect(overridden.amount == original)
        #expect(overridden.currencyCode == "EUR")
        #expect(overridden.convertedAmount(into: "CNY") == typed)
        #expect(foreign.replacingConvertedAmount(0) == nil)
    }

    @Test("汇率保留 12 位有效数字，很小的汇率也不丢精度")
    func roundsRateToSignificantDigits() throws {
        let tiny = try #require(Decimal(string: "0.0000615012345678"))
        #expect(ForeignAmount.roundedRate(tiny) == Decimal(string: "0.0000615012345678").map {
            ForeignAmount.rounded($0, fractionDigits: 16)
        })
        let large = try #require(Decimal(string: "1234.567890123456"))
        #expect(ForeignAmount.roundedRate(large) == Decimal(string: "1234.56789012"))
    }

    @Test("缺字段、金额或汇率不大于零、币种格式不对时不算外币")
    func rejectsIncompleteFields() {
        #expect(ForeignAmount(amount: nil, currencyCode: "EUR", rate: 1) == nil)
        #expect(ForeignAmount(amount: 0, currencyCode: "EUR", rate: 1) == nil)
        #expect(ForeignAmount(amount: 5, currencyCode: "eur", rate: 1) == nil)
        #expect(ForeignAmount(amount: 5, currencyCode: "EUR", rate: 0) == nil)
        #expect(ForeignAmount(amount: 5, currencyCode: nil, rate: 1) == nil)
    }
}

/// hub 汇率响应的解析和任意两种币之间的换算。
@Suite("汇率表")
struct ExchangeRateTableTests {
    private let fetchedAt = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("汇率按字符串解析，跳过格式不对的币种和汇率")
    func decodesStringRates() throws {
        let data = Data("""
        {"date":"2026-12-08","base":"USD","updatedAt":"2026-12-08T06:00:00Z",
         "rates":{"USD":"1","EUR":"0.92","CNY":"7.2","bad":"1","JPY":"oops","KRW":"0"}}
        """.utf8)

        let table = try #require(ExchangeRateTable.decodeResponse(data, fetchedAt: fetchedAt))

        #expect(table.date == "2026-12-08")
        #expect(table.base == "USD")
        #expect(table.fetchedAt == fetchedAt)
        #expect(Set(table.rates.keys) == ["USD", "EUR", "CNY"])
        #expect(table.rates["EUR"] == Decimal(string: "0.92"))
    }

    @Test("任意两种币经基准币换算；同一种币是 1；表里没有时为空")
    func crossRates() throws {
        let eur = try #require(Decimal(string: "0.92"))
        let cny = try #require(Decimal(string: "7.2"))
        let table = ExchangeRateTable(date: "2026-12-08", base: "USD", rates: ["EUR": eur, "CNY": cny], fetchedAt: fetchedAt)
        let expected = ForeignAmount.roundedRate(cny / eur)
        #expect(table.rate(from: "EUR", to: "CNY") == expected)
        #expect(table.rate(from: "USD", to: "CNY") == Decimal(string: "7.2"))
        #expect(table.rate(from: "CNY", to: "CNY") == 1)
        #expect(table.rate(from: "GBP", to: "CNY") == nil)
    }

    @Test("响应不是汇率表或一种汇率都没有时不收")
    func rejectsEmptyOrMalformed() {
        #expect(ExchangeRateTable.decodeResponse(Data("{}".utf8), fetchedAt: fetchedAt) == nil)
        #expect(ExchangeRateTable.decodeResponse(
            Data(#"{"date":"2026-12-08","base":"USD","rates":{}}"#.utf8),
            fetchedAt: fetchedAt
        ) == nil)
    }
}

/// 本机汇率：12 小时内不重复联网、不能联网时不取、取到的存下来，最近用过的外币排前面。
@Suite("本机汇率", .serialized)
@MainActor
struct ExchangeRateStoreTests {
    /// 记下被调了几次的假接口。
    @MainActor
    final class FakeFetcher: ExchangeRateFetching {
        var calls = 0
        var response = Data(#"{"date":"2026-12-08","base":"USD","rates":{"USD":"1","EUR":"0.92"}}"#.utf8)

        func fetchLatest() async throws -> Data {
            calls += 1
            return response
        }
    }

    private func makeDefaults(_ name: String) -> UserDefaults {
        let suiteName = "yadoATests.exchangeRates.\(name)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @Test("没有汇率时去取，12 小时内不再取，过了再取；取到的下次打开还在")
    func refreshesOnlyWhenStale() async {
        let defaults = makeDefaults("stale")
        let fetcher = FakeFetcher()
        let store = ExchangeRateStore(fetcher: fetcher, defaults: defaults)
        store.isNetworkAllowed = { true }
        let start = Date(timeIntervalSince1970: 1_800_000_000)

        await store.refreshIfStale(now: start)
        #expect(fetcher.calls == 1)
        #expect(store.rate(from: "EUR", to: "USD") == ForeignAmount.roundedRate(1 / Decimal(string: "0.92")!))

        await store.refreshIfStale(now: start.addingTimeInterval(11 * 60 * 60))
        #expect(fetcher.calls == 1)

        await store.refreshIfStale(now: start.addingTimeInterval(13 * 60 * 60))
        #expect(fetcher.calls == 2)

        let reopened = ExchangeRateStore(fetcher: FakeFetcher(), defaults: defaults)
        #expect(reopened.table?.rates["EUR"] == Decimal(string: "0.92"))
    }

    @Test("不能联网（没同意隐私协议、离线模式）时不取")
    func respectsNetworkGate() async {
        let fetcher = FakeFetcher()
        let store = ExchangeRateStore(fetcher: fetcher, defaults: makeDefaults("offline"))
        store.isNetworkAllowed = { false }

        await store.refreshIfStale(now: Date(timeIntervalSince1970: 1_800_000_000))

        #expect(fetcher.calls == 0)
        #expect(store.table == nil)
        #expect(store.rate(from: "EUR", to: "USD") == nil)
    }

    @Test("取回来的不是汇率表时保留原来的")
    func keepsOldTableOnBadResponse() async {
        let defaults = makeDefaults("bad")
        let fetcher = FakeFetcher()
        let store = ExchangeRateStore(fetcher: fetcher, defaults: defaults)
        store.isNetworkAllowed = { true }
        await store.refresh(now: Date(timeIntervalSince1970: 1_800_000_000))
        fetcher.response = Data("oops".utf8)

        await store.refresh(now: Date(timeIntervalSince1970: 1_900_000_000))

        #expect(fetcher.calls == 2)
        #expect(store.table?.rates["EUR"] == Decimal(string: "0.92"))
    }

    @Test("最近用过的外币最近的在前、不重复、最多 5 个")
    func remembersRecentCurrencies() {
        let store = ExchangeRateStore(fetcher: FakeFetcher(), defaults: makeDefaults("recent"))
        for code in ["EUR", "JPY", "GBP", "EUR", "THB", "KRW", "HKD", "bad"] {
            store.noteUsed(code)
        }
        #expect(store.recentForeignCodes == ["HKD", "KRW", "THB", "EUR", "GBP"])
    }
}

/// 外币记账写进本地库：主货币金额进余额，原币信息跟着流水、编辑、备份和同步内容走。
@Suite("外币记账", .serialized)
@MainActor
struct ForeignCurrencyBookkeepingTests {
    private let eurRate = Decimal(string: "7.8")!

    @Test("记一笔 20 欧元：流水记 156 元并带原币，余额扣 156")
    func savesForeignExpense() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let draft = DiningExpenseDraft(
            accountID: cash, amountText: "20", transactionDay: 20261201,
            foreignCurrency: ForeignCurrencySelection(currencyCode: "EUR", rate: eurRate)
        )

        try LocalExpenseRepository(container: container).save(draft)

        let context = container.makeManualSaveContext()
        let saved = try #require(try context.transaction(id: draft.id))
        #expect(saved.amount == 156)
        #expect(saved.currencyCode == "CNY")
        #expect(saved.foreignAmount == ForeignAmount(amount: 20, currencyCode: "EUR", rate: eurRate))
        #expect(try #require(try context.account(id: cash)).balance == 844)
    }

    @Test("选了外币但没有汇率时不能保存")
    func requiresRateForForeignDraft() {
        let draft = DiningExpenseDraft(
            accountID: UUID(), amountText: "20", transactionDay: 20261201,
            foreignCurrency: ForeignCurrencySelection(currencyCode: "EUR", rate: nil)
        )
        #expect(!draft.hasSavableAmount)
        #expect(draft.ledgerAmount(mainCurrencyCode: "CNY") == nil)
    }

    @Test("编辑外币流水：填的是原币，改金额时沿用当初锁定的汇率")
    func editKeepsLockedRate() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let draft = DiningExpenseDraft(
            accountID: cash, amountText: "20", transactionDay: 20261201,
            foreignCurrency: ForeignCurrencySelection(currencyCode: "EUR", rate: eurRate)
        )
        let repository = LocalExpenseRepository(container: container)
        try repository.save(draft)
        let saved = try #require(try container.makeManualSaveContext().transaction(id: draft.id))

        var edit = try #require(DiningExpenseEditDraft(transaction: saved, ledgerCurrencyCode: "CNY"))
        #expect(edit.amountText == "20")
        #expect(edit.foreignCurrency == ForeignCurrencySelection(currencyCode: "EUR", rate: eurRate))
        edit.amountText = "30"
        try repository.update(edit)

        let context = container.makeManualSaveContext()
        let updated = try #require(try context.transaction(id: draft.id))
        #expect(updated.amount == 234)
        #expect(updated.foreignAmount == ForeignAmount(amount: 30, currencyCode: "EUR", rate: eurRate))
        #expect(try #require(try context.account(id: cash)).balance == 766)
    }

    @Test("编辑时改回主货币，原币信息清空")
    func editBackToMainCurrency() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let draft = DiningExpenseDraft(
            accountID: cash, amountText: "20", transactionDay: 20261201,
            foreignCurrency: ForeignCurrencySelection(currencyCode: "EUR", rate: eurRate)
        )
        let repository = LocalExpenseRepository(container: container)
        try repository.save(draft)
        let saved = try #require(try container.makeManualSaveContext().transaction(id: draft.id))
        var edit = try #require(DiningExpenseEditDraft(transaction: saved, ledgerCurrencyCode: "CNY"))
        edit.foreignCurrency = nil
        edit.amountText = "150"

        try repository.update(edit)

        let updated = try #require(try container.makeManualSaveContext().transaction(id: draft.id))
        #expect(updated.amount == 150)
        #expect(updated.foreignAmount == nil)
        #expect(updated.originalAmount == nil)
    }

    @Test("备份和同步内容带上原币字段，读回来一样；普通流水不多出字段")
    func backupRoundTripsForeignFields() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let repository = LocalExpenseRepository(container: container)
        let foreignDraft = DiningExpenseDraft(
            accountID: cash, amountText: "20", transactionDay: 20261201,
            foreignCurrency: ForeignCurrencySelection(currencyCode: "EUR", rate: eurRate)
        )
        let plainDraft = DiningExpenseDraft(accountID: cash, amountText: "12", transactionDay: 20261201)
        try repository.save(foreignDraft)
        try repository.save(plainDraft)
        let context = container.makeManualSaveContext()
        let foreign = try #require(try context.transaction(id: foreignDraft.id))
        let plain = try #require(try context.transaction(id: plainDraft.id))

        let foreignJSON = try JSONEncoder().encode(BackupTransaction(foreign))
        let object = try #require(try JSONSerialization.jsonObject(with: foreignJSON) as? [String: Any])
        #expect(object["originalAmount"] as? String == "20")
        #expect(object["originalCurrencyCode"] as? String == "EUR")
        #expect(object["exchangeRate"] as? String == "7.8")
        let restored = try JSONDecoder().decode(BackupTransaction.self, from: foreignJSON).validatedTransaction()
        #expect(restored.amount == 156)
        #expect(restored.foreignAmount == foreign.foreignAmount)

        let plainJSON = try JSONEncoder().encode(BackupTransaction(plain))
        let plainObject = try #require(try JSONSerialization.jsonObject(with: plainJSON) as? [String: Any])
        #expect(plainObject["originalAmount"] == nil)
        #expect(plainObject["exchangeRate"] == nil)
    }

    @Test("备份里的原币字段不合法时按普通流水收下")
    func invalidForeignFieldsFallBackToPlain() throws {
        let record = BackupTransaction(
            id: UUID(), accountID: UUID(), type: AccountTransactionType.expense.rawValue, category: "dining",
            amount: "156", balanceBefore: nil, balanceAfter: nil, balanceDelta: nil,
            currencyCode: "CNY", transactionDay: 20261201, note: nil, savedAt: .distantPast,
            foreign: BackupForeignAmount(originalAmount: "abc", originalCurrencyCode: "EUR", exchangeRate: "7.8")
        )

        let restored = try record.validatedTransaction()

        #expect(restored.amount == 156)
        #expect(restored.foreignAmount == nil)
    }

    @Test("外币周期记账每期按当时的汇率折算，并把汇率和估算金额写回规则")
    func recurringUsesLatestRate() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let ruleID = UUID()
        let repository = LocalRecurringRuleRepository(
            container: container,
            exchangeRate: { from, to in from == "USD" && to == "CNY" ? Decimal(string: "7.25") : nil }
        )
        try repository.save(RecurringRuleInput(
            id: ruleID, accountID: cash, entryType: .expense, categoryKey: ExpenseCategory.entertainment.rawValue,
            amount: 140, foreign: ForeignAmount(amount: 20, currencyCode: "USD", rate: 7),
            note: "Netflix", frequency: .monthly, nextDueDay: 20261201, endDay: nil
        ))

        let generated = repository.generateDue(today: 20261201)

        #expect(generated.count == 1)
        let context = container.makeManualSaveContext()
        let entryID = try #require(generated.first).id
        let entry = try #require(try context.transaction(id: entryID))
        #expect(entry.amount == 145)
        #expect(entry.foreignAmount == ForeignAmount(amount: 20, currencyCode: "USD", rate: Decimal(string: "7.25")))
        #expect(entry.recurringRuleID == ruleID)
        let rule = try #require(try context.recurringRule(id: ruleID))
        #expect(rule.amount == 145)
        #expect(rule.exchangeRate == Decimal(string: "7.25"))
        #expect(rule.originalAmount == 20)
    }

    @Test("改主货币：原币是新主货币的变回普通记录，其余按新汇率重算，余额跟着调")
    func ledgerCurrencyChangeReconvertsForeignEntries() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let expenses = LocalExpenseRepository(container: container)
        let eurDraft = DiningExpenseDraft(
            accountID: cash, amountText: "20", transactionDay: 20261201,
            foreignCurrency: ForeignCurrencySelection(currencyCode: "EUR", rate: eurRate)
        )
        let usdDraft = DiningExpenseDraft(
            accountID: cash, amountText: "10", transactionDay: 20261202,
            foreignCurrency: ForeignCurrencySelection(currencyCode: "USD", rate: Decimal(string: "7.2"))
        )
        try expenses.save(eurDraft)
        try expenses.save(usdDraft)
        #expect(try #require(try container.makeManualSaveContext().account(id: cash)).balance == 772)

        try LocalLedgerCurrencyRepository(
            container: container,
            defaults: LedgerTestDefaults.make(currency: "CNY", name: "foreignChange"),
            exchangeRate: { from, to in from == "USD" && to == "EUR" ? Decimal(string: "0.92") : nil }
        ).change(to: "EUR")

        let context = container.makeManualSaveContext()
        let eur = try #require(try context.transaction(id: eurDraft.id))
        #expect(eur.currencyCode == "EUR")
        #expect(eur.amount == 20)
        #expect(eur.foreignAmount == nil)
        let usd = try #require(try context.transaction(id: usdDraft.id))
        #expect(usd.amount == Decimal(string: "9.2"))
        #expect(usd.foreignAmount == ForeignAmount(amount: 10, currencyCode: "USD", rate: Decimal(string: "0.92")))
        // 1000 − 20 − 9.2
        #expect(try #require(try context.account(id: cash)).balance == Decimal(string: "970.8"))
    }

    // MARK: - 辅助

    /// 在 CNY 账本里建一个余额 1000 的现金账户。
    private func makeAccount(in container: ModelContainer) throws -> UUID {
        let id = UUID()
        try LocalAccountRepository(container: container, defaults: LedgerTestDefaults.cny).save(
            AccountDraft(id: id, accountType: .cash, name: "现金", amountText: "1000"),
            locale: Locale(identifier: "en_US"),
            now: Date(timeIntervalSince1970: 1_000)
        )
        return id
    }
}

/// 语音记账里的外币：AI 只给币种，App 按本机汇率折算。
@Suite("语音外币记账", .serialized)
@MainActor
struct VoiceForeignCurrencyTests {
    private let locale = Locale(identifier: "zh-Hans")
    private let savedAt = Date(timeIntervalSince1970: 1_792_470_600) // 2026-10-20T04:30:00Z

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    @Test("说了欧元（小写也认）：按本机汇率折成人民币，流水带原币，卡片写「€20.00 → ¥156.00」")
    func createsForeignEntry() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let executor = makeExecutor(container)

        let execution = executor.execute(.createTransaction(id: "c1", input: createInput(account: cash, currency: "eur")))

        guard case let .created(id) = execution.result.output else {
            Issue.record("应当新建成功：\(execution.result.output)")
            return
        }
        let transactionID = try #require(UUID(uuidString: id))
        let transaction = try #require(try container.makeManualSaveContext().transaction(id: transactionID))
        #expect(transaction.amount == 156)
        #expect(transaction.foreignAmount == ForeignAmount(amount: 20, currencyCode: "EUR", rate: Decimal(string: "7.8")))
        let change = try #require(execution.change?.entryChange)
        #expect(change.formattedAmount.contains("→"))
    }

    @Test("说的就是账本币种时按普通流水记")
    func ledgerCurrencyIsPlain() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)

        let execution = makeExecutor(container).execute(
            .createTransaction(id: "c1", input: createInput(account: cash, currency: "CNY"))
        )

        guard case let .created(id) = execution.result.output else {
            Issue.record("应当新建成功：\(execution.result.output)")
            return
        }
        let transactionID = try #require(UUID(uuidString: id))
        let transaction = try #require(try container.makeManualSaveContext().transaction(id: transactionID))
        #expect(transaction.amount == 20)
        #expect(transaction.foreignAmount == nil)
    }

    @Test("本机没有这种币的汇率时不记，返回 exchange_rate_unavailable")
    func missingRateFails() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)

        // XTS 是 ISO 留给测试用的代码，任何汇率表里都没有
        let execution = makeExecutor(container).execute(
            .createTransaction(id: "c1", input: createInput(account: cash, currency: "XTS"))
        )

        #expect(execution.result.output == .failure(.exchangeRateUnavailable))
        #expect(try container.makeManualSaveContext().fetchCount(FetchDescriptor<AccountTransaction>()) == 0)
    }

    @Test("只改金额时按原币理解，沿用当初的汇率；改回账本币种时清掉原币")
    func updatesForeignEntry() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let cash = try makeAccount(in: container)
        let executor = makeExecutor(container, rate: Decimal(string: "7.8"))
        let created = executor.execute(.createTransaction(id: "c1", input: createInput(account: cash, currency: "EUR")))
        guard case let .created(id) = created.result.output else {
            Issue.record("应当新建成功：\(created.result.output)")
            return
        }
        let transactionID = try #require(UUID(uuidString: id))

        // 汇率变了也不影响：只改金额时沿用锁定的 7.8
        let later = makeExecutor(container, rate: Decimal(string: "8.1"))
        let amountOnly = later.execute(.updateTransaction(id: "u1", input: VoiceUpdateTransactionInput(
            id: id, patch: VoiceTransactionPatch(amount: "30")
        )))
        #expect(amountOnly.result.output == .succeeded)
        var transaction = try #require(try container.makeManualSaveContext().transaction(id: transactionID))
        #expect(transaction.amount == 234)
        #expect(transaction.foreignAmount?.rate == Decimal(string: "7.8"))

        var backPatch = VoiceTransactionPatch()
        backPatch.currency = "CNY"
        let back = later.execute(.updateTransaction(id: "u2", input: VoiceUpdateTransactionInput(id: id, patch: backPatch)))
        #expect(back.result.output == .succeeded)
        transaction = try #require(try container.makeManualSaveContext().transaction(id: transactionID))
        #expect(transaction.amount == 30)
        #expect(transaction.foreignAmount == nil)
    }

    // MARK: - 辅助

    private func createInput(account: UUID, currency: String?) -> VoiceCreateTransactionInput {
        var input = VoiceCreateTransactionInput(
            type: .expense, amount: "20", accountId: account.uuidString, categoryId: "dining",
            date: "2026-10-20", note: nil, inferredFields: []
        )
        input.currency = currency
        return input
    }

    private func makeExecutor(_ container: ModelContainer, rate: Decimal? = Decimal(string: "7.8")) -> VoiceToolExecutor {
        let date = savedAt
        return VoiceToolExecutor(
            container: container, locale: locale, calendar: calendar, currencyCode: "CNY", now: { date },
            exchangeRate: { from, to in from == "EUR" && to == "CNY" ? rate : nil }
        )
    }

    private func makeAccount(in container: ModelContainer) throws -> UUID {
        let id = UUID()
        try LocalAccountRepository(container: container, defaults: LedgerTestDefaults.cny).save(
            AccountDraft(id: id, accountType: .cash, name: "现金", amountText: "1000"),
            locale: Locale(identifier: "en_US"),
            now: Date(timeIntervalSince1970: 1_000)
        )
        return id
    }
}
