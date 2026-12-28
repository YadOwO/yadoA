import Foundation
import SwiftData
import Testing
@testable import yadoA

@Suite("小组件摘要与跳转", .serialized)
@MainActor
struct WidgetSnapshotTests {
    // MARK: - 跳转 URL

    @Test("每种跳转都能拼成 URL 再原样解析回来")
    func linkRoundTrips() throws {
        let links: [WidgetLink] = [
            .home,
            .voice,
            .newEntry(categoryKey: nil),
            .newEntry(categoryKey: "dining"),
            .entry(try #require(UUID(uuidString: "6E1F7C3A-1D2B-4C5D-8E9F-0A1B2C3D4E5F"))),
            .budget
        ]
        for link in links {
            #expect(WidgetLink(url: link.url) == link)
        }
    }

    @Test("不是小组件的 URL、缺了流水标识的 URL 都不处理")
    func linkRejectsForeignURLs() throws {
        #expect(WidgetLink(url: try #require(URL(string: "https://example.com/voice"))) == nil)
        #expect(WidgetLink(url: try #require(URL(string: "yadoa-widget://unknown"))) == nil)
        #expect(WidgetLink(url: try #require(URL(string: "yadoa-widget://entry/not-a-uuid"))) == nil)
        #expect(WidgetLink(url: try #require(URL(string: "yadoa-widget://new?category="))) == .newEntry(categoryKey: nil))
    }

    // MARK: - 跨天、跨月

    @Test("过了零点今天清零，本月不变；到了下个月本月也清零")
    func figuresResetAcrossDayAndMonth() throws {
        let snapshot = sampleSnapshot(day: 20260930)

        let sameDay = snapshot.figures(at: try date(2026, 9, 30, hour: 23), calendar: utcCalendar)
        #expect(sameDay.todayExpense == 86)
        #expect(sameDay.todayCount == 3)
        #expect(sameDay.monthExpense == 3_482.5)

        let nextDay = snapshot.figures(at: try date(2026, 10, 1, hour: 0), calendar: utcCalendar)
        #expect(nextDay.day == 20261001)
        #expect(nextDay.todayExpense == 0)
        #expect(nextDay.todayCount == 0)
        #expect(nextDay.monthExpense == 0)
        #expect(nextDay.monthIncome == 0)
        #expect(nextDay.monthNumber == 10)

        let laterSameMonth = sampleSnapshot(day: 20260915).figures(at: try date(2026, 9, 16, hour: 8), calendar: utcCalendar)
        #expect(laterSameMonth.todayExpense == 0)
        #expect(laterSameMonth.monthExpense == 3_482.5)
    }

    @Test("预算：过了零点按剩下的钱重新平分，到了下个月从头算；没设预算时没有")
    func budgetRollsOverAcrossDayAndMonth() throws {
        var snapshot = sampleSnapshot(day: 20260911)
        #expect(snapshot.budget(at: snapshot.figures(at: try date(2026, 9, 11, hour: 9), calendar: utcCalendar)) == nil)

        // 昨天为止花了 500，今天花了 20，9 月还有 20 天
        snapshot.monthlyBudget = 1_500
        snapshot.monthExpense = 520
        snapshot.todayExpense = 20
        func budget(on date: Date) throws -> BudgetToday {
            try #require(snapshot.budget(at: snapshot.figures(at: date, calendar: utcCalendar)))
        }
        #expect(try budget(on: date(2026, 9, 11, hour: 23)).state == .left(30))

        // 剩 980，还有 19 天
        let nextDay = try budget(on: date(2026, 9, 12, hour: 0))
        #expect(nextDay.daysLeft == 19)
        #expect(nextDay.state == .left(51))

        let nextMonth = try budget(on: date(2026, 10, 1, hour: 0))
        #expect(nextMonth.dayCount == 31)
        #expect(nextMonth.spent == 0)
        #expect(nextMonth.state == .left(48))
    }

    @Test("预记到之后日期的流水：到了那天算进今天，跨月后算进本月")
    func figuresCountUpcomingEntries() throws {
        var snapshot = sampleSnapshot(day: 20260911)
        snapshot.monthlyBudget = 1_500
        snapshot.monthExpense = 820
        snapshot.todayExpense = 20
        snapshot.upcoming = [
            WidgetSnapshot.UpcomingDay(day: 20260912, expense: 300, income: 0, count: 1),
            WidgetSnapshot.UpcomingDay(day: 20261001, expense: 100, income: 0, count: 1)
        ]

        // 今天之前花了 820 - 300 = 520，剩 980，还有 19 天，每天 51，预记的 300 超了 249
        let nextDay = snapshot.figures(at: try date(2026, 9, 12, hour: 0), calendar: utcCalendar)
        #expect(nextDay.todayExpense == 300)
        #expect(nextDay.todayCount == 1)
        #expect(nextDay.monthExpense == 820)
        let budget = try #require(snapshot.budget(at: nextDay))
        #expect(budget.state == .overToday(249))

        let dayAfter = snapshot.figures(at: try date(2026, 9, 13, hour: 0), calendar: utcCalendar)
        #expect(dayAfter.todayExpense == 0)
        #expect(dayAfter.monthExpense == 820)

        let nextMonth = snapshot.figures(at: try date(2026, 10, 1, hour: 0), calendar: utcCalendar)
        #expect(nextMonth.todayExpense == 100)
        #expect(nextMonth.monthExpense == 100)
    }

    // MARK: - 摘要文件

    @Test("旧版本写的摘要没有预算、预记合计这两项，照样读得出来，当作没有")
    func storeReadsSnapshotWithoutBudget() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let encoded = try JSONEncoder().encode(sampleSnapshot(day: 20260915))
        var object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["monthlyBudget"] = nil
        object["upcoming"] = nil
        try JSONSerialization.data(withJSONObject: object).write(to: url)

        let snapshot = try #require(WidgetSnapshotStore.read(from: url))
        #expect(snapshot.monthlyBudget == nil)
        #expect(snapshot.upcoming == nil)
        #expect(snapshot.todayCount == 3)
    }

    @Test("摘要写进文件再读出来一样；内容没变时不重写")
    func storeWritesOnlyChanges() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let snapshot = sampleSnapshot(day: 20260915)

        #expect(try WidgetSnapshotStore.write(snapshot, to: url))
        #expect(WidgetSnapshotStore.read(from: url) == snapshot)
        #expect(try WidgetSnapshotStore.write(snapshot, to: url) == false)

        var changed = snapshot
        changed.todayCount += 1
        #expect(try WidgetSnapshotStore.write(changed, to: url))
        #expect(WidgetSnapshotStore.read(from: url)?.todayCount == snapshot.todayCount + 1)
    }

    @Test("版本不对的摘要当作没有")
    func storeIgnoresOtherVersions() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        var snapshot = sampleSnapshot(day: 20260915)
        snapshot.version = WidgetSnapshot.currentVersion + 1
        try JSONEncoder().encode(snapshot).write(to: url)

        #expect(WidgetSnapshotStore.read(from: url) == nil)
    }

    @Test("控制中心记下的跳转只能取一次，超过一分钟作废")
    func pendingLinkIsTakenOnceAndExpires() throws {
        let url = temporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let now = try date(2026, 9, 15, hour: 9)

        WidgetPendingLink.save(.voice, now: now, to: url)
        #expect(WidgetPendingLink.take(now: now.addingTimeInterval(5), from: url) == .voice)
        #expect(WidgetPendingLink.take(now: now.addingTimeInterval(6), from: url) == nil)

        WidgetPendingLink.save(.newEntry(categoryKey: nil), now: now, to: url)
        #expect(WidgetPendingLink.take(now: now.addingTimeInterval(WidgetPendingLink.lifetime + 1), from: url) == nil)
    }

    // MARK: - 从账本生成

    @Test("今天、本月的数字和首页一致，最近几笔按首页顺序、支出带负号")
    func builderMatchesHomeFigures() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let context = ModelContext(container)
        let accountID = UUID()
        let base = try date(2026, 9, 15, hour: 8)
        let lunch = try expense(.dining, 32, day: 20260915, note: "午饭", savedAt: base, accountID: accountID)
        let latte = try expense(.dining, 30, day: 20260915, note: "拿铁", savedAt: base.addingTimeInterval(60), accountID: accountID)
        let salary = try AccountTransaction.validatingIncome(
            id: UUID(),
            accountID: accountID,
            category: .salary,
            amount: 12_000,
            currencyCode: "CNY",
            transactionDay: 20260915,
            savedAt: base.addingTimeInterval(120)
        )
        let yesterday = try expense(.transportation, 24, day: 20260914, note: "", savedAt: base.addingTimeInterval(600), accountID: accountID)
        let lastMonth = try expense(.shopping, 500, day: 20260831, note: "", savedAt: base, accountID: accountID)
        for transaction in [lunch, latte, salary, yesterday, lastMonth] {
            context.insert(transaction)
        }
        try context.save()

        let snapshot = WidgetSnapshotBuilder.make(
            in: context,
            settings: settings(),
            now: try date(2026, 9, 15, hour: 20),
            calendar: utcCalendar
        )

        #expect(snapshot.day == 20260915)
        #expect(snapshot.hasEntries)
        #expect(snapshot.todayExpense == 62)
        #expect(snapshot.todayCount == 3)
        #expect(snapshot.monthExpense == 86)
        #expect(snapshot.monthIncome == 12_000)
        // 同一天后记的在前，前一天的排在今天之后
        #expect(snapshot.recent.map(\.id) == [salary.id, latte.id, lunch.id])
        #expect(snapshot.recent.map(\.amount) == [12_000, -30, -32])
        #expect(snapshot.recent[1].title == "拿铁")
        #expect(snapshot.currencyCode == "CNY")
    }

    @Test("预记流水按日带进摘要：只带今天之后、到下个月底的")
    func builderCarriesUpcomingDays() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let context = ModelContext(container)
        let accountID = UUID()
        let base = try date(2026, 9, 15, hour: 8)
        let today = try expense(.dining, 10, day: 20260915, note: "", savedAt: base, accountID: accountID)
        let tomorrow = try expense(.dining, 300, day: 20260916, note: "", savedAt: base, accountID: accountID)
        let nextMonth = try expense(.shopping, 100, day: 20261002, note: "", savedAt: base, accountID: accountID)
        let tooFar = try expense(.shopping, 50, day: 20261101, note: "", savedAt: base, accountID: accountID)
        for transaction in [today, tomorrow, nextMonth, tooFar] {
            context.insert(transaction)
        }
        try context.save()

        let snapshot = WidgetSnapshotBuilder.make(
            in: context,
            settings: settings(),
            now: try date(2026, 9, 15, hour: 20),
            calendar: utcCalendar
        )

        let expected: [WidgetSnapshot.UpcomingDay] = [
            WidgetSnapshot.UpcomingDay(day: 20260916, expense: 300, income: 0, count: 1),
            WidgetSnapshot.UpcomingDay(day: 20261002, expense: 100, income: 0, count: 1)
        ]
        #expect(snapshot.upcoming == expected)
        #expect(snapshot.monthExpense == 310)
        #expect(snapshot.todayExpense == 10)
    }

    @Test("空账本：没有最近几笔，标成还没记账")
    func builderReportsEmptyLedger() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let snapshot = WidgetSnapshotBuilder.make(
            in: ModelContext(container),
            settings: settings(),
            now: try date(2026, 9, 15, hour: 20),
            calendar: utcCalendar
        )

        #expect(!snapshot.hasEntries)
        #expect(snapshot.recent.isEmpty)
        #expect(snapshot.todayExpense == 0)
        #expect(snapshot.categories.count == WidgetSnapshotBuilder.categoryLimit)
    }

    @Test("快捷分类按最近手动记的次数排，周期记账自动记的不算，不够四个按面板顺序补齐")
    func builderRanksQuickCategories() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let context = ModelContext(container)
        let accountID = UUID()
        let base = try date(2026, 9, 10, hour: 8)
        var transactions: [AccountTransaction] = []
        for offset in 0..<3 {
            transactions.append(
                try expense(.transportation, 5, day: 20260910, note: "", savedAt: base.addingTimeInterval(Double(offset)), accountID: accountID)
            )
        }
        transactions.append(try expense(.medical, 80, day: 20260911, note: "", savedAt: base, accountID: accountID))
        // 房租每月自动记，次数再多也不进快捷分类
        for offset in 0..<5 {
            let rent = try expense(.housing, 3_000, day: 20260901 + offset, note: "", savedAt: base, accountID: accountID)
            rent.recurringRuleID = UUID()
            transactions.append(rent)
        }
        // 太久以前的不算
        transactions.append(try expense(.pets, 10, day: 20260101, note: "", savedAt: base, accountID: accountID))
        for transaction in transactions {
            context.insert(transaction)
        }
        try context.save()

        let snapshot = WidgetSnapshotBuilder.make(
            in: context,
            settings: settings(),
            now: try date(2026, 9, 15, hour: 20),
            calendar: utcCalendar
        )
        let keys = snapshot.categories.map(\.key)

        let used = [ExpenseCategory.transportation.rawValue, ExpenseCategory.medical.rawValue]
        // 剩下两个按记账面板的顺序补齐，房租和太久以前的宠物不因次数排到前面
        let filler = BookkeepingCategoryCatalog.presets.items(for: .expense)
            .map(\.key)
            .filter { !used.contains($0) }
            .prefix(2)
        #expect(keys == used + filler)
    }

    @Test("每月总预算带进摘要，分类预算不算")
    func builderCarriesMonthlyBudget() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let repository = LocalBudgetRepository(container: container)
        func snapshot() throws -> WidgetSnapshot {
            WidgetSnapshotBuilder.make(
                in: ModelContext(container),
                settings: settings(),
                now: try date(2026, 9, 15, hour: 20),
                calendar: utcCalendar
            )
        }
        try repository.setBudget(500, categoryKey: "dining")
        #expect(try snapshot().monthlyBudget == nil)
        try repository.setBudget(6_000, categoryKey: nil)
        #expect(try snapshot().monthlyBudget == 6_000)
    }

    @Test("设置原样带进摘要")
    func builderCarriesSettings() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let snapshot = WidgetSnapshotBuilder.make(
            in: ModelContext(container),
            settings: WidgetSnapshotSettings(localeIdentifier: "en", currencyCode: "USD", isVoiceAvailable: false),
            now: try date(2026, 9, 15, hour: 20),
            calendar: utcCalendar
        )

        #expect(snapshot.localeIdentifier == "en")
        #expect(snapshot.currencyCode == "USD")
        #expect(!snapshot.isVoiceAvailable)
    }

    // MARK: - 辅助

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int) throws -> Date {
        try #require(utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
    }

    private func settings() -> WidgetSnapshotSettings {
        WidgetSnapshotSettings(localeIdentifier: "zh-Hans", currencyCode: "CNY", isVoiceAvailable: true)
    }

    private func expense(
        _ category: ExpenseCategory,
        _ amount: Decimal,
        day: Int,
        note: String,
        savedAt: Date,
        accountID: UUID
    ) throws -> AccountTransaction {
        try AccountTransaction.validatingExpense(
            id: UUID(),
            accountID: accountID,
            category: category,
            amount: amount,
            currencyCode: "CNY",
            transactionDay: day,
            note: note,
            savedAt: savedAt
        )
    }

    private func sampleSnapshot(day: Int) -> WidgetSnapshot {
        WidgetSnapshot(
            localeIdentifier: "zh-Hans",
            currencyCode: "CNY",
            hasEntries: true,
            isVoiceAvailable: true,
            day: day,
            todayExpense: 86,
            todayCount: 3,
            monthExpense: 3_482.5,
            monthIncome: 12_000,
            recent: [
                WidgetSnapshot.Entry(id: UUID(), title: "午饭", symbolName: "fork.knife", amount: -32, currencyCode: "CNY")
            ],
            categories: [
                WidgetSnapshot.Category(key: "dining", title: "餐饮", symbolName: "fork.knife")
            ]
        )
    }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("widget-test-\(UUID().uuidString).json")
    }
}
