import SwiftUI
import UIKit

extension View {
    /// 让列表这一行里伸出行外的装饰（会员印的角、节日装饰）照样画出来，不被裁掉。
    ///
    /// 只给有装饰的那一行加，加在行内容的最外层；不改行的大小和位置。
    func showsListRowOverflow() -> some View {
        background { ListRowOverflowProbe() }
    }
}

/// 关掉所在列表格子的裁剪。
///
/// SwiftUI 的 `List` 会裁掉伸出一行的内容，也没有开关（2026-12 在 iOS 18、26、27 上都是这样），
/// 所以从行里往上找到列表的格子，把 `clipsToBounds` 关掉，系统写回去时再关一次。
/// 找不到格子时什么都不做，只是装饰和原来一样缺一截。
private struct ListRowOverflowProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {}

    /// 占位视图：挂上窗口时关掉外层直到列表格子为止的裁剪，离开时还回去，格子给别的行用时不受影响。
    final class ProbeView: UIView {
        /// 关掉了裁剪的视图和观察它的令牌。
        private var opened: [(view: UIView, observation: NSKeyValueObservation)] = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            window == nil ? restore() : open()
        }

        /// 从自己往上找到列表的格子，把一路上的裁剪都关掉。
        private func open() {
            restore()
            var path: [UIView] = []
            var current = superview
            while let view = current {
                path.append(view)
                if view is UICollectionViewCell { break }
                current = view.superview
            }
            guard path.last is UICollectionViewCell else { return }
            for view in path where view.clipsToBounds {
                view.clipsToBounds = false
                let observation = view.observe(\.clipsToBounds) { view, _ in
                    MainActor.assumeIsolated {
                        // 只在被打开时写，写回去引起的回调里已经是关的，不会循环
                        if view.clipsToBounds { view.clipsToBounds = false }
                    }
                }
                opened.append((view, observation))
            }
        }

        /// 把裁剪还回去。
        private func restore() {
            for item in opened {
                item.observation.invalidate()
                item.view.clipsToBounds = true
            }
            opened = []
        }
    }
}
