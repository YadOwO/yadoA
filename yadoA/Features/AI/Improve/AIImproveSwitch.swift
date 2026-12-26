import SwiftUI

/// 「帮忙改进 AI」的开关：一整行都能点，右边画着一个手绘开关，一看就知道能点、也能关；还能领赠点时标题后面贴一张「送 60 点」的红签。
///
/// 打开时豆子跳一下落进土里，长出登录页那株豆芽，六颗小豆飞进红签；关掉时叶子合上、茎收回，豆子落回地面，红签褪回空心，
/// 不倒扣、不枯萎，不让人觉得自己做错了事。没打开时，刚出现提示一次：豆子轻轻一跳、开关往右探一下，不循环。
///
/// 动画按时刻逐帧算（`AIImproveSwitchMotion`），中途再点从当前位置折回去。开了「减弱动态效果」时只淡入淡出，也不提示。
/// 样稿见 `docs/prototypes/2026-12-24-ai-improve-switch.html` 的 A（种豆）和 `docs/prototypes/2026-12-24-ai-improve-tap.html` 的 A（开关）。
struct AIImproveSwitch: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 是否打开。
    @Binding var isOn: Bool

    /// 打开送几点；领过了、还没查到时为 nil，不贴红签。
    let points: Int?

    /// 动画走到哪里。
    @State private var motion: AIImproveSwitchMotion

    /// 是否正在播；播完停下，不再逐帧重画。
    @State private var isPlaying = false

    /// 红签的中心在这一行的哪里，小豆往那里飞；还没量到时为 nil。
    @State private var tagCenter: CGPoint?

    /// 内容的最小高度，和样稿一致；字号大时跟着文字长高。
    private static let minHeight: CGFloat = 104

    /// 左边画豆芽的宽度。
    private static let sproutWidth: CGFloat = 78

    /// 小豆会飞出这一行的上边，画布往上多留这么多，不然会被切掉。
    private static let overflow: CGFloat = 28

    /// 量红签位置用的坐标系：这一行。
    nonisolated private static let rowSpace = "ai-improve-switch-row"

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
        Button {
            isOn.toggle()
        } label: {
            TimelineView(.animation(paused: !isPlaying)) { timeline in
                let frame = motion.frame(at: timeline.date)
                row(frame)
                    .background { drawing(frame) }
            }
            .coordinateSpace(.named(Self.rowSpace))
            .contentShape(Rectangle())
        }
        .buttonStyle(AIImproveSwitchPressStyle())
        .onChange(of: isOn) { _, newValue in play(isOn: newValue) }
        // 播完就停；中途又点了，按新的一次重新计时
        .task(id: motion.startedAt) {
            guard isPlaying else { return }
            do {
                try await Task.sleep(for: .seconds(motion.playingTime))
            } catch {
                return
            }
            isPlaying = false
        }
        .task { await hint() }
        .appHaptic(.tap, trigger: isOn)
        // 读屏、开关控制当成普通开关用
        .accessibilityRepresentation {
            Toggle(isOn: $isOn) {
                Text(accessibilityText)
            }
        }
        .accessibilityIdentifier("ai-improve-switch")
    }

    /// 这一行的画：外框、豆芽、开关和飞着的小豆。
    private func drawing(_ frame: AIImproveSwitchFrame) -> some View {
        Canvas { context, size in
            context.translateBy(x: 0, y: Self.overflow)
            AIImproveSwitchDrawing(frame: frame, tagCenter: points == nil ? nil : tagCenter)
                .draw(in: &context, size: CGSize(width: size.width, height: size.height - Self.overflow))
        }
        .padding(.top, -Self.overflow)
        .accessibilityHidden(true)
    }

    /// 一行的文字：标题、红签和说明，右边给开关留出位置。
    private func row(_ frame: AIImproveSwitchFrame) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            heading(frame)
            Text(text("ai.improve.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, Self.sproutWidth)
        .padding(.trailing, AIImproveSwitchDrawing.toggleSize.width + AIImproveSwitchDrawing.toggleInset + 12)
        .padding(.vertical, 14)
        .frame(minHeight: Self.minHeight)
    }

    /// 标题和红签：一行放得下就并排，放不下（英文、大字号）红签换到下一行。
    @ViewBuilder
    private func heading(_ frame: AIImproveSwitchFrame) -> some View {
        let title = Text(text("ai.improve.title"))
            .font(.callout.weight(.semibold))
            .foregroundStyle(.primary)
        if let points {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) {
                    title
                    tag(points, frame: frame)
                }
                VStack(alignment: .leading, spacing: 5) {
                    title
                    tag(points, frame: frame)
                }
            }
        } else {
            title
        }
    }

    /// 「送 60 点」的红签：没打开时是空心的，小豆飞进来一颗染红一点。
    private func tag(_ points: Int, frame: AIImproveSwitchFrame) -> some View {
        let box = HandDrawnBox(cornerRadius: 6, seed: 60)
        return Text(AccountLocalization.formatted("ai.improve.gift.tag", value: String(points), locale: locale))
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background {
                box.fill(Color(.ledgerRed).opacity(0.2 * frame.tagFill))
                box.stroke(Color(.ledgerRed), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            }
            .scaleEffect(frame.tagScale)
            .onGeometryChange(for: CGPoint.self) { proxy in
                let rect = proxy.frame(in: .named(Self.rowSpace))
                return CGPoint(x: rect.midX, y: rect.midY)
            } action: { center in
                tagCenter = center
            }
    }

    /// 刚出现时提示一次能点：等弹层或页面推进来站稳了再动。已经打开、已经点过、减弱动态效果时不提示。
    private func hint() async {
        guard !reduceMotion, (try? await Task.sleep(for: .milliseconds(900))) != nil else { return }
        guard !isOn, motion.startedAt == nil else { return }
        motion = motion.hinting(at: .now)
        isPlaying = true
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

/// 按下时整行微微缩一下，手指一碰就知道点到了；减弱动态效果时改成变淡。
private struct AIImproveSwitchPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed
        // 只给缩放和透明度加动画，不带上里面逐帧算的那些
        configuration.label
            .animation(.spring(duration: 0.25, bounce: 0.4)) { label in
                label
                    .scaleEffect(isPressed && !reduceMotion ? 0.975 : 1)
                    .opacity(isPressed && reduceMotion ? 0.7 : 1)
            }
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

    /// 开关的圆钮滑到哪里：0 在左边，1 在右边。
    var knob: Double

    /// 开关涂黑了多少。
    var trackFill: Double

    /// 红签染红了多少。
    var tagFill: Double

    /// 红签的放大倍数，每飞到一颗小豆弹一下。
    var tagScale: Double

    /// 已经飞到几颗小豆。
    var arrivedBeans: Int

    /// 这一次是不是从没打开过的样子开始播的；从半路折回来的不再跳、不起涟漪。
    var startsFromClosed: Bool

    /// 是不是刚出现时的那次提示。
    var isHinting = false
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

    /// 提示一次播多久。
    static let hintDuration = 0.9

    /// 提示时圆钮往右探多远，全程算 1。
    private static let hintReach = 0.29

    /// 圆钮滑过去要多久。
    private static let knobSlide = 0.26

    /// 往哪边走。
    let isOn: Bool

    /// 是不是只提示一下能点，提示完回到没打开的样子。
    let isHint: Bool

    /// 什么时候开始的；为 nil 时已经到位。
    let startedAt: Date?

    /// 这一次播多久。
    var playingTime: Double { isHint ? Self.hintDuration : Self.duration }

    /// 开始时的样子。
    private let origin: AIImproveSwitchFrame

    /// 已经到位的样子。
    ///
    /// - Parameter isOn: 是否打开。
    init(isOn: Bool) {
        self.isOn = isOn
        isHint = false
        startedAt = nil
        origin = Self.restingFrame(isOn: isOn)
    }

    /// 从某个样子开始往另一边走。
    private init(isOn: Bool, isHint: Bool = false, startedAt: Date, origin: AIImproveSwitchFrame) {
        self.isOn = isOn
        self.isHint = isHint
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

    /// 没打开时提示一次能点；已经打开的不提示。
    ///
    /// - Parameter date: 此刻。
    func hinting(at date: Date) -> AIImproveSwitchMotion {
        guard !isOn else { return self }
        return AIImproveSwitchMotion(isOn: false, isHint: true, startedAt: date, origin: frame(at: date))
    }

    /// 某一刻的样子。
    ///
    /// - Parameter date: 时刻。
    func frame(at date: Date) -> AIImproveSwitchFrame {
        guard let startedAt else { return origin }
        let time = max(0, date.timeIntervalSince(startedAt))
        guard time < playingTime else { return Self.restingFrame(isOn: isOn) }
        if isHint { return Self.hintFrame(at: time) }
        return isOn ? openingFrame(at: time) : closingFrame(at: time)
    }

    /// 提示的过程：豆子轻轻一跳，圆钮往右探一下就回来。
    private static func hintFrame(at time: Double) -> AIImproveSwitchFrame {
        var frame = restingFrame(isOn: false)
        frame.time = time
        frame.isHinting = true
        frame.knob = hintReach * sin(Curve.clamp(time / 0.42) * .pi)
        return frame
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
            knob: Curve.mix(origin.knob, 1, Curve.easeOut(time / Self.knobSlide)),
            trackFill: Curve.mix(origin.trackFill, 1, Curve.easeOut(time / Self.knobSlide)),
            tagFill: max(origin.tagFill, Double(arrived) / Double(Self.beanCount)),
            tagScale: arrived > 0 ? 1 + 0.12 * exp(-sinceArrival * 16) : 1,
            arrivedBeans: arrived,
            startsFromClosed: origin.growth < 0.05
        )
    }

    /// 取消的过程：圆钮滑回去，豆芽收回去，红色最后褪掉，红签按当时的样子褪回空心。
    private func closingFrame(at time: Double) -> AIImproveSwitchFrame {
        let growth = Curve.mix(origin.growth, 0, Curve.easeInOut(time / 0.52))
        return AIImproveSwitchFrame(
            isOn: false,
            time: time,
            growth: growth,
            fill: Curve.mix(origin.fill, 0, Curve.smoothStep(0.42, 0.7, time)),
            knob: Curve.mix(origin.knob, 0, Curve.easeOut(time / Self.knobSlide)),
            trackFill: Curve.mix(origin.trackFill, 0, Curve.easeOut(time / Self.knobSlide)),
            tagFill: Curve.mix(origin.tagFill, 0, Curve.easeOut(time / 0.4)),
            tagScale: 1,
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
            knob: isOn ? 1 : 0,
            trackFill: isOn ? 1 : 0,
            tagFill: isOn ? 1 : 0,
            tagScale: 1,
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

/// 把某一刻的样子画出来：手绘外框、地面、豆芽、豆子、闪光、开关和飞着的小豆。尺寸照样稿，豆芽用登录页的笔画。
private struct AIImproveSwitchDrawing {
    /// 要画的样子。
    let frame: AIImproveSwitchFrame

    /// 红签的中心，小豆往那里飞；不送点时为 nil，不飞小豆。
    let tagCenter: CGPoint?

    /// 开关多大、离右边多远。
    static let toggleSize = CGSize(width: 52, height: 31)
    static let toggleInset: CGFloat = 16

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
        drawToggle(in: context, size: size)
        if let tagCenter {
            drawFlyingBeans(in: context, to: tagCenter, origin: origin)
        }
    }

    /// 右边的手绘开关：没打开时是空心的、圆钮在左，打开后涂满墨色、圆钮滑到右边。
    private func drawToggle(in context: GraphicsContext, size: CGSize) {
        let toggle = Self.toggleSize
        var context = context
        context.translateBy(x: size.width - Self.toggleInset - toggle.width, y: (size.height - toggle.height) / 2)
        if frame.trackFill > 0 {
            context.fill(Self.track, with: .color(.primary.opacity(frame.trackFill)))
        }
        context.stroke(Self.track, with: .color(.primary), lineWidth: 1.7)
        let radius: CGFloat = 10.2
        let end = toggle.height / 2
        let centerX = CGFloat(Curve.mix(end, toggle.width - end, frame.knob))
        let knob = Path(ellipseIn: CGRect(x: centerX - radius, y: end - radius, width: radius * 2, height: radius * 2))
        context.fill(knob, with: .color(Color(.paperBackground)))
        context.stroke(knob, with: .color(.primary), lineWidth: 1.7)
    }

    /// 开关的外圈：一个圆头长条，上下两边略微手抖。
    private static let track: Path = {
        let width = toggleSize.width
        let height = toggleSize.height
        let radius = height / 2
        let curve = radius * 0.55
        var path = Path()
        path.move(to: CGPoint(x: radius, y: 0.5))
        path.addCurve(
            to: CGPoint(x: width - radius, y: 0.4),
            control1: CGPoint(x: width * 0.4, y: -0.3), control2: CGPoint(x: width * 0.6, y: 1)
        )
        path.addCurve(
            to: CGPoint(x: width - 0.1, y: radius + 0.3),
            control1: CGPoint(x: width - radius + curve, y: 0.3), control2: CGPoint(x: width + 0.2, y: radius - curve)
        )
        path.addCurve(
            to: CGPoint(x: width - radius, y: height - 0.3),
            control1: CGPoint(x: width, y: radius + curve), control2: CGPoint(x: width - radius + curve, y: height - 0.2)
        )
        path.addCurve(
            to: CGPoint(x: radius, y: height - 0.2),
            control1: CGPoint(x: width * 0.6, y: height + 0.4), control2: CGPoint(x: width * 0.4, y: height - 0.8)
        )
        path.addCurve(
            to: CGPoint(x: 0.2, y: radius),
            control1: CGPoint(x: radius - curve, y: height), control2: CGPoint(x: -0.1, y: radius + curve)
        )
        path.addCurve(
            to: CGPoint(x: radius, y: 0.5),
            control1: CGPoint(x: 0.1, y: radius - curve), control2: CGPoint(x: radius - curve, y: 0.7)
        )
        path.closeSubpath()
        return path
    }()

    /// 手绘外框：平时是灰的，打开时墨线从左边中点向上下两边描到右边。
    private func drawEdge(in context: GraphicsContext, size: CGSize) {
        let progress = Curve.smoothStep(0.05, 1, frame.growth)
        for isUpper in [true, false] {
            let edge = Self.edge(isUpper: isUpper, size: size)
            // 太淡了像一张不能点的说明卡
            context.stroke(edge, with: .color(.primary.opacity(0.55)), lineWidth: 1.2)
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

    /// 豆子跳多高、压扁多少：打开时蹲一下、跳起来、落地弹两下；收回时落地轻轻一顿；提示时原地轻轻一跳。
    private var beanBounce: (hop: Double, squash: Double) {
        let time = frame.time
        if frame.isHinting {
            guard time >= 0.3 else { return (sin(time / 0.3 * .pi) * 13, 1) }
            return (0, 1 - 0.1 * exp(-(time - 0.3) * 14) * cos((time - 0.3) * 26))
        }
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

    /// 六颗小豆从豆子那里划着弧线飞进红签。
    private func drawFlyingBeans(in context: GraphicsContext, to end: CGPoint, origin: CGPoint) {
        guard frame.isOn else { return }
        let start = CGPoint(x: origin.x + 113 * Self.scale, y: origin.y + 62 * Self.scale)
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
