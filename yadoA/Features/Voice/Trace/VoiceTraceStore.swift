import Foundation
import Observation
import os

/// 最近若干句 AI 记账的过程内容，保存在本机缓存目录，供「我的 → 开发 → AI 过程」翻看。
///
/// 里面有用户说的话和账本内容：只在能看到「开发」页的包里记（见 `VoiceTimingFeature.isEnabled`），
/// 清空数据、退出登录并清除、注销并清除时一起删掉（`LocalDataResetService.eraseContentOutsideLedger()`）。
@MainActor
@Observable
final class VoiceTraceStore {
    /// App 共用的记录。
    static let shared = VoiceTraceStore(fileURL: defaultFileURL)

    /// 最多保留的句数，与耗时记录一致，超出时丢弃最早的。
    static let maxRecords = VoiceTimingStore.maxRecords

    /// 记录，按时间先后排列。
    private(set) var records: [VoiceTurnTrace]

    /// 保存位置；为空时只保存在内存中（测试使用）。
    private let fileURL: URL?

    /// 默认保存位置：缓存目录，不进 iCloud 备份。
    private static var defaultFileURL: URL {
        URL.cachesDirectory.appending(path: "VoiceTrace/records.json")
    }

    /// 创建记录并读取已保存的内容。
    ///
    /// - Parameter fileURL: 保存位置；为空时只保存在内存中。
    init(fileURL: URL?) {
        self.fileURL = fileURL
        records = fileURL.flatMap(Self.load) ?? []
    }

    /// 取某一句的过程。
    ///
    /// - Parameter id: 这一句的标识，与它的耗时记录相同。
    /// - Returns: 过程内容；没记过或已被挤掉时为空。
    func record(id: UUID) -> VoiceTurnTrace? {
        records.last { $0.id == id }
    }

    /// 追加一句的过程。
    ///
    /// - Parameter record: 一句话的过程。
    func append(_ record: VoiceTurnTrace) {
        records.append(record)
        if records.count > Self.maxRecords {
            records.removeFirst(records.count - Self.maxRecords)
        }
        save()
    }

    /// 清空全部记录，文件一起删掉。
    func clear() {
        records = []
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            try FileManager.default.removeItem(at: fileURL)
        } catch {
            logFailure(error)
        }
    }

    private static func load(from url: URL) -> [VoiceTurnTrace]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([VoiceTurnTrace].self, from: data)
    }

    /// 写入文件；失败时只记日志，记录仍保留在内存中。
    private func save() {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try JSONEncoder().encode(records).write(to: fileURL, options: .atomic)
        } catch {
            logFailure(error)
        }
    }

    /// 只记错误本身，不记内容。
    private func logFailure(_ error: Error) {
        VoiceTimingLog.logger.error("读写 AI 过程记录失败：\(String(describing: error), privacy: .public)")
    }
}
