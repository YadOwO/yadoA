import Foundation
import Observation

/// 从 App 外面打开某一页的链接，例如 App Store 活动页上的「打开」。
///
/// scheme 就是包名（`top.yado1225.yadoA://…`，在 `yadoA-Info.plist` 里登记），dev 包和线上包各用各的，两个都装着也不会开错。
/// 任何 App、网页都能发这种链接，所以只用来打开页面，不带数据、不改账本。
/// 小组件用的 `yadoa-widget://` 是另一套，只在自己人之间用，见 `WidgetLink`。
enum AppLink: Equatable {
    /// 豆架。
    case beanShelf

    /// 豆架上某个月的一罐，例如 `top.yado1225.yadoA://jar/202701`。
    case beanJar(HomeMonth)

    /// 公告里点「去看看」打开的页面；只在 App 里用，外部链接解析不出它。会员页不走这里，见 `ContentView`。
    case announcementPage(AnnouncementPage)

    /// 解析链接；认不出时为 `nil`。
    ///
    /// - Parameters:
    ///   - url: 打开 App 时收到的 URL。
    ///   - scheme: 本 App 登记的 scheme，默认是包名。
    init?(url: URL, scheme: String? = Bundle.main.bundleIdentifier) {
        // 系统可能把 scheme 转成小写
        guard let scheme, url.scheme?.lowercased() == scheme.lowercased() else { return nil }
        switch url.host()?.lowercased() {
        case "shelf":
            self = .beanShelf
        case "jar":
            guard let value = Int(url.lastPathComponent), let month = HomeMonth(value: value) else { return nil }
            self = .beanJar(month)
        default:
            return nil
        }
    }
}

/// 等根导航取走的外部链接：冷启动、应用锁还没解开时根导航还不在，先存在这里。
@Observable
final class AppLinkRouter {
    /// 应用内唯一的路由。
    static let shared = AppLinkRouter()

    /// 等根导航取走的链接。
    var pending: AppLink?

    /// 收下打开 App 时带来的 URL；不是本 App 的链接时不处理。
    ///
    /// - Parameter url: 打开 App 时收到的 URL。
    func receive(url: URL) {
        guard let link = AppLink(url: url) else { return }
        pending = link
        // 是来看某一页的，这次不弹「发现新版本」
        AppUpdateNotice.shared.suppressForThisVisit()
    }
}
