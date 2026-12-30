import Foundation
import SwiftData

/// 用户还没看过的自动记账：周期记账到期自动记的，和订阅扣费。
///
/// 周期记账是打开 App 时才补记的，隔几天没开也会一次补上，所以按「上次看过那一页之后才记的」算，不按记账日期算。
/// 「我的」页的图标据此写红勾，点进去的页面据此指出是哪几笔；看过就不再提醒，超过一周没看也不提醒了。
enum RecurringEntryNews {
    /// 上次看周期记账页的时刻（1970 年起的秒数）；0 表示还没记过。
    static let recurringSeenKey = "recurring.entries.seenAt"

    /// 上次看订阅页的时刻（1970 年起的秒数）；0 表示还没记过。
    static let subscriptionSeenKey = "subscription.charges.seenAt"

    /// 隔了多少天还没看就不再提醒。
    static let windowDays = 7

    /// 一笔自动记的账。
    struct Entry: Equatable, Identifiable {
        /// 流水标识。
        let id: UUID

        /// 生成它的规则。
        let ruleID: UUID

        /// 记进账本的时刻。
        let savedAt: Date
    }

    /// 查最近一周自动记的账。
    ///
    /// - Parameters:
    ///   - now: 现在。
    ///   - calendar: 提供时区的日历。
    /// - Returns: 按记账时刻从早到晚的查询。
    static func descriptor(now: Date, calendar: Calendar) -> FetchDescriptor<AccountTransaction> {
        let cutoff = Self.cutoff(now: now, calendar: calendar)
        return FetchDescriptor<AccountTransaction>(
            predicate: #Predicate<AccountTransaction> { transaction in
                transaction.recurringRuleID != nil && transaction.savedAt >= cutoff
            },
            sortBy: [SortDescriptor(\.savedAt)]
        )
    }

    /// 从这一刻起记的才提醒：一周前那天的零点。
    static func cutoff(now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -windowDays, to: today) ?? today
    }

    /// 把流水换成这里用的条目；手动记的跳过。
    static func entries(from transactions: [AccountTransaction]) -> [Entry] {
        transactions.compactMap { transaction in
            transaction.recurringRuleID.map { Entry(id: transaction.id, ruleID: $0, savedAt: transaction.savedAt) }
        }
    }

    /// 还没看过的几笔。
    ///
    /// - Parameters:
    ///   - entries: 最近自动记的账。
    ///   - seenAt: 上次看那一页的时刻；0 表示还没记过，这时一笔都不算，免得刚升级就把旧账当成新的。
    ///   - now: 现在。
    ///   - calendar: 提供时区的日历。
    static func unseen(_ entries: [Entry], seenAt: Double, now: Date, calendar: Calendar) -> [Entry] {
        guard seenAt > 0 else { return [] }
        let cutoff = Self.cutoff(now: now, calendar: calendar)
        return entries.filter { $0.savedAt.timeIntervalSince1970 > seenAt && $0.savedAt >= cutoff }
    }

    /// 还没看过的订阅扣费：开了自动记账的看有没有新记的账，没开的看今天是不是扣费日。
    ///
    /// - Parameters:
    ///   - subscriptions: 全部订阅。
    ///   - entries: 最近自动记的账。
    ///   - seenAt: 上次看订阅页的时刻；0 表示还没记过，一个都不算。
    ///   - now: 现在。
    ///   - calendar: 提供时区的日历。
    /// - Returns: 刚扣过费的订阅，顺序和传进来的一样。
    static func chargedSubscriptions(
        _ subscriptions: [UserSubscription],
        entries: [Entry],
        seenAt: Double,
        now: Date,
        calendar: Calendar
    ) -> [UUID] {
        guard seenAt > 0 else { return [] }
        let recordedRuleIDs = Set(unseen(entries, seenAt: seenAt, now: now, calendar: calendar).map(\.ruleID))
        let today = TransactionDay.encode(now, calendar: calendar)
        let hasSeenToday = seenAt >= calendar.startOfDay(for: now).timeIntervalSince1970
        return subscriptions.compactMap { subscription in
            if let ruleID = subscription.recurringRuleID, recordedRuleIDs.contains(ruleID) { return subscription.id }
            let isDueToday = subscription.phase(today: today).upcomingChargeDay == today
            return isDueToday && !hasSeenToday ? subscription.id : nil
        }
    }

    #if DEBUG
    /// 把两页都当作一周前看过，最近自动记的账会重新写红勾；「开发」页测试用。
    static func resetForTesting(now: Date = .now, calendar: Calendar = .current, defaults: UserDefaults = .standard) {
        let seenAt = cutoff(now: now, calendar: calendar).timeIntervalSince1970
        defaults.set(seenAt, forKey: recurringSeenKey)
        defaults.set(seenAt, forKey: subscriptionSeenKey)
    }
    #endif
}

/// 周期记账页最上面那一组：今天自动记的，和上次看过之后自动记的。
struct RecurringNewsGroup: Equatable {
    /// 这几条规则刚记过账，先记的在前。
    let ruleIDs: [UUID]

    /// 每条规则记了几笔；每天记的、隔几天没开 App 的会一次补好几笔。
    let counts: [UUID: Int]

    /// 是否都是今天记进账本的，标题据此写「今天」还是「最近」。
    let isAllToday: Bool

    /// 一共几笔。
    var total: Int { counts.values.reduce(0, +) }

    /// 是否一笔都没有。
    var isEmpty: Bool { ruleIDs.isEmpty }

    /// - Parameters:
    ///   - entries: 最近自动记的账。
    ///   - unseenIDs: 打开这一页时还没看过的几笔。
    ///   - ruleIDs: 现在还在的规则；规则删掉以后它记过的账不列。
    ///   - now: 现在。
    ///   - calendar: 提供时区的日历。
    init(entries: [RecurringEntryNews.Entry], unseenIDs: Set<UUID>, ruleIDs existing: Set<UUID>, now: Date, calendar: Calendar) {
        var order: [UUID] = []
        var counts: [UUID: Int] = [:]
        var isAllToday = true
        for entry in entries where existing.contains(entry.ruleID) {
            let isToday = calendar.isDate(entry.savedAt, inSameDayAs: now)
            guard isToday || unseenIDs.contains(entry.id) else { continue }
            if counts[entry.ruleID] == nil { order.append(entry.ruleID) }
            counts[entry.ruleID, default: 0] += 1
            if !isToday { isAllToday = false }
        }
        ruleIDs = order
        self.counts = counts
        self.isAllToday = isAllToday
    }
}
