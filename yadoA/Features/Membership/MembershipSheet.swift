import StoreKit
import SwiftUI

/// 直接打开会员页：「我的」页会员卡、AI 回复里的「开通会员」用它。
/// 锁住的功能和订阅、周期记账的上限先打开会员功能演示（`membershipFeaturePreview(_:isPresented:)`），在演示里再打开会员页。
extension View {
    /// 全屏打开会员页（墨色舞台）。
    ///
    /// 封面是透明的：开通仪式点「收下」后舞台淡出，露出底下原来的页面，那一页上的会员印接着盖下来（`MembershipStampHold`），
    /// 不跳到首页。点左上角关闭时照常往下收。
    ///
    /// - Parameters:
    ///   - isPresented: 是否显示。
    ///   - onWelcomeAccepted: 开通仪式点「收下」后由外层收起；为 nil 时淡出后直接收起。
    ///     从功能演示弹层里打开时传入，演示和会员页一起往下收。
    /// - Returns: 带会员页的视图。
    func membershipSheet(isPresented: Binding<Bool>, onWelcomeAccepted: (() -> Void)? = nil) -> some View {
        let exit: MembershipSheet.Exit
        if let onWelcomeAccepted {
            exit = .handOff(onWelcomeAccepted)
        } else {
            exit = .fade({
                // 舞台已经淡出，底下就是原来的页面，直接收起封面，不再播一遍下滑
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    isPresented.wrappedValue = false
                }
            })
        }
        return fullScreenCover(isPresented: isPresented) {
            MembershipSheet(exit: exit)
                .presentationBackground(.clear)
        }
    }
}

/// 会员页（设计稿 P1「墨色全屏」）：深浅模式下都是一间暗室，上半截铺 A 暗纹；
/// 正中按笔顺写出 A，下面一句标题和一圈圈轮播的权益，两档价格和纸白的开通按钮固定在底部。
///
/// - 价格以 StoreKit 为准：有新人首期优惠资格时显示「首年 ¥88 · 之后每年 ¥128」，不写原价、不放划线价；
///   选中的一档头上压一枚「新人专享」小签。订过又停掉的老用户有 Apple 给的回归优惠时优先显示它
///   （「¥18 首 3 个月 · 之后每月 ¥25」），小签换成「欢迎回来」。
/// - 开通成功后在同一个舞台上播开通仪式（`MembershipCeremonyView`）；已经是会员时底部换成到期日和「管理订阅」。
///   会员有挽留优惠时（`MembershipStore.retention`）底部多一张「留下来」或一行「换成年卡」，见 `MembershipRetentionViews.swift`。
/// - 不登录也能看价格、开通和恢复购买（App 审核不允许要求先注册才能买）；每月点数登录后才发，底部用小字说明。
/// - 只列已经上线的会员功能（审核会因为宣传没有的功能拒绝）；底部「全部权益」打开分组的完整列表。
/// - 屏幕矮时整体收小，A 所在的一截先让出空间。
struct MembershipSheet: View {
    /// 开通仪式点「收下」后怎么收起会员页。
    enum Exit {
        /// 舞台淡出、露出底下的页面，再无动画收起（会员页直接盖在页面上时）。
        case fade(() -> Void)

        /// 交给外层收起（从功能演示里打开时，演示和会员页一起往下收）。
        case handOff(() -> Void)
    }

    @Environment(MembershipStore.self) private var store: MembershipStore?
    @Environment(AuthStore.self) private var authStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 开通仪式看完后怎么收起；为 nil 时直接关掉。
    var exit: Exit?

    /// 选中的档位；还没选时默认第一档（年付）。
    @State private var selectedPlanID: String?

    /// 进场动画进行到哪一步。
    @State private var intro = MembershipPaywallIntro()

    /// 触感。
    @State private var haptics = MembershipHaptics()

    /// 是否打开系统的管理订阅页。
    @State private var isManagingSubscriptions = false

    /// 正在查看的使用条款或隐私政策。
    @State private var legalDocument: LegalDocument?

    /// 是否打开全部权益。
    @State private var isShowingAllPerks = false

    /// 是否打开 Apple 的兑换框。
    @State private var isRedeemingCode = false

    /// 兑换码的轻提示；新开通会员时播开通仪式，不弹它。
    @State private var toast: AppToast?

    /// 是否点了「收下」，舞台正在淡出。
    @State private var isLeaving = false

    /// 「换成年卡」确认弹层里的优惠；为 nil 时弹层收起。
    @State private var switchConfirmOffer: MembershipStore.RetentionOffer?

    /// 这次打开会员页里点过挽留优惠：办好时红勾落笔写出来；之前就办好的直接显示。
    @State private var writesRetentionTick = false

    var body: some View {
        let welcome = store?.welcome
        ZStack {
            MembershipInkStage(showsMonogram: intro.showsMonogram && welcome == nil)
            if let store {
                if let welcome {
                    MembershipCeremonyView(
                        welcome: welcome,
                        monthlyPoints: store.monthlyPoints,
                        period: store.membership?.period,
                        holderName: authStore.isAuthenticated ? authStore.displayName : nil,
                        haptics: haptics,
                        onAccept: acceptWelcome
                    )
                    .transition(.identity)
                } else {
                    content(store: store)
                        .offerCodeSheet(isPresented: $isRedeemingCode, startsCeremony: true) { toast = $0 }
                        .appToast($toast, placement: .belowNavigationBar)
                        .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .scale(scale: 0.96))))
                }
            }
        }
        // 付款成功：会员页缩一点淡出，灯暗下来，会员证在同一个舞台上托起
        .animation(.easeIn(duration: 0.5), value: welcome != nil)
        .opacity(isLeaving ? 0 : 1)
        .preferredColorScheme(.dark)
        .manageSubscriptionsSheet(isPresented: $isManagingSubscriptions)
        .legalDocumentSheet($legalDocument)
        .sheet(isPresented: $isShowingAllPerks) {
            MembershipPerksSheet(
                monthlyPoints: store?.monthlyPoints ?? MembershipStore.defaultMonthlyPoints,
                isSignedIn: authStore.isAuthenticated
            )
        }
        .sheet(item: $switchConfirmOffer) { offer in
            MembershipSwitchConfirmSheet(offer: offer) {
                confirmSwitch(offer)
            }
        }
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
        .onAppear {
            // 会员页开着时，底下页面上第一次出现的会员印先不盖，收起后再盖
            MembershipStampHold.shared.hold()
        }
        .onDisappear {
            haptics.stop()
            // 欢迎状态存在共享的 store 里：不清掉的话，下次打开会员页还会停在开通仪式
            store?.dismissWelcome()
            MembershipStampHold.shared.release()
        }
    }

    // MARK: - 页面

    /// 会员页主体：顶栏、A、标题、权益轮播，底部固定价格和按钮。A 那一截可以压缩，屏幕矮时先让出空间。
    private func content(store: MembershipStore) -> some View {
        GeometryReader { proxy in
            let scale: CGFloat = proxy.size.height < 700 ? 0.84 : proxy.size.height < 780 ? 0.92 : 1
            VStack(spacing: 0) {
                topBar(store: store)
                VStack(spacing: 0) {
                    hero(scale: scale)
                        .layoutPriority(-1)
                    titles(scale: scale)
                    MembershipPerkCarousel(
                        perks: MembershipPerk.groups(monthlyPoints: store.monthlyPoints).flatMap(\.perks),
                        isSignedIn: authStore.isAuthenticated,
                        autoplays: intro.autoplays,
                        scale: scale,
                        onUserChange: { haptics.light() }
                    )
                    .padding(.top, 20 * scale)
                    .rise(intro.isIn, by: 12, delay: 0.52)
                    Spacer(minLength: 10)
                        .layoutPriority(-2)
                    footer(store: store)
                        .rise(intro.isIn, by: 16, delay: 0.7)
                }
                // iPad 竖屏这类很高的屏幕上不拉满整个高度，免得 A 和价格之间空出一大片，整体在顶栏下方居中；
                // iPhone 的内容区都比这矮，不受影响
                .frame(maxHeight: Self.maxContentHeight)
                .frame(maxHeight: .infinity)
            }
            // 这一页不滚动，随动态字体放大的文字封顶，免得大字号把关闭按钮和底部链接挤出屏幕
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(maxWidth: 620)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    /// 顶栏以下内容的最大高度，比最高的 iPhone 内容区略高。
    private static let maxContentHeight: CGFloat = 880

    /// 顶栏：左边关闭，右边兑换码和恢复购买。
    private func topBar(store: MembershipStore) -> some View {
        HStack(spacing: 18) {
            Button {
                dismiss()
            } label: {
                Label(text("common.close"), systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MembershipInk.secondary)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(MembershipInk.label.opacity(0.09)))
            }
            .accessibilityIdentifier("membership-close")
            Spacer(minLength: 0)
            // 会员也留着：「随时可兑」的码可以给现有会员免下一期
            Button(text("offerCode.action")) {
                isRedeemingCode = true
            }
            .font(.subheadline)
            .foregroundStyle(MembershipInk.secondary)
            .accessibilityIdentifier("membership-redeem-code")
            // 登录与否都能恢复购买：会员跟着 Apple 账号，不登录也能解锁本机的会员功能
            Button(text("ai.store.restore")) {
                Task { await store.restore() }
            }
            .font(.subheadline)
            .foregroundStyle(MembershipInk.secondary)
            .disabled(store.isRestoring)
            .accessibilityIdentifier("membership-restore")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    /// 正中的 A：一圈缓缓呼吸的微光，脚下一抹影子，A 按笔顺写出来（左撇、右捺、红勾）。
    private func hero(scale: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            Circle()
                .fill(
                    EllipticalGradient(
                        stops: [
                            .init(color: MembershipInk.label.opacity(0.13), location: 0),
                            .init(color: MembershipInk.label.opacity(0), location: 0.62),
                        ],
                        center: .center,
                        endRadiusFraction: 0.5
                    )
                )
                .frame(width: 230 * scale, height: 230 * scale)
                .scaleEffect(intro.isGlowing ? 1.06 : 0.9)
                .opacity(intro.isGlowing ? 1 : 0.6)
                .animation(
                    intro.isGlowing && !reduceMotion ? .easeInOut(duration: 2.6).repeatForever(autoreverses: true) : .default,
                    value: intro.isGlowing
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Ellipse()
                .fill(
                    EllipticalGradient(
                        stops: [
                            .init(color: MembershipInk.label.opacity(0.22), location: 0),
                            .init(color: MembershipInk.label.opacity(0), location: 0.7),
                        ],
                        center: .center,
                        endRadiusFraction: 0.5
                    )
                )
                .frame(width: 120 * scale, height: 14 * scale)
                .padding(.bottom, 8 * scale)
            MembershipMark(
                leftProgress: intro.leftStroke,
                rightProgress: intro.rightStroke,
                tickProgress: intro.tick,
                ink: MembershipInk.label
            )
            .frame(maxWidth: 116 * scale, maxHeight: 139 * scale)
            .padding(.vertical, 20 * scale)
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 196 * scale)
        .padding(.top, 4)
        .accessibilityHidden(true)
    }

    /// 小字会员名和一句标题。
    private func titles(scale: CGFloat) -> some View {
        VStack(spacing: 6 * scale) {
            Text(text("membership.name"))
                .font(.system(size: 11.5 * scale))
                .tracking(5 * scale)
                // 字距加在每个字后面，左边补上同样宽度，看起来才居中
                .padding(.leading, 5 * scale)
                .foregroundStyle(MembershipInk.secondary)
                .rise(intro.isIn, by: 8, delay: 0.25)
            Text(text("membership.paywall.headline"))
                .font(.system(size: 30 * scale, weight: .semibold, design: .serif))
                .tracking(0.5)
                .foregroundStyle(MembershipInk.label)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .rise(intro.isIn, by: 10, delay: 0.33)
                .accessibilityAddTraits(.isHeader)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
    }

    // MARK: - 底部

    /// 固定在底部：会员显示到期日和管理订阅，非会员显示两档价格和开通按钮（不登录也能开通）。
    /// 用着送的会员时没有订阅，也显示价格和开通按钮；价格没查到时只写到期日。
    private func footer(store: MembershipStore) -> some View {
        /// 用着送的会员，而且有档位可买
        let isBuyableGift = store.membership?.isGift == true && !store.offers.isEmpty
        return VStack(spacing: 12) {
            if let membership = store.membership, !isBuyableGift {
                memberFooter(membership, store: store)
            } else if store.offers.isEmpty {
                if store.isLoading {
                    ProgressView()
                        .tint(MembershipInk.label)
                        .frame(height: 96)
                } else {
                    VStack(spacing: 8) {
                        Text(text("membership.unavailable"))
                            .font(.footnote)
                            .foregroundStyle(MembershipInk.secondary)
                        Button(text("common.retry")) {
                            Task { await store.refresh() }
                        }
                        .buttonStyle(.plain)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(MembershipInk.label)
                    }
                    .frame(height: 96)
                }
            } else {
                purchaseFooter(store: store)
            }
            finePrint(showsRenewalTerms: !store.isMember || isBuyableGift)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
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
            // 选中那一档头上的小签压在框线上，留出位置
            .padding(.top, 12)
            if let selected {
                Button {
                    haptics.press()
                    Task { await store.purchase(selected) }
                } label: {
                    ZStack {
                        if store.purchasingProductID != nil {
                            ProgressView().tint(MembershipInk.onLabel)
                        } else {
                            Text(buyTitle(selected))
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(MembershipInk.onLabel)
                                .contentTransition(.numericText())
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Capsule().fill(MembershipInk.label))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(store.purchasingProductID != nil)
                .animation(.easeOut(duration: 0.25), value: selected.id)
                .accessibilityIdentifier("membership-buy")
            }
            if !authStore.isAuthenticated {
                quietNote(text("membership.guest.join_note"))
            } else if let membership = store.membership, membership.isGift, let expiresAt = membership.expiresAt {
                quietNote(String(format: text("membership.gift.join_note_format"), locale: locale, Self.dateText(expiresAt, locale: locale)))
            }
        }
    }

    /// 底部的一句小字说明（点数发到哪里），不是错误，不用醒目的颜色。
    private func quietNote(_ note: String) -> some View {
        Text(note)
            .font(.footnote)
            .foregroundStyle(MembershipInk.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// 一档价格：周期、首期价（或标价）、之后的续费价；选中时边框加粗、右上角写出红勾，头上压一枚小签（新人专享、限时特惠）。
    /// 没选中的一档整体淡一些。
    private func planTile(_ offer: MembershipStore.PlanOffer, isSelected: Bool) -> some View {
        let isYearly = offer.plan.period == .year
        let hasOffer = offer.winBackOffer != nil || offer.activeIntroOffer != nil
        let seed: UInt64 = isYearly ? 71 : 72
        return Button {
            guard !isSelected else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                selectedPlanID = offer.id
            }
            haptics.light()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(text(isYearly ? "membership.plan.year" : "membership.plan.month"))
                    .font(.system(size: 14.5, weight: .semibold))
                    .lineLimit(1)
                    // 右上角留给选中时写出的红勾
                    .padding(.trailing, 24)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(Self.chargePrice(offer))
                        .font(.system(size: 26, design: .serif))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    Text(periodLabel(offer, isYearly: isYearly))
                        .font(.system(size: 12.5))
                        .foregroundStyle(MembershipInk.secondary)
                }
                .padding(.top, 3)
                Text(renewalLine(offer, isYearly: isYearly, hasIntro: hasOffer))
                    .font(.system(size: 12.5))
                    .foregroundStyle(MembershipInk.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(MembershipInk.label)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .background {
                HandDrawnBox(cornerRadius: 16, seed: seed)
                    .fill(MembershipInk.label.opacity(isSelected ? 0.06 : 0))
                HandDrawnBox(cornerRadius: 16, seed: seed)
                    .stroke(
                        MembershipInk.label.opacity(isSelected ? 0.95 : 0.4),
                        style: StrokeStyle(lineWidth: isSelected ? 1.8 : 1.1, lineCap: .round, lineJoin: .round)
                    )
            }
            .overlay(alignment: .topTrailing) {
                HandDrawnTick(progress: isSelected ? 1 : 0)
                    .frame(width: 24, height: 15)
                    .padding(.top, 13)
                    .padding(.trailing, 10)
                    .animation(isSelected ? .easeOut(duration: 0.38) : nil, value: isSelected)
            }
            .overlay(alignment: .topLeading) {
                if let tagKey = tagKey(offer) {
                    Text(text(tagKey))
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1)
                        .lineLimit(1)
                        .foregroundStyle(MembershipInk.onLabel)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(MembershipInk.label))
                        .padding(.leading, 12)
                        .offset(y: isSelected ? -12 : -8)
                        .opacity(isSelected ? 1 : 0)
                }
            }
            .opacity(isSelected ? 1 : 0.62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(isYearly ? "membership-plan-year" : "membership-plan-month")
    }

    /// 会员的底部：到期日、是否自动续费、管理订阅；点数不发到当前账号时（未登录、绑定在另一个账号）加一句说明，
    /// 有送的会员先存着时写还存着几天。
    ///
    /// 有挽留优惠时（设计稿 `docs/prototypes/2026-12-20-retention-offers.html`）：关了自动续费的，到期日那行变小变淡，
    /// 下面一张「留下来」的手绘框，「管理订阅」退成一行字，免得两个大按钮抢；月付满 3 个月的，到期日下面多一行「换成年卡」。
    private func memberFooter(_ membership: MembershipStore.Membership, store: MembershipStore) -> some View {
        let retention = store.retention
        let keepCard = Self.keepCard(retention)
        let switchRow = Self.switchRow(retention)
        let isPurchasing = store.purchasingProductID != nil
        // 有「留下来」那张卡时到期日那行变小变淡
        let untilFont: Font = keepCard == nil ? .subheadline : .footnote
        let untilColor: Color = keepCard == nil ? MembershipInk.label : MembershipInk.secondary
        // 刚用优惠打开了自动续费，续期信息可能还没更新，先按办好的写
        let renews = membership.willAutoRenew != false || keepCard?.isDone == true
        let untilKey = renews ? "membership.member.renews_format" : "membership.member.ends_format"
        return VStack(spacing: 10) {
            if let expiresAt = membership.expiresAt {
                Text(String(format: text(untilKey), locale: locale, Self.dateText(expiresAt, locale: locale)))
                    .font(untilFont)
                    .foregroundStyle(untilColor)
                    .multilineTextAlignment(.center)
            }
            if let note = Self.pointsRecipientNote(membership.pointsRecipient, monthlyPoints: store.monthlyPoints, locale: locale) {
                quietNote(note)
            }
            if membership.savedGiftDays > 0 {
                quietNote(String(format: text("membership.member.savedGift_format"), locale: locale, membership.savedGiftDays))
            }
            if let keepCard {
                MembershipKeepCard(
                    offer: keepCard.offer,
                    isDone: keepCard.isDone,
                    isPurchasing: isPurchasing,
                    animatesTick: writesRetentionTick,
                    onKeep: { redeem(keepCard.offer, store: store) }
                )
            }
            if let switchRow {
                MembershipSwitchRow(
                    offer: switchRow.offer,
                    isDone: switchRow.isDone,
                    confirmsOffer: switchRow.confirmsOffer,
                    isPurchasing: isPurchasing,
                    animatesTick: writesRetentionTick,
                    onTap: {
                        haptics.light()
                        switchConfirmOffer = switchRow.offer
                    }
                )
            }
            if membership.isGift {
                // 送的会员没有订阅可管理
                EmptyView()
            } else if keepCard == nil {
                Button {
                    isManagingSubscriptions = true
                } label: {
                    Text(text("ai.store.manageSubscriptions"))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(MembershipInk.label)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .overlay(Capsule().strokeBorder(MembershipInk.label.opacity(0.85), lineWidth: 1.5))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("membership-manage")
            } else {
                Button(text("ai.store.manageSubscriptions")) {
                    isManagingSubscriptions = true
                }
                .buttonStyle(.plain)
                .font(.system(size: 15))
                .foregroundStyle(MembershipInk.secondary)
                .frame(minHeight: 32)
                .accessibilityIdentifier("membership-manage")
            }
        }
    }

    /// 「留下来」那张卡要显示的优惠和是否已经办好；不是触点一时为 nil。
    ///
    /// - Parameter retention: 要显示的挽留优惠。
    /// - Returns: 优惠和是否办好。
    private static func keepCard(_ retention: MembershipStore.Retention?) -> (offer: MembershipStore.RetentionOffer, isDone: Bool)? {
        switch retention {
        case let .keep(offer)?:
            return (offer, false)
        case let .kept(offer)?:
            return (offer, true)
        default:
            return nil
        }
    }

    /// 「换成年卡」那一行要显示的优惠、是否已经换好、是否确定续费带着这个优惠；不是触点二时为 nil。
    ///
    /// - Parameter retention: 要显示的挽留优惠。
    /// - Returns: 优惠和状态。
    private static func switchRow(
        _ retention: MembershipStore.Retention?
    ) -> (offer: MembershipStore.RetentionOffer, isDone: Bool, confirmsOffer: Bool)? {
        switch retention {
        case let .switchToYearly(offer)?:
            return (offer, false, false)
        case let .switchedToYearly(offer, confirmsOffer)?:
            return (offer, true, confirmsOffer)
        default:
            return nil
        }
    }

    /// 「换成年卡」确认弹层里点了确认：先收起弹层（App Store 的确认和失败提示不叠在弹层上），再发起购买。
    ///
    /// - Parameter offer: 年付的挽留优惠。
    private func confirmSwitch(_ offer: MembershipStore.RetentionOffer) {
        switchConfirmOffer = nil
        guard let store else { return }
        redeem(offer, store: store)
    }

    /// 用挽留优惠续费：要签名、走 App Store 确认；办好后原地写红勾，没办成弹「没有扣款」的提示。
    ///
    /// - Parameters:
    ///   - offer: 挽留优惠。
    ///   - store: 会员状态。
    private func redeem(_ offer: MembershipStore.RetentionOffer, store: MembershipStore) {
        haptics.press()
        // 在办好的那一刻之前打开，办好的一行出现时红勾才会落笔写出来
        writesRetentionTick = true
        Task {
            if await store.purchaseRetentionOffer(offer) {
                AppHaptics.play(.success)
            } else if store.notice == .retentionFailed {
                AppHaptics.play(.error)
            }
        }
    }

    /// 小字：自动续费说明；全部权益、使用条款、隐私政策。
    ///
    /// - Parameter showsRenewalTerms: 是否写自动续费说明；页面上有开通按钮时必须写。
    private func finePrint(showsRenewalTerms: Bool) -> some View {
        VStack(spacing: 5) {
            if showsRenewalTerms {
                Text(text("membership.fine"))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button(text("membership.paywall.all_perks")) {
                    isShowingAllPerks = true
                }
                .accessibilityIdentifier("membership-all-perks")
                ForEach([LegalDocument.terms, .privacy]) { document in
                    Text(verbatim: "·")
                        .accessibilityHidden(true)
                    Button(text(document.titleLocalizationKey)) {
                        legalDocument = document
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: 12))
        .foregroundStyle(MembershipInk.secondary)
        .multilineTextAlignment(.center)
    }

    // MARK: - 文案

    /// 档位标签：有回归优惠时「欢迎回来」，有新人首期优惠资格时「新人专享」，后端打了限时特惠时「限时特惠」，都没有时不显示。
    private func tagKey(_ offer: MembershipStore.PlanOffer) -> String? {
        if offer.winBackOffer != nil { return "membership.tag.winback" }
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

    /// 价格后面的周期说明：回归优惠写它覆盖多久（「首 3 个月」「首年」），否则按首期优惠和周期写。
    private func periodLabel(_ offer: MembershipStore.PlanOffer, isYearly: Bool) -> String {
        guard let winBack = offer.winBackOffer else {
            return text(periodLabelKey(isYearly: isYearly, isIntro: offer.activeIntroOffer != nil))
        }
        return Self.offerSpanLabel(winBack, locale: locale)
    }

    /// 一个优惠（回归优惠、挽留优惠）覆盖多久：「首年」「首月」「首 3 个月」「首 14 天」。
    ///
    /// - Parameters:
    ///   - offer: 优惠。
    ///   - locale: 当前语言。
    /// - Returns: 文案。
    static func offerSpanLabel(_ offer: AIStoreSubscriptionOffer, locale: Locale) -> String {
        let covered = Self.span(of: offer)
        let text = { (key: String) in AccountLocalization.string(key, locale: locale) }
        switch (covered.unit, covered.count) {
        case (.year, 1): return text("membership.plan.intro.year")
        case (.month, 1): return text("membership.plan.intro.month")
        case (.year, _): return String(format: text("membership.plan.winback.years_format"), locale: locale, "\(covered.count)")
        case (.month, _): return String(format: text("membership.plan.winback.months_format"), locale: locale, "\(covered.count)")
        default: return String(format: text("membership.plan.winback.days_format"), locale: locale, "\(covered.count)")
        }
    }

    /// 价格下面一行：有首期优惠或回归优惠时写之后的续费价，否则写自动续费周期。
    private func renewalLine(_ offer: MembershipStore.PlanOffer, isYearly: Bool, hasIntro: Bool) -> String {
        if hasIntro {
            let key = isYearly ? "membership.plan.then.year_format" : "membership.plan.then.month_format"
            return String(format: text(key), locale: locale, offer.product.displayPrice)
        }
        return text(isYearly ? "membership.plan.renews.year" : "membership.plan.renews.month")
    }

    /// 开通按钮的文案：写清这次实际扣多少钱、开通多久。回归优惠一次付清几个月时写「支付 ¥18 开通 3 个月」。
    private func buyTitle(_ offer: MembershipStore.PlanOffer) -> String {
        let price = Self.chargePrice(offer)
        if let winBack = offer.winBackOffer {
            let span = Self.span(of: winBack)
            switch (span.unit, span.count) {
            case (.year, 1): return String(format: text("membership.buy.year_format"), locale: locale, price)
            case (.month, 1): return String(format: text("membership.buy.month_format"), locale: locale, price)
            case (.year, _): return String(format: text("membership.buy.years_format"), locale: locale, price, "\(span.count)")
            case (.month, _): return String(format: text("membership.buy.months_format"), locale: locale, price, "\(span.count)")
            default: return String(format: text("membership.buy.days_format"), locale: locale, price, "\(span.count)")
            }
        }
        let key = offer.plan.period == .year ? "membership.buy.year_format" : "membership.buy.month_format"
        return String(format: text(key), locale: locale, price)
    }

    /// 这一档这次实际扣的钱：回归优惠价、新人首期价，都没有时为标价。
    ///
    /// - Parameter offer: 一档会员。
    /// - Returns: 当地价格文本。
    static func chargePrice(_ offer: MembershipStore.PlanOffer) -> String {
        offer.winBackOffer?.displayPrice ?? offer.activeIntroOffer?.displayPrice ?? offer.product.displayPrice
    }

    /// 回归优惠一共覆盖多久，只用年、月、天三种单位说（周折成天）。
    ///
    /// - Parameter offer: 回归优惠。
    /// - Returns: 单位和数量，例如 (.month, 3)。
    static func span(of offer: AIStoreSubscriptionOffer) -> (unit: AIStoreProduct.PeriodUnit, count: Int) {
        let total = offer.totalDuration
        switch total.unit {
        case .week: return (.day, total.value * 7)
        default: return (total.unit, total.value)
        }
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

    /// 挽留优惠里的日子：只写月和日，跟着当前语言。
    ///
    /// - Parameters:
    ///   - date: 日子。
    ///   - locale: 当前语言。
    /// - Returns: 例如「12月28日」「Dec 28」。
    static func shortDateText(_ date: Date, locale: Locale) -> String {
        date.formatted(Date.FormatStyle().month(.abbreviated).day().locale(locale))
    }

    // MARK: - 收尾

    /// 开通仪式点了「收下」：直接盖在页面上时舞台淡出、露出底下的页面再收起；从功能演示里打开时交给演示一起收。
    private func acceptWelcome() {
        haptics.press()
        switch exit {
        case let .fade(close)?:
            withAnimation(.easeIn(duration: 0.42)) { isLeaving = true }
            Task {
                try? await Task.sleep(for: .milliseconds(440))
                close()
            }
        case let .handOff(close)?:
            close()
        case nil:
            dismiss()
        }
    }

    // MARK: - 进场动画

    /// 进场：暗纹淡入，小字和标题、轮播、底部依次浮上来；同时按笔顺写 A（左撇、右捺、红勾），写字时手里有很淡的笔触，
    /// 红勾落定清脆一下，然后 A 周围的微光开始呼吸、轮播开始自动换。
    /// 打开「减弱动态效果」时直接显示最终状态。
    private func playIntro() async {
        guard !intro.hasPlayed else { return }
        intro.hasPlayed = true
        if reduceMotion {
            intro.finish()
            return
        }
        intro.showsMonogram = true
        intro.isIn = true
        guard await pause(250) else { return }
        withAnimation(.timingCurve(0.55, 0, 0.25, 1, duration: 0.48)) { intro.leftStroke = 1 }
        haptics.pen(duration: 0.42)
        guard await pause(440) else { return }
        withAnimation(.timingCurve(0.55, 0, 0.25, 1, duration: 0.5)) { intro.rightStroke = 1 }
        haptics.pen(duration: 0.44)
        guard await pause(440) else { return }
        withAnimation(.timingCurve(0.55, 0, 0.25, 1, duration: 0.38)) { intro.tick = 1 }
        guard await pause(330) else { return }
        haptics.settle()
        intro.isGlowing = true
        guard await pause(900) else { return }
        intro.autoplays = true
    }

    /// 等一段时间；页面关掉（任务取消）时返回 false，后面的步骤不再执行。
    private func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled
    }
}

/// 会员页进场动画的状态。
struct MembershipPaywallIntro: Equatable {
    /// 是否已经播放过（页面内只播一次）。
    var hasPlayed = false

    /// A 暗纹是否淡入。
    var showsMonogram = false

    /// 小字、标题、轮播和底部是否浮上来。
    var isIn = false

    /// A 左边一撇的进度。
    var leftStroke: CGFloat = 0

    /// A 右边一捺的进度。
    var rightStroke: CGFloat = 0

    /// 红勾的进度。
    var tick: CGFloat = 0

    /// A 周围的微光是否开始呼吸。
    var isGlowing = false

    /// 轮播是否开始自动换。
    var autoplays = false

    /// 直接跳到最终状态（减弱动态效果时不自动换轮播）。
    mutating func finish() {
        showsMonogram = true
        isIn = true
        leftStroke = 1
        rightStroke = 1
        tick = 1
        isGlowing = true
    }
}

/// 进场时从下面浮上来：带一点延迟依次出现；打开「减弱动态效果」时不动。
private struct MembershipRise: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 是否已经浮上来。
    let isIn: Bool

    /// 从多低的地方浮上来。
    let distance: CGFloat

    /// 延迟（秒）。
    let delay: Double

    func body(content: Content) -> some View {
        content
            .opacity(isIn ? 1 : 0)
            .offset(y: isIn ? 0 : distance)
            .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.86).delay(delay), value: isIn)
    }
}

private extension View {
    /// 进场时从下面浮上来。
    ///
    /// - Parameters:
    ///   - isIn: 是否已经浮上来。
    ///   - distance: 从多低的地方浮上来。
    ///   - delay: 延迟（秒）。
    func rise(_ isIn: Bool, by distance: CGFloat, delay: Double) -> some View {
        modifier(MembershipRise(isIn: isIn, distance: distance, delay: delay))
    }
}

/// 全部权益：按组列出已经上线的会员权益，一组一个手绘框，每行右边一个红勾。从会员页底部「全部权益」打开。
private struct MembershipPerksSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    /// 每月送的点数。
    let monthlyPoints: Int

    /// 是否已登录：每月点数的说明在未登录时换一句。
    let isSignedIn: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(MembershipPerk.groups(monthlyPoints: monthlyPoints)) { group in
                        ProfileSettingsSection(group.titleKey) {
                            ForEach(Array(group.perks.enumerated()), id: \.element.id) { index, perk in
                                if index > 0 {
                                    ProfileSettingsRowDivider()
                                }
                                row(perk)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .paperPage()
            .navigationTitle(text("membership.paywall.all_perks"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close"), systemImage: "xmark") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    /// 一行权益：图标、名称、说明，右边一个红勾。
    private func row(_ perk: MembershipPerk) -> some View {
        HStack(spacing: 14) {
            // 图标大小和宽度与「我的」页设置行一致，行间细线才能对齐到名称
            Image(systemName: perk.symbol)
                .font(.system(size: 21, weight: .regular))
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(perk.title(locale: locale))
                    .font(.body.weight(.medium))
                Text(text(isSignedIn ? perk.detailKey : (perk.signedOutDetailKey ?? perk.detailKey)))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HandDrawnTick()
                .frame(width: 22, height: 14)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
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
            Group(titleKey: "membership.group.record", perks: [
                MembershipPerk(id: "screenshot", symbol: "viewfinder", titleKey: "membership.perk.screenshot.title", detailKey: "membership.perk.screenshot.detail", titleNumber: nil),
                MembershipPerk(
                    id: "points",
                    symbol: "sparkles",
                    titleKey: "membership.perk.points.title",
                    detailKey: "membership.perk.points.detail",
                    titleNumber: monthlyPoints,
                    signedOutDetailKey: "membership.perk.points.detail.signedOut"
                ),
                MembershipPerk(id: "deepSeek", symbol: "water.waves", titleKey: "membership.perk.deepSeek.title", detailKey: "membership.perk.deepSeek.detail", titleNumber: nil),
            ]),
            Group(titleKey: "membership.group.insight", perks: [
                MembershipPerk(id: "breakdown", symbol: "chart.pie", titleKey: "membership.perk.breakdown.title", detailKey: "membership.perk.breakdown.detail", titleNumber: nil),
                MembershipPerk(id: "analysis", symbol: "chart.line.uptrend.xyaxis", titleKey: "membership.perk.analysis.title", detailKey: "membership.perk.analysis.detail", titleNumber: nil),
                MembershipPerk(id: "yearReport", symbol: "doc.text.magnifyingglass", titleKey: "membership.perk.yearReport.title", detailKey: "membership.perk.yearReport.detail", titleNumber: nil),
            ]),
            Group(titleKey: "membership.group.manage", perks: [
                MembershipPerk(id: "categoryBudgets", symbol: "gauge.with.needle", titleKey: "membership.perk.categoryBudgets.title", detailKey: "membership.perk.categoryBudgets.detail", titleNumber: nil),
                MembershipPerk(id: "subscriptions", symbol: "creditcard", titleKey: "membership.perk.subscriptions.title", detailKey: "membership.perk.subscriptions.detail", titleNumber: nil),
                MembershipPerk(id: "recurring", symbol: "arrow.triangle.2.circlepath", titleKey: "membership.perk.recurring.title", detailKey: "membership.perk.recurring.detail", titleNumber: nil),
                MembershipPerk(id: "smallLedgers", symbol: "books.vertical", titleKey: "membership.perk.smallLedgers.title", detailKey: "membership.perk.smallLedgers.detail", titleNumber: nil),
                MembershipPerk(id: "foreignCurrency", symbol: "globe", titleKey: "membership.perk.foreignCurrency.title", detailKey: "membership.perk.foreignCurrency.detail", titleNumber: nil),
                MembershipPerk(id: "excelExport", symbol: "tablecells", titleKey: "membership.perk.excelExport.title", detailKey: "membership.perk.excelExport.detail", titleNumber: nil),
            ]),
        ]
    }
}
