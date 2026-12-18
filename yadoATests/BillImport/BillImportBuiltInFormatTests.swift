import Foundation
import Testing
@testable import yadoA

/// 认微信、支付宝：表头按文字找列、内置对照表、说明行里的合计，再整份转换核对。
///
/// 样例按真实导出文件的结构拼（数据是假的）：微信全额退款的收入行算在合计里，新版支付宝退款行写「不计收支」、结尾没有说明行。
struct BillImportBuiltInFormatTests {
    /// 支付宝交易明细（新版）：开头说明行、表头、6 行数据（含不计收支的退款和理财、交易关闭、转账收入）。
    static let alipayCSV = """
    ------------------------------------------------------------------------------------
    导出信息：
    姓名：测试
    支付宝账户：test@example.com
    起始时间：[2024-01-01 00:00:00]    终止时间：[2024-01-31 23:59:59]
    导出交易类型：[全部]
    导出时间：[2024-02-01 10:00:00]
    共6笔记录
    收入：1笔 30.00元
    支出： 2 笔 40.50 元
    不计收支：2笔 80.00元
    特别提示：
    1.本回单内容可表明支付宝受理了用户的支付申请
    ------------------------支付宝（中国）网络技术有限公司  电子客户回单------------------------
    交易时间,交易分类,交易对方,对方账号,商品说明,收/支,金额,收/付款方式,交易状态,交易订单号,商家订单号,备注,
    2024-01-20 12:00:00,餐饮美食,美团,mt***,黄焖鸡米饭,支出,28.00,花呗,交易成功,2024012022001\t,M001\t,,
    2024-01-18 09:30:00,交通出行,滴滴出行,dd***,快车,支出,12.50,余额宝,交易成功,2024011822001\t,M002\t,,
    2024-01-15 10:00:00,退款,某店,shop***,退款-衣服,不计收支,30.00,余额,退款成功,2024011522001\t,,,
    2024-01-12 11:00:00,转账红包,张三,zs***,转账,收入,30.00,余额,交易成功,2024011222001\t,,,
    2024-01-10 08:00:00,投资理财,余额宝,/,余额宝-转入,不计收支,50.00,余额,交易成功,2024011022001\t,,,
    2024-01-05 20:00:00,日用百货,某超市,shop***,订单,支出,50.00,花呗,交易关闭,2024010522001\t,,,
    """

    /// 微信支付账单明细：开头说明行、表头、8 行数据（含中性交易、全额退款的一对、转账被退回的一对、红包）。
    ///
    /// 合计和真实文件一样按收/支算：全额退款的原支出、退回来的收入都在里面。
    static let wechatCSV = """
    微信支付账单明细,,,,,,,,,,
    微信昵称：[测试],,,,,,,,,,
    起始时间：[2024-01-01 00:00:00] 终止时间：[2024-01-31 23:59:59],,,,,,,,,,
    导出类型：[全部],,,,,,,,,,
    导出时间：[2024-02-01 10:00:00],,,,,,,,,,
    ,,,,,,,,,,
    共8笔记录,,,,,,,,,,
    收入：2笔 250.00元,,,,,,,,,,
    支出：4笔 186.90元,,,,,,,,,,
    中性交易：2笔 500.00元,,,,,,,,,,
    注：,,,,,,,,,,
    1. 充值/提现/理财通购买/零钱通存取/信用卡还款等交易，将计入中性交易,,,,,,,,,,
    2. 本明细仅展示当前账单中的交易，不包括已删除的记录,,,,,,,,,,
    3. 本明细仅供个人对账使用,,,,,,,,,,
    ,,,,,,,,,,
    ----------------------微信支付账单明细列表--------------------,,,,,,,,,,
    交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注
    2024-01-20 12:01:00,商户消费,瑞幸咖啡,"生椰拿铁",支出,¥9.90,零钱,支付成功,4200001\t,10001\t,/
    2024-01-19 18:00:00,商户消费,美团,"美团订单-黄焖鸡",支出,¥28.00,招商银行(1234),支付成功,4200002\t,10002\t,/
    2024-01-18 10:00:00,微信红包（单发）,张三,"/",收入,¥200.00,/,已存入零钱,4200003\t,/,/
    2024-01-17 09:00:00,零钱提现,招商银行(1234),/,/,¥300.00,零钱,提现已到账,4200004\t,/,/
    2024-01-16 09:00:00,零钱充值,招商银行(1234),/,/,¥200.00,招商银行(1234),充值完成,4200005\t,/,/
    2024-01-15 15:00:00,转账-退款,/,"/",收入,¥50.00,零钱,已全额退款,4200007\t,/,/
    2024-01-15 09:00:00,商户消费,某店,"衣服",支出,¥99.00,零钱,已全额退款,4200006\t,10006\t,/
    2024-01-14 20:00:00,转账,李四,"/",支出,¥50.00,零钱,对方已退还,4200008\t,/,/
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
        #expect(match.recipe.typeRules == nil)
        let noteColumns: [Int] = match.recipe.noteColumns
        let expectedNoteColumns: [Int] = [4, 11]
        #expect(noteColumns == expectedNoteColumns)

        let totals = try #require(match.declaredTotals)
        #expect(totals.expenseCount == 2)
        #expect(totals.expenseAmount == BillImportTestSupport.decimal("40.50"))
        #expect(totals.incomeCount == 1)
        #expect(totals.incomeAmount == BillImportTestSupport.decimal("30.00"))
    }

    @Test("支付宝整份转换：不计收支（退款、理财）、交易关闭跳过，转账收入照记，合计对上")
    func convertsAlipay() throws {
        let table = try BillImportTestSupport.table(csv: Self.alipayCSV, fileName: "alipay.csv")
        let match = try #require(BillImportBuiltInFormat.detect(in: table))
        let conversion = BillImportConverter.convert(table, recipe: match.recipe, ledgerCurrency: "CNY", today: 20_240_201)

        #expect(conversion.dataRowCount == 6)
        #expect(conversion.candidates.count == 3)
        #expect(conversion.failures.isEmpty)
        let skipReasons: [BillImportSkipReason] = conversion.skipped.map(\.reason)
        let expectedSkipReasons: [BillImportSkipReason] = [.notIncomeOrExpense, .notIncomeOrExpense, .closed]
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

        let transfer = try #require(conversion.candidates.last)
        #expect(transfer.kind == .income)
        #expect(transfer.sourceCategory == "转账红包")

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
        #expect(preview.check == .totalsMatch(dataRows: 6))
        let keys: [String] = preview.entries.map(\.categoryKey)
        let expectedKeys: [String] = ["dining", "transportation", "gifts"]
        #expect(keys == expectedKeys)
    }

    @Test("认出微信：中性交易跳过，全额退款两笔都照记、合计对上；红包、退款按交易类型定分类，转账类型写进备注")
    func detectsAndConvertsWechat() throws {
        let table = try BillImportTestSupport.table(csv: Self.wechatCSV, fileName: "wechat.csv")
        let match = try #require(BillImportBuiltInFormat.detect(in: table))

        #expect(match.format == .wechat)
        #expect(match.needsMerchantCategories)
        #expect(match.recipe.categoryColumn == nil)
        #expect(match.recipe.merchantColumn == 2)
        #expect(match.recipe.amount.column == 5)
        #expect(match.recipe.typeRules?.column == 1)
        let totals = try #require(match.declaredTotals)
        #expect(totals.expenseAmount == BillImportTestSupport.decimal("186.90"))
        #expect(totals.incomeAmount == BillImportTestSupport.decimal("250.00"))

        let conversion = BillImportConverter.convert(table, recipe: match.recipe, ledgerCurrency: "CNY", today: 20_240_201)
        #expect(conversion.dataRowCount == 8)
        #expect(conversion.candidates.count == 6)
        #expect(conversion.failures.isEmpty)
        #expect(conversion.dataRowCount == conversion.candidates.count + conversion.skipped.count + conversion.failures.count)
        let skipReasons: [BillImportSkipReason] = conversion.skipped.map(\.reason)
        let expectedSkipReasons: [BillImportSkipReason] = [.notIncomeOrExpense, .notIncomeOrExpense]
        #expect(skipReasons == expectedSkipReasons)

        let candidates = conversion.candidates
        let coffee = candidates[0]
        #expect(coffee.amount == BillImportTestSupport.decimal("9.90"))
        #expect(coffee.sourceCategory == nil)
        #expect(coffee.note == "瑞幸咖啡 · 生椰拿铁")

        let gift = candidates[2]
        #expect(gift.kind == .income)
        #expect(gift.sourceCategory == BillImportBuiltInFormat.wechatRedPacketGroup)
        #expect(gift.note == "张三 · 微信红包（单发）")

        // 交易对方是「/」的退款行：没有商家，靠交易类型归到退款
        let refund = candidates[3]
        #expect(refund.kind == .income)
        #expect(refund.merchant == nil)
        #expect(refund.sourceCategory == BillImportBuiltInFormat.wechatRefundGroup)
        #expect(refund.note == "转账-退款")

        let refunded = candidates[4]
        #expect(refunded.kind == .expense)
        #expect(refunded.amount == BillImportTestSupport.decimal("99.00"))

        let transfer = candidates[5]
        #expect(transfer.sourceCategory == nil)
        #expect(transfer.note == "李四 · 转账")

        // 红包、退款按内置对应，不问 AI；转账照旧按交易对方问，说明里带上「转账」
        let items = BillImportSampler.categorizeItems(for: conversion, recipe: match.recipe)
        let names: [String] = items.map(\.name)
        let expectedNames: [String] = ["瑞幸咖啡", "美团", "某店", "李四"]
        #expect(names == expectedNames)
        #expect(items.first?.hint == "生椰拿铁")
        #expect(items.last?.hint == "转账")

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
        #expect(preview.check == .totalsMatch(dataRows: 8))
        let keys: [String] = preview.entries.map(\.categoryKey)
        let expectedKeys: [String] = ["other", "other", "gifts", "refund", "other", "other"]
        #expect(keys == expectedKeys)
        // 按类型归的组不当成要新建的分类
        #expect(preview.newCategories.isEmpty)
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
