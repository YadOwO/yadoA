import Foundation

// 微信、支付宝导出账单的内置对照表。
//
// 2026-12 拿真实导出文件核对过：微信 .xlsx 里全额退款的收入行（交易类型「转账-退款」、当前状态「已全额退款」、
// 交易对方「/」）算在开头的收入合计里；新版支付宝的退款行收/支写「不计收支」，结尾没有说明行。
// 表头都按文字找列号，不写死位置；比较时去空白、全半角括号都认。

nonisolated extension BillImportBuiltInFormat {
    /// 在表的前 40 行里找微信、支付宝的表头，认出来就给内置对照表。
    ///
    /// - Parameter table: 读出来的表。
    /// - Returns: 认不出时为 nil。
    static func detect(in table: BillImportTable) -> BillImportBuiltInMatch? {
        let limit = min(table.rows.count, 40)
        for rowIndex in 0..<limit {
            let header = BillImportHeaderColumns(cells: table.rows[rowIndex])
            if let recipe = wechatRecipe(header: header, headerRow: rowIndex) {
                return BillImportBuiltInMatch(
                    format: .wechat,
                    recipe: recipe,
                    declaredTotals: declaredTotals(in: table, excludingDataFrom: rowIndex + 1),
                    needsMerchantCategories: true
                )
            }
            if let recipe = alipayRecipe(header: header, headerRow: rowIndex) {
                return BillImportBuiltInMatch(
                    format: .alipay,
                    recipe: recipe,
                    declaredTotals: declaredTotals(in: table, excludingDataFrom: rowIndex + 1),
                    // 老版支付宝导出没有「交易分类」列，只能按交易对方问 AI
                    needsMerchantCategories: recipe.categoryColumn == nil
                )
            }
        }
        return nil
    }

    // MARK: - 微信

    /// 微信支付账单：表头含「交易时间」「交易类型」「交易对方」「商品」「收/支」「金额(元)」「支付方式」「当前状态」「交易单号」。
    ///
    /// 没有分类列，按交易对方问 AI 定分类；中性交易（零钱提现、充值、零钱通、信用卡还款、理财通）跳过。
    /// 全额退款的不跳过：原来那笔支出和退回来的那笔收入都照记，文件开头的收入、支出合计也是这么算的，两笔一抵正好是 0。
    /// 「交易类型」补分类和备注：退款、红包按类型归组用内置对应，转账、收款把类型写进备注（问 AI 时也带上）。
    static func wechatRecipe(header: BillImportHeaderColumns, headerRow: Int) -> BillImportRecipe? {
        guard let time = header.column("交易时间"),
              let type = header.column("交易类型"),
              let direction = header.column("收/支"),
              let amount = header.amountColumn,
              header.column("当前状态") != nil,
              let counterparty = header.column("交易对方")
        else { return nil }

        let neutralTypes = ["零钱提现", "零钱充值", "零钱通", "信用卡还款", "理财通"]
        let skipRules = neutralTypes.map {
            BillImportRecipe.SkipRule(column: type, contains: $0, reason: .notIncomeOrExpense)
        }

        return BillImportRecipe(
            headerRow: headerRow,
            firstDataRow: headerRow + 1,
            date: .init(column: time, order: .ymd, timeColumn: nil),
            amount: .init(mode: .direction, column: amount, expenseColumn: nil, incomeColumn: nil, negativeIs: nil),
            direction: .init(column: direction, expense: ["支出"], income: ["收入"], skip: ["/", ""]),
            categoryColumn: nil,
            merchantColumn: counterparty,
            noteColumns: [header.column("商品"), header.column("备注")].compactMap { $0 },
            currencyColumn: nil,
            externalIdColumn: header.column("交易单号"),
            skipRules: skipRules,
            categoryMap: wechatTypeCategoryMap,
            recognized: true,
            typeRules: .init(column: type, rules: wechatTypeRules)
        )
    }

    /// 微信「交易类型」：按顺序找第一条（「微信红包-退款」先归退款）。
    /// 商户消费、扫二维码付款这类不写进备注，免得每笔都多一截。
    static let wechatTypeRules: [BillImportRecipe.TypeRule] = [
        .init(contains: "退款", group: wechatRefundGroup),
        .init(contains: "红包", group: wechatRedPacketGroup),
        .init(contains: "转账", group: nil),
        .init(contains: "收款", group: nil),
        .init(contains: "亲属卡", group: nil),
    ]

    /// 微信退款归的组名。
    static let wechatRefundGroup = "退款"

    /// 微信红包归的组名。
    static let wechatRedPacketGroup = "红包"

    /// 微信按类型归的组对应到我们的分类：退款收入记「退款」，红包发出去记人情、收到记礼金。
    static let wechatTypeCategoryMap: [BillImportRecipe.CategoryMapping] = [
        .init(source: wechatRefundGroup, kind: .expense, target: "other", uncertain: true),
        .init(source: wechatRefundGroup, kind: .income, target: "refund", uncertain: false),
        .init(source: wechatRedPacketGroup, kind: .expense, target: "socialGifts", uncertain: false),
        .init(source: wechatRedPacketGroup, kind: .income, target: "gifts", uncertain: false),
    ]

    // MARK: - 支付宝

    /// 支付宝交易明细：表头含「交易时间」（老版「交易创建时间」）「交易分类」「交易对方」「商品说明」「收/支」「金额」「收/付款方式」「交易状态」「交易订单号」。
    ///
    /// 有分类列，用内置的分类对应；收/支写「不计收支」的跳过，交易状态含「关闭」「失败」的跳过。
    static func alipayRecipe(header: BillImportHeaderColumns, headerRow: Int) -> BillImportRecipe? {
        guard let time = header.column("交易时间") ?? header.column("交易创建时间") ?? header.column("付款时间"),
              let direction = header.column("收/支"),
              let amount = header.amountColumn,
              let counterparty = header.column("交易对方")
        else { return nil }
        let category = header.column("交易分类")
        let status = header.column("交易状态")
        // 只有时间、收支、金额的表太泛，要有支付宝特有的列才认
        guard category != nil || status != nil else { return nil }

        var skipRules: [BillImportRecipe.SkipRule] = []
        if let status {
            skipRules = ["关闭", "失败"].map {
                BillImportRecipe.SkipRule(column: status, contains: $0, reason: .closed)
            }
        }
        let description = header.column("商品说明") ?? header.column("商品名称")

        return BillImportRecipe(
            headerRow: headerRow,
            firstDataRow: headerRow + 1,
            date: .init(column: time, order: .ymd, timeColumn: nil),
            amount: .init(mode: .direction, column: amount, expenseColumn: nil, incomeColumn: nil, negativeIs: nil),
            direction: .init(column: direction, expense: ["支出"], income: ["收入"], skip: ["不计收支", "", "/"]),
            categoryColumn: category,
            merchantColumn: counterparty,
            noteColumns: [description, header.column("备注")].compactMap { $0 },
            currencyColumn: nil,
            externalIdColumn: header.column("交易订单号") ?? header.column("交易号"),
            skipRules: skipRules,
            categoryMap: category == nil ? [] : alipayCategoryMap,
            recognized: true
        )
    }

    /// 支付宝「交易分类」对应到我们的预置分类。
    ///
    /// 支付宝的分类是固定的一套，两个方向各列全：消费类分类出现在收入里多半是退款，标待确认；
    /// 意思对不上的（保险、信用借还等）明确放「其他」，免得再拿去问 AI。
    static let alipayCategoryMap: [BillImportRecipe.CategoryMapping] = {
        // (支付宝分类, 支出对应, 支出拿不准, 收入对应, 收入拿不准)
        let table: [(String, String, Bool, String, Bool)] = [
            ("餐饮美食", "dining", false, "refund", true),
            ("服饰装扮", "clothing", false, "refund", true),
            ("日用百货", "dailyNecessities", false, "refund", true),
            ("家居家装", "household", false, "refund", true),
            ("数码电器", "shopping", false, "refund", true),
            ("运动户外", "shopping", true, "refund", true),
            ("美容美发", "shopping", true, "refund", true),
            ("母婴亲子", "shopping", true, "refund", true),
            ("宠物", "pets", false, "refund", true),
            ("交通出行", "transportation", false, "refund", true),
            ("爱车养车", "automotive", false, "refund", true),
            ("住房物业", "housing", false, "refund", true),
            ("酒店旅游", "travel", false, "refund", true),
            ("文化休闲", "entertainment", false, "refund", true),
            ("教育培训", "education", false, "refund", true),
            ("医疗健康", "medical", false, "refund", true),
            ("生活服务", "dailyNecessities", true, "refund", true),
            ("公共服务", "other", true, "refund", true),
            ("商业服务", "other", true, "other", true),
            ("公益捐赠", "socialGifts", true, "other", true),
            ("互助保障", "medical", true, "other", true),
            ("投资理财", "other", true, "investment", false),
            ("保险", "other", true, "other", true),
            ("信用借还", "other", true, "other", true),
            ("充值缴费", "communication", false, "refund", true),
            ("收入", "other", true, "other", false),
            ("转账红包", "socialGifts", true, "gifts", true),
            ("亲友代付", "socialGifts", true, "gifts", true),
            ("账户存取", "other", true, "other", true),
            ("退款", "other", true, "refund", false),
            ("其他", "other", false, "other", false),
        ]
        var mappings: [BillImportRecipe.CategoryMapping] = []
        for (source, expense, expenseUncertain, income, incomeUncertain) in table {
            mappings.append(BillImportRecipe.CategoryMapping(source: source, kind: .expense, target: expense, uncertain: expenseUncertain))
            mappings.append(BillImportRecipe.CategoryMapping(source: source, kind: .income, target: income, uncertain: incomeUncertain))
        }
        return mappings
    }()

    // MARK: - 合计

    /// 读说明行里的合计：「收入：N笔 X元」「支出：N笔 X元」（全角、半角冒号，有没有空格都认）。
    ///
    /// 只看表头之前的行和最后 40 行，数据行不会写成这个样子。
    ///
    /// - Parameters:
    ///   - table: 整张表。
    ///   - firstDataRow: 数据从哪行开始。
    /// - Returns: 一项都没读到时为 nil。
    static func declaredTotals(in table: BillImportTable, excludingDataFrom firstDataRow: Int) -> BillImportDeclaredTotals? {
        let tailStart = max(firstDataRow, table.rows.count - 40)
        let candidateRows = Array(0..<min(firstDataRow, table.rows.count)) + Array(tailStart..<table.rows.count)

        var totals = BillImportDeclaredTotals()
        var found = false
        for rowIndex in candidateRows {
            let text = table.rows[rowIndex].joined(separator: " ")
            guard text.contains("笔") else { continue }
            for (kind, count, amount) in totalLines(in: text) {
                found = true
                switch kind {
                case .expense:
                    totals.expenseCount = count
                    totals.expenseAmount = amount
                case .income:
                    totals.incomeCount = count
                    totals.incomeAmount = amount
                }
            }
        }
        return found ? totals : nil
    }

    /// 一行说明里的「收入/支出：N笔 X元」，可能一行里有好几段。
    static func totalLines(in text: String) -> [(BillImportKind, Int?, Decimal?)] {
        // 只在含「笔」的说明行上跑，一份文件就几行，每次现建正则
        guard let pattern = try? NSRegularExpression(pattern: totalPattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var results: [(BillImportKind, Int?, Decimal?)] = []
        for match in pattern.matches(in: text, range: range) {
            guard let kindRange = Range(match.range(at: 1), in: text) else { continue }
            let kind: BillImportKind = text[kindRange] == "收入" ? .income : .expense
            let count = Range(match.range(at: 2), in: text).flatMap { Int(text[$0]) }
            let amount = Range(match.range(at: 3), in: text).flatMap { range in
                Decimal(
                    string: text[range].replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "，", with: ""),
                    locale: Locale(identifier: "en_US_POSIX")
                )
            }
            results.append((kind, count, amount))
        }
        return results
    }

    /// 「收入：12笔 345.67元」这种写法；冒号全半角、空格、千分位逗号都容忍。
    private static let totalPattern = "(收入|支出)\\s*[:：]\\s*(\\d+)\\s*笔\\s*[¥￥]?\\s*([0-9][0-9,，]*(?:\\.[0-9]+)?)\\s*元"
}

/// 一行候选表头：按归一化后的文字找列号。
nonisolated struct BillImportHeaderColumns {
    /// 每格归一化后的文字（去空白、全角转半角、小写）。
    let keys: [String]

    init(cells: [String]) {
        keys = cells.map(BillImportNormalize.headerKey)
    }

    /// 文字（归一化后）完全一样的第一列。
    func column(_ name: String) -> Int? {
        let key = BillImportNormalize.headerKey(name)
        return keys.firstIndex(of: key)
    }

    /// 金额列：「金额」「金额(元)」「金额（元）」都认。
    var amountColumn: Int? {
        keys.firstIndex { $0 == "金额" || $0.hasPrefix("金额(") }
    }
}
