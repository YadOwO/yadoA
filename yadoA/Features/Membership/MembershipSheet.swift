import StoreKit
import SwiftUI

/// 直接打开会员页：「我的」页会员卡、AI 回复里的「开通会员」用它。
/// 锁住的功能和订阅、周期记账的上限先打开会员功能演示（`membershipFeaturePreview(_:isPresented:)`），在演示里再换成会员页。
extension View {
    /// 用弹层打开会员页。
    ///
    /// - Parameter isPresented: 是否显示。
    /// - Returns: 带会员页弹层的视图。
    func membershipSheet(isPresented: Binding<Bool>) -> some View {
        sheet(isPresented: isPresented) {
            MembershipSheet()
        }
    }
}

/// 会员页（设计稿 D）：墨色会员卡上按笔顺写出 A，下面按组列出权益，价格和开通按钮固定在底部。
///
/// - 往上滚时会员卡收成一条细栏，只留名字和小 A，把空间让给权益；权益多了按组分，组名前一个小红勾。
/// - 价格以 StoreKit 为准：有新人首期优惠资格时显示「首年 ¥88 · 之后每年 ¥128」，不写原价、不放划线价。
/// - 开通成功后换成欢迎页；已经是会员时底部换成到期日和「管理订阅」。
/// - 不登录也能看价格、开通和恢复购买（App 审核不允许要求先注册才能买）；每月点数登录后才发，底部用小字说明。
/// - 只列已经上线的会员功能（审核会因为宣传没有的功能拒绝）。
struct MembershipSheet: View {
    @Environment(MembershipStore.self) private var store: MembershipStore?
    @Environment(AIPointsShop.self) private var shop: AIPointsShop?
    @Environment(AuthStore.self) private var authStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 选中的档位；还没选时默认第一档（年付）。
    @State private var selectedPlanID: String?

    /// 权益区往上滚了多少，会员卡据此收起。
    @State private var scrollOffset: CGFloat = 0

    /// 进场动画进行到哪一步。
    @State private var intro = MembershipIntroState()

    /// 触感。
    @State private var haptics = MembershipHaptics()

    /// 是否打开系统的管理订阅页。
    @State private var isManagingSubscriptions = false

    /// 正在查看的使用条款或隐私政策。
    @State private var legalDocument: LegalDocument?

    /// 会员卡展开时的高度。
    private static let cardHeight: CGFloat = 196

    /// 会员卡收起后的高度。
    private static let collapsedCardHeight: CGFloat = 62

    var body: some View {
        Group {
            if let store {
                if let welcome = store.welcome {
                    MembershipWelcomeView(welcome: welcome, monthlyPoints: store.monthlyPoints) {
                        store.dismissWelcome()
                        dismiss()
                    }
                    .transition(.opacity)
                } else {
                    content(store: store)
                }
            }
        }
        .animation(.easeInOut(duration: 0.35), value: store?.welcome != nil)
        .background(Color(.paperBackground).ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .manageSubscriptionsSheet(isPresented: $isManagingSubscriptions)
        .legalDocumentSheet($legalDocument)
        .alert(
            noticeTitle(store?.notice),
            isPresented: Binding(
                get: { store?.notice != nil },
                set: { if !$0 { store?.dismissNotice() } }
            ),
            presenting: store?.notice
        ) { _ in
            Button(text("common.close"), role: .cancel) {}
        } message: { notice in
            Text(noticeMessage(notice))
        }
        .task {
            haptics.start()
            await playIntro()
        }
        .task {
            await store?.refresh()
        }
        .task {
            // 每月点数后面的「约值 ¥30」要用点数包的价格折算
            await shop?.refreshIfNeeded()
        }
        .onDisappear {
            haptics.stop()
            // 欢迎页状态存在共享的 store 里：下滑关掉弹层不清掉的话，下次打开会员页还会停在欢迎页
            store?.dismissWelcome()
        }
    }

    // MARK: - 页面

    /// 会员页主体：顶栏、可滚动的会员卡与权益、固定在底部的价格和按钮。
    private func content(store: MembershipStore) -> some View {
        VStack(spacing: 0) {
            topBar(store: store)
            ZStack(alignment: .top) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Color.clear.frame(height: Self.cardHeight)
                        perks(store: store)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { _, offset in
                    scrollOffset = offset
                }
                card(store: store)
                    .padding(.horizontal, 20)
            }
            footer(store: store)
        }
        .readableContentWidth()
    }

    /// 顶栏：左边关闭，右边恢复购买。
    private func topBar(store: MembershipStore) -> some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Label(text("common.close"), systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color(.paperSurface)))
            }
            .accessibilityIdentifier("membership-close")
            Spacer()
            // 登录与否都能恢复购买：会员跟着 Apple 账号，不登录也能解锁本机的会员功能
            Button(text("ai.store.restore")) {
                Task { await store.restore() }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .disabled(store.isRestoring)
            .accessibilityIdentifier("membership-restore")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    // MARK: - 会员卡

    /// 墨色会员卡：名字、英文名、每月点数和右侧的 A；随滚动收成一条细栏。
    private func card(store: MembershipStore) -> some View {
        let range = Self.cardHeight - Self.collapsedCardHeight
        let progress = min(max(scrollOffset / range, 0), 1)
        let height = Self.cardHeight - range * progress
        let fade = max(1 - progress * 1.6, 0)
        let cardInk = Color(red: 0xF1 / 255, green: 0xEF / 255, blue: 0xE8 / 255)
        // 用固定高度的卡片底色做基准，标题、点数和大 A 都放 overlay，避免大 A 固定 110pt 的布局高度在收起后把内部坐标撑高、导致标题被居中裁顶
        return RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color(red: 0x2D / 255, green: 0x2F / 255, blue: 0x33 / 255), Color(red: 0x10 / 255, green: 0x11 / 255, blue: 0x13 / 255)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(height: height)
            .overlay { shine }
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(text("membership.name"))
                        .font(.system(size: 22, weight: .bold, design: .serif))
                        .scaleEffect(1 - progress * 4 / 22, anchor: .leading)
                    Text(verbatim: "YADO ASSET PLUS")
                        .font(.system(size: 10.5, weight: .medium))
                        .tracking(2.4)
                        .foregroundStyle(cardInk.opacity(0.6))
                        .opacity(fade)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 20)
                .padding(.top, 18)
            }
            .overlay(alignment: .bottomLeading) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "\(store.monthlyPoints)")
                        .font(.system(size: 36, design: .serif))
                    Text(pointsCaption(store: store))
                        .font(.system(size: 12))
                        .foregroundStyle(cardInk.opacity(0.72))
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 20)
                .padding(.bottom, 16)
                .opacity(fade * (intro.showsPoints ? 1 : 0))
                .offset(y: intro.showsPoints ? 0 : 10)
            }
            .overlay(alignment: .trailing) {
                MembershipMark(
                    leftProgress: intro.leftStroke,
                    rightProgress: intro.rightStroke,
                    tickProgress: intro.tick,
                    ink: cardInk
                )
                .frame(width: 92, height: 110)
                .scaleEffect(1 - progress * 0.62, anchor: .trailing)
                .padding(.trailing, 20 - progress * 6)
            }
            .foregroundStyle(cardInk)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(progress >= 1 ? 0.22 : 0), radius: 10, y: 6)
            .rotation3DEffect(.degrees(intro.isCardIn ? 0 : 18), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .offset(y: intro.isCardIn ? 0 : 16)
            .opacity(intro.isCardIn ? 1 : 0)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(text("membership.name")))
    }

    /// 卡面扫过的一道高光。
    private var shine: some View {
        GeometryReader { proxy in
            LinearGradient(
                colors: [.clear, .white.opacity(0.16), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: proxy.size.width * 0.5)
            .rotationEffect(.degrees(15))
            .offset(x: intro.isShineDone ? proxy.size.width * 1.4 : -proxy.size.width * 0.7)
        }
        .allowsHitTesting(false)
    }

    /// 每月点数后面的说明：「点 / 月 · 约值 ¥30」；折算不出价值时只写「点 / 月」。
    private func pointsCaption(store: MembershipStore) -> String {
        let unit = text("membership.points.unit")
        guard let value = shop?.pointValue?.amountText(points: store.monthlyPoints) else { return unit }
        return unit + " · " + String(format: text("membership.points.value_format"), locale: locale, value)
    }

    // MARK: - 权益

    /// 按组列出已经上线的会员权益：和「我的」页设置列表一个样子，组名在框外，一组一个手绘框，框里一行一项，每行右边一个红勾。
    private func perks(store: MembershipStore) -> some View {
        let groups = MembershipPerk.groups(monthlyPoints: store.monthlyPoints)
        // 每组第一行在全部权益里的序号，进场时按这个顺序依次出现
        let starts = groups.indices.map { index in groups.prefix(index).reduce(0) { $0 + $1.perks.count } }
        return VStack(alignment: .leading, spacing: 20) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { groupIndex, group in
                ProfileSettingsSection(group.titleKey) {
                    ForEach(Array(group.perks.enumerated()), id: \.element.id) { perkIndex, perk in
                        if perkIndex > 0 {
                            ProfileSettingsRowDivider()
                        }
                        perkRow(perk, position: starts[groupIndex] + perkIndex)
                    }
                }
                // 整组（标题和框）跟着组里第一行一起浮起，免得先露出空框
                .opacity(intro.revealedCells > starts[groupIndex] ? 1 : 0)
                .offset(y: intro.revealedCells > starts[groupIndex] ? 0 : 10)
                .animation(.spring(response: 0.42, dampingFraction: 0.86), value: intro.revealedCells)
            }
        }
    }

    /// 一行权益：图标、名称、说明，右边的小红勾依次写出来。
    private func perkRow(_ perk: MembershipPerk, position: Int) -> some View {
        HStack(spacing: 14) {
            // 图标大小和宽度与「我的」页设置行一致，行间细线才能对齐到名称
            Image(systemName: perk.symbol)
                .font(.system(size: 21, weight: .regular))
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(perk.title(locale: locale))
                    .font(.body.weight(.medium))
                Text(text(authStore.isAuthenticated ? perk.detailKey : (perk.signedOutDetailKey ?? perk.detailKey)))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HandDrawnTick(progress: intro.tickedCells > position ? 1 : 0)
                .frame(width: 22, height: 14)
                .animation(.easeOut(duration: 0.36), value: intro.tickedCells)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .opacity(intro.revealedCells > position ? 1 : 0)
        .animation(.easeOut(duration: 0.3), value: intro.revealedCells)
        .accessibilityElement(children: .combine)
    }

    // MARK: - 底部

    /// 固定在底部：会员显示到期日和管理订阅，非会员显示两档价格和开通按钮（不登录也能开通）。
    @ViewBuilder
    private func footer(store: MembershipStore) -> some View {
        VStack(spacing: 10) {
            if let membership = store.membership {
                memberFooter(membership, monthlyPoints: store.monthlyPoints)
            } else if store.offers.isEmpty {
                if store.isLoading {
                    ProgressView()
                        .frame(height: 96)
                } else {
                    VStack(spacing: 8) {
                        Text(text("membership.unavailable"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button(text("common.retry")) {
                            Task { await store.refresh() }
                        }
                        .font(.footnote.weight(.semibold))
                    }
                    .frame(height: 96)
                }
            } else {
                purchaseFooter(store: store)
            }
            finePrint(isMember: store.isMember)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            Color(.paperBackground)
                .overlay(alignment: .top) {
                    Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5)
                }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    /// 两档价格和开通按钮。
    private func purchaseFooter(store: MembershipStore) -> some View {
        let selected = store.offers.first { $0.id == selectedPlanID } ?? store.offers.first
        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                ForEach(store.offers) { offer in
                    planTile(offer, isSelected: offer.id == selected?.id)
                }
            }
            // 一档的续费说明换行时，两档等高
            .fixedSize(horizontal: false, vertical: true)
            if let selected {
                Button {
                    Task { await store.purchase(selected) }
                } label: {
                    ZStack {
                        if store.purchasingProductID != nil {
                            ProgressView().tint(Color(.onAccent))
                        } else {
                            Text(buyTitle(selected))
                                .font(.system(size: 17, weight: .semibold))
                                .onAccentForeground()
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Capsule().fill(Color.accentColor))
                }
                .buttonStyle(.plain)
                .disabled(store.purchasingProductID != nil)
                .accessibilityIdentifier("membership-buy")
            }
            if !authStore.isAuthenticated {
                quietNote(text("membership.guest.join_note"))
            }
        }
    }

    /// 底部的一句小字说明（点数发到哪里），不是错误，不用醒目的颜色。
    private func quietNote(_ note: String) -> some View {
        Text(note)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// 一档价格：周期、标签、首期价（或标价）、之后的续费价；选中时边框加粗、右上角写出红勾。
    private func planTile(_ offer: MembershipStore.PlanOffer, isSelected: Bool) -> some View {
        let isYearly = offer.plan.period == .year
        let intro = offer.activeIntroOffer
        return Button {
            guard !isSelected else { return }
            selectedPlanID = offer.id
            haptics.light()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(text(isYearly ? "membership.plan.year" : "membership.plan.month"))
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if let tagKey = tagKey(offer) {
                        Text(text(tagKey))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08)))
                    }
                }
                // 右上角留给选中时写出的红勾，标签不压到勾上；窄屏放不下时标签缩小，不换行
                .padding(.trailing, 24)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(intro?.displayPrice ?? offer.product.displayPrice)
                        .font(.system(size: 24, design: .serif))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    Text(text(periodLabelKey(isYearly: isYearly, isIntro: intro != nil)))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
                Text(renewalLine(offer, isYearly: isYearly, hasIntro: intro != nil))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.primary.opacity(0.75))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .ledgerChoiceBorder(seed: isYearly ? 61 : 62, isSelected: isSelected)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.2), value: isSelected)
            .overlay(alignment: .topTrailing) {
                HandDrawnTick(progress: isSelected ? 1 : 0)
                    .frame(width: 26, height: 17)
                    .padding(.top, 12)
                    .padding(.trailing, 10)
                    .animation(isSelected ? .easeOut(duration: 0.38) : nil, value: isSelected)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(isYearly ? "membership-plan-year" : "membership-plan-month")
    }

    /// 会员的底部：到期日、是否自动续费、管理订阅；点数不发到当前账号时（未登录、绑定在另一个账号）加一句说明。
    private func memberFooter(_ membership: MembershipStore.Membership, monthlyPoints: Int) -> some View {
        VStack(spacing: 10) {
            if let expiresAt = membership.expiresAt {
                let key = membership.willAutoRenew == false ? "membership.member.ends_format" : "membership.member.renews_format"
                Text(String(format: text(key), locale: locale, Self.dateText(expiresAt, locale: locale)))
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
            }
            if let note = Self.pointsRecipientNote(membership.pointsRecipient, monthlyPoints: monthlyPoints, locale: locale) {
                quietNote(note)
            }
            Button {
                isManagingSubscriptions = true
            } label: {
                Text(text("ai.store.manageSubscriptions"))
                    .font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .overlay(Capsule().strokeBorder(Color.primary, lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("membership-manage")
        }
    }

    /// 小字：自动续费说明、使用条款、隐私政策。
    private func finePrint(isMember: Bool) -> some View {
        VStack(spacing: 4) {
            if !isMember {
                Text(text("membership.fine"))
            }
            HStack(spacing: 14) {
                ForEach([LegalDocument.terms, .privacy]) { document in
                    Button(text(document.titleLocalizationKey)) {
                        legalDocument = document
                    }
                    .foregroundStyle(.secondary)
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }

    // MARK: - 文案

    /// 档位标签：有新人首期优惠资格时「新人专享」，后端打了限时特惠时「限时特惠」，都没有时不显示。
    private func tagKey(_ offer: MembershipStore.PlanOffer) -> String? {
        if offer.activeIntroOffer != nil { return "membership.tag.intro" }
        if offer.plan.badge == .limited { return "membership.tag.limited" }
        return nil
    }

    /// 价格后面的周期说明：首期优惠写「首年」「首月」，否则写「/ 年」「/ 月」。
    private func periodLabelKey(isYearly: Bool, isIntro: Bool) -> String {
        switch (isYearly, isIntro) {
        case (true, true): "membership.plan.intro.year"
        case (false, true): "membership.plan.intro.month"
        case (true, false): "membership.plan.per.year"
        case (false, false): "membership.plan.per.month"
        }
    }

    /// 价格下面一行：有首期优惠时写之后的续费价，否则写自动续费周期。
    private func renewalLine(_ offer: MembershipStore.PlanOffer, isYearly: Bool, hasIntro: Bool) -> String {
        if hasIntro {
            let key = isYearly ? "membership.plan.then.year_format" : "membership.plan.then.month_format"
            return String(format: text(key), locale: locale, offer.product.displayPrice)
        }
        return text(isYearly ? "membership.plan.renews.year" : "membership.plan.renews.month")
    }

    /// 开通按钮的文案：写清这次实际扣多少钱、开通多久。
    private func buyTitle(_ offer: MembershipStore.PlanOffer) -> String {
        let price = offer.activeIntroOffer?.displayPrice ?? offer.product.displayPrice
        let key = offer.plan.period == .year ? "membership.buy.year_format" : "membership.buy.month_format"
        return String(format: text(key), locale: locale, price)
    }

    /// 每月点数不发到当前账号时的一句说明：未登录时说登录后到账，绑定在另一个账号时说发到那个账号；发到当前账号时为 nil。
    ///
    /// - Parameters:
    ///   - recipient: 点数发到哪里。
    ///   - monthlyPoints: 每月送的点数，取服务端给的值。
    ///   - locale: 当前语言。
    /// - Returns: 说明文案。
    static func pointsRecipientNote(_ recipient: MembershipStore.PointsRecipient, monthlyPoints: Int, locale: Locale) -> String? {
        switch recipient {
        case .currentAccount:
            nil
        case .afterSignIn:
            AccountLocalization.formatted(
                "membership.guest.points_note_format",
                value: monthlyPoints.formatted(.number.locale(locale)),
                locale: locale
            )
        case .otherAccount:
            AccountLocalization.string("membership.otherAccount.note", locale: locale)
        }
    }

    /// 提示的标题。
    private func noticeTitle(_ notice: MembershipStore.Notice?) -> String {
        guard let notice else { return "" }
        return text("membership.notice.\(notice.id).title")
    }

    /// 提示的正文。
    private func noticeMessage(_ notice: MembershipStore.Notice) -> String {
        text("membership.notice.\(notice.id).message")
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }

    /// 到期日的显示：年月日，跟着当前语言。
    ///
    /// - Parameters:
    ///   - date: 到期时刻。
    ///   - locale: 当前语言。
    /// - Returns: 例如「2027年12月8日」「Dec 8, 2027」。
    static func dateText(_ date: Date, locale: Locale) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .omitted).locale(locale))
    }

    // MARK: - 进场动画

    /// 进场：卡片翻起 → 按笔顺写 A（左撇、右捺、红勾）→ 高光扫过、点数浮起 → 小勾依次写出。
    /// 权益格不等 A 写完：卡片翻起后就和写 A 同时依次浮起，打开不到半秒就能读到权益；小勾仍等 A 写完再写。
    /// 打开「减弱动态效果」时直接显示最终状态。
    private func playIntro() async {
        guard !intro.hasPlayed else { return }
        intro.hasPlayed = true
        let cellCount = MembershipPerk.groups(monthlyPoints: store?.monthlyPoints ?? MembershipStore.defaultMonthlyPoints)
            .reduce(0) { $0 + $1.perks.count }
        if reduceMotion {
            intro.finish(cellCount: cellCount)
            return
        }
        await pause(120)
        withAnimation(.spring(response: 0.7, dampingFraction: 0.82)) { intro.isCardIn = true }
        haptics.light()
        // 子任务和页面的任务一起取消，关掉页面时不会接着改状态
        async let perksRevealed: Void = revealPerks(cellCount: cellCount)
        await writeMark()
        await perksRevealed
        for cell in 0..<cellCount {
            intro.tickedCells = cell + 1
            haptics.light()
            await pause(100)
        }
    }

    /// 权益格依次浮起：卡片翻起一会儿后开始，一格隔 60 毫秒。
    ///
    /// - Parameter cellCount: 权益格总数。
    private func revealPerks(cellCount: Int) async {
        await pause(250)
        for cell in 0..<cellCount {
            intro.revealedCells = cell + 1
            await pause(60)
        }
    }

    /// 卡片翻起后按笔顺写 A（左撇、右捺、红勾），高光扫过、每月点数浮起，最后重重一震。
    private func writeMark() async {
        await pause(530)
        withAnimation(.timingCurve(0.55, 0, 0.25, 1, duration: 0.48)) { intro.leftStroke = 1 }
        await pause(440)
        withAnimation(.timingCurve(0.55, 0, 0.25, 1, duration: 0.5)) { intro.rightStroke = 1 }
        await pause(440)
        withAnimation(.timingCurve(0.55, 0, 0.25, 1, duration: 0.38)) { intro.tick = 1 }
        await pause(120)
        withAnimation(.easeInOut(duration: 1.1)) { intro.isShineDone = true }
        await pause(50)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { intro.showsPoints = true }
        await pause(60)
        haptics.heavy()
        await pause(40)
    }

    /// 等一段时间；页面关掉时任务取消，后面的步骤不再执行。
    private func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }
}

/// 会员页进场动画的状态。
struct MembershipIntroState: Equatable {
    /// 是否已经播放过（页面内只播一次）。
    var hasPlayed = false

    /// 会员卡是否已经翻起。
    var isCardIn = false

    /// A 左边一撇的进度。
    var leftStroke: CGFloat = 0

    /// A 右边一捺的进度。
    var rightStroke: CGFloat = 0

    /// 红勾的进度。
    var tick: CGFloat = 0

    /// 高光是否已经扫过。
    var isShineDone = false

    /// 每月点数是否已经浮起。
    var showsPoints = false

    /// 已经出现的权益格数。
    var revealedCells = 0

    /// 已经写出小勾的权益格数。
    var tickedCells = 0

    /// 直接跳到最终状态。
    ///
    /// - Parameter cellCount: 权益格总数。
    mutating func finish(cellCount: Int) {
        isCardIn = true
        leftStroke = 1
        rightStroke = 1
        tick = 1
        isShineDone = true
        showsPoints = true
        revealedCells = cellCount
        tickedCells = cellCount
    }
}

/// 一项已经上线的会员权益。
struct MembershipPerk: Identifiable, Equatable {
    /// 一组权益。
    struct Group: Identifiable, Equatable {
        /// 组名的本地化 key。
        let titleKey: String

        /// 组里的权益。
        let perks: [MembershipPerk]

        var id: String { titleKey }
    }

    /// 标识。
    let id: String

    /// SF Symbol 名称。
    let symbol: String

    /// 名称的本地化 key；带 `%@` 时填每月点数。
    let titleKey: String

    /// 说明的本地化 key。
    let detailKey: String

    /// 名称里要填的数字（每月点数）；不需要时为 nil。
    let titleNumber: Int?

    /// 未登录时换用的说明的本地化 key（每月点数要登录后才发）；和登录时一样时为 nil。
    var signedOutDetailKey: String? = nil

    /// 名称文案。
    ///
    /// - Parameter locale: 当前语言。
    /// - Returns: 本地化后的名称。
    func title(locale: Locale) -> String {
        let format = AccountLocalization.string(titleKey, locale: locale)
        guard let titleNumber else { return format }
        return String(format: format, locale: locale, "\(titleNumber)")
    }

    /// 会员页上的权益分组，只列已经上线的功能。
    ///
    /// - Parameter monthlyPoints: 每月送的点数。
    /// - Returns: 分组。
    static func groups(monthlyPoints: Int) -> [Group] {
        [
            Group(titleKey: "membership.group.ai", perks: [
                MembershipPerk(
                    id: "points",
                    symbol: "sparkles",
                    titleKey: "membership.perk.points.title",
                    detailKey: "membership.perk.points.detail",
                    titleNumber: monthlyPoints,
                    signedOutDetailKey: "membership.perk.points.detail.signedOut"
                ),
            ]),
            Group(titleKey: "membership.group.insight", perks: [
                MembershipPerk(id: "breakdown", symbol: "chart.pie", titleKey: "membership.perk.breakdown.title", detailKey: "membership.perk.breakdown.detail", titleNumber: nil),
                MembershipPerk(id: "analysis", symbol: "chart.line.uptrend.xyaxis", titleKey: "membership.perk.analysis.title", detailKey: "membership.perk.analysis.detail", titleNumber: nil),
            ]),
            Group(titleKey: "membership.group.manage", perks: [
                MembershipPerk(id: "subscriptions", symbol: "creditcard", titleKey: "membership.perk.subscriptions.title", detailKey: "membership.perk.subscriptions.detail", titleNumber: nil),
                MembershipPerk(id: "recurring", symbol: "arrow.triangle.2.circlepath", titleKey: "membership.perk.recurring.title", detailKey: "membership.perk.recurring.detail", titleNumber: nil),
                MembershipPerk(id: "foreignCurrency", symbol: "globe", titleKey: "membership.perk.foreignCurrency.title", detailKey: "membership.perk.foreignCurrency.detail", titleNumber: nil),
            ]),
        ]
    }
}

/// 开通成功的欢迎页：大大地写出 A 和红勾，告诉用户到期日和本月点数。
struct MembershipWelcomeView: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 欢迎页内容。
    let welcome: MembershipStore.Welcome

    /// 每月送的点数，点数还没到账时也写明数量。
    let monthlyPoints: Int

    /// 点「开始使用」。
    let onStart: () -> Void

    @State private var left: CGFloat = 0
    @State private var right: CGFloat = 0
    @State private var tick: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            MembershipMark(leftProgress: left, rightProgress: right, tickProgress: tick, ink: .primary)
                .frame(width: 170)
            Text(text("membership.welcome.title"))
                .font(.system(size: 26, weight: .bold, design: .serif))
                .padding(.top, 12)
            if let expiresAt = welcome.expiresAt {
                Text(String(format: text("membership.welcome.renews_format"), locale: locale, MembershipSheet.dateText(expiresAt, locale: locale)))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
            }
            if let note = MembershipSheet.pointsRecipientNote(welcome.pointsRecipient, monthlyPoints: monthlyPoints, locale: locale) {
                // 点数不发到当前账号（未登录开通、绑定在另一个账号）：只写一句说明，不放打勾的胶囊
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            } else {
                HStack(spacing: 6) {
                    HandDrawnTick().frame(width: 15, height: 9)
                    Text(pointsLine)
                }
                .font(.footnote)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .padding(.top, 14)
            }
            Spacer()
            Button(action: onStart) {
                Text(text("membership.welcome.start"))
                    .font(.system(size: 17, weight: .semibold))
                    .onAccentForeground()
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Capsule().fill(Color.accentColor))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("membership-welcome-start")
        }
        .padding(.horizontal, 30)
        .padding(.bottom, 24)
        .task {
            guard !reduceMotion else {
                left = 1; right = 1; tick = 1
                return
            }
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(.timingCurve(0.55, 0, 0.25, 1, duration: 0.48)) { left = 1 }
            try? await Task.sleep(for: .milliseconds(440))
            withAnimation(.timingCurve(0.55, 0, 0.25, 1, duration: 0.5)) { right = 1 }
            try? await Task.sleep(for: .milliseconds(440))
            withAnimation(.timingCurve(0.55, 0, 0.25, 1, duration: 0.38)) { tick = 1 }
            try? await Task.sleep(for: .milliseconds(300))
            AppHaptics.play(.success)
        }
    }

    /// 本月点数那一行：到账了写到账，测试购买写不发放，还没入账写稍后到账。
    private var pointsLine: String {
        if welcome.withheldReason != nil {
            return text("membership.welcome.points_withheld")
        }
        if let points = welcome.creditedPoints, points > 0 {
            return String(format: text("membership.welcome.points_format"), locale: locale, "\(points)")
        }
        return text("membership.welcome.points_later")
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
