import Foundation

/// 照对照表把表里每一行变成一笔账：金额照抄原文件，读不出的行原样留给页面和 AI 补救。
///
/// 一次遍历，不在循环里建格式器和正则；`dataRowCount == candidates + skipped + failures` 恒成立。
nonisolated enum BillImportConverter {
    /// 最早的业务日：早于它的算 `tooOldDate`。
    static let earliestDay = 19_900_101

    /// `YYYYMMDD` 的下一天；不是真实日期时原样返回。
    static func day(after day: Int) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        guard let date = TransactionDay.date(from: day, calendar: calendar),
              let next = calendar.date(byAdding: .day, value: 1, to: date)
        else { return day }
        return TransactionDay.encode(next, calendar: calendar)
    }

    /// 照对照表转换整份表。
    ///
    /// - Parameters:
    ///   - table: 读出来的表。
    ///   - recipe: 对照表（内置或 AI 写的）。
    ///   - ledgerCurrency: 账本币种代码，币种不同的行算没认出。
    ///   - today: 今天的业务日，晚于它的下一天才算 `futureDate`（导出方时区可能比这边早一天）。
    /// - Returns: 转换结果。
    static func convert(
        _ table: BillImportTable,
        recipe: BillImportRecipe,
        ledgerCurrency: String,
        today: Int
    ) -> BillImportConversion {
        convert(table, recipe: recipe, ledgerCurrency: ledgerCurrency, today: today, timeZone: .current)
    }

    /// 同上，可以指定 Unix 时间戳换业务日用的时区（测试用）。
    static func convert(
        _ table: BillImportTable,
        recipe: BillImportRecipe,
        ledgerCurrency: String,
        today: Int,
        timeZone: TimeZone
    ) -> BillImportConversion {
        let rows = table.rows
        let start = max(recipe.firstDataRow, 0)
        var conversion = BillImportConversion(candidates: [], skipped: [], failures: [], dataRowCount: 0)
        guard start < rows.count else { return conversion }

        let order = resolvedDateOrder(table, recipe: recipe)
        let evaluator = RowEvaluator(
            recipe: recipe,
            dateOrder: order,
            ledgerCurrency: ledgerCurrency,
            today: today,
            timeZone: timeZone,
            nonEntryRule: BillImportNonEntryRule(rows: rows[start...], categoryColumn: recipe.categoryColumn)
        )
        let headerCells = recipe.headerRow.flatMap { rows.indices.contains($0) ? rows[$0] : nil }

        // 最后一行能读出日期的行；它之后日期、金额都读不出的行是结尾说明，不计数
        var lastDateRow = start - 1
        var probe = rows.count - 1
        while probe >= start {
            if evaluator.date(in: rows[probe]) != nil {
                lastDateRow = probe
                break
            }
            probe -= 1
        }

        conversion.candidates.reserveCapacity(rows.count - start)
        let fillsDown = recipe.date.fillDown == true
        // 同一天只在第一笔写日期时，上面最近一行读出的日期
        var carriedDate: BillImportValueParser.ParsedDate?
        for rowIndex in start..<rows.count {
            let cells = rows[rowIndex]
            guard rowIndex != recipe.headerRow, cells.contains(where: { !$0.isEmpty }) else { continue }
            var date = evaluator.date(in: cells)
            if date == nil {
                // 分页重复的表头不算数据
                if let headerCells, cells == headerCells { continue }
                if fillsDown, let carriedDate, evaluator.canCarryDate(cells) {
                    // 沿用的只是哪一天；几点几分没写就不猜
                    date = BillImportValueParser.ParsedDate(day: carriedDate.day, minuteOfDay: nil)
                } else if rowIndex > lastDateRow, !evaluator.hasReadableAmount(cells) {
                    continue
                }
            } else {
                carriedDate = date
            }

            conversion.dataRowCount += 1
            switch evaluator.evaluate(cells, row: rowIndex, date: date) {
            case .candidate(let candidate):
                conversion.candidates.append(candidate)
            case .skip(let reason):
                conversion.skipped.append(BillImportSkip(sourceRow: rowIndex, reason: reason))
            case .failure(let reason):
                conversion.failures.append(BillImportFailure(sourceRow: rowIndex, cells: cells, reason: reason))
            }
        }
        return conversion
    }

    /// 日月顺序自检：`mdy`、`dmy` 时扫一遍日期列，有行「月」的位置上大于 12、换过来合法，且没有反例，就整份换成另一种顺序。
    ///
    /// 反例是「日」的位置上大于 12 的行（说明原来的顺序是对的）。`ymd` 和数字日期不动。
    static func resolvedDateOrder(_ table: BillImportTable, recipe: BillImportRecipe) -> BillImportRecipe.DateOrder {
        let order = recipe.date.order
        guard order == .mdy || order == .dmy else { return order }
        let start = max(recipe.firstDataRow, 0)
        guard start < table.rows.count else { return order }

        var swapEvidence = 0
        var counterEvidence = 0
        for rowIndex in start..<table.rows.count {
            let fields = BillImportValueParser.dateFields(table.cell(rowIndex, recipe.date.column))
            let groups = fields.groups
            guard !fields.hasOtherText, fields.monthName == nil, groups.count >= 3,
                  groups[0].digits <= 2, groups[1].digits <= 2
            else { continue }
            let monthPosition = order == .mdy ? groups[0].value : groups[1].value
            let dayPosition = order == .mdy ? groups[1].value : groups[0].value
            if monthPosition > 12, dayPosition >= 1, dayPosition <= 12, monthPosition <= 31 {
                swapEvidence += 1
            } else if dayPosition > 12, monthPosition >= 1, monthPosition <= 12 {
                counterEvidence += 1
            }
        }
        guard swapEvidence > 0, counterEvidence == 0 else { return order }
        return order == .mdy ? .dmy : .mdy
    }
}

// MARK: - 逐行判断

/// 一行的转换结果。
private nonisolated enum RowOutcome {
    case candidate(BillImportCandidate)
    case skip(BillImportSkipReason)
    case failure(BillImportFailureReason)
}

/// 按对照表判断一行；对照表里要反复用的取值在初始化时整理好。
private nonisolated struct RowEvaluator {
    let recipe: BillImportRecipe
    let dateOrder: BillImportRecipe.DateOrder
    let ledgerCurrency: String
    let today: Int
    let timeZone: TimeZone
    /// 最晚能收的业务日：今天的下一天。账单按导出方的时区记日期（微信、支付宝是北京时间），
    /// 时区比这边早的地方已经过了零点（美西上午 8 点后北京已是第二天），当天的账不能算成「晚于今天」。
    let latestDay: Int

    /// 按固定叫法认转账和余额调整，兜住对照表漏掉的。
    private let nonEntryRule: BillImportNonEntryRule

    /// 收/支列各种取值去空白后的集合。
    private let directionExpense: Set<String>
    private let directionIncome: Set<String>
    private let directionSkip: Set<String>
    /// 内容为空的跳过规则不要（会把每行都跳过）。
    private let skipRules: [BillImportRecipe.SkipRule]
    /// 账本币种允许的小数位数（和记账输入框同一规则：CNY 2 位、JPY 0 位，最多 2 位）；超过的金额写入时会整次失败，算读不出。
    private let fractionDigits: Int

    init(
        recipe: BillImportRecipe,
        dateOrder: BillImportRecipe.DateOrder,
        ledgerCurrency: String,
        today: Int,
        timeZone: TimeZone,
        nonEntryRule: BillImportNonEntryRule
    ) {
        self.recipe = recipe
        self.dateOrder = dateOrder
        self.ledgerCurrency = ledgerCurrency.uppercased()
        self.today = today
        self.timeZone = timeZone
        self.nonEntryRule = nonEntryRule
        latestDay = BillImportConverter.day(after: today)
        directionExpense = Set((recipe.direction?.expense ?? []).map(BillImportNormalize.compact))
        directionIncome = Set((recipe.direction?.income ?? []).map(BillImportNormalize.compact))
        directionSkip = Set((recipe.direction?.skip ?? []).map(BillImportNormalize.compact))
        skipRules = recipe.skipRules.filter { !$0.contains.isEmpty }
        fractionDigits = BookkeepingCurrency.inputFractionDigits(for: ledgerCurrency.uppercased())
    }

    /// 取一格；越界为空字符串。
    private func cell(_ cells: [String], _ column: Int?) -> String {
        guard let column, cells.indices.contains(column) else { return "" }
        return cells[column]
    }

    /// 读这一行的日期（不判断未来、太早）。
    func date(in cells: [String]) -> BillImportValueParser.ParsedDate? {
        let text = cell(cells, recipe.date.column)
        guard !text.isEmpty else { return nil }
        return BillImportValueParser.parseDate(text, order: dateOrder, timeZone: timeZone)
    }

    /// 日期格空着的这一行能不能沿用上面的日期：要有读得出的金额，而且不是合计、小计这类汇总行。
    func canCarryDate(_ cells: [String]) -> Bool {
        guard BillImportCellText.trimmed(cell(cells, recipe.date.column)).isEmpty, hasReadableAmount(cells) else {
            return false
        }
        return !cells.contains { text in
            let lowered = text.lowercased()
            return Self.summaryMarkers.contains { lowered.contains($0) }
        }
    }

    /// 汇总行的字样：出现在任何一格里就不沿用日期（这一行照常算没认出，或由跳过规则跳过）。
    private static let summaryMarkers = ["合计", "小计", "总计", "總計", "合計", "小計", "本页", "本頁", "total"]

    /// 这一行的金额格能不能读出数字（判断结尾说明行用）。
    func hasReadableAmount(_ cells: [String]) -> Bool {
        switch recipe.amount.mode {
        case .signed, .direction:
            return BillImportValueParser.parseSignedAmount(cell(cells, recipe.amount.column)) != nil
        case .split:
            return BillImportValueParser.parseSignedAmount(cell(cells, recipe.amount.expenseColumn)) != nil
                || BillImportValueParser.parseSignedAmount(cell(cells, recipe.amount.incomeColumn)) != nil
        }
    }

    /// 判断一行：先跳过规则、转账和余额调整的固定叫法、收/支列的跳过值，再日期、币种、金额、收支方向。
    func evaluate(_ cells: [String], row: Int, date: BillImportValueParser.ParsedDate?) -> RowOutcome {
        // 跳过的行即使金额、日期古怪也算跳过
        for rule in skipRules where cell(cells, rule.column).contains(rule.contains) {
            return .skip(rule.reason)
        }
        if nonEntryRule.matches(cells) {
            return .skip(.notIncomeOrExpense)
        }
        var directionKind: BillImportKind?
        if let direction = recipe.direction {
            let value = BillImportNormalize.compact(cell(cells, direction.column))
            if directionSkip.contains(value) {
                return .skip(.notIncomeOrExpense)
            }
            if directionExpense.contains(value) {
                directionKind = .expense
            } else if directionIncome.contains(value) {
                directionKind = .income
            }
        }

        guard let date else { return .failure(.badDate) }
        guard date.day <= latestDay else { return .failure(.futureDate) }
        guard date.day >= BillImportConverter.earliestDay else { return .failure(.tooOldDate) }
        var minuteOfDay = date.minuteOfDay
        if let timeColumn = recipe.date.timeColumn, timeColumn != recipe.date.column,
           let minute = BillImportValueParser.parseTime(cell(cells, timeColumn)) {
            minuteOfDay = minute
        }

        if let foreign = foreignCurrency(in: cells) {
            return .failure(.foreignCurrency(foreign))
        }

        let kind: BillImportKind
        let amount: Decimal
        switch recipe.amount.mode {
        case .signed:
            guard let value = BillImportValueParser.parseSignedAmount(cell(cells, recipe.amount.column)) else {
                return .failure(.badAmount)
            }
            guard !value.isZero else { return .skip(.zeroAmount) }
            let negativeKind = recipe.amount.negativeIs ?? .expense
            let positiveKind: BillImportKind = negativeKind == .expense ? .income : .expense
            kind = value < 0 ? negativeKind : positiveKind
            amount = value < 0 ? -value : value
        case .direction:
            guard let value = BillImportValueParser.parseSignedAmount(cell(cells, recipe.amount.column)) else {
                return .failure(.badAmount)
            }
            guard !value.isZero else { return .skip(.zeroAmount) }
            guard let directionKind else { return .failure(.unknownDirection) }
            kind = directionKind
            amount = value < 0 ? -value : value
        case .split:
            switch splitAmount(cells) {
            case .success(let result):
                kind = result.kind
                amount = result.amount
            case .failure(let outcome):
                return outcome
            }
        }

        // 小数位超过账本币种允许的位数（如 JPY 账本里的 12.5）存不进去；末尾的 0 不算（12.500 算 1 位）
        guard Self.fits(amount, fractionDigits: fractionDigits) else { return .failure(.badAmount) }

        let merchant = optionalText(cell(cells, recipe.merchantColumn))
        let type = typeMatch(cells)
        return .candidate(BillImportCandidate(
            sourceRow: row,
            day: date.day,
            minuteOfDay: minuteOfDay,
            kind: kind,
            amount: amount,
            sourceCategory: optionalText(cell(cells, recipe.categoryColumn)) ?? type?.group,
            merchant: merchant,
            note: note(merchant: merchant, type: type?.text, cells: cells),
            externalID: optionalText(cell(cells, recipe.externalIdColumn))
        ))
    }

    /// 金额能不能用 `fractionDigits` 位小数精确表示。
    static func fits(_ amount: Decimal, fractionDigits: Int) -> Bool {
        var source = amount
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, fractionDigits, .plain)
        return rounded == amount
    }

    /// 支出、收入各一列：哪列有非零就是哪个；两列都有或都没有看不出方向。
    private func splitAmount(_ cells: [String]) -> SplitResult {
        var values: [(BillImportKind, Decimal)] = []
        var sawZero = false
        let columns: [(BillImportKind, Int?)] = [
            (.expense, recipe.amount.expenseColumn),
            (.income, recipe.amount.incomeColumn),
        ]
        for (kind, column) in columns {
            let text = cell(cells, column)
            guard !BillImportNormalize.isPlaceholder(text) else { continue }
            guard let value = BillImportValueParser.parseSignedAmount(text) else {
                return .failure(.failure(.badAmount))
            }
            if value.isZero {
                sawZero = true
            } else {
                values.append((kind, value < 0 ? -value : value))
            }
        }
        if values.count == 1 {
            return .success((values[0].0, values[0].1))
        }
        if values.isEmpty, sawZero {
            return .failure(.skip(.zeroAmount))
        }
        return .failure(.failure(.unknownDirection))
    }

    /// 支出、收入各一列时的判断结果。
    private nonisolated enum SplitResult {
        case success((kind: BillImportKind, amount: Decimal))
        case failure(RowOutcome)
    }

    /// 币种和账本不一样时返回那个币种：有币种列看币种列，没有时看金额格子里有没有明写别的币种。
    private func foreignCurrency(in cells: [String]) -> String? {
        if let currencyColumn = recipe.currencyColumn {
            guard let code = BillImportValueParser.normalizedCurrency(cell(cells, currencyColumn)) else { return nil }
            return code == ledgerCurrency ? nil : code
        }
        let amountColumns: [Int?] = recipe.amount.mode == .split
            ? [recipe.amount.expenseColumn, recipe.amount.incomeColumn]
            : [recipe.amount.column]
        for column in amountColumns {
            let text = cell(cells, column)
            if let code = BillImportValueParser.foreignCurrency(inAmount: text, ledgerCurrency: ledgerCurrency) {
                return code
            }
        }
        return nil
    }

    /// 去空白；空的或「/」这类占位为 nil。
    private func optionalText(_ text: String) -> String? {
        let trimmed = BillImportCellText.trimmed(text)
        return BillImportNormalize.isPlaceholder(trimmed) ? nil : trimmed
    }

    /// 类型列对上的第一条规则：类型原文和组名。
    private func typeMatch(_ cells: [String]) -> (text: String, group: String?)? {
        guard let typeRules = recipe.typeRules, let text = optionalText(cell(cells, typeRules.column)) else { return nil }
        guard let rule = typeRules.rules.first(where: { !$0.contains.isEmpty && text.contains($0.contains) }) else { return nil }
        return (text, rule.group)
    }

    /// 备注：商家、类型（对上类型规则时）加备注列，去掉占位和重复，用「 · 」连起来，截到上限。
    private func note(merchant: String?, type: String?, cells: [String]) -> String {
        var parts: [String] = []
        if let merchant { parts.append(merchant) }
        if let type, !parts.contains(type) { parts.append(type) }
        for column in recipe.noteColumns where column != recipe.merchantColumn {
            if let text = optionalText(cell(cells, column)), !parts.contains(text) {
                parts.append(text)
            }
        }
        return BillImportNormalize.truncated(parts.joined(separator: " · "), to: BillImportLimits.maxNoteLength)
    }
}
