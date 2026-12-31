import Foundation
import SwiftData

/// 小账本写入边界产生的错误。
enum SmallLedgerRepositoryError: Error, Equatable {
    /// 名字是空的，或超过 `SmallLedger.maxNameLength` 个字。
    case invalidName

    /// 已经有一本同名的。
    case duplicateName

    /// 要改的小账本不存在，可能刚在别的设备上删了。
    case ledgerNotFound(UUID)
}

/// 在主 actor 上建、改、删小账本，以及把流水放进、移出某一本。
///
/// 要不要会员由界面判断（`SmallLedgerPolicy`）：到期后已经建好的照样能看、能记。
@MainActor
final class LocalSmallLedgerRepository {
    /// 应用或测试持有的完整本地财务容器；每次命令创建新鲜 context。
    private let container: ModelContainer

    /// 内存修改完成后、显式保存前执行的故障点；测试用来模拟保存失败。
    private let beforeSave: () throws -> Void

    /// 创建仓库。
    ///
    /// - Parameters:
    ///   - container: 应用或测试持有的完整本地财务容器。
    ///   - beforeSave: 内存修改完成后、显式保存前执行的故障点。
    init(container: ModelContainer, beforeSave: @escaping () throws -> Void = {}) {
        self.container = container
        self.beforeSave = beforeSave
    }

    /// 新建一本。
    ///
    /// - Parameters:
    ///   - name: 用户起的名字。
    ///   - countsInMonth: 里面的流水算不算进每月收支。
    ///   - now: 建的时间。
    /// - Returns: 新小账本的 UUID。
    /// - Throws: 名字不合法、重名或保存失败时抛出。
    @discardableResult
    func create(name: String, countsInMonth: Bool, now: Date = .now) throws -> UUID {
        let context = container.makeManualSaveContext()
        let name = try availableName(name, excluding: nil, in: context)
        let ledger = SmallLedger(name: name, countsInMonth: countsInMonth, createdAt: now, updatedAt: now)
        let id = ledger.id
        context.insert(ledger)
        try context.saveOrRollback(beforeSave: beforeSave)
        return id
    }

    /// 改名。
    ///
    /// - Parameters:
    ///   - id: 小账本的 UUID。
    ///   - name: 新名字。
    ///   - now: 修改时间。
    /// - Throws: 小账本不存在、名字不合法、重名或保存失败时抛出。
    func rename(_ id: UUID, to name: String, now: Date = .now) throws {
        let context = container.makeManualSaveContext()
        guard let ledger = try context.smallLedger(id: id) else { throw SmallLedgerRepositoryError.ledgerNotFound(id) }
        let name = try availableName(name, excluding: id, in: context)
        guard ledger.name != name else { return }
        ledger.name = name
        ledger.updatedAt = now
        try context.saveOrRollback(beforeSave: beforeSave)
    }

    /// 改「单独算 / 算进每月」，里面的流水跟着在首页和各处统计里出现或消失。
    ///
    /// - Parameters:
    ///   - countsInMonth: 改成算进每月时为 `true`。
    ///   - id: 小账本的 UUID。
    ///   - now: 修改时间。
    /// - Throws: 小账本不存在或保存失败时抛出。
    func setCountsInMonth(_ countsInMonth: Bool, for id: UUID, now: Date = .now) throws {
        let context = container.makeManualSaveContext()
        guard let ledger = try context.smallLedger(id: id) else { throw SmallLedgerRepositoryError.ledgerNotFound(id) }
        guard ledger.countsInMonth != countsInMonth else { return }
        ledger.countsInMonth = countsInMonth
        ledger.updatedAt = now
        for transaction in try context.fetch(AccountTransaction.smallLedgerEntriesDescriptor(id: id)) {
            transaction.isKeptApart = !countsInMonth
        }
        try context.saveOrRollback(beforeSave: beforeSave)
    }

    /// 删除一本；里面的流水都留着，回到日常。
    ///
    /// - Parameter id: 小账本的 UUID；已经不存在时不做任何事。
    /// - Throws: 读取或保存失败时抛出。
    func delete(_ id: UUID) throws {
        let context = container.makeManualSaveContext()
        guard let ledger = try context.smallLedger(id: id) else { return }
        for transaction in try context.fetch(AccountTransaction.smallLedgerEntriesDescriptor(id: id)) {
            transaction.smallLedgerID = nil
            transaction.isKeptApart = false
        }
        let ledgerID = id
        let links = try context.fetch(
            FetchDescriptor<SmallLedgerLink>(
                predicate: #Predicate<SmallLedgerLink> { link in link.smallLedgerID == ledgerID }
            )
        )
        links.forEach(context.delete)
        context.delete(ledger)
        try context.saveOrRollback(beforeSave: beforeSave)
    }

    /// 把一批流水放进某一本，或放回日常；一次保存，任一步失败都不生效。
    ///
    /// - Parameters:
    ///   - entryIDs: 流水的 UUID；已经不存在的跳过。
    ///   - ledgerID: 目标小账本；`nil` 是放回日常。
    /// - Returns: 真正放进去的笔数。
    /// - Throws: 目标小账本不存在或保存失败时抛出。
    @discardableResult
    func move(_ entryIDs: some Collection<UUID>, to ledgerID: UUID?) throws -> Int {
        let context = container.makeManualSaveContext()
        if let ledgerID, try context.smallLedger(id: ledgerID) == nil {
            throw SmallLedgerRepositoryError.ledgerNotFound(ledgerID)
        }
        var movedCount = 0
        for id in entryIDs {
            guard let transaction = try context.transaction(id: id), transaction.isBookkeepingEntry else { continue }
            try context.assign(transaction, toSmallLedger: ledgerID)
            movedCount += 1
        }
        guard context.hasChanges else { return movedCount }
        try context.saveOrRollback(beforeSave: beforeSave)
        return movedCount
    }

    /// 清理名字并确认能用。
    private func availableName(_ name: String, excluding id: UUID?, in context: ModelContext) throws -> String {
        guard let cleaned = SmallLedger.sanitizedName(name), cleaned.count <= SmallLedger.maxNameLength else {
            throw SmallLedgerRepositoryError.invalidName
        }
        let others = try context.fetch(FetchDescriptor<SmallLedger>()).filter { $0.id != id }
        guard !others.contains(where: { $0.name == cleaned }) else { throw SmallLedgerRepositoryError.duplicateName }
        return cleaned
    }
}

/// 能不能再建一本：第一本免费，同时有第二本起要会员。
///
/// 删掉旧的可以再建新的；会员到期后已经建好的都留着，只是不能再建。
enum SmallLedgerPolicy {
    /// 不是会员时最多同时有几本。
    static let freeLimit = 1

    /// 现在能不能再建一本。
    ///
    /// - Parameters:
    ///   - existingCount: 已经有几本。
    ///   - isMember: 是不是会员。
    static func canCreate(existingCount: Int, isMember: Bool) -> Bool {
        isMember || existingCount < freeLimit
    }
}

extension AccountTransaction {
    /// 是不是一笔收入或支出；转账和余额调整不进小账本。
    var isBookkeepingEntry: Bool {
        transactionType == .expense || transactionType == .income
    }

    /// 一本小账本里的全部收支，按首页一样的顺序。
    ///
    /// - Parameter id: 小账本的 UUID。
    static func smallLedgerEntriesDescriptor(id: UUID) -> FetchDescriptor<AccountTransaction> {
        let ledgerID: UUID? = id
        return FetchDescriptor(
            predicate: #Predicate<AccountTransaction> { transaction in transaction.smallLedgerID == ledgerID },
            sortBy: AccountTransactionOrdering.sortDescriptors
        )
    }
}

extension ModelContext {
    /// 按 UUID 读取小账本。
    ///
    /// - Parameter id: 小账本标识。
    /// - Returns: 找到的小账本；不存在时为 `nil`。
    func smallLedger(id: UUID) throws -> SmallLedger? {
        let ledgerID = id
        var descriptor = FetchDescriptor<SmallLedger>(
            predicate: #Predicate<SmallLedger> { ledger in ledger.id == ledgerID }
        )
        descriptor.fetchLimit = 1
        return try fetch(descriptor).first
    }

    /// 按流水 UUID 读取它的归属。
    ///
    /// - Parameter id: 流水的 UUID。
    /// - Returns: 找到的关系；流水在日常里时为 `nil`。
    func smallLedgerLink(id: UUID) throws -> SmallLedgerLink? {
        let entryID = id
        var descriptor = FetchDescriptor<SmallLedgerLink>(
            predicate: #Predicate<SmallLedgerLink> { link in link.id == entryID }
        )
        descriptor.fetchLimit = 1
        return try fetch(descriptor).first
    }

    /// 把一笔流水放进某一本小账本，或放回日常；同时改归属和流水上的缓存，不保存。
    ///
    /// 目标小账本已经不存在时按日常处理：记账期间它可能在别的设备上被删了，这笔账不能因此记不上。
    ///
    /// - Parameters:
    ///   - transaction: 已在这个 context 里的收支流水。
    ///   - ledgerID: 目标小账本；`nil` 是日常。
    /// - Throws: 读取失败时抛出。
    func assign(_ transaction: AccountTransaction, toSmallLedger ledgerID: UUID?) throws {
        let ledger = try ledgerID.flatMap { try smallLedger(id: $0) }
        if transaction.smallLedgerID != nil || ledger != nil {
            let link = try smallLedgerLink(id: transaction.id)
            if let ledger {
                if let link {
                    if link.smallLedgerID != ledger.id { link.smallLedgerID = ledger.id }
                } else {
                    insert(SmallLedgerLink(id: transaction.id, smallLedgerID: ledger.id))
                }
            } else if let link {
                delete(link)
            }
        }
        transaction.updateSmallLedgerCache(ledger)
    }

    /// 流水删了，它的归属也一起删；由统一的保存入口调用，各处删流水不用自己管。
    ///
    /// 同一次保存里删了又按原标识插回来的（撤销）不算删。
    /// - Throws: 读取失败时抛出。
    func deleteSmallLedgerLinksOfDeletedEntries() throws {
        let deletedIDs = deletedModelsArray.compactMap { model -> UUID? in
            guard let transaction = model as? AccountTransaction, transaction.smallLedgerID != nil else { return nil }
            return transaction.id
        }
        guard !deletedIDs.isEmpty else { return }
        let insertedIDs = Set(insertedModelsArray.compactMap { ($0 as? AccountTransaction)?.id })
        for id in deletedIDs where !insertedIDs.contains(id) {
            if let link = try smallLedgerLink(id: id), !link.isDeleted { delete(link) }
        }
    }

    /// 照小账本和归属，重新算一遍流水上的缓存；不保存。
    ///
    /// 每批同步写完后调用：小账本、归属、流水可能按任意先后到达，全部写完再统一对一次。
    /// 归属指向的小账本不在本机（已删，或还没到）时按日常算，归属本身留着，等它到了再对。
    /// 没用过多账本时三次查询都是空的。
    ///
    /// - Throws: 读取失败时抛出。
    func refreshSmallLedgerCaches() throws {
        let links = try fetch(FetchDescriptor<SmallLedgerLink>())
        let marked = try fetch(
            FetchDescriptor<AccountTransaction>(
                predicate: #Predicate<AccountTransaction> { transaction in
                    transaction.smallLedgerID != nil || transaction.isKeptApart == true
                }
            )
        )
        guard !links.isEmpty || !marked.isEmpty else { return }
        let ledgers = Dictionary(
            try fetch(FetchDescriptor<SmallLedger>()).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var pendingLedgerIDs = Dictionary(links.map { ($0.id, $0.smallLedgerID) }, uniquingKeysWith: { first, _ in first })
        for transaction in marked {
            let ledger = pendingLedgerIDs.removeValue(forKey: transaction.id).flatMap { ledgers[$0] }
            transaction.updateSmallLedgerCache(transaction.isBookkeepingEntry ? ledger : nil)
        }
        // 剩下的是流水上还没标的；归属指向的小账本不在本机时不用读流水
        let unmarkedIDs = pendingLedgerIDs.filter { ledgers[$0.value] != nil }.map(\.key)
        try BackupBatching.forEachChunk(of: unmarkedIDs) { chunk in
            let ids = Array(chunk)
            let transactions = try fetch(
                FetchDescriptor<AccountTransaction>(
                    predicate: #Predicate<AccountTransaction> { transaction in ids.contains(transaction.id) }
                )
            )
            for transaction in transactions where transaction.isBookkeepingEntry {
                transaction.updateSmallLedgerCache(pendingLedgerIDs[transaction.id].flatMap { ledgers[$0] })
            }
        }
    }
}

extension AccountTransaction {
    /// 按所在小账本写缓存；值没变时不写，免得多出一次没有内容的保存。
    ///
    /// - Parameter ledger: 所在小账本；`nil` 是日常。
    func updateSmallLedgerCache(_ ledger: SmallLedger?) {
        let isApart = ledger.map { !$0.countsInMonth } ?? false
        if smallLedgerID != ledger?.id { smallLedgerID = ledger?.id }
        if isKeptApart != isApart { isKeptApart = isApart }
    }

    /// 从另一笔流水照抄缓存；恢复备份覆盖已有流水时用。
    ///
    /// - Parameter other: 已经算好缓存的流水。
    func copySmallLedgerCache(from other: AccountTransaction) {
        if smallLedgerID != other.smallLedgerID { smallLedgerID = other.smallLedgerID }
        if isKeptApart != other.isKeptApart { isKeptApart = other.isKeptApart }
    }
}
