import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Tab Bar 附属栏里的按住说话手势：按下立即回调，移动、松手和系统打断各回调一次。
///
/// 附属栏归系统的 Tab Bar 管，它自带的点按、拖动、长按手势会取消或推迟交给普通控件的触摸
/// （例如 iOS 27 辅助功能大字号下长按 Tab Bar），所以附属栏里不用 `VoiceMicTouchArea` 那样的 UIKit 控件，
/// 改用手势识别器：按下就算识别成功，之后不会被别的手势抢走。
struct VoiceMicPressGesture: UIGestureRecognizerRepresentable {
    /// 手指按下时尝试开始输入；返回 false 时忽略整次触摸，即使中途恢复空闲也不开始。
    let onPressBegan: () -> Bool

    /// 相对按下位置的竖直位移，向上为负。
    let onPressMoved: (CGFloat) -> Void

    /// 正常松手，交给控制器决定发送还是上滑取消。
    let onPressEnded: () -> Void

    /// 触摸被系统中断或按钮被移除时丢弃本次输入。
    let onPressCancelled: () -> Void

    func makeUIGestureRecognizer(context: Context) -> VoiceMicPressRecognizer {
        let recognizer = VoiceMicPressRecognizer()
        update(recognizer)
        return recognizer
    }

    /// 刷新回调，不打断正在跟踪的触摸。
    func updateUIGestureRecognizer(_ recognizer: VoiceMicPressRecognizer, context: Context) {
        update(recognizer)
    }

    private func update(_ recognizer: VoiceMicPressRecognizer) {
        recognizer.onPressBegan = onPressBegan
        recognizer.onPressMoved = onPressMoved
        recognizer.onPressEnded = onPressEnded
        recognizer.onPressCancelled = onPressCancelled
    }
}

/// 按下即识别的手势识别器：只跟第一根手指，移出按钮后仍跟踪，松手前更新最终位移。
final class VoiceMicPressRecognizer: UIGestureRecognizer {
    /// 按下时尝试开始输入，只有被接受的触摸才继续跟踪。
    var onPressBegan: () -> Bool = { false }

    /// 移动时上报相对按下位置的竖直位移。
    var onPressMoved: (CGFloat) -> Void = { _ in }

    /// 正常松手时结束输入。
    var onPressEnded: () -> Void = {}

    /// 系统取消触摸时丢弃输入。
    var onPressCancelled: () -> Void = {}

    /// 正在跟踪的手指；nil 表示没有接受的触摸。
    private var pressedTouch: UITouch?

    /// 按下时的窗口坐标，不受按钮缩放和卡片布局变化影响。
    private var initialTouchY: CGFloat = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        // 已经按着时再放上来的手指不管，不影响正在说的这一句
        guard pressedTouch == nil, let touch = touches.first else { return }
        let touchY = touch.location(in: nil).y
        guard onPressBegan() else {
            state = .failed
            return
        }
        pressedTouch = touch
        initialTouchY = touchY
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let pressedTouch, touches.contains(pressedTouch) else { return }
        onPressMoved(pressedTouch.location(in: nil).y - initialTouchY)
        state = .changed
    }

    /// 松手前使用最终触摸位置更新取消状态，避免遗漏最后一次移动。
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let pressedTouch, touches.contains(pressedTouch) else { return }
        self.pressedTouch = nil
        onPressMoved(pressedTouch.location(in: nil).y - initialTouchY)
        onPressEnded()
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let pressedTouch, touches.contains(pressedTouch) else { return }
        cancelPress()
        state = .cancelled
    }

    /// 按住期间按钮被移除时可能收不到取消，但一定会走到这里：没收尾的在这里丢弃，不让收音留在后台继续。
    override func reset() {
        super.reset()
        cancelPress()
    }

    /// Tab Bar 自带的手势不能抢走已经按下的这一次。
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    /// 丢弃还没收尾的输入；重复调用不会重复回调。
    private func cancelPress() {
        guard pressedTouch != nil else { return }
        pressedTouch = nil
        onPressCancelled()
    }
}
