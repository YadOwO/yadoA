import Foundation
import SwiftData

/// 每一步请求都要带上的本地上下文：账户、分类、默认记账账户。
///
/// 每一步都从存储重新读取，会话期间在别处改了账户或分类也能立即生效。
struct VoiceSessionContext: Equatable {
    /// 全部账户，启用在前，各自按全 App 统一的账户顺序排列，最多 50 个。
    let accounts: [VoiceAccountOption]

    /// 未删除的分类，按展示顺序，最多 100 个。
    let categories: [VoiceCategoryOption]

    /// 当前有效的默认记账账户。
    let defaultAccountID: String?

    /// 当前账本币种（ISO 4217），随每一步请求发给服务端，模型按它记账、不换算。
    let currencyCode: String

    /// 手机所在地区新建账户时能选的机构，语音新建账户时模型从里面挑。
    var accountTemplates: [VoiceAccountTemplateOption] = []

    /// 用户亲手给商家或用途定过的分类、账户，AI 优先照它选。
    var noteHabits: [VoiceNoteHabit] = []

    /// 用户亲手给付款方式定过的账户，有图片时才发给 AI。
    var paymentHabits: [VoicePaymentHabit] = []

    /// 读取当前上下文。
    ///
    /// - Parameters:
    ///   - container: 应用持有的本地财务容器。
    ///   - locale: 分类名称使用的语言环境。
    ///   - habits: 能照着记的习惯，见 `BookkeepingHabitStore.activeHabits`；默认没有。
    /// - Returns: 读取失败的部分按空处理，交由服务端追问或提示。
    static func make(container: ModelContainer, locale: Locale, habits: [BookkeepingHabit] = []) -> VoiceSessionContext {
        let context = container.makeManualSaveContext()
        // 读取失败时按 CNY 处理，与服务端不带币种时的行为一致
        let currencyCode = BookkeepingCurrency.currentOrFallback(in: context)
        let preference = try? context.canonicalBookkeepingPreference()
        // 与账户页同一顺序，AI 对话里的账户菜单也直接沿用
        let accounts = AccountDisplayOrder(preference: preference)
            .sorted((try? context.fetch(FetchDescriptor<Account>())) ?? [])
        let catalog = VoiceToolExecutor.catalog(in: context)

        // 名称与 App 里显示的一致：银行的卡带卡种（「招商银行储蓄卡」），同名的再带尾号，模型才分得清同一家银行的几张卡
        let names = Account.displayNames(for: accounts, locale: locale)
        let usedDates = Self.lastUsedDates(in: context)

        // 停用账户也要发送，用于识别查询结果中的历史流水；超出上限时优先保留启用账户。
        // 「不关联账户」单独放在启用账户之后，本机还没建时也发送，用户说「不关联账户」「别动余额」时 AI 才能选它；
        // 启用账户先截断一次，给它留一个名额，启用账户满额时它也不会被总上限截掉
        let ownAccounts = accounts.filter { !$0.isUnlinked }
        let activeOptions = activeOptionAccounts(accounts, names: names).compactMap { entry in
            option(
                for: entry.account,
                name: names[entry.account.id],
                lastUsedDate: usedDates[entry.account.id],
                ledgerCurrencyCode: currencyCode
            )
        }
        let inactiveOptions = ownAccounts.filter { !$0.isActive }.compactMap {
            option(for: $0, name: names[$0.id], lastUsedDate: usedDates[$0.id], ledgerCurrencyCode: currencyCode)
        }
        let accountOptions = (
            activeOptions
                + [unlinkedOption(locale: locale)]
                + inactiveOptions
        )
        .prefix(VoiceSessionLimits.maxAccounts)
        let categoryOptions = Array(
            Self.categoryOptions(catalog: catalog, locale: locale).prefix(VoiceSessionLimits.maxCategories)
        )

        let defaultAccountID = BookkeepingPreference.resolvedAccountID(preference: preference, accounts: accounts)
        return VoiceSessionContext(
            accounts: Array(accountOptions),
            categories: categoryOptions,
            defaultAccountID: defaultAccountID?.uuidString,
            currencyCode: currencyCode,
            accountTemplates: accountTemplateOptions(region: AppRegion.code, locale: locale),
            noteHabits: noteHabits(
                from: habits,
                in: context,
                accounts: accounts,
                categories: categoryOptions,
                defaultAccountID: defaultAccountID,
                ledgerCurrencyCode: currencyCode
            ),
            paymentHabits: paymentHabits(
                from: habits, accounts: accounts, ledgerCurrencyCode: currencyCode, locale: locale
            )
        )
    }

    /// 某个地区新建账户时能选的机构：钱包、储蓄卡、信用卡、投资各自的列表，与添加账户页一致，每类末尾是「其他」。
    ///
    /// 只发手机所在地区的；从别的地区挑机构只能在 App 里点，语音说到列表外的机构时按「其他」建、机构名写进备注。
    /// - Parameters:
    ///   - region: 两位大写地区代码，通常取 `AppRegion.code`（开发包可模拟）。
    ///   - locale: 机构名称使用的语言环境。
    /// - Returns: 按类型、显示顺序排列的机构；名称为空的不发。
    static func accountTemplateOptions(region: String?, locale: Locale) -> [VoiceAccountTemplateOption] {
        [AccountType.virtualAccount, .debitCard, .creditCard, .investment].flatMap { type in
            AccountTemplate.templates(for: type, region: region).compactMap { template in
                let name = String(template.name(locale: locale).prefix(VoiceSessionLimits.maxOptionNameLength))
                return name.isEmpty ? nil : VoiceAccountTemplateOption(id: template.id, name: name)
            }
        }
    }

    /// 启用账户与分类的名称，提供给语音识别优先认出；完整的列表见 `recognitionPhrases(container:locale:)`。
    var contextualStrings: [String] {
        accounts.filter(\.isActive).map(\.name) + categories.map(\.name)
    }

    /// 提供给语音识别的专有名词最多几个：系统要的是几十到一百个短词，再多反而认不准。
    static let maxRecognitionPhrases = 100

    /// 常写的备注最多取几个，给账户、分类和订阅名称留够名额。
    static let maxFrequentNotes = 40

    /// 常写的备注多长以内才提供给语音识别：要的是商家、用途这类短词，不是整句话。
    static let maxRecognitionNoteLength = 10

    /// 提供给语音识别优先认出的词：启用账户、分类、订阅名称和最近常写的备注（多是商家，例如「瑞幸」「滴滴」），
    /// 去掉重复后最多 `maxRecognitionPhrases` 个，排在前面的先保留。
    ///
    /// 只读识别用得着的账户名、分类名、订阅名和常写备注，不搭完整的会话上下文（不查最近记账日期、不算余额）；
    /// 结果按容器和语言缓存，账本保存（`ModelContext.didSave`）后再失效重读，回到一级页面不用每次都读账本。
    ///
    /// 系统语音识别不认识这些词时常转成同音字，模型再照着去记账、查账就会出错。
    ///
    /// - Parameters:
    ///   - container: 应用持有的本地财务容器。
    ///   - locale: 分类名称使用的语言环境。
    static func recognitionPhrases(container: ModelContainer, locale: Locale) -> [String] {
        observeRecognitionCacheSavesIfNeeded()
        if let cache = recognitionCache,
           cache.container === container,
           cache.localeIdentifier == locale.identifier {
            return cache.phrases
        }
        let context = container.makeManualSaveContext()
        let subscriptionNames = ((try? context.fetch(FetchDescriptor<UserSubscription>())) ?? []).map(\.name)
        let candidates = recognitionNames(in: context, locale: locale)
            + subscriptionNames
            + frequentNotes(in: context)
        var seen = Set<String>()
        let phrases = candidates
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        let result = Array(phrases.prefix(maxRecognitionPhrases))
        recognitionCache = RecognitionPhraseCache(
            container: container,
            localeIdentifier: locale.identifier,
            phrases: result
        )
        return result
    }

    /// 识别词缓存的一项：哪份账本、哪种语言、算出来的词。
    private struct RecognitionPhraseCache {
        /// 算的是哪个本地财务容器。
        let container: ModelContainer

        /// 用的语言环境标识，换语言后重新取账户、分类、不关联账户的名称。
        let localeIdentifier: String

        /// 排好序、去重后的识别词。
        let phrases: [String]
    }

    /// 上次算好的识别词；只留一份，账本保存后清空。
    private static var recognitionCache: RecognitionPhraseCache?

    /// 本地数据保存通知的监听；第一次用到时注册。
    private static var recognitionSaveObserver: (any NSObjectProtocol)?

    /// 账本保存后让识别词缓存失效；同步监听，保存完立刻再取时不会拿到旧词。
    private static func observeRecognitionCacheSavesIfNeeded() {
        guard recognitionSaveObserver == nil else { return }
        recognitionSaveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: nil,
            queue: nil
        ) { _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { recognitionCache = nil }
            } else {
                Task { @MainActor in recognitionCache = nil }
            }
        }
    }

    /// 识别用的账户名和分类名，和 `contextualStrings` 同名同序：
    /// 占启用账户名额（最多 `maxAccounts - 1` 个）里能按账本币种记账的账户后接「不关联账户」，再接分类（最多 `maxCategories` 个）。
    ///
    /// 和 `make(container:locale:)` 共用 `activeOptionAccounts(_:names:)` 挑启用账户，账户显示名、分类名和上限规则都一样，
    /// 只是不查最近流水、不算余额和汇率。
    ///
    /// - Parameters:
    ///   - context: 读取账户、分类用的上下文。
    ///   - locale: 分类名称和「不关联账户」使用的语言环境。
    /// - Returns: 账户名在前、分类名在后。
    private static func recognitionNames(in context: ModelContext, locale: Locale) -> [String] {
        let currencyCode = BookkeepingCurrency.currentOrFallback(in: context)
        let preference = try? context.canonicalBookkeepingPreference()
        let accounts = AccountDisplayOrder(preference: preference)
            .sorted((try? context.fetch(FetchDescriptor<Account>())) ?? [])
        let names = Account.displayNames(for: accounts, locale: locale)
        let accountNames: [String] = activeOptionAccounts(accounts, names: names)
            .filter { $0.account.acceptsBookkeepingEntries(ledgerCurrencyCode: currencyCode) }
            .map { $0.identity.name }
            + [unlinkedOption(locale: locale).name]
        let catalog = VoiceToolExecutor.catalog(in: context)
        let categoryNames = categoryOptions(catalog: catalog, locale: locale)
            .prefix(VoiceSessionLimits.maxCategories)
            .map(\.name)
        return accountNames + categoryNames
    }

    /// 占语音账户选项名额的启用账户：`make(container:locale:)` 和识别词共用这一条规则，两边的账户才会同名同序。
    ///
    /// 按传入顺序挑，跳过「不关联账户」、停用账户和名称或类型为空的损坏数据，最多 `maxAccounts - 1` 个，
    /// 给随后的「不关联账户」留一个名额。
    /// - Parameters:
    ///   - accounts: 已按账户显示顺序排好的全部账户。
    ///   - names: 账户显示名称（`Account.displayNames`）。
    /// - Returns: 挑中的账户和它截断后的名称、类型原始值。
    private static func activeOptionAccounts(
        _ accounts: [Account],
        names: [UUID: String]
    ) -> [(account: Account, identity: (name: String, type: String))] {
        var result: [(account: Account, identity: (name: String, type: String))] = []
        for account in accounts where !account.isUnlinked && account.isActive {
            guard result.count < VoiceSessionLimits.maxAccounts - 1 else { break }
            guard let identity = optionIdentity(for: account, name: names[account.id]) else { continue }
            result.append((account, identity))
        }
        return result
    }

    /// 分类选项：未删除的预置和自定义分类，名称按上限截断；空名称的不发。
    ///
    /// - Parameters:
    ///   - catalog: 当前分类目录。
    ///   - locale: 分类名称使用的语言环境。
    /// - Returns: 按方向和展示顺序排列的分类选项。
    private static func categoryOptions(catalog: BookkeepingCategoryCatalog, locale: Locale) -> [VoiceCategoryOption] {
        BookkeepingEntryType.allCases.flatMap { direction in
            catalog.items(for: direction).map { item in
                VoiceCategoryOption(
                    id: item.key,
                    name: String(item.title(locale: locale).prefix(VoiceSessionLimits.maxOptionNameLength)),
                    type: VoiceEntryType(direction)
                )
            }
        }
        .filter { !$0.name.isEmpty }
    }

    /// 账户在语音选项和识别词里的名称与类型原始值，都按契约上限截断；名称或类型为空（损坏数据）时为 `nil`。
    ///
    /// - Parameters:
    ///   - account: 本地账户。
    ///   - name: 显示名称（`Account.displayNames`）；为空时用存的名称。
    /// - Returns: 截断后的名称和类型原始值。
    private static func optionIdentity(for account: Account, name: String?) -> (name: String, type: String)? {
        let optionName = String((name ?? account.name).prefix(VoiceSessionLimits.maxOptionNameLength))
        let type = String(account.typeRawValue.prefix(VoiceSessionLimits.maxAccountTypeLength))
        guard !optionName.isEmpty, !type.isEmpty else { return nil }
        return (optionName, type)
    }

    /// 最近常写的备注：只看最近 `recentEntryScanLimit` 条流水里写过至少两次的短备注，写得多的在前，一样多的最近写的在前。
    ///
    /// - Parameter context: 读取流水的上下文。
    /// - Returns: 最多 `maxFrequentNotes` 个；纯数字、符号或太长的备注不算，读取失败时为空。
    static func frequentNotes(in context: ModelContext) -> [String] {
        var descriptor = FetchDescriptor<AccountTransaction>(sortBy: [SortDescriptor(\.savedAt, order: .reverse)])
        descriptor.fetchLimit = recentEntryScanLimit
        guard let transactions = try? context.fetch(descriptor) else { return [] }
        var counts: [String: Int] = [:]
        // 按第一次出现排列，也就是最近写的在前，作为次数一样时的先后
        var notes: [String] = []
        for transaction in transactions {
            guard let note = transaction.note?.trimmingCharacters(in: .whitespacesAndNewlines),
                  (2...maxRecognitionNoteLength).contains(note.count),
                  note.contains(where: \.isLetter)
            else { continue }
            if counts[note] == nil { notes.append(note) }
            counts[note, default: 0] += 1
        }
        let repeated = notes.filter { counts[$0, default: 0] >= 2 }
        // 稳定排序：次数一样时保持最近写的在前
        let ranked = repeated.enumerated().sorted { lhs, rhs in
            let lhsCount = counts[lhs.element, default: 0]
            let rhsCount = counts[rhs.element, default: 0]
            return lhsCount != rhsCount ? lhsCount > rhsCount : lhs.offset < rhs.offset
        }
        return ranked.prefix(maxFrequentNotes).map(\.element)
    }

    /// 把账户余额转为契约中带符号、最多两位小数的十进制字符串。
    ///
    /// 本地余额本应只有两位小数，这里仍先四舍五入，避免异常数据让整个请求不合契约。
    static func balanceString(_ balance: Decimal) -> String {
        var source = balance
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 2, .plain)
        return VoiceToolExecutor.amountString(rounded)
    }

    /// 把一个账户转成契约里的账户选项。
    ///
    /// - Parameters:
    ///   - account: 本机账户。
    ///   - name: App 里显示的名称（`Account.displayNames`）；没有时取存的名称。
    ///   - lastUsedDate: 最近一次手动记收支的日期 `YYYY-MM-DD`；没有时不发送。
    ///   - ledgerCurrencyCode: 当前账本币种；账户币种和它不同时不能记账。
    /// - Returns: 账户选项；名称或类型为空的是损坏数据，不符合契约，返回 `nil` 不发送。
    private static func option(
        for account: Account,
        name: String?,
        lastUsedDate: String?,
        ledgerCurrencyCode: String
    ) -> VoiceAccountOption? {
        guard let identity = optionIdentity(for: account, name: name) else { return nil }
        let optionName = identity.name
        let type = identity.type
        // 外币账户：余额按它自己的币种发，另附按今天汇率折成账本币种的金额，服务端合计时用
        let foreignCode = account.isForeignCurrency ? account.balanceCurrencyCode : nil
        let converted = foreignCode.flatMap { code in
            AccountBalanceConversion.mainAmount(
                account.balance, currencyCode: code, mainCurrencyCode: ledgerCurrencyCode
            ) { ExchangeRateStore.shared.rate(from: $0, to: ledgerCurrencyCode) }
        }
        return VoiceAccountOption(
            id: account.id.uuidString,
            name: optionName,
            // 只有币种和账本币种一致、可记账的账户才能新增或改入流水
            isActive: account.acceptsBookkeepingEntries(ledgerCurrencyCode: ledgerCurrencyCode),
            type: type,
            balance: balanceString(account.balance),
            lastUsedDate: lastUsedDate,
            excludedFromNetWorth: account.excludedFromNetWorth ? true : nil,
            currency: foreignCode,
            convertedBalance: converted.map { balanceString($0) },
            lastFourDigits: cardDigits(account.lastFourDigits)
        )
    }

    /// 发给服务端的卡号后四位：只发 1 到 4 位 ASCII 数字，其他的（全角数字等）不发，免得服务端校验不过、整句请求失败。
    ///
    /// - Parameter value: 账户存的卡号后四位。
    /// - Returns: 符合契约的卡号后四位；没有或不符合时为 nil。
    static func cardDigits(_ value: String?) -> String? {
        guard let value, (1...4).contains(value.count), value.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return value
    }

    /// 最近记收支时读取的流水条数：够看出最近常用哪几个账户，又不用每一步都把整个账本读一遍。
    static let recentEntryScanLimit = 300

    /// 各账户最近一次手动记收支的日期，按记录时间（不是记账日）算，用来看出用户最近常用哪张卡。
    ///
    /// 用户只说「招行」、招行储蓄卡和信用卡都有时，模型按它选最近用的那张，不再追问。
    /// 只看最近 `recentEntryScanLimit` 条流水；转账、余额调整和周期记账自动记的不算，那些不是用户挑的账户。
    /// - Parameters:
    ///   - context: 读取流水的上下文。
    ///   - timeZone: 把记录时间换成日期用的时区，与发给服务端的「今天」一致。
    /// - Returns: 账户 ID 到公历的 `YYYY-MM-DD`；读取失败或没记过收支的账户没有值。
    static func lastUsedDates(in context: ModelContext, timeZone: TimeZone = .current) -> [UUID: String] {
        var descriptor = FetchDescriptor<AccountTransaction>(sortBy: [SortDescriptor(\.savedAt, order: .reverse)])
        descriptor.fetchLimit = recentEntryScanLimit
        guard let transactions = try? context.fetch(descriptor) else { return [:] }
        // 契约里的日期是公历；手机设成其他历法时也按公历算
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var dates: [UUID: String] = [:]
        for transaction in transactions where dates[transaction.accountID] == nil && transaction.recurringRuleID == nil {
            switch transaction.transactionType {
            case .expense, .income:
                let day = calendar.dateComponents([.year, .month, .day], from: transaction.savedAt)
                guard let year = day.year, let month = day.month, let dayOfMonth = day.day else { continue }
                dates[transaction.accountID] = VoiceToolExecutor.dateString(from: year * 10_000 + month * 100 + dayOfMonth)
            case .balanceAdjustment, .transfer, nil:
                continue
            }
        }
        return dates
    }

    /// 「不关联账户」的选项：始终可记账、余额为 0；本机还没建时，记第一笔时由仓库建好。
    ///
    /// - Parameter locale: 名称使用的语言环境。
    /// - Returns: 「不关联账户」的账户选项。
    static func unlinkedOption(locale: Locale) -> VoiceAccountOption {
        VoiceAccountOption(
            id: Account.unlinkedID.uuidString,
            name: String(
                AccountLocalization.string("account.unlinked.name", locale: locale)
                    .prefix(VoiceSessionLimits.maxOptionNameLength)
            ),
            isActive: true,
            type: Account.unlinkedTypeRawValue,
            balance: balanceString(0),
            lastUsedDate: nil
        )
    }

    /// 契约中的界面语言：中文界面（含繁体）为 `zh-Hans`，其余为 `en`。
    ///
    /// 繁体中文界面暂时也发 `zh-Hans`，因为老版本服务端会拒绝不认识的语言；
    /// 等 yado_ai 支持 `zh-Hant` 后，改为 `locale.isTraditionalChinese ? "zh-Hant" : "zh-Hans"`。
    static func localeCode(for locale: Locale) -> String {
        guard locale.language.languageCode == .chinese else { return "en" }
        return "zh-Hans"
    }

    /// 带时区偏移的 ISO 8601 时刻；服务端取前 10 位作为用户本地的今天。
    static func timestamp(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = timeZone
        return formatter.string(from: date)
    }
}
