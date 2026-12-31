import Foundation
import OSLog
import SwiftData

/// 应用一批服务端记录的结果，同步引擎据此决定后续动作并汇 报。
struct SyncApplyOutcome: Equatable {
    /// 写入或删除了本地数据的记录数。
    var appliedCount = 0

    /// 本地有更新的待上传版本、因而保留本地的记录数。
    var keptLocalCount = 0

    /// 内容校验失败或类型不认识、被跳过的记录数。
    var skippedCount = 0

    /// 远端已删除、但本地仍有流水引用而保留并重新登记上传的账户。
    var resurrectedAccountIDs: Set<UUID> = []

    /// 已删除的分类，需要把本地仍引用它的流水迁走。
    var categoryMigrations: Set<SyncCategoryMigration> = []

    /// 余额可能因本批写入或删除而变化的账户：写入的账户，以及写入、删除的流水在改动前后的所属账户和转入账户。
    ///
    /// 调用方只重算这些账户的余额；为空表示本批没有改到余额。
    var balanceAffectedAccountIDs: Set<UUID> = []

    /// 把另一批的结果累加进来；全量同步逐页应用时使用。
    ///
    /// - Parameter other: 另一批的应用结果。
    mutating func merge(_ other: SyncApplyOutcome) {
        appliedCount += other.appliedCount
        keptLocalCount += other.keptLocalCount
        skippedCount += other.skippedCount
        resurrectedAccountIDs.formUnion(other.resurrectedAccountIDs)
        categoryMigrations.formUnion(other.categoryMigrations)
        balanceAffectedAccountIDs.formUnion(other.balanceAffectedAccountIDs)
    }
}

/// 远端删除了一个分类后，本地流水的迁移目标。
struct SyncCategoryMigration: Hashable {
    /// 分类方向。
    let direction: BookkeepingEntryType

    /// 已删除的分类 key。
    let key: String

    /// 删除时指定的迁移目标；为 nil 表示对方「随分类删除流水」。
    let replacementKey: String?
}

/// 把服务端记录写入本地模型（KTD11），只修改 context，不保存。
///
/// 规则：
/// - 本地台账有待上传的修改且裁决时钟更新时，保留本地版本，等下一轮推送；
/// - 远端删除的账户若本地仍有流水引用，忽略这次删除，并按当前时间重新登记以便推送回去；
/// - 远端删除的分类，记下迁移需求，由调用方在单独一次「登记修改」的保存中迁移本地流水；
/// - 内容校验失败的记录跳过并记日志，不中断整批。
///
/// 应用时不调用 `SyncChangeTracker`：台账由这里直接改成「与服务端一致」。
enum SyncRecordApplier {
    /// 同步日志。
    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "yadoA", category: "Sync")

    /// 记录内容不合法，跳过。
    private struct InvalidRecord: Error {}

    /// 复用的同步内容解码器：全量同步时逐条创建解码器的开销很可观。
    private static let payloadDecoder = BackupFileEncoding.makeDecoder()

    /// 逐条应用时每多少条清一次自动释放池，控制全量同步时的内存峰值。
    private static let autoreleaseChunkSize = 200

    /// 应用一批记录。
    ///
    /// 同一条记录出现多次时只取序号最大的版本；先应用新增和修改，再应用删除，删除账户放在最后，
    /// 这样判断「账户是否仍被流水引用」时已经看到了本批全部流水的变化。
    ///
    /// - Parameters:
    ///   - records: 服务端记录。
    ///   - context: 调用方的 manual-save context。
    ///   - ledger: 台账，按唯一键索引；至少要包含本批记录对应的全部已有台账（缺了会被当成没有台账，重复插入），会同步增删。
    ///   - now: 重新登记时使用的时间。
    /// - Returns: 应用结果。
    /// - Throws: 读取本地数据或编码同步内容失败时抛出底层错误。
    static func apply(
        _ records: [SyncRemoteRecord],
        in context: ModelContext,
        ledger: inout [String: SyncLedgerEntry],
        now: Date
    ) throws -> SyncApplyOutcome {
        var outcome = SyncApplyOutcome()
        var latest: [String: (entityType: SyncEntityType, record: SyncRemoteRecord)] = [:]
        for record in records {
            guard let entityType = record.entityType else {
                // 新版本服务端的类型，本版本不认识；升级后由同步格式版本触发全量同步补回
                outcome.skippedCount += 1
                continue
            }
            let key = SyncLedgerEntry.key(entityType: entityType, recordID: record.recordID)
            if let existing = latest[key], existing.record.serverVersion >= record.serverVersion { continue }
            latest[key] = (entityType, record)
        }

        let ordered = latest.values.sorted { lhs, rhs in
            let lhsPhase = applyPhase(lhs.entityType, isDeleted: lhs.record.isDeleted)
            let rhsPhase = applyPhase(rhs.entityType, isDeleted: rhs.record.isDeleted)
            if lhsPhase != rhsPhase { return lhsPhase < rhsPhase }
            return lhs.record.serverVersion < rhs.record.serverVersion
        }

        // 本批要写入或删除的业务模型一次读出，之后按 UUID 直接取，不逐条查询；
        // 台账已表明不必应用的（多为自己推送后拉回的回声）不读。台账只在处理同一键时才会变，所以可以先判断
        let models = SyncLocalModelIndex(context: context)
        var identitiesToLoad: [(entityType: SyncEntityType, recordID: UUID)] = []
        for item in ordered {
            let key = SyncLedgerEntry.key(entityType: item.entityType, recordID: item.record.recordID)
            guard verdict(for: item.record, entry: ledger[key]) == .apply else { continue }
            identitiesToLoad.append((entityType: item.entityType, recordID: item.record.recordID))
        }
        try models.prefetch(identitiesToLoad)

        for start in stride(from: 0, to: ordered.count, by: autoreleaseChunkSize) {
            let chunk = ordered[start ..< min(start + autoreleaseChunkSize, ordered.count)]
            try autoreleasepool {
                for (entityType, record) in chunk {
                    try applyOne(
                        record,
                        entityType: entityType,
                        in: context,
                        models: models,
                        ledger: &ledger,
                        now: now,
                        outcome: &outcome
                    )
                }
            }
        }
        return outcome
    }

    /// 按台账判断一条服务端记录要不要应用。
    private enum LedgerVerdict {
        /// 应用：写入或删除本地记录。
        case apply

        /// 本地有更新的待上传版本，保留本地。
        case keepLocal

        /// 本机已是这个版本，不必重写。
        case alreadyCurrent
    }

    /// 按台账判断一条服务端记录要不要应用。
    ///
    /// - Parameters:
    ///   - record: 服务端记录。
    ///   - entry: 这条记录在本地的台账；没有时为 nil。
    /// - Returns: 应用、保留本地，或本机已是这个版本。
    private static func verdict(for record: SyncRemoteRecord, entry: SyncLedgerEntry?) -> LedgerVerdict {
        guard let entry else { return .apply }
        if entry.hasPendingChanges, entry.modifiedAt > record.modifiedAt {
            return .keepLocal
        }
        // 本机已是这个版本（通常是自己推送后拉回的回声）：服务端只接受严格更新的修改时间，
        // 同一条记录同一修改时间只对应一份内容，不必重写本地。
        // 带退款的例外：可能是还不认识退款的旧版本收下的，本地少了「已退」，再写一遍补上（内容一样时什么都不改）
        if !entry.hasPendingChanges, !entry.isTombstone, !record.isDeleted, entry.modifiedAt == record.modifiedAt,
           !record.carriesRefund {
            return .alreadyCurrent
        }
        return .apply
    }

    /// 按冲突规则应用一条记录（已确定是同一键里序号最大的版本）。
    private static func applyOne(
        _ record: SyncRemoteRecord,
        entityType: SyncEntityType,
        in context: ModelContext,
        models: SyncLocalModelIndex,
        ledger: inout [String: SyncLedgerEntry],
        now: Date,
        outcome: inout SyncApplyOutcome
    ) throws {
        let key = SyncLedgerEntry.key(entityType: entityType, recordID: record.recordID)
        switch verdict(for: record, entry: ledger[key]) {
        case .keepLocal:
            outcome.keptLocalCount += 1
            return
        case .alreadyCurrent:
            return
        case .apply:
            break
        }
        if record.isDeleted {
            try removeLocal(
                entityType: entityType,
                recordID: record.recordID,
                in: context,
                ledger: &ledger,
                now: now,
                outcome: &outcome,
                models: models
            )
            return
        }
        do {
            guard let payload = record.payload else { throw InvalidRecord() }
            let model = try upsert(
                entityType,
                recordID: record.recordID,
                payload: payload.jsonData(),
                in: context,
                models: models,
                affectedAccountIDs: &outcome.balanceAffectedAccountIDs
            )
            guard let encoded = try SyncPayloadCoder.record(for: model) else { throw InvalidRecord() }
            if let entry = ledger[key] {
                entry.markSynced(modifiedAt: record.modifiedAt, payloadHash: encoded.payloadHash)
            } else {
                let entry = SyncLedgerEntry.synced(
                    entityType: entityType,
                    recordID: record.recordID,
                    modifiedAt: record.modifiedAt,
                    payloadHash: encoded.payloadHash
                )
                context.insert(entry)
                ledger[key] = entry
            }
            if let category = model as? BookkeepingCategory,
               category.isTombstoned,
               let direction = category.direction {
                outcome.categoryMigrations.insert(
                    SyncCategoryMigration(direction: direction, key: category.key, replacementKey: category.replacementKey)
                )
            }
            outcome.appliedCount += 1
        } catch is InvalidRecord, is DecodingError, is AccountTransactionValidationError {
            logger.error("跳过不合法的同步记录：\(entityType.rawValue, privacy: .public) v\(record.serverVersion)")
            outcome.skippedCount += 1
        }
    }

    /// 删除一条本地记录及其台账；账户仍被流水引用时改为保留并重新登记上传。
    ///
    /// 用于应用远端墓碑，以及全量同步时删除云端已不存在的记录（此时即使本地有待上传的修改也删除）。
    ///
    /// - Parameters:
    ///   - entityType: 记录类型。
    ///   - recordID: 业务记录 UUID。
    ///   - context: 调用方的 manual-save context。
    ///   - ledger: 台账，至少包含这条记录的台账；会同步删除对应项。
    ///   - now: 保留账户时重新登记的时间。
    ///   - outcome: 累计的应用结果。
    ///   - models: 本批预先读出的业务模型；为 nil 时逐条查询。
    /// - Throws: 读取本地数据或编码同步内容失败时抛出底层错误。
    static func removeLocal(
        entityType: SyncEntityType,
        recordID: UUID,
        in context: ModelContext,
        ledger: inout [String: SyncLedgerEntry],
        now: Date,
        outcome: inout SyncApplyOutcome,
        models: SyncLocalModelIndex? = nil
    ) throws {
        let models = models ?? SyncLocalModelIndex(context: context)
        let key = SyncLedgerEntry.key(entityType: entityType, recordID: recordID)
        switch entityType {
        case .account:
            if let account = try models.account(id: recordID) {
                if try isReferenced(accountID: recordID, in: context) {
                    try reregister(account, entityType: .account, key: key, in: context, ledger: &ledger, now: now)
                    outcome.resurrectedAccountIDs.insert(recordID)
                    return
                }
                context.delete(account)
                models.didDelete(.account, id: recordID)
            }
        case .transaction:
            if let transaction = try models.transaction(id: recordID) {
                outcome.balanceAffectedAccountIDs.insert(transaction.accountID)
                if let counterpartAccountID = transaction.counterpartAccountID {
                    outcome.balanceAffectedAccountIDs.insert(counterpartAccountID)
                }
                context.delete(transaction)
                models.didDelete(.transaction, id: recordID)
            }
        case .category:
            if let row = try models.category(id: recordID) {
                context.delete(row)
                models.didDelete(.category, id: recordID)
            }
        case .preference:
            if let row = try preference(id: recordID, in: context) {
                context.delete(row)
            }
        case .recurringRule:
            if let rule = try models.recurringRule(id: recordID) {
                context.delete(rule)
                models.didDelete(.recurringRule, id: recordID)
            }
        case .subscription:
            if let subscription = try models.subscription(id: recordID) {
                context.delete(subscription)
                models.didDelete(.subscription, id: recordID)
            }
        case .budget:
            if let budget = try models.budget(id: recordID) {
                context.delete(budget)
                models.didDelete(.budget, id: recordID)
            }
        case .smallLedger:
            // 里面的流水由 `refreshSmallLedgerCaches` 统一放回日常
            if let ledger = try models.smallLedger(id: recordID) {
                context.delete(ledger)
                models.didDelete(.smallLedger, id: recordID)
            }
        case .smallLedgerLink:
            if let link = try models.smallLedgerLink(id: recordID) {
                context.delete(link)
                models.didDelete(.smallLedgerLink, id: recordID)
            }
        }
        if let entry = ledger.removeValue(forKey: key) {
            context.delete(entry)
        }
        outcome.appliedCount += 1
    }

    /// 应用顺序：0 新增和修改，1 删除流水、分类、偏好，2 删除账户。
    static func applyPhase(_ entityType: SyncEntityType, isDeleted: Bool) -> Int {
        guard isDeleted else { return 0 }
        return entityType == .account ? 2 : 1
    }

    // MARK: - 写入模型

    /// 按类型解码并校验同步内容，覆盖已有模型或插入新模型。
    ///
    /// - Parameters:
    ///   - affectedAccountIDs: 累计余额可能变化的账户；写入账户或流水时补上涉及的账户。
    /// - Returns: context 中对应的模型。
    /// - Throws: 内容不合法时抛出 `InvalidRecord`、`DecodingError` 或 `AccountTransactionValidationError`。
    private static func upsert(
        _ entityType: SyncEntityType,
        recordID: UUID,
        payload: Data,
        in context: ModelContext,
        models: SyncLocalModelIndex,
        affectedAccountIDs: inout Set<UUID>
    ) throws -> any PersistentModel {
        let decoder = payloadDecoder
        switch entityType {
        case .account:
            return try upsertAccount(
                decoder.decode(BackupAccount.self, from: payload),
                recordID: recordID,
                in: context,
                models: models,
                affectedAccountIDs: &affectedAccountIDs
            )
        case .transaction:
            return try upsertTransaction(
                decoder.decode(BackupTransaction.self, from: payload),
                recordID: recordID,
                in: context,
                models: models,
                affectedAccountIDs: &affectedAccountIDs
            )
        case .category:
            return try upsertCategory(
                decoder.decode(BackupCategory.self, from: payload),
                recordID: recordID,
                in: context,
                models: models
            )
        case .preference:
            return try upsertPreference(
                decoder.decode(BackupBookkeepingPreference.self, from: payload),
                recordID: recordID,
                in: context
            )
        case .recurringRule:
            return try upsertRecurringRule(
                decoder.decode(BackupRecurringRule.self, from: payload),
                recordID: recordID,
                in: context,
                models: models
            )
        case .subscription:
            return try upsertSubscription(
                decoder.decode(BackupSubscription.self, from: payload),
                recordID: recordID,
                in: context,
                models: models
            )
        case .budget:
            return try upsertBudget(
                decoder.decode(BackupBudget.self, from: payload),
                recordID: recordID,
                in: context,
                models: models
            )
        case .smallLedger:
            return try upsertSmallLedger(
                decoder.decode(BackupSmallLedger.self, from: payload),
                recordID: recordID,
                in: context,
                models: models
            )
        case .smallLedgerLink:
            return try upsertSmallLedgerLink(
                decoder.decode(BackupSmallLedgerLink.self, from: payload),
                recordID: recordID,
                in: context,
                models: models
            )
        }
    }

    /// 写入小账本；字段按与备份导入相同的规则校验。
    private static func upsertSmallLedger(
        _ dto: BackupSmallLedger,
        recordID: UUID,
        in context: ModelContext,
        models: SyncLocalModelIndex
    ) throws -> SmallLedger {
        guard dto.id == recordID else { throw InvalidRecord() }
        let validated: SmallLedger
        do {
            validated = try dto.validatedLedger()
        } catch is BackupImportError {
            throw InvalidRecord()
        }
        if let ledger = try models.smallLedger(id: recordID) {
            ledger.overwrite(with: validated)
            return ledger
        }
        context.insert(validated)
        models.didInsert(validated, entityType: .smallLedger, id: recordID)
        return validated
    }

    /// 写入流水的归属；不要求流水和小账本已在本地（可能在之后才到），流水上的缓存由 `refreshSmallLedgerCaches` 统一更新。
    private static func upsertSmallLedgerLink(
        _ dto: BackupSmallLedgerLink,
        recordID: UUID,
        in context: ModelContext,
        models: SyncLocalModelIndex
    ) throws -> SmallLedgerLink {
        guard dto.id == recordID else { throw InvalidRecord() }
        let incoming = dto.makeLink()
        if let link = try models.smallLedgerLink(id: recordID) {
            link.overwrite(with: incoming)
            return link
        }
        context.insert(incoming)
        models.didInsert(incoming, entityType: .smallLedgerLink, id: recordID)
        return incoming
    }

    /// 写入预算；字段按与备份导入相同的规则校验，不要求它管的分类已在本地（可能在同批稍后写入）。
    private static func upsertBudget(
        _ dto: BackupBudget,
        recordID: UUID,
        in context: ModelContext,
        models: SyncLocalModelIndex
    ) throws -> SpendingBudget {
        guard dto.id == recordID else { throw InvalidRecord() }
        let validated: SpendingBudget
        do {
            validated = try dto.validatedBudget()
        } catch is BackupImportError {
            throw InvalidRecord()
        }
        if let budget = try models.budget(id: recordID) {
            budget.overwrite(with: validated)
            return budget
        }
        context.insert(validated)
        models.didInsert(validated, entityType: .budget, id: recordID)
        return validated
    }

    /// 写入订阅；字段按与备份导入相同的规则校验，不要求它管理的周期记账规则已在本地（可能在同批稍后写入）。
    private static func upsertSubscription(
        _ dto: BackupSubscription,
        recordID: UUID,
        in context: ModelContext,
        models: SyncLocalModelIndex
    ) throws -> UserSubscription {
        guard dto.id == recordID else { throw InvalidRecord() }
        let validated: UserSubscription
        do {
            validated = try dto.validatedSubscription()
        } catch is BackupImportError {
            throw InvalidRecord()
        }
        if let subscription = try models.subscription(id: recordID) {
            subscription.overwrite(with: validated)
            return subscription
        }
        context.insert(validated)
        models.didInsert(validated, entityType: .subscription, id: recordID)
        return validated
    }

    /// 写入周期记账规则；字段按与备份导入相同的规则校验，不要求账户已在本地（可能在同批稍后写入）。
    private static func upsertRecurringRule(
        _ dto: BackupRecurringRule,
        recordID: UUID,
        in context: ModelContext,
        models: SyncLocalModelIndex
    ) throws -> RecurringRule {
        guard dto.id == recordID else { throw InvalidRecord() }
        let validated: RecurringRule
        do {
            validated = try dto.validatedRule()
        } catch is BackupImportError {
            throw InvalidRecord()
        }
        if let rule = try models.recurringRule(id: recordID) {
            rule.overwrite(with: validated)
            return rule
        }
        context.insert(validated)
        models.didInsert(validated, entityType: .recurringRule, id: recordID)
        return validated
    }

    /// 写入账户；余额不在同步内容里，新账户先取期初余额，之后由调用方重算（账户记入 `affectedAccountIDs`）。
    private static func upsertAccount(
        _ dto: BackupAccount,
        recordID: UUID,
        in context: ModelContext,
        models: SyncLocalModelIndex,
        affectedAccountIDs: inout Set<UUID>
    ) throws -> Account {
        guard dto.id == recordID,
              let openingBalance = BackupImportService.decimal(from: dto.openingBalance ?? "0")
        else { throw InvalidRecord() }
        let validated: Account
        do {
            validated = try dto.validatedAccount(balance: openingBalance, openingBalance: openingBalance)
        } catch is BackupImportError {
            throw InvalidRecord()
        }

        // 期初余额或账户类型可能变了，新账户也可能已有先到的流水，都要重算
        affectedAccountIDs.insert(recordID)
        if let account = try models.account(id: recordID) {
            // 余额是本机按流水推导的缓存，不随同步内容覆盖
            let balance = account.balance
            account.overwrite(with: validated)
            account.balance = balance
            return account
        }
        context.insert(validated)
        models.didInsert(validated, entityType: .account, id: recordID)
        return validated
    }

    /// 写入流水；字段组合按与备份导入相同的规则校验，不要求所属账户已在本地（可能在同批稍后写入）。
    ///
    /// 修改前后的所属账户和转入账户都记入 `affectedAccountIDs`：流水换了账户时，原账户的余额也要重算。
    private static func upsertTransaction(
        _ dto: BackupTransaction,
        recordID: UUID,
        in context: ModelContext,
        models: SyncLocalModelIndex,
        affectedAccountIDs: inout Set<UUID>
    ) throws -> AccountTransaction {
        guard dto.id == recordID else { throw InvalidRecord() }
        let validated: AccountTransaction
        do {
            validated = try dto.validatedTransaction()
        } catch is BackupImportError {
            throw InvalidRecord()
        }
        affectedAccountIDs.insert(validated.accountID)
        if let counterpartAccountID = validated.counterpartAccountID {
            affectedAccountIDs.insert(counterpartAccountID)
        }
        if let transaction = try models.transaction(id: recordID) {
            affectedAccountIDs.insert(transaction.accountID)
            if let counterpartAccountID = transaction.counterpartAccountID {
                affectedAccountIDs.insert(counterpartAccountID)
            }
            transaction.overwrite(with: validated)
            return transaction
        }
        context.insert(validated)
        models.didInsert(validated, entityType: .transaction, id: recordID)
        return validated
    }

    /// 写入分类设置；预置分类的名称和图标固定，按默认值写回。
    private static func upsertCategory(
        _ dto: BackupCategory,
        recordID: UUID,
        in context: ModelContext,
        models: SyncLocalModelIndex
    ) throws -> BookkeepingCategory {
        guard dto.id == recordID else { throw InvalidRecord() }
        let validated: BookkeepingCategory
        do {
            validated = try dto.validatedCategory()
        } catch is BackupImportError {
            throw InvalidRecord()
        }
        if let existing = try models.category(id: recordID) {
            existing.overwrite(with: validated)
            return existing
        }
        context.insert(validated)
        models.didInsert(validated, entityType: .category, id: recordID)
        return validated
    }

    /// 写入默认记账账户偏好；只接受 canonical 单例，失效指针原样保存，由读取端重新解析。
    private static func upsertPreference(
        _ dto: BackupBookkeepingPreference,
        recordID: UUID,
        in context: ModelContext
    ) throws -> BookkeepingPreference {
        guard recordID == BookkeepingPreference.singletonID else { throw InvalidRecord() }
        if let preference = try context.canonicalBookkeepingPreference() {
            preference.defaultAccountID = dto.defaultAccountID
            preference.accountTypeOrder = dto.accountTypeOrder
            return preference
        }
        let preference = BookkeepingPreference(
            defaultAccountID: dto.defaultAccountID,
            accountTypeOrder: dto.accountTypeOrder
        )
        context.insert(preference)
        return preference
    }

    // MARK: - 辅助

    /// 账户是否仍被未删除的流水引用（作为所属账户或转入账户），包括本 context 中尚未保存的新增和修改。
    ///
    /// 不读整张流水表：先看 context 里待保存的新增和修改，再按账户条件到库里只取少量几条，
    /// 用内存里的当前字段复核。取的条数比 context 里待保存修改、删除的流水多一条：
    /// 库里命中的行至多有这么多条已在 context 中改掉或删掉，只要库里还有真正引用它的流水，必有一条留下。
    private static func isReferenced(accountID: UUID, in context: ModelContext) throws -> Bool {
        let referencing: (AccountTransaction) -> Bool = { transaction in
            !transaction.isDeleted
                && (transaction.accountID == accountID || transaction.counterpartAccountID == accountID)
        }
        let pendingTransactions = (context.insertedModelsArray + context.changedModelsArray)
            .compactMap { $0 as? AccountTransaction }
        if pendingTransactions.contains(where: referencing) {
            return true
        }
        let modifiedCount = (context.changedModelsArray + context.deletedModelsArray)
            .reduce(0) { count, model in model is AccountTransaction ? count + 1 : count }
        let targetAccountID = accountID
        var descriptor = FetchDescriptor<AccountTransaction>(
            predicate: #Predicate<AccountTransaction> { transaction in
                transaction.accountID == targetAccountID
                    || transaction.counterpartAccountID == targetAccountID
            }
        )
        descriptor.fetchLimit = modifiedCount + 1
        return try context.fetch(descriptor).contains(where: referencing)
    }

    /// 把本地仍需保留的记录按当前时间重新登记为待上传，让它在服务端「复活」。
    private static func reregister(
        _ model: any PersistentModel,
        entityType: SyncEntityType,
        key: String,
        in context: ModelContext,
        ledger: inout [String: SyncLedgerEntry],
        now: Date
    ) throws {
        guard let encoded = try SyncPayloadCoder.record(for: model) else { return }
        if let entry = ledger[key] {
            entry.recordLocalChange(modifiedAt: now, payloadHash: encoded.payloadHash, isTombstone: false)
        } else {
            let entry = SyncLedgerEntry(
                entityType: entityType,
                recordID: encoded.recordID,
                modifiedAt: now,
                payloadHash: encoded.payloadHash
            )
            context.insert(entry)
            ledger[key] = entry
        }
    }

    /// 按 UUID 读取分类设置。
    static func category(id: UUID, in context: ModelContext) throws -> BookkeepingCategory? {
        var descriptor = FetchDescriptor<BookkeepingCategory>(
            predicate: #Predicate<BookkeepingCategory> { category in category.id == id }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// 按 UUID 读取偏好记录（含非 canonical 的残留记录）。
    static func preference(id: UUID, in context: ModelContext) throws -> BookkeepingPreference? {
        var descriptor = FetchDescriptor<BookkeepingPreference>(
            predicate: #Predicate<BookkeepingPreference> { preference in preference.id == id }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
}

/// 一批同步记录对应的本地业务模型，按类型分块批量读出后按 UUID 直接取，避免逐条查询。
///
/// 逐条按 UUID 查询在全量同步时很慢：每次查询都要连带检查 context 里尚未保存的新增，条数越多越慢。
/// 只在同一个 context 的一次应用或读取里使用；通过 context 插入、删除这些类型的模型后，
/// 要调用 `didInsert` / `didDelete` 让索引跟上，否则会给出过时的结果。
/// 偏好单例不批量预读，按需逐条查询。
final class SyncLocalModelIndex {
    /// 单次批量查询最多的 UUID 个数，控制谓词参数个数。
    static let chunkSize = 500

    /// 读取所用的 context。
    private let context: ModelContext

    /// 已读出的模型，按台账唯一键索引。
    private var models: [String: any PersistentModel] = [:]

    /// 已经查过的键（包括查过但本地没有的），之后不再查询。
    private var resolvedKeys: Set<String> = []

    /// 创建空索引。
    ///
    /// - Parameter context: 读取和写入所用的 context。
    init(context: ModelContext) {
        self.context = context
    }

    /// 把一批记录对应的本地模型按类型分块一次读出。
    ///
    /// - Parameter identities: 记录类型和 UUID；重复和已读过的会跳过。
    /// - Throws: 读取失败时抛出底层错误。
    func prefetch(_ identities: [(entityType: SyncEntityType, recordID: UUID)]) throws {
        var idsByType: [SyncEntityType: Set<UUID>] = [:]
        for identity in identities where identity.entityType != .preference {
            let key = SyncLedgerEntry.key(entityType: identity.entityType, recordID: identity.recordID)
            guard !resolvedKeys.contains(key) else { continue }
            idsByType[identity.entityType, default: []].insert(identity.recordID)
        }
        for (entityType, ids) in idsByType {
            let allIDs = Array(ids)
            for start in stride(from: 0, to: allIDs.count, by: Self.chunkSize) {
                let chunk = Array(allIDs[start ..< min(start + Self.chunkSize, allIDs.count)])
                for model in try fetch(entityType, ids: chunk) {
                    guard let identity = SyncPayloadCoder.identity(of: model) else { continue }
                    let key = SyncLedgerEntry.key(entityType: identity.0, recordID: identity.1)
                    if models[key] == nil { models[key] = model }
                }
                for id in chunk {
                    resolvedKeys.insert(SyncLedgerEntry.key(entityType: entityType, recordID: id))
                }
            }
        }
    }

    /// 按类型和 UUID 取本地模型；没预读过的逐条查询并记住结果。
    ///
    /// - Parameters:
    ///   - entityType: 记录类型。
    ///   - id: 业务记录 UUID。
    /// - Returns: 本地模型；本地没有时为 nil。
    /// - Throws: 读取失败时抛出底层错误。
    func model(_ entityType: SyncEntityType, id: UUID) throws -> (any PersistentModel)? {
        let key = SyncLedgerEntry.key(entityType: entityType, recordID: id)
        if resolvedKeys.contains(key) { return models[key] }
        let model = try fetchOne(entityType, id: id)
        resolvedKeys.insert(key)
        models[key] = model
        return model
    }

    /// 按 UUID 取账户。
    func account(id: UUID) throws -> Account? {
        try model(.account, id: id) as? Account
    }

    /// 按 UUID 取流水。
    func transaction(id: UUID) throws -> AccountTransaction? {
        try model(.transaction, id: id) as? AccountTransaction
    }

    /// 按 UUID 取分类设置。
    func category(id: UUID) throws -> BookkeepingCategory? {
        try model(.category, id: id) as? BookkeepingCategory
    }

    /// 按 UUID 取周期记账规则。
    func recurringRule(id: UUID) throws -> RecurringRule? {
        try model(.recurringRule, id: id) as? RecurringRule
    }

    /// 按 UUID 取订阅。
    func subscription(id: UUID) throws -> UserSubscription? {
        try model(.subscription, id: id) as? UserSubscription
    }

    /// 按 UUID 取预算。
    func budget(id: UUID) throws -> SpendingBudget? {
        try model(.budget, id: id) as? SpendingBudget
    }

    /// 按 UUID 取小账本。
    func smallLedger(id: UUID) throws -> SmallLedger? {
        try model(.smallLedger, id: id) as? SmallLedger
    }

    /// 按流水 UUID 取它的归属。
    func smallLedgerLink(id: UUID) throws -> SmallLedgerLink? {
        try model(.smallLedgerLink, id: id) as? SmallLedgerLink
    }

    /// 记下刚插入 context 的模型。
    func didInsert(_ model: any PersistentModel, entityType: SyncEntityType, id: UUID) {
        let key = SyncLedgerEntry.key(entityType: entityType, recordID: id)
        resolvedKeys.insert(key)
        models[key] = model
    }

    /// 记下刚从 context 删除的模型。
    func didDelete(_ entityType: SyncEntityType, id: UUID) {
        let key = SyncLedgerEntry.key(entityType: entityType, recordID: id)
        resolvedKeys.insert(key)
        models[key] = nil
    }

    /// 按 UUID 逐条读取一个模型。
    private func fetchOne(_ entityType: SyncEntityType, id: UUID) throws -> (any PersistentModel)? {
        switch entityType {
        case .account:
            return try context.account(id: id)
        case .transaction:
            return try context.transaction(id: id)
        case .category:
            return try SyncRecordApplier.category(id: id, in: context)
        case .preference:
            return try SyncRecordApplier.preference(id: id, in: context)
        case .recurringRule:
            return try context.recurringRule(id: id)
        case .subscription:
            return try context.userSubscription(id: id)
        case .budget:
            return try context.spendingBudget(id: id)
        case .smallLedger:
            return try context.smallLedger(id: id)
        case .smallLedgerLink:
            return try context.smallLedgerLink(id: id)
        }
    }

    /// 按一组 UUID 读出某类型的模型。
    private func fetch(_ entityType: SyncEntityType, ids: [UUID]) throws -> [any PersistentModel] {
        switch entityType {
        case .account:
            return try context.fetch(
                FetchDescriptor<Account>(predicate: #Predicate<Account> { account in ids.contains(account.id) })
            )
        case .transaction:
            return try context.fetch(
                FetchDescriptor<AccountTransaction>(
                    predicate: #Predicate<AccountTransaction> { transaction in ids.contains(transaction.id) }
                )
            )
        case .category:
            return try context.fetch(
                FetchDescriptor<BookkeepingCategory>(
                    predicate: #Predicate<BookkeepingCategory> { category in ids.contains(category.id) }
                )
            )
        case .recurringRule:
            return try context.fetch(
                FetchDescriptor<RecurringRule>(predicate: #Predicate<RecurringRule> { rule in ids.contains(rule.id) })
            )
        case .subscription:
            return try context.fetch(
                FetchDescriptor<UserSubscription>(
                    predicate: #Predicate<UserSubscription> { subscription in ids.contains(subscription.id) }
                )
            )
        case .budget:
            return try context.fetch(
                FetchDescriptor<SpendingBudget>(
                    predicate: #Predicate<SpendingBudget> { budget in ids.contains(budget.id) }
                )
            )
        case .smallLedger:
            return try context.fetch(
                FetchDescriptor<SmallLedger>(predicate: #Predicate<SmallLedger> { ledger in ids.contains(ledger.id) })
            )
        case .smallLedgerLink:
            return try context.fetch(
                FetchDescriptor<SmallLedgerLink>(
                    predicate: #Predicate<SmallLedgerLink> { link in ids.contains(link.id) }
                )
            )
        case .preference:
            // 偏好不预读：按需逐条查询
            return []
        }
    }
}
