import CoreGraphics
import Foundation
import Testing
@testable import yadoA

/// 豆架：罐子按账本现算，活动月份记满天数才封罐，首页那一行只在该出现的几天出现。
@Suite("豆架", .serialized)
@MainActor
struct BeanShelfTests {
    /// 固定时区，避免测试随运行设备偏移。
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private static let january = HomeMonth(year: 2027, month: 1)!
    private static let december = HomeMonth(year: 2026, month: 12)!

    // MARK: - 架子

    @Test("有支出的月份各一罐，这个月空着也在；只有收入的月份和以后的月份不上架，新的一年在上面")
    func shelfListsMonths() throws {
        let shelf = makeShelf([
            try expense("30", day: 20261102),
            try expense("900", day: 20261105),
            try income("9000", day: 20261010),
            try expense("12", day: 20270301)
        ], now: date(2027, 1, 8))

        let months: [Int] = shelf.jars.map { $0.id }
        #expect(months == [202611, 202701])
        let years: [Int] = shelf.years.map { $0.year }
        #expect(years == [2027, 2026])
        #expect(shelf.filledCount == 1)

        let november = try #require(shelf.jars.first)
        let largest = try #require(november.beans.first { $0.id == november.largestID })
        #expect(largest.amount == 900)
        #expect(november.recordedDays == 2)
        #expect(november.closure == BeanJarClosure.closed)
        let current = try #require(shelf.jars.last)
        #expect(current.isCurrent)
        #expect(current.closure == BeanJarClosure.open)
    }

    @Test("账单页入口写的罐数和豆架上装了豆子的一致")
    func entryCountMatchesShelf() throws {
        let transactions = [
            try expense("30", day: 20261102),
            try expense("30", day: 20261202),
            try income("9000", day: 20261010),
            try expense("12", day: 20270301)
        ]
        let now = date(2027, 1, 8)
        let overview = BillOverviewPresentation(transactions: transactions, now: now, calendar: calendar)
        #expect(overview.jarCount == makeShelf(transactions, now: now).filledCount)
        #expect(overview.jarCount == 2)
    }

    @Test("豆架和月度报告摆的是同一堆豆子")
    func shelfMatchesReport() throws {
        let transactions = [
            try expense("30", day: 20261102),
            try expense("900", day: 20261105),
            try expense("900", day: 20261105),
            try expense("45", day: 20261105)
        ]
        let now = date(2026, 12, 13)
        let jar = try #require(makeShelf(transactions, now: now).jars.first)
        let content = try #require(makeContent(transactions, month: HomeMonth(year: 2026, month: 11)!, now: now))
        #expect(jar.pile == content.pile)
    }

    // MARK: - 特别版

    @Test("一月记满十天就封罐，同一天记几笔只算一天，收入也算")
    func januarySealsAfterTenDays() throws {
        var transactions = try (1...8).map { try expense("20", day: 20270100 + $0) }
        transactions.append(try expense("20", day: 20270108))
        transactions.append(try income("500", day: 20270109))
        let nine = try #require(makeShelf(transactions, now: date(2027, 1, 20)).jars.last)
        #expect(nine.daysLeftToSeal == 1)
        #expect(!nine.isSealed)

        transactions.append(try expense("20", day: 20270115))
        let ten = try #require(makeShelf(transactions, now: date(2027, 1, 20)).jars.last)
        #expect(ten.isSealed)
        #expect(ten.daysLeftToSeal == nil)
        #expect(ten.closure == BeanJarClosure.sealed)
    }

    @Test("一月过完没记满就是普通罐子，不再催；以后补记满了照样封")
    func januaryAfterwards() throws {
        let few = try (1...4).map { try expense("20", day: 20270100 + $0) }
        let plain = try #require(makeShelf(few, now: date(2027, 2, 3)).jars.first)
        #expect(plain.month == Self.january)
        #expect(plain.daysLeftToSeal == nil)
        #expect(plain.closure == BeanJarClosure.closed)

        let backfilled = try (1...10).map { try expense("20", day: 20270100 + $0) }
        let sealed = try #require(makeShelf(backfilled, now: date(2027, 2, 3)).jars.first)
        #expect(sealed.isSealed)
    }

    @Test("别的月份记得再多也不是特别版")
    func otherMonthsHaveNoEdition() throws {
        let transactions = try (1...20).map { try expense("20", day: 20261200 + $0) }
        let jar = try #require(makeShelf(transactions, now: date(2026, 12, 21)).jars.last)
        #expect(!jar.isSealed)
        #expect(jar.daysLeftToSeal == nil)
    }

    @Test("特别版的分享图换标题、写满笔画、不写金额")
    func sealedShareContent() throws {
        let transactions = try (1...12).map { try expense("20", day: 20270100 + $0) }
        let content = try #require(makeContent(transactions, month: Self.january, now: date(2027, 1, 20)))
        #expect(content.sealedEdition == BeanJarEdition.newYear)
        #expect(content.headline.contains("封好了"), "\(content.headline)")
        #expect(content.caption.contains("10"), "\(content.caption)")
        #expect(content.caption.contains("12"), "\(content.caption)")
        let side = content.side(marksLargest: true, showsAmounts: true)
        #expect(side == BeanJarScene.Side.tally(days: 10, total: 10))
        #expect(!content.accessibilityText(marksLargest: true, showsAmounts: true).contains(content.largestAmount))
    }

    @Test("封罐动画从开着盖走到封好，三步有先后")
    func ceremonyRunsInOrder() {
        #expect(BeanJarClosure(ceremony: 0) == BeanJarClosure.open)
        #expect(BeanJarClosure(ceremony: 1) == BeanJarClosure.sealed)
        let middle = BeanJarClosure(ceremony: 0.6)
        #expect(middle.lid == 1)
        #expect(middle.strip > 0)
        #expect(middle.strip < 1)
        #expect(middle.stamp == 0)
    }

    // MARK: - 首页那一行

    @Test("月初头三天提醒上个月的罐子盖好了，看过或过了三天就没有")
    func closedHint() throws {
        let entries = [try expense("30", day: 20261220)]
        let first = BeanShelfHomeHint.make(entries: entries, seenMonth: 0, offeredMonth: 0, today: 20270101)
        #expect(first == BeanShelfHomeHint(month: Self.december, kind: .closed))
        let third = BeanShelfHomeHint.make(entries: entries, seenMonth: 0, offeredMonth: 0, today: 20270103)
        #expect(third != nil)
        let fourth = BeanShelfHomeHint.make(entries: entries, seenMonth: 0, offeredMonth: 0, today: 20270104)
        #expect(fourth == nil)
        let seen = BeanShelfHomeHint.make(entries: entries, seenMonth: 202612, offeredMonth: 0, today: 20270101)
        #expect(seen == nil)
        let empty = BeanShelfHomeHint.make(entries: [], seenMonth: 0, offeredMonth: 0, today: 20270101)
        #expect(empty == nil)
    }

    @Test("一月记满的那天起三天提醒封好了")
    func sealedHint() throws {
        let entries = try (3...12).map { try expense("20", day: 20270100 + $0) }
        let sameDay = BeanShelfHomeHint.make(entries: entries, seenMonth: 202612, offeredMonth: 0, today: 20270112)
        #expect(sameDay == BeanShelfHomeHint(month: Self.january, kind: .sealed))
        let third = BeanShelfHomeHint.make(entries: entries, seenMonth: 202612, offeredMonth: 0, today: 20270114)
        #expect(third != nil)
        let later = BeanShelfHomeHint.make(entries: entries, seenMonth: 202612, offeredMonth: 0, today: 20270115)
        #expect(later == nil)
        let notYet = BeanShelfHomeHint.make(entries: Array(entries.dropLast()), seenMonth: 202612, offeredMonth: 0, today: 20270112)
        #expect(notYet == nil)
    }

    @Test("提前记了未来日期：第 10 天到了才提醒封好了")
    func sealedHintWaitsForFutureSealDay() throws {
        let entries = try (11...20).map { try expense("20", day: 20270100 + $0) }
        let early = BeanShelfHomeHint.make(entries: entries, seenMonth: 202612, offeredMonth: 0, today: 20270105)
        #expect(early == nil)
        let sameDay = BeanShelfHomeHint.make(entries: entries, seenMonth: 202612, offeredMonth: 0, today: 20270120)
        #expect(sameDay != nil)
        let third = BeanShelfHomeHint.make(entries: entries, seenMonth: 202612, offeredMonth: 0, today: 20270122)
        #expect(third != nil)
        let later = BeanShelfHomeHint.make(entries: entries, seenMonth: 202612, offeredMonth: 0, today: 20270123)
        #expect(later == nil)
    }

    @Test("还开着盖的罐子看过不算，盖好的才算；看旧罐子不会往回改")
    func markSeenOnlyCountsClosedJars() throws {
        let suiteName = "BeanShelfTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let transactions = [try expense("30", day: 20261102), try expense("30", day: 20261202), try expense("30", day: 20270102)]
        let jars = makeShelf(transactions, now: date(2027, 1, 2)).jars

        let current = try #require(jars.last)
        BeanShelfHomeHint.markJarOpened(current, defaults: defaults)
        #expect(defaults.integer(forKey: BeanShelfHomeHint.seenKey) == 0)
        BeanShelfHomeHint.markJarOpened(jars[1], defaults: defaults)
        #expect(defaults.integer(forKey: BeanShelfHomeHint.seenKey) == 202612)
        BeanShelfHomeHint.markJarOpened(jars[0], defaults: defaults)
        #expect(defaults.integer(forKey: BeanShelfHomeHint.seenKey) == 202612)
    }

    @Test("月初那句没理会，以后每个月都不写；打开过豆架才恢复")
    func ignoredHintStaysQuiet() throws {
        let suiteName = "BeanShelfTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        /// 按现在记着的状态，某一天要写的那一行。
        func hint(_ entries: [AccountTransaction], today: Int) -> BeanShelfHomeHint? {
            BeanShelfHomeHint.make(
                entries: entries,
                seenMonth: defaults.integer(forKey: BeanShelfHomeHint.seenKey),
                offeredMonth: defaults.integer(forKey: BeanShelfHomeHint.offeredKey),
                today: today
            )
        }
        let february = [try expense("30", day: 20270210)]
        let march = [try expense("30", day: 20270310)]
        let april = [try expense("30", day: 20270410)]

        let first = try #require(hint(february, today: 20270301))
        first.markOffered(defaults: defaults)
        // 同一个月初的三天里照常写
        let nextDay = hint(february, today: 20270302)
        #expect(nextDay == first)
        // 一直没理会，下个月初不写
        let ignored = hint(march, today: 20270401)
        #expect(ignored == nil)

        // 自己打开过豆架，再下个月初恢复
        let jars = makeShelf(march, now: date(2027, 4, 15)).jars
        BeanShelfHomeHint.markShelfOpened(jars, defaults: defaults)
        let restored = hint(april, today: 20270501)
        #expect(restored != nil)
    }

    @Test("打开豆架时盖好的那一罐算看过，刚封好的特别版要点开才算")
    func openingShelfMarksClosedJar() throws {
        let suiteName = "BeanShelfTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var transactions = try (1...10).map { try expense("20", day: 20270100 + $0) }
        transactions.append(try expense("30", day: 20261202))
        let jars = makeShelf(transactions, now: date(2027, 1, 10)).jars

        BeanShelfHomeHint.markShelfOpened(jars, defaults: defaults)
        #expect(defaults.integer(forKey: BeanShelfHomeHint.seenKey) == 202612)
        let sealed = try #require(jars.last)
        BeanShelfHomeHint.markJarOpened(sealed, defaults: defaults)
        #expect(defaults.integer(forKey: BeanShelfHomeHint.seenKey) == 202701)
    }

    // MARK: - 外部链接

    @Test("外部链接只认本 App 的 scheme 和合法的月份")
    func appLinkParsing() throws {
        let scheme = "top.yado1225.yadoA"
        let jar = AppLink(url: try url("top.yado1225.yadoa://jar/202701"), scheme: scheme)
        #expect(jar == AppLink.beanJar(Self.january))
        let shelf = AppLink(url: try url("top.yado1225.yadoA://shelf"), scheme: scheme)
        #expect(shelf == AppLink.beanShelf)
        let badMonth = AppLink(url: try url("top.yado1225.yadoA://jar/202713"), scheme: scheme)
        #expect(badMonth == nil)
        let missingMonth = AppLink(url: try url("top.yado1225.yadoA://jar"), scheme: scheme)
        #expect(missingMonth == nil)
        let otherScheme = AppLink(url: try url("yadoa-widget://home"), scheme: scheme)
        #expect(otherScheme == nil)
    }

    // MARK: - 构造

    private func url(_ text: String) throws -> URL {
        try #require(URL(string: text))
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func makeShelf(_ transactions: [AccountTransaction], now: Date) -> BeanShelfPresentation {
        BeanShelfPresentation(
            transactions: transactions, now: now, calendar: calendar, locale: Locale(identifier: "zh-Hans")
        )
    }

    /// 生成月度报告并取分享内容。
    private func makeContent(_ transactions: [AccountTransaction], month: HomeMonth, now: Date) -> BillShareContent? {
        let locale = Locale(identifier: "zh-Hans")
        let report = BillReportPresentation(
            transactions: transactions, scope: .month(month), now: now, calendar: calendar, locale: locale
        )
        return BillShareContent(
            report: report,
            text: BillReportText(locale: locale, calendar: calendar, currencyCode: "CNY")
        )
    }

    /// 构造一笔餐饮支出。
    private func expense(_ amount: String, day: Int) throws -> AccountTransaction {
        try AccountTransaction.validatingExpense(
            id: UUID(), accountID: UUID(), category: .dining,
            amount: Decimal(string: amount)!, currencyCode: "CNY", transactionDay: day, savedAt: date(2026, 12, 21)
        )
    }

    /// 构造一笔工资收入。
    private func income(_ amount: String, day: Int) throws -> AccountTransaction {
        try AccountTransaction.validatingIncome(
            id: UUID(), accountID: UUID(), category: .salary,
            amount: Decimal(string: amount)!, currencyCode: "CNY", transactionDay: day, savedAt: date(2026, 12, 21)
        )
    }
}
