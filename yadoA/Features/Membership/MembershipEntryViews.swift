import SwiftUI

/// 会员标识：一个小红勾加「会员」，贴在锁住的入口旁边（资产分析等），点进去先看会员功能演示。会员看不到它。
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

/// 「我的」页的开通会员卡片，点开会员页；只给没开通的人看，开通后换成名字下面的一行（`MembershipProfileLine`）。
///
/// 手绘墨线框，和账户页、首页的汇总框同一支笔，不铺白底：左边是 A，中间是名称和说明，右边写新人首年价（像账本里右对齐的金额）。
/// 会员页由「我的」整页弹出，不挂在这张卡上：在会员页里开通后这张卡就没有了，挂在它上面的弹层会跟着被关掉。
struct MembershipProfileCard: View {
    @Environment(MembershipStore.self) private var store: MembershipStore?
    @Environment(\.locale) private var locale

    /// 卡片的高度。
    private static let height: CGFloat = 76

    /// 手绘框的笔迹种子。
    private static let seed = "profile.membership".handDrawnSeed

    /// 打开会员页。
    let onOpen: () -> Void

    var body: some View {
        if let store {
            Button(action: onOpen) {
                joinCard(store: store)
                    .frame(height: Self.height)
                    .background {
                        HandDrawnBox(cornerRadius: 22, seed: Self.seed)
                            .stroke(
                                Color.primary.opacity(0.85),
                                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                            )
                    }
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile-membership-entry")
        }
    }

    /// 没开通：A、开通会员、说明，右边是新人首年价；取不到价格时放一个箭头。
    private func joinCard(store: MembershipStore) -> some View {
        let yearly = store.offers.first { $0.plan.period == .year }
        return HStack(spacing: 12) {
            MembershipMark(ink: .primary)
                .frame(width: 30, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(text("membership.entry.title"))
                    .font(.system(size: 16, weight: .semibold))
                Text(String(format: text("membership.entry.detail_format"), locale: locale, "\(store.monthlyPoints)"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            if let yearly, let intro = yearly.activeIntroOffer {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(intro.displayPrice)
                        .font(.system(size: 18, design: .serif))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(text("membership.entry.intro.year"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
            } else {
                LedgerChevron()
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 18)
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 会员在「我的」页名字下面的一行小字：「芽豆账本会员 · 2027/12/8 续费」，点开会员页。
///
/// 会员的样子由头像的墨圈和会员印撑着，这里只安静地写一句。
struct MembershipProfileLine: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 当前会员的信息；开发页指定成会员时可能为 nil。
    let membership: MembershipStore.Membership?

    /// 打开会员页。
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 6) {
                Text(Self.text(membership: membership, locale: locale, calendar: calendar))
                    .font(.system(.footnote, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            // 字小，上下多留一点点按的地方，再收回去，不把页面撑开
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -7)
        .accessibilityIdentifier("profile-membership-entry")
    }

    /// 这一行写什么。
    ///
    /// 会自动续费的写续费日，关了续费的、送的写到期日；取不到日期时只写名称。
    /// 未登录开通的会员，点数要登录后才发，先说这个，不写日期。
    ///
    /// - Parameters:
    ///   - membership: 当前会员的信息。
    ///   - locale: 语言环境。
    ///   - calendar: 格式化日期用的日历。
    static func text(membership: MembershipStore.Membership?, locale: Locale, calendar: Calendar) -> String {
        var parts = [AccountLocalization.string("membership.name", locale: locale)]
        if membership?.isGift == true {
            parts.append(AccountLocalization.string("membership.plan.gift", locale: locale))
        }
        if membership?.pointsRecipient == .afterSignIn {
            parts.append(AccountLocalization.string("membership.line.afterSignIn", locale: locale))
        } else if let expiresAt = membership?.expiresAt {
            // 取不到是否续费时按会续费写，和会员页一致
            let renews = membership?.willAutoRenew != false && membership?.isGift != true
            parts.append(AccountLocalization.formatted(
                renews ? "membership.line.renews" : "membership.line.ends",
                value: BookkeepingDateFormatting.shortDate(expiresAt, locale: locale, calendar: calendar),
                locale: locale
            ))
        }
        return parts.joined(separator: " · ")
    }
}

/// 免费版到上限时贴在列表顶部的提示：铅笔线手绘框，说明上限、已有的照常提醒，右边一个「开通」；点开先看对应的会员功能演示。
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

    /// 是否打开会员功能演示。
    @State private var isPresentingFeaturePreview = false

    var body: some View {
        Button {
            isPresentingFeaturePreview = true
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
            .ledgerFormBorder(seed: "membership.limit.\(kind)".handDrawnSeed)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(kind == .subscriptions ? "subscription-membership-limit" : "recurring-membership-limit")
        .membershipFeaturePreview(kind == .subscriptions ? .subscriptions : .recurringRules, isPresented: $isPresentingFeaturePreview)
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
