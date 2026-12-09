import Foundation
import SwiftData

/// 可以被撤销的整体数据操作。
nonisolated enum DataUndoOperation: String, Codable, Sendable {
    /// 从备份恢复（整体替换本地数据）。
    case restore

    /// 清除所有数据。
    case reset
}

/// 撤销功能的固定规则。
nonisolated enum DataUndoPolicy {
    /// 快照的保留天数；超过后自动失效并删除。
    static let retentionDays = 7

    /// 快照的保留时长（秒）。
    static let retention = TimeInterval(retentionDays) * 24 * 60 * 60
}

/// 操作执行前保存的完整数据快照，撤销时用它整体还原。
///
/// 只保留最近一次操作的快照；新的操作会覆盖旧快照。
nonisolated struct DataUndoSnapshot: Codable, Equatable, Sendable {
    /// 产生这份快照的操作类型，决定入口与提示文案。
    let operation: DataUndoOperation

    /// 操作发生的时间，也是保留期的起点。
    let createdAt: Date

    /// 操作执行前的全部业务数据。
    let backup: BackupFile

    /// 快照失效时间；到达后不再允许撤销。
    var expiresAt: Date { createdAt.addingTimeInterval(DataUndoPolicy.retention) }

    /// 撤销后会回来的账户数量。
    var accountCount: Int { backup.accounts.count }

    /// 撤销后会回来的流水数量。
    var transactionCount: Int { backup.transactions.count }

    /// 入口和确认提示用到的摘要。
    var info: DataUndoSnapshotInfo {
        DataUndoSnapshotInfo(
            operation: operation,
            createdAt: createdAt,
            accountCount: accountCount,
            transactionCount: transactionCount
        )
    }
}

/// 撤销快照的摘要：入口和确认提示只用到这些，和完整快照分开存成一个小文件。
///
/// 进入设置页时只读这个小文件，不用解码几十 MB 的完整快照；真正撤销时才读完整快照。
nonisolated struct DataUndoSnapshotInfo: Codable, Equatable, Sendable {
    /// 产生快照的操作类型。
    let operation: DataUndoOperation

    /// 操作发生的时间，也是保留期的起点。
    let createdAt: Date

    /// 撤销后会回来的账户数量。
    let accountCount: Int

    /// 撤销后会回来的流水数量。
    let transactionCount: Int

    /// 快照失效时间；到达后不再允许撤销。
    var expiresAt: Date { createdAt.addingTimeInterval(DataUndoPolicy.retention) }
}

/// 撤销边界产生的错误。
enum DataUndoError: Error, Equatable {
    /// 操作前的快照无法生成或保存；操作未执行，数据保持原样。
    case snapshotFailed

    /// 没有可用快照（从未操作、已撤销或已过期）。
    case nothingToUndo

    /// 还原快照失败；数据保持撤销前的状态，快照仍然保留。
    case undoFailed
}

extension Notification.Name {
    /// 撤销快照被创建、使用或删除后发出，入口据此刷新显隐。
    static let dataUndoSnapshotDidChange = Notification.Name("DataUndoSnapshotDidChange")
}

/// 在主 actor 上管理「操作前存快照 → 保留期内整体还原」的撤销服务。
///
/// 快照先写入待定文件，操作成功后才转正：操作失败时旧快照原样保留，
/// 不会出现「数据没变、可撤销的内容却被换掉」的状态。
/// 撤销复用备份恢复的整体替换，因此操作之后新增或修改的内容会被快照覆盖。
///
/// 每份快照旁边另存一个摘要文件（`DataUndoSnapshotInfo`），入口只读摘要；
/// 旧版本留下的快照没有摘要时，读一次完整快照补写。
@MainActor
final class DataUndoService {
    /// 应用或测试持有的完整本地财务容器。
    private let container: ModelContainer

    /// 快照所在目录；测试注入隔离目录。
    private let directory: URL

    /// 时间源；测试注入固定时间以覆盖保留期边界。
    private let now: () -> Date

    /// 测试可注入的还原保存前故障点；生产环境默认为空操作。
    private let beforeSave: () throws -> Void

    /// 文件系统操作边界。
    private let fileManager: FileManager

    /// 撤销还原备份时写入账本币种的本机存储。
    private let defaults: UserDefaults

    /// 创建撤销服务。
    ///
    /// - Parameters:
    ///   - container: 应用或测试持有的完整本地财务容器。
    ///   - directory: 快照目录；默认按容器是否为内存存储自动选择。
    ///   - now: 时间源，用于快照时间与保留期判断。
    ///   - beforeSave: 撤销还原保存前执行的故障注入点。
    ///   - fileManager: 文件系统操作边界。
    ///   - defaults: 撤销还原备份时写入账本币种的本机存储；测试时可注入隔离实例。
    init(
        container: ModelContainer,
        directory: URL? = nil,
        now: @escaping () -> Date = { .now },
        beforeSave: @escaping () throws -> Void = {},
        fileManager: FileManager = .default,
        defaults: UserDefaults = .standard
    ) {
        self.container = container
        self.directory = directory ?? Self.defaultDirectory(for: container)
        self.now = now
        self.beforeSave = beforeSave
        self.fileManager = fileManager
        self.defaults = defaults
    }

    // MARK: - 操作前存快照

    /// 先保存当前数据的快照，再执行会整体改写数据的操作；全程同步，在主线程上一次做完。
    ///
    /// 已绑定云端同步的清除走这里（清除动作要在同步流程里同步执行）；界面上的其他入口用 `performResponsively`。
    /// 账本本来就是空的时候执行清除不产生新快照，
    /// 避免连续清除两次把上一份还有内容的快照换成空快照。
    ///
    /// - Parameters:
    ///   - operation: 即将执行的操作类型。
    ///   - work: 实际改写数据的动作。
    /// - Throws: 快照失败抛出 `DataUndoError.snapshotFailed`（此时 `work` 不会执行）；
    ///   `work` 自身的错误原样抛出，旧快照保持不变。
    func perform(_ operation: DataUndoOperation, _ work: () throws -> Void) throws {
        let backup = try readCurrentData()
        if Self.skipsSnapshot(operation, backup: backup) {
            try work()
            return
        }
        try writePendingSynchronously(DataUndoSnapshot(operation: operation, createdAt: now(), backup: backup))
        try runAndCommit(work)
    }

    /// 和 `perform` 相同，但快照的编码和写盘放到后台线程，期间主线程可以更新界面。
    ///
    /// 读当前数据和执行 `work` 仍在主线程上同步完成。快照写盘期间如果别处保存过数据，
    /// 后台写好的快照可能已经不是操作前的最新状态，这时在主线程上同步重拍一次，
    /// 保证快照就是 `work` 开始前那一刻的数据。
    ///
    /// - Parameters:
    ///   - operation: 即将执行的操作类型。
    ///   - work: 实际改写数据的动作；同步执行，中途不让出主线程。
    /// - Throws: 同 `perform`。
    func performResponsively(_ operation: DataUndoOperation, _ work: () throws -> Void) async throws {
        await DataOperationActivity.letInterfaceUpdate()
        let watcher = StoreSaveWatcher(container: container)
        defer { watcher.stop() }

        let backup = try readCurrentData()
        if Self.skipsSnapshot(operation, backup: backup) {
            try work()
            return
        }

        let snapshot = DataUndoSnapshot(operation: operation, createdAt: now(), backup: backup)
        let files = SnapshotFiles(directory: directory, snapshot: pendingURL, info: pendingInfoURL)
        do {
            try await Task.detached(priority: .userInitiated) {
                try files.write(snapshot)
            }.value
        } catch {
            removePendingFiles()
            throw DataUndoError.snapshotFailed
        }

        if watcher.sawSave {
            // 写盘期间别处保存过数据：丢掉这份，同步重拍；从重拍到 `work` 结束都不再让出主线程
            watcher.stop()
            removePendingFiles()
            try perform(operation, work)
            return
        }
        watcher.stop()
        try runAndCommit(work)
    }

    /// 读取当前全部业务数据作为快照内容。
    ///
    /// - Throws: 读取或校验失败时抛出 `DataUndoError.snapshotFailed`。
    private func readCurrentData() throws -> BackupFile {
        do {
            return try BackupExportService(container: container, now: now).makeSnapshot()
        } catch {
            throw DataUndoError.snapshotFailed
        }
    }

    /// 账本本来就空时清除不留快照，免得把上一份还有内容的快照换成空快照。
    private static func skipsSnapshot(_ operation: DataUndoOperation, backup: BackupFile) -> Bool {
        operation == .reset && backup.accounts.isEmpty && backup.transactions.isEmpty
    }

    /// 在主线程上把快照写成待定文件。
    ///
    /// - Throws: 写入失败时抛出 `DataUndoError.snapshotFailed`，并清掉写了一半的待定文件。
    private func writePendingSynchronously(_ snapshot: DataUndoSnapshot) throws {
        do {
            try SnapshotFiles(directory: directory, snapshot: pendingURL, info: pendingInfoURL).write(snapshot)
        } catch {
            removePendingFiles()
            throw DataUndoError.snapshotFailed
        }
    }

    /// 执行操作；成功后待定快照转正，失败时丢掉待定快照、原样抛错。
    private func runAndCommit(_ work: () throws -> Void) throws {
        do {
            try work()
        } catch {
            removePendingFiles()
            throw error
        }

        // 操作已生效，待定快照转正并覆盖上一份快照。
        // 先删旧摘要再换快照、最后放新摘要：中途被打断时最多是「有快照没摘要」，读的时候会补写，
        // 不会出现摘要和快照对不上。
        try? fileManager.removeItem(at: infoURL)
        try? fileManager.removeItem(at: snapshotURL)
        try? fileManager.moveItem(at: pendingURL, to: snapshotURL)
        try? fileManager.moveItem(at: pendingInfoURL, to: infoURL)
        notifyChange()
    }

    // MARK: - 读取快照

    /// 当前仍在保留期内的快照摘要；只读小文件，不解码完整快照。
    ///
    /// 旧版本留下的快照没有摘要时，在这里同步读一次完整快照补写摘要；
    /// 界面上请用 `loadSnapshotInfo()`，补写放在后台线程。过期或损坏的快照会被顺手删除。
    func availableSnapshotInfo() -> DataUndoSnapshotInfo? {
        switch storedInfo() {
        case .none:
            return nil
        case let .available(info):
            return info
        case .missing:
            return adoptRebuiltInfo(Self.readSnapshot(at: snapshotURL)?.info)
        }
    }

    /// 当前仍在保留期内的快照摘要；旧快照缺摘要时在后台线程读完整快照补写，不卡主线程。
    func loadSnapshotInfo() async -> DataUndoSnapshotInfo? {
        switch storedInfo() {
        case .none:
            return nil
        case let .available(info):
            return info
        case .missing:
            break
        }
        let url = snapshotURL
        let rebuilt = await Task.detached(priority: .utility) {
            DataUndoService.readSnapshot(at: url)?.info
        }.value
        // 等待期间快照可能被新操作换掉或被删除：以当前文件状态为准
        switch storedInfo() {
        case .none:
            return nil
        case let .available(info):
            return info
        case .missing:
            return adoptRebuiltInfo(rebuilt)
        }
    }

    /// 当前仍在保留期内的完整快照；过期或损坏的快照会被顺手删除。
    func availableSnapshot() -> DataUndoSnapshot? {
        guard let snapshot = Self.readSnapshot(at: snapshotURL), now() < snapshot.expiresAt else {
            removeSnapshotFiles()
            return nil
        }
        return snapshot
    }

    /// 摘要文件的读取结果。
    private enum StoredInfo {
        /// 没有快照，或摘要显示已过期（已顺手删除）。
        case none

        /// 摘要可用且在保留期内。
        case available(DataUndoSnapshotInfo)

        /// 有快照但没有可读的摘要（旧版本留下的，或转正时被打断）。
        case missing
    }

    /// 只看摘要文件判断快照状态；过期的快照和摘要一起删除。
    private func storedInfo() -> StoredInfo {
        guard fileManager.fileExists(atPath: snapshotURL.path) else {
            // 没有快照时残留的摘要没有意义
            try? fileManager.removeItem(at: infoURL)
            return .none
        }
        guard let data = try? Data(contentsOf: infoURL),
              let info = try? BackupFileEncoding.makeDecoder().decode(DataUndoSnapshotInfo.self, from: data)
        else { return .missing }
        guard now() < info.expiresAt else {
            removeSnapshotFiles()
            return .none
        }
        return .available(info)
    }

    /// 采用从完整快照补出来的摘要：在保留期内就写成摘要文件，读不出来或已过期就删除快照。
    private func adoptRebuiltInfo(_ info: DataUndoSnapshotInfo?) -> DataUndoSnapshotInfo? {
        guard let info, now() < info.expiresAt else {
            removeSnapshotFiles()
            return nil
        }
        if let data = try? BackupFileEncoding.makeCompactEncoder().encode(info) {
            try? data.write(to: infoURL, options: .atomic)
        }
        return info
    }

    /// 读取并解码完整快照；读不到或解码失败时为 `nil`。可以在后台线程调用。
    nonisolated private static func readSnapshot(at url: URL) -> DataUndoSnapshot? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return autoreleasepool {
            try? BackupFileEncoding.makeDecoder().decode(DataUndoSnapshot.self, from: data)
        }
    }

    // MARK: - 撤销

    /// 用快照整体还原数据；成功后删除快照，撤销本身不能再被撤销。全程同步。
    ///
    /// - Throws: 没有可用快照抛出 `.nothingToUndo`；还原失败抛出 `.undoFailed`，
    ///   此时数据保持撤销前的状态，快照仍可再次使用。
    func undo() throws {
        guard let snapshot = availableSnapshot() else {
            notifyChange()
            throw DataUndoError.nothingToUndo
        }
        try restore(snapshot)
    }

    /// 和 `undo` 相同，但读取和解码完整快照放在后台线程；校验和写入仍在主线程上一次完成。
    ///
    /// - Throws: 同 `undo`。
    func undoResponsively() async throws {
        await DataOperationActivity.letInterfaceUpdate()
        let url = snapshotURL
        let snapshot = await Task.detached(priority: .userInitiated) {
            DataUndoService.readSnapshot(at: url)
        }.value
        guard let snapshot, now() < snapshot.expiresAt else {
            removeSnapshotFiles()
            notifyChange()
            throw DataUndoError.nothingToUndo
        }
        await Task.yield()
        // 后台解码期间快照可能已被丢弃（例如退出登录时抹掉本机数据）：不再用内存里的副本写回
        guard fileManager.fileExists(atPath: url.path) else {
            notifyChange()
            throw DataUndoError.nothingToUndo
        }
        try restore(snapshot)
    }

    /// 用快照整体替换当前数据，成功后删除快照。
    ///
    /// - Throws: 还原失败抛出 `.undoFailed`，快照保留。
    private func restore(_ snapshot: DataUndoSnapshot) throws {
        do {
            try BackupImportService(container: container, beforeSave: beforeSave, defaults: defaults).restore(
                BackupImportPlan(backup: snapshot.backup, replacesExistingData: true)
            )
        } catch {
            throw DataUndoError.undoFailed
        }
        discardSnapshot()
    }

    /// 删除当前快照；尽力而为，失败不向调用方抛错。
    func discardSnapshot() {
        removeSnapshotFiles()
        removePendingFiles()
        notifyChange()
    }

    // MARK: - 文件

    /// 已转正、可用于撤销的快照文件。
    private var snapshotURL: URL { directory.appending(path: "last-operation.json") }

    /// 已转正快照的摘要文件。
    private var infoURL: URL { directory.appending(path: "last-operation-info.json") }

    /// 操作尚未确认成功时的待定快照文件。
    private var pendingURL: URL { directory.appending(path: "pending-operation.json") }

    /// 待定快照的摘要文件。
    private var pendingInfoURL: URL { directory.appending(path: "pending-operation-info.json") }

    /// 删除已转正的快照和摘要。
    private func removeSnapshotFiles() {
        try? fileManager.removeItem(at: infoURL)
        try? fileManager.removeItem(at: snapshotURL)
    }

    /// 删除待定快照和摘要。
    private func removePendingFiles() {
        try? fileManager.removeItem(at: pendingURL)
        try? fileManager.removeItem(at: pendingInfoURL)
    }

    /// 一份快照及其摘要的写入位置；不绑定主 actor，可以在后台线程写盘。
    private nonisolated struct SnapshotFiles: Sendable {
        /// 快照所在目录，写入前确保存在。
        let directory: URL

        /// 完整快照文件。
        let snapshot: URL

        /// 摘要文件。
        let info: URL

        /// 用紧凑 JSON 原子写入完整快照，再写摘要。
        ///
        /// - Parameter value: 要写入的快照。
        /// - Throws: 建目录、编码或写盘失败时抛出。
        func write(_ value: DataUndoSnapshot) throws {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = BackupFileEncoding.makeCompactEncoder()
            try autoreleasepool {
                try encoder.encode(value).write(to: snapshot, options: .atomic)
            }
            try encoder.encode(value.info).write(to: info, options: .atomic)
        }
    }

    /// 通知入口刷新显隐。
    private func notifyChange() {
        NotificationCenter.default.post(name: .dataUndoSnapshotDidChange, object: nil)
    }

    /// 生产容器把快照放在 Application Support；内存容器（预览、UI 自动化）
    /// 使用按进程隔离的临时目录，避免残留快照串到下一次启动。
    private static func defaultDirectory(for container: ModelContainer) -> URL {
        if container.configurations.contains(where: \.isStoredInMemoryOnly) {
            return FileManager.default.temporaryDirectory.appending(
                path: "undo-snapshot-\(ProcessInfo.processInfo.processIdentifier)",
                directoryHint: .isDirectory
            )
        }
        return URL.applicationSupportDirectory
            .appending(path: "UndoSnapshot", directoryHint: .isDirectory)
    }
}
