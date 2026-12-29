import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// 点一下、按住、按住不放接着滑，一根手指一气呵成：首页顶部的月份用它。
///
/// SwiftUI 的长按和拖动拼在一起时，长按成立的那一刻要等手指再动一下才接得上，也拿不到「刚按下」；
/// 这里用一个 UIKit 识别器从头跟到尾，哪一步都立刻有反应。
struct HoldAndSlideGesture: UIGestureRecognizerRepresentable {
    /// 手指走到了哪一步。
    let onEvent: (HoldAndSlideRecognizer.Event) -> Void

    func makeUIGestureRecognizer(context: Context) -> HoldAndSlideRecognizer {
        let recognizer = HoldAndSlideRecognizer()
        recognizer.onEvent = onEvent
        return recognizer
    }

    /// 刷新回调，不打断正在跟踪的触摸。
    func updateUIGestureRecognizer(_ recognizer: HoldAndSlideRecognizer, context: Context) {
        recognizer.onEvent = onEvent
    }
}

/// `HoldAndSlideGesture` 用的识别器：只跟第一根手指，按下就算识别成功，之后不会被别的手势抢走。
final class HoldAndSlideRecognizer: UIGestureRecognizer {
    /// 手指走到了哪一步；位置都是窗口坐标，和 SwiftUI 的 `.global` 一致。
    enum Event: Equatable {
        /// 刚按下。
        case pressed
        /// 没按够时间就松手：点了一下。
        case tapped
        /// 按够了时间，手指还在。
        case held
        /// 按住以后挪到了这里。
        case slid(CGPoint)
        /// 按住以后松手；一直没挪过时位置为 `nil`。
        case released(CGPoint?)
        /// 还没按够时间就滑走，或被系统打断：这一次作废。
        case cancelled
    }

    /// 按多久算按住：比一次普通的点按长，又不用等。
    static let holdDuration: Duration = .milliseconds(280)

    /// 手指挪开这么远才算动了；按着时手指总会有一点抖。
    static let slop: CGFloat = 12

    /// 手指走到了哪一步。
    var onEvent: (Event) -> Void = { _ in }

    /// 正在跟踪的手指。
    private var trackedTouch: UITouch?

    /// 按下时的窗口坐标。
    private var startLocation: CGPoint = .zero

    /// 是否已经按够时间。
    private var isHeld = false

    /// 按住以后有没有挪过。
    private var hasSlid = false

    /// 等按够时间的计时。
    private var holdTask: Task<Void, Never>?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard trackedTouch == nil, let touch = touches.first else { return }
        trackedTouch = touch
        startLocation = touch.location(in: nil)
        isHeld = false
        hasSlid = false
        state = .began
        onEvent(.pressed)
        holdTask = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.holdDuration)) != nil else { return }
            self?.completeHold()
        }
    }

    /// 按够了时间；手指已经离开时不算。
    func completeHold() {
        guard trackedTouch != nil, !isHeld else { return }
        isHeld = true
        onEvent(.held)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let trackedTouch, touches.contains(trackedTouch) else { return }
        let location = trackedTouch.location(in: nil)
        let hasLeft = hypot(location.x - startLocation.x, location.y - startLocation.y) > Self.slop
        guard isHeld else {
            guard hasLeft else { return }
            cancelTracking()
            state = .cancelled
            return
        }
        guard hasSlid || hasLeft else { return }
        hasSlid = true
        onEvent(.slid(location))
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let trackedTouch, touches.contains(trackedTouch) else { return }
        let ending: Event = isHeld ? .released(hasSlid ? trackedTouch.location(in: nil) : nil) : .tapped
        stopTracking()
        onEvent(ending)
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let trackedTouch, touches.contains(trackedTouch) else { return }
        cancelTracking()
        state = .cancelled
    }

    /// 按着时视图被移除可能收不到取消，但一定会走到这里。
    override func reset() {
        super.reset()
        cancelTracking()
    }

    /// 已经按下的这一次不让给别的手势。
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    /// 这一次作废；重复调用只回调一次。
    private func cancelTracking() {
        guard trackedTouch != nil else { return }
        stopTracking()
        onEvent(.cancelled)
    }

    /// 不再跟这根手指。
    private func stopTracking() {
        trackedTouch = nil
        holdTask?.cancel()
        holdTask = nil
    }
}
