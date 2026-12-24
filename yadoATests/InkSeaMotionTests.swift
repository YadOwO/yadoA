import Foundation
import SwiftUI
import Testing
@testable import yadoA

/// 验证 DeepSeek 卡片的墨海动画：选中后鲸鱼扎下去、墨水涨满、鲸鱼游回原位；取消选中水退回去；减弱动态效果时直接到位。
@Suite("墨海动画")
@MainActor
struct InkSeaMotionTests {
    /// 和模型选择页一样大的卡片。
    private static let layout = InkSeaLayout(
        size: CGSize(width: 353, height: 236),
        restLevel: 106,
        whale: CGRect(x: 199, y: 43, width: 110, height: 83)
    )

    /// 按每秒 60 帧从 `start` 走到 `end`，返回最后一帧。
    private func run(_ motion: InkSeaMotion, from start: Double, to end: Double, isSelected: Bool) -> InkSeaFrame {
        var frame = InkSeaFrame()
        for step in Int(start * 60) ... Int(end * 60) {
            frame = motion.frame(
                at: Date(timeIntervalSinceReferenceDate: Double(step) / 60),
                isSelected: isSelected, layout: Self.layout, isStatic: false
            )
        }
        return frame
    }

    @Test("选中：先扎下去再涨水，最后墨水涨满、鲸鱼回到原位、水滴落完")
    func selectingFloodsTheCard() {
        let motion = InkSeaMotion()
        let rest = run(motion, from: 0, to: 1, isSelected: false)
        #expect(rest.fill == 0)
        #expect(rest.whaleOffset == .zero)

        // 刚点下去 0.2 秒：鲸鱼已经动了，水还没涨
        let lifted = run(motion, from: 1, to: 1.2, isSelected: true)
        #expect(lifted.fill == 0)
        #expect(lifted.whaleOffset != .zero)

        // 0.45 秒：扎进水里，溅起水花，水开始涨
        let diving = run(motion, from: 1.2, to: 1.45, isSelected: true)
        #expect(diving.fill > 0)
        #expect(diving.whaleOffset.height > 0)
        #expect(!diving.drops.isEmpty)
        #expect(diving.amplitude > 1)

        let settled = run(motion, from: 1.45, to: 6, isSelected: true)
        #expect(abs(settled.fill - 1) < 0.01)
        #expect(abs(settled.whaleOffset.width) < 0.5)
        #expect(abs(settled.whaleOffset.height) < 0.5)
        #expect(abs(settled.whaleDegrees) < 0.5)
        #expect(settled.drops.isEmpty)
        // 涨满后水面整条都在顶边以上，不会露出上沿
        for x in stride(from: CGFloat(0), through: Self.layout.size.width, by: 10) {
            #expect(settled.waterY(at: x, layout: Self.layout) < -10)
        }
    }

    @Test("取消选中：水退回平时的高度；扎到一半就换成别的模型时也能退回去")
    func deselectingDrainsTheCard() {
        let motion = InkSeaMotion()
        _ = run(motion, from: 0, to: 0.5, isSelected: false)
        _ = run(motion, from: 0.5, to: 1, isSelected: true)
        let drained = run(motion, from: 1, to: 6, isSelected: false)
        #expect(abs(drained.fill) < 0.01)
        #expect(abs(drained.whaleOffset.width) < 0.5)
        #expect(abs(drained.whaleOffset.height) < 0.5)
    }

    @Test("打开页面时就是选中的：墨水本来就是满的，不重播")
    func startsFloodedWhenAlreadySelected() {
        let frame = run(InkSeaMotion(), from: 0, to: 0, isSelected: true)
        #expect(frame.fill == 1)
        #expect(frame.whaleOffset == .zero)
        #expect(frame.drops.isEmpty)
    }

    @Test("减弱动态效果：直接到选中或没选中的样子")
    func staticFramesJump() {
        let motion = InkSeaMotion()
        for isSelected in [false, true, false] {
            let frame = motion.frame(
                at: Date(timeIntervalSinceReferenceDate: 0),
                isSelected: isSelected, layout: Self.layout, isStatic: true
            )
            #expect(frame == InkSeaFrame(fill: isSelected ? 1 : 0))
        }
    }

    @Test("手绘鲸鱼的外形落在画板里，菜单图标跟着文字变色")
    func whaleFitsItsCanvas() {
        #expect(InkWhale.designBounds.contains(InkWhale.path.boundingRect))
        #expect(InkWhale.menuImage.renderingMode == .alwaysTemplate)
    }
}
