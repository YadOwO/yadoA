import Foundation
import Testing
@testable import yadoA

/// 账单报告只按业务日把有效收支归到这一期和上一期，结论都由这两期算出。
@Suite("账单月度、年度报告", .serialized)
@MainActor
struct BillReportPresentationTests {
    /// 使用固定时区，避免测试随运行设备日期和日历偏移。
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    /// 以 2026 年 12 月 13 日为今天。
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 13))!
    }

    private static let november = HomeMonth(year: 2026, month: 11)!
    private static let december = HomeMonth(year: 2026, month: 12)!

    @Test("周期前后移动跨年，业务日范围覆盖整月、整年")
    func scopeShiftsAcrossYears() {
        let january = BillReportScope.month(HomeMonth(year: 2026, month: 1)!)
        #expect(january.previous == .month(HomeMonth(year: 2025, month: 12)!))
        #expect(BillReportScope.month(Self.december).next == .month(HomeMonth(year: 2027, month: 1)!))
        #expect(BillReportScope.year(2026).previous == .year(2025))
        #expect(january.startDay == 20260101)
        #expect(january.endDay == 20260131)
        #expect(BillReportScope.year(2026).startDay == 20260101)
        #expect(BillReportScope.year(2026).endDay == 20261231)
        #expect(BillReportScope.year(2026).chartPeriod == .year)
        #expect(january.chartPeriod == .month)
    }

    @Test("过完的月份：收支、和上月比、分类排行、几个数和最大的几笔")
    func completedMonthReport() throws {
        let report = makeReport(try monthTransactions(), scope: .month(Self.november))

        #expect(report.totals.expense == 950)
        #expect(report.totals.income == 1200)
        #expect(report.previousTotals.expense == 150)
        #expect(report.previousTotals.income == 1000)
        #expect(report.hasPrevious)
        #expect(!report.isInProgress)
        #expect(!report.isUpcoming)
        #expect(report.isCompleted)
        #expect(report.sameTime == nil)
        #expect(report.elapsedDays == 30)
        #expect(report.recordedDays == 4)

        let expenseIDs: [String] = report.expenseRanking.map(\.id)
        #expect(expenseIDs == ["expense.housing", "expense.shopping", "expense.dining"])
        let incomeIDs: [String] = report.incomeRanking.map(\.id)
        #expect(incomeIDs == ["income.salary", "income.bonus"])

        let shopping = try #require(report.expenseRanking.first { $0.id == "expense.shopping" })
        let dining = try #require(report.expenseRanking.first { $0.id == "expense.dining" })
        let housing = try #require(report.expenseRanking.first { $0.id == "expense.housing" })
        #expect(abs((report.expenseChangeRatio(for: shopping) ?? 0) - 5.6) < 0.0001)
        #expect(abs((report.expenseChangeRatio(for: dining) ?? 0) - 0.2) < 0.0001)
        #expect(report.expenseChangeRatio(for: housing) == nil)

        let change = try #require(report.biggestCategoryChange)
        #expect(change.item.id == "expense.housing")
        #expect(change.delta == 500)

        #expect(report.peakExpenseDay == BillReportDayAmount(day: 20261101, amount: 500))
        let largestAmounts: [Decimal] = report.largestExpenses.map(\.amount)
        #expect(largestAmounts == [500, 300, 120])
        #expect(report.mostFrequentExpense?.item.id == "expense.shopping")
        #expect(report.mostFrequentExpense?.count == 2)
        #expect(report.dailyAverageExpense == Decimal(950) / 30)
        #expect(abs((report.savingsRate ?? 0) - 250.0 / 1200.0) < 0.0001)
        #expect(report.months.isEmpty)
    }

    @Test("过完的月份：逐日累计整月画完，不估月底")
    func completedMonthPace() throws {
        let report = makeReport(try monthTransactions(), scope: .month(Self.november))
        let pace = try #require(report.pace)
        #expect(pace.current.count == 30)
        #expect(pace.previous.count == 31)
        #expect(pace.current[0] == 500)
        #expect(pace.current[2] == 620)
        #expect(pace.current[10] == 950)
        #expect(pace.current.last == 950)
        #expect(pace.previous.last == 150)
        #expect(pace.hasPrevious)
        #expect(pace.axisDays == 31)
        #expect(pace.projectedTotal == nil)
    }

    @Test("没过完的月份：日均算到今天，累计只到今天，去掉最大的一天按日均估到月底，不写分类变化，和上月同期比")
    func inProgressMonth() throws {
        let transactions = [
            try expense("3000", .housing, day: 20261201),
            try expense("60", .dining, day: 20261205),
            try expense("60", .dining, day: 20261210),
            try expense("100", .dining, day: 20261103),
            try expense("500", .shopping, day: 20261120)
        ]
        let report = makeReport(transactions, scope: .month(Self.december))
        #expect(report.isInProgress)
        #expect(!report.isUpcoming)
        #expect(!report.isCompleted)
        #expect(report.elapsedDays == 13)
        #expect(report.biggestCategoryChange == nil)

        let pace = try #require(report.pace)
        #expect(pace.current.count == 13)
        #expect(pace.current.last == 3120)
        #expect(pace.daysInMonth == 31)
        // (3120 − 3000) ÷ 12 天 × 剩下 18 天 = 180
        #expect(pace.projectedTotal == 3300)

        // 上月同期只算 11 月 1–13 日，20 日那笔不算
        let sameTime = try #require(report.sameTime)
        #expect(sameTime.current.expense == 3120)
        #expect(sameTime.previous.expense == 100)
        #expect(report.previousTotals.expense == 600)

        let zh = Locale(identifier: "zh-Hans")
        let text = BillReportText(locale: zh, calendar: calendar, currencyCode: "CNY")
        let comparison = try #require(text.comparison(of: report))
        #expect(comparison.contains("同期"), "\(comparison)")
        let sentence = String(text.summary(of: report).characters)
        #expect(sentence.contains("同期多"), "\(sentence)")
        #expect(sentence.contains("3,020"), "\(sentence)")
    }

    @Test("没过完的月份：小结里「到今天花了」不含提前记的账，和同期比同一口径")
    func inProgressSummaryExcludesAdvanceRecords() throws {
        let transactions = [
            try expense("60", .dining, day: 20261205),
            try expense("3000", .housing, day: 20261220),
            try expense("100", .dining, day: 20261103)
        ]
        let report = makeReport(transactions, scope: .month(Self.december))
        let text = BillReportText(locale: Locale(identifier: "zh-Hans"), calendar: calendar, currencyCode: "CNY")
        let sentence = String(text.summary(of: report).characters)
        #expect(sentence.contains("60"), "\(sentence)")
        #expect(sentence.contains("同期少"), "\(sentence)")
        #expect(!sentence.contains("3,060"), "\(sentence)")
    }

    @Test("月底估算：不足三天、已经到月底或没花钱时不估")
    func projectionGuards() {
        let twoDays: [Decimal] = [10, 20]
        #expect(BillReportPace.projection(cumulative: twoDays, daysInMonth: 30) == nil)
        let zero: [Decimal] = [0, 0, 0]
        #expect(BillReportPace.projection(cumulative: zero, daysInMonth: 30) == nil)
        let wholeMonth: [Decimal] = Array(repeating: 1, count: 30)
        #expect(BillReportPace.projection(cumulative: wholeMonth, daysInMonth: 30) == nil)
        let steady: [Decimal] = [10, 20, 30, 40]
        // 去掉最大的一天（10）后日均 10，剩 26 天
        #expect(BillReportPace.projection(cumulative: steady, daysInMonth: 30) == 300)
    }

    @Test("订阅扣费只算订阅自动记账规则生成的支出，按规则数订阅个数")
    func subscriptionCharges() throws {
        let netflix = UUID(), music = UUID(), otherRule = UUID()
        let first = try expense("30", .entertainment, day: 20261105)
        first.recurringRuleID = netflix
        let second = try expense("15", .entertainment, day: 20261108)
        second.recurringRuleID = music
        let rent = try expense("2000", .housing, day: 20261101)
        rent.recurringRuleID = otherRule
        let plain = try expense("8", .dining, day: 20261109)

        let report = makeReport([first, second, rent, plain], scope: .month(Self.november), subscriptionRuleIDs: [netflix, music])
        #expect(report.subscriptionCharges == BillReportSubscriptionCharges(amount: 45, subscriptionCount: 2))

        let none = makeReport([rent, plain], scope: .month(Self.november), subscriptionRuleIDs: [netflix, music])
        #expect(none.subscriptionCharges == nil)
    }

    @Test("年度报告：12 个月，今天所在月份没过完，月均和最多最省只看过完、记过账的月份")
    func yearReport() throws {
        let transactions = [
            try income("1000", .salary, day: 20260105),
            try expense("400", .dining, day: 20260110),
            try income("1000", .salary, day: 20260305),
            try expense("100", .dining, day: 20260310),
            try expense("900", .shopping, day: 20261202),
            try expense("50", .dining, day: 20250610),
            try expense("70", .dining, day: 20251220)
        ]
        let report = makeReport(transactions, scope: .year(2026))
        #expect(report.months.count == 12)
        #expect(report.pace == nil)
        #expect(report.isInProgress)
        #expect(report.months[0].isCompleted)
        #expect(report.months[11].isInProgress)
        #expect(!report.months[11].isFuture)
        #expect(report.totals.expense == 1400)
        #expect(report.previousTotals.expense == 120)
        // 去年同期只算到 2025 年 12 月 13 日，20 日那笔不算
        #expect(report.sameTime == BillReportSameTime(
            current: BillTotals(income: 2000, expense: 1400, transactionCount: 5),
            previous: BillTotals(expense: 50, transactionCount: 1)
        ))

        let completedIDs: [Int] = report.completedMonths.map(\.id)
        #expect(completedIDs == [202601, 202603])
        #expect(report.busiestMonth?.id == 202601)
        #expect(report.leanestMonth?.id == 202603)
        #expect(report.monthlyAverage(of: .expense) == 250)
        #expect(report.monthlyAverage(of: .income) == 1000)
        #expect(report.monthlyAverage(of: .balance) == 750)
    }

    @Test("过完的一年没有进行中的月份；只有一个月记过账时不写最多最省")
    func pastYearReport() throws {
        let transactions = [try expense("80", .dining, day: 20250402)]
        let report = makeReport(transactions, scope: .year(2025))
        #expect(!report.isInProgress)
        #expect(report.elapsedDays == 365)
        #expect(report.months.allSatisfy { $0.isCompleted })
        #expect(report.busiestMonth == nil)
        #expect(report.leanestMonth == nil)
        #expect(!report.hasPrevious)
    }

    @Test("还没开始的月份：只有提前记的账，不和上个月比、不画节奏、不算日均、不写存下几成")
    func upcomingMonth() throws {
        let january = BillReportScope.month(HomeMonth(year: 2027, month: 1)!)
        let transactions = [
            try income("1000", .salary, day: 20270101),
            try expense("3000", .housing, day: 20270105),
            try expense("200", .dining, day: 20261210)
        ]
        let locale = Locale(identifier: "zh-Hans")
        let report = makeReport(transactions, scope: january, locale: locale)
        #expect(report.isUpcoming)
        #expect(!report.isInProgress)
        #expect(!report.isCompleted)
        #expect(report.hasPrevious)
        #expect(report.totals.expense == 3000)
        #expect(report.elapsedDays == 0)
        #expect(report.dailyAverageExpense == 0)
        #expect(report.pace == nil)
        #expect(report.biggestCategoryChange == nil)
        #expect(report.sameTime == nil)

        let text = BillReportText(locale: locale, calendar: calendar, currencyCode: "CNY")
        #expect(text.comparison(of: report) == nil)
        let sentence = String(text.summary(of: report).characters)
        #expect(sentence.contains("提前"), "\(sentence)")
        #expect(!sentence.contains("比"), "\(sentence)")
        #expect(!sentence.contains("存下"), "\(sentence)")
    }

    @Test("还没开始的一年：12 个月都是未来月份，没有月均")
    func upcomingYear() throws {
        let report = makeReport([try expense("3000", .housing, day: 20270105)], scope: .year(2027))
        #expect(report.isUpcoming)
        #expect(!report.isCompleted)
        #expect(report.elapsedDays == 0)
        #expect(report.months.allSatisfy { $0.isFuture })
        #expect(report.completedMonths.isEmpty)
        #expect(report.monthlyAverage(of: .expense) == nil)
    }

    @Test("一句话小结：写出比上月多多少、主要多在哪一类、收入存下几成")
    func summarySentence() throws {
        let locale = Locale(identifier: "zh-Hans")
        let report = makeReport(try monthTransactions(), scope: .month(Self.november), locale: locale)
        let text = BillReportText(locale: locale, calendar: calendar, currencyCode: "CNY")
        let sentence = String(text.summary(of: report).characters)
        #expect(sentence.contains("950"), "\(sentence)")
        #expect(sentence.contains("800"), "\(sentence)")
        #expect(!sentence.contains("**"), "\(sentence)")
        #expect(sentence.contains("21%"), "\(sentence)")
        #expect(text.change(0.12) == "↑12%")
        #expect(text.change(-0.08) == "↓8%")
        #expect(text.change(0.001) == AccountLocalization.string("bill.report.change.flat", locale: locale))
        #expect(text.change(nil) == nil)
    }

    // MARK: - 构造数据

    /// 10 月、11 月的收支，另有 9 月、12 月各一笔不该算进 11 月报告的。
    private func monthTransactions() throws -> [AccountTransaction] {
        [
            try income("1000", .salary, day: 20261001),
            try expense("100", .dining, day: 20261005),
            try expense("50", .shopping, day: 20261010),
            try income("1000", .salary, day: 20261101),
            try expense("500", .housing, day: 20261101),
            try expense("120", .dining, day: 20261103),
            try expense("300", .shopping, day: 20261111),
            try expense("30", .shopping, day: 20261111),
            try income("200", .bonus, day: 20261120),
            try expense("999", .dining, day: 20260930),
            try expense("999", .dining, day: 20261201)
        ]
    }

    private func makeReport(
        _ transactions: [AccountTransaction],
        scope: BillReportScope,
        subscriptionRuleIDs: Set<UUID> = [],
        locale: Locale = Locale(identifier: "en_US")
    ) -> BillReportPresentation {
        BillReportPresentation(
            transactions: transactions,
            scope: scope,
            subscriptionRuleIDs: subscriptionRuleIDs,
            now: now,
            calendar: calendar,
            locale: locale
        )
    }

    /// 构造一笔支出。
    private func expense(_ amount: String, _ category: ExpenseCategory, day: Int) throws -> AccountTransaction {
        try AccountTransaction.validatingExpense(
            id: UUID(), accountID: UUID(), category: category,
            amount: Decimal(string: amount)!, currencyCode: "CNY", transactionDay: day, savedAt: now
        )
    }

    /// 构造一笔收入。
    private func income(_ amount: String, _ category: IncomeCategory, day: Int) throws -> AccountTransaction {
        try AccountTransaction.validatingIncome(
            id: UUID(), accountID: UUID(), category: category,
            amount: Decimal(string: amount)!, currencyCode: "CNY", transactionDay: day, savedAt: now
        )
    }
}
