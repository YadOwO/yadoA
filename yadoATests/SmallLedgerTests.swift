import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 多账本：流水放进、移出小账本，各处看得到哪些，以及同步、备份、清空。
@Suite("多账本", .serialized)
@MainActor
struct SmallLedgerTests {
    private let savedAt = Date(timeIntervalSince1970: 1_797_000_000)
    private let day = 20_261_220

    // MARK: - 建、改、删

    @Test("新建时去掉首尾空白；空名字、太长、重名都不收")
    func createValidatesName() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let repository = LocalSmallLedgerRepository(container: container)
        let id = try repository.create(name: "  日本旅行 ", countsInMonth: false)
        #expect(try ModelContext(container).smallLedger(id: id)?.name == "日本旅行")
        #expect(try ModelContext(container).smallLedger(id: id)?.countsInMonth == false)

        #expect(throws: SmallLedgerRepositoryError.invalidName) { try repository.create(name: " \n", countsInMonth: false) }
        #expect(throws: SmallLedgerRepositoryError.invalidName) {
            try repository.create(name: String(repeating: "长", count: SmallLedger.maxNameLength + 1), countsInMonth: false)
        }
        #expect(throws: SmallLedgerRepositoryError.duplicateName) { try repository.create(name: "日本旅行", countsInMonth: true) }
        try repository.rename(id, to: "东京")
        #expect(try ModelContext(container).smallLedger(id: id)?.name == "东京")
    }

    @Test("第一本免费，同时有第二本起要会员；删了旧的可以再建")
    func policy() {
        #expect(SmallLedgerPolicy.canCreate(existingCount: 0, isMember: false))
        #expect(!SmallLedgerPolicy.canCreate(existingCount: 1, isMember: false))
        #expect(SmallLedgerPolicy.canCreate(existingCount: 5, isMember: true))
    }

    @Test("单独算的不进每月收支，改成算进每月后又看得到；余额一直照常扣")
    func countingControlsMonthlyEntries() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(in: container)
        let repository = LocalSmallLedgerRepository(container: container)
        let ledgerID = try repository.create(name: "日本旅行", countsInMonth: false)
        let daily = try record("10", ledgerID: nil, accountID: accountID, in: container)
        let trip = try record("62", ledgerID: ledgerID, accountID: accountID, in: container)

        #expect(try monthlyIDs(in: container) == [daily])
        #expect(try allIDs(in: container) == [daily, trip])
        #expect(try ledgerIDs(ledgerID, in: container) == [trip])
        #expect(try ModelContext(container).account(id: accountID)?.balance == 28)

        try repository.setCountsInMonth(true, for: ledgerID)
        #expect(try monthlyIDs(in: container) == [daily, trip])
        try repository.setCountsInMonth(false, for: ledgerID)
        #expect(try monthlyIDs(in: container) == [daily])
        #expect(try ModelContext(container).account(id: accountID)?.balance == 28)
    }

    @Test("删除一本：流水一笔不少，都回到日常")
    func deletingReturnsEntries() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(in: container)
        let repository = LocalSmallLedgerRepository(container: container)
        let ledgerID = try repository.create(name: "装修", countsInMonth: false)
        let entry = try record("20", ledgerID: ledgerID, accountID: accountID, in: container)
        try repository.delete(ledgerID)

        let context = ModelContext(container)
        #expect(try monthlyIDs(in: container) == [entry])
        #expect(try context.transaction(id: entry)?.smallLedgerID == nil)
        #expect(try context.fetchCount(FetchDescriptor<SmallLedgerLink>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<SmallLedger>()) == 0)
        #expect(try context.account(id: accountID)?.balance == 80)
    }

    @Test("成批放进一本、再放回日常；换到别的本子只留一条归属")
    func movingEntries() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(in: container)
        let repository = LocalSmallLedgerRepository(container: container)
        let first = try repository.create(name: "一", countsInMonth: false)
        let second = try repository.create(name: "二", countsInMonth: true)
        let entries = [
            try record("1", ledgerID: nil, accountID: accountID, in: container),
            try record("2", ledgerID: nil, accountID: accountID, in: container),
        ]
        #expect(try repository.move(entries + [UUID()], to: first) == 2)
        #expect(try monthlyIDs(in: container).isEmpty)
        try repository.move(entries, to: second)
        #expect(try monthlyIDs(in: container) == Set(entries))
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<SmallLedgerLink>()) == 2)
        try repository.move([entries[0]], to: nil)
        #expect(try ledgerIDs(second, in: container) == [entries[1]])
        #expect(throws: SmallLedgerRepositoryError.self) { try repository.move(entries, to: UUID()) }
    }

    // MARK: - 编辑、删除、撤销

    @Test("编辑页换账本；目标刚被删掉时记到日常，不会记不上")
    func editingMovesEntry() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(in: container)
        let ledgerID = try LocalSmallLedgerRepository(container: container).create(name: "日本旅行", countsInMonth: false)
        let entry = try record("30", ledgerID: nil, accountID: accountID, in: container)
        let transaction = try #require(try ModelContext(container).transaction(id: entry))
        var draft = try #require(DiningExpenseEditDraft(transaction: transaction, ledgerCurrencyCode: "CNY"))
        let original = draft
        draft.smallLedgerID = ledgerID
        #expect(!draft.hasSameContent(as: original))
        try LocalExpenseRepository(container: container).update(draft)
        #expect(try ledgerIDs(ledgerID, in: container) == [entry])

        draft.smallLedgerID = UUID()
        try LocalExpenseRepository(container: container).update(draft)
        #expect(try monthlyIDs(in: container) == [entry])
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<SmallLedgerLink>()) == 0)
    }

    @Test("删掉流水时归属一起删；撤销删除后回到原来那本")
    func deletingEntryRemovesLink() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(in: container)
        let ledgerID = try LocalSmallLedgerRepository(container: container).create(name: "日本旅行", countsInMonth: false)
        let entry = try record("30", ledgerID: ledgerID, accountID: accountID, in: container)
        let transaction = try #require(try ModelContext(container).transaction(id: entry))
        let snapshot = try #require(BookkeepingEntrySnapshot(transaction: transaction, ledgerCurrencyCode: "CNY"))
        let repository = LocalExpenseRepository(container: container)
        try repository.delete(id: entry)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<SmallLedgerLink>()) == 0)
        try repository.apply([.insert(snapshot)])
        #expect(try ledgerIDs(ledgerID, in: container) == [entry])
        #expect(try monthlyIDs(in: container).isEmpty)
        // 同一次保存里删了又插回来，归属还在
        try repository.apply([.delete(entry), .insert(snapshot)])
        #expect(try ModelContext(container).smallLedgerLink(id: entry)?.smallLedgerID == ledgerID)
    }

    @Test("「再记一笔」跟原来那笔同一本")
    func repeatingKeepsLedger() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(in: container)
        let ledgerID = try LocalSmallLedgerRepository(container: container).create(name: "日本旅行", countsInMonth: false)
        let entry = try record("30", ledgerID: ledgerID, accountID: accountID, in: container)
        let context = ModelContext(container)
        let transaction = try #require(try context.transaction(id: entry))
        let draft = try #require(DiningExpenseDraft(
            repeating: transaction, accounts: try context.fetch(FetchDescriptor<Account>()),
            ledgerCurrencyCode: "CNY", transactionDay: day
        ))
        #expect(draft.smallLedgerID == ledgerID)
    }

    // MARK: - 语音

    @Test("说一句记到翻开的那本；汇总只算那本，日常不算单独算的；找账所有账本都找得到")
    func voiceFollowsOpenLedger() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(in: container)
        let ledgerID = try LocalSmallLedgerRepository(container: container).create(name: "日本旅行", countsInMonth: false)
        _ = try record("10", ledgerID: nil, accountID: accountID, in: container)

        var executor = VoiceToolExecutor(
            container: container, locale: Locale(identifier: "zh-Hans"), calendar: Calendar(identifier: .gregorian),
            currencyCode: "CNY", now: { savedAt }
        )
        executor.ledger = VoiceLedgerTarget(id: ledgerID, name: "日本旅行", isMentioned: true)
        let created = executor.execute(.createTransaction(id: "c1", input: VoiceCreateTransactionInput(
            type: .expense, amount: "62", accountId: accountID.uuidString, categoryId: "dining",
            date: "2026-12-20", note: "拉面", inferredFields: []
        )))
        guard case let .created(idText) = created.result.output, let id = UUID(uuidString: idText) else {
            Issue.record("应记上一笔")
            return
        }
        #expect(try ledgerIDs(ledgerID, in: container) == [id])

        let all = VoiceTransactionFilter(dateFrom: "2026-12-01", dateTo: "2026-12-31")
        #expect(executor.summarize(VoiceSummarizeTransactionsInput(filter: all))
            == .summary(count: 1, expenseTotal: "62", incomeTotal: "0"))
        #expect(executor.queryInsight(for: all)?.title.hasPrefix("日本旅行") == true)
        executor.ledger = .daily
        #expect(executor.summarize(VoiceSummarizeTransactionsInput(filter: all))
            == .summary(count: 1, expenseTotal: "10", incomeTotal: "0"))
        guard case let .searchResult(total, _) = executor.search(VoiceSearchTransactionsInput(filter: all, limit: 20)) else {
            Issue.record("应查得到")
            return
        }
        #expect(total == 2)
    }

    @Test("重新打开 App 停在上次翻开的那本，翻回日常也记得")
    func shelfRemembersOpenLedger() throws {
        let suite = "small-ledger.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let ledger = SmallLedgerShelf.OpenLedger(id: UUID(), name: "日本旅行")
        let shelf = SmallLedgerShelf(defaults: defaults)
        #expect(shelf.openLedger == nil)
        #expect(shelf.recordingTarget == .daily)
        shelf.open(ledger)
        #expect(shelf.recordingTarget == VoiceLedgerTarget(id: ledger.id, name: "日本旅行", isMentioned: true))
        #expect(SmallLedgerShelf(defaults: defaults).openLedger == ledger)
        shelf.open(nil)
        #expect(SmallLedgerShelf(defaults: defaults).openLedger == nil)
    }

    @Test("话筒：只有记账页跟着翻开的那本，另外三页记到日常、提示里写明；没翻开时哪页都不写")
    func micFollowsLedgerOnlyOnHome() {
        let shelf = SmallLedgerShelf.shared
        let previous = shelf.openLedger
        defer { shelf.open(previous) }
        let voice = VoiceBookkeepingState()
        let ledger = SmallLedgerShelf.OpenLedger(id: UUID(), name: "日本旅行")
        shelf.open(ledger)
        voice.isHomeSelected = true
        #expect(voice.ledgerTarget == VoiceLedgerTarget(id: ledger.id, name: "日本旅行", isMentioned: true))
        voice.isHomeSelected = false
        #expect(voice.ledgerTarget == VoiceLedgerTarget(isMentioned: true))
        shelf.open(nil)
        #expect(voice.ledgerTarget == .daily)
    }

    // MARK: - 默认记到这本

    /// 一份隔离的设置，今天是哪天可以随时改。
    @MainActor
    private final class ShelfFixture {
        /// 存储的名字，用完删掉。
        let suite = "small-ledger.tests.\(UUID().uuidString)"

        /// 隔离的存储。
        let defaults: UserDefaults

        /// 今天，`YYYYMMDD`。
        var today = 20270103

        init() throws {
            defaults = try #require(UserDefaults(suiteName: suite))
        }

        deinit {
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }

        /// 重新打开 App 时读出来的样子。
        func makeShelf() -> SmallLedgerShelf {
            SmallLedgerShelf(defaults: defaults, today: { [unowned self] in today })
        }
    }

    @Test("默认记到这本：只管选好的那几天，前后都进日常；记账页上还是看着哪本就记到哪本")
    func defaultPeriodCoversChosenDays() throws {
        let fixture = try ShelfFixture()
        let trip = SmallLedgerShelf.OpenLedger(id: UUID(), name: "日本旅行")
        let shelf = fixture.makeShelf()
        #expect(shelf.elsewhereTarget == .daily)
        shelf.setDefault(.init(ledger: trip, startDay: 20270104, endDay: 20270110))

        let expected = VoiceLedgerTarget(id: trip.id, name: "日本旅行", isMentioned: true, answersForMonth: true)
        for (day, target) in [(20270103, .daily), (20270104, expected), (20270110, expected), (20270111, .daily)] as [(Int, VoiceLedgerTarget)] {
            fixture.today = day
            #expect(shelf.elsewhereTarget == target, "\(day)")
            #expect(fixture.makeShelf().elsewhereTarget == target, "重新打开 \(day)")
        }

        // 停在日常时写明是日常，免得以为在这里说的也进了那本
        fixture.today = 20270105
        #expect(shelf.recordingTarget == VoiceLedgerTarget(isMentioned: true))
        let reno = SmallLedgerShelf.OpenLedger(id: UUID(), name: "装修")
        shelf.open(reno)
        #expect(shelf.recordingTarget.id == reno.id)
        #expect(shelf.elsewhereTarget.id == trip.id)
    }

    @Test("页面上写的「默认记到这本」：只写这一本的，还没开始的也写，过了结束那天不写")
    func defaultPeriodForLedger() throws {
        let trip = SmallLedgerShelf.OpenLedger(id: UUID(), name: "日本旅行")
        let shelf = try ShelfFixture().makeShelf()
        #expect(shelf.defaultPeriod(for: trip.id, today: 20270103) == nil)
        let period = SmallLedgerShelf.DefaultPeriod(ledger: trip, startDay: 20270104, endDay: 20270110)
        shelf.setDefault(period)
        #expect(shelf.defaultPeriod(for: trip.id, today: 20270103) == period)
        #expect(shelf.defaultPeriod(for: trip.id, today: 20270110) == period)
        #expect(shelf.defaultPeriod(for: trip.id, today: 20270111) == nil)
        #expect(shelf.defaultPeriod(for: UUID(), today: 20270105) == nil)
    }

    @Test("「钱花在哪」收成一行：写花得最多的那一类占多少；没有支出时不写")
    func rankingHeadline() {
        let locale = Locale(identifier: "zh_CN")
        func item(_ id: String, _ amount: Decimal) -> CategoryRankingItem {
            CategoryRankingItem(id: id, title: id, symbolName: "tag", amount: amount)
        }
        let ranking = SmallLedgerRanking(items: [item("旅行", 1680), item("娱乐", 128), item("餐饮", 150.8), item("交通", 0)], days: nil)
        #expect(ranking.headline(locale: locale) == "旅行 86%")
        #expect(ranking.total == 1958.8)
        #expect(ranking.items.map(\.id) == ["旅行", "娱乐", "餐饮"])
        #expect(SmallLedgerRanking(items: [], days: nil).headline(locale: locale) == nil)
        #expect(SmallLedgerRanking(items: [item("旅行", 0)], days: nil).headline(locale: locale) == nil)
    }

    @Test("默认记到这本：到期只提示一次；那本改名跟着改，删了就关掉；清空数据一起清掉")
    func defaultPeriodEndsAndFollowsLedger() throws {
        let fixture = try ShelfFixture()
        let trip = SmallLedgerShelf.OpenLedger(id: UUID(), name: "日本旅行")
        let shelf = fixture.makeShelf()
        shelf.setDefault(.init(ledger: trip, startDay: 20270103, endDay: 20270105))
        fixture.today = 20270105
        #expect(shelf.takeEndedDefault() == nil)
        fixture.today = 20270106
        #expect(shelf.takeEndedDefault() == trip)
        #expect(shelf.takeEndedDefault() == nil)
        #expect(fixture.makeShelf().defaultPeriod == nil)

        shelf.setDefault(.init(ledger: trip, startDay: 20270106, endDay: 20270108))
        shelf.refreshDefault(from: [.init(id: trip.id, name: "大阪")])
        #expect(shelf.elsewhereTarget.name == "大阪")
        shelf.refreshDefault(from: [])
        #expect(shelf.defaultPeriod == nil)

        shelf.setDefault(.init(ledger: trip, startDay: 20270106, endDay: 20270108))
        shelf.open(trip)
        shelf.erase()
        #expect(shelf.elsewhereTarget == .daily)
        #expect(shelf.openLedger == nil)
        let keys = [
            SmallLedgerShelf.storageKey, SmallLedgerShelf.defaultPeriodKey,
            SmallLedgerShelf.missedEntryKey, SmallLedgerShelf.remindedKey,
        ]
        #expect(keys.allSatisfy { fixture.defaults.object(forKey: $0) == nil })
    }

    @Test("小纸条：翻开着小账本却记进日常才提醒，当天有效，每本只提醒一次")
    func missedEntryRemindsOnce() throws {
        let fixture = try ShelfFixture()
        let trip = SmallLedgerShelf.OpenLedger(id: UUID(), name: "日本旅行")
        let shelf = fixture.makeShelf()
        shelf.noteEntryInDaily(.screenshot)
        #expect(shelf.missedEntry(for: trip.id) == nil)

        shelf.open(trip)
        shelf.noteEntryInDaily(.screenshot)
        #expect(shelf.missedEntry(for: trip.id)?.source == .screenshot)
        #expect(shelf.missedEntry(for: UUID()) == nil)
        // 截图时 App 可能没开着，重新打开也要看得到
        #expect(fixture.makeShelf().missedEntry(for: trip.id)?.source == .screenshot)
        // 没理它，第二天自己收起；再记一笔又提醒
        fixture.today = 20270104
        #expect(shelf.missedEntry(for: trip.id) == nil)
        shelf.noteEntryInDaily(.voice)
        #expect(shelf.missedEntry(for: trip.id)?.source == .voice)
        shelf.finishReminding(about: trip.id)
        shelf.noteEntryInDaily(.voice)
        #expect(shelf.missedEntry(for: trip.id) == nil)
        #expect(fixture.makeShelf().missedEntry(for: trip.id) == nil)

        // 已经自己打开过的那本不用提醒
        let reno = SmallLedgerShelf.OpenLedger(id: UUID(), name: "装修")
        shelf.setDefault(.init(ledger: reno, startDay: 20270110, endDay: 20270112))
        shelf.open(reno)
        shelf.noteEntryInDaily(.screenshot)
        #expect(shelf.missedEntry(for: reno.id) == nil)
    }

    @Test("默认记到这本时，另外三页说的记进那本，问「花了多少」仍按每月收支算")
    func defaultLedgerAnswersForMonth() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(in: container)
        let ledgerID = try LocalSmallLedgerRepository(container: container).create(name: "日本旅行", countsInMonth: false)
        _ = try record("10", ledgerID: nil, accountID: accountID, in: container)
        var executor = VoiceToolExecutor(
            container: container, locale: Locale(identifier: "zh-Hans"), calendar: Calendar(identifier: .gregorian),
            currencyCode: "CNY", now: { savedAt }
        )
        executor.ledger = VoiceLedgerTarget(id: ledgerID, name: "日本旅行", isMentioned: true, answersForMonth: true)
        let created = executor.execute(.createTransaction(id: "c1", input: VoiceCreateTransactionInput(
            type: .expense, amount: "62", accountId: accountID.uuidString, categoryId: "dining",
            date: "2026-12-20", note: "拉面", inferredFields: []
        )))
        guard case let .created(idText) = created.result.output, let id = UUID(uuidString: idText) else {
            Issue.record("应记上一笔")
            return
        }
        #expect(try ledgerIDs(ledgerID, in: container) == [id])
        let all = VoiceTransactionFilter(dateFrom: "2026-12-01", dateTo: "2026-12-31")
        #expect(executor.summarize(VoiceSummarizeTransactionsInput(filter: all))
            == .summary(count: 1, expenseTotal: "10", incomeTotal: "0"))
        #expect(executor.queryInsight(for: all)?.title.contains("日本旅行") == false)
    }

    @Test("刚打开时选今天起的一周，跨月、跨年都对；日子写得出来")
    func defaultDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 23)))
        #expect(SmallLedgerDefaultDays.initialRange(from: date, calendar: calendar) == 20261229...20270104)
        let locale = Locale(identifier: "zh-Hans")
        #expect(SmallLedgerDefaultDays.text(20270103...20270110, calendar: calendar, locale: locale) == "1月3日 – 1月10日")
        #expect(SmallLedgerDefaultDays.text(20270103...20270103, calendar: calendar, locale: locale) == "1月3日")
        let period = SmallLedgerShelf.DefaultPeriod(
            ledger: .init(id: UUID(), name: "日本旅行"), startDay: 20270103, endDay: 20270110
        )
        #expect(SmallLedgerDefaultDays.status(of: period, today: 20270101, calendar: calendar, locale: locale) == "1月3日开始")
        #expect(SmallLedgerDefaultDays.status(of: period, today: 20270105, calendar: calendar, locale: locale) == "到 1月10日")
        #expect(SmallLedgerDefaultDays.line(for: period, today: 20270105, calendar: calendar, locale: locale) == "默认记到日本旅行，到 1月10日")
    }

    // MARK: - 备份、同步、清空

    @Test("同步内容往返不变；流水的同步内容里没有账本，换账本不算改流水")
    func payloads() throws {
        let ledger = SmallLedger(name: "日本旅行", countsInMonth: true, createdAt: savedAt, updatedAt: savedAt)
        let record = try #require(try SyncPayloadCoder.record(for: ledger))
        #expect(record.entityType.rawValue == "small_ledger")
        let restored = try BackupFileEncoding.makeDecoder().decode(BackupSmallLedger.self, from: record.payload).validatedLedger()
        #expect(restored.id == ledger.id && restored.name == "日本旅行" && restored.countsInMonth)

        let link = SmallLedgerLink(id: UUID(), smallLedgerID: ledger.id)
        let linkRecord = try #require(try SyncPayloadCoder.record(for: link))
        #expect(linkRecord.entityType.rawValue == "small_ledger_link")
        #expect(linkRecord.recordID == link.id)

        let transaction = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: UUID(), categoryKey: "dining", amount: 1, currencyCode: "CNY", transactionDay: day
        )
        let before = try #require(try SyncPayloadCoder.record(for: transaction)).payloadHash
        transaction.smallLedgerID = ledger.id
        transaction.isKeptApart = true
        #expect(try SyncPayloadCoder.record(for: transaction)?.payloadHash == before)
        #expect(SyncEngine.currentSchemaVersion >= 5)
    }

    @Test("归属比流水、小账本先到也对得上；小账本在别处删了，流水回到日常")
    func syncArrivesInAnyOrder() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(in: container)
        let entry = try record("30", ledgerID: nil, accountID: accountID, in: container)
        let ledger = SmallLedger(name: "日本旅行", countsInMonth: false, createdAt: savedAt, updatedAt: savedAt)
        let store = SyncStore(container: container)

        try store.applyIncremental([
            remote(.smallLedgerLink, id: entry, dto: BackupSmallLedgerLink(SmallLedgerLink(id: entry, smallLedgerID: ledger.id)), version: 1),
        ])
        #expect(try monthlyIDs(in: container) == [entry])
        try store.applyIncremental([remote(.smallLedger, id: ledger.id, dto: BackupSmallLedger(ledger), version: 2)])
        #expect(try monthlyIDs(in: container).isEmpty)
        #expect(try ledgerIDs(ledger.id, in: container) == [entry])

        ledger.countsInMonth = true
        try store.applyIncremental([remote(.smallLedger, id: ledger.id, dto: BackupSmallLedger(ledger), version: 3)])
        #expect(try monthlyIDs(in: container) == [entry])

        try store.applyIncremental([
            SyncRemoteRecord(
                entityTypeRawValue: SyncEntityType.smallLedger.rawValue, recordID: ledger.id,
                modifiedAt: savedAt.addingTimeInterval(4), isDeleted: true, payload: nil, serverVersion: 4
            ),
        ])
        #expect(try ModelContext(container).transaction(id: entry)?.smallLedgerID == nil)
    }

    @Test("备份再恢复：小账本、归属和单独算都还在；对不上的归属丢掉，不影响恢复")
    func backupRoundTrip() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(in: container)
        let ledgerID = try LocalSmallLedgerRepository(container: container)
            .create(name: "日本旅行", countsInMonth: false, now: savedAt)
        let entry = try record("30", ledgerID: ledgerID, accountID: accountID, in: container)
        let context = ModelContext(container)
        let ledger = try #require(try context.smallLedger(id: ledgerID))
        let backup = BackupFile(
            exportedAt: savedAt, appVersion: "1", appBuild: "1",
            accounts: try context.fetch(FetchDescriptor<Account>()).map(BackupAccount.init),
            transactions: try context.fetch(FetchDescriptor<AccountTransaction>()).map(BackupTransaction.init),
            bookkeepingPreference: nil,
            smallLedgers: [BackupSmallLedger(ledger)],
            smallLedgerLinks: [
                BackupSmallLedgerLink(SmallLedgerLink(id: entry, smallLedgerID: ledgerID)),
                BackupSmallLedgerLink(SmallLedgerLink(id: UUID(), smallLedgerID: ledgerID)),
            ]
        )
        let decoded = try BackupFileEncoding.decode(BackupFileEncoding.makeEncoder().encode(backup))
        #expect(decoded == backup)

        let target = try AccountDataContainer.inMemory().modelContainer
        let suite = "small-ledger.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = BackupImportService(container: target, defaults: defaults)
        try service.restore(BackupImportPlan(backup: decoded, replacesExistingData: false))
        #expect(try ledgerIDs(ledgerID, in: target) == [entry])
        #expect(try monthlyIDs(in: target).isEmpty)
        #expect(try ModelContext(target).fetchCount(FetchDescriptor<SmallLedgerLink>()) == 1)

        #expect(try LocalDataResetService(container: target, defaults: defaults).hasData())
        try LocalDataResetService(container: target, defaults: defaults).eraseAll()
        #expect(try ModelContext(target).fetchCount(FetchDescriptor<SmallLedger>()) == 0)
        #expect(try ModelContext(target).fetchCount(FetchDescriptor<SmallLedgerLink>()) == 0)
    }

    // MARK: - 界面上的计算

    @Test("「算进日常」里的本月支出：这本单独一份，别的单独算的都不算")
    func monthExpenseSplits() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let accountID = try makeAccount(in: container)
        let repository = LocalSmallLedgerRepository(container: container)
        let trip = try repository.create(name: "旅行", countsInMonth: false)
        let home = try repository.create(name: "装修", countsInMonth: false)
        _ = try record("10", ledgerID: nil, accountID: accountID, in: container)
        _ = try record("20", ledgerID: trip, accountID: accountID, in: container)
        _ = try record("40", ledgerID: home, accountID: accountID, in: container)
        let entries = try ModelContext(container).fetch(
            AccountTransaction.bookkeepingEntriesDescriptor(includesKeptApart: true)
        )
        let expense = SmallLedgerMonthExpense(entries: entries, ledgerID: trip)
        #expect(expense.base == 10)
        #expect(expense.ledger == 20)
        #expect(SmallLedgerShelfView.expenseTotals(of: entries) == [trip: 20, home: 40])
    }

    @Test("翻页方向：去后面的一本往前翻，去前面的一本和日常往回翻；刚建好的算最后，刚删掉的回日常也是往回翻")
    func turnDirection() {
        let first = UUID(), second = UUID(), third = UUID()
        let order = [first, second, third]
        #expect(SmallLedgerTurnDirection(from: nil, to: first, order: order) == .forward)
        #expect(SmallLedgerTurnDirection(from: first, to: third, order: order) == .forward)
        #expect(SmallLedgerTurnDirection(from: third, to: second, order: order) == .backward)
        #expect(SmallLedgerTurnDirection(from: third, to: nil, order: order) == .backward)
        #expect(SmallLedgerTurnDirection(from: second, to: UUID(), order: order) == .forward)
        #expect(SmallLedgerTurnDirection(from: UUID(), to: nil, order: order) == .backward)
    }

    @Test("中文书名竖着写，太长的末尾省略；混着字母数字的横着写")
    func coverLabel() {
        #expect(SmallLedgerCover.isVertical("日本旅行"))
        #expect(!SmallLedgerCover.isVertical("Japan 2027"))
        #expect(SmallLedgerCover.verticalCharacters(of: "日本旅行") == ["日", "本", "旅", "行"])
        #expect(SmallLedgerCover.verticalCharacters(of: "一二三四五六七").count == 6)
    }

    // MARK: - 辅助

    /// 建一个余额 100 的现金账户。
    private func makeAccount(in container: ModelContainer) throws -> UUID {
        let account = Account(
            id: UUID(), typeRawValue: AccountType.cash.rawValue, templateID: nil, name: "现金",
            note: nil, lastFourDigits: nil, balance: 100, currencyCode: "CNY",
            createdAt: savedAt, updatedAt: savedAt
        )
        let id = account.id
        let context = ModelContext(container)
        context.insert(account)
        try context.save()
        return id
    }

    /// 记一笔餐饮支出。
    private func record(_ amount: String, ledgerID: UUID?, accountID: UUID, in container: ModelContainer) throws -> UUID {
        let draft = DiningExpenseDraft(
            accountID: accountID, amountText: amount, transactionDay: day, smallLedgerID: ledgerID
        )
        try LocalExpenseRepository(container: container).save(draft, savedAt: savedAt)
        return draft.id
    }

    /// 每月收支口径下看得到的流水。
    private func monthlyIDs(in container: ModelContainer) throws -> Set<UUID> {
        Set(try ModelContext(container).fetch(
            AccountTransaction.bookkeepingEntriesDescriptor(from: 20_261_200, through: 20_261_299)
        ).map(\.id))
    }

    /// 全部收支。
    private func allIDs(in container: ModelContainer) throws -> Set<UUID> {
        Set(try ModelContext(container).fetch(
            AccountTransaction.bookkeepingEntriesDescriptor(includesKeptApart: true)
        ).map(\.id))
    }

    /// 一本小账本里的流水。
    private func ledgerIDs(_ id: UUID, in container: ModelContainer) throws -> Set<UUID> {
        Set(try ModelContext(container).fetch(AccountTransaction.smallLedgerEntriesDescriptor(id: id)).map(\.id))
    }

    /// 服务端上的一条记录。
    private func remote(_ type: SyncEntityType, id: UUID, dto: some Encodable, version: Int64) throws -> SyncRemoteRecord {
        SyncRemoteRecord(
            entityTypeRawValue: type.rawValue,
            recordID: id,
            modifiedAt: savedAt.addingTimeInterval(Double(version)),
            isDeleted: false,
            payload: try SyncJSONValue(payload: BackupFileEncoding.makeEncoder().encode(dto)),
            serverVersion: version
        )
    }
}
