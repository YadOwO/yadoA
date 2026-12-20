import CoreData
import Foundation
import SwiftData

/// 账本打不开后，用 Core Data 只读地再读一次账本元数据，拿到真正的底层错误码，并比对格式版本、检查剩余空间。
///
/// SwiftData 对各种真实的打开失败（迁移失败、文件损坏、磁盘满等）一律只报 `SwiftDataError` 的错误码 1（编号里的 `SD-1`），
/// 看不出原因。所以失败之后再通过 Core Data 只读读取一次账本元数据，拿到 Cocoa / SQLite 的真实错误码；
/// 元数据读得出来时，再把它和已知的各个数据格式版本比对，区分「旧版本升级失败」和「认不出的格式」；
/// 另外检查账本所在磁盘的剩余空间。每种情况在错误编号里各有自己的错误码（见 `Finding`）。
/// 这里只读元数据和文件大小：不写、不移动、不删除账本文件，也不会在文件或目录不存在时新建。
/// 结果只用来取错误的域和错误码，不使用错误描述或路径。
nonisolated enum LocalDataStoreProbe {
    /// 探测发现、但不是系统错误的情况所用的自有错误域，编号里缩写为 `Probe`。
    static let findingDomain = "LocalDataProbe"

    /// 探测发现的、系统没有对应错误的情况；原始值就是编号里 `Probe-<code>` 的错误码。
    enum Finding: Int, Sendable {
        /// 账本是已知的旧格式版本：当前 App 需要先迁移，而迁移失败了。
        case olderFormat = 1

        /// 账本元数据和任何已知格式版本都对不上，例如由更新版本的 App 写入，或模型信息已损坏。
        case unknownFormat = 2

        /// 账本所在磁盘的剩余空间低于阈值（见 `minimumFreeBytes` 和 `diskSpaceFinding`）。
        case lowDiskSpace = 3

        /// 对应的错误，只带自有域和错误码，不带 userInfo。
        var error: NSError {
            NSError(domain: LocalDataStoreProbe.findingDomain, code: rawValue)
        }
    }

    /// 只读探测账本文件能否被 Core Data 识别，并比对它的格式版本。
    ///
    /// - Parameters:
    ///   - storeURL: 账本文件位置。
    ///   - schemaVersions: 每个已知格式版本包含的模型，顺序同 `FinanceMigrationPlan.schemas`，最后一项是当前版本。
    ///     这里不给默认值：`FinanceMigrationPlan` 默认隔离在主线程，不能在非隔离的默认参数里读取。
    ///   - fileManager: 用于判断文件是否存在，测试可注入。
    /// - Returns: 账本就是当前格式时为 nil；文件不存在时返回 `NSCocoaErrorDomain` / `NSFileReadNoSuchFileError`，
    ///   且不调用 Core Data；元数据读取失败时返回 Core Data 抛出的错误；读得出但格式不是当前版本时返回 `Finding` 的错误。
    static func probe(
        storeURL: URL,
        schemaVersions: [[any PersistentModel.Type]],
        fileManager: FileManager = .default
    ) -> NSError? {
        guard fileManager.fileExists(atPath: storeURL.path(percentEncoded: false)) else {
            return NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)
        }
        do {
            let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
                type: .sqlite,
                at: storeURL,
                options: [NSReadOnlyPersistentStoreOption: true]
            )
            return formatFinding(metadata: metadata, schemaVersions: schemaVersions)?.error
        } catch {
            return error as NSError
        }
    }

    /// 把账本元数据和各个已知格式版本的模型比对，判断账本是哪种格式。
    ///
    /// - Parameters:
    ///   - metadata: 只读读出的账本元数据。
    ///   - schemaVersions: 每个已知格式版本包含的模型，最后一项是当前版本。
    /// - Returns: 和当前版本兼容时为 nil；和更早的某个版本兼容时为 `.olderFormat`；都不兼容时为 `.unknownFormat`。
    ///   没有任何版本，或当前版本的模型构建不出来时也返回 nil：宁可跳过检查，也不报错误的结论。
    static func formatFinding(
        metadata: [String: Any],
        schemaVersions: [[any PersistentModel.Type]]
    ) -> Finding? {
        guard let currentModels = schemaVersions.last,
              let currentModel = NSManagedObjectModel.makeManagedObjectModel(for: currentModels)
        else {
            return nil
        }
        if currentModel.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) {
            return nil
        }
        let matchesOlderVersion = schemaVersions.dropLast().contains { models in
            guard let model = NSManagedObjectModel.makeManagedObjectModel(for: models) else {
                return false
            }
            return model.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
        }
        return matchesOlderVersion ? .olderFormat : .unknownFormat
    }

    /// 剩余空间的最低要求：100 MB。
    static let minimumFreeBytes: Int64 = 100 * 1024 * 1024

    /// 根据剩余空间和账本大小判断空间是否不足。
    ///
    /// SQLite 迁移和写 WAL 时大约需要再放下一份账本，再留出余量，所以要求剩余空间
    /// 不低于 `minimumFreeBytes` 和账本大小两倍中的较大值。
    /// - Parameters:
    ///   - availableBytes: 账本所在磁盘的剩余字节数；读不到时为 nil。
    ///   - storeBytes: 账本文件（含 `-wal`、`-shm`）的总字节数。
    /// - Returns: 空间不足时为 `.lowDiskSpace`；空间足够或读不到剩余空间时为 nil。
    static func diskSpaceFinding(availableBytes: Int64?, storeBytes: Int64) -> Finding? {
        guard let availableBytes else {
            return nil
        }
        return availableBytes < max(minimumFreeBytes, storeBytes * 2) ? .lowDiskSpace : nil
    }

    /// 读取目录所在磁盘的剩余字节数。
    ///
    /// 只读资源属性，目录不存在时不会新建。
    /// - Parameter directory: 账本所在目录。
    /// - Returns: 剩余字节数；任何读取失败都返回 nil。
    static func availableBytes(at directory: URL) -> Int64? {
        guard let capacity = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
            .volumeAvailableCapacity
        else {
            return nil
        }
        return Int64(capacity)
    }

    /// 检查账本所在磁盘的剩余空间是否足够。
    ///
    /// 账本文件不存在时也检查：首次新建账本失败往往就是磁盘满了。只读文件大小和剩余空间，不新建任何文件或目录。
    /// - Parameters:
    ///   - storeURL: 账本文件位置。
    ///   - fileManager: 用于读取账本文件大小，测试可注入。
    ///   - availableBytes: 读取目录所在磁盘剩余字节数的方法，测试可注入。
    /// - Returns: 空间不足时返回 `Finding.lowDiskSpace` 的错误；否则为 nil。
    static func checkDiskSpace(
        storeURL: URL,
        fileManager: FileManager = .default,
        availableBytes: (URL) -> Int64? = LocalDataStoreProbe.availableBytes(at:)
    ) -> NSError? {
        let directory = storeURL.deletingLastPathComponent()
        let storeName = storeURL.lastPathComponent
        // 和 LocalDataRawExport 一样，账本旁边的 SQLite 附属文件是 `-wal` 和 `-shm`
        let fileNames = [storeName, "\(storeName)-wal", "\(storeName)-shm"]
        let storeBytes = fileNames.reduce(Int64(0)) { total, fileName in
            let path = directory.appending(path: fileName).path(percentEncoded: false)
            let size = (try? fileManager.attributesOfItem(atPath: path))?[.size] as? NSNumber
            return total + (size?.int64Value ?? 0)
        }
        return diskSpaceFinding(
            availableBytes: availableBytes(directory),
            storeBytes: storeBytes
        )?.error
    }
}

/// 账本打开失败时抛出的包装错误：带着原始的打开错误、失败后只读探测得到的错误，以及剩余空间检查的结果。
///
/// `LocalDataFailureInfo` 识别这个类型，把它们的域和错误码都拼进给用户看的错误编号。
nonisolated struct LocalDataOpenFailure: Error {
    /// SwiftData 打开账本时抛出的原始错误。
    let openError: any Error

    /// 失败后只读探测账本得到的错误（含格式版本比对的结果）；账本就是当前格式时为 nil。
    let probeError: (any Error)?

    /// 剩余空间检查的结果：空间不足时为 `LocalDataStoreProbe.Finding.lowDiskSpace` 的错误，否则为 nil。
    var diskSpaceError: (any Error)? = nil
}

nonisolated extension AccountDataContainer {
    /// 打开指定位置的文件账本；失败时只读探测一次账本、检查剩余空间，把原始错误和这两项结果一起抛出。
    ///
    /// 探测只读元数据并和 `FinanceMigrationPlan` 的各个版本比对，空间检查只读文件大小和磁盘剩余空间，都不改动账本文件；
    /// 成功打开时都不做。
    /// - Parameter storeURL: 账本文件位置。
    /// - Returns: 打开成功的文件容器。
    /// - Throws: 打开失败时抛出 `LocalDataOpenFailure`。
    static func openProbingOnFailure(storeURL: URL) throws -> AccountDataContainer {
        do {
            return try fileBacked(storeURL: storeURL)
        } catch {
            let schemaVersions: [[any PersistentModel.Type]] = FinanceMigrationPlan.schemas.map { $0.models }
            throw LocalDataOpenFailure(
                openError: error,
                probeError: LocalDataStoreProbe.probe(storeURL: storeURL, schemaVersions: schemaVersions),
                diskSpaceError: LocalDataStoreProbe.checkDiskSpace(storeURL: storeURL)
            )
        }
    }
}
