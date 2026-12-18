import Foundation

/// 挑给 AI 看的东西：认格式时的文件开头和「像分类」的列，定分类时要问的名字。整份账单不上传。
nonisolated enum BillImportSampler {
    /// 账本分类每个方向最多发几个。
    static let maxCategoriesPerKind = 80

    /// 定分类一次导入最多问几个名字（每批 300 个，最多 3 批）。
    static var maxCategorizeItems: Int { BillImportLimits.categorizeBatch * BillImportLimits.categorizeBatches }

    /// 名字最多几个字。
    static let itemNameLength = 40

    /// 商品说明最多几个字。
    static let itemHintLength = 60

    // MARK: - 认格式

    /// 组认格式的请求（不含补救用的 `previous`）。
    ///
    /// - Parameters:
    ///   - table: 读出来的表。
    ///   - categories: 账本现有的收支分类。
    ///   - ledgerCurrency: 账本币种。
    ///   - locale: 界面语言（如 `zh-Hans`）。
    /// - Returns: 文件前 30 行（每行最多 40 格、每格最多 80 字）和像分类的列的全部取值。
    static func recipeRequest(
        for table: BillImportTable,
        categories: [BillImportCategoryOption],
        ledgerCurrency: String,
        locale: String
    ) -> BillImportRecipeRequest {
        let rows = table.rows.prefix(BillImportLimits.sampleRows).map { row in
            row.prefix(BillImportLimits.sampleColumns).map {
                BillImportNormalize.truncated($0, to: BillImportLimits.sampleCellLength)
            }
        }
        var expenseCount = 0
        var incomeCount = 0
        let limitedCategories = categories.filter { option in
            switch option.kind {
            case .expense:
                expenseCount += 1
                return expenseCount <= maxCategoriesPerKind
            case .income:
                incomeCount += 1
                return incomeCount <= maxCategoriesPerKind
            }
        }
        return BillImportRecipeRequest(
            fileName: table.fileName,
            rows: Array(rows),
            columnValues: valueColumns(in: table),
            categories: limitedCategories,
            ledgerCurrency: ledgerCurrency,
            locale: locale,
            previous: nil
        )
    }

    /// 把认格式的请求按编码后的字节数缩到上限以内。
    ///
    /// 服务端这个接口的 `bodyLimit` 是 128 KB，样本按字数截断，宽表或汉字多的长备注编码后仍可能超过，
    /// 超了服务端回 413，用户只会看到「AI 暂时用不了」。这里留出余量，按顺序缩：
    /// 先去掉补救时失败行的末尾几条，再去掉像分类的列的末尾几列，最后从末尾去掉样本行（至少留 5 行）。
    /// 都缩完还超就照样返回剩下的。
    ///
    /// - Parameters:
    ///   - request: 组好的请求（首次或补救）。
    ///   - maxBytes: 编码后最多多少字节，默认 110,000，给 128 KB 上限留出请求头以外的余量。
    /// - Returns: 编码后不超过 `maxBytes` 的请求；编码失败时原样返回。
    static func fittedToBodyLimit(_ request: BillImportRecipeRequest, maxBytes: Int = 110_000) -> BillImportRecipeRequest {
        // 和 `BillImportAPI.makeRequest` 用同一种编码器
        let encoder = JSONEncoder()
        guard var size = try? encoder.encode(request).count else { return request }
        var fitted = request
        while size > maxBytes {
            if var previous = fitted.previous, !previous.failedRows.isEmpty {
                previous.failedRows.removeLast()
                fitted.previous = previous
            } else if !fitted.columnValues.isEmpty {
                fitted.columnValues.removeLast()
            } else if fitted.rows.count > 5 {
                fitted.rows.removeLast()
            } else {
                break
            }
            guard let encoded = try? encoder.encode(fitted).count else { return request }
            size = encoded
        }
        return fitted
    }

    /// 整份表里「像分类」的列：不重复取值在 2…60 个、大多数格不是数字也不是日期；最多 12 列，按列号排。
    ///
    /// 每列只记不重复的取值，超过 60 个就不再看这一列；数字、日期按不重复取值判断再按出现次数加权，10 万行也快。
    static func valueColumns(in table: BillImportTable) -> [BillImportColumnValues] {
        let columnCount = table.columnCount
        guard columnCount > 0 else { return [] }
        let maxValues = BillImportLimits.valueColumnRange.upperBound

        // 每列：取值 → 出现次数；第一次出现的顺序另记
        var counts = [[String: Int]](repeating: [:], count: columnCount)
        var orders = [[String]](repeating: [], count: columnCount)
        var overflow = [Bool](repeating: false, count: columnCount)
        for row in table.rows {
            for (column, value) in row.enumerated() where !value.isEmpty && !overflow[column] {
                if let count = counts[column][value] {
                    counts[column][value] = count + 1
                } else if orders[column].count >= maxValues {
                    overflow[column] = true
                    counts[column] = [:]
                    orders[column] = []
                } else {
                    counts[column][value] = 1
                    orders[column].append(value)
                }
            }
        }

        var result: [BillImportColumnValues] = []
        for column in 0..<columnCount where !overflow[column] {
            guard BillImportLimits.valueColumnRange.contains(orders[column].count) else { continue }
            var total = 0
            var numericOrDate = 0
            for value in orders[column] {
                let count = counts[column][value] ?? 0
                total += count
                if looksLikeNumberOrDate(value) { numericOrDate += count }
            }
            // 大多数格不是数字也不是日期
            guard numericOrDate * 2 < total else { continue }
            let firstSeen = Dictionary(uniqueKeysWithValues: orders[column].enumerated().map { ($1, $0) })
            let sorted = orders[column].sorted { lhs, rhs in
                let lhsCount = counts[column][lhs] ?? 0
                let rhsCount = counts[column][rhs] ?? 0
                return lhsCount != rhsCount ? lhsCount > rhsCount : (firstSeen[lhs] ?? 0) < (firstSeen[rhs] ?? 0)
            }
            let values = sorted.map { BillImportNormalize.truncated($0, to: BillImportLimits.valueLength) }
            result.append(BillImportColumnValues(column: column, values: values))
            if result.count >= BillImportLimits.maxValueColumns { break }
        }
        return result
    }

    /// 一格看起来是数字（金额）还是日期。
    static func looksLikeNumberOrDate(_ value: String) -> Bool {
        if BillImportValueParser.parseSignedAmount(value) != nil { return true }
        return BillImportValueParser.parseDate(value, order: .ymd) != nil
            || BillImportValueParser.parseDate(value, order: .mdy) != nil
            || BillImportValueParser.parseDate(value, order: .dmy) != nil
    }

    // MARK: - 定分类

    /// 要问 AI 定分类的名字。
    ///
    /// 有分类列时是 `categoryMap` 里没有的对方分类名；没有分类列时是商家名。同一个名字在支出、收入里各算一个。
    /// 按出现次数从多到少（一样多时按先出现的），最多 900 个，界面每 300 个一批调。
    ///
    /// - Parameters:
    ///   - conversion: 转换结果。
    ///   - recipe: 对照表。
    /// - Returns: 名字最多 40 字，商品说明（第一次出现时的）最多 60 字。
    static func categorizeItems(for conversion: BillImportConversion, recipe: BillImportRecipe) -> [BillImportCategorizeItem] {
        let usesCategory = recipe.categoryColumn != nil
        let mapped = Set(recipe.categoryMap.map { MappingKey(name: $0.source, kind: $0.kind) })

        var counts: [MappingKey: Int] = [:]
        var hints: [MappingKey: String] = [:]
        var order: [MappingKey] = []
        for candidate in conversion.candidates {
            // 没有分类列时，类型规则归了组的（如微信红包）按组名查内置对应，不按商家问
            guard let name = usesCategory ? candidate.sourceCategory : candidate.sourceCategory ?? candidate.merchant,
                  !name.isEmpty
            else { continue }
            let key = MappingKey(name: name, kind: candidate.kind)
            if let count = counts[key] {
                counts[key] = count + 1
                continue
            }
            guard !mapped.contains(key) else { continue }
            counts[key] = 1
            order.append(key)
            if let firstHint = Self.hint(for: candidate, name: name, usesCategory: usesCategory) {
                hints[key] = firstHint
            }
        }

        let firstSeen = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        let sorted = order.sorted { lhs, rhs in
            let lhsCount = counts[lhs] ?? 0
            let rhsCount = counts[rhs] ?? 0
            return lhsCount != rhsCount ? lhsCount > rhsCount : (firstSeen[lhs] ?? 0) < (firstSeen[rhs] ?? 0)
        }
        return sorted.prefix(maxCategorizeItems).map { key in
            BillImportCategorizeItem(
                name: itemName(key.name),
                hint: hints[key].map { BillImportNormalize.truncated($0, to: itemHintLength) },
                kind: key.kind
            )
        }
    }

    /// 发给 AI 的名字：截到 40 字。预览按定分类结果对应时也用它比较。
    static func itemName(_ name: String) -> String {
        BillImportNormalize.truncated(name, to: itemNameLength)
    }

    /// 第一次出现时的说明：问商家时是备注里商家后面的部分（商品说明），问分类时是整条备注。
    private static func hint(for candidate: BillImportCandidate, name: String, usesCategory: Bool) -> String? {
        var note = candidate.note
        if !usesCategory {
            let prefix = name + " · "
            if note.hasPrefix(prefix) {
                note = String(note.dropFirst(prefix.count))
            } else if note == name {
                note = ""
            }
        }
        return note.isEmpty ? nil : note
    }

    /// 名字 + 收支，查重和计数用。
    private nonisolated struct MappingKey: Hashable {
        var name: String
        var kind: BillImportKind
    }
}
