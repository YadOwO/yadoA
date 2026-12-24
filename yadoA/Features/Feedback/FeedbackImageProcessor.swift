import CoreGraphics
import Foundation
import ImageIO

/// 一张压缩好、可以随反馈发出的图片。
nonisolated struct FeedbackImageUpload: Identifiable, Equatable, Sendable {
    /// 图片 ID；重传时沿用，服务端据此去重。
    let id: UUID

    /// 压缩好的 JPEG。
    let jpeg: Data

    /// 像素宽。
    let width: Int

    /// 像素高。
    let height: Int

    /// 读出 JPEG 的尺寸并生成 ID；不是图片时为 `nil`。
    init?(id: UUID = UUID(), jpeg: Data) {
        guard let size = FeedbackImageProcessor.pixelSize(of: jpeg) else { return nil }
        self.id = id
        self.jpeg = jpeg
        width = size.width
        height = size.height
    }
}

/// 把用户选的图片压缩成反馈用的 JPEG。
///
/// 和 AI 对话分开定规格：那边按最长边缩到 1600，整屏截图只剩 700 多宽；反馈是给人看细节的，按短边保留 1080，
/// 长截图也不会糊。实测整屏截图压完约 200～250 KB。
nonisolated enum FeedbackImageProcessor {
    /// 一条反馈最多带几张，和服务端 `IMAGES_MAX_COUNT` 一致。
    static let maxCount = 4

    /// 原图的体积上限；再大的不读，避免占太多内存。
    static let maxOriginalBytes = 50 * 1024 * 1024

    /// 压缩后的体积上限；服务端最多收 1 MiB，这里留出余量，也让弱网下传得快一些。
    static let maxBytes = 600_000

    /// 短边的像素上限。
    static let maxShortSide = 1080

    /// 长边的像素上限，只有很长的长截图会碰到。
    static let maxLongSide = 8000

    /// 依次尝试的 JPEG 质量；再低文字边缘会发糊，不如缩小尺寸。
    private static let qualities: [CGFloat] = [0.75, 0.6, 0.45]

    /// 质量降到底还超过体积上限时，尺寸依次缩到这些比例再试。
    private static let scales: [Double] = [1, 0.75, 0.5, 0.35]

    /// 没处理成的原因。
    enum Failure: Error, Equatable {
        /// 原图超过 `maxOriginalBytes`。
        case tooLarge

        /// 不是图片，或压不到上限内。
        case unreadable
    }

    /// 压缩一张图片。
    ///
    /// - Parameter data: 原始图片数据，HEIC、PNG 等都可以。
    /// - Returns: 不超过 `maxBytes` 的 JPEG 和它的尺寸。
    /// - Throws: `Failure`。
    static func process(_ data: Data) throws(Failure) -> FeedbackImageUpload {
        guard data.count <= maxOriginalBytes else { throw .tooLarge }
        guard let size = pixelSize(of: data) else { throw .unreadable }
        let longSide = targetLongSide(width: size.width, height: size.height)
        for scale in scales {
            let jpeg = AIChatImageProcessor.compressedJPEG(
                from: data,
                maxPixelSize: max(Int(Double(longSide) * scale), 1),
                maxBytes: maxBytes,
                qualities: qualities
            )
            if let jpeg, let upload = FeedbackImageUpload(jpeg: jpeg) {
                return upload
            }
        }
        throw .unreadable
    }

    /// 在后台依次压缩几张图片。
    ///
    /// - Parameter sources: 原始图片数据。
    /// - Returns: 和 `sources` 一一对应的结果。
    static func processAll(_ sources: [Data]) async -> [Result<FeedbackImageUpload, Failure>] {
        await Task.detached(priority: .userInitiated) {
            sources.map { source -> Result<FeedbackImageUpload, Failure> in
                do throws(Failure) {
                    return .success(try process(source))
                } catch {
                    return .failure(error)
                }
            }
        }.value
    }

    /// 压缩后的最长边：短边不超过 `maxShortSide`，长边不超过 `maxLongSide`，不放大。
    ///
    /// - Parameters:
    ///   - width: 原图像素宽。
    ///   - height: 原图像素高。
    /// - Returns: 最长边的像素数。
    static func targetLongSide(width: Int, height: Int) -> Int {
        let shortSide = Double(min(width, height))
        let longSide = Double(max(width, height))
        let scale = min(1, Double(maxShortSide) / shortSide, Double(maxLongSide) / longSide)
        return max(Int((longSide * scale).rounded()), 1)
    }

    /// 只读文件头取像素尺寸，不解码整张图。
    ///
    /// - Parameter data: 图片数据。
    /// - Returns: 像素宽高；不是图片时为 `nil`。
    static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        return (width, height)
    }
}
