import Foundation
import SwiftData
import SwiftUI

/// 记账礼包：一个月里有 7 天记过账就送一个，每月一个，和签到无关，也不要求连续。
///
/// 账本在手机上，记没记满由这里按本机账本算；服务端把住每个账号每月一个（`AIPointsStore.refreshLedgerGift`）。
/// 看的是动手记账的那天（`savedAt`），不是账上写的日期：补记以前的账、导入账单都只算当天一天，周期记账自动入账的不算。
///
/// 礼包是记账送的，评不评分都给：礼包的文案里不能提评分，也不能拿它换评分，苹果不允许。
enum LedgerGift {
    /// 一个月里要有几天记过账；服务端按同样的天数拒绝日子还不够的月份（yado_ai `ledgerGift.requiredDays`），改要一起改。
    nonisolated static let requiredDays = 7

    /// 这个月和上个月的起止时刻：上个月没开的，这个月还能开。
    ///
    /// - Parameters:
    ///   - now: 现在。
    ///   - calendar: 提供时区的日历。
    static func months(now: Date = .now, calendar: Calendar = .current) -> (previous: DateInterval, current: DateInterval) {
        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar)
        let current = gregorian.dateInterval(of: .month, for: now) ?? DateInterval(start: now, duration: 0)
        // 月初零点往前一秒就落在上个月
        let previous = gregorian.dateInterval(of: .month, for: current.start.addingTimeInterval(-1))
        return (previous ?? DateInterval(start: current.start, duration: 0), current)
    }

    /// 接口用的月份文本，`YYYY-MM`。
    ///
    /// - Parameters:
    ///   - interval: 月份的起止时刻。
    ///   - calendar: 提供时区的日历。
    static func monthText(_ interval: DateInterval, calendar: Calendar = .current) -> String {
        let day = TransactionDay.encode(interval.start, calendar: TransactionDay.gregorianCalendar(basedOn: calendar))
        return String(format: "%04d-%02d", day / 10_000, day / 100 % 100)
    }

    /// 一段时间里有几天记过账，数到 `requiredDays` 就停。
    ///
    /// 每次只取下一天最早的一笔，最多查几次就有结果，不用把整个月的流水读出来；两次之间让出主线程。
    ///
    /// - Parameters:
    ///   - interval: 月份的起止时刻。
    ///   - context: 账本。
    ///   - calendar: 提供时区的日历，决定从几点算新的一天。
    /// - Returns: 0 到 `requiredDays`；读取失败时返回已经数到的天数。
    static func recordedDays(
        in interval: DateInterval,
        context: ModelContext,
        calendar: Calendar = .current
    ) async -> Int {
        #if DEBUG
        if LedgerGiftDebug.treatsCurrentMonthAsFull, interval.contains(.now) { return requiredDays }
        #endif
        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar)
        var count = 0
        var cursor = interval.start
        while count < requiredDays, !Task.isCancelled {
            guard let savedAt = firstSavedAt(from: cursor, before: interval.end, context: context),
                  let nextDay = gregorian.date(byAdding: .day, value: 1, to: gregorian.startOfDay(for: savedAt))
            else { break }
            count += 1
            cursor = nextDay
            await Task.yield()
        }
        return count
    }

    /// 本机账本记满了天数的月份，`YYYY-MM`，从旧到新，只看上个月和这个月。
    ///
    /// - Parameters:
    ///   - known: 已经知道记满了的月份，不用再数。
    ///   - context: 账本。
    ///   - now: 现在。
    ///   - calendar: 提供时区的日历。
    static func earnedMonths(
        known: [String],
        context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) async -> [String] {
        let (previous, current) = months(now: now, calendar: calendar)
        var earned: [String] = []
        for interval in [previous, current] {
            let month = monthText(interval, calendar: calendar)
            if known.contains(month) {
                earned.append(month)
            } else if await recordedDays(in: interval, context: context, calendar: calendar) >= requiredDays {
                earned.append(month)
            }
        }
        return earned
    }

    /// 某个月的记账礼包，写成和签到礼包一样的形式，待开列表和开礼包的整屏直接用。
    ///
    /// - Parameters:
    ///   - month: 哪个月，`YYYY-MM`。
    ///   - isOpened: 是否已经打开。
    nonisolated static func gift(month: String, isOpened: Bool = false) -> AICheckInGift {
        AICheckInGift(
            // 签到礼包的 id 是数字，加前缀不会撞上
            id: "ledger-\(month)",
            tier: .ledger,
            streak: requiredDays,
            checkInDate: month,
            totalOpens: 1,
            openedCount: isOpened ? 1 : 0,
            createdAt: .distantPast
        )
    }

    /// 从某一刻起最早记下的一笔收支的保存时刻；没有时为 `nil`。
    private static func firstSavedAt(from start: Date, before end: Date, context: ModelContext) -> Date? {
        let expenseType = AccountTransactionType.expense.rawValue
        let incomeType = AccountTransactionType.income.rawValue
        var descriptor = FetchDescriptor(
            predicate: #Predicate<AccountTransaction> { transaction in
                (transaction.typeRawValue == expenseType || transaction.typeRawValue == incomeType)
                    && transaction.savedAt >= start
                    && transaction.savedAt < end
                    && transaction.recurringRuleID == nil
            },
            sortBy: [SortDescriptor(\.savedAt)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first?.savedAt
    }
}

#if DEBUG
/// 「开发」页测记账礼包用的开关，只在开发包里有。
nonisolated enum LedgerGiftDebug {
    /// 「当作这个月已记满」的存储键。
    static let fullMonthKey = "developer.ledgerGift.treatsCurrentMonthAsFull"

    /// 不用真的记满天数，这个月就当作记满了；能不能开仍由服务端定。
    static var treatsCurrentMonthAsFull: Bool {
        UserDefaults.standard.bool(forKey: fullMonthKey)
    }
}
#endif

/// 打开页面、回到前台、记完账时看看有没有记账礼包；没登录时什么也不做。
private struct LedgerGiftRefresher: ViewModifier {
    /// 什么变了要重新看一次。
    private struct Trigger: Equatable {
        /// 是否登录着。
        let isAuthenticated: Bool
        /// 是否在前台。
        let isActive: Bool
        /// 有没有刚记好、首页还没提示的流水；记完账会变两次。
        let hasNewEntries: Bool
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    /// 全局登录状态；预览中没有注入时为 nil。
    @Environment(AuthStore.self) private var authStore: AuthStore?

    /// 当前账号的点数与礼包；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var points: AIPointsStore?

    func body(content: Content) -> some View {
        let trigger = Trigger(
            isAuthenticated: authStore?.isAuthenticated == true,
            isActive: scenePhase == .active,
            hasNewEntries: !HomeRecentEntryHighlight.shared.pending.isEmpty
        )
        content.task(id: trigger) {
            guard trigger.isAuthenticated, trigger.isActive, let points else { return }
            let earned = await LedgerGift.earnedMonths(known: points.ledgerGiftEarnedMonths, context: modelContext)
            guard !Task.isCancelled else { return }
            await points.refreshLedgerGift(earnedMonths: earned)
        }
    }
}

extension View {
    /// 打开页面、回到前台、记完账时看看有没有能开的记账礼包，结果在 `AIPointsStore.ledgerGift`。
    func refreshesLedgerGift() -> some View {
        modifier(LedgerGiftRefresher())
    }
}

/// 首页汇总框下面那一句「记账礼包到了　开启」什么时候写。
///
/// 每个礼包从第一次写出来起写三天，没理会或点了「×」就不再写；礼包还在「每日签到」里，到下个月底都能开。
nonisolated enum LedgerGiftHomeHint {
    /// 写过的是哪个月的礼包，`YYYY-MM`。
    static let monthKey = "ledgerGift.homeHint.month"

    /// 第一次写出来的时刻，距 1970 年的秒数。
    static let shownAtKey = "ledgerGift.homeHint.shownAt"

    /// 写多久：三天。
    static let duration: TimeInterval = 3 * 24 * 60 * 60

    /// 现在要不要写。
    ///
    /// - Parameters:
    ///   - month: 能开的是哪个月的礼包。
    ///   - shownMonth: 写过的是哪个月的；没写过时为空。
    ///   - shownAt: 那一次第一次写出来的时刻。
    ///   - now: 现在。
    /// - Returns: 这个月的还没写过，或写出来还不到三天时为 true。
    static func isVisible(month: String, shownMonth: String, shownAt: TimeInterval, now: Date) -> Bool {
        month != shownMonth || now.timeIntervalSince1970 - shownAt < duration
    }

    /// 写出来了，记下是哪个月的、从什么时候开始；同一个月的只记第一次。
    ///
    /// - Parameters:
    ///   - month: 哪个月的礼包。
    ///   - now: 现在。
    ///   - defaults: 存储，测试传入隔离的实例。
    static func markShown(month: String, now: Date = .now, defaults: UserDefaults = .standard) {
        guard defaults.string(forKey: monthKey) != month else { return }
        defaults.set(now.timeIntervalSince1970, forKey: shownAtKey)
        defaults.set(month, forKey: monthKey)
    }

    /// 点了「×」：这个月的礼包不再写。当作很久以前就写过，三天早就过了。
    ///
    /// - Parameters:
    ///   - month: 哪个月的礼包。
    ///   - defaults: 存储，测试传入隔离的实例。
    static func dismiss(month: String, defaults: UserDefaults = .standard) {
        defaults.set(0, forKey: shownAtKey)
        defaults.set(month, forKey: monthKey)
    }

    #if DEBUG
    /// 忘掉写过哪个月的，首页可以重新写；「开发」页测试用。
    static func resetForTesting(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: monthKey)
        defaults.removeObject(forKey: shownAtKey)
    }
    #endif
}

/// 首页那一行的样子，和豆架那一行一致：小礼盒、衬线字、右边「开启」。
struct LedgerGiftHomeHintRow: View {
    @Environment(\.locale) private var locale

    /// 能开的记账礼包。
    let gift: AICheckInGift

    /// 是否写在汇总框底下的纸条上：礼盒小一点，高度跟着文字走。
    var isCompact = false

    /// 点了这一行：打开礼包。
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                CheckInGiftBox(tier: gift.tier)
                    .frame(width: isCompact ? 20 : 32, height: isCompact ? 20 : 32)
                Text(text("home.ledgerGift.hint"))
                    .font(.system(.subheadline, design: .serif, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(text("checkIn.gift.open"))
                    .font(.footnote)
                    .underline()
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: isCompact ? 20 : 44, alignment: .leading)
            // 纸条矮，上下多出一截可点
            .contentShape(.interaction, Rectangle().inset(by: isCompact ? -12 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text("home.ledgerGift.hint"))
        .accessibilityIdentifier("home-ledger-gift")
        // 开完上个月的礼包后，同一行会换成这个月的，它要重新开始自己的三天计时
        .onChange(of: gift.checkInDate, initial: true) { _, month in
            LedgerGiftHomeHint.markShown(month: month)
        }
    }

    /// 按应用当前语言解析文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
