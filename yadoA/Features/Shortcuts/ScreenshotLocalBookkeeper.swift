import Foundation
import SwiftData

/// 本机识别记一笔的结果。
enum ScreenshotLocalResult: Equatable {
    /// 记上了；附带这笔的变更，用来生成提示和「查看」，以及从截图里读出的内容，接着问用户时要用付款方式和商家。
    ///
    /// `pending`：账本里还没有那张卡、那个钱包，或只剩现金可记，这笔先记在「不关联账户」，要接着问用户；不用问时为 nil。
    case recorded(VoiceEntryChange, receipt: ScreenshotReceipt, pending: ScreenshotPendingAccount?)

    /// 截图里没认出付款信息（不是付款页、付款没成功、找不到金额）。
    case unrecognized

    /// 认出来了，但对不上记到哪个账户：付款方式对不上、没设默认账户、能记的账户又不止一个。
    /// 附带截图里的付款方式，页面上没写时为 nil。
    case noAccount(paymentMethod: String?)

    /// 账本不是人民币，而本机还没有人民币汇率（例如离线、还没打开过需要汇率的页面），页面上的金额换算不了。
    case exchangeRateUnavailable

    /// 写进账本失败（例如保存出错、账本打不开）。
    case failed

    /// 只有样样有依据才记（`onlyIfCertain`）时，有一项拿不准，没有记；附带是哪一项，和已经认准的几项。
    /// 页面没读懂时 `known` 为 nil，读出的都不作数。
    case uncertain(ScreenshotLocalDoubt, known: ScreenshotKnownFields?)
}

/// 本机识别：把截图里读出的一笔记进账本，不联网、不扣点。
///
/// 写入走 AI 记账同一个执行器（`VoiceToolExecutor.create`），余额联动、外币换算、校验都和 AI 记的一样；
/// 页面上的金额按人民币理解，账本不是人民币时按本机汇率换算。
/// 分类的顺序：用户亲手给这个商家定过的（`BookkeepingHabitStore`，包括「其他」）→ 店名、商品里写着的自建分类名 →
/// 页面上写的分类（支付宝「账单分类」，「日用百货」这种太笼统的排到关键词后面，能问 AI 时不算准）→ 退款 → 关键词 → 转账、红包归人情（能问 AI 时不算准）→ 平台最常花在哪（「美团」归餐饮，算猜的）→ 其他。不看以前的流水：那里面分不出哪些是用户定的、哪些是猜的。
/// 记到哪个账户见 `ScreenshotAccountDecision`：账本里还没有截图里的那张卡或钱包，或只剩现金可记时，先记到「不关联账户」，不从别的账户里扣。
/// 收支没看准、分类落到「其他」、账户没对准的照样记上，在变更的 `inferredFields` 里标出来，由调用方接着问用户。
enum ScreenshotLocalBookkeeper {
    /// 记一笔。
    ///
    /// - Parameters:
    ///   - lines: 截图的文字识别结果。
    ///   - typedAmount: 没认出来、由用户自己填的金额，按账本币种；为 nil 时从页面上读。
    ///   - accountID: 用户选的账户；为 nil 时按付款方式对。
    ///   - wallet: 看颜色认出的钱包；页面没写付款方式时记到它的账户，仍算猜的（付的可能是里面绑的卡）。
    ///   - onlyIfCertain: 是不是样样有依据才记；为 true 时有一项拿不准就不记，返回 `uncertain`。
    ///   - ledger: 记到哪本；那本已经不在时记到日常。
    ///   - habits: 「记住的习惯」；用户选了账户时记住这种付款方式，没选的记着是怎么定的，以后改了就跟着学。
    ///   - container: 账本容器。
    ///   - locale: 文案语言。
    ///   - calendar: 没读到付款时间时按它取今天。
    ///   - now: 保存时间。
    /// - Returns: 这次的结果。
    static func record(
        lines: [ScreenshotTextLine],
        typedAmount: Decimal? = nil,
        accountID: UUID? = nil,
        wallet: ScreenshotWallet? = nil,
        onlyIfCertain: Bool = false,
        ledger: VoiceLedgerTarget = .daily,
        habits: BookkeepingHabitStore,
        container: ModelContainer,
        locale: Locale,
        calendar: Calendar = .current,
        now: Date = .now
    ) -> ScreenshotLocalResult {
        let recognized = typedAmount.map { ScreenshotReceiptParser.receipt(from: lines, typedAmount: $0) }
            ?? ScreenshotReceiptParser.parse(lines)
        guard let receipt = recognized else { return onlyIfCertain ? .uncertain(.notPaymentPage, known: nil) : .unrecognized }
        if onlyIfCertain, let doubt = ScreenshotReceiptParser.pageDoubt(about: receipt, in: lines) {
            return .uncertain(doubt, known: nil)
        }
        let context = container.makeManualSaveContext()
        let currencyCode = BookkeepingCurrency.currentOrFallback(in: context)

        let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
        let preference = try? context.canonicalBookkeepingPreference()
        let direction: BookkeepingEntryType = receipt.direction == .income ? .income : .expense
        let accountCandidates = candidates(from: accounts, currencyCode: currencyCode, locale: locale)
        let account = accountID.map {
            ScreenshotAccountDecision(accountID: $0, method: receipt.paymentMethod, wallet: wallet)
        } ?? .decide(
            paymentMethod: receipt.paymentMethod,
            wallet: wallet,
            merchant: receipt.merchant,
            isIncome: direction == .income,
            in: accountCandidates,
            habits: habits,
            defaultID: BookkeepingPreference.resolvedAccountID(preference: preference, accounts: accounts),
            canAddAccount: currencyCode == "CNY"
        )
        let catalog = VoiceToolExecutor.catalog(in: context)
        let isToPerson = Self.isToPerson(receipt, catalog: catalog)
        if isToPerson { habits.markPerson(receipt.merchant) }
        let category = categoryKey(for: receipt, direction: direction, catalog: catalog, habits: habits)
        if onlyIfCertain {
            let hasCategoryEvidence = !category.isUnsure && !receipt.isDirectionUncertain
            let doubt: ScreenshotLocalDoubt? = if receipt.isDirectionUncertain {
                .direction
            } else if !account.hasEvidence {
                .account
            } else if !hasCategoryEvidence {
                .category
            } else if receipt.merchant == nil {
                .merchant
            } else {
                nil
            }
            if let doubt {
                // 页面上是人民币；账本是别的币种时要折算，整张交给 AI，免得两边算的不一样
                guard currencyCode == "CNY" else { return .uncertain(doubt, known: nil) }
                return .uncertain(doubt, known: ScreenshotKnownFields(
                    amount: receipt.amount,
                    type: receipt.isDirectionUncertain ? nil : VoiceEntryType(direction),
                    account: account.hasEvidence ? account : nil,
                    // 反正要交给 AI 了，按平台猜的让它再看一眼
                    categoryKey: hasCategoryEvidence && !category.isGuess ? category.key : nil,
                    merchant: receipt.merchant,
                    // 没对上账户的可能是认错了字（「余额」认成「天额」），不算认准
                    paymentMethod: !account.isGuessed || account.pending != nil ? receipt.paymentMethod : nil,
                    date: receipt.transactionDay.map { VoiceToolExecutor.dateString(from: $0) },
                    isToPerson: isToPerson
                ))
            }
        }
        guard let targetID = account.accountID else { return .noAccount(paymentMethod: receipt.paymentMethod) }
        var inferredFields: [VoiceInferredField] = []
        if account.isGuessed { inferredFields.append(.account) }
        if receipt.isDirectionUncertain { inferredFields.append(.type) }
        if category.isGuess { inferredFields.append(.category) }

        var input = VoiceCreateTransactionInput(
            type: VoiceEntryType(direction),
            amount: NSDecimalNumber(decimal: receipt.amount).stringValue,
            accountId: targetID.uuidString,
            categoryId: category.key,
            date: VoiceToolExecutor.dateString(from: receipt.transactionDay ?? TransactionDay.encode(now, calendar: calendar)),
            note: receipt.merchant,
            inferredFields: inferredFields
        )
        // 微信、支付宝页面上的金额是人民币；账本不是人民币时交给执行器按汇率换算。用户自己填的已经是账本币种
        if typedAmount == nil, currencyCode != "CNY" { input.currency = "CNY" }

        var executor = VoiceToolExecutor(
            container: container,
            locale: locale,
            calendar: calendar,
            currencyCode: currencyCode,
            now: { now }
        )
        executor.ledger = ledger
        let (output, change) = executor.create(input)
        if let change {
            let categoryHabit = category.habitID.map {
                BookkeepingHabitTrace.Applied(habitID: $0, value: category.key)
            }
            habits.track(
                account.trace(categoryHabit: categoryHabit, isToPerson: isToPerson), transactionID: change.transactionID
            )
            if let accountID {
                learnAskedAccount(
                    accountID, method: receipt.paymentMethod,
                    entry: BookkeepingHabitEntry(
                        transactionID: change.transactionID, note: receipt.merchant, isIncome: direction == .income,
                        categoryKey: category.key, accountID: accountID
                    ),
                    habits: habits, at: now
                )
            }
            return .recorded(change, receipt: receipt, pending: account.pending)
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

    /// 用户在弹窗里给一笔选了账户，记住它。
    ///
    /// 知道是哪种付款方式的，弹窗写明「选一次，以后都这样记」，一次就记住；不知道的只能记在这个商家名下，要连着两次选同一个。
    ///
    /// - Parameters:
    ///   - accountID: 选的账户。
    ///   - method: 是哪种付款方式；页面没写、也认不出是哪个钱包时为 nil。
    ///   - entry: 选好之后的这笔。
    ///   - habits: 「记住的习惯」。
    ///   - date: 选的时刻。
    static func learnAskedAccount(
        _ accountID: UUID,
        method: String?,
        entry: BookkeepingHabitEntry,
        habits: BookkeepingHabitStore,
        at date: Date = .now
    ) {
        if let method {
            habits.learnAskedPaymentMethod(method, accountID: accountID, transactionID: entry.transactionID, at: date)
        } else {
            habits.learnAccount(of: entry, source: .asked, at: date)
        }
    }

    /// 从全部账户里挑出能记进去的。
    static func candidates(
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
                    lastFourDigits: account.lastFourDigits,
                    createdAt: account.createdAt,
                    isCash: account.accountType == .cash
                )
            }
    }

    /// 选好的分类。
    struct CategoryChoice: Equatable {
        /// 分类 key。
        var key: String

        /// 是不是猜的：按平台、太笼统的页面分类猜的，或兜底的。
        var isGuess = false

        /// 是不是说不准、有 AI 时该问 AI 的：只有太笼统的页面分类、只看得出是转账，或什么都对不上、按「其他」兜底的。
        var isUnsure = false

        /// 照的是哪条习惯；不是照习惯的为 nil。
        var habitID: UUID?
    }

    /// 选分类。
    ///
    /// 用户给这个商家来回换过分类的（什么都卖的商家），商家名说明不了买了什么：只看页面上写的分类和商品，看不出就问。
    static func categoryKey(
        for receipt: ScreenshotReceipt,
        direction: BookkeepingEntryType,
        catalog: BookkeepingCategoryCatalog,
        habits: BookkeepingHabitStore
    ) -> CategoryChoice {
        func usable(_ key: String?) -> String? {
            guard let key, let item = catalog.item(direction: direction, key: key), !item.isDeleted else { return nil }
            return key
        }
        let habit = habits.habit(forMerchant: receipt.merchant, isIncome: direction == .income)
        if let habit, let key = usable(habit.categoryKey) { return CategoryChoice(key: key, habitID: habit.id) }
        let isVarying = habit?.isCategoryVarying == true
        let texts = isVarying ? [receipt.item] : [receipt.merchant, receipt.item, receipt.fullName]
        if let key = customCategoryKey(in: texts.compactMap { $0 }, direction: direction, catalog: catalog) {
            return CategoryChoice(key: key)
        }
        let guesses = ScreenshotCategoryKeywords.guesses(for: receipt, isVarying: isVarying)
        if let guess = guesses.first(where: { usable($0.key) != nil }) {
            return CategoryChoice(key: guess.key, isGuess: guess.isPlatformOnly || guess.isVague, isUnsure: guess.isUnsure)
        }
        return CategoryChoice(key: BookkeepingCategoryKey.other, isGuess: true, isUnsure: true)
    }

    /// 店名、商品里写着的自建分类：建了「早餐」分类的，「早餐店」归它，比预置分类的关键词优先。
    ///
    /// 名字至少两个字，对得上几个时取名字最长的；已删除的不用。
    static func customCategoryKey(
        in texts: [String],
        direction: BookkeepingEntryType,
        catalog: BookkeepingCategoryCatalog
    ) -> String? {
        catalog.items(for: direction)
            .compactMap { item in item.customName.map { (key: item.key, name: $0.trimmingCharacters(in: .whitespaces)) } }
            .filter { item in item.name.count >= 2 && texts.contains { contains($0, name: item.name) } }
            .max { $0.name.count < $1.name.count }?
            .key
    }

    /// 一段字里有没有这个名字；英文名要整个词对上，「Pet」不算出现在「Petrol」里。
    private static func contains(_ text: String, name: String) -> Bool {
        func isLatin(_ character: Character?) -> Bool { character.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false }
        guard let range = text.range(of: name, options: .caseInsensitive) else { return false }
        let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
        let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
        return !(isLatin(name.first) && isLatin(before)) && !(isLatin(name.last) && isLatin(after))
    }

    /// 是不是转给个人：只看得出是转账，对方名字对不上关键词，也对不上自建分类。
    static func isToPerson(_ receipt: ScreenshotReceipt, catalog: BookkeepingCategoryCatalog) -> Bool {
        ScreenshotCategoryKeywords.isToPerson(receipt) && customCategoryKey(
            in: [receipt.merchant, receipt.fullName].compactMap { $0 }, direction: .expense, catalog: catalog
        ) == nil
    }
}
