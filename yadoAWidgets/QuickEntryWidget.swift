import SwiftUI
import WidgetKit

/// ③ 快捷记一笔：上面今天、本月合计，下面最近常用的四个支出分类和麦克风。
///
/// 点分类打开记一笔，分类已选好、键盘弹出；点麦克风去说一笔（离线模式换成记一笔）。
struct QuickEntryWidget: Widget {
    /// 小组件标识。
    static let kind = "QuickEntryWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LedgerTimelineProvider()) { entry in
            QuickEntryWidgetView(entry: entry)
        }
        .configurationDisplayName(Text("widget.quick.name"))
        .description(Text("widget.quick.description"))
        .supportedFamilies([.systemMedium])
    }
}

/// 快捷记一笔的界面。
struct QuickEntryWidgetView: View {
    /// 手机锁着时系统带上 `.privacy`。
    @Environment(\.redactionReasons) private var redactionReasons
    let entry: LedgerEntry

    /// 手机锁着时金额写成「••••」，解锁后才显示数字。
    private var snapshot: WidgetSnapshot { entry.snapshot.maskingAmounts(when: redactionReasons) }

    var body: some View {
        let figures = entry.figures
        VStack(spacing: 0) {
            if snapshot.hasEntries {
                HStack(alignment: .top) {
                    summary(title: snapshot.text("widget.today"), amount: figures.todayExpense, alignment: .leading)
                    Spacer(minLength: 8)
                    summary(title: snapshot.monthExpenseTitle(figures), amount: figures.monthExpense, alignment: .trailing)
                }
            } else {
                // 没记过账：不显示 ¥0.00，只提示还没记账
                Text(snapshot.text("widget.empty"))
                    .font(.system(size: 19, weight: .regular, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            InkRule(seed: 51, opacity: 0.35)
                .padding(.top, 9)

            Spacer(minLength: 6)

            HStack(alignment: .top, spacing: 0) {
                ForEach(snapshot.categories.prefix(4)) { category in
                    Link(destination: WidgetLink.newEntry(categoryKey: category.key).url) {
                        button(label: category.title, isPrimary: false) {
                            CategoryMark(systemName: category.symbolName, size: 42, seed: category.key.handDrawnSeed)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                Link(destination: (snapshot.isVoiceAvailable ? WidgetLink.voice : .newEntry(categoryKey: nil)).url) {
                    button(
                        label: snapshot.text(snapshot.isVoiceAvailable ? "widget.speak.action" : "widget.newEntry.action"),
                        isPrimary: true
                    ) {
                        InkCircleIcon(systemName: snapshot.isVoiceAvailable ? "mic" : "square.and.pencil", diameter: 42)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(WidgetPalette.ink)
        .widgetURL(WidgetLink.home.url)
        .paperWidgetBackground()
    }

    /// 上面一行的一个合计。
    private func summary(title: String, amount: Decimal, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Text(snapshot.money(amount))
                .font(.widgetAmount(21))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .privacySensitive(!snapshot.hidesAmounts)
        }
    }

    /// 下面一排的一个按钮：图标在上，名字在下。
    private func button<Icon: View>(label: String, isPrimary: Bool, @ViewBuilder icon: () -> Icon) -> some View {
        VStack(spacing: 4) {
            icon()
            Text(label)
                .font(.system(size: 11.5, weight: isPrimary ? .semibold : .regular))
                .foregroundStyle(isPrimary ? AnyShapeStyle(WidgetPalette.ink) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

#Preview(as: .systemMedium) {
    QuickEntryWidget()
} timeline: {
    LedgerEntry(date: .now, snapshot: .sample)
    LedgerEntry(date: .now, snapshot: .empty)
}
