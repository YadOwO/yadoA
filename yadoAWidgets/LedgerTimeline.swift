import Foundation
import WidgetKit

/// 小组件某一刻显示的内容。
struct LedgerEntry: TimelineEntry {
    /// 显示的时刻。
    let date: Date

    /// App 写的摘要；App 从没写过时是空账本。
    let snapshot: WidgetSnapshot

    /// 这一刻的今天、本月数字（跨了天或月已清零）。
    var figures: WidgetSnapshot.Figures {
        snapshot.figures(at: date)
    }
}

/// 三个桌面小组件共用的时间线：读 App 写的摘要，零点换一条，让「今天」「本月」按新的日子显示。
struct LedgerTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> LedgerEntry {
        LedgerEntry(date: .now, snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (LedgerEntry) -> Void) {
        // 添加小组件时的预览：还没记过账就给示例数据，看得出长什么样
        let stored = WidgetSnapshotStore.read()
        let snapshot = context.isPreview && stored?.hasEntries != true ? WidgetSnapshot.sample : (stored ?? .empty)
        completion(LedgerEntry(date: .now, snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LedgerEntry>) -> Void) {
        let now = Date.now
        let snapshot = WidgetSnapshotStore.read() ?? .empty
        let calendar = Calendar.current
        var entries = [LedgerEntry(date: now, snapshot: snapshot)]
        // App 写了新摘要会主动刷新；没打开 App 时靠零点这一条换到新的一天
        if let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) {
            entries.append(LedgerEntry(date: midnight, snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

extension WidgetSnapshot {
    /// 还没打开过 App（或没有 App Group）时的空账本：按系统语言显示「还没记账」。
    static var empty: WidgetSnapshot {
        WidgetSnapshot(
            localeIdentifier: Locale.current.identifier,
            currencyCode: Locale.current.currency?.identifier ?? "CNY",
            hidesAmounts: false,
            hasEntries: false,
            isVoiceAvailable: true,
            day: WidgetSnapshot.dayValue(of: .now),
            todayExpense: 0,
            todayCount: 0,
            monthExpense: 0,
            monthIncome: 0,
            recent: [],
            categories: []
        )
    }

    /// 添加小组件时预览用的示例账本，文字按系统语言。
    static var sample: WidgetSnapshot {
        let locale = Locale.current
        let text = { (key: String) in WidgetText.string(key, locale: locale) }
        let currency = locale.currency?.identifier ?? "CNY"
        return WidgetSnapshot(
            localeIdentifier: locale.identifier,
            currencyCode: currency,
            hidesAmounts: false,
            hasEntries: true,
            isVoiceAvailable: true,
            day: WidgetSnapshot.dayValue(of: .now),
            todayExpense: 86,
            todayCount: 3,
            monthExpense: 3_482.5,
            monthIncome: 12_000,
            recent: [
                Entry(id: UUID(), title: text("widget.sample.lunch"), symbolName: "fork.knife", amount: -32, currencyCode: currency),
                Entry(id: UUID(), title: text("widget.sample.latte"), symbolName: "cup.and.saucer", amount: -30, currencyCode: currency),
                Entry(id: UUID(), title: text("widget.sample.subway"), symbolName: "tram", amount: -24, currencyCode: currency)
            ],
            categories: [
                Category(key: "dining", title: text("widget.sample.dining"), symbolName: "fork.knife"),
                Category(key: "transportation", title: text("widget.sample.transport"), symbolName: "tram"),
                Category(key: "shopping", title: text("widget.sample.shopping"), symbolName: "bag"),
                Category(key: "dailyNecessities", title: text("widget.sample.daily"), symbolName: "basket")
            ]
        )
    }
}
