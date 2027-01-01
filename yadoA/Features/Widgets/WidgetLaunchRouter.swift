import Foundation
import Observation

/// 从小组件、控制中心按钮打开 App 时，等着根导航和记账页取走的跳转。
///
/// URL 在 App 最外层的 `onOpenURL` 收下（冷启动、应用锁还没解开时根导航还不在，先存在这里），
/// 根导航出现或收到新的跳转时取走并切到记账页；要弹小票的流水再交给记账页，等它可见时取走。
@MainActor
@Observable
final class WidgetLaunchRouter {
    /// 应用内唯一的路由。
    static let shared = WidgetLaunchRouter()

    /// 等根导航取走的跳转。
    var pending: WidgetLink?

    /// 等记账页取走、要弹出小票的流水。
    var pendingQuickEdit: UUID?

    /// 要打开页面（而不是弹某一笔的小票）的跳转次数；记账页据此收起盖在上面的日历。
    private(set) var pageOpenCount = 0

    init() {}

    /// 收下一次跳转；后来的覆盖还没处理的。
    ///
    /// - Parameter link: 要去的地方。
    func receive(_ link: WidgetLink) {
        pending = link
        // 点某一笔时日历由弹小票的流程自己收起，这里不计
        if case .entry = link {} else { pageOpenCount += 1 }
        // 从小组件、控制中心按钮来是为了马上做事，这次不弹「发现新版本」；来记一笔的，公告等记上以后再弹
        let isForEntry = switch link {
        case .voice, .newEntry: true
        case .home, .entry, .budget: false
        }
        AppUpdateNotice.shared.suppressForThisVisit(isForEntry: isForEntry)
    }

    /// 收下打开 App 时带来的 URL；不是小组件的 URL 时不处理。
    ///
    /// - Parameter url: 打开 App 时收到的 URL。
    /// - Returns: 是小组件的 URL 时为 true。
    @discardableResult
    func receive(url: URL) -> Bool {
        guard let link = WidgetLink(url: url) else { return false }
        receive(link)
        return true
    }

    /// 回到前台时取走控制中心按钮在小组件进程里记下的跳转（一般不会发生，动作通常直接在 App 进程里执行）。
    func collectHandoff() {
        if let link = WidgetPendingLink.take() {
            receive(link)
        }
    }

    /// 根导航取走跳转，取完清空。
    func takePending() -> WidgetLink? {
        defer { pending = nil }
        return pending
    }
}
