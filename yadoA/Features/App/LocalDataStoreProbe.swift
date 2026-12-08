import CoreData
import Foundation

/// 账本打不开后，用 Core Data 只读地再读一次账本元数据，拿到真正的底层错误码。
///
/// SwiftData 对各种真实的打开失败（迁移失败、文件损坏、磁盘满等）一律只报 `SwiftDataError` 的错误码 1（编号里的 `SD-1`），
/// 看不出原因。所以失败之后再通过 Core Data 只读读取一次账本元数据，拿到 Cocoa / SQLite 的真实错误码。
/// 这里只读元数据：不写、不移动、不删除账本文件，也不会在文件不存在时新建。
/// 结果只用来取错误的域和错误码，不使用错误描述或路径。
nonisolated enum LocalDataStoreProbe {
    /// 只读探测账本文件能否被 Core Data 识别。
    ///
    /// - Parameters:
    ///   - storeURL: 账本文件位置。
    ///   - fileManager: 用于判断文件是否存在，测试可注入。
    /// - Returns: 能读出元数据时为 nil；文件不存在时返回 `NSCocoaErrorDomain` / `NSFileReadNoSuchFileError`，
    ///   且不调用 Core Data；其他读取失败返回 Core Data 抛出的错误。
    static func probe(storeURL: URL, fileManager: FileManager = .default) -> NSError? {
        guard fileManager.fileExists(atPath: storeURL.path(percentEncoded: false)) else {
            return NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)
        }
        do {
            _ = try NSPersistentStoreCoordinator.metadataForPersistentStore(
                type: .sqlite,
                at: storeURL,
                options: [NSReadOnlyPersistentStoreOption: true]
            )
            return nil
        } catch {
            return error as NSError
        }
    }
}

/// 账本打开失败时抛出的包装错误：带着原始的打开错误，以及失败后只读探测得到的错误。
///
/// `LocalDataFailureInfo` 识别这个类型，把两者的域和错误码都拼进给用户看的错误编号。
nonisolated struct LocalDataOpenFailure: Error {
    /// SwiftData 打开账本时抛出的原始错误。
    let openError: any Error

    /// 失败后只读探测账本得到的错误；探测能读出元数据时为 nil。
    let probeError: (any Error)?
}

extension AccountDataContainer {
    /// 打开指定位置的文件账本；失败时只读探测一次账本，把原始错误和探测结果一起抛出。
    ///
    /// 探测只读元数据，不改动账本文件；成功打开时不做探测。
    /// - Parameter storeURL: 账本文件位置。
    /// - Returns: 打开成功的文件容器。
    /// - Throws: 打开失败时抛出 `LocalDataOpenFailure`。
    static func openProbingOnFailure(storeURL: URL) throws -> AccountDataContainer {
        do {
            return try fileBacked(storeURL: storeURL)
        } catch {
            throw LocalDataOpenFailure(
                openError: error,
                probeError: LocalDataStoreProbe.probe(storeURL: storeURL)
            )
        }
    }
}
