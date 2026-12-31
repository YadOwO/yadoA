import Foundation
import OSLog
import SwiftData

/// 待推送的一条变更，以及取出时台账的版本，用于判断推送期间本地是否又被修改。
struct SyncPendingItem: Equatable {
    /// 台账唯一键。
    let key: String

    /// 取出时台账的 `revision`。
    let revision: Int

    /// 要推送的变更。
    let change: SyncChange
}

/// 一批待推送的变更。
struct SyncPendingBatch: Equatable {
    /// 本批变更，最多 `SyncContractLimits.maxPushChanges` 条。
    let items: [SyncPendingItem]

    /// 本次扫描到的、同步内容超过 `SyncContractLimits.maxPayloadBytes` 而不会上传的记录数。
    let oversizedCount: Int
}

/// 一轮全量拉取在逐页写入之间保留的进度：只记键、序号和推迟的删除，不留同步内容，内存不随记录数大幅增长。
///
/// 由 `SyncEngine` 在翻页时持有，逐页交给 `SyncStore.applyFullPullPage(_:progress:now:)`，
/// 翻完后交给 `SyncStore.finishFullPull(_:now:)`。
struct SyncFullPullProgress {
    /// 本轮出现过的记录及其最大序号，按台账唯一键索引；整轮结束时据此判断本地哪些已同步的记录云端已没有。
    fileprivate var latestVersions: [String: Int64] = [:]

    /// 推迟到整轮结束才应用的删除（墓碑），按台账唯一键索引；墓碑不带同步内容。
    fileprivate var deferredDeletions: [String: SyncRemoteRecord] = [:]

    /// 逐页写入累计的应用结果。
    fileprivate var outcome = SyncApplyOutcome()

    /// 创建一轮新的全量拉取进度。
    init() {}
}

/// 同步引擎的本地读写边界：读取待推送的台账，把服务端结果写入本地。
///
/// 和各仓库一样在主线程使用独立的 manual-save context：业务模型都隔离在主线程，
/// 改到后台 actor 需要整套模型层改为 nonisolated，代价过大。网络请求和 JSON 编解码已在 `SyncAPI` 中放到后台，
/// 这里只负责写入模型。为了让三五万条流水的账本也不卡主线程，每一步只读本批需要的数据：
/// 台账按本批的键读取，业务模型按类型批量预读，余额只重算本批改到的账户，币种只处理不一致的记录；
/// 全量拉取逐页写入并保存，不把整轮内容留在内存里。
///
/// 应用服务端数据时不登记台账（`tracksSyncChanges: false`），台账由 `SyncRecordApplier` 直接改为「已同步」；
/// 只有因远端删除分类而迁移本地流水时，才走一次正常登记的保存，让迁移被推送出去。
///
/// 一个账本一种币：每次应用完服务端数据后，本机全部账户和流水的币种都会统一成账本币种（只换符号、不换算金额），
/// 见 `normalizeLedgerCurrency()`。
@MainActor
final class SyncStore {
    /// 本地财务容器。
    private let container: ModelContainer

    /// 记录「全量拉取写到一半」标记的 UserDefaults。
    private let defaults: UserDefaults

    /// 取待推送台账时每页比一批多读的条数，吸收因内容过大或业务记录缺失而跳过的行；通常一页就能凑满一批。
    static let pendingFetchMargin = 50

    /// 全量拉取已逐页写入、但还没走到 `finishFullPull` 时为 true 的标记键。
    ///
    /// 逐页写入不重算余额、不统一币种；这期间被中断（失败或 App 被杀）时，已保存的余额和币种可能不对，
    /// 而记余额调整等操作会以缓存的余额为准。标记在第一页写入前设上、整轮结束后清除，
    /// 下次同步开始时由 `repairInterruptedFullPullIfNeeded()` 补算。
    static let fullPullPendingKey = "sync.fullPull.derivedStatePending"

    /// 创建本地读写边界。
    ///
    /// - Parameters:
    ///   - container: 应用或测试持有的本地财务容器。
    ///   - defaults: 记录全量拉取是否写到一半的 UserDefaults，和同步状态用同一个。
    init(container: ModelContainer, defaults: UserDefaults = .standard) {
        self.container = container
        self.defaults = defaults
    }

    /// 上一轮全量拉取写到一半被中断时，重算全部余额并统一币种，然后清除标记；没有标记时什么都不做。
    ///
    /// 只在中断后的第一次同步前执行一次全表重算，平时不读全表。
    ///
    /// - Throws: 读写本地数据失败时抛出底层错误，标记保留，下次再试。
    func repairInterruptedFullPullIfNeeded() throws {
        guard defaults.bool(forKey: Self.fullPullPendingKey) else { return }
        let context = container.makeManualSaveContext()
        try AccountBalanceRebuilder.rebuild(in: context)
        if context.hasChanges {
            try context.saveOrRollback(tracksSyncChanges: false)
        }
        try normalizeLedgerCurrency()
        try refreshSmallLedgerCaches()
        defaults.removeObject(forKey: Self.fullPullPendingKey)
    }

    /// 取出一批待推送的变更：还没被服务端确认的台账，按裁决时钟从早到晚（同一时间按唯一键）。
    ///
    /// 删除账户排在其他全部变更之后：彻底删除账户时，它的流水在同一次保存里改记到了别处，
    /// 其他设备要先收到这些流水的变化，再收到账户的删除，否则会因为「账户还被流水引用」把账户恢复回来。
    /// 同步内容过大的记录跳过并计数；台账存在但业务记录已不在的（不应出现）跳过并记日志。
    /// 台账按页读取，每页 `limit + pendingFetchMargin` 条，被跳过的行太多、凑不满一批时再读下一页，
    /// 不会为了取一批而读出并排序全部待上传的台账。
    ///
    /// - Parameter limit: 本批最多条数。
    /// - Returns: 一批变更；没有待推送的记录时为空。
    /// - Throws: 读取本地数据或编码同步内容失败时抛出底层错误。
    func pendingBatch(limit: Int = SyncContractLimits.maxPushChanges) throws -> SyncPendingBatch {
        let context = container.makeManualSaveContext()
        let models = SyncLocalModelIndex(context: context)
        let pageSize = max(limit, 0) + Self.pendingFetchMargin
        var items: [SyncPendingItem] = []
        var oversizedCount = 0
        let accountTypeRawValue = SyncEntityType.account.rawValue
        // 先取其他变更，取完了还没凑满一批，再取账户的删除
        var takesAccountDeletions = false
        var offset = 0
        while items.count < limit {
            let predicate: Predicate<SyncLedgerEntry>
            if takesAccountDeletions {
                predicate = #Predicate<SyncLedgerEntry> { entry in
                    entry.revision != entry.pushedRevision
                        && entry.isTombstone && entry.entityTypeRawValue == accountTypeRawValue
                }
            } else {
                predicate = #Predicate<SyncLedgerEntry> { entry in
                    entry.revision != entry.pushedRevision
                        && (!entry.isTombstone || entry.entityTypeRawValue != accountTypeRawValue)
                }
            }
            var descriptor = FetchDescriptor<SyncLedgerEntry>(
                predicate: predicate,
                // 同一次保存登记的台账修改时间相同，再按唯一键排，分页读取的顺序才稳定
                sortBy: [SortDescriptor(\SyncLedgerEntry.modifiedAt), SortDescriptor(\SyncLedgerEntry.key)]
            )
            descriptor.fetchOffset = offset
            descriptor.fetchLimit = pageSize
            let entries = try context.fetch(descriptor)
            try models.prefetch(entries.compactMap { entry in
                guard !entry.isTombstone, let entityType = entry.entityType else { return nil }
                return (entityType: entityType, recordID: entry.recordID)
            })
            for entry in entries {
                // 凑满一批就停，不必为后面的记录编码内容
                guard items.count < limit else { break }
                guard let entityType = entry.entityType else { continue }
                let change: SyncChange
                if entry.isTombstone {
                    change = .deletion(entityType: entityType, recordID: entry.recordID, modifiedAt: entry.modifiedAt)
                } else {
                    guard let model = try models.model(entityType, id: entry.recordID),
                          let record = try SyncPayloadCoder.record(for: model)
                    else {
                        SyncRecordApplier.logger.error("台账对应的业务记录不存在：\(entry.key, privacy: .public)")
                        continue
                    }
                    guard record.payload.count <= SyncContractLimits.maxPayloadBytes else {
                        oversizedCount += 1
                        continue
                    }
                    change = try .upsert(
                        entityType: entityType,
                        recordID: entry.recordID,
                        modifiedAt: entry.modifiedAt,
                        payload: record.payload
                    )
                }
                items.append(SyncPendingItem(key: entry.key, revision: entry.revision, change: change))
            }
            if entries.count == pageSize {
                offset += pageSize
                continue
            }
            // 不满一页说明这一类已经读到最后
            guard !takesAccountDeletions else { break }
            takesAccountDeletions = true
            offset = 0
        }
        return SyncPendingBatch(items: items, oversizedCount: oversizedCount)
    }

    /// 写入推送结果。
    ///
    /// - applied：记下服务端确认的版本和钳制后的裁决时钟；已上传的删除不再需要，移除台账；
    /// - stale：本地版本作废，用服务端带回的当前版本覆盖本地；
    /// - 推送期间本地又改过的（`revision` 变了）：只记下已确认的版本，新修改保持待上传，不被覆盖。
    ///
    /// - Parameters:
    ///   - batch: 推送的那一批。
    ///   - response: 服务端响应，`results` 与 `batch.items` 一一对应。
    ///   - now: 重新登记时使用的时间。
    /// - Returns: 应用 stale 版本的结果。
    /// - Throws: 结果条数与请求不一致时抛出 `SyncAPIError.invalidContract`；读写本地数据失败时抛出底层错误。
    @discardableResult
    func applyPushResults(
        _ batch: SyncPendingBatch,
        response: SyncPushResponse,
        now: Date = .now
    ) throws -> SyncApplyOutcome {
        guard response.results.count == batch.items.count else { throw SyncAPIError.invalidContract }
        let context = container.makeManualSaveContext()
        // 只读这批推送和服务端带回版本对应的台账
        var keys = Set(batch.items.map(\.key))
        keys.formUnion(ledgerKeys(of: response.results.compactMap(\.current)))
        var ledger = try SyncLedgerEntry.entries(forKeys: keys, in: context)
        var staleRecords: [SyncRemoteRecord] = []

        for (item, result) in zip(batch.items, response.results) {
            guard let entry = ledger[item.key] else { continue }
            guard entry.revision == item.revision else {
                if result.status == .applied {
                    entry.pushedRevision = max(entry.pushedRevision, item.revision)
                }
                continue
            }
            switch result.status {
            case .applied:
                if entry.isTombstone {
                    ledger.removeValue(forKey: item.key)
                    context.delete(entry)
                } else {
                    entry.modifiedAt = result.modifiedAt
                    entry.pushedRevision = entry.revision
                }
            case .stale:
                // 先作废本地的待上传状态，下面应用服务端版本时才不会被「本地更新」规则挡住
                entry.pushedRevision = entry.revision
                if let current = result.current {
                    staleRecords.append(current)
                }
            }
        }

        let outcome = try SyncRecordApplier.apply(staleRecords, in: context, ledger: &ledger, now: now)
        try finish(outcome, in: context, now: now)
        return outcome
    }

    /// 应用一页增量拉取的变更。
    ///
    /// - Parameters:
    ///   - records: 按序号升序的变更。
    ///   - now: 重新登记时使用的时间。
    /// - Returns: 应用结果。
    /// - Throws: 读写本地数据失败时抛出底层错误。
    @discardableResult
    func applyIncremental(_ records: [SyncRemoteRecord], now: Date = .now) throws -> SyncApplyOutcome {
        let context = container.makeManualSaveContext()
        var ledger = try SyncLedgerEntry.entries(forKeys: ledgerKeys(of: records), in: context)
        let outcome = try SyncRecordApplier.apply(records, in: context, ledger: &ledger, now: now)
        try finish(outcome, in: context, now: now)
        return outcome
    }

    /// 用一整轮全量拉取的结果替换本地已同步的数据（KTD10）。
    ///
    /// 等同于把整轮结果当作一页交给 `applyFullPullPage(_:progress:now:)`，再 `finishFullPull(_:now:)`；规则见这两个方法。
    ///
    /// - Parameters:
    ///   - records: 整轮所有页的变更，必须是完整的一轮；整轮为空表示云端没有任何记录。
    ///   - now: 重新登记时使用的时间。
    /// - Returns: 应用结果。
    /// - Throws: 读写本地数据失败时抛出底层错误。
    @discardableResult
    func replaceAll(with records: [SyncRemoteRecord], now: Date = .now) throws -> SyncApplyOutcome {
        var progress = SyncFullPullProgress()
        try applyFullPullPage(records, progress: &progress, now: now)
        return try finishFullPull(progress, now: now)
    }

    /// 写入全量拉取的一页：新增和修改按增量规则应用并立即保存，删除先记下、整轮结束再应用。
    ///
    /// 逐页保存让全量同步的内存只和一页有关；结果与「翻完所有页、合并后一次性应用」一致：
    /// - 同一条记录在本轮出现多次（翻页期间其他设备又改了它）时，只认序号最大的版本，序号更小的直接忽略；
    /// - 删除推迟到 `finishFullPull(_:now:)`，那时整轮的新增和修改都已写入，
    ///   判断「账户是否仍被流水引用」与一次性应用时看到的一样；后来又被新版本取代的删除会被撤下；
    /// - 余额、币种归一和分类迁移都留到整轮结束统一处理，这里不做。
    ///
    /// 不推进同步进度：中途失败或 App 被杀时进度仍为 0，下次重新全量拉取，已写入的记录按「本机已是这个版本」跳过，
    /// 云端已没有的本地记录也只在整轮结束时才删除。
    ///
    /// - Parameters:
    ///   - records: 本页的变更，按序号升序。
    ///   - progress: 本轮的进度，会累计本页的键、序号、推迟的删除和应用结果。
    ///   - now: 重新登记时使用的时间。
    /// - Throws: 读写本地数据失败时抛出底层错误。
    func applyFullPullPage(
        _ records: [SyncRemoteRecord],
        progress: inout SyncFullPullProgress,
        now: Date = .now
    ) throws {
        var upserts: [SyncRemoteRecord] = []
        for record in records {
            guard let entityType = record.entityType else {
                // 新版本服务端的类型，本版本不认识；升级后由同步格式版本触发全量同步补回
                progress.outcome.skippedCount += 1
                continue
            }
            let key = SyncLedgerEntry.key(entityType: entityType, recordID: record.recordID)
            if let seen = progress.latestVersions[key], seen >= record.serverVersion { continue }
            progress.latestVersions[key] = record.serverVersion
            if record.isDeleted {
                progress.deferredDeletions[key] = record
            } else {
                progress.deferredDeletions.removeValue(forKey: key)
                upserts.append(record)
            }
        }
        guard !upserts.isEmpty else { return }
        // 先设标记再写入：写入后到整轮结束之间被中断，下次同步前补算余额和币种
        defaults.set(true, forKey: Self.fullPullPendingKey)
        try autoreleasepool {
            let context = container.makeManualSaveContext()
            var ledger = try SyncLedgerEntry.entries(forKeys: ledgerKeys(of: upserts), in: context)
            let outcome = try SyncRecordApplier.apply(upserts, in: context, ledger: &ledger, now: now)
            progress.outcome.merge(outcome)
            if context.hasChanges {
                try context.saveOrRollback(tracksSyncChanges: false)
            }
        }
    }

    /// 结束一轮全量拉取：应用推迟的删除，删除云端已没有的本地记录，再重算全部余额、统一币种、迁移分类。
    ///
    /// - 推迟的删除按增量规则应用（本地有更新的待上传版本时保留本地；仍被流水引用的账户保留并重新上传）；
    /// - 本地已同步过（`pushedRevision > 0`）、但整轮结果里没有的记录在本地删除，即使有待上传的修改也删除：
    ///   它们在云端已被删除，只是墓碑已被清理；
    /// - 从未上传过的记录保留，之后推送；
    /// - 逐页写入时没有重算余额，这里按全部流水重算一次。
    ///
    /// - Parameters:
    ///   - progress: 翻完所有页后的进度，必须是完整的一轮。
    ///   - now: 重新登记时使用的时间。
    /// - Returns: 整轮的应用结果。
    /// - Throws: 读写本地数据失败时抛出底层错误。
    @discardableResult
    func finishFullPull(_ progress: SyncFullPullProgress, now: Date = .now) throws -> SyncApplyOutcome {
        let absentKeys = try absentSyncedKeys(seen: progress.latestVersions)
        let context = container.makeManualSaveContext()
        var ledger = try SyncLedgerEntry.entries(
            forKeys: absentKeys.union(progress.deferredDeletions.keys),
            in: context
        )
        var outcome = progress.outcome
        outcome.merge(
            try SyncRecordApplier.apply(Array(progress.deferredDeletions.values), in: context, ledger: &ledger, now: now)
        )

        let absent = ledger.values
            .filter { $0.pushedRevision > 0 && progress.latestVersions[$0.key] == nil }
            .compactMap { entry in entry.entityType.map { (entityType: $0, recordID: entry.recordID) } }
            // 账户放在最后删除，判断引用时已看到流水的删除
            .sorted { SyncRecordApplier.applyPhase($0.entityType, isDeleted: true) < SyncRecordApplier.applyPhase($1.entityType, isDeleted: true) }
        let models = SyncLocalModelIndex(context: context)
        try models.prefetch(absent)
        for record in absent {
            try SyncRecordApplier.removeLocal(
                entityType: record.entityType,
                recordID: record.recordID,
                in: context,
                ledger: &ledger,
                now: now,
                outcome: &outcome,
                models: models
            )
        }
        try finish(outcome, rebuildingAllBalances: true, in: context, now: now)
        defaults.removeObject(forKey: Self.fullPullPendingKey)
        return outcome
    }

    // MARK: - 绑定生命周期

    /// 清空同步台账；解除绑定时使用，业务数据不动。之后的修改按未绑定规则重新登记。
    ///
    /// - Throws: 读取或保存失败时抛出底层错误。
    func clearLedger() throws {
        let context = container.makeManualSaveContext()
        try context.fetch(FetchDescriptor<SyncLedgerEntry>()).forEach(context.delete)
        try context.saveOrRollback(tracksSyncChanges: false)
    }

    /// 把本机全部记录标记为待上传：开启同步、或云端被其他设备重置后重新上传本机数据时使用。
    ///
    /// - 已有台账：全部改为待上传，并视为「从未同步过」（`pushedRevision = 0`），全量同步时不会因云端没有而被删除；
    ///   墓碑直接移除，云端没有这些记录，不必再上传删除；
    /// - 没有台账的记录（如解除绑定时台账被清空后一直没改过的记录）补登记，修改时间记为 `distantPast`：
    ///   这份本地副本可能早已过时，云端有同一条记录时以云端为准，云端没有时照常上传。
    ///
    /// - Returns: 补登记的记录数。
    /// - Throws: 读取、编码或保存失败时抛出底层错误。
    @discardableResult
    func markAllRecordsForUpload() throws -> Int {
        let context = container.makeManualSaveContext()
        var ledger = try loadLedger(in: context)
        for (key, entry) in ledger {
            if entry.isTombstone {
                ledger.removeValue(forKey: key)
                context.delete(entry)
            } else {
                entry.pushedRevision = 0
            }
        }

        var models: [any PersistentModel] = []
        models += try context.fetch(FetchDescriptor<Account>()) as [any PersistentModel]
        models += try context.fetch(FetchDescriptor<AccountTransaction>()) as [any PersistentModel]
        models += try context.fetch(FetchDescriptor<BookkeepingCategory>()) as [any PersistentModel]
        models += try context.fetch(FetchDescriptor<BookkeepingPreference>()) as [any PersistentModel]
        models += try context.fetch(FetchDescriptor<RecurringRule>()) as [any PersistentModel]
        models += try context.fetch(FetchDescriptor<UserSubscription>()) as [any PersistentModel]
        models += try context.fetch(FetchDescriptor<SpendingBudget>()) as [any PersistentModel]
        models += try context.fetch(FetchDescriptor<SmallLedger>()) as [any PersistentModel]
        models += try context.fetch(FetchDescriptor<SmallLedgerLink>()) as [any PersistentModel]
        var registeredCount = 0
        for model in models {
            guard let record = try SyncPayloadCoder.record(for: model) else { continue }
            let key = SyncLedgerEntry.key(entityType: record.entityType, recordID: record.recordID)
            guard ledger[key] == nil else { continue }
            let entry = SyncLedgerEntry(
                entityType: record.entityType,
                recordID: record.recordID,
                modifiedAt: .distantPast,
                payloadHash: record.payloadHash
            )
            context.insert(entry)
            ledger[key] = entry
            registeredCount += 1
        }
        try context.saveOrRollback(tracksSyncChanges: false)
        return registeredCount
    }

    // MARK: - 私有方法

    /// 重算余额并保存（不登记台账）；把币种与账本不一致的账户和流水统一成账本币种（不登记台账）；
    /// 再把引用已删除分类的流水迁走（登记台账，让迁移被推送）。
    ///
    /// 余额不同步，各端按期初余额和流水重算：只重算本批写入、删除改到的账户（`balanceAffectedAccountIDs`），
    /// 只确认了推送、没写入业务数据的一轮不重算；全量同步时重算全部账户。
    ///
    /// - Parameters:
    ///   - outcome: 本批的应用结果。
    ///   - rebuildingAllBalances: 是否重算全部账户的余额（全量同步结束时）。
    ///   - context: 写入本批数据的 context。
    ///   - now: 本次同步时间。
    private func finish(
        _ outcome: SyncApplyOutcome,
        rebuildingAllBalances: Bool = false,
        in context: ModelContext,
        now: Date
    ) throws {
        if rebuildingAllBalances {
            try AccountBalanceRebuilder.rebuild(in: context)
        } else if !outcome.balanceAffectedAccountIDs.isEmpty {
            try AccountBalanceRebuilder.rebuild(accountIDs: outcome.balanceAffectedAccountIDs, in: context)
        }
        if context.hasChanges {
            try context.saveOrRollback(tracksSyncChanges: false)
        }
        // 不管这批有没有改到数据都统一一次：上次统一失败、或升级前就混了币种的账本，也能在之后的同步里补上；必须在整批写入、删除都保存之后，见 normalizeLedgerCurrency()
        try normalizeLedgerCurrency()
        // 小账本、归属、流水可能分几批、按任意先后到达，每次都照现状对一遍；没用过多账本时只有几次空查询
        try refreshSmallLedgerCaches()
        guard !outcome.categoryMigrations.isEmpty else { return }
        try migrateTransactions(for: outcome.categoryMigrations)
    }

    /// 照已保存的小账本和归属，更新流水上的本机缓存；缓存不在同步内容里，不登记台账。
    ///
    /// - Throws: 读取或保存失败时抛出底层错误。
    private func refreshSmallLedgerCaches() throws {
        let context = container.makeManualSaveContext()
        try context.refreshSmallLedgerCaches()
        if context.hasChanges {
            try context.saveOrRollback(tracksSyncChanges: false)
        }
    }

    /// 把本机全部账户和流水的币种统一成当前账本币种。
    ///
    /// 一个账本一种币：另一台设备离线时用旧币种记的流水、旧版本客户端写入的人民币流水，
    /// 同步下来后币种可能和账本不一致，而首页、图表和账户余额都把金额当账本币种累加。
    /// 所以应用完服务端数据后，把不一致的记录改成账本币种，只换符号、不换算金额，
    /// 和 `LocalLedgerCurrencyRepository.change(to:)` 的语义一致。
    ///
    /// 这是纯本地的归一，不登记台账、也不推送：保存时 `tracksSyncChanges` 为 `false`，
    /// 否则会被当成本地修改，用当前时间推送后覆盖服务端和其他设备。
    /// 归一之后，台账里的内容哈希也一并更新为归一后内容的哈希（只改哈希，不动修改时间、版本号和待上传状态）。
    /// 这样之后只改派生字段的保存（例如记一笔流水带来的余额变化）不会被当成对账户的修改，
    /// 也就不会用当前时间推送，去覆盖其他设备上更新的资料。
    /// 服务端仍保留旧币种，每台设备收到后各自归一，用户下一次真正修改这条记录时才推送归一后的版本。
    ///
    /// 必须在整批记录写入并保存、全量同步结束时（`finishFullPull`）的本地删除也完成之后再调用，不能放进逐条应用或全量同步的逐页写入里：
    /// 一批记录按序号排序，另一台设备换币种产生的账户和流水可能先后到达，逐条按「当时的」账本币种归一，
    /// 会把先到的新币种流水误改回旧币种；全量同步删除记录后，最早的账户也可能变化，账本币种随之变化。
    /// 余额与币种无关，不需要再重算。
    ///
    /// 每轮都会执行，所以只按条件读出币种不一致的账户和流水，再只读它们的台账；通常一条也没有，不读台账。
    ///
    /// - Throws: 读取或保存失败时抛出底层错误。
    private func normalizeLedgerCurrency() throws {
        // 用新的 context 读取已保存的数据，不依赖未保存的新增是否出现在查询结果里
        let context = container.makeManualSaveContext()
        let code = try BookkeepingCurrency.current(in: context)
        let accounts = try context.fetch(
            FetchDescriptor<Account>(predicate: #Predicate<Account> { account in account.currencyCode != code })
        )
        let transactions = try context.fetch(
            FetchDescriptor<AccountTransaction>(
                predicate: #Predicate<AccountTransaction> { transaction in transaction.currencyCode != code }
            )
        )
        guard !accounts.isEmpty || !transactions.isEmpty else { return }
        var keys = Set(accounts.map { SyncLedgerEntry.key(entityType: .account, recordID: $0.id) })
        keys.formUnion(transactions.map { SyncLedgerEntry.key(entityType: .transaction, recordID: $0.id) })
        let ledger = try SyncLedgerEntry.entries(forKeys: keys, in: context)
        for account in accounts where account.currencyCode != code {
            account.currencyCode = code
            // 只同步内容哈希：已登记且未删除的才更新，没登记过的和墓碑不动
            let key = SyncLedgerEntry.key(entityType: .account, recordID: account.id)
            if let entry = ledger[key], !entry.isTombstone,
               let record = try SyncPayloadCoder.record(for: account) {
                entry.payloadHash = record.payloadHash
            }
        }
        for transaction in transactions where transaction.currencyCode != code {
            transaction.currencyCode = code
            let key = SyncLedgerEntry.key(entityType: .transaction, recordID: transaction.id)
            if let entry = ledger[key], !entry.isTombstone,
               let record = try SyncPayloadCoder.record(for: transaction) {
                entry.payloadHash = record.payloadHash
            }
        }
        if context.hasChanges {
            try context.saveOrRollback(tracksSyncChanges: false)
        }
    }

    /// 把本地仍引用已删除分类的流水迁到删除时指定的分类；对方选择「随分类删除流水」或目标已不可用时迁到「其他」，
    /// 不删除本机独有的流水。迁移按普通修改登记，之后推送。
    ///
    /// 只迁移本地分类此刻仍是这次删除（仍为墓碑、迁移目标相同）的：全量同步逐页写入时，
    /// 先到的删除可能已被同一轮里更新的版本取代，和一次性应用整轮结果时一样不该再迁移。
    /// 增量同步时分类刚按这次删除写入，这一检查总是成立。只读出引用该分类的流水，不读整张流水表。
    private func migrateTransactions(for migrations: Set<SyncCategoryMigration>) throws {
        let context = container.makeManualSaveContext()
        let categories = try context.fetch(FetchDescriptor<BookkeepingCategory>())
        for migration in migrations {
            let directionRawValue = migration.direction.rawValue
            let isStillDeleted = categories.contains { row in
                row.directionRawValue == directionRawValue
                    && row.key == migration.key
                    && row.isTombstoned
                    && row.replacementKey == migration.replacementKey
            }
            guard isStillDeleted else { continue }
            let isAvailable: (String) -> Bool = { key in
                // 预置分类即使还没有存储行也可用；有存储行时不能是墓碑
                let row = categories.first { $0.directionRawValue == directionRawValue && $0.key == key }
                if let row { return !row.isTombstoned }
                return BookkeepingCategoryKey.preset(direction: migration.direction, key: key) != nil
            }
            let target = migration.replacementKey.flatMap { isAvailable($0) ? $0 : nil } ?? BookkeepingCategoryKey.other
            let typeRawValue = switch migration.direction {
            case .expense: AccountTransactionType.expense.rawValue
            case .income: AccountTransactionType.income.rawValue
            }
            let categoryKey = migration.key
            // 库里命中的流水，再补上本 context 里已改过的（多个迁移首尾相接时，前一个迁移刚改的流水还没保存）
            let candidates = try context.fetch(
                FetchDescriptor<AccountTransaction>(
                    predicate: #Predicate<AccountTransaction> { transaction in
                        transaction.typeRawValue == typeRawValue && transaction.categoryRawValue == categoryKey
                    }
                )
            ) + context.changedModelsArray.compactMap { $0 as? AccountTransaction }
            for transaction in candidates
            where transaction.typeRawValue == typeRawValue && transaction.categoryRawValue == migration.key {
                transaction.categoryRawValue = target
            }
            try context.migrateRecurringRules(categoryKey: migration.key, direction: migration.direction, to: target)
        }
        if context.hasChanges {
            try context.saveOrRollback()
        }
    }

    /// 读取全部台账，按唯一键索引；只给确实要看全部台账的操作用（如把全部记录标记为待上传）。
    private func loadLedger(in context: ModelContext) throws -> [String: SyncLedgerEntry] {
        Dictionary(
            try context.fetch(FetchDescriptor<SyncLedgerEntry>()).map { ($0.key, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// 一批服务端记录对应的台账唯一键；类型不认识的记录没有台账，跳过。
    private func ledgerKeys(of records: [SyncRemoteRecord]) -> Set<String> {
        Set(records.compactMap { record in
            record.entityType.map { SyncLedgerEntry.key(entityType: $0, recordID: record.recordID) }
        })
    }

    /// 本地已同步过（`pushedRevision > 0`）、但本轮全量拉取没出现的台账唯一键。
    ///
    /// 只取唯一键，在独立的 context 和自动释放池里读，读完即释放，不把整张台账留在内存里。
    ///
    /// - Parameter seen: 本轮出现过的记录，按台账唯一键索引。
    /// - Returns: 需要在本地删除的记录的台账唯一键。
    /// - Throws: 读取失败时抛出底层错误。
    private func absentSyncedKeys(seen: [String: Int64]) throws -> Set<String> {
        try autoreleasepool {
            let context = container.makeManualSaveContext()
            var descriptor = FetchDescriptor<SyncLedgerEntry>(
                predicate: #Predicate<SyncLedgerEntry> { entry in entry.pushedRevision > 0 }
            )
            descriptor.propertiesToFetch = [\.key]
            var keys: Set<String> = []
            for entry in try context.fetch(descriptor) where seen[entry.key] == nil {
                keys.insert(entry.key)
            }
            return keys
        }
    }
}
