import UIKit
import UserNotifications

/// App 的 `UIApplicationDelegate`：只负责在启动完成前接上通知中心的代理，其余生命周期仍由 SwiftUI 管。
///
/// 代理要在 `didFinishLaunching` 返回前设好：用户点通知冷启动 App 时，系统在这之后马上把点击交给代理，晚了就收不到。
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// 处理通知展示和点击的代理；通知中心对代理是弱引用，由这里持有。
    private let notificationDelegate = AppNotificationDelegate()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = notificationDelegate
        // 试用提醒上的「留着」「去取消」；按钮文字跟着 App 里选的语言，之后每次重排提醒时再登记一次
        UserSubscriptionReminderScheduler.registerCategories(locale: AppNotificationDelegate.appLocale)
        return true
    }
}

/// 全 App 的通知代理：订阅提醒在前台也弹横幅，点了打开那条订阅的详情；每日记账提醒保持原样。
///
/// - 每日记账提醒：App 在前台时不弹（和没有代理时一样），点了只是打开 App。
/// - 订阅提醒：App 在前台时照样从顶部弹出，免得正开着 App 就错过试用结束；点通知本身打开详情，
///   点试用提醒上的「去取消」打开详情并展开「怎么退订」，「留着」只是收起。
final class AppNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    /// App 在前台时通知怎么展示。
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler(Self.foregroundPresentation(forIdentifier: notification.request.identifier))
    }

    /// 用户点了通知或通知上的按钮。
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let request = UserSubscriptionOpenRequest.make(
            userInfo: response.notification.request.content.userInfo,
            actionIdentifier: response.actionIdentifier
        )
        if let request {
            Task { @MainActor in
                AppNotificationRouter.shared.pendingSubscription = request
            }
        }
        completionHandler()
    }

    /// 前台时的展示方式：订阅提醒弹横幅、进通知中心、响铃；其他通知（每日记账提醒）不弹，和没有代理时一样。
    ///
    /// - Parameter identifier: 通知请求的标识。
    /// - Returns: 展示方式。
    nonisolated static func foregroundPresentation(forIdentifier identifier: String) -> UNNotificationPresentationOptions {
        identifier.hasPrefix(UserSubscriptionReminder.identifierPrefix) ? [.banner, .list, .sound] : []
    }

    /// App 里选的语言，按钮文字按它写；和应用锁的原因说明同样的取法。
    @MainActor
    static var appLocale: Locale {
        let language = UserDefaults.standard.string(forKey: AppLanguage.storageKey)
            .flatMap(AppLanguage.init(rawValue:)) ?? .system
        return language.resolvedLocale(systemLocale: .current)
    }
}
