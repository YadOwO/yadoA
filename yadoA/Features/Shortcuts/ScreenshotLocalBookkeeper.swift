import Foundation
import SwiftData

/// 本机识别记一笔的结果。
enum ScreenshotLocalResult: Equatable {
    /// 记上了；附带这笔的变更，用来生成提示和「查看」，以及从截图里读出的内容，接着问用户时要用付款方式和商家。
    case recorded(VoiceEntryChange, receipt: ScreenshotReceipt)

    /// 截图里没认出付款信息（不是付款页、付款没成功、找不到金额）。
    case unrecognized

    /// 认出来了，但对不上记到哪个账户：付款方式对不上、没设默认账户、能记的账户又不止一个。
    /// 附带截图里的付款方式，页面上没写时为 nil。
    case noAccount(paymentMethod: String?)

    /// 账本不是人民币，而本机还没有人民币汇率（例如离线、还没打开过需要汇率的页面），页面上的金额换算不了。
    case exchangeRateUnavailable

    /// 写进账本失败（例如保存出错、账本打不开）。
    case failed
}

/// 本机识别：把截图里读出的一笔记进账本，不联网、不扣点。
///
/// 写入走 AI 记账同一个执行器（`VoiceToolExecutor.create`），余额联动、外币换算、校验都和 AI 记的一样；
/// 页面上的金额按人民币理解，账本不是人民币时按本机汇率换算。
/// 分类的顺序：以前记过同一个商家的，用最近那笔的分类（用户改过分类，下次就跟着改）→ 页面上写的分类（支付宝「账单分类」）
/// → 退款 → 关键词 → 转账、红包归人情 → 其他。
/// 收支没看准、分类落到「其他」、账户没对准的照样记上，在变更的 `inferredFields` 里标出来，由调用方接着问用户。
/// 用户给付款方式选过的账户、亲自选过「其他」的商家记在 `ScreenshotAnswerMemory`，下次照着记、不再标出来。
enum ScreenshotLocalBookkeeper {
    /// 记一笔。
    ///
    /// - Parameters:
    ///   - lines: 截图的文字识别结果。
    ///   - typedAmount: 没认出来、由用户自己填的金额，按账本币种；为 nil 时从页面上读。
    ///   - accountID: 用户选的账户；为 nil 时按付款方式对。
    ///   - memory: 以前问过用户的答案；记上后把这次的账户也存进去。
    ///   - container: 账本容器。
    ///   - locale: 文案语言。
    ///   - calendar: 没读到付款时间时按它取今天。
    ///   - now: 保存时间。
    /// - Returns: 这次的结果。
    static func record(
        lines: [ScreenshotTextLine],
        typedAmount: Decimal? = nil,
        accountID: UUID? = nil,
        memory: ScreenshotAnswerMemory,
        container: ModelContainer,
        locale: Locale,
        calendar: Calendar = .current,
        now: Date = .now
    ) -> ScreenshotLocalResult {
        let recognized = typedAmount.map { ScreenshotReceiptParser.receipt(from: lines, typedAmount: $0) }
            ?? ScreenshotReceiptParser.parse(lines)
        guard let receipt = recognized else { return .unrecognized }
        let context = container.makeManualSaveContext()
        let currencyCode = BookkeepingCurrency.currentOrFallback(in: context)

        let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
        let preference = try? context.canonicalBookkeepingPreference()
        let rememberedID = receipt.paymentMethod.flatMap { method in
            memory.accountID(for: method) { (try? context.transaction(id: $0))?.accountID }
        }
        let matched = accountID.map { (id: $0, isMatched: true) } ?? ScreenshotAccountMatcher.match(
            paymentMethod: receipt.paymentMethod,
            candidates: candidates(from: accounts, currencyCode: currencyCode, locale: locale),
            rememberedID: rememberedID,
            defaultID: BookkeepingPreference.resolvedAccountID(preference: preference, accounts: accounts)
        )
        guard let account = matched else { return .noAccount(paymentMethod: receipt.paymentMethod) }

        let direction: BookkeepingEntryType = receipt.direction == .income ? .income : .expense
        let catalog = VoiceToolExecutor.catalog(in: context)
        let category = categoryKey(for: receipt, direction: direction, catalog: catalog, memory: memory, context: context)
        var inferredFields: [VoiceInferredField] = []
        if !account.isMatched { inferredFields.append(.account) }
        if receipt.isDirectionUncertain { inferredFields.append(.type) }
        if category.isFallback { inferredFields.append(.category) }

        var input = VoiceCreateTransactionInput(
            type: VoiceEntryType(direction),
            amount: NSDecimalNumber(decimal: receipt.amount).stringValue,
            accountId: account.id.uuidString,
            categoryId: category.key,
            date: VoiceToolExecutor.dateString(from: receipt.transactionDay ?? TransactionDay.encode(now, calendar: calendar)),
            note: receipt.merchant,
            inferredFields: inferredFields
        )
        // 微信、支付宝页面上的金额是人民币；账本不是人民币时交给执行器按汇率换算。用户自己填的已经是账本币种
        if typedAmount == nil, currencyCode != "CNY" { input.currency = "CNY" }

        let executor = VoiceToolExecutor(
            container: container,
            locale: locale,
            calendar: calendar,
            currencyCode: currencyCode,
            now: { now }
        )
        let (output, change) = executor.create(input)
        if let change {
            if let method = receipt.paymentMethod {
                memory.rememberAccount(
                    account.id, for: method, transactionID: change.transactionID, isConfirmed: account.isMatched
                )
            }
            return .recorded(change, receipt: receipt)
        }
        // 缺汇率不是账本打不开：单独返回，让调用方引导用户打开 App 手动记
        if output == .failure(.exchangeRateUnavailable) { return .exchangeRateUnavailable }
        return .failed
    }

    /// 能记进去的账户，给用户选；顺序和账户创建的先后一致。
    ///
    /// - Parameters:
    ///   - container: 账本容器。
    ///   - locale: 账户名称的语言。
    /// - Returns: 启用、币种和账本一致的账户，不含「不关联账户」。
    static func accountCandidates(in container: ModelContainer, locale: Locale) -> [ScreenshotAccountCandidate] {
        let context = container.makeManualSaveContext()
        // 读账户名称、币种时 context 要一直在
        return withExtendedLifetime(context) {
            candidates(
                from: (try? context.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\.createdAt)]))) ?? [],
                currencyCode: BookkeepingCurrency.currentOrFallback(in: context),
                locale: locale
            )
        }
    }

    /// 从全部账户里挑出能记进去的。
    private static func candidates(
        from accounts: [Account],
        currencyCode: String,
        locale: Locale
    ) -> [ScreenshotAccountCandidate] {
        let names = Account.displayNames(for: accounts, locale: locale)
        return accounts
            .filter { !$0.isUnlinked && $0.acceptsBookkeepingEntries(ledgerCurrencyCode: currencyCode) }
            .map { account in
                ScreenshotAccountCandidate(
                    id: account.id,
                    name: names[account.id] ?? account.name,
                    templateID: account.templateID,
                    lastFourDigits: account.lastFourDigits
                )
            }
    }

    /// 选分类。
    ///
    /// 同一个商家上次记在「其他」的，这次还是「其他」；上次是用户亲自选的就算选准了，否则让用户再选一次。
    ///
    /// - Returns: 分类 key，以及是不是什么都对不上、按「其他」兜底的。
    static func categoryKey(
        for receipt: ScreenshotReceipt,
        direction: BookkeepingEntryType,
        catalog: BookkeepingCategoryCatalog,
        memory: ScreenshotAnswerMemory,
        context: ModelContext
    ) -> (key: String, isFallback: Bool) {
        func usable(_ key: String?) -> String? {
            guard let key, catalog.item(direction: direction, key: key) != nil else { return nil }
            return key
        }
        if let merchant = receipt.merchant, let key = usable(historyCategoryKey(note: merchant, direction: direction, in: context)) {
            guard key == BookkeepingCategoryKey.other else { return (key, false) }
            return (key, !memory.isOtherChosen(for: merchant, isIncome: direction == .income))
        }
        if let platform = receipt.platformCategory {
            let kind: BillImportKind = direction == .income ? .income : .expense
            let mapped = BillImportBuiltInFormat.alipayCategoryMap.first { $0.source == platform && $0.kind == kind }
            if let key = usable(mapped?.target), key != BookkeepingCategoryKey.other { return (key, false) }
        }
        if direction == .income, receipt.isRefund, let key = usable(IncomeCategory.refund.rawValue) {
            return (key, false)
        }
        let texts = [receipt.merchant, receipt.item, receipt.fullName].compactMap { $0 }
        if let key = usable(ScreenshotCategoryKeywords.key(for: texts, isIncome: direction == .income)) {
            return (key, false)
        }
        if receipt.isTransfer {
            let transferKey = direction == .income ? IncomeCategory.gifts.rawValue : ExpenseCategory.socialGifts.rawValue
            if let key = usable(transferKey) { return (key, false) }
        }
        return (BookkeepingCategoryKey.other, true)
    }

    /// 以前记过同一个商家（备注一样）、同一收支方向的最近那笔的分类；没有时为 nil。
    static func historyCategoryKey(note: String, direction: BookkeepingEntryType, in context: ModelContext) -> String? {
        let target: String? = note
        let typeRawValue = direction == .income
            ? AccountTransactionType.income.rawValue
            : AccountTransactionType.expense.rawValue
        var descriptor = FetchDescriptor<AccountTransaction>(
            predicate: #Predicate { $0.note == target && $0.typeRawValue == typeRawValue },
            sortBy: [SortDescriptor(\.savedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first?.categoryRawValue
    }
}
