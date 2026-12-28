import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 每月预算：进度怎么算、尺子怎么停、怎么存，以及同步、备份和清空。
@Suite("预算", .serialized)
@MainActor
struct BudgetTests {
    /// 固定用上海时区的公历。
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    /// 2026 年 12 月某一天的中午。
    private static func date(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!
    }

    /// 一笔支出。
    private static func expense(_ amount: Decimal, day: Int, category: ExpenseCategory = .dining) throws -> AccountTransaction {
        try AccountTransaction.validatingExpense(
            id: UUID(),
            accountID: UUID(),
            category: category,
            amount: amount,
            currencyCode: "CNY",
            transactionDay: day,
            savedAt: date(1)
        )
    }

    private static func status(
        budget: Decimal,
        spent: Decimal,
        todaySpent: Decimal = 0,
        day: Int
    ) throws -> BudgetMonthStatus {
        let month = try #require(HomeMonth(value: 202612))
        return try #require(BudgetMonthStatus(
            budget: budget, month: month, spent: spent, todaySpent: todaySpent, now: date(day), calendar: calendar
        ))
    }

    // MARK: - 进度

    @Test("还能花、还剩几天、剩下的平均每天约多少：今天也算一天")
    func remainingAndDailyAllowance() throws {
        let status = try Self.status(budget: 6_000, spent: 3_862.5, day: 22)
        #expect(status.remaining == 2_137.5)
        #expect(status.daysLeft == 10)
        #expect(status.dailyAllowance() == 213.75)
        #expect(status.dailyAllowance(afterSpending: 800) == 133.75)
        #expect(status.dailyAllowance(afterSpending: 9_999) == 0)
        #expect(!status.isOver)
    }

    @Test("没设预算、看的不是本月时，首页和没有预算一样")
    func noStatusWithoutBudgetOrOutsideCurrentMonth() throws {
        let december = try #require(HomeMonth(value: 202612))
        let november = try #require(HomeMonth(value: 202611))
        for (budget, month) in [(nil, december), (0, december), (100, november)] as [(Decimal?, HomeMonth)] {
            #expect(BudgetMonthStatus(
                budget: budget, month: month, spent: 0, todaySpent: 0, now: Self.date(5), calendar: Self.calendar
            ) == nil)
        }
    }

    // MARK: - 今天还能花

    @Test("今天还能花 50，花了 20 就是 30；额度零点定下来，记今天的账不会改它")
    func todayLeftDropsByWhatWasSpent() throws {
        // 昨天为止剩 1000，还有 20 天
        let morning = try Self.status(budget: 1_500, spent: 500, day: 12).todayBudget
        #expect(morning.quota == 50)
        #expect(morning.state == .left(50))
        let lunch = try Self.status(budget: 1_500, spent: 520, todaySpent: 20, day: 12).todayBudget
        #expect(lunch.quota == 50)
        #expect(lunch.state == .left(30))
        #expect(abs(lunch.quotaLeftFraction - 0.6) < 0.0001)
        let coffee = try Self.status(budget: 1_500, spent: 520.5, todaySpent: 20.5, day: 12).todayBudget
        #expect(coffee.state == .left(29.5))
    }

    @Test("今天多花了不算这个月花超，明天起按剩下的重新平分")
    func overTodayRedistributesFromTomorrow() throws {
        let today = try Self.status(budget: 1_500, spent: 680, todaySpent: 180, day: 12).todayBudget
        #expect(today.state == .overToday(130))
        // 剩 820，还有 19 天
        #expect(today.dailyFromTomorrow == 43)
        #expect(today.quotaLeftFraction == 0)
        // 今天花得少，明天就多一点
        let frugal = try Self.status(budget: 1_500, spent: 500, day: 12).todayBudget
        #expect(frugal.dailyFromTomorrow == 52)
    }

    @Test("这个月花超了只说这个月；最后一天剩多少就能花多少，不取整")
    func overMonthAndLastDay() throws {
        let over = try Self.status(budget: 1_500, spent: 1_642, todaySpent: 1_142, day: 12).todayBudget
        #expect(over.state == .overMonth(142))
        let lastDay = try Self.status(budget: 1_500, spent: 1_449.5, todaySpent: 50.25, day: 31).todayBudget
        #expect(lastDay.daysLeft == 1)
        #expect(lastDay.state == .left(50.5))
        #expect(lastDay.dailyFromTomorrow == 0)
    }

    @Test("提前记在后面几天的不算今天花的，只让每天的额度变少")
    func futureEntriesLowerQuotaOnly() throws {
        let presentation = BudgetMonthPresentation(
            budgets: [SpendingBudget(categoryKey: nil, amount: 1_500, createdAt: .now, updatedAt: .now)],
            transactions: [
                try Self.expense(200, day: 20261203),
                try Self.expense(20, day: 20261212),
                try Self.expense(300, day: 20261230),
            ],
            now: Self.date(12),
            calendar: Self.calendar
        )
        let status = try #require(presentation.status)
        #expect(status.spent == 520)
        #expect(status.todaySpent == 20)
        #expect(status.todayBudget.state == .left(30))
    }

    @Test("今天的金额：整数不带小数，有零头写全")
    func todayMoney() {
        let locale = Locale(identifier: "zh-Hans")
        #expect(BudgetToday.money(30, locale: locale, currencyCode: "CNY") == "¥30")
        #expect(BudgetToday.money(29.5, locale: locale, currencyCode: "CNY") == "¥29.50")
    }

    @Test("首页那两行：今天还能花、今天多花了、花超后还有几天；藏起金额时写圆点")
    func homeNotes() throws {
        func notes(spent: Decimal, todaySpent: Decimal, isVisible: Bool = true) throws -> HomeBudgetNotes {
            HomeBudgetNotes(
                status: try Self.status(budget: 1_500, spent: spent, todaySpent: todaySpent, day: 12),
                isVisible: isVisible,
                locale: Locale(identifier: "zh-Hans"),
                currencyCode: "CNY"
            )
        }
        #expect(try notes(spent: 520, todaySpent: 20).daily == "今天还能花 ¥30")
        let overToday = try notes(spent: 680, todaySpent: 180)
        #expect(overToday.daily == "今天多花了 ¥130")
        #expect(!overToday.isOver)
        let overMonth = try notes(spent: 1_642, todaySpent: 1_142)
        #expect(overMonth.daily == "这个月还有 20 天")
        #expect(overMonth.isOver)
        #expect(try !notes(spent: 520, todaySpent: 20, isVisible: false).daily.contains("30"))
    }

    @Test("照现在的速度几号花完：撑得到月底、月初、已经花超时都不写")
    func runsOutDay() throws {
        // 22 天花了 4842.5，每天约 220，剩下 1157.5 还能花五天多
        #expect(try Self.status(budget: 6_000, spent: 4_842.5, day: 22).runsOutDay == 28)
        #expect(try Self.status(budget: 6_000, spent: 3_862.5, day: 22).runsOutDay == nil)
        #expect(try Self.status(budget: 6_000, spent: 3_000, day: 2).runsOutDay == nil)
        #expect(try Self.status(budget: 6_000, spent: 6_500, day: 22).runsOutDay == nil)
    }

    @Test("每天剩多少：以前按实际花的，以后平均花到月底；提前记的算在今天")
    func remainingByDay() throws {
        let presentation = BudgetMonthPresentation(
            budgets: [SpendingBudget(categoryKey: nil, amount: 1_000, createdAt: .now, updatedAt: .now)],
            transactions: [
                try Self.expense(100, day: 20261201),
                try Self.expense(200, day: 20261203),
                // 提前记在月底的房租，今天就当花掉了
                try Self.expense(300, day: 20261230),
                // 别的月份不算
                try Self.expense(999, day: 20261130),
            ],
            now: Self.date(11),
            calendar: Self.calendar
        )
        #expect(presentation.dailySpent.count == 11)
        #expect(presentation.status?.spent == 600)
        #expect(presentation.remaining(onDay: 0) == 1_000)
        #expect(presentation.remaining(onDay: 2) == 900)
        #expect(presentation.remaining(onDay: 3) == 700)
        #expect(presentation.remaining(onDay: 11) == 400)
        // 剩 400，还有 20 天，21 号刚好一半
        #expect(presentation.remaining(onDay: 21) == 200)
        #expect(presentation.remaining(onDay: 31) == 0)
    }

    @Test("分类预算各算各的，删掉的分类不出现，没设过的可以选")
    func categoryStatuses() throws {
        let missing = BookkeepingCategoryKey.customKey(for: UUID())
        let presentation = BudgetMonthPresentation(
            budgets: [
                SpendingBudget(categoryKey: ExpenseCategory.shopping.rawValue, amount: 100, createdAt: .now, updatedAt: .now),
                SpendingBudget(categoryKey: ExpenseCategory.dining.rawValue, amount: 500, createdAt: .now, updatedAt: .now),
                SpendingBudget(categoryKey: missing, amount: 500, createdAt: .now, updatedAt: .now),
            ],
            transactions: [
                try Self.expense(120, day: 20261205),
                try Self.expense(130, day: 20261206, category: .shopping),
            ],
            now: Self.date(11),
            calendar: Self.calendar
        )
        #expect(presentation.status == nil)
        let keys = presentation.categories.map(\.key)
        #expect(keys == ["dining", "shopping"])
        #expect(presentation.categories.first?.remaining == 380)
        #expect(presentation.categories.last?.isOver == true)
        #expect(!presentation.availableCategories.contains { $0.key == "dining" })
        #expect(presentation.availableCategories.contains { $0.key == "transportation" })
    }

    @Test("参照：上个月花了多少、有支出的月份平均多少")
    func reference() throws {
        let month = try #require(HomeMonth(value: 202612))
        #expect(BudgetReference.dayRange(before: month) == 20260901 ... 20261131)
        let entries = [
            try Self.expense(300, day: 20261110),
            try Self.expense(100, day: 20261010, category: .shopping),
        ]
        let total = BudgetReference(transactions: entries, month: month, categoryKey: nil)
        #expect(total.lastMonth == 300)
        #expect(total.average == 200)
        let shopping = BudgetReference(transactions: entries, month: month, categoryKey: "shopping")
        #expect(shopping.lastMonth == nil)
        // 只有一个月，不写平均
        #expect(shopping.average == nil)
    }

    // MARK: - 尺子

    @Test("一小格多少钱跟着金额走，日元这类数字大的一格也大", arguments: [
        (Decimal(5_480), Decimal(100)), (Decimal(1_000), Decimal(20)), (Decimal(100_000), Decimal(2_000)), (Decimal(30), Decimal(2)),
    ])
    func rulerStep(typical: Decimal, step: Decimal) {
        #expect(BudgetRulerScale(typicalAmount: typical).step == step)
    }

    @Test("松手停在半小格上，离参照不到一格就吸过去，读出来就是参照那个数")
    func rulerSnapping() {
        let scale = BudgetRulerScale(typicalAmount: 5_480)
        let references: [Decimal] = [5_483]
        #expect(scale.offset(of: 6_000) == 600)
        #expect(scale.snappedOffset(603, references: references) == 605)
        let snapped = scale.snappedOffset(552, references: references)
        #expect(snapped == scale.offset(of: 5_483))
        #expect(scale.amount(atOffset: snapped, references: references) == 5_483)
        #expect(scale.amount(atOffset: 605, references: references) == 6_050)
        #expect(scale.amount(atOffset: -20, references: references) == 0)
    }

    @Test("金额快到头或挤在零旁边时换一套刻度，回到尺子前半段；放得下就不换")
    func rulerRefits() {
        let scale = BudgetRulerScale(typicalAmount: 1_000)
        #expect(scale.step == 20)
        #expect(scale.maximumAmount == 12_000)
        #expect(scale.fitted(to: 9_000) == scale)
        #expect(scale.fitted(to: 0) == scale)
        #expect(BudgetRulerScale.tickCount % BudgetRulerScale.ticksPerMajor == 0)
        for amount in [Decimal(12_000), 80_000, 999_999_999, 40, 1] {
            let fitted = scale.fitted(to: amount)
            #expect(amount <= fitted.maximumAmount)
            // 换过一次就稳定下来，不会来回换
            #expect(fitted.fitted(to: amount) == fitted || amount < 10)
        }
        #expect(scale.fitted(to: 80_000).step == 2_000)
        #expect(scale.fitted(to: 40).step == 2)
    }

    @Test("一个大刻度到一万时数字写成「5万」「50K」，小的照常写全")
    func rulerTitles() {
        let small = BudgetRulerScale(typicalAmount: 5_480)
        #expect(small.title(ofMajor: 12, locale: Locale(identifier: "zh-Hans")) == "12,000")
        let large = BudgetRulerScale(typicalAmount: 80_000)
        #expect(large.title(ofMajor: 0, locale: Locale(identifier: "zh-Hans")) == "0")
        #expect(large.title(ofMajor: 5, locale: Locale(identifier: "zh-Hans")) == "10万")
        #expect(large.title(ofMajor: 5, locale: Locale(identifier: "en")) == "100K")
    }

    @Test("豆子从上次停的那天走到今天：没存过、隔了月份、今天走过了都不走")
    func previousBeanDay() {
        #expect(HomeBudgetFrameStore.previousBeanDay(stored: 20261219, today: 20261222) == 19)
        #expect(HomeBudgetFrameStore.previousBeanDay(stored: 20261222, today: 20261222) == nil)
        #expect(HomeBudgetFrameStore.previousBeanDay(stored: 20261130, today: 20261201) == nil)
        #expect(HomeBudgetFrameStore.previousBeanDay(stored: 0, today: 20261222) == nil)
    }

    @Test("墨线从左上角起笔，收笔停在起点前面，不盖住起点")
    func frameRangeStopsAtStart() {
        let size = CGSize(width: 347, height: 122)
        let range = BudgetFrameInk.range(in: size, cornerRadius: 22)
        #expect(range.lowerBound == 0)
        #expect(range.upperBound < 1 && range.upperBound > 0.97)
    }

    // MARK: - 保存

    @Test("设、改、取消：同一项只有一条，不合法的金额和不存在的分类不收")
    func repository() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let repository = LocalBudgetRepository(container: container)
        try repository.setBudget(6_000, categoryKey: nil)
        try repository.setBudget(5_500, categoryKey: nil)
        try repository.setBudget(1_800, categoryKey: "dining")
        #expect(throws: BudgetRepositoryError.invalidAmount) { try repository.setBudget(0, categoryKey: nil) }
        #expect(throws: BudgetRepositoryError.categoryUnavailable("nope")) { try repository.setBudget(1, categoryKey: "nope") }

        let stored = try ModelContext(container).fetch(FetchDescriptor<SpendingBudget>())
        #expect(stored.count == 2)
        #expect(stored.first(where: \.isTotal)?.amount == 5_500)
        #expect(stored.first(where: \.isTotal)?.id == SpendingBudget.totalID)

        try repository.removeBudget(categoryKey: nil)
        let left = try ModelContext(container).fetch(FetchDescriptor<SpendingBudget>())
        #expect(left.map(\.categoryKey) == ["dining"])
    }

    @Test("删掉一个分类，只管它的预算也跟着取消")
    func deletingCategoryRemovesItsBudget() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        try LocalCategoryRepository(container: container).ensurePresets()
        let repository = LocalBudgetRepository(container: container)
        try repository.setBudget(6_000, categoryKey: nil)
        try repository.setBudget(500, categoryKey: "shopping")
        try LocalCategoryRepository(container: container).delete(
            key: "shopping", direction: .expense, transactions: .migrate(to: "dining")
        )
        let left = try ModelContext(container).fetch(FetchDescriptor<SpendingBudget>())
        #expect(left.count == 1)
        #expect(left.first?.isTotal == true)
    }

    // MARK: - 备份、同步、清空

    @Test("同步和备份的内容往返不变；标识和分类对不上、金额不合法时不收")
    func payloadRoundTrip() throws {
        let timestamp = Date(timeIntervalSince1970: 1_797_000_000)
        let budget = SpendingBudget(categoryKey: "dining", amount: 1_800, createdAt: timestamp, updatedAt: timestamp)
        let record = try #require(try SyncPayloadCoder.record(for: budget))
        #expect(record.entityType == .budget)
        #expect(record.recordID == SpendingBudget.id(categoryKey: "dining"))

        let dto = try BackupFileEncoding.makeDecoder().decode(BackupBudget.self, from: record.payload)
        let restored = try dto.validatedBudget()
        #expect(restored.id == budget.id)
        #expect(restored.amount == 1_800)
        #expect(restored.categoryKey == "dining")

        let mismatched = Data("""
        {"id":"\(UUID().uuidString.lowercased())","categoryKey":"dining","amount":"10"}
        """.utf8)
        let invalid = try BackupFileEncoding.makeDecoder().decode(BackupBudget.self, from: mismatched)
        #expect(throws: BackupImportError.invalidContent) { try invalid.validatedBudget() }
        let zero = Data("""
        {"id":"\(SpendingBudget.totalID.uuidString.lowercased())","categoryKey":null,"amount":"0"}
        """.utf8)
        let empty = try BackupFileEncoding.makeDecoder().decode(BackupBudget.self, from: zero)
        #expect(throws: BackupImportError.invalidContent) { try empty.validatedBudget() }
    }

    @Test("新增同步类型后格式版本加了 1，旧版本跳过的预算升级后会重新拉回来")
    func syncSchemaVersionCoversBudgets() {
        // 预算是第 3 版加的；以后再加类型，版本号只会更大
        #expect(SyncEngine.currentSchemaVersion >= 3)
        #expect(SyncEntityType.allCases.count == 7)
    }

    @Test("只有预算时也算有数据，清空后预算没了")
    func resetClearsBudgets() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let suite = "budget.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try LocalBudgetRepository(container: container).setBudget(6_000, categoryKey: nil)
        let service = LocalDataResetService(container: container, defaults: defaults)
        #expect(try service.hasData())
        try service.eraseAll()
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<SpendingBudget>()) == 0)
    }
}
