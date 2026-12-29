import Testing
import UIKit
@testable import yadoA

/// 附属栏按住说话手势：按下立即开始，不会被 Tab Bar 自带的手势抢走，收尾只回调一次。
@Suite("附属栏按住说话手势")
@MainActor
struct VoiceMicPressRecognizerTests {
    @Test("按下立即开始，位移按按下的位置算，松手只结束不取消")
    func pressMoveRelease() {
        let probe = Probe()
        let touch = FakeTouch(y: 700)

        probe.recognizer.touchesBegan([touch], with: UIEvent())
        #expect(probe.events == [.began])

        touch.y = 610
        probe.recognizer.touchesMoved([touch], with: UIEvent())
        touch.y = 690
        probe.recognizer.touchesEnded([touch], with: UIEvent())
        probe.recognizer.reset()

        #expect(probe.events == [.began, .moved(-90), .moved(-10), .ended])
    }

    @Test("没被接受的按下整次忽略")
    func rejectedPressIsIgnored() {
        let probe = Probe(accepts: false)
        let touch = FakeTouch(y: 700)

        probe.recognizer.touchesBegan([touch], with: UIEvent())
        probe.recognizer.touchesMoved([touch], with: UIEvent())
        probe.recognizer.touchesEnded([touch], with: UIEvent())
        probe.recognizer.reset()

        #expect(probe.events == [.began])
    }

    @Test("系统取消时只丢弃一次")
    func systemCancelDiscardsOnce() {
        let probe = Probe()
        let touch = FakeTouch(y: 700)

        probe.recognizer.touchesBegan([touch], with: UIEvent())
        probe.recognizer.touchesCancelled([touch], with: UIEvent())
        probe.recognizer.reset()

        #expect(probe.events == [.began, .cancelled])
    }

    @Test("按着时按钮被移除，没收到取消也会丢弃")
    func resetWhilePressedDiscards() {
        let probe = Probe()

        probe.recognizer.touchesBegan([FakeTouch(y: 700)], with: UIEvent())
        probe.recognizer.reset()

        #expect(probe.events == [.began, .cancelled])
    }

    @Test("第二根手指不影响正在说的这一句")
    func secondFingerIsIgnored() {
        let probe = Probe()
        let first = FakeTouch(y: 700)
        let second = FakeTouch(y: 500)

        probe.recognizer.touchesBegan([first], with: UIEvent())
        probe.recognizer.touchesBegan([second], with: UIEvent())
        probe.recognizer.touchesMoved([second], with: UIEvent())
        probe.recognizer.touchesEnded([second], with: UIEvent())

        #expect(probe.events == [.began])
    }

    @Test("Tab Bar 自带的手势抢不走")
    func cannotBePrevented() {
        #expect(!VoiceMicPressRecognizer().canBePrevented(by: UILongPressGestureRecognizer()))
    }
}

/// 记下识别器依次回调了什么。
@MainActor
private final class Probe {
    enum Event: Equatable {
        case began, moved(CGFloat), ended, cancelled
    }

    let recognizer = VoiceMicPressRecognizer()
    private(set) var events: [Event] = []

    init(accepts: Bool = true) {
        recognizer.onPressBegan = { [unowned self] in
            events.append(.began)
            return accepts
        }
        recognizer.onPressMoved = { [unowned self] in events.append(.moved($0)) }
        recognizer.onPressEnded = { [unowned self] in events.append(.ended) }
        recognizer.onPressCancelled = { [unowned self] in events.append(.cancelled) }
    }
}

/// 位置由测试指定的触摸。
private final class FakeTouch: UITouch {
    var y: CGFloat

    init(y: CGFloat) {
        self.y = y
        super.init()
    }

    override func location(in view: UIView?) -> CGPoint {
        CGPoint(x: 0, y: y)
    }
}
