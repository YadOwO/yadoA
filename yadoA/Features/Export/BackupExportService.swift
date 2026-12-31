import Foundation
import SwiftData

/// 备份导出边界产生的错误。
///
/// 错误不携带可展示的记录细节；用户界面只呈现通用失败文案，
/// 避免把财务数据细节泄露到弹窗或日志之外的位置。
/// 不绑定主 actor：编码和写盘在后台线程进行，也要能抛出这些错误。
nonisolated enum BackupExportError: Error, Equatable {
    /// 某条流水无法通过持久化字段矩阵校验；关联值为该流水 UUID，仅供诊断。
    case recordUnreadable(UUID)

    /// 备份 JSON 编码失败。
    case encodingFailed

    /// 写入阶段失败（含目录创建与原子写盘）。
    case writeFailed
}

/// 串行完成「清扫 → 读取 → 校验 → 编码 → 原子写盘」的备份导出服务。
///
/// 完整优先：任何一条记录不可靠时整次导出失败，不产出部分备份文件。
/// 每次导出通过新建 context 读取，保证单一时间点一致的快照；
/// 编辑发生在快照之后的内容不会进入本次备份，`exportedAt` 即备份边界。
/// 读取和校验要访问 SwiftData 模型，在主线程上一次做完；编码和写盘可以放到后台线程（`exportResponsively`）。
@MainActor
final class BackupExportService {
    /// 应用或测试持有的完整本地财务容器。
    private let container: ModelContainer

    /// 导出文件的输出目录；测试注入隔离目录避免并行用例互相污染。
    private let exportDirectory: URL

    /// 导出时间源；测试注入固定时间以获得确定性文件名。
    private let now: () -> Date

    /// 测试可注入的写入前故障点；生产环境默认为空操作。
    private let beforeWrite: () throws -> Void

    /// 文件系统操作边界，测试可注入隔离实现。
    private let fileManager: FileManager

    /// 创建备份导出服务。
    ///
    /// - Parameters:
    ///   - container: 应用或测试持有的完整本地财务容器。
    ///   - exportDirectory: 导出文件输出目录；默认使用 `tmp/exports/`。
    ///   - now: 导出时间源，用于信封时间戳与文件名。
    ///   - beforeWrite: 编码完成后、写盘前执行的故障注入点。
    ///   - fileManager: 文件系统操作边界。
    init(
        container: ModelContainer,
        exportDirectory: URL? = nil,
        now: @escaping () -> Date = { .now },
        beforeWrite: @escaping () throws -> Void = {},
        fileManager: FileManager = .default
    ) {
        self.container = container
        self.exportDirectory = exportDirectory
            ?? FileManager.default.temporaryDirectory
                .appending(path: "exports", directoryHint: .isDirectory)
        self.now = now
        self.beforeWrite = beforeWrite
        self.fileManager = fileManager
    }

    /// 执行完整导出并返回写好的备份文件 URL；全程在主线程上同步完成。
    ///
    /// - Returns: 原子写入完成的备份文件地址。
    /// - Throws: 任一流水校验失败、编码失败或写盘失败时抛出
    ///   `BackupExportError`；失败路径不会在输出目录留下任何文件。
    func export() throws -> URL {
        sweepStaleExports()
        let exportedAt = now()
        let backup = try makeBackup(exportedAt: exportedAt)
        let data = try Self.encode(backup)
        try runBeforeWrite()

        let fileURL = makeFileURL(exportedAt: exportedAt)
        do {
            try fileManager.createDirectory(
                at: exportDirectory,
                withIntermediateDirectories: true
            )
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // 原子写入失败时也清扫可能由 Foundation 留下的临时文件。
            sweepStaleExports()
            throw BackupExportError.writeFailed
        }
        return fileURL
    }

    /// 和 `export` 相同，但编码和写盘放到后台线程，主线程只负责读取和校验。
    ///
    /// 开始前先让出一小段时间，让「准备中」的状态画出来。读取仍在一次同步执行里完成，备份是同一时间点的数据。
    ///
    /// - Returns: 原子写入完成的备份文件地址。
    /// - Throws: 同 `export`。
    func exportResponsively() async throws -> URL {
        await DataOperationActivity.letInterfaceUpdate()
        sweepStaleExports()
        let exportedAt = now()
        let backup = try makeBackup(exportedAt: exportedAt)
        let data = try await Task.detached(priority: .userInitiated) {
            try BackupExportService.encode(backup)
        }.value
        try runBeforeWrite()

        let fileURL = makeFileURL(exportedAt: exportedAt)
        let directory = exportDirectory
        nonisolated(unsafe) let fileManager = fileManager
        do {
            try await Task.detached(priority: .userInitiated) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: fileURL, options: .atomic)
            }.value
        } catch {
            // 原子写入失败时也清扫可能由 Foundation 留下的临时文件。
            sweepStaleExports()
            throw BackupExportError.writeFailed
        }
        return fileURL
    }

    /// 执行写盘前故障点；失败映射为写入错误。
    private func runBeforeWrite() throws {
        do {
            try beforeWrite()
        } catch {
            throw BackupExportError.writeFailed
        }
    }

    /// 读取并校验当前全部业务数据，返回不落盘的备份信封。
    ///
    /// 供撤销快照等应用内用途复用导出的一致性读取与完整性校验。
    ///
    /// - Returns: 以当前时间源为导出时间的完整备份信封。
    /// - Throws: 任一流水校验失败时抛出 `BackupExportError`。
    func makeSnapshot() throws -> BackupFile {
        try makeBackup(exportedAt: now())
    }

    /// 删除分享面板关闭后的导出文件；尽力而为，失败不向调用方抛错。
    func removeExportedFile(at url: URL) {
        try? fileManager.removeItem(at: url)
    }

    /// 清扫输出目录中的全部残留文件。
    ///
    /// 在每次导出开始与启动期调用，覆盖分享面板打开期间进程被杀、
    /// 关闭回调未执行的残留场景。
    func sweepStaleExports() {
        Self.removeFiles(in: exportDirectory, fileManager: fileManager)
    }

    /// 删掉目录里的全部普通文件（不进子目录）；尽力而为，目录不存在或删除失败都不报错。
    ///
    /// 备份导出和 Excel 导出（`ExcelExportService`）清扫各自的临时目录时共用。
    ///
    /// - Parameters:
    ///   - directory: 要清扫的目录。
    ///   - fileManager: 文件系统操作边界。
    static func removeFiles(in directory: URL, fileManager: FileManager) {
        let fileURLs = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey]
        )) ?? []
        for fileURL in fileURLs
        where (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            try? fileManager.removeItem(at: fileURL)
        }
    }

    /// 在单一新鲜 context 中读取、校验并组装备份信封。
    private func makeBackup(exportedAt: Date) throws -> BackupFile {
        let context = container.makeManualSaveContext()

        // 先转成值快照再排序：几万条流水排序要比较几十万次，读值类型的字段比读 SwiftData 模型快得多。
        // 排序键和以前一样（时间，再按 UUID 字符串），输出顺序不变。
        let accounts = try context.fetch(FetchDescriptor<Account>())
            .map(BackupAccount.init)
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.uuidString < rhs.id.uuidString
            }

        // 完整优先：展示层允许跳过坏行，导出必须整体失败。
        let transactionModels = try context.fetch(FetchDescriptor<AccountTransaction>())
        var unreadable: [BackupTransaction] = []
        let transactions = BackupBatching.map(transactionModels) { transaction in
            let snapshot = BackupTransaction(transaction)
            do {
                _ = try transaction.validatedPayload()
            } catch {
                unreadable.append(snapshot)
            }
            return snapshot
        }.sorted(by: Self.isOrderedBefore)
        // 有多条坏行时报排在最前面的那条，和逐条按顺序校验的结果一致
        if let first = unreadable.min(by: Self.isOrderedBefore) {
            throw BackupExportError.recordUnreadable(first.id)
        }

        let categories = try context.fetch(FetchDescriptor<BookkeepingCategory>()).sorted { lhs, rhs in
            if lhs.directionRawValue != rhs.directionRawValue {
                return lhs.directionRawValue < rhs.directionRawValue
            }
            if lhs.sortIndex != rhs.sortIndex { return lhs.sortIndex < rhs.sortIndex }
            return lhs.key < rhs.key
        }

        let recurringRules = try context.fetch(FetchDescriptor<RecurringRule>()).sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        let subscriptions = try context.fetch(FetchDescriptor<UserSubscription>()).sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        let budgets = try context.fetch(FetchDescriptor<SpendingBudget>()).sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        let smallLedgers = try context.fetch(FetchDescriptor<SmallLedger>()).sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        // 流水或小账本已经不在的关系不写进文件：同步时旧版 App 删了流水会留下这种空关系
        let smallLedgerIDs = Set(smallLedgers.map(\.id))
        let transactionIDs = Set(transactions.map(\.id))
        let smallLedgerLinks = try context.fetch(FetchDescriptor<SmallLedgerLink>())
            .filter { smallLedgerIDs.contains($0.smallLedgerID) && transactionIDs.contains($0.id) }
            .sorted { $0.id.uuidString < $1.id.uuidString }

        let preference = try context.canonicalBookkeepingPreference()
        return BackupFile(
            exportedAt: exportedAt,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
                as? String ?? "0",
            appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion")
                as? String ?? "0",
            accounts: accounts,
            transactions: transactions,
            bookkeepingPreference: preference.map(BackupBookkeepingPreference.init),
            categories: categories.map(BackupCategory.init),
            recurringRules: recurringRules.map(BackupRecurringRule.init),
            subscriptions: subscriptions.map(BackupSubscription.init),
            budgets: budgets.map(BackupBudget.init),
            smallLedgers: smallLedgers.map(BackupSmallLedger.init),
            smallLedgerLinks: smallLedgerLinks.map(BackupSmallLedgerLink.init)
        )
    }

    /// 流水在备份里的顺序：保存时间在前的在前，同一时间按 UUID 字符串。
    private static func isOrderedBefore(_ lhs: BackupTransaction, _ rhs: BackupTransaction) -> Bool {
        if lhs.savedAt != rhs.savedAt { return lhs.savedAt < rhs.savedAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    /// 使用固定策略编码信封；编码失败映射为领域错误。可以在后台线程调用。
    ///
    /// 用户导出的文件保持缩进、键排序的格式，便于人工检查；格式不随这次改动变化。
    nonisolated private static func encode(_ backup: BackupFile) throws -> Data {
        do {
            return try autoreleasepool {
                try BackupFileEncoding.makeEncoder().encode(backup)
            }
        } catch {
            throw BackupExportError.encodingFailed
        }
    }

    /// 备份文件名里的时间格式器：UTC、固定格式，只建一次。DateFormatter 只读格式化可以跨线程用。
    nonisolated private static let fileNameDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    /// 生成确定性的备份文件名：产品名 + 日期到分钟，规避同日重复导出重名。
    private func makeFileURL(exportedAt: Date) -> URL {
        let fileName = "yadoA-backup-\(Self.fileNameTimestamp(for: exportedAt)).yadoabackup"
        return exportDirectory.appending(path: fileName)
    }

    /// 导出文件名里的时间：`yyyy-MM-dd-HHmm`，固定 en_US_POSIX、UTC，不随用户语言和时区变化。
    ///
    /// 备份导出和账本打不开时的原始文件导出共用，保证两种文件的命名一致。
    /// - Parameter date: 导出时间。
    /// - Returns: 精确到分钟的时间字符串，例如 `2026-12-08-0930`。
    nonisolated static func fileNameTimestamp(for date: Date) -> String {
        fileNameDateFormatter.string(from: date)
    }
}
