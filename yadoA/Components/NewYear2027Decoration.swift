import SwiftUI

// MARK: - 站在框线上的 2027

/// 「2027」四个手写字，站在框的顶边上：0 是一颗刚发芽的豆，7 用账本红。画布固定 92×37pt，底边就是框线。
///
/// 出场时四个字从左到右依次落到框线上，芽最后从豆子顶上长出来；打开「减弱动态效果」时只淡入。
struct NewYear2027Sign: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 是否已经站好；从 false 变成 true 时播出场动画。
    var isStanding = true

    /// 画布大小。
    static let size = CGSize(width: 92, height: 37)

    /// 字顶离画布顶的距离，上面这一段留给芽。
    private static let sproutRoom: CGFloat = 12.5

    /// 第一个字开始落下的延迟（秒）。
    private static let firstDelay: Double = 0.15

    /// 相邻两个字错开的时间（秒）。
    private static let stagger: Double = 0.09

    /// 芽冒出来的延迟（秒），等四个字都站稳。
    private static let sproutDelay: Double = 0.8

    /// 芽根在画布里的位置，长出来时绕它放大。
    private static let sproutRoot = UnitPoint(x: 31.4 / 92, y: (4.6 + 12.5) / 37)

    var body: some View {
        ZStack {
            falling(order: 0) { number(Self.two(x: 0), color: .primary) }
            falling(order: 1) { bean }
            falling(order: 2) { number(Self.two(x: 48), color: .primary) }
            falling(order: 3) { number(Self.seven, color: Color(.ledgerRed)) }
            sprout
                .animation(.spring(duration: 0.55, bounce: 0.4).delay(Self.sproutDelay)) {
                    $0.scaleEffect(isWaiting ? 0.001 : 1, anchor: Self.sproutRoot)
                }
                .animation(.linear(duration: 0.12).delay(Self.sproutDelay)) {
                    $0.opacity(isStanding ? 1 : 0)
                }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 还没落下、要做位移动画；减弱动态效果时不动，只淡入。
    private var isWaiting: Bool {
        !isStanding && !reduceMotion
    }

    /// 让一个字从上面落到框线上，带一点回弹。
    ///
    /// - Parameters:
    ///   - order: 第几个落下，从 0 开始。
    ///   - content: 字。
    private func falling(order: Int, @ViewBuilder content: () -> some View) -> some View {
        let delay = Self.firstDelay + Double(order) * Self.stagger
        return content()
            .animation(.spring(duration: 0.5, bounce: 0.38).delay(delay)) {
                $0.scaleEffect(x: 1, y: isWaiting ? 0.8 : 1, anchor: .bottom)
                    .offset(y: isWaiting ? -20 : 0)
            }
            .animation(.linear(duration: 0.14).delay(delay)) {
                $0.opacity(isStanding ? 1 : 0)
            }
    }

    /// 一个手写数字。
    private func number(_ path: Path, color: Color) -> some View {
        path.stroke(color, style: StrokeStyle(lineWidth: 4.2, lineCap: .round, lineJoin: .round))
    }

    /// 0：一颗豆子，左上角一道高光。
    private var bean: some View {
        ZStack {
            Self.beanBody.fill(Color.primary)
            Self.beanShine.stroke(Color(.paperBackground).opacity(0.85), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
    }

    /// 豆子顶上的芽：一根茎、两片叶子。
    private var sprout: some View {
        ZStack {
            Self.stem.stroke(Color(.ledgerGreen), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            leaf(Self.leftLeaf)
            leaf(Self.rightLeaf)
        }
    }

    /// 一片叶子：账本绿，墨色细边。
    private func leaf(_ path: Path) -> some View {
        ZStack {
            path.fill(Color(.ledgerGreen))
            path.stroke(Color.primary.opacity(0.75), style: StrokeStyle(lineWidth: 0.9, lineJoin: .round))
        }
    }

    // MARK: 笔画

    /// 样稿里的坐标换成画布坐标：样稿以字顶为 0，画布上面多留了芽的位置。
    private static func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x, y: y + sproutRoom)
    }

    /// 数字 2。
    ///
    /// - Parameter x: 左边的位置。
    private static func two(x: CGFloat) -> Path {
        Path { path in
            path.move(to: point(x + 1.6, 7))
            path.addCurve(to: point(x + 13, 6.8), control1: point(x + 2.2, 1.2), control2: point(x + 12.6, 0.2))
            path.addCurve(to: point(x + 1.2, 22.6), control1: point(x + 13.3, 12), control2: point(x + 5, 16.6))
            path.addQuadCurve(to: point(x + 14.6, 22.4), control: point(x + 8, 21.4))
        }
    }

    /// 数字 7。
    private static let seven = Path { path in
        path.move(to: point(72, 2.6))
        path.addQuadCurve(to: point(85, 2), control: point(78, 1.6))
        path.addCurve(to: point(77.2, 22.6), control1: point(80.6, 8.4), control2: point(77.8, 15))
    }

    /// 豆子的轮廓，稍微歪一点。
    private static let beanBody = Path { path in
        path.move(to: CGPoint(x: -8, y: 1.5))
        path.addCurve(to: CGPoint(x: -0.4, y: -9.8), control1: CGPoint(x: -9.2, y: -5), control2: CGPoint(x: -5.6, y: -9.6))
        path.addCurve(to: CGPoint(x: 8.4, y: 0.4), control1: CGPoint(x: 5.4, y: -10), control2: CGPoint(x: 8.8, y: -5.6))
        path.addCurve(to: CGPoint(x: 0, y: 9.8), control1: CGPoint(x: 8, y: 6.8), control2: CGPoint(x: 4.6, y: 10))
        path.addCurve(to: CGPoint(x: -8, y: 1.5), control1: CGPoint(x: -4.4, y: 9.6), control2: CGPoint(x: -7.2, y: 6.4))
        path.closeSubpath()
    }
    .applying(CGAffineTransform(rotationAngle: 4 * .pi / 180))
    .applying(CGAffineTransform(translationX: 31.5, y: 14 + sproutRoom))

    /// 豆子上的高光。
    private static let beanShine = Path { path in
        path.move(to: point(26.9, 12.2))
        path.addCurve(to: point(30.9, 7.4), control1: point(27.3, 9.4), control2: point(28.9, 7.8))
    }

    /// 茎。
    private static let stem = Path { path in
        path.move(to: point(31.4, 4.6))
        path.addCurve(to: point(32.2, -2.6), control1: point(31.2, 1.6), control2: point(31.6, -0.6))
    }

    /// 左边的小叶子。
    private static let leftLeaf = Path { path in
        path.move(to: point(32, -1.6))
        path.addCurve(to: point(23.8, -8), control1: point(28, -1.2), control2: point(24.4, -3.6))
        path.addCurve(to: point(32, -1.6), control1: point(28.4, -8.6), control2: point(31.8, -6))
        path.closeSubpath()
    }

    /// 右边的大叶子。
    private static let rightLeaf = Path { path in
        path.move(to: point(32.2, -2.4))
        path.addCurve(to: point(40, -10.6), control1: point(32, -7), control2: point(35, -10.4))
        path.addCurve(to: point(32.2, -2.4), control1: point(40.6, -6), control2: point(37, -2.4))
        path.closeSubpath()
    }
}

// MARK: - 派对帽

/// 一顶尖尖的派对帽：暖金底、两道红条、红色绒球。按 24×28 的比例画满，帽檐下沿正中在 `brimAnchor`。
struct PartyHat: View {
    /// 宽比高。
    static let aspectRatio: CGFloat = 24 / 28

    /// 帽檐下沿正中，在帽子画布里的位置。
    static let brimAnchor = UnitPoint(x: 0.5, y: 26 / 28)

    var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / 24
            // 画的时候以帽檐下沿正中为原点
            let place = CGAffineTransform(translationX: 12, y: 26).concatenating(CGAffineTransform(scaleX: unit, y: unit))
            let ink = Color.primary.opacity(0.85)
            ZStack {
                Self.cone.applying(place).fill(DecorationPalette.gold)
                Self.stripes.applying(place).stroke(Color(.ledgerRed), style: StrokeStyle(lineWidth: 2 * unit))
                Self.cone.applying(place).stroke(ink, style: StrokeStyle(lineWidth: 1.1 * unit, lineJoin: .round))
                Self.pompom.applying(place).fill(Color(.ledgerRed))
                Self.pompom.applying(place).stroke(ink, lineWidth: unit)
            }
        }
        .aspectRatio(Self.aspectRatio, contentMode: .fit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 帽身。
    private static let cone = Path { path in
        path.move(to: CGPoint(x: -9, y: 0))
        path.addQuadCurve(to: CGPoint(x: 0.6, y: -21), control: CGPoint(x: -4, y: -11))
        path.addQuadCurve(to: CGPoint(x: 9, y: 0), control: CGPoint(x: 5, y: -11))
        path.addQuadCurve(to: CGPoint(x: -9, y: 0), control: CGPoint(x: 0, y: 3.4))
        path.closeSubpath()
    }

    /// 两道红条。
    private static let stripes = Path { path in
        path.move(to: CGPoint(x: -6.4, y: -5.4))
        path.addQuadCurve(to: CGPoint(x: 6.6, y: -5.4), control: CGPoint(x: 0, y: -3))
        path.move(to: CGPoint(x: -3.7, y: -11.4))
        path.addQuadCurve(to: CGPoint(x: 4, y: -11.4), control: CGPoint(x: 0, y: -9.8))
    }

    /// 帽尖的绒球。
    private static let pompom = Path(ellipseIn: CGRect(x: -2.6, y: -24.8, width: 6.4, height: 6.4))
}

#Preview {
    VStack(spacing: 60) {
        RoundedRectangle(cornerRadius: 22)
            .stroke(Color.primary, lineWidth: 1.5)
            .frame(height: 100)
            .skinBoxDecoration(.newYear2027, showsBottom: true, placement: .accountsSummary)
        Circle()
            .stroke(Color.primary, lineWidth: 1.6)
            .frame(width: 96, height: 96)
            .skinAvatarHat(.newYear2027, avatarSize: 96)
    }
    .padding(40)
    .background(Color(.paperBackground))
}
