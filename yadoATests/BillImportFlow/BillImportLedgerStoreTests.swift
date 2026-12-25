import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 验证导入账单写进账本和撤销：都记在不关联账户上、余额不变、同步登记、失败整次不算、撤销只删这一批、7 天后失效。
@Suite("导入账单写入与撤销", .serialized)
@MainActor
struct BillImportLedgerStoreTests {
    /// 导入时间。
    private let importedAt = Date(timeIntervalSince1970: 1_734_400_000)

    @Test("写入后都在不关联账户上，币种是账本币种，账户余额不变，同步台账登记了每一笔")
    func writesToUnlinkedAccount() throws {
        let fixture = try makeFixture()
        let store = fixture.store()

        let info = try store.writeEntries(Self.entries())

        #expect(info.count == 3)
        #expect(info.importedAt == importedAt)
        let context = fixture.container.modelContainer.makeManualSaveContext()
        let transactions = try context.fetch(AccountTransaction.bookkeepingEntriesDescriptor())
        // 夹具里还有一笔手记在现金账户上的支出
        #expect(transactions.count == 4)
        let imported = transactions.filter { $0.accountID == Account.unlinkedID }
        #expect(imported.count == 3)
        #expect(imported.allSatisfy { $0.currencyCode == "CNY" })
        #expect(try context.account(id: Account.unlinkedID) != nil)

        // 导入没动现金余额：仍是夹具手记那笔之后的 9
        let cash = try #require(try context.account(id: fixture.cashID))
        #expect(cash.balance == 9)

        // 分类被删掉（这里是不存在的自定义分类）的放进「其他」
        let other = imported.first { $0.note == "找不到的分类" }
        #expect(other?.categoryRawValue == BookkeepingCategoryKey.other)
        let lunch = imported.first { $0.note == "午饭" }
        #expect(lunch?.categoryRawValue == ExpenseCategory.dining.rawValue)
        #expect(lunch?.amount == Decimal(string: "28.5"))
        #expect(lunch?.transactionDay == 20_241_231)

        // 从新到旧每笔早 1 毫秒：同一天里的先后和文件一致
        let refund = imported.first { $0.note == "退货退款" }
        let lunchSavedAt = try #require(lunch?.savedAt)
        let refundSavedAt = try #require(refund?.savedAt)
        #expect(lunchSavedAt > refundSavedAt)

        let ledgerIDs = Set(try context.fetch(FetchDescriptor<SyncLedgerEntry>()).map(\.recordID))
        #expect(imported.allSatisfy { ledgerIDs.contains($0.id) })
    }

    @Test("写入后记下撤销记录；读账本已有收支能读到这几笔")
    func recordsUndoInfoAndReadsExisting() throws {
        let fixture = try makeFixture()
        let store = fixture.store()

        _ = try store.writeEntries(Self.entries())

        let info = try #require(fixture.undo.availableInfo())
        #expect(info.count == 3)
        let existing = try store.readExistingEntries()
        // 夹具里还有一笔手记的支出
        #expect(existing.count == 4)
        #expect(existing.contains { $0.kind == .income && $0.amount == 129 })
    }

    @Test("保存失败整次不算：账本没有导入的账，也没有撤销记录")
    func failedSaveWritesNothing() throws {
        let fixture = try makeFixture()
        struct SaveFailure: Error {}
        let store = BillImportLedgerStore(
            container: fixture.container.modelContainer,
            undoService: fixture.undo,
            defaults: LedgerTestDefaults.cny,
            beforeSave: { throw SaveFailure() },
            now: { [importedAt] in importedAt }
        )

        #expect(throws: BillImportWriteError.saveFailed) {
            try store.writeEntries(Self.entries())
        }

        let context = fixture.container.modelContainer.makeManualSaveContext()
        let transactions = try context.fetch(AccountTransaction.bookkeepingEntriesDescriptor())
        #expect(transactions.count == 1)
        #expect(fixture.undo.availableInfo() == nil)
    }

    @Test("没有账时不写")
    func emptyImportIsRejected() throws {
        let fixture = try makeFixture()
        #expect(throws: BillImportWriteError.nothingToImport) {
            try fixture.store().writeEntries([])
        }
    }

    @Test("撤销只删这次导入的；之后手记的留着，余额不变，记录用完即删")
    func undoRemovesOnlyImportedEntries() async throws {
        let fixture = try makeFixture()
        _ = try fixture.store().writeEntries(Self.entries())

        // 导入之后又手记一笔
        try LocalExpenseRepository(container: fixture.container.modelContainer).save(
            DiningExpenseDraft(
                id: UUID(),
                accountID: fixture.cashID,
                entryType: .expense,
                expenseCategoryKey: ExpenseCategory.dining.rawValue,
                amountText: "2",
                transactionDay: 20_241_231
            ),
            savedAt: importedAt.addingTimeInterval(60)
        )

        let result = try await fixture.undo.undo()

        #expect(result.removed == 3)
        #expect(result.skipped == 0)
        let context = fixture.container.modelContainer.makeManualSaveContext()
        let transactions = try context.fetch(AccountTransaction.bookkeepingEntriesDescriptor())
        #expect(transactions.count == 2)
        #expect(transactions.allSatisfy { $0.accountID == fixture.cashID })
        let cash = try #require(try context.account(id: fixture.cashID))
        // 10 - 1（夹具）- 2（导入后手记）
        #expect(cash.balance == 7)
        #expect(fixture.undo.availableInfo() == nil)
        await #expect(throws: BillImportUndoError.nothingToUndo) {
            _ = try await fixture.undo.undo()
        }
    }

    @Test("撤销记录 7 天后失效")
    func undoInfoExpiresAfterRetention() throws {
        let clock = Clock()
        clock.now = importedAt
        let fixture = try makeFixture(clock: clock)
        _ = try fixture.store().writeEntries(Self.entries())
        #expect(fixture.undo.availableInfo() != nil)

        clock.now = importedAt.addingTimeInterval(TimeInterval(BillImportLimits.undoRetentionDays) * 24 * 60 * 60 + 1)

        #expect(fixture.undo.availableInfo() == nil)
    }

    @Test("从本机清除时丢掉撤销记录")
    func discardRemovesRecord() throws {
        let fixture = try makeFixture()
        _ = try fixture.store().writeEntries(Self.entries())

        fixture.undo.discard()

        #expect(fixture.undo.availableInfo() == nil)
    }

    // MARK: - 新建分类

    @Test("新分类和流水同一次保存：按名字新建、排在末尾、同名只建一个，撤销记录里带上新建了几个")
    func createsNewCategoriesWithEntries() throws {
        let fixture = try makeFixture()
        let entries = [
            Self.newCategoryEntry(row: 1, kind: .expense, name: "学车", note: "报名费"),
            Self.newCategoryEntry(row: 2, kind: .expense, name: "学车", note: "练车"),
            Self.newCategoryEntry(row: 3, kind: .income, name: "彩票", note: "中奖"),
        ]

        let info = try fixture.store().writeEntries(entries)

        #expect(info.count == 3)
        #expect(info.categoryCount == 2)
        let context = fixture.container.modelContainer.makeManualSaveContext()
        let rows = try context.fetch(FetchDescriptor<BookkeepingCategory>())
        let created = rows.filter { BookkeepingCategoryKey.isCustom($0.key) }
        #expect(created.count == 2)
        let driving = try #require(created.first { $0.customName == "学车" })
        let lottery = try #require(created.first { $0.customName == "彩票" })
        #expect(driving.directionRawValue == BookkeepingEntryType.expense.rawValue)
        #expect(lottery.directionRawValue == BookkeepingEntryType.income.rawValue)
        #expect(!driving.symbolName.isEmpty)
        #expect(!driving.isTombstoned)
        let catalog = BookkeepingCategoryCatalog(categories: rows)
        // 新建的排在末尾，「其他」固定在它们后面
        #expect(catalog.items(for: .expense).dropLast().last?.key == driving.key)
        #expect(catalog.items(for: .income).dropLast().last?.key == lottery.key)

        let transactions = try context.fetch(AccountTransaction.bookkeepingEntriesDescriptor())
        let drivingNotes: [String] = transactions.filter { $0.categoryRawValue == driving.key }.compactMap { $0.note }.sorted()
        let expectedNotes: [String] = ["报名费", "练车"]
        #expect(drivingNotes == expectedNotes)
        #expect(transactions.first { $0.note == "中奖" }?.categoryRawValue == lottery.key)
    }

    @Test("账本里已有同名分类（包括不同大小写）直接用，不再建")
    func reusesExistingCategoryByName() throws {
        let fixture = try makeFixture()
        let key = try LocalCategoryRepository(container: fixture.container.modelContainer).create(
            name: "Driving", symbolName: "car", direction: .expense, locale: Locale(identifier: "zh-Hans")
        )

        let info = try fixture.store().writeEntries([
            Self.newCategoryEntry(row: 1, kind: .expense, name: "driving", note: "报名费"),
        ])

        #expect(info.categoryCount == nil)
        let context = fixture.container.modelContainer.makeManualSaveContext()
        let created = try context.fetch(FetchDescriptor<BookkeepingCategory>()).filter { BookkeepingCategoryKey.isCustom($0.key) }
        #expect(created.count == 1)
        let transactions = try context.fetch(AccountTransaction.bookkeepingEntriesDescriptor())
        #expect(transactions.first { $0.note == "报名费" }?.categoryRawValue == key)
    }

    @Test("保存失败整次不算：新分类也不会留下")
    func failedSaveLeavesNoNewCategories() throws {
        let fixture = try makeFixture()
        struct SaveFailure: Error {}
        let store = BillImportLedgerStore(
            container: fixture.container.modelContainer,
            undoService: fixture.undo,
            defaults: LedgerTestDefaults.cny,
            beforeSave: { throw SaveFailure() },
            now: { [importedAt] in importedAt },
            locale: Locale(identifier: "zh-Hans")
        )

        #expect(throws: BillImportWriteError.saveFailed) {
            try store.writeEntries([Self.newCategoryEntry(row: 1, kind: .expense, name: "学车", note: "报名费")])
        }

        let context = fixture.container.modelContainer.makeManualSaveContext()
        let created = try context.fetch(FetchDescriptor<BookkeepingCategory>()).filter { BookkeepingCategoryKey.isCustom($0.key) }
        #expect(created.isEmpty)
        #expect(try context.fetch(AccountTransaction.bookkeepingEntriesDescriptor()).count == 1)
        #expect(fixture.undo.availableInfo() == nil)
    }

    @Test("撤销：新建的分类里没有账在用的删掉，之后有账在用的留着")
    func undoRemovesOnlyUnusedCreatedCategories() async throws {
        let fixture = try makeFixture()
        _ = try fixture.store().writeEntries([
            Self.newCategoryEntry(row: 1, kind: .expense, name: "学车", note: "报名费"),
            Self.newCategoryEntry(row: 2, kind: .expense, name: "彩票", note: "买彩票"),
        ])
        let context = fixture.container.modelContainer.makeManualSaveContext()
        let rows = try context.fetch(FetchDescriptor<BookkeepingCategory>())
        let drivingKey = try #require(rows.first { $0.customName == "学车" }?.key)
        let lotteryKey = try #require(rows.first { $0.customName == "彩票" }?.key)

        // 导入之后自己又往「学车」记了一笔
        try LocalExpenseRepository(container: fixture.container.modelContainer).save(
            DiningExpenseDraft(
                id: UUID(),
                accountID: fixture.cashID,
                entryType: .expense,
                expenseCategoryKey: drivingKey,
                amountText: "2",
                transactionDay: 20_241_231
            ),
            savedAt: importedAt.addingTimeInterval(60)
        )

        let result = try await fixture.undo.undo()

        #expect(result.removed == 2)
        let after = try fixture.container.modelContainer.makeManualSaveContext().fetch(FetchDescriptor<BookkeepingCategory>())
        #expect(after.first { $0.key == drivingKey }?.isTombstoned == false)
        #expect(after.first { $0.key == lotteryKey }?.isTombstoned == true)
        #expect(fixture.undo.availableInfo() == nil)
    }

    @Test("旧的撤销摘要没有 categoryCount 也能读")
    func oldUndoInfoDecodes() throws {
        let json = Data(#"{"importedAt":"2024-12-17T02:13:20Z","count":3}"#.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let info = try decoder.decode(BillImportUndoInfo.self, from: json)

        #expect(info.count == 3)
        #expect(info.categoryCount == nil)
    }

    // MARK: - 夹具

    /// 可以往前拨的时间源。
    private final class Clock {
        var now = Date(timeIntervalSince1970: 0)
    }

    /// 一个内存账本：预置分类、一个余额 10 的现金账户、一笔手记的支出 1 元；撤销记录放在隔离目录。
    private struct Fixture {
        let container: AccountDataContainer
        let cashID: UUID
        let undo: BillImportUndoService
        let importedAt: Date

        /// 用这个账本和撤销记录建写入。
        @MainActor
        func store() -> BillImportLedgerStore {
            BillImportLedgerStore(
                container: container.modelContainer,
                undoService: undo,
                defaults: LedgerTestDefaults.cny,
                now: { [importedAt] in importedAt },
                locale: Locale(identifier: "zh-Hans")
            )
        }
    }

    /// 建一个内存账本。
    ///
    /// - Parameter clock: 撤销记录用的时间源；为 nil 时固定在导入时间。
    private func makeFixture(clock: Clock? = nil) throws -> Fixture {
        let container = try AccountDataContainer.inMemory()
        try LocalCategoryRepository(container: container.modelContainer).ensurePresets()
        let cashID = UUID()
        try LocalAccountRepository(container: container.modelContainer, defaults: LedgerTestDefaults.cny).save(
            AccountDraft(id: cashID, accountType: .cash, name: "现金", amountText: "10"),
            locale: Locale(identifier: "en_US")
        )
        try LocalExpenseRepository(container: container.modelContainer).save(
            DiningExpenseDraft(
                id: UUID(),
                accountID: cashID,
                entryType: .expense,
                expenseCategoryKey: ExpenseCategory.dining.rawValue,
                amountText: "1",
                transactionDay: 20_240_101
            ),
            savedAt: Date(timeIntervalSince1970: 100)
        )
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "bill-import-undo-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let importedAt = importedAt
        let undo = BillImportUndoService(
            container: container.modelContainer,
            directory: directory,
            now: { clock?.now ?? importedAt }
        )
        return Fixture(container: container, cashID: cashID, undo: undo, importedAt: importedAt)
    }

    /// 三笔要导入的账：午饭（餐饮）、退货退款（收入）、一笔分类已经不在的支出。按日期从新到旧。
    static func entries() -> [BillImportEntry] {
        [
            BillImportEntry(
                candidate: candidate(row: 1, day: 20_241_231, kind: .expense, amount: Decimal(string: "28.5") ?? 0, note: "午饭"),
                categoryKey: ExpenseCategory.dining.rawValue
            ),
            BillImportEntry(
                candidate: candidate(row: 2, day: 20_241_231, kind: .income, amount: 129, note: "退货退款"),
                categoryKey: IncomeCategory.refund.rawValue
            ),
            BillImportEntry(
                candidate: candidate(row: 3, day: 20_241_230, kind: .expense, amount: 9, note: "找不到的分类"),
                categoryKey: "custom.\(UUID().uuidString.lowercased())"
            ),
        ]
    }

    /// 一笔要新建（或已有同名就用）分类的账。
    static func newCategoryEntry(row: Int, kind: BillImportKind, name: String, note: String) -> BillImportEntry {
        BillImportEntry(
            candidate: candidate(row: row, day: 20_241_230, kind: kind, amount: 10, note: note),
            categoryKey: BookkeepingCategoryKey.other,
            newCategoryName: name
        )
    }

    /// 一笔转出来的账。
    static func candidate(row: Int, day: Int, kind: BillImportKind, amount: Decimal, note: String) -> BillImportCandidate {
        BillImportCandidate(
            sourceRow: row,
            day: day,
            minuteOfDay: nil,
            kind: kind,
            amount: amount,
            sourceCategory: nil,
            merchant: nil,
            note: note,
            externalID: nil
        )
    }
}
