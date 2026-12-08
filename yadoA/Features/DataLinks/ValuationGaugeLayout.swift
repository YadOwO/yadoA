import CoreGraphics

/// 成新刻度的几何：一根横条、条上的斜缺口、条下的斜刻度、浮在条上方的气泡，以及进场时芽豆有物图标里对应的三块形状。
///
/// 横条坐标以条的左上角为原点，u 向右、v 向下，单位 pt。缺口照芽豆有物图标的比例缩到条的粗细：
/// 上面留一截「脊」，斜线从开口往左上走。刻度、缺口中线和气泡的细茎是同一族斜线，
/// 都按刻度中段那条水平线上的横坐标定位，所以缺口和细茎正好是当前成新那条刻度线的延长。
///
/// 图标里的形状按「躺下」的方向给出（竖条顶端朝右、左侧的脊朝上），单位是图标边长，以图标中心为原点；
/// 进场时把它们和横条上的同序顶点逐点插值，再一起转 90°，竖条就「躺」成了刻度条。
nonisolated struct ValuationGaugeLayout: Equatable {
    /// 刻度条的粗细。
    static let thickness: CGFloat = 22

    /// 缺口上方留着的那截脊：图标里竖条左侧那一条，占粗细的 1/4。
    static let spine = thickness * 0.25

    /// 缺口开口的宽度，照图标比例（74 / 248）。
    static let slitWidth = thickness * 74 / 248

    /// 缺口斜线从开口到顶端的横向偏移，照图标比例（缺口在 186 的高度里斜过 116）。
    static let slitRun = (thickness - spine) * 116 / 186

    /// 斜线的斜度：每往下 1pt 往右偏多少。
    static let slope = slitRun / (thickness - spine)

    /// 刻度线从条底往下多远开始。
    static let tickTop = thickness + 5

    /// 整五成（0、5、10 成）刻度的长度。
    static let majorTick: CGFloat = 12

    /// 整成刻度的长度。
    static let wholeTick: CGFloat = 8

    /// 半成刻度的长度。
    static let halfTick: CGFloat = 5

    /// 定位用的水平线：所有斜线都按它上面的横坐标对齐。
    static let tickMid = tickTop + majorTick / 2

    /// 一共多少格：0 到 10 成，每格半成。
    static let tickCount = 20

    /// 气泡的大小。
    static let bubbleSize = CGSize(width: 64, height: 24)

    /// 气泡底边离条顶多远，中间是细茎。
    static let bubbleGap: CGFloat = 10

    /// 拖过两端时最多多拉出去多少（按条长的比例），越往外越拉不动。
    static let rubberBandLimit: CGFloat = 0.06

    /// 条的长度。
    let length: CGFloat

    /// 每一格的轻重：触感和刻度长度都按它分。
    enum Detent: Equatable {
        /// 半成。
        case half
        /// 整成。
        case whole
        /// 整五成：0、5、10 成。
        case major
    }

    // MARK: - 斜线

    /// 过定位线上横坐标 `x` 的那条斜线，在 `v` 高度处的横坐标。
    ///
    /// - Parameters:
    ///   - x: 斜线在定位线上的横坐标。
    ///   - v: 要取的高度。
    static func slantX(_ x: CGFloat, at v: CGFloat) -> CGFloat {
        x + (v - tickMid) * slope
    }

    /// 手指位置对应的成新比例：沿手指所在的那条斜线找到它在定位线上的横坐标，再除以条长。
    ///
    /// - Parameter point: 以条左上角为原点的位置。
    /// - Returns: 未夹取的比例，可能小于 0 或大于 1。
    func fraction(at point: CGPoint) -> CGFloat {
        guard length > 0 else { return 0 }
        return (point.x - (point.y - Self.tickMid) * Self.slope) / length
    }

    // MARK: - 横条

    /// 缺口开口（条底边）的中点横坐标；夹住，让缺口始终完整地落在条上。
    ///
    /// - Parameter fraction: 成新比例。
    func slitCenter(fraction: CGFloat) -> CGFloat {
        let center = Self.slantX(fraction * length, at: Self.thickness)
        return min(max(center, Self.slitWidth / 2 + Self.slitRun), length + Self.slitRun)
    }

    /// 被缺口分开的两块：左边留下的（估值），右边折掉的。顶点顺序与 `iconRetained`、`iconDepreciated` 一一对应。
    ///
    /// - Parameter fraction: 成新比例。
    func barParts(fraction: CGFloat) -> (retained: [CGPoint], depreciated: [CGPoint]) {
        let thickness = Self.thickness, spine = Self.spine
        let center = slitCenter(fraction: fraction)
        let openLeft = center - Self.slitWidth / 2, openRight = center + Self.slitWidth / 2
        let topLeft = openLeft - Self.slitRun, topRight = openRight - Self.slitRun, split = center - Self.slitRun
        // 全新时缺口滑出右端，超出的部分压回条内
        let cap = { (x: CGFloat) in min(x, length) }
        let retained = [
            CGPoint(x: 0, y: 0), CGPoint(x: cap(split), y: 0), CGPoint(x: cap(split), y: spine),
            CGPoint(x: cap(topLeft), y: spine), CGPoint(x: cap(openLeft), y: thickness), CGPoint(x: 0, y: thickness),
        ]
        let depreciated = [
            CGPoint(x: cap(split), y: 0), CGPoint(x: length, y: 0), CGPoint(x: length, y: thickness),
            CGPoint(x: cap(openRight), y: thickness), CGPoint(x: cap(topRight), y: spine), CGPoint(x: cap(split), y: spine),
        ]
        return (retained, depreciated)
    }

    // MARK: - 气泡

    /// 气泡的位置：中心在当前成新那条斜线上，靠两端时夹在条的范围内。
    ///
    /// - Parameter fraction: 成新比例。
    func bubbleFrame(fraction: CGFloat) -> CGRect {
        let size = Self.bubbleSize
        let centerX = Self.slantX(fraction * length, at: -Self.bubbleGap)
        let minX = min(max(centerX - size.width / 2, 0), max(length - size.width, 0))
        return CGRect(x: minX, y: -Self.bubbleGap - size.height, width: size.width, height: size.height)
    }

    /// 气泡的细茎：从气泡底边顺着斜线穿过脊，接到缺口顶端。
    ///
    /// - Parameter fraction: 成新比例。
    func stem(fraction: CGFloat) -> (top: CGPoint, bottom: CGPoint) {
        let x = fraction * length
        let topV = -Self.bubbleGap, bottomV = Self.spine + 0.5
        return (CGPoint(x: Self.slantX(x, at: topV), y: topV), CGPoint(x: Self.slantX(x, at: bottomV), y: bottomV))
    }

    /// 进场结束时芽豆有物那道斜面变成的形状：气泡缩成中间一条线段，描上和气泡一样高的圆头描边就是胶囊形。
    /// 顶点顺序与 `iconFacet` 一一对应。
    ///
    /// - Parameter frame: 气泡的位置。
    static func bubbleCore(in frame: CGRect) -> [CGPoint] {
        let radius = frame.height / 2
        return [
            CGPoint(x: frame.maxX - radius, y: frame.midY), CGPoint(x: frame.maxX - radius, y: frame.midY),
            CGPoint(x: frame.minX + radius, y: frame.midY), CGPoint(x: frame.minX + radius, y: frame.midY),
        ]
    }

    // MARK: - 刻度

    /// 第 `index` 条刻度：定位线上的横坐标和轻重。
    ///
    /// - Parameter index: 0...20，每格半成。
    func tick(_ index: Int) -> (x: CGFloat, detent: Detent) {
        (CGFloat(index) / CGFloat(Self.tickCount) * length, Self.detent(forPercent: index * 5))
    }

    /// 刻度长度。
    ///
    /// - Parameter detent: 这一格的轻重。
    static func tickLength(_ detent: Detent) -> CGFloat {
        switch detent {
        case .half: halfTick
        case .whole: wholeTick
        case .major: majorTick
        }
    }

    // MARK: - 取值

    /// 某个成新百分比是哪种格：整五成、整成还是半成。
    ///
    /// - Parameter percent: 成新百分比，5 的倍数。
    static func detent(forPercent percent: Int) -> Detent {
        if percent % 50 == 0 { return .major }
        if percent % 10 == 0 { return .whole }
        return .half
    }

    /// 比例吸附到最近的一格，并夹进允许的范围（1 成新到全新）。
    ///
    /// - Parameter fraction: 未夹取的成新比例。
    /// - Returns: 成新百分比，10...100 之间、5 的倍数。
    static func percent(forFraction fraction: CGFloat) -> Int {
        let raw = (fraction * 100).rounded()
        guard raw.isFinite else { return ItemValuationSettings.conditionRange.lowerBound }
        return ItemValuationSettings.clampedCondition(Int(max(-1000, min(1000, raw))))
    }

    /// 拖过两端时显示的位置：在范围内原样返回，超出时越往外越拉不动，最多多出 `rubberBandLimit`。
    ///
    /// - Parameters:
    ///   - fraction: 手指对应的比例。
    ///   - range: 允许的范围。
    static func rubberBanded(_ fraction: CGFloat, in range: ClosedRange<CGFloat>) -> CGFloat {
        let limit = rubberBandLimit
        // 系统滚动视图的回弹曲线：越拉越难，渐近到 limit
        let band = { (overshoot: CGFloat) in (1 - 1 / (overshoot * 0.55 / limit + 1)) * limit }
        if fraction < range.lowerBound { return range.lowerBound - band(range.lowerBound - fraction) }
        if fraction > range.upperBound { return range.upperBound + band(fraction - range.upperBound) }
        return fraction
    }

    // MARK: - 图标里的形状

    /// 图标里竖条缺口下面的一块（躺下后在左边），对应 `barParts` 的 `retained`。
    static let iconRetained = iconPoints([(0, 0), (385, 0), (385, 62), (348, 62), (464, 248), (0, 248)])

    /// 图标里竖条缺口上面的一块（躺下后在右边），对应 `barParts` 的 `depreciated`。
    static let iconDepreciated = iconPoints([(385, 0), (720, 0), (720, 248), (538, 248), (422, 62), (385, 62)])

    /// 图标右上角那道蓝灰斜面，进场时变成气泡，对应 `bubbleCore`。
    static let iconFacet = iconPoints([(720, 196), (720, 248), (538, 248), (506, 196)])

    /// 把图标 1024 画布里躺下后的坐标换成以图标中心为原点、以边长为单位的坐标。
    ///
    /// 图标里竖条占 x 388...636、y 152...872；躺下后 u = 872 − y、v = x − 388，中心在 (360, 124)。
    private static func iconPoints(_ points: [(CGFloat, CGFloat)]) -> [CGPoint] {
        points.map { CGPoint(x: ($0.0 - 360) / 1024, y: ($0.1 - 124) / 1024) }
    }
}
