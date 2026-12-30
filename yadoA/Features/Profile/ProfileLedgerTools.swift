import Combine
import SwiftData
import SwiftUI

/// 「我的」页最上面的田字格：账单、预算、订阅、周期记账，下面各一行小字写现状（见 `ProfileToolsPresentation`）。
///
/// 流水、预算这些查询都放在这里，记一笔时只重画这四格，不带着整个「我的」页重算。
struct ProfileLedgerTools: View {
    @Environment(\.scenePhase) private var scenePhase

    /// 今天；跨过零点或第二天回到前台时换成新的，换月后「本月几笔」跟着换。
    @State private var today = Date.now

    var body: some View {
        ProfileLedgerToolsGrid(today: today)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { refreshToday() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
                refreshToday()
            }
    }

    /// 换了一天才更新，平时回到前台不重新查询。
    private func refreshToday() {
        let now = Date.now
        guard !Calendar.current.isDate(now, inSameDayAs: today) else { return }
        today = now
    }
}

/// 田字格本身：只查本月的流水。
private struct ProfileLedgerToolsGrid: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 今天，决定「本月」是哪个月。
    private let today: Date

    /// 本月的收支。
    @Query private var transactions: [AccountTransaction]
    @Query private var budgets: [SpendingBudget]
    @Query private var subscriptions: [UserSubscription]
    @Query private var rules: [RecurringRule]

    /// - Parameter today: 今天。
    init(today: Date) {
        self.today = today
        _transactions = Query(HomeOverviewPresentation.descriptor(for: .containing(today, calendar: .current)))
    }

    var body: some View {
        let notes = ProfileToolsPresentation(
            transactions: transactions,
            budgets: budgets,
            subscriptions: subscriptions,
            rules: rules,
            now: today,
            calendar: calendar,
            locale: locale
        )
        ProfileCellGrid(seed: "profile.section.tools") {
            ProfileCellPair {
                // 账单是按月、按年回看的汇总，不是日常记账操作，放在这里不占记账页导航栏。
                cell(.bills, titleKey: "bill.title", symbol: "doc.text", note: notes.bills)
                    .accessibilityIdentifier("profile-bills")
            } trailing: {
                cell(.budget, titleKey: "budget.title", symbol: "gauge.with.needle", note: notes.budget)
                    .accessibilityIdentifier("profile-budget")
            }

            ProfileCellRowRule()

            ProfileCellPair {
                cell(.subscriptions, titleKey: "subscription.title", symbol: "creditcard", note: notes.subscriptions)
                    .accessibilityIdentifier("profile-subscriptions")
            } trailing: {
                cell(.recurringRules, titleKey: "recurring.title", symbol: "repeat", note: notes.recurringRules)
                    .accessibilityIdentifier("profile-recurring")
            }
        }
    }

    /// 一格：点了打开对应的页面，两栏时换掉右栏。
    ///
    /// - Parameters:
    ///   - route: 要打开的页面。
    ///   - titleKey: 标题的本地化 key。
    ///   - symbol: 图标。
    ///   - note: 标题下面的小字。
    private func cell(
        _ route: ProfileRoute,
        titleKey: String,
        symbol: String,
        note: ProfileToolsPresentation.Note
    ) -> some View {
        TabRouteLink(value: route, selectionOutset: -4) {
            ProfileCell(
                titleKey: titleKey,
                symbol: symbol,
                value: note.text,
                valueTint: note.isWarning ? Color(.ledgerRed) : nil
            )
        }
    }
}
