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

    @Test("打开模型选择页：鲸鱼先整条藏在卡片底边以下，再从水里探出来，水位不变")
    func risesOnAppear() {
        let motion = InkSeaMotion(risesOnAppear: true)
        let hidden = run(motion, from: 0, to: 0.4, isSelected: false)
        #expect(hidden.whaleOffset.height == Self.layout.hiddenDepth)
        #expect(hidden.whaleRect(layout: Self.layout).minY > Self.layout.size.height)

        let rising = run(motion, from: 0.4, to: 0.8, isSelected: false)
        #expect(rising.whaleOffset.height < hidden.whaleOffset.height)
        #expect(rising.fill == 0)

        let settled = run(motion, from: 0.8, to: 5, isSelected: false)
        #expect(settled.fill == 0)
        #expect(abs(settled.whaleOffset.width) < 0.5)
        #expect(abs(settled.whaleOffset.height) < 0.5)
        #expect(settled.drops.isEmpty)
    }

    @Test("鲸鱼还没探出来就点了 DeepSeek：水直接涨，鲸鱼接着往上游，不会先跳回水面再扎一次")
    func selectingBeforeTheWhaleSurfaces() {
        let motion = InkSeaMotion(risesOnAppear: true)
        _ = run(motion, from: 0, to: 0.4, isSelected: false)
        var previous = Self.layout.hiddenDepth
        for step in 25 ... 360 {
            let frame = motion.frame(
                at: Date(timeIntervalSinceReferenceDate: Double(step) / 60),
                isSelected: true, layout: Self.layout, isStatic: false
            )
            #expect(abs(frame.whaleOffset.height - previous) < 20)
            previous = frame.whaleOffset.height
            if step == 360 {
                #expect(abs(frame.fill - 1) < 0.01)
                #expect(abs(previous) < 0.5)
            }
        }
    }

    @Test("选中时鲸鱼换位置的那一刻，前后都整条藏在底边以下，看不见它忽然消失又冒出来")
    func turnsBackOutOfSight() {
        let motion = InkSeaMotion()
        _ = run(motion, from: 0, to: 1, isSelected: false)
        // 选中从第 1 秒开始；扎到底在 0.62 秒，之后才往回游
        let before = run(motion, from: 1, to: 1.6, isSelected: true)
        let after = run(motion, from: 1.6, to: 1.75, isSelected: true)
        #expect(before.whaleRect(layout: Self.layout).minY > Self.layout.size.height - 10)
        #expect(after.whaleRect(layout: Self.layout).minY > Self.layout.size.height)
    }

    @Test("大鲸鱼缩到卡片大小、不摆尾时，和卡片里那条的外形一样；放大后才有细笔丝")
    func posedWhaleMatchesTheCard() {
        let rect = Self.layout.whale
        let scale = rect.width / InkWhale.designBounds.width
        let pose = InkWhalePose(center: CGPoint(x: rect.midX, y: rect.midY), width: rect.width)
        let expected = InkWhale.path.boundingRect
            .applying(CGAffineTransform(scaleX: scale, y: scale))
        let actual = InkWhale.figure(pose).bounds
        #expect(abs(actual.width - expected.width) < 0.5)
        #expect(abs(actual.height - expected.height) < 0.5)
        #expect(!InkWhale.figure(pose).showsBristles)
        #expect(InkWhale.figure(InkWhalePose(center: .zero, width: 330)).showsBristles)
    }

    @Test("手绘鲸鱼的外形落在画板里，菜单图标跟着文字变色")
    func whaleFitsItsCanvas() {
        #expect(InkWhale.designBounds.contains(InkWhale.path.boundingRect))
        #expect(InkWhale.menuImage.renderingMode == .alwaysTemplate)
    }
}
