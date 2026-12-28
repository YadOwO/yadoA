import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// 对话图片的本机文件：发送时压缩好的 JPEG，只存在这台设备上，不进云同步、备份和系统 iCloud 备份。
nonisolated struct AIChatImageStore: Sendable {
    /// 图片文件所在目录。
    let directory: URL

    /// 生产环境使用的目录，放在 Application Support 下账本文件的旁边。
    static let production = AIChatImageStore(
        directory: URL.applicationSupportDirectory
            .appending(path: "yadoA", directoryHint: .isDirectory)
            .appending(path: "ChatImages", directoryHint: .isDirectory)
    )

    /// 图片文件的地址。
    ///
    /// - Parameter fileName: 记录里保存的文件名。
    /// - Returns: 文件地址。
    func url(for fileName: String) -> URL {
        directory.appending(path: fileName)
    }

    /// 快捷指令截图记账的图片文件名开头；对话记录据此认出哪一轮是截图记账，不用另加字段、迁移账本。
    private static let screenshotPrefix = "screenshot-"

    /// 这张图片是不是快捷指令截图记账存下的。
    ///
    /// - Parameter fileName: 记录里保存的文件名。
    static func isScreenshot(_ fileName: String) -> Bool {
        fileName.hasPrefix(screenshotPrefix)
    }

    /// 保存一张压缩好的图片。
    ///
    /// - Parameters:
    ///   - data: JPEG 数据。
    ///   - isScreenshot: 是不是快捷指令截图记账的图。
    /// - Returns: 生成的文件名。
    /// - Throws: 目录或文件写入失败时抛出。
    func save(_ data: Data, isScreenshot: Bool = false) throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var directoryURL = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directoryURL.setResourceValues(values)
        let fileName = "\(isScreenshot ? Self.screenshotPrefix : "")\(UUID().uuidString).jpg"
        try data.write(to: url(for: fileName), options: .atomic)
        return fileName
    }

    /// 一次保存一轮发送的全部图片；中途有一张失败时删掉本次已写入的文件，不留下没有记录引用的图片。
    ///
    /// - Parameter images: 依次保存的 JPEG 数据。
    /// - Returns: 与输入顺序一致的文件名。
    /// - Throws: 任一张写入失败时抛出，此时本次没有文件留在磁盘上。
    func saveAll(_ images: [Data]) throws -> [String] {
        var fileNames: [String] = []
        do {
            for data in images {
                fileNames.append(try save(data))
            }
        } catch {
            removeFiles(named: fileNames)
            throw error
        }
        return fileNames
    }

    /// 读取图片内容。
    ///
    /// - Parameter fileName: 记录里保存的文件名。
    /// - Returns: 图片内容；文件不存在时为 `nil`。
    func data(for fileName: String) -> Data? {
        try? Data(contentsOf: url(for: fileName))
    }

    /// 删除全部图片。
    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// 删除指定的图片；文件不存在时忽略。
    ///
    /// - Parameter fileNames: 要删除的文件名。
    func removeFiles(named fileNames: [String]) {
        for fileName in fileNames {
            try? FileManager.default.removeItem(at: url(for: fileName))
        }
    }

    /// 删除没有被引用的图片。
    ///
    /// - Parameter kept: 仍被记录引用的文件名。
    func removeFiles(notIn kept: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
        for file in files where !kept.contains(file) {
            try? FileManager.default.removeItem(at: url(for: file))
        }
    }
}

/// 把用户选的图片压缩成可以发给 AI 服务的 JPEG。
nonisolated enum AIChatImageProcessor {
    /// 压缩后的最长边（pt 按像素计）；账单截图和小票在这个尺寸下足够清晰。
    static let maxPixelSize = 1600

    /// 依次尝试的 JPEG 质量。
    private static let qualities: [CGFloat] = [0.75, 0.6, 0.45, 0.3]

    /// 压缩图片；HEIC、PNG 等都转成 JPEG，并按方向信息转正。
    ///
    /// - Parameter data: 原始图片数据。
    /// - Returns: 不超过 `VoiceSessionLimits.maxImageBytes` 的 JPEG；图片无法解码或压不到上限内时为 `nil`。
    static func compressedJPEG(from data: Data) -> Data? {
        compressedJPEG(from: data, maxPixelSize: maxPixelSize, maxBytes: VoiceSessionLimits.maxImageBytes, qualities: qualities)
    }

    /// 按给定的尺寸和体积上限压缩一张图片，意见反馈的图片也用它。重新编码时不带原图的拍摄地点等信息。
    ///
    /// - Parameters:
    ///   - data: 原始图片数据。
    ///   - maxPixelSize: 最长边的像素上限；原图更小时不放大。
    ///   - maxBytes: 体积上限。
    ///   - qualities: 依次尝试的 JPEG 质量，第一个不超过体积上限的就用。
    /// - Returns: 压缩好的 JPEG；图片无法解码或压不到上限内时为 `nil`。
    static func compressedJPEG(from data: Data, maxPixelSize: Int, maxBytes: Int, qualities: [CGFloat]) -> Data? {
        guard let image = downsampledImage(from: data, maxPixelSize: maxPixelSize) else { return nil }
        for quality in qualities {
            if let jpeg = encodeJPEG(image, quality: quality), jpeg.count <= maxBytes {
                return jpeg
            }
        }
        return nil
    }

    /// 解码图片并缩到给定的最长边以内，按方向信息转正；换头像时裁剪前也用它，免得几千万像素的原图整张解码。
    ///
    /// - Parameters:
    ///   - data: 原始图片数据。
    ///   - maxPixelSize: 最长边的像素上限；原图更小时不放大。
    /// - Returns: 解码好的图片；数据不是图片时为 `nil`。
    static func downsampledImage(from data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// 在后台依次压缩几张图片，聊天输入栏和订阅页「截图导入」共用。
    ///
    /// - Parameter sources: 原始图片数据。
    /// - Returns: 和 `sources` 一一对应的 JPEG；压缩失败的那张为 `nil`。
    static func compressedJPEGs(from sources: [Data]) async -> [Data?] {
        await Task.detached(priority: .userInitiated) {
            sources.map(compressedJPEG(from:))
        }.value
    }

    /// 读出相册里选中的图片。
    ///
    /// - Parameter items: 相册选择器选中的项目。
    /// - Returns: 读出来的原始数据；读失败的跳过，调用方按数量比较判断有没有失败。
    static func loadData(from items: [PhotosPickerItem]) async -> [Data] {
        var loaded: [Data] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) {
                loaded.append(data)
            }
        }
        return loaded
    }

    /// 把解码后的图片编码成 JPEG。
    private static func encodeJPEG(_ image: CGImage, quality: CGFloat) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
