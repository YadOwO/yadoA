import Foundation
import UIKit

/// 已经下载好的视频和静态图；都没有时弹层只显示文字。
struct AnnouncementMedia {
    /// 缓存目录里的视频文件；没有、没下完、开了低数据模式时为 nil。
    var video: URL?

    /// 静态图：视频放不了、开了「减弱动态效果」时显示。
    var image: UIImage?

    /// 视频和静态图一样都没有。
    var isEmpty: Bool { video == nil && image == nil }

    /// 什么都没有。
    static let none = AnnouncementMedia()
}

/// 弹出前把公告的视频和静态图下载到缓存目录：先下好再弹，免得弹出来是一块空白。
enum AnnouncementMediaLoader {
    /// 视频和静态图最多一共等多久；超时的就不显示。
    static let timeout: TimeInterval = 10

    /// 公告文件在缓存目录里的文件夹。
    private static var folder: URL {
        URL.cachesDirectory.appending(path: "announcements", directoryHint: .isDirectory)
    }

    /// 下载一段视频和它的静态图；哪个没成就少哪个，不抛错。
    ///
    /// 开始前清掉以前公告留下的文件：同一时间只弹一条，旧的不会再用。
    ///
    /// - Parameter clip: 要下载的；nil 时不联网。
    static func load(_ clip: Announcement.Clip?) async -> AnnouncementMedia {
        try? FileManager.default.removeItem(at: folder)
        guard let clip else { return .none }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        async let video = download(clip.videoUrl, session: session)
        async let image = loadImage(clip.imageUrl, session: session)
        return await AnnouncementMedia(video: video, image: image)
    }

    /// 下载视频到缓存目录。低数据模式下系统会直接拒绝，改用静态图。
    private static func download(_ url: URL, session: URLSession) async -> URL? {
        var request = URLRequest(url: url)
        request.allowsConstrainedNetworkAccess = false
        guard let (temporary, response) = try? await session.download(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        // 系统的临时文件没有扩展名，播放器靠扩展名认格式
        let destination = folder.appending(path: "\(UUID().uuidString).mp4")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: temporary, to: destination)
            return destination
        } catch {
            return nil
        }
    }

    /// 下载静态图。
    private static func loadImage(_ url: URL, session: URLSession) async -> UIImage? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return UIImage(data: data)
    }
}
