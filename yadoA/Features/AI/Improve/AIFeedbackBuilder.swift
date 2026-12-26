import Foundation
import SwiftData

/// 赞踩要交什么：把一轮的材料遮好记下来，再对照账本现在的样子算出该交的那一份。只算，不联网、不存文件。
enum AIFeedbackBuilder {
    /// 把一轮的材料遮好，记成本机的一条。
    ///
    /// - Parameters:
    ///   - material: 这一轮的材料。
    ///   - owner: 属于哪个账号。
    ///   - isImproveEnabled: 「帮忙改进 AI」现在是不是开着。
    ///   - locale: 界面语言。
    ///   - transactions: 刚记上的流水，按 ID 取。
    /// - Returns: 本机的一条；句子已经遮过，带图片的没有句子。
    static func record(
        from material: AIFeedbackMaterial,
        owner: String,
        isImproveEnabled: Bool,
        locale: Locale,
        transactions: [UUID: AccountTransaction]
    ) -> AIFeedbackRecord {
        let request = material.request
        let masker = AIFeedbackMasker(options: request.accounts, locale: locale)
        let tracked = material.created.compactMap { created -> AIFeedbackRecord.TrackedEntry? in
            guard let transaction = transactions[created.transactionID],
                  let entry = entry(from: transaction, aliases: masker.aliases, masker: masker)
            else { return nil }
            return .init(
                transactionID: created.transactionID,
                baseline: entry,
                suggestedCategoryName: created.input.suggestedCategoryName
            )
        }
        let categories = request.categories.map { AIFeedbackSample.Category(id: $0.id, name: $0.name, type: $0.type) }
        let sample: AIFeedbackSample? = material.hasImages || material.text.isEmpty ? nil : AIFeedbackSample(
            scene: .init(
                locale: request.locale,
                currency: request.currency,
                today: String(request.now.prefix(10)),
                capabilities: request.capabilities.map(\.rawValue),
                accounts: masker.accounts,
                defaultAccountId: request.defaultAccountId.flatMap { masker.aliases[$0] },
                categories: categories.filter { isBuiltIn(categoryID: $0.id) },
                previousText: material.previousText.map { clipped(masker.mask($0), to: VoiceSessionLimits.maxUserTextLength) },
                question: material.question.map { clipped(masker.maskReply($0), to: VoiceSessionLimits.maxAssistantTextLength) },
                text: clipped(masker.mask(material.text), to: VoiceSessionLimits.maxUserTextLength)
            ),
            reply: material.reply.map { clipped(masker.maskReply($0), to: VoiceSessionLimits.maxAssistantTextLength) },
            entries: tracked.map(\.baseline),
            corrected: nil
        )
        return AIFeedbackRecord(
            turnID: material.turnID,
            feedbackID: UUID(),
            owner: owner,
            createdAt: material.createdAt,
            isImproveEnabled: isImproveEnabled,
            inputSource: material.source,
            tier: material.tier.rawValue,
            locale: request.locale,
            sample: sample,
            accountAliases: masker.aliases,
            replacements: masker.replacements,
            customCategories: categories.filter { !isBuiltIn(categoryID: $0.id) },
            tracked: tracked
        )
    }

    /// 这一条现在该交什么。
    ///
    /// - Parameters:
    ///   - record: 本机的一条。
    ///   - current: 账本里现在还在的流水，已换成和 `baseline` 同样的写法，见 `currentEntries(of:in:)`。
    /// - Returns: 该交的一份；没点赞踩、也没有自己改过时为 nil。
    static func submission(
        for record: AIFeedbackRecord,
        current: [UUID: AIFeedbackSample.Entry]
    ) -> AIFeedbackSubmission? {
        let change = record.isImproveEnabled ? change(of: record, current: current) : nil
        guard record.rating != nil || change != nil else { return nil }
        // 只收出错的：点赞、又没自己改过的不带句子；没打开开关的，点踩时答应附上才带
        let isWrong = change != nil || record.rating == .down
        let isAllowed = record.isImproveEnabled || (record.isSampleAttached && record.rating == .down)
        var sample = isWrong && isAllowed ? record.sample : nil
        sample?.corrected = change?.corrected
        if let filled = sample {
            sample?.scene.categories += usedCustomCategories(in: filled, of: record)
        }
        return AIFeedbackSubmission(
            id: record.feedbackID,
            rating: record.rating,
            reasons: record.rating == .down ? record.reasons : [],
            correction: change?.correction,
            changedFields: change?.fields ?? [],
            inputSource: record.inputSource,
            tier: record.tier,
            locale: record.locale,
            sample: sample
        )
    }

    /// 把账本里现在的流水换成和 `baseline` 同样的写法；删掉了的不在里面。
    ///
    /// - Parameters:
    ///   - record: 本机的一条。
    ///   - transactions: 账本里还在的流水。
    static func currentEntries(
        of record: AIFeedbackRecord,
        in transactions: [UUID: AccountTransaction]
    ) -> [UUID: AIFeedbackSample.Entry] {
        let masker = AIFeedbackMasker(replacements: record.replacements)
        var entries: [UUID: AIFeedbackSample.Entry] = [:]
        for tracked in record.tracked {
            guard let transaction = transactions[tracked.transactionID] else { continue }
            entries[tracked.transactionID] = entry(from: transaction, aliases: record.accountAliases, masker: masker)
        }
        return entries
    }

    // MARK: - 私有方法

    /// 用户自己动的手。
    private struct Change {
        /// 改了、撤销了还是删了。
        let correction: AIFeedbackCorrection

        /// 改了哪几项。
        var fields: [AIFeedbackChangedField] = []

        /// 改完的样子，和 AI 记的一一对应；撤销、全删时为 nil。
        var corrected: [AIFeedbackSample.Entry?]?
    }

    /// 对照 AI 记完时的样子，看用户动了什么；没动过为 nil。
    private static func change(
        of record: AIFeedbackRecord,
        current: [UUID: AIFeedbackSample.Entry]
    ) -> Change? {
        if record.isUndone { return Change(correction: .undone) }
        guard !record.tracked.isEmpty else { return nil }
        let isAllDeleted = record.tracked.allSatisfy { current[$0.transactionID] == nil }
        if isAllDeleted { return Change(correction: .deleted) }
        var fields: Set<AIFeedbackChangedField> = []
        var hasDeleted = false
        let corrected = record.tracked.map { tracked -> AIFeedbackSample.Entry? in
            guard var now = current[tracked.transactionID] else {
                hasDeleted = true
                return nil
            }
            let before = tracked.baseline
            // 挪到了之后才建的账户、分类：AI 当时不可能知道，不算它错
            if now.accountId == nil { now.accountId = before.accountId }
            if !isBuiltIn(categoryID: now.categoryId) {
                let custom = record.customCategories.first { $0.id == now.categoryId }
                // 按 AI 的建议挪到同名分类，也不算它错
                if custom == nil || custom?.name == tracked.suggestedCategoryName { now.categoryId = before.categoryId }
            }
            fields.formUnion(changedFields(from: before, to: now))
            return now
        }
        guard !fields.isEmpty || hasDeleted else { return nil }
        return Change(
            correction: .edited,
            fields: AIFeedbackChangedField.allCases.filter(fields.contains),
            corrected: corrected
        )
    }

    /// 一笔改了哪几项。
    private static func changedFields(
        from before: AIFeedbackSample.Entry,
        to now: AIFeedbackSample.Entry
    ) -> [AIFeedbackChangedField] {
        var fields: [AIFeedbackChangedField] = []
        if Decimal(string: before.amount) != Decimal(string: now.amount) || before.currency != now.currency {
            fields.append(.amount)
        }
        if before.type != now.type { fields.append(.direction) }
        // 收支换了方向，分类一定跟着换，不另算一项
        if before.type == now.type, before.categoryId != now.categoryId { fields.append(.category) }
        if before.accountId != now.accountId { fields.append(.account) }
        if before.date != now.date { fields.append(.date) }
        if isNoteCorrected(from: before.note, to: now.note) { fields.append(.note) }
        return fields
    }

    /// 备注是改对了还是只写得更细：原来没有、或在原来的基础上补几个字，不算 AI 记错。
    private static func isNoteCorrected(from before: String?, to now: String?) -> Bool {
        guard let before, before != now else { return false }
        guard let now else { return true }
        return !now.contains(before)
    }

    /// 这几笔用到的自定义分类；没用到的不带，用户建了哪些分类也是他自己的事。
    private static func usedCustomCategories(
        in sample: AIFeedbackSample,
        of record: AIFeedbackRecord
    ) -> [AIFeedbackSample.Category] {
        let entries = sample.entries + (sample.corrected ?? []).compactMap { $0 }
        let used = Set(entries.map(\.categoryId))
        return record.customCategories.filter { used.contains($0.id) }
    }

    /// 截到服务端契约的长度；换过账户名后可能比原文长一点。
    private static func clipped(_ text: String, to length: Int) -> String {
        String(text.prefix(length))
    }

    /// 是不是 App 自带的分类。
    private static func isBuiltIn(categoryID: String) -> Bool {
        ExpenseCategory(rawValue: categoryID) != nil || IncomeCategory(rawValue: categoryID) != nil
    }

    /// 一笔流水换成交出去的写法；不是收支的（转账、余额调整）为 nil。
    private static func entry(
        from transaction: AccountTransaction,
        aliases: [String: String],
        masker: AIFeedbackMasker
    ) -> AIFeedbackSample.Entry? {
        let type: VoiceEntryType
        switch transaction.transactionType {
        case .expense: type = .expense
        case .income: type = .income
        case .transfer, .balanceAdjustment, nil: return nil
        }
        let foreign = transaction.foreignAmount
        guard let categoryId = transaction.categoryRawValue, let amount = foreign?.amount ?? transaction.amount else { return nil }
        return AIFeedbackSample.Entry(
            type: type,
            amount: VoiceSessionContext.balanceString(amount),
            currency: foreign?.currencyCode,
            categoryId: categoryId,
            accountId: aliases[transaction.accountID.uuidString],
            date: VoiceToolExecutor.dateString(from: transaction.transactionDay),
            note: transaction.note.map { clipped(masker.mask($0), to: VoiceSessionLimits.maxResultNoteLength) }
        )
    }
}
