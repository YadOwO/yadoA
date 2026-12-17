import Foundation
import Testing
@testable import yadoA

/// 认微信、支付宝：表头按文字找列、内置对照表、说明行里的合计，再整份转换核对。
///
/// 样例是按公开资料拼的，拿到真实导出文件后补一份真实样例。
struct BillImportBuiltInFormatTests {
    /// 支付宝交易明细（新版）：开头说明行、表头、5 行数据（含不计收支、交易关闭、退款收入），结尾两行说明。
    static let alipayCSV = """
    ------------------------------------------------------------------------------------
    导出信息：
    姓名：测试
    支付宝账户：test@example.com
    起始时间：[2024-01-01 00:00:00]    终止时间：[2024-01-31 23:59:59]
    导出交易类型：[全部]
    导出时间：[2024-02-01 10:00:00]
    共5笔记录
    收入：1笔 30.00元
    支出： 2 笔 40.50 元
    不计收支：1笔 50.00元
    特别提示：
    1.本回单内容可表明支付宝受理了用户的支付申请
    ------------------------支付宝（中国）网络技术有限公司  电子客户回单------------------------
    交易时间,交易分类,交易对方,对方账号,商品说明,收/支,金额,收/付款方式,交易状态,交易订单号,商家订单号,备注,
    2024-01-20 12:00:00,餐饮美食,美团,mt***,黄焖鸡米饭,支出,28.00,花呗,交易成功,2024012022001\t,M001\t,,
    2024-01-18 09:30:00,交通出行,滴滴出行,dd***,快车,支出,12.50,余额宝,交易成功,2024011822001\t,M002\t,,
    2024-01-15 10:00:00,退款,某店,shop***,退款-衣服,收入,30.00,余额,退款成功,2024011522001\t,,,
    2024-01-10 08:00:00,投资理财,余额宝,/,余额宝-转入,不计收支,50.00,余额,交易成功,2024011022001\t,,,
    2024-01-05 20:00:00,日用百货,某超市,shop***,订单,支出,50.00,花呗,交易关闭,2024010522001\t,,,
    ------------------------------------------------------------------------------------
    导出时间：[2024-02-01 10:00:00]
    """

    /// 微信支付账单明细：开头说明行、表头、6 行数据（含中性交易、已全额退款）。
    static let wechatCSV = """
    微信支付账单明细,,,,,,,,,,
    微信昵称：[测试],,,,,,,,,,
    起始时间：[2024-01-01 00:00:00] 终止时间：[2024-01-31 23:59:59],,,,,,,,,,
    导出类型：[全部],,,,,,,,,,
    导出时间：[2024-02-01 10:00:00],,,,,,,,,,
    ,,,,,,,,,,
    共6笔记录,,,,,,,,,,
    收入：1笔 200.00元,,,,,,,,,,
    支出：2笔 37.90元,,,,,,,,,,
    中性交易：2笔 500.00元,,,,,,,,,,
    注：,,,,,,,,,,
    1. 充值/提现/理财通购买/零钱通存取/信用卡还款等交易，将计入中性交易,,,,,,,,,,
    ----------------------微信支付账单明细列表--------------------,,,,,,,,,,
    交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注
    2024-01-20 12:01:00,商户消费,瑞幸咖啡,"生椰拿铁",支出,¥9.90,零钱,支付成功,4200001\t,10001\t,/
    2024-01-19 18:00:00,商户消费,美团,"美团订单-黄焖鸡",支出,¥28.00,招商银行(1234),支付成功,4200002\t,10002\t,/
    2024-01-18 10:00:00,微信红包,张三,"/",收入,¥200.00,/,已存入零钱,4200003\t,/,/
    2024-01-17 09:00:00,零钱提现,招商银行(1234),/,/,¥300.00,零钱,提现已到账,4200004\t,/,/
    2024-01-16 09:00:00,零钱充值,招商银行(1234),/,/,¥200.00,招商银行(1234),充值完成,4200005\t,/,/
    2024-01-15 09:00:00,商户消费,某店,"衣服",支出,¥99.00,零钱,已全额退款,4200006\t,10006\t,/
    """

    @Test("认出支付宝：按表头文字找列、内置分类对应、合计")
    func detectsAlipay() throws {
        let table = try BillImportTestSupport.table(csv: Self.alipayCSV, fileName: "alipay.csv")
        let match = try #require(BillImportBuiltInFormat.detect(in: table))
        let headerRow = try #require(table.rows.firstIndex { $0.first == "交易时间" })

        #expect(match.format == .alipay)
        #expect(!match.needsMerchantCategories)
        #expect(match.recipe.headerRow == headerRow)
        #expect(match.recipe.firstDataRow == headerRow + 1)
        #expect(match.recipe.date.column == 0)
        #expect(match.recipe.amount.mode == .direction)
        #expect(match.recipe.amount.column == 6)
        #expect(match.recipe.direction?.column == 5)
        #expect(match.recipe.categoryColumn == 1)
        #expect(match.recipe.merchantColumn == 2)
        #expect(match.recipe.externalIdColumn == 9)
        let noteColumns: [Int] = match.recipe.noteColumns
        let expectedNoteColumns: [Int] = [4, 11]
        #expect(noteColumns == expectedNoteColumns)

        let totals = try #require(match.declaredTotals)
        #expect(totals.expenseCount == 2)
        #expect(totals.expenseAmount == BillImportTestSupport.decimal("40.50"))
        #expect(totals.incomeCount == 1)
        #expect(totals.incomeAmount == BillImportTestSupport.decimal("30.00"))
    }

    @Test("支付宝整份转换：不计收支、交易关闭跳过，退款记收入，结尾说明不计数，合计对上")
    func convertsAlipay() throws {
        let table = try BillImportTestSupport.table(csv: Self.alipayCSV, fileName: "alipay.csv")
        let match = try #require(BillImportBuiltInFormat.detect(in: table))
        let conversion = BillImportConverter.convert(table, recipe: match.recipe, ledgerCurrency: "CNY", today: 20_240_201)

        #expect(conversion.dataRowCount == 5)
        #expect(conversion.candidates.count == 3)
        #expect(conversion.failures.isEmpty)
        let skipReasons: [BillImportSkipReason] = conversion.skipped.map(\.reason)
        let expectedSkipReasons: [BillImportSkipReason] = [.notIncomeOrExpense, .closed]
        #expect(skipReasons == expectedSkipReasons)

        let first = try #require(conversion.candidates.first)
        #expect(first.day == 20_240_120)
        #expect(first.minuteOfDay == 12 * 60)
        #expect(first.kind == .expense)
        #expect(first.amount == BillImportTestSupport.decimal("28.00"))
        #expect(first.sourceCategory == "餐饮美食")
        #expect(first.merchant == "美团")
        #expect(first.note == "美团 · 黄焖鸡米饭")
        #expect(first.externalID == "2024012022001")

        let refund = try #require(conversion.candidates.last)
        #expect(refund.kind == .income)
        #expect(refund.sourceCategory == "退款")

        // 支付宝的分类全在内置表里，不用问 AI
        #expect(BillImportSampler.categorizeItems(for: conversion, recipe: match.recipe).isEmpty)

        let reconciliation = BillImportReconciler.reconcile(conversion, existing: [], calendar: Calendar(identifier: .gregorian))
        let preview = BillImportPreviewBuilder.build(
            conversion: conversion,
            reconciliation: reconciliation,
            recipe: match.recipe,
            categorized: [],
            overrides: [:],
            includesAfterStart: false,
            declaredTotals: match.declaredTotals,
            fallbackKeys: [.expense: "other", .income: "other"]
        )
        #expect(preview.check == .totalsMatch(dataRows: 5))
        let keys: [String] = preview.entries.map(\.categoryKey)
        let expectedKeys: [String] = ["dining", "transportation", "refund"]
        #expect(keys == expectedKeys)
    }

    @Test("认出微信：没有分类列、要按商家问 AI，金额带 ¥，中性交易和全额退款跳过")
    func detectsAndConvertsWechat() throws {
        let table = try BillImportTestSupport.table(csv: Self.wechatCSV, fileName: "wechat.csv")
        let match = try #require(BillImportBuiltInFormat.detect(in: table))

        #expect(match.format == .wechat)
        #expect(match.needsMerchantCategories)
        #expect(match.recipe.categoryColumn == nil)
        #expect(match.recipe.merchantColumn == 2)
        #expect(match.recipe.amount.column == 5)
        let totals = try #require(match.declaredTotals)
        #expect(totals.expenseAmount == BillImportTestSupport.decimal("37.90"))
        #expect(totals.incomeAmount == BillImportTestSupport.decimal("200.00"))

        let conversion = BillImportConverter.convert(table, recipe: match.recipe, ledgerCurrency: "CNY", today: 20_240_201)
        #expect(conversion.dataRowCount == 6)
        #expect(conversion.candidates.count == 3)
        #expect(conversion.dataRowCount == conversion.candidates.count + conversion.skipped.count + conversion.failures.count)
        let skipReasons: [BillImportSkipReason] = conversion.skipped.map(\.reason)
        let expectedSkipReasons: [BillImportSkipReason] = [.notIncomeOrExpense, .notIncomeOrExpense, .closed]
        #expect(skipReasons == expectedSkipReasons)

        let coffee = try #require(conversion.candidates.first)
        #expect(coffee.amount == BillImportTestSupport.decimal("9.90"))
        #expect(coffee.note == "瑞幸咖啡 · 生椰拿铁")
        let gift = try #require(conversion.candidates.last)
        #expect(gift.kind == .income)
        #expect(gift.note == "张三")

        let items = BillImportSampler.categorizeItems(for: conversion, recipe: match.recipe)
        let names: [String] = items.map(\.name)
        let expectedNames: [String] = ["瑞幸咖啡", "美团", "张三"]
        #expect(names == expectedNames)
        #expect(items.first?.hint == "生椰拿铁")

        let preview = BillImportPreviewBuilder.build(
            conversion: conversion,
            reconciliation: BillImportReconciler.reconcile(conversion, existing: [], calendar: Calendar(identifier: .gregorian)),
            recipe: match.recipe,
            categorized: [],
            overrides: [:],
            includesAfterStart: false,
            declaredTotals: match.declaredTotals,
            fallbackKeys: [.expense: "other", .income: "other"]
        )
        #expect(preview.check == .totalsMatch(dataRows: 6))
    }

    @Test("表头宽松匹配：全角括号、空格")
    func looseHeaderMatching() {
        let table = BillImportTable(fileName: "x.csv", rows: [
            ["交易时间", "交易类型", "交易对方", "商品", "收 / 支", "金额（元）", "支付方式", "当前状态", "交易单号"],
            ["2024-01-20 12:01:00", "商户消费", "瑞幸", "拿铁", "支出", "¥9.90", "零钱", "支付成功", "1"],
        ])
        let match = BillImportBuiltInFormat.detect(in: table)
        #expect(match?.format == .wechat)
        #expect(match?.recipe.amount.column == 5)
        #expect(match?.recipe.direction?.column == 4)
    }

    @Test("普通表格不当成内置格式")
    func ordinaryTableIsNotBuiltIn() {
        let table = BillImportTable(fileName: "x.csv", rows: [
            ["日期", "分类", "金额", "备注"],
            ["2024/03/05", "餐饮", "-28.00", "午饭"],
        ])
        #expect(BillImportBuiltInFormat.detect(in: table) == nil)
    }

    @Test("合计写法：全角半角冒号、空格、千分位")
    func totalLines() {
        let lines = BillImportBuiltInFormat.totalLines(in: "收入:12笔 1,234.56元  支出：3 笔 9.90 元")
        #expect(lines.count == 2)
        #expect(lines.first?.0 == .income)
        #expect(lines.first?.1 == 12)
        #expect(lines.first?.2 == BillImportTestSupport.decimal("1234.56"))
        #expect(lines.last?.0 == .expense)
        #expect(lines.last?.2 == BillImportTestSupport.decimal("9.90"))
    }
}
