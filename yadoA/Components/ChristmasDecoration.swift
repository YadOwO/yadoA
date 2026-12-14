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
struct ChristmasHolly: View {
    /// 叶子长度；整枝按它缩放。
    var leafLength: CGFloat = 21.3

    var body: some View {
        let scale = leafLength / 26
        ZStack {
            leaf(angle: -160, scale: scale)
            leaf(angle: -35, scale: scale)
            berry(x: -3 * scale, y: 0.5 * scale, radius: 3.8 * scale)
            berry(x: 4 * scale, y: -0.5 * scale, radius: 3.4 * scale)
            berry(x: 0.4 * scale, y: 5.6 * scale, radius: 3.3 * scale)
        }
        .frame(width: 72 * scale, height: 60 * scale)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 一片叶子，叶柄在中心，朝 `angle` 方向伸出去。
    private func leaf(angle: Double, scale: CGFloat) -> some View {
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
        // 先把叶柄（左端中点）挪到中心，再绕中心转
        .offset(x: length / 2 + scale)
        .rotationEffect(.degrees(angle))
    }

    /// 一颗果子，带一点高光。
    private func berry(x: CGFloat, y: CGFloat, radius: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(.ledgerRed))
            Circle().stroke(Color.black.opacity(0.15), lineWidth: 0.7)
            Circle()
                .fill(Color.white.opacity(0.85))
                .frame(width: radius * 0.56, height: radius * 0.56)
                .offset(x: -radius * 0.35, y: -radius * 0.38)
        }
        .frame(width: radius * 2, height: radius * 2)
        .offset(x: x, y: y)
    }
}

// MARK: - 彩灯

/// 一串小彩灯：墨线电线分几段下垂，每段最低处挂一颗灯泡，红、绿、金交替，慢慢一明一暗。
///
/// 电线两端在 `rect` 顶边，灯泡往下垂约 25pt；打开「减弱动态效果」时不闪。
struct ChristmasLights: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 灯泡的颜色，依次循环。
    private static let colors: [Color] = [Color(.ledgerRed), Color(.ledgerGreen), ChristmasPalette.gold]

    /// 电线每段下垂的深度。
    private static let sag: CGFloat = 9

    /// 一明一暗的周期（秒）。
    private static let period: Double = 2.4

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                Self.draw(in: &context, size: size, time: reduceMotion ? nil : timeline.date.timeIntervalSinceReferenceDate)
            }
        }
        .frame(height: 26)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 画电线和灯泡。
    ///
    /// - Parameters:
    ///   - context: 画布。
    ///   - size: 画布大小，宽度决定分几段。
    ///   - time: 当前时刻（秒），为 nil 时不闪。
    private static func draw(in context: inout GraphicsContext, size: CGSize, time: TimeInterval?) {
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
        context.stroke(wire, with: .color(Color.primary.opacity(0.7)), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))

        for index in 0..<segments {
            let color = Self.colors[index % Self.colors.count]
            // 每颗错开一点，不一起闪
            let delay = Double(index) * 0.37
            let wave = time.map { 0.5 + 0.5 * cos(($0 + delay) / Self.period * 2 * .pi) } ?? 1
            var bulb = context
            bulb.translateBy(x: CGFloat(index) * step + step / 2, y: Self.sag + 0.6)
            // 越靠两端越往外斜，像真的挂着
            bulb.rotate(by: .degrees((Double(index) - Double(segments) / 2) * 4))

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
private struct ChristmasBoxDecoration: ViewModifier {
    /// 是否显示；不在圣诞季时为 false，什么都不加。
    let isEnabled: Bool

    /// 是否在框底挂彩灯。
    let showsLights: Bool

    /// 当前视图比框本身多出来的边距，例如启动页装饰的 `StartPageDecorationLayout.outsets(isEnabled:)`。
    let boxInsets: EdgeInsets

    /// 雪的最大宽度；框窄时按比例缩。
    private static let snowWidth: CGFloat = 186

    /// 雪的右端离框右边的距离，给会员印留出位置。
    private static let snowTrailingInset: CGFloat = 67

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                if isEnabled {
                    GeometryReader { proxy in
                        let width = min(Self.snowWidth, proxy.size.width * 0.53)
                        let trailing = proxy.size.width - Self.snowTrailingInset
                        ZStack(alignment: .topLeading) {
                            ChristmasSnowCap()
                                .fill(ChristmasPalette.snow)
                                .overlay {
                                    ChristmasSnowCap()
                                        .stroke(ChristmasPalette.ink, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                                }
                                // 雪的下沿压进框线里 6pt，正好盖住框线
                                .frame(width: width, height: 20)
                                .offset(x: trailing - width, y: -14)
                            ChristmasHolly()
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
                    ChristmasLights()
                        .padding(.horizontal, 16)
                        // 电线挂在框底线上
                        .offset(y: 25)
                        .padding(boxInsets)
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
    func christmasBoxDecoration(isEnabled: Bool, showsLights: Bool, boxInsets: EdgeInsets = EdgeInsets()) -> some View {
        modifier(ChristmasBoxDecoration(isEnabled: isEnabled, showsLights: showsLights, boxInsets: boxInsets))
    }

    /// 给圆形头像戴一顶圣诞帽，斜戴在左上角；不在圣诞季时什么都不加。
    ///
    /// - Parameters:
    ///   - isEnabled: 是否显示。
    ///   - avatarSize: 头像直径，帽子按它缩放。
    func christmasAvatarHat(isEnabled: Bool, avatarSize: CGFloat) -> some View {
        overlay(alignment: .topLeading) {
            if isEnabled {
                let scale = avatarSize / 96
                SantaHat()
                    .frame(width: 66 * scale, height: 57 * scale)
                    // 帽檐落在头顶左侧，往左歪
                    .rotationEffect(.degrees(-18), anchor: UnitPoint(x: 0.5, y: 0.8))
                    .offset(x: -8 * scale, y: -26 * scale)
            }
        }
    }
}

#Preview {
    VStack(spacing: 60) {
        RoundedRectangle(cornerRadius: 22)
            .stroke(Color.primary, lineWidth: 1.5)
            .frame(height: 100)
            .christmasBoxDecoration(isEnabled: true, showsLights: true)
        Circle()
            .fill(Color.primary)
            .frame(width: 96, height: 96)
            .christmasAvatarHat(isEnabled: true, avatarSize: 96)
    }
    .padding(40)
    .background(Color(.paperBackground))
}
