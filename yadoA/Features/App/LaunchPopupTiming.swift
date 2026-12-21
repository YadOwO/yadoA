import UIKit

/// 启动后 App 自己弹出的说明（「发现新版本」、升级后弹一次的截图记账介绍）共用的时机判断。
///
/// 这类弹层挂在根视图上：别的弹层还开着时 SwiftUI 弹不出来，所以要先等界面空下来；UI 自动化里一律不弹，免得挡住用例。
@MainActor
enum LaunchPopupTiming {
    /// 等别的弹层关掉时，两次查看的间隔。
    static let retryInterval: Duration = .seconds(3)

    /// 是否在跑 UI 自动化。
    static var isUITesting: Bool {
        ProcessInfo.processInfo.arguments.contains("--ui-testing-in-memory")
    }

    /// 界面上是不是没有别的弹层：App 在前台，而且前台场景的每个窗口都没有正在显示的弹层（sheet、全屏页、系统 alert）。
    ///
    /// SwiftUI 不提供「当前有没有弹层」的全局状态，这里直接看 UIKit 的 `presentedViewController`。
    /// 应用锁在单独的高层级窗口里（`AppLockGate`），锁着时弹层出在锁屏底下，解锁后就能看到。
    static var isScreenFree: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) else { return false }
        return scene.windows.allSatisfy { $0.rootViewController?.presentedViewController == nil }
    }
}
