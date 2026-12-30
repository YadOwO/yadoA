import Observation
import SwiftUI

/// 会员身份标记出现的位置；每一处在一次启动里只播一次落印动画。
nonisolated enum MembershipMarkPlacement: String, Sendable {
    /// 「我的」页头像左下角（连同头像外的墨圈）。
    case profileAvatar

    /// 首页汇总框右上角。
    case homeSummary

    /// 账户页汇总卡片右上角。
    case accountsSummary
}

/// 记下这次启动里哪些位置已经播过落印动画：同一处之后再出现（切 Tab、返回）直接是盖好的样子，不反复盖。
enum MembershipMarkPlayback {
    /// 这次启动里播过动画的位置。
    private static var played: Set<MembershipMarkPlacement> = []

    /// 这一处是否已经播过。
    ///
    /// - Parameter placement: 位置。
    /// - Returns: 播过为 true。
    static func hasPlayed(_ placement: MembershipMarkPlacement) -> Bool {
        played.contains(placement)
    }

    /// 记下这一处已经播过。
    ///
    /// - Parameter placement: 位置。
    static func markPlayed(_ placement: MembershipMarkPlacement) {
        played.insert(placement)
    }
}

/// 开通会员时先按住各处的会员印：会员页是盖在页面上面的，底下的印这时盖下来用户看不到，等会员页收起再盖。
///
/// 会员页出现时 `hold()`、消失时 `release()`，按次数计；按住期间第一次出现的印先不落，放开后再落下，
/// 落下时补一下轻震，接上开通仪式里那一下盖印。已经播过的印不受影响。
@Observable
final class MembershipStampHold {
    /// 整个 App 共用一份。
    static let shared = MembershipStampHold()

    /// 还有几处按着。
    @ObservationIgnored private var holders = 0

    /// 是否按住。
    private(set) var isHolding = false

    /// 按住：会员页出现时调用。
    func hold() {
        holders += 1
        isHolding = true
    }

    /// 放开：会员页消失时调用；和 `hold()` 成对。
    func release() {
        holders = max(holders - 1, 0)
        isHolding = holders > 0
    }
}

/// 会员印：一枚朱红小方印，印面是 App 图标上的 A 和红勾，用纸色阴刻出来，印面上有几点没吃上印泥的斑驳。
///
/// 盖在会员头像的左下角、首页汇总框和账户页汇总卡片的右上角，只是身份记号，不响应点击。
/// 每一处在一次启动里第一次出现时「盖」下来一次：从大一圈、多斜一点的地方落下压实；
/// 之后再出现直接是盖好的样子。打开「减弱动态效果」时不动，直接显示。
/// 会员页开着时（`MembershipStampHold`）先不落，等会员页收起再落，落下时轻震一下。
struct MembershipSeal: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 印的边长。
    let size: CGFloat

    /// 印面的笔迹种子：不同位置的印，边缘和斑驳各不一样。
    let seed: UInt64

    /// 盖歪的角度（度），负数往左歪。
    let angle: Double

    /// 位置，决定这次启动里还要不要播落印动画。
    let placement: MembershipMarkPlacement

    /// 出现后等多久再落下。
    let delay: Duration

    /// 圣诞季戴一顶小圣诞帽：印盖好以后，帽子再从上方落到印上。
    let wearsSantaHat: Bool

    /// 是否已经落下压实。
    @State private var isPressed: Bool

    /// 圣诞帽是否已经戴上；印盖好以后帽子再落上去。
    @State private var isHatOn: Bool

    /// 是否等过会员页收起：刚开通时为 true，落下时轻震一下。
    @State private var waitedForMembershipPage = false

    /// - Parameters:
    ///   - size: 印的边长。
    ///   - seed: 印面的笔迹种子。
    ///   - angle: 盖歪的角度（度）。
    ///   - placement: 位置。
    ///   - delay: 出现后等多久再落下。
    ///   - wearsSantaHat: 是否戴圣诞帽，圣诞季的汇总框上为 true。
    init(
        size: CGFloat,
        seed: UInt64,
        angle: Double,
        placement: MembershipMarkPlacement,
        delay: Duration = .milliseconds(300),
        wearsSantaHat: Bool = false
    ) {
        self.size = size
        self.seed = seed
        self.angle = angle
        self.placement = placement
        self.delay = delay
        self.wearsSantaHat = wearsSantaHat
        let hasPlayed = MembershipMarkPlayback.hasPlayed(placement)
        _isPressed = State(initialValue: hasPlayed)
        _isHatOn = State(initialValue: hasPlayed)
    }

    var body: some View {
        MembershipSealFace(size: size, seed: seed)
            // 帽子斜扣在印的上沿，比印再多歪一点
            .overlay(alignment: .topLeading) {
                if wearsSantaHat {
                    let isDropping = !isHatOn && !reduceMotion
                    SantaHat()
                        .frame(width: size, height: size * 26 / 30)
                        // 从上方歪着落到印上，带一点回弹
                        .animation(.spring(duration: 0.48, bounce: 0.38)) {
                            $0.rotationEffect(.degrees(isDropping ? -30 : 0), anchor: UnitPoint(x: 0.5, y: 0.85))
                                .offset(x: isDropping ? size * 4 / 30 : 0, y: isDropping ? -size * 22 / 30 : 0)
                        }
                        .animation(.linear(duration: 0.14)) {
                            $0.opacity(isHatOn ? 1 : 0)
                        }
                        .rotationEffect(.degrees(-3))
                        .offset(x: size * 5 / 30, y: -size * 17 / 30)
                }
            }
            .scaleEffect(isPressed ? 1 : 1.9)
            .rotationEffect(.degrees(angle + (isPressed ? 0 : -6)))
            .opacity(isPressed ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(AccountLocalization.string("membership.name", locale: locale)))
            .accessibilityAddTraits(.isImage)
            // 会员页收起（放开）时重新跑一次，补上按住期间没落的印
            .task(id: MembershipStampHold.shared.isHolding) {
                await press()
            }
    }

    /// 第一次出现时等一小会儿，带一点回弹落下，再戴上圣诞帽；播过或减弱动态效果时直接压实。
    /// 会员页还开着时先不落，等放开后再落；这样落下的印轻震一下。
    private func press() async {
        guard !isPressed else {
            // 上次戴帽子前离开了页面，回来时直接戴好
            isHatOn = true
            return
        }
        guard !MembershipStampHold.shared.isHolding else {
            waitedForMembershipPage = true
            return
        }
        MembershipMarkPlayback.markPlayed(placement)
        guard !reduceMotion else {
            isPressed = true
            isHatOn = true
            if waitedForMembershipPage { AppHaptics.play(.commit) }
            return
        }
        try? await Task.sleep(for: delay)
        // 等待期间会员页又打开时任务会被取消，交给放开后重启的任务来盖
        guard !Task.isCancelled else { return }
        withAnimation(.spring(duration: 0.38, bounce: 0.35)) {
            isPressed = true
        }
        if waitedForMembershipPage {
            // 印面碰到纸的那一刻（回弹之前）轻震
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            AppHaptics.play(.commit)
            try? await Task.sleep(for: .milliseconds(340))
            guard !Task.isCancelled else { return }
        } else {
            // 印落稳了帽子再落，和汇总框上的彩灯差不多同时挂好
            try? await Task.sleep(for: .milliseconds(460))
            guard !Task.isCancelled else { return }
        }
        isHatOn = true
    }
}

/// 会员印的印面：手画的圆角方块填账本红，内侧一圈纸色细边，中间阴刻 A 和红勾，再撒几点斑驳。
///
/// 不带动画；开通仪式里盖在会员证上的那枚印也用它。
struct MembershipSealFace: View {
    /// 边长。
    let size: CGFloat

    /// 笔迹种子。
    let seed: UInt64

    var body: some View {
        let paper = Color(.paperBackground)
        let outline = HandDrawnBox(
            cornerRadius: size * 0.2,
            seed: seed,
            edgeOffset: HandDrawnStyle.stampEdgeOffset,
            edgeBow: HandDrawnStyle.stampEdgeBow
        )
        ZStack {
            outline
                .fill(Color(.ledgerRed))
            // 印泥边缘积得厚一点，颜色略深
            outline
                .stroke(Color.black.opacity(0.12), lineWidth: 0.8)
            HandDrawnBox(
                cornerRadius: size * 0.14,
                seed: seed &+ 1,
                edgeOffset: HandDrawnStyle.stampEdgeOffset,
                edgeBow: HandDrawnStyle.stampEdgeBow
            )
            .stroke(paper.opacity(0.9), lineWidth: size > 24 ? 0.9 : 0.7)
            .padding(size * 0.087)
            MembershipMarkSilhouette(color: paper)
                .frame(width: size * 0.6, height: size * 0.632)
            MembershipSealSpeckles(seed: seed &+ 7)
                .fill(paper.opacity(0.7))
                .mask(outline)
        }
        .frame(width: size, height: size)
    }
}

/// 印面上没吃上印泥的小白点，按种子撒开，每次画成同一个样子。
private struct MembershipSealSpeckles: Shape {
    /// 笔迹种子。
    let seed: UInt64

    func path(in rect: CGRect) -> Path {
        var jitter = HandDrawnJitter(seed: seed)
        // 印越大点越多，30pt 的印十来个
        let count = Int((rect.width / 2.6).rounded())
        var path = Path()
        for _ in 0..<count {
            let x = rect.minX + (jitter.next() + 1) / 2 * rect.width
            let y = rect.minY + (jitter.next() + 1) / 2 * rect.height
            let radius = 0.3 + (jitter.next() + 1) / 2 * 0.55
            path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        return path
    }
}

/// 会员头像：外面一笔圈出的淡墨圈，左下角盖一枚会员印；墨圈先画，快画完时印落下。
private struct MembershipAvatarMark: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 是否显示；不是会员时为 false，头像保持原样。
    let isShown: Bool

    /// 头像直径。
    let avatarSize: CGFloat

    /// 墨圈画到哪儿了（0 没画，1 画完）；这次启动里播过时一出现就是画完的。
    @State private var ringProgress: CGFloat = MembershipMarkPlayback.hasPlayed(.profileAvatar) ? 1 : 0

    /// 墨圈离头像边缘的距离，跟着头像大小走。
    private var ringGap: CGFloat { avatarSize * 0.1 }

    /// 会员印的边长；头像小的时候也不小于 26pt，再小就看不清印面。
    private var sealSize: CGFloat { max(26, avatarSize / 3) }

    func body(content: Content) -> some View {
        content
            .background {
                if isShown {
                    HandDrawnRing(seed: "profile.avatar.ring".handDrawnSeed)
                        .trim(from: 0, to: ringProgress)
                        .stroke(Color.primary.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                        .frame(width: avatarSize + ringGap * 2, height: avatarSize + ringGap * 2)
                        .accessibilityHidden(true)
                        // 会员页开着时先不画，等收起后和印一起出现
                        .task(id: MembershipStampHold.shared.isHolding) {
                            guard !MembershipStampHold.shared.isHolding else { return }
                            await drawRing()
                        }
                }
            }
            .overlay(alignment: .bottomLeading) {
                if isShown {
                    // 和右下角的铅笔角标一样大，左右对称
                    MembershipSeal(
                        size: sealSize,
                        seed: "profile.avatar.seal".handDrawnSeed,
                        angle: -10,
                        placement: .profileAvatar,
                        delay: .milliseconds(520)
                    )
                    .offset(x: -10, y: 4)
                    // 页头下面有「芽豆账本会员」一行，读屏不用再念一遍
                    .accessibilityHidden(true)
                }
            }
    }

    /// 第一次出现时从起笔画到收笔；播过或减弱动态效果时直接画完。
    private func drawRing() async {
        guard ringProgress < 1 else { return }
        guard !reduceMotion else {
            ringProgress = 1
            return
        }
        withAnimation(.easeOut(duration: 0.6)) {
            ringProgress = 1
        }
    }
}

extension View {
    /// 给会员的头像套上手画的墨圈、左下角盖一枚会员印。
    ///
    /// - Parameters:
    ///   - isShown: 是否显示；为 false 时什么都不加。
    ///   - avatarSize: 头像直径。
    func membershipAvatarMark(isShown: Bool, avatarSize: CGFloat) -> some View {
        modifier(MembershipAvatarMark(isShown: isShown, avatarSize: avatarSize))
    }
}

#Preview {
    VStack(spacing: 40) {
        HStack(spacing: 24) {
            ForEach([18, 30, 44] as [CGFloat], id: \.self) { size in
                MembershipSeal(size: size, seed: UInt64(size), angle: -9, placement: .homeSummary)
            }
        }
        Circle()
            .fill(Color.primary)
            .frame(width: 72, height: 72)
            .membershipAvatarMark(isShown: true, avatarSize: 72)
    }
    .padding(40)
    .paperPage()
}
