import Foundation
import SwiftData
import Testing
@testable import yadoA

@Suite("记账搜索投影", .serialized)
@MainActor
struct BookkeepingSearchPresentationTests {
    @Test("初始建议按最近有效记账排序、去重并限制数量，且支持中英文搜索")
    func initialSuggestionsUseSearchableCategories() throws {
        let accountID = UUID()
        let expenses = try [ExpenseCategory.dining, .medical, .travel, .housing, .shopping, .transportation]
            .enumerated().map { index, category in
                try AccountTransaction.validatingExpense(
                    id: UUID(), accountID: accountID, category: category,
                    amount: 30, currencyCode: "CNY", transactionDay: 20260826 - index
                )
            }
        let recentShopping = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: accountID, category: .shopping,
            amount: 30, currencyCode: "CNY", transactionDay: 20260828
        )
        let salary = try AccountTransaction.validatingIncome(
            id: UUID(), accountID: accountID, category: .salary,
            amount: 500, currencyCode: "CNY", transactionDay: 20260829
        )
        let adjustment = try AccountTransaction.validatingBalanceAdjustment(
            id: UUID(), accountID: accountID, balanceBefore: 100,
            balanceAfter: 200, currencyCode: "CNY", transactionDay: 20260831
        )
        let invalidDate = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: accountID, category: .pets,
            amount: 30, currencyCode: "CNY", transactionDay: 20260831
        )
        invalidDate.transactionDay = 20260230
        let corrupted = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: accountID, category: .education,
            amount: 30, currencyCode: "CNY", transactionDay: 20260831
        )
        corrupted.amount = nil
        let transactions = expenses + [recentShopping, salary, adjustment, invalidDate, corrupted]
        for (locale, expected) in [
            (chineseLocale, ["工资", "购物", "餐饮", "医疗", "旅行"]),
            (englishLocale, ["Salary", "Shopping", "Dining", "Medical", "Travel"])
        ] {
            let initial = BookkeepingSearchPresentation(
                transactions: transactions, accounts: [], query: "", locale: locale
            )
            #expect(initial.state == .initial)
            #expect(initial.dayGroups.isEmpty)
            #expect(initial.suggestedCategories == expected)
            for category in initial.suggestedCategories {
                let result = BookkeepingSearchPresentation(
                    transactions: transactions, accounts: [], query: category, locale: locale
                )
                #expect(result.state == .results)
                #expect(result.suggestedCategories.isEmpty)
            }
        }
        let empty = BookkeepingSearchPresentation(transactions: [], accounts: [], query: "")
        #expect(empty.suggestedCategories.isEmpty)
    }

    @Test("收入分类支持搜索与详情展示")
    func incomeMatchesSearchAndDetail() throws {
        let transaction = try AccountTransaction.validatingIncome(
            id: UUID(),
            accountID: UUID(),
            category: .salary,
            amount: 500,
            currencyCode: "CNY",
            transactionDay: 20260902
        )
        let account = account(id: transaction.accountID, name: "Cash")
        let presentation = BookkeepingSearchPresentation(
            transactions: [transaction],
            accounts: [account],
            query: "工资",
            locale: chineseLocale
        )
        let detail = BookkeepingSearchPresentation.detail(
            for: transaction,
            account: account,
            ledgerCurrencyCode: "CNY",
            locale: chineseLocale
        )

        #expect(presentation.dayGroups.first?.rows.first?.categoryTitle == "工资")
        #expect(presentation.dayGroups.first?.rows.first?.formattedAmount.contains("500") == true)
        #expect(detail?.categoryTitle == "工资")
        #expect(detail?.formattedAmount.contains("500") == true)
    }

    @Test("备注支持包含匹配，结果行主行是备注、副行是分类")
    func noteMatchesAndLeadsRow() throws {
        let transaction = try dining(
            id: uuid("00000000-0000-0000-0000-000000000001"),
            accountID: uuid("00000000-0000-0000-0000-000000000101"),
            amount: "30",
            transactionDay: 20260826,
            note: "和朋友吃火锅"
        )
        let account = account(
            id: transaction.accountID,
            name: "现金"
        )

        let noteMatch = BookkeepingSearchPresentation(
            transactions: [transaction],
            accounts: [account],
            query: " 火锅 ",
            locale: chineseLocale
        )
        #expect(noteMatch.dayGroups.flatMap(\.rows).map(\.id) == [transaction.id])
        let row = noteMatch.dayGroups[0].rows[0]
        #expect(row.note == "和朋友吃火锅")
        #expect(row.lines == BookkeepingEntryLines(note: "和朋友吃火锅", categoryTitle: "餐饮"))
        #expect(row.lines.title == "和朋友吃火锅")
        #expect(row.lines.subtitle == "餐饮")
        #expect(row.accessibilityLabel.hasPrefix("和朋友吃火锅, 餐饮, "))
    }

    @Test("类别按当前语言环境匹配")
    func categoryMatchesLocalizedTitle() throws {
        let transaction = try dining(
            id: UUID(),
            accountID: UUID(),
            amount: "12.34",
            transactionDay: 20260826
        )
        let account = account(id: transaction.accountID, name: "Cash")

        let chinese = BookkeepingSearchPresentation(
            transactions: [transaction],
            accounts: [account],
            query: "餐",
            locale: chineseLocale
        )
        let english = BookkeepingSearchPresentation(
            transactions: [transaction],
            accounts: [account],
            query: "Din",
            locale: englishLocale
        )

        #expect(chinese.dayGroups.flatMap(\.rows).count == 1)
        #expect(english.dayGroups.flatMap(\.rows).count == 1)
        #expect(chinese.dayGroups[0].rows[0].categoryTitle == "餐饮")
        #expect(english.dayGroups[0].rows[0].categoryTitle == "Dining")
    }

    @Test("新增分类按中英文名称搜索并进入详情")
    func selectedCategoryMatchesSearchAndDetail() throws {
        let transaction = try AccountTransaction.validatingExpense(
            id: UUID(),
            accountID: UUID(),
            category: .medical,
            amount: 50,
            currencyCode: "CNY",
            transactionDay: 20260831
        )
        let account = account(id: transaction.accountID, name: "Cash")

        let chinese = BookkeepingSearchPresentation(
            transactions: [transaction],
            accounts: [account],
            query: "医疗",
            locale: chineseLocale
        )
        let english = BookkeepingSearchPresentation(
            transactions: [transaction],
            accounts: [account],
            query: "Medical",
            locale: englishLocale
        )
        let detail = BookkeepingSearchPresentation.detail(
            for: transaction,
            account: account,
            ledgerCurrencyCode: "CNY",
            locale: chineseLocale
        )

        #expect(chinese.dayGroups[0].rows[0].categoryTitle == "医疗")
        #expect(english.dayGroups[0].rows[0].categoryTitle == "Medical")
        #expect(detail?.categoryTitle == "医疗")
    }

    @Test("金额查询使用完整 Decimal 精确相等")
    func amountMatchesExactly() throws {
        let accountID = UUID()
        let transactions = try [
            dining(id: UUID(), accountID: accountID, amount: "30.00", transactionDay: 20260826),
            dining(id: UUID(), accountID: accountID, amount: "30.50", transactionDay: 20260825),
            dining(id: UUID(), accountID: accountID, amount: "130.00", transactionDay: 20260824)
        ]
        let account = account(id: accountID, name: "Cash")

        let thirty = BookkeepingSearchPresentation(
            transactions: transactions,
            accounts: [account],
            query: "30",
            locale: englishLocale
        )
        let thirtyWithDecimals = BookkeepingSearchPresentation(
            transactions: transactions,
            accounts: [account],
            query: "30.00",
            locale: englishLocale
        )
        let thirtyPointFive = BookkeepingSearchPresentation(
            transactions: transactions,
            accounts: [account],
            query: "30.5",
            locale: englishLocale
        )
        let currencyLike = BookkeepingSearchPresentation(
            transactions: transactions,
            accounts: [account],
            query: "¥30.00",
            locale: englishLocale
        )

        #expect(thirty.dayGroups.flatMap(\.rows).map(\.formattedAmount).count == 1)
        #expect(thirtyWithDecimals.dayGroups.flatMap(\.rows).map(\.formattedAmount).count == 1)
        #expect(thirtyPointFive.dayGroups.flatMap(\.rows).map(\.formattedAmount).count == 1)
        #expect(thirty.dayGroups[0].rows[0].formattedAmount.contains("30"))
        #expect(thirtyWithDecimals.dayGroups[0].rows[0].id == transactions[0].id)
        #expect(thirtyPointFive.dayGroups[0].rows[0].id == transactions[1].id)
        #expect(currencyLike.dayGroups.isEmpty)
    }

    @Test("区域小数分隔符可解析，混合金额字符不形成字符串包含匹配")
    func amountParsingUsesLocaleWithoutPartialMatching() throws {
        let accountID = UUID()
        let target = try dining(
            id: UUID(),
            accountID: accountID,
            amount: "30.50",
            transactionDay: 20260826,
            note: "午餐"
        )
        let other = try dining(
            id: UUID(),
            accountID: accountID,
            amount: "130.00",
            transactionDay: 20260825,
            note: "其他"
        )
        let account = account(id: accountID, name: "Cash")

        let comma = BookkeepingSearchPresentation(
            transactions: [target, other],
            accounts: [account],
            query: "30,50",
            locale: Locale(identifier: "de_DE")
        )
        let grouped = BookkeepingSearchPresentation(
            transactions: [target, other],
            accounts: [account],
            query: "1,000",
            locale: Locale(identifier: "de_DE")
        )
        let textStillMatches = BookkeepingSearchPresentation(
            transactions: [target, other],
            accounts: [account],
            query: "午",
            locale: chineseLocale
        )

        #expect(comma.dayGroups.flatMap(\.rows).map(\.id) == [target.id])
        #expect(grouped.dayGroups.isEmpty)
        #expect(textStillMatches.dayGroups.flatMap(\.rows).map(\.id) == [target.id])
    }

    @Test("关键词和业务日范围使用 OR 后 AND 语义")
    func queryAndClosedDateRangeIntersect() throws {
        let accountID = UUID()
        let transactions = try [
            dining(id: UUID(), accountID: accountID, amount: "10", transactionDay: 20260801, note: "早餐"),
            dining(id: UUID(), accountID: accountID, amount: "20", transactionDay: 20260815, note: "午餐"),
            dining(id: UUID(), accountID: accountID, amount: "30", transactionDay: 20260831, note: "晚餐")
        ]
        let range = try #require(
            BookkeepingSearchDateRange(startDay: 20260815, endDay: 20260831)
        )
        let account = account(id: accountID, name: "Cash")

        let dateOnly = BookkeepingSearchPresentation(
            transactions: transactions,
            accounts: [account],
            query: "",
            timeFilter: .custom(range),
            locale: englishLocale
        )
        let intersected = BookkeepingSearchPresentation(
            transactions: transactions,
            accounts: [account],
            query: "午",
            timeFilter: .custom(range),
            locale: chineseLocale
        )

        #expect(dateOnly.dayGroups.flatMap(\.rows).map(\.id) == [transactions[2].id, transactions[1].id])
        #expect(intersected.dayGroups.flatMap(\.rows).map(\.id) == [transactions[1].id])
        #expect(dateOnly.state == .results)
    }

    @Test("业务日范围包含首尾且拒绝反向区间")
    func dateRangeIsInclusiveAndOrdered() throws {
        let range = try #require(
            BookkeepingSearchDateRange(startDay: 20260815, endDay: 20260831)
        )

        #expect(range.contains(20260815))
        #expect(range.contains(20260831))
        #expect(range.contains(20260901) == false)
        #expect(BookkeepingSearchDateRange(startDay: 20260831, endDay: 20260815) == nil)
    }

    @Test("空关键词和不限时间是初始态，不展示全部流水")
    func emptyUnboundedSearchIsInitial() throws {
        let transaction = try dining(
            id: UUID(),
            accountID: UUID(),
            amount: "10",
            transactionDay: 20260826
        )
        let presentation = BookkeepingSearchPresentation(
            transactions: [transaction],
            accounts: [],
            query: " \n\t",
            locale: englishLocale
        )

        #expect(presentation.normalizedQuery.isEmpty)
        #expect(presentation.state == .initial)
        #expect(presentation.dayGroups.isEmpty)
    }

    @Test("余额调整、未知类型、损坏载荷和无效业务日均被排除")
    func invalidAndNonDiningTransactionsAreExcluded() throws {
        let accountID = UUID()
        let validDining = try dining(
            id: UUID(),
            accountID: accountID,
            amount: "10",
            transactionDay: 20260826,
            note: "命中"
        )
        let adjustment = try AccountTransaction.validatingBalanceAdjustment(
            id: UUID(),
            accountID: accountID,
            balanceBefore: 100,
            balanceAfter: 120,
            currencyCode: "CNY",
            transactionDay: 20260826,
            note: "命中"
        )
        let unknown = try dining(
            id: UUID(),
            accountID: accountID,
            amount: "10",
            transactionDay: 20260826,
            note: "命中"
        )
        unknown.typeRawValue = "futureType"
        let corrupted = try dining(
            id: UUID(),
            accountID: accountID,
            amount: "10",
            transactionDay: 20260826,
            note: "命中"
        )
        corrupted.amount = nil
        let invalidDay = try dining(
            id: UUID(),
            accountID: accountID,
            amount: "10",
            transactionDay: 20260826,
            note: "命中"
        )
        invalidDay.transactionDay = 20260230

        let presentation = BookkeepingSearchPresentation(
            transactions: [adjustment, unknown, corrupted, invalidDay, validDining],
            accounts: [account(id: accountID, name: "Cash")],
            query: "命中",
            locale: englishLocale
        )

        let rows = presentation.dayGroups.flatMap { $0.rows }
        #expect(rows.map { $0.id } == [validDining.id])
    }

    @Test("启用、停用和孤立账户都保留，且结果稳定排序")
    func accountLifecycleAndOrderingArePreserved() throws {
        let activeID = uuid("00000000-0000-0000-0000-000000000201")
        let inactiveID = uuid("00000000-0000-0000-0000-000000000202")
        let missingID = uuid("00000000-0000-0000-0000-000000000203")
        let sameTime = Date(timeIntervalSince1970: 100)
        let firstID = uuid("00000000-0000-0000-0000-000000000301")
        let secondID = uuid("00000000-0000-0000-0000-000000000302")
        let transactions = try [
            dining(id: firstID, accountID: activeID, amount: "10", transactionDay: 20260826, savedAt: sameTime),
            dining(id: secondID, accountID: activeID, amount: "20", transactionDay: 20260826, savedAt: sameTime),
            dining(id: UUID(), accountID: inactiveID, amount: "30", transactionDay: 20260825),
            dining(id: UUID(), accountID: missingID, amount: "40", transactionDay: 20260824)
        ]
        let presentation = BookkeepingSearchPresentation(
            transactions: transactions,
            accounts: [
                account(id: activeID, name: "Active"),
                account(id: inactiveID, name: "Inactive", deactivatedAt: sameTime)
            ],
            query: "",
            timeFilter: .custom(try #require(BookkeepingSearchDateRange(startDay: 20260824, endDay: 20260826))),
            locale: englishLocale
        )
        let rows = presentation.dayGroups.flatMap(\.rows)

        #expect(rows.map(\.id) == [firstID, secondID, transactions[2].id, transactions[3].id])
        #expect(rows[0].accountState == .active)
        #expect(rows[0].accountName == "Active")
        #expect(rows[2].accountState == .deactivated)
        #expect(rows[2].accountName == "Inactive")
        #expect(rows[3].accountState == .unavailable)
        #expect(rows[3].accountName == nil)
    }

    @Test("搜索投影在大数据量下先过滤后格式化")
    func representativeProjectionMeetsPerformanceBudget() throws {
        let accountID = UUID()
        let account = account(id: accountID, name: "Cash")
        let transactions = try (0..<10_000).map { index in
            try dining(
                id: UUID(),
                accountID: accountID,
                amount: "10",
                transactionDay: 20260101 + index % 28,
                note: index == 5_000 ? "火锅" : "普通餐"
            )
        }
        let start = Date()
        let presentation = BookkeepingSearchPresentation(
            transactions: transactions,
            accounts: [account],
            query: "火锅",
            locale: chineseLocale
        )
        let elapsed = Date().timeIntervalSince(start)

        #expect(presentation.dayGroups.flatMap(\.rows).count == 1)
        // 留足并行跑测试时的负载余量，只防止退化成逐条格式化。
        #expect(elapsed < 0.5)
    }

    @Test("收支方向单独筛选即出结果，并与关键词取交集；结果附带笔数和收支合计")
    func entryFilterNarrowsResultsAndSummarizes() throws {
        let accountID = UUID()
        let lunch = try dining(id: UUID(), accountID: accountID, amount: "20", transactionDay: 20260815, note: "午餐")
        let dinner = try dining(id: UUID(), accountID: accountID, amount: "30.5", transactionDay: 20260816, note: "晚餐")
        let salary = try AccountTransaction.validatingIncome(
            id: UUID(), accountID: accountID, category: .salary,
            amount: 500, currencyCode: "CNY", transactionDay: 20260817
        )
        let transactions = [lunch, dinner, salary]
        let account = account(id: accountID, name: "Cash")

        let expenses = BookkeepingSearchPresentation(
            transactions: transactions, accounts: [account], query: "",
            entryFilter: .expense, locale: chineseLocale
        )
        let income = BookkeepingSearchPresentation(
            transactions: transactions, accounts: [account], query: "",
            entryFilter: .income, locale: chineseLocale
        )
        let incomeLunch = BookkeepingSearchPresentation(
            transactions: transactions, accounts: [account], query: "午餐",
            entryFilter: .income, locale: chineseLocale
        )
        let everything = BookkeepingSearchPresentation(
            transactions: transactions, accounts: [account], query: "",
            timeFilter: .custom(try #require(BookkeepingSearchDateRange(startDay: 20260801, endDay: 20260831))),
            locale: chineseLocale
        )

        #expect(expenses.state == .results)
        #expect(expenses.dayGroups.flatMap(\.rows).map(\.id) == [dinner.id, lunch.id])
        #expect(expenses.summary == BookkeepingSearchSummary(
            count: 2, incomeTotal: 0, expenseTotal: try #require(Decimal(string: "50.5"))
        ))
        #expect(income.dayGroups.flatMap(\.rows).map(\.id) == [salary.id])
        #expect(incomeLunch.state == .noResults)
        #expect(incomeLunch.summary == nil)
        #expect(everything.summary == BookkeepingSearchSummary(
            count: 3, incomeTotal: 500, expenseTotal: try #require(Decimal(string: "50.5"))
        ))
    }

    @Test("常用时间范围覆盖完整的自然月和自然年，跨年时上月回到去年十二月")
    func timePresetsCoverWholeMonthsAndYears() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 9)))

        #expect(
            BookkeepingSearchTimePreset.thisMonth.range(today: today, calendar: calendar)
                == BookkeepingSearchDateRange(startDay: 20260101, endDay: 20260131)
        )
        #expect(
            BookkeepingSearchTimePreset.lastMonth.range(today: today, calendar: calendar)
                == BookkeepingSearchDateRange(startDay: 20251201, endDay: 20251231)
        )
        #expect(
            BookkeepingSearchTimePreset.thisYear.range(today: today, calendar: calendar)
                == BookkeepingSearchDateRange(startDay: 20260101, endDay: 20261231)
        )
    }

    @Test("最近搜索最新在前、忽略大小写去重、限制数量，并能原样存取")
    func historyKeepsNewestUniqueQueries() {
        var queries: [String] = []
        for query in ["Lunch", "火锅", "  ", " lunch "] {
            queries = BookkeepingSearchHistory.adding(query, to: queries)
        }
        #expect(queries == ["lunch", "火锅"])
        #expect(BookkeepingSearchHistory.decode(BookkeepingSearchHistory.encode(queries)) == queries)
        #expect(BookkeepingSearchHistory.decode("").isEmpty)

        for index in 0..<20 {
            queries = BookkeepingSearchHistory.adding("q\(index)", to: queries)
        }
        #expect(queries.count == BookkeepingSearchHistory.limit)
        #expect(queries.first == "q19")
    }

    @Test("结果行带分类图标，并标出因金额或文字命中的位置")
    func rowsExposeSymbolAndMatchPositions() throws {
        let accountID = UUID()
        let transaction = try dining(id: UUID(), accountID: accountID, amount: "30", transactionDay: 20260815, note: "和朋友吃火锅")
        let account = account(id: accountID, name: "Cash")

        let byAmount = BookkeepingSearchPresentation(
            transactions: [transaction], accounts: [account], query: "30", locale: chineseLocale
        )
        let byNote = BookkeepingSearchPresentation(
            transactions: [transaction], accounts: [account], query: "火锅", locale: chineseLocale
        )
        let amountRow = try #require(byAmount.dayGroups.first?.rows.first)
        let noteRow = try #require(byNote.dayGroups.first?.rows.first)

        #expect(amountRow.matchesAmount)
        #expect(amountRow.symbolName == ExpenseCategory.dining.symbolName)
        #expect(noteRow.matchesAmount == false)

        let note = try #require(noteRow.note)
        let range = try #require(
            BookkeepingSearchPresentation.matchRange(of: " 火锅 ", in: note, locale: chineseLocale)
        )
        #expect(note[range] == "火锅")
        #expect(BookkeepingSearchPresentation.matchRange(of: "  ", in: note, locale: chineseLocale) == nil)
        #expect(BookkeepingSearchPresentation.matchRange(of: "烧烤", in: note, locale: chineseLocale) == nil)
    }

    @Test("搜索页走的索引路径与一次性投影结果完全一致，含时间、收支方向和关键词的各种组合")
    func indexedSearchMatchesOneShotProjection() throws {
        let cashID = UUID()
        let cardID = UUID()
        let goneID = UUID()
        let accounts = [account(id: cashID, name: "Cash"), account(id: cardID, name: "Card", deactivatedAt: Date(timeIntervalSince1970: 2))]
        let transactions = [
            try dining(id: UUID(), accountID: cashID, amount: "30", transactionDay: 20260731, note: "火锅"),
            try dining(id: UUID(), accountID: cashID, amount: "12.5", transactionDay: 20260801, note: "Café latte"),
            try dining(id: UUID(), accountID: cardID, amount: "30", transactionDay: 20260815, note: "  "),
            try dining(id: UUID(), accountID: goneID, amount: "8", transactionDay: 20260831, note: "ＡＢ便利店"),
            try AccountTransaction.validatingIncome(
                id: UUID(), accountID: cashID, category: .salary,
                amount: 500, currencyCode: "CNY", transactionDay: 20260815
            ),
            try AccountTransaction.validatingBalanceAdjustment(
                id: UUID(), accountID: cashID, balanceBefore: 100,
                balanceAfter: 200, currencyCode: "CNY", transactionDay: 20260810
            ),
            try dining(id: UUID(), accountID: cashID, amount: "30", transactionDay: 20260901, note: "火锅")
        ]
        let august = try #require(BookkeepingSearchDateRange(startDay: 20260801, endDay: 20260831))
        let cases: [(String, BookkeepingSearchTimeFilter, BookkeepingSearchEntryFilter)] = [
            ("火锅", .all, .all),
            ("30", .all, .all),
            ("30", .custom(august), .all),
            ("cafe", .all, .all),
            ("ab", .all, .expense),
            ("", .custom(august), .all),
            ("", .all, .income),
            ("餐", .custom(august), .expense),
            ("没有这个", .all, .all)
        ]
        for locale in [chineseLocale, englishLocale] {
            // 搜索页的索引按最宽的范围建一次，再在索引上筛选
            let index = BookkeepingSearchIndex(transactions: transactions, accounts: accounts, locale: locale)
            for (query, timeFilter, entryFilter) in cases {
                let oneShot = BookkeepingSearchPresentation(
                    transactions: transactions, accounts: accounts, query: query,
                    timeFilter: timeFilter, entryFilter: entryFilter, locale: locale
                )
                let indexed = indexedPresentation(
                    index: index, query: query, timeFilter: timeFilter, entryFilter: entryFilter, locale: locale
                )
                #expect(indexed.state == oneShot.state)
                #expect(indexed.dayGroups == oneShot.dayGroups)
                #expect(indexed.summary == oneShot.summary)
                #expect(indexed.normalizedQuery == oneShot.normalizedQuery)
            }
        }

        let hotpot = indexedPresentation(
            index: BookkeepingSearchIndex(transactions: transactions, accounts: accounts, locale: chineseLocale),
            query: "火锅", timeFilter: .all, entryFilter: .all, locale: chineseLocale
        )
        #expect(hotpot.dayGroups.map(\.transactionDay) == [20260901, 20260731])
        let byAmount = indexedPresentation(
            index: BookkeepingSearchIndex(transactions: transactions, accounts: accounts, locale: chineseLocale),
            query: "30", timeFilter: .custom(august), entryFilter: .all, locale: chineseLocale
        )
        let row = try #require(byAmount.dayGroups.first?.rows.first)
        #expect(byAmount.dayGroups.flatMap(\.rows).count == 1)
        #expect(row.matchesAmount)
        #expect(row.accountName == "Card")
        #expect(row.accountState == .deactivated)
        #expect(row.note == nil)
    }

    @Test("结果项读 row 时才格式化，格式化结果与分组里的 rows 相同")
    func resultItemsFormatOnDemand() throws {
        let accountID = UUID()
        let transaction = try dining(id: UUID(), accountID: accountID, amount: "30", transactionDay: 20260815, note: "午餐")
        let presentation = BookkeepingSearchPresentation(
            transactions: [transaction], accounts: [account(id: accountID, name: "Cash")],
            query: "午餐", locale: chineseLocale
        )
        let day = try #require(presentation.dayGroups.first)
        #expect(day.items.map(\.id) == [transaction.id])
        #expect(day.items.map(\.row) == day.rows)
        #expect(day.rows.first?.formattedDate == day.formattedDate)
        #expect(day.rows.first?.lines.title == "午餐")
    }

    @Test("后台比对与主线程比对结果相同")
    func backgroundMatchingEqualsSynchronous() async throws {
        let accountID = UUID()
        let transactions = try (0..<3_000).map { index in
            try dining(
                id: UUID(), accountID: accountID, amount: index.isMultiple(of: 7) ? "30" : "10",
                transactionDay: 20260101 + index % 28, note: index.isMultiple(of: 5) ? "火锅 \(index)" : "普通餐"
            )
        }
        let index = BookkeepingSearchIndex(transactions: transactions, accounts: [], locale: chineseLocale)
        let candidates = BookkeepingSearchPresentation.candidateOffsets(in: index, timeFilter: .all, entryFilter: .all)
        for query in ["火锅", "30", "餐", "x"] {
            let parsedAmount = BookkeepingSearchPresentation.parsedAmount(from: query, locale: chineseLocale)
            let synchronous = BookkeepingSearchMatcher.matchingOffsets(
                keys: index.matchKeys, among: candidates, normalizedQuery: query,
                parsedAmount: parsedAmount, locale: chineseLocale
            )
            let background = await BookkeepingSearchMatcher.matchingOffsetsInBackground(
                keys: index.matchKeys, among: candidates, normalizedQuery: query,
                parsedAmount: parsedAmount, locale: chineseLocale
            )
            #expect(synchronous == background)
        }
    }

    @Test("关键词匹配忽略大小写、变音符和全半角，搜索结果与标出命中位置的判断始终一致")
    func matchingHandlesFoldingEdgeCases() throws {
        let accountID = UUID()
        let notes = ["Café latte", "ＡＢ便利店", "Straße", "İstanbul", "ﬁsh"]
        let transactions = try notes.enumerated().map { offset, note in
            try dining(id: UUID(), accountID: accountID, amount: "10", transactionDay: 20260801 + offset, note: note)
        }
        let account = account(id: accountID, name: "Cash")
        for query in ["cafe", "CAFÉ", "ab", "ａｂ", "ss", "STRASSE", "straße", "istanbul", "fish", "fi"] {
            for locale in [englishLocale, chineseLocale, Locale(identifier: "de_DE"), Locale(identifier: "tr_TR")] {
                let presentation = BookkeepingSearchPresentation(
                    transactions: transactions, accounts: [account], query: query, locale: locale
                )
                let matchedNotes = Set(presentation.dayGroups.flatMap(\.rows).compactMap(\.note))
                // 搜索判断命中与结果行标红用的是同一个规则，不会出现搜到了却标不出、或标出了却没搜到
                let expected = Set(notes.filter {
                    BookkeepingSearchPresentation.matchRange(of: query, in: $0, locale: locale) != nil
                })
                #expect(matchedNotes == expected, "query \(query) locale \(locale.identifier)")
            }
        }
        let cafe = BookkeepingSearchPresentation(
            transactions: transactions, accounts: [account], query: "CAFE", locale: englishLocale
        )
        let wide = BookkeepingSearchPresentation(
            transactions: transactions, accounts: [account], query: "ab", locale: englishLocale
        )
        #expect(cafe.dayGroups.flatMap(\.rows).compactMap(\.note) == ["Café latte"])
        #expect(wide.dayGroups.flatMap(\.rows).compactMap(\.note) == ["ＡＢ便利店"])
    }

    @Test("搜索页只读收支，并按时间范围（含首尾两天）和收支方向缩小读取")
    func searchDescriptorNarrowsFetch() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let context = ModelContext(container)
        let accountID = UUID()
        let july31 = try dining(id: UUID(), accountID: accountID, amount: "1", transactionDay: 20260731)
        let august1 = try dining(id: UUID(), accountID: accountID, amount: "2", transactionDay: 20260801)
        let august31 = try dining(id: UUID(), accountID: accountID, amount: "3", transactionDay: 20260831)
        let september1 = try dining(id: UUID(), accountID: accountID, amount: "4", transactionDay: 20260901)
        let salary = try AccountTransaction.validatingIncome(
            id: UUID(), accountID: accountID, category: .salary,
            amount: 500, currencyCode: "CNY", transactionDay: 20260815
        )
        let adjustment = try AccountTransaction.validatingBalanceAdjustment(
            id: UUID(), accountID: accountID, balanceBefore: 100,
            balanceAfter: 200, currencyCode: "CNY", transactionDay: 20260810
        )
        for transaction in [july31, august1, august31, september1, salary, adjustment] {
            context.insert(transaction)
        }
        try context.save()
        let august = try #require(BookkeepingSearchDateRange(startDay: 20260801, endDay: 20260831))

        func fetchedIDs(
            _ timeFilter: BookkeepingSearchTimeFilter,
            _ entryFilter: BookkeepingSearchEntryFilter
        ) throws -> Set<UUID> {
            Set(try context.fetch(
                BookkeepingSearchPresentation.descriptor(timeFilter: timeFilter, entryFilter: entryFilter)
            ).map(\.id))
        }

        // 右侧的集合、数组字面量先存成带类型的常量，避免 #expect 宏展开后类型检查超时。
        let expectedAllIDs: Set<UUID> = [july31.id, august1.id, august31.id, september1.id, salary.id]
        let expectedAugustIDs: Set<UUID> = [august1.id, august31.id, salary.id]
        let expectedAugustExpenseIDs: Set<UUID> = [august1.id, august31.id]
        let expectedIncomeIDs: Set<UUID> = [salary.id]

        let allIDs = try fetchedIDs(.all, .all)
        let augustIDs = try fetchedIDs(.custom(august), .all)
        let augustExpenseIDs = try fetchedIDs(.custom(august), .expense)
        let incomeIDs = try fetchedIDs(.all, .income)
        #expect(allIDs == expectedAllIDs)
        #expect(augustIDs == expectedAugustIDs)
        #expect(augustExpenseIDs == expectedAugustExpenseIDs)
        #expect(incomeIDs == expectedIncomeIDs)

        let recent = try context.fetch(BookkeepingSearchPresentation.suggestionDescriptor())
        #expect(BookkeepingSearchPresentation.suggestionDescriptor().fetchLimit == BookkeepingSearchPresentation.suggestionFetchLimit)
        let recentIDs: [UUID] = recent.map(\.id)
        let expectedRecentIDs: [UUID] = [september1.id, august31.id, salary.id, august1.id, july31.id]
        #expect(recentIDs == expectedRecentIDs)
    }

    @Test("输入停顿后才生效，清空或只差首尾空白时立即生效；没有任何条件时是初始页")
    func queryDebounceAndInitialState() throws {
        let pause = BookkeepingSearchQueryDebounce.pause
        #expect(BookkeepingSearchQueryDebounce.delay(for: "火", committed: "") == pause)
        #expect(BookkeepingSearchQueryDebounce.delay(for: "火锅", committed: "火") == pause)
        #expect(BookkeepingSearchQueryDebounce.delay(for: "", committed: "火锅") == nil)
        #expect(BookkeepingSearchQueryDebounce.delay(for: "   ", committed: "火锅") == nil)
        #expect(BookkeepingSearchQueryDebounce.delay(for: " 火锅 ", committed: "火锅") == nil)

        let range = try #require(BookkeepingSearchDateRange(startDay: 20260801, endDay: 20260831))
        #expect(BookkeepingSearchPresentation.isInitial(query: "  ", timeFilter: .all, entryFilter: .all))
        #expect(!BookkeepingSearchPresentation.isInitial(query: "a", timeFilter: .all, entryFilter: .all))
        #expect(!BookkeepingSearchPresentation.isInitial(query: "", timeFilter: .custom(range), entryFilter: .all))
        #expect(!BookkeepingSearchPresentation.isInitial(query: "", timeFilter: .all, entryFilter: .income))
        #expect(!BookkeepingSearchPresentation.isInitial(
            query: "", timeFilter: .all, entryFilter: .all, categoryID: "expense.dining"
        ))
    }

    /// 按搜索页的做法在已建好的索引上筛选：先按时间、收支方向挑候选，再比对关键词。
    private func indexedPresentation(
        index: BookkeepingSearchIndex,
        query: String,
        timeFilter: BookkeepingSearchTimeFilter,
        entryFilter: BookkeepingSearchEntryFilter,
        locale: Locale
    ) -> BookkeepingSearchPresentation {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedAmount = BookkeepingSearchPresentation.parsedAmount(from: normalizedQuery, locale: locale)
        let candidates = BookkeepingSearchPresentation.candidateOffsets(
            in: index, timeFilter: timeFilter, entryFilter: entryFilter
        )
        let matchedOffsets = normalizedQuery.isEmpty
            ? candidates
            : BookkeepingSearchMatcher.matchingOffsets(
                keys: index.matchKeys, among: candidates, normalizedQuery: normalizedQuery,
                parsedAmount: parsedAmount, locale: locale
            ) ?? []
        return BookkeepingSearchPresentation(
            index: index,
            matchedOffsets: matchedOffsets,
            normalizedQuery: normalizedQuery,
            timeFilter: timeFilter,
            entryFilter: entryFilter,
            parsedAmount: parsedAmount,
            locale: locale
        )
    }

    private var englishLocale: Locale { Locale(identifier: "en_US") }

    private var chineseLocale: Locale { Locale(identifier: "zh-Hans") }

    private func dining(
        id: UUID,
        accountID: UUID,
        amount: String,
        transactionDay: Int,
        note: String = "",
        savedAt: Date = Date(timeIntervalSince1970: 1_786_608_000)
    ) throws -> AccountTransaction {
        try AccountTransaction.validatingDiningExpense(
            id: id,
            accountID: accountID,
            amount: try #require(Decimal(string: amount)),
            currencyCode: "CNY",
            transactionDay: transactionDay,
            note: note,
            savedAt: savedAt
        )
    }

    private func account(
        id: UUID,
        name: String,
        deactivatedAt: Date? = nil
    ) -> Account {
        Account(
            id: id,
            typeRawValue: AccountType.cash.rawValue,
            templateID: nil,
            name: name,
            note: nil,
            lastFourDigits: nil,
            balance: 100,
            currencyCode: "CNY",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1),
            deactivatedAt: deactivatedAt
        )
    }

    private func uuid(_ value: String) -> UUID {
        UUID(uuidString: value)!
    }
}
