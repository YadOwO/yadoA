import Foundation
import UIKit

/// 把用户选中的图片处理成适合做头像的 JPEG：居中裁成正方形、缩到固定边长、压缩。
///
/// 输出交给 yado_hub 的 `PUT /v1/profile/{product}/avatar`，hub 只收 1 B～1 MiB 的 JPEG（`ProfileAPI.avatarMaxBytes`）；
/// 512×512 的 JPEG 远小于这个上限，超过时按无效图片处理，不发请求。
/// 解码和缩放较耗时，编辑页放在后台任务里调用，所以不隔离在主线程。
nonisolated enum AvatarImageProcessor {
    /// 输出头像的边长（像素），满足 3x 屏上 112pt 头像的清晰度。
    static let outputSide: CGFloat = 512

    /// JPEG 压缩质量。
    static let compressionQuality: CGFloat = 0.82

    /// 处理原始图片数据。
    ///
    /// - Parameter data: 相册导出的原始数据（HEIC、JPEG、PNG 等）。
    /// - Returns: 正方形 JPEG 数据。
    /// - Throws: 无法解析为图片时抛出 `ProfileUpdateError.invalidImage`。
    static func process(_ data: Data) throws -> Data {
        guard let image = UIImage(data: data) else {
            throw ProfileUpdateError.invalidImage
        }
        return try process(image)
    }

    /// 处理已解码的图片，会按 `imageOrientation` 摆正方向。
    ///
    /// - Throws: 图片尺寸为 0、编码失败或结果超过 hub 的大小上限时抛出 `ProfileUpdateError.invalidImage`。
    static func process(_ image: UIImage) throws -> Data {
        let size = image.size
        guard size.width > 0, size.height > 0 else {
            throw ProfileUpdateError.invalidImage
        }

        let side = min(outputSide, min(size.width, size.height) * image.scale)
        // 按短边缩放铺满正方形画布，超出部分居中裁掉
        let scale = side / min(size.width, size.height)
        let drawSize = CGSize(width: size.width * scale, height: size.height * scale)
        let origin = CGPoint(x: (side - drawSize.width) / 2, y: (side - drawSize.height) / 2)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let jpeg = renderer.jpegData(withCompressionQuality: compressionQuality) { context in
            // 透明 PNG 转 JPEG 时用白底，避免透明区域变黑
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
        guard !jpeg.isEmpty, jpeg.count <= ProfileAPI.avatarMaxBytes else {
            throw ProfileUpdateError.invalidImage
        }
        return jpeg
    }
}
