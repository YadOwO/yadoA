import SwiftUI
import UIKit

/// 预算页那道坡上的手势：左右滑看每一天，按着豆子往下拉试试再花一笔；其余方向交给页面滚动。
struct BudgetChartGesture: UIGestureRecognizerRepresentable {
    /// 手势做到哪了。
    enum Event: Equatable {
        /// 左右滑，参数是手指在坡里的横向位置。
        case scrub(x: CGFloat)
        /// 往下拉，参数是拉了多远。
        case pull(distance: CGFloat)
        /// 松手或被系统打断。
        case ended
    }

    /// 坡的坐标空间；豆子周围另有一块手势区域，位置都按这一个算。
    nonisolated static let coordinateSpace = "budget.chart"

    /// 是否认往下拉：只有豆子附近认，别处往下是滚动页面。
    let recognizesPullDown: Bool

    /// 手势开始、移动和结束时调用。
    let onEvent: (Event) -> Void

    func makeUIGestureRecognizer(context: Context) -> HorizontalScrubGestureRecognizer {
        let recognizer = HorizontalScrubGestureRecognizer()
        recognizer.recognizesPullDown = recognizesPullDown
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: HorizontalScrubGestureRecognizer, context: Context) {
        recognizer.recognizesPullDown = recognizesPullDown
    }

    func handleUIGestureRecognizerAction(_ recognizer: HorizontalScrubGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            if recognizer.isPullingDown {
                onEvent(.pull(distance: max(recognizer.translation.y, 0)))
            } else {
                onEvent(.scrub(x: context.converter.location(in: .named(Self.coordinateSpace)).x))
            }
        case .ended, .cancelled:
            onEvent(.ended)
        default:
            break
        }
    }
}
