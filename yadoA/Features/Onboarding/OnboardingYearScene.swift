import SwiftUI

/// 「看见自己的一年」：图表页的趋势卡，折线由墨线长出来，豆子走在最前面；画完可以左右拖，看每个月。
///
/// 外框、标题行、刻度的字体和线条都与图表页的 `ChartTrendCard` 一致；折线和小圆点在画布层，这里只画卡片。
struct OnboardingYearScene: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 剧本。
    let director: OnboardingDirector

    /// 折线区域在画布里的位置。
    private let plot = OnboardingYearSamples.plotFrame

    /// 卡片在画布里的位置。
    private let card = OnboardingYearSamples.cardFrame

    var body: some View {
        ZStack(alignment: .topLeading) {
            HandDrawnBox(cornerRadius: 22, seed: 5)
                .trim(from: 0, to: director.isYearCardVisible ? 1 : 0)
                .stroke(
                    Color.primary.opacity(0.85),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                )
                .frame(width: card.width, height: card.height)
                .offset(x: card.minX, y: card.minY)

            axes
                .opacity(director.isYearCardVisible ? 1 : 0)

            VStack(alignment: .leading, spacing: 12) {
                summary
                HandDrawnRule(seed: 13)
                    .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .frame(height: 3)
                HStack(spacing: 8) {
                    Text(text("chart.monthly.title"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    OnboardingSampleBadge()
                }
            }
            .frame(width: card.width - 40)
            .offset(x: card.minX + 20, y: card.minY + 16)
            .opacity(director.isYearDetailVisible ? 1 : 0)
        }
    }

    /// 选中月份、那个月花了多少、记了几笔。
    private var summary: some View {
        let month = director.story.month
        return HStack(alignment: .lastTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(date(ofMonth: month), format: .dateTime.year().month(.wide).locale(locale))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(amount(ofMonth: month))
                    .font(.system(.title, design: .serif, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: month)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Text(text("chart.summary.records"))
                Text(OnboardingYearSamples.counts[month], format: .number.locale(locale))
            }
            .font(.system(.footnote, design: .serif).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
        }
    }

    /// 三条横格、左边的金额刻度、下面隔月写一个月份，以及选中那个月的竖线。
    private var axes: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(OnboardingYearSamples.axisValues.enumerated()), id: \.offset) { index, value in
                let y = plot.minY + plot.height * CGFloat(index) / CGFloat(OnboardingYearSamples.axisValues.count - 1)
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: plot.width + 12, height: 1)
                    .offset(x: plot.minX - 6, y: y - 0.5)
                Text(value, format: .number.locale(locale))
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: 40, alignment: .trailing)
                    .position(x: plot.minX - 32, y: y)
            }
            ForEach(Array(stride(from: 0, to: OnboardingYearSamples.amounts.count, by: 2)), id: \.self) { month in
                Text(date(ofMonth: month), format: .dateTime.month(.abbreviated).locale(locale))
                    .lineLimit(1)
                    .fixedSize()
                    .position(x: x(ofMonth: month), y: plot.maxY + 16)
            }
            // 折线画完、可以拖了才出现，和图表页选中某个月时一样
            HandDrawnRule(seed: 17, axis: .vertical)
                .stroke(Color.primary.opacity(0.35), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(width: 3, height: plot.height)
                .offset(x: x(ofMonth: director.story.month) - 1.5, y: plot.minY)
                .opacity(director.story.canScrub ? 1 : 0)
                .animation(reduceMotion || !director.story.canScrub ? nil : .easeOut(duration: 0.16), value: director.story.month)
        }
        .font(.system(.caption2, design: .serif).monospacedDigit())
        .foregroundStyle(.secondary)
    }

    /// 某个月在画布里的横坐标。
    private func x(ofMonth month: Int) -> CGFloat {
        plot.minX + plot.width * CGFloat(month) / CGFloat(OnboardingYearSamples.amounts.count - 1)
    }

    /// 示例年份里某个月的第一天；0 是一月。
    private func date(ofMonth month: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: OnboardingYearSamples.year(), month: month + 1, day: 1)) ?? .now
    }

    /// 某个月的支出，按账本币种显示。
    private func amount(ofMonth month: Int) -> String {
        OnboardingSamples.currency(
            Decimal(OnboardingYearSamples.amounts[month]), locale: locale, currencyCode: currencyCode
        )
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
