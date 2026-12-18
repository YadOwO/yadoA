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

        // 有分类列、对不上的「神秘」按名字新建；这笔先放「其他」，写入时才找或建分类
        let mystery = preview.categoryGroups.first { $0.source == "神秘" }
        #expect(mystery?.isFallback == false)
        #expect(mystery?.createsNew == true)
        #expect(mystery?.newCategoryName == "神秘")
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


/// 有分类列的文件里对不上的分类按原名新建：什么时候新建、什么时候放「其他」、已有同名的直接用、一次最多 30 个、改过再改回。
@Suite("导入账单预览：新建分类")
struct BillImportNewCategoryTests {
    private typealias Support = BillImportTestSupport

    private let locale = Locale(identifier: "zh-Hans")

    /// 按「分类名, 笔数」造一批支出，每笔的分类名和商家都是这个名字。
    private func candidates(_ groups: [(String, Int)], kind: BillImportKind = .expense, startRow: Int = 1) -> [BillImportCandidate] {
        var result: [BillImportCandidate] = []
        var row = startRow
        for (name, count) in groups {
            for _ in 0 ..< count {
                result.append(Support.candidate(
                    row: row,
                    day: 20_240_301,
                    kind: kind,
                    amount: Support.decimal("1"),
                    category: name,
                    merchant: name
                ))
                row += 1
            }
        }
        return result
    }

    private func build(
        _ candidates: [BillImportCandidate],
        categoryColumn: Int? = 2,
        categoryMap: [BillImportRecipe.CategoryMapping] = [],
        categorized: [BillImportCategorizeResult] = [],
        overrides: [String: String] = [:],
        existing: [BillImportCategoryOption] = []
    ) -> BillImportPreview {
        let conversion = BillImportConversion(candidates: candidates, skipped: [], failures: [], dataRowCount: candidates.count)
        return BillImportPreviewBuilder.build(
            conversion: conversion,
            reconciliation: BillImportReconciliation(importable: candidates, duplicates: [], afterStart: [], startDay: nil),
            recipe: Support.recipe(categoryColumn: categoryColumn, merchantColumn: 3, categoryMap: categoryMap),
            categorized: categorized,
            overrides: overrides,
            includesAfterStart: false,
            declaredTotals: nil,
            fallbackKeys: [.expense: "other", .income: "other"],
            existingCategories: existing,
            locale: locale
        )
    }

    private func group(_ preview: BillImportPreview, _ source: String, kind: BillImportKind = .expense) -> BillImportCategoryGroup? {
        preview.categoryGroups.first { $0.id == "\(kind.rawValue):\(source)" }
    }

    @Test("有分类列：没人认领的分类名按原名新建；这笔先放其他，名字记在 newCategoryName")
    func unmatchedSourceBecomesNewCategory() {
        let preview = build(candidates([("学车", 3), ("彩票", 1)]))

        let driving = group(preview, "学车")
        #expect(driving?.createsNew == true)
        #expect(driving?.newCategoryName == "学车")
        #expect(driving?.isFallback == false)
        #expect(driving?.target == "other")
        let names: [String] = preview.newCategories.map(\.name)
        let expectedNames: [String] = ["学车", "彩票"]
        #expect(names == expectedNames)
        #expect(preview.newCategories.first?.count == 3)
        let entryNames: [String?] = preview.entries.map(\.newCategoryName)
        #expect(entryNames.compactMap { $0 }.count == 4)
        #expect(preview.entries.allSatisfy { $0.categoryKey == "other" })
    }

    @Test("名字不合格的放其他：空、占位符、太长、本身就是其他的意思")
    func unusableNamesFallBack() {
        let longName = String(repeating: "长", count: BillImportLimits.newCategoryNameLength + 1)
        let names = ["", "-", "--", "/", "无", "N/A", "其他", "其它", "Other", "Others", "未分类", "Uncategorized", longName]
        let preview = build(candidates(names.map { ($0, 1) }))

        #expect(preview.newCategories.isEmpty)
        #expect(preview.categoryGroups.count == names.count)
        #expect(preview.categoryGroups.allSatisfy { !$0.createsNew && $0.newCategoryName == nil && $0.isFallback })
        #expect(preview.entries.allSatisfy { $0.newCategoryName == nil && $0.categoryKey == "other" })
    }

    @Test("刚好 10 个字的名字可以新建，前后空白去掉")
    func nameAtLimitIsAllowed() {
        let name = String(repeating: "字", count: BillImportLimits.newCategoryNameLength)
        let preview = build(candidates([("  \(name)  ", 1)]))

        #expect(preview.newCategories.first?.name == name)
    }

    @Test("账本里已有同方向同名的分类（不分大小写和全半角）直接用它，不算新建")
    func existingSameNameIsReused() {
        let existing = [
            BillImportCategoryOption(key: "custom.driving", name: "学车", kind: .expense),
            BillImportCategoryOption(key: "custom.pets", name: "Pets", kind: .expense),
            BillImportCategoryOption(key: "custom.salary-extra", name: "外快", kind: .income),
        ]
        let preview = build(candidates([("学车", 2), ("pets", 1), ("外快", 1), ("彩票", 1)]), existing: existing)

        let driving = group(preview, "学车")
        #expect(driving?.target == "custom.driving")
        #expect(driving?.createsNew == false)
        #expect(driving?.newCategoryName == nil)
        #expect(driving?.isFallback == false)
        #expect(group(preview, "pets")?.target == "custom.pets")
        // 外快只有收入里有，支出里的「外快」仍然新建
        #expect(group(preview, "外快")?.createsNew == true)
        let names: [String] = preview.newCategories.map(\.name)
        let expectedNames: [String] = ["外快", "彩票"]
        #expect(Set(names) == Set(expectedNames))
    }

    @Test("同一个名字的支出和收入各是一个分类")
    func sameNameInBothDirectionsCountsTwice() {
        let all = candidates([("奖励", 2)]) + candidates([("奖励", 1)], kind: .income, startRow: 10)
        let preview = build(all)

        #expect(preview.newCategories.count == 2)
        #expect(Set(preview.newCategories.map(\.kind)) == [.expense, .income])
    }

    @Test("名字只差大小写、全半角的新分类合成一个，用笔数多的那种写法")
    func equivalentNamesMerge() {
        let preview = build(candidates([("Pets2", 1), ("pets2", 3), ("ＰＥＴＳ2", 2)]))

        #expect(preview.newCategories.count == 1)
        #expect(preview.newCategories.first?.name == "pets2")
        #expect(preview.newCategories.first?.count == 6)
        #expect(preview.entries.allSatisfy { $0.newCategoryName == "pets2" })
    }

    @Test("对照表和定分类接口给了分类的不新建")
    func mappedOrCategorizedSourcesAreNotNew() {
        let preview = build(
            candidates([("餐饮", 1), ("数码", 1), ("学车", 1)]),
            categoryMap: [.init(source: "餐饮", kind: .expense, target: "dining", uncertain: false)],
            categorized: [BillImportCategorizeResult(name: "数码", kind: .expense, target: "shopping", uncertain: false)]
        )

        #expect(group(preview, "餐饮")?.target == "dining")
        #expect(group(preview, "数码")?.target == "shopping")
        #expect(group(preview, "餐饮")?.newCategoryName == nil)
        #expect(group(preview, "数码")?.newCategoryName == nil)
        let names: [String] = preview.newCategories.map(\.name)
        let expectedNames: [String] = ["学车"]
        #expect(names == expectedNames)
    }

    @Test("对照表和定分类接口给的分类已被删掉：预览不再归到它，和导入时换成其他的结果一致")
    func deletedTargetsAreNotUsed() {
        // 账本里的支出分类没有 dining 和 shopping（已删除），只剩 other 和一个自定义分类
        let existing = [
            BillImportCategoryOption(key: "other", name: "其他", kind: .expense),
            BillImportCategoryOption(key: "custom.driving", name: "学车", kind: .expense),
        ]
        let preview = build(
            candidates([("餐饮", 1), ("数码", 1), ("学车", 1)]),
            categoryMap: [.init(source: "餐饮", kind: .expense, target: "dining", uncertain: false)],
            categorized: [BillImportCategorizeResult(name: "数码", kind: .expense, target: "shopping", uncertain: false)],
            existing: existing
        )

        // 对照表的目标已删：按名字新建
        let dining = group(preview, "餐饮")
        #expect(dining?.target == "other")
        #expect(dining?.createsNew == true)
        #expect(dining?.newCategoryName == "餐饮")
        // 定分类接口的目标已删：同样按名字新建
        let digital = group(preview, "数码")
        #expect(digital?.target == "other")
        #expect(digital?.newCategoryName == "数码")
        // 目标还在的不受影响，本来就没对上的仍复用同名分类
        #expect(group(preview, "学车")?.target == "custom.driving")
        #expect(preview.entries.allSatisfy { $0.categoryKey != "dining" && $0.categoryKey != "shopping" })

        // 账本里 dining 还在时，对照表照常生效
        let kept = build(
            candidates([("餐饮", 1)]),
            categoryMap: [.init(source: "餐饮", kind: .expense, target: "dining", uncertain: false)],
            existing: existing + [BillImportCategoryOption(key: "dining", name: "餐饮", kind: .expense)]
        )
        #expect(group(kept, "餐饮")?.target == "dining")
        #expect(group(kept, "餐饮")?.createsNew == false)
    }

    @Test("没有分类列（按商家定分类）的文件不新建分类，对不上的放其他")
    func merchantFilesNeverCreateCategories() {
        let preview = build(candidates([("瑞幸咖啡", 2), ("美团", 1)]), categoryColumn: nil)

        #expect(preview.newCategories.isEmpty)
        #expect(preview.categoryGroups.count == 2)
        #expect(preview.categoryGroups.allSatisfy { $0.isFallback && !$0.createsNew && $0.newCategoryName == nil })
        #expect(preview.entries.allSatisfy { $0.newCategoryName == nil && $0.categoryKey == "other" })
    }

    @Test("一次最多新建 30 个，留笔数多的，其余放其他")
    func newCategoriesAreCapped() {
        // 类1 有 32 笔，类2 有 31 笔……类32 有 1 笔
        let groups = (1 ... 32).map { ("类\($0)", 33 - $0) }
        let preview = build(candidates(groups))

        #expect(BillImportLimits.maxNewCategories == 30)
        #expect(preview.newCategories.count == 30)
        #expect(preview.newCategories.first?.name == "类1")
        let keptNames = Set(preview.newCategories.map(\.name))
        #expect(keptNames.contains("类30"))
        #expect(!keptNames.contains("类31"))
        let dropped = group(preview, "类32")
        #expect(dropped?.createsNew == false)
        #expect(dropped?.newCategoryName == nil)
        #expect(dropped?.isFallback == true)
        let droppedEntries = preview.entries.filter { $0.candidate.sourceCategory == "类32" || $0.candidate.sourceCategory == "类31" }
        #expect(droppedEntries.count == 3)
        #expect(droppedEntries.allSatisfy { $0.newCategoryName == nil && $0.categoryKey == "other" })
        #expect(preview.entries.filter { $0.newCategoryName != nil }.count == (1 ... 30).map { 33 - $0 }.reduce(0, +))
    }

    @Test("改成已有分类后不再新建，仍记着能新建的名字；去掉这一项又回到新建")
    func overrideToExistingAndBack() {
        let all = candidates([("学车", 2), ("彩票", 1)])

        let overridden = build(all, overrides: ["expense:学车": "dining"])
        let driving = group(overridden, "学车")
        #expect(driving?.target == "dining")
        #expect(driving?.createsNew == false)
        #expect(driving?.isFallback == false)
        #expect(driving?.isUncertain == false)
        #expect(driving?.newCategoryName == "学车")
        let overriddenNames: [String] = overridden.newCategories.map(\.name)
        let expectedOverridden: [String] = ["彩票"]
        #expect(overriddenNames == expectedOverridden)
        #expect(overridden.entries.filter { $0.candidate.sourceCategory == "学车" }.allSatisfy {
            $0.categoryKey == "dining" && $0.newCategoryName == nil
        })

        let back = build(all, overrides: [:])
        #expect(group(back, "学车")?.createsNew == true)
        #expect(back.newCategories.count == 2)
    }

    @Test("新分类名的字数上限和分类仓库一致")
    @MainActor
    func nameLimitMatchesRepository() {
        #expect(BillImportLimits.newCategoryNameLength == LocalCategoryRepository.nameLengthLimit)
    }
}
