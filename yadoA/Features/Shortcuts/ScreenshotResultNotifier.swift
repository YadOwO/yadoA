import Foundation
import UserNotifications

/// 截图记账的结果用通知横幅提示：几秒后系统自动收起，点一下打开 App 看这一笔。
///
/// 快捷指令自己的提示框没有自动关闭的接口，要点「完成」才收起，所以能弹横幅时改发通知，快捷指令不再弹框。
/// 没开通知、横幅关了，或只是临时授权（静默送进通知中心）时弹不出横幅，由快捷指令退回提示框。
enum ScreenshotResultNotifier {
    /// 通知标识的前缀，App 在前台时据此照样弹横幅、点了据此跳转。
    nonisolated static let identifierPrefix = "screenshot-bookkeeping."

    /// 通知附带的流水 UUID。
    nonisolated static let transactionKey = "screenshotTransactionID"

    /// 发一条结果通知。
    ///
    /// - Parameters:
    ///   - message: 「已记 1 笔：星巴克 ¥25.00（微信）」这样的提示。
    ///   - transactionID: 点通知要弹小票的流水；为 nil 时只打开记账页。
    ///   - locale: App 里选的语言。
    /// - Returns: 弹得出横幅并已交给系统时为 true；为 false 时由快捷指令自己提示。
    static func post(_ message: String, transactionID: UUID?, locale: Locale) async -> Bool {
        guard await SystemPermission.canShowNotificationBanner() else { return false }
        let content = UNMutableNotificationContent()
        content.title = AccountLocalization.string("shortcut.screenshot.title", locale: locale)
        content.body = message
        content.threadIdentifier = "screenshot-bookkeeping"
        if let transactionID {
            content.userInfo = [transactionKey: transactionID.uuidString]
        }
        let request = UNNotificationRequest(
            identifier: identifierPrefix + UUID().uuidString,
            content: content,
            trigger: nil
        )
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            return false
        }
    }

    /// 点了截图记账的通知要去哪里：带流水的弹它的小票，没带的打开记账页；不是截图记账的通知时为 nil。
    ///
    /// - Parameters:
    ///   - identifier: 通知请求的标识。
    ///   - userInfo: 通知附带的信息。
    /// - Returns: 要去的地方。
    nonisolated static func link(forIdentifier identifier: String, userInfo: [AnyHashable: Any]) -> WidgetLink? {
        guard identifier.hasPrefix(identifierPrefix) else { return nil }
        guard let text = userInfo[transactionKey] as? String, let id = UUID(uuidString: text) else { return .home }
        return .entry(id)
    }
}
