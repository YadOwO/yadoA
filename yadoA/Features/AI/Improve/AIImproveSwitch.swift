import SwiftUI

/// 「帮忙改进 AI」的开关：一整行都能点。打开时豆子跳一下落进土里，长出登录页那株豆芽，六颗小豆飞去凑成要送的点数；
/// 关掉时叶子合上、茎收回，豆子落回地面，数字淡出，不倒扣、不枯萎，不让人觉得自己做错了事。
///
/// 动画按时刻逐帧算（`AIImproveSwitchMotion`），中途再点从当前位置折回去。开了「减弱动态效果」时只淡入淡出。
/// 样稿见 `docs/prototypes/2026-12-24-ai-improve-switch.html` 的 A。
struct AIImproveSwitch: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 是否打开。
    @Binding var isOn: Bool

    /// 打开送几点；领过了、还没查到时为 nil，不写送点。
    let points: Int?

    /// 动画走到哪里。
    @State private var motion: AIImproveSwitchMotion

    /// 是否正在播；播完停下，不再逐帧重画。
    @State private var isPlaying = false

    /// 内容的最小高度，和样稿一致；字号大时跟着文字长高。
    private static let minHeight: CGFloat = 104

    /// 左边画豆芽的宽度。
    private static let sproutWidth: CGFloat = 78

    /// 右边写点数的宽度。
    private static let giftWidth: CGFloat = 72

    /// 创建。
    ///
    /// - Parameters:
    ///   - isOn: 是否打开。
    ///   - points: 打开送几点；不送时为 nil。
    init(isOn: Binding<Bool>, points: Int?) {
        _isOn = isOn
        self.points = points
        _motion = State(initialValue: AIImproveSwitchMotion(isOn: isOn.wrappedValue))
    }

    var body: some View {
        TimelineView(.animation(paused: !isPlaying)) { timeline in
            let frame = motion.frame(at: timeline.date)
            row(frame)
                .background {
                    Canvas { context, size in
                        AIImproveSwitchDrawing(frame: frame, giftWidth: points == nil ? 0 : Self.giftWidth)
                            .draw(in: &context, size: size)
                    }
                    .accessibilityHidden(true)
                }
        }
        .contentShape(Rectangle())
        .onTapGesture { isOn.toggle() }
        .onChange(of: isOn) { _, newValue in play(isOn: newValue) }
        // 播完就停；中途又点了，按新的一次重新计时
        .task(id: motion.startedAt) {
            guard isPlaying else { return }
            do {
                try await Task.sleep(for: .seconds(AIImproveSwitchMotion.duration))
            } catch {
                return
            }
            isPlaying = false
        }
        .appHaptic(.tap, trigger: isOn)
        // 读屏、开关控制当成普通开关用
        .accessibilityRepresentation {
            Toggle(isOn: $isOn) {
                Text(accessibilityText)
            }
        }
        .accessibilityIdentifier("ai-improve-switch")
    }

    /// 一行的文字：中间是说明，右边是送几点。
    private func row(_ frame: AIImproveSwitchFrame) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(text("ai.improve.title"))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(text("ai.improve.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let points {
                gift(points, frame: frame)
                    .frame(width: Self.giftWidth)
            }
        }
        .padding(.leading, Self.sproutWidth)
        .padding(.trailing, points == nil ? 16 : 6)
        .padding(.vertical, 14)
        .frame(minHeight: Self.minHeight)
    }

    /// 送几点：没打开时是淡淡的数字，打开时小豆一颗颗凑成实的。
    private func gift(_ points: Int, frame: AIImproveSwitchFrame) -> some View {
        VStack(spacing: 3) {
            ZStack {
                Text(points, format: .number)
                    .foregroundStyle(.tertiary)
                    .opacity(1 - frame.numberOpacity)
                Text(frame.collectedPoints(of: points), format: .number)
                    .foregroundStyle(.primary)
                    .opacity(frame.numberOpacity)
                    .scaleEffect(frame.numberScale)
            }
            .font(.system(.title, design: .serif, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text(text(isOn ? "ai.improve.gift.on" : "ai.improve.gift.off"))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    /// 开始播；减弱动态效果时直接到位，淡入淡出。
    private func play(isOn: Bool) {
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.2)) {
                motion = AIImproveSwitchMotion(isOn: isOn)
            }
            return
        }
        motion = motion.turning(isOn: isOn, at: .now)
        isPlaying = true
    }

    /// 读屏念的话：标题、说明，送点也要念出来。
    private var accessibilityText: String {
        var parts = [text("ai.improve.title"), text("ai.improve.detail")]
        if let points {
            parts.append(AccountLocalization.formatted("ai.improve.gift.accessibility", value: String(points), locale: locale))
        }
        return parts.joined(separator: "\n")
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 某一刻画成什么样，全是 0 到 1 的进度和小幅度的偏移。
nonisolated struct AIImproveSwitchFrame: Equatable, Sendable {
    /// 是否打开着。
    var isOn: Bool

    /// 离开始播过了几秒；没在播时是一个很大的数。
    var time: Double

    /// 豆芽长了多少。
    var growth: Double

    /// 豆子染红了多少。
    var fill: Double

    /// 实心数字的透明度。
    var numberOpacity: Double

    /// 数字的放大倍数，每飞到一颗小豆弹一下。
    var numberScale: Double

    /// 已经飞到几颗小豆。
    var arrivedBeans: Int

    /// 这一次是不是从没打开过的样子开始播的；从半路折回来的不再跳、不起涟漪。
    var startsFromClosed: Bool

    /// 已经凑到几点。
    ///
    /// - Parameter points: 一共送几点。
    func collectedPoints(of points: Int) -> Int {
        guard arrivedBeans < AIImproveSwitchMotion.beanCount else { return points }
        return points * arrivedBeans / AIImproveSwitchMotion.beanCount
    }
}

/// 开关动画的时间轴：记着从哪个样子、什么时候开始往哪边走，任何时刻都能算出该画成什么样。
nonisolated struct AIImproveSwitchMotion: Equatable, Sendable {
    /// 飞几颗小豆。
    static let beanCount = 6

    /// 第一颗小豆什么时候起飞、每颗隔多久、飞多久。
    static let beanStart = 0.9
    static let beanInterval = 0.06
    static let beanFlight = 0.42

    /// 播多久算完：最后一颗小豆落定、叶子晃停。
    static let duration = 2.4

    /// 往哪边走。
    let isOn: Bool

    /// 什么时候开始的；为 nil 时已经到位。
    let startedAt: Date?

    /// 开始时的样子。
    private let origin: AIImproveSwitchFrame

    /// 已经到位的样子。
    ///
    /// - Parameter isOn: 是否打开。
    init(isOn: Bool) {
        self.isOn = isOn
        startedAt = nil
        origin = Self.restingFrame(isOn: isOn)
    }

    /// 从某个样子开始往另一边走。
    private init(isOn: Bool, startedAt: Date, origin: AIImproveSwitchFrame) {
        self.isOn = isOn
        self.startedAt = startedAt
        self.origin = origin
    }

    /// 从此刻的样子折去另一边。
    ///
    /// - Parameters:
    ///   - isOn: 往哪边走。
    ///   - date: 此刻。
    func turning(isOn: Bool, at date: Date) -> AIImproveSwitchMotion {
        AIImproveSwitchMotion(isOn: isOn, startedAt: date, origin: frame(at: date))
    }

    /// 某一刻的样子。
    ///
    /// - Parameter date: 时刻。
    func frame(at date: Date) -> AIImproveSwitchFrame {
        guard let startedAt else { return origin }
        let time = max(0, date.timeIntervalSince(startedAt))
        guard time < Self.duration else { return Self.restingFrame(isOn: isOn) }
        return isOn ? openingFrame(at: time) : closingFrame(at: time)
    }

    /// 打开的过程：先染红、跳一下，落地后长出来，小豆再一颗颗飞过去。
    private func openingFrame(at time: Double) -> AIImproveSwitchFrame {
        let arrived = (0..<Self.beanCount).filter { time >= Self.arrival(ofBean: $0) }.count
        let sinceArrival = arrived == 0 ? 0 : time - Self.arrival(ofBean: arrived - 1)
        return AIImproveSwitchFrame(
            isOn: true,
            time: time,
            growth: Curve.mix(origin.growth, 1, Curve.easeInOut((time - 0.3) / 0.8)),
            fill: max(origin.fill, Curve.easeOut(time / 0.2)),
            numberOpacity: arrived > 0 ? 1 : 0,
            numberScale: arrived > 0 ? 1 + 0.1 * exp(-sinceArrival * 16) : 1,
            arrivedBeans: arrived,
            startsFromClosed: origin.growth < 0.05
        )
    }

    /// 取消的过程：豆芽收回去，红色最后褪掉，数字按当时的样子淡出。
    private func closingFrame(at time: Double) -> AIImproveSwitchFrame {
        let growth = Curve.mix(origin.growth, 0, Curve.easeInOut(time / 0.52))
        return AIImproveSwitchFrame(
            isOn: false,
            time: time,
            growth: growth,
            fill: Curve.mix(origin.fill, 0, Curve.smoothStep(0.42, 0.7, time)),
            numberOpacity: origin.numberOpacity * Curve.smoothStep(0, 0.5, growth),
            numberScale: 1,
            arrivedBeans: origin.arrivedBeans,
            startsFromClosed: false
        )
    }

    /// 第几颗小豆什么时候飞到。
    private static func arrival(ofBean index: Int) -> Double {
        beanStart + Double(index) * beanInterval + beanFlight
    }

    /// 停着不动的样子。
    private static func restingFrame(isOn: Bool) -> AIImproveSwitchFrame {
        AIImproveSwitchFrame(
            isOn: isOn,
            time: 99,
            growth: isOn ? 1 : 0,
            fill: isOn ? 1 : 0,
            numberOpacity: isOn ? 1 : 0,
            numberScale: 1,
            arrivedBeans: isOn ? beanCount : 0,
            startsFromClosed: false
        )
    }

    /// 样稿里用的几条缓动曲线。
    nonisolated enum Curve {
        /// 夹在 0 到 1 之间。
        static func clamp(_ value: Double) -> Double { min(1, max(0, value)) }

        /// 从 a 到 b 走了 t。
        static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

        /// 从 start 到 end 之间平滑地从 0 到 1。
        static func smoothStep(_ start: Double, _ end: Double, _ value: Double) -> Double {
            let t = clamp((value - start) / (end - start))
            return t * t * (3 - 2 * t)
        }

        /// 先快后慢。
        static func easeOut(_ value: Double) -> Double { 1 - pow(1 - clamp(value), 3) }

        /// 两头慢、中间快。
        static func easeInOut(_ value: Double) -> Double {
            let t = clamp(value)
            return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        }
    }
}

/// 把某一刻的样子画出来：手绘外框、地面、豆芽、豆子、闪光和飞着的小豆。尺寸照样稿，豆芽用登录页的笔画。
private struct AIImproveSwitchDrawing {
    /// 要画的样子。
    let frame: AIImproveSwitchFrame

    /// 右边点数那一栏的宽度；不送点时为 0，也不飞小豆。
    let giftWidth: CGFloat

    /// 豆芽缩小到多大。
    private static let scale: CGFloat = 0.36

    /// 样稿的行高；行更高时豆芽跟着居中。
    private static let designHeight: CGFloat = 104

    private typealias Curve = AIImproveSwitchMotion.Curve

    /// 画一帧。
    ///
    /// - Parameters:
    ///   - context: 画布。
    ///   - size: 画布大小。
    func draw(in context: inout GraphicsContext, size: CGSize) {
        drawEdge(in: context, size: size)
        let origin = CGPoint(x: -1, y: 6 + (size.height - Self.designHeight) / 2)
        var sprout = context
        sprout.translateBy(x: origin.x, y: origin.y)
        sprout.scaleBy(x: Self.scale, y: Self.scale)
        drawSprout(in: sprout)
        if giftWidth > 0 {
            drawFlyingBeans(in: context, size: size, origin: origin)
        }
    }

    /// 手绘外框：平时是淡灰的，打开时墨线从左边中点向上下两边描到右边。
    private func drawEdge(in context: GraphicsContext, size: CGSize) {
        let progress = Curve.smoothStep(0.05, 1, frame.growth)
        for isUpper in [true, false] {
            let edge = Self.edge(isUpper: isUpper, size: size)
            context.stroke(edge, with: .color(.primary.opacity(0.22)), lineWidth: 1)
            guard progress > 0 else { continue }
            context.stroke(
                edge.trimmedPath(from: 0, to: progress),
                with: .color(.primary),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
            )
        }
    }

    /// 外框的上半或下半：从左边中点出发，在右边中点会合，角上有一点手抖。
    private static func edge(isUpper: Bool, size: CGSize) -> Path {
        let radius: CGFloat = 18
        let top: CGFloat = isUpper ? 1 : size.height - 1
        let side: CGFloat = isUpper ? -1 : 1
        let middle = size.height / 2
        let right = size.width - 1
        /// 第几个点往哪边偏一点；同一个点每次都一样，不会跳。
        func jittered(_ x: CGFloat, _ y: CGFloat, _ index: CGFloat) -> CGPoint {
            CGPoint(
                x: x + sin(index * 2.7 + (isUpper ? 0 : 4)) * 0.9,
                y: y + cos(index * 3.9 + (isUpper ? 1 : 2)) * 0.9
            )
        }
        var path = Path()
        path.move(to: CGPoint(x: 1, y: middle))
        path.addLine(to: jittered(1, top - side * radius, 1))
        path.addQuadCurve(to: jittered(1 + radius, top, 2), control: CGPoint(x: 1, y: top))
        path.addCurve(
            to: jittered(right - radius, top, 5),
            control1: jittered(size.width * 0.36, top, 3),
            control2: jittered(size.width * 0.7, top, 4)
        )
        path.addQuadCurve(to: jittered(right, top - side * radius, 6), control: CGPoint(x: right, y: top))
        path.addLine(to: CGPoint(x: right, y: middle))
        return path
    }

    /// 地面、茎、叶子、豆子和闪光；坐标是登录页插画的 240 画布。
    private func drawSprout(in context: GraphicsContext) {
        let time = frame.time
        let line = StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
        let stemProgress = Curve.smoothStep(0, 0.62, frame.growth)

        // 豆子落地时地面轻轻一颤
        let ripple = frame.isOn && frame.startsFromClosed && time > 0.3 ? exp(-(time - 0.3) * 8) * sin((time - 0.3) * 34) * 7 : 0
        context.stroke(Self.ground(ripple: ripple), with: .color(.primary), style: line)

        let stem = SproutLinePart.stemPath
        if stemProgress > 0 {
            context.stroke(stem.trimmedPath(from: 0, to: stemProgress), with: .color(.primary), style: line)
        }

        // 长好以后叶子晃两下停住
        let sinceGrown = max(0, time - 0.95)
        let sway = frame.isOn ? exp(-sinceGrown * 4.2) * sin(sinceGrown * 15) * 7 : 0
        drawLeaf(.leftLeaf, progress: Curve.smoothStep(0.4, 0.82, frame.growth), sway: sway, in: context, line: line)
        drawLeaf(.rightLeaf, progress: Curve.smoothStep(0.52, 0.94, frame.growth), sway: sway, in: context, line: line)

        drawBean(tip: stem.trimmedPath(from: 0, to: max(0.001, stemProgress)).currentPoint ?? SproutLinePart.stemBase, in: context)
        drawSparks(in: context)
    }

    /// 地面，中间鼓起或陷下一点。
    private static func ground(ripple: Double) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 42, y: 199))
        path.addCurve(
            to: CGPoint(x: 118, y: 196 + ripple),
            control1: CGPoint(x: 70, y: 191), control2: CGPoint(x: 94, y: 203 + ripple)
        )
        path.addCurve(
            to: CGPoint(x: 192, y: 197),
            control1: CGPoint(x: 144, y: 189 + ripple), control2: CGPoint(x: 170, y: 203)
        )
        return path
    }

    /// 一片叶子：绕着和茎相连的那一点张开。
    private func drawLeaf(
        _ part: SproutLinePart,
        progress: Double,
        sway: Double,
        in context: GraphicsContext,
        line: StrokeStyle
    ) {
        guard progress > 0 else { return }
        let base = CGPoint(x: part.anchor.x * SproutGeometry.canvas, y: part.anchor.y * SproutGeometry.canvas)
        let overshoot = frame.isOn ? 1 + 0.12 * sin(progress * .pi) : 1
        let size = max(0.001, progress * overshoot)
        var leaf = context
        leaf.opacity = Curve.smoothStep(0, 0.12, progress)
        leaf.translateBy(x: base.x, y: base.y)
        leaf.rotate(by: .degrees(part.liftDirection * ((1 - progress) * 62 + sway)))
        leaf.scaleBy(x: size, y: size)
        leaf.translateBy(x: -base.x, y: -base.y)
        leaf.stroke(part.path, with: .color(.primary), style: line)
    }

    /// 豆子：没打开时是虚线的空心豆，打开后从下往上染红，顶在芽尖上。
    private func drawBean(tip: CGPoint, in context: GraphicsContext) {
        let (hop, squash) = beanBounce
        let radius = SproutGeometry.beanRadius
        var bean = context
        bean.translateBy(
            x: tip.x - Curve.smoothStep(0, 0.62, frame.growth),
            y: tip.y - radius - hop + radius * (1 - squash)
        )
        bean.scaleBy(x: 2 - squash, y: squash)
        if frame.fill > 0 {
            var filled = bean
            filled.clip(to: Path(CGRect(x: -30, y: Curve.mix(24, -24, frame.fill), width: 60, height: 60)))
            filled.fill(
                Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)),
                with: .color(Color(.ledgerRed))
            )
        }
        let ringOpacity = 1 - Curve.smoothStep(0.6, 1, frame.fill)
        if ringOpacity > 0 {
            bean.opacity = ringOpacity
            bean.stroke(
                Path(ellipseIn: CGRect(x: -20, y: -20, width: 40, height: 40)),
                with: .color(.primary),
                style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [9, 8])
            )
        }
    }

    /// 豆子跳多高、压扁多少：打开时蹲一下、跳起来、落地弹两下；收回时落地轻轻一顿。
    private var beanBounce: (hop: Double, squash: Double) {
        let time = frame.time
        guard frame.isOn else {
            let sinceLanding = time - 0.5
            return (0, sinceLanding > 0 ? 1 - 0.09 * exp(-sinceLanding * 14) * cos(sinceLanding * 26) : 1)
        }
        guard frame.startsFromClosed else { return (0, 1) }
        if time < 0.06 { return (sin(time / 0.3 * .pi) * 34, Curve.mix(1, 0.84, time / 0.06)) }
        if time < 0.3 { return (sin(time / 0.3 * .pi) * 34, Curve.mix(0.84, 1.08, Curve.smoothStep(0.06, 0.16, time))) }
        return (0, 1 - 0.2 * exp(-(time - 0.3) * 13) * cos((time - 0.3) * 30))
    }

    /// 长好那一刻，豆子旁边闪三道短线。
    private func drawSparks(in context: GraphicsContext) {
        guard frame.isOn else { return }
        let lines: [(CGPoint, CGPoint)] = [
            (CGPoint(x: 82, y: 44), CGPoint(x: 74, y: 36)),
            (CGPoint(x: 78, y: 60), CGPoint(x: 66, y: 58)),
            (CGPoint(x: 98, y: 32), CGPoint(x: 95, y: 21))
        ]
        for (index, line) in lines.enumerated() {
            let progress = Curve.clamp((frame.time - 0.98 - Double(index) * 0.05) / 0.22)
            guard progress > 0, progress < 1 else { continue }
            var path = Path()
            path.move(to: line.0)
            path.addLine(to: line.1)
            // 前半程划出去，后半程从头擦掉
            let range = progress < 0.5 ? (0, progress * 2) : (progress * 2 - 1, 1)
            context.stroke(
                path.trimmedPath(from: range.0, to: range.1),
                with: .color(.primary.opacity(0.6)),
                style: StrokeStyle(lineWidth: 4, lineCap: .round)
            )
        }
    }

    /// 六颗小豆从豆子那里划着弧线飞到点数上。
    private func drawFlyingBeans(in context: GraphicsContext, size: CGSize, origin: CGPoint) {
        guard frame.isOn else { return }
        let start = CGPoint(x: origin.x + 113 * Self.scale, y: origin.y + 62 * Self.scale)
        let end = CGPoint(x: size.width - giftWidth / 2 - 6, y: size.height / 2 - 9)
        for index in 0..<AIImproveSwitchMotion.beanCount {
            let begin = AIImproveSwitchMotion.beanStart + Double(index) * AIImproveSwitchMotion.beanInterval
            let progress = Curve.clamp((frame.time - begin) / AIImproveSwitchMotion.beanFlight)
            guard progress > 0, progress < 1 else { continue }
            let along = Curve.easeInOut(progress) * 0.35 + progress * 0.65
            let height = 34 + Double(index * 7 % 5) * 3
            let radius = 3.6 * Curve.smoothStep(0, 0.12, progress) * (1 - 0.35 * Curve.smoothStep(0.85, 1, progress))
            let center = CGPoint(
                x: Curve.mix(start.x, end.x, along),
                y: Curve.mix(start.y, end.y, along) - sin(along * .pi) * height
            )
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                with: .color(Color(.ledgerRed))
            )
        }
    }
}

#Preview {
    @Previewable @State var isOn = false
    AIImproveSwitch(isOn: $isOn, points: 60)
        .padding(24)
        .paperPage()
}
