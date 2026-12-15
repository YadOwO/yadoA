import Foundation
import Testing
@testable import yadoA

/// 订阅的更多周期（每两个月、每半年、每两年、每三年）、概览的取舍、「已结束」一组和省下的钱，以及首页的扣费那一行。
@Suite("订阅概览与更多周期")
@MainActor
struct UserSubscriptionOverviewTests {
    // MARK: - 更多周期

    @Test("每两个月、每半年按月推进，当月没有这一天取月末，下一期回到起始日")
    func monthBasedCyclesKeepAnchorDay() {
        #expect(RecurringSchedule.day(after: 20260131, frequency: .bimonthly, anchorDay: 20260131) == 20260331)
        #expect(RecurringSchedule.day(after: 20261231, frequency: .bimonthly, anchorDay: 20260131) == 20270228)
        #expect(RecurringSchedule.day(after: 20270228, frequency: .bimonthly, anchorDay: 20260131) == 20270430)
        #expect(RecurringSchedule.day(after: 20260831, frequency: .semiannually, anchorDay: 20260831) == 20270228)
        #expect(RecurringSchedule.day(after: 20270228, frequency: .semiannually, anchorDay: 20260831) == 20270831)
        #expect(RecurringSchedule.day(before: 20270228, frequency: .semiannually, anchorDay: 20260831) == 20260831)
    }

    @Test("每两年、每三年按年推进，2 月 29 日起扣的平年取 28 日，闰年回到 29 日")
    func multiYearCyclesKeepLeapDay() {
        #expect(RecurringSchedule.day(after: 20240229, frequency: .biennially, anchorDay: 20240229) == 20260228)
        #expect(RecurringSchedule.day(after: 20260228, frequency: .biennially, anchorDay: 20240229) == 20280229)
        #expect(RecurringSchedule.day(after: 20261201, frequency: .triennially, anchorDay: 20261201) == 20291201)
        #expect(RecurringSchedule.day(before: 20291201, frequency: .triennially, anchorDay: 20261201) == 20261201)
        #expect(UserSubscriptionSchedule.nextChargeDay(onOrAfter: 20270101, anchorDay: 20250301, frequency: .biennially) == 20270301)
    }

    @Test("折算：每两个月一年 6 期，每半年 2 期，每两年一半，每三年三分之一")
    func moreCyclesConversion() {
        #expect(UserSubscriptionSchedule.yearlyAmount(10, frequency: .bimonthly) == 60)
        #expect(UserSubscriptionSchedule.yearlyAmount(50, frequency: .semiannually) == 100)
        #expect(UserSubscriptionSchedule.yearlyAmount(600, frequency: .biennially) == 300)
        #expect(UserSubscriptionSchedule.yearlyAmount(900, frequency: .triennially) == 300)
        #expect(UserSubscriptionSchedule.monthlyAmount(600, frequency: .biennially) == 25)
    }

    @Test("月历、提醒、合计都认新周期：每半年的只在扣费那个月有一笔")
    func moreCyclesFlowThroughSchedule() {
        let today = 20260301
        let insurance = Self.subscription(name: "保险", amount: 600, frequency: .semiannually, anchorDay: 20260315)
        let september: [Int] = insurance.chargeDays(inYear: 2026, month: 9, today: today)
        let october: [Int] = insurance.chargeDays(inYear: 2026, month: 10, today: today)
        #expect(september == [20260915])
        #expect(october.isEmpty)

        let reminders: [Int] = UserSubscriptionSchedule.chargeDays(from: 20261201, count: 2, anchorDay: 20261201, frequency: .triennially)
        #expect(reminders == [20261201, 20291201])

        let summary = UserSubscriptionListPresentation.summary(
            subscriptions: [insurance],
            today: today,
            ledgerCurrencyCode: "CNY",
            locale: Locale(identifier: "zh-Hans")
        )
        #expect(summary?.yearlyTotal == 1200)
        #expect(summary?.monthlyTotal == 100)
    }

    @Test("编辑页的四个常用周期和「更多」里的四个；周期记账编辑页不提供新周期")
    func cycleGroups() {
        let common: [RecurringFrequency] = [.weekly, .monthly, .quarterly, .yearly]
        let more: [RecurringFrequency] = [.bimonthly, .semiannually, .biennially, .triennially]
        #expect(UserSubscriptionSchedule.commonCycles == common)
        #expect(UserSubscriptionSchedule.moreCycles == more)
        let all: [RecurringFrequency] = common + more
        #expect(UserSubscriptionSchedule.cycles == all)
        #expect(!RecurringFrequency.recurringRuleChoices.contains(.semiannually))
        // 新周期的持久化值只能追加、不能改名
        let rawValues: [String] = more.map(\.rawValue)
        #expect(rawValues == ["bimonthly", "semiannually", "biennially", "triennially"])
    }

    @Test("语音契约认新周期，和本机周期互相转换")
    func voiceFrequencyRoundTrip() throws {
        for frequency in UserSubscriptionSchedule.moreCycles {
            let voice = VoiceRecurringFrequency(frequency)
            #expect(voice.rawValue == frequency.rawValue)
            #expect(RecurringFrequency(voice) == frequency)
        }
        let decoded = try JSONDecoder().decode(VoiceRecurringFrequency.self, from: Data("\"semiannually\"".utf8))
        #expect(decoded == .semiannually)
    }

    // MARK: - 辅助

    private static func calendar() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        return calendar
    }

    private static func subscription(
        name: String = "订阅",
        amount: Decimal = 30,
        frequency: RecurringFrequency = .monthly,
        status: UserSubscriptionStatus = .active,
        anchorDay: Int,
        accessEndDay: Int? = nil
    ) -> UserSubscription {
        UserSubscription(
            id: UUID(),
            name: name,
            amount: amount,
            frequencyRawValue: frequency.rawValue,
            anchorDay: anchorDay,
            categoryRawValue: UserSubscriptionCategory.other.rawValue,
            channelRawValue: UserSubscriptionChannel.appStore.rawValue,
            statusRawValue: status.rawValue,
            accessEndDay: accessEndDay,
            reminderDaysBefore: nil,
            note: nil,
            recurringRuleID: nil,
            createdAt: .now,
            updatedAt: .now
        )
    }
}
