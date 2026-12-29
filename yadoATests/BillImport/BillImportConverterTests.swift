import Foundation
import Testing
@testable import yadoA

/// 照对照表转换：三种金额模式、日月顺序自检、未来和太早的日期、外币、结尾说明行、行数守恒。
struct BillImportConverterTests {
    private typealias Support = BillImportTestSupport

    /// 行数守恒：数据行 = 导入 + 跳过 + 没认出。
    private func expectBalanced(_ conversion: BillImportConversion) {
        #expect(conversion.dataRowCount == conversion.candidates.count + conversion.skipped.count + conversion.failures.count)
    }

    @Test("一列带正负：负数是支出，0 跳过，读不出算没认出")
    func signedAmounts() {
        let table = BillImportTable(fileName: "a.csv", rows: [
            ["日期", "金额", "分类"],
            ["2024-03-05", "-28.00", "餐饮"],
            ["2024-03-06", "1,200.00", "工资"],
            ["2024-03-07", "0.00", "无"],
            ["2024-03-08", "abc", "无"],
            ["2024-03-09", "(15.50)", "购物"],
            ["2024-03-10", "9.90-", "购物"],
        ])
        let conversion = BillImportConverter.convert(table, recipe: Support.recipe(categoryColumn: 2), ledgerCurrency: "CNY", today: 20_240_331)
        expectBalanced(conversion)
        #expect(conversion.dataRowCount == 6)

        let kinds: [BillImportKind] = conversion.candidates.map(\.kind)
        let expectedKinds: [BillImportKind] = [.expense, .income, .expense, .expense]
        #expect(kinds == expectedKinds)
        let amounts: [Decimal] = conversion.candidates.map(\.amount)
        let expectedAmounts: [Decimal] = [Support.decimal("28"), Support.decimal("1200"), Support.decimal("15.5"), Support.decimal("9.9")]
        #expect(amounts == expectedAmounts)
        #expect(conversion.candidates.first?.sourceCategory == "餐饮")
        #expect(conversion.skipped.first?.reason == .zeroAmount)
        #expect(conversion.failures.first?.reason == .badAmount)
        #expect(conversion.failures.first?.sourceRow == 4)
        let failedCells: [String] = conversion.failures.first?.cells ?? []
        let expectedFailedCells: [String] = ["2024-03-08", "abc", "无"]
        #expect(failedCells == expectedFailedCells)
    }

    @Test("一列带正负：负数是收入")
    func signedNegativeIsIncome() {
        let table = BillImportTable(fileName: "a.csv", rows: [["日期", "金额"], ["2024-03-05", "-28"], ["2024-03-06", "100"]])
        let recipe = Support.recipe(amount: .init(mode: .signed, column: 1, expenseColumn: nil, incomeColumn: nil, negativeIs: .income))
        let conversion = BillImportConverter.convert(table, recipe: recipe, ledgerCurrency: "CNY", today: 20_240_331)
        let kinds: [BillImportKind] = conversion.candidates.map(\.kind)
        let expectedKinds: [BillImportKind] = [.income, .expense]
        #expect(kinds == expectedKinds)
    }

    @Test("一列金额 + 收支列：跳过值在解析金额之前判断，对不上的看不出方向")
    func directionMode() {
        let table = BillImportTable(fileName: "a.csv", rows: [
            ["日期", "金额", "收支"],
            ["2024-03-05", "28", " 支出 "],
            ["2024-03-06", "100", "收入"],
            ["2024-03-07", "--", "不计收支"],
            ["2024-03-08", "50", "未知"],
            ["2024-03-09", "50", ""],
        ])
        let recipe = Support.recipe(
            amount: .init(mode: .direction, column: 1, expenseColumn: nil, incomeColumn: nil, negativeIs: nil),
            direction: .init(column: 2, expense: ["支出"], income: ["收入"], skip: ["不计收支"])
        )
        let conversion = BillImportConverter.convert(table, recipe: recipe, ledgerCurrency: "CNY", today: 20_240_331)
        expectBalanced(conversion)
        let kinds: [BillImportKind] = conversion.candidates.map(\.kind)
        let expectedKinds: [BillImportKind] = [.expense, .income]
        #expect(kinds == expectedKinds)
        #expect(conversion.skipped.first?.reason == .notIncomeOrExpense)
        let reasons: [BillImportFailureReason] = conversion.failures.map(\.reason)
        let expectedReasons: [BillImportFailureReason] = [.unknownDirection, .unknownDirection]
        #expect(reasons == expectedReasons)
    }

    @Test("支出、收入各一列：哪列有非零就是哪个")
    func splitMode() {
        let table = BillImportTable(fileName: "a.csv", rows: [
            ["日期", "支出", "收入"],
            ["2024-03-05", "28.00", ""],
            ["2024-03-06", "", "100"],
            ["2024-03-07", "5", "6"],
            ["2024-03-08", "", ""],
            ["2024-03-09", "0", "-"],
            ["2024-03-10", "x", ""],
        ])
        let recipe = Support.recipe(amount: .init(mode: .split, column: nil, expenseColumn: 1, incomeColumn: 2, negativeIs: nil))
        let conversion = BillImportConverter.convert(table, recipe: recipe, ledgerCurrency: "CNY", today: 20_240_331)
        expectBalanced(conversion)
        #expect(conversion.dataRowCount == 6)
        let kinds: [BillImportKind] = conversion.candidates.map(\.kind)
        let expectedKinds: [BillImportKind] = [.expense, .income]
        #expect(kinds == expectedKinds)
        #expect(conversion.skipped.first?.reason == .zeroAmount)
        let reasons: [BillImportFailureReason] = conversion.failures.map(\.reason)
        let expectedReasons: [BillImportFailureReason] = [.unknownDirection, .unknownDirection, .badAmount]
        #expect(reasons == expectedReasons)
    }

    @Test("日月顺序自检：月的位置上大于 12、没有反例时整份换成日月年")
    func swapsMonthDayOrder() {
        let table = BillImportTable(fileName: "a.csv", rows: [
            ["Date", "Amount"],
            ["13/03/2024", "-1"],
            ["05/03/2024", "-2"],
            ["01/02/2024", "-3"],
        ])
        let recipe = Support.recipe(order: .mdy)
        #expect(BillImportConverter.resolvedDateOrder(table, recipe: recipe) == .dmy)
        let conversion = BillImportConverter.convert(table, recipe: recipe, ledgerCurrency: "CNY", today: 20_240_331)
        let days: [Int] = conversion.candidates.map(\.day)
        let expectedDays: [Int] = [20_240_313, 20_240_305, 20_240_201]
        #expect(days == expectedDays)
    }

    @Test("日月顺序自检：有反例就不换，那一行算日期读不出")
    func keepsOrderWithCounterExample() {
        let table = BillImportTable(fileName: "a.csv", rows: [
            ["Date", "Amount"],
            ["13/03/2024", "-1"],
            ["03/14/2024", "-2"],
        ])
        let recipe = Support.recipe(order: .mdy)
        #expect(BillImportConverter.resolvedDateOrder(table, recipe: recipe) == .mdy)
        let conversion = BillImportConverter.convert(table, recipe: recipe, ledgerCurrency: "CNY", today: 20_240_331)
        #expect(conversion.candidates.first?.day == 20_240_314)
        #expect(conversion.failures.first?.reason == .badDate)
    }

    @Test("日期宽松读：两位年份、中文年月日、下午、连写、Excel 序列号、Unix 时间戳、单独的时间列")
    func lenientDates() {
        let afternoon = BillImportValueParser.parseDate("24年3月5日 下午3:05", order: .ymd)
        #expect(afternoon?.day == 20_240_305)
        #expect(afternoon?.minuteOfDay == 15 * 60 + 5)
        #expect(BillImportValueParser.parseDate("2024.3.5", order: .dmy)?.day == 20_240_305)
        #expect(BillImportValueParser.parseDate("20240305", order: .ymd)?.day == 20_240_305)
        #expect(BillImportValueParser.parseDate("2024-03-05T08:30:00+08:00", order: .ymd)?.minuteOfDay == 8 * 60 + 30)
        #expect(BillImportValueParser.parseDate("05 Mar 2024", order: .dmy)?.day == 20_240_305)
        #expect(BillImportValueParser.parseDate("2024-02-30", order: .ymd) == nil)
        #expect(BillImportValueParser.parseDate("导出时间：[2024-02-01 10:00:00]", order: .ymd) == nil)

        let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
        let serial = BillImportValueParser.parseDate("45356.5", order: .excelSerial, timeZone: utc)
        #expect(serial?.day == 20_240_305)
        #expect(serial?.minuteOfDay == 720)
        let unix = BillImportValueParser.parseDate("1709640000", order: .unixSeconds, timeZone: utc)
        #expect(unix?.day == 20_240_305)
        #expect(unix?.minuteOfDay == 720)
        let millis = BillImportValueParser.parseDate("1709640000000", order: .unixMillis, timeZone: utc)
        #expect(millis?.day == 20_240_305)
        let shanghai = TimeZone(identifier: "Asia/Shanghai") ?? utc
        let late = BillImportValueParser.parseDate("1709654400", order: .unixSeconds, timeZone: shanghai)
        #expect(late?.day == 20_240_306)

        let table = BillImportTable(fileName: "a.csv", rows: [["日期", "金额", "时间"], ["2024/3/5", "-1", "14:30"]])
        let conversion = BillImportConverter.convert(
            table,
            recipe: Support.recipe(timeColumn: 2),
            ledgerCurrency: "CNY",
            today: 20_240_331
        )
        #expect(conversion.candidates.first?.minuteOfDay == 14 * 60 + 30)
    }

    @Test("晚于明天、早于 1990 年的日期算没认出；明天的收（导出方时区可能早一天）")
    func dateBounds() {
        let table = BillImportTable(fileName: "a.csv", rows: [
            ["日期", "金额"],
            ["2024-03-10", "-1"],
            ["2024-03-11", "-1"],
            ["2024-03-12", "-1"],
            ["1989-12-31", "-1"],
        ])
        let conversion = BillImportConverter.convert(table, recipe: Support.recipe(), ledgerCurrency: "CNY", today: 20_240_310)
        expectBalanced(conversion)
        #expect(conversion.candidates.count == 2)
        let reasons: [BillImportFailureReason] = conversion.failures.map(\.reason)
        let expectedReasons: [BillImportFailureReason] = [.futureDate, .tooOldDate]
        #expect(reasons == expectedReasons)
    }

    @Test("下一天跨月、跨年、闰年")
    func dayAfter() {
        #expect(BillImportConverter.day(after: 20_240_310) == 20_240_311)
        #expect(BillImportConverter.day(after: 20_240_131) == 20_240_201)
        #expect(BillImportConverter.day(after: 20_240_228) == 20_240_229)
        #expect(BillImportConverter.day(after: 20_230_228) == 20_230_301)
        #expect(BillImportConverter.day(after: 20_241_231) == 20_250_101)
    }

    @Test("币种列和账本不同算外币；没有币种列时看金额格子里明写的币种")
    func foreignCurrency() {
        let withColumn = BillImportTable(fileName: "a.csv", rows: [
            ["日期", "金额", "币种"],
            ["2024-03-05", "-10", "USD"],
            ["2024-03-05", "-10", "人民币"],
            ["2024-03-05", "-10", ""],
        ])
        let first = BillImportConverter.convert(withColumn, recipe: Support.recipe(currencyColumn: 2), ledgerCurrency: "CNY", today: 20_240_331)
        #expect(first.candidates.count == 2)
        #expect(first.failures.first?.reason == .foreignCurrency("USD"))

        let inAmount = BillImportTable(fileName: "a.csv", rows: [
            ["日期", "金额"],
            ["2024-03-05", "US$-12.00"],
            ["2024-03-05", "¥-12.00"],
            ["2024-03-05", "-12.00 EUR"],
        ])
        let second = BillImportConverter.convert(inAmount, recipe: Support.recipe(), ledgerCurrency: "CNY", today: 20_240_331)
        let reasons: [BillImportFailureReason] = second.failures.map(\.reason)
        let expectedReasons: [BillImportFailureReason] = [.foreignCurrency("USD"), .foreignCurrency("EUR")]
        #expect(reasons == expectedReasons)
        #expect(second.candidates.count == 1)

        #expect(BillImportValueParser.foreignCurrency(inAmount: "$5.00", ledgerCurrency: "HKD") == nil)
        #expect(BillImportValueParser.foreignCurrency(inAmount: "HK$5.00", ledgerCurrency: "CNY") == "HKD")
        #expect(BillImportValueParser.normalizedCurrency("美元") == "USD")
        #expect(BillImportValueParser.normalizedCurrency("RMB") == "CNY")
    }

    @Test("小数位超过账本币种允许的位数算金额读不出；末尾的 0 不算")
    func fractionDigitsFollowLedgerCurrency() {
        let table = BillImportTable(fileName: "a.csv", rows: [
            ["日期", "金额"],
            ["2024-03-05", "-12.5"],
            ["2024-03-05", "-12.00"],
            ["2024-03-05", "-12.500"],
            ["2024-03-05", "-12.345"],
        ])
        let yen = BillImportConverter.convert(table, recipe: Support.recipe(), ledgerCurrency: "JPY", today: 20_240_331)
        #expect(yen.candidates.count == 1)
        let yenReasons: [BillImportFailureReason] = yen.failures.map(\.reason)
        let expectedYenReasons: [BillImportFailureReason] = [.badAmount, .badAmount, .badAmount]
        #expect(yenReasons == expectedYenReasons)

        let yuan = BillImportConverter.convert(table, recipe: Support.recipe(), ledgerCurrency: "CNY", today: 20_240_331)
        #expect(yuan.candidates.count == 3)
        #expect(yuan.failures.first?.sourceRow == 4)
    }

    @Test("结尾说明行不计数，中间读不出的算失败，跳过的行即使金额古怪也算跳过")
    func trailingRowsAndSkipPrecedence() {
        let table = BillImportTable(fileName: "a.csv", rows: [
            ["说明：这是导出文件"],
            ["日期", "金额", "状态"],
            ["2024-03-05", "-1", "成功"],
            ["合计", "", ""],
            ["2024-03-06", "??", "交易关闭"],
            ["2024-03-07", "-2", "成功"],
            ["--------"],
            ["共 3 笔"],
            ["导出时间：[2024-03-08 10:00:00]"],
        ])
        let recipe = Support.recipe(
            headerRow: 1,
            firstDataRow: 2,
            skipRules: [.init(column: 2, contains: "关闭", reason: .closed)]
        )
        let conversion = BillImportConverter.convert(table, recipe: recipe, ledgerCurrency: "CNY", today: 20_240_331)
        expectBalanced(conversion)
        #expect(conversion.dataRowCount == 4)
        #expect(conversion.candidates.count == 2)
        #expect(conversion.skipped.first?.reason == .closed)
        #expect(conversion.failures.first?.reason == .badDate)
        #expect(conversion.failures.first?.sourceRow == 3)
    }

    @Test("备注：商家 + 备注列，去重、去「/」，截到上限")
    func notes() {
        let long = String(repeating: "长", count: 80)
        let table = BillImportTable(fileName: "a.csv", rows: [
            ["日期", "金额", "商家", "商品", "备注"],
            ["2024-03-05", "-1", " 美团 ", "黄焖鸡", "/"],
            ["2024-03-05", "-1", "/", "美团", "美团"],
            ["2024-03-05", "-1", "店", long, ""],
        ])
        let recipe = Support.recipe(merchantColumn: 2, noteColumns: [3, 4, 2])
        let conversion = BillImportConverter.convert(table, recipe: recipe, ledgerCurrency: "CNY", today: 20_240_331)
        let notes: [String] = conversion.candidates.map(\.note)
        #expect(notes[0] == "美团 · 黄焖鸡")
        #expect(notes[1] == "美团")
        #expect(notes[2].count == BillImportLimits.maxNoteLength)
        #expect(conversion.candidates[0].merchant == "美团")
        #expect(conversion.candidates[1].merchant == nil)
    }

    @Test("金额宽松读：货币记号、千分位、逗号小数、括号负数")
    func amountParsing() {
        #expect(BillImportValueParser.parseSignedAmount("¥1,234.50") == Support.decimal("1234.5"))
        #expect(BillImportValueParser.parseSignedAmount("￥ 28.00 元") == Support.decimal("28"))
        #expect(BillImportValueParser.parseSignedAmount("RMB 9.9") == Support.decimal("9.9"))
        #expect(BillImportValueParser.parseSignedAmount("+100") == Support.decimal("100"))
        #expect(BillImportValueParser.parseSignedAmount("（12.00）") == Support.decimal("-12"))
        #expect(BillImportValueParser.parseSignedAmount("12,50") == Support.decimal("12.5"))
        #expect(BillImportValueParser.parseSignedAmount("1.234,56") == Support.decimal("1234.56"))
        #expect(BillImportValueParser.parseSignedAmount("--") == nil)
        #expect(BillImportValueParser.parseSignedAmount("") == nil)
        #expect(BillImportValueParser.parseSignedAmount("12 abc") == nil)
        #expect(BillImportValueParser.parseSignedAmount("USD 35.99") == Support.decimal("35.99"))
    }

    @Test("没写年份的日期读不出，不猜成 2003 年；只有时间的格子也不当日期")
    func yearlessDates() {
        #expect(BillImportValueParser.parseDate("03-05 12:01", order: .ymd) == nil)
        #expect(BillImportValueParser.parseDate("03-05 12:01:30", order: .mdy) == nil)
        #expect(BillImportValueParser.parseDate("3月5日 12时01分", order: .ymd) == nil)
        #expect(BillImportValueParser.parseDate("Mar 5 12:01", order: .mdy) == nil)
        #expect(BillImportValueParser.parseDate("12:01:30", order: .ymd) == nil)
        // 写了年份的照常读
        #expect(BillImportValueParser.parseDate("24/03/05 12:01", order: .ymd)?.day == 20_240_305)
        #expect(BillImportValueParser.parseDate("2024年3月5日 上午10点05分", order: .ymd)?.minuteOfDay == 10 * 60 + 5)
        #expect(BillImportValueParser.parseDate("5 Mar 2024 12:01", order: .dmy)?.day == 20_240_305)
        #expect(BillImportValueParser.parseDate("20240305 12:01", order: .ymd)?.day == 20_240_305)
    }

    @Test("同一天只写一次日期：对照表说沿用时，空日期格沿用上面的日期；合计行和日期格有字的不沿用")
    func fillDownDates() {
        let table = BillImportTable(fileName: "a.csv", rows: [
            ["日期", "金额", "备注"],
            ["2024-03-05", "-10", "早饭"],
            ["", "-20", "午饭"],
            ["", "-30", "晚饭"],
            ["小计", "-60", ""],
            ["2024-03-06", "-5", "公交"],
            ["？？", "-7", "坏日期"],
            ["", "-8", "地铁"],
        ])
        var recipe = Support.recipe(noteColumns: [2])
        recipe.date.fillDown = true
        let conversion = BillImportConverter.convert(table, recipe: recipe, ledgerCurrency: "CNY", today: 20_240_331)
        expectBalanced(conversion)
        #expect(conversion.dataRowCount == 7)
        #expect(conversion.candidates.map(\.day) == [20_240_305, 20_240_305, 20_240_305, 20_240_306, 20_240_306])
        #expect(conversion.candidates.map(\.minuteOfDay).allSatisfy { $0 == nil })
        #expect(conversion.failures.map(\.sourceRow) == [4, 6])

        // 不沿用时，空日期格照旧算没认出
        recipe.date.fillDown = nil
        let plain = BillImportConverter.convert(table, recipe: recipe, ledgerCurrency: "CNY", today: 20_240_331)
        expectBalanced(plain)
        #expect(plain.candidates.count == 2)
        #expect(plain.failures.count == 5)
    }

    // MARK: - 按固定叫法跳过转账和余额调整

    /// 表头是「日期、金额、分类、备注」的账单，对照表里一条跳过规则都没有。
    private func convertCategories(_ rows: [[String]]) -> BillImportConversion {
        let table = BillImportTable(fileName: "a.csv", rows: [["日期", "金额", "分类", "备注"]] + rows)
        let conversion = BillImportConverter.convert(
            table,
            recipe: Support.recipe(categoryColumn: 2, noteColumns: [3]),
            ledgerCurrency: "CNY",
            today: 20_240_331
        )
        expectBalanced(conversion)
        return conversion
    }

    @Test("对照表漏掉的转账、初始金额、更新余额也跳过（2026-12-28 用户反馈的那份账单）")
    func skipsTransfersTheRecipeMissed() {
        let conversion = convertCategories([
            ["2024-03-05", "-8.90", "餐饮", "三明治"],
            ["2024-03-05", "-100", "转出", "转出到「招商银行」"],
            ["2024-03-05", "100", "转入", "从「微信余额」转入"],
            ["2024-03-06", "-5.11", "日用", "保鲜盒"],
            ["2024-03-06", "-2500", "转出", "更新余额"],
            ["2024-03-06", "2500", "新建卡片", "初始金额"],
            ["2024-03-07", "-0.10", "人情", "爱心捐"],
        ])
        #expect(conversion.candidates.map(\.sourceRow) == [1, 4, 7])
        #expect(conversion.skipped.count == 4)
        #expect(conversion.skipped.allSatisfy { $0.reason == .notIncomeOrExpense })
    }

    @Test("转账排在 30 行以后、分类超过 60 种，AI 看不到时手机照样认得出")
    func skipsTransfersHiddenFromTheSample() {
        let ordinary = (0..<70).map { ["2024-03-05", "-10", "分类\($0)", "买东西"] }
        let conversion = convertCategories(ordinary + [
            ["2024-03-04", "-100", "转出", "转出到「招商银行」"],
            ["2024-03-04", "100", " 轉入 ", ""],
            ["2024-03-04", "300", "Transfer In", ""],
            ["2024-03-04", "-200", "負債變更", ""],
        ])
        #expect(conversion.candidates.count == 70)
        #expect(conversion.skipped.count == 4)
    }

    @Test("分类列几乎只有转入转出的是银行流水，照常导入")
    func keepsBankStatementMoves() {
        let conversion = convertCategories([
            ["2024-03-05", "-100", "转出", "房租"],
            ["2024-03-06", "8000", "转入", "工资"],
            ["2024-03-07", "-2", "手续费", ""],
        ])
        #expect(conversion.candidates.count == 3)
        #expect(conversion.skipped.isEmpty)
    }

    @Test("只有整格对上才跳过；分类叫「转账」「还款」的意思不明确，也不跳过")
    func keepsAmbiguousCategories() {
        let conversion = convertCategories([
            ["2024-03-05", "-10", "餐饮", ""],
            ["2024-03-05", "-10", "交通", ""],
            ["2024-03-05", "-10", "日用", "转出一件旧衣服的运费"],
            ["2024-03-05", "-1", "转出手续费", ""],
            ["2024-03-05", "-200", "转账", "给爸妈"],
            ["2024-03-05", "-500", "还款", "车贷"],
        ])
        #expect(conversion.candidates.count == 6)
        #expect(conversion.skipped.isEmpty)
    }

    @Test("「转账」和「支出」「收入」写在同一列时跳过，对照表把它当成支出也一样")
    func skipsTransfersInKindColumn() {
        let table = BillImportTable(fileName: "a.csv", rows: [
            ["日期", "金额", "类型"],
            ["2024-03-05", "28", "支出"],
            ["2024-03-06", "100", "收入"],
            ["2024-03-07", "500", "转账"],
            ["2024-03-08", "50", "转入"],
        ])
        let recipe = Support.recipe(
            amount: .init(mode: .direction, column: 1, expenseColumn: nil, incomeColumn: nil, negativeIs: nil),
            direction: .init(column: 2, expense: ["支出", "转账"], income: ["收入", "转入"], skip: [])
        )
        let conversion = BillImportConverter.convert(table, recipe: recipe, ledgerCurrency: "CNY", today: 20_240_331)
        expectBalanced(conversion)
        #expect(conversion.candidates.map(\.sourceRow) == [1, 2])
        #expect(conversion.skipped.count == 2)
    }
}
