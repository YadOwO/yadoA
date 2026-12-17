import Foundation

/// 汇总导入前预览要用的全部数字：哪些会写进账本、各自什么分类、跳过多少、核对结果。
nonisolated enum BillImportPreviewBuilder {
    /// 汇总预览。
    ///
    /// 每笔的分类：先看用户改的，再看 `recipe.categoryMap`（按对方分类名 + 收支），
    /// 再看定分类接口的结果（有分类列时按对方分类名，没有时按商家名），都没有就是「其他」。
    ///
    /// - Parameters:
    ///   - conversion: 转换结果。
    ///   - reconciliation: 和账本对过的结果。
    ///   - recipe: 对照表。
    ///   - categorized: 定分类接口的结果。
    ///   - overrides: 用户在分类页改的，键是 `BillImportCategoryGroup.id`，值是分类 key。
    ///   - includesAfterStart: 是否把开始记账日当天及以后的也导入。
    ///   - declaredTotals: 文件自己写的合计。
    ///   - fallbackKeys: 两个方向「其他」的 key；缺了用 `other`。
    /// - Returns: 预览。
    static func build(
        conversion: BillImportConversion,
        reconciliation: BillImportReconciliation,
        recipe: BillImportRecipe,
        categorized: [BillImportCategorizeResult],
        overrides: [String: String],
        includesAfterStart: Bool,
        declaredTotals: BillImportDeclaredTotals?,
        fallbackKeys: [BillImportKind: String]
    ) -> BillImportPreview {
        let resolver = CategoryResolver(
            recipe: recipe,
            categorized: categorized,
            overrides: overrides,
            fallbackKeys: fallbackKeys
        )

        let selected = includesAfterStart
            ? reconciliation.importable + reconciliation.afterStart
            : reconciliation.importable

        var entries: [BillImportEntry] = []
        entries.reserveCapacity(selected.count)
        var expenseTotal = Decimal.zero
        var incomeTotal = Decimal.zero
        var firstDay: Int?
        var lastDay: Int?
        var groups: [String: BillImportCategoryGroup] = [:]

        for candidate in selected {
            let source = resolver.groupSource(of: candidate)
            let resolution = resolver.resolve(source: source, sourceCategory: candidate.sourceCategory, kind: candidate.kind)
            entries.append(BillImportEntry(candidate: candidate, categoryKey: resolution.target))

            switch candidate.kind {
            case .expense: expenseTotal += candidate.amount
            case .income: incomeTotal += candidate.amount
            }
            firstDay = min(firstDay ?? candidate.day, candidate.day)
            lastDay = max(lastDay ?? candidate.day, candidate.day)

            let groupID = "\(candidate.kind.rawValue):\(source)"
            if var group = groups[groupID] {
                group.count += 1
                groups[groupID] = group
            } else {
                groups[groupID] = BillImportCategoryGroup(
                    source: source,
                    kind: candidate.kind,
                    count: 1,
                    target: resolution.target,
                    isUncertain: resolution.isUncertain,
                    isFallback: resolution.isFallback
                )
            }
        }

        entries.sort(by: isNewer)
        let categoryGroups = groups.values.sorted { lhs, rhs in
            if lhs.isUncertain != rhs.isUncertain { return lhs.isUncertain }
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.id < rhs.id
        }

        var skippedCounts: [BillImportSkipReason: Int] = [:]
        for skip in conversion.skipped {
            skippedCounts[skip.reason, default: 0] += 1
        }
        if !reconciliation.duplicates.isEmpty {
            skippedCounts[.duplicate, default: 0] += reconciliation.duplicates.count
        }

        return BillImportPreview(
            entries: entries,
            expenseTotal: expenseTotal,
            incomeTotal: incomeTotal,
            firstDay: firstDay,
            lastDay: lastDay,
            categoryGroups: categoryGroups,
            skippedCounts: skippedCounts,
            failures: conversion.failures,
            startDay: reconciliation.startDay,
            afterStartCount: reconciliation.afterStart.count,
            includesAfterStart: includesAfterStart,
            dataRowCount: conversion.dataRowCount,
            check: check(conversion: conversion, declaredTotals: declaredTotals)
        )
    }

    /// 核对：文件写了合计时，拿「没跳过、没失败」的行（查重前）按收支各自加总比；差了给 `totalsMismatch`，不拦着导入。
    ///
    /// 只比文件写了的金额合计，先比支出再比收入；文件没写金额合计时只能核对行数。
    static func check(conversion: BillImportConversion, declaredTotals: BillImportDeclaredTotals?) -> BillImportCheck {
        let dataRows = conversion.dataRowCount
        guard let declaredTotals, declaredTotals.expenseAmount != nil || declaredTotals.incomeAmount != nil else {
            return .rowsBalanced(dataRows: dataRows)
        }
        var expense = Decimal.zero
        var income = Decimal.zero
        for candidate in conversion.candidates {
            switch candidate.kind {
            case .expense: expense += candidate.amount
            case .income: income += candidate.amount
            }
        }
        if let declared = declaredTotals.expenseAmount, declared != expense {
            return .totalsMismatch(kind: .expense, declared: declared, converted: expense)
        }
        if let declared = declaredTotals.incomeAmount, declared != income {
            return .totalsMismatch(kind: .income, declared: declared, converted: income)
        }
        return .totalsMatch(dataRows: dataRows)
    }

    /// 预览里的先后：业务日新的在前，同一天里时间晚的在前（读不出时间的排在有时间的后面），再按文件里的顺序。
    static func isNewer(_ lhs: BillImportEntry, _ rhs: BillImportEntry) -> Bool {
        let left = lhs.candidate
        let right = rhs.candidate
        if left.day != right.day { return left.day > right.day }
        let leftMinute = left.minuteOfDay ?? -1
        let rightMinute = right.minuteOfDay ?? -1
        if leftMinute != rightMinute { return leftMinute > rightMinute }
        return left.sourceRow < right.sourceRow
    }
}

/// 定一笔的分类：用户改的 → 对照表的分类对应 → 定分类接口的结果 → 「其他」。
private nonisolated struct CategoryResolver {
    /// 一组的分类结果。
    nonisolated struct Resolution {
        var target: String
        var isUncertain: Bool
        var isFallback: Bool
    }

    /// 名字 + 收支。
    nonisolated struct NameKey: Hashable {
        var name: String
        var kind: BillImportKind
    }

    private let usesCategoryColumn: Bool
    private let overrides: [String: String]
    private let mappings: [NameKey: BillImportRecipe.CategoryMapping]
    private let categorized: [NameKey: BillImportCategorizeResult]
    private let fallbackKeys: [BillImportKind: String]

    init(
        recipe: BillImportRecipe,
        categorized: [BillImportCategorizeResult],
        overrides: [String: String],
        fallbackKeys: [BillImportKind: String]
    ) {
        usesCategoryColumn = recipe.categoryColumn != nil
        self.overrides = overrides
        self.fallbackKeys = fallbackKeys

        var mappings: [NameKey: BillImportRecipe.CategoryMapping] = [:]
        for mapping in recipe.categoryMap {
            let key = NameKey(name: BillImportCellText.trimmed(mapping.source), kind: mapping.kind)
            // 同名同方向给了两条时按第一条
            if mappings[key] == nil { mappings[key] = mapping }
        }
        self.mappings = mappings

        var results: [NameKey: BillImportCategorizeResult] = [:]
        for result in categorized {
            let key = NameKey(name: result.name, kind: result.kind)
            if results[key] == nil { results[key] = result }
        }
        self.categorized = results
    }

    /// 这笔归在哪一组：有分类列时是对方的分类名，没有时是商家名；都没有为空字符串。
    func groupSource(of candidate: BillImportCandidate) -> String {
        (usesCategoryColumn ? candidate.sourceCategory : candidate.merchant) ?? ""
    }

    /// 定一组的分类。
    ///
    /// - Parameters:
    ///   - source: 组名（对方分类名或商家名）。
    ///   - sourceCategory: 这笔的对方分类名，按它查对照表的分类对应。
    ///   - kind: 收支。
    func resolve(source: String, sourceCategory: String?, kind: BillImportKind) -> Resolution {
        if let target = overrides["\(kind.rawValue):\(source)"] {
            return Resolution(target: target, isUncertain: false, isFallback: false)
        }
        if let sourceCategory, let mapping = mappings[NameKey(name: sourceCategory, kind: kind)] {
            return Resolution(target: mapping.target, isUncertain: mapping.uncertain, isFallback: false)
        }
        if !source.isEmpty,
           let result = categorized[NameKey(name: BillImportSampler.itemName(source), kind: kind)] {
            return Resolution(target: result.target, isUncertain: result.uncertain, isFallback: false)
        }
        return Resolution(target: fallbackKeys[kind] ?? "other", isUncertain: false, isFallback: true)
    }
}
