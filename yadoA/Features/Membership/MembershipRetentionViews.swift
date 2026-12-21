import SwiftUI

// 挽留优惠（给现有会员的 App Store 促销优惠）的界面，设计稿见 `docs/prototypes/2026-12-20-retention-offers.html`：
// - 触点一：关了自动续费的会员，会员页底部一张手绘框「留下来」，到期前 7 天首页顶上再提示一次。
// - 触点二：月付满 3 个月、仍自动续费的会员，会员页底部一行「换成年卡」，点开先确认再买。
// 价格一律取 StoreKit 的，只写优惠价和之后的续费价，不写原价、不放划线价；每处都写清楚从什么时候开始、现在不扣钱。

/// 挽留优惠的文案：会员页、确认弹层和首页小卡共用。
enum MembershipRetentionCopy {
    /// 「留下来」的一句：留下来，下一年 ¥68 / 留下来，接下来 3 个月 ¥18。
    ///
    /// - Parameters:
    ///   - offer: 挽留优惠。
    ///   - locale: 当前语言。
    /// - Returns: 文案。
    static func keepHeadline(_ offer: MembershipStore.RetentionOffer, locale: Locale) -> String {
        let price = offer.offer.displayPrice
        let span = MembershipSheet.span(of: offer.offer)
        switch (span.unit, span.count) {
        case (.year, 1): return format("membership.retention.keep.year_format", locale: locale, price)
        case (.month, 1): return format("membership.retention.keep.month_format", locale: locale, price)
        case (.year, _): return format("membership.retention.keep.years_format", locale: locale, price, "\(span.count)")
        case (.month, _): return format("membership.retention.keep.months_format", locale: locale, price, "\(span.count)")
        default: return format("membership.retention.keep.days_format", locale: locale, price, "\(span.count)")
        }
    }

    /// 「留下来」下面的小字：从下次续费开始，现在不扣钱 · 之后每年 ¥128。
    ///
    /// - Parameters:
    ///   - offer: 挽留优惠。
    ///   - locale: 当前语言。
    /// - Returns: 文案。
    static func keepNote(_ offer: MembershipStore.RetentionOffer, locale: Locale) -> String {
        [string("membership.retention.keep.note", locale: locale), thenLine(offer, locale: locale)].joined(separator: "  ·  ")
    }

    /// 打开了自动续费以后的小字：1月8日续费 · 这一年 ¥68；不知道哪天续费时只写价格。
    ///
    /// - Parameters:
    ///   - offer: 挽留优惠。
    ///   - locale: 当前语言。
    /// - Returns: 文案。
    static func keptDetail(_ offer: MembershipStore.RetentionOffer, locale: Locale) -> String {
        let price = spanPrice(offer.offer, locale: locale)
        guard let startsAt = offer.startsAt else { return price }
        return format("membership.retention.kept.detail_format", locale: locale, MembershipSheet.shortDateText(startsAt, locale: locale), price)
    }

    /// 「换成年卡」一行里的价格：第一年 ¥68；优惠不是一年时写「首 2 年 ¥X」这样。
    ///
    /// - Parameters:
    ///   - offer: 挽留优惠。
    ///   - locale: 当前语言。
    /// - Returns: 文案。
    static func switchRowPrice(_ offer: MembershipStore.RetentionOffer, locale: Locale) -> String {
        let span = MembershipSheet.span(of: offer.offer)
        if span.unit == .year, span.count == 1 {
            return format("membership.retention.switch.first_year_format", locale: locale, offer.offer.displayPrice)
        }
        return firstSpanPrice(offer.offer, locale: locale)
    }

    /// 确认弹层的主句：下次续费起改为年卡，首年 ¥68，之后每年 ¥128。
    ///
    /// - Parameters:
    ///   - offer: 挽留优惠。
    ///   - locale: 当前语言。
    /// - Returns: 文案。
    static func switchSummary(_ offer: MembershipStore.RetentionOffer, locale: Locale) -> String {
        format(
            "membership.retention.switch.summary_format",
            locale: locale,
            firstSpanPrice(offer.offer, locale: locale),
            offer.product.displayPrice
        )
    }

    /// 确认弹层的小字：现在不扣钱。月卡照常用到 12月28日，那天起按年卡续费。
    ///
    /// - Parameters:
    ///   - offer: 挽留优惠。
    ///   - locale: 当前语言。
    /// - Returns: 文案。
    static func switchNote(_ offer: MembershipStore.RetentionOffer, locale: Locale) -> String {
        format("membership.retention.switch.note_format", locale: locale, startText(offer, locale: locale))
    }

    /// 换好以后那一行：12月28日起换成年卡，首年 ¥68；不确定续费带着优惠时不写价格。
    ///
    /// - Parameters:
    ///   - offer: 挽留优惠。
    ///   - confirmsOffer: 是否确定下次续费带着这个优惠。
    ///   - locale: 当前语言。
    /// - Returns: 文案。
    static func switchedLine(_ offer: MembershipStore.RetentionOffer, confirmsOffer: Bool, locale: Locale) -> String {
        let start = startText(offer, locale: locale)
        guard confirmsOffer else {
            return format("membership.retention.switched_format", locale: locale, start)
        }
        return format("membership.retention.switched.price_format", locale: locale, start, firstSpanPrice(offer.offer, locale: locale))
    }

    /// 首页小卡的标题：会员 1月8日 到期。
    ///
    /// - Parameters:
    ///   - offer: 挽留优惠。
    ///   - locale: 当前语言。
    /// - Returns: 文案；不知道到期日时为 nil（首页小卡本来也只在知道到期日时出现）。
    static func bannerTitle(_ offer: MembershipStore.RetentionOffer, locale: Locale) -> String? {
        offer.startsAt.map {
            format("membership.retention.banner.title_format", locale: locale, MembershipSheet.shortDateText($0, locale: locale))
        }
    }

    /// 优惠覆盖的时长加价格，写在「首年 ¥68」「首 3 个月 ¥18」这种地方。
    ///
    /// - Parameters:
    ///   - offer: 优惠。
    ///   - locale: 当前语言。
    /// - Returns: 文案。
    static func firstSpanPrice(_ offer: AIStoreSubscriptionOffer, locale: Locale) -> String {
        "\(MembershipSheet.offerSpanLabel(offer, locale: locale)) \(offer.displayPrice)"
    }

    /// 办好以后写的「这一年 ¥68」「3 个月 ¥18」。
    ///
    /// - Parameters:
    ///   - offer: 优惠。
    ///   - locale: 当前语言。
    /// - Returns: 文案。
    private static func spanPrice(_ offer: AIStoreSubscriptionOffer, locale: Locale) -> String {
        let span = MembershipSheet.span(of: offer)
        switch (span.unit, span.count) {
        case (.year, 1): return format("membership.retention.price.year_format", locale: locale, offer.displayPrice)
        case (.month, 1): return format("membership.retention.price.month_format", locale: locale, offer.displayPrice)
        case (.year, _): return format("membership.retention.price.years_format", locale: locale, offer.displayPrice, "\(span.count)")
        case (.month, _): return format("membership.retention.price.months_format", locale: locale, offer.displayPrice, "\(span.count)")
        default: return format("membership.retention.price.days_format", locale: locale, offer.displayPrice, "\(span.count)")
        }
    }

    /// 之后的续费价：之后每年 ¥128 / 之后每月 ¥18。
    private static func thenLine(_ offer: MembershipStore.RetentionOffer, locale: Locale) -> String {
        let key = offer.period == .year ? "membership.plan.then.year_format" : "membership.plan.then.month_format"
        return format(key, locale: locale, offer.product.displayPrice)
    }

    /// 生效那天：12月28日；不知道时写「下次续费」。
    private static func startText(_ offer: MembershipStore.RetentionOffer, locale: Locale) -> String {
        guard let startsAt = offer.startsAt else { return string("membership.retention.next_renewal", locale: locale) }
        return MembershipSheet.shortDateText(startsAt, locale: locale)
    }

    /// 一段文字里的价格换成衬线字，像账本上写下的数目（设计稿里「¥68」用衬线、不加粗）。
    ///
    /// - Parameters:
    ///   - text: 整段文字。
    ///   - price: 要换字体的价格。
    ///   - font: 价格用的字体。
    /// - Returns: 带格式的文字；找不到价格时原样返回。
    static func priceStyled(_ text: String, price: String, font: Font) -> AttributedString {
        var attributed = AttributedString(text)
        if let range = attributed.range(of: price) {
            attributed[range].font = font
        }
        return attributed
    }

    /// 按语言取文案。
    private static func string(_ key: String, locale: Locale) -> String {
        AccountLocalization.string(key, locale: locale)
    }

    /// 按语言取文案并填参数。
    private static func format(_ key: String, locale: Locale, _ arguments: CVarArg...) -> String {
        String(format: string(key, locale: locale), locale: locale, arguments: arguments)
    }
}

// MARK: - 触点一：留下来

/// 会员页底部「留下来」的手绘框（触点一）：一句「留下来，下一年 ¥68」、一行小字和「继续续费」；办好后原地换成红勾和「已打开自动续费」。
struct MembershipKeepCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 挽留优惠。
    let offer: MembershipStore.RetentionOffer

    /// 是否已经办好（打开了自动续费）。
    let isDone: Bool

    /// 是否正在要签名、等 App Store 确认。
    let isPurchasing: Bool

    /// 办好的那一下要不要写出红勾（刚点完时写，之前就办好的直接显示）。
    let animatesTick: Bool

    /// 点「继续续费」。
    let onKeep: () -> Void

    /// 红勾写到哪儿了。
    @State private var tickProgress: CGFloat = 0

    var body: some View {
        let seed: UInt64 = offer.period == .year ? 81 : 82
        // 办好的一行从下方 4pt 浮上来；减弱动态效果时只淡入
        let doneLift: CGFloat = reduceMotion ? 0 : 4
        VStack(alignment: .leading, spacing: 0) {
            if isDone {
                doneRow
                    .transition(.opacity.combined(with: .offset(y: doneLift)))
            } else {
                offerContent
                    .transition(.opacity)
            }
        }
        .foregroundStyle(MembershipInk.label)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background {
            HandDrawnBox(cornerRadius: 18, seed: seed)
                .fill(MembershipInk.label.opacity(0.035))
            HandDrawnBox(cornerRadius: 18, seed: seed)
                .stroke(
                    MembershipInk.label.opacity(0.55),
                    style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
                )
        }
        .animation(.easeOut(duration: 0.26), value: isDone)
    }

    /// 还没办：一句、小字和按钮。
    private var offerContent: some View {
        let headline = MembershipRetentionCopy.keepHeadline(offer, locale: locale)
        return VStack(alignment: .leading, spacing: 0) {
            Text(MembershipRetentionCopy.priceStyled(headline, price: offer.offer.displayPrice, font: .system(size: 21, weight: .regular, design: .serif)))
                .font(.system(size: 21, weight: .semibold))
                .tracking(0.3)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
            Text(MembershipRetentionCopy.keepNote(offer, locale: locale))
                .font(.system(size: 12.5))
                .foregroundStyle(MembershipInk.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
            Button(action: onKeep) {
                ZStack {
                    if isPurchasing {
                        ProgressView().tint(MembershipInk.onLabel)
                    } else {
                        Text(AccountLocalization.string("membership.retention.keep.action", locale: locale))
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(MembershipInk.onLabel)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(Capsule().fill(MembershipInk.label))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isPurchasing)
            .padding(.top, 14)
            .accessibilityIdentifier("membership-retention-keep")
        }
    }

    /// 办好了：红勾、「已打开自动续费」和哪天续费、多少钱。
    private var doneRow: some View {
        HStack(spacing: 10) {
            HandDrawnTick(progress: tickProgress)
                .frame(width: 26, height: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(AccountLocalization.string("membership.retention.kept.title", locale: locale))
                    .font(.system(size: 16, weight: .semibold))
                Text(MembershipRetentionCopy.keptDetail(offer, locale: locale))
                    .font(.system(size: 12.5))
                    .foregroundStyle(MembershipInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .accessibilityElement(children: .combine)
        .onAppear { writeTick() }
    }

    /// 写出红勾：刚办好时落笔写出来，减弱动态效果或之前就办好时直接显示。
    private func writeTick() {
        guard animatesTick, !reduceMotion else {
            tickProgress = 1
            return
        }
        withAnimation(.timingCurve(0.55, 0, 0.25, 1, duration: 0.38).delay(0.12)) {
            tickProgress = 1
        }
    }
}

// MARK: - 触点二：换成年卡

/// 会员页底部「换成年卡 · 第一年 ¥68 ›」一行（触点二），底下一道淡淡的手绘线；换好后换成红勾和「12月28日起换成年卡，首年 ¥68」。
struct MembershipSwitchRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 挽留优惠（年付的促销优惠）。
    let offer: MembershipStore.RetentionOffer

    /// 换好了时为 true。
    let isDone: Bool

    /// 换好了时是否确定续费带着这个优惠（确定时才写首年价）。
    let confirmsOffer: Bool

    /// 是否正在要签名、等 App Store 确认。
    let isPurchasing: Bool

    /// 换好的那一下要不要写出红勾（刚换完时写，之前就换好的直接显示）。
    let animatesTick: Bool

    /// 点这一行（打开确认弹层）。
    let onTap: () -> Void

    /// 红勾写到哪儿了。
    @State private var tickProgress: CGFloat = 0

    var body: some View {
        ZStack {
            if isDone {
                doneLine
                    .transition(.opacity)
            } else {
                offerLine
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.24), value: isDone)
    }

    /// 还没换：「换成年卡 · 第一年 ¥68 ›」。
    private var offerLine: some View {
        let price = MembershipRetentionCopy.switchRowPrice(offer, locale: locale)
        return Button(action: onTap) {
            HStack(spacing: 6) {
                Text(AccountLocalization.string("membership.retention.switch.title", locale: locale))
                Text(verbatim: "·")
                    .foregroundStyle(MembershipInk.secondary)
                    .accessibilityHidden(true)
                Text(MembershipRetentionCopy.priceStyled(price, price: offer.offer.displayPrice, font: .system(size: 16, design: .serif)))
                ZStack {
                    if isPurchasing {
                        ProgressView()
                            .controlSize(.small)
                            .tint(MembershipInk.secondary)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(MembershipInk.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: 16)
            }
            .font(.system(size: 15))
            .foregroundStyle(MembershipInk.label)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.top, 6)
            .padding(.bottom, 8)
            .background(alignment: .bottom) {
                HandDrawnRule(seed: 97)
                    .stroke(MembershipInk.label.opacity(0.35), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    .frame(height: 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isPurchasing)
        .accessibilityIdentifier("membership-retention-switch")
    }

    /// 换好了：红勾和一句。
    private var doneLine: some View {
        HStack(spacing: 7) {
            HandDrawnTick(progress: tickProgress)
                .frame(width: 22, height: 14)
                .accessibilityHidden(true)
            Text(MembershipRetentionCopy.switchedLine(offer, confirmsOffer: confirmsOffer, locale: locale))
                .font(.system(size: 14))
                .foregroundStyle(MembershipInk.label)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
        .onAppear { writeTick() }
    }

    /// 写出红勾：刚换好时落笔写出来，减弱动态效果或之前就换好时直接显示。
    private func writeTick() {
        guard animatesTick, !reduceMotion else {
            tickProgress = 1
            return
        }
        withAnimation(.timingCurve(0.55, 0, 0.25, 1, duration: 0.38).delay(0.08)) {
            tickProgress = 1
        }
    }
}

/// 「换成年卡」的确认弹层：写清楚首年多少、之后多少、从哪天开始，点「换成年卡」才走 App Store 确认；「先不换」和下滑都能关。
struct MembershipSwitchConfirmSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    /// 挽留优惠（年付的促销优惠）。
    let offer: MembershipStore.RetentionOffer

    /// 点了「换成年卡」：由会员页收起弹层再发起购买（不在弹层上叠 App Store 的确认和失败提示）。
    let onConfirm: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text(text("membership.retention.switch.title"))
                    .font(.system(size: 13))
                    .tracking(3)
                    // 字距加在每个字后面，左边补上同样宽度，看起来才居中
                    .padding(.leading, 3)
                    .foregroundStyle(MembershipInk.secondary)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(offer.offer.displayPrice)
                        .font(.system(size: 46, design: .serif))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(MembershipSheet.offerSpanLabel(offer.offer, locale: locale))
                        .font(.system(size: 14))
                        .foregroundStyle(MembershipInk.secondary)
                }
                .padding(.top, 10)
                .accessibilityElement(children: .combine)
                HandDrawnRule(seed: 98)
                    .stroke(MembershipInk.label.opacity(0.3), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    .frame(height: 4)
                    .padding(.horizontal, 40)
                    .padding(.top, 14)
                    .accessibilityHidden(true)
                Text(MembershipRetentionCopy.switchSummary(offer, locale: locale))
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
                Text(MembershipRetentionCopy.switchNote(offer, locale: locale))
                    .font(.system(size: 12.5))
                    .foregroundStyle(MembershipInk.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                Button(action: onConfirm) {
                    Text(text("membership.retention.switch.title"))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(MembershipInk.onLabel)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Capsule().fill(MembershipInk.label))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 20)
                .accessibilityIdentifier("membership-retention-switch-confirm")
                Button(text("membership.retention.switch.later")) {
                    dismiss()
                }
                .buttonStyle(.plain)
                .font(.system(size: 15))
                .foregroundStyle(MembershipInk.secondary)
                .frame(minHeight: 44)
                .padding(.top, 4)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(MembershipInk.label)
            .padding(.horizontal, 22)
            .padding(.top, 28)
            .padding(.bottom, 12)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(MembershipInk.surface)
        .preferredColorScheme(.dark)
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

// MARK: - 首页小卡

/// 首页（记账页）顶上的「会员快到期了」小卡（触点一的补充）：关了自动续费的会员，到期前 7 天打开 App 时出现，
/// 一个会员期只出现一次；点「看看」打开会员页（就是「留下来」那张卡），点 ✕ 或看过就不再出现。
///
/// 纸面、跟着深浅色走，和首页其他元素一样用手绘框；没有要提示的时候不占位置。
struct MembershipRetentionBanner: View {
    @Environment(MembershipStore.self) private var store: MembershipStore?
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 点了「看看」：由首页打开会员页（会员页挂在首页上，这张卡收起时不会跟着把会员页关掉）。
    let onOpen: () -> Void

    var body: some View {
        if let offer = bannerOffer, let title = MembershipRetentionCopy.bannerTitle(offer, locale: locale) {
            card(offer: offer, title: title)
                .transition(.opacity)
        }
    }

    /// 要提示的「留下来」优惠；不该出现时为 nil。
    private var bannerOffer: MembershipStore.RetentionOffer? {
        guard let store, store.showsRetentionBanner, case let .keep(offer)? = store.retention else { return nil }
        return offer
    }

    /// 小卡：A、到期日和「留下来」一句、「看看」，右边一个 ✕。
    private func card(offer: MembershipStore.RetentionOffer, title: String) -> some View {
        HStack(spacing: 4) {
            Button {
                // 打开会员页的同时这一期就算看过了；小卡在会员页底下收起，会员页挂在首页上不受影响
                onOpen()
                store?.dismissRetentionBanner()
            } label: {
                HStack(spacing: 12) {
                    MembershipMark(ink: .primary)
                        .frame(width: 22, height: 26)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 15, weight: .semibold))
                        Text(MembershipRetentionCopy.keepHeadline(offer, locale: locale))
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 2) {
                        Text(text("membership.retention.banner.open"))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home-retention-open")
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    store?.dismissRetentionBanner()
                }
            } label: {
                Label(text("common.close"), systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home-retention-close")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .background {
            HandDrawnBox(cornerRadius: 18, seed: 88)
                .fill(Color.primary.opacity(0.03))
            HandDrawnBox(cornerRadius: 18, seed: 88)
                .stroke(Color.primary.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-retention-banner")
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
