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

/// 「我的」页顶部的会员入口，点开会员页。
///
/// 没开通时是一张手绘墨线框，和账户页、首页的汇总框同一支笔，不铺白底：左边是 A，中间是名称和说明，右边写新人首年价（像账本里右对齐的金额）。
/// 开通后不再是卡片，换成上下两道双线夹着的一栏（`MembershipProfileBand`），像证书和存折的页眉；页头的头像同时盖上会员印。
struct MembershipProfileCard: View {
    @Environment(MembershipStore.self) private var store: MembershipStore?
    @Environment(\.locale) private var locale

    /// 没开通时卡片的高度。
    private static let height: CGFloat = 76

    /// 手绘框的笔迹种子。
    private static let seed = "profile.membership".handDrawnSeed

    @State private var isPresentingSheet = false

    var body: some View {
        if let store {
            Button {
                isPresentingSheet = true
            } label: {
                Group {
                    if store.isMember {
                        MembershipProfileBand(membership: store.membership, monthlyPoints: store.monthlyPoints)
                    } else {
                        joinCard(store: store)
                            .frame(height: Self.height)
                            .background {
                                HandDrawnBox(cornerRadius: 22, seed: Self.seed)
                                    .stroke(
                                        Color.primary.opacity(0.85),
                                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                                    )
                            }
                    }
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile-membership-entry")
            .membershipSheet(isPresented: $isPresentingSheet)
            #if DEBUG
            .task {
                // 截订阅审核图：启动后直接打开会员页
                if AppStoreScreenshotFixture.opensMembershipSheet {
                    try? await Task.sleep(for: .milliseconds(600))
                    isPresentingSheet = true
                }
            }
            #endif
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

/// 会员的「我的」页入口：上下两道手画双线夹着一栏，像证书和存折的页眉。
///
/// 分成几格：每月会员点数、方案（年付、月付）、下次续费日（不再续费时写到期日）；方案和日期取不到时那一格不显示。
/// 未登录开通的会员，点数那一格的标题写「登录后到账」；送的会员不带每月点数，没有点数那一格，方案写「获赠」。
struct MembershipProfileBand: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 当前会员的信息；开发页指定成会员时可能为 nil。
    let membership: MembershipStore.Membership?

    /// 每月送的点数。
    let monthlyPoints: Int

    /// 一格的内容。
    struct Column: Equatable {
        /// 上面的小字标题的文案键。
        let titleKey: String

        /// 下面的数目。
        let value: String

        /// 数目后面的小字单位；没有时为 nil。
        let unit: String?
    }

    var body: some View {
        let columns = Self.columns(membership: membership, monthlyPoints: monthlyPoints, locale: locale, calendar: calendar)
        HStack(spacing: 0) {
            ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
                if index > 0 {
                    HandDrawnRule(seed: "profile.membership.band.divider.\(index)".handDrawnSeed, axis: .vertical)
                        .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                        .frame(width: 3)
                        .frame(maxHeight: .infinity)
                        .padding(.vertical, 6)
                }
                columnView(column)
            }
        }
        // 让竖线和最高的一格一样高
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
        .padding(.top, 13)
        .padding(.bottom, 12)
        .overlay(alignment: .top) {
            doubleRule(seed: "profile.membership.band.top".handDrawnSeed, heavyFirst: true)
                .offset(y: -2)
        }
        .overlay(alignment: .bottom) {
            doubleRule(seed: "profile.membership.band.bottom".handDrawnSeed, heavyFirst: false)
                .offset(y: 2)
        }
    }

    /// 一格：上面小字标题，下面衬线数目，后面可带小字单位。
    private func columnView(_ column: Column) -> some View {
        VStack(spacing: 3) {
            Text(AccountLocalization.string(column.titleKey, locale: locale))
                .font(.system(size: 11.5))
                .tracking(0.5)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(column.value)
                    .font(.system(size: 18, design: .serif).monospacedDigit())
                    .foregroundStyle(.primary)
                if let unit = column.unit {
                    Text(unit)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
    }

    /// 一道双线：一粗一细；上边粗线在外，下边粗线也在外，细线都朝里。
    ///
    /// - Parameters:
    ///   - seed: 笔迹种子。
    ///   - heavyFirst: 粗线在上为 true。
    private func doubleRule(seed: UInt64, heavyFirst: Bool) -> some View {
        let heavy = HandDrawnRule(seed: seed)
            .stroke(Color.primary.opacity(0.85), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            .frame(height: 3)
        let light = HandDrawnRule(seed: seed &+ 9)
            .stroke(Color.primary.opacity(0.45), style: StrokeStyle(lineWidth: 0.7, lineCap: .round))
            .frame(height: 3)
        return VStack(spacing: 0.4) {
            if heavyFirst {
                heavy
                light
            } else {
                light
                heavy
            }
        }
        .accessibilityHidden(true)
    }

    /// 算出这一栏有哪几格。
    ///
    /// - Parameters:
    ///   - membership: 当前会员的信息；nil 时只有点数一格。
    ///   - monthlyPoints: 每月送的点数。
    ///   - locale: 语言环境。
    ///   - calendar: 格式化日期用的日历。
    /// - Returns: 从左到右的几格。
    static func columns(
        membership: MembershipStore.Membership?,
        monthlyPoints: Int,
        locale: Locale,
        calendar: Calendar
    ) -> [Column] {
        var columns: [Column] = []
        if membership?.isGift == true {
            columns.append(
                Column(
                    titleKey: "membership.band.plan",
                    value: AccountLocalization.string("membership.plan.gift", locale: locale),
                    unit: nil
                )
            )
        } else {
            columns.append(
                Column(
                    // 未登录开通的会员：点数登录后才发，标题直接写「登录后到账」
                    titleKey: membership?.pointsRecipient == .afterSignIn ? "membership.band.points.afterSignIn" : "membership.band.points",
                    value: "\(monthlyPoints)",
                    unit: AccountLocalization.string("membership.points.unit", locale: locale)
                )
            )
        }
        if let period = membership?.period {
            columns.append(
                Column(
                    titleKey: "membership.band.plan",
                    value: AccountLocalization.string(period == .year ? "membership.plan.year" : "membership.plan.month", locale: locale),
                    unit: nil
                )
            )
        }
        if let expiresAt = membership?.expiresAt {
            columns.append(
                Column(
                    // 取不到是否续费时按会续费显示，和会员页一致
                    titleKey: membership?.willAutoRenew == false ? "membership.band.ends" : "membership.band.renews",
                    value: BookkeepingDateFormatting.shortDate(expiresAt, locale: locale, calendar: calendar),
                    unit: nil
                )
            )
        }
        return columns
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
