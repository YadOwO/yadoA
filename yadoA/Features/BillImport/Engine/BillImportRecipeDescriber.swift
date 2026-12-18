import Foundation

/// 把对照表说成白话的结构（「日期在『交易时间』列，像 2024/03/05」），页面负责翻成文案。
nonisolated enum BillImportRecipeDescriber {
    /// 对照表的白话说明，按日期、金额、分类、备注、开头说明行、跳过的取值排。
    ///
    /// - Parameters:
    ///   - recipe: 对照表。
    ///   - table: 读出来的表，取表头文字和日期例子。
    /// - Returns: 认文件页「对照表」框里的各行。
    static func lines(for recipe: BillImportRecipe, table: BillImportTable) -> [BillImportRecipeLine] {
        func ref(_ column: Int) -> BillImportColumnRef {
            columnRef(column, recipe: recipe, table: table)
        }

        var lines: [BillImportRecipeLine] = []
        lines.append(.date(ref(recipe.date.column), example: dateExample(recipe: recipe, table: table)))

        switch recipe.amount.mode {
        case .signed:
            if let column = recipe.amount.column {
                lines.append(.signedAmount(ref(column)))
            }
        case .direction:
            if let column = recipe.amount.column, let direction = recipe.direction {
                lines.append(.directedAmount(
                    amount: ref(column),
                    direction: ref(direction.column),
                    expenseValue: direction.expense.first ?? ""
                ))
            }
        case .split:
            if let expense = recipe.amount.expenseColumn, let income = recipe.amount.incomeColumn {
                lines.append(.splitAmount(expense: ref(expense), income: ref(income)))
            }
        }

        if let categoryColumn = recipe.categoryColumn {
            lines.append(.category(ref(categoryColumn), count: distinctCount(column: categoryColumn, recipe: recipe, table: table)))
        } else if let merchantColumn = recipe.merchantColumn {
            lines.append(.merchantCategory(ref(merchantColumn)))
        }

        var noteColumns: [Int] = []
        for column in [recipe.merchantColumn].compactMap({ $0 }) + recipe.noteColumns where !noteColumns.contains(column) {
            noteColumns.append(column)
        }
        if !noteColumns.isEmpty {
            lines.append(.note(noteColumns.map(ref)))
        }

        let headerBeforeData = recipe.headerRow.map { $0 >= 0 && $0 < recipe.firstDataRow } ?? false
        let leadingCount = max(recipe.firstDataRow, 0) - (headerBeforeData ? 1 : 0)
        if leadingCount > 0 {
            lines.append(.leadingRows(count: leadingCount))
        }

        // 跳过的取值：收/支列的跳过值，加上各条跳过规则，按列归在一起
        var skipColumns: [Int] = []
        var skipValues: [Int: [String]] = [:]
        func addSkip(_ value: String, column: Int) {
            guard !value.isEmpty else { return }
            if skipValues[column] == nil {
                skipColumns.append(column)
                skipValues[column] = []
            }
            if skipValues[column]?.contains(value) == false {
                skipValues[column]?.append(value)
            }
        }
        if let direction = recipe.direction {
            for value in direction.skip {
                addSkip(value, column: direction.column)
            }
        }
        for rule in recipe.skipRules {
            addSkip(rule.contains, column: rule.column)
        }
        for column in skipColumns {
            lines.append(.skipValues(ref(column), values: skipValues[column] ?? []))
        }
        return lines
    }

    /// 一列的引用：有表头时带表头文字。
    static func columnRef(_ column: Int, recipe: BillImportRecipe, table: BillImportTable) -> BillImportColumnRef {
        let header = recipe.headerRow.map { table.cell($0, column) } ?? ""
        return BillImportColumnRef(index: column, header: header.isEmpty ? nil : header)
    }

    /// 日期的例子：第一行能读出日期的原样格子；一行都读不出时取第一个不空的格子。
    static func dateExample(recipe: BillImportRecipe, table: BillImportTable) -> String {
        let start = max(recipe.firstDataRow, 0)
        guard start < table.rows.count else { return "" }
        let order = BillImportConverter.resolvedDateOrder(table, recipe: recipe)
        var firstNonEmpty: String?
        for row in start..<table.rows.count {
            let text = table.cell(row, recipe.date.column)
            guard !text.isEmpty else { continue }
            if BillImportValueParser.parseDate(text, order: order, timeZone: .current) != nil {
                return text
            }
            if firstNonEmpty == nil { firstNonEmpty = text }
        }
        return firstNonEmpty ?? ""
    }

    /// 数据行里某列有几个不重复的取值。
    static func distinctCount(column: Int, recipe: BillImportRecipe, table: BillImportTable) -> Int {
        let start = max(recipe.firstDataRow, 0)
        guard start < table.rows.count else { return 0 }
        var values = Set<String>()
        for row in start..<table.rows.count {
            let text = table.cell(row, column)
            if !text.isEmpty { values.insert(text) }
        }
        return values.count
    }
}
