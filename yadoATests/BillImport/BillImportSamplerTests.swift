import Foundation
import Testing
@testable import yadoA

/// 给 AI 的样本（前 30 行截断、像分类的列）、要问 AI 的名字，以及对照表的白话说明。
struct BillImportSamplerTests {
    private typealias Support = BillImportTestSupport

    @Test("认格式的样本：前 30 行、每行 40 格、每格 80 字；分类每个方向最多 80 个")
    func recipeRequestTruncates() {
        let wideRow = (0..<45).map { "c\($0)" }
        let longCell = String(repeating: "字", count: 100)
        var rows: [[String]] = [wideRow, [longCell]]
        for index in 0..<40 {
            rows.append(["2024-03-\(String(format: "%02d", index % 28 + 1))", "-\(index)"])
        }
        let table = BillImportTable(fileName: "记账导出.csv", rows: rows)
        let categories = (0..<90).map { BillImportCategoryOption(key: "custom.\($0)", name: "分类\($0)", kind: .expense) }
            + [BillImportCategoryOption(key: "salary", name: "工资", kind: .income)]

        let request = BillImportSampler.recipeRequest(for: table, categories: categories, ledgerCurrency: "CNY", locale: "zh-Hans")
        #expect(request.fileName == "记账导出.csv")
        #expect(request.rows.count == 30)
        #expect(request.rows[0].count == 40)
        #expect(request.rows[1][0].count == 80)
        #expect(request.categories.count == 81)
        #expect(request.categories.last?.key == "salary")
        #expect(request.ledgerCurrency == "CNY")
        #expect(request.locale == "zh-Hans")
        #expect(request.previous == nil)
    }

    @Test("认格式的请求按编码后字节数缩到上限以内：至少留 5 行，第一行不动；本来就小的原样返回")
    func recipeRequestFitsBodyLimit() throws {
        let longCell = String(repeating: "账", count: 80)
        let rows: [[String]] = (0..<30).map { _ in Array(repeating: longCell, count: 40) }
        let request = BillImportRecipeRequest(
            fileName: "宽表.csv",
            rows: rows,
            columnValues: [],
            categories: [],
            ledgerCurrency: "CNY",
            locale: "zh-Hans",
            previous: nil
        )

        let fitted = BillImportSampler.fittedToBodyLimit(request)
        let size = try JSONEncoder().encode(fitted).count
        #expect(size <= 110_000)
        #expect(fitted.rows.count >= 5)
        #expect(fitted.rows.first == rows.first)

        let small = BillImportRecipeRequest(
            fileName: "小表.csv",
            rows: [["日期", "金额"], ["2024-01-01", "12.00"]],
            columnValues: [],
            categories: [],
            ledgerCurrency: "CNY",
            locale: "zh-Hans",
            previous: nil
        )
        #expect(BillImportSampler.fittedToBodyLimit(small) == small)
    }

    @Test("像分类的列：不重复取值 2…60 个、大多数不是数字也不是日期，取值按出现次数排")
    func valueColumns() {
        var rows: [[String]] = [["日期", "金额", "分类", "备注", "状态"]]
        let categories = ["餐饮", "餐饮", "交通", "餐饮", "购物"]
        for index in 0..<70 {
            rows.append([
                "2024-03-\(String(format: "%02d", index % 28 + 1))",
                "-\(index).50",
                categories[index % categories.count],
                "备注\(index)",
                "成功",
            ])
        }
        let table = BillImportTable(fileName: "a.csv", rows: rows)
        let columns = BillImportSampler.valueColumns(in: table)
        let indices: [Int] = columns.map(\.column)
        // 日期、金额是数字；备注有 70 个不重复取值；状态只有「状态」「成功」两个，也算
        let expectedIndices: [Int] = [2, 4]
        #expect(indices == expectedIndices)
        let values: [String] = columns.first?.values ?? []
        let expectedValues: [String] = ["餐饮", "交通", "购物", "分类"]
        #expect(values == expectedValues)
    }

    @Test("要问 AI 的名字：有分类列时是对照表里没有的分类名，按出现次数排")
    func categorizeItemsByCategory() {
        let recipe = Support.recipe(
            categoryColumn: 2,
            categoryMap: [.init(source: "餐饮", kind: .expense, target: "dining", uncertain: false)]
        )
        let conversion = BillImportConversion(
            candidates: [
                Support.candidate(row: 1, day: 20_240_301, amount: 1, category: "餐饮"),
                Support.candidate(row: 2, day: 20_240_301, amount: 1, category: "宠物"),
                Support.candidate(row: 3, day: 20_240_301, amount: 1, category: "数码"),
                Support.candidate(row: 4, day: 20_240_301, amount: 1, category: "数码"),
                Support.candidate(row: 5, day: 20_240_301, kind: .income, amount: 1, category: "餐饮"),
                Support.candidate(row: 6, day: 20_240_301, amount: 1, category: nil),
            ],
            skipped: [],
            failures: [],
            dataRowCount: 6
        )
        let items = BillImportSampler.categorizeItems(for: conversion, recipe: recipe)
        let names: [String] = items.map(\.name)
        let expectedNames: [String] = ["数码", "宠物", "餐饮"]
        #expect(names == expectedNames)
        #expect(items.last?.kind == .income)
    }

    @Test("要问 AI 的名字：没有分类列时是商家名，带第一次出现的商品说明，名字截到 40 字")
    func categorizeItemsByMerchant() {
        let longName = String(repeating: "店", count: 50)
        let recipe = Support.recipe(merchantColumn: 2)
        let conversion = BillImportConversion(
            candidates: [
                Support.candidate(row: 1, day: 20_240_301, amount: 1, merchant: "美团", note: "美团 · 黄焖鸡"),
                Support.candidate(row: 2, day: 20_240_301, amount: 1, merchant: "美团", note: "美团 · 奶茶"),
                Support.candidate(row: 3, day: 20_240_301, amount: 1, merchant: longName, note: longName),
                Support.candidate(row: 4, day: 20_240_301, amount: 1, merchant: nil, note: "无名"),
            ],
            skipped: [],
            failures: [],
            dataRowCount: 4
        )
        let items = BillImportSampler.categorizeItems(for: conversion, recipe: recipe)
        #expect(items.count == 2)
        #expect(items.first?.name == "美团")
        #expect(items.first?.hint == "黄焖鸡")
        #expect(items.last?.name.count == 40)
        #expect(items.last?.hint == nil)
    }

    @Test("对照表白话：日期例子、金额、分类数、备注、开头说明行、跳过的取值")
    func describesRecipe() throws {
        let table = try Support.table(csv: BillImportBuiltInFormatTests.alipayCSV, fileName: "alipay.csv")
        let match = try #require(BillImportBuiltInFormat.detect(in: table))
        let headerRow = try #require(match.recipe.headerRow)
        let lines = BillImportRecipeDescriber.lines(for: match.recipe, table: table)

        let direction = BillImportColumnRef(index: 5, header: "收/支")
        let dateLine = BillImportRecipeLine.date(BillImportColumnRef(index: 0, header: "交易时间"), example: "2024-01-20 12:00:00")
        #expect(lines.first == dateLine)
        let amountLine = BillImportRecipeLine.directedAmount(
            amount: BillImportColumnRef(index: 6, header: "金额"),
            direction: direction,
            expenseValue: "支出"
        )
        #expect(lines.contains(amountLine))
        let categoryLine = BillImportRecipeLine.category(BillImportColumnRef(index: 1, header: "交易分类"), count: 6)
        #expect(lines.contains(categoryLine))
        let leadingLine = BillImportRecipeLine.leadingRows(count: headerRow)
        #expect(lines.contains(leadingLine))
        let directionSkipValues: [String] = ["不计收支", "/"]
        let directionSkip = BillImportRecipeLine.skipValues(direction, values: directionSkipValues)
        #expect(lines.contains(directionSkip))
        let statusSkipValues: [String] = ["关闭", "失败"]
        let statusSkip = BillImportRecipeLine.skipValues(BillImportColumnRef(index: 8, header: "交易状态"), values: statusSkipValues)
        #expect(lines.contains(statusSkip))

        let noteLine = lines.first { line in
            if case .note = line { return true }
            return false
        }
        let expectedNote = BillImportRecipeLine.note([
            BillImportColumnRef(index: 2, header: "交易对方"),
            BillImportColumnRef(index: 4, header: "商品说明"),
            BillImportColumnRef(index: 11, header: "备注"),
        ])
        #expect(noteLine == expectedNote)
    }

    @Test("没有表头时列不带名字；没有开头说明行时不给这一行")
    func describesHeaderlessRecipe() {
        let table = BillImportTable(fileName: "a.csv", rows: [["2024/03/05", "-1"]])
        let recipe = Support.recipe(headerRow: nil, firstDataRow: 0)
        let lines = BillImportRecipeDescriber.lines(for: recipe, table: table)
        let dateLine = BillImportRecipeLine.date(BillImportColumnRef(index: 0, header: nil), example: "2024/03/05")
        #expect(lines.first == dateLine)
        let amountLine = BillImportRecipeLine.signedAmount(BillImportColumnRef(index: 1, header: nil))
        #expect(lines.contains(amountLine))
        let hasLeading = lines.contains { line in
            if case .leadingRows = line { return true }
            return false
        }
        #expect(!hasLeading)
    }
}
