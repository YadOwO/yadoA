import CoreGraphics
import Testing
@testable import yadoA

/// 圆形麦克风触摸层的可按范围：不占四角。
@Suite("麦克风触摸范围")
@MainActor
struct VoiceMicTouchControlTests {
    @Test("圆形按钮只在圆内接收触摸")
    func circularIgnoresCorners() {
        let control = VoiceMicTouchControl(frame: CGRect(x: 0, y: 0, width: 64, height: 64))

        #expect(control.point(inside: CGPoint(x: 32, y: 32), with: nil))
        #expect(!control.point(inside: CGPoint(x: 2, y: 2), with: nil))
    }
}
