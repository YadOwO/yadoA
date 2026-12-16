import SwiftUI
import WidgetKit

/// ② 本月 + 最近：桌面中号左边本月支出、收入和说一笔，右边今天合计和最近三笔；
/// 锁屏上是长条（本月支出 + 今天）、圆形（今天花了多少）和时间上方一行（今天花了多少、几笔）。
struct MonthWidget: Widget {
    /// 小组件标识。
    static let kind = "MonthWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LedgerTimelineProvider()) { entry in
            MonthWidgetView(entry: entry)
        }
        .configurationDisplayName(Text("widget.month.name"))
        .description(Text("widget.month.description"))
        .supportedFamilies([.systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

/// 本月 + 最近的界面。
struct MonthWidgetView: View {
    @Environment(\.widgetFamily) private var family
    /// 手机锁着时系统带上 `.privacy`。
    @Environment(\.redactionReasons) private var redactionReasons

    let entry: LedgerEntry

    /// 手机锁着时金额写成「••••」，解锁后才显示数字。
    private var snapshot: WidgetSnapshot { entry.snapshot.maskingAmounts(when: redactionReasons) }

    var body: some View {
        switch family {
        case .accessoryRectangular:
            rectangular
        case .accessoryCircular:
            circular
        case .accessoryInline:
            inline
        default:
            medium
        }
    }

    // MARK: - 桌面中号

    /// 桌面中号：点空白处回记账页，点一笔弹它的小票，点麦克风说一笔。
    private var medium: some View {
        let figures = entry.figures
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(snapshot.monthExpenseTitle(figures))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                if snapshot.hasEntries {
                    Text(snapshot.money(figures.monthExpense))
                        .font(.widgetAmount(23))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .privacySensitive(!snapshot.hidesAmounts)
                        .padding(.top, 2)
                    Text(snapshot.text("widget.income"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .padding(.top, 7)
                    Text(snapshot.money(figures.monthIncome))
                        .font(.widgetAmount(15))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .privacySensitive(!snapshot.hidesAmounts)
                } else {
                    // 没记过账：不显示 ¥0.00，只提示还没记账
                    Text(snapshot.text("widget.empty"))
                        .font(.system(size: 19, weight: .regular, design: .serif))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.top, 2)
                }
                Spacer(minLength: 6)
                actionLink
            }
            .frame(width: 118, alignment: .leading)

            InkRule(seed: 23, axis: .vertical, opacity: 0.3)
                .padding(.vertical, 2)
                .padding(.leading, 6)
                .padding(.trailing, 12)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(snapshot.text("widget.today"))
                    Spacer(minLength: 4)
                    if snapshot.hasEntries {
                        Text(snapshot.money(figures.todayExpense))
                            .monospacedDigit()
                            .privacySensitive(!snapshot.hidesAmounts)
                    }
                }
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.bottom, 2)

                if snapshot.recent.isEmpty {
                    Spacer(minLength: 0)
                    Text(snapshot.text("widget.empty"))
                        .font(.system(size: 15, design: .serif))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                    Spacer(minLength: 0)
                } else {
                    ForEach(Array(snapshot.recent.prefix(3).enumerated()), id: \.element.id) { index, item in
                        Link(destination: WidgetLink.entry(item.id).url) {
                            recentRow(item, showsRule: index < min(snapshot.recent.count, 3) - 1)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .foregroundStyle(WidgetPalette.ink)
        .widgetURL(WidgetLink.home.url)
        .paperWidgetBackground()
    }

    /// 左下角：说一笔（离线模式换成记一笔）。
    private var actionLink: some View {
        let isVoice = snapshot.isVoiceAvailable
        return Link(destination: (isVoice ? WidgetLink.voice : .newEntry(categoryKey: nil)).url) {
            HStack(spacing: 8) {
                InkCircleIcon(systemName: isVoice ? "mic" : "square.and.pencil", diameter: 34)
                Text(snapshot.text(isVoice ? "widget.speak.action" : "widget.newEntry.action"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            // 链接里的文字默认会带强调色，这里固定成墨色
            .foregroundStyle(WidgetPalette.ink)
        }
    }

    /// 最近一笔：分类图标、备注或分类名、金额（支出带负号，和首页一样）。
    private func recentRow(_ item: WidgetSnapshot.Entry, showsRule: Bool) -> some View {
        HStack(spacing: 9) {
            CategoryMark(systemName: item.symbolName, size: 28, seed: item.id.handDrawnSeed)
            Text(item.title)
                .font(.system(size: 14))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(snapshot.money(item.amount, currencyCode: item.currencyCode))
                .font(.system(size: 14))
                .monospacedDigit()
                .lineLimit(1)
                .privacySensitive(!snapshot.hidesAmounts)
        }
        .frame(height: 36)
        .foregroundStyle(WidgetPalette.ink)
        .overlay(alignment: .bottom) {
            if showsRule {
                InkRule(seed: item.id.handDrawnSeed, opacity: 0.2)
                    .padding(.leading, 37)
                    .offset(y: 1)
            }
        }
    }

    // MARK: - 锁屏

    /// 锁屏长条：本月支出，下面一行今天。
    private var rectangular: some View {
        let figures = entry.figures
        return VStack(alignment: .leading, spacing: 0) {
            Label {
                Text(snapshot.monthExpenseTitle(figures))
            } icon: {
                Image(systemName: "book.closed")
            }
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            if snapshot.hasEntries {
                Text(snapshot.money(figures.monthExpense))
                    .font(.system(size: 22, weight: .semibold, design: .serif).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .widgetAccentable()
                    .privacySensitive(!snapshot.hidesAmounts)
                Text(snapshot.todaySummary(figures))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .privacySensitive(!snapshot.hidesAmounts)
            } else {
                // 没记过账：不显示 ¥0.00，只提示还没记账
                Text(snapshot.text("widget.empty"))
                    .font(.system(size: 18, weight: .semibold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .widgetAccentable()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(WidgetLink.home.url)
        .containerBackground(for: .widget) { Color.clear }
    }

    /// 锁屏圆形：今天花了多少。
    private var circular: some View {
        let figures = entry.figures
        return ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                Text(snapshot.text("widget.today"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                if snapshot.hasEntries {
                    Text(snapshot.shortAmount(figures.todayExpense))
                        .font(.system(size: 19, weight: .semibold, design: .serif).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .widgetAccentable()
                        .privacySensitive(!snapshot.hidesAmounts)
                } else {
                    // 没记过账：不显示 ¥0，只提示还没记账
                    Text(snapshot.text("widget.empty"))
                        .font(.system(size: 12, weight: .semibold, design: .serif))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)
                        .widgetAccentable()
                }
            }
            .padding(.horizontal, 6)
        }
        .widgetURL(WidgetLink.home.url)
        .containerBackground(for: .widget) { Color.clear }
    }

    /// 锁屏时间上方一行：今天花了多少、几笔。
    private var inline: some View {
        Label {
            if snapshot.hasEntries {
                Text(snapshot.todaySummary(entry.figures))
                    .privacySensitive(!snapshot.hidesAmounts)
            } else {
                Text(snapshot.text("widget.empty"))
            }
        } icon: {
            Image(systemName: "book.closed")
        }
        .widgetURL(WidgetLink.home.url)
        .containerBackground(for: .widget) { Color.clear }
    }
}

#Preview(as: .systemMedium) {
    MonthWidget()
} timeline: {
    LedgerEntry(date: .now, snapshot: .sample)
    LedgerEntry(date: .now, snapshot: .empty)
}

#Preview(as: .accessoryRectangular) {
    MonthWidget()
} timeline: {
    LedgerEntry(date: .now, snapshot: .sample)
}
