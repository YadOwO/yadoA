import SwiftUI
import UIKit

extension View {
    /// 弹层被 `interactiveDismissDisabled` 拦住时（下滑、点弹层外面），执行一个动作，通常是问要不要放弃修改。
    ///
    /// SwiftUI 只能整个禁止下滑关闭，拦住后弹层只是弹回去，用户不知道为什么关不掉；
    /// 系统自带的做法是这时弹出「放弃修改」的确认，这里借 UIKit 的 `presentationControllerDidAttemptToDismiss` 补上。
    /// 拿不到系统的回调时（例如 SwiftUI 换掉了内部实现）只是退回原来的弹回去，不影响关闭和保存。
    /// - Parameter action: 拦住一次关闭时的动作。
    func onSheetDismissAttempt(_ action: @escaping () -> Void) -> some View {
        background(
            SheetDismissAttemptBridge(onAttempt: action)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        )
    }
}

/// 挂在弹层内容里的一个空控制器，用来找到所在弹层的展示控制器并接管「尝试关闭」回调。
private struct SheetDismissAttemptBridge: UIViewControllerRepresentable {
    /// 拦住一次关闭时的动作。
    let onAttempt: () -> Void

    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onAttempt = onAttempt
        controller.installIfNeeded()
    }

    /// 出现在屏幕上后沿父控制器找到被弹出的那一层，把它的展示控制器代理换成转发代理。
    final class Controller: UIViewController {
        /// 拦住一次关闭时的动作。
        var onAttempt: (() -> Void)? {
            didSet { proxy?.onAttempt = onAttempt }
        }

        /// 装在展示控制器上的转发代理；展示控制器对代理是弱引用，由这里持有。
        private var proxy: PresentationDelegateProxy?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            installIfNeeded()
        }

        /// 把所在弹层的展示控制器代理换成转发代理；已经装好或还没进弹层时什么都不做。
        func installIfNeeded() {
            var top: UIViewController = self
            while let parent = top.parent {
                top = parent
            }
            // 只在确实被弹出的那一层上取展示控制器：对没有被弹出的控制器取这个属性会顺手新建一个
            guard top.presentingViewController != nil,
                  let presentationController = top.presentationController
            else { return }
            if let proxy, presentationController.delegate === proxy { return }

            let proxy = PresentationDelegateProxy(original: presentationController.delegate)
            proxy.onAttempt = onAttempt
            self.proxy = proxy
            presentationController.delegate = proxy
        }
    }
}

/// 展示控制器的转发代理：只截下「尝试关闭」回调，其余回调（SwiftUI 靠它们同步弹层状态）原样转给原来的代理。
private final class PresentationDelegateProxy: NSObject, UIAdaptivePresentationControllerDelegate {
    /// SwiftUI 原来装的代理；强引用，保证转发期间它还在。只读、只在主线程上用，转发回调里不经主线程隔离直接读。
    nonisolated(unsafe) private let original: UIAdaptivePresentationControllerDelegate?

    /// 拦住一次关闭时的动作。
    var onAttempt: (() -> Void)?

    init(original: UIAdaptivePresentationControllerDelegate?) {
        self.original = original
    }

    func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        original?.presentationControllerDidAttemptToDismiss?(presentationController)
        onAttempt?()
    }

    // 下面两个让没有在这里实现的回调都转给原来的代理。
    nonisolated override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? {
        original?.responds(to: aSelector) == true ? original : nil
    }
}
