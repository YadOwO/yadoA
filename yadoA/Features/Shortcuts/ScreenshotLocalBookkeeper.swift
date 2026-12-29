import Foundation
import SwiftData

/// 本机识别记一笔的结果。
enum ScreenshotLocalResult: Equatable {
    /// 记上了；附带这笔的变更，用来生成提示和「查看」，以及从截图里读出的内容，接着问用户时要用付款方式和商家。
    ///
    /// `newAccount`：账本里还没有的那张卡或钱包，这笔先记在「不关联账户」，要接着问用户；没有时为 nil。
    case recorded(VoiceEntryChange, receipt: ScreenshotReceipt, newAccount: ScreenshotNewAccount?)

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
/// 分类的顺序：用户亲手给这个商家定过的（`BookkeepingHabitStore`，包括「其他」）→ 页面上写的分类（支付宝「账单分类」）
/// → 退款 → 关键词 → 转账、红包归人情 → 平台最常花在哪（「美团」归餐饮，算猜的）→ 其他。不看以前的流水：那里面分不出哪些是用户定的、哪些是猜的。
/// 账本里还没有截图里的那张卡或钱包时，先记到「不关联账户」，不从别的账户里扣（`ScreenshotNewAccount`）。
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
    ///   - habits: 「记住的习惯」；用户选了账户时记住这种付款方式，没选的盯着，以后改了账户就跟着学。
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
        // 没写付款方式时，先看这个商家习惯用哪个账户，再看是哪个钱包的页面，最后退回默认账户；都算猜的
        let merchantID = receipt.paymentMethod == nil
            ? habits.habit(forMerchant: receipt.merchant, isIncome: direction == .income)?.accountID
                .flatMap { id in accountCandidates.contains { $0.id == id } ? id : nil }
            : nil
        let walletID = receipt.paymentMethod == nil ? walletAccountID(wallet, in: accountCandidates) : nil
        // 用户给这种付款方式定过的；页面没写付款方式时看给这个钱包定过的，但商家有自己的习惯账户时听商家的
        let rememberedID = (receipt.paymentMethod ?? (merchantID == nil ? wallet?.methodName : nil))
            .flatMap { habits.accountID(forPaymentMethod: $0) }
        let matched = accountID.map { (id: $0, isMatched: true) } ?? ScreenshotAccountMatcher.match(
            paymentMethod: receipt.paymentMethod,
            candidates: accountCandidates,
            rememberedID: rememberedID,
            defaultID: merchantID ?? walletID ?? BookkeepingPreference.resolvedAccountID(preference: preference, accounts: accounts)
        )
        // 账本里还没有这张卡、这个钱包：记到别的账户会扣错钱，先不关联账户。页面上是人民币，别的币种的账本不建
        let missingAccount = accountID == nil && merchantID == nil && matched?.isMatched != true && currencyCode == "CNY"
            ? ScreenshotNewAccount.detect(paymentMethod: receipt.paymentMethod, wallet: wallet, in: accountCandidates)
            : nil
        // 用户选过「不关联账户」的照着记，不再问
        let isUnlinkedChosen = missingAccount != nil && rememberedID == Account.unlinkedID
        let target: (id: UUID, isMatched: Bool)? = missingAccount == nil
            ? matched
            : (id: Account.unlinkedID, isMatched: isUnlinkedChosen)
        let newAccount = isUnlinkedChosen ? nil : missingAccount
        let catalog = VoiceToolExecutor.catalog(in: context)
        let category = categoryKey(for: receipt, direction: direction, catalog: catalog, habits: habits)
        if onlyIfCertain {
            // 只剩默认账户可用的算没把握；只有一个账户时没得选
            let hasAccountEvidence = target?.isMatched == true || newAccount != nil || merchantID != nil || walletID != nil
                || accountCandidates.count == 1
            // 转账、红包给了谁看得出、花在哪看不出，只有用户给这个人定过分类才算准
            let hasCategoryEvidence = !category.isFallback && !receipt.isDirectionUncertain && (
                !receipt.isTransfer
                    || habits.habit(forMerchant: receipt.merchant, isIncome: direction == .income)?.categoryKey == category.key
            )
            let doubt: ScreenshotLocalDoubt? = if receipt.isDirectionUncertain {
                .direction
            } else if !hasAccountEvidence {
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
                    accountID: hasAccountEvidence ? target?.id : nil,
                    isAccountGuessed: target?.isMatched != true && (accountCandidates.count > 1 || newAccount != nil),
                    // 反正要交给 AI 了，按平台猜的让它再看一眼
                    categoryKey: hasCategoryEvidence && !category.isGuess ? category.key : nil,
                    merchant: receipt.merchant,
                    // 没对上账户的可能是认错了字（「余额」认成「天额」），不算认准
                    paymentMethod: target?.isMatched == true || newAccount != nil ? receipt.paymentMethod : nil,
                    date: receipt.transactionDay.map { VoiceToolExecutor.dateString(from: $0) },
                    newAccount: newAccount
                ))
            }
        }
        guard let account = target else { return .noAccount(paymentMethod: receipt.paymentMethod) }
        var inferredFields: [VoiceInferredField] = []
        if !account.isMatched { inferredFields.append(.account) }
        if receipt.isDirectionUncertain { inferredFields.append(.type) }
        if category.isGuess { inferredFields.append(.category) }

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
                habits.trackPaymentMethod(method, transactionID: change.transactionID)
                if let accountID {
                    habits.learnPaymentMethod(
                        method, accountID: accountID, transactionID: change.transactionID, source: .asked, at: now
                    )
                }
            }
            return .recorded(change, receipt: receipt, newAccount: newAccount)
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

    /// 钱包页面对应的账户；没有这个账户，或有好几个分不清时为 nil。
    static func walletAccountID(_ wallet: ScreenshotWallet?, in candidates: [ScreenshotAccountCandidate]) -> UUID? {
        guard let wallet else { return nil }
        let exact = candidates.filter { $0.templateID == wallet.templateID }
        let matches = exact.isEmpty ? candidates.filter { wallet.isAccount($0) } : exact
        return matches.count == 1 ? matches[0].id : nil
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
    /// 用户给这个商家来回换过分类的（什么都卖的商家），商家名说明不了买了什么：只看页面上写的分类和商品，看不出就问。
    ///
    /// - Returns: 分类 key；是不是猜的（按平台猜的，或兜底的）；是不是什么都对不上、按「其他」兜底的。
    static func categoryKey(
        for receipt: ScreenshotReceipt,
        direction: BookkeepingEntryType,
        catalog: BookkeepingCategoryCatalog,
        habits: BookkeepingHabitStore
    ) -> (key: String, isGuess: Bool, isFallback: Bool) {
        func usable(_ key: String?) -> String? {
            guard let key, let item = catalog.item(direction: direction, key: key), !item.isDeleted else { return nil }
            return key
        }
        let habit = habits.habit(forMerchant: receipt.merchant, isIncome: direction == .income)
        if let key = usable(habit?.categoryKey) { return (key, false, false) }
        if let platform = receipt.platformCategory {
            let kind: BillImportKind = direction == .income ? .income : .expense
            let mapped = BillImportBuiltInFormat.alipayCategoryMap.first { $0.source == platform && $0.kind == kind }
            if let key = usable(mapped?.target), key != BookkeepingCategoryKey.other { return (key, false, false) }
        }
        if direction == .income, receipt.isRefund, let key = usable(IncomeCategory.refund.rawValue) {
            return (key, false, false)
        }
        let isVarying = habit?.isCategoryVarying == true
        let texts = (isVarying ? [receipt.item] : [receipt.merchant, receipt.item, receipt.fullName]).compactMap { $0 }
        if let key = usable(ScreenshotCategoryKeywords.key(for: texts, isIncome: direction == .income)) {
            return (key, false, false)
        }
        if receipt.isTransfer, !isVarying {
            let transferKey = direction == .income ? IncomeCategory.gifts.rawValue : ExpenseCategory.socialGifts.rawValue
            if let key = usable(transferKey) { return (key, false, false) }
        }
        if direction == .expense, !isVarying, let key = usable(ScreenshotCategoryKeywords.platformKey(for: receipt.merchant)) {
            return (key, true, false)
        }
        return (BookkeepingCategoryKey.other, true, true)
    }
}
