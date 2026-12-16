import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 排行榜点进来的分类明细：周期范围、分类筛选和合计要与排行榜同一口径。
@Suite("分类明细")
@MainActor
struct CategoryEntriesTests {
    @Test("图表周期给出包含起止两天的业务日范围", arguments: ChartPeriod.allCases)
    func chartExposesInclusiveDayRange(period: ChartPeriod) throws {
        let anchorDate = try #require(date(year: 2026, month: 8, day: 19))
        let chart = ChartOverviewPresentation(
            period: period,
            anchorDate: anchorDate,
            transactions: [],
            calendar: utcCalendar,
            locale: Locale(identifier: "en_US"),
            currencyCode: "CNY"
        )
        let expected: (start: Int, end: Int) = switch period {
        // 测试日历以周一为一周开头
        case .week: (20260817, 20260823)
        case .month: (20260801, 20260831)
        case .year: (20260101, 20261231)
        }

        #expect(chart.dayRange?.startDay == expected.start)
        #expect(chart.dayRange?.endDay == expected.end)
    }

    @Test("分类明细只列这个分类在本期的流水，合计与排行榜相同")
    func entriesMatchRankingItem() throws {
        let anchorDate = try #require(date(year: 2026, month: 8, day: 19))
        let lunch = try dining(amount: "30.30", transactionDay: 20260819)
        let dinner = try dining(amount: "12.70", transactionDay: 20260801)
        let transactions = [
            lunch,
            dinner,
            // 下个月的餐饮、本月的购物和收入、余额调整都不算
            try dining(amount: "999", transactionDay: 20260901),
            try AccountTransaction.validatingExpense(
                id: UUID(), accountID: UUID(), category: .shopping,
                amount: 50, currencyCode: "CNY", transactionDay: 20260819
            ),
            try AccountTransaction.validatingIncome(
                id: UUID(), accountID: UUID(), category: .salary,
                amount: 500, currencyCode: "CNY", transactionDay: 20260819
            ),
            try AccountTransaction.validatingBalanceAdjustment(
                id: UUID(), accountID: UUID(), balanceBefore: 0,
                balanceAfter: 80, currencyCode: "CNY", transactionDay: 20260819
            )
        ]
        let chart = ChartOverviewPresentation(
            period: .month,
            anchorDate: anchorDate,
            transactions: transactions,
            calendar: utcCalendar,
            locale: Locale(identifier: "en"),
            currencyCode: "CNY"
        )
        let range = try #require(chart.dayRange)
        let rankingItem = try #require(chart.categoryRanking.first { $0.id == "expense.dining" })

        let entries = BookkeepingSearchPresentation(
            transactions: transactions,
            accounts: [],
            query: "",
            timeFilter: .custom(range),
            entryFilter: .expense,
            categoryID: rankingItem.id,
            calendar: utcCalendar,
            locale: Locale(identifier: "en")
        )

        #expect(entries.state == .results)
        #expect(Set(entries.dayGroups.flatMap(\.rows).map(\.id)) == [lunch.id, dinner.id])
        #expect(entries.dayGroups.map(\.transactionDay) == [20260819, 20260801])
        #expect(entries.summary?.count == 2)
        #expect(entries.summary?.expenseTotal == rankingItem.amount)
        #expect(entries.summary?.incomeTotal == .zero)
    }

    @Test("分类明细只读本期这个方向的流水，结果与读全部流水相同")
    func periodQueryMatchesFullScan() throws {
        let container = try AccountDataContainer.inMemory()
        let context = ModelContext(container.modelContainer)
        let english = Locale(identifier: "en")
        let transactions = [
            try dining(amount: "30.30", transactionDay: 20260831),
            try dining(amount: "12.70", transactionDay: 20260801),
            try dining(amount: "999", transactionDay: 20260901),
            try dining(amount: "888", transactionDay: 20260731),
            try AccountTransaction.validatingExpense(
                id: UUID(), accountID: UUID(), category: .shopping,
                amount: 50, currencyCode: "CNY", transactionDay: 20260819
            ),
            try AccountTransaction.validatingIncome(
                id: UUID(), accountID: UUID(), category: .salary,
                amount: 500, currencyCode: "CNY", transactionDay: 20260819
            )
        ]
        for transaction in transactions {
            context.insert(transaction)
        }
        try context.save()
        let anchorDate = try #require(date(year: 2026, month: 8, day: 19))

        let periodTransactions = try context.fetch(ChartOverviewPresentation.descriptor(
            period: .month, entryType: .expense, anchorDate: anchorDate, calendar: utcCalendar, locale: english
        ))
        let allTransactions = try context.fetch(ChartOverviewPresentation.descriptor())
        // 本期的支出：两笔餐饮和一笔购物
        #expect(periodTransactions.count == 3)

        func entries(from source: [AccountTransaction]) -> BookkeepingSearchPresentation {
            let chart = ChartOverviewPresentation(
                period: .month, anchorDate: anchorDate, transactions: source,
                calendar: utcCalendar, locale: english, currencyCode: "CNY"
            )
            return BookkeepingSearchPresentation(
                transactions: source,
                accounts: [],
                query: "",
                timeFilter: chart.dayRange.map(BookkeepingSearchTimeFilter.custom) ?? .all,
                entryFilter: .expense,
                categoryID: "expense.dining",
                calendar: utcCalendar,
                locale: english
            )
        }
        let narrowed = entries(from: periodTransactions)
        let full = entries(from: allTransactions)
        #expect(narrowed.dayGroups == full.dayGroups)
        #expect(narrowed.summary == full.summary)
        #expect(narrowed.dayGroups.map(\.transactionDay) == [20260831, 20260801])
    }

    @Test("只给分类条件也会出结果，不会停在搜索初始页")
    func categoryFilterAloneProducesResults() throws {
        let lunch = try dining(amount: "18", transactionDay: 20260819)
        let entries = BookkeepingSearchPresentation(
            transactions: [lunch, try dining(amount: "5", transactionDay: 20250101)],
            accounts: [],
            query: "",
            categoryID: "expense.dining",
            calendar: utcCalendar,
            locale: Locale(identifier: "en")
        )

        #expect(entries.state == .results)
        #expect(entries.summary?.count == 2)
        #expect(entries.suggestions.isEmpty)
    }

    @Test("分类标识的收支前缀对不上时没有结果")
    func categoryFilterRespectsDirection() throws {
        let entries = BookkeepingSearchPresentation(
            transactions: [try dining(amount: "18", transactionDay: 20260819)],
            accounts: [],
            query: "",
            categoryID: "income.dining",
            calendar: utcCalendar,
            locale: Locale(identifier: "en")
        )

        #expect(entries.state == .noResults)
        #expect(entries.summary == nil)
    }

    @Test("从分类标识取出分类 key")
    func parsesCategoryKey() {
        #expect(CategoryEntriesView.categoryKey(from: "expense.dining", entryType: .expense) == "dining")
        #expect(CategoryEntriesView.categoryKey(from: "income.salary", entryType: .income) == "salary")
        #expect(CategoryEntriesView.categoryKey(from: "expense.dining", entryType: .income) == nil)
        #expect(CategoryEntriesView.categoryKey(from: "expense.", entryType: .expense) == nil)
        #expect(CategoryEntriesView.categoryKey(from: "dining", entryType: .expense) == nil)
    }

    @Test("小结写笔数和合计，为零的一项不写")
    func summaryOmitsZeroTotals() {
        let english = Locale(identifier: "en")
        let summary = BookkeepingSearchSummary(count: 3, incomeTotal: .zero, expenseTotal: 128)

        #expect(
            summary.formatted(locale: english, currencyCode: "CNY")
                == "3 found · Expense " + Decimal(128).formattedCurrency(locale: english, currencyCode: "CNY")
        )
    }

    /// 创建独立账户的有效餐饮支出。
    private func dining(amount: String, transactionDay: Int) throws -> AccountTransaction {
        try AccountTransaction.validatingDiningExpense(
            id: UUID(),
            accountID: UUID(),
            amount: Decimal(string: amount)!,
            currencyCode: "CNY",
            transactionDay: transactionDay
        )
    }

    /// 以周一为一周开头的 UTC 公历，与图表投影测试一致。
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    /// 构造测试使用的 UTC 公历日期。
    private func date(year: Int, month: Int, day: Int) -> Date? {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))
    }
}
