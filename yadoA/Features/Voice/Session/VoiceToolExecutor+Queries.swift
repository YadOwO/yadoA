import Foundation
import SwiftData

extension VoiceToolExecutor {
    // MARK: - 查询

    /// 按条件查流水。一笔都不满足时退一步，返回最接近的几笔并标明是近似结果，由模型请用户挑。
    func search(_ input: VoiceSearchTransactionsInput) -> VoiceToolOutput {
        let context = container.makeManualSaveContext()
        let matches: [BookkeepingEntrySnapshot]
        switch matchingEntries(input.filter, in: context) {
        case let .success(entries): matches = entries
        case let .failure(code): return .failure(code)
        }
        let activeAccountIDs = Self.activeAccountIDs(in: context)
        if matches.isEmpty {
            let closest = closestEntries(input.filter, in: context)
            if !closest.isEmpty {
                return .approximateSearchResult(items: closest.map { searchItem($0, activeAccountIDs: activeAccountIDs) })
            }
        }
        let items = matches.prefix(max(1, min(input.limit, 20))).map {
            searchItem($0, activeAccountIDs: activeAccountIDs)
        }
        return .searchResult(total: matches.count, items: Array(items))
    }

    /// 查询结果里的一笔流水。
    private func searchItem(_ entry: BookkeepingEntrySnapshot, activeAccountIDs: Set<UUID>) -> VoiceTransactionItem {
        var item = VoiceTransactionItem(
            id: entry.id.uuidString,
            date: Self.dateString(from: entry.transactionDay),
            type: VoiceEntryType(entry.entryType),
            amount: Self.amountString(entry.amount),
            categoryId: entry.categoryKey,
            accountId: entry.accountID.uuidString,
            // 备注常是商家或用途，提供给模型识别「打车那笔」
            note: entry.note.map { String($0.prefix(VoiceSessionLimits.maxResultNoteLength)) },
            isEditable: activeAccountIDs.contains(entry.accountID),
            recurringRuleId: entry.recurringRuleID?.uuidString
        )
        // 外币记录带上原币，模型说「€20（约 $21.63）」；金额和合计仍按账本币种
        (item.originalAmount, item.originalCurrency) = originalFields(entry.foreign)
        return item
    }

    func summarize(_ input: VoiceSummarizeTransactionsInput) -> VoiceToolOutput {
        let context = container.makeManualSaveContext()
        let matches: [BookkeepingEntrySnapshot]
        switch matchingEntries(input.filter, scope: .openLedger, in: context) {
        case let .success(entries): matches = entries
        case let .failure(code): return .failure(code)
        }
        var expenseTotal = Decimal.zero
        var incomeTotal = Decimal.zero
        for entry in matches {
            switch entry.entryType {
            case .expense: expenseTotal += entry.amount
            case .income: incomeTotal += entry.amount
            }
        }
        return .summary(
            count: matches.count,
            expenseTotal: Self.amountString(expenseTotal),
            incomeTotal: Self.amountString(incomeTotal)
        )
    }

    /// 今天的收支概况。
    ///
    /// - Returns: 今天的笔数和支出合计；读取失败时按没有记账处理。
    func todaySummary() -> VoiceTodaySummary {
        let todayString = Self.dateString(from: today)
        let context = container.makeManualSaveContext()
        let entries = (try? matchingEntries(VoiceTransactionFilter(dateFrom: todayString, dateTo: todayString), scope: .openLedger, in: context).get()) ?? []
        return VoiceTodaySummary(
            entryCount: entries.count,
            formattedExpense: formattedAmount(Self.total(of: entries, type: .expense))
        )
    }

    /// 按汇总条件在本机算出展示用的结果：合计、分布和与上一期的差额；不请求模型。
    ///
    /// - Parameter filter: 模型给出的汇总条件。
    /// - Returns: 展示内容；条件格式不合法时为 `nil`。
    func queryInsight(for filter: VoiceTransactionFilter) -> AIChatInsight? {
        let context = container.makeManualSaveContext()
        guard let entries = try? matchingEntries(filter, scope: .openLedger, in: context).get() else { return nil }
        // 没指定收支时优先看支出，只有收入时才看收入
        let direction: BookkeepingEntryType = filter.type.map { BookkeepingEntryType($0) }
            ?? (entries.isEmpty || entries.contains { $0.entryType == .expense } ? .expense : .income)
        let total = Self.total(of: entries, type: direction)
        let income = filter.type == nil && direction == .expense ? Self.total(of: entries, type: .income) : 0
        let matched = entries.filter { $0.entryType == direction }
        let requestedFrom = filter.dateFrom.flatMap { Self.transactionDay(from: $0) }
        let requestedTo = filter.dateTo.flatMap { Self.transactionDay(from: $0) }
        let range = AIChatInsightBuilder.clampedRange(
            from: requestedFrom,
            to: requestedTo,
            entryDays: matched.map(\.transactionDay),
            today: today
        )

        var comparison: AIChatInsight.Comparison?
        // 只有明确给了时间范围才有“上一期”，否则全部流水都在这个范围里
        if let requestedFrom, let requestedTo, requestedFrom <= requestedTo, let range,
           let previous = AIChatInsightBuilder.previousRange(
               of: range, requested: requestedFrom...requestedTo, calendar: calendar, locale: locale
           ) {
            var previousFilter = filter
            previousFilter.dateFrom = Self.dateString(from: previous.lowerBound)
            previousFilter.dateTo = Self.dateString(from: previous.upperBound)
            let previousTotal = Self.total(
                of: (try? matchingEntries(previousFilter, scope: .openLedger, in: context).get()) ?? [],
                type: direction
            )
            if previousTotal > 0, previousTotal != total {
                comparison = AIChatInsight.Comparison(
                    isLess: total < previousTotal,
                    formattedDelta: formattedAmount(abs(total - previousTotal))
                )
            }
        }

        // 只算了翻开的那本，标题里写明是哪本
        var titleParts: [String] = [ledger.summaryScope.name].compactMap { $0 }
        if let range, let rangeText = AIChatInsightBuilder.rangeText(range, calendar: calendar, locale: locale) {
            titleParts.append(rangeText)
        }
        if let categoryKeys = filter.categoryIds, categoryKeys.count == 1 {
            titleParts.append(
                Self.catalog(in: context).resolvedItem(direction: direction, key: categoryKeys[0]).title(locale: locale)
            )
        }
        titleParts.append(String(
            format: text("voice.chat.insight.count"), locale: locale, matched.count
        ))
        return AIChatInsight(
            title: titleParts.joined(separator: " · "),
            formattedTotal: formattedAmount(total),
            formattedIncome: income > 0 ? formattedAmount(income) : nil,
            comparison: comparison,
            buckets: range.map {
                AIChatInsightBuilder.buckets(
                    entries: matched.map { (day: $0.transactionDay, amount: $0.amount) },
                    range: $0,
                    calendar: calendar,
                    locale: locale,
                    format: formattedAmount
                )
            } ?? []
        )
    }

    /// 某个收支方向的合计。
    static func total(of entries: [BookkeepingEntrySnapshot], type: BookkeepingEntryType) -> Decimal {
        entries.filter { $0.entryType == type }.reduce(Decimal.zero) { $0 + $1.amount }
    }

    /// 筛选时看哪些账本。
    private enum LedgerScope {
        /// 全部账本：查找、修改、删除时用，不管现在翻开哪本都要找得到。
        case all

        /// 只看翻开的那本；在日常时按每月收支的口径，单独算的小账本不算进去。
        case openLedger
    }

    /// 按条件筛选收支流水，按记账日倒序。
    ///
    /// 条件格式不合法和本地读取失败要分开报给模型：前者让模型改参数重试，后者改参数也没用。
    ///
    /// - Parameters:
    ///   - filter: 模型给出的筛选条件。
    ///   - scope: 看哪些账本，默认全部。
    ///   - context: 本次工具调用使用的 context。
    /// - Returns: 命中的流水；条件格式不合法时为 `.invalidInput`，读取失败时为 `.failed`。
    private func matchingEntries(
        _ filter: VoiceTransactionFilter,
        scope: LedgerScope = .all,
        in context: ModelContext
    ) -> Result<[BookkeepingEntrySnapshot], VoiceToolErrorCode> {
        guard let conditions = VoiceEntryConditions(filter, fractionDigits: amountFractionDigits, calendar: calendar) else {
            return .failure(.invalidInput)
        }
        let lowerDay = conditions.lowerDay ?? Int.min
        let upperDay = conditions.upperDay ?? Int.max
        var descriptor = FetchDescriptor<AccountTransaction>(
            predicate: #Predicate<AccountTransaction> { transaction in
                transaction.transactionDay >= lowerDay && transaction.transactionDay <= upperDay
            }
        )
        descriptor.sortBy = AccountTransactionOrdering.sortDescriptors
        guard var transactions = try? context.fetch(descriptor) else { return .failure(.failed) }
        if case .openLedger = scope {
            // 翻开的那本刚被删掉时按日常算，和记账的落点一致
            let ledgerID = ledger.summaryScope.id.flatMap { try? context.smallLedger(id: $0) }?.id
            transactions.removeAll { transaction in
                if let ledgerID { return transaction.smallLedgerID != ledgerID }
                return transaction.isKeptApart
            }
        }
        let catalog = Self.catalog(in: context)
        return .success(entrySnapshots(transactions).filter { entry in
            conditions.matches(entry, categoryTitle: categoryTitle(of: entry, in: catalog))
        })
    }

    /// 严格条件查不到时，按和条件有多接近找出最接近的几笔，越接近越靠前，一样接近的按记账日倒序。
    ///
    /// 不限记账日：用户记错日期时，金额、商家对得上的流水也要能找出来。
    ///
    /// - Returns: 最多 `VoiceEntryConditions.closestLimit` 笔；条件不合法、读取失败或没有沾边的流水时为空。
    private func closestEntries(_ filter: VoiceTransactionFilter, in context: ModelContext) -> [BookkeepingEntrySnapshot] {
        guard let conditions = VoiceEntryConditions(filter, fractionDigits: amountFractionDigits, calendar: calendar) else {
            return []
        }
        var descriptor = FetchDescriptor<AccountTransaction>()
        descriptor.sortBy = AccountTransactionOrdering.sortDescriptors
        guard let transactions = try? context.fetch(descriptor) else { return [] }
        let catalog = Self.catalog(in: context)
        // 已按记账日倒序，排序稳定，同分的保持原来的先后
        let scored = entrySnapshots(transactions).enumerated().compactMap { index, entry in
            conditions.closeness(of: entry, categoryTitle: categoryTitle(of: entry, in: catalog))
                .map { (score: $0, index: index, entry: entry) }
        }
        return scored
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            .prefix(VoiceEntryConditions.closestLimit)
            .map(\.entry)
    }

    /// 把流水转为收支快照，余额调整、转账这类不是收支的去掉。
    private func entrySnapshots(_ transactions: [AccountTransaction]) -> [BookkeepingEntrySnapshot] {
        let ledgerCurrencyCode = currencyCode
        return transactions.compactMap {
            BookkeepingEntrySnapshot(transaction: $0, ledgerCurrencyCode: ledgerCurrencyCode)
        }
    }

    /// 流水的分类在当前语言下的名称，关键词也匹配它。
    private func categoryTitle(of entry: BookkeepingEntrySnapshot, in catalog: BookkeepingCategoryCatalog) -> String {
        catalog.resolvedItem(direction: entry.entryType, key: entry.categoryKey).title(locale: locale)
    }
}
