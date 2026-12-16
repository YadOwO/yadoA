import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 本地账本打不开时阻断页的错误编号、求助邮件和原始文件导出。
@Suite("本地数据打不开时的求助")
@MainActor
struct LocalDataBootstrapFailureTests {
    /// 不带下层错误的普通 Swift 错误。
    private struct PlainFailure: Error {}

    /// 迁移失败、下层为磁盘空间不足的模拟错误。
    nonisolated private static func migrationFailure() -> NSError {
        NSError(
            domain: NSCocoaErrorDomain,
            code: 134110,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSCocoaErrorDomain, code: 640)]
        )
    }

    /// 每个用例独立的临时目录。
    private static func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// 当前迁移计划里每个格式版本包含的模型，最后一项是当前版本。
    private static func currentSchemaVersions() -> [[any PersistentModel.Type]] {
        FinanceMigrationPlan.schemas.map { $0.models }
    }

    @Test("失败后记下带下层错误的编号")
    func failureRecordsReferenceWithUnderlyingError() async {
        let bootstrap = LocalDataBootstrap {
            throw Self.migrationFailure()
        }

        await bootstrap.activate()

        #expect(bootstrap.phase == .failed(attempts: 1))
        #expect(bootstrap.lastFailure?.reference == "NSCocoa-134110/NSCocoa-640")
    }

    @Test("重试成功后清空错误编号")
    func retrySuccessClearsLastFailure() async throws {
        let directory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "accounts.store")
        var attempts = 0
        let bootstrap = LocalDataBootstrap {
            attempts += 1
            if attempts == 1 {
                throw Self.migrationFailure()
            }
            return try AccountDataContainer.fileBacked(storeURL: storeURL)
        }

        await bootstrap.activate()
        #expect(bootstrap.lastFailure != nil)

        await bootstrap.retry()

        #expect(bootstrap.phase == .ready)
        #expect(bootstrap.lastFailure == nil)
    }

    @Test("普通 Swift 错误的编号只有字母数字和错误码")
    func plainSwiftErrorReferenceHasNoPath() {
        let reference = LocalDataFailureInfo(error: PlainFailure()).reference

        #expect(reference.range(of: "^[A-Za-z0-9]+-[0-9]+$", options: .regularExpression) != nil)
        #expect(!reference.contains("/"))
        #expect(!reference.contains("."))
    }

    @Test("常见错误域的缩写")
    func domainAbbreviations() {
        #expect(LocalDataFailureInfo.abbreviation(forDomain: "SwiftData.SwiftDataError") == "SD")
        #expect(LocalDataFailureInfo.abbreviation(forDomain: "NSSQLiteErrorDomain") == "SQLite")
        #expect(LocalDataFailureInfo.abbreviation(forDomain: NSPOSIXErrorDomain) == "POSIX")
        #expect(LocalDataFailureInfo.abbreviation(forDomain: NSCocoaErrorDomain) == "NSCocoa")
        #expect(LocalDataFailureInfo.abbreviation(forDomain: NSOSStatusErrorDomain) == "OSStatus")
        #expect(LocalDataFailureInfo.abbreviation(forDomain: LocalDataStoreProbe.findingDomain) == "Probe")
        // 非系统错误域取最后一段，只保留 ASCII 字母数字并截到 16 个字符。
        #expect(LocalDataFailureInfo.abbreviation(forDomain: "yadoA.LocalDataBootstrapError") == "LocalDataBootstr")
        #expect(LocalDataFailureInfo.abbreviation(forDomain: "...") == "Unknown")
    }

    /// 4096 个字节 `0x41` 的假账本文件内容，不是 SQLite 数据库。
    nonisolated private static let garbageStoreData = Data(repeating: 0x41, count: 4096)

    @Test("编号拼上只读探测的错误码和 SQLite 结果码")
    func referenceIncludesProbeCodes() {
        let probeError = NSError(
            domain: NSCocoaErrorDomain,
            code: 259,
            userInfo: ["NSSQLiteErrorDomain": 26]
        )
        let info = LocalDataFailureInfo(
            error: LocalDataOpenFailure(
                openError: NSError(domain: "SwiftData.SwiftDataError", code: 1),
                probeError: probeError
            )
        )

        #expect(info.reference == "SD-1/NSCocoa-259/SQLite-26")
        #expect(info.probeDomain == NSCocoaErrorDomain)
        #expect(info.probeCode == 259)
        #expect(info.probeUnderlyingDomain == "NSSQLiteErrorDomain")
        #expect(info.probeUnderlyingCode == 26)
    }

    @Test("编号里重复的段只保留一次")
    func referenceDropsDuplicateSegments() {
        let openError = NSError(
            domain: "SwiftData.SwiftDataError",
            code: 1,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSCocoaErrorDomain, code: 259)]
        )
        let probeError = NSError(
            domain: NSCocoaErrorDomain,
            code: 259,
            userInfo: ["NSSQLiteErrorDomain": 26]
        )
        let info = LocalDataFailureInfo(
            error: LocalDataOpenFailure(openError: openError, probeError: probeError)
        )

        #expect(info.reference == "SD-1/NSCocoa-259/SQLite-26")
    }

    @Test("真实打不开的账本文件记下探测错误码，编号里没有路径")
    func realOpenFailureRecordsProbeCode() async throws {
        let directory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "accounts.store")
        try Self.garbageStoreData.write(to: storeURL)
        let bootstrap = LocalDataBootstrap {
            try AccountDataContainer.openProbingOnFailure(storeURL: storeURL)
        }

        await bootstrap.activate()

        #expect(bootstrap.phase == .failed(attempts: 1))
        #expect(bootstrap.lastFailure?.probeCode != nil)
        let reference = bootstrap.lastFailure?.reference ?? ""
        #expect(
            reference.range(
                of: "^[A-Za-z0-9]+-[0-9]+(/[A-Za-z0-9]+-[0-9]+)+$",
                options: .regularExpression
            ) != nil
        )
        #expect(!reference.contains(directory.lastPathComponent))
        #expect(!reference.contains("accounts"))
        #expect(!reference.contains(".store"))
    }

    @Test("只读探测损坏的账本文件报错且不改动文件")
    func probeReportsGarbageStoreWithoutModifyingIt() throws {
        let directory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "accounts.store")
        try Self.garbageStoreData.write(to: storeURL)

        let error = LocalDataStoreProbe.probe(storeURL: storeURL, schemaVersions: Self.currentSchemaVersions())

        #expect(error != nil)
        #expect(try Data(contentsOf: storeURL) == Self.garbageStoreData)
    }

    @Test("只读探测不存在的账本文件报找不到文件且不新建")
    func probeReportsMissingStoreWithoutCreatingIt() throws {
        let directory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "accounts.store")

        let error = LocalDataStoreProbe.probe(storeURL: storeURL, schemaVersions: Self.currentSchemaVersions())

        #expect(error?.domain == NSCocoaErrorDomain)
        #expect(error?.code == NSFileReadNoSuchFileError)
        #expect(!FileManager.default.fileExists(atPath: storeURL.path(percentEncoded: false)))
    }

    @Test("只读探测正常的账本文件不报错")
    func probeAcceptsValidStore() throws {
        let directory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "accounts.store")
        do {
            _ = try AccountDataContainer.fileBacked(storeURL: storeURL)
        }

        #expect(LocalDataStoreProbe.probe(storeURL: storeURL, schemaVersions: Self.currentSchemaVersions()) == nil)
    }

    @Test("只读探测旧格式的账本报旧格式且不改动文件")
    func probeReportsOlderFormat() throws {
        let directory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "accounts.store")
        // 旧库放在独立作用域里，出作用域即关闭；故意不带迁移计划，模拟旧版本 App 留下的库。
        do {
            let configuration = ModelConfiguration(
                "FinanceSchemaV9",
                schema: FinanceSchemaV1.schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            _ = try ModelContainer(for: FinanceSchemaV1.schema, configurations: [configuration])
        }
        let storeData = try Data(contentsOf: storeURL)

        let error = LocalDataStoreProbe.probe(storeURL: storeURL, schemaVersions: Self.currentSchemaVersions())

        #expect(error?.domain == LocalDataStoreProbe.findingDomain)
        #expect(error?.code == LocalDataStoreProbe.Finding.olderFormat.rawValue)
        #expect(try Data(contentsOf: storeURL) == storeData)
    }

    @Test("只读探测认不出格式的账本报未知格式")
    func probeReportsUnknownFormat() throws {
        let directory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "accounts.store")
        do {
            _ = try AccountDataContainer.fileBacked(storeURL: storeURL)
        }
        // 只认 V1，当前版本建的库就相当于更新版本 App 写入的库。
        let olderOnlyVersions: [[any PersistentModel.Type]] = [FinanceSchemaV1.models]

        let error = LocalDataStoreProbe.probe(storeURL: storeURL, schemaVersions: olderOnlyVersions)

        #expect(error?.domain == LocalDataStoreProbe.findingDomain)
        #expect(error?.code == LocalDataStoreProbe.Finding.unknownFormat.rawValue)
    }

    @Test("剩余空间阈值：至少 100 MB，且不少于账本大小两倍")
    func diskSpaceFindingThresholds() {
        let megabyte: Int64 = 1024 * 1024

        #expect(
            LocalDataStoreProbe.diskSpaceFinding(availableBytes: 50 * megabyte, storeBytes: megabyte)
                == .lowDiskSpace
        )
        #expect(LocalDataStoreProbe.diskSpaceFinding(availableBytes: 1024 * megabyte, storeBytes: megabyte) == nil)
        #expect(
            LocalDataStoreProbe.diskSpaceFinding(availableBytes: 300 * megabyte, storeBytes: 200 * megabyte)
                == .lowDiskSpace
        )
        #expect(LocalDataStoreProbe.diskSpaceFinding(availableBytes: nil, storeBytes: megabyte) == nil)
    }

    @Test("剩余空间检查用注入的容量，且不改动、不新建文件")
    func checkDiskSpaceUsesInjectedCapacity() throws {
        let directory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "accounts.store")
        let storeData = Data("store-content".utf8)
        try storeData.write(to: storeURL)

        let lowError = LocalDataStoreProbe.checkDiskSpace(storeURL: storeURL) { _ in 10 * 1024 * 1024 }
        let unknownError = LocalDataStoreProbe.checkDiskSpace(storeURL: storeURL) { _ in nil }

        #expect(lowError?.domain == LocalDataStoreProbe.findingDomain)
        #expect(lowError?.code == 3)
        #expect(unknownError == nil)
        #expect(try Data(contentsOf: storeURL) == storeData)
        #expect(!FileManager.default.fileExists(
            atPath: directory.appending(path: "accounts.store-wal").path(percentEncoded: false)
        ))
        #expect(!FileManager.default.fileExists(
            atPath: directory.appending(path: "accounts.store-shm").path(percentEncoded: false)
        ))
    }

    @Test("编号里格式问题和空间不足各有自己的错误码")
    func referenceSeparatesFormatAndSpaceCodes() {
        let openError = NSError(domain: "SwiftData.SwiftDataError", code: 1)
        let olderAndLowSpace = LocalDataFailureInfo(
            error: LocalDataOpenFailure(
                openError: openError,
                probeError: LocalDataStoreProbe.Finding.olderFormat.error,
                diskSpaceError: LocalDataStoreProbe.Finding.lowDiskSpace.error
            )
        )
        let unknownFormat = LocalDataFailureInfo(
            error: LocalDataOpenFailure(
                openError: openError,
                probeError: LocalDataStoreProbe.Finding.unknownFormat.error
            )
        )

        #expect(olderAndLowSpace.reference == "SD-1/Probe-1/Probe-3")
        #expect(olderAndLowSpace.diskSpaceCode == 3)
        #expect(unknownFormat.reference == "SD-1/Probe-2")
        #expect(unknownFormat.diskSpaceCode == nil)
    }

    @Test("mailto 链接把中文、换行、+ 和 & 全部编码且能还原")
    func supportMailURLEncodesEverything() throws {
        let subject = "芽豆资产：本地数据打不开（NSCocoa-134110/NSCocoa-640）"
        let body = "第一行 a+b & c=d\n\n—— 以下信息请保留 ——\n错误编号：NSCocoa-134110"

        let url = try #require(
            LocalDataSupportMail.makeURL(recipient: "support@example.com", subject: subject, body: body)
        )
        let absolute = url.absoluteString

        #expect(url.scheme == "mailto")
        #expect(!absolute.contains(" "))
        #expect(!absolute.contains("\n"))
        #expect(absolute.contains("%0A"))
        #expect(absolute.contains("%20"))

        let query = try #require(absolute.split(separator: "?", maxSplits: 1).last)
        var fields: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            fields[String(parts[0])] = String(parts[1]).removingPercentEncoding
        }
        #expect(fields["subject"] == subject)
        #expect(fields["body"] == body)
    }

    @Test("导出原始账本得到 zip，原文件不变")
    func rawExportProducesZipAndKeepsOriginals() throws {
        let storeDirectory = try Self.makeTemporaryDirectory()
        let exportRoot = try Self.makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: storeDirectory)
            try? FileManager.default.removeItem(at: exportRoot)
        }
        let storeURL = storeDirectory.appending(path: "accounts.store")
        let walURL = storeDirectory.appending(path: "accounts.store-wal")
        let storeData = Data("store-content".utf8)
        let walData = Data("wal-content".utf8)
        try storeData.write(to: storeURL)
        try walData.write(to: walURL)

        let archiveURL = try LocalDataRawExport.makeArchive(storeURL: storeURL, exportRoot: exportRoot)

        #expect(archiveURL.pathExtension == "zip")
        #expect(archiveURL.lastPathComponent.hasPrefix("yadoA-raw-ledger-"))
        let archiveData = try Data(contentsOf: archiveURL)
        #expect(Array(archiveData.prefix(4)) == [0x50, 0x4B, 0x03, 0x04])
        #expect(try Data(contentsOf: storeURL) == storeData)
        #expect(try Data(contentsOf: walURL) == walData)
        #expect(!FileManager.default.fileExists(
            atPath: storeDirectory.appending(path: "accounts.store-shm").path(percentEncoded: false)
        ))

        LocalDataRawExport.removeExports(at: exportRoot)
        #expect(!FileManager.default.fileExists(atPath: exportRoot.path(percentEncoded: false)))
        #expect(try Data(contentsOf: storeURL) == storeData)
    }

    @Test("找不到账本时导出失败")
    func rawExportFailsWhenStoreMissing() throws {
        let storeDirectory = try Self.makeTemporaryDirectory()
        let exportRoot = try Self.makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: storeDirectory)
            try? FileManager.default.removeItem(at: exportRoot)
        }
        let storeURL = storeDirectory.appending(path: "accounts.store")

        #expect(throws: LocalDataRawExport.ExportError.storeMissing) {
            try LocalDataRawExport.makeArchive(storeURL: storeURL, exportRoot: exportRoot)
        }
    }
}
