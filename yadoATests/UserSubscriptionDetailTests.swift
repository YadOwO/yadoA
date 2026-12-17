import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import yadoA

/// 订阅详情页背后的规则：价格变化怎么记、过去的扣费怎么推算、累计已付、「我已取消」、新字段的同步备份和通知点进来。
@Suite("订阅详情", .serialized)
@MainActor
struct UserSubscriptionDetailTests {
    /// 东八区的公历，和用户手机上的日历一样按本地日期算。
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .gmt
        return calendar
    }

    // MARK: - 价格变化

    @Test("同一种货币改了价格记一条，从生效日起算；换了货币不记；没变也不记")
    func recordsOnlyComparablePriceChanges() {
        let recorded = UserSubscriptionPriceHistory.recording(
            from: UserSubscriptionPrice(amount: 15, currencyCode: "CNY"),
            to: UserSubscriptionPrice(amount: 18, currencyCode: "CNY"),
            effectiveDay: 20261027,
            into: []
        )
        let expected: [UserSubscriptionPriceChange] = [
            UserSubscriptionPriceChange(effectiveDay: 20261027, previousAmount: 15, amount: 18, currencyCode: "CNY"),
        ]
        #expect(recorded == expected)
        #expect(recorded.first?.isIncrease == true)

        let currencyChanged = UserSubscriptionPriceHistory.recording(
            from: UserSubscriptionPrice(amount: 140, currencyCode: "CNY"),
            to: UserSubscriptionPrice(amount: 20, currencyCode: "USD"),
            effectiveDay: 20261027,
            into: recorded
        )
        #expect(currencyChanged == recorded)

        let unchanged = UserSubscriptionPriceHistory.recording(
            from: UserSubscriptionPrice(amount: 18, currencyCode: "CNY"),
            to: UserSubscriptionPrice(amount: 18, currencyCode: "CNY"),
            effectiveDay: 20261127,
            into: recorded
        )
        #expect(unchanged == recorded)
    }

    @Test("同一期里连着改几次只留一条，前价取第一次改之前的；改回原价时这一条去掉")
    func mergesEditsWithinTheSamePeriod() {
        let first = UserSubscriptionPriceHistory.recording(
            from: UserSubscriptionPrice(amount: 15, currencyCode: "CNY"),
            to: UserSubscriptionPrice(amount: 81, currencyCode: "CNY"),
            effectiveDay: 20261027,
            into: []
        )
        let corrected = UserSubscriptionPriceHistory.recording(
            from: UserSubscriptionPrice(amount: 81, currencyCode: "CNY"),
            to: UserSubscriptionPrice(amount: 18, currencyCode: "CNY"),
            effectiveDay: 20261027,
            into: first
        )
        let expected: [UserSubscriptionPriceChange] = [
            UserSubscriptionPriceChange(effectiveDay: 20261027, previousAmount: 15, amount: 18, currencyCode: "CNY"),
        ]
        #expect(corrected == expected)

        let reverted = UserSubscriptionPriceHistory.recording(
            from: UserSubscriptionPrice(amount: 18, currencyCode: "CNY"),
            to: UserSubscriptionPrice(amount: 15, currencyCode: "CNY"),
            effectiveDay: 20261027,
            into: corrected
        )
        #expect(reverted.isEmpty)
    }

    @Test("某一期的价格：之后最早生效那条的前价；都生效了就是现在的价格")
    func priceOnDayFollowsHistory() {
        let history: [UserSubscriptionPriceChange] = [
            UserSubscriptionPriceChange(effectiveDay: 20260501, previousAmount: 12, amount: 15, currencyCode: "CNY"),
            UserSubscriptionPriceChange(effectiveDay: 20261001, previousAmount: 15, amount: 18, currencyCode: "CNY"),
        ]
        let current = UserSubscriptionPrice(amount: 18, currencyCode: "CNY")
        #expect(UserSubscriptionPriceHistory.price(on: 20260401, history: history, current: current).amount == 12)
        #expect(UserSubscriptionPriceHistory.price(on: 20260501, history: history, current: current).amount == 15)
        #expect(UserSubscriptionPriceHistory.price(on: 20260930, history: history, current: current).amount == 15)
        #expect(UserSubscriptionPriceHistory.price(on: 20261001, history: history, current: current).amount == 18)
    }

    @Test("价格变化存成 JSON 往返不丢精度；坏掉的一条丢掉，其余照读")
    func priceHistoryJSONIsLenient() throws {
        let change = UserSubscriptionPriceChange(
            effectiveDay: 20261027,
            previousAmount: try #require(Decimal(string: "18.9")),
            amount: try #require(Decimal(string: "21.9")),
            currencyCode: "CNY"
        )
        let expected: [UserSubscriptionPriceChange] = [change]
        let data = try #require(UserSubscriptionPriceHistory.encode(expected))
        let decoded = UserSubscriptionPriceHistory.decode(data)
        #expect(decoded == expected)

        let mixed = Data("""
        [{"effectiveDay":20261027,"previousAmount":"18.9","amount":"21.9","currencyCode":"CNY"},
         {"effectiveDay":20261127,"previousAmount":"abc","amount":"1","currencyCode":"CNY"},
         {"effectiveDay":20261227,"previousAmount":"5","amount":"5","currencyCode":"CNY"}]
        """.utf8)
        let lenient = UserSubscriptionPriceHistory.decode(mixed)
        #expect(lenient == expected)
        #expect(UserSubscriptionPriceHistory.encode([]) == nil)
    }

    @Test("仓库：改了已有订阅的价格时自动记一条，从下一次扣费起算；新建时用带来的价格变化")
    func repositoryRecordsPriceChanges() throws {
        let fixture = try Fixture()
        let id = UUID()
        try fixture.save(id: id, amount: 15, chargeDay: 20261227, today: 20261215)
        #expect(try fixture.subscription(id).priceHistory.isEmpty)

        try fixture.save(id: id, amount: 18, chargeDay: 20261227, today: 20261215)
        let recorded = try fixture.subscription(id).priceHistory
        let expected: [UserSubscriptionPriceChange] = [
            UserSubscriptionPriceChange(effectiveDay: 20261227, previousAmount: 15, amount: 18, currencyCode: "CNY"),
        ]
        #expect(recorded == expected)

        // 只改名字不记
        try fixture.save(id: id, name: "爱奇艺 黄金 VIP", amount: 18, chargeDay: 20261227, today: 20261215)
        #expect(try fixture.subscription(id).priceHistory == expected)

        let newID = UUID()
        let carried: [UserSubscriptionPriceChange] = [
            UserSubscriptionPriceChange(effectiveDay: 20261003, previousAmount: 15, amount: 18, currencyCode: "CNY"),
        ]
        try fixture.save(id: newID, amount: 18, chargeDay: 20261227, today: 20261215, initialPriceHistory: carried)
        #expect(try fixture.subscription(newID).priceHistory == carried)
    }

    @Test("新建时带来的价格变化只在和保存的现价对得上时才留：改了预填的金额或币种就丢掉")
    func initialPriceHistoryIsKeptOnlyWhenItMatchesSavedPrice() throws {
        let fixture = try Fixture()
        let carried: [UserSubscriptionPriceChange] = [
            UserSubscriptionPriceChange(effectiveDay: 20261003, previousAmount: 19, amount: 25, currencyCode: "CNY"),
        ]

        // 现价和带来的变化对得上：保留
        let matchingID = UUID()
        try fixture.save(id: matchingID, amount: 25, chargeDay: 20261227, today: 20261215, initialPriceHistory: carried)
        #expect(try fixture.subscription(matchingID).priceHistory == carried)

        // 用户把预填的 25 改成 30：现价是 30，带来的「19 → 25」不再描述现价，不存
        let changedAmountID = UUID()
        try fixture.save(id: changedAmountID, amount: 30, chargeDay: 20261227, today: 20261215, initialPriceHistory: carried)
        let changedAmount = try fixture.subscription(changedAmountID)
        #expect(changedAmount.priceHistory.isEmpty)
        #expect(changedAmount.priceHistoryData == nil)

        // 带来的变化币种和账本币种不一样：同样不存
        let foreignCarried: [UserSubscriptionPriceChange] = [
            UserSubscriptionPriceChange(effectiveDay: 20261003, previousAmount: 19, amount: 25, currencyCode: "USD"),
        ]
        let changedCurrencyID = UUID()
        try fixture.save(
            id: changedCurrencyID, amount: 25, chargeDay: 20261227, today: 20261215, initialPriceHistory: foreignCarried
        )
        #expect(try fixture.subscription(changedCurrencyID).priceHistory.isEmpty)
    }

    @Test("删掉一条记错的价格变化，现在的价格不变")
    func deletingPriceChangeKeepsPrice() throws {
        let fixture = try Fixture()
        let id = UUID()
        try fixture.save(id: id, amount: 15, chargeDay: 20261227, today: 20261215)
        try fixture.save(id: id, amount: 18, chargeDay: 20261227, today: 20261215)
        let change = try #require(try fixture.subscription(id).priceHistory.first)

        try fixture.repository.deletePriceChange(change, id: id)

        let subscription = try fixture.subscription(id)
        #expect(subscription.priceHistory.isEmpty)
        #expect(subscription.priceHistoryData == nil)
        #expect(subscription.amount == 18)
    }

    @Test("存成已取消时改了价格不记价格变化，免得多一条永远不会生效的")
    func cancelledSaveDoesNotRecordPriceChange() throws {
        let fixture = try Fixture()
        let id = UUID()
        try fixture.save(id: id, amount: 15, chargeDay: 20261227, today: 20261215)

        try fixture.save(id: id, amount: 18, status: .cancelled, chargeDay: 20261227, today: 20261215)

        let subscription = try fixture.subscription(id)
        #expect(subscription.status == .cancelled)
        #expect(subscription.amount == 18)
        #expect(subscription.priceHistory.isEmpty)
    }

    // MARK: - 推算的扣费

    @Test("排期推算：订阅中的往前推、往后推都算；试用期不算；月末起扣的按月末扣")
    func scheduledDaysFollowSchedule() {
        let active = UserSubscriptionChargeHistory.scheduledDays(
            anchorDay: 20270115,
            frequency: .monthly,
            status: .active,
            from: 20261001,
            through: 20261215
        )
        let expectedActive: [Int] = [20261015, 20261115, 20261215]
        #expect(active == expectedActive)

        let trial = UserSubscriptionChargeHistory.scheduledDays(
            anchorDay: 20261101,
            frequency: .monthly,
            status: .trial,
            from: 20260901,
            through: 20261215
        )
        let expectedTrial: [Int] = [20261101, 20261201]
        #expect(trial == expectedTrial)

        let monthEnd = UserSubscriptionChargeHistory.scheduledDays(
            anchorDay: 20270131,
            frequency: .monthly,
            status: .active,
            from: 20261101,
            through: 20261231
        )
        let expectedMonthEnd: [Int] = [20261130, 20261231]
        #expect(monthEnd == expectedMonthEnd)

        #expect(UserSubscriptionChargeHistory.scheduledDays(
            anchorDay: 20261215,
            frequency: .monthly,
            status: .active,
            from: 20261216,
            through: 20261215
        ).isEmpty)
    }

    @Test("累计已付：从开始日推算到今天，涨价前按旧价；推算的写「约」")
    func estimatedTotalUsesPriceHistory() throws {
        let subscription = Self.subscription(amount: 25, anchorDay: 20261227, startDay: 20260827)
        subscription.priceHistory = [
            UserSubscriptionPriceChange(effectiveDay: 20261027, previousAmount: 19, amount: 25, currencyCode: "CNY"),
        ]

        let summary = UserSubscriptionChargeHistory.summary(
            for: subscription,
            postedCharges: [],
            hasAutoBookkeeping: false,
            today: 20261215,
            ledgerCurrencyCode: "CNY",
            latestRate: { _ in nil },
            calendar: calendar
        )

        let days = summary.records.map(\.day)
        let expectedDays: [Int] = [20261127, 20261027, 20260927, 20260827]
        #expect(days == expectedDays)
        let amounts = summary.records.map(\.ledgerAmount)
        let expectedAmounts: [Decimal] = [25, 25, 19, 19]
        #expect(amounts == expectedAmounts)
        #expect(summary.total == 88)
        #expect(summary.isEstimated)
        #expect(!summary.isSinceRecording)
        #expect(summary.records.allSatisfy { $0.isEstimated })
    }

    @Test("没填开始日：从记录这条订阅那天算起，标「记录以来」")
    func missingStartDayCountsSinceCreation() throws {
        let createdAt = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 20, hour: 10)))
        let subscription = Self.subscription(amount: 30, anchorDay: 20261227, createdAt: createdAt)

        let summary = UserSubscriptionChargeHistory.summary(
            for: subscription,
            postedCharges: [],
            hasAutoBookkeeping: false,
            today: 20261215,
            ledgerCurrencyCode: "CNY",
            latestRate: { _ in nil },
            calendar: calendar
        )

        let days = summary.records.map(\.day)
        let expectedDays: [Int] = [20261127, 20261027]
        #expect(days == expectedDays)
        #expect(summary.total == 60)
        #expect(summary.isSinceRecording)
    }

    @Test("开着自动记账：记下的流水算真实的，第一笔之前的几期推算补上；只有真实的不写「约」")
    func autoBookkeepingUsesPostedEntries() throws {
        let subscription = Self.subscription(amount: 30, anchorDay: 20270101, startDay: 20260901)
        let posted: [UserSubscriptionPostedCharge] = [
            UserSubscriptionPostedCharge(id: UUID(), day: 20261201, amount: 30, foreign: nil),
            UserSubscriptionPostedCharge(id: UUID(), day: 20261101, amount: 30, foreign: nil),
        ]

        let summary = UserSubscriptionChargeHistory.summary(
            for: subscription,
            postedCharges: posted,
            hasAutoBookkeeping: true,
            today: 20261215,
            ledgerCurrencyCode: "CNY",
            latestRate: { _ in nil },
            calendar: calendar
        )

        let estimatedFlags = summary.records.map(\.isEstimated)
        let expectedFlags: [Bool] = [false, false, true, true]
        #expect(estimatedFlags == expectedFlags)
        let days = summary.records.map(\.day)
        let expectedDays: [Int] = [20261201, 20261101, 20261001, 20260901]
        #expect(days == expectedDays)
        #expect(summary.total == 120)
        #expect(summary.isEstimated)

        let realOnly = UserSubscriptionChargeHistory.summary(
            for: Self.subscription(amount: 30, anchorDay: 20270101, startDay: 20261101),
            postedCharges: posted,
            hasAutoBookkeeping: true,
            today: 20261215,
            ledgerCurrencyCode: "CNY",
            latestRate: { _ in nil },
            calendar: calendar
        )
        #expect(realOnly.total == 60)
        #expect(!realOnly.isEstimated)
    }

    @Test("试用中还没扣过费；已取消的算到能用的最后一天")
    func trialAndCancelledBoundaries() {
        let trial = Self.subscription(amount: 140, status: .trial, anchorDay: 20261218, startDay: 20261204)
        let trialSummary = UserSubscriptionChargeHistory.summary(
            for: trial,
            postedCharges: [],
            hasAutoBookkeeping: false,
            today: 20261215,
            ledgerCurrencyCode: "CNY",
            latestRate: { _ in nil },
            calendar: calendar
        )
        #expect(trialSummary.records.isEmpty)
        #expect(trialSummary.total == 0)

        let cancelled = Self.subscription(
            amount: 30,
            status: .cancelled,
            anchorDay: 20260101,
            accessEndDay: 20261031,
            startDay: 20260801
        )
        let cancelledSummary = UserSubscriptionChargeHistory.summary(
            for: cancelled,
            postedCharges: [],
            hasAutoBookkeeping: false,
            today: 20261215,
            ledgerCurrencyCode: "CNY",
            latestRate: { _ in nil },
            calendar: calendar
        )
        let days = cancelledSummary.records.map(\.day)
        let expectedDays: [Int] = [20261001, 20260901, 20260801]
        #expect(days == expectedDays)
    }

    @Test("试用结束日之前不推算扣费：试用中转已取消、试用结束后改成订阅中，都不再把试用开始那天算成一期")
    func trialEndDaySkipsTrialPeriod() throws {
        // 按月扣、试用一个月：开始日是试用开始那天，扣费日（试用结束日）正好是开始日的下一个月
        let trialEnded = Self.subscription(
            amount: 30,
            status: .cancelled,
            anchorDay: 20261218,
            accessEndDay: 20261217,
            startDay: 20261118
        )
        trialEnded.trialEndDay = 20261218
        let cancelledSummary = UserSubscriptionChargeHistory.summary(
            for: trialEnded,
            postedCharges: [],
            hasAutoBookkeeping: false,
            today: 20261220,
            ledgerCurrencyCode: "CNY",
            latestRate: { _ in nil },
            calendar: calendar
        )
        #expect(cancelledSummary.records.isEmpty)
        #expect(cancelledSummary.total == 0)

        // 试用结束后改成订阅中：只从试用结束那天开始算
        let converted = Self.subscription(amount: 30, status: .active, anchorDay: 20261218, startDay: 20261118)
        converted.trialEndDay = 20261218
        let activeSummary = UserSubscriptionChargeHistory.summary(
            for: converted,
            postedCharges: [],
            hasAutoBookkeeping: false,
            today: 20261220,
            ledgerCurrencyCode: "CNY",
            latestRate: { _ in nil },
            calendar: calendar
        )
        let activeDays = activeSummary.records.map(\.day)
        let expectedActiveDays: [Int] = [20261218]
        #expect(activeDays == expectedActiveDays)
        #expect(activeSummary.total == 30)

        // 老数据没有试用结束日：保持原来的推算，试用开始那天仍会出现
        let legacy = Self.subscription(
            amount: 30,
            status: .cancelled,
            anchorDay: 20261218,
            accessEndDay: 20261217,
            startDay: 20261118
        )
        let legacySummary = UserSubscriptionChargeHistory.summary(
            for: legacy,
            postedCharges: [],
            hasAutoBookkeeping: false,
            today: 20261220,
            ledgerCurrencyCode: "CNY",
            latestRate: { _ in nil },
            calendar: calendar
        )
        let legacyDays = legacySummary.records.map(\.day)
        let expectedLegacyDays: [Int] = [20261118]
        #expect(legacyDays == expectedLegacyDays)

        // 排期本身：试用结束日之前的日期跳过，之后照常；无效的试用结束日当作没有
        let scheduled = UserSubscriptionChargeHistory.scheduledDays(
            anchorDay: 20261218,
            frequency: .monthly,
            status: .cancelled,
            from: 20261118,
            through: 20270118,
            trialEndDay: 20261218
        )
        let expectedScheduled: [Int] = [20261218, 20270118]
        #expect(scheduled == expectedScheduled)
        let invalidTrialEnd = UserSubscriptionChargeHistory.scheduledDays(
            anchorDay: 20261218,
            frequency: .monthly,
            status: .cancelled,
            from: 20261118,
            through: 20270118,
            trialEndDay: 20261399
        )
        let expectedWithoutTrialEnd: [Int] = [20261118, 20261218, 20270118]
        #expect(invalidTrialEnd == expectedWithoutTrialEnd)
    }

    @Test("月历和本月实扣：试用结束后转订阅中，试用期所在月份不再回推出扣费；没有试用结束日时照旧回推")
    func monthChargeDaysSkipTrialPeriod() {
        let converted = Self.subscription(amount: 30, status: .active, anchorDay: 20261218, startDay: 20261118)
        converted.trialEndDay = 20261218
        let novemberDays = converted.chargeDays(inYear: 2026, month: 11, today: 20261220)
        #expect(novemberDays.isEmpty)
        let decemberDays = converted.chargeDays(inYear: 2026, month: 12, today: 20261220)
        #expect(decemberDays.contains(20261218))

        // 老数据没有试用结束日：仍按原规则往回推出 11 月 18 日
        let legacy = Self.subscription(amount: 30, status: .active, anchorDay: 20261218, startDay: 20261118)
        let legacyNovemberDays = legacy.chargeDays(inYear: 2026, month: 11, today: 20261220)
        let expectedLegacyNovemberDays: [Int] = [20261118]
        #expect(legacyNovemberDays == expectedLegacyNovemberDays)
    }

    @Test("仓库：试用中的订阅保存时记下试用结束日，改扣费日跟着更新，之后转订阅中或取消都保留；没试用过的为空")
    func repositoryRecordsTrialEndDay() throws {
        let fixture = try Fixture()
        let trialID = UUID()
        try fixture.save(id: trialID, status: .trial, chargeDay: 20261218, today: 20261215)
        #expect(try fixture.subscription(trialID).trialEndDay == 20261218)

        // 试用中改了扣费日（试用结束日）：跟着改成新的日子
        try fixture.save(id: trialID, status: .trial, chargeDay: 20261220, today: 20261216)
        #expect(try fixture.subscription(trialID).trialEndDay == 20261220)

        // 之后改成订阅中：保留原来的试用结束日
        try fixture.save(id: trialID, status: .active, chargeDay: 20261220, today: 20261221)
        #expect(try fixture.subscription(trialID).trialEndDay == 20261220)

        // 老订阅当时是试用中、没有试用结束日，改成已取消时补记上
        let legacyID = UUID()
        try fixture.save(id: legacyID, status: .active, chargeDay: 20261218, today: 20261118)
        let context = ModelContext(fixture.container)
        let stored = try #require(try context.userSubscription(id: legacyID))
        stored.statusRawValue = UserSubscriptionStatus.trial.rawValue
        try context.save()
        try fixture.repository.markCancelled(id: legacyID, today: 20261215, calendar: calendar)
        #expect(try fixture.subscription(legacyID).trialEndDay == 20261218)

        // 新建就是订阅中的没有试用结束日
        let activeID = UUID()
        try fixture.save(id: activeID, chargeDay: 20261227, today: 20261215)
        #expect(try fixture.subscription(activeID).trialEndDay == nil)
    }

    @Test("试用中改成订阅中、扣费日选在试用结束日之前：试用结束日收紧到扣费日，月历照样显示这笔扣费")
    func repositoryClampsTrialEndDayToEarlierChargeDay() throws {
        let fixture = try Fixture()
        let earlyID = UUID()
        try fixture.save(id: earlyID, status: .trial, chargeDay: 20261218, today: 20261210)
        try fixture.save(id: earlyID, status: .active, chargeDay: 20261215, today: 20261210)
        let early = try fixture.subscription(earlyID)
        #expect(early.trialEndDay == 20261215)
        let decemberDays: [Int] = early.chargeDays(inYear: 2026, month: 12, today: 20261216)
        #expect(decemberDays.contains(20261215))

        // 扣费日在试用结束日之后：试用结束日不动
        let lateID = UUID()
        try fixture.save(id: lateID, status: .trial, chargeDay: 20261218, today: 20261210)
        try fixture.save(id: lateID, status: .active, chargeDay: 20261220, today: 20261210)
        #expect(try fixture.subscription(lateID).trialEndDay == 20261218)
    }

    @Test("订了多久：已取消的算到能用的最后一天，不截到今天；累计已付的结束日仍截到今天；其余都是今天")
    func durationEndDayIsNotClampedToToday() {
        let today = 20261215
        let cancelled = Self.subscription(
            status: .cancelled,
            anchorDay: 20260101,
            accessEndDay: 20270115,
            startDay: 20260801
        )
        #expect(UserSubscriptionChargeHistory.durationEndDay(for: cancelled, today: today, calendar: calendar) == 20270115)
        #expect(UserSubscriptionChargeHistory.endDay(for: cancelled, today: today, calendar: calendar) == today)

        let active = Self.subscription(anchorDay: 20261227, startDay: 20260801)
        #expect(UserSubscriptionChargeHistory.durationEndDay(for: active, today: today, calendar: calendar) == today)
        #expect(UserSubscriptionChargeHistory.endDay(for: active, today: today, calendar: calendar) == today)
    }

    @Test("外币订阅：推算的每期按今天的汇率折成主货币，记录里留着原币")
    func foreignCurrencyEstimate() {
        let subscription = Self.subscription(amount: 140, anchorDay: 20261220, startDay: 20261020)
        subscription.setForeignAmount(ForeignAmount(amount: 20, currencyCode: "USD", rate: 7))

        let summary = UserSubscriptionChargeHistory.summary(
            for: subscription,
            postedCharges: [],
            hasAutoBookkeeping: false,
            today: 20261215,
            ledgerCurrencyCode: "CNY",
            latestRate: { $0 == "USD" ? Decimal(string: "7.16") : nil },
            calendar: calendar
        )

        #expect(summary.records.count == 2)
        #expect(summary.records.first?.price == UserSubscriptionPrice(amount: 20, currencyCode: "USD"))
        #expect(summary.records.first?.ledgerAmount == Decimal(string: "143.2"))
    }

    @Test("订了多久按年、月、日拆开")
    func durationComponents() {
        let parts = UserSubscriptionChargeHistory.duration(from: 20250915, to: 20261215, calendar: calendar)
        #expect(parts.year == 1)
        #expect(parts.month == 3)
        #expect(parts.day == 0)
        let none = UserSubscriptionChargeHistory.duration(from: 20261216, to: 20261215, calendar: calendar)
        #expect(none.year == 0)
    }

    // MARK: - 详情页文字

    @Test("状态那一句：几天后扣费、今天扣用账本红、试用 3 天内用账本红、已取消写能用到哪天")
    func statusLines() {
        let locale = Locale(identifier: "zh-Hans")
        let active = UserSubscriptionDetailPresentation.statusLine(
            for: Self.subscription(anchorDay: 20261227),
            today: 20261215,
            locale: locale,
            calendar: calendar
        )
        #expect(active.text.hasPrefix("12 天后扣费"))
        #expect(!active.isUrgent)

        let dueToday = UserSubscriptionDetailPresentation.statusLine(
            for: Self.subscription(anchorDay: 20261215),
            today: 20261215,
            locale: locale,
            calendar: calendar
        )
        #expect(dueToday.isUrgent)

        let trial = UserSubscriptionDetailPresentation.statusLine(
            for: Self.subscription(status: .trial, anchorDay: 20261218),
            today: 20261215,
            locale: locale,
            calendar: calendar
        )
        #expect(trial.text.hasPrefix("试用还剩 3 天"))
        #expect(trial.isUrgent)

        let cancelled = UserSubscriptionDetailPresentation.statusLine(
            for: Self.subscription(status: .cancelled, anchorDay: 20261201, accessEndDay: 20261231),
            today: 20261215,
            locale: locale,
            calendar: calendar
        )
        #expect(cancelled.text.hasPrefix("已取消 · 能用到"))
    }

    // MARK: - 我已取消

    @Test("我已取消：状态变成已取消，能用到下一次扣费前一天，不再提醒，规则今天以后不再记；撤销后都还原")
    func quickCancelAndUndo() throws {
        let fixture = try Fixture()
        let id = UUID()
        let ruleID = try #require(try fixture.save(
            id: id,
            amount: 30,
            chargeDay: 20261227,
            reminderDaysBefore: 3,
            linked: true,
            today: 20261215
        ))
        let before = try fixture.subscription(id)
        #expect(UserSubscriptionQuickCancel.isAvailable(for: before, today: 20261215))

        let revert = try fixture.repository.markCancelled(id: id, today: 20261215, calendar: calendar)

        let cancelled = try fixture.subscription(id)
        #expect(cancelled.status == .cancelled)
        #expect(cancelled.accessEndDay == 20261226)
        #expect(cancelled.reminderDaysBefore == nil)
        #expect(cancelled.anchorDay == 20261227)
        #expect(try fixture.rule(ruleID).endDay == 20261215)
        #expect(!UserSubscriptionQuickCancel.isAvailable(for: cancelled, today: 20261215))
        #expect(throws: UserSubscriptionRepositoryError.invalidInput) {
            try fixture.repository.markCancelled(id: id, today: 20261215, calendar: calendar)
        }

        try fixture.repository.undo(revert)

        let restored = try fixture.subscription(id)
        #expect(restored.status == .active)
        #expect(restored.accessEndDay == nil)
        #expect(restored.reminderDaysBefore == 3)
        #expect(try fixture.rule(ruleID).endDay == nil)
    }

    @Test("试用中点我已取消：能用到试用结束前一天")
    func quickCancelDuringTrial() throws {
        let fixture = try Fixture()
        let id = UUID()
        try fixture.save(id: id, status: .trial, chargeDay: 20261218, today: 20261215)

        try fixture.repository.markCancelled(id: id, today: 20261215, calendar: calendar)

        #expect(try fixture.subscription(id).accessEndDay == 20261217)
    }

    // MARK: - 开始日

    @Test("开始日：编辑页带来的新值写进去，AI 修改时沿用；单独改、清掉都行；无效日期不收")
    func startDayEdits() throws {
        let fixture = try Fixture()
        let id = UUID()
        try fixture.save(id: id, chargeDay: 20261227, today: 20261215, startDay: .set(20250927))
        #expect(try fixture.subscription(id).startDay == 20250927)

        try fixture.save(id: id, amount: 31, chargeDay: 20261227, today: 20261215, startDay: .keep)
        #expect(try fixture.subscription(id).startDay == 20250927)

        try fixture.repository.setStartDay(20250901, id: id)
        #expect(try fixture.subscription(id).startDay == 20250901)
        try fixture.repository.setStartDay(nil, id: id)
        #expect(try fixture.subscription(id).startDay == nil)

        #expect(throws: UserSubscriptionRepositoryError.invalidInput) {
            try fixture.repository.setStartDay(20251331, id: id)
        }
        #expect(throws: UserSubscriptionRepositoryError.invalidInput) {
            try fixture.save(id: id, chargeDay: 20261227, today: 20261215, startDay: .set(20250230))
        }
    }

    @Test("来自更新版本的订阅：单独改开始日、删价格变化都不收，开始日和价格变化保持原样")
    func newerVersionSubscriptionRejectsDetailEdits() throws {
        let fixture = try Fixture()
        let id = UUID()
        try fixture.save(id: id, amount: 15, chargeDay: 20261227, today: 20261215, startDay: .set(20250927))
        try fixture.save(id: id, amount: 18, chargeDay: 20261227, today: 20261215)
        let history = try fixture.subscription(id).priceHistory
        let change = try #require(history.first)

        // 模拟更新版本同步来的排期：这一版不认识
        let context = ModelContext(fixture.container)
        let stored = try #require(try context.userSubscription(id: id))
        stored.frequencyRawValue = "fortnightly-future"
        try context.save()
        #expect(try fixture.subscription(id).isFromNewerVersion)

        #expect(throws: UserSubscriptionRepositoryError.invalidInput) {
            try fixture.repository.setStartDay(20250901, id: id)
        }
        #expect(throws: UserSubscriptionRepositoryError.invalidInput) {
            try fixture.repository.setStartDay(nil, id: id)
        }
        #expect(throws: UserSubscriptionRepositoryError.invalidInput) {
            try fixture.repository.deletePriceChange(change, id: id)
        }

        let unchanged = try fixture.subscription(id)
        #expect(unchanged.startDay == 20250927)
        #expect(unchanged.priceHistory == history)
    }

    @Test("账本里找到的加入：开始日取最早一笔，变过价的带上一条价格变化")
    func ledgerDraftCarriesStartDayAndPriceChange() {
        let candidate = UserSubscriptionLedgerCandidate(
            key: "iqiyi",
            name: "爱奇艺",
            amount: 25,
            foreign: nil,
            previousAmount: 19,
            priceChangedDay: 20261027,
            frequency: .monthly,
            occurrenceCount: 4,
            lastChargeDay: 20261127,
            nextChargeDay: 20261227,
            accountID: UUID(),
            categoryKey: nil,
            firstChargeDay: 20260827
        )

        let draft = UserSubscriptionLedgerScan.draft(for: candidate, account: nil, ledgerCurrencyCode: "CNY")

        #expect(draft.startDay == 20260827)
        let expected: [UserSubscriptionPriceChange] = [
            UserSubscriptionPriceChange(effectiveDay: 20261027, previousAmount: 19, amount: 25, currencyCode: "CNY"),
        ]
        #expect(draft.priceHistory == expected)
    }

    @Test("识别疑似订阅时记下规律里最早的一笔")
    func detectorReportsFirstChargeDay() {
        let accountID = UUID()
        let expenses = [20260815, 20260915, 20261015, 20261115].map { day in
            UserSubscriptionLedgerExpense(
                day: day,
                amount: 25,
                foreign: nil,
                note: "爱奇艺会员",
                accountID: accountID,
                categoryKey: ExpenseCategory.entertainment.rawValue
            )
        }
        let candidates = UserSubscriptionLedgerDetector.candidates(
            expenses: expenses,
            existingNames: [],
            dismissedKeys: [],
            today: 20261201
        )
        #expect(candidates.first?.firstChargeDay == 20260815)
    }

    // MARK: - 同步与备份

    @Test("开始日和价格变化跟着备份、同步走；没用到的订阅内容里没有这两项，哈希不变")
    func newFieldsRoundTripAndAreOmittedWhenEmpty() throws {
        let fixture = try Fixture()
        let id = UUID()
        try fixture.save(id: id, amount: 15, chargeDay: 20261227, today: 20261215, startDay: .set(20250927))
        try fixture.save(id: id, amount: 18, chargeDay: 20261227, today: 20261215)
        let source = try fixture.subscription(id)

        let record = try #require(try SyncPayloadCoder.record(for: source))
        let object = try #require(try JSONSerialization.jsonObject(with: record.payload) as? [String: Any])
        #expect(object["startDay"] as? Int == 20250927)
        #expect((object["priceHistory"] as? [Any])?.count == 1)

        let decoded = try BackupFileEncoding.makeDecoder().decode(BackupSubscription.self, from: record.payload)
        let restored = try decoded.validatedSubscription()
        #expect(restored.startDay == 20250927)
        #expect(restored.priceHistory == source.priceHistory)

        let plainID = UUID()
        try fixture.save(id: plainID, amount: 15, chargeDay: 20261227, today: 20261215)
        let plain = try #require(try SyncPayloadCoder.record(for: try fixture.subscription(plainID)))
        let plainObject = try #require(try JSONSerialization.jsonObject(with: plain.payload) as? [String: Any])
        #expect(plainObject["startDay"] == nil)
        #expect(plainObject["priceHistory"] == nil)
    }

    @Test("试用结束日跟着备份、同步走；没用到的订阅内容里没有这一项，哈希不变；写错了当作没有")
    func trialEndDayRoundTripsAndIsOmittedWhenEmpty() throws {
        let fixture = try Fixture()
        let trialID = UUID()
        try fixture.save(id: trialID, status: .trial, chargeDay: 20261218, today: 20261215)
        let source = try fixture.subscription(trialID)

        let record = try #require(try SyncPayloadCoder.record(for: source))
        let object = try #require(try JSONSerialization.jsonObject(with: record.payload) as? [String: Any])
        #expect(object["trialEndDay"] as? Int == 20261218)

        let decoded = try BackupFileEncoding.makeDecoder().decode(BackupSubscription.self, from: record.payload)
        let restored = try decoded.validatedSubscription()
        #expect(restored.trialEndDay == 20261218)

        let activeID = UUID()
        try fixture.save(id: activeID, chargeDay: 20261227, today: 20261215)
        let plain = try #require(try SyncPayloadCoder.record(for: try fixture.subscription(activeID)))
        let plainObject = try #require(try JSONSerialization.jsonObject(with: plain.payload) as? [String: Any])
        #expect(plainObject["trialEndDay"] == nil)

        let payload = Data("""
        {"id":"7C1C3D9E-8B5A-4E7F-9D3A-2B1C0A9F8E7D","name":"iCloud+","amount":"6","frequency":"monthly",
         "anchorDay":20261210,"category":"cloud","channel":"appStore","status":"trial","accessEndDay":null,
         "reminderDaysBefore":null,"note":null,"recurringRuleID":null,
         "createdAt":"2026-11-01T00:00:00.000Z","updatedAt":"2026-11-01T00:00:00.000Z","trialEndDay":20261399}
        """.utf8)
        let badDate = try BackupFileEncoding.makeDecoder().decode(BackupSubscription.self, from: payload)
        let badSubscription = try badDate.validatedSubscription()
        #expect(badSubscription.trialEndDay == nil)
    }

    @Test("旧版本推来的订阅没有新字段时读成空；开始日写错了当作没填，不让整条失败")
    func olderPayloadsDecodeWithoutNewFields() throws {
        let payload = Data("""
        {"id":"7C1C3D9E-8B5A-4E7F-9D3A-2B1C0A9F8E7D","name":"iCloud+","amount":"6","frequency":"monthly",
         "anchorDay":20261210,"category":"cloud","channel":"appStore","status":"active","accessEndDay":null,
         "reminderDaysBefore":null,"note":null,"recurringRuleID":null,
         "createdAt":"2026-11-01T00:00:00.000Z","updatedAt":"2026-11-01T00:00:00.000Z","startDay":20261399}
        """.utf8)
        let decoded = try BackupFileEncoding.makeDecoder().decode(BackupSubscription.self, from: payload)
        #expect(decoded.priceHistory.isEmpty)
        let subscription = try decoded.validatedSubscription()
        #expect(subscription.startDay == nil)
        #expect(subscription.priceHistoryData == nil)
    }

    // MARK: - 提醒与通知

    @Test("提醒：当天也能选；几点提醒按设置；App Store 试用的提醒正文说 24 小时")
    func reminderTimeAndOptions() throws {
        #expect(UserSubscriptionReminderOption.daysBefore.contains(0))
        #expect(UserSubscriptionReminderOption.trialAutoDaysBefore(channel: .appStore) == 2)
        #expect(UserSubscriptionReminderOption.trialAutoDaysBefore(channel: .alipay) == 1)

        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12)))
        let sameDay = Self.subscription(anchorDay: 20261205, reminderDaysBefore: 0)
        let trial = Self.subscription(status: .trial, anchorDay: 20261210, reminderDaysBefore: 2)

        let plans = UserSubscriptionReminder.plans(
            for: [sameDay, trial],
            now: now,
            calendar: calendar,
            fireMinutes: 20 * 60 + 30
        )

        let sameDayPlan = try #require(plans.first { $0.subscriptionID == sameDay.id })
        #expect(sameDayPlan.fireComponents.day == 5)
        #expect(sameDayPlan.fireComponents.hour == 20)
        #expect(sameDayPlan.fireComponents.minute == 30)
        let trialPlan = try #require(plans.first { $0.subscriptionID == trial.id && $0.isTrialEnd })
        #expect(trialPlan.isAppStore)
        #expect(trialPlan.fireComponents.day == 8)
    }

    @Test("提醒设置：没设过时 9 点、不提醒；超出范围的当作不提醒")
    func reminderPreferences() throws {
        let suiteName = "UserSubscriptionDetailTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(UserSubscriptionReminderPreferences.fireMinutes(in: defaults) == 9 * 60)
        #expect(UserSubscriptionReminderPreferences.defaultDaysBefore(in: defaults) == nil)

        defaults.set(7 * 60 + 45, forKey: UserSubscriptionReminderPreferences.minutesKey)
        defaults.set(3, forKey: UserSubscriptionReminderPreferences.defaultDaysBeforeKey)
        #expect(UserSubscriptionReminderPreferences.fireMinutes(in: defaults) == 7 * 60 + 45)
        #expect(UserSubscriptionReminderPreferences.defaultDaysBefore(in: defaults) == 3)

        defaults.set(UserSubscriptionReminderPreferences.noneValue, forKey: UserSubscriptionReminderPreferences.defaultDaysBeforeKey)
        #expect(UserSubscriptionReminderPreferences.defaultDaysBefore(in: defaults) == nil)
        #expect(UserSubscriptionReminderPreferences.clampedMinutes(5000) == 24 * 60 - 1)
    }

    @Test("点通知：订阅提醒打开详情，「去取消」展开怎么退订，「留着」不打开；每日记账提醒不打开详情")
    func notificationResponsesOpenDetail() {
        let id = UUID()
        let userInfo: [AnyHashable: Any] = [UserSubscriptionReminder.subscriptionIDKey: id.uuidString.lowercased()]

        let tapped = UserSubscriptionOpenRequest.make(userInfo: userInfo, actionIdentifier: UNNotificationDefaultActionIdentifier)
        #expect(tapped?.subscriptionID == id)
        #expect(tapped?.expandsCancelGuide == false)

        let cancel = UserSubscriptionOpenRequest.make(
            userInfo: userInfo,
            actionIdentifier: UserSubscriptionReminder.cancelActionIdentifier
        )
        #expect(cancel?.expandsCancelGuide == true)

        #expect(UserSubscriptionOpenRequest.make(
            userInfo: userInfo,
            actionIdentifier: UserSubscriptionReminder.keepActionIdentifier
        ) == nil)
        #expect(UserSubscriptionOpenRequest.make(userInfo: [:], actionIdentifier: UNNotificationDefaultActionIdentifier) == nil)
    }

    @Test("App 在前台：订阅提醒弹横幅，每日记账提醒照旧不弹")
    func foregroundPresentation() {
        let subscriptionOptions = AppNotificationDelegate.foregroundPresentation(
            forIdentifier: "\(UserSubscriptionReminder.identifierPrefix)abc.20261227"
        )
        #expect(subscriptionOptions.contains(.banner))
        #expect(AppNotificationDelegate.foregroundPresentation(forIdentifier: BookkeepingReminder.identifier(at: 0)).isEmpty)
    }

    // MARK: - 怎么退订

    @Test("怎么退订：App Store 打开订阅管理，支付宝、微信打开 App，官网信用卡知道官网时才给按钮，其他只给做法")
    func cancelGuides() {
        #expect(UserSubscriptionCancelGuide.guide(for: .appStore, website: nil).link == .appStore)
        if case .app = UserSubscriptionCancelGuide.guide(for: .alipay, website: nil).link {} else {
            Issue.record("支付宝应该给打开 App 的按钮")
        }
        if case .app = UserSubscriptionCancelGuide.guide(for: .wechat, website: nil).link {} else {
            Issue.record("微信应该给打开 App 的按钮")
        }
        #expect(UserSubscriptionCancelGuide.guide(for: .card, website: nil).link == nil)
        #expect(UserSubscriptionCancelGuide.guide(for: .card, website: "cursor.com").link != nil)
        #expect(UserSubscriptionCancelGuide.guide(for: .other, website: "cursor.com").link == nil)

        #expect(UserSubscriptionCancelGuide.websiteURL("cursor.com")?.absoluteString == "https://cursor.com")
        #expect(UserSubscriptionCancelGuide.websiteURL("aliyun.com/product/ecs")?.absoluteString == "https://aliyun.com/product/ecs")
        #expect(UserSubscriptionCancelGuide.websiteURL(" ") == nil)
        #expect(UserSubscriptionCancelGuide.websiteURL("ftp://example.com") == nil)
    }

    @Test("带撤销按钮的轻提示多留一会儿")
    func actionToastStaysLonger() {
        let toast = AppToast.success(
            "已记为已取消",
            action: AppToast.Action(title: "撤销", accessibilityIdentifier: "undo") {}
        )
        #expect(toast.duration == .seconds(4))
        #expect(toast.action?.title == "撤销")
    }

    // MARK: - 夹具

    /// 构造一条还没插入 context 的订阅。
    private static func subscription(
        amount: Decimal = 30,
        status: UserSubscriptionStatus = .active,
        anchorDay: Int,
        accessEndDay: Int? = nil,
        reminderDaysBefore: Int? = nil,
        startDay: Int? = nil,
        createdAt: Date = Date(timeIntervalSince1970: 1_790_000_000)
    ) -> UserSubscription {
        UserSubscription(
            id: UUID(),
            name: "爱奇艺 VIP",
            amount: amount,
            frequencyRawValue: RecurringFrequency.monthly.rawValue,
            anchorDay: anchorDay,
            categoryRawValue: UserSubscriptionCategory.media.rawValue,
            channelRawValue: UserSubscriptionChannel.appStore.rawValue,
            statusRawValue: status.rawValue,
            accessEndDay: accessEndDay,
            reminderDaysBefore: reminderDaysBefore,
            note: nil,
            recurringRuleID: nil,
            createdAt: createdAt,
            updatedAt: createdAt,
            startDay: startDay
        )
    }

    /// 隔离的内存容器，带一个人民币现金账户。
    @MainActor
    private struct Fixture {
        let container: ModelContainer
        let repository: LocalUserSubscriptionRepository
        let accountID: UUID

        init() throws {
            container = try AccountDataContainer.inMemory().modelContainer
            repository = LocalUserSubscriptionRepository(container: container)
            accountID = UUID()
            let context = ModelContext(container)
            context.insert(
                Account(
                    id: accountID,
                    typeRawValue: AccountType.cash.rawValue,
                    templateID: nil,
                    name: "现金",
                    note: nil,
                    lastFourDigits: nil,
                    balance: 1000,
                    currencyCode: "CNY",
                    createdAt: .now,
                    updatedAt: .now
                )
            )
            try context.save()
        }

        /// 用表单的方式保存一条订阅，返回它管理的规则。
        @discardableResult
        func save(
            id: UUID,
            name: String = "爱奇艺 VIP",
            amount: Decimal = 30,
            status: UserSubscriptionStatus = .active,
            chargeDay: Int,
            reminderDaysBefore: Int? = nil,
            linked: Bool = false,
            today: Int,
            startDay: UserSubscriptionOptionalEdit<Int> = .keep,
            initialPriceHistory: [UserSubscriptionPriceChange] = []
        ) throws -> UUID? {
            try repository.save(
                UserSubscriptionInput(
                    id: id,
                    name: name,
                    amount: amount,
                    frequency: .monthly,
                    chargeDay: chargeDay,
                    category: .media,
                    channel: .alipay,
                    status: status,
                    accessEndDay: nil,
                    reminderDaysBefore: reminderDaysBefore,
                    note: "",
                    bookkeeping: linked
                        ? UserSubscriptionBookkeeping(
                            accountID: accountID,
                            categoryKey: ExpenseCategory.entertainment.rawValue
                        )
                        : nil,
                    deletesRuleWhenUnlinking: false,
                    startDay: startDay,
                    initialPriceHistory: initialPriceHistory
                ),
                today: today
            )
        }

        func subscription(_ id: UUID) throws -> UserSubscription {
            try #require(try ModelContext(container).userSubscription(id: id))
        }

        func rule(_ id: UUID) throws -> RecurringRule {
            try #require(try ModelContext(container).recurringRule(id: id))
        }
    }
}
