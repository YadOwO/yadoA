import Foundation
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
        #expect(LocalDataFailureInfo.abbreviation(forDomain: "yadoA.LocalDataBootstrapError") == "LocalDataBootstrapError")
        #expect(LocalDataFailureInfo.abbreviation(forDomain: "...") == "Unknown")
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
