import Combine
import SwiftData
import SwiftUI

/// 「我的」页最上面的一框：账单、预算、订阅、周期记账，四个图标一排，图标自己说现状（见 `ProfileToolsLook`）。
///
/// - 账单：纸上写着几月，换月时上个月那张翻走。
/// - 预算：圆环是还剩多少，花超了整圈变淡红，实红的一段是超出的比例。
/// - 订阅、周期记账：有没看过的自动记账时写一笔红勾，点进去指出是哪几笔，看过回来红勾淡掉。
///
/// 只有变过的图标才动，从左到右错开，动过一次就静下来。流水、预算这些查询都放在这里，
/// 记一笔时只重画这一框，不带着整个「我的」页重算。
struct ProfileLedgerTools: View {
    @Environment(\.scenePhase) private var scenePhase

    /// 「我的」页是否露在外面；没露出来时先不动，等回来再动。
    let isVisible: Bool

    /// 今天；跨过零点或第二天回到前台时换成新的，换月后账单上的月份跟着换。
    @State private var today = Date.now

    var body: some View {
        ProfileLedgerToolsRow(today: today, isVisible: isVisible)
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

/// 图标这一刻画成什么样；每一项都能动画。
private struct ProfileToolsPose: Equatable {
    /// 账单纸上写的月份。
    var month: Int
    /// 正在翻走的那张纸写的是几月；没有在翻时为 `nil`。
    var leafMonth: Int?
    /// 那张纸翻了几度。
    var leafAngle: Double = 0
    /// 那张纸的不透明度。
    var leafOpacity: Double = 1

    /// 画不画预算圆环；没设总预算时画原来的图标。
    var showsRing: Bool
    /// 圆环还剩的比例。
    var ringLeft: Double
    /// 圆环超出的比例。
    var ringOver: Double

    /// 订阅那叠卡展开了多少。
    var fanSpread: Double
    /// 订阅的红勾写了多少。
    var fanTick: CGFloat
    /// 订阅红勾的不透明度。
    var fanTickOpacity: Double = 1

    /// 周期记账的箭头转了几圈。
    var loopTurns: Double = 0
    /// 周期记账的红勾写了多少。
    var loopTick: CGFloat
    /// 周期记账红勾的不透明度。
    var loopTickOpacity: Double = 1

    /// 静下来的样子。
    init(_ look: ProfileToolsLook) {
        month = look.monthNumber
        showsRing = look.ring != nil
        ringLeft = look.ring?.left ?? 0
        ringOver = look.ring?.over ?? 0
        fanSpread = look.subscriptionNews == nil ? 0 : 1
        fanTick = look.subscriptionNews == nil ? 0 : 1
        loopTick = look.recurringNews == nil ? 0 : 1
    }
}

/// 四个图标的一排：只查本月的流水和最近一周自动记的账。
private struct ProfileLedgerToolsRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 今天，决定「本月」是哪个月。
    private let today: Date

    /// 「我的」页是否露在外面。
    private let isVisible: Bool

    /// 本月的收支。
    @Query private var transactions: [AccountTransaction]
    /// 最近一周自动记的账。
    @Query private var automaticEntries: [AccountTransaction]
    @Query private var budgets: [SpendingBudget]
    @Query private var subscriptions: [UserSubscription]
    @Query private var rules: [RecurringRule]

    /// 上次看周期记账页的时刻。
    @AppStorage(RecurringEntryNews.recurringSeenKey) private var recurringSeenAt = 0.0
    /// 上次看订阅页的时刻。
    @AppStorage(RecurringEntryNews.subscriptionSeenKey) private var subscriptionSeenAt = 0.0

    /// 图标这一刻的样子；第一次露出来之前为 `nil`，照上次画成的样子画。
    @State private var pose: ProfileToolsPose?

    /// 该动一动的时机：该有的样子变了，或回到这一页。
    private struct Trigger: Equatable {
        let look: ProfileToolsLook
        let isVisible: Bool
    }

    /// 动到某一刻要做的事：震一下，或把动完的东西收好。
    private struct Cue {
        /// 离开始多少秒。
        let time: Double
        /// 要做什么。
        let action: () -> Void
    }

    /// - Parameters:
    ///   - today: 今天。
    ///   - isVisible: 「我的」页是否露在外面。
    init(today: Date, isVisible: Bool) {
        self.today = today
        self.isVisible = isVisible
        _transactions = Query(HomeOverviewPresentation.descriptor(for: .containing(today, calendar: .current)))
        _automaticEntries = Query(RecurringEntryNews.descriptor(now: today, calendar: .current))
    }

    var body: some View {
        let look = currentLook
        let notes = ProfileToolsPresentation(
            transactions: transactions,
            budgets: budgets,
            subscriptions: subscriptions,
            rules: rules,
            now: today,
            calendar: calendar,
            locale: locale
        )
        let shown = pose ?? ProfileToolsPose(ProfileToolsLook.stored() ?? look)
        // 平时四个一排；字号调到辅助功能那几档时一个占一行
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 0))

        layout {
            // 账单是按月、按年回看的汇总，不是日常记账操作，放在这里不占记账页导航栏。
            cell(.bills, titleKey: "bill.title", note: notes.bills.text) {
                billIcon(shown)
            }
            .accessibilityIdentifier("profile-bills")

            cell(.budget, titleKey: "budget.title", note: notes.budget.text) {
                budgetIcon(shown)
            }
            .accessibilityIdentifier("profile-budget")

            cell(
                .subscriptions,
                titleKey: "subscription.title",
                note: newsNote(look.subscriptionNews, key: "profile.tools.subscriptions.news", otherwise: notes.subscriptions.text)
            ) {
                ProfileTicketFan(spread: shown.fanSpread, tick: shown.fanTick, tickOpacity: shown.fanTickOpacity)
            }
            .accessibilityIdentifier("profile-subscriptions")

            cell(
                .recurringRules,
                titleKey: "recurring.title",
                note: newsNote(look.recurringNews, key: "profile.tools.recurring.news", otherwise: notes.recurringRules.text)
            ) {
                ProfileRecurringLoop(turns: shown.loopTurns, tick: shown.loopTick, tickOpacity: shown.loopTickOpacity)
            }
            .accessibilityIdentifier("profile-recurring")
        }
        .buttonStyle(ProfileToolCellStyle())
        .padding(.horizontal, 6)
        .padding(.vertical, 10)
        .ledgerFormBorder(seed: "profile.section.tools".handDrawnSeed)
        .task(id: Trigger(look: look, isVisible: isVisible)) { await follow(look) }
    }

    // MARK: - 四个图标

    /// 账单：一张写着几月的纸；换月时上个月那张从上边翻走。
    private func billIcon(_ pose: ProfileToolsPose) -> some View {
        ZStack {
            ProfileBillSheet(month: pose.month)
            if let leafMonth = pose.leafMonth {
                ProfileBillSheet(month: leafMonth)
                    .rotation3DEffect(
                        .degrees(pose.leafAngle),
                        axis: (x: 1, y: 0, z: 0),
                        anchor: UnitPoint(x: 0.5, y: 0.08),
                        perspective: 0.5
                    )
                    .opacity(pose.leafOpacity)
            }
        }
    }

    /// 预算：设了总预算是圆环，没设是原来的图标。
    @ViewBuilder
    private func budgetIcon(_ pose: ProfileToolsPose) -> some View {
        if pose.showsRing {
            ProfileBudgetRing(left: pose.ringLeft, over: pose.ringOver)
        } else {
            Image(systemName: "gauge.with.needle")
                .font(.system(size: 22, weight: .regular))
                .frame(width: ProfileToolIconStyle.size, height: ProfileToolIconStyle.size)
        }
    }

    /// 一格：点了打开对应的页面，两栏时换掉右栏。
    ///
    /// - Parameters:
    ///   - route: 要打开的页面。
    ///   - titleKey: 标题的本地化 key。
    ///   - note: 图标说的现状；看不见图标的人由读屏念出来。
    ///   - icon: 图标。
    private func cell(
        _ route: ProfileRoute,
        titleKey: String,
        note: String,
        @ViewBuilder icon: () -> some View
    ) -> some View {
        let iconView = icon()
        return TabRouteLink(value: route, selectionOutset: -2) {
            ProfileToolCell(title: AccountLocalization.string(titleKey, locale: locale)) { iconView }
        }
        .accessibilityValue(note)
    }

    /// 读屏念的现状：有没看过的自动记账时先说这个。
    private func newsNote(_ news: String?, key: String, otherwise note: String) -> String {
        news == nil ? note : AccountLocalization.string(key, locale: locale)
    }

    // MARK: - 该画成什么样

    /// 按现在的数据，图标该画成什么样。
    private var currentLook: ProfileToolsLook {
        let entries = RecurringEntryNews.entries(from: automaticEntries)
        let status = BudgetMonthPresentation(
            budgets: budgets, transactions: transactions, now: today, calendar: calendar, locale: locale
        ).status
        return ProfileToolsLook(
            month: TransactionDay.encode(today, calendar: calendar) / 100,
            spent: status?.spentFraction,
            chargedSubscriptions: RecurringEntryNews.chargedSubscriptions(
                subscriptions, entries: entries, seenAt: subscriptionSeenAt, now: today, calendar: calendar
            ),
            unseenEntries: RecurringEntryNews.unseen(entries, seenAt: recurringSeenAt, now: today, calendar: calendar),
            ruleIDs: Set(rules.map(\.id)),
            subscriptionRuleIDs: Set(subscriptions.compactMap(\.recurringRuleID))
        )
    }

    // MARK: - 动起来

    /// 露出来以后跟上现在的样子：没变过就静静待着，变过的从上次的样子动到现在。
    ///
    /// - Parameter look: 现在该有的样子。
    private func follow(_ look: ProfileToolsLook) async {
        guard isVisible else { return }
        // 第一次用时从现在算起，以前自动记的账不提醒
        let now = Date.now.timeIntervalSince1970
        if recurringSeenAt == 0 { recurringSeenAt = now }
        if subscriptionSeenAt == 0 { subscriptionSeenAt = now }

        // 画成过什么样只认本机存的那一份，重新打开 App 也不会把动过的再动一遍
        let previous = ProfileToolsLook.stored() ?? look
        // 上一次动到一半被打断的，先收好
        pose = ProfileToolsPose(previous)
        guard previous != look else {
            look.store()
            return
        }
        // 只是看过了、红勾要淡掉时少等一会儿：用户刚从那一页回来，正看着它
        let hasNews = look.subscriptionNews != nil || look.recurringNews != nil
        guard await pause(hasNews || previous.month != look.month ? 0.42 : 0.3) else { return }
        guard !reduceMotion else {
            withAnimation(.easeInOut(duration: 0.25)) { pose = ProfileToolsPose(look) }
            look.store()
            return
        }
        // 要翻走的那张纸、第一次出现的圆环先摆好，下一帧再动
        if previous.month != look.month {
            pose?.leafMonth = previous.monthNumber
            pose?.month = look.monthNumber
        }
        pose?.showsRing = look.ring != nil
        guard await pause(0.03) else { return }

        let cues = animate(from: previous, to: look)
        look.store()
        var elapsed = 0.0
        for cue in cues.sorted(by: { $0.time < $1.time }) {
            guard await pause(cue.time - elapsed) else { return }
            elapsed = cue.time
            cue.action()
        }
    }

    /// 从左到右安排每个图标的动作，后一个比前一个晚一点开始，不同时抢眼。
    ///
    /// - Parameters:
    ///   - previous: 上次画成的样子。
    ///   - look: 现在该有的样子。
    /// - Returns: 过程中要震的、要收好的。
    private func animate(from previous: ProfileToolsLook, to look: ProfileToolsLook) -> [Cue] {
        var start = 0.0
        var cues: [Cue] = []

        if previous.month != look.month {
            withAnimation(.easeInOut(duration: 0.62).delay(start)) { pose?.leafAngle = 104 }
            withAnimation(.easeIn(duration: 0.18).delay(start + 0.42)) { pose?.leafOpacity = 0 }
            cues.append(Cue(time: start + 0.7) { pose?.leafMonth = nil })
            start += 0.17
        }

        if previous.ring != look.ring, let ring = look.ring {
            if ring.isOver, previous.ring?.isOver != true {
                // 先收到底，再从头画出超了多少
                withAnimation(.easeInOut(duration: 0.48).delay(start)) { pose?.ringLeft = 0 }
                withAnimation(.easeInOut(duration: 0.62).delay(start + 0.43)) { pose?.ringOver = ring.over }
                cues.append(Cue(time: start + 0.98) { AppHaptics.play(.tap) })
                start += 0.6
            } else {
                withAnimation(.easeInOut(duration: 0.76).delay(start)) {
                    pose?.ringLeft = ring.left
                    pose?.ringOver = ring.over
                }
            }
            start += 0.17
        }

        if previous.subscriptionNews != look.subscriptionNews {
            if look.subscriptionNews != nil {
                pose?.fanTick = 0
                withAnimation(.spring(response: 0.42, dampingFraction: 0.68).delay(start)) { pose?.fanSpread = 1 }
                withAnimation(.easeInOut(duration: 0.4).delay(start + 0.26)) { pose?.fanTick = 1 }
                cues.append(Cue(time: start + 0.56) { AppHaptics.play(.tap) })
                start += 0.26
            } else {
                // 看过了：整笔淡掉，不倒着擦；卡叠收拢
                withAnimation(.easeInOut(duration: 0.42)) { pose?.fanTickOpacity = 0 }
                withAnimation(.easeOut(duration: 0.46)) { pose?.fanSpread = 0 }
                cues.append(Cue(time: 0.5) {
                    pose?.fanTick = 0
                    pose?.fanTickOpacity = 1
                })
            }
        }

        if previous.recurringNews != look.recurringNews {
            if look.recurringNews != nil {
                pose?.loopTick = 0
                withAnimation(.timingCurve(0.76, 0, 0.24, 1, duration: 0.72).delay(start)) { pose?.loopTurns += 0.5 }
                withAnimation(.easeInOut(duration: 0.4).delay(start + 0.47)) { pose?.loopTick = 1 }
                cues.append(Cue(time: start + 0.77) { AppHaptics.play(.tap) })
            } else {
                withAnimation(.easeInOut(duration: 0.42)) { pose?.loopTickOpacity = 0 }
                cues.append(Cue(time: 0.5) {
                    pose?.loopTick = 0
                    pose?.loopTickOpacity = 1
                })
            }
        }
        return cues
    }

    /// 等一会儿；中途离开或又有变化时返回 `false`。
    private func pause(_ seconds: Double) async -> Bool {
        guard seconds > 0 else { return !Task.isCancelled }
        return (try? await Task.sleep(for: .seconds(seconds))) != nil
    }
}

/// 一格的排法：图标在上、名字在下；字号调到辅助功能那几档时图标和名字排成一行。
private struct ProfileToolCell<Icon: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 名字。
    let title: String

    /// 图标。
    @ViewBuilder let icon: Icon

    var body: some View {
        let isWide = dynamicTypeSize.isAccessibilitySize
        let layout = isWide
            ? AnyLayout(HStackLayout(spacing: 14))
            : AnyLayout(VStackLayout(spacing: 9))
        layout {
            icon
                .accessibilityHidden(true)
            // 英文的「Subscriptions」在 iPad 左栏里放不下时缩小一点
            Text(title)
                .font(.subheadline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if isWide { Spacer(minLength: 0) }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, isWide ? 14 : 3)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// 按下去轻轻缩一点、变淡一点，松手弹回来。
private struct ProfileToolCellStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.93 : 1)
            .animation(
                configuration.isPressed ? .easeOut(duration: 0.08) : .spring(response: 0.3, dampingFraction: 0.6),
                value: configuration.isPressed
            )
    }
}
