import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 订阅的排期、状态、合计、自动记账联动、提醒、同步与备份。
@Suite("订阅", .serialized)
@MainActor
struct UserSubscriptionTests {
    // MARK: - 排期与状态

    @Test("下一次扣费按起始日推算，月末起扣的不会一路停在 28 日")
    func nextChargeKeepsAnchorDay() {
        #expect(UserSubscriptionSchedule.nextChargeDay(onOrAfter: 20260301, anchorDay: 20260131, frequency: .monthly) == 20260331)
        #expect(UserSubscriptionSchedule.nextChargeDay(onOrAfter: 20260201, anchorDay: 20260131, frequency: .monthly) == 20260228)
        // 起始日在以后时就是起始日
        #expect(UserSubscriptionSchedule.nextChargeDay(onOrAfter: 20261101, anchorDay: 20261205, frequency: .yearly) == 20261205)
        // 今天就是扣费日时算今天
        #expect(UserSubscriptionSchedule.nextChargeDay(onOrAfter: 20261205, anchorDay: 20261105, frequency: .monthly) == 20261205)
    }

    @Test("折算：年付除以 12，周付按 52 周，季付乘 4")
    func amountConversion() {
        #expect(UserSubscriptionSchedule.monthlyAmount(120, frequency: .yearly) == 10)
        #expect(UserSubscriptionSchedule.yearlyAmount(10, frequency: .weekly) == 520)
        #expect(UserSubscriptionSchedule.yearlyAmount(30, frequency: .quarterly) == 120)
        #expect(UserSubscriptionSchedule.monthlyAmount(25, frequency: .monthly) == 25)
    }

    @Test("试用过了结束日按订阅中算；取消后过了可用日期算到期；不认识的周期只展示")
    func phases() {
        let trial = Self.subscription(status: .trial, anchorDay: 20261210)
        #expect(trial.phase(today: 20261201) == .trial(endDay: 20261210))
        #expect(trial.phase(today: 20261210) == .active(nextChargeDay: 20261210))
        #expect(trial.phase(today: 20261211) == .active(nextChargeDay: 20270110))

        let cancelled = Self.subscription(status: .cancelled, anchorDay: 20261110, accessEndDay: 20261209)
        #expect(cancelled.phase(today: 20261201) == .cancelled(accessEndDay: 20261209))
        #expect(cancelled.phase(today: 20261210) == .expired)

        let unknown = Self.subscription(status: .active, anchorDay: 20261110)
        unknown.frequencyRawValue = "fortnightly"
        #expect(unknown.phase(today: 20261201) == .unknown)
    }

    @Test("状态、周期、分类或扣费渠道有一个不认识就算来自更新版本")
    func isFromNewerVersionCoversAllEnumFields() {
        let known = Self.subscription(anchorDay: 20261110)
        #expect(!known.isFromNewerVersion)

        let unknownStatus = Self.subscription(anchorDay: 20261110)
        unknownStatus.statusRawValue = "paused"
        #expect(unknownStatus.isFromNewerVersion)

        let unknownFrequency = Self.subscription(anchorDay: 20261110)
        unknownFrequency.frequencyRawValue = "fortnightly"
        #expect(unknownFrequency.isFromNewerVersion)

        let unknownCategory = Self.subscription(anchorDay: 20261110)
        unknownCategory.categoryRawValue = "future-category"
        #expect(unknownCategory.isFromNewerVersion)

        let unknownChannel = Self.subscription(anchorDay: 20261110)
        unknownChannel.channelRawValue = "future-channel"
        #expect(unknownChannel.isFromNewerVersion)
    }

    @Test("改成已取消时可用日期预填为下次扣费前一天")
    func defaultAccessEndDay() {
        let calendar = Calendar(identifier: .gregorian)
        #expect(UserSubscriptionSchedule.defaultAccessEndDay(beforeChargeDay: 20270101, calendar: calendar) == 20261231)
    }

    // MARK: - 列表与合计

    @Test("列表：在扣费的按下次扣费排前面，已取消其次，到期最后；合计只算订阅中的")
    func listAndSummary() {
        let today = 20261201
        let yearly = Self.subscription(name: "iCloud+", amount: 120, frequency: .yearly, category: .cloud, anchorDay: 20270301)
        let monthly = Self.subscription(name: "ChatGPT", amount: 140, category: .ai, anchorDay: 20261205)
        let video = Self.subscription(name: "视频", amount: 25, category: .media, anchorDay: 20261220)
        let trial = Self.subscription(name: "试用", amount: 99, category: .software, status: .trial, anchorDay: 20261203)
        let cancelled = Self.subscription(name: "已取消", amount: 30, status: .cancelled, anchorDay: 20261101, accessEndDay: 20261215)
        let expired = Self.subscription(name: "到期", amount: 30, status: .cancelled, anchorDay: 20261001, accessEndDay: 20261031)
        let all = [expired, cancelled, yearly, trial, video, monthly]

        let rows = UserSubscriptionListPresentation.rows(
            subscriptions: all,
            existingRuleIDs: [],
            today: today,
            ledgerCurrencyCode: "CNY",
            locale: Locale(identifier: "zh-Hans"),
            calendar: Calendar(identifier: .gregorian)
        )
        #expect(rows.map(\.title) == ["试用", "ChatGPT", "视频", "iCloud+", "已取消", "到期"])
        #expect(rows.map(\.isInactive) == [false, false, false, false, true, true])

        let summary = UserSubscriptionListPresentation.summary(
            subscriptions: all,
            today: today,
            ledgerCurrencyCode: "CNY",
            locale: Locale(identifier: "zh-Hans")
        )
        // 140 + 25 + 120 / 12 = 175
        #expect(summary?.monthlyTotal == 175)
        #expect(summary?.yearlyTotal == 2100)
        #expect(summary?.categoryCount == 3)
        #expect(summary?.breakdown.segments.map(\.id) == ["ai", "media", "cloud"])
    }

    @Test("分类超过三类时饼图合并成「其他分类」；没有在扣费的订阅时没有合计")
    func summaryMergesAndEmpty() {
        let today = 20261201
        let categories: [UserSubscriptionCategory] = [.ai, .media, .cloud, .software]
        let subscriptions = categories.enumerated().map { index, category in
            Self.subscription(name: category.rawValue, amount: Decimal(40 - index * 10), category: category, anchorDay: 20261210)
        }
        let summary = UserSubscriptionListPresentation.summary(
            subscriptions: subscriptions,
            today: today,
            ledgerCurrencyCode: "CNY",
            locale: Locale(identifier: "zh-Hans")
        )
        #expect(summary?.categoryCount == 4)
        #expect(summary?.breakdown.segments.count == 4)
        #expect(summary?.breakdown.segments.last?.id == CategoryBreakdownPresentation.remainingID)

        let trialOnly = [Self.subscription(status: .trial, anchorDay: 20261210)]
        #expect(
            UserSubscriptionListPresentation.summary(
                subscriptions: trialOnly,
                today: today,
                ledgerCurrencyCode: "CNY",
                locale: .current
            ) == nil
        )
    }

    @Test("月内实际扣费排期：周付一个月多笔、已过扣费日新录入回推当月已扣、试用不回推、已取消不扣")
    func monthlyChargeOccurrences() {
        let today = 20261208

        // 周二起扣的周付，2026 年 12 月有 5 个周二（1、8、15、22、29）
        let weekly = Self.subscription(frequency: .weekly, anchorDay: 20261201)
        #expect(weekly.chargeDays(inYear: 2026, month: 12, today: today) == [20261201, 20261208, 20261215, 20261222, 20261229])

        // 12 月 8 日才录入「每月 1 日扣费、下次扣费 2027-01-01」的在订服务，12 月 1 日应回推为已扣
        let addedAfterCharge = Self.subscription(frequency: .monthly, status: .active, anchorDay: 20270101)
        #expect(addedAfterCharge.chargeDays(inYear: 2026, month: 12, today: today) == [20261201])

        // 默认填了「下个月今天（2027-01-08）」时，往回推一期正好等于今天，不应违背用户填的下次扣费日去标成今天扣
        let nextMonthSameDay = Self.subscription(frequency: .monthly, status: .active, anchorDay: 20270108)
        #expect(nextMonthSameDay.chargeDays(inYear: 2026, month: 12, today: today).isEmpty)

        // 月末 31 日锚点往回推经过 2 月仍保持月末规则
        let monthEnd = Self.subscription(frequency: .monthly, status: .active, anchorDay: 20270331)
        #expect(monthEnd.chargeDays(inYear: 2027, month: 2, today: 20270310) == [20270228])
        #expect(monthEnd.chargeDays(inYear: 2027, month: 1, today: 20270310) == [20270131])

        // 试用中从试用结束日才开始算第一笔，之前的月份不回推
        let trial = Self.subscription(frequency: .monthly, status: .trial, anchorDay: 20261215)
        #expect(trial.chargeDays(inYear: 2026, month: 11, today: today).isEmpty)
        #expect(trial.chargeDays(inYear: 2026, month: 12, today: today) == [20261215])

        let cancelled = Self.subscription(status: .cancelled, anchorDay: 20261101, accessEndDay: 20261231)
        #expect(cancelled.chargeDays(inYear: 2026, month: 12, today: today).isEmpty)
    }

    @Test("概览三态汇总、穿孔票据角标与近期扇形卡叠支持外币实时汇率折算")
    func overviewThreeStatesBadgesAndUpcomingFan() throws {
        let today = 20261204
        let calendar = Calendar(identifier: .gregorian)
        let locale = Locale(identifier: "zh-Hans")
        let dec = try #require(HomeMonth(year: 2026, month: 12))

        // 12 月 1 日已扣（下次扣费填了 1 月 1 日）
        let broadband = Self.subscription(name: "宽带", amount: 102, anchorDay: 20270101)
        // 12 月 4 日今天扣，外币 $10，按最新汇率 7.25 折 ¥72.50
        let xSub = Self.subscription(name: "X 订阅", amount: 70, anchorDay: 20261204)
        xSub.setForeignAmount(ForeignAmount(amount: 10, currencyCode: "USD", rate: Decimal(string: "7.0")!))
        // 12 月 10 日待扣
        let claude = Self.subscription(name: "Claude", amount: 140, category: .ai, anchorDay: 20261210)
        // 12 月 15 日试用结束转正待扣
        let trial = Self.subscription(name: "试用工具", amount: 60, category: .software, status: .trial, anchorDay: 20261215)
        // 明年 3 月年付（本月无扣费）
        let annual = Self.subscription(name: "iCloud+", amount: 120, frequency: .yearly, category: .cloud, anchorDay: 20270320)
        // 已取消（不计入月度实扣与近期卡叠）
        let cancelled = Self.subscription(name: "旧会员", amount: 30, status: .cancelled, anchorDay: 20261101, accessEndDay: 20261220)

        let all = [broadband, xSub, claude, trial, annual, cancelled]
        let latestRate: (String) -> Decimal? = { code in
            code == "USD" ? Decimal(string: "7.25") : nil
        }

        let monthSummary = UserSubscriptionListPresentation.monthSummary(
            subscriptions: all,
            month: dec,
            today: today,
            ledgerCurrencyCode: "CNY",
            latestRate: latestRate,
            locale: locale,
            calendar: calendar
        )
        #expect(monthSummary.paidCount == 1)
        #expect(monthSummary.paidAmount == 102)
        #expect(monthSummary.dueTodayCount == 1)
        #expect(monthSummary.dueTodayAmount == Decimal(string: "72.5"))
        #expect(monthSummary.pendingCount == 2)
        #expect(monthSummary.pendingAmount == 200)
        #expect(monthSummary.totalCount == 4)
        #expect(monthSummary.totalAmount == Decimal(string: "374.5"))

        let rows = UserSubscriptionListPresentation.rows(
            subscriptions: all,
            existingRuleIDs: [],
            today: today,
            ledgerCurrencyCode: "CNY",
            latestRate: latestRate,
            locale: locale,
            calendar: calendar
        )
        let byName = Dictionary(uniqueKeysWithValues: rows.map { ($0.title, $0) })
        #expect(byName["X 订阅"]?.badge == .dueToday)
        #expect(byName["X 订阅"]?.originalForeignAmountText != nil)
        #expect(byName["Claude"]?.badge == .upcoming(daysUntil: 6))
        #expect(byName["试用工具"]?.badge == .trial)
        #expect(byName["宽带"]?.badge == .paidThisMonth(stampDateText: "12.01"))
        // 可选链结果是 Optional，裸 `.none` 会被推断成 Optional.none，这里必须写全类型名。
        #expect(byName["iCloud+"]?.badge == UserSubscriptionRowBadge.none)
        #expect(byName["旧会员"]?.badge == UserSubscriptionRowBadge.none)

        let upcoming = UserSubscriptionListPresentation.upcomingItems(
            subscriptions: all,
            today: today,
            ledgerCurrencyCode: "CNY",
            latestRate: latestRate,
            locale: locale,
            calendar: calendar
        )
        // 窗口内收集全部扣费：X 订阅今天扣一期，31 天后（2027-01-04）的第二期仍在 35 天内。
        #expect(upcoming.map(\.title) == ["X 订阅", "Claude", "试用工具", "宽带", "X 订阅", "iCloud+"])
        #expect(upcoming.first?.daysUntil == 0)
        #expect(upcoming[1].daysUntil == 6)
        #expect(upcoming[2].isTrialFirstCharge)

        let ticks = UserSubscriptionListPresentation.rulerTicks(
            items: upcoming,
            selectedIndex: 1,
            locale: locale,
            calendar: calendar
        )
        #expect(ticks.count == 9)
        #expect(ticks[4].isCenter)
        #expect(ticks[4].day == 20261210)
        #expect(ticks[4].targetItemIndex == 1)
    }

    @Test("近期卡叠：同一天扣的按添加先后排，新加的排在同一天最后，不按名字")
    func upcomingSameDayKeepsAddedOrder() {
        let earlier = Date(timeIntervalSince1970: 1_800_000_000)
        let zoom = Self.subscription(name: "Zoom", anchorDay: 20261210, createdAt: earlier)
        let apple = Self.subscription(name: "Apple Music", anchorDay: 20261210, createdAt: earlier.addingTimeInterval(60))
        // 1 月 9 日的下一期在 35 天窗口外，卡叠里只有一张
        let before = Self.subscription(name: "宽带", anchorDay: 20261209, createdAt: earlier.addingTimeInterval(120))

        let titles: [String] = Self.upcoming([apple, before, zoom]).map(\.title)
        let expected: [String] = ["宽带", "Zoom", "Apple Music"]
        #expect(titles == expected)
    }

    @Test("近期卡叠：每个订阅的下一期都在，再多再远也不会被挤掉；周付的后几期才受 12 张限制")
    func upcomingAlwaysKeepsEveryNextCharge() {
        // 14 个月付分布在 12 月 5 日到 18 日，一个周付从 12 月 6 日起，一个半年后的年付
        let monthly = (5...18).map { day in
            Self.subscription(name: "月付\(day)", anchorDay: 20261200 + day)
        }
        let weekly = Self.subscription(name: "游泳课", frequency: .weekly, anchorDay: 20261206)
        let yearly = Self.subscription(name: "域名", frequency: .yearly, anchorDay: 20270704)
        let crowded = Self.upcoming(monthly + [weekly, yearly])

        // 下一期已经 16 张，超过 12 张，周付后面几期都不放
        #expect(crowded.count == 16)
        #expect(crowded.filter { $0.subscriptionID == weekly.id }.count == 1)
        #expect(crowded.last?.subscriptionID == yearly.id)
        let crowdedIDs = Set(crowded.map(\.subscriptionID))
        let allIDs = Set((monthly + [weekly, yearly]).map(\.id))
        #expect(crowdedIDs == allIDs)

        // 只有 3 个月付时，周付 35 天内的 5 期都放得下（3 个月付 1 月 5～7 日的第二期也在窗口里）
        let roomy = Self.upcoming(Array(monthly.prefix(3)) + [weekly])
        #expect(roomy.filter { $0.subscriptionID == weekly.id }.count == 5)
        #expect(roomy.count == 11)

        // 下一期 10 张、周付后几期只补到 12 张为止，留最近的
        let tight = Self.upcoming(Array(monthly.prefix(9)) + [weekly])
        let weeklyDays: [Int] = tight.filter { $0.subscriptionID == weekly.id }.map(\.chargeDay)
        let expectedWeeklyDays: [Int] = [20261206, 20261213, 20261220]
        #expect(tight.count == 12)
        #expect(weeklyDays == expectedWeeklyDays)
    }

    @Test("近期卡叠记的是哪一张：前面插进新卡、删掉、改了扣费日都还找得回来")
    func upcomingSelectionFollowsTheCard() throws {
        let netflix = Self.subscription(name: "视频", anchorDay: 20261206)
        let cloud = Self.subscription(name: "网盘", anchorDay: 20261210)
        let music = Self.subscription(name: "音乐", anchorDay: 20261220)
        let items = Self.upcoming([netflix, cloud, music])
        let cloudItem = try #require(items.first { $0.subscriptionID == cloud.id })
        let selection = UserSubscriptionUpcomingSelection(item: cloudItem)
        #expect(UserSubscriptionListPresentation.upcomingIndex(for: selection, in: items) == 1)

        // 前面插进一张：还是网盘，变成第 3 张
        let added = Self.subscription(name: "外卖", anchorDay: 20261208)
        let afterAdd = Self.upcoming([netflix, cloud, music, added])
        let addIndex = UserSubscriptionListPresentation.upcomingIndex(for: selection, in: afterAdd)
        #expect(addIndex == 2)
        #expect(afterAdd[addIndex].subscriptionID == cloud.id)

        // 网盘删了：落到原来那天以后最近的一张（音乐）
        let afterDelete = Self.upcoming([netflix, music])
        let deleteIndex = UserSubscriptionListPresentation.upcomingIndex(for: selection, in: afterDelete)
        #expect(afterDelete[deleteIndex].subscriptionID == music.id)

        // 网盘改到 12 月 25 日：跟着它走
        cloud.anchorDay = 20261225
        let afterEdit = Self.upcoming([netflix, cloud, music])
        let editIndex = UserSubscriptionListPresentation.upcomingIndex(for: selection, in: afterEdit)
        #expect(afterEdit[editIndex].subscriptionID == cloud.id)
        #expect(editIndex == 2)

        // 还没选过时是第一张；原来那天以后都没有卡片时是最后一张
        #expect(UserSubscriptionListPresentation.upcomingIndex(for: nil, in: items) == 0)
        let late = Self.subscription(name: "年付", frequency: .yearly, anchorDay: 20270301)
        let lateItem = try #require(Self.upcoming([late]).first)
        let lateSelection = UserSubscriptionUpcomingSelection(item: lateItem)
        #expect(UserSubscriptionListPresentation.upcomingIndex(for: lateSelection, in: items) == items.count - 1)
    }

    @Test("改早扣费日后卡叠停在同一期改过的那天，不跳到下一期")
    func upcomingSelectionFollowsEarlierChargeDay() throws {
        // 今天 12 月 4 日：周付 12/6、12/13、12/20、12/27、1/3 都在卡叠里，选中 12 月 20 日那张
        let weekly = Self.subscription(name: "健身", frequency: .weekly, anchorDay: 20261206)
        let items = Self.upcoming([weekly])
        let selectedItem = try #require(items.first { $0.chargeDay == 20261220 })
        let selection = UserSubscriptionUpcomingSelection(item: selectedItem)

        // 扣费日提前一天：停在 12 月 19 日（同一期），而不是下一周的 12 月 26 日
        weekly.anchorDay = 20261205
        let afterEdit = Self.upcoming([weekly])
        let expectedDays: [Int] = [20261205, 20261212, 20261219, 20261226, 20270102]
        let actualDays: [Int] = afterEdit.map { $0.chargeDay }
        #expect(actualDays == expectedDays)
        let editIndex = UserSubscriptionListPresentation.upcomingIndex(for: selection, in: afterEdit)
        #expect(afterEdit[editIndex].chargeDay == 20261219)

        // 月付 12 月 5 日改到 12 月 4 日（今天）：卡叠里有 12/4 和 1/4，停在 12 月 4 日
        let monthly = Self.subscription(name: "视频", anchorDay: 20261205)
        let monthlyItem = try #require(Self.upcoming([monthly]).first)
        let monthlySelection = UserSubscriptionUpcomingSelection(item: monthlyItem)
        monthly.anchorDay = 20261204
        let monthlyAfterEdit = Self.upcoming([monthly])
        let monthlyIndex = UserSubscriptionListPresentation.upcomingIndex(for: monthlySelection, in: monthlyAfterEdit)
        #expect(monthlyAfterEdit[monthlyIndex].chargeDay == 20261204)
    }

    @Test("新卡插进卡叠前先滑到插入点后面那张；插在最后时停在原来的最后一张")
    func upcomingInsertionSpot() throws {
        let first = Self.subscription(name: "视频", anchorDay: 20261206)
        let second = Self.subscription(name: "网盘", anchorDay: 20261210)
        let third = Self.subscription(name: "音乐", anchorDay: 20261220)
        let previous = Self.upcoming([first, second, third])

        let middle = Self.subscription(name: "外卖", anchorDay: 20261208)
        let middleItems = Self.upcoming([first, second, third, middle])
        let middleLead = try #require(middleItems.first { $0.subscriptionID == middle.id })
        #expect(UserSubscriptionListPresentation.upcomingInsertionSpot(for: middleLead, in: middleItems, previousItems: previous) == 1)

        let front = Self.subscription(name: "停车", anchorDay: 20261204)
        let frontItems = Self.upcoming([first, second, third, front])
        let frontLead = try #require(frontItems.first { $0.subscriptionID == front.id })
        #expect(UserSubscriptionListPresentation.upcomingInsertionSpot(for: frontLead, in: frontItems, previousItems: previous) == 0)

        // 视频 1 月 6 日的第二期也在卡叠里，1 月 7 日的排在全部后面
        let end = Self.subscription(name: "词典", anchorDay: 20270107)
        let endItems = Self.upcoming([first, second, third, end])
        let endLead = try #require(endItems.first { $0.subscriptionID == end.id })
        #expect(UserSubscriptionListPresentation.upcomingInsertionSpot(for: endLead, in: endItems, previousItems: previous) == previous.count - 1)

        #expect(UserSubscriptionListPresentation.upcomingInsertionSpot(for: endLead, in: endItems, previousItems: []) == nil)
    }

    @Test("订阅月历：按日聚合多笔扣费与小计，默认选中日随当月和其他月份自动切换")
    func calendarMonthPresentation() throws {
        let today = 20261204
        let calendar = Calendar(identifier: .gregorian)
        let locale = Locale(identifier: "zh-Hans")
        let dec = try #require(HomeMonth(year: 2026, month: 12))
        let jan = try #require(HomeMonth(year: 2027, month: 1))

        let paid = Self.subscription(name: "宽带", amount: 100, anchorDay: 20261201)
        let sameDayA = Self.subscription(name: "Claude", amount: 140, anchorDay: 20261210)
        let sameDayB = Self.subscription(name: "GitHub", amount: 28, anchorDay: 20261210)

        let decCal = UserSubscriptionCalendarPresentation.monthPresentation(
            subscriptions: [paid, sameDayB, sameDayA],
            existingRuleIDs: [],
            month: dec,
            today: today,
            ledgerCurrencyCode: "CNY",
            locale: locale,
            calendar: calendar
        )
        #expect(decCal.days.count == 31)
        #expect(decCal.defaultSelectedTransactionDay(today: today) == today)
        #expect(decCal.occurrences.map(\.title) == ["宽带", "Claude", "GitHub"])
        #expect(decCal.occurrences.map(\.state) == [.paid, .pending, .pending])

        let day1 = try #require(decCal.days.first { $0.day == 1 })
        #expect(day1.isAllPaid)
        #expect(day1.subtotalAmount == 100)

        let day10 = try #require(decCal.days.first { $0.day == 10 })
        #expect(day10.occurrences.count == 2)
        #expect(day10.occurrences.map(\.monogram) == ["C", "G"])
        #expect(day10.subtotalAmount == 168)
        #expect(!day10.isAllPaid)

        // 切到下个月时默认跳到该月第一笔扣费所在日（1 月 1 日）
        let janCal = UserSubscriptionCalendarPresentation.monthPresentation(
            subscriptions: [sameDayA],
            existingRuleIDs: [],
            month: jan,
            today: today,
            ledgerCurrencyCode: "CNY",
            locale: locale,
            calendar: calendar
        )
        #expect(janCal.defaultSelectedTransactionDay(today: today) == 20270110)
    }

    // MARK: - 保存

    @Test("新建订阅：名称去空白，不自动记账时不建周期记账")
    func savesWithoutBookkeeping() throws {
        let fixture = try Fixture()
        let id = UUID()
        let ruleID = try fixture.save(id: id, name: "  Netflix ", chargeDay: 20261210)

        #expect(ruleID == nil)
        let subscription = try fixture.subscription(id)
        #expect(subscription.name == "Netflix")
        #expect(subscription.anchorDay == 20261210)
        #expect(try fixture.rules().isEmpty)
    }

    @Test("名称为空、金额为零或提醒天数超出范围时拒绝保存")
    func rejectsInvalidInput() throws {
        let fixture = try Fixture()
        #expect(throws: UserSubscriptionRepositoryError.invalidInput) {
            try fixture.save(name: "  ", chargeDay: 20261210)
        }
        #expect(throws: UserSubscriptionRepositoryError.invalidInput) {
            try fixture.save(amount: 0, chargeDay: 20261210)
        }
        #expect(throws: UserSubscriptionRepositoryError.invalidInput) {
            try fixture.save(chargeDay: 20261210, reminderDaysBefore: 99)
        }
    }

    @Test("表单日期没变时保留月末起始日，改了日期才换起始日")
    func keepsAnchorWhenDateUnchanged() throws {
        let fixture = try Fixture()
        let id = UUID()
        try fixture.save(id: id, chargeDay: 20270131, today: 20270101)

        // 2 月 1 日打开，表单显示的下一次扣费是 2 月 28 日；原样保存不改起始日
        try fixture.save(id: id, amount: 30, chargeDay: 20270228, today: 20270201)
        #expect(try fixture.subscription(id).anchorDay == 20270131)

        try fixture.save(id: id, amount: 30, chargeDay: 20270305, today: 20270201)
        #expect(try fixture.subscription(id).anchorDay == 20270305)
    }

    @Test("打开自动记账：建一条按订阅金额和名称的支出周期记账，今天扣费的保存后立即记入")
    func autoBookkeepingCreatesRule() throws {
        let fixture = try Fixture()
        let id = UUID()
        let ruleID = try #require(try fixture.save(id: id, name: "ChatGPT", amount: 140, chargeDay: 20261201, linked: true))

        let rule = try fixture.rule(ruleID)
        #expect(rule.entryType == .expense)
        #expect(rule.amount == 140)
        #expect(rule.note == "ChatGPT")
        #expect(rule.accountID == fixture.accountID)
        #expect(rule.categoryKey == ExpenseCategory.entertainment.rawValue)
        #expect(rule.nextDueDay == 20261201)
        #expect(rule.anchorDay == 20261201)
        #expect(try fixture.subscription(id).recurringRuleID == ruleID)

        let entries = fixture.recurring.generateDue(ruleID: ruleID, today: 20261201)
        #expect(entries.map(\.transactionDay) == [20261201])
        #expect(try fixture.rule(ruleID).nextDueDay == 20270101)
    }

    @Test("只改金额、名称时规则跟着改，但下一期不变，不会补记或跳过")
    func editingContentKeepsRuleSchedule() throws {
        let fixture = try Fixture()
        let id = UUID()
        let ruleID = try #require(try fixture.save(id: id, chargeDay: 20261201, linked: true))
        fixture.recurring.generateDue(ruleID: ruleID, today: 20261201)

        // 同一天再打开，表单显示的下一次扣费还是今天
        try fixture.save(id: id, name: "改名", amount: 50, chargeDay: 20261201, linked: true)

        let rule = try fixture.rule(ruleID)
        #expect(rule.amount == 50)
        #expect(rule.note == "改名")
        #expect(rule.nextDueDay == 20270101)
    }

    @Test("试用中打开自动记账，从试用结束那天开始记")
    func trialStartsAtTrialEnd() throws {
        let fixture = try Fixture()
        let ruleID = try #require(try fixture.save(status: .trial, chargeDay: 20261215, linked: true))

        #expect(try fixture.rule(ruleID).nextDueDay == 20261215)
        #expect(fixture.recurring.generateDue(today: 20261201).isEmpty)
    }

    @Test("取消订阅：规则记完今天及以前的就结束；恢复订阅后从下一次扣费接着记")
    func cancellingStopsRuleAndResumingRestarts() throws {
        let fixture = try Fixture()
        let id = UUID()
        let ruleID = try #require(try fixture.save(id: id, chargeDay: 20261201, linked: true))
        fixture.recurring.generateDue(ruleID: ruleID, today: 20261201)

        try fixture.save(id: id, status: .cancelled, chargeDay: 20261201, accessEndDay: 20261231, linked: true, today: 20261210)
        var rule = try fixture.rule(ruleID)
        #expect(rule.endDay == 20261210)
        #expect(rule.isFinished)
        #expect(fixture.recurring.generateDue(today: 20270301).isEmpty)

        // 再存一次已取消的（例如改备注），结束日期不再往后挪
        try fixture.save(id: id, status: .cancelled, chargeDay: 20261201, accessEndDay: 20261231, linked: true, today: 20270115)
        #expect(try fixture.rule(ruleID).endDay == 20261210)

        try fixture.save(id: id, status: .active, chargeDay: 20270401, linked: true, today: 20270315)
        rule = try fixture.rule(ruleID)
        #expect(rule.endDay == nil)
        #expect(rule.nextDueDay == 20270401)
    }

    @Test("已取消的订阅不新建周期记账")
    func cancelledDoesNotCreateRule() throws {
        let fixture = try Fixture()
        let ruleID = try fixture.save(status: .cancelled, chargeDay: 20261201, linked: true)
        #expect(ruleID == nil)
        #expect(try fixture.rules().isEmpty)
    }

    @Test("关掉自动记账：可以保留为普通周期记账，也可以删掉；已记的流水都不动")
    func unlinkingKeepsOrDeletesRule() throws {
        let fixture = try Fixture()
        let kept = UUID()
        let keptRule = try #require(try fixture.save(id: kept, chargeDay: 20261201, linked: true))
        fixture.recurring.generateDue(ruleID: keptRule, today: 20261201)
        try fixture.save(id: kept, chargeDay: 20261201, linked: false, deletesRule: false)
        #expect(try fixture.subscription(kept).recurringRuleID == nil)
        #expect(try ModelContext(fixture.container).recurringRule(id: keptRule) != nil)

        let deleted = UUID()
        let deletedRule = try #require(try fixture.save(id: deleted, chargeDay: 20261201, linked: true))
        fixture.recurring.generateDue(ruleID: deletedRule, today: 20261201)
        try fixture.save(id: deleted, chargeDay: 20261201, linked: false, deletesRule: true)
        #expect(try ModelContext(fixture.container).recurringRule(id: deletedRule) == nil)

        #expect(try fixture.transactions().count == 2)
    }

    @Test("在周期记账里删掉订阅建的规则，订阅保留并关掉自动记账")
    func deletingRuleDetachesSubscription() throws {
        let fixture = try Fixture()
        let id = UUID()
        let ruleID = try #require(try fixture.save(id: id, chargeDay: 20261210, linked: true))

        try fixture.recurring.delete(id: ruleID)

        #expect(try fixture.subscription(id).recurringRuleID == nil)
    }

    @Test("删除订阅时可以连周期记账一起删，也可以留下")
    func deletingSubscription() throws {
        let fixture = try Fixture()
        let first = UUID()
        let firstRule = try #require(try fixture.save(id: first, chargeDay: 20261210, linked: true))
        try fixture.repository.delete(id: first, deletesRule: true)
        #expect(try ModelContext(fixture.container).userSubscription(id: first) == nil)
        #expect(try ModelContext(fixture.container).recurringRule(id: firstRule) == nil)

        let second = UUID()
        let secondRule = try #require(try fixture.save(id: second, chargeDay: 20261210, linked: true))
        try fixture.repository.delete(id: second, deletesRule: false)
        #expect(try ModelContext(fixture.container).recurringRule(id: secondRule) != nil)
    }

    @Test("周期记账列表里订阅建的规则单独一组；和别的规则混排时副行写「来自订阅」")
    func recurringRowShowsSubscriptionOrigin() throws {
        let fixture = try Fixture()
        let id = UUID()
        let ruleID = try #require(try fixture.save(id: id, chargeDay: 20261210, linked: true))
        let context = ModelContext(fixture.container)

        let rows = RecurringRuleListPresentation.rows(
            rules: try context.fetch(FetchDescriptor<RecurringRule>()),
            accounts: try context.fetch(FetchDescriptor<Account>()),
            ledgerCurrencyCode: "CNY",
            catalog: .presets,
            subscriptionOwners: [ruleID: id],
            locale: Locale(identifier: "zh-Hans"),
            calendar: Calendar(identifier: .gregorian)
        )
        #expect(rows.first?.subscriptionID == id)
        #expect(rows.first?.originSubtitle == "来自订阅 · 每月")
        #expect(rows.first?.subtitle.contains("来自订阅") == false)

        let groups = RecurringRuleGroups(rows: rows)
        #expect(groups.subscriptions.map(\.id) == [ruleID])
        #expect(groups.own.isEmpty)
        #expect(groups.stopped.isEmpty)
        // 刚自动记过、已经排在最上面的不再重复列
        #expect(RecurringRuleGroups(rows: rows, excluding: [ruleID]).subscriptions.isEmpty)
    }

    // MARK: - 提醒

    @Test("提醒：扣费日前几天上午 9 点，每条订阅排两次，时刻已过的跳过，已取消和不提醒的不排")
    func reminderPlans() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12)))

        let monthly = Self.subscription(name: "月付", anchorDay: 20261205, reminderDaysBefore: 3)
        // 明天扣费、提前 3 天的提醒时刻已过，只排下个月那次
        let soon = Self.subscription(name: "明天", anchorDay: 20261202, reminderDaysBefore: 3)
        let trial = Self.subscription(name: "试用", status: .trial, anchorDay: 20261210, reminderDaysBefore: 1)
        let cancelled = Self.subscription(status: .cancelled, anchorDay: 20261210, reminderDaysBefore: 1)
        let silent = Self.subscription(anchorDay: 20261210)

        let plans = UserSubscriptionReminder.plans(
            for: [monthly, soon, trial, cancelled, silent],
            now: now,
            calendar: calendar
        )

        #expect(plans.filter { $0.subscriptionID == monthly.id }.map(\.chargeDay) == [20261205, 20270105])
        #expect(plans.filter { $0.subscriptionID == soon.id }.map(\.chargeDay) == [20270102])
        let trialPlans = plans.filter { $0.subscriptionID == trial.id }
        #expect(trialPlans.map(\.chargeDay) == [20261210, 20270110])
        #expect(trialPlans.map(\.isTrialEnd) == [true, false])
        #expect(!plans.contains { $0.subscriptionID == cancelled.id || $0.subscriptionID == silent.id })

        let first = try #require(plans.first)
        #expect(first.chargeDay == 20261205)
        #expect(first.fireComponents.day == 2)
        #expect(first.fireComponents.hour == 9)
        #expect(first.identifier.hasPrefix(UserSubscriptionReminder.identifierPrefix))
        #expect(plans.map(\.fireDate) == plans.map(\.fireDate).sorted())
    }

    // MARK: - 同步与备份

    @Test("订阅修改会登记到同步台账，内容能完整还原")
    func syncPayloadRoundTrip() throws {
        let fixture = try Fixture()
        let id = UUID()
        let ruleID = try fixture.save(id: id, name: "ChatGPT", chargeDay: 20261210, reminderDaysBefore: 3, linked: true)

        let source = try fixture.subscription(id)
        let record = try #require(try SyncPayloadCoder.record(for: source))
        #expect(record.entityType == .subscription)
        let key = SyncLedgerEntry.key(entityType: .subscription, recordID: id)
        let entries = try ModelContext(fixture.container).fetch(FetchDescriptor<SyncLedgerEntry>())
        #expect(entries.contains { $0.key == key && $0.hasPendingChanges })

        let target = try Fixture()
        let context = target.container.makeManualSaveContext()
        var ledger: [String: SyncLedgerEntry] = [:]
        let outcome = try SyncRecordApplier.apply(
            [SyncRemoteRecord(
                entityTypeRawValue: "subscription",
                recordID: id,
                modifiedAt: .now,
                isDeleted: false,
                payload: try SyncJSONValue(payload: record.payload),
                serverVersion: 1
            )],
            in: context,
            ledger: &ledger,
            now: .now
        )
        try context.saveOrRollback(tracksSyncChanges: false)

        #expect(outcome.appliedCount == 1)
        let applied = try target.subscription(id)
        #expect(applied.name == "ChatGPT")
        #expect(applied.anchorDay == 20261210)
        #expect(applied.reminderDaysBefore == 3)
        #expect(applied.recurringRuleID == ruleID)
        #expect(applied.category == .ai)
    }

    @Test("备份包含订阅，恢复后一致；清除数据时一并清除；旧备份没有订阅也能读")
    func backupRoundTripAndReset() throws {
        let fixture = try Fixture()
        let id = UUID()
        try fixture.save(id: id, name: "iCloud+", chargeDay: 20261210, linked: true)
        let backup = try BackupExportService(container: fixture.container).makeSnapshot()
        #expect(backup.subscriptions.map(\.id) == [id])

        let encoded = try BackupFileEncoding.makeEncoder().encode(backup)
        try LocalDataResetService(container: fixture.container).eraseAll()
        #expect(try ModelContext(fixture.container).fetchCount(FetchDescriptor<UserSubscription>()) == 0)

        let service = BackupImportService(container: fixture.container)
        try service.restore(try service.prepare(from: encoded))
        let restored = try fixture.subscription(id)
        #expect(restored.name == "iCloud+")
        #expect(restored.recurringRuleID != nil)
        #expect(try ModelContext(fixture.container).recurringRule(id: try #require(restored.recurringRuleID)) != nil)

        let legacy = Data(#"{"formatVersion":1,"exportedAt":"2026-11-01T00:00:00.000Z"}"#.utf8)
        #expect(try BackupFileEncoding.decode(legacy).subscriptions.isEmpty)
    }

    @Test("名称为空的订阅让备份校验失败")
    func invalidSubscriptionFailsValidation() {
        let subscription = Self.subscription(anchorDay: 20261210)
        subscription.name = " "
        #expect(throws: BackupImportError.invalidContent) {
            try BackupSubscription(subscription).validatedSubscription()
        }
    }

    // MARK: - 夹具

    /// 构造一条还没插入 context 的订阅。
    private static func subscription(
        name: String = "订阅",
        amount: Decimal = 30,
        frequency: RecurringFrequency = .monthly,
        category: UserSubscriptionCategory = .other,
        status: UserSubscriptionStatus = .active,
        anchorDay: Int,
        accessEndDay: Int? = nil,
        reminderDaysBefore: Int? = nil,
        createdAt: Date = .now
    ) -> UserSubscription {
        UserSubscription(
            id: UUID(),
            name: name,
            amount: amount,
            frequencyRawValue: frequency.rawValue,
            anchorDay: anchorDay,
            categoryRawValue: category.rawValue,
            channelRawValue: UserSubscriptionChannel.appStore.rawValue,
            statusRawValue: status.rawValue,
            accessEndDay: accessEndDay,
            reminderDaysBefore: reminderDaysBefore,
            note: nil,
            recurringRuleID: nil,
            createdAt: createdAt,
            updatedAt: createdAt
        )
    }

    /// 用订阅生成近期卡叠，日期和语言固定。
    private static func upcoming(_ subscriptions: [UserSubscription], today: Int = 20261204) -> [UserSubscriptionUpcomingItem] {
        UserSubscriptionListPresentation.upcomingItems(
            subscriptions: subscriptions,
            today: today,
            ledgerCurrencyCode: "CNY",
            locale: Locale(identifier: "zh-Hans"),
            calendar: Calendar(identifier: .gregorian)
        )
    }

    /// 隔离的内存容器，带一个余额 1000 的现金账户。
    @MainActor
    private struct Fixture {
        let container: ModelContainer
        let repository: LocalUserSubscriptionRepository
        let recurring: LocalRecurringRuleRepository
        let accountID: UUID

        init() throws {
            container = try AccountDataContainer.inMemory().modelContainer
            repository = LocalUserSubscriptionRepository(container: container)
            recurring = LocalRecurringRuleRepository(container: container)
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
            id: UUID = UUID(),
            name: String = "ChatGPT",
            amount: Decimal = 30,
            status: UserSubscriptionStatus = .active,
            chargeDay: Int,
            accessEndDay: Int? = nil,
            reminderDaysBefore: Int? = nil,
            linked: Bool = false,
            deletesRule: Bool = false,
            today: Int = 20261201
        ) throws -> UUID? {
            try repository.save(
                UserSubscriptionInput(
                    id: id,
                    name: name,
                    amount: amount,
                    frequency: .monthly,
                    chargeDay: chargeDay,
                    category: .ai,
                    channel: .appStore,
                    status: status,
                    accessEndDay: accessEndDay,
                    reminderDaysBefore: reminderDaysBefore,
                    note: "",
                    bookkeeping: linked
                        ? UserSubscriptionBookkeeping(
                            accountID: accountID,
                            categoryKey: ExpenseCategory.entertainment.rawValue
                        )
                        : nil,
                    deletesRuleWhenUnlinking: deletesRule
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

        func rules() throws -> [RecurringRule] {
            try ModelContext(container).fetch(FetchDescriptor<RecurringRule>())
        }

        func transactions() throws -> [AccountTransaction] {
            try ModelContext(container).fetch(FetchDescriptor<AccountTransaction>())
        }
    }
}
