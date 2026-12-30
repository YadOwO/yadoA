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
        let expectedSeptember: [Int] = [20260915]
        #expect(september == expectedSeptember)
        #expect(october.isEmpty)

        let reminders: [Int] = UserSubscriptionSchedule.chargeDays(from: 20261201, count: 2, anchorDay: 20261201, frequency: .triennially)
        let expectedReminders: [Int] = [20261201, 20291201]
        #expect(reminders == expectedReminders)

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
        let expectedRawValues: [String] = ["bimonthly", "semiannually", "biennially", "triennially"]
        #expect(rawValues == expectedRawValues)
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

    // MARK: - 概览

    @Test("在扣费的订阅不到 4 个时不画卡叠；已取消的不算")
    func upcomingFanNeedsFourCharging() {
        let today = 20261201
        let three = (0 ..< 3).map { Self.subscription(name: "订阅\($0)", anchorDay: 20261210 + $0) }
        let cancelled = Self.subscription(name: "已取消", status: .cancelled, anchorDay: 20261110, accessEndDay: 20261209)
        let trial = Self.subscription(name: "试用", status: .trial, anchorDay: 20261220)
        #expect(!UserSubscriptionListPresentation.showsUpcomingFan(subscriptions: three, today: today))
        #expect(!UserSubscriptionListPresentation.showsUpcomingFan(subscriptions: three + [cancelled], today: today))
        #expect(UserSubscriptionListPresentation.showsUpcomingFan(subscriptions: three + [trial], today: today))
    }

    @Test("过了能用的日子的已取消订阅收进「已结束」，还能用的留在主列表")
    func endedGroupSplitsExpired() throws {
        let calendar = try Self.calendar()
        let today = 20261215
        let active = Self.subscription(name: "视频", anchorDay: 20261220)
        let usable = Self.subscription(name: "还能用", status: .cancelled, anchorDay: 20261101, accessEndDay: 20261231)
        let expired = Self.subscription(name: "已到期", status: .cancelled, anchorDay: 20260901, accessEndDay: 20260930)
        expired.createdAt = try #require(TransactionDay.date(from: 20260801, calendar: calendar))
        let all = [expired, usable, active]
        let rows = UserSubscriptionListPresentation.rows(
            subscriptions: all,
            existingRuleIDs: [],
            today: today,
            ledgerCurrencyCode: "CNY",
            locale: Locale(identifier: "zh-Hans"),
            calendar: calendar
        )
        let sections = UserSubscriptionListPresentation.overviewSections(
            rows: rows,
            subscriptions: all,
            today: today,
            ledgerCurrencyCode: "CNY",
            calendar: calendar
        )
        let currentTitles: [String] = sections.current.map(\.title)
        let expectedCurrent: [String] = ["视频", "还能用"]
        #expect(currentTitles == expectedCurrent)
        let ended = try #require(sections.ended)
        let endedTitles: [String] = ended.rows.map(\.title)
        let expectedEnded: [String] = ["已到期"]
        #expect(endedTitles == expectedEnded)
        // 9 月 30 日之后本该扣 10 月 1 日、11 月 1 日、12 月 1 日三期
        #expect(ended.savedAmount == 90)

        let noEnded = UserSubscriptionListPresentation.overviewSections(
            rows: rows.filter { $0.title != "已到期" },
            subscriptions: [active, usable],
            today: today,
            ledgerCurrencyCode: "CNY",
            calendar: calendar
        )
        #expect(noEnded.ended == nil)
        #expect(noEnded.current.count == 2)
    }

    @Test("省下的钱：从能用到的那天和添加那天里晚的一天之后算起，到今天为止")
    func savedAmountStartsAfterLaterOfAccessEndAndCreation() throws {
        let calendar = try Self.calendar()
        let today = 20261215

        // 取消以后才记进来的：只算 11 月 10 日添加以后的 12 月 1 日一期
        let addedLate = Self.subscription(amount: 30, status: .cancelled, anchorDay: 20260901, accessEndDay: 20260930)
        addedLate.createdAt = try #require(TransactionDay.date(from: 20261110, calendar: calendar))
        #expect(Self.saved(addedLate, today: today, calendar: calendar) == 30)

        // 排期起始日晚于能用到的日子：往回推，10 月 1 日、11 月 1 日、12 月 1 日都算
        let anchorLater = Self.subscription(amount: 30, status: .cancelled, anchorDay: 20261201, accessEndDay: 20260930)
        anchorLater.createdAt = try #require(TransactionDay.date(from: 20260801, calendar: calendar))
        #expect(Self.saved(anchorLater, today: today, calendar: calendar) == 90)

        // 今天正好是本该扣费的日子，今天也算
        let dueToday = Self.subscription(amount: 25, status: .cancelled, anchorDay: 20261115, accessEndDay: 20261114)
        dueToday.createdAt = try #require(TransactionDay.date(from: 20261001, calendar: calendar))
        #expect(Self.saved(dueToday, today: today, calendar: calendar) == 50)

        // 刚过能用的日子、下一期还没到：已结束，但省下 0
        let justEnded = Self.subscription(amount: 30, status: .cancelled, anchorDay: 20261116, accessEndDay: 20261214)
        justEnded.createdAt = try #require(TransactionDay.date(from: 20261001, calendar: calendar))
        #expect(justEnded.phase(today: today) == .expired)
        #expect(Self.saved(justEnded, today: today, calendar: calendar) == 0)

        // 还能用的、订阅中的不算省下
        let usable = Self.subscription(amount: 30, status: .cancelled, anchorDay: 20261101, accessEndDay: 20261231)
        #expect(Self.saved(usable, today: today, calendar: calendar) == 0)
        let active = Self.subscription(amount: 30, anchorDay: 20261101)
        #expect(Self.saved(active, today: today, calendar: calendar) == 0)
    }

    @Test("省下的钱按最后的价格、主货币算；外币按今天的汇率；新周期也能算")
    func savedAmountUsesLatestRateAndMoreCycles() throws {
        let calendar = try Self.calendar()
        let today = 20261215
        let chatGPT = Self.subscription(amount: 140, status: .cancelled, anchorDay: 20260915, accessEndDay: 20261014)
        chatGPT.setForeignAmount(ForeignAmount(amount: 20, currencyCode: "USD", rate: Decimal(string: "7.0")!))
        chatGPT.createdAt = try #require(TransactionDay.date(from: 20260901, calendar: calendar))
        let latestRate: (String) -> Decimal? = { $0 == "USD" ? Decimal(string: "7.2") : nil }
        // 10 月 15 日、11 月 15 日、12 月 15 日三期，每期 $20 × 7.2
        let saved = UserSubscriptionListPresentation.savedAmount(
            for: chatGPT,
            today: today,
            ledgerCurrencyCode: "CNY",
            latestRate: latestRate,
            calendar: calendar
        )
        #expect(saved == 432)

        let insurance = Self.subscription(amount: 600, frequency: .semiannually, status: .cancelled, anchorDay: 20250601, accessEndDay: 20251130)
        insurance.createdAt = try #require(TransactionDay.date(from: 20250501, calendar: calendar))
        // 12 月 1 日、6 月 1 日、12 月 1 日三期
        #expect(Self.saved(insurance, today: today, calendar: calendar) == 1800)
    }

    // MARK: - 首页的扣费那一行

    @Test("首页：今天要扣的优先，没有才写明天；同一天几个时合计，点开排在最前面的")
    func homeChargePrefersToday() {
        let today = 20261215
        let tomorrowA = Self.subscription(name: "Netflix", amount: 68, anchorDay: 20261116)
        let tomorrowB = Self.subscription(name: "Claude", amount: 140, anchorDay: 20261216)
        let todayOne = Self.subscription(name: "iCloud+", amount: 21, anchorDay: 20261115)

        let both = HomeSubscriptionCharge.make(
            subscriptions: [tomorrowA, todayOne, tomorrowB],
            rules: [],
            today: today,
            ledgerCurrencyCode: "CNY"
        )
        #expect(both?.day == .today)
        #expect(both?.firstName == "iCloud+")
        #expect(both?.count == 1)
        #expect(both?.totalAmount == 21)

        let tomorrowOnly = HomeSubscriptionCharge.make(
            subscriptions: [tomorrowA, tomorrowB],
            rules: [],
            today: today,
            ledgerCurrencyCode: "CNY"
        )
        #expect(tomorrowOnly?.day == .tomorrow)
        #expect(tomorrowOnly?.count == 2)
        #expect(tomorrowOnly?.totalAmount == 208)
        #expect(tomorrowOnly?.firstName == "Claude")
        #expect(tomorrowOnly?.subscriptionID == tomorrowB.id)
    }

    @Test("首页：自动记账已经记过今天这一期的不再提；试用明天结束的算；已取消、3 天以后的不算")
    func homeChargeSkipsPostedAndInactive() {
        let today = 20261215
        let posted = Self.subscription(name: "已记账", amount: 30, anchorDay: 20261115)
        let rule = Self.rule(nextDueDay: 20270115)
        posted.recurringRuleID = rule.id
        let trialEnds = Self.subscription(name: "试用", amount: 99, status: .trial, anchorDay: 20261216)
        let cancelled = Self.subscription(name: "已取消", status: .cancelled, anchorDay: 20261116, accessEndDay: 20261231)
        let later = Self.subscription(name: "4 天后", anchorDay: 20261219)

        let charge = HomeSubscriptionCharge.make(
            subscriptions: [posted, trialEnds, cancelled, later],
            rules: [rule],
            today: today,
            ledgerCurrencyCode: "CNY"
        )
        #expect(charge?.day == .tomorrow)
        #expect(charge?.firstName == "试用")
        #expect(charge?.count == 1)

        // 规则还没记到今天（例如账户停用了）：照样提
        let pendingRule = Self.rule(nextDueDay: 20261215)
        posted.recurringRuleID = pendingRule.id
        let pending = HomeSubscriptionCharge.make(
            subscriptions: [posted],
            rules: [pendingRule],
            today: today,
            ledgerCurrencyCode: "CNY"
        )
        #expect(pending?.day == .today)

        let none = HomeSubscriptionCharge.make(subscriptions: [cancelled, later], rules: [], today: today, ledgerCurrencyCode: "CNY")
        #expect(none == nil)
    }

    @Test("首页：2～3 天后扣费的也写，写最近有要扣的那天；同一天几个时合计；跨年照样数天")
    func homeChargeWithinThreeDays() {
        let today = 20261230
        let inTwoA = Self.subscription(name: "网易云音乐", amount: 15, anchorDay: 20260101)
        let inTwoB = Self.subscription(name: "Bilibili", amount: 25, anchorDay: 20260101)
        let inThree = Self.subscription(name: "爱奇艺", amount: 30, anchorDay: 20260102)
        let inFour = Self.subscription(name: "优酷", amount: 30, anchorDay: 20260103)

        let nearest = HomeSubscriptionCharge.make(
            subscriptions: [inThree, inTwoA, inFour, inTwoB],
            rules: [],
            today: today,
            ledgerCurrencyCode: "CNY"
        )
        #expect(nearest?.day == .inDays(2))
        #expect(nearest?.count == 2)
        #expect(nearest?.totalAmount == 40)
        #expect(nearest?.firstName == "Bilibili")
        #expect(nearest?.subscriptionID == inTwoB.id)

        // 1 月 2 日离 12 月 30 日 3 天，是最远的一天
        let lastDay = HomeSubscriptionCharge.make(subscriptions: [inThree, inFour], rules: [], today: today, ledgerCurrencyCode: "CNY")
        #expect(lastDay?.day == .inDays(3))
        #expect(lastDay?.firstName == "爱奇艺")

        let tooFar = HomeSubscriptionCharge.make(subscriptions: [inFour], rules: [], today: today, ledgerCurrencyCode: "CNY")
        #expect(tooFar == nil)
    }

    // MARK: - 收起扣费那一行

    @Test("收起：这一期几个都不再写，下一期照常写；同一天新加的订阅还会写")
    func dismissedChargeReturnsNextCycle() throws {
        let (dismissals, cleanUp) = try Self.makeDismissals()
        defer { cleanUp() }
        let netflix = Self.subscription(name: "Netflix", amount: 68, anchorDay: 20261116)
        let claude = Self.subscription(name: "Claude", amount: 140, anchorDay: 20261116)
        /// 按现在记着的状态，某一天要写的那一条。
        func charge(_ subscriptions: [UserSubscription], today: Int) -> HomeSubscriptionCharge? {
            HomeSubscriptionCharge.make(
                subscriptions: subscriptions,
                rules: [],
                today: today,
                ledgerCurrencyCode: "CNY",
                dismissedKeys: dismissals.chargeKeys,
                isQuiet: dismissals.isQuiet(on: today)
            )
        }

        let first = try #require(charge([netflix, claude], today: 20261214))
        #expect(first.count == 2)
        dismissals.dismiss(first, today: 20261214)
        let sameDay = charge([netflix, claude], today: 20261214)
        #expect(sameDay == nil)
        // 到了扣费当天也不再写
        let dueDay = charge([netflix, claude], today: 20261216)
        #expect(dueDay == nil)

        let added = Self.subscription(name: "iCloud+", amount: 21, anchorDay: 20261116)
        let withNew = charge([netflix, claude, added], today: 20261215)
        #expect(withNew?.firstName == "iCloud+")
        #expect(withNew?.count == 1)

        let nextCycle = charge([netflix, claude], today: 20270114)
        #expect(nextCycle?.day == .inDays(2))
        #expect(nextCycle?.count == 2)
    }

    @Test("收起：当天不换一条出来，今天明天就要扣的除外；第二天恢复")
    func dismissalKeepsTheDayQuiet() throws {
        let (dismissals, cleanUp) = try Self.makeDismissals()
        defer { cleanUp() }
        let today = 20261215
        let inTwo = Self.subscription(name: "网易云音乐", amount: 15, anchorDay: 20261217)
        let inThree = Self.subscription(name: "爱奇艺", amount: 30, anchorDay: 20261218)
        let tomorrow = Self.subscription(name: "Netflix", amount: 68, anchorDay: 20261216)
        let candidates = [Self.candidate("wps", name: "WPS", amount: 25)]
        /// 按现在记着的状态，某一天要写的那一句。
        func hint(
            _ subscriptions: [UserSubscription],
            candidates: [UserSubscriptionLedgerCandidate] = [],
            today: Int
        ) -> StartPageSubscriptionHint? {
            StartPageSubscriptionHint.make(
                subscriptions: subscriptions,
                rules: [],
                ledgerCandidates: candidates,
                seenKeys: [],
                today: today,
                ledgerCurrencyCode: "CNY",
                dismissedChargeKeys: dismissals.chargeKeys,
                isQuiet: dismissals.isQuiet(on: today)
            )
        }
        guard case let .charge(shown) = hint([inTwo, inThree], today: today) else {
            Issue.record("应先写两天后扣费")
            return
        }
        dismissals.dismiss(shown, today: today)

        let quiet = hint([inTwo, inThree], candidates: candidates, today: today)
        #expect(quiet == nil)
        guard case let .charge(urgent) = hint([inTwo, inThree, tomorrow], today: today) else {
            Issue.record("明天就要扣的应照常写")
            return
        }
        #expect(urgent.firstName == "Netflix")

        guard case let .charge(nextDay) = hint([inTwo, inThree], today: 20261216) else {
            Issue.record("第二天应写下一条")
            return
        }
        #expect(nextDay.firstName == "爱奇艺")
    }

    @Test("收起：从那条扣费点进去看过，离开时收起；看的不是写着的那条就不动；记录重开 App 还在")
    func openedChargeIsDismissedOnLeave() throws {
        let suiteName = "UserSubscriptionOverviewTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let dismissals = HomeHintDismissals(defaults: defaults)
        let today = 20261215
        let netflix = Self.subscription(name: "Netflix", amount: 68, anchorDay: 20261216)
        let charge = try #require(HomeSubscriptionCharge.make(
            subscriptions: [netflix], rules: [], today: today, ledgerCurrencyCode: "CNY"
        ))

        dismissals.noteShown(charge)
        dismissals.dismissOpenedCharge(subscriptionID: UUID(), today: today)
        #expect(dismissals.chargeKeys.isEmpty)
        #expect(!dismissals.isQuiet(on: today))

        dismissals.dismissOpenedCharge(subscriptionID: netflix.id, today: today)
        #expect(dismissals.chargeKeys == Set(charge.keys))

        let reopened = HomeHintDismissals(defaults: defaults)
        #expect(reopened.chargeKeys == Set(charge.keys))
        #expect(reopened.isQuiet(on: today))
        #expect(!reopened.isQuiet(on: 20261216))
    }

    @Test("首页：几天后那一期自动记账已经记过的不写，换下一个有要扣的那天")
    func homeChargeLaterDaySkipsPosted() {
        let today = 20261215
        let posted = Self.subscription(name: "已记账", amount: 30, anchorDay: 20261217)
        let rule = Self.rule(nextDueDay: 20270117)
        posted.recurringRuleID = rule.id
        let inThree = Self.subscription(name: "三天后", amount: 12, anchorDay: 20261218)
        let charge = HomeSubscriptionCharge.make(
            subscriptions: [posted, inThree],
            rules: [rule],
            today: today,
            ledgerCurrencyCode: "CNY"
        )
        #expect(charge?.day == .inDays(3))
        #expect(charge?.firstName == "三天后")
    }

    // MARK: - 启动页那一句：优先级、看过的、每月合计

    @Test("启动页：今天明天扣费 ＞ 账本里像订阅 ＞ 2～3 天后扣费")
    func startPageHintPriority() {
        let today = 20261215
        let tomorrow = Self.subscription(name: "Netflix", amount: 68, anchorDay: 20261216)
        let inThree = Self.subscription(name: "网易云音乐", amount: 15, anchorDay: 20261218)
        let candidates = [Self.candidate("iqiyi", name: "爱奇艺 VIP", amount: 25)]

        let urgent = StartPageSubscriptionHint.make(
            subscriptions: [tomorrow, inThree],
            rules: [],
            ledgerCandidates: candidates,
            seenKeys: [],
            today: today,
            ledgerCurrencyCode: "CNY"
        )
        guard case let .charge(urgentCharge) = urgent else {
            Issue.record("明天扣费应排在最前")
            return
        }
        #expect(urgentCharge.day == .tomorrow)

        let ledger = StartPageSubscriptionHint.make(
            subscriptions: [inThree],
            rules: [],
            ledgerCandidates: candidates,
            seenKeys: [],
            today: today,
            ledgerCurrencyCode: "CNY"
        )
        guard case let .ledgerCandidates(ledgerHint) = ledger else {
            Issue.record("像订阅的支出应排在几天后扣费前面")
            return
        }
        #expect(ledgerHint.firstName == "爱奇艺 VIP")

        let later = StartPageSubscriptionHint.make(
            subscriptions: [inThree],
            rules: [],
            ledgerCandidates: [],
            seenKeys: [],
            today: today,
            ledgerCurrencyCode: "CNY"
        )
        guard case let .charge(laterCharge) = later else {
            Issue.record("没有像订阅的支出时写几天后扣费")
            return
        }
        #expect(laterCharge.day == .inDays(3))

        let none = StartPageSubscriptionHint.make(
            subscriptions: [],
            rules: [],
            ledgerCandidates: [],
            seenKeys: [],
            today: today,
            ledgerCurrencyCode: "CNY"
        )
        #expect(none == nil)
    }

    @Test("启动页：像订阅的都在清单里看过了就不写，找到新的再写，名称和个数按全部候选")
    func startPageHintSkipsSeenCandidates() {
        let candidates = [
            Self.candidate("iqiyi", name: "爱奇艺 VIP", amount: 25),
            Self.candidate("baidu", name: "百度网盘", amount: 30),
        ]
        let allSeen = StartPageSubscriptionHint.make(
            charge: nil,
            ledgerCandidates: candidates,
            seenKeys: ["iqiyi", "baidu"]
        )
        #expect(allSeen == nil)

        let oneNew = StartPageSubscriptionHint.make(
            charge: nil,
            ledgerCandidates: candidates,
            seenKeys: ["iqiyi"]
        )
        guard case let .ledgerCandidates(hint) = oneNew else {
            Issue.record("有没看过的应写像订阅那一句")
            return
        }
        #expect(hint.firstName == "爱奇艺 VIP")
        #expect(hint.count == 2)
    }

    @Test("启动页：几个像订阅的折成每月合计；只有一个时写它自己的价格和周期")
    func startPageLedgerHintAmounts() {
        let several = StartPageSubscriptionLedgerHint.make(candidates: [
            Self.candidate("iqiyi", name: "爱奇艺 VIP", amount: 25, frequency: .monthly),
            Self.candidate("wps", name: "WPS", amount: 300, frequency: .yearly),
            Self.candidate("gym", name: "游泳", amount: 60, frequency: .quarterly),
        ])
        #expect(several?.amount == 70)
        #expect(several?.frequency == .monthly)
        #expect(several?.isMonthlyEstimate == true)
        #expect(several?.count == 3)

        let weekly = StartPageSubscriptionLedgerHint.make(candidates: [
            Self.candidate("coffee", name: "咖啡订阅", amount: 12, frequency: .weekly),
        ])
        #expect(weekly?.amount == 12)
        #expect(weekly?.frequency == .weekly)
        #expect(weekly?.isMonthlyEstimate == false)

        let yearly = StartPageSubscriptionLedgerHint.make(candidates: [
            Self.candidate("wps", name: "WPS", amount: 298, frequency: .yearly),
        ])
        #expect(yearly?.amount == 298)
        #expect(yearly?.frequency == .yearly)
        #expect(yearly?.count == 1)

        #expect(StartPageSubscriptionLedgerHint.make(candidates: []) == nil)
    }

    @Test("启动页：打开清单记下看过的，重复记不重复存")
    func ledgerSeenKeys() throws {
        let suiteName = "UserSubscriptionOverviewTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserSubscriptionLedgerSeenKeys(defaults: defaults)
        store.markSeen(["iqiyi", "baidu"])
        store.markSeen(["iqiyi"])
        let expected: Set<String> = ["iqiyi", "baidu"]
        #expect(store.keys == expected)
        #expect(defaults.stringArray(forKey: UserSubscriptionLedgerSeenKeys.storageKey)?.count == 2)
    }

    // MARK: - 辅助

    /// 一份隔离的「收起过哪些」，和用完后的清理。
    private static func makeDismissals() throws -> (HomeHintDismissals, () -> Void) {
        let suiteName = "UserSubscriptionOverviewTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        return (HomeHintDismissals(defaults: defaults), { defaults.removePersistentDomain(forName: suiteName) })
    }

    /// 一个账本里找出来的疑似订阅。
    private static func candidate(
        _ key: String,
        name: String,
        amount: Decimal,
        frequency: RecurringFrequency = .monthly
    ) -> UserSubscriptionLedgerCandidate {
        UserSubscriptionLedgerCandidate(
            key: key,
            name: name,
            amount: amount,
            foreign: nil,
            previousAmount: nil,
            priceChangedDay: nil,
            frequency: frequency,
            occurrenceCount: 3,
            lastChargeDay: 20261120,
            nextChargeDay: 20261220,
            accountID: UUID(),
            categoryKey: nil
        )
    }

    private static func calendar() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        return calendar
    }

    private static func saved(_ subscription: UserSubscription, today: Int, calendar: Calendar) -> Decimal {
        UserSubscriptionListPresentation.savedAmount(
            for: subscription,
            today: today,
            ledgerCurrencyCode: "CNY",
            calendar: calendar
        )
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

    private static func rule(nextDueDay: Int) -> RecurringRule {
        RecurringRule(
            id: UUID(),
            entryTypeRawValue: BookkeepingEntryType.expense.rawValue,
            accountID: UUID(),
            categoryKey: BookkeepingCategoryKey.other,
            amount: 30,
            note: "已记账",
            frequencyRawValue: RecurringFrequency.monthly.rawValue,
            anchorDay: 20261115,
            nextDueDay: nextDueDay,
            endDay: nil,
            pausedAt: nil,
            createdAt: .now,
            updatedAt: .now
        )
    }
}
