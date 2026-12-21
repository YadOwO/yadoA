import SwiftUI

/// 会员页墨色舞台的固定颜色：深浅模式下都是同一间暗室，不跟系统外观变。
///
/// 只有墨、纸白和账本红；不加金色、不加彩色。
nonisolated enum MembershipInk {
    /// 舞台中间最亮处。
    static let lit = Color(red: 0x2E / 255, green: 0x30 / 255, blue: 0x34 / 255)

    /// 舞台中段。
    static let middle = Color(red: 0x15 / 255, green: 0x16 / 255, blue: 0x18 / 255)

    /// 舞台四角最暗处。
    static let edge = Color(red: 0x0C / 255, green: 0x0D / 255, blue: 0x0E / 255)

    /// 舞台上的字和线：偏暖的纸白，也是主按钮的底色。
    static let label = Color(red: 0xF1 / 255, green: 0xEF / 255, blue: 0xE8 / 255)

    /// 次要文字。
    static let secondary = label.opacity(0.58)

    /// 更淡的文字。
    static let tertiary = label.opacity(0.3)

    /// 纸白按钮上的字。
    static let onLabel = Color(red: 0x13 / 255, green: 0x14 / 255, blue: 0x16 / 255)

    /// 舞台上弹出的小弹层的底色（「换成年卡」的确认），比舞台中段略亮一点。
    static let surface = Color(red: 0x1D / 255, green: 0x1E / 255, blue: 0x21 / 255)
}

/// 会员页的墨色舞台：中间偏上微亮、四角压暗，上半截铺一层同色的 A 暗纹，缓缓往上移。
///
/// 会员页和开通仪式共用一个舞台；仪式开始时暗纹淡出，像灯暗下来，只留中间一束光。
struct MembershipInkStage: View {
    /// 是否显示 A 暗纹。
    var showsMonogram: Bool

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                EllipticalGradient(
                    stops: [
                        .init(color: MembershipInk.lit, location: 0),
                        .init(color: MembershipInk.middle, location: 0.58),
                        .init(color: MembershipInk.edge, location: 1),
                    ],
                    center: UnitPoint(x: 0.5, y: 0.36),
                    endRadiusFraction: 0.62
                )
                MembershipMonogram()
                    .frame(height: min(440, proxy.size.height * 0.55))
                    .opacity(showsMonogram ? 1 : 0)
                    .animation(.easeInOut(duration: showsMonogram ? 1.2 : 0.6), value: showsMonogram)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A 暗纹：64pt 一格，每格错开放两个小 A，颜色和字一样、透明度很低，往下渐隐；一直缓缓往上移，一格 14 秒。
/// 打开「减弱动态效果」时不动。
private struct MembershipMonogram: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 是否开始往上移。
    @State private var isDrifting = false

    /// 一格的边长。
    private static let tile: CGFloat = 64

    /// 一个小 A（只要 A 的两笔，不带红勾），放在 16 × 19 的框里。
    private static let glyph: Path = {
        var path = Path()
        let points = MembershipMarkGeometry.bodyPolyline
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        path.closeSubpath()
        let frame = CGRect(x: 0, y: 0, width: 16, height: 19)
        return path.applying(MembershipMarkGeometry.transform(viewBox: MembershipMarkGeometry.markViewBox, in: frame))
    }()

    var body: some View {
        let glyph = Self.glyph
        let tile = Self.tile
        let shading = GraphicsContext.Shading.color(MembershipInk.label.opacity(0.055))
        GeometryReader { proxy in
            // 多画一格高，往上移一格正好接上，循环时看不出跳
            Canvas { context, size in
                let columns = Int(size.width / tile) + 1
                let rows = Int(size.height / tile) + 1
                for row in 0 ..< rows {
                    for column in 0 ..< columns {
                        let x = CGFloat(column) * tile
                        let y = CGFloat(row) * tile
                        context.fill(glyph.offsetBy(dx: x + 8, dy: y + 6), with: shading)
                        context.fill(glyph.offsetBy(dx: x + 40, dy: y + 38), with: shading)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height + tile)
            .offset(y: isDrifting ? -tile : 0)
        }
        .clipped()
        .mask {
            LinearGradient(
                stops: [.init(color: .black, location: 0.35), .init(color: .clear, location: 1)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 14).repeatForever(autoreverses: false)) {
                isDrifting = true
            }
        }
    }
}

/// 会员页中间的权益轮播：每项一个手绘圈里的图标，当前项在正中，左右两项缩小变淡；下面是名称、说明和圆点。
///
/// 进场后每 2.6 秒自动换一项，用户点过或滑过就不再自动换；打开「减弱动态效果」时不自动换。
/// 读屏当成一个可调节的元素：上下滑换一项，念名称和说明。
struct MembershipPerkCarousel: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 轮播的权益，按会员页分组的顺序排开。
    let perks: [MembershipPerk]

    /// 是否已登录：每月点数的说明在未登录时换一句。
    let isSignedIn: Bool

    /// 是否开始自动换：进场动画播完后才开始。
    let autoplays: Bool

    /// 尺寸倍数：屏幕矮时整体收小。
    var scale: CGFloat = 1

    /// 用户自己点或滑换了一项（会员页在这里轻震）。
    let onUserChange: () -> Void

    /// 当前在正中的一项。
    @State private var current = 0

    /// 上一次在正中的一项。
    @State private var previous = 0

    /// 上一次换项走了几步（往右为正）。
    @State private var lastShift = 0

    /// 用户是否点过或滑过。
    @State private var isTouched = false

    /// 相邻两项中心的距离。
    private static let spacing: CGFloat = 108

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ForEach(perks.indices, id: \.self) { index in
                    item(index)
                }
            }
            .frame(height: 84 * scale)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onEnded { value in
                        let distance = value.translation.width
                        guard abs(distance) > 30, abs(distance) > abs(value.translation.height) else { return }
                        go(to: current + (distance < 0 ? 1 : -1), byUser: true)
                    }
            )
            if perks.indices.contains(current) {
                ZStack {
                    label(perks[current])
                        .id(current)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 5)), removal: .opacity))
                }
                .frame(height: 50 * scale, alignment: .top)
                .padding(.top, 8 * scale)
                .animation(.easeOut(duration: 0.38), value: current)
            }
            dots
                .padding(.top, 6 * scale)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text("membership.paywall.perks")))
        .accessibilityValue(Text(perks.indices.contains(current) ? perks[current].title(locale: locale) : ""))
        .accessibilityHint(Text(perks.indices.contains(current) ? detail(perks[current]) : ""))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: go(to: current + 1, byUser: true)
            case .decrement: go(to: current - 1, byUser: true)
            @unknown default: break
            }
        }
        .task(id: autoplays && !isTouched && !reduceMotion) {
            guard autoplays, !isTouched, !reduceMotion else { return }
            while true {
                try? await Task.sleep(for: .seconds(2.6))
                guard !Task.isCancelled else { return }
                go(to: current + 1, byUser: false)
            }
        }
    }

    /// 一项：手绘圈和图标；离正中越远越小越淡，最远的看不见。
    private func item(_ index: Int) -> some View {
        let offset = Self.offset(of: index, current: current, count: perks.count)
        let oldOffset = Self.offset(of: index, current: previous, count: perks.count)
        let distance = abs(offset)
        // 从一头绕到另一头的那一项不要从画面中间横穿过去，直接换位置
        let isWrapping = abs(offset - oldOffset) > abs(lastShift)
        return ZStack {
            HandDrawnRing(seed: UInt64(600 + index))
                .stroke(MembershipInk.label.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            Image(systemName: perks[index].symbol)
                .font(.system(size: 26 * scale, weight: .light))
                .foregroundStyle(MembershipInk.label)
        }
        .frame(width: 78 * scale, height: 78 * scale)
        .contentShape(Circle())
        .onTapGesture {
            go(to: index, byUser: true)
        }
        .allowsHitTesting(distance <= 1)
        .scaleEffect(distance == 0 ? 1 : distance == 1 ? 0.68 : 0.5)
        .offset(x: CGFloat(offset) * Self.spacing * scale)
        .opacity(distance == 0 ? 1 : distance == 1 ? 0.34 : distance == 2 ? 0.1 : 0)
        .animation(isWrapping ? nil : .spring(response: 0.52, dampingFraction: 0.82), value: current)
    }

    /// 名称和说明。
    private func label(_ perk: MembershipPerk) -> some View {
        VStack(spacing: 3) {
            Text(perk.title(locale: locale))
                .font(.system(size: 17 * scale, weight: .semibold))
                .foregroundStyle(MembershipInk.label)
            Text(detail(perk))
                .font(.system(size: 13 * scale))
                .foregroundStyle(MembershipInk.secondary)
                .lineLimit(2)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
    }

    /// 圆点：当前项拉长成一小段。
    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(perks.indices, id: \.self) { index in
                Capsule()
                    .fill(MembershipInk.label)
                    .frame(width: index == current ? 14 : 5, height: 5)
                    .opacity(index == current ? 0.9 : 0.22)
            }
        }
        .animation(.easeOut(duration: 0.3), value: current)
    }

    /// 换到某一项；超出两头时绕回来。
    ///
    /// - Parameters:
    ///   - target: 目标下标，可以越界。
    ///   - byUser: 是否是用户自己点的、滑的。
    private func go(to target: Int, byUser: Bool) {
        let count = perks.count
        guard count > 0 else { return }
        let next = ((target % count) + count) % count
        guard next != current else { return }
        lastShift = Self.offset(of: next, current: current, count: count)
        previous = current
        current = next
        if byUser {
            isTouched = true
            onUserChange()
        }
    }

    /// 说明：未登录时每月点数换一句「登录后发放」。
    private func detail(_ perk: MembershipPerk) -> String {
        text(isSignedIn ? perk.detailKey : (perk.signedOutDetailKey ?? perk.detailKey))
    }

    /// 某一项离正中隔几项：左负右正，6 项时在 -3...2 之间。
    ///
    /// - Parameters:
    ///   - index: 这一项的下标。
    ///   - current: 正中那一项的下标。
    ///   - count: 一共几项。
    /// - Returns: 隔几项。
    static func offset(of index: Int, current: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((index - current) % count + count + 3) % count - 3
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
