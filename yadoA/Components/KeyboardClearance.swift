import SwiftUI
import UIKit

extension View {
    /// 页面底部固定的操作栏：键盘弹出时始终完整露在键盘和它上方那条按钮的上面。
    ///
    /// 放在 `safeAreaInset(edge: .bottom)` 的内容上，写在底色 `background` 之前，垫高的那一截也铺上底色。
    /// `ledgerBottomBar()` 已经带上，自己写底部栏的页面才要单独加。
    ///
    /// 键盘和它上方的工具栏同时出现时，SwiftUI 给底部栏留的位置会少算工具栏的高度，
    /// 有时连 Home 指示条那一截也没算，保存按钮就被压住（iOS 27.2 上实测少 34 或 82）。
    /// 系统通知里的键盘位置是准的，这里按它补上差的高度；系统自己留够了就什么都不加。
    ///
    /// iOS 18 系统自己就留得对（18.6 上实测），而且通知比布局先到，再补会让按钮先往上跳一大截，所以不加。
    @ViewBuilder
    func clearsKeyboard() -> some View {
        if #available(iOS 26, *) {
            modifier(KeyboardClearance())
        } else {
            self
        }
    }
}

/// 量出底部栏被键盘压住多少，在它下面垫出同样的高度。
///
/// 栏的下沿由外面的安全区决定，垫高只会让里面的按钮往上走，不会反过来影响量到的位置。
private struct KeyboardClearance: ViewModifier {
    /// 整条栏（含垫出来的高度）下沿在窗口里的位置。
    @State private var barBottom: CGFloat = 0

    /// 要垫出来的高度。
    @State private var overlap: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.bottom, overlap)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .global).maxY
            } action: { bottom in
                barBottom = bottom
            }
            // 只在键盘停下或要变化时算：手指往下拖着收键盘时，栏会跟着键盘走，中途重算反而会往上跳
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) {
                update(with: $0)
            }
            // 弹层升起的途中位置还没定，停下后再核对一次
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) {
                update(with: $0)
            }
    }

    /// 按键盘的最终位置更新垫高的高度。
    private func update(with notification: Notification) {
        let needed = keyboardTop(from: notification).map { max(0, barBottom - $0) } ?? 0
        guard abs(needed - overlap) > 0.5 else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            overlap = needed
        }
    }

    /// 键盘上沿（含上方的工具栏）在窗口里的位置；键盘收起，或是 iPad 上没贴着屏幕底边的浮动键盘时为空。
    private func keyboardTop(from notification: Notification) -> CGFloat? {
        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let screen = notification.object as? UIScreen,
              frame.height > 0,
              frame.minY < screen.bounds.maxY,
              frame.maxY >= screen.bounds.maxY - 1
        else { return nil }
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first { $0.screen == screen }
        // 分屏或台前调度时窗口不占满屏幕，键盘的屏幕坐标要换成窗口坐标
        return window?.convert(frame, from: screen.coordinateSpace).minY ?? frame.minY
    }
}
