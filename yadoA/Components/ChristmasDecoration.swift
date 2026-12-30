import SwiftUI

// MARK: - 圣诞季

/// 圣诞装饰出现的日子：每年 12 月 13 日到次年 1 月 15 日（含两头），按设备当前时区的公历日期算。
///
/// 季内首页汇总框、账户页汇总卡片挂上积雪、冬青和彩灯，会员印戴圣诞帽；图表页走势卡片落雪、插冬青；「我的」页头像戴圣诞帽。
/// 每年自动出现、自动收起，不给用户开关。
nonisolated enum ChristmasSeason {
    /// 开始的公历月、日。
    static let start = (month: 12, day: 13)

    /// 结束的公历月、日，在下一年。
    static let end = (month: 1, day: 15)

    /// 开发页手动指定显示与否的存储键；只有调试包会读写。
    static let debugOverrideStorageKey = "debug.christmasDecoration"

    /// 开发页的手动指定。
    enum DebugOverride: String, CaseIterable {
        /// 不管日期，一直显示。
        case shown
        /// 不管日期，一直不显示。
        case hidden
    }

    /// 时刻是否落在圣诞季里；固定用公历，避免设备使用农历、佛历等日历时月日含义不同。
    ///
    /// - Parameter date: 要判断的时刻，按设备当前时区换算日期。
    static func contains(_ date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let components = calendar.dateComponents([.month, .day], from: date)
        guard let month = components.month, let day = components.day else { return false }
        let value = month * 100 + day
        return value >= start.month * 100 + start.day || value <= end.month * 100 + end.day
    }

    /// 此刻是否显示圣诞装饰：UI 自动化、截图和录宣传视频时一律不显示，保持画面稳定；开发页指定过时按指定，否则看日期。
    ///
    /// - Parameters:
    ///   - date: 当前时刻。
    ///   - debugOverride: 开发页的手动指定，存的是 `DebugOverride` 的原始值；正式包传 nil。
    static func isShown(at date: Date, debugOverride: String?) -> Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing-in-memory") {
            return arguments.contains("--ui-testing-christmas")
        }
        switch debugOverride.flatMap(DebugOverride.init(rawValue:)) {
        case .shown: return true
        case .hidden: return false
        case nil: break
        }
        #endif
        return contains(date)
    }
}

private nonisolated struct ChristmasDecorationKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// 是否挂圣诞装饰；只由 `AppTabView` 按日期写入，页面只读。默认不挂，预览和首次引导里保持原样。
    nonisolated var showsChristmasDecoration: Bool {
        get { self[ChristmasDecorationKey.self] }
        set { self[ChristmasDecorationKey.self] = newValue }
    }
}

// MARK: - 出场

/// 挂圣诞装饰的位置；每一处在一次启动里只播一次出场动画。
nonisolated enum ChristmasDecorationPlacement: Sendable {
    /// 首页汇总框。
    case homeSummary

    /// 账户页汇总卡片。
    case accountsSummary

    /// 图表页走势卡片。
    case chartsTrend

    /// 「我的」页头像的圣诞帽。
    case profileAvatar
}

/// 记下这次启动里哪些位置已经播过出场动画：同一处之后再出现（切 Tab、返回）直接是挂好的样子，和会员印的落印一样不反复播。
enum ChristmasDecorationPlayback {
    /// 这次启动里播过动画的位置。
    private static var played: Set<ChristmasDecorationPlacement> = []

    /// 这一处是否已经播过。
    ///
    /// - Parameter placement: 位置。
    /// - Returns: 播过为 true。
    static func hasPlayed(_ placement: ChristmasDecorationPlacement) -> Bool {
        played.contains(placement)
    }

    /// 记下这一处已经播过。
    ///
    /// - Parameter placement: 位置。
    static func markPlayed(_ placement: ChristmasDecorationPlacement) {
        played.insert(placement)
    }
}

// MARK: - 颜色

/// 圣诞装饰用的几种颜色：雪、彩灯的暖金；红和绿直接用账本红、账本绿，不另加。
nonisolated enum ChristmasPalette {
    /// 雪：浅色下纯白，深色下压暗一点的米白，不在深色纸面上刺眼。
    static let snow = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xE9 / 255, green: 0xE7 / 255, blue: 0xE1 / 255, alpha: 1)
            : .white
    })

    /// 彩灯的暖金。
    static let gold = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xF2 / 255, green: 0xC1 / 255, blue: 0x4E / 255, alpha: 1)
            : UIColor(red: 0xE0 / 255, green: 0xA9 / 255, blue: 0x3B / 255, alpha: 1)
    })

    /// 墨线描边：和手绘框同一支笔，淡一点。
    static let ink = Color.primary.opacity(0.8)
}

// MARK: - 积雪

/// 框顶的一层积雪：上沿鼓成几团，下沿贴着框线，垂下几滴。
///
/// 下沿在 `rect.maxY`，鼓起的雪团高出约 20pt，雪滴从下沿往下垂；摆的时候把 `rect.maxY` 对到框线下面一点。
struct ChristmasSnowCap: Shape {
    /// 笔迹种子，决定每一团雪的高矮。
    var seed: UInt64 = 77

    /// 雪团数量。
    private let bumps = 6

    /// 雪团的基础高度。
    private let thickness: CGFloat = 13

    /// 雪滴：在宽度上的位置比例、垂下的长度、半宽；从右往左排，和下沿的走向一致。
    private let drips: [(position: CGFloat, length: CGFloat, halfWidth: CGFloat)] = [
        (0.8, 11, 5.5), (0.52, 7, 4.5), (0.2, 9, 5)
    ]

    func path(in rect: CGRect) -> Path {
        var jitter = HandDrawnJitter(seed: seed)
        let width = rect.width
        let step = width / CGFloat(bumps)
        // 坐标原点放在下沿往上 3pt，和样稿同一套数
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x, y: rect.maxY - 3 + y)
        }

        var path = Path()
        path.move(to: point(0, 3))
        path.addQuadCurve(to: point(5, -4), control: point(1, -3))
        for index in 0..<bumps {
            let end = min(width - 5, CGFloat(index + 1) * step)
            let height = thickness + (jitter.next() + 1) * 2.2
            path.addQuadCurve(
                to: point(end, -4 + jitter.next() * 1.4),
                control: point(CGFloat(index) * step + step / 2, -height)
            )
        }
        path.addQuadCurve(to: point(width, 3), control: point(width - 1, -3))
        for drip in drips {
            let x = width * drip.position
            let bottom = 3 + drip.length
            path.addLine(to: point(x + drip.halfWidth, 3))
            path.addQuadCurve(to: point(x, bottom), control: point(x + drip.halfWidth, bottom))
            path.addQuadCurve(to: point(x - drip.halfWidth, 3), control: point(x - drip.halfWidth, bottom))
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - 冬青

/// 一片冬青叶：横放，叶尖朝右，两侧各四个尖，尖与尖之间往里凹。按 26×14 的比例画满 `rect`。
struct HollyLeaf: Shape {
    func path(in rect: CGRect) -> Path {
        let top: [CGPoint] = [
            CGPoint(x: 0, y: 7), CGPoint(x: 6, y: 2.2), CGPoint(x: 11.5, y: 0.4),
            CGPoint(x: 17, y: 0.6), CGPoint(x: 22, y: 2.4), CGPoint(x: 26, y: 7)
        ]
        let bottom = top.map { CGPoint(x: $0.x, y: 14 - $0.y) }.reversed()
        let points = top + bottom.dropFirst()
        let scaleX = rect.width / 26
        let scaleY = rect.height / 14
        func mapped(_ point: CGPoint) -> CGPoint {
            CGPoint(x: rect.minX + point.x * scaleX, y: rect.minY + point.y * scaleY)
        }

        var path = Path()
        path.move(to: mapped(points[0]))
        for index in 1..<points.count {
            let from = points[index - 1]
            let to = points[index]
            let middle = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
            // 上半边往下凹、下半边往上凹，凹进去的地方才显出叶尖
            let control = CGPoint(x: middle.x, y: middle.y + (middle.y < 7 ? 3.4 : -3.4))
            path.addQuadCurve(to: mapped(to), control: mapped(control))
        }
        path.closeSubpath()
        return path
    }
}

/// 一小枝冬青：两片账本绿的叶子、三颗账本红的果子。默认 59×49pt，中心是果子。
///
/// 出场时两片叶子从合拢朝上的一枝往两边展开，果子再一颗颗冒出来；打开「减弱动态效果」时只淡入。
struct ChristmasHolly: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 叶子长度；整枝按它缩放。
    var leafLength: CGFloat = 21.3

    /// 是否已经展开；从 false 变成 true 时播出场动画。
    var isUnfolded = true

    /// 叶子开始展开的延迟（秒），等雪先落下。
    private static let leafDelay: Double = 0.2

    /// 第一颗果子冒出来的延迟（秒），之后每颗再晚一点。
    private static let berryDelay: Double = 0.38

    var body: some View {
        let scale = leafLength / 26
        ZStack {
            // 合拢时两片叶子都朝正上方（约 -97°）
            leaf(angle: -160, foldedTurn: 63, scale: scale)
            leaf(angle: -35, foldedTurn: -62, scale: scale)
            berry(x: -3 * scale, y: 0.5 * scale, radius: 3.8 * scale, order: 0)
            berry(x: 4 * scale, y: -0.5 * scale, radius: 3.4 * scale, order: 1)
            berry(x: 0.4 * scale, y: 5.6 * scale, radius: 3.3 * scale, order: 2)
        }
        .frame(width: 72 * scale, height: 60 * scale)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 还没展开、要做位移动画；减弱动态效果时不动，只淡入。
    private var isFolded: Bool {
        !isUnfolded && !reduceMotion
    }

    /// 一片叶子，叶柄在中心，朝 `angle` 方向伸出去；没展开时再多转 `foldedTurn` 度、缩小，合在一起。
    private func leaf(angle: Double, foldedTurn: Double, scale: CGFloat) -> some View {
        leafShape(scale: scale)
            .rotationEffect(.degrees(angle))
            // 绕叶柄转开，带一点回弹
            .animation(.spring(duration: 0.55, bounce: 0.3).delay(Self.leafDelay)) {
                $0.rotationEffect(.degrees(isFolded ? foldedTurn : 0))
                    .scaleEffect(isFolded ? 0.3 : 1)
            }
            .animation(.linear(duration: 0.15).delay(Self.leafDelay)) {
                $0.opacity(isUnfolded ? 1 : 0)
            }
    }

    /// 叶子本身：叶柄（左端中点）已经挪到中心。
    private func leafShape(scale: CGFloat) -> some View {
        let length = 26 * scale
        let width = 14 * scale
        return ZStack {
            HollyLeaf().fill(Color(.ledgerGreen))
            HollyLeaf().stroke(ChristmasPalette.ink.opacity(0.9), style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))
            // 叶脉：纸色一笔
            Path { path in
                path.move(to: CGPoint(x: 2 * scale, y: width / 2))
                path.addQuadCurve(to: CGPoint(x: 23 * scale, y: width / 2), control: CGPoint(x: 13 * scale, y: width / 2 - scale))
            }
            .stroke(Color(.paperBackground).opacity(0.7), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
        }
        .frame(width: length, height: width)
        // 先把叶柄（左端中点）挪到中心，之后的旋转都绕中心
        .offset(x: length / 2 + scale)
    }

    /// 一颗果子，带一点高光；出场时按 `order` 依次从中心弹出来。
    private func berry(x: CGFloat, y: CGFloat, radius: CGFloat, order: Int) -> some View {
        let delay = Self.berryDelay + Double(order) * 0.06
        return ZStack {
            Circle().fill(Color(.ledgerRed))
            Circle().stroke(Color.black.opacity(0.15), lineWidth: 0.7)
            Circle()
                .fill(Color.white.opacity(0.85))
                .frame(width: radius * 0.56, height: radius * 0.56)
                .offset(x: -radius * 0.35, y: -radius * 0.38)
        }
        .frame(width: radius * 2, height: radius * 2)
        // 先绕果子自己的中心缩放，再挪到位置上
        .animation(.spring(duration: 0.35, bounce: 0.5).delay(delay)) {
            $0.scaleEffect(isFolded ? 0.001 : 1)
        }
        .animation(.linear(duration: 0.12).delay(delay)) {
            $0.opacity(isUnfolded ? 1 : 0)
        }
        .offset(x: x, y: y)
    }
}

// MARK: - 彩灯

/// 一串小彩灯：墨线电线分几段下垂，每段最低处挂一颗灯泡，红、绿、金交替，慢慢一明一暗。
///
/// 电线两端在 `rect` 顶边，灯泡往下垂约 25pt；打开「减弱动态效果」时不闪。
///
/// 出场时电线从左往右拉开，拉到哪颗灯，灯就挂上去晃一下，再从灰亮起来。
struct ChristmasLights: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 是否已经开始挂；false 时什么都不画，等出场。
    var isHung = true

    /// 挂灯动画开始的时刻；nil 时直接是挂好的样子。
    var revealStart: Date?

    /// 灯泡的颜色，依次循环。
    private static let colors: [Color] = [Color(.ledgerRed), Color(.ledgerGreen), ChristmasPalette.gold]

    /// 电线每段下垂的深度。
    private static let sag: CGFloat = 9

    /// 一明一暗的周期（秒）。
    private static let period: Double = 2.4

    /// 电线开始拉开的延迟（秒），等雪先落下。
    private static let wireDelay: Double = 0.28

    /// 电线从左拉到右用的时间（秒）。
    private static let wireDuration: Double = 0.7

    /// 灯泡挂上去晃一下用的弹簧。
    private static let bulbSpring = Spring(duration: 0.5, bounce: 0.45)

    /// 整串挂完、亮完要多久（秒）；过了这个时间调用方可以把 `revealStart` 清掉。
    static let revealDuration: Double = 1.6

    var body: some View {
        // 挂灯的时候按屏幕刷新率画，挂完只需要每秒 20 帧闪烁
        let interval: Double? = revealStart == nil ? 1.0 / 20 : nil
        TimelineView(.animation(minimumInterval: interval, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let elapsed: TimeInterval? = isHung ? revealStart.map { timeline.date.timeIntervalSince($0) } : 0
                Self.draw(
                    in: &context,
                    size: size,
                    time: reduceMotion ? nil : timeline.date.timeIntervalSinceReferenceDate,
                    elapsed: elapsed
                )
            }
        }
        .frame(height: 26)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 电线拉开了多少（0…1），缓入缓出。
    ///
    /// - Parameter elapsed: 挂灯动画开始后过了多久（秒）。
    private static func wireProgress(at elapsed: TimeInterval) -> CGFloat {
        let linear = min(1, max(0, (elapsed - wireDelay) / wireDuration))
        return CGFloat((1 - cos(.pi * linear)) / 2)
    }

    /// 第 `index` 颗灯开始挂上去的时刻（秒）：电线拉到它头顶前一点点。
    ///
    /// - Parameters:
    ///   - index: 第几颗，从左往右。
    ///   - segments: 一共几颗。
    private static func hangStart(index: Int, segments: Int) -> TimeInterval {
        let position = (Double(index) + 0.5) / Double(segments)
        // 缓入缓出曲线走到 position 处用的时间比例
        let fraction = acos(1 - 2 * position) / .pi
        return wireDelay + fraction * wireDuration - 0.06
    }

    /// 画电线和灯泡。
    ///
    /// - Parameters:
    ///   - context: 画布。
    ///   - size: 画布大小，宽度决定分几段。
    ///   - time: 当前时刻（秒），为 nil 时不闪。
    ///   - elapsed: 挂灯动画开始后过了多久（秒），为 nil 时已经挂好。
    private static func draw(in context: inout GraphicsContext, size: CGSize, time: TimeInterval?, elapsed: TimeInterval?) {
        let segments = max(4, Int((size.width / 46).rounded()))
        let step = size.width / CGFloat(segments)

        var wire = Path()
        wire.move(to: .zero)
        for index in 0..<segments {
            let start = CGFloat(index) * step
            wire.addQuadCurve(
                to: CGPoint(x: start + step, y: 0),
                control: CGPoint(x: start + step / 2, y: Self.sag * 2)
            )
        }
        let drawnWire = elapsed.map { wire.trimmedPath(from: 0, to: Self.wireProgress(at: $0)) } ?? wire
        context.stroke(drawnWire, with: .color(Color.primary.opacity(0.7)), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))

        for index in 0..<segments {
            // 挂上去多久了；还没轮到的不画
            var swing = 1.0
            var lit = 1.0
            if let elapsed {
                let hung = elapsed - Self.hangStart(index: index, segments: segments)
                guard hung > 0 else { continue }
                swing = Self.bulbSpring.value(target: 1.0, time: hung)
                let lighting = min(1, max(0, (hung - 0.18) / 0.32))
                lit = 1 - pow(1 - lighting, 3)
            }

            let color = Self.colors[index % Self.colors.count]
            // 每颗错开一点，不一起闪
            let delay = Double(index) * 0.37
            let wave = time.map { 0.5 + 0.5 * cos(($0 + delay) / Self.period * 2 * .pi) } ?? 1
            var bulb = context
            bulb.translateBy(x: CGFloat(index) * step + step / 2, y: Self.sag + 0.6)
            // 越靠两端越往外斜，像真的挂着；刚挂上时多斜一点，弹回来
            bulb.rotate(by: .degrees((Double(index) - Double(segments) / 2) * 4 + 18 * (1 - swing)))
            if swing != 1 || lit != 1 {
                // 绕灯座从小长大，先灰着，再亮起来
                let size = CGFloat(0.2 + 0.8 * swing)
                bulb.scaleBy(x: size, y: size)
                bulb.opacity = min(1, max(0, swing))
                bulb.addFilter(.saturation(lit))
                bulb.addFilter(.brightness(0.2 * (1 - lit)))
            }

            // 光晕：亮的时候大一点
            let glow = Path(ellipseIn: CGRect(x: -7, y: 1, width: 14, height: 14))
            bulb.fill(glow, with: .color(color.opacity(0.1 + 0.35 * wave)))
            // 灯座
            bulb.fill(Path(roundedRect: CGRect(x: -2, y: -0.5, width: 4, height: 3.2), cornerRadius: 0.8), with: .color(Color.primary.opacity(0.8)))
            // 灯泡
            var shape = Path()
            shape.move(to: CGPoint(x: 0, y: 2.4))
            shape.addCurve(to: CGPoint(x: 3.2, y: 9.4), control1: CGPoint(x: 3.6, y: 2.4), control2: CGPoint(x: 4.2, y: 7))
            shape.addCurve(to: CGPoint(x: -3.2, y: 9.4), control1: CGPoint(x: 2.4, y: 11.6), control2: CGPoint(x: -2.4, y: 11.6))
            shape.addCurve(to: CGPoint(x: 0, y: 2.4), control1: CGPoint(x: -4.2, y: 7), control2: CGPoint(x: -3.6, y: 2.4))
            bulb.fill(shape, with: .color(color.opacity(0.55 + 0.45 * wave)))
            bulb.stroke(shape, with: .color(Color.primary.opacity(0.6)), lineWidth: 0.8)
            // 高光
            bulb.fill(Path(ellipseIn: CGRect(x: -2.1, y: 4, width: 1.8, height: 3.2)), with: .color(.white.opacity(0.6)))
        }
    }
}

// MARK: - 圣诞帽

/// 一顶小圣诞帽：账本红的帽身往右耷拉，帽尖挂个白绒球，帽檐一圈白边。按 30×26 的比例画满。
struct SantaHat: View {
    var body: some View {
        GeometryReader { proxy in
            let scale = CGAffineTransform(scaleX: proxy.size.width / 30, y: proxy.size.height / 26)
            let ink = ChristmasPalette.ink.opacity(0.95)
            let stroke = StrokeStyle(lineWidth: 1, lineJoin: .round)
            ZStack {
                Self.crown.applying(scale).fill(Color(.ledgerRed))
                Self.crown.applying(scale).stroke(ink, style: stroke)
                Self.pompom.applying(scale).fill(ChristmasPalette.snow)
                Self.pompom.applying(scale).stroke(ink, style: stroke)
                Self.brim.applying(scale).fill(ChristmasPalette.snow)
                Self.brim.applying(scale).stroke(ink, style: stroke)
            }
        }
        .aspectRatio(30 / 26, contentMode: .fit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 帽身。
    private static let crown: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 3, y: 19))
        path.addCurve(to: CGPoint(x: 21, y: 3), control1: CGPoint(x: 5, y: 9), control2: CGPoint(x: 12, y: 2))
        path.addCurve(to: CGPoint(x: 26, y: 11), control1: CGPoint(x: 25, y: 3.5), control2: CGPoint(x: 27, y: 7))
        path.addCurve(to: CGPoint(x: 20.5, y: 9.5), control1: CGPoint(x: 24, y: 9), control2: CGPoint(x: 22, y: 8.5))
        path.addCurve(to: CGPoint(x: 23.5, y: 19), control1: CGPoint(x: 22, y: 13), control2: CGPoint(x: 23, y: 16))
        path.closeSubpath()
        return path
    }()

    /// 帽尖的绒球。
    private static let pompom = Path(ellipseIn: CGRect(x: 22.6, y: 9.1, width: 6.8, height: 6.8))

    /// 帽檐的白边。
    private static let brim: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 1, y: 18.5))
        path.addQuadCurve(to: CGPoint(x: 25.5, y: 18.5), control: CGPoint(x: 13, y: 15.5))
        path.addQuadCurve(to: CGPoint(x: 25.5, y: 23.5), control: CGPoint(x: 26.5, y: 21))
        path.addQuadCurve(to: CGPoint(x: 1, y: 23.5), control: CGPoint(x: 13, y: 20.5))
        path.addQuadCurve(to: CGPoint(x: 1, y: 18.5), control: CGPoint(x: 0, y: 21))
        path.closeSubpath()
        return path
    }()
}

// MARK: - 汇总框装饰

/// 圣诞装饰在框外多占的位置：顶上给冰雪和冬青，底下给彩灯。
nonisolated enum ChristmasDecorationLayout {
    /// 框顶上方要多留的高度，不让冬青、会员印的帽子顶到上面的控件。
    static let topClearance: CGFloat = 12

    /// 挂彩灯时框底下方要多留的高度，不让灯压到下面的内容。
    static let lightsClearance: CGFloat = 14
}

/// 给手绘框挂圣诞装饰：框顶右半边落一层雪，雪的右端插一枝冬青；需要时框底再挂一串彩灯。
///
/// 位置都按框的右上角和底边算；框外还有启动页装饰多占的边距时，用 `boxInsets` 找回框本身。
///
/// 每一处在一次启动里第一次出现时播一次出场：雪从上面轻轻落到框上、压实；冬青从合拢的一枝往两边展开，果子一颗颗冒出来；
/// 电线从左往右拉开，灯泡挂上去一颗颗亮起。之后再出现直接是挂好的样子；打开「减弱动态效果」时只淡入。
private struct ChristmasBoxDecoration: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 是否显示；不在圣诞季时为 false，什么都不加。
    let isEnabled: Bool

    /// 是否在框底挂彩灯。
    let showsLights: Bool

    /// 当前视图比框本身多出来的边距，例如启动页装饰的 `StartPageDecorationLayout.outsets(isEnabled:)`。
    let boxInsets: EdgeInsets

    /// 彩灯比框底线再低多少；框底下露出一张纸条时，灯改挂在纸条底边，不压纸条上的字。
    let lightsDrop: CGFloat

    /// 位置，决定这次启动里还要不要播出场动画。
    let placement: ChristmasDecorationPlacement

    /// 是否已经挂好；从 false 变成 true 时播出场。
    @State private var isSettled: Bool

    /// 彩灯出场开始的时刻；挂完后清掉，彩灯回到省电的刷新率。
    @State private var lightsRevealStart: Date?

    /// 雪的最大宽度；框窄时按比例缩。
    private static let snowWidth: CGFloat = 186

    /// 雪的右端离框右边的距离，给会员印留出位置。
    private static let snowTrailingInset: CGFloat = 67

    init(
        isEnabled: Bool,
        showsLights: Bool,
        boxInsets: EdgeInsets,
        lightsDrop: CGFloat,
        placement: ChristmasDecorationPlacement
    ) {
        self.isEnabled = isEnabled
        self.showsLights = showsLights
        self.boxInsets = boxInsets
        self.lightsDrop = lightsDrop
        self.placement = placement
        _isSettled = State(initialValue: ChristmasDecorationPlayback.hasPlayed(placement))
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                if isEnabled {
                    GeometryReader { proxy in
                        let width = min(Self.snowWidth, proxy.size.width * 0.53)
                        let trailing = proxy.size.width - Self.snowTrailingInset
                        let isFalling = !isSettled && !reduceMotion
                        ZStack(alignment: .topLeading) {
                            ChristmasSnowCap()
                                .fill(ChristmasPalette.snow)
                                .overlay {
                                    ChristmasSnowCap()
                                        .stroke(ChristmasPalette.ink, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                                }
                                .frame(width: width, height: 20)
                                // 从上面落下来，落到框上时被压扁的雪弹回原样
                                .animation(.spring(duration: 0.6, bounce: 0.18)) {
                                    $0.scaleEffect(x: 1, y: isFalling ? 0.55 : 1, anchor: .bottom)
                                        .offset(y: isFalling ? -18 : 0)
                                }
                                .animation(.linear(duration: 0.22)) {
                                    $0.opacity(isSettled ? 1 : 0)
                                }
                                // 雪的下沿压进框线里 6pt，正好盖住框线
                                .offset(x: trailing - width, y: -14)
                            ChristmasHolly(isUnfolded: isSettled)
                                .position(x: trailing - 12.5, y: -6.4)
                        }
                    }
                    .padding(boxInsets)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                if isEnabled, showsLights {
                    ChristmasLights(isHung: isSettled || reduceMotion, revealStart: lightsRevealStart)
                        .animation(.linear(duration: 0.22)) {
                            $0.opacity(isSettled ? 1 : 0)
                        }
                        // 挂在纸条上时两头跟着纸条往里收
                        .padding(.horizontal, lightsDrop > 0 ? 28 : 16)
                        // 电线挂在框底线上，有纸条时挂在纸条底边
                        .offset(y: 25 + lightsDrop)
                        .padding(boxInsets)
                }
            }
            .task(id: isEnabled) {
                await settle()
            }
    }

    /// 第一次出现时播出场；播过的直接是挂好的样子。
    private func settle() async {
        guard isEnabled else { return }
        guard !isSettled else {
            // 上次挂灯中途离开了页面，回来时直接挂好
            lightsRevealStart = nil
            return
        }
        ChristmasDecorationPlayback.markPlayed(placement)
        let revealsLights = showsLights && !reduceMotion
        if revealsLights {
            lightsRevealStart = .now
        }
        // 各部分的弹簧和先后都挂在各自的视图上，这里只翻状态
        isSettled = true
        guard revealsLights else { return }
        try? await Task.sleep(for: .seconds(ChristmasLights.revealDuration))
        lightsRevealStart = nil
    }
}

/// 给圆形头像戴圣诞帽：第一次出现时帽子从上方歪着落到头上，带一点回弹。
private struct ChristmasAvatarHat: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 是否显示；不在圣诞季时为 false，什么都不加。
    let isEnabled: Bool

    /// 头像直径，帽子按它缩放。
    let avatarSize: CGFloat

    /// 帽子是否已经戴好；从 false 变成 true 时播出场。
    @State private var isOn: Bool

    init(isEnabled: Bool, avatarSize: CGFloat) {
        self.isEnabled = isEnabled
        self.avatarSize = avatarSize
        _isOn = State(initialValue: ChristmasDecorationPlayback.hasPlayed(.profileAvatar))
    }

    /// 帽檐下沿正中，在左右翻过来的帽子画布里的位置；帽子绕这一点歪，也用这一点卡在头像边上。
    private static let brimAnchor = UnitPoint(x: 1 - 13.25 / 30, y: 22 / 26)

    /// 帽子往右歪的角度，也是帽檐落点偏离头顶正上方的角度，帽檐顺着圆边贴住。
    private static let tilt: Double = 35

    func body(content: Content) -> some View {
        content.overlay(alignment: .topLeading) {
            if isEnabled {
                let scale = avatarSize / 96
                let width = 56 * scale
                let height = width * 26 / 30
                let isDropping = !isOn && !reduceMotion
                // 帽檐下沿压进头像边 3pt，帽子套在边框上，不挡住头像里面
                let radius = avatarSize / 2 - 3 * scale
                let angle = Self.tilt * .pi / 180
                let rim = CGPoint(
                    x: avatarSize / 2 + radius * sin(angle),
                    y: avatarSize / 2 - radius * cos(angle)
                )
                SantaHat()
                    // 左右翻过来，帽尖朝头顶耷拉
                    .scaleEffect(x: -1, y: 1)
                    .frame(width: width, height: height)
                    .animation(.spring(duration: 0.48, bounce: 0.38).delay(0.25)) {
                        $0.rotationEffect(.degrees(isDropping ? 30 : 0), anchor: Self.brimAnchor)
                            .offset(x: isDropping ? -4 * scale : 0, y: isDropping ? -22 * scale : 0)
                    }
                    .animation(.linear(duration: 0.14).delay(0.25)) {
                        $0.opacity(isOn ? 1 : 0)
                    }
                    // 绕帽檐下沿往右歪，再把这一点挪到头像右上的边上
                    .rotationEffect(.degrees(Self.tilt), anchor: Self.brimAnchor)
                    .offset(
                        x: rim.x - Self.brimAnchor.x * width,
                        y: rim.y - Self.brimAnchor.y * height
                    )
                    .task {
                        guard !isOn else { return }
                        ChristmasDecorationPlayback.markPlayed(.profileAvatar)
                        isOn = true
                    }
            }
        }
    }
}

extension View {
    /// 给手绘框挂圣诞装饰（积雪、冬青，可选彩灯）；不在圣诞季时什么都不加。
    ///
    /// 要放在框本身的底色和描边之后，有启动页装饰时放在它后面，好压住缝线；会员印再加在它后面，压住冬青。
    /// 装饰伸出框外，调用方要按 `ChristmasDecorationLayout` 在框上下多留位置。
    ///
    /// - Parameters:
    ///   - isEnabled: 是否显示。
    ///   - showsLights: 是否在框底挂彩灯。
    ///   - boxInsets: 当前视图比框本身多出来的边距；直接加在框上时不用传。
    ///   - lightsDrop: 彩灯比框底线再低多少；框底下露出纸条时传纸条底边到框底线的距离。
    ///   - placement: 位置，决定这次启动里还要不要播出场动画。
    func christmasBoxDecoration(
        isEnabled: Bool,
        showsLights: Bool,
        boxInsets: EdgeInsets = EdgeInsets(),
        lightsDrop: CGFloat = 0,
        placement: ChristmasDecorationPlacement
    ) -> some View {
        modifier(ChristmasBoxDecoration(
            isEnabled: isEnabled,
            showsLights: showsLights,
            boxInsets: boxInsets,
            lightsDrop: lightsDrop,
            placement: placement
        ))
    }

    /// 给圆形头像戴一顶圣诞帽，帽檐卡在右上角的头像边上，不挡住头像；不在圣诞季时什么都不加。一次启动里第一次出现时帽子落到头上。
    ///
    /// - Parameters:
    ///   - isEnabled: 是否显示。
    ///   - avatarSize: 头像直径，帽子按它缩放。
    func christmasAvatarHat(isEnabled: Bool, avatarSize: CGFloat) -> some View {
        modifier(ChristmasAvatarHat(isEnabled: isEnabled, avatarSize: avatarSize))
    }
}

#Preview {
    VStack(spacing: 60) {
        RoundedRectangle(cornerRadius: 22)
            .stroke(Color.primary, lineWidth: 1.5)
            .frame(height: 100)
            .christmasBoxDecoration(isEnabled: true, showsLights: true, placement: .homeSummary)
        Circle()
            .fill(Color.primary)
            .frame(width: 96, height: 96)
            .christmasAvatarHat(isEnabled: true, avatarSize: 96)
    }
    .padding(40)
    .background(Color(.paperBackground))
}
