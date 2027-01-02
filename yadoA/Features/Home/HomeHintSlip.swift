import SwiftUI

/// 记账页汇总框下面的那一句提醒；几样都有时只写一样，由 `HomeView` 决定写哪样。
enum HomeTopHint {
    /// 会员、点数或账本绑在另一个芽豆账号上。
    case accountMismatch(AccountMismatch)

    /// 公告送的礼物弹过、还没领，见 `AnnouncementStore.hint`。
    case announcementGift

    /// 刚弹出就划掉的公告，写它的标题，见 `AnnouncementStore.hint`。
    case announcement(title: String)

    /// 「记账礼包到了」。
    case ledgerGift(AICheckInGift)

    /// 「11月这一罐盖好了」。
    case beanShelf(BeanShelfHomeHint)

    /// 订阅要扣费，或账本里有像订阅的支出。
    case subscription(StartPageSubscriptionHint)
}

/// 那一句提醒的内容，右边带「×」；平时写在汇总框底下的纸条上（`HomeHintSlip`），大字号时放回明细最上面，占整整一行。
struct HomeTopHintRow: View {
    @Environment(\.locale) private var locale

    /// 要写的那一句。
    let hint: HomeTopHint

    /// 首页现在是否显示金额（汇总框的眼睛）；藏着时订阅那一句不写金额。
    let areAmountsVisible: Bool

    /// 是否写在纸条上：图标小一点，高度跟着文字走。
    let isCompact: Bool

    /// 点了「会员绑在另一个账号」：打开说明。
    let onOpenAccountMismatch: (AccountMismatch) -> Void

    /// 点了「有一份礼物还没领」或公告的标题：重新打开那条公告。
    let onOpenAnnouncement: () -> Void

    /// 点了「记账礼包到了」：打开礼包。
    let onOpenLedgerGift: (AICheckInGift) -> Void

    /// 点了「账本里像订阅」：打开候选清单。
    let onOpenLedgerFindings: () -> Void

    /// 点了「×」：把这一句收起。
    let onDismiss: (HomeTopHint) -> Void

    var body: some View {
        DismissibleHint(identifierPrefix: "home", isCompact: isCompact, onDismiss: { onDismiss(hint) }) {
            content
        }
    }

    /// 要写的那一句。
    @ViewBuilder
    private var content: some View {
        switch hint {
        case let .accountMismatch(mismatch):
            HomeActionHintRow(
                title: AccountLocalization.string(mismatch.titleKey, locale: locale),
                actionKey: "home.account_mismatch.view",
                isCompact: isCompact,
                onOpen: { onOpenAccountMismatch(mismatch) }
            ) {
                Image(systemName: "person.crop.circle.badge.questionmark")
                    .font(isCompact ? .subheadline : .title3)
                    .foregroundStyle(Color.primary)
            }
            .accessibilityIdentifier("home-account-mismatch")
        case .announcementGift:
            HomeGiftHintRow(
                tier: .ledger,
                titleKey: "announcement.gift.hint",
                actionKey: "announcement.gift.claim",
                isCompact: isCompact,
                onOpen: onOpenAnnouncement
            )
            .accessibilityIdentifier("home-announcement-gift")
        case let .announcement(title):
            HomeActionHintRow(
                title: title,
                actionKey: "announcement.hint.view",
                isCompact: isCompact,
                // 标题最长 60 个字，纸条上只写一行，点开看全
                titleLineLimit: isCompact ? 1 : nil,
                onOpen: onOpenAnnouncement
            ) {
                // 和公告弹层顶上的红点一样，认得出是同一条
                Circle()
                    .fill(Color(.ledgerRed))
                    .frame(width: 6, height: 6)
            }
            .accessibilityIdentifier("home-announcement")
        case let .ledgerGift(gift):
            LedgerGiftHomeHintRow(gift: gift, isCompact: isCompact) { onOpenLedgerGift(gift) }
        case let .beanShelf(hint):
            BeanShelfHomeHintRow(hint: hint, isCompact: isCompact)
        case let .subscription(hint):
            StartPageSubscriptionHintRow(
                hint: hint,
                isAmountVisible: areAmountsVisible,
                identifierPrefix: "home",
                chargeRoute: { HomeRoute.subscription($0) },
                onOpenLedgerFindings: onOpenLedgerFindings,
                isCompact: isCompact
            )
        }
    }
}

/// 有礼物可以拿的那一行：小礼盒，右边「开启」或「领取」。
struct HomeGiftHintRow: View {
    @Environment(\.locale) private var locale

    /// 礼盒画成哪一档的颜色。
    let tier: AICheckInGiftTier

    /// 那一句话的文案键。
    let titleKey: String

    /// 右边那个词的文案键。
    let actionKey: String

    /// 是否写在汇总框底下的纸条上：礼盒小一点，高度跟着文字走。
    var isCompact = false

    /// 点了这一行。
    let onOpen: () -> Void

    var body: some View {
        HomeActionHintRow(
            title: AccountLocalization.string(titleKey, locale: locale),
            actionKey: actionKey,
            isCompact: isCompact,
            onOpen: onOpen
        ) {
            CheckInGiftBox(tier: tier)
                .frame(width: isCompact ? 20 : 32, height: isCompact ? 20 : 32)
        }
    }
}

/// 点开来办一件事的那一行，和豆架那一行一致：左边小图标、衬线字、右边带下划线的动作。
struct HomeActionHintRow<Icon: View>: View {
    @Environment(\.locale) private var locale

    /// 那一句话，已经是界面语言。
    let title: String

    /// 右边那个词的文案键。
    let actionKey: String

    /// 是否写在汇总框底下的纸条上：高度跟着文字走。
    let isCompact: Bool

    /// 那一句话最多写几行，写不下的省略；nil 时不限。
    var titleLineLimit: Int?

    /// 点了这一行。
    let onOpen: () -> Void

    /// 左边的小图标。
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                icon
                Text(title)
                    .font(.system(.subheadline, design: .serif, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(titleLineLimit)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(AccountLocalization.string(actionKey, locale: locale))
                    .font(.footnote)
                    .underline()
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: isCompact ? 20 : 44, alignment: .leading)
            // 纸条矮，上下多出一截可点
            .contentShape(.interaction, Rectangle().inset(by: isCompact ? -12 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// 汇总框底下露出来的一张小纸条，上面写一句提醒。
///
/// 上半截被汇总框压着，所以没有上边；放的时候紧贴框底，叠在框的下面。
struct HomeHintSlip: View {
    /// 写在纸条上的提醒。
    let row: HomeTopHintRow

    /// 纸条左右两边比汇总框各缩进多少：避开框的圆角，两边才能从框底的直线上伸出来。
    static let sideInset: CGFloat = 18

    /// 纸条里左右各留多少；「×」可点的地方也往右多出这么多，正好到纸条边（`DismissibleHint`）。
    static let innerPadding: CGFloat = 13

    var body: some View {
        row.hintSlipPaper()
    }
}

extension View {
    /// 写在汇总框底下那张小纸条上：铺纸、描边、左右缩进。首页和小账本的页面共用。
    func hintSlipPaper() -> some View {
        padding(.horizontal, HomeHintSlip.innerPadding)
            // 上面多留一点：预算的豆子走到框底时有一半在框外，不压到字
            .padding(.top, 8)
            .padding(.bottom, 6)
            .background {
                let slip = HandDrawnSlip(seed: 41)
                // 铺纸色，流水从下面滑过时不会透上来
                slip.fill(Color(.paperBackground))
                slip.stroke(
                    Color.primary.opacity(0.45),
                    style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
                )
            }
            .padding(.horizontal, HomeHintSlip.sideInset)
    }
}

/// 从别的纸底下露出来的半张纸条：左边、底边、右边一笔画完，上边压在里面，不画。
struct HandDrawnSlip: Shape {
    /// 下面两个圆角的大小。
    var cornerRadius: CGFloat = 8

    /// 笔迹种子。
    var seed: UInt64 = 0

    /// 两边往上多伸多少，藏到上面那张纸底下，接缝处不会露出断头。
    private static let tuck: CGFloat = 1.5

    func path(in rect: CGRect) -> Path {
        var jitter = HandDrawnJitter(seed: seed)
        let radius = min(cornerRadius, min(rect.width, rect.height) / 2)

        /// 垂直于边方向的小幅偏移。
        func wobble(_ scale: CGFloat = HandDrawnStyle.edgeOffset) -> CGFloat {
            jitter.next() * scale
        }

        var path = Path()
        path.move(to: CGPoint(x: rect.minX + wobble(), y: rect.minY - Self.tuck))
        // 左边
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + wobble(), y: rect.maxY - radius),
            control: CGPoint(x: rect.minX + wobble(HandDrawnStyle.edgeBow), y: rect.midY)
        )
        // 左下角
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + radius, y: rect.maxY + wobble()),
            control: CGPoint(x: rect.minX + wobble(), y: rect.maxY + wobble())
        )
        // 底边
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - radius, y: rect.maxY + wobble()),
            control: CGPoint(x: rect.midX + wobble(12), y: rect.maxY + wobble(HandDrawnStyle.edgeBow))
        )
        // 右下角
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX + wobble(), y: rect.maxY - radius),
            control: CGPoint(x: rect.maxX + wobble(), y: rect.maxY + wobble())
        )
        // 右边
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX + wobble(), y: rect.minY - Self.tuck),
            control: CGPoint(x: rect.maxX + wobble(HandDrawnStyle.edgeBow), y: rect.midY)
        )
        return path
    }
}

#Preview {
    VStack(spacing: 0) {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(Color(.paperBackground))
            .overlay {
                HandDrawnBox(cornerRadius: 22, seed: 7)
                    .stroke(Color.primary.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .frame(height: 88)
            .skinBoxDecoration(.christmas, showsBottom: false, placement: .homeSummary)
            .zIndex(1)
        Text(verbatim: "Netflix  ¥70.00")
            .font(.subheadline)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background {
                HandDrawnSlip(seed: 41)
                    .stroke(Color.primary.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            }
            .padding(.horizontal, HomeHintSlip.sideInset)
    }
    .padding(40)
    .frame(maxHeight: .infinity)
    .paperPage()
}
