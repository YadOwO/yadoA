import SwiftUI

/// 会员标识：一个小红勾加「会员」，贴在锁住的入口旁边（资产分析等），点进去是会员页。会员看不到它。
struct MembershipBadge: View {
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 3) {
            HandDrawnTick()
                .frame(width: 15, height: 9)
            Text(AccountLocalization.string("membership.badge", locale: locale))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
        }
        .padding(.leading, 4)
        .padding(.trailing, 6)
        .padding(.vertical, 1.5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(.paperSurface)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// 票根形状：圆角矩形，在票根分隔线的上下各挖一个半圆缺口。
struct MembershipTicketShape: Shape {
    /// 票根（右侧那一截）的宽度。
    var stubWidth: CGFloat

    /// 圆角半径。
    var cornerRadius: CGFloat = 20

    /// 缺口半径。
    var notchRadius: CGFloat = 8

    func path(in rect: CGRect) -> Path {
        let x = rect.maxX - stubWidth
        var path = Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
        var notches = Path()
        notches.addEllipse(in: CGRect(x: x - notchRadius, y: rect.minY - notchRadius, width: notchRadius * 2, height: notchRadius * 2))
        notches.addEllipse(in: CGRect(x: x - notchRadius, y: rect.maxY - notchRadius, width: notchRadius * 2, height: notchRadius * 2))
        path = path.subtracting(notches)
        return path
    }
}

/// 「我的」页顶部的会员入口：非会员是一张纸面小票（A、开通会员、新人首年价），会员是一张墨色小卡（到期日、盖了红勾的票根）。
struct MembershipProfileCard: View {
    @Environment(MembershipStore.self) private var store: MembershipStore?
    @Environment(\.locale) private var locale

    /// 票根宽度。
    private static let stubWidth: CGFloat = 86

    @State private var isPresentingSheet = false

    var body: some View {
        if let store {
            Button {
                isPresentingSheet = true
            } label: {
                if store.isMember {
                    memberCard(store.membership)
                } else {
                    joinCard(store: store)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile-membership-entry")
            .membershipSheet(isPresented: $isPresentingSheet)
        }
    }

    /// 非会员：纸面小票。
    private func joinCard(store: MembershipStore) -> some View {
        let yearly = store.offers.first { $0.plan.period == .year }
        return HStack(spacing: 0) {
            HStack(spacing: 12) {
                MembershipMark(ink: .primary)
                    .frame(width: 30, height: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(text(store.state == .ownedByOtherAccount ? "membership.notice.otherAccount.title" : "membership.entry.title"))
                        .font(.system(size: 16, weight: .semibold))
                    Text(String(format: text("membership.entry.detail_format"), locale: locale, "\(store.monthlyPoints)"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            VStack(spacing: 2) {
                if let yearly, let intro = yearly.activeIntroOffer {
                    Text(intro.displayPrice)
                        .font(.system(size: 17, design: .serif))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(text("membership.entry.intro.year"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 6)
            .frame(width: Self.stubWidth)
        }
        .frame(height: 76)
        .background(MembershipTicketShape(stubWidth: Self.stubWidth).fill(Color(.paperSurface)))
        .overlay(MembershipTicketShape(stubWidth: Self.stubWidth).stroke(Color.primary, lineWidth: 1.3))
        .overlay(alignment: .trailing) { stubDivider(color: Color.primary.opacity(0.35)) }
        .accessibilityElement(children: .combine)
    }

    /// 会员：墨色小卡，票根上盖一个红勾。
    private func memberCard(_ membership: MembershipStore.Membership?) -> some View {
        let cardInk = Color(red: 0xF1 / 255, green: 0xEF / 255, blue: 0xE8 / 255)
        return HStack(spacing: 0) {
            HStack(spacing: 12) {
                MembershipMark(ink: cardInk)
                    .frame(width: 30, height: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(text("membership.name"))
                        .font(.system(size: 16, weight: .semibold, design: .serif))
                    if let expiresAt = membership?.expiresAt {
                        let key = membership?.willAutoRenew == false ? "membership.entry.member.ends_format" : "membership.entry.member.renews_format"
                        Text(String(format: text(key), locale: locale, MembershipSheet.dateText(expiresAt, locale: locale)))
                            .font(.system(size: 12))
                            .foregroundStyle(cardInk.opacity(0.68))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            HandDrawnTick()
                .frame(width: 40, height: 24)
                .rotationEffect(.degrees(-8))
                .frame(width: Self.stubWidth)
        }
        .foregroundStyle(cardInk)
        .frame(height: 76)
        .background(
            MembershipTicketShape(stubWidth: Self.stubWidth)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0x2D / 255, green: 0x2F / 255, blue: 0x33 / 255), Color(red: 0x10 / 255, green: 0x11 / 255, blue: 0x13 / 255)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(alignment: .trailing) { stubDivider(color: cardInk.opacity(0.25)) }
        .accessibilityElement(children: .combine)
    }

    /// 票根分隔的虚线。
    private func stubDivider(color: Color) -> some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: 10))
            path.addLine(to: CGPoint(x: 0, y: 66))
        }
        .stroke(color, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
        .frame(width: 1.5, height: 76)
        .padding(.trailing, Self.stubWidth)
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 免费版到上限时贴在列表顶部的小票：说明上限、已有的照常提醒，右边一个「开通」。
struct MembershipLimitCard: View {
    /// 哪一种上限。
    enum Kind {
        /// 订阅。
        case subscriptions

        /// 周期记账。
        case recurringRules
    }

    @Environment(MembershipStore.self) private var store: MembershipStore?
    @Environment(\.locale) private var locale

    /// 哪一种上限。
    let kind: Kind

    @State private var isPresentingSheet = false

    var body: some View {
        Button {
            isPresentingSheet = true
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(text(kind == .subscriptions ? "membership.limit.subscriptions.title" : "membership.limit.recurring.title"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(text(kind == .subscriptions ? "membership.limit.subscriptions.detail" : "membership.limit.recurring.detail"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                VStack(spacing: 4) {
                    Text(text("membership.limit.join"))
                        .font(.system(size: 14, weight: .semibold))
                        .onAccentForeground()
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.accentColor))
                    if let intro = store?.offers.first(where: { $0.plan.period == .year })?.activeIntroOffer {
                        Text(String(format: text("membership.limit.intro_format"), locale: locale, intro.displayPrice))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.paperSurface)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.primary, lineWidth: 1.3))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(kind == .subscriptions ? "subscription-membership-limit" : "recurring-membership-limit")
        .membershipSheet(isPresented: $isPresentingSheet)
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
