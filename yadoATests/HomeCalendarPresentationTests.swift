import Foundation
import Testing
@testable import yadoA

/// 首页日历：每格写当天结余，口径和首页一致，默认选中哪天、格子里怎么写数字。
@Suite("首页日历")
@MainActor
struct HomeCalendarPresentationTests {
    private static let december = HomeMonth(year: 2026, month: 12)!
    private static let november = HomeMonth(year: 2026, month: 11)!
    private static let locale = Locale(identifier: "zh-Hans")

    /// 固定时区、每周从星期一开始，避免测试随运行设备变化。
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        calendar.firstWeekday = 2
        return calendar
    }

    // MARK: - 引导和换月

    @Test("引导：这个月记满三天才弹，看过不弹，预算引导没弹过时让它先来")
    func guideWaitsForEnoughDays() {
        #expect(HomeCalendarGuideCard.isDue(didSee: false, recordedDays: 3, awaitsBudgetGuide: false))
        #expect(!HomeCalendarGuideCard.isDue(didSee: false, recordedDays: 2, awaitsBudgetGuide: false))
        #expect(!HomeCalendarGuideCard.isDue(didSee: true, recordedDays: 9, awaitsBudgetGuide: false))
        #expect(!HomeCalendarGuideCard.isDue(didSee: false, recordedDays: 9, awaitsBudgetGuide: true))
    }

    @Test("按住月份列出最近六个月，从本月往前，跨年也对")
    func listsRecentMonths() throws {
        let day = try #require(calendar.date(from: DateComponents(year: 2027, month: 2, day: 28)))
        let months = HomeMonthSelectorMenu.recentMonths(today: day, calendar: calendar)
        #expect(months.map(\.value) == [202_702, 202_701, 202_612, 202_611, 202_610, 202_609])
    }

    // MARK: - 排格子

    @Test("每个月从 1 号排到月末，1 号前面按每周起始日空格")
    func laysOutMonth() throws {
        let monday = presentation(for: Self.december, entries: [])
        #expect(monday.days.map(\.day) == Array(1 ... 31))
        #expect(monday.days.first?.transactionDay == 20_261_201)
        // 2026 年 12 月 1 日是星期二
        #expect(monday.leadingBlankCount == 1)
        #expect(monday.weekdaySymbols.first == "一")

        var sundayFirst = calendar
        sundayFirst.firstWeekday = 1
        let sunday = presentation(for: Self.december, entries: [], calendar: sundayFirst)
        #expect(sunday.leadingBlankCount == 2)
        #expect(sunday.weekdaySymbols.first == "日")
    }

    @Test("格子里是收入减支出；没记账的日子空着，刚好抵掉的写 0")
    func showsDailyBalance() throws {
        let month = presentation(for: Self.december, entries: [
            try expense("32", day: 20_261_228),
            try expense("30.68", day: 20_261_228),
            try income("12686.2", day: 20_261_215),
            try expense("205.2", day: 20_261_215),
            try income("268", day: 20_261_209),
            try expense("268", day: 20_261_209),
            // 别的月份的不算进来
            try expense("999", day: 20_261_130)
        ])

        let today = try #require(month.days.first { $0.day == 28 })
        #expect(today.balance == Decimal(string: "-62.68"))
        #expect(today.balanceText == "-62.68")
        #expect(today.tone == .neutral)
        #expect(today.isToday)
        #expect(!today.isFuture)

        let payday = try #require(month.days.first { $0.day == 15 })
        #expect(payday.balance == 12_481)
        #expect(payday.balanceText == "+12,481")
        #expect(payday.tone == .positive)

        let even = try #require(month.days.first { $0.day == 9 })
        #expect(even.balance == 0)
        #expect(even.balanceText == "0")
        #expect(even.tone == .neutral)

        let blank = try #require(month.days.first { $0.day == 5 })
        #expect(blank.balance == nil)
        #expect(blank.balanceText == nil)
        #expect(blank.accessibilityLabel.contains("没有记账"))
        #expect(today.accessibilityLabel.contains("结余"))
        #expect(month.days.last?.isFuture == true)
    }

    @Test("转账和余额调整不进日历")
    func ignoresNonBookkeepingEntries() throws {
        let adjustment = try AccountTransaction.validatingBalanceAdjustment(
            id: UUID(),
            accountID: UUID(),
            balanceBefore: 100,
            balanceAfter: 2_600,
            currencyCode: "CNY",
            transactionDay: 20_261_212,
            savedAt: Date(timeIntervalSince1970: 1_786_608_000)
        )
        let month = presentation(for: Self.december, entries: [adjustment])
        #expect(month.days.allSatisfy { $0.balance == nil })
    }

    // MARK: - 选中哪一天

    @Test("本月默认选今天，别的月份选最晚记过账的一天，整月没记选 1 号")
    func picksDefaultDay() throws {
        let current = presentation(for: Self.december, entries: [try expense("10", day: 20_261_203)])
        #expect(current.selectedDay(picked: nil) == 20_261_228)
        #expect(current.selectedDay(picked: 20_261_203) == 20_261_203)
        // 上个月点过的那天换月后不再算数
        #expect(current.selectedDay(picked: 20_261_103) == 20_261_228)

        let earlier = presentation(for: Self.november, entries: [
            try expense("10", day: 20_261_103),
            try expense("10", day: 20_261_119)
        ])
        #expect(earlier.selectedDay(picked: nil) == 20_261_119)
        #expect(presentation(for: Self.november, entries: []).selectedDay(picked: nil) == 20_261_101)
    }

    @Test("没记账的一天也有日期和星期，记过的一天直接用首页那一组")
    func buildsDayGroup() throws {
        let december = overview(for: Self.december, entries: [try expense("10", day: 20_261_203)])

        let blank = HomeCalendarMonthPresentation.dayGroup(
            for: 20_261_205, in: december, locale: Self.locale, calendar: calendar
        )
        #expect(blank.rows.isEmpty)
        #expect(blank.formattedDate.contains("2026"))
        #expect(blank.formattedWeekday == "星期六")

        let recorded = HomeCalendarMonthPresentation.dayGroup(
            for: 20_261_203, in: december, locale: Self.locale, calendar: calendar
        )
        #expect(recorded == december.dayGroups.first)
    }

    // MARK: - 格子里的数字

    @Test("整数不写小数，满一千不写小数，满十万换成万或 K", arguments: [
        ("-32", "-32", "-32"),
        ("13.5", "+13.50", "+13.50"),
        ("-999.99", "-999.99", "-999.99"),
        ("12480.8", "+12,481", "+12,481"),
        ("-126862.2", "-12.7万", "-126.9K"),
        ("1234567.8", "+123.5万", "+1.2M")
    ])
    func formatsCellText(amount: String, chinese: String, english: String) throws {
        let balance = try #require(Decimal(string: amount))
        #expect(
            HomeCalendarMonthPresentation.cellText(for: balance, currencyCode: "CNY", locale: Self.locale) == chinese
        )
        #expect(
            HomeCalendarMonthPresentation.cellText(
                for: balance, currencyCode: "USD", locale: Locale(identifier: "en_US")
            ) == english
        )
    }

    // MARK: - 夹具

    /// 首页同一个月的投影，日历的数字都从它来。
    private func overview(for month: HomeMonth, entries: [AccountTransaction]) -> HomeOverviewMonthPresentation {
        HomeOverviewPresentation(transactions: entries, calendar: calendar, locale: Self.locale)
            .presentation(for: month)
    }

    /// 以 2026 年 12 月 28 日为今天排出一个月的日历。
    private func presentation(
        for month: HomeMonth,
        entries: [AccountTransaction],
        calendar: Calendar? = nil
    ) -> HomeCalendarMonthPresentation {
        HomeCalendarMonthPresentation(
            overview: overview(for: month, entries: entries),
            today: 20_261_228,
            currencyCode: "CNY",
            locale: Self.locale,
            calendar: calendar ?? self.calendar
        )
    }

    /// 一笔支出。
    private func expense(_ amount: String, day: Int) throws -> AccountTransaction {
        try AccountTransaction.validatingExpense(
            id: UUID(),
            accountID: UUID(),
            category: .dining,
            amount: try #require(Decimal(string: amount)),
            currencyCode: "CNY",
            transactionDay: day
        )
    }

    /// 一笔收入。
    private func income(_ amount: String, day: Int) throws -> AccountTransaction {
        try AccountTransaction.validatingIncome(
            id: UUID(),
            accountID: UUID(),
            category: .salary,
            amount: try #require(Decimal(string: amount)),
            currencyCode: "CNY",
            transactionDay: day
        )
    }
}
