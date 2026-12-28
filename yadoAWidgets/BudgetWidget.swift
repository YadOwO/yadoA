import SwiftUI
import WidgetKit

/// ④ 预算：今天还能花多少、这个月还剩多少；锁屏上是圆环、长条和时间上方一行。
///
/// 桌面小号和首页汇总框一个画法：框是这个月的预算，浓的是还剩的，淡的是花掉的，豆子是今天。
/// 数字和首页、预算页用同一份算法（`BudgetToday`）。点了打开预算页；没设过预算时进去就是定预算。
struct BudgetWidget: Widget {
    /// 小组件标识。
    static let kind = "BudgetWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LedgerTimelineProvider(previewNeedsBudget: true)) { entry in
            BudgetWidgetView(entry: entry)
        }
        .configurationDisplayName(Text("widget.budget.name"))
        .description(Text("widget.budget.description"))
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        // 墨线贴着小组件边缘走，边距自己留；锁屏的几种再把系统的边距加回来
        .contentMarginsDisabled()
    }
}

/// 预算小组件的界面。
struct BudgetWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetContentMargins) private var margins
    /// 手机锁着时系统带上 `.privacy`。
    @Environment(\.redactionReasons) private var redactionReasons

    let entry: LedgerEntry

    /// 墨线离小组件边缘多远。
    private static let frameInset: CGFloat = 10

    /// 墨线的圆角，和小组件自己的圆角差不多同心。
    private static let frameRadius: CGFloat = 16

    /// 手机锁着时金额写成「••••」，解锁后才显示数字。
    private var snapshot: WidgetSnapshot { entry.snapshot.maskingAmounts(when: redactionReasons) }

    /// 这一刻的预算；没设每月总预算时为 `nil`。
    private var budget: BudgetToday? { snapshot.budget(at: entry.figures) }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                circular
            case .accessoryRectangular:
                rectangular
            case .accessoryInline:
                inline
            default:
                small
            }
        }
        .widgetURL(WidgetLink.budget.url)
    }

    // MARK: - 桌面小号

    /// 桌面小号：一圈墨线，里面今天还能花多少、本月还剩多少、还有几天。
    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let budget {
                Text(amount(of: budget))
                    .font(.widgetAmount(35))
                    .foregroundStyle(isOver ? Color(.ledgerRed) : WidgetPalette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.45)
                    .contentTransition(.numericText())
                    .privacySensitive(!snapshot.hidesAmounts)
                Spacer(minLength: 4)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(details(of: budget), id: \.self) { line in
                        Text(line)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .privacySensitive(!snapshot.hidesAmounts)
            } else {
                Text(snapshot.text("widget.budget.set"))
                    .font(.system(size: 18, design: .serif))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 4)
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(WidgetPalette.ink)
        .padding(.leading, 13)
        .padding(.trailing, 9)
        .padding(.top, 13)
        .padding(.bottom, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { frameInk }
        .padding(Self.frameInset)
        .paperWidgetBackground()
        .accessibilityElement(children: .combine)
    }

    /// 贴着边缘的一圈墨线和豆子；没设预算时只有一圈淡的。
    @ViewBuilder
    private var frameInk: some View {
        if let budget {
            BudgetFrameInk(
                values: BudgetFrameValues(spent: budget.spentFraction, day: budget.dayFraction),
                layer: .all,
                cornerRadius: Self.frameRadius,
                ink: WidgetPalette.ink
            )
        } else {
            BudgetFrameInk(
                values: BudgetFrameValues(drawn: 0, spent: 0, day: 0),
                layer: .line,
                cornerRadius: Self.frameRadius,
                ink: WidgetPalette.ink
            )
        }
    }

    // MARK: - 锁屏

    /// 锁屏圆形：今天还能花多少，外面一圈是今天的额度还剩几成。
    ///
    /// 这里只有今天一个数，所以圆环也是今天的，不是这个月的。
    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            Circle()
                .inset(by: 2.5)
                .stroke(Color.primary.opacity(0.25), lineWidth: 4)
            if let budget {
                Circle()
                    .inset(by: 2.5)
                    .trim(from: isOver ? 1 : 1 - budget.quotaLeftFraction, to: 1)
                    .rotation(.degrees(-90))
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .widgetAccentable()
                VStack(spacing: 0) {
                    Text(snapshot.text(isOver ? "widget.budget.over.short" : "widget.today"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(shortAmount(of: budget))
                        .font(.system(size: 18, weight: .semibold, design: .serif).monospacedDigit())
                        .widgetAccentable()
                        .privacySensitive(!snapshot.hidesAmounts)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 9)
            } else {
                Text(snapshot.text("widget.budget.set.short"))
                    .font(.system(size: 13, weight: .semibold, design: .serif))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 9)
                    .widgetAccentable()
            }
        }
        .padding(margins)
        .containerBackground(for: .widget) { Color.clear }
        .accessibilityElement(children: .combine)
    }

    /// 锁屏长条：今天还能花多少，下面一行这个月。
    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: "gauge.with.needle")
            }
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            if let budget {
                Text(amount(of: budget))
                    .font(.system(size: 22, weight: .semibold, design: .serif).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .widgetAccentable()
                    .privacySensitive(!snapshot.hidesAmounts)
                Text(details(of: budget).joined(separator: " · "))
                    .font(.system(size: 12.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .privacySensitive(!snapshot.hidesAmounts)
            } else {
                Text(snapshot.text("widget.budget.set"))
                    .font(.system(size: 18, weight: .semibold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .widgetAccentable()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(margins)
        .containerBackground(for: .widget) { Color.clear }
        .accessibilityElement(children: .combine)
    }

    /// 锁屏时间上方一行：「今天还能花 ¥30」。
    private var inline: some View {
        Label {
            if let budget {
                Text("\(title) \(amount(of: budget))")
                    .privacySensitive(!snapshot.hidesAmounts)
            } else {
                Text(title)
            }
        } icon: {
            Image(systemName: "gauge.with.needle")
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    // MARK: - 文字

    /// 这个月是不是花超了；只有这时才写成红的，今天多花了不算。
    private var isOver: Bool {
        if case .overMonth = budget?.state { true } else { false }
    }

    /// 「今天还能花」「今天多花了」「这个月超了」「还没定预算」。
    private var title: String {
        switch budget?.state {
        case .left: snapshot.text("widget.budget.today.left")
        case .overToday: snapshot.text("widget.budget.today.over")
        case .overMonth: snapshot.text("widget.budget.month.over")
        case nil: snapshot.text("widget.budget.none")
        }
    }

    /// 大字的金额，和标题说的是同一件事，不带正负号。
    private func amount(of budget: BudgetToday) -> String {
        switch budget.state {
        case let .left(amount), let .overToday(amount), let .overMonth(amount): snapshot.budgetMoney(amount)
        }
    }

    /// 圆形里的短金额：今天多花了带负号，因为标题只写得下「今天」。
    private func shortAmount(of budget: BudgetToday) -> String {
        switch budget.state {
        case let .left(amount), let .overMonth(amount): snapshot.shortAmount(amount)
        case let .overToday(amount): snapshot.shortAmount(-amount)
        }
    }

    /// 下面的小字：这个月还剩多少，再加还有几天；今天多花了就换成明天起每天约多少，这个月花超了只写还有几天。
    private func details(of budget: BudgetToday) -> [String] {
        let left = snapshot.format("widget.budget.month.left", snapshot.budgetMoney(max(budget.remaining, 0)))
        let days = switch budget.daysLeft {
        case 1: snapshot.text("widget.budget.days.last")
        default: snapshot.format("widget.budget.days", budget.daysLeft)
        }
        return switch budget.state {
        case .left: [left, days]
        case .overToday: [left, snapshot.format("widget.budget.tomorrow", snapshot.budgetMoney(budget.dailyFromTomorrow))]
        case .overMonth: [days]
        }
    }
}

#Preview(as: .systemSmall) {
    BudgetWidget()
} timeline: {
    LedgerEntry(date: .now, snapshot: .sample)
    LedgerEntry(date: .now, snapshot: .empty)
}

#Preview(as: .accessoryRectangular) {
    BudgetWidget()
} timeline: {
    LedgerEntry(date: .now, snapshot: .sample)
}

#Preview(as: .accessoryCircular) {
    BudgetWidget()
} timeline: {
    LedgerEntry(date: .now, snapshot: .sample)
}
