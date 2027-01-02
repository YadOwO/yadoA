import Foundation
import SwiftData
import Testing
@testable import yadoA

@Suite("首页跨账户投影与月份导航", .serialized)
@MainActor
struct HomeOverviewPresentationTests {
    @Test("首页把收入计入收入汇总并显示正向金额")
    func projectsIncomeTotalsAndRow() throws {
        let transaction = try AccountTransaction.validatingIncome(
            id: UUID(),
            accountID: UUID(),
            category: .salary,
            amount: 500,
            currencyCode: "CNY",
            transactionDay: 20260902
        )
        let month = try #require(HomeMonth(year: 2026, month: 9))
        let presentation = HomeOverviewPresentation(
            transactions: [transaction],
            now: try #require(date(year: 2026, month: 9, day: 2)),
            calendar: utcCalendar,
            locale: Locale(identifier: "zh-Hans")
        ).presentation(for: month)

        #expect(presentation.incomeTotal == 500)
        #expect(presentation.expenseTotal == 0)
        #expect(presentation.dayGroups.first?.incomeTotal == 500)
        #expect(presentation.dayGroups.first?.rows.first?.title == "工资")
        #expect(presentation.dayGroups.first?.rows.first?.formattedAmount.contains("500") == true)
    }

    @Test("首页按真实分类展示本地化标题和图标")
    func projectsSelectedCategoryTitleAndSymbol() throws {
        let transaction = try AccountTransaction.validatingExpense(
            id: UUID(),
            accountID: UUID(),
            category: .travel,
            amount: 20,
            currencyCode: "CNY",
            transactionDay: 20260831
        )
        let row = try #require(
            HomeOverviewPresentation.row(
                for: transaction,
                locale: Locale(identifier: "zh-Hans"),
                calendar: utcCalendar
            )
        )

        #expect(row.title == "旅行")
        #expect(row.symbolName == "airplane")
        #expect(row.accessibilityLabel.contains("旅行"))
    }

    @Test("跨账户查询使用业务日、保存时间和 UUID 的稳定排序")
    func descriptorUsesCrossAccountStableOrdering() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let context = ModelContext(dataContainer.modelContainer)
        context.autosaveEnabled = false
        let firstAccountID = UUID()
        let secondAccountID = UUID()
        let baseSavedAt = Date(timeIntervalSince1970: 1_786_608_000)
        let dayID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        let sameTimeLaterID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let sameTimeEarlierID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let olderDayID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!

        let transactions = [
            try dining(
                id: olderDayID,
                accountID: firstAccountID,
                amount: "1",
                transactionDay: 20260812,
                savedAt: baseSavedAt.addingTimeInterval(300)
            ),
            try dining(
                id: sameTimeEarlierID,
                accountID: firstAccountID,
                amount: "2",
                transactionDay: 20260813,
                savedAt: baseSavedAt
            ),
            try dining(
                id: dayID,
                accountID: secondAccountID,
                amount: "3",
                transactionDay: 20260813,
                savedAt: baseSavedAt.addingTimeInterval(60)
            ),
            try dining(
                id: sameTimeLaterID,
                accountID: secondAccountID,
                amount: "4",
                transactionDay: 20260813,
                savedAt: baseSavedAt
            )
        ]
        transactions.forEach { context.insert($0) }
        try context.save()

        let fetched = try ModelContext(dataContainer.modelContainer).fetch(
            HomeOverviewPresentation.descriptor()
        )

        let fetchedIDs: [UUID] = fetched.map(\.id)
        let expectedIDs: [UUID] = [dayID, sameTimeEarlierID, sameTimeLaterID, olderDayID]
        #expect(fetchedIDs == expectedIDs)
    }

    @Test("跨账户只投影有效餐饮流水并按天精确聚合")
    func projectsValidDiningAcrossAccountsAndGroupsByDay() throws {
        let firstAccountID = UUID()
        let secondAccountID = UUID()
        let baseSavedAt = Date(timeIntervalSince1970: 1_786_608_000)
        let newestID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let olderID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let invalidPayload = try dining(
            id: UUID(),
            accountID: firstAccountID,
            amount: "99",
            transactionDay: 20260813,
            savedAt: baseSavedAt
        )
        invalidPayload.amount = nil
        let unknownType = try dining(
            id: UUID(),
            accountID: firstAccountID,
            amount: "88",
            transactionDay: 20260813,
            savedAt: baseSavedAt
        )
        unknownType.typeRawValue = "futureType"
        let invalidDay = try dining(
            id: UUID(),
            accountID: secondAccountID,
            amount: "77",
            transactionDay: 20260813,
            savedAt: baseSavedAt
        )
        invalidDay.transactionDay = 20260899

        let presentation = HomeOverviewPresentation(
            transactions: [
                try dining(
                    id: olderID,
                    accountID: firstAccountID,
                    amount: "0.66",
                    transactionDay: 20260812,
                    savedAt: baseSavedAt.addingTimeInterval(300)
                ),
                try balanceAdjustment(
                    accountID: secondAccountID,
                    transactionDay: 20260813,
                    savedAt: baseSavedAt.addingTimeInterval(500)
                ),
                try dining(
                    id: newestID,
                    accountID: secondAccountID,
                    amount: "2.34",
                    transactionDay: 20260813,
                    note: "  午餐  ",
                    savedAt: baseSavedAt.addingTimeInterval(600)
                ),
                invalidPayload,
                unknownType,
                invalidDay
            ],
            now: try #require(date(year: 2026, month: 8, day: 20)),
            calendar: utcCalendar,
            locale: Locale(identifier: "en_US")
        )
        let month = try #require(HomeMonth(year: 2026, month: 8))
        let monthPresentation = presentation.presentation(for: month)

        #expect(presentation.availableMonths == [month])
        #expect(monthPresentation.incomeTotal == 0)
        #expect(monthPresentation.expenseTotal == Decimal(string: "3.00"))
        #expect(monthPresentation.dayGroups.map(\.transactionDay) == [20260813, 20260812])
        #expect(monthPresentation.dayGroups[0].expenseTotal == Decimal(string: "2.34"))
        #expect(monthPresentation.dayGroups[1].expenseTotal == Decimal(string: "0.66"))
        #expect(monthPresentation.dayGroups[0].rows.map(\.id) == [newestID])
        #expect(monthPresentation.dayGroups[0].rows[0].title == "午餐")
        #expect(monthPresentation.dayGroups[0].rows[0].subtitle == "Dining")
        #expect(monthPresentation.dayGroups[0].rows[0].formattedAmount == Decimal(-2.34).formatted(
            .currency(code: "CNY").locale(Locale(identifier: "en_US"))
        ))
    }

    @Test("初始月份优先当前月、最近历史月、最早未来月或当前空月")
    func selectsInitialMonthWithoutUsingMachineClock() throws {
        let current = try #require(HomeMonth(year: 2026, month: 8))
        let previous = try #require(HomeMonth(year: 2026, month: 7))
        let oldestPrevious = try #require(HomeMonth(year: 2026, month: 5))
        let earliestFuture = try #require(HomeMonth(year: 2026, month: 9))
        let laterFuture = try #require(HomeMonth(year: 2026, month: 11))

        #expect(
            HomeOverviewPresentation.initialMonth(
                now: try #require(date(year: 2026, month: 8, day: 20)),
                calendar: utcCalendar,
                availableMonths: [current, previous]
            ) == current
        )
        #expect(
            HomeOverviewPresentation.initialMonth(
                now: try #require(date(year: 2026, month: 8, day: 20)),
                calendar: utcCalendar,
                availableMonths: [oldestPrevious, previous]
            ) == previous
        )
        #expect(
            HomeOverviewPresentation.initialMonth(
                now: try #require(date(year: 2026, month: 8, day: 20)),
                calendar: utcCalendar,
                availableMonths: [laterFuture, earliestFuture]
            ) == earliestFuture
        )
        #expect(
            HomeOverviewPresentation.initialMonth(
                now: try #require(date(year: 2026, month: 8, day: 20)),
                calendar: utcCalendar,
                availableMonths: []
            ) == current
        )
    }

    @Test("空月份保留空状态且双向导航跳过连续空月")
    func emptyMonthCanNavigateInBothDirections() throws {
        let earlier = try #require(HomeMonth(year: 2026, month: 5))
        let selected = try #require(HomeMonth(year: 2026, month: 8))
        let later = try #require(HomeMonth(year: 2026, month: 11))
        let empty = try #require(HomeMonth(year: 2026, month: 7))
        let navigator = HomeMonthNavigator(availableMonths: [earlier, selected, later])
        let presentation = HomeOverviewPresentation(
            transactions: [],
            now: try #require(date(year: 2026, month: 8, day: 20)),
            calendar: utcCalendar,
            locale: Locale(identifier: "en_US")
        )

        #expect(navigator.earlierMonth(from: selected) == earlier)
        #expect(navigator.laterMonth(from: selected) == later)
        #expect(navigator.earlierMonth(from: earlier) == nil)
        #expect(navigator.laterMonth(from: later) == nil)
        #expect(presentation.presentation(for: empty).isEmpty)
    }

    @Test("按月查询只读当月收支，含月初月末，不含相邻月份、余额调整和转账")
    func monthDescriptorFetchesOnlyThatMonth() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let context = ModelContext(dataContainer.modelContainer)
        context.autosaveEnabled = false
        let accountID = UUID()
        let firstDay = try dining(id: UUID(), accountID: accountID, amount: "1", transactionDay: 20261201)
        let lastDay = try dining(id: UUID(), accountID: accountID, amount: "2", transactionDay: 20261231)
        let income = try AccountTransaction.validatingIncome(
            id: UUID(),
            accountID: accountID,
            category: .salary,
            amount: 3,
            currencyCode: "CNY",
            transactionDay: 20261215
        )
        let rows = [
            firstDay,
            lastDay,
            income,
            try dining(id: UUID(), accountID: accountID, amount: "4", transactionDay: 20261130),
            try dining(id: UUID(), accountID: accountID, amount: "5", transactionDay: 20270101),
            try balanceAdjustment(accountID: accountID, transactionDay: 20261210, savedAt: .now),
            try AccountTransaction.validatingTransfer(
                id: UUID(),
                fromAccountID: accountID,
                toAccountID: UUID(),
                amount: 6,
                currencyCode: "CNY",
                transactionDay: 20261220
            )
        ]
        rows.forEach { context.insert($0) }
        try context.save()

        let month = try #require(HomeMonth(year: 2026, month: 12))
        let fetched = try ModelContext(dataContainer.modelContainer).fetch(
            HomeOverviewPresentation.descriptor(for: month)
        )

        #expect(fetched.map(\.id) == [lastDay.id, income.id, firstDay.id])
    }

    @Test("前后最近的有数据月份只读一条，跳过中间的空月和余额调整")
    func neighborDescriptorsFindNearestMonthsWithEntries() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let context = ModelContext(dataContainer.modelContainer)
        context.autosaveEnabled = false
        let accountID = UUID()
        let rows = [
            try dining(id: UUID(), accountID: accountID, amount: "1", transactionDay: 20260315),
            try dining(id: UUID(), accountID: accountID, amount: "2", transactionDay: 20260520),
            try dining(id: UUID(), accountID: accountID, amount: "3", transactionDay: 20260810),
            try dining(id: UUID(), accountID: accountID, amount: "4", transactionDay: 20261101),
            try dining(id: UUID(), accountID: accountID, amount: "5", transactionDay: 20270105),
            // 余额调整不算有数据的月份
            try balanceAdjustment(accountID: accountID, transactionDay: 20260701, savedAt: .now),
            try balanceAdjustment(accountID: accountID, transactionDay: 20260901, savedAt: .now)
        ]
        rows.forEach { context.insert($0) }
        try context.save()
        let reader = ModelContext(dataContainer.modelContainer)

        let selected = try #require(HomeMonth(year: 2026, month: 8))
        let earlierDay = try reader.fetch(HomeOverviewPresentation.earlierEntryDescriptor(before: selected)).first?.transactionDay
        let laterDay = try reader.fetch(HomeOverviewPresentation.laterEntryDescriptor(after: selected)).first?.transactionDay
        #expect(earlierDay == 20260520)
        #expect(laterDay == 20261101)

        let navigator = HomeOverviewPresentation.monthNavigator(
            around: selected,
            monthHasEntries: true,
            earlierEntryDay: earlierDay,
            laterEntryDay: laterDay
        )
        #expect(navigator.earlierMonth(from: selected) == HomeMonth(year: 2026, month: 5))
        #expect(navigator.laterMonth(from: selected) == HomeMonth(year: 2026, month: 11))
        #expect(!navigator.availableMonths.isEmpty)

        // 最早和最晚的月份往外没有数据
        let oldest = try #require(HomeMonth(year: 2026, month: 3))
        #expect(try reader.fetch(HomeOverviewPresentation.earlierEntryDescriptor(before: oldest)).isEmpty)
        let newest = try #require(HomeMonth(year: 2027, month: 1))
        #expect(try reader.fetch(HomeOverviewPresentation.laterEntryDescriptor(after: newest)).isEmpty)

        // 空月份两边都没有数据时，导航器为空，首页据此显示“账本还空着”
        let emptyNavigator = HomeOverviewPresentation.monthNavigator(
            around: selected,
            monthHasEntries: false,
            earlierEntryDay: nil,
            laterEntryDay: nil
        )
        #expect(emptyNavigator.availableMonths.isEmpty)
    }

    @Test("按需读取的初始月份与按全部月份计算的结果一致")
    func initialMonthFromContextMatchesFullRule() throws {
        let now = try #require(date(year: 2026, month: 8, day: 20))
        let cases: [(days: [Int], expected: HomeMonth?)] = [
            ([20260805, 20260710], HomeMonth(year: 2026, month: 8)),
            ([20260501, 20260731], HomeMonth(year: 2026, month: 7)),
            ([20261102, 20260901], HomeMonth(year: 2026, month: 9)),
            ([], HomeMonth(year: 2026, month: 8))
        ]
        for testCase in cases {
            let dataContainer = try AccountDataContainer.inMemory()
            let context = ModelContext(dataContainer.modelContainer)
            context.autosaveEnabled = false
            for day in testCase.days {
                context.insert(try dining(id: UUID(), accountID: UUID(), amount: "1", transactionDay: day))
            }
            // 当前月只有余额调整时不算有数据
            context.insert(try balanceAdjustment(accountID: UUID(), transactionDay: 20260815, savedAt: now))
            try context.save()

            let expected = try #require(testCase.expected)
            let fromContext = HomeOverviewPresentation.initialMonth(
                in: ModelContext(dataContainer.modelContainer),
                now: now,
                calendar: utcCalendar
            )
            let fromAllMonths = HomeOverviewPresentation.initialMonth(
                now: now,
                calendar: utcCalendar,
                availableMonths: testCase.days.compactMap { HomeMonth(value: $0 / 100) }
            )
            #expect(fromContext == expected)
            #expect(fromContext == fromAllMonths)
        }
    }

    @Test("日期、月份、分类和金额跟随注入语言环境本地化")
    func localizesMonthDayAndRows() throws {
        let transaction = try dining(
            id: UUID(),
            accountID: UUID(),
            amount: "12.34",
            transactionDay: 20260813
        )
        let now = try #require(date(year: 2026, month: 8, day: 20))
        let month = try #require(HomeMonth(year: 2026, month: 8))
        let english = HomeOverviewPresentation(
            transactions: [transaction],
            now: now,
            calendar: utcCalendar,
            locale: Locale(identifier: "en_US")
        ).presentation(for: month)
        let chinese = HomeOverviewPresentation(
            transactions: [transaction],
            now: now,
            calendar: utcCalendar,
            locale: Locale(identifier: "zh-Hans")
        ).presentation(for: month)

        #expect(english.formattedMonth.contains("August"))
        #expect(english.dayGroups[0].formattedWeekday == "Thursday")
        #expect(english.dayGroups[0].rows[0].title == "Dining")
        #expect(chinese.dayGroups[0].formattedWeekday == "星期四")
        #expect(chinese.dayGroups[0].rows[0].title == "餐饮")
        #expect(chinese.dayGroups[0].rows[0].accessibilityLabel.contains("餐饮"))
    }

    @Test("首页主行优先展示备注，副行写分类名")
    func prefersNoteForRowTitle() throws {
        let transaction = try dining(
            id: UUID(),
            accountID: UUID(),
            amount: "12.34",
            transactionDay: 20260813,
            note: "工作午餐"
        )
        let month = try #require(HomeMonth(year: 2026, month: 8))
        let presentation = HomeOverviewPresentation(
            transactions: [transaction],
            now: try #require(date(year: 2026, month: 8, day: 20)),
            calendar: utcCalendar,
            locale: Locale(identifier: "zh-Hans")
        ).presentation(for: month)

        #expect(presentation.dayGroups[0].rows[0].title == "工作午餐")
        #expect(presentation.dayGroups[0].rows[0].subtitle == "餐饮")
    }

    @Test("备注与分类名相同时只写一行")
    func noteEqualToCategoryShowsSingleLine() throws {
        let transaction = try dining(
            id: UUID(),
            accountID: UUID(),
            amount: "12.34",
            transactionDay: 20260813,
            note: "餐饮"
        )
        let month = try #require(HomeMonth(year: 2026, month: 8))
        let presentation = HomeOverviewPresentation(
            transactions: [transaction],
            now: try #require(date(year: 2026, month: 8, day: 20)),
            calendar: utcCalendar,
            locale: Locale(identifier: "zh-Hans")
        ).presentation(for: month)

        #expect(presentation.dayGroups[0].rows[0].title == "餐饮")
        #expect(presentation.dayGroups[0].rows[0].subtitle == nil)
    }

    @Test("修改前后逐项对比图标、主行、副行和金额")
    func revisionDetectsChangedFields() throws {
        let id = UUID()
        let accountID = UUID()
        let locale = Locale(identifier: "zh-Hans")
        let before = try #require(HomeOverviewPresentation.row(
            for: try dining(id: id, accountID: accountID, amount: "12", transactionDay: 20260813, note: "午餐"),
            locale: locale,
            calendar: utcCalendar
        ))
        let after = try #require(HomeOverviewPresentation.row(
            for: try AccountTransaction.validatingExpense(
                id: id,
                accountID: accountID,
                category: .travel,
                amount: 30,
                currencyCode: "CNY",
                transactionDay: 20260813
            ),
            locale: locale,
            calendar: utcCalendar
        ))

        let revision = HomeOverviewRowRevision(previous: before, current: after)
        #expect(revision.isSymbolChanged)
        #expect(revision.isTitleChanged)
        #expect(revision.isSubtitleChanged)
        #expect(revision.isAmountChanged)
        #expect(revision.hasVisibleChanges)

        let unchanged = HomeOverviewRowRevision(previous: after, current: after)
        #expect(!unchanged.hasVisibleChanges)
    }

    @Test("删除残影插回同日原位置且不计入汇总")
    func retainsDeletedRowAtOriginalPositionWithoutTotals() throws {
        let accountID = UUID()
        let baseSavedAt = Date(timeIntervalSince1970: 1_786_608_000)
        let newer = try dining(
            id: UUID(), accountID: accountID, amount: "3", transactionDay: 20260813,
            savedAt: baseSavedAt.addingTimeInterval(300)
        )
        let deleted = try dining(
            id: UUID(), accountID: accountID, amount: "5", transactionDay: 20260813,
            savedAt: baseSavedAt.addingTimeInterval(200)
        )
        let older = try dining(
            id: UUID(), accountID: accountID, amount: "7", transactionDay: 20260813,
            savedAt: baseSavedAt.addingTimeInterval(100)
        )
        let deletedRow = try #require(
            HomeOverviewPresentation.deletedRow(
                for: deleted,
                locale: Locale(identifier: "zh-Hans"),
                calendar: utcCalendar
            )
        )
        let month = try #require(HomeMonth(year: 2026, month: 8))
        let presentation = HomeOverviewPresentation(
            transactions: [newer, older],
            now: try #require(date(year: 2026, month: 8, day: 20)),
            calendar: utcCalendar,
            locale: Locale(identifier: "zh-Hans")
        ).presentation(for: month, retaining: [deletedRow])

        #expect(presentation.dayGroups[0].rows.map(\.id) == [newer.id, deleted.id, older.id])
        #expect(presentation.dayGroups[0].expenseTotal == 10)
        #expect(presentation.expenseTotal == 10)
    }

    @Test("小账本不分月份：跨月跨年都在一页，残影留在原位但不计入笔数和合计")
    func allDaysSpanMonths() throws {
        let accountID = UUID()
        let baseSavedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let deleted = try dining(id: UUID(), accountID: accountID, amount: "7", transactionDay: 20261130, savedAt: baseSavedAt)
        let deletedRow = try #require(HomeOverviewPresentation.deletedRow(for: deleted, locale: Locale(identifier: "zh_CN")))
        let entries = HomeOverviewPresentation(
            transactions: [
                try dining(id: UUID(), accountID: accountID, amount: "10", transactionDay: 20261105, savedAt: baseSavedAt),
                try dining(id: UUID(), accountID: accountID, amount: "20", transactionDay: 20270102, savedAt: baseSavedAt),
                try dining(id: UUID(), accountID: accountID, amount: "30", transactionDay: 20270102, savedAt: baseSavedAt.addingTimeInterval(60)),
            ],
            locale: Locale(identifier: "zh_CN")
        ).allDays(retaining: [deletedRow])

        #expect(entries.dayGroups.map(\.transactionDay) == [20270102, 20261130, 20261105])
        #expect(entries.dayGroups.map(\.rows.count) == [2, 1, 1])
        #expect(entries.count == 3)
        #expect(entries.expenseTotal == 60)
        #expect(entries.incomeTotal == 0)
        #expect(HomeOverviewPresentation(transactions: []).allDays().dayGroups.isEmpty)
    }

    @Test("同一天删除多笔时，每条残影都回到删除前的位置")
    func retainsMultipleDeletedRowsInOriginalOrder() throws {
        let accountID = UUID()
        let base = Date(timeIntervalSince1970: 1_000)
        let newest = try dining(id: UUID(), accountID: accountID, amount: "1", transactionDay: 20260813, savedAt: base.addingTimeInterval(400))
        let deletedNewer = try dining(id: UUID(), accountID: accountID, amount: "2", transactionDay: 20260813, savedAt: base.addingTimeInterval(300))
        let middle = try dining(id: UUID(), accountID: accountID, amount: "3", transactionDay: 20260813, savedAt: base.addingTimeInterval(200))
        let deletedOlder = try dining(id: UUID(), accountID: accountID, amount: "4", transactionDay: 20260813, savedAt: base.addingTimeInterval(100))
        let deletedOldest = try dining(id: UUID(), accountID: accountID, amount: "5", transactionDay: 20260813, savedAt: base)
        let deletedRows = try [deletedOlder, deletedNewer, deletedOldest].map { transaction in
            try #require(HomeOverviewPresentation.deletedRow(for: transaction, locale: Locale(identifier: "zh-Hans"), calendar: utcCalendar))
        }
        let month = try #require(HomeMonth(year: 2026, month: 8))

        let presentation = HomeOverviewPresentation(
            transactions: [newest, middle],
            now: try #require(date(year: 2026, month: 8, day: 20)),
            calendar: utcCalendar,
            locale: Locale(identifier: "zh-Hans")
        ).presentation(for: month, retaining: deletedRows)

        #expect(presentation.dayGroups[0].rows.map(\.id) == [
            newest.id, deletedNewer.id, middle.id, deletedOlder.id, deletedOldest.id,
        ])
        #expect(presentation.expenseTotal == 4)
    }

    @Test("删除残影所在日期没有其他流水时仍保留日期分组，查询未刷新时不重复插入")
    func retainsDeletedRowDayGroupAndAvoidsDuplicates() throws {
        let accountID = UUID()
        let remaining = try dining(id: UUID(), accountID: accountID, amount: "3", transactionDay: 20260813)
        let deleted = try dining(id: UUID(), accountID: accountID, amount: "5", transactionDay: 20260812)
        let deletedRow = try #require(
            HomeOverviewPresentation.deletedRow(for: deleted, locale: Locale(identifier: "zh-Hans"), calendar: utcCalendar)
        )
        let month = try #require(HomeMonth(year: 2026, month: 8))
        let otherMonth = try #require(HomeMonth(year: 2026, month: 7))
        let now = try #require(date(year: 2026, month: 8, day: 20))

        let afterDeletion = HomeOverviewPresentation(
            transactions: [remaining],
            now: now,
            calendar: utcCalendar,
            locale: Locale(identifier: "zh-Hans")
        )
        let retained = afterDeletion.presentation(for: month, retaining: [deletedRow])
        #expect(retained.dayGroups.map(\.transactionDay) == [20260813, 20260812])
        #expect(retained.dayGroups[1].rows.map(\.id) == [deleted.id])
        #expect(retained.dayGroups[1].expenseTotal == 0)
        #expect(afterDeletion.presentation(for: otherMonth, retaining: [deletedRow]).isEmpty)

        let beforeRefresh = HomeOverviewPresentation(
            transactions: [remaining, deleted],
            now: now,
            calendar: utcCalendar,
            locale: Locale(identifier: "zh-Hans")
        ).presentation(for: month, retaining: [deletedRow])
        #expect(beforeRefresh.dayGroups[1].rows.map(\.id) == [deleted.id])
    }

    @Test("日期右边只写有数的那一边", arguments: [
        (Decimal(0), Decimal(60), "支出 ¥60.00"),
        (Decimal(500), Decimal(0), "收入 ¥500.00"),
        (Decimal(500), Decimal(60), "收入 ¥500.00 · 支出 ¥60.00")
    ])
    func writesOnlyNonzeroDaySummary(income: Decimal, expense: Decimal, expected: String) {
        let day = HomeOverviewDayPresentation(
            transactionDay: 20260902,
            formattedDate: "2026/9/2",
            formattedWeekday: "星期三",
            incomeTotal: income,
            expenseTotal: expense,
            rows: []
        )

        #expect(day.summaryText(locale: Locale(identifier: "zh-Hans"), currencyCode: "CNY") == expected)
    }

    /// 构造使用固定排序键的餐饮流水。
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

    /// 构造只用于确认首页过滤边界的余额调整流水。
    private func balanceAdjustment(
        accountID: UUID,
        transactionDay: Int,
        savedAt: Date
    ) throws -> AccountTransaction {
        try AccountTransaction.validatingBalanceAdjustment(
            id: UUID(),
            accountID: accountID,
            balanceBefore: 100,
            balanceAfter: 120,
            currencyCode: "CNY",
            transactionDay: transactionDay,
            savedAt: savedAt
        )
    }

    /// 创建测试使用的固定 UTC 公历。
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }

    /// 生成不依赖机器当前时间的公历日期。
    private func date(year: Int, month: Int, day: Int) -> Date? {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))
    }
}
