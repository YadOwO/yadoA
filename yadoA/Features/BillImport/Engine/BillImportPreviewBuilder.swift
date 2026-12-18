import Foundation

/// 汇总导入前预览要用的全部数字：哪些会写进账本、各自什么分类、跳过多少、核对结果。
nonisolated enum BillImportPreviewBuilder {
    /// 汇总预览。
    ///
    /// 每笔的分类：先看用户改的，再看 `recipe.categoryMap`（按对方分类名 + 收支），
    /// 再看定分类接口的结果（有分类列时按对方分类名，没有时按商家名）。
    /// 都没有时：文件自带分类列的，对方的分类名合格就新建一个同名分类（账本里已有同名的直接用它，一次最多新建
    /// `BillImportLimits.maxNewCategories` 个，留笔数多的）；没有分类列（按商家定分类）的和名字不合格的放「其他」。
    /// 名字不合格是指：空、太长、占位符（「-」「无」…）、本身就是「其他」「未分类」的意思。
    ///
    /// - Parameters:
    ///   - conversion: 转换结果。
    ///   - reconciliation: 和账本对过的结果。
    ///   - recipe: 对照表。
    ///   - categorized: 定分类接口的结果。
    ///   - overrides: 用户在分类页改的，键是 `BillImportCategoryGroup.id`，值是分类 key；没有这一项就是照上面的顺序自动定
    ///     （改回「新建」就是去掉这一项）。
    ///   - includesAfterStart: 是否把开始记账日当天及以后的也导入。
    ///   - declaredTotals: 文件自己写的合计。
    ///   - fallbackKeys: 两个方向「其他」的 key；缺了用 `other`。
    ///   - existingCategories: 账本里现有的全部分类，用来判断新建的分类是不是已有同名的；不传就当没有。
    ///   - locale: 比较分类名用的语言（不分大小写和全半角，和分类页查重一致）。
    /// - Returns: 预览。
    static func build(
        conversion: BillImportConversion,
        reconciliation: BillImportReconciliation,
        recipe: BillImportRecipe,
        categorized: [BillImportCategorizeResult],
        overrides: [String: String],
        includesAfterStart: Bool,
        declaredTotals: BillImportDeclaredTotals?,
        fallbackKeys: [BillImportKind: String],
        existingCategories: [BillImportCategoryOption] = [],
        locale: Locale = .current
    ) -> BillImportPreview {
        let resolver = CategoryResolver(
            recipe: recipe,
            categorized: categorized,
            overrides: overrides,
            fallbackKeys: fallbackKeys,
            existingCategories: existingCategories,
            locale: locale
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
            entries.append(BillImportEntry(
                candidate: candidate,
                categoryKey: resolution.target,
                newCategoryName: resolution.createsNew ? resolution.newName : nil
            ))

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
                    isFallback: resolution.isFallback,
                    newCategoryName: resolution.newName,
                    createsNew: resolution.createsNew
                )
            }
        }

        capNewCategories(groups: &groups, entries: &entries, locale: locale)
        let newCategories = newCategorySummary(of: entries, locale: locale)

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
            check: check(conversion: conversion, declaredTotals: declaredTotals),
            newCategories: newCategories
        )
    }

    /// 新建的分类最多 `maxNewCategories` 个：按笔数从多到少留，其余的放回「其他」。
    ///
    /// 名字不分大小写和全半角算同一个分类，笔数合在一起算，取笔数最多的那一组的写法。
    /// 排名按能新建的全部算，不管用户有没有改成别的分类，这样用户改回「新建」时也不会超过上限。
    private static func capNewCategories(
        groups: inout [String: BillImportCategoryGroup],
        entries: inout [BillImportEntry],
        locale: Locale
    ) {
        struct Tally {
            var name: String
            var count: Int
            var bestGroupCount: Int
        }
        var tallies: [String: Tally] = [:]
        for group in groups.values {
            guard let name = group.newCategoryName else { continue }
            let key = BillImportNewCategoryRules.foldKey(name, kind: group.kind, locale: locale)
            if var tally = tallies[key] {
                tally.count += group.count
                if group.count > tally.bestGroupCount || (group.count == tally.bestGroupCount && name < tally.name) {
                    tally.name = name
                    tally.bestGroupCount = group.count
                }
                tallies[key] = tally
            } else {
                tallies[key] = Tally(name: name, count: group.count, bestGroupCount: group.count)
            }
        }
        let ranked = tallies.sorted { lhs, rhs in
            lhs.value.count != rhs.value.count ? lhs.value.count > rhs.value.count : lhs.key < rhs.key
        }
        var kept: [String: String] = [:]
        for (key, tally) in ranked.prefix(BillImportLimits.maxNewCategories) {
            kept[key] = tally.name
        }

        for id in Array(groups.keys) {
            guard var group = groups[id], let name = group.newCategoryName else { continue }
            let key = BillImportNewCategoryRules.foldKey(name, kind: group.kind, locale: locale)
            if let canonical = kept[key] {
                group.newCategoryName = canonical
            } else {
                if group.createsNew { group.isFallback = true }
                group.newCategoryName = nil
                group.createsNew = false
            }
            groups[id] = group
        }
        for index in entries.indices {
            guard let name = entries[index].newCategoryName else { continue }
            let key = BillImportNewCategoryRules.foldKey(name, kind: entries[index].candidate.kind, locale: locale)
            entries[index].newCategoryName = kept[key]
        }
    }

    /// 要新建的分类和各自的笔数，笔数多的在前。
    private static func newCategorySummary(of entries: [BillImportEntry], locale: Locale) -> [BillImportNewCategory] {
        var byKey: [String: BillImportNewCategory] = [:]
        for entry in entries {
            guard let name = entry.newCategoryName else { continue }
            let kind = entry.candidate.kind
            let key = BillImportNewCategoryRules.foldKey(name, kind: kind, locale: locale)
            byKey[key, default: BillImportNewCategory(name: name, kind: kind, count: 0)].count += 1
        }
        return byKey.values.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            if lhs.kind != rhs.kind { return lhs.kind.rawValue < rhs.kind.rawValue }
            return lhs.name < rhs.name
        }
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

/// 新建分类的名字规则。
nonisolated enum BillImportNewCategoryRules {
    /// 本身就是「其他」意思的名字（小写、去空白后比较）。
    private static let otherNames: Set<String> = [
        "其他", "其它", "其餘", "其余", "other", "others", "未分类", "未分類", "uncategorized", "unclassified",
    ]

    /// 除了 `BillImportNormalize.isPlaceholder` 以外，也表示「没有」的占位（小写后比较）。
    private static let extraPlaceholders: Set<String> = [
        "无", "無", "暂无", "暫無", "n/a", "na", "null", "none", "nil", "－", "~", "～", "…", "...", ".",
    ]

    /// 对方的名字能不能直接当新分类名：去掉首尾空白后不空、不超过字数上限、不是占位符、本身不是「其他」的意思。
    ///
    /// 去空白和 `LocalCategoryRepository.cleanedName` 一样（引擎不能直接调主线程的仓库）。
    ///
    /// - Parameter source: 对方的分类名。
    /// - Returns: 整理好的名字；不合格为 nil。
    static func eligibleName(_ source: String) -> String? {
        let name = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= BillImportLimits.newCategoryNameLength else { return nil }
        let lowered = name.lowercased()
        guard !BillImportNormalize.isPlaceholder(name),
              !extraPlaceholders.contains(lowered),
              !otherNames.contains(lowered)
        else { return nil }
        return name
    }

    /// 比较两个分类名用的键：同方向、不分大小写和全半角（和分类页查重一致）。
    static func foldKey(_ name: String, kind: BillImportKind, locale: Locale) -> String {
        "\(kind.rawValue):" + name.folding(options: [.caseInsensitive, .widthInsensitive], locale: locale)
    }
}

/// 定一笔的分类：用户改的 → 对照表的分类对应 → 定分类接口的结果 → 新建同名分类（只限有分类列的文件）→ 「其他」。
private nonisolated struct CategoryResolver {
    /// 一组的分类结果。
    nonisolated struct Resolution {
        var target: String
        var isUncertain: Bool
        var isFallback: Bool
        /// 可以新建的分类名（用户改成别的分类后仍有，供改回来）。
        var newName: String? = nil
        /// 现在会新建。
        var createsNew = false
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
    private let locale: Locale
    /// 账本里现有分类的比较键 → 分类 key；同名取第一个，和分类页查重一致。
    private let existingKeys: [String: String]
    /// 账本里还能用的分类，写成「收支:分类 key」；为空表示没读到现有分类，不检查对照表和定分类接口给的分类是否已删除。
    private let availableKeys: Set<String>

    init(
        recipe: BillImportRecipe,
        categorized: [BillImportCategorizeResult],
        overrides: [String: String],
        fallbackKeys: [BillImportKind: String],
        existingCategories: [BillImportCategoryOption],
        locale: Locale
    ) {
        usesCategoryColumn = recipe.categoryColumn != nil
        self.overrides = overrides
        self.fallbackKeys = fallbackKeys
        self.locale = locale

        var existingKeys: [String: String] = [:]
        for option in existingCategories {
            let key = BillImportNewCategoryRules.foldKey(option.name, kind: option.kind, locale: locale)
            if existingKeys[key] == nil { existingKeys[key] = option.key }
        }
        self.existingKeys = existingKeys
        availableKeys = Set(existingCategories.map { "\($0.kind.rawValue):\($0.key)" })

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

    /// 这笔归在哪一组：有分类列时是对方的分类名，没有时是类型规则给的组名、再是商家名；都没有为空字符串。
    func groupSource(of candidate: BillImportCandidate) -> String {
        (usesCategoryColumn ? candidate.sourceCategory : candidate.sourceCategory ?? candidate.merchant) ?? ""
    }

    /// 定一组的分类。
    ///
    /// - Parameters:
    ///   - source: 组名（对方分类名或商家名）。
    ///   - sourceCategory: 这笔的对方分类名，按它查对照表的分类对应。
    ///   - kind: 收支。
    func resolve(source: String, sourceCategory: String?, kind: BillImportKind) -> Resolution {
        var automatic: Resolution?
        if let sourceCategory, let mapping = mappings[NameKey(name: sourceCategory, kind: kind)] {
            automatic = Resolution(target: mapping.target, isUncertain: mapping.uncertain, isFallback: false)
        } else if !source.isEmpty,
                  let result = categorized[NameKey(name: BillImportSampler.itemName(source), kind: kind)] {
            automatic = Resolution(target: result.target, isUncertain: result.uncertain, isFallback: false)
        }
        // 给出的分类已经被删掉：导入时会被换成「其他」，预览先当没对上，走下面的同名复用、新建和兜底
        if let target = automatic?.target,
           !availableKeys.isEmpty,
           !availableKeys.contains("\(kind.rawValue):\(target)") {
            automatic = nil
        }

        // 都没对上：有分类列、名字合格的，账本里有同名的直接用，没有就要新建
        var newName: String?
        var reusedKey: String?
        if automatic == nil, usesCategoryColumn, let name = BillImportNewCategoryRules.eligibleName(source) {
            let foldKey = BillImportNewCategoryRules.foldKey(name, kind: kind, locale: locale)
            if let existing = existingKeys[foldKey] {
                reusedKey = existing
            } else {
                newName = name
            }
        }

        if let target = overrides["\(kind.rawValue):\(source)"] {
            return Resolution(target: target, isUncertain: false, isFallback: false, newName: newName)
        }
        if let automatic { return automatic }
        if let reusedKey {
            return Resolution(target: reusedKey, isUncertain: false, isFallback: false)
        }
        let fallback = fallbackKeys[kind] ?? "other"
        if let newName {
            return Resolution(target: fallback, isUncertain: false, isFallback: false, newName: newName, createsNew: true)
        }
        return Resolution(target: fallback, isUncertain: false, isFallback: true)
    }
}
