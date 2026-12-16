import SwiftUI
import WidgetKit

/// ① 说一笔：今天花了多少，加一个大麦克风；锁屏上是一个圆的麦克风。
///
/// 小号小组件整块只能带一个链接，点哪里都去说一笔：回到记账页，麦克风跳一下、提示按住说话。
/// 离线模式（没同意隐私政策）App 里没有麦克风，这时换成「记一笔」。
struct SpeakWidget: Widget {
    /// 小组件标识。
    static let kind = "SpeakWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LedgerTimelineProvider()) { entry in
            SpeakWidgetView(entry: entry)
        }
        .configurationDisplayName(Text("widget.speak.name"))
        .description(Text("widget.speak.description"))
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

/// 说一笔的界面。
struct SpeakWidgetView: View {
    @Environment(\.widgetFamily) private var family
    /// 手机锁着时系统带上 `.privacy`。
    @Environment(\.redactionReasons) private var redactionReasons

    let entry: LedgerEntry

    /// 手机锁着时金额写成「••••」，解锁后才显示数字。
    private var snapshot: WidgetSnapshot { entry.snapshot.maskingAmounts(when: redactionReasons) }

    /// 点了去哪：能说话时去说一笔，离线模式去记一笔。
    private var link: WidgetLink {
        snapshot.isVoiceAvailable ? .voice : .newEntry(categoryKey: nil)
    }

    var body: some View {
        Group {
            if family == .accessoryCircular {
                circular
            } else {
                small
            }
        }
        .widgetURL(link.url)
    }

    /// 桌面小号。
    private var small: some View {
        let figures = entry.figures
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(snapshot.text("widget.today"))
                Spacer(minLength: 4)
                if snapshot.hasEntries {
                    Text(WidgetText.entryCount(figures.todayCount, locale: snapshot.locale))
                }
            }
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .lineLimit(1)

            Group {
                if snapshot.hasEntries {
                    Text(snapshot.money(figures.todayExpense))
                        .font(.widgetAmount(27))
                        .privacySensitive(!snapshot.hidesAmounts)
                } else {
                    Text(snapshot.text("widget.empty"))
                        .font(.system(size: 19, weight: .regular, design: .serif))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.top, 3)

            InkRule(seed: 11, opacity: 0.35)
                .padding(.top, 10)

            Spacer(minLength: 6)

            HStack(alignment: .center) {
                Text(snapshot.text(snapshot.isVoiceAvailable ? "widget.speak.action" : "widget.newEntry.action"))
                    .font(.system(size: 16.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                InkCircleIcon(systemName: snapshot.isVoiceAvailable ? "mic" : "square.and.pencil", diameter: 52)
            }
        }
        .foregroundStyle(WidgetPalette.ink)
        .paperWidgetBackground()
        .accessibilityElement(children: .combine)
    }

    /// 锁屏圆形：一个麦克风。
    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: snapshot.isVoiceAvailable ? "mic.fill" : "square.and.pencil")
                .font(.system(size: 24, weight: .semibold))
                .widgetAccentable()
        }
        .accessibilityLabel(Text(snapshot.text(snapshot.isVoiceAvailable ? "widget.speak.action" : "widget.newEntry.action")))
        .containerBackground(for: .widget) { Color.clear }
    }
}

#Preview(as: .systemSmall) {
    SpeakWidget()
} timeline: {
    LedgerEntry(date: .now, snapshot: .sample)
    LedgerEntry(date: .now, snapshot: .empty)
}
