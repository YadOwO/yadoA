import CoreGraphics
import Testing
@testable import yadoA

/// 验证成新刻度的几何：缺口、细茎和刻度是同一族斜线并对得上，手指位置换算回成新，吸附、分格和两端阻力，
/// 以及进场时图标形状和横条形状的顶点能一一对应。
@Suite("成新刻度几何")
struct ValuationGaugeLayoutTests {
    /// 和 iPhone 上卡片内容差不多宽的条。
    private let layout = ValuationGaugeLayout(length: 301)

    /// 判断两个数在 0.0001 以内相等。
    private func near(_ lhs: CGFloat, _ rhs: CGFloat) -> Bool {
        abs(lhs - rhs) < 0.0001
    }

    @Test("缺口中线就是当前成新那条刻度线的延长：开口中点和细茎两端都落在过该刻度的斜线上")
    func slitAndStemFollowTickLine() {
        for fraction: CGFloat in [0.1, 0.35, 0.5, 0.7, 0.75, 0.95, 1] {
            let x = fraction * layout.length
            #expect(near(layout.slitCenter(fraction: fraction), ValuationGaugeLayout.slantX(x, at: ValuationGaugeLayout.thickness)))
            let stem = layout.stem(fraction: fraction)
            #expect(near(stem.top.x, ValuationGaugeLayout.slantX(x, at: stem.top.y)))
            #expect(near(stem.bottom.x, ValuationGaugeLayout.slantX(x, at: stem.bottom.y)))
        }
    }

    @Test("斜线和缺口同一斜度；刻度按定位线上的横坐标等分，0 和 10 成在条的两端")
    func ticksShareSlitSlope() {
        let slitSlope = ValuationGaugeLayout.slitRun / (ValuationGaugeLayout.thickness - ValuationGaugeLayout.spine)
        #expect(near(ValuationGaugeLayout.slope, slitSlope))
        #expect(near(ValuationGaugeLayout.slantX(10, at: ValuationGaugeLayout.tickMid), 10))
        #expect(layout.tick(0).x == 0)
        #expect(near(layout.tick(ValuationGaugeLayout.tickCount).x, layout.length))
        #expect(near(layout.tick(14).x, layout.length * 0.7))
    }

    @Test("手指在任一高度、沿斜线换算回成新：落在 7 成那条斜线上的点都读成 0.7")
    func fractionAlongSlant() {
        let x = 0.7 * layout.length
        for v: CGFloat in [-30, 0, 11, ValuationGaugeLayout.tickMid, 60] {
            let point = CGPoint(x: ValuationGaugeLayout.slantX(x, at: v), y: v)
            #expect(near(layout.fraction(at: point), 0.7))
        }
        #expect(ValuationGaugeLayout(length: 0).fraction(at: .zero) == 0)
    }

    @Test("吸附到最近的半成，夹在 1 成新到全新之间")
    func snapsToHalfSteps() {
        #expect(ValuationGaugeLayout.percent(forFraction: 0.72) == 70)
        #expect(ValuationGaugeLayout.percent(forFraction: 0.73) == 75)
        #expect(ValuationGaugeLayout.percent(forFraction: 0.02) == 10)
        #expect(ValuationGaugeLayout.percent(forFraction: -0.4) == 10)
        #expect(ValuationGaugeLayout.percent(forFraction: 1.3) == 100)
        #expect(ValuationGaugeLayout.percent(forFraction: .nan) == 10)
    }

    @Test("分格：0、5、10 成最重，整成其次，半成最轻")
    func detents() {
        #expect(ValuationGaugeLayout.detent(forPercent: 50) == .major)
        #expect(ValuationGaugeLayout.detent(forPercent: 100) == .major)
        #expect(ValuationGaugeLayout.detent(forPercent: 70) == .whole)
        #expect(ValuationGaugeLayout.detent(forPercent: 10) == .whole)
        #expect(ValuationGaugeLayout.detent(forPercent: 75) == .half)
        #expect(ValuationGaugeLayout.tickLength(.major) > ValuationGaugeLayout.tickLength(.whole))
        #expect(ValuationGaugeLayout.tickLength(.whole) > ValuationGaugeLayout.tickLength(.half))
    }

    @Test("拉过两端越拉越难，最多多出 rubberBandLimit；范围内原样返回")
    func rubberBand() {
        let range: ClosedRange<CGFloat> = 0.1...1
        #expect(ValuationGaugeLayout.rubberBanded(0.5, in: range) == 0.5)
        let small = ValuationGaugeLayout.rubberBanded(1.05, in: range)
        let large = ValuationGaugeLayout.rubberBanded(1.5, in: range)
        let huge = ValuationGaugeLayout.rubberBanded(50, in: range)
        #expect(small > 1 && large > small && huge > large)
        #expect(huge < 1 + ValuationGaugeLayout.rubberBandLimit)
        #expect(1.05 - 1 > small - 1)
        let below = ValuationGaugeLayout.rubberBanded(-2, in: range)
        #expect(below < 0.1 && below > 0.1 - ValuationGaugeLayout.rubberBandLimit)
    }

    @Test("两块横条从两端铺到缺口；全新时缺口压在条内，气泡不出条的范围")
    func barPartsAndBubbleStayInside() {
        for fraction: CGFloat in [0.1, 0.7, 1, 1.05] {
            let parts = layout.barParts(fraction: fraction)
            #expect(parts.retained.allSatisfy { $0.x >= 0 && $0.x <= layout.length })
            #expect(parts.depreciated.allSatisfy { $0.x >= 0 && $0.x <= layout.length })
            #expect(parts.retained.first == CGPoint(x: 0, y: 0))
            #expect(parts.depreciated[1] == CGPoint(x: layout.length, y: 0))
            let bubble = layout.bubbleFrame(fraction: fraction)
            #expect(bubble.minX >= 0 && bubble.maxX <= layout.length)
            #expect(bubble.maxY == -ValuationGaugeLayout.bubbleGap)
        }
    }

    @Test("图标形状和横条、气泡的顶点数一一对应，进场时能逐点插值")
    func iconShapesMatchBar() {
        let parts = layout.barParts(fraction: 0.7)
        #expect(ValuationGaugeLayout.iconRetained.count == parts.retained.count)
        #expect(ValuationGaugeLayout.iconDepreciated.count == parts.depreciated.count)
        let bubble = layout.bubbleFrame(fraction: 0.7)
        #expect(ValuationGaugeLayout.iconFacet.count == ValuationGaugeLayout.bubbleCore(in: bubble).count)
    }

    @Test("图标里的缺口躺下后正好落在 7 成：默认值进场时缺口不跳")
    func iconSlitSitsAtSeventyPercent() {
        // 开口两端：留下那块的第 5 个点、折掉那块的第 4 个点；换回图标里的长度坐标（0...720）
        let open = (ValuationGaugeLayout.iconRetained[4].x + ValuationGaugeLayout.iconDepreciated[3].x) / 2
        let along = (open * 1024 + 360) / 720
        #expect(abs(along - 0.7) < 0.01)
    }
}
