import Foundation
import Testing
@testable import yadoA

/// 查重和开始记账日：多重集合匹配、备注整理、现场记账的判断、查重先于开始记账日。
struct BillImportReconcilerTests {
    private typealias Support = BillImportTestSupport

    /// 固定 UTC，测试不随运行设备的时区变化。
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }

    /// 某天中午（UTC）。
    private func noon(_ day: Int) -> Date {
        let components = DateComponents(year: day / 10_000, month: day / 100 % 100, day: day % 100, hour: 12)
        return calendar.date(from: components) ?? .distantPast
    }

    private func existing(day: Int, amount: String, note: String, savedOn savedDay: Int, kind: BillImportKind = .expense) -> BillImportExistingEntry {
        BillImportExistingEntry(day: day, kind: kind, amount: Support.decimal(amount), note: note, savedAt: noon(savedDay))
    }

    @Test("多重集合：账本里同样的两笔只能抵掉文件里两笔；备注不分空白、标点、大小写")
    func multisetDuplicates() {
        let conversion = BillImportConversion(
            candidates: (0..<3).map { Support.candidate(row: $0, day: 20_240_105, amount: Support.decimal("28"), note: "美团 · 午饭") },
            skipped: [],
            failures: [],
            dataRowCount: 3
        )
        let entries = [
            existing(day: 20_240_105, amount: "28.00", note: "美团·午饭", savedOn: 20_240_301),
            existing(day: 20_240_105, amount: "28", note: "美团 午饭", savedOn: 20_240_301),
            existing(day: 20_240_105, amount: "28", note: "美团 午饭", savedOn: 20_240_301, kind: .income),
        ]
        let result = BillImportReconciler.reconcile(conversion, existing: entries, calendar: calendar)
        #expect(result.duplicates.count == 2)
        #expect(result.importable.count == 1)
        #expect(result.importable.first?.sourceRow == 2)
        // 都是补记的（保存比业务日晚很多），没有开始记账日
        #expect(result.startDay == nil)
        #expect(BillImportNormalize.noteKey("Starbucks · 拿铁！") == BillImportNormalize.noteKey("starbucks拿铁"))
    }

    @Test("开始记账日：现场记的账（保存不晚于业务日 2 天，含提前记的）里最早的业务日")
    func startDay() {
        let entries = [
            // 补记：保存比业务日晚 69 天，不算现场记
            existing(day: 20_240_101, amount: "1", note: "a", savedOn: 20_240_310),
            // 晚 2 天保存，算现场记
            existing(day: 20_240_308, amount: "2", note: "b", savedOn: 20_240_310),
            // 提前记的（保存在业务日之前），也算
            existing(day: 20_240_320, amount: "3", note: "c", savedOn: 20_240_315),
            // 晚 3 天保存，不算
            existing(day: 20_240_301, amount: "4", note: "d", savedOn: 20_240_304),
        ]
        #expect(BillImportReconciler.startDay(of: entries, calendar: calendar) == 20_240_308)
    }

    @Test("开始记账日当天及以后的默认不导入；查重先于开始记账日")
    func afterStartAndDuplicatePrecedence() {
        let conversion = BillImportConversion(
            candidates: [
                Support.candidate(row: 0, day: 20_240_307, amount: Support.decimal("10"), note: "早"),
                Support.candidate(row: 1, day: 20_240_308, amount: Support.decimal("20"), note: "当天"),
                Support.candidate(row: 2, day: 20_240_309, amount: Support.decimal("30"), note: "之后"),
                Support.candidate(row: 3, day: 20_240_309, amount: Support.decimal("2"), note: "记过"),
            ],
            skipped: [],
            failures: [],
            dataRowCount: 4
        )
        let entries = [
            existing(day: 20_240_308, amount: "5", note: "现场", savedOn: 20_240_308),
            existing(day: 20_240_309, amount: "2", note: "记过", savedOn: 20_240_309),
        ]
        let result = BillImportReconciler.reconcile(conversion, existing: entries, calendar: calendar)
        #expect(result.startDay == 20_240_308)
        let importableRows: [Int] = result.importable.map(\.sourceRow)
        let expectedImportable: [Int] = [0]
        #expect(importableRows == expectedImportable)
        let afterStartRows: [Int] = result.afterStart.map(\.sourceRow)
        let expectedAfterStart: [Int] = [1, 2]
        #expect(afterStartRows == expectedAfterStart)
        let duplicateRows: [Int] = result.duplicates.map(\.sourceRow)
        let expectedDuplicates: [Int] = [3]
        #expect(duplicateRows == expectedDuplicates)
    }

    @Test("账本里没有现场记的账就没有开始记账日，全部可以导入")
    func noLiveEntries() {
        let conversion = BillImportConversion(
            candidates: [Support.candidate(row: 0, day: 20_240_309, amount: Support.decimal("30"))],
            skipped: [],
            failures: [],
            dataRowCount: 1
        )
        let result = BillImportReconciler.reconcile(conversion, existing: [], calendar: calendar)
        #expect(result.startDay == nil)
        #expect(result.importable.count == 1)
        #expect(result.afterStart.isEmpty)
    }
}
