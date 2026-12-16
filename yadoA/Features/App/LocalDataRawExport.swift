import Foundation

/// 账本打不开时，把原始账本文件只读复制出来打成 zip，交给系统分享面板。
///
/// 只对账本文件做 `copyItem`，复制品放在临时目录里；账本所在目录下的任何文件都不移动、不删除、不改写。
/// 文件内是全部账本、没有加密，界面上必须先让用户确认。
nonisolated enum LocalDataRawExport {
    /// 导出失败的原因；界面只显示通用文案，不带路径。
    enum ExportError: Error, Equatable {
        /// 账本文件不存在。
        case storeMissing
        /// 复制账本文件到临时目录失败（例如空间不足）。
        case copyFailed
        /// 打包 zip 失败。
        case archiveFailed
    }

    /// 导出用的临时根目录；每次导出前整个清掉，分享面板关闭后也清掉。
    static var defaultExportRoot: URL {
        FileManager.default.temporaryDirectory
            .appending(path: "raw-ledger-export", directoryHint: .isDirectory)
    }

    /// 复制账本文件（含存在的 `-wal`、`-shm`）并打成 zip。
    ///
    /// 先清掉 `exportRoot` 里上次可能残留的导出（例如分享时 App 被杀），再在 `exportRoot/<UUID>/` 下暂存复制品、
    /// 用 `NSFileCoordinator` 的 `.forUploading` 打包，最后删掉暂存目录，只留下 zip。
    /// 会做文件读写，请在主线程之外调用。
    /// - Parameters:
    ///   - storeURL: 账本文件 `accounts.store` 的位置。
    ///   - exportRoot: 导出用的临时根目录；测试传入隔离目录。
    ///   - now: 文件名里的时间。
    ///   - fileManager: 文件操作使用的管理器。
    /// - Returns: 生成的 zip 文件地址，文件名形如 `yadoA-raw-ledger-2026-12-08-0930.zip`。
    /// - Throws: 账本不存在时 `.storeMissing`；复制失败时 `.copyFailed`；打包失败时 `.archiveFailed`。
    static func makeArchive(
        storeURL: URL,
        exportRoot: URL = defaultExportRoot,
        now: Date = .now,
        fileManager: FileManager = .default
    ) throws -> URL {
        try? fileManager.removeItem(at: exportRoot)
        guard fileManager.fileExists(atPath: storeURL.path(percentEncoded: false)) else {
            throw ExportError.storeMissing
        }

        let baseName = "yadoA-raw-ledger-\(BackupExportService.fileNameTimestamp(for: now))"
        let workDirectory = exportRoot.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let stagingDirectory = workDirectory.appending(path: baseName, directoryHint: .isDirectory)
        let archiveURL = workDirectory.appending(path: "\(baseName).zip")

        // 只复制、不移动：账本目录里的文件保持原样。
        let storeName = storeURL.lastPathComponent
        let sourceDirectory = storeURL.deletingLastPathComponent()
        let fileNames = [storeName, "\(storeName)-wal", "\(storeName)-shm"]
        do {
            try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
            for fileName in fileNames {
                let source = sourceDirectory.appending(path: fileName)
                guard fileManager.fileExists(atPath: source.path(percentEncoded: false)) else { continue }
                try fileManager.copyItem(at: source, to: stagingDirectory.appending(path: fileName))
            }
        } catch {
            try? fileManager.removeItem(at: stagingDirectory)
            throw ExportError.copyFailed
        }
        defer { try? fileManager.removeItem(at: stagingDirectory) }

        // `.forUploading` 给出的 zip 只在回调里有效，必须在回调里复制出来。
        var coordinatorError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(
            readingItemAt: stagingDirectory,
            options: .forUploading,
            error: &coordinatorError
        ) { zippedURL in
            do {
                try fileManager.copyItem(at: zippedURL, to: archiveURL)
            } catch {
                copyError = error
            }
        }
        guard coordinatorError == nil, copyError == nil,
              fileManager.fileExists(atPath: archiveURL.path(percentEncoded: false))
        else {
            try? fileManager.removeItem(at: archiveURL)
            throw ExportError.archiveFailed
        }
        return archiveURL
    }

    /// 删掉导出用的临时根目录；尽力而为，失败不抛错。
    ///
    /// - Parameter root: 导出用的临时根目录，默认 `defaultExportRoot`。
    static func removeExports(at root: URL = defaultExportRoot) {
        try? FileManager.default.removeItem(at: root)
    }
}
