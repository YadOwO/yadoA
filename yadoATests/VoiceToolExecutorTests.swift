import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 使用真实 SwiftData 验证语音记账工具在本地的执行、批量变更的原子性与撤销。
@Suite("语音记账工具执行", .serialized)
@MainActor
struct VoiceToolExecutorTests {
    private let locale = Locale(identifier: "zh-Hans")
    private let savedAt = Date(timeIntervalSince1970: 1_792_470_600)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    @Test("新增按草稿入账并联动余额，记录推断字段与反向操作")
    func createInsertsTransaction() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(balance: 100, in: container)
        let execution = makeExecutor(container).execute(.createTransaction(id: "c1", input: createInput(
            accountID: accountID, amount: "28.50", note: "午饭", inferredFields: [.account]
        )))

        guard case let .created(idText) = execution.result.output, let id = UUID(uuidString: idText) else {
            Issue.record("应返回新流水 id")
            return
        }
        #expect(execution.result.toolCallId == "c1")
        #expect(execution.result.name == .createTransaction)
        let transaction = try fetchTransaction(id, in: container)
        #expect(transaction.amount == Decimal(string: "28.50"))
        #expect(transaction.category == .dining)
        #expect(transaction.transactionDay == 20261020)
        #expect(transaction.note == "午饭")
        #expect(transaction.savedAt == savedAt)
        #expect(try balance(accountID, in: container) == Decimal(string: "71.50"))

        let change = try #require(execution.change?.entryChange)
        #expect(change.kind == .created)
        #expect(change.label == "午饭")
        #expect(change.inferredFields == [.account])
        #expect(change.inverse == .delete(id))
        #expect(change.highlight == .added(id: id, transactionDay: 20261020))
        #expect(change.transactionDay == 20261020)
        #expect(change.row?.id == id)
    }

    @Test("新增时账户不存在或已停用返回 invalid_input，不写入任何数据")
    func createRejectsUnavailableAccount() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let deactivated = try makeAccount(balance: 100, isActive: false, in: container)
        let executor = makeExecutor(container)

        let unknown = executor.execute(.createTransaction(id: "c1", input: createInput(accountID: UUID(), amount: "10")))
        let inactive = executor.execute(.createTransaction(id: "c2", input: createInput(accountID: deactivated, amount: "10")))
        let badDate = executor.execute(.createTransaction(id: "c3", input: VoiceCreateTransactionInput(
            type: .expense, amount: "10", accountId: deactivated.uuidString, categoryId: "dining",
            date: "2026-02-30", note: nil, inferredFields: []
        )))

        #expect(unknown.result.output == .failure(.invalidInput))
        #expect(inactive.result.output == .failure(.invalidInput))
        #expect(badDate.result.output == .failure(.invalidInput))
        #expect(unknown.change == nil)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<AccountTransaction>()) == 0)
        #expect(try balance(deactivated, in: container) == 100)
    }

    @Test("修改金额、分类与备注，提示里用新备注称呼这笔")
    func updateChangesAmountCategoryAndNote() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(balance: 100, in: container)
        let id = UUID()
        let repository = LocalExpenseRepository(container: container)
        try repository.save(DiningExpenseDraft(id: id, accountID: accountID, amountText: "20", transactionDay: 20261020))
        let previous = try #require(BookkeepingEntrySnapshot(transaction: fetchTransaction(id, in: container), ledgerCurrencyCode: "CNY"))

        let execution = makeExecutor(container).execute(.updateTransaction(id: "c1", input: VoiceUpdateTransactionInput(
            id: id.uuidString,
            patch: VoiceTransactionPatch(amount: "40", categoryId: "transportation", note: .set("打车"))
        )))

        #expect(execution.result.output == .succeeded)
        let transaction = try fetchTransaction(id, in: container)
        #expect(transaction.category == .transportation)
        #expect(transaction.amount == 40)
        #expect(transaction.note == "打车")
        #expect(try balance(accountID, in: container) == 60)
        let change = try #require(execution.change?.entryChange)
        #expect(change.kind == .updated)
        #expect(change.inverse == .replace(previous))
        #expect(change.transactionDay == 20261020)
        #expect(change.label == "打车")
    }

    @Test("已停用账户下的流水不能修改或删除，不存在的流水返回 not_found")
    func rejectsUneditableTargets() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(balance: 100, in: container)
        let id = UUID()
        try LocalExpenseRepository(container: container).save(
            DiningExpenseDraft(id: id, accountID: accountID, amountText: "20", transactionDay: 20261020)
        )
        try deactivate(accountID, in: container)
        let executor = makeExecutor(container)

        let update = executor.execute(.updateTransaction(id: "c1", input: VoiceUpdateTransactionInput(
            id: id.uuidString, patch: VoiceTransactionPatch(amount: "30")
        )))
        let delete = executor.execute(.deleteTransaction(id: "c2", input: VoiceDeleteTransactionInput(id: id.uuidString)))
        let missing = executor.execute(.deleteTransaction(id: "c3", input: VoiceDeleteTransactionInput(id: UUID().uuidString)))

        #expect(update.result.output == .failure(.notEditable))
        #expect(delete.result.output == .failure(.notEditable))
        #expect(missing.result.output == .failure(.notFound))
        #expect(try fetchTransaction(id, in: container).amount == 20)
    }

    @Test("删除后撤销按原 UUID、保存时间与备注插回，余额复原")
    func deleteThenRevertRestoresTransaction() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(balance: 100, in: container)
        let id = UUID()
        let originalSavedAt = Date(timeIntervalSince1970: 1_000)
        try LocalExpenseRepository(container: container).save(
            DiningExpenseDraft(id: id, accountID: accountID, amountText: "15", transactionDay: 20261019, note: "奶茶"),
            savedAt: originalSavedAt
        )
        let executor = makeExecutor(container)

        let execution = executor.execute(.deleteTransaction(id: "c1", input: VoiceDeleteTransactionInput(id: id.uuidString)))
        #expect(execution.result.output == .succeeded)
        #expect(try balance(accountID, in: container) == 100)
        let change = try #require(execution.change?.entryChange)
        #expect(change.label == "奶茶")
        guard case .deleted = change.highlight else {
            Issue.record("删除应登记残影提示")
            return
        }

        let highlights = try executor.revert([.entry(change)])
        let restored = try fetchTransaction(id, in: container)
        #expect(restored.savedAt == originalSavedAt)
        #expect(restored.note == "奶茶")
        #expect(restored.amount == 15)
        #expect(try balance(accountID, in: container) == 85)
        #expect(highlights == [.added(id: id, transactionDay: 20261019)])
    }

    @Test("撤销一轮的多笔变更在一次保存内完成")
    func revertUndoesWholeTurn() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(balance: 100, in: container)
        let executor = makeExecutor(container)
        let first = executor.execute(.createTransaction(id: "c1", input: createInput(accountID: accountID, amount: "28")))
        let second = executor.execute(.createTransaction(id: "c2", input: createInput(accountID: accountID, amount: "35")))
        guard case let .created(firstID) = first.result.output else {
            Issue.record("应新增成功")
            return
        }
        let update = executor.execute(.updateTransaction(id: "c3", input: VoiceUpdateTransactionInput(
            id: firstID, patch: VoiceTransactionPatch(amount: "30")
        )))
        #expect(try balance(accountID, in: container) == 35)

        let changes = [first, second, update].compactMap(\.change)
        #expect(changes.count == 3)
        _ = try executor.revert(changes)

        #expect(try ModelContext(container).fetchCount(FetchDescriptor<AccountTransaction>()) == 0)
        #expect(try balance(accountID, in: container) == 100)
    }

    @Test("撤销中任一步失败时整体回滚，数据保持撤销前的状态")
    func revertFailureKeepsData() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(balance: 100, in: container)
        let executor = makeExecutor(container)
        let first = executor.execute(.createTransaction(id: "c1", input: createInput(accountID: accountID, amount: "28")))
        let change = try #require(first.change?.entryChange)
        // 伪造一个已不存在的流水的删除，使整批撤销失败
        let missing = VoiceEntryChange(
            kind: .created, transactionID: UUID(), transactionDay: 20261020, row: nil, accountName: nil, label: "x",
            formattedAmount: "¥1.00", inferredFields: [], inverse: .delete(UUID()), highlight: nil
        )

        #expect(throws: (any Error).self) {
            _ = try executor.revert([.entry(missing), .entry(change)])
        }
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<AccountTransaction>()) == 1)
        #expect(try balance(accountID, in: container) == 72)
    }

    @Test("批量变更任一步失败时之前的变更也不生效")
    func applyIsAtomic() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(balance: 100, in: container)
        let snapshot = BookkeepingEntrySnapshot(
            id: UUID(), accountID: accountID, entryType: .expense, categoryKey: "dining",
            amount: 10, transactionDay: 20261020, note: "早餐", savedAt: savedAt
        )

        let missingID = UUID()
        #expect(throws: ExpenseRepositoryError.transactionNotFound(missingID)) {
            try LocalExpenseRepository(container: container).apply([.insert(snapshot), .delete(missingID)])
        }
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<AccountTransaction>()) == 0)
        #expect(try balance(accountID, in: container) == 100)

        try LocalExpenseRepository(container: container).apply([.insert(snapshot)])
        let inserted = try fetchTransaction(snapshot.id, in: container)
        #expect(inserted.note == "早餐")
        #expect(inserted.savedAt == savedAt)
        #expect(try balance(accountID, in: container) == 90)
    }

    @Test("查询按条件筛选并倒序返回，停用账户下的流水标为不可编辑；汇总给出笔数与总额")
    func searchAndSummarize() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let active = try makeAccount(balance: 100, in: container)
        let inactive = try makeAccount(balance: 100, in: container)
        let repository = LocalExpenseRepository(container: container)
        try repository.save(DiningExpenseDraft(
            accountID: active, expenseCategoryKey: "transportation", amountText: "35",
            transactionDay: 20261019, note: "打车回家"
        ))
        try repository.save(DiningExpenseDraft(
            accountID: inactive, expenseCategoryKey: "transportation", amountText: "20",
            transactionDay: 20261020, note: "打车上班"
        ))
        try repository.save(DiningExpenseDraft(
            accountID: active, entryType: .income, amountText: "5000", transactionDay: 20261015
        ))
        try repository.save(DiningExpenseDraft(
            accountID: active, amountText: "28", transactionDay: 20260930, note: "午饭"
        ))
        try deactivate(inactive, in: container)
        let executor = makeExecutor(container)

        let search = executor.execute(.searchTransactions(id: "c1", input: VoiceSearchTransactionsInput(
            filter: VoiceTransactionFilter(dateFrom: "2026-10-01", dateTo: "2026-10-31", keyword: "打车"), limit: 10
        )))
        guard case let .searchResult(total, items) = search.result.output else {
            Issue.record("应返回查询结果")
            return
        }
        #expect(total == 2)
        #expect(items.map(\.date) == ["2026-10-20", "2026-10-19"])
        #expect(items.map(\.isEditable) == [false, true])
        #expect(items.map(\.amount) == ["20", "35"])
        #expect(items.first?.note == "打车上班")

        // 没写备注的工资收入按分类名称也能用关键词找到
        let byCategory = executor.execute(.searchTransactions(id: "c4", input: VoiceSearchTransactionsInput(
            filter: VoiceTransactionFilter(dateFrom: "2026-10-01", dateTo: "2026-10-31", keyword: "工资"), limit: 10
        )))
        guard case let .searchResult(categoryTotal, categoryItems) = byCategory.result.output else {
            Issue.record("应返回查询结果")
            return
        }
        #expect(categoryTotal == 1)
        #expect(categoryItems.first?.amount == "5000")
        #expect(categoryItems.first?.note == nil)

        let summary = executor.execute(.summarizeTransactions(id: "c2", input: VoiceSummarizeTransactionsInput(
            filter: VoiceTransactionFilter(dateFrom: "2026-10-01", dateTo: "2026-10-31")
        )))
        #expect(summary.result.output == .summary(count: 3, expenseTotal: "55", incomeTotal: "5000"))

        let invalid = executor.execute(.summarizeTransactions(id: "c3", input: VoiceSummarizeTransactionsInput(
            filter: VoiceTransactionFilter(dateFrom: "2026-13-01")
        )))
        #expect(invalid.result.output == .failure(.invalidInput))
    }

    @Test("关键词读音相同也能查到；条件都对不上时返回最接近的几笔并标为近似")
    func searchFallsBackToClosestEntries() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let account = try makeAccount(balance: 1000, in: container)
        let repository = LocalExpenseRepository(container: container)
        try repository.save(DiningExpenseDraft(
            accountID: account, amountText: "28", transactionDay: 20261018, note: "瑞幸咖啡"
        ))
        try repository.save(DiningExpenseDraft(
            accountID: account, expenseCategoryKey: "transportation", amountText: "35",
            transactionDay: 20261019, note: "打车"
        ))
        let executor = makeExecutor(container)

        // 语音把「瑞幸」听成「瑞星」：读音一样，严格查询也能查到
        let homophone = executor.execute(.searchTransactions(id: "c1", input: VoiceSearchTransactionsInput(
            filter: VoiceTransactionFilter(dateFrom: "2026-10-01", dateTo: "2026-10-31", keyword: "瑞星"), limit: 10
        )))
        guard case let .searchResult(total, items) = homophone.result.output else {
            Issue.record("应返回查询结果")
            return
        }
        #expect(total == 1)
        #expect(items.first?.note == "瑞幸咖啡")

        // 模型猜错了日期：严格查询一笔都没有，金额和关键词对得上的那笔作为最接近的返回
        let wrongDay = executor.execute(.searchTransactions(id: "c2", input: VoiceSearchTransactionsInput(
            filter: VoiceTransactionFilter(
                dateFrom: "2026-10-20", dateTo: "2026-10-20", amountMin: "28", amountMax: "28", keyword: "瑞星"
            ),
            limit: 10
        )))
        guard case let .approximateSearchResult(closest) = wrongDay.result.output else {
            Issue.record("应返回近似结果")
            return
        }
        #expect(closest.map(\.note) == ["瑞幸咖啡"])

        // 日期差得远时只要金额对上也算；咖啡那笔金额不对，不列出来
        let amountOnly = executor.execute(.searchTransactions(id: "c3", input: VoiceSearchTransactionsInput(
            filter: VoiceTransactionFilter(dateFrom: "2026-10-25", dateTo: "2026-10-25", amountMin: "35", amountMax: "35"),
            limit: 10
        )))
        guard case let .approximateSearchResult(byAmount) = amountOnly.result.output else {
            Issue.record("应返回近似结果")
            return
        }
        #expect(byAmount.map(\.note) == ["打车"])

        // 什么都对不上时照旧返回空结果，不硬凑
        let unrelated = executor.execute(.searchTransactions(id: "c4", input: VoiceSearchTransactionsInput(
            filter: VoiceTransactionFilter(keyword: "房租"), limit: 10
        )))
        #expect(unrelated.result.output == .searchResult(total: 0, items: []))

        // 汇总不退而求其次，只算完全符合的
        let summary = executor.execute(.summarizeTransactions(id: "c5", input: VoiceSummarizeTransactionsInput(
            filter: VoiceTransactionFilter(dateFrom: "2026-10-20", dateTo: "2026-10-20", keyword: "瑞星")
        )))
        #expect(summary.result.output == .summary(count: 0, expenseTotal: "0", incomeTotal: "0"))
    }

    @Test("语音识别的提示词带上写过两次以上的短备注，写得多的在前")
    func recognitionPhrasesIncludeFrequentNotes() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let account = try makeAccount(balance: 1000, in: container)
        let repository = LocalExpenseRepository(container: container)
        let notes = ["滴滴", "瑞幸", "瑞幸", "滴滴", "瑞幸", "便利店", "28", "28", "中午和同事一起吃的牛肉面", "中午和同事一起吃的牛肉面"]
        for note in notes {
            try repository.save(DiningExpenseDraft(
                accountID: account, amountText: "10", transactionDay: 20261020, note: note
            ))
        }

        let context = ModelContext(container)
        // 只写过一次的、纯数字的、太长的都不算
        let expectedNotes: [String] = ["瑞幸", "滴滴"]
        #expect(VoiceSessionContext.frequentNotes(in: context) == expectedNotes)
        let phrases = VoiceSessionContext.recognitionPhrases(container: container, locale: locale)
        #expect(phrases.contains("现金"))
        #expect(Array(phrases.suffix(2)) == expectedNotes)
        #expect(Set(phrases).count == phrases.count)
    }

    @Test("语音识别词里的账户和分类与发给模型的 contextualStrings 同名同序")
    func recognitionPhrasesMatchContextualStrings() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let context = ModelContext(container)
        // 启用的、停用的、币种和账本不同（不能记账）的各一个
        let accounts: [(name: String, currencyCode: String, isActive: Bool)] = [
            ("现金", "CNY", true),
            ("旧钱包", "CNY", false),
            ("美元钱包", "USD", true),
        ]
        for item in accounts {
            context.insert(Account(
                id: UUID(), typeRawValue: AccountType.cash.rawValue, templateID: nil, name: item.name,
                note: nil, lastFourDigits: nil, balance: 100, currencyCode: item.currencyCode,
                createdAt: .now, updatedAt: .now, deactivatedAt: item.isActive ? nil : .now
            ))
        }
        try context.save()

        let contextualStrings = VoiceSessionContext.make(container: container, locale: locale).contextualStrings
        #expect(contextualStrings.contains("现金"))
        #expect(!contextualStrings.contains("旧钱包"))
        #expect(!contextualStrings.contains("美元钱包"))

        // 没有订阅和常写备注时，识别词就是去重后的 contextualStrings
        var seen = Set<String>()
        let deduplicated: [String] = contextualStrings
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        let expected: [String] = Array(deduplicated.prefix(VoiceSessionContext.maxRecognitionPhrases))
        let phrases = VoiceSessionContext.recognitionPhrases(container: container, locale: locale)
        #expect(phrases == expected)
    }

    @Test("语音识别词：账本保存后缓存失效，新备注和新订阅名下一次就能读到")
    func recognitionPhrasesCacheInvalidatesAfterSave() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let account = try makeAccount(balance: 1000, in: container)
        let repository = LocalExpenseRepository(container: container)
        for day in [20261020, 20261021] {
            try repository.save(DiningExpenseDraft(accountID: account, amountText: "10", transactionDay: day, note: "瑞幸"))
        }
        let first = VoiceSessionContext.recognitionPhrases(container: container, locale: locale)
        #expect(first.contains("瑞幸"))

        // 再写两条新备注：保存后缓存失效，下一次重新读账本
        for day in [20261022, 20261023] {
            try repository.save(DiningExpenseDraft(accountID: account, amountText: "12", transactionDay: day, note: "滴滴"))
        }
        let second = VoiceSessionContext.recognitionPhrases(container: container, locale: locale)
        #expect(second.contains("滴滴"))

        // 新建一条订阅：订阅名也进识别词
        try LocalUserSubscriptionRepository(container: container).save(
            UserSubscriptionInput(
                id: UUID(),
                name: "爱奇艺 VIP",
                amount: 25,
                frequency: .monthly,
                chargeDay: 20261227,
                category: .media,
                channel: .appStore,
                status: .active,
                accessEndDay: nil,
                reminderDaysBefore: nil,
                note: "",
                bookkeeping: nil,
                deletesRuleWhenUnlinking: false
            ),
            today: 20261216
        )
        let third = VoiceSessionContext.recognitionPhrases(container: container, locale: locale)
        #expect(third.contains("爱奇艺 VIP"))
    }

    @Test("关键词按读音匹配只比连续的整字，单个字不按读音比")
    func keywordMatchesBySound() throws {
        let homophone = try #require(VoiceKeywordMatcher("瑞星"))
        #expect(homophone.matches("瑞幸咖啡"))
        #expect(homophone.matches("今天瑞幸"))
        // 转写或备注里商家名后紧跟标点、数字时也按读音对上
        let ruixing = try #require(VoiceKeywordMatcher("瑞幸"))
        #expect(ruixing.matches("瑞星，咖啡"))
        #expect(ruixing.matches("瑞星2杯"))
        #expect(ruixing.matches("瑞星。"))
        // 拼音字母串包含但不是整字对上：「西安」xi an 不算「香蕉」xiang jiao
        #expect(try #require(VoiceKeywordMatcher("西安")).matches("香蕉") == false)
        // 单个字读音撞的太多，只按原文
        #expect(try #require(VoiceKeywordMatcher("书")).matches("叔叔") == false)
        #expect(try #require(VoiceKeywordMatcher("书")).matches("买书"))
        // 英文照旧不分大小写包含
        #expect(try #require(VoiceKeywordMatcher(" kfc ")).matches("KFC 午饭"))
        #expect(VoiceKeywordMatcher("  ") == nil)
    }

    @Test("记账日与金额的格式转换")
    func formatConversions() {
        #expect(VoiceToolExecutor.transactionDay(from: "2026-10-20") == 20261020)
        #expect(VoiceToolExecutor.transactionDay(from: "2026-2-3") == nil)
        #expect(VoiceToolExecutor.transactionDay(from: "2026-02-30") == nil)
        #expect(VoiceToolExecutor.dateString(from: 20260203) == "2026-02-03")
        #expect(VoiceToolExecutor.amount(from: "0") == nil)
        #expect(VoiceToolExecutor.amount(from: "35.5") == Decimal(string: "35.5"))
        #expect(VoiceToolExecutor.amount(from: "1.234") == nil)
        #expect(VoiceToolExecutor.amountString(Decimal(string: "28.50")!) == "28.5")
    }

    // MARK: - 辅助

    private func makeExecutor(_ container: ModelContainer) -> VoiceToolExecutor {
        VoiceToolExecutor(container: container, locale: locale, calendar: calendar, currencyCode: "CNY", now: { savedAt })
    }

    private func createInput(
        accountID: UUID,
        amount: String,
        note: String? = nil,
        inferredFields: [VoiceInferredField] = []
    ) -> VoiceCreateTransactionInput {
        VoiceCreateTransactionInput(
            type: .expense, amount: amount, accountId: accountID.uuidString, categoryId: "dining",
            date: "2026-10-20", note: note, inferredFields: inferredFields
        )
    }

    private func makeAccount(balance: Decimal, isActive: Bool = true, in container: ModelContainer) throws -> UUID {
        let account = Account(
            id: UUID(), typeRawValue: AccountType.cash.rawValue, templateID: nil, name: "现金",
            note: nil, lastFourDigits: nil, balance: balance, currencyCode: "CNY",
            createdAt: .now, updatedAt: .now, deactivatedAt: isActive ? nil : .now
        )
        let context = ModelContext(container)
        context.insert(account)
        try context.save()
        return account.id
    }

    private func deactivate(_ id: UUID, in container: ModelContainer) throws {
        let context = ModelContext(container)
        try #require(context.fetch(FetchDescriptor<Account>()).first { $0.id == id }).deactivatedAt = .now
        try context.save()
    }

    private func balance(_ id: UUID, in container: ModelContainer) throws -> Decimal {
        try #require(ModelContext(container).fetch(FetchDescriptor<Account>()).first { $0.id == id }).balance
    }

    private func fetchTransaction(_ id: UUID, in container: ModelContainer) throws -> AccountTransaction {
        try #require(ModelContext(container).fetch(FetchDescriptor<AccountTransaction>()).first { $0.id == id })
    }
}
