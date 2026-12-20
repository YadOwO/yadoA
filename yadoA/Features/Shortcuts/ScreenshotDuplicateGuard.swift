import CryptoKit
import Foundation
import ImageIO

/// 截图的指纹：跳过顶部状态栏后，按像素算出的摘要。
///
/// 同一个页面连截两次，只有状态栏里的时间、电量、信号可能不同，指纹相同；
/// 金额、时间、商家任何一处不同，像素就不同，指纹也不同。动画、轮播图会让同一页截出不同的图，这时当作新截图，宁可多记不漏记。
nonisolated enum ScreenshotFingerprint {
    /// 顶部按图片高度跳过的比例，盖住状态栏和灵动岛。
    static let skippedTopFraction = 0.08

    /// 比对前缩到的最大宽度；同样的输入缩出来的像素也一样，省内存。
    static let maxWidth = 720

    /// 算出图片的指纹；不是能读的图片时为 nil。
    ///
    /// - Parameter data: 快捷指令传来的原始图片。
    /// - Returns: 十六进制的 SHA-256 摘要。
    static func make(_ data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let top = Int((Double(image.height) * skippedTopFraction).rounded(.up))
        guard image.width > 0, image.height > top,
              let body = image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: image.height - top))
        else { return nil }

        let width = min(body.width, maxWidth)
        let height = max(1, Int((Double(body.height) * Double(width) / Double(body.width)).rounded()))
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: buffer.baseAddress,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return false }
            context.interpolationQuality = .medium
            context.draw(body, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        return SHA256.hash(data: pixels).map { String(format: "%02x", $0) }.joined()
    }
}

/// 同一张截图 24 小时内只记一次，免得连按两下背面、或者重复截同一页时记成两笔。
///
/// 记上的截图把指纹和流水存进偏好设置（App 被系统关掉后也记得）；正在记的只放在内存里，
/// 两次触发几乎同时进来时，后一次直接提示「正在记」。没记上的（AI 说没有账单、失败、要打开 App 手动记）不存，可以再试。
@MainActor
final class ScreenshotDuplicateGuard {
    /// 一张记过的截图。
    nonisolated struct Record: Codable, Equatable, Sendable {
        /// 截图指纹。
        let fingerprint: String

        /// 记上的时间。
        let date: Date

        /// 记下的流水；只改了账户、订阅等时为 nil。
        let transactionID: UUID?
    }

    /// 查一张截图的结果。
    enum Lookup: Equatable {
        /// 没记过，已经标成「正在记」，记完要调用 `finish`。
        case new

        /// 同一张截图正在记。
        case inProgress

        /// 24 小时内记过；附带当时记下的流水。
        case recorded(transactionID: UUID?)
    }

    /// App 进程里唯一的一份。
    static let shared = ScreenshotDuplicateGuard()

    /// 记过的截图在多久之内算重复。
    static let window: TimeInterval = 24 * 60 * 60

    /// 最多存多少张，旧的先丢。
    static let limit = 30

    /// 偏好设置里的键。
    static let storageKey = "screenshotBookkeeping.recentRecords"

    private let defaults: UserDefaults

    /// 正在记的截图指纹。
    private var inProgress: Set<String> = []

    /// - Parameter defaults: 存记录的偏好设置；测试注入临时的一份。
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 查这张截图；没记过时标成「正在记」。
    ///
    /// - Parameters:
    ///   - fingerprint: 截图指纹。
    ///   - now: 当前时间。
    /// - Returns: 查到的结果。
    func begin(_ fingerprint: String, now: Date = .now) -> Lookup {
        if inProgress.contains(fingerprint) { return .inProgress }
        if let record = records(now: now).last(where: { $0.fingerprint == fingerprint }) {
            return .recorded(transactionID: record.transactionID)
        }
        inProgress.insert(fingerprint)
        return .new
    }

    /// 记完一张截图：去掉「正在记」；记上了就存下来。
    ///
    /// - Parameters:
    ///   - fingerprint: 截图指纹。
    ///   - isRecorded: 是否写进了账本。
    ///   - transactionID: 记下的流水。
    ///   - now: 当前时间。
    func finish(_ fingerprint: String, isRecorded: Bool, transactionID: UUID?, now: Date = .now) {
        inProgress.remove(fingerprint)
        guard isRecorded else { return }
        var kept = records(now: now).filter { $0.fingerprint != fingerprint }
        kept.append(Record(fingerprint: fingerprint, date: now, transactionID: transactionID))
        save(Array(kept.suffix(Self.limit)))
    }

    /// 忘掉一张记过的截图，例如那笔流水已经删了，再截同一页要重新记。
    ///
    /// - Parameter fingerprint: 截图指纹。
    func forget(_ fingerprint: String) {
        save(storedRecords().filter { $0.fingerprint != fingerprint })
    }

    /// 清空账本时忘掉所有记过的截图，否则清空后同一张截图会被当成记过。
    ///
    /// 只清偏好设置里的记录，不动内存里「正在记」的截图。
    ///
    /// - Parameter defaults: 存记录的偏好设置。
    static func clear(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey)
    }

    /// 24 小时内的记录，按记上的先后排列。
    private func records(now: Date) -> [Record] {
        storedRecords().filter { now.timeIntervalSince($0.date) < Self.window && $0.date <= now }
    }

    private func storedRecords() -> [Record] {
        guard let data = defaults.data(forKey: Self.storageKey) else { return [] }
        return (try? JSONDecoder().decode([Record].self, from: data)) ?? []
    }

    private func save(_ records: [Record]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
