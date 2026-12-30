import SwiftUI

// MARK: - 出场

/// 挂节日装饰的位置；每一处在一次启动里只播一次出场动画。
nonisolated enum SkinDecorationPlacement: Sendable {
    /// 首页汇总框。
    case homeSummary

    /// 账户页汇总卡片。
    case accountsSummary

    /// 图表页走势卡片。
    case chartsTrend

    /// 「我的」页头像的帽子。
    case profileAvatar
}

/// 记下这次启动里哪些位置已经播过出场动画：同一处之后再出现（切 Tab、返回）直接是挂好的样子，和会员印的落印一样不反复播。
enum SkinDecorationPlayback {
    /// 这次启动里播过动画的位置。
    private static var played: Set<SkinDecorationPlacement> = []

    /// 这一处是否已经播过。
    ///
    /// - Parameter placement: 位置。
    /// - Returns: 播过为 true。
    static func hasPlayed(_ placement: SkinDecorationPlacement) -> Bool {
        played.contains(placement)
    }

    /// 记下这一处已经播过。
    ///
    /// - Parameter placement: 位置。
    static func markPlayed(_ placement: SkinDecorationPlacement) {
        played.insert(placement)
    }
}

// MARK: - 占的位置

/// 各皮肤的装饰在框外多占的位置，页面按它在框上下多留空；没有皮肤时都是 0。
nonisolated enum SkinDecorationLayout {
    /// 框顶上方要多留的高度：圣诞给冬青和会员印的帽子，新年给 2027 头上的芽，不碰到上面的控件。
    static func topClearance(for skin: AppSkin?) -> CGFloat {
        switch skin {
        case nil: 0
        case .christmas: 12
        case .newYear2027: 18
        }
    }

    /// 框放在列表的一行里时（账户页），框顶上方要多留的高度：列表会裁掉伸出行外的内容，
    /// 装饰要整个放得下，芽长出来时多弹的那一截也算上，所以比 `topClearance(for:)` 多。
    static func listRowTopClearance(for skin: AppSkin?) -> CGFloat {
        switch skin {
        case nil: 0
        case .christmas: 17
        case .newYear2027: 23
        }
    }

    /// 框放在列表的一行里时，框底下方要多留的高度：只有圣诞的彩灯挂在框底，灯的光晕也不能被裁掉。
    static func listRowBottomClearance(for skin: AppSkin?) -> CGFloat {
        skin == .christmas ? 18 : 0
    }

    /// 装饰往框里垂下来多少：只有圣诞的雪会滴进框里，框里的字要往下让。
    static func innerTopInset(for skin: AppSkin?) -> CGFloat {
        skin == .christmas ? 6 : 0
    }
}

// MARK: - 新年的框顶

/// 给手绘框的顶边站上「2027」，在会员印左边；第一次出现时播一次出场，之后直接是站好的样子。
private struct NewYearBoxDecoration: ViewModifier {
    /// 是否显示；皮肤不是新年时为 false，什么都不加。
    let isEnabled: Bool

    /// 当前视图比框本身多出来的边距，例如启动页装饰的 `StartPageDecorationLayout.outsets(isEnabled:)`。
    let boxInsets: EdgeInsets

    /// 位置，决定这次启动里还要不要播出场动画。
    let placement: SkinDecorationPlacement

    /// 是否已经站好；从 false 变成 true 时播出场。
    @State private var isStanding: Bool

    /// 右端离框右边的距离，给会员印留出位置。
    private static let trailingInset: CGFloat = 67

    init(isEnabled: Bool, boxInsets: EdgeInsets, placement: SkinDecorationPlacement) {
        self.isEnabled = isEnabled
        self.boxInsets = boxInsets
        self.placement = placement
        _isStanding = State(initialValue: SkinDecorationPlayback.hasPlayed(placement))
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                if isEnabled {
                    NewYear2027Sign(isStanding: isStanding)
                        // 画布底边对到框线上
                        .offset(x: -Self.trailingInset, y: -NewYear2027Sign.size.height)
                        .padding(boxInsets)
                }
            }
            .task(id: isEnabled) {
                guard isEnabled, !isStanding else { return }
                SkinDecorationPlayback.markPlayed(placement)
                isStanding = true
            }
    }
}

// MARK: - 帽子

/// 按皮肤选一顶帽子：圣诞帽或派对帽，画满给的大小。
private struct SkinHat: View {
    /// 皮肤。
    let skin: AppSkin

    /// 圣诞帽要不要左右翻过来，帽尖朝左耷拉；派对帽是正的，不用翻。
    var isFlipped = false

    var body: some View {
        switch skin {
        case .christmas:
            SantaHat().scaleEffect(x: isFlipped ? -1 : 1, y: 1)
        case .newYear2027:
            PartyHat()
        }
    }
}

/// 帽子摆在会员印或头像上的尺寸和落点。
private struct SkinHatFit {
    /// 帽子的大小。
    let size: CGSize

    /// 帽檐下沿正中，在帽子画布里的位置；帽子绕这一点歪，也用这一点卡在下面的东西上。
    let brim: UnitPoint

    /// 头像上的帽子有多大、哪一点是帽檐。
    ///
    /// - Parameters:
    ///   - skin: 皮肤。
    ///   - avatarSize: 头像直径。
    static func avatar(_ skin: AppSkin, avatarSize: CGFloat) -> SkinHatFit {
        let scale = avatarSize / 96
        switch skin {
        case .christmas:
            // 帽子左右翻过来，帽檐的中点也跟着翻
            return SkinHatFit(
                size: CGSize(width: 56 * scale, height: 56 * scale * 26 / 30),
                brim: UnitPoint(x: 1 - 13.25 / 30, y: 22 / 26)
            )
        case .newYear2027:
            return SkinHatFit(
                size: CGSize(width: 34 * scale, height: 34 * scale / PartyHat.aspectRatio),
                brim: PartyHat.brimAnchor
            )
        }
    }
}

/// 给圆形头像戴帽子：第一次出现时帽子从上方歪着落到头上，带一点回弹。
private struct SkinAvatarHat: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 皮肤；nil 时什么都不加。
    let skin: AppSkin?

    /// 头像直径，帽子按它缩放。
    let avatarSize: CGFloat

    /// 帽子是否已经戴好；从 false 变成 true 时播出场。
    @State private var isOn: Bool

    init(skin: AppSkin?, avatarSize: CGFloat) {
        self.skin = skin
        self.avatarSize = avatarSize
        _isOn = State(initialValue: SkinDecorationPlayback.hasPlayed(.profileAvatar))
    }

    /// 帽子往右歪的角度，也是帽檐落点偏离头顶正上方的角度，帽檐顺着圆边贴住。
    private static let tilt: Double = 35

    func body(content: Content) -> some View {
        content.overlay(alignment: .topLeading) {
            if let skin {
                let fit = SkinHatFit.avatar(skin, avatarSize: avatarSize)
                let scale = avatarSize / 96
                let isDropping = !isOn && !reduceMotion
                // 帽檐下沿压进头像边 3pt，帽子套在边框上，不挡住头像里面
                let radius = avatarSize / 2 - 3 * scale
                let angle = Self.tilt * .pi / 180
                let rim = CGPoint(
                    x: avatarSize / 2 + radius * sin(angle),
                    y: avatarSize / 2 - radius * cos(angle)
                )
                // 圣诞帽左右翻过来，帽尖朝头顶耷拉
                SkinHat(skin: skin, isFlipped: true)
                    .frame(width: fit.size.width, height: fit.size.height)
                    .animation(.spring(duration: 0.48, bounce: 0.38).delay(0.25)) {
                        $0.rotationEffect(.degrees(isDropping ? 30 : 0), anchor: fit.brim)
                            .offset(x: isDropping ? -4 * scale : 0, y: isDropping ? -22 * scale : 0)
                    }
                    .animation(.linear(duration: 0.14).delay(0.25)) {
                        $0.opacity(isOn ? 1 : 0)
                    }
                    // 绕帽檐下沿往右歪，再把这一点挪到头像右上的边上
                    .rotationEffect(.degrees(Self.tilt), anchor: fit.brim)
                    .offset(
                        x: rim.x - fit.brim.x * fit.size.width,
                        y: rim.y - fit.brim.y * fit.size.height
                    )
                    .task {
                        guard !isOn else { return }
                        SkinDecorationPlayback.markPlayed(.profileAvatar)
                        isOn = true
                    }
            }
        }
    }
}

/// 会员印上的帽子：斜扣在印的上沿，从上方歪着落下来。加在印的左上角对齐。
struct MembershipSealHat: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 皮肤。
    let skin: AppSkin

    /// 印的边长。
    let sealSize: CGFloat

    /// 是否已经戴上；从 false 变成 true 时落下。
    let isOn: Bool

    var body: some View {
        let unit = sealSize / 30
        let isDropping = !isOn && !reduceMotion
        SkinHat(skin: skin)
            .frame(width: hatSize.width * unit, height: hatSize.height * unit)
            // 从上方歪着落到印上，带一点回弹
            .animation(.spring(duration: 0.48, bounce: 0.38)) {
                $0.rotationEffect(.degrees(isDropping ? -30 : 0), anchor: UnitPoint(x: 0.5, y: 0.85))
                    .offset(x: isDropping ? 4 * unit : 0, y: isDropping ? -22 * unit : 0)
            }
            .animation(.linear(duration: 0.14)) {
                $0.opacity(isOn ? 1 : 0)
            }
            .rotationEffect(.degrees(tilt), anchor: tiltAnchor)
            .offset(x: position.x * unit, y: position.y * unit)
    }

    /// 帽子的大小，按 30pt 的印算。
    private var hatSize: CGSize {
        switch skin {
        case .christmas: CGSize(width: 30, height: 26)
        case .newYear2027: CGSize(width: 17.3, height: 17.3 / PartyHat.aspectRatio)
        }
    }

    /// 比印再多歪几度。
    private var tilt: Double {
        switch skin {
        case .christmas: -3
        case .newYear2027: -12
        }
    }

    /// 绕哪一点歪。
    private var tiltAnchor: UnitPoint {
        switch skin {
        case .christmas: .center
        case .newYear2027: PartyHat.brimAnchor
        }
    }

    /// 帽子左上角相对印左上角的位置，按 30pt 的印算；派对帽的帽檐中点落在印的 (9, 2)。
    private var position: CGPoint {
        switch skin {
        case .christmas:
            CGPoint(x: 5, y: -17)
        case .newYear2027:
            CGPoint(
                x: 9 - PartyHat.brimAnchor.x * hatSize.width,
                y: 2 - PartyHat.brimAnchor.y * hatSize.height
            )
        }
    }
}

// MARK: - 用法

extension View {
    /// 给手绘框挂上当前皮肤的装饰；没有皮肤时什么都不加。
    ///
    /// 要放在框本身的底色和描边之后，有启动页装饰时放在它后面，好压住缝线；会员印再加在它后面，压住装饰。
    /// 装饰伸出框外，调用方要按 `SkinDecorationLayout` 在框上下多留位置。
    ///
    /// - Parameters:
    ///   - skin: 当前皮肤。
    ///   - showsBottom: 框底能不能挂东西（圣诞的彩灯）；下面紧挨着别的内容时为 false。
    ///   - boxInsets: 当前视图比框本身多出来的边距；直接加在框上时不用传。
    ///   - placement: 位置，决定这次启动里还要不要播出场动画。
    func skinBoxDecoration(
        _ skin: AppSkin?,
        showsBottom: Bool,
        boxInsets: EdgeInsets = EdgeInsets(),
        placement: SkinDecorationPlacement
    ) -> some View {
        modifier(ChristmasBoxDecoration(
            isEnabled: skin == .christmas,
            showsLights: showsBottom,
            boxInsets: boxInsets,
            placement: placement
        ))
        .modifier(NewYearBoxDecoration(
            isEnabled: skin == .newYear2027,
            boxInsets: boxInsets,
            placement: placement
        ))
    }

    /// 给圆形头像戴一顶当前皮肤的帽子，帽檐卡在右上角的头像边上，不挡住头像；没有皮肤时什么都不加。
    /// 一次启动里第一次出现时帽子落到头上。
    ///
    /// - Parameters:
    ///   - skin: 当前皮肤。
    ///   - avatarSize: 头像直径，帽子按它缩放。
    func skinAvatarHat(_ skin: AppSkin?, avatarSize: CGFloat) -> some View {
        modifier(SkinAvatarHat(skin: skin, avatarSize: avatarSize))
    }
}

#Preview {
    VStack(spacing: 60) {
        RoundedRectangle(cornerRadius: 22)
            .stroke(Color.primary, lineWidth: 1.5)
            .frame(height: 100)
            .skinBoxDecoration(.christmas, showsBottom: true, placement: .accountsSummary)
        Circle()
            .fill(Color.primary)
            .frame(width: 96, height: 96)
            .skinAvatarHat(.christmas, avatarSize: 96)
    }
    .padding(40)
    .background(Color(.paperBackground))
}
