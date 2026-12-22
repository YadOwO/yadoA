import CoreGraphics
import Foundation
import Testing
@testable import yadoA

/// 月度分享图：豆子只来自支出，摆法稳定且都在罐子里，文字不带备注。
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

    @Test("一笔支出一颗豆，收入和上个月的不算；最大的一颗只写分类和日期，不写备注")
    func contentUsesExpensesOnly() throws {
        let content = try #require(makeContent(try transactions(), scope: .month(Self.november)))
        #expect(content.id == 202611)
        #expect(content.beans.count == 4)
        let largest = try #require(content.beans.first { $0.id == content.largestID })
        #expect(largest.amount == 1150)
        #expect(content.headline.contains("4"), "\(content.headline)")
        #expect(content.totalLine.contains("1,240"), "\(content.totalLine)")
        #expect(content.largestAmount.contains("1,150"), "\(content.largestAmount)")
        #expect(!content.largest.value.contains("体检"), "\(content.largest.value)")
        #expect(content.largest.detail?.contains("11") == true)
        #expect(content.frequent?.value.contains("3") == true)
        #expect(content.recorded.value.contains("4"), "\(content.recorded.value)")
    }

    @Test("读屏文字跟着两个开关走，默认不念金额")
    func accessibilityFollowsOptions() throws {
        let content = try #require(makeContent(try transactions(), scope: .month(Self.november)))
        let standard = content.accessibilityText(marksLargest: true, showsAmounts: false)
        #expect(standard.contains(content.largest.value))
        #expect(!standard.contains(content.largestAmount))
        #expect(!standard.contains(content.totalLine))

        let withAmounts = content.accessibilityText(marksLargest: true, showsAmounts: true)
        #expect(withAmounts.contains(content.largestAmount))
        #expect(withAmounts.contains(content.totalLine))

        let withoutLargest = content.accessibilityText(marksLargest: false, showsAmounts: true)
        #expect(!withoutLargest.contains(content.largestAmount))
        #expect(!withoutLargest.contains(content.largest.label))
    }

    @Test("年度报告、没有支出的月份没有分享图")
    func contentRequiresMonthlyExpenses() throws {
        let salary = [try income("1000", .salary, day: 20261110)]
        #expect(makeContent(salary, scope: .month(Self.november)) == nil)
        #expect(makeContent(try transactions(), scope: .year(2026)) == nil)
    }

    @Test("豆子都在罐子里，相同的账摆法相同，最大的一颗最大、排在最后", arguments: [1, 6, 88, 320])
    func packStaysInsideJar(count: Int) throws {
        let beans = (0..<count).map { index in
            BillShareBean(id: UUID(), amount: index == count / 2 ? 2000 : Double(5 + index % 60))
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

    @Test("没有支出时是空罐子")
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
    private func makeContent(_ transactions: [AccountTransaction], scope: BillReportScope) -> BillShareContent? {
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
            text: BillReportText(locale: locale, calendar: calendar, currencyCode: "CNY")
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
