import Foundation
import Testing
@testable import yadoA

/// 预览：分类的优先顺序、分类组排序、先后顺序、合计和跳过笔数、三种核对结果。
struct BillImportPreviewBuilderTests {
    private typealias Support = BillImportTestSupport

    private let fallbackKeys: [BillImportKind: String] = [.expense: "other", .income: "other"]

    /// 有分类列的对照表：餐饮对到 dining，交通对到 transportation（拿不准）。
    private var recipe: BillImportRecipe {
        Support.recipe(
            categoryColumn: 2,
            categoryMap: [
                .init(source: "餐饮", kind: .expense, target: "dining", uncertain: false),
                .init(source: "交通", kind: .expense, target: "transportation", uncertain: true),
            ]
        )
    }

    private var conversion: BillImportConversion {
        BillImportConversion(
            candidates: [
                Support.candidate(row: 1, day: 20_240_301, minute: 600, amount: Support.decimal("10"), category: "餐饮"),
                Support.candidate(row: 2, day: 20_240_303, minute: 480, amount: Support.decimal("20"), category: "餐饮"),
                Support.candidate(row: 3, day: 20_240_303, minute: 900, amount: Support.decimal("5"), category: "交通"),
                Support.candidate(row: 4, day: 20_240_302, amount: Support.decimal("300"), category: "数码"),
                Support.candidate(row: 5, day: 20_240_302, amount: Support.decimal("7"), category: "神秘"),
                Support.candidate(row: 6, day: 20_240_305, kind: .income, amount: Support.decimal("1000"), category: "工资"),
            ],
            skipped: [
                BillImportSkip(sourceRow: 7, reason: .notIncomeOrExpense),
                BillImportSkip(sourceRow: 8, reason: .closed),
            ],
            failures: [BillImportFailure(sourceRow: 9, cells: ["?"], reason: .badDate)],
            dataRowCount: 9
        )
    }

    private func build(
        reconciliation: BillImportReconciliation? = nil,
        categorized: [BillImportCategorizeResult] = [],
        overrides: [String: String] = [:],
        includesAfterStart: Bool = false,
        declaredTotals: BillImportDeclaredTotals? = nil
    ) -> BillImportPreview {
        let conversion = self.conversion
        let reconciled = reconciliation ?? BillImportReconciliation(
            importable: conversion.candidates,
            duplicates: [],
            afterStart: [],
            startDay: nil
        )
        return BillImportPreviewBuilder.build(
            conversion: conversion,
            reconciliation: reconciled,
            recipe: recipe,
            categorized: categorized,
            overrides: overrides,
            includesAfterStart: includesAfterStart,
            declaredTotals: declaredTotals,
            fallbackKeys: fallbackKeys
        )
    }

    @Test("分类：用户改的 > 对照表 > 定分类接口 > 其他")
    func categoryPriority() {
        let preview = build(
            categorized: [
                BillImportCategorizeResult(name: "数码", kind: .expense, target: "shopping", uncertain: false),
                // 对照表里已有的，以对照表为准
                BillImportCategorizeResult(name: "餐饮", kind: .expense, target: "shopping", uncertain: true),
            ],
            overrides: ["income:工资": "salary"]
        )
        var keysByRow: [Int: String] = [:]
        for entry in preview.entries {
            keysByRow[entry.candidate.sourceRow] = entry.categoryKey
        }
        let expectedKeys: [Int: String] = [1: "dining", 2: "dining", 3: "transportation", 4: "shopping", 5: "other", 6: "salary"]
        #expect(keysByRow == expectedKeys)

        let mystery = preview.categoryGroups.first { $0.source == "神秘" }
        #expect(mystery?.isFallback == true)
        let salary = preview.categoryGroups.first { $0.id == "income:工资" }
        #expect(salary?.target == "salary")
        #expect(salary?.isUncertain == false)
    }

    @Test("用户改了拿不准的分类就不再标待确认")
    func overrideClearsUncertain() {
        let before = build()
        let uncertainGroup = before.categoryGroups.first { $0.source == "交通" }
        #expect(uncertainGroup?.isUncertain == true)
        let after = build(overrides: ["expense:交通": "travel"])
        let group = after.categoryGroups.first { $0.source == "交通" }
        #expect(group?.isUncertain == false)
        #expect(group?.target == "travel")
    }

    @Test("分类组：待确认的在前，其余按笔数从多到少")
    func groupOrder() {
        let preview = build()
        let ids: [String] = preview.categoryGroups.map(\.id)
        #expect(ids.first == "expense:交通")
        #expect(ids[1] == "expense:餐饮")
        let dining = preview.categoryGroups.first { $0.source == "餐饮" }
        #expect(dining?.count == 2)
    }

    @Test("按业务日、时间从新到旧；合计、首末日期、跳过笔数含已记过的")
    func entriesTotalsAndSkips() {
        let all = conversion.candidates
        let reconciliation = BillImportReconciliation(
            importable: Array(all.prefix(5)),
            duplicates: [all[5]],
            afterStart: [],
            startDay: nil
        )
        let preview = build(reconciliation: reconciliation)
        let rows: [Int] = preview.entries.map(\.candidate.sourceRow)
        let expectedRows: [Int] = [3, 2, 4, 5, 1]
        #expect(rows == expectedRows)
        #expect(preview.expenseTotal == Support.decimal("342"))
        #expect(preview.incomeTotal == Support.decimal("0"))
        #expect(preview.firstDay == 20_240_301)
        #expect(preview.lastDay == 20_240_303)
        #expect(preview.skippedCounts[.duplicate] == 1)
        #expect(preview.skippedCounts[.closed] == 1)
        #expect(preview.skippedCounts[.notIncomeOrExpense] == 1)
        #expect(preview.failures.count == 1)
        #expect(preview.dataRowCount == 9)
    }

    @Test("开始记账日之后的：默认不导入，选了全部导入才算进来")
    func afterStartToggle() {
        let all = conversion.candidates
        let reconciliation = BillImportReconciliation(
            importable: Array(all.prefix(5)),
            duplicates: [],
            afterStart: [all[5]],
            startDay: 20_240_305
        )
        let excluded = build(reconciliation: reconciliation)
        #expect(excluded.entries.count == 5)
        #expect(excluded.afterStartCount == 1)
        #expect(excluded.startDay == 20_240_305)
        #expect(!excluded.includesAfterStart)

        let included = build(reconciliation: reconciliation, includesAfterStart: true)
        #expect(included.entries.count == 6)
        #expect(included.incomeTotal == Support.decimal("1000"))
        #expect(included.entries.first?.candidate.sourceRow == 6)
    }

    @Test("核对：没写合计只核行数；合计对上；合计对不上写出差多少")
    func checks() {
        #expect(build().check == .rowsBalanced(dataRows: 9))

        let matching = BillImportDeclaredTotals(
            expenseCount: 5,
            expenseAmount: Support.decimal("342.00"),
            incomeCount: 1,
            incomeAmount: Support.decimal("1000")
        )
        #expect(build(declaredTotals: matching).check == .totalsMatch(dataRows: 9))

        // 合计按查重前的行算：已记过的也算进去
        let all = conversion.candidates
        let reconciliation = BillImportReconciliation(importable: [], duplicates: all, afterStart: [], startDay: nil)
        #expect(build(reconciliation: reconciliation, declaredTotals: matching).check == .totalsMatch(dataRows: 9))

        let mismatched = BillImportDeclaredTotals(expenseCount: nil, expenseAmount: nil, incomeCount: 1, incomeAmount: Support.decimal("999"))
        #expect(build(declaredTotals: mismatched).check == .totalsMismatch(
            kind: .income,
            declared: Support.decimal("999"),
            converted: Support.decimal("1000")
        ))
    }
}
