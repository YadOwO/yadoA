import Foundation
import Testing
@testable import yadoA

/// 「我的」页图标该画成什么样，以及哪些自动记账算「还没看过」。
@Suite("我的页图标和自动记账提醒")
@MainActor
struct ProfileToolsLookTests {
    /// 固定用上海时区的公历。
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    /// 2026 年 12 月某一天的几点。
    private static func date(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    /// 现在：12 月 29 日中午。
    private static let now = date(29)

    /// 一笔自动记的账。
    private static func entry(rule: UUID, savedAt: Date) -> RecurringEntryNews.Entry {
        RecurringEntryNews.Entry(id: UUID(), ruleID: rule, savedAt: savedAt)
    }

    /// 一个每月扣费的订阅。
    private static func subscription(anchorDay: Int, status: UserSubscriptionStatus = .active, ruleID: UUID? = nil) -> UserSubscription {
        UserSubscription(
            id: UUID(),
            name: "Netflix",
            amount: 70,
            frequencyRawValue: RecurringFrequency.monthly.rawValue,
            anchorDay: anchorDay,
            categoryRawValue: UserSubscriptionCategory.media.rawValue,
            channelRawValue: UserSubscriptionChannel.appStore.rawValue,
            statusRawValue: status.rawValue,
            accessEndDay: nil,
            reminderDaysBefore: nil,
            note: nil,
            recurringRuleID: ruleID,
            createdAt: date(1),
            updatedAt: date(1)
        )
    }

    private static func look(
        month: Int = 202_612,
        spent: Double? = nil,
        charged: [UUID] = [],
        unseen: [RecurringEntryNews.Entry] = [],
        rules: Set<UUID> = [],
        subscriptionRules: Set<UUID> = []
    ) -> ProfileToolsLook {
        ProfileToolsLook(
            month: month,
            spent: spent,
            chargedSubscriptions: charged,
            unseenEntries: unseen,
            ruleIDs: rules,
            subscriptionRuleIDs: subscriptionRules
        )
    }

    // MARK: - 圆环

    @Test("圆环：没花超时画还剩多少，花超了画超出的比例，超一倍以上也只有一圈")
    func ringShowsLeftOrOver() throws {
        let partial = try #require(Self.look(spent: 0.67).ring)
        #expect(abs(partial.left - 0.33) < 0.0001)
        #expect(!partial.isOver)

        let exact = try #require(Self.look(spent: 1).ring)
        #expect(exact.left == 0)
        #expect(!exact.isOver)

        let over = try #require(Self.look(spent: 1.2).ring)
        #expect(over.left == 0)
        #expect(abs(over.over - 0.2) < 0.0001)

        #expect(Self.look(spent: 3.5).ring?.over == 1)
        #expect(Self.look(spent: nil).ring == nil)
    }

    // MARK: - 红勾

    @Test("订阅带出来的自动记账不在周期记账上打勾，规则删掉的也不算")
    func recurringNewsSkipsSubscriptionsAndDeletedRules() {
        let mine = UUID(), owned = UUID(), deleted = UUID()
        let entries = [mine, owned, deleted].map { Self.entry(rule: $0, savedAt: Self.now) }

        #expect(Self.look(unseen: entries, rules: [mine, owned], subscriptionRules: [owned]).recurringNews != nil)
        #expect(Self.look(unseen: [entries[1], entries[2]], rules: [mine, owned], subscriptionRules: [owned]).recurringNews == nil)
    }

    @Test("同一批只动一次：样子不变；又多记一笔时变了")
    func newsTokenChangesWithNewEntries() {
        let rule = UUID()
        let first = Self.entry(rule: rule, savedAt: Self.date(29, hour: 8))
        let second = Self.entry(rule: rule, savedAt: Self.date(29, hour: 9))
        #expect(Self.look(unseen: [first], rules: [rule]) == Self.look(unseen: [first], rules: [rule]))
        #expect(Self.look(unseen: [first], rules: [rule]) != Self.look(unseen: [first, second], rules: [rule]))
    }

    @Test("画成过的样子存下来再读出来一样")
    func lookRoundTrips() throws {
        let suite = "ProfileToolsLookTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(ProfileToolsLook.stored(in: defaults) == nil)
        let look = Self.look(spent: 1.2, charged: [UUID()])
        look.store(in: defaults)
        #expect(ProfileToolsLook.stored(in: defaults) == look)
    }

    // MARK: - 哪些算没看过

    @Test("只算上次看过之后记的；从没记过看的时间时一笔都不算")
    func unseenStartsAfterLastVisit() {
        let rule = UUID()
        let before = Self.entry(rule: rule, savedAt: Self.date(28, hour: 9))
        let after = Self.entry(rule: rule, savedAt: Self.date(29, hour: 9))
        let seenAt = Self.date(28, hour: 20).timeIntervalSince1970

        let unseen = RecurringEntryNews.unseen([before, after], seenAt: seenAt, now: Self.now, calendar: Self.calendar)
        #expect(unseen.map(\.id) == [after.id])
        #expect(RecurringEntryNews.unseen([before, after], seenAt: 0, now: Self.now, calendar: Self.calendar).isEmpty)
    }

    @Test("超过一周还没看的不再提醒")
    func unseenExpiresAfterAWeek() {
        let rule = UUID()
        let old = Self.entry(rule: rule, savedAt: Self.date(21, hour: 23))
        let edge = Self.entry(rule: rule, savedAt: Self.date(22, hour: 0))
        let seenAt = Self.date(1).timeIntervalSince1970
        let unseen = RecurringEntryNews.unseen([old, edge], seenAt: seenAt, now: Self.now, calendar: Self.calendar)
        #expect(unseen.map(\.id) == [edge.id])
    }

    @Test("没开自动记账的订阅：今天是扣费日、今天还没看过才算；取消了的不算")
    func subscriptionDueToday() {
        let due = Self.subscription(anchorDay: 20_261_129)
        let later = Self.subscription(anchorDay: 20_261_115)
        let cancelled = Self.subscription(anchorDay: 20_261_129, status: .cancelled)

        /// 上次看订阅页是这个时候，现在有哪些算刚扣费。
        func charged(seenAt: Date) -> [UUID] {
            RecurringEntryNews.chargedSubscriptions(
                [due, later, cancelled],
                entries: [],
                seenAt: seenAt.timeIntervalSince1970,
                now: Self.now,
                calendar: Self.calendar
            )
        }
        #expect(charged(seenAt: Self.date(28)) == [due.id])
        #expect(charged(seenAt: Self.date(29, hour: 8)).isEmpty)
    }

    @Test("开了自动记账的订阅：前几天扣的，没看过也算")
    func subscriptionRecordedEarlier() {
        let ruleID = UUID()
        let owned = Self.subscription(anchorDay: 20_261_127, ruleID: ruleID)
        let charged = RecurringEntryNews.chargedSubscriptions(
            [owned],
            entries: [Self.entry(rule: ruleID, savedAt: Self.date(27))],
            seenAt: Self.date(26).timeIntervalSince1970,
            now: Self.now,
            calendar: Self.calendar
        )
        #expect(charged == [owned.id])
    }

    // MARK: - 周期记账页最上面那一组

    @Test("今天记的一直排在上面；前几天记的只有还没看过时才排上来，标题也跟着换")
    func newsGroupKeepsTodayAndUnseen() {
        let rent = UUID(), gym = UUID(), deleted = UUID()
        let yesterday = Self.entry(rule: rent, savedAt: Self.date(28))
        let today = Self.entry(rule: gym, savedAt: Self.date(29, hour: 8))
        let gone = Self.entry(rule: deleted, savedAt: Self.date(29, hour: 8))
        let entries = [yesterday, today, gone]

        /// 打开这一页时有哪几笔没看过，这一组有什么。
        func group(unseen: Set<UUID>) -> RecurringNewsGroup {
            RecurringNewsGroup(entries: entries, unseenIDs: unseen, ruleIDs: [rent, gym], now: Self.now, calendar: Self.calendar)
        }

        let seen = group(unseen: [])
        #expect(seen.ruleIDs == [gym])
        #expect(seen.isAllToday)

        let fresh = group(unseen: [yesterday.id, today.id])
        #expect(fresh.ruleIDs == [rent, gym])
        #expect(fresh.total == 2)
        #expect(!fresh.isAllToday)
    }

    @Test("一条规则一次补了好几笔时只占一行，记着有几笔")
    func newsGroupCountsRepeatedRule() {
        let coffee = UUID()
        let entries = (8 ... 10).map { Self.entry(rule: coffee, savedAt: Self.date(29, hour: $0)) }
        let group = RecurringNewsGroup(
            entries: entries, unseenIDs: Set(entries.map(\.id)), ruleIDs: [coffee], now: Self.now, calendar: Self.calendar
        )
        #expect(group.ruleIDs == [coffee])
        #expect(group.counts[coffee] == 3)
        #expect(group.total == 3)
    }

    @Test("几行依次落笔、一起褪色；一次补了很多条时后面的一起写")
    func marksWriteInTurnAndSettleTogether() {
        let marks = (0 ..< 3).map { RecurringRuleRow.Mark(order: $0, count: 3) }
        #expect(marks[0].writeDelay < marks[1].writeDelay)
        #expect(marks[1].writeDelay < marks[2].writeDelay)
        let settle = marks.map { $0.writeDelay + $0.settleDelay }
        #expect(abs(settle[0] - settle[2]) < 0.0001)

        let many = [RecurringRuleRow.Mark(order: 9, count: 30), RecurringRuleRow.Mark(order: 29, count: 30)]
        #expect(many[0].writeDelay == many[1].writeDelay)
        #expect(!many[1].playsHaptic)
        #expect(RecurringRuleRow.Mark.totalDuration(count: 30) < 6)
    }

    @Test("新加的文案三种语言都有，不会露出文案键")
    func newStringsAreLocalized() {
        let keys = [
            "recurring.news.today", "recurring.news.recent", "recurring.news.rest", "recurring.row.recorded_count",
            "membership.line.renews", "membership.line.ends", "membership.line.afterSignIn",
            "profile.tools.recurring.news", "profile.tools.subscriptions.news"
        ]
        for identifier in ["en", "zh-Hans", "zh-Hant"] {
            for key in keys {
                #expect(AccountLocalization.string(key, locale: Locale(identifier: identifier)) != key)
            }
        }
    }
}
