import SwiftUI

/// 墨海某一刻的样子：水位、浪和鲸鱼在哪。只有数据，画法见 `InkSeaSurface`。
nonisolated struct InkSeaFrame: Equatable {
    /// 溅起来的一滴墨水。
    nonisolated struct Drop: Equatable {
        /// 位置，以墨海左上角为原点，飞高了 y 是负的。
        var position: CGPoint

        /// 速度（点每秒）。
        var velocity: CGVector

        /// 半径。
        let radius: CGFloat

        /// 水滴的样子：顺着飞的方向拉长一点，飞得越快越长。
        var path: Path {
            let stretch = 1 + min(0.9, hypot(velocity.dx, velocity.dy) / 900)
            let length = radius * stretch
            let thickness = radius / stretch.squareRoot()
            return Path(ellipseIn: CGRect(x: -length, y: -thickness, width: length * 2, height: thickness * 2))
                .applying(
                    CGAffineTransform(translationX: position.x, y: position.y)
                        .rotated(by: atan2(velocity.dy, velocity.dx))
                )
        }
    }

    /// 水位：0 是平时的水面，1 是涨满整张卡。
    var fill: CGFloat = 0

    /// 浪高的倍数，平时是 1，溅起来时变大。
    var amplitude: CGFloat = 1

    /// 浪走到哪了（秒）。
    var time: Double = 0

    /// 鲸鱼离开原位多远：x 是点数，y 是点数。
    var whaleOffset: CGSize = .zero

    /// 鲸鱼转了多少度。
    var whaleDegrees: Double = 0

    /// 空中的水滴。
    var drops: [Drop] = []

    /// 水面某处的高度。
    ///
    /// - Parameters:
    ///   - x: 横坐标。
    ///   - layout: 摆放位置。
    ///   - phase: 浪错开多少，前后两层浪用不同的值。
    /// - Returns: 纵坐标，从上往下。
    func waterY(at x: CGFloat, layout: InkSeaLayout, phase: Double = 0) -> CGFloat {
        level(in: layout) + swell(at: x, phase: phase)
    }

    /// 水面以下的区域。
    ///
    /// - Parameters:
    ///   - layout: 摆放位置。
    ///   - phase: 浪错开多少。
    ///   - rise: 比主水面高出多少点。
    func waterPath(layout: InkSeaLayout, phase: Double = 0, rise: CGFloat = 0) -> Path {
        let width = layout.size.width
        let bottom = layout.size.height + 9
        var path = Path()
        path.move(to: CGPoint(x: -4, y: bottom))
        var x: CGFloat = -4
        while x <= width + 8 {
            path.addLine(to: CGPoint(x: x, y: waterY(at: x, layout: layout, phase: phase) - rise))
            x += 6
        }
        path.addLine(to: CGPoint(x: x, y: bottom))
        path.closeSubpath()
        return path
    }

    /// 鲸鱼画在哪里：原位加上这一刻的位移，浮在水面时跟着浪起伏，淹没以后慢慢地上下漂。
    ///
    /// - Parameter layout: 摆放位置。
    func whaleRect(layout: InkSeaLayout) -> CGRect {
        let floating = swell(at: layout.whale.midX, phase: 0) * (1 - fill)
        let drifting = CGFloat(sin(time * 0.9)) * 3.2 * fill
        return layout.whale.offsetBy(dx: whaleOffset.width, dy: whaleOffset.height + floating + drifting)
    }

    /// 鲸鱼的角度，带一点随水摇晃。
    var whaleAngle: Angle {
        .degrees(whaleDegrees + Self.sway(at: time))
    }

    /// 鲸鱼随水摇晃的角度。
    static func sway(at time: Double) -> Double {
        sin(time * 0.8 + 0.6) * 2.2
    }

    /// 不算浪的水位。
    private func level(in layout: InkSeaLayout) -> CGFloat {
        layout.restLevel + (InkSeaLayout.fullLevel - layout.restLevel) * fill
    }

    /// 浪在某处起伏多少。
    private func swell(at x: CGFloat, phase: Double) -> CGFloat {
        Self.swell(at: x, time: time, amplitude: amplitude, phase: phase)
    }

    /// 浪在某处起伏多少：两道快慢不同的波叠在一起。整页的入场动画也用它，收进卡片时浪接得上。
    ///
    /// - Parameters:
    ///   - x: 横坐标，以卡片左边为 0。
    ///   - time: 浪走到哪了（秒）。
    ///   - amplitude: 浪高的倍数。
    ///   - phase: 浪错开多少。
    static func swell(at x: CGFloat, time: Double, amplitude: CGFloat, phase: Double = 0) -> CGFloat {
        let long = sin(Double(x) * 0.021 + time * 1.15 + phase) * 3.1
        let short = sin(Double(x) * 0.047 - time * 1.7 + phase * 2) * 1.5
        return CGFloat(long + short) * amplitude
    }
}

/// 墨海的摆放位置：多大、平时水面在哪、鲸鱼停在哪。
nonisolated struct InkSeaLayout: Equatable {
    /// 整张卡的大小。
    let size: CGSize

    /// 平时水面离顶边多远。
    let restLevel: CGFloat

    /// 鲸鱼画板的原位。
    let whale: CGRect

    /// 涨满时水面在顶边以上多远，留出浪的余量，不会露出上沿。
    static let fullLevel: CGFloat = -26

    /// 鲸鱼从原位往下沉多少，就整条藏到卡片底边以下。
    var hiddenDepth: CGFloat {
        size.height - whale.midY + whale.height * 0.68
    }
}

/// 鲸鱼从水底游回原位的起点和快慢；卡片自己的动画和整页的入场动画共用，接起来才不会跳。
nonisolated enum InkSeaReturn {
    /// 从原位左边多远的地方上来。
    static let offsetX: CGFloat = -70

    /// 刚上来时仰着头的角度。
    static let degrees: Double = 26

    /// 游回来的弹簧。
    static let swim = Spring(duration: 0.95, bounce: 0.2)

    /// 摆正身子的弹簧。
    static let turn = Spring(duration: 1.1, bounce: 0.3)
}

/// 推着墨海往前走：每一帧按经过的时间算出水位、浪、鲸鱼和水滴。
///
/// 选中：鲸鱼先往上抬一点，再一头扎下去，溅起一片水；墨水涨满整张卡，鲸鱼从左下角游回来。
/// 取消选中：水退回去。中途改主意也能接着当前的位置走，不跳。
/// 模型选择页上它不会一打开就摆在水面上：先藏在水里，再探出来（`risesOnAppear`）；
/// 前几次打开由整页的入场动画开场，演完用 `takeOver` 接过来。
/// 只在画的时候被 `TimelineView` 调用，不是可观察对象，改它不会触发界面重算。
final class InkSeaMotion {
    /// 一个带速度的数，按弹簧靠近目标。
    private struct Springy {
        /// 当前值。
        var value: Double = 0

        /// 当前速度。
        var velocity: Double = 0

        /// 往目标走一步。
        ///
        /// - Parameters:
        ///   - target: 目标值。
        ///   - spring: 弹簧。
        ///   - deltaTime: 经过的时间（秒）。
        mutating func move(to target: Double, spring: Spring, deltaTime: Double) {
            spring.update(value: &value, velocity: &velocity, target: target, deltaTime: deltaTime)
        }

        /// 直接放到某个值，停住。
        mutating func jump(to value: Double) {
            self.value = value
            velocity = 0
        }
    }

    /// 选中后各个动作的时刻（秒），卡片据此配触感和对勾。
    enum Timeline {
        /// 扎进水里、溅起水花、水开始涨。
        static let splash: Double = 0.3

        /// 整条鲸鱼都没进水里。
        static let submerged: Double = 0.62

        /// 鲸鱼开始往回游。
        static let returnStart: Double = 0.8

        /// 鲸鱼基本回到原位，写对勾。
        static let settled: Double = 1.25
    }

    /// 页面推进来以后，鲸鱼从水里探出来的时刻（秒）。
    private static let surfacing: Double = 0.55

    /// 一帧最多走多久：切到后台再回来时不会一下子跳过去。
    private static let maximumStep: Double = 0.05

    private var lastDate: Date?
    private var isSelected: Bool?
    private var time: Double = 0
    private var amplitude: Double = 1
    private var fill = Springy()
    private var offsetX = Springy()
    private var offsetY = Springy()
    private var degrees = Springy()
    private var drops: [InkSeaFrame.Drop] = []

    /// 水要涨到哪：0 或 1。选中后要等鲸鱼扎下去才变成 1。
    private var fillTarget: Double = 0

    /// 选中后过了多久；没有在演时为 nil。
    private var diveTime: Double?

    /// 这一次选中是否已经溅过水。
    private var hasSplashed = false

    /// 这一次选中鲸鱼是否已经换到左下角，准备游回来。
    private var hasTurnedBack = false

    /// 第一次出现时鲸鱼是否先藏在水里。
    private var risesOnAppear: Bool

    /// 出现后过了多久；鲸鱼已经浮好、或不用探出来时为 nil。
    private var riseTime: Double?

    /// - Parameter risesOnAppear: 第一次出现时鲸鱼先藏在水里，过一会儿再浮上来。
    init(risesOnAppear: Bool = false) {
        self.risesOnAppear = risesOnAppear
    }

    /// 接着整页的入场动画往下演：从它最后一帧的浪和鲸鱼位置开始，看不出换了一层画。
    ///
    /// - Parameters:
    ///   - time: 浪走到哪了（秒）。
    ///   - amplitude: 浪高的倍数。
    ///   - whaleOffset: 鲸鱼离原位还差多远。
    ///   - whaleDegrees: 鲸鱼离摆正还差多少度。
    func takeOver(time: Double, amplitude: CGFloat, whaleOffset: CGSize, whaleDegrees: Double) {
        settle(isSelected: false)
        risesOnAppear = false
        lastDate = nil
        self.time = time
        self.amplitude = Double(amplitude)
        offsetX.jump(to: Double(whaleOffset.width))
        offsetY.jump(to: Double(whaleOffset.height))
        degrees.jump(to: whaleDegrees)
    }

    /// 走到某个时刻，给出这一帧。同一时刻重复调用结果不变。
    ///
    /// - Parameters:
    ///   - date: 时刻。
    ///   - isSelected: 现在是不是选中。
    ///   - layout: 摆放位置。
    ///   - isStatic: 是否开了「减弱动态效果」：直接给选中或没选中的结果，不动。
    func frame(at date: Date, isSelected: Bool, layout: InkSeaLayout, isStatic: Bool) -> InkSeaFrame {
        guard !isStatic else {
            settle(isSelected: isSelected)
            risesOnAppear = false
            lastDate = date
            return InkSeaFrame(fill: isSelected ? 1 : 0)
        }
        if self.isSelected == nil {
            // 第一次出现时已经选中的，水本来就是满的
            settle(isSelected: isSelected)
            if risesOnAppear {
                risesOnAppear = false
                riseTime = 0
                hasSplashed = false
                hideWhale(layout: layout)
            }
        } else if self.isSelected != isSelected {
            self.isSelected = isSelected
            if isSelected {
                startDive()
            } else {
                recede()
            }
        }
        let step = min(max(lastDate.map { date.timeIntervalSince($0) } ?? 0, 0), Self.maximumStep)
        lastDate = date
        if step > 0 {
            advance(by: step, layout: layout)
        }
        return InkSeaFrame(
            fill: CGFloat(fill.value),
            amplitude: CGFloat(amplitude),
            time: time,
            whaleOffset: CGSize(width: offsetX.value, height: offsetY.value),
            whaleDegrees: degrees.value,
            drops: drops
        )
    }

    /// 直接停在选中或没选中的样子。
    private func settle(isSelected: Bool) {
        self.isSelected = isSelected
        fillTarget = isSelected ? 1 : 0
        fill.jump(to: fillTarget)
        offsetX.jump(to: 0)
        offsetY.jump(to: 0)
        degrees.jump(to: 0)
        amplitude = 1
        drops = []
        diveTime = nil
        riseTime = nil
    }

    /// 选中：从头开始扎；鲸鱼还没探出水面的，省掉扎下去那一段，水直接涨，它接着往上游。
    private func startDive() {
        let isStillBelow = riseTime != nil && offsetY.value > 40
        diveTime = isStillBelow ? Timeline.submerged : 0
        hasSplashed = false
        hasTurnedBack = isStillBelow
        riseTime = nil
    }

    /// 取消选中：水退回去，鲸鱼从当前位置游回原位。
    private func recede() {
        diveTime = nil
        riseTime = nil
        fillTarget = 0
        amplitude = 2
    }

    /// 往前走一步。
    private func advance(by step: Double, layout: InkSeaLayout) {
        time += step
        if let diveTime {
            advanceDive(to: diveTime + step, by: step, layout: layout)
        } else if let riseTime {
            advanceRise(to: riseTime + step, by: step, layout: layout)
        } else {
            floatBack(by: step, swim: Spring(duration: 0.8, bounce: 0.15), turn: Spring(duration: 0.9, bounce: 0.2))
        }
        let rise = Spring(duration: fillTarget > 0 ? 0.95 : 0.8, bounce: 0.06)
        fill.move(to: fillTarget, spring: rise, deltaTime: step)
        amplitude += (1 - amplitude) * min(1, step * 2.1)
        moveDrops(by: step, layout: layout)
    }

    /// 选中后的一串动作。
    private func advanceDive(to now: Double, by step: Double, layout: InkSeaLayout) {
        diveTime = now
        if now < Timeline.submerged {
            // 整条沉到底边以下再换位置，不会看见它忽然消失、又忽然冒出来
            let depth = Double(layout.hiddenDepth) + 10
            offsetX.jump(to: Self.keyframe(now, [(0, 0), (0.16, 3), (Timeline.submerged, -34)]))
            offsetY.jump(to: Self.keyframe(now, [(0, 0), (0.16, -13), (Timeline.submerged, depth)]))
            degrees.jump(to: Self.keyframe(now, [(0, 0), (0.16, 9), (Timeline.submerged, -46)]))
        }
        if now >= Timeline.splash, !hasSplashed {
            hasSplashed = true
            splash(layout: layout)
            fillTarget = 1
        }
        if now >= Timeline.submerged, !hasTurnedBack {
            hasTurnedBack = true
            hideWhale(layout: layout)
        }
        if now >= Timeline.returnStart {
            floatBack(by: step, swim: InkSeaReturn.swim, turn: InkSeaReturn.turn)
        }
        if now > 3 {
            diveTime = nil
        }
    }

    /// 打开页面后：鲸鱼先藏着，等页面推进来，再从水里探出来，顶起一点水花。
    private func advanceRise(to now: Double, by step: Double, layout: InkSeaLayout) {
        riseTime = now
        guard now >= Self.surfacing else {
            // 卡片大小可能还在变，一直按最新的大小藏好
            hideWhale(layout: layout)
            return
        }
        if !hasSplashed, now >= Self.surfacing + 0.12 {
            hasSplashed = true
            // 墨水已经涨满的（正用着 DeepSeek），没有水面可顶
            if fillTarget == 0 {
                splash(layout: layout, amplitude: 2.6, count: 6, strength: 0.6)
            }
        }
        floatBack(by: step, swim: InkSeaReturn.swim, turn: InkSeaReturn.turn)
        if now > Self.surfacing + 2 {
            riseTime = nil
        }
    }

    /// 把鲸鱼放到左下角、卡片底边以下，仰着头准备游上来。
    private func hideWhale(layout: InkSeaLayout) {
        offsetX.jump(to: Double(InkSeaReturn.offsetX))
        offsetY.jump(to: Double(layout.hiddenDepth))
        degrees.jump(to: InkSeaReturn.degrees)
    }

    /// 鲸鱼往原位游。
    private func floatBack(by step: Double, swim: Spring, turn: Spring) {
        offsetX.move(to: 0, spring: swim, deltaTime: step)
        offsetY.move(to: 0, spring: swim, deltaTime: step)
        degrees.move(to: 0, spring: turn, deltaTime: step)
    }

    /// 溅起一片水，浪也跟着大起来。水滴要比涨上来的水快，不然一冒头就被淹掉；最高飞到卡片上沿外面一点。
    ///
    /// - Parameters:
    ///   - layout: 摆放位置。
    ///   - amplitude: 浪高的倍数。
    ///   - count: 几滴水。
    ///   - strength: 水滴飞多快，1 是扎下去时的力度。
    private func splash(layout: InkSeaLayout, amplitude: Double = 4.2, count: Int = 13, strength: CGFloat = 1) {
        self.amplitude = amplitude
        let center = layout.whale.minX + layout.whale.width * 0.42
        drops = (0 ..< count).map { _ in
            InkSeaFrame.Drop(
                position: CGPoint(x: center + CGFloat.random(in: -23 ... 23), y: layout.restLevel),
                velocity: CGVector(
                    dx: CGFloat.random(in: -75 ... 75) * strength,
                    dy: CGFloat.random(in: -430 ... -210) * strength
                ),
                radius: CGFloat.random(in: 1 ... 3.3)
            )
        }
    }

    /// 水滴飞起来再落下，碰到水面就没了。
    private func moveDrops(by step: Double, layout: InkSeaLayout) {
        guard !drops.isEmpty else { return }
        let step = CGFloat(step)
        let surface = layout.restLevel + (InkSeaLayout.fullLevel - layout.restLevel) * CGFloat(fill.value)
        for index in drops.indices {
            drops[index].velocity.dy += 620 * step
            drops[index].position.x += drops[index].velocity.dx * step
            drops[index].position.y += drops[index].velocity.dy * step
        }
        drops.removeAll { $0.position.y > surface + 6 }
    }

    /// 几个时刻之间平滑地过渡，每一段起步和收尾都放慢。
    ///
    /// - Parameters:
    ///   - time: 现在的时刻。
    ///   - keys: 时刻和对应的值，按时间排好。
    private static func keyframe(_ time: Double, _ keys: [(time: Double, value: Double)]) -> Double {
        guard let first = keys.first, let last = keys.last else { return 0 }
        guard time > first.time else { return first.value }
        for index in keys.indices.dropFirst() where time < keys[index].time {
            let from = keys[index - 1]
            let to = keys[index]
            let progress = (time - from.time) / (to.time - from.time)
            let eased = progress * progress * (3 - 2 * progress)
            return from.value + (to.value - from.value) * eased
        }
        return last.value
    }
}

/// 墨海里的字用什么颜色：水面以上是墨，水面以下反过来是纸色。
struct InkSeaTone {
    /// 主要文字。
    let primary: Color

    /// 次要文字。
    let secondary: Color

    /// 水面以上。
    static let aboveWater = InkSeaTone(primary: .primary, secondary: .secondary)

    /// 水面以下。
    static let underwater = InkSeaTone(primary: Color(.onInkSea), secondary: Color(.onInkSea).opacity(0.66))
}

/// 一片墨海：手绘方框里装着半框墨水，水面上浮着一条鲸鱼；选中后鲸鱼扎下去，墨水涨满整个框。
///
/// 同一份内容画两层：水面以上用墨色，以下用纸色，靠水线裁开，所以水漫过的字和鲸鱼会跟着反白。
/// 大小由内容决定，平时的水面高度和鲸鱼的位置由 `layout` 按大小算。
struct InkSeaSurface<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 是否选中（墨水涨满）。
    let isSelected: Bool

    /// 方框的笔迹种子。
    let seed: UInt64

    /// 由外面接管的动画；不传时自己管自己的。
    var motion: InkSeaMotion?

    /// 是否画水和鲸鱼。整页的入场动画还没把水送到时为 false，只有纸上的字和方框。
    var showsWater = true

    /// 按大小算出水面和鲸鱼的位置。
    let layout: (CGSize) -> InkSeaLayout

    /// 框里的内容，按给的颜色画；会画两份，读屏只读上面那份。
    @ViewBuilder let content: (InkSeaTone) -> Content

    @State private var ownMotion = InkSeaMotion()

    /// 内容的大小；量到之前先按常见的手机宽度算。
    @State private var size = CGSize(width: 353, height: 236)

    /// 水滴能飞出方框多高。
    private static var headroom: CGFloat { 60 }

    var body: some View {
        let layout = self.layout(size)
        let above = content(.aboveWater)
        let under = content(.underwater)
        let motion = self.motion ?? ownMotion
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion || !showsWater)) { timeline in
            let frame = showsWater
                ? motion.frame(at: timeline.date, isSelected: isSelected, layout: layout, isStatic: reduceMotion)
                : InkSeaFrame()
            above
                .background {
                    if showsWater { farWater(frame, layout: layout) }
                }
                .overlay {
                    if showsWater { nearWater(frame, layout: layout) }
                }
                .overlay {
                    if showsWater {
                        under
                            .mask { InkWaterShape(frame: frame, layout: layout) }
                            .accessibilityHidden(true)
                    }
                }
                .clipShape(HandDrawnBox(cornerRadius: 16, seed: seed))
                .overlay {
                    if showsWater { spray(frame) }
                }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .overlay {
            HandDrawnBox(cornerRadius: 16, seed: seed)
                .stroke(
                    Color.primary.opacity(0.4),
                    style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
                )
        }
    }

    /// 字后面的一层：前面那道淡淡的浪，和水面以上的鲸鱼。
    private func farWater(_ frame: InkSeaFrame, layout: InkSeaLayout) -> some View {
        Canvas { context, _ in
            context.fill(
                frame.waterPath(layout: layout, phase: 1.9, rise: 7),
                with: .color(Color(.inkSea).opacity(0.13))
            )
            InkWhale.draw(
                in: context,
                rect: frame.whaleRect(layout: layout),
                shading: .color(.primary),
                angle: frame.whaleAngle
            )
        }
        .accessibilityHidden(true)
    }

    /// 盖在字上面的一层：墨水，和水面以下的鲸鱼。
    private func nearWater(_ frame: InkSeaFrame, layout: InkSeaLayout) -> some View {
        Canvas { context, _ in
            let water = frame.waterPath(layout: layout)
            context.fill(water, with: .color(Color(.inkSea)))
            var underwater = context
            underwater.clip(to: water)
            InkWhale.draw(
                in: underwater,
                rect: frame.whaleRect(layout: layout),
                shading: .color(Color(.onInkSea)),
                angle: frame.whaleAngle
            )
        }
        .accessibilityHidden(true)
    }

    /// 溅起来的水滴，可以飞出方框。
    private func spray(_ frame: InkSeaFrame) -> some View {
        Canvas { context, _ in
            var air = context
            air.translateBy(x: 0, y: Self.headroom)
            for drop in frame.drops {
                air.fill(drop.path, with: .color(Color(.inkSea)))
            }
        }
        .padding(.top, -Self.headroom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 水面以下的区域，用来裁出反白的那一层字。
private struct InkWaterShape: Shape {
    /// 这一刻的样子。
    let frame: InkSeaFrame

    /// 摆放位置。
    let layout: InkSeaLayout

    func path(in rect: CGRect) -> Path {
        frame.waterPath(layout: layout)
    }
}
