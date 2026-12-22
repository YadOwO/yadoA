import CoreGraphics
import Foundation
import Testing
@testable import yadoA

/// 月度分享图：记过账的一天一颗豆，摆法稳定且都在罐子里，文字不带备注。
@Suite("月度分享图", .serialized)
@MainActor
struct BillShareTests {
    /// 固定时区，避免测试随运行设备偏移。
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

    @Test("记过账的一天一颗豆，上个月的不算；最大的一笔只写分类和日期，不写备注")
    func contentCountsRecordedDays() throws {
        let content = try #require(makeContent(try transactions(), scope: .month(Self.november)))
        #expect(content.id == 202611)
        let days: [Int] = content.pile.beans.map { $0.id }
        #expect(days == [20261102, 20261110, 20261111, 20261120])
        #expect(content.pile.largestID == 20261111)
        #expect(content.headline.contains("4"), "\(content.headline)")
        #expect(content.totalLine.contains("1,240"), "\(content.totalLine)")

        let peak = try #require(content.peak)
        #expect(peak.value.contains("11"), "\(peak.value)")
        #expect(peak.detail == nil)
        #expect(content.peakAmount?.text.contains("1,150") == true)
        let largest = try #require(content.largest)
        #expect(!largest.value.contains("体检"), "\(largest.value)")
        #expect(largest.detail?.text.contains("11") == true)
        #expect(content.largestAmount?.text.contains("1,150") == true)
        #expect(content.frequent?.value.contains("3") == true)
    }

    @Test("看什么，总数和最大的一天就写什么")
    func contentFollowsMeasure() throws {
        let entries = try transactions()
        let count = try #require(makeContent(entries, scope: .month(Self.november), measure: .count))
        // 11 月 2 日记了两笔；笔数不是金额，不用打开「显示金额」
        #expect(count.pile.largestID == 20261102)
        #expect(count.peak?.detail?.text.contains("2") == true)
        #expect(count.peakAmount == nil)

        let income = try #require(makeContent(entries, scope: .month(Self.november), measure: .income))
        #expect(income.pile.largestID == 20261110)
        #expect(income.totalLine.contains("9,000"), "\(income.totalLine)")
        #expect(income.peakAmount?.style == BeanJarScene.Note.Detail.Style.marked)

        let balance = try #require(makeContent(entries, scope: .month(Self.november), measure: .balance))
        #expect(balance.totalLine.contains("7,760"), "\(balance.totalLine)")
        #expect(balance.peakAmount?.style == BeanJarScene.Note.Detail.Style.strong)

        let surplus = try #require(makeContent(entries, scope: .month(Self.november), measure: .surplus))
        #expect(surplus.peakAmount?.style == BeanJarScene.Note.Detail.Style.positive)
        #expect(surplus.totalLine == balance.totalLine)

        let spending = [try expense("30", .dining, day: 20261102)]
        let negative = try #require(makeContent(spending, scope: .month(Self.november), measure: .balance))
        #expect(negative.peakAmount?.style == BeanJarScene.Note.Detail.Style.negative)
        #expect(negative.peak?.label != balance.peak?.label)
    }

    @Test("读屏文字跟着两个开关走，默认不念金额")
    func accessibilityFollowsOptions() throws {
        let content = try #require(makeContent(try transactions(), scope: .month(Self.november)))
        let peak = try #require(content.peak)
        let amount = try #require(content.peakAmount).text
        let standard = content.accessibilityText(marksLargest: true, showsAmounts: false)
        #expect(standard.contains(peak.label))
        #expect(!standard.contains(amount))
        #expect(!standard.contains(content.totalLine))

        let withAmounts = content.accessibilityText(marksLargest: true, showsAmounts: true)
        #expect(withAmounts.contains(amount))
        #expect(withAmounts.contains(content.totalLine))

        let withoutPeak = content.accessibilityText(marksLargest: false, showsAmounts: false)
        #expect(!withoutPeak.contains(peak.label))
    }

    @Test("年度报告、没记过账的月份没有分享图；只有收入的月份有，不写支出那两条")
    func contentRequiresRecordedMonth() throws {
        let salary = [try income("1000", .salary, day: 20261110)]
        let onlyIncome = try #require(makeContent(salary, scope: .month(Self.november), measure: .income))
        #expect(onlyIncome.largest == nil)
        #expect(onlyIncome.frequent == nil)
        let isEmptyMonthMissing = makeContent([], scope: .month(Self.november)) == nil
        #expect(isEmptyMonthMissing)
        let isYearMissing = makeContent(try transactions(), scope: .year(2026)) == nil
        #expect(isYearMissing)
    }

    @Test("豆子都在罐子里，相同的账摆法相同，最大的一颗最大、排在最后", arguments: [1, 6, 20, 31])
    func packStaysInsideJar(count: Int) throws {
        let beans = (0..<count).map { index in
            BillShareBean(id: 20261101 + index, amount: index == count / 2 ? 2000 : Double(5 + index % 60))
        }
        let largestID = beans[count / 2].id
        let packed = BillJarLayout.pack(beans, largestID: largestID, seed: 202611)
        #expect(packed.count == count)
        #expect(packed == BillJarLayout.pack(beans, largestID: largestID, seed: 202611))

        let last = try #require(packed.last)
        #expect(last.id == largestID)
        #expect(last.isLargest)
        #expect(packed.filter { $0.isLargest }.count == 1)
        let widest = packed.map { $0.radius }.max() ?? 0
        #expect(last.radius == widest)

        // 罐子内壁 82...278，罐底 402，罐口 150
        let outside = packed.filter { bean in
            bean.center.x - bean.radius < 82 || bean.center.x + bean.radius > 278
                || bean.center.y + bean.radius > 402 || bean.center.y - bean.radius < 150
        }
        #expect(outside.isEmpty, "\(outside.count) 颗在罐子外")
    }

    @Test("没记过账时是空罐子")
    func packHandlesEmpty() {
        #expect(BillJarLayout.pack([], largestID: nil, seed: 1).isEmpty)
    }

    // MARK: - 构造

    /// 十一月四笔支出一笔收入，十月一笔支出；最大的一笔带备注。
    private func transactions() throws -> [AccountTransaction] {
        [
            try expense("1150", .shopping, day: 20261111, note: "体检"),
            try expense("30", .dining, day: 20261102),
            try expense("25", .dining, day: 20261102),
            try expense("35", .dining, day: 20261120),
            try income("9000", .salary, day: 20261110),
            try expense("80", .dining, day: 20261015)
        ]
    }

    /// 生成报告并取分享内容。
    private func makeContent(
        _ transactions: [AccountTransaction],
        scope: BillReportScope,
        measure: BeanMeasure = .expense
    ) -> BillShareContent? {
        let locale = Locale(identifier: "zh-Hans")
        let report = BillReportPresentation(
            transactions: transactions,
            scope: scope,
            now: now,
            calendar: calendar,
            locale: locale
        )
        return BillShareContent(
            report: report,
            text: BillReportText(locale: locale, calendar: calendar, currencyCode: "CNY"),
            measure: measure
        )
    }

    /// 构造一笔支出。
    private func expense(
        _ amount: String,
        _ category: ExpenseCategory,
        day: Int,
        note: String = ""
    ) throws -> AccountTransaction {
        try AccountTransaction.validatingExpense(
            id: UUID(), accountID: UUID(), category: category,
            amount: Decimal(string: amount)!, currencyCode: "CNY", transactionDay: day, note: note, savedAt: now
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
