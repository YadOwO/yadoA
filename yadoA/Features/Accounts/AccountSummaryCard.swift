import Foundation
import SwiftData
import SwiftUI

/// 账户列表顶部的资产汇总卡片，突出净资产并并列展示资产和负债；首次引导的示例也用它。
///
/// 账户页传入净资产走势时，净资产下面多一条迷你走势和「较某天」的变化，记账没满天数时先是一排点（见 `AccountSummaryTrend`）；
/// 账户页上整张卡片点进资产分析页。
/// 走势不含芽豆有物物品估值，这里不作说明：迷你走势没有坐标轴，估值只会让整条线平移，线的走向和「较某天」的变化都不变。
struct AccountSummaryCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.calendar) private var calendar

    /// 用户选择的启动页面；账户页是启动页时汇总卡片才带装饰。
    @AppStorage(AppStartPage.storageKey) private var startPage: AppStartPage = .home

    let presentation: AccountSummaryPresentation

    /// 净资产近三个月的走势；没记满天数、首次引导的示例里为空。
    var trend: BalanceTrendSeries?

    /// 最近记过账的几天各是多少净资产；没有走势时画成一排点，一笔都没记过时什么都不画。
    var trendDots: BalanceTrendDots?

    /// 卡片所在的页面是否露在外面；点连成线的动画只在看得见时放。
    var isPageVisible = false

    /// 卡片能点进资产分析页时为 true：显示一个向右的箭头，读屏提示点按打开；首次引导的示例不能点，保持默认 false。
    var showsDisclosure = false

    /// 资产分析只给会员：非会员时箭头前加一个会员标识，点开是会员功能演示。
    var showsMembershipBadge = false

    /// 会员时在卡片右上角盖会员印，和首页汇总框的印一样只是身份记号；首次引导的示例不盖。
    var showsMemberSeal = false

    /// 当前皮肤：框顶框底挂装饰，会员印戴帽子；首次引导的示例不挂。
    var skin: AppSkin?

    /// 框底能不能挂皮肤的装饰（圣诞的彩灯）；下面紧挨着提示那一行时为 false，彩灯会盖住字。
    var showsBottomDecoration = true

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(
                        AccountLocalization.string(
                            "account.summary.net_assets",
                            locale: locale
                        )
                    )
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)

                    // 有走势或那排点时箭头跟在下面那行字后面；都没有时放在标题这一行，提示整张卡片能点进去
                    if showsDisclosure, !showsTrend {
                        Spacer(minLength: 8)
                        disclosureChevron
                    }
                }

                Text(presentation.formattedNetAssets)
                    .font(.system(.largeTitle, design: .serif, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .amountTone(presentation.netAssetsTone)
            }

            if showsTrend {
                AccountSummaryTrend(trend: trend, dots: trendDots, isVisible: isPageVisible) {
                    if showsDisclosure { disclosureChevron }
                }
            }

            HStack(alignment: .top, spacing: 16) {
                AccountSummaryMetric(
                    title: AccountLocalization.string("account.summary.assets", locale: locale),
                    amount: presentation.formattedAssets
                )

                AccountSummaryMetric(
                    title: AccountLocalization.string(
                        "account.summary.liabilities",
                        locale: locale
                    ),
                    amount: presentation.formattedLiabilities,
                    tone: presentation.liabilitiesTone
                )
            }

            // 外币账户折不成主货币（本机还没取到过汇率）时没算进汇总，说一声
            if let missingRateText {
                Text(missingRateText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // 框内铺纸色，启动页装饰的垫纸只从框的右下边缘露出来。
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(.paperBackground))
            HandDrawnBox(cornerRadius: 22, seed: 21)
                .stroke(
                    Color.primary.opacity(0.85),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                )
        }
        .startPageDecoration(isEnabled: startPage == .accounts, cornerRadius: 22, seed: 21)
        // 有皮肤时框顶放装饰，圣诞的框底再挂彩灯；和印一样加在装饰之后压住缝线，按装饰多占的边距找回框本身
        .skinBoxDecoration(
            skin,
            showsBottom: showsBottomDecoration,
            boxInsets: StartPageDecorationLayout.outsets(isEnabled: startPage == .accounts),
            placement: .accountsSummary
        )
        // 印加在装饰之后才能压住缝线；按装饰多占的边距找回汇总框本身的右上角，位置和首页的印一致
        .overlay(alignment: .topTrailing) {
            if showsMemberSeal {
                let outsets = StartPageDecorationLayout.outsets(isEnabled: startPage == .accounts)
                MembershipSeal(
                    size: 30,
                    seed: "accounts.summary.seal".handDrawnSeed,
                    angle: -9,
                    placement: .accountsSummary,
                    skin: skin
                )
                    // 一半压在框线上、一半落在纸面外
                    .offset(x: -(18 + outsets.trailing), y: -13 + outsets.top)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [presentation.accessibilityLabel, missingRateText].compactMap { $0 }.joined(separator: ", ")
        )
        .accessibilityValue(trendAccessibilityValue)
        .accessibilityHint(
            showsMembershipBadge
                ? AccountLocalization.string("membership.locked.hint", locale: locale)
                : showsDisclosure
                ? AccountLocalization.string("account.trend.open_hint", locale: locale)
                : ""
        )
        .accessibilityIdentifier("account-list-summary-card")
    }

    /// 有外币账户缺汇率、没算进汇总时的说明；卡片上显示，读屏也要念。都算进去了时为空。
    private var missingRateText: String? {
        guard presentation.unconvertedAccountCount > 0 else { return nil }
        return String(
            format: AccountLocalization.string("account.summary.missing_rate_format", locale: locale),
            locale: locale,
            presentation.unconvertedAccountCount
        )
    }

    /// 是否在净资产下面画走势或那排点。
    private var showsTrend: Bool {
        AccountSummaryTrend<EmptyView>.hasContent(trend: trend, dots: trendDots)
    }

    /// 向右的箭头，提示整张卡片能点进资产分析页；非会员时前面加会员标识。
    private var disclosureChevron: some View {
        HStack(spacing: 6) {
            if showsMembershipBadge {
                MembershipBadge()
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
    }

    /// 走势的播报：「较 2026/8/17，+¥1,234.00」；还是一排点时念再记几天，都没有时为空。
    private var trendAccessibilityValue: String {
        guard let trend, trend.canDraw, let first = trend.points.first else {
            guard let trendDots, !trendDots.points.isEmpty else { return "" }
            return BalanceTrendDotsRow.remainingText(trendDots, locale: locale)
        }
        return [
            BalanceTrendChangeLine.sinceText(first.date, locale: locale, calendar: calendar),
            BalanceTrendChangeLine.changeText(trend, locale: locale, currencyCode: currencyCode)
        ]
        .joined(separator: ", ")
    }
}

/// 汇总卡片中资产或负债的次级金额指标。
private struct AccountSummaryMetric: View {
    let title: String
    let amount: String

    /// 金额的上色语义；资产保持墨色，有欠款的负债用负向色。
    var tone: AmountTone = .neutral

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(amount)
                .font(.system(.title3, design: .serif, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .amountTone(tone)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
