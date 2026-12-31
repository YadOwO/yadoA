import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 翻页时不前移进度的服务端：每页都说还有下一页，`nextSince` 却停在原地。
actor StuckPagingSyncServer: SyncServing {
    /// 收到的拉取请求次数。
    private(set) var pullCount = 0

    func fetchState() async throws -> SyncServerState {
        SyncServerState(epoch: 0)
    }

    func push(_ request: SyncPushRequest) async throws -> SyncPushResponse {
        SyncPushResponse(results: [], resetRequired: false)
    }

    func pull(since: Int64, deviceID: UUID, epoch: Int, limit: Int?, fullPull: Bool) async throws -> SyncPullPage {
        pullCount += 1
        // 兜底：引擎没有停下时不让测试卡死
        guard pullCount < 50 else { return SyncPullPage(changes: [], nextSince: since, hasMore: false, resetRequired: false) }
        return SyncPullPage(changes: [], nextSince: since, hasMore: true, resetRequired: false)
    }

    func deleteAllData(epoch: Int) async throws -> SyncServerState {
        SyncServerState(epoch: epoch + 1)
    }
}

/// 同步本地读写边界的成本优化：只读本批需要的数据，但结果与读全表时一致。
@Suite("同步本地读写", .serialized)
@MainActor
struct SyncStoreTests {
    // MARK: - 余额只重算改到的账户

    @Test("只确认推送、没写入业务数据的一轮不重算余额：其他账户的余额缓存不被改动")
    func pushOnlyRoundDoesNotRebuildBalances() async throws {
        try await SyncTestEnvironment.run { environment in
            let device = try environment.makeDevice()
            let editedID = UUID()
            let untouchedID = UUID()
            try saveAccount(id: editedID, in: device.container)
            try saveAccount(id: untouchedID, in: device.container)
            await device.engine.synchronize()
            await device.engine.synchronize()

            // 余额缓存被改乱，且不登记台账：只有全表重算才会把它改回 100
            try setBalance(999, of: untouchedID, in: device.container)
            try LocalExpenseRepository(container: device.container).save(
                DiningExpenseDraft(accountID: editedID, amountText: "30", transactionDay: 20261020)
            )

            await device.engine.synchronize()
            await device.engine.synchronize()

            #expect(device.engine.status == .idle)
            let context = ModelContext(device.container)
            #expect(try context.account(id: editedID)?.balance == 70)
            #expect(try context.account(id: untouchedID)?.balance == 999)
        }
    }

    @Test("拉取到另一台设备的转账：转出和转入账户都重算，无关账户不动")
    func pulledTransferRebuildsBothAccounts() async throws {
        try await SyncTestEnvironment.run { environment in
            let deviceA = try environment.makeDevice()
            let deviceB = try environment.makeDevice()
            let fromID = UUID()
            let toID = UUID()
            let otherID = UUID()
            for id in [fromID, toID, otherID] {
                try saveAccount(id: id, in: deviceA.container)
            }
            await deviceA.engine.synchronize()
            await deviceB.engine.synchronize()
            try setBalance(999, of: otherID, in: deviceB.container)

            try LocalTransferRepository(container: deviceA.container).save(
                TransferDraft(fromAccountID: fromID, toAccountID: toID, amountText: "40", transactionDay: 20261020)
            )
            await deviceA.engine.synchronize()
            await deviceB.engine.synchronize()

            let context = ModelContext(deviceB.container)
            #expect(try context.account(id: fromID)?.balance == 60)
            #expect(try context.account(id: toID)?.balance == 140)
            #expect(try context.account(id: otherID)?.balance == 999)
        }
    }

    @Test("拉取到改了所属账户的流水：原账户和新账户都重算")
    func pulledTransactionMovedToAnotherAccountRebuildsOldAccount() async throws {
        try await SyncTestEnvironment.run { environment in
            let deviceA = try environment.makeDevice()
            let deviceB = try environment.makeDevice()
            let oldID = UUID()
            let newID = UUID()
            try saveAccount(id: oldID, in: deviceA.container)
            try saveAccount(id: newID, in: deviceA.container)
            let draft = DiningExpenseDraft(accountID: oldID, amountText: "30", transactionDay: 20261020)
            try LocalExpenseRepository(container: deviceA.container).save(draft)
            await deviceA.engine.synchronize()
            await deviceB.engine.synchronize()
            #expect(try ModelContext(deviceB.container).account(id: oldID)?.balance == 70)

            try LocalExpenseRepository(container: deviceA.container).update(
                DiningExpenseEditDraft(id: draft.id, accountID: newID, amountText: "30", transactionDay: 20261020)
            )
            await deviceA.engine.synchronize()
            await deviceB.engine.synchronize()

            let context = ModelContext(deviceB.container)
            #expect(try context.account(id: oldID)?.balance == 100)
            #expect(try context.account(id: newID)?.balance == 70)
        }
    }

    @Test("记了退款的流水同步到另一台设备；旧版本收下时丢掉的退款标注，升级后全量拉取补回来")
    func pulledRefundIsRestoredAfterUpgrade() async throws {
        try await SyncTestEnvironment.run { environment in
            let deviceA = try environment.makeDevice()
            let deviceB = try environment.makeDevice()
            let accountID = UUID()
            try saveAccount(id: accountID, in: deviceA.container)
            let draft = DiningExpenseDraft(accountID: accountID, amountText: "30", transactionDay: 20261020)
            try LocalExpenseRepository(container: deviceA.container).save(draft)
            try LocalExpenseRepository(container: deviceA.container).update(DiningExpenseEditDraft(
                id: draft.id, accountID: accountID, amountText: "30", transactionDay: 20261020, refundText: "10"
            ))
            await deviceA.engine.synchronize()
            await deviceB.engine.synchronize()
            let pulled = try #require(try ModelContext(deviceB.container).transaction(id: draft.id))
            #expect(pulled.amount == 20)
            #expect(pulled.refund?.amount == 10)
            #expect(try ModelContext(deviceB.container).account(id: accountID)?.balance == 80)

            // 模拟旧版本：本地没有退款标注（不登记台账），同步格式版本还是升级前的
            let context = deviceB.container.makeManualSaveContext()
            let stored = try #require(try context.transaction(id: draft.id))
            stored.refundedAmount = nil
            try context.saveOrRollback(tracksSyncChanges: false)
            deviceB.updateState { $0.syncSchemaVersion = SyncEngine.currentSchemaVersion - 1 }

            await deviceB.engine.synchronize()

            let restored = try #require(try ModelContext(deviceB.container).transaction(id: draft.id))
            #expect(restored.amount == 20)
            #expect(restored.refund?.amount == 10)
        }
    }

    @Test("拉取到流水的删除：它所属的账户重算")
    func pulledTransactionDeletionRebuildsAccount() async throws {
        try await SyncTestEnvironment.run { environment in
            let deviceA = try environment.makeDevice()
            let deviceB = try environment.makeDevice()
            let accountID = UUID()
            try saveAccount(id: accountID, in: deviceA.container)
            let draft = DiningExpenseDraft(accountID: accountID, amountText: "30", transactionDay: 20261020)
            try LocalExpenseRepository(container: deviceA.container).save(draft)
            await deviceA.engine.synchronize()
            await deviceB.engine.synchronize()
            #expect(try ModelContext(deviceB.container).account(id: accountID)?.balance == 70)

            try LocalExpenseRepository(container: deviceA.container).delete(id: draft.id)
            await deviceA.engine.synchronize()
            await deviceB.engine.synchronize()

            let context = ModelContext(deviceB.container)
            #expect(try context.transaction(id: draft.id) == nil)
            #expect(try context.account(id: accountID)?.balance == 100)
        }
    }

    // MARK: - 全量同步逐页写入

    @Test("本机已有数据时被要求全量同步（分多页）：按服务端版本覆盖，按全部流水重算余额，台账保持已同步")
    func fullPullOverExistingLocalDataAppliesServerVersions() async throws {
        try await SyncTestEnvironment.run { environment in
            let deviceA = try environment.makeDevice()
            let deviceB = try environment.makeDevice()
            let accountID = UUID()
            try saveAccount(id: accountID, in: deviceA.container)
            let expenses = LocalExpenseRepository(container: deviceA.container)
            let first = DiningExpenseDraft(accountID: accountID, amountText: "30", transactionDay: 20261020)
            let second = DiningExpenseDraft(accountID: accountID, amountText: "20", transactionDay: 20261021)
            try expenses.save(first)
            try expenses.save(second)
            await deviceA.engine.synchronize()
            await deviceB.engine.synchronize()
            await deviceB.engine.synchronize()
            #expect(try ModelContext(deviceB.container).account(id: accountID)?.balance == 50)

            // 另一台设备改了金额、又记一笔；本机进度随后落到清理边界之前，只能全量同步
            try expenses.update(
                DiningExpenseEditDraft(id: first.id, accountID: accountID, amountText: "35", transactionDay: 20261020)
            )
            let third = DiningExpenseDraft(accountID: accountID, amountText: "5", transactionDay: 20261022)
            try expenses.save(third)
            await deviceA.engine.synchronize()
            await environment.server.purge([])
            await environment.server.setPageLimit(2)
            let requestCount = await environment.server.pullSinces.count

            await deviceB.engine.synchronize()

            let sinces = await environment.server.pullSinces
            #expect(sinces.dropFirst(requestCount).contains(0))
            #expect(deviceB.engine.status == .idle)
            let context = ModelContext(deviceB.container)
            #expect(try context.transaction(id: first.id)?.amount == 35)
            #expect(try context.transaction(id: third.id)?.amount == 5)
            #expect(try context.account(id: accountID)?.balance == 40)
            let pending = try context.fetch(FetchDescriptor<SyncLedgerEntry>()).filter(\.hasPendingChanges)
            #expect(pending.isEmpty)
            let lastVersion = await environment.server.lastVersion
            #expect(deviceB.state.since == lastVersion)
        }
    }

    @Test("全量同步逐页写入：删除和云端已没有的记录留到整轮结束；被同一轮更新版本取代的删除不生效")
    func fullPullPagesDeferDeletionsUntilFinish() async throws {
        try await SyncTestEnvironment.run { environment in
            let device = try environment.makeDevice()
            let store = SyncStore(container: device.container)
            let keptID = UUID()
            let recreatedID = UUID()
            let referencedID = UUID()
            let absentID = UUID()
            let transactionID = UUID()
            let lateTransactionID = UUID()

            // 本机已同步过四个账户
            try store.applyIncremental([
                try accountRecord(keptID, name: "保留", version: 1),
                try accountRecord(recreatedID, name: "重建", version: 2),
                try accountRecord(referencedID, name: "被引用", version: 3),
                try accountRecord(absentID, name: "云端已没有", version: 4),
            ])

            var progress = SyncFullPullProgress()
            // 第一页：账户改名、一笔流水、两个账户的删除
            try store.applyFullPullPage(
                [
                    try accountRecord(keptID, name: "改名", version: 10),
                    try transactionRecord(transactionID, accountID: keptID, amount: "30", version: 11),
                    deletionRecord(.account, recreatedID, version: 12),
                    deletionRecord(.account, referencedID, version: 13),
                ],
                progress: &progress
            )
            let midway = ModelContext(device.container)
            #expect(try midway.account(id: keptID)?.name == "改名")
            #expect(try midway.transaction(id: transactionID) != nil)
            // 删除和清理都还没有发生
            #expect(try midway.account(id: recreatedID) != nil)
            #expect(try midway.account(id: referencedID) != nil)
            #expect(try midway.account(id: absentID) != nil)

            // 第二页：流水被删除、账户被重建，另有一笔流水引用了第一页里被删除的账户
            try store.applyFullPullPage(
                [
                    deletionRecord(.transaction, transactionID, version: 14),
                    try accountRecord(recreatedID, name: "重建后", version: 15),
                    try transactionRecord(lateTransactionID, accountID: referencedID, amount: "10", version: 16),
                ],
                progress: &progress
            )
            let outcome = try store.finishFullPull(progress)

            let context = ModelContext(device.container)
            #expect(try context.account(id: keptID)?.name == "改名")
            #expect(try context.transaction(id: transactionID) == nil)
            #expect(try context.account(id: keptID)?.balance == 100)
            #expect(try context.account(id: recreatedID)?.name == "重建后")
            // 和一次性应用整轮结果一样：删除时已看到后一页的流水，账户保留并重新上传
            #expect(try context.account(id: referencedID)?.balance == 90)
            #expect(outcome.resurrectedAccountIDs == [referencedID])
            #expect(try context.account(id: absentID) == nil)
            #expect(try ledgerEntry(.account, absentID, in: device.container) == nil)
        }
    }

    // MARK: - 待推送批次

    @Test("取待推送批次时跳过的超大记录比一页还多：继续往后读，结果与读出全部台账再挑选一致")
    func pendingBatchSkipsOversizedRowsAcrossPages() async throws {
        try await SyncTestEnvironment.run { environment in
            let device = try environment.makeDevice()
            let accountID = UUID()
            try saveAccount(id: accountID, in: device.container)

            // 一次保存插入一批超大流水：修改时间相同，靠唯一键排出稳定顺序
            let oversizedCount = SyncStore.pendingFetchMargin + 10
            let context = device.container.makeManualSaveContext()
            let longNote = String(repeating: "x", count: SyncContractLimits.maxPayloadBytes + 1024)
            for _ in 0 ..< oversizedCount {
                context.insert(try makeTransaction(accountID: accountID, amount: "1", note: longNote))
            }
            try context.saveOrRollback()
            let expenses = LocalExpenseRepository(container: device.container)
            for day in [20261020, 20261021, 20261022] {
                try expenses.save(DiningExpenseDraft(accountID: accountID, amountText: "5", transactionDay: day))
            }

            let store = SyncStore(container: device.container)
            let expected = try expectedPendingKeys(in: device.container)
            // 三笔普通流水排在超大流水之后；要凑到第一笔，必须读过全部超大流水，第一页（limit + 余量）读不到
            let limit = expected.count - 2
            #expect(limit > 0)
            let small = try store.pendingBatch(limit: limit)
            // 修改时间相同的行之间的先后由库决定，这里只比较集合；截断点落在修改时间各不相同的普通流水上，集合是确定的
            #expect(small.items.count == limit)
            #expect(Set(small.items.map(\.key)) == Set(expected.prefix(limit)))
            #expect(small.oversizedCount == oversizedCount)
            #expect(try isOrderedByModifiedAt(small.items.map(\.key), in: device.container))

            let all = try store.pendingBatch()
            #expect(all.items.count == expected.count)
            #expect(Set(all.items.map(\.key)) == Set(expected))
            #expect(all.oversizedCount == oversizedCount)
        }
    }

    // MARK: - 翻页契约

    @Test("增量拉取还有下一页却不前移进度：按契约不符停下，不无限请求")
    func incrementalPullStopsWhenCursorDoesNotAdvance() async throws {
        try await SyncTestEnvironment.run { environment in
            let device = try environment.makeDevice()
            device.updateState { state in
                state.since = 5
                state.syncSchemaVersion = SyncEngine.currentSchemaVersion
            }
            let server = StuckPagingSyncServer()
            let userID = environment.userID
            let engine = SyncEngine(container: device.container, api: server, defaults: device.defaults, currentUserID: { userID })

            await engine.synchronize()

            #expect(engine.status == .failed(.api(.invalidContract)))
            let pullCount = await server.pullCount
            #expect(pullCount == 1)
            #expect(device.state.since == 5)
        }
    }

    @Test("全量拉取还有下一页却不前移进度：按契约不符停下，进度仍为 0")
    func fullPullStopsWhenCursorDoesNotAdvance() async throws {
        try await SyncTestEnvironment.run { environment in
            let device = try environment.makeDevice()
            let server = StuckPagingSyncServer()
            let userID = environment.userID
            let engine = SyncEngine(container: device.container, api: server, defaults: device.defaults, currentUserID: { userID })

            await engine.synchronize()

            #expect(engine.status == .failed(.api(.invalidContract)))
            let pullCount = await server.pullCount
            #expect(pullCount == 1)
            #expect(device.state.since == 0)
        }
    }

    @Test("全量拉取写到一半被中断：下次同步前先重算全部余额并清除标记；没有标记时不重算")
    func interruptedFullPullRepairsBalancesBeforeNextSync() async throws {
        try await SyncTestEnvironment.run { environment in
            let device = try environment.makeDevice()
            let accountID = UUID()
            try saveAccount(id: accountID, in: device.container)
            let store = SyncStore(container: device.container, defaults: device.defaults)

            // 没有标记：余额缓存保持原样
            try setBalance(999, of: accountID, in: device.container)
            try store.repairInterruptedFullPullIfNeeded()
            #expect(try ModelContext(device.container).account(id: accountID)?.balance == 999)

            // 有标记（逐页写入后没走到整轮结束）：按期初余额和流水重算，并清除标记
            device.defaults.set(true, forKey: SyncStore.fullPullPendingKey)
            try store.repairInterruptedFullPullIfNeeded()
            #expect(try ModelContext(device.container).account(id: accountID)?.balance == 100)
            #expect(device.defaults.bool(forKey: SyncStore.fullPullPendingKey) == false)
        }
    }

    // MARK: - 内容哈希

    @Test("内容哈希是 64 位小写十六进制的 SHA-256")
    func payloadHashIsLowercaseHexSHA256() {
        #expect(SyncPayloadCoder.hash(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(SyncPayloadCoder.hash(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    // MARK: - 辅助

    /// 通过账户仓库保存一个期初余额为 100 的现金账户。
    private func saveAccount(id: UUID, in container: ModelContainer) throws {
        try LocalAccountRepository(container: container, defaults: LedgerTestDefaults.cny).save(
            AccountDraft(id: id, accountType: .cash, template: nil, name: "现金", amountText: "100"),
            locale: Locale(identifier: "en_US")
        )
    }

    /// 直接改写余额缓存，不登记台账。
    private func setBalance(_ balance: Decimal, of accountID: UUID, in container: ModelContainer) throws {
        let context = container.makeManualSaveContext()
        let account = try #require(try context.account(id: accountID))
        account.balance = balance
        try context.saveOrRollback(tracksSyncChanges: false)
    }

    /// 构造一笔人民币餐饮支出流水（未插入 context）。
    private func makeTransaction(accountID: UUID, amount: String, note: String?) throws -> AccountTransaction {
        try transactionDTO(id: UUID(), accountID: accountID, amount: amount, note: note).validatedTransaction()
    }

    /// 人民币餐饮支出的备份 DTO。
    private func transactionDTO(id: UUID, accountID: UUID, amount: String, note: String?) -> BackupTransaction {
        BackupTransaction(
            id: id,
            accountID: accountID,
            type: AccountTransactionType.expense.rawValue,
            category: ExpenseCategory.dining.rawValue,
            amount: amount,
            balanceBefore: nil,
            balanceAfter: nil,
            balanceDelta: nil,
            currencyCode: "CNY",
            transactionDay: 20261020,
            note: note,
            savedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    /// 服务端上的一个期初余额为 100 的人民币现金账户。
    private func accountRecord(_ id: UUID, name: String, version: Int64) throws -> SyncRemoteRecord {
        let dto = BackupAccount(
            id: id,
            type: AccountType.cash.rawValue,
            templateID: nil,
            name: name,
            note: nil,
            lastFourDigits: nil,
            balance: "100",
            openingBalance: "100",
            currencyCode: "CNY",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(version)),
            deactivatedAt: nil
        )
        return SyncRemoteRecord(
            entityTypeRawValue: SyncEntityType.account.rawValue,
            recordID: id,
            modifiedAt: modifiedAt(version),
            isDeleted: false,
            payload: try payload(dto),
            serverVersion: version
        )
    }

    /// 服务端上的一笔人民币餐饮支出。
    private func transactionRecord(_ id: UUID, accountID: UUID, amount: String, version: Int64) throws -> SyncRemoteRecord {
        SyncRemoteRecord(
            entityTypeRawValue: SyncEntityType.transaction.rawValue,
            recordID: id,
            modifiedAt: modifiedAt(version),
            isDeleted: false,
            payload: try payload(transactionDTO(id: id, accountID: accountID, amount: amount, note: nil)),
            serverVersion: version
        )
    }

    /// 服务端上的一条墓碑。
    private func deletionRecord(_ entityType: SyncEntityType, _ id: UUID, version: Int64) -> SyncRemoteRecord {
        SyncRemoteRecord(
            entityTypeRawValue: entityType.rawValue,
            recordID: id,
            modifiedAt: modifiedAt(version),
            isDeleted: true,
            payload: nil,
            serverVersion: version
        )
    }

    /// 随序号递增的服务端裁决时钟。
    private func modifiedAt(_ version: Int64) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + Double(version))
    }

    /// 把备份 DTO 编码为同步内容。
    private func payload(_ dto: some Encodable) throws -> SyncJSONValue {
        try SyncJSONValue(payload: BackupFileEncoding.makeEncoder().encode(dto))
    }

    /// 按「读出全部待上传台账、按修改时间排序、跳过超大记录」得出的期望结果；修改时间相同的按唯一键排，只作参考。
    private func expectedPendingKeys(in container: ModelContainer) throws -> [String] {
        let context = container.makeManualSaveContext()
        let entries = try context.fetch(FetchDescriptor<SyncLedgerEntry>())
            .filter(\.hasPendingChanges)
            .sorted { lhs, rhs in
                lhs.modifiedAt != rhs.modifiedAt ? lhs.modifiedAt < rhs.modifiedAt : lhs.key < rhs.key
            }
        var keys: [String] = []
        for entry in entries {
            guard !entry.isTombstone else {
                keys.append(entry.key)
                continue
            }
            guard let entityType = entry.entityType else { continue }
            var model: (any PersistentModel)?
            switch entityType {
            case .account:
                model = try context.account(id: entry.recordID)
            case .transaction:
                model = try context.transaction(id: entry.recordID)
            case .category:
                model = try SyncRecordApplier.category(id: entry.recordID, in: context)
            case .preference:
                model = try SyncRecordApplier.preference(id: entry.recordID, in: context)
            case .recurringRule:
                model = try context.recurringRule(id: entry.recordID)
            case .subscription:
                model = try context.userSubscription(id: entry.recordID)
            case .budget:
                model = try context.spendingBudget(id: entry.recordID)
            case .smallLedger:
                model = try context.smallLedger(id: entry.recordID)
            case .smallLedgerLink:
                model = try context.smallLedgerLink(id: entry.recordID)
            }
            guard let model, let record = try SyncPayloadCoder.record(for: model) else { continue }
            if record.payload.count <= SyncContractLimits.maxPayloadBytes {
                keys.append(entry.key)
            }
        }
        return keys
    }

    /// 一组台账是否按修改时间从早到晚排列。
    private func isOrderedByModifiedAt(_ keys: [String], in container: ModelContainer) throws -> Bool {
        let entries = try ModelContext(container).fetch(FetchDescriptor<SyncLedgerEntry>())
        let modifiedAt = Dictionary(entries.map { ($0.key, $0.modifiedAt) }, uniquingKeysWith: { first, _ in first })
        let dates = keys.compactMap { modifiedAt[$0] }
        return dates.count == keys.count && zip(dates, dates.dropFirst()).allSatisfy { $0 <= $1 }
    }

    /// 读取一条台账。
    private func ledgerEntry(
        _ entityType: SyncEntityType,
        _ recordID: UUID,
        in container: ModelContainer
    ) throws -> SyncLedgerEntry? {
        let key = SyncLedgerEntry.key(entityType: entityType, recordID: recordID)
        var descriptor = FetchDescriptor<SyncLedgerEntry>(
            predicate: #Predicate<SyncLedgerEntry> { entry in entry.key == key }
        )
        descriptor.fetchLimit = 1
        return try ModelContext(container).fetch(descriptor).first
    }
}
