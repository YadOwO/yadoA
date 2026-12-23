import Observation
import SwiftUI

/// 全 App 共用的一条轻提示，浮在所有 Tab 的最上面、导航栏下方。
///
/// 给「做完就关掉这一页」的操作用：发起的页面已经不在了，提示挂不上去，交给它在用户落到的页面上弹出来。
/// 做完还停在原页面的，仍然用页面自己的 `appToast(_:placement:)`。全屏页和弹层盖在它上面，那些页面里也用自己的。
@MainActor
@Observable
final class AppToastCenter {
    /// 全 App 只有这一个。
    static let shared = AppToastCenter()

    /// 正在显示的提示；收起后为 `nil`。
    var toast: AppToast?

    /// 弹一条提示；上一条还没收起就换成这一条。
    ///
    /// - Parameter toast: 要弹的提示。
    func show(_ toast: AppToast) {
        self.toast = toast
    }
}

/// 把 `AppToastCenter` 的提示显示在根导航上；单独一层，弹提示时根导航不用跟着重新求值。
private struct AppToastCenterHost: ViewModifier {
    @State private var center = AppToastCenter.shared

    func body(content: Content) -> some View {
        content.appToast($center.toast, placement: .belowNavigationBar)
    }
}

extension View {
    /// 在根导航上显示 `AppToastCenter` 的提示。
    func appToastCenterHost() -> some View {
        modifier(AppToastCenterHost())
    }
}
