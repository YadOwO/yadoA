import Foundation
import SwiftData
import Testing
@testable import yadoA

@Suite("账户流水查询与展示", .serialized)
@MainActor
struct AccountTransactionHistoryPresentationTests {
    @Test("共享查询只返回当前账户并混排两种流水")
    func descriptorFiltersAccountAndAppliesStableOrdering() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let firstAccountID = UUID()
        let secondAccountID = UUID()
        try saveAccount(id: firstAccountID, name: "账户 A", in: dataContainer.modelContainer)
        try saveAccount(id: secondAccountID, name: "账户 B", in: dataContainer.modelContainer)
        let repository = LocalExpenseRepository(container: dataContainer.modelContainer)
        let baseSavedAt = Date(timeIntervalSince1970: 1_786_608_000)
        let futureID = UUID(uuidString: "00000000-0000-0000-0000-000000000005")!
        let adjustmentID = UUID(uuidString: "00000000-0000-0000-0000-000000000006")!
        let newestSameDayID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
        let equalTimeFirstID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let equalTimeSecondID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let pastID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

        try saveExpense(
            id: pastID,
            accountID: firstAccountID,
            transactionDay: 20260806,
            savedAt: baseSavedAt.addingTimeInterval(300),
            repository: repository
        )
        try saveExpense(
            id: equalTimeSecondID,
            accountID: firstAccountID,
            transactionDay: 20260813,
            savedAt: baseSavedAt,
            repository: repository
        )
        try saveExpense(
            id: futureID,
            accountID: firstAccountID,
            transactionDay: 20260814,
            savedAt: baseSavedAt,
            repository: repository
        )
        try saveExpense(
            id: equalTimeFirstID,
            accountID: firstAccountID,
            transactionDay: 20260813,
            savedAt: baseSavedAt,
            repository: repository
        )
        try saveExpense(
            id: newestSameDayID,
            accountID: firstAccountID,
            transactionDay: 20260813,
            savedAt: baseSavedAt.addingTimeInterval(60),
            repository: repository
        )
        try saveExpense(
            id: UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!,
            accountID: secondAccountID,
            transactionDay: 20991231,
            savedAt: baseSavedAt.addingTimeInterval(600),
            repository: repository
        )
        let context = ModelContext(dataContainer.modelContainer)
        context.autosaveEnabled = false
        context.insert(
            try AccountTransaction.validatingBalanceAdjustment(
                id: adjustmentID,
                accountID: firstAccountID,
                balanceBefore: 950,
                balanceAfter: 1_000,
                currencyCode: "CNY",
                transactionDay: 20260813,
                savedAt: baseSavedAt.addingTimeInterval(120)
            )
        )
        try context.save()

        let queryContext = ModelContext(dataContainer.modelContainer)
        let transactions = try queryContext.fetch(
            AccountTransactionHistoryPresentation.descriptor(accountID: firstAccountID)
        )

        #expect(transactions.allSatisfy { $0.accountID == firstAccountID })
        #expect(
            transactions.map(\.id) == [
                futureID,
                adjustmentID,
                newestSameDayID,
                equalTimeFirstID,
                equalTimeSecondID,
                pastID
            ]
        )
    }

    @Test("有备注时主行是备注、副行是分类，空备注时主行回退到分类且没有副行")
    func rowLocalizesDiningAndPreservesOptionalNote() throws {
        let amount = try #require(Decimal(string: "12.34"))
        let withNote = try AccountTransaction.validatingDiningExpense(
            id: UUID(),
            accountID: UUID(),
            amount: amount,
            currencyCode: "CNY",
            transactionDay: 20260813,
            note: "  午餐  "
        )
        let withoutNote = try AccountTransaction.validatingDiningExpense(
            id: UUID(),
            accountID: UUID(),
            amount: 8,
            currencyCode: "CNY",
            transactionDay: 20260813,
            note: " \n "
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let englishLocale = Locale(identifier: "en_US")
        let chineseLocale = Locale(identifier: "zh-Hans")

        let english = try #require(
            AccountTransactionHistoryPresentation.row(
                for: withNote,
                locale: englishLocale,
                calendar: calendar
            )
        )
        let chinese = try #require(
            AccountTransactionHistoryPresentation.row(
                for: withNote,
                locale: chineseLocale,
                calendar: calendar
            )
        )
        let blankNote = try #require(
            AccountTransactionHistoryPresentation.row(
                for: withoutNote,
                locale: chineseLocale,
                calendar: calendar
            )
        )

        #expect(english.title == "午餐")
        #expect(english.subtitle == "Dining")
        #expect(chinese.subtitle == "餐饮")
        #expect(blankNote.title == "餐饮")
        #expect(
            english.formattedAmount == (-amount).formatted(
                .currency(code: "CNY").locale(englishLocale)
            )
        )
        #expect(english.balanceTransition == nil)
        #expect(english.formattedDate.contains("2026"))
        #expect(chinese.formattedDate.contains("8"))
        #expect(english.accessibilityLabel.hasPrefix("午餐, "))
        #expect(english.accessibilityLabel.hasSuffix(", Dining"))
        #expect(blankNote.subtitle == nil)
    }

    @Test("余额调整展示显式差额与前后余额")
    func balanceAdjustmentShowsSignedDeltaAndTransition() throws {
        let positive = try AccountTransaction.validatingBalanceAdjustment(
            id: UUID(),
            accountID: UUID(),
            balanceBefore: 100,
            balanceAfter: 120,
            currencyCode: "CNY",
            transactionDay: 20260813,
            note: "校准"
        )
        let negative = try AccountTransaction.validatingBalanceAdjustment(
            id: UUID(),
            accountID: UUID(),
            balanceBefore: 40,
            balanceAfter: -10,
            currencyCode: "CNY",
            transactionDay: 20260813
        )
        let englishLocale = Locale(identifier: "en_US")
        let chineseLocale = Locale(identifier: "zh-Hans")

        let positiveRow = try #require(
            AccountTransactionHistoryPresentation.row(for: positive, locale: englishLocale)
        )
        let negativeRow = try #require(
            AccountTransactionHistoryPresentation.row(for: negative, locale: chineseLocale)
        )

        #expect(positiveRow.title == "Balance Adjustment")
        #expect(positiveRow.formattedAmount.hasPrefix("+"))
        #expect(positiveRow.formattedAmount.contains("20"))
        #expect(positiveRow.balanceTransition?.contains("100") == true)
        #expect(positiveRow.balanceTransition?.contains("120") == true)
        #expect(positiveRow.balanceTransition?.contains("→") == true)
        #expect(positiveRow.accessibilityLabel.contains("Balance Adjustment"))
        #expect(positiveRow.accessibilityLabel.contains("Balance changed from"))
        #expect(negativeRow.title == "余额调整")
        #expect(
            negativeRow.formattedAmount == Decimal(-50).formatted(
                .currency(code: "CNY").locale(chineseLocale)
            )
        )
        #expect(negativeRow.accessibilityLabel.contains("余额从"))
        #expect(positiveRow.subtitle == "校准")
        #expect(negativeRow.subtitle == nil)
    }

    @Test("同一笔转账在转出、转入账户里方向相反，并写出对方账户")
    func transferRowDependsOnPerspective() throws {
        let fromID = UUID()
        let toID = UUID()
        let transfer = try AccountTransaction.validatingTransfer(
            id: UUID(),
            fromAccountID: fromID,
            toAccountID: toID,
            amount: 200,
            currencyCode: "CNY",
            transactionDay: 20261022
        )
        let names = [fromID: "招商银行", toID: "信用卡"]
        let locale = Locale(identifier: "zh-Hans")

        let outgoing = try #require(
            AccountTransactionHistoryPresentation.row(
                for: transfer, locale: locale, accountID: fromID, accountNames: names
            )
        )
        let incoming = try #require(
            AccountTransactionHistoryPresentation.row(
                for: transfer, locale: locale, accountID: toID, accountNames: names
            )
        )

        #expect(outgoing.isTransfer)
        #expect(!outgoing.canOpenBookkeepingDetail)
        #expect(outgoing.title == "转出到 信用卡")
        #expect(outgoing.formattedAmount == Decimal(-200).formatted(.currency(code: "CNY").locale(locale)))
        #expect(incoming.title == "从 招商银行 转入")
        #expect(incoming.formattedAmount.hasPrefix("+"))
    }

    @Test("账户流水查询包含转入本账户的转账，并按日分组")
    func historyIncludesIncomingTransfersGroupedByDay() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let sourceID = UUID()
        let targetID = UUID()
        try saveAccount(id: sourceID, name: "账户 A", in: dataContainer.modelContainer)
        try saveAccount(id: targetID, name: "账户 B", in: dataContainer.modelContainer)
        let baseSavedAt = Date(timeIntervalSince1970: 1_786_608_000)
        try saveExpense(
            id: UUID(),
            accountID: targetID,
            transactionDay: 20261021,
            savedAt: baseSavedAt,
            repository: LocalExpenseRepository(container: dataContainer.modelContainer)
        )
        let transferDraft = TransferDraft(
            fromAccountID: sourceID,
            toAccountID: targetID,
            amountText: "30",
            transactionDay: 20261022
        )
        try LocalTransferRepository(container: dataContainer.modelContainer)
            .save(transferDraft, savedAt: baseSavedAt.addingTimeInterval(60))

        let transactions = try ModelContext(dataContainer.modelContainer).fetch(
            AccountTransactionHistoryPresentation.descriptor(accountID: targetID)
        )
        let days = AccountTransactionHistoryPresentation.days(
            for: transactions,
            accountID: targetID,
            accountNames: [sourceID: "账户 A", targetID: "账户 B"],
            locale: Locale(identifier: "zh-Hans")
        )

        #expect(transactions.count == 2)
        #expect(days.map(\.transactionDay) == [20261022, 20261021])
        #expect(days[0].rows.map(\.id) == [transferDraft.id])
        #expect(days[0].rows[0].title == "从 账户 A 转入")
        #expect(!days[0].formattedWeekday.isEmpty)
        #expect(days[1].rows.count == 1)
    }

    @Test("按日分组时日期按业务日只算一次，结果与逐笔格式化一致；无效业务日退回数字")
    func daysReuseFormattedDatePerBusinessDay() throws {
        let accountID = UUID()
        let locale = Locale(identifier: "zh-Hans")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let savedAt = Date(timeIntervalSince1970: 1_786_608_000)
        let first = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: accountID, category: .dining, amount: 10,
            currencyCode: "CNY", transactionDay: 20261022, savedAt: savedAt.addingTimeInterval(120)
        )
        let second = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: accountID, category: .shopping, amount: 20,
            currencyCode: "CNY", transactionDay: 20261022, savedAt: savedAt.addingTimeInterval(60)
        )
        let earlier = try AccountTransaction.validatingIncome(
            id: UUID(), accountID: accountID, category: .salary, amount: 30,
            currencyCode: "CNY", transactionDay: 20261001, savedAt: savedAt
        )
        let invalidDay = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: accountID, category: .dining, amount: 5,
            currencyCode: "CNY", transactionDay: 20260901, savedAt: savedAt
        )
        invalidDay.transactionDay = 20260231

        let days = AccountTransactionHistoryPresentation.days(
            for: [first, second, earlier, invalidDay],
            accountID: accountID,
            accountNames: [:],
            locale: locale,
            calendar: calendar
        )

        #expect(days.map(\.transactionDay) == [20261022, 20261001, 20260231])
        #expect(days[0].rows.map(\.id) == [first.id, second.id])
        for day in days {
            let expected = AccountTransactionHistoryPresentation.formattedDate(
                day.transactionDay,
                locale: locale,
                calendar: calendar
            )
            #expect(day.formattedDate == expected)
            #expect(day.rows.allSatisfy { $0.formattedDate == expected })
        }
        // 每一行与单笔展示完全一致，包括播报文本里的日期
        let singleRows = [first, second, earlier, invalidDay].compactMap {
            AccountTransactionHistoryPresentation.row(
                for: $0, locale: locale, calendar: calendar, accountID: accountID
            )
        }
        #expect(days.flatMap(\.rows) == singleRows)
        #expect(days[2].formattedDate == "20260231")
        #expect(days[2].formattedWeekday.isEmpty)
    }

    @Test("公历按时区和语言缓存：同样的输入结果相同，换时区或语言得到对应的新日历")
    func gregorianCalendarCacheKeepsTimeZoneAndLocale() {
        var source = Calendar(identifier: .buddhist)
        source.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        source.locale = Locale(identifier: "th_TH")

        let first = TransactionDay.gregorianCalendar(basedOn: source)
        let again = TransactionDay.gregorianCalendar(basedOn: source)
        #expect(first.identifier == .gregorian)
        #expect(first.timeZone == source.timeZone)
        #expect(first.locale == source.locale)
        #expect(again == first)

        let withLocale = TransactionDay.gregorianCalendar(basedOn: source, locale: Locale(identifier: "en_US"))
        #expect(withLocale.locale == Locale(identifier: "en_US"))
        #expect(withLocale.timeZone == source.timeZone)

        var otherZone = source
        otherZone.timeZone = TimeZone(secondsFromGMT: -5 * 3600)!
        let shifted = TransactionDay.gregorianCalendar(basedOn: otherZone)
        #expect(shifted.timeZone == otherZone.timeZone)
        #expect(shifted.identifier == .gregorian)
        // 拿到的是副本，改它不影响缓存里的日历
        var mutated = TransactionDay.gregorianCalendar(basedOn: source)
        mutated.firstWeekday = 5
        #expect(TransactionDay.gregorianCalendar(basedOn: source).firstWeekday == first.firstWeekday)
    }

    /// 保存一个真实账户，供跨账户查询集成测试使用。
    private func saveAccount(
        id: UUID,
        name: String,
        in container: ModelContainer
    ) throws {
        let repository = LocalAccountRepository(container: container, defaults: LedgerTestDefaults.cny)
        try repository.save(
            AccountDraft(
                id: id,
                accountType: .cash,
                name: name,
                amountText: "1000"
            ),
            locale: Locale(identifier: "en_US")
        )
    }

    /// 通过真实仓库保存一笔可指定日期与并列键的餐饮支出。
    private func saveExpense(
        id: UUID,
        accountID: UUID,
        transactionDay: Int,
        savedAt: Date,
        repository: LocalExpenseRepository
    ) throws {
        try repository.save(
            DiningExpenseDraft(
                id: id,
                accountID: accountID,
                amountText: "10",
                transactionDay: transactionDay
            ),
            savedAt: savedAt
        )
    }
}
