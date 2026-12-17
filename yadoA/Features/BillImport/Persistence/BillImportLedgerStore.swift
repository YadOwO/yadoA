import Foundation
import SwiftData

/// 写进账本失败的原因。
enum BillImportWriteError: Error, Equatable {
    /// 没有能导入的账。
    case nothingToImport

    /// 恢复、清除或撤销正在进行，这次没写。
    case busy

    /// 校验或保存失败；整次不算，账本没有变化。
    case saveFailed
}

/// 流程要读写账本的地方；流程测试注入假实现。
protocol BillImportLedgerAccess {
    /// 账本现有的收支分类（预置加自定义，每个方向最多 80 个），发给 AI 做对应。
    ///
    /// - Parameter locale: 分类名用的语言。
    /// - Throws: 读取失败时抛出。
    func categoryOptions(locale: Locale) throws -> [BillImportCategoryOption]

    /// 账本里已有的收支，只带查重和找开始记账日要用的字段。
    ///
    /// - Throws: 读取失败时抛出。
    func existingEntries() async throws -> [BillImportExistingEntry]

    /// 把定好分类的账写进账本，并记下撤销记录。
    ///
    /// - Parameter entries: 预览里会导入的账。
    /// - Returns: 这次导入的摘要。
    /// - Throws: `BillImportWriteError`。
    func write(_ entries: [BillImportEntry]) async throws -> BillImportUndoInfo
}

/// 导入账单读写账本的正规路径。
///
/// 写入照恢复备份的做法：一个关掉自动保存的 context，每 500 笔一块包 `autoreleasepool`，最后一次 `saveOrRollback`，
/// 失败整次不算。同步台账、余额缓存、小组件都跟着这次保存走，和手动记一笔一样：
/// `saveOrRollback` 登记同步，余额历史和小组件监听 `ModelContext.didSave` 自己刷新。
///
/// 全部记到「不关联账户」（`Account.unlinkedID`，没有时插入一个），收支不改任何账户余额：
/// 导入的是过去的账，账户余额已经是今天的数，再记一遍会扣两次。
@MainActor
final class BillImportLedgerStore: BillImportLedgerAccess {
    /// 应用或测试持有的完整本地财务容器。
    private let container: ModelContainer

    /// 导入成功后记下这批流水，7 天内可以撤销。
    private let undoService: BillImportUndoService

    /// 读取账本币种的本机存储；测试注入隔离实例。
    private let defaults: UserDefaults

    /// 测试可注入的保存前故障点；生产环境为空操作。
    private let beforeSave: () throws -> Void

    /// 时间源：导入时间和每笔的保存时间。
    private let now: () -> Date

    /// 创建账本读写。
    ///
    /// - Parameters:
    ///   - container: 应用或测试持有的完整本地财务容器。
    ///   - undoService: 撤销记录；默认用同一个容器的默认目录。
    ///   - defaults: 读取账本币种的本机存储。
    ///   - beforeSave: 内存修改完成后、保存前执行的故障注入点。
    ///   - now: 时间源。
    init(
        container: ModelContainer,
        undoService: BillImportUndoService? = nil,
        defaults: UserDefaults = .standard,
        beforeSave: @escaping () throws -> Void = {},
        now: @escaping () -> Date = { .now }
    ) {
        self.container = container
        self.undoService = undoService ?? BillImportUndoService(container: container)
        self.defaults = defaults
        self.beforeSave = beforeSave
        self.now = now
    }

    // MARK: - 读

    func categoryOptions(locale: Locale) throws -> [BillImportCategoryOption] {
        let context = container.makeManualSaveContext()
        let catalog = BookkeepingCategoryCatalog(categories: try context.fetch(FetchDescriptor<BookkeepingCategory>()))
        return BookkeepingEntryType.allCases.flatMap { direction in
            catalog.items(for: direction).prefix(Self.maxCategoriesPerKind).map { item in
                BillImportCategoryOption(key: item.key, name: item.title(locale: locale), kind: Self.kind(of: direction))
            }
        }
    }

    func existingEntries() async throws -> [BillImportExistingEntry] {
        // 账多时读一遍要一会儿：先让转圈画出来
        await DataOperationActivity.letInterfaceUpdate()
        return try readExistingEntries()
    }

    /// 读出账本里全部收支（不含余额调整和转账），换成查重用的样子；损坏的记录跳过。
    ///
    /// - Returns: 已有的收支。
    /// - Throws: 读取失败时抛出。
    func readExistingEntries() throws -> [BillImportExistingEntry] {
        let context = container.makeManualSaveContext()
        let transactions = try context.fetch(AccountTransaction.bookkeepingEntriesDescriptor())
        var entries: [BillImportExistingEntry] = []
        entries.reserveCapacity(transactions.count)
        BackupBatching.forEachChunk(of: transactions) { chunk in
            for transaction in chunk {
                guard let payload = try? transaction.validatedPayload(),
                      let bookkeeping = payload.bookkeepingAmount
                else { continue }
                entries.append(
                    BillImportExistingEntry(
                        day: transaction.transactionDay,
                        kind: Self.kind(of: bookkeeping.entryType),
                        amount: bookkeeping.amount,
                        note: transaction.note ?? "",
                        savedAt: transaction.savedAt
                    )
                )
            }
        }
        return entries
    }

    // MARK: - 写

    func write(_ entries: [BillImportEntry]) async throws -> BillImportUndoInfo {
        var info: BillImportUndoInfo?
        // 和恢复、清除、撤销互斥：同一时间只做一个整体数据操作
        let didRun = try await DataOperationActivity.shared.run {
            await DataOperationActivity.letInterfaceUpdate()
            info = try writeEntries(entries)
        }
        guard didRun, let info else { throw BillImportWriteError.busy }
        return info
    }

    /// 把账写进账本并记下撤销记录；整个写入在一次同步执行里完成，中途不让出主线程。
    ///
    /// 每笔一个新 UUID，类型、分类 key、金额照预览，币种是账本币种，业务日、备注照文件；
    /// 保存时间是现在，按预览从新到旧的顺序每笔早 1 毫秒，同一天里的先后和文件一致。
    /// 分类在保存前又被删掉的，放进同方向的「其他」。
    ///
    /// - Parameter entries: 预览里会导入的账，按日期从新到旧。
    /// - Returns: 这次导入的摘要。
    /// - Throws: 没有账抛 `.nothingToImport`；任何一笔校验不过或保存失败抛 `.saveFailed`，账本没有变化。
    func writeEntries(_ entries: [BillImportEntry]) throws -> BillImportUndoInfo {
        guard !entries.isEmpty else { throw BillImportWriteError.nothingToImport }
        let importedAt = now()
        let context = container.makeManualSaveContext()
        var ids: [UUID] = []
        ids.reserveCapacity(entries.count)
        do {
            let currencyCode = try BookkeepingCurrency.current(in: context, defaults: defaults)
            // 本机还没有「不关联账户」时插入一个，和这批账一起保存；它的收支不改余额
            let account = try context.unlinkedAccount(now: importedAt)
            let categoryKeys = try availableCategoryKeys(for: entries, in: context)

            let numbered = Array(entries.enumerated())
            try BackupBatching.forEachChunk(of: numbered) { chunk in
                for (index, entry) in chunk {
                    let candidate = entry.candidate
                    let key = categoryKeys[Self.categoryCacheKey(entry)] ?? BookkeepingCategoryKey.other
                    let id = UUID()
                    let savedAt = importedAt.addingTimeInterval(-Double(index) / 1000)
                    let transaction = switch candidate.kind {
                    case .expense:
                        try AccountTransaction.validatingExpense(
                            id: id, accountID: account.id, categoryKey: key, amount: candidate.amount,
                            currencyCode: currencyCode, transactionDay: candidate.day,
                            note: candidate.note, savedAt: savedAt
                        )
                    case .income:
                        try AccountTransaction.validatingIncome(
                            id: id, accountID: account.id, categoryKey: key, amount: candidate.amount,
                            currencyCode: currencyCode, transactionDay: candidate.day,
                            note: candidate.note, savedAt: savedAt
                        )
                    }
                    context.insert(transaction)
                    ids.append(id)
                }
            }
            try context.saveOrRollback(beforeSave: beforeSave)
        } catch {
            context.rollback()
            throw BillImportWriteError.saveFailed
        }

        let info = BillImportUndoInfo(importedAt: importedAt, count: ids.count)
        // 撤销记录写不下来不影响已经保存的账：这次只是不能撤销
        do {
            try undoService.record(ids, info: info)
        } catch {
            undoService.discard()
        }
        return info
    }

    /// 这批账用到的每个分类在保存前是否还在：还在的用原 key，被删了的换成同方向的「其他」。
    ///
    /// - Parameters:
    ///   - entries: 要写的账。
    ///   - context: 本次写入的 context。
    /// - Returns: `方向:key` 到实际写入的 key。
    /// - Throws: 读取分类失败时抛出。
    private func availableCategoryKeys(
        for entries: [BillImportEntry],
        in context: ModelContext
    ) throws -> [String: String] {
        var keys: [String: String] = [:]
        for entry in entries {
            let cacheKey = Self.categoryCacheKey(entry)
            guard keys[cacheKey] == nil else { continue }
            let direction = Self.entryType(of: entry.candidate.kind)
            let isAvailable = try context.isCategoryAvailable(key: entry.categoryKey, direction: direction)
            keys[cacheKey] = isAvailable ? entry.categoryKey : BookkeepingCategoryKey.other
        }
        return keys
    }

    // MARK: - 换算

    /// 发给 AI 的分类每个方向最多几个，和服务端约定一致。
    static let maxCategoriesPerKind = 80

    /// 一笔账的「方向:分类 key」，查分类是否还在时按它去重。
    private static func categoryCacheKey(_ entry: BillImportEntry) -> String {
        "\(entry.candidate.kind.rawValue):\(entry.categoryKey)"
    }

    /// 账本的收支方向换成导入用的。
    static func kind(of entryType: BookkeepingEntryType) -> BillImportKind {
        switch entryType {
        case .expense: .expense
        case .income: .income
        }
    }

    /// 导入用的收支方向换成账本的。
    static func entryType(of kind: BillImportKind) -> BookkeepingEntryType {
        switch kind {
        case .expense: .expense
        case .income: .income
        }
    }
}
