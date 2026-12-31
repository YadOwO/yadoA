import Foundation
import SwiftData

/// 上一次导入的摘要：设置页的「撤销上次导入」只读它，不用解码整份流水 ID。
nonisolated struct BillImportUndoInfo: Codable, Equatable, Sendable {
    /// 导入的时间，也是 7 天保留期的起点。
    let importedAt: Date

    /// 这次导入了几笔。
    let count: Int

    /// 这次新建了几个分类；没新建（或旧记录没有这一项）为 nil。
    var categoryCount: Int? = nil

    /// 过了这个时间就不能再撤销。
    var expiresAt: Date {
        importedAt.addingTimeInterval(TimeInterval(BillImportLimits.undoRetentionDays) * 24 * 60 * 60)
    }
}

/// 这次导入新建的一个分类，撤销时没人用了就删掉。
nonisolated struct BillImportCreatedCategory: Codable, Equatable, Sendable {
    /// 分类 key（`custom.<uuid>`）。
    var key: String
    /// 在支出还是收入里。
    var kind: BillImportKind
}

/// 撤销上次导入的结果：删掉了几笔、几笔还在账本里但删不了。
nonisolated struct BillImportUndoResult: Equatable, Sendable {
    /// 实际删掉的笔数。
    var removed: Int

    /// 找到了但按正常路径删不了、留在账本里的笔数（导入后改到停用账户、币种不同等）。
    var skipped: Int
}

/// 撤销上次导入时的错误。
enum BillImportUndoError: Error, Equatable {
    /// 没有可撤销的导入：从没导入过、已经撤销过或已过 7 天。
    case nothingToUndo

    /// 删除或保存失败；账本保持撤销前的样子，记录仍保留，可以再试。
    case undoFailed
}

extension Notification.Name {
    /// 上一次导入的撤销记录写下、用掉或删掉后发出，设置页的入口据此刷新显隐。
    static let billImportUndoDidChange = Notification.Name("BillImportUndoDidChange")
}

/// 记下上一次导入了哪些流水，7 天内可以把它们删掉。
///
/// 只保留最后一次导入：新的导入覆盖旧记录。记录是两个小文件，放在 Application Support 下、不进系统 iCloud 备份：
/// 摘要（时间、笔数）和这批流水的 ID，新建过分类时再多一个分类文件（旧记录没有它，当作没新建）。
/// 撤销只删这些 ID 里还在的流水，之后手记的账不受影响；删除走和手动删一笔一样的路径（撤回余额影响、同步登记删除）。
/// 新建的分类在流水删完后，没有任何账还在用的也走正常的删分类路径删掉（同步登记墓碑）。
@MainActor
final class BillImportUndoService {
    /// 应用或测试持有的完整本地财务容器。
    private let container: ModelContainer

    /// 记录所在目录；测试注入隔离目录。
    private let directory: URL

    /// 时间源；测试注入固定时间覆盖保留期边界。
    private let now: () -> Date

    /// 测试可注入的保存前故障点；生产环境为空操作。
    private let beforeSave: () throws -> Void

    /// 文件系统操作边界。
    private let fileManager: FileManager

    /// 创建撤销记录服务。
    ///
    /// - Parameters:
    ///   - container: 应用或测试持有的完整本地财务容器。
    ///   - directory: 记录目录；默认按容器是否为内存存储自动选择。
    ///   - now: 时间源。
    ///   - beforeSave: 撤销保存前执行的故障注入点。
    ///   - fileManager: 文件系统操作边界。
    init(
        container: ModelContainer,
        directory: URL? = nil,
        now: @escaping () -> Date = { .now },
        beforeSave: @escaping () throws -> Void = {},
        fileManager: FileManager = .default
    ) {
        self.container = container
        self.directory = directory ?? Self.defaultDirectory(for: container)
        self.now = now
        self.beforeSave = beforeSave
        self.fileManager = fileManager
    }

    // MARK: - 记下

    /// 导入保存成功后记下这批流水；覆盖上一次的记录。
    ///
    /// 先写 ID 再写摘要：中途失败时最多是「有 ID 没摘要」，读的时候当作没有记录。
    ///
    /// - Parameters:
    ///   - ids: 这次导入的流水 ID。
    ///   - info: 摘要。
    ///   - createdCategories: 这次导入新建的分类；没有为空。
    /// - Throws: 建目录、编码或写盘失败时抛出。
    func record(_ ids: [UUID], info: BillImportUndoInfo, createdCategories: [BillImportCreatedCategory] = []) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // 记录只对这台设备有意义，不进系统的 iCloud 备份
        var directoryURL = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directoryURL.setResourceValues(values)

        try? fileManager.removeItem(at: infoURL)
        try? fileManager.removeItem(at: categoriesURL)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try autoreleasepool {
            try encoder.encode(ids).write(to: idsURL, options: .atomic)
        }
        if !createdCategories.isEmpty {
            try encoder.encode(createdCategories).write(to: categoriesURL, options: .atomic)
        }
        try encoder.encode(info).write(to: infoURL, options: .atomic)
        notifyChange()
    }

    // MARK: - 读

    /// 还在保留期内的上一次导入；没有、过期或文件坏了为 nil，过期和坏掉的顺手删掉。
    func availableInfo() -> BillImportUndoInfo? {
        guard fileManager.fileExists(atPath: idsURL.path),
              let data = try? Data(contentsOf: infoURL)
        else {
            removeFiles()
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let info = try? decoder.decode(BillImportUndoInfo.self, from: data), now() < info.expiresAt else {
            removeFiles()
            return nil
        }
        return info
    }

    // MARK: - 撤销

    /// 删掉上一次导入的、现在还在账本里的流水，然后删掉记录；撤销本身不能再撤销。
    ///
    /// 读 ID 放在后台线程，删除和保存在主线程上一次做完。导入后被改到已停用账户上、
    /// 或币种已经和账本不同的那几笔按正常路径删不了，跳过、留在账本里。
    ///
    /// - Returns: 实际删掉了几笔、几笔删不了；这批账都已经不在时两者都为 0。
    /// - Throws: 没有可撤销的导入抛 `.nothingToUndo`；删除或保存失败抛 `.undoFailed`，此时账本不变、记录保留。
    func undo() async throws -> BillImportUndoResult {
        guard availableInfo() != nil else {
            notifyChange()
            throw BillImportUndoError.nothingToUndo
        }
        await DataOperationActivity.letInterfaceUpdate()
        let url = idsURL
        let ids = await Task.detached(priority: .userInitiated) {
            BillImportUndoService.readIDs(at: url)
        }.value
        // 后台读的时候记录可能已被丢弃（例如退出登录时从本机清除）：不再按内存里的副本删
        guard let ids, fileManager.fileExists(atPath: url.path) else {
            discard()
            throw BillImportUndoError.nothingToUndo
        }
        let createdCategories = readCreatedCategories()
        let result = try deleteTransactions(withIDs: Set(ids))
        deleteUnusedCategories(createdCategories)
        discard()
        return result
    }

    /// 在一个 context 里删掉 ID 在集合里的收支，撤回它们对余额的影响，一次保存。
    ///
    /// - Parameter ids: 要删的流水 ID。
    /// - Returns: 删掉了几笔，以及还在账本里但删不了、被跳过的几笔。
    /// - Throws: 读取或保存失败时抛 `.undoFailed`，本 context 的修改全部回滚。
    func deleteTransactions(withIDs ids: Set<UUID>) throws -> BillImportUndoResult {
        let context = container.makeManualSaveContext()
        var removed = 0
        var found = 0
        do {
            let targets = try context.fetch(AccountTransaction.bookkeepingEntriesDescriptor(includesKeptApart: true))
                .filter { ids.contains($0.id) }
            found = targets.count
            BackupBatching.forEachChunk(of: targets) { chunk in
                for transaction in chunk {
                    // 每一笔要么整笔删掉并撤回余额，要么一点不动：按正常路径删不了的（改到了停用账户、币种不同）跳过
                    do {
                        try LocalExpenseRepository.deleteTransactionsReversingBalances([transaction], in: context)
                        removed += 1
                    } catch {
                        continue
                    }
                }
            }
            if context.hasChanges {
                try context.saveOrRollback(beforeSave: beforeSave)
            }
        } catch {
            context.rollback()
            throw BillImportUndoError.undoFailed
        }
        return BillImportUndoResult(removed: removed, skipped: found - removed)
    }

    /// 删掉这次导入新建的分类里还在、又没有任何账在用的；走正常的删分类路径（同步登记墓碑）。
    ///
    /// 删分类失败不影响已经删掉的流水：这个分类就留着，用户可以在分类管理里自己删。
    ///
    /// - Parameter categories: 这次导入新建的分类。
    /// - Returns: 删掉了几个。
    @discardableResult
    func deleteUnusedCategories(_ categories: [BillImportCreatedCategory]) -> Int {
        guard !categories.isEmpty else { return 0 }
        let repository = LocalCategoryRepository(container: container)
        var removed = 0
        for category in categories {
            let direction = BillImportLedgerStore.entryType(of: category.kind)
            do {
                let impact = try repository.deletionImpact(key: category.key, direction: direction)
                guard impact.transactionCount == 0 else { continue }
                // 没有流水可迁，目标只是形式；分类已经不在时 delete 抛错，跳过
                try repository.delete(
                    key: category.key,
                    direction: direction,
                    transactions: .migrate(to: BookkeepingCategoryKey.other),
                    now: now()
                )
                removed += 1
            } catch {
                continue
            }
        }
        return removed
    }

    /// 删掉记录；尽力而为。退出登录从本机清除、撤销用完后调用。
    func discard() {
        removeFiles()
        notifyChange()
    }

    // MARK: - 文件

    /// 摘要文件。
    private var infoURL: URL { directory.appending(path: "last-import-info.json") }

    /// 这批流水 ID 的文件。
    private var idsURL: URL { directory.appending(path: "last-import-ids.json") }

    /// 新建的分类的文件；没新建过分类（或旧记录）时不存在。
    private var categoriesURL: URL { directory.appending(path: "last-import-categories.json") }

    /// 删掉记录文件。
    private func removeFiles() {
        try? fileManager.removeItem(at: infoURL)
        try? fileManager.removeItem(at: idsURL)
        try? fileManager.removeItem(at: categoriesURL)
    }

    /// 读出这次导入新建的分类；没有文件或读不出为空。
    private func readCreatedCategories() -> [BillImportCreatedCategory] {
        guard let data = try? Data(contentsOf: categoriesURL) else { return [] }
        return (try? JSONDecoder().decode([BillImportCreatedCategory].self, from: data)) ?? []
    }

    /// 读出这批流水 ID；读不到或坏了为 nil。可以在后台线程调用。
    nonisolated private static func readIDs(at url: URL) -> [UUID]? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return autoreleasepool {
            try? JSONDecoder().decode([UUID].self, from: data)
        }
    }

    /// 通知设置页的入口刷新。
    private func notifyChange() {
        NotificationCenter.default.post(name: .billImportUndoDidChange, object: nil)
    }

    /// 生产容器放在 Application Support；内存容器（预览、UI 自动化）用按进程隔离的临时目录，免得残留串到下一次启动。
    private static func defaultDirectory(for container: ModelContainer) -> URL {
        if container.configurations.contains(where: \.isStoredInMemoryOnly) {
            return FileManager.default.temporaryDirectory.appending(
                path: "bill-import-undo-\(ProcessInfo.processInfo.processIdentifier)",
                directoryHint: .isDirectory
            )
        }
        return URL.applicationSupportDirectory
            .appending(path: "BillImportUndo", directoryHint: .isDirectory)
    }
}
