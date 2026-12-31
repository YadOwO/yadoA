import Foundation
import SwiftData

extension VoiceToolExecutor {
    // MARK: - 写入

    var repository: LocalExpenseRepository {
        LocalExpenseRepository(container: container, beforeSave: beforeSave, exchangeRate: exchangeRate)
    }

    var accountRepository: LocalAccountRepository {
        LocalAccountRepository(container: container, beforeSave: beforeSave)
    }

    func create(_ input: VoiceCreateTransactionInput) -> (VoiceToolOutput, VoiceEntryChange?) {
        guard let accountID = UUID(uuidString: input.accountId),
              let transactionDay = Self.transactionDay(from: input.date)
        else { return (.failure(.invalidInput), nil) }
        // 说了外币时金额是原币，按本机汇率折成账本币种
        let amount: Decimal
        let foreign: ForeignAmount?
        switch resolvedAmount(input.amount, currency: input.currency) {
        case let .success(resolved):
            amount = resolved.amount
            foreign = resolved.foreign
        case let .failure(code): return (.failure(code), nil)
        }

        let snapshot = BookkeepingEntrySnapshot(
            id: UUID(),
            accountID: accountID,
            entryType: BookkeepingEntryType(input.type),
            categoryKey: input.categoryId,
            amount: amount,
            transactionDay: transactionDay,
            note: input.note.map { String($0.prefix(VoiceSessionLimits.maxWrittenNoteLength)) },
            savedAt: now(),
            foreign: foreign,
            smallLedgerID: ledger.id
        )
        do {
            try repository.apply([.insert(snapshot)])
        } catch {
            return (.failure(Self.errorCode(for: error)), nil)
        }
        var change = makeChange(
            kind: .created,
            snapshot: withStoredForeign(snapshot),
            inferredFields: input.inferredFields,
            inverse: .delete(snapshot.id),
            highlight: .added(id: snapshot.id, transactionDay: snapshot.transactionDay)
        )
        // 只有分类是 AI 按「其他」兜底的才提供新建：用户自己说了分类、或服务端已对上现有分类时不提示
        if input.inferredFields.contains(.category),
           let name = Self.suggestedCategoryName(input.suggestedCategoryName) {
            change.suggestedCategoryName = name
        }
        return (.created(id: snapshot.id.uuidString), change)
    }

    func update(_ input: VoiceUpdateTransactionInput) -> (VoiceToolOutput, VoiceEntryChange?) {
        let target: EditableTarget
        switch editableTarget(id: input.id) {
        case let .success(found): target = found
        case let .failure(code): return (.failure(code), nil)
        }
        let previous = target.snapshot
        var updated = previous
        let patch = input.patch
        if let type = patch.type {
            updated.entryType = BookkeepingEntryType(type)
        }
        if let categoryKey = patch.categoryId {
            updated.categoryKey = categoryKey
        }
        // 金额和币种一起算：只改金额时按记录现在的币种理解，外币记录沿用当初锁定的汇率
        switch resolvedAmountChange(
            previousAmount: previous.amount,
            previousForeign: previous.foreign,
            amountText: patch.amount,
            currency: patch.currency
        ) {
        case let .success(resolved):
            updated.amount = resolved.amount
            updated.foreign = resolved.foreign
            // 记着退款的改金额，说的是列表里那个数（退款之后的），退款照旧；换了币种退款就对不上了，不再保留
            if resolved.foreign?.currencyCode != previous.foreign?.currencyCode {
                updated.refundedAmount = nil
            }
        case let .failure(code):
            return (.failure(code), nil)
        }
        if let accountText = patch.accountId {
            guard let accountID = UUID(uuidString: accountText) else { return (.failure(.invalidInput), nil) }
            updated.accountID = accountID
        }
        if let date = patch.date {
            guard let transactionDay = Self.transactionDay(from: date) else { return (.failure(.invalidInput), nil) }
            updated.transactionDay = transactionDay
        }
        switch patch.note {
        case let .set(note): updated.note = String(note.prefix(VoiceSessionLimits.maxWrittenNoteLength))
        case .clear: updated.note = nil
        case nil: break
        }

        do {
            try repository.apply([.replace(updated)])
        } catch {
            return (.failure(Self.errorCode(for: error)), nil)
        }
        let change = makeChange(
            kind: .updated,
            snapshot: withStoredForeign(updated),
            inferredFields: [],
            inverse: .replace(previous),
            highlight: .updated(id: updated.id, transactionDay: updated.transactionDay, previous: target.row)
        )
        return (.succeeded, change)
    }

    func delete(_ input: VoiceDeleteTransactionInput) -> (VoiceToolOutput, VoiceEntryChange?) {
        let target: EditableTarget
        switch editableTarget(id: input.id) {
        case let .success(found): target = found
        case let .failure(code): return (.failure(code), nil)
        }
        do {
            try repository.apply([.delete(target.snapshot.id)])
        } catch {
            return (.failure(Self.errorCode(for: error)), nil)
        }
        let deletedRow = target.deletedRow
        let change = VoiceEntryChange(
            kind: .deleted,
            transactionID: target.snapshot.id,
            transactionDay: target.snapshot.transactionDay,
            row: deletedRow?.row,
            accountName: target.accountName,
            label: label(for: target.snapshot, catalog: target.catalog),
            formattedAmount: formattedAmount(target.snapshot.amount, foreign: target.snapshot.foreign),
            inferredFields: [],
            inverse: .insert(target.snapshot),
            highlight: deletedRow.map(VoiceEntryHighlight.deleted)
        )
        return (.succeeded, change)
    }

    /// 修改、删除前读取到的目标流水。
    private struct EditableTarget {
        /// 修改、删除前的完整快照。
        let snapshot: BookkeepingEntrySnapshot

        /// 修改前的首页行。
        let row: HomeOverviewRowPresentation?

        /// 删除前的首页残影快照。
        let deletedRow: HomeOverviewDeletedRow?

        /// 所属账户名称。
        let accountName: String?

        /// 读取时的分类目录。
        let catalog: BookkeepingCategoryCatalog
    }

    /// 读取要修改或删除的流水，并确认它可以编辑：必须是收支流水，且所属账户仍启用。
    private func editableTarget(id: String) -> Result<EditableTarget, VoiceToolErrorCode> {
        guard let transactionID = UUID(uuidString: id) else { return .failure(.notFound) }
        let context = container.makeManualSaveContext()
        guard let transaction = try? context.transaction(id: transactionID) else { return .failure(.notFound) }
        guard let snapshot = BookkeepingEntrySnapshot(transaction: transaction, ledgerCurrencyCode: currencyCode),
              let account = try? context.account(id: transaction.accountID),
              account.isActive
        else { return .failure(.notEditable) }
        let catalog = Self.catalog(in: context)
        return .success(EditableTarget(
            snapshot: snapshot,
            row: HomeOverviewPresentation.row(for: transaction, locale: locale, calendar: calendar, catalog: catalog),
            deletedRow: HomeOverviewPresentation.deletedRow(
                for: transaction, locale: locale, calendar: calendar, catalog: catalog
            ),
            accountName: displayName(of: account),
            catalog: catalog
        ))
    }

    /// 写入成功后重新读取流水，生成结果展示用的变更记录。
    ///
    /// - Parameters:
    ///   - kind: 变更类型。
    ///   - snapshot: 写入后的流水快照。
    ///   - inferredFields: 新增时由 AI 推断的字段。
    ///   - inverse: 撤销本次变更的反向操作。
    ///   - highlight: 首页提示。
    func makeChange(
        kind: VoiceEntryChange.Kind,
        snapshot: BookkeepingEntrySnapshot,
        inferredFields: [VoiceInferredField],
        inverse: BookkeepingEntryMutation,
        highlight: VoiceEntryHighlight
    ) -> VoiceEntryChange {
        let context = container.makeManualSaveContext()
        let catalog = Self.catalog(in: context)
        let transaction = try? context.transaction(id: snapshot.id)
        let row = transaction.flatMap {
            HomeOverviewPresentation.row(for: $0, locale: locale, calendar: calendar, catalog: catalog)
        }
        return VoiceEntryChange(
            kind: kind,
            transactionID: snapshot.id,
            transactionDay: snapshot.transactionDay,
            row: row,
            accountName: (try? context.account(id: snapshot.accountID)).map { displayName(of: $0) },
            label: label(for: snapshot, catalog: catalog),
            formattedAmount: formattedAmount(snapshot.amount, foreign: snapshot.foreign),
            inferredFields: inferredFields,
            inverse: inverse,
            highlight: highlight
        )
    }

    // MARK: - 建议的新分类

    /// 整理 AI 建议的分类名称：去掉首尾空白；为空或超过分类名称字数上限时为 `nil`，不提供新建。
    static func suggestedCategoryName(_ name: String?) -> String? {
        guard let cleaned = name.map(LocalCategoryRepository.cleanedName), !cleaned.isEmpty,
              cleaned.count <= LocalCategoryRepository.nameLengthLimit
        else { return nil }
        return cleaned
    }

    /// 找到或新建 AI 建议的分类：同方向已有同名分类（例如用户刚在分类管理里建了）时直接用它，
    /// 否则按名称从图标库挑一个图标新建，排在同方向列表末尾。
    ///
    /// - Parameters:
    ///   - name: 整理过的分类名称。
    ///   - transactionID: 要移过去的流水，新分类跟它同一收支方向。
    /// - Returns: 分类 key；流水找不到、名称不合法或保存失败时为 `nil`，数据不变。
    func suggestedCategoryKey(named name: String, for transactionID: UUID) -> String? {
        let context = container.makeManualSaveContext()
        guard let transaction = try? context.transaction(id: transactionID),
              let entry = BookkeepingEntrySnapshot(transaction: transaction, ledgerCurrencyCode: currencyCode)
        else { return nil }
        let direction = entry.entryType
        if let existing = LocalCategoryRepository.duplicateItem(
            named: name,
            direction: direction,
            excludingKey: nil,
            catalog: Self.catalog(in: context),
            locale: locale
        ) {
            return existing.key
        }
        return try? LocalCategoryRepository(container: container, beforeSave: beforeSave).create(
            name: name,
            symbolName: Self.suggestedCategorySymbol(for: name, locale: locale),
            direction: direction,
            locale: locale,
            now: now()
        )
    }

    /// 按分类名称从图标库挑图标：先找关键词里含这个名称的（「宠物」→ 爪印），
    /// 再找名称里含某个关键词的（「宠物用品」「Pets」也是爪印）；都没有时用通用的分类图标。
    static func suggestedCategorySymbol(for name: String, locale: Locale) -> String {
        if let matched = CategorySymbolLibrary.search(name, locale: locale).first?.symbols.first {
            return matched.name
        }
        let options: String.CompareOptions = [.caseInsensitive, .widthInsensitive, .diacriticInsensitive]
        let contained = CategorySymbolLibrary.allSymbols.first { symbol in
            symbol.keywords.contains { keyword in
                keyword.count >= 2 && name.range(of: keyword, options: options, locale: locale) != nil
            }
        }
        return contained?.name ?? suggestedCategoryFallbackSymbol
    }

    /// 图标库里找不到合适图标时新分类用的通用图标。
    static let suggestedCategoryFallbackSymbol = "square.grid.2x2"

    /// 结果提示里称呼一笔流水的文字：与列表主行一致，优先备注，没有时用分类名称。
    func label(for snapshot: BookkeepingEntrySnapshot, catalog: BookkeepingCategoryCatalog) -> String {
        BookkeepingEntryLines(
            note: snapshot.note,
            categoryTitle: catalog.resolvedItem(direction: snapshot.entryType, key: snapshot.categoryKey).title(locale: locale)
        ).title
    }

    /// 按账本币种本地化金额；负数（例如透支后的余额）带负号。
    func formattedAmount(_ amount: Decimal) -> String {
        amount.formattedCurrency(locale: locale, currencyCode: currencyCode)
    }

    /// 写入后库里实际的原币信息换进快照，结果卡片照它写金额。
    ///
    /// 记到外币账户上、又没说那种币时，仓库会把金额折成账户的币种存成原币（见 `ForeignAmount.fitted`），
    /// 卡片应该写「€2.56 → ¥20.00」而不是只写 ¥20.00。读不到时原样返回。
    /// - Parameter snapshot: 写入时用的快照。
    /// - Returns: 原币信息换成库里的值的快照。
    private func withStoredForeign(_ snapshot: BookkeepingEntrySnapshot) -> BookkeepingEntrySnapshot {
        guard let stored = try? container.makeManualSaveContext().transaction(id: snapshot.id) else { return snapshot }
        var shown = snapshot
        shown.foreign = stored.foreignAmount
        return shown
    }
}
