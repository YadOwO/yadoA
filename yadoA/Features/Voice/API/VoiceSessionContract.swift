import Foundation

// 与 yado_ai `POST /v1/yadoa/voice-session/turn` 对应的数据契约，结构以服务端 openapi.json 为准。
//
// 服务端不保存会话：App 每次请求都带上全部事件，服务端返回的工具调用要原样放回事件再发送，
// 因此这里手写编解码，保证必填的可空字段编码为 null、修改备注能区分「不改」与「清空」。

// MARK: - 基础字段

/// 契约中的收支类型；持久化值 `diningExpense` 对外统一为 `expense`。
nonisolated enum VoiceEntryType: String, Codable, Equatable, Sendable {
    /// 支出。
    case expense

    /// 收入。
    case income
}

/// 新增时由 AI 推断或取了默认值的字段，界面上标「待确认」。
nonisolated enum VoiceInferredField: String, Codable, Equatable, Sendable {
    /// 金额拿不准（例如语音转写可能有误）。
    case amount

    /// 没提到账户，按默认记账账户或唯一启用账户处理。
    case account

    /// 判断不出收支类型，按支出处理。
    case type

    /// 没有合适的分类，归入「其他」。
    case category
}

/// 服务端下发的工具名称。
nonisolated enum VoiceToolName: String, Codable, Equatable, Sendable {
    /// 按条件查询流水。
    case searchTransactions = "search_transactions"

    /// 按条件汇总笔数与总额。
    case summarizeTransactions = "summarize_transactions"

    /// 新增一笔流水。
    case createTransaction = "create_transaction"

    /// 修改一笔流水。
    case updateTransaction = "update_transaction"

    /// 删除一笔流水。
    case deleteTransaction = "delete_transaction"

    /// 调整账户余额。
    case adjustBalance = "adjust_balance"

    /// 账户之间转账；只有一边账户时为单边余额调整。
    case transfer

    /// 新建账户。
    case createAccount = "create_account"

    /// 修改账户资料、设为默认、停用或恢复。
    case updateAccount = "update_account"

    /// 删除账户。
    case deleteAccount = "delete_account"

    /// 按条件查询周期记账规则。
    case searchRecurringRules = "search_recurring_rules"

    /// 新建一条周期记账。
    case createRecurringRule = "create_recurring_rule"

    /// 修改、暂停或恢复一条周期记账。
    case updateRecurringRule = "update_recurring_rule"

    /// 删除一条周期记账；已记入的流水保留。
    case deleteRecurringRule = "delete_recurring_rule"

    /// 按条件查询订阅。
    case searchSubscriptions = "search_subscriptions"

    /// 新建一条订阅。
    case createSubscription = "create_subscription"

    /// 修改、取消或恢复一条订阅，打开或关闭自动记账。
    case updateSubscription = "update_subscription"

    /// 删除一条订阅；已记入的流水保留。
    case deleteSubscription = "delete_subscription"
}

/// 周期记账的重复频率，与 `RecurringFrequency.rawValue` 一致。
nonisolated enum VoiceRecurringFrequency: String, Codable, Equatable, Sendable {
    /// 每天。
    case daily

    /// 每周同一天。
    case weekly

    /// 每两周同一天。
    case biweekly

    /// 每月同一天；当月没有这一天时取月末。
    case monthly

    /// 每三个月同一天。
    case quarterly

    /// 每年同月同日。
    case yearly

    /// 每两个月同一天；只用于订阅，服务端只对声明了 `subscription_cycles` 的客户端下发。
    case bimonthly

    /// 每半年同一天；只用于订阅，同上。
    case semiannually

    /// 每两年同月同日；只用于订阅，同上。
    case biennially

    /// 每三年同月同日；只用于订阅，同上。
    case triennially
}

/// 周期记账规则的状态，与周期记账列表的状态一致。
nonisolated enum VoiceRecurringRuleStatus: String, Codable, Equatable, Sendable {
    /// 正常，到期自动记入。
    case active

    /// 用户暂停了，期间的日期不补记。
    case paused

    /// 已过结束日期，不会再记入。
    case finished

    /// 账户或分类不可用，暂时不会记入；可用后补记。
    case unavailable
}

/// 新建账户时由 AI 推断或取了默认值的字段，界面上标「待确认」。
nonisolated enum VoiceAccountInferredField: String, Codable, Equatable, Sendable {
    /// 判断不出类型，按自定义资产处理。
    case type

    /// 没说余额，按 0 处理。
    case balance
}

/// 订阅的分类，与 `UserSubscriptionCategory.rawValue` 一致。
nonisolated enum VoiceSubscriptionCategory: String, Codable, Equatable, Sendable {
    /// 影音。
    case media

    /// AI 服务。
    case ai

    /// 软件工具。
    case software

    /// 云存储。
    case cloud

    /// 生活会员。
    case membership

    /// 其他。
    case other
}

/// 订阅的扣费渠道，与 `UserSubscriptionChannel.rawValue` 一致。
nonisolated enum VoiceSubscriptionChannel: String, Codable, Equatable, Sendable {
    /// App Store。
    case appStore

    /// Google Play。
    case googlePlay

    /// 官网信用卡。
    case card

    /// 支付宝。
    case alipay

    /// 微信支付。
    case wechat

    /// 其他。
    case other
}

/// 写入订阅的状态，与 `UserSubscriptionStatus.rawValue` 一致。
nonisolated enum VoiceSubscriptionStatus: String, Codable, Equatable, Sendable {
    /// 订阅中。
    case active

    /// 试用中。
    case trial

    /// 已取消。
    case cancelled
}

/// 订阅当前所处的阶段，与订阅列表显示的状态一致。
nonisolated enum VoiceSubscriptionPhase: String, Codable, Equatable, Sendable {
    /// 订阅中，包括试用已结束、开始扣费的。
    case active

    /// 试用中。
    case trial

    /// 已取消，还能用。
    case cancelled

    /// 已取消，过了能用的日子。
    case expired

    /// 状态或周期来自更新的版本，这一版不能修改。
    case unknown
}

/// 新建订阅时由 AI 推断或取了默认值的字段，界面上标「待确认」。
nonisolated enum VoiceSubscriptionInferredField: String, Codable, Equatable, Sendable {
    /// 金额拿不准。
    case amount

    /// 没有合适的分类，归入「其他」。
    case category

    /// 没说扣费日，按今天。
    case chargeDate

    /// 自动记账没说账户，按默认记账账户或唯一启用账户。
    case account
}

// MARK: - 工具入参（服务端 → App）

/// 流水查询条件；所有条件取交集，`nil` 表示不限制。只覆盖收支，不含余额调整。
nonisolated struct VoiceTransactionFilter: Codable, Equatable, Sendable {
    /// 起始记账日 `YYYY-MM-DD`（含）。
    var dateFrom: String?

    /// 结束记账日 `YYYY-MM-DD`（含）。
    var dateTo: String?

    /// 收支类型。
    var type: VoiceEntryType?

    /// 分类 key 列表。
    var categoryIds: [String]?

    /// 账户 UUID 字符串列表。
    var accountIds: [String]?

    /// 金额下限（含），十进制字符串。
    var amountMin: String?

    /// 金额上限（含），十进制字符串。
    var amountMax: String?

    /// 备注或分类名称中包含的关键词，与页面搜索的匹配范围一致。
    var keyword: String?

    /// 成员逐一初始化，全部默认不限制。
    init(
        dateFrom: String? = nil,
        dateTo: String? = nil,
        type: VoiceEntryType? = nil,
        categoryIds: [String]? = nil,
        accountIds: [String]? = nil,
        amountMin: String? = nil,
        amountMax: String? = nil,
        keyword: String? = nil
    ) {
        self.dateFrom = dateFrom
        self.dateTo = dateTo
        self.type = type
        self.categoryIds = categoryIds
        self.accountIds = accountIds
        self.amountMin = amountMin
        self.amountMax = amountMax
        self.keyword = keyword
    }
}

/// `search_transactions` 的入参。
nonisolated struct VoiceSearchTransactionsInput: Codable, Equatable, Sendable {
    /// 查询条件。
    var filter: VoiceTransactionFilter

    /// 最多返回的笔数，1～20。
    var limit: Int
}

/// `summarize_transactions` 的入参。
nonisolated struct VoiceSummarizeTransactionsInput: Codable, Equatable, Sendable {
    /// 汇总条件。
    var filter: VoiceTransactionFilter
}

/// `create_transaction` 的入参；服务端已补齐默认值并核对账户、分类。
nonisolated struct VoiceCreateTransactionInput: Codable, Equatable, Sendable {
    /// 收支类型。
    var type: VoiceEntryType

    /// 大于零的十进制金额字符串。
    var amount: String

    /// 用户说的外币 ISO 4217 代码，此时 `amount` 是原币金额，由 App 按本机汇率折成账本币种；
    /// 为空表示按账本币种记。只有声明了 `foreign_currency` 能力时服务端才会下发。
    var currency: String? = nil

    /// 启用中的账户 UUID 字符串。
    var accountId: String

    /// 与 `type` 匹配的分类 key。
    var categoryId: String

    /// 记账日 `YYYY-MM-DD`。
    var date: String

    /// 备注，最多 30 字；没有时为 `nil`，编码为 `null`。
    var note: String?

    /// 由 AI 推断或取了默认值的字段。
    var inferredFields: [VoiceInferredField]

    /// 现有分类都不合适时 AI 建议新建的分类名称，最多 10 个字；这时 `categoryId` 是「其他」。
    /// App 照样记到「其他」，结果里提供一键新建这个分类并把这笔移过去。只有声明了 `category_suggestions` 时服务端才会下发。
    var suggestedCategoryName: String? = nil

    /// 截图里写的付款方式原文，例如「招商银行(9999)」；页面上没写、或不是截图记账时为 nil。
    /// 用户以后改这笔的账户时，据此记住「这种付款方式记到哪个账户」。
    var paymentMethod: String? = nil

    /// AI 认出的是哪个钱包的付款页：`wechat`、`alipay`（`ScreenshotWallet` 的原始值）；认不出、不是截图记账，或服务端是旧版本时为 nil。
    /// 截图里没写付款方式时，据此判断该记到哪个账户。
    var payPage: String? = nil

    private enum CodingKeys: String, CodingKey {
        case type, amount, accountId, categoryId, date, note, inferredFields, currency, suggestedCategoryName
        case paymentMethod, payPage
    }

    /// 成员逐一初始化。
    init(
        type: VoiceEntryType,
        amount: String,
        accountId: String,
        categoryId: String,
        date: String,
        note: String?,
        inferredFields: [VoiceInferredField]
    ) {
        self.type = type
        self.amount = amount
        self.accountId = accountId
        self.categoryId = categoryId
        self.date = date
        self.note = note
        self.inferredFields = inferredFields
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(VoiceEntryType.self, forKey: .type)
        amount = try container.decode(String.self, forKey: .amount)
        currency = try container.decodeIfPresent(String.self, forKey: .currency)
        accountId = try container.decode(String.self, forKey: .accountId)
        categoryId = try container.decode(String.self, forKey: .categoryId)
        date = try container.decode(String.self, forKey: .date)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        inferredFields = try container.decodeIfPresent([VoiceInferredField].self, forKey: .inferredFields) ?? []
        suggestedCategoryName = try container.decodeIfPresent(String.self, forKey: .suggestedCategoryName)
        paymentMethod = try container.decodeIfPresent(String.self, forKey: .paymentMethod)
        payPage = try container.decodeIfPresent(String.self, forKey: .payPage)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try container.encode(amount, forKey: .amount)
        try container.encodeIfPresent(currency, forKey: .currency)
        try container.encode(accountId, forKey: .accountId)
        try container.encode(categoryId, forKey: .categoryId)
        try container.encode(date, forKey: .date)
        // 契约要求 note 字段必须出现，没有备注时为 null
        try container.encode(note, forKey: .note)
        try container.encode(inferredFields, forKey: .inferredFields)
        try container.encodeIfPresent(suggestedCategoryName, forKey: .suggestedCategoryName)
        try container.encodeIfPresent(paymentMethod, forKey: .paymentMethod)
        try container.encodeIfPresent(payPage, forKey: .payPage)
    }
}

/// 可清空字段的修改方式：`patch` 中不出现表示不改，`null` 表示清空。
nonisolated enum VoiceNullablePatch<Value: Codable & Equatable & Sendable>: Equatable, Sendable {
    /// 改为新值。
    case set(Value)

    /// 清空。
    case clear

    /// 从 `patch` 中解码一个可清空的字段。
    ///
    /// - Parameters:
    ///   - container: `patch` 的解码容器。
    ///   - key: 字段名。
    /// - Returns: 字段不出现时为 `nil`，为 `null` 时为清空。
    static func decode<Key: CodingKey>(from container: KeyedDecodingContainer<Key>, forKey key: Key) throws -> Self? {
        guard container.contains(key) else { return nil }
        return try container.decodeNil(forKey: key) ? .clear : .set(container.decode(Value.self, forKey: key))
    }

    /// 把一个可清空的字段编码进 `patch`。
    ///
    /// - Parameters:
    ///   - patch: 修改方式；为 `nil` 时不写这个字段。
    ///   - container: `patch` 的编码容器。
    ///   - key: 字段名。
    static func encode<Key: CodingKey>(
        _ patch: Self?,
        to container: inout KeyedEncodingContainer<Key>,
        forKey key: Key
    ) throws {
        switch patch {
        case let .set(value): try container.encode(value, forKey: key)
        case .clear: try container.encodeNil(forKey: key)
        case nil: break
        }
    }
}

/// 可清空的文本字段（备注、卡号后四位、周期记账的结束日期）的修改方式。
typealias VoiceTextPatch = VoiceNullablePatch<String>

/// `update_transaction` 中要修改的字段；`nil` 表示不改。
nonisolated struct VoiceTransactionPatch: Codable, Equatable, Sendable {
    /// 新的收支类型；修改时服务端保证同时给出匹配的分类。
    var type: VoiceEntryType?

    /// 新金额。
    var amount: String?

    /// 币种的修改：不出现表示不变（只改 `amount` 时按记录现在的币种理解），等于账本币种表示改回账本币种，
    /// 其他代码表示改成这种外币（没给 `amount` 时原来的数字按新币种理解）。只有声明了 `foreign_currency` 能力时才会下发。
    var currency: String? = nil

    /// 新账户 UUID 字符串。
    var accountId: String?

    /// 新分类 key。
    var categoryId: String?

    /// 新记账日 `YYYY-MM-DD`。
    var date: String?

    /// 备注的修改方式。
    var note: VoiceTextPatch?

    private enum CodingKeys: String, CodingKey {
        case type, amount, accountId, categoryId, date, note, currency
    }

    /// 成员逐一初始化，全部默认不改。
    init(
        type: VoiceEntryType? = nil,
        amount: String? = nil,
        accountId: String? = nil,
        categoryId: String? = nil,
        date: String? = nil,
        note: VoiceTextPatch? = nil
    ) {
        self.type = type
        self.amount = amount
        self.accountId = accountId
        self.categoryId = categoryId
        self.date = date
        self.note = note
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decodeIfPresent(VoiceEntryType.self, forKey: .type)
        amount = try container.decodeIfPresent(String.self, forKey: .amount)
        currency = try container.decodeIfPresent(String.self, forKey: .currency)
        accountId = try container.decodeIfPresent(String.self, forKey: .accountId)
        categoryId = try container.decodeIfPresent(String.self, forKey: .categoryId)
        date = try container.decodeIfPresent(String.self, forKey: .date)
        note = try VoiceTextPatch.decode(from: container, forKey: .note)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(type, forKey: .type)
        try container.encodeIfPresent(amount, forKey: .amount)
        try container.encodeIfPresent(currency, forKey: .currency)
        try container.encodeIfPresent(accountId, forKey: .accountId)
        try container.encodeIfPresent(categoryId, forKey: .categoryId)
        try container.encodeIfPresent(date, forKey: .date)
        try VoiceTextPatch.encode(note, to: &container, forKey: .note)
    }
}

/// `update_transaction` 的入参。
nonisolated struct VoiceUpdateTransactionInput: Codable, Equatable, Sendable {
    /// 要修改的流水 UUID 字符串。
    var id: String

    /// 要修改的字段。
    var patch: VoiceTransactionPatch
}

/// `delete_transaction` 的入参。
nonisolated struct VoiceDeleteTransactionInput: Codable, Equatable, Sendable {
    /// 要删除的流水 UUID 字符串。
    var id: String
}

/// `adjust_balance` 的入参：把余额调到目标值，或按差额增减；`targetBalance` 与 `delta` 恰好一个不为 `nil`。
nonisolated struct VoiceAdjustBalanceInput: Codable, Equatable, Sendable {
    /// 启用中的账户 UUID 字符串。
    var accountId: String

    /// 调整后的余额，带符号的十进制字符串；信用卡、负债为欠款。
    var targetBalance: String?

    /// 余额增减额，不为 0；执行时加到当时的余额上。信用卡、负债为欠款的增减。
    var delta: String?

    /// 调整原因，最多 30 字。
    var note: String?

    private enum CodingKeys: String, CodingKey {
        case accountId, targetBalance, delta, note
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(accountId, forKey: .accountId)
        // 契约要求可空字段必须出现，没有值时为 null
        try container.encode(targetBalance, forKey: .targetBalance)
        try container.encode(delta, forKey: .delta)
        try container.encode(note, forKey: .note)
    }
}

/// `transfer` 的入参。
///
/// 两边账户都有时记一笔转账；只有一边时，只给这个账户记一笔余额调整，增减方向与转账一致
/// （例如只转入信用卡时欠款减少）。
nonisolated struct VoiceTransferInput: Codable, Equatable, Sendable {
    /// 转出账户 UUID 字符串；用户选择不选账户时为 `nil`。
    var fromAccountId: String?

    /// 转入账户 UUID 字符串；用户选择不选账户时为 `nil`。
    var toAccountId: String?

    /// 大于零的十进制金额字符串。
    var amount: String

    /// 记账日 `YYYY-MM-DD`。
    var date: String

    /// 备注，最多 30 字。
    var note: String?

    /// 金额由 AI 推断，界面上标「待确认」。
    var isAmountUncertain: Bool

    private enum CodingKeys: String, CodingKey {
        case fromAccountId, toAccountId, amount, date, note, isAmountUncertain
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(fromAccountId, forKey: .fromAccountId)
        try container.encode(toAccountId, forKey: .toAccountId)
        try container.encode(amount, forKey: .amount)
        try container.encode(date, forKey: .date)
        try container.encode(note, forKey: .note)
        try container.encode(isAmountUncertain, forKey: .isAmountUncertain)
    }
}

/// `create_account` 的入参；服务端已补齐默认值。
nonisolated struct VoiceCreateAccountInput: Codable, Equatable, Sendable {
    /// 账户类型，即 `AccountType.rawValue`；不认识时按参数不合法处理。
    var type: String

    /// 账户模板 id，例如 `debitCard.cmb`；储蓄卡、信用卡、虚拟账户、投资账户必有，其余类型为 `nil`。
    var templateId: String?

    /// 账户名称，最多 50 字；为 `nil` 时使用模板名称或类型名称。
    var name: String?

    /// 期初余额，非负十进制字符串；信用卡、负债为欠款金额。
    var balance: String

    /// 卡号后四位；只有储蓄卡、信用卡会有。
    var lastFourDigits: String?

    /// 备注，最多 30 字。
    var note: String?

    /// 由 AI 推断或取了默认值的字段。
    var inferredFields: [VoiceAccountInferredField]

    private enum CodingKeys: String, CodingKey {
        case type, templateId, name, balance, lastFourDigits, note, inferredFields
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try container.encode(templateId, forKey: .templateId)
        try container.encode(name, forKey: .name)
        try container.encode(balance, forKey: .balance)
        try container.encode(lastFourDigits, forKey: .lastFourDigits)
        try container.encode(note, forKey: .note)
        try container.encode(inferredFields, forKey: .inferredFields)
    }
}

/// `update_account` 中要修改的字段；`nil` 表示不改。
///
/// App 按「恢复 → 改资料 → 设为默认 → 停用」的顺序执行。服务端保证：不会停用默认记账账户，不会同时停用并设为默认，
/// 已停用的账户只有同时恢复时才会改其他字段；恢复时若没有有效的默认账户且该账户可以当默认，会同时设为默认。
nonisolated struct VoiceAccountPatch: Codable, Equatable, Sendable {
    /// 新名称，最多 50 字。
    var name: String?

    /// 备注的修改方式。
    var note: VoiceTextPatch?

    /// 卡号后四位的修改方式。
    var lastFourDigits: VoiceTextPatch?

    /// 是否设为默认记账账户；契约中只会出现 `true`，`false` 表示不改。
    var setsDefault: Bool

    /// `false` 停用，`true` 恢复。
    var isActive: Bool?

    private enum CodingKeys: String, CodingKey {
        case name, note, lastFourDigits
        case setsDefault = "isDefault"
        case isActive
    }

    /// 成员逐一初始化，全部默认不改。
    init(
        name: String? = nil,
        note: VoiceTextPatch? = nil,
        lastFourDigits: VoiceTextPatch? = nil,
        setsDefault: Bool = false,
        isActive: Bool? = nil
    ) {
        self.name = name
        self.note = note
        self.lastFourDigits = lastFourDigits
        self.setsDefault = setsDefault
        self.isActive = isActive
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        note = try VoiceTextPatch.decode(from: container, forKey: .note)
        lastFourDigits = try VoiceTextPatch.decode(from: container, forKey: .lastFourDigits)
        setsDefault = try container.decodeIfPresent(Bool.self, forKey: .setsDefault) ?? false
        isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        try VoiceTextPatch.encode(note, to: &container, forKey: .note)
        try VoiceTextPatch.encode(lastFourDigits, to: &container, forKey: .lastFourDigits)
        // 契约只接受 true，不设为默认时不写这个字段
        if setsDefault {
            try container.encode(true, forKey: .setsDefault)
        }
        try container.encodeIfPresent(isActive, forKey: .isActive)
    }
}

/// `update_account` 的入参。
nonisolated struct VoiceUpdateAccountInput: Codable, Equatable, Sendable {
    /// 要修改的账户 UUID 字符串。
    var accountId: String

    /// 要修改的字段。
    var patch: VoiceAccountPatch
}

/// `delete_account` 的入参；服务端保证不是默认记账账户、不是已停用账户。
nonisolated struct VoiceDeleteAccountInput: Codable, Equatable, Sendable {
    /// 要删除的账户 UUID 字符串。
    var accountId: String
}

/// 周期记账规则的查询条件；所有条件取交集，`nil` 表示不限制。
nonisolated struct VoiceRecurringRuleFilter: Codable, Equatable, Sendable {
    /// 收支类型。
    var type: VoiceEntryType?

    /// 分类 key 列表。
    var categoryIds: [String]?

    /// 账户 UUID 字符串列表。
    var accountIds: [String]?

    /// 规则状态列表。
    var statuses: [VoiceRecurringRuleStatus]?

    /// 备注或分类名称中包含的关键词。
    var keyword: String?

    /// 成员逐一初始化，全部默认不限制。
    init(
        type: VoiceEntryType? = nil,
        categoryIds: [String]? = nil,
        accountIds: [String]? = nil,
        statuses: [VoiceRecurringRuleStatus]? = nil,
        keyword: String? = nil
    ) {
        self.type = type
        self.categoryIds = categoryIds
        self.accountIds = accountIds
        self.statuses = statuses
        self.keyword = keyword
    }
}

/// `search_recurring_rules` 的入参。
nonisolated struct VoiceSearchRecurringRulesInput: Codable, Equatable, Sendable {
    /// 查询条件。
    var filter: VoiceRecurringRuleFilter

    /// 最多返回的条数，1～20。
    var limit: Int
}

/// `create_recurring_rule` 的入参；服务端已补齐默认值并核对账户、分类。
nonisolated struct VoiceCreateRecurringRuleInput: Codable, Equatable, Sendable {
    /// 收支类型。
    var type: VoiceEntryType

    /// 每期金额，大于零的十进制字符串。
    var amount: String

    /// 用户说的外币 ISO 4217 代码，此时 `amount` 是原币金额，由 App 按本机汇率折成账本币种；
    /// 为空表示按账本币种记。只有声明了 `foreign_currency` 能力时服务端才会下发。
    var currency: String? = nil

    /// 启用中的账户 UUID 字符串。
    var accountId: String

    /// 与 `type` 匹配的分类 key。
    var categoryId: String

    /// 写入每期流水的备注，最多 30 字；没有时为 `nil`，编码为 `null`。
    var note: String?

    /// 重复频率。
    var frequency: VoiceRecurringFrequency

    /// 第一期 `YYYY-MM-DD`，不能早于今天；是今天时当场记入这一期。
    var nextDueDate: String

    /// 结束日期 `YYYY-MM-DD`，不早于第一期；一直重复时为 `nil`，编码为 `null`。
    var endDate: String?

    /// 由 AI 推断或取了默认值的字段。
    var inferredFields: [VoiceInferredField]

    private enum CodingKeys: String, CodingKey {
        case type, amount, accountId, categoryId, note, frequency, nextDueDate, endDate, inferredFields, currency
    }

    /// 成员逐一初始化。
    init(
        type: VoiceEntryType,
        amount: String,
        accountId: String,
        categoryId: String,
        note: String?,
        frequency: VoiceRecurringFrequency,
        nextDueDate: String,
        endDate: String?,
        inferredFields: [VoiceInferredField]
    ) {
        self.type = type
        self.amount = amount
        self.accountId = accountId
        self.categoryId = categoryId
        self.note = note
        self.frequency = frequency
        self.nextDueDate = nextDueDate
        self.endDate = endDate
        self.inferredFields = inferredFields
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(VoiceEntryType.self, forKey: .type)
        amount = try container.decode(String.self, forKey: .amount)
        currency = try container.decodeIfPresent(String.self, forKey: .currency)
        accountId = try container.decode(String.self, forKey: .accountId)
        categoryId = try container.decode(String.self, forKey: .categoryId)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        frequency = try container.decode(VoiceRecurringFrequency.self, forKey: .frequency)
        nextDueDate = try container.decode(String.self, forKey: .nextDueDate)
        endDate = try container.decodeIfPresent(String.self, forKey: .endDate)
        inferredFields = try container.decodeIfPresent([VoiceInferredField].self, forKey: .inferredFields) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try container.encode(amount, forKey: .amount)
        try container.encodeIfPresent(currency, forKey: .currency)
        try container.encode(accountId, forKey: .accountId)
        try container.encode(categoryId, forKey: .categoryId)
        // 契约要求可空字段必须出现，没有值时为 null
        try container.encode(note, forKey: .note)
        try container.encode(frequency, forKey: .frequency)
        try container.encode(nextDueDate, forKey: .nextDueDate)
        try container.encode(endDate, forKey: .endDate)
        try container.encode(inferredFields, forKey: .inferredFields)
    }
}

/// `update_recurring_rule` 中要修改的字段；`nil` 表示不改。
///
/// App 按「恢复 → 改内容 → 暂停」的顺序在一次保存里执行；恢复时暂停期间的日期不补记，下一期推到今天或之后。
/// 改了下一期或频率时，下一期成为新的排期起始日；改后的下一期是今天时当场记入这一期。
nonisolated struct VoiceRecurringRulePatch: Codable, Equatable, Sendable {
    /// 新的收支类型；修改时服务端保证同时给出匹配的分类。
    var type: VoiceEntryType?

    /// 新的每期金额。
    var amount: String?

    /// 币种的修改：不出现表示不变（只改 `amount` 时按记录现在的币种理解），等于账本币种表示改回账本币种，
    /// 其他代码表示改成这种外币（没给 `amount` 时原来的数字按新币种理解）。只有声明了 `foreign_currency` 能力时才会下发。
    var currency: String? = nil

    /// 新账户 UUID 字符串。
    var accountId: String?

    /// 新分类 key。
    var categoryId: String?

    /// 备注的修改方式。
    var note: VoiceTextPatch?

    /// 新的重复频率。
    var frequency: VoiceRecurringFrequency?

    /// 新的下一期 `YYYY-MM-DD`，不能早于今天。
    var nextDueDate: String?

    /// 结束日期的修改方式；清空表示一直重复。
    var endDate: VoiceTextPatch?

    /// `true` 暂停，`false` 恢复。
    var isPaused: Bool?

    private enum CodingKeys: String, CodingKey {
        case type, amount, accountId, categoryId, note, frequency, nextDueDate, endDate, isPaused, currency
    }

    /// 成员逐一初始化，全部默认不改。
    init(
        type: VoiceEntryType? = nil,
        amount: String? = nil,
        accountId: String? = nil,
        categoryId: String? = nil,
        note: VoiceTextPatch? = nil,
        frequency: VoiceRecurringFrequency? = nil,
        nextDueDate: String? = nil,
        endDate: VoiceTextPatch? = nil,
        isPaused: Bool? = nil
    ) {
        self.type = type
        self.amount = amount
        self.accountId = accountId
        self.categoryId = categoryId
        self.note = note
        self.frequency = frequency
        self.nextDueDate = nextDueDate
        self.endDate = endDate
        self.isPaused = isPaused
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decodeIfPresent(VoiceEntryType.self, forKey: .type)
        amount = try container.decodeIfPresent(String.self, forKey: .amount)
        currency = try container.decodeIfPresent(String.self, forKey: .currency)
        accountId = try container.decodeIfPresent(String.self, forKey: .accountId)
        categoryId = try container.decodeIfPresent(String.self, forKey: .categoryId)
        note = try VoiceTextPatch.decode(from: container, forKey: .note)
        frequency = try container.decodeIfPresent(VoiceRecurringFrequency.self, forKey: .frequency)
        nextDueDate = try container.decodeIfPresent(String.self, forKey: .nextDueDate)
        endDate = try VoiceTextPatch.decode(from: container, forKey: .endDate)
        isPaused = try container.decodeIfPresent(Bool.self, forKey: .isPaused)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(type, forKey: .type)
        try container.encodeIfPresent(amount, forKey: .amount)
        try container.encodeIfPresent(currency, forKey: .currency)
        try container.encodeIfPresent(accountId, forKey: .accountId)
        try container.encodeIfPresent(categoryId, forKey: .categoryId)
        try VoiceTextPatch.encode(note, to: &container, forKey: .note)
        try container.encodeIfPresent(frequency, forKey: .frequency)
        try container.encodeIfPresent(nextDueDate, forKey: .nextDueDate)
        try VoiceTextPatch.encode(endDate, to: &container, forKey: .endDate)
        try container.encodeIfPresent(isPaused, forKey: .isPaused)
    }
}

/// `update_recurring_rule` 的入参。
nonisolated struct VoiceUpdateRecurringRuleInput: Codable, Equatable, Sendable {
    /// 要修改的规则 UUID 字符串。
    var ruleId: String

    /// 要修改的字段。
    var patch: VoiceRecurringRulePatch
}

/// `delete_recurring_rule` 的入参。
nonisolated struct VoiceDeleteRecurringRuleInput: Codable, Equatable, Sendable {
    /// 要删除的规则 UUID 字符串。
    var ruleId: String
}

/// 订阅的查询条件；所有条件取交集，`nil` 表示不限制。
nonisolated struct VoiceSubscriptionFilter: Codable, Equatable, Sendable {
    /// 订阅分类列表。
    var categories: [VoiceSubscriptionCategory]?

    /// 订阅状态列表。
    var statuses: [VoiceSubscriptionPhase]?

    /// 名称或备注中包含的关键词。
    var keyword: String?

    /// 成员逐一初始化，全部默认不限制。
    init(
        categories: [VoiceSubscriptionCategory]? = nil,
        statuses: [VoiceSubscriptionPhase]? = nil,
        keyword: String? = nil
    ) {
        self.categories = categories
        self.statuses = statuses
        self.keyword = keyword
    }
}

/// `search_subscriptions` 的入参。
nonisolated struct VoiceSearchSubscriptionsInput: Codable, Equatable, Sendable {
    /// 查询条件。
    var filter: VoiceSubscriptionFilter

    /// 最多返回的条数，1～20。
    var limit: Int
}

/// 新建订阅时的自动记账设置。
nonisolated struct VoiceSubscriptionBookkeeping: Codable, Equatable, Sendable {
    /// 启用中的账户 UUID 字符串。
    var accountId: String

    /// 支出分类 key；为 `nil` 时按订阅分类选，编码为 `null`。
    var categoryId: String?

    private enum CodingKeys: String, CodingKey {
        case accountId, categoryId
    }

    /// 成员逐一初始化。
    init(accountId: String, categoryId: String?) {
        self.accountId = accountId
        self.categoryId = categoryId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accountId = try container.decode(String.self, forKey: .accountId)
        categoryId = try container.decodeIfPresent(String.self, forKey: .categoryId)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(accountId, forKey: .accountId)
        // 契约要求可空字段必须出现，没有值时为 null
        try container.encode(categoryId, forKey: .categoryId)
    }
}

/// `create_subscription` 的入参；服务端已补齐默认值并核对账户、分类。
nonisolated struct VoiceCreateSubscriptionInput: Codable, Equatable, Sendable {
    /// 服务名称，最多 40 字。
    var name: String

    /// 每期金额，大于零的十进制字符串。
    var amount: String

    /// 用户说的外币 ISO 4217 代码，此时 `amount` 是原币金额，由 App 按本机汇率折成账本币种；
    /// 为空表示按账本币种记。只有声明了 `foreign_currency` 能力时服务端才会下发。
    var currency: String? = nil

    /// 扣费周期；服务端只会下发每周、每月、每季度、每年。
    var frequency: VoiceRecurringFrequency

    /// 订阅分类。
    var category: VoiceSubscriptionCategory

    /// 扣费渠道。
    var channel: VoiceSubscriptionChannel

    /// 订阅中或试用中；服务端不会下发已取消。
    var status: VoiceSubscriptionStatus

    /// 下次扣费日 `YYYY-MM-DD`，不早于今天；试用中是试用结束、开始扣费的那天。
    var nextChargeDate: String

    /// 扣费前几天提醒，0～30；不提醒时为 `nil`，编码为 `null`。
    var reminderDaysBefore: Int?

    /// 备注，最多 30 字；没有时为 `nil`，编码为 `null`。
    var note: String?

    /// 自动记账；不自动记账时为 `nil`，编码为 `null`。
    var bookkeeping: VoiceSubscriptionBookkeeping?

    /// 由 AI 推断或取了默认值的字段。
    var inferredFields: [VoiceSubscriptionInferredField]

    private enum CodingKeys: String, CodingKey {
        case name, amount, frequency, category, channel, status, nextChargeDate, reminderDaysBefore, note, currency
        case bookkeeping, inferredFields
    }

    /// 成员逐一初始化。
    init(
        name: String,
        amount: String,
        frequency: VoiceRecurringFrequency,
        category: VoiceSubscriptionCategory,
        channel: VoiceSubscriptionChannel,
        status: VoiceSubscriptionStatus,
        nextChargeDate: String,
        reminderDaysBefore: Int?,
        note: String?,
        bookkeeping: VoiceSubscriptionBookkeeping?,
        inferredFields: [VoiceSubscriptionInferredField]
    ) {
        self.name = name
        self.amount = amount
        self.frequency = frequency
        self.category = category
        self.channel = channel
        self.status = status
        self.nextChargeDate = nextChargeDate
        self.reminderDaysBefore = reminderDaysBefore
        self.note = note
        self.bookkeeping = bookkeeping
        self.inferredFields = inferredFields
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        amount = try container.decode(String.self, forKey: .amount)
        currency = try container.decodeIfPresent(String.self, forKey: .currency)
        frequency = try container.decode(VoiceRecurringFrequency.self, forKey: .frequency)
        category = try container.decode(VoiceSubscriptionCategory.self, forKey: .category)
        channel = try container.decode(VoiceSubscriptionChannel.self, forKey: .channel)
        status = try container.decode(VoiceSubscriptionStatus.self, forKey: .status)
        nextChargeDate = try container.decode(String.self, forKey: .nextChargeDate)
        reminderDaysBefore = try container.decodeIfPresent(Int.self, forKey: .reminderDaysBefore)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        bookkeeping = try container.decodeIfPresent(VoiceSubscriptionBookkeeping.self, forKey: .bookkeeping)
        inferredFields = try container.decodeIfPresent([VoiceSubscriptionInferredField].self, forKey: .inferredFields) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(amount, forKey: .amount)
        try container.encodeIfPresent(currency, forKey: .currency)
        try container.encode(frequency, forKey: .frequency)
        try container.encode(category, forKey: .category)
        try container.encode(channel, forKey: .channel)
        try container.encode(status, forKey: .status)
        try container.encode(nextChargeDate, forKey: .nextChargeDate)
        // 契约要求可空字段必须出现，没有值时为 null
        try container.encode(reminderDaysBefore, forKey: .reminderDaysBefore)
        try container.encode(note, forKey: .note)
        try container.encode(bookkeeping, forKey: .bookkeeping)
        try container.encode(inferredFields, forKey: .inferredFields)
    }
}

/// `update_subscription` 打开或修改自动记账时的设置；`nil` 表示沿用原来的。
nonisolated struct VoiceSubscriptionBookkeepingPatch: Codable, Equatable, Sendable {
    /// 新的账户 UUID 字符串；从关闭到打开时服务端保证给出。
    var accountId: String?

    /// 新的支出分类 key。
    var categoryId: String?

    /// 成员逐一初始化，全部默认沿用原来的。
    init(accountId: String? = nil, categoryId: String? = nil) {
        self.accountId = accountId
        self.categoryId = categoryId
    }
}

/// `update_subscription` 中要修改的字段；`nil` 表示不改。
///
/// App 在一次保存里完成，任一项不合法时什么都不改。
nonisolated struct VoiceSubscriptionPatch: Codable, Equatable, Sendable {
    /// 新名称。
    var name: String?

    /// 新的每期金额。
    var amount: String?

    /// 币种的修改：不出现表示不变（只改 `amount` 时按记录现在的币种理解），等于账本币种表示改回账本币种，
    /// 其他代码表示改成这种外币（没给 `amount` 时原来的数字按新币种理解）。只有声明了 `foreign_currency` 能力时才会下发。
    var currency: String? = nil

    /// 新的扣费周期。
    var frequency: VoiceRecurringFrequency?

    /// 新的订阅分类。
    var category: VoiceSubscriptionCategory?

    /// 新的扣费渠道。
    var channel: VoiceSubscriptionChannel?

    /// 新状态：恢复订阅、改成试用中或取消。
    var status: VoiceSubscriptionStatus?

    /// 新的下次扣费日 `YYYY-MM-DD`（试用中为试用结束日），不早于今天。
    var nextChargeDate: String?

    /// 取消后还能用到哪天 `YYYY-MM-DD`；只和取消一起出现。
    var accessEndDate: String?

    /// 扣费提醒的修改方式；清空表示不再提醒。
    var reminderDaysBefore: VoiceNullablePatch<Int>?

    /// 备注的修改方式。
    var note: VoiceTextPatch?

    /// 自动记账的修改方式：设为新值表示打开或修改，清空表示关闭。
    var bookkeeping: VoiceNullablePatch<VoiceSubscriptionBookkeepingPatch>?

    /// 关闭自动记账时是否把那条周期记账留下变成普通的周期记账。
    var keepsRecurringRule: Bool?

    private enum CodingKeys: String, CodingKey {
        case name, amount, frequency, category, channel, status, nextChargeDate, accessEndDate, currency
        case reminderDaysBefore, note, bookkeeping, keepsRecurringRule
    }

    /// 成员逐一初始化，全部默认不改。
    init(
        name: String? = nil,
        amount: String? = nil,
        frequency: VoiceRecurringFrequency? = nil,
        category: VoiceSubscriptionCategory? = nil,
        channel: VoiceSubscriptionChannel? = nil,
        status: VoiceSubscriptionStatus? = nil,
        nextChargeDate: String? = nil,
        accessEndDate: String? = nil,
        reminderDaysBefore: VoiceNullablePatch<Int>? = nil,
        note: VoiceTextPatch? = nil,
        bookkeeping: VoiceNullablePatch<VoiceSubscriptionBookkeepingPatch>? = nil,
        keepsRecurringRule: Bool? = nil
    ) {
        self.name = name
        self.amount = amount
        self.frequency = frequency
        self.category = category
        self.channel = channel
        self.status = status
        self.nextChargeDate = nextChargeDate
        self.accessEndDate = accessEndDate
        self.reminderDaysBefore = reminderDaysBefore
        self.note = note
        self.bookkeeping = bookkeeping
        self.keepsRecurringRule = keepsRecurringRule
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        amount = try container.decodeIfPresent(String.self, forKey: .amount)
        currency = try container.decodeIfPresent(String.self, forKey: .currency)
        frequency = try container.decodeIfPresent(VoiceRecurringFrequency.self, forKey: .frequency)
        category = try container.decodeIfPresent(VoiceSubscriptionCategory.self, forKey: .category)
        channel = try container.decodeIfPresent(VoiceSubscriptionChannel.self, forKey: .channel)
        status = try container.decodeIfPresent(VoiceSubscriptionStatus.self, forKey: .status)
        nextChargeDate = try container.decodeIfPresent(String.self, forKey: .nextChargeDate)
        accessEndDate = try container.decodeIfPresent(String.self, forKey: .accessEndDate)
        reminderDaysBefore = try VoiceNullablePatch<Int>.decode(from: container, forKey: .reminderDaysBefore)
        note = try VoiceTextPatch.decode(from: container, forKey: .note)
        bookkeeping = try VoiceNullablePatch<VoiceSubscriptionBookkeepingPatch>.decode(from: container, forKey: .bookkeeping)
        keepsRecurringRule = try container.decodeIfPresent(Bool.self, forKey: .keepsRecurringRule)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(amount, forKey: .amount)
        try container.encodeIfPresent(currency, forKey: .currency)
        try container.encodeIfPresent(frequency, forKey: .frequency)
        try container.encodeIfPresent(category, forKey: .category)
        try container.encodeIfPresent(channel, forKey: .channel)
        try container.encodeIfPresent(status, forKey: .status)
        try container.encodeIfPresent(nextChargeDate, forKey: .nextChargeDate)
        try container.encodeIfPresent(accessEndDate, forKey: .accessEndDate)
        try VoiceNullablePatch<Int>.encode(reminderDaysBefore, to: &container, forKey: .reminderDaysBefore)
        try VoiceTextPatch.encode(note, to: &container, forKey: .note)
        try VoiceNullablePatch<VoiceSubscriptionBookkeepingPatch>.encode(bookkeeping, to: &container, forKey: .bookkeeping)
        try container.encodeIfPresent(keepsRecurringRule, forKey: .keepsRecurringRule)
    }
}

/// `update_subscription` 的入参。
nonisolated struct VoiceUpdateSubscriptionInput: Codable, Equatable, Sendable {
    /// 要修改的订阅 UUID 字符串。
    var subscriptionId: String

    /// 要修改的字段。
    var patch: VoiceSubscriptionPatch
}

/// `delete_subscription` 的入参。
nonisolated struct VoiceDeleteSubscriptionInput: Codable, Equatable, Sendable {
    /// 要删除的订阅 UUID 字符串。
    var subscriptionId: String

    /// 打开了自动记账时，是否把那条周期记账留下变成普通的周期记账；`false` 时一起删掉。
    var keepsRecurringRule: Bool
}

/// 服务端下发的一次工具调用；App 执行后要把它原样放回事件中回传。
nonisolated enum VoiceToolCall: Codable, Equatable, Sendable {
    /// 查询流水。
    case searchTransactions(id: String, input: VoiceSearchTransactionsInput)

    /// 汇总流水。
    case summarizeTransactions(id: String, input: VoiceSummarizeTransactionsInput)

    /// 新增流水。
    case createTransaction(id: String, input: VoiceCreateTransactionInput)

    /// 修改流水。
    case updateTransaction(id: String, input: VoiceUpdateTransactionInput)

    /// 删除流水。
    case deleteTransaction(id: String, input: VoiceDeleteTransactionInput)

    /// 调整账户余额。
    case adjustBalance(id: String, input: VoiceAdjustBalanceInput)

    /// 转账；只有一边账户时为单边余额调整。
    case transfer(id: String, input: VoiceTransferInput)

    /// 新建账户。
    case createAccount(id: String, input: VoiceCreateAccountInput)

    /// 修改账户。
    case updateAccount(id: String, input: VoiceUpdateAccountInput)

    /// 删除账户。
    case deleteAccount(id: String, input: VoiceDeleteAccountInput)

    /// 查询周期记账。
    case searchRecurringRules(id: String, input: VoiceSearchRecurringRulesInput)

    /// 新建周期记账。
    case createRecurringRule(id: String, input: VoiceCreateRecurringRuleInput)

    /// 修改、暂停或恢复周期记账。
    case updateRecurringRule(id: String, input: VoiceUpdateRecurringRuleInput)

    /// 删除周期记账。
    case deleteRecurringRule(id: String, input: VoiceDeleteRecurringRuleInput)

    /// 查询订阅。
    case searchSubscriptions(id: String, input: VoiceSearchSubscriptionsInput)

    /// 新建订阅。
    case createSubscription(id: String, input: VoiceCreateSubscriptionInput)

    /// 修改、取消或恢复订阅。
    case updateSubscription(id: String, input: VoiceUpdateSubscriptionInput)

    /// 删除订阅。
    case deleteSubscription(id: String, input: VoiceDeleteSubscriptionInput)

    /// 调用 id，在整个会话内唯一。
    var id: String {
        switch self {
        case let .searchTransactions(id, _), let .summarizeTransactions(id, _),
             let .createTransaction(id, _), let .updateTransaction(id, _), let .deleteTransaction(id, _),
             let .adjustBalance(id, _), let .transfer(id, _),
             let .createAccount(id, _), let .updateAccount(id, _), let .deleteAccount(id, _),
             let .searchRecurringRules(id, _), let .createRecurringRule(id, _),
             let .updateRecurringRule(id, _), let .deleteRecurringRule(id, _),
             let .searchSubscriptions(id, _), let .createSubscription(id, _),
             let .updateSubscription(id, _), let .deleteSubscription(id, _):
            id
        }
    }

    /// 工具名称。
    var name: VoiceToolName {
        switch self {
        case .searchTransactions: .searchTransactions
        case .summarizeTransactions: .summarizeTransactions
        case .createTransaction: .createTransaction
        case .updateTransaction: .updateTransaction
        case .deleteTransaction: .deleteTransaction
        case .adjustBalance: .adjustBalance
        case .transfer: .transfer
        case .createAccount: .createAccount
        case .updateAccount: .updateAccount
        case .deleteAccount: .deleteAccount
        case .searchRecurringRules: .searchRecurringRules
        case .createRecurringRule: .createRecurringRule
        case .updateRecurringRule: .updateRecurringRule
        case .deleteRecurringRule: .deleteRecurringRule
        case .searchSubscriptions: .searchSubscriptions
        case .createSubscription: .createSubscription
        case .updateSubscription: .updateSubscription
        case .deleteSubscription: .deleteSubscription
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, input
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        switch try container.decode(VoiceToolName.self, forKey: .name) {
        case .searchTransactions:
            self = try .searchTransactions(id: id, input: container.decode(VoiceSearchTransactionsInput.self, forKey: .input))
        case .summarizeTransactions:
            self = try .summarizeTransactions(id: id, input: container.decode(VoiceSummarizeTransactionsInput.self, forKey: .input))
        case .createTransaction:
            self = try .createTransaction(id: id, input: container.decode(VoiceCreateTransactionInput.self, forKey: .input))
        case .updateTransaction:
            self = try .updateTransaction(id: id, input: container.decode(VoiceUpdateTransactionInput.self, forKey: .input))
        case .deleteTransaction:
            self = try .deleteTransaction(id: id, input: container.decode(VoiceDeleteTransactionInput.self, forKey: .input))
        case .adjustBalance:
            self = try .adjustBalance(id: id, input: container.decode(VoiceAdjustBalanceInput.self, forKey: .input))
        case .transfer:
            self = try .transfer(id: id, input: container.decode(VoiceTransferInput.self, forKey: .input))
        case .createAccount:
            self = try .createAccount(id: id, input: container.decode(VoiceCreateAccountInput.self, forKey: .input))
        case .updateAccount:
            self = try .updateAccount(id: id, input: container.decode(VoiceUpdateAccountInput.self, forKey: .input))
        case .deleteAccount:
            self = try .deleteAccount(id: id, input: container.decode(VoiceDeleteAccountInput.self, forKey: .input))
        case .searchRecurringRules:
            self = try .searchRecurringRules(id: id, input: container.decode(VoiceSearchRecurringRulesInput.self, forKey: .input))
        case .createRecurringRule:
            self = try .createRecurringRule(id: id, input: container.decode(VoiceCreateRecurringRuleInput.self, forKey: .input))
        case .updateRecurringRule:
            self = try .updateRecurringRule(id: id, input: container.decode(VoiceUpdateRecurringRuleInput.self, forKey: .input))
        case .deleteRecurringRule:
            self = try .deleteRecurringRule(id: id, input: container.decode(VoiceDeleteRecurringRuleInput.self, forKey: .input))
        case .searchSubscriptions:
            self = try .searchSubscriptions(id: id, input: container.decode(VoiceSearchSubscriptionsInput.self, forKey: .input))
        case .createSubscription:
            self = try .createSubscription(id: id, input: container.decode(VoiceCreateSubscriptionInput.self, forKey: .input))
        case .updateSubscription:
            self = try .updateSubscription(id: id, input: container.decode(VoiceUpdateSubscriptionInput.self, forKey: .input))
        case .deleteSubscription:
            self = try .deleteSubscription(id: id, input: container.decode(VoiceDeleteSubscriptionInput.self, forKey: .input))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        switch self {
        case let .searchTransactions(_, input): try container.encode(input, forKey: .input)
        case let .summarizeTransactions(_, input): try container.encode(input, forKey: .input)
        case let .createTransaction(_, input): try container.encode(input, forKey: .input)
        case let .updateTransaction(_, input): try container.encode(input, forKey: .input)
        case let .deleteTransaction(_, input): try container.encode(input, forKey: .input)
        case let .adjustBalance(_, input): try container.encode(input, forKey: .input)
        case let .transfer(_, input): try container.encode(input, forKey: .input)
        case let .createAccount(_, input): try container.encode(input, forKey: .input)
        case let .updateAccount(_, input): try container.encode(input, forKey: .input)
        case let .deleteAccount(_, input): try container.encode(input, forKey: .input)
        case let .searchRecurringRules(_, input): try container.encode(input, forKey: .input)
        case let .createRecurringRule(_, input): try container.encode(input, forKey: .input)
        case let .updateRecurringRule(_, input): try container.encode(input, forKey: .input)
        case let .deleteRecurringRule(_, input): try container.encode(input, forKey: .input)
        case let .searchSubscriptions(_, input): try container.encode(input, forKey: .input)
        case let .createSubscription(_, input): try container.encode(input, forKey: .input)
        case let .updateSubscription(_, input): try container.encode(input, forKey: .input)
        case let .deleteSubscription(_, input): try container.encode(input, forKey: .input)
        }
    }
}

// MARK: - 工具执行结果（App → 服务端）

/// 工具执行失败的原因。
nonisolated enum VoiceToolErrorCode: String, Codable, Equatable, Sendable {
    /// 流水、账户、周期记账或订阅不存在。
    case notFound = "not_found"

    /// 余额调整，或已停用账户下的流水，不能修改、删除；或要操作的账户已停用；
    /// 或周期记账归订阅管、要改订阅；或订阅的状态、周期来自更新的版本。
    case notEditable = "not_editable"

    /// 参数不合法，例如账户已停用、分类已删除、日期无效、调整后余额与当前相同，
    /// 或周期记账的下一期早于今天、结束日期早于下一期。
    case invalidInput = "invalid_input"

    /// 停用账户时余额不为 0。
    case balanceNotZero = "balance_not_zero"

    /// 删除账户时账户还有流水。
    case hasTransactions = "has_transactions"

    /// 用户说的外币本机还没有汇率（从来没联网取到过），记不成；模型应请用户联网后再试或在 App 里手动记。
    case exchangeRateUnavailable = "exchange_rate_unavailable"

    /// 免费版新建订阅或周期记账已到上限（见 `MembershipLimits`），这次没有新建；开通会员后不限。
    case membershipRequired = "membership_required"

    /// 其他本地错误，例如保存失败。
    case failed
}

/// 查询结果中的一笔流水。
nonisolated struct VoiceTransactionItem: Encodable, Equatable, Sendable {
    /// 流水 UUID 字符串。
    var id: String

    /// 记账日 `YYYY-MM-DD`。
    var date: String

    /// 收支类型。
    var type: VoiceEntryType

    /// 金额，十进制字符串。
    var amount: String

    /// 外币记录的原币金额（十进制字符串），`amount` 是折算后的账本币种金额；普通记录为 `nil`，编码时省略。
    var originalAmount: String? = nil

    /// 外币记录的原币代码（大写 ISO 4217）；普通记录为 `nil`，编码时省略。
    var originalCurrency: String? = nil

    /// 分类 key。
    var categoryId: String

    /// 账户 UUID 字符串。
    var accountId: String

    /// 标题与备注，最多 200 字；没有时编码为 `null`。
    var note: String?

    /// 是否可以修改、删除；已停用账户下的流水为 `false`。
    var isEditable: Bool

    /// 由周期记账自动记入时为规则 UUID 字符串，手动记的为 `nil`，编码为 `null`。
    ///
    /// 模型据此区分「改这一笔」和「改以后每期」：改单笔用 `update_transaction`，改规则用 `update_recurring_rule`。
    var recurringRuleId: String?

    private enum CodingKeys: String, CodingKey {
        case id, date, type, amount, categoryId, accountId, note, isEditable, recurringRuleId, originalAmount, originalCurrency
    }

    /// 成员逐一初始化。
    init(
        id: String,
        date: String,
        type: VoiceEntryType,
        amount: String,
        categoryId: String,
        accountId: String,
        note: String?,
        isEditable: Bool,
        recurringRuleId: String? = nil
    ) {
        self.id = id
        self.date = date
        self.type = type
        self.amount = amount
        self.categoryId = categoryId
        self.accountId = accountId
        self.note = note
        self.isEditable = isEditable
        self.recurringRuleId = recurringRuleId
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(date, forKey: .date)
        try container.encode(type, forKey: .type)
        try container.encode(amount, forKey: .amount)
        try container.encodeIfPresent(originalAmount, forKey: .originalAmount)
        try container.encodeIfPresent(originalCurrency, forKey: .originalCurrency)
        try container.encode(categoryId, forKey: .categoryId)
        try container.encode(accountId, forKey: .accountId)
        try container.encode(note, forKey: .note)
        try container.encode(isEditable, forKey: .isEditable)
        try container.encode(recurringRuleId, forKey: .recurringRuleId)
    }
}

/// 查询结果中的一条周期记账规则。
nonisolated struct VoiceRecurringRuleItem: Encodable, Equatable, Sendable {
    /// 规则 UUID 字符串。
    var id: String

    /// 收支类型。
    var type: VoiceEntryType

    /// 每期金额，十进制字符串。
    var amount: String

    /// 外币记录的原币金额（十进制字符串），`amount` 是折算后的账本币种金额；普通记录为 `nil`，编码时省略。
    var originalAmount: String? = nil

    /// 外币记录的原币代码（大写 ISO 4217）；普通记录为 `nil`，编码时省略。
    var originalCurrency: String? = nil

    /// 分类 key。
    var categoryId: String

    /// 账户 UUID 字符串。
    var accountId: String

    /// 备注，最多 200 字；没有时编码为 `null`。
    var note: String?

    /// 重复频率。
    var frequency: VoiceRecurringFrequency

    /// 下一期 `YYYY-MM-DD`；已结束的规则晚于结束日期。
    var nextDueDate: String

    /// 结束日期 `YYYY-MM-DD`；一直重复时编码为 `null`。
    var endDate: String?

    /// 规则状态。
    var status: VoiceRecurringRuleStatus

    /// 订阅打开自动记账时建的规则为订阅 UUID 字符串，否则为 `nil`，编码为 `null`。
    ///
    /// 这样的规则不能单独修改、暂停，模型据此改用 `update_subscription`。
    var subscriptionId: String? = nil

    private enum CodingKeys: String, CodingKey {
        case id, type, amount, categoryId, accountId, note, frequency, nextDueDate, endDate, status, subscriptionId, originalAmount, originalCurrency
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(type, forKey: .type)
        try container.encode(amount, forKey: .amount)
        try container.encodeIfPresent(originalAmount, forKey: .originalAmount)
        try container.encodeIfPresent(originalCurrency, forKey: .originalCurrency)
        try container.encode(categoryId, forKey: .categoryId)
        try container.encode(accountId, forKey: .accountId)
        try container.encode(note, forKey: .note)
        try container.encode(frequency, forKey: .frequency)
        try container.encode(nextDueDate, forKey: .nextDueDate)
        try container.encode(endDate, forKey: .endDate)
        try container.encode(status, forKey: .status)
        try container.encode(subscriptionId, forKey: .subscriptionId)
    }
}

/// 查询结果中的一条订阅。
nonisolated struct VoiceSubscriptionItem: Encodable, Equatable, Sendable {
    /// 订阅 UUID 字符串。
    var id: String

    /// 名称，最多 40 字。
    var name: String

    /// 每期金额，十进制字符串。
    var amount: String

    /// 外币记录的原币金额（十进制字符串），`amount` 是折算后的账本币种金额；普通记录为 `nil`，编码时省略。
    var originalAmount: String? = nil

    /// 外币记录的原币代码（大写 ISO 4217）；普通记录为 `nil`，编码时省略。
    var originalCurrency: String? = nil

    /// 扣费周期；这一版不认识时为 `nil`，编码为 `null`。
    var frequency: VoiceRecurringFrequency?

    /// 订阅分类。
    var category: VoiceSubscriptionCategory

    /// 扣费渠道。
    var channel: VoiceSubscriptionChannel

    /// 当前状态。
    var status: VoiceSubscriptionPhase

    /// 订阅中为下次扣费日，试用中为试用结束日，其余为 `nil`，编码为 `null`。
    var nextChargeDate: String?

    /// 已取消、已到期的还能用到哪天；没记时编码为 `null`。
    var accessEndDate: String?

    /// 扣费前几天提醒；不提醒时编码为 `null`。
    var reminderDaysBefore: Int?

    /// 备注，最多 200 字；没有时编码为 `null`。
    var note: String?

    /// 打开了自动记账时为它管的规则 UUID 字符串；没打开时编码为 `null`。
    var recurringRuleId: String?

    private enum CodingKeys: String, CodingKey {
        case id, name, amount, frequency, category, channel, status, nextChargeDate, accessEndDate, originalAmount, originalCurrency
        case reminderDaysBefore, note, recurringRuleId
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(amount, forKey: .amount)
        try container.encodeIfPresent(originalAmount, forKey: .originalAmount)
        try container.encodeIfPresent(originalCurrency, forKey: .originalCurrency)
        try container.encode(frequency, forKey: .frequency)
        try container.encode(category, forKey: .category)
        try container.encode(channel, forKey: .channel)
        try container.encode(status, forKey: .status)
        try container.encode(nextChargeDate, forKey: .nextChargeDate)
        try container.encode(accessEndDate, forKey: .accessEndDate)
        try container.encode(reminderDaysBefore, forKey: .reminderDaysBefore)
        try container.encode(note, forKey: .note)
        try container.encode(recurringRuleId, forKey: .recurringRuleId)
    }
}

/// 一次工具执行的输出。
nonisolated enum VoiceToolOutput: Encodable, Equatable, Sendable {
    /// 执行失败。
    case failure(VoiceToolErrorCode)

    /// 查询成功：符合条件的总笔数与按记账日倒序的前若干笔。
    case searchResult(total: Int, items: [VoiceTransactionItem])

    /// 查询时没有完全符合条件的流水，这是最接近的几笔（最接近的在前），编码为带 `isApproximate: true` 的查询结果，
    /// `total` 为笔数。只有声明了 `approximate_search` 的版本才会返回，服务端据此让模型请用户挑，不直接改或删。
    case approximateSearchResult(items: [VoiceTransactionItem])

    /// 汇总成功。
    case summary(count: Int, expenseTotal: String, incomeTotal: String)

    /// 新增成功，携带新流水、新转账流水或新账户的 UUID 字符串。
    case created(id: String)

    /// 余额调整成功，携带调整前后的余额（带符号的十进制字符串）。
    case balanceAdjusted(before: String, after: String)

    /// 修改或删除成功。
    case succeeded

    /// 周期记账查询成功：符合条件的总条数与按列表顺序排列的前若干条。
    case recurringRuleSearchResult(total: Int, items: [VoiceRecurringRuleItem])

    /// 周期记账新建或修改成功：规则 UUID、保存后的状态与下一期，以及当场记入的流水 UUID（下一期是今天时才有）。
    case recurringRuleSaved(
        id: String,
        status: VoiceRecurringRuleStatus,
        nextDueDate: String,
        recordedTransactionIds: [String]
    )

    /// 订阅查询成功：符合条件的总条数、订阅中的每月与每年合计，以及按列表顺序排列的前若干条。
    case subscriptionSearchResult(total: Int, monthlyTotal: String, yearlyTotal: String, items: [VoiceSubscriptionItem])

    /// 订阅新建或修改成功：订阅 UUID、保存后的状态与下次扣费日、它管的规则，以及自动记账当场记入的流水 UUID。
    case subscriptionSaved(
        id: String,
        status: VoiceSubscriptionPhase,
        nextChargeDate: String?,
        recurringRuleId: String?,
        recordedTransactionIds: [String]
    )

    /// 是否执行成功。
    var isSuccess: Bool {
        if case .failure = self { return false }
        return true
    }

    private enum CodingKeys: String, CodingKey {
        case ok, code, total, items, isApproximate, count, expenseTotal, incomeTotal, id, balanceBefore, balanceAfter
        case status, nextDueDate, recordedTransactionIds
        case monthlyTotal, yearlyTotal, nextChargeDate, recurringRuleId
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isSuccess, forKey: .ok)
        switch self {
        case let .failure(code):
            try container.encode(code, forKey: .code)
        case let .searchResult(total, items):
            try container.encode(total, forKey: .total)
            try container.encode(items, forKey: .items)
        case let .approximateSearchResult(items):
            try container.encode(items.count, forKey: .total)
            try container.encode(items, forKey: .items)
            try container.encode(true, forKey: .isApproximate)
        case let .summary(count, expenseTotal, incomeTotal):
            try container.encode(count, forKey: .count)
            try container.encode(expenseTotal, forKey: .expenseTotal)
            try container.encode(incomeTotal, forKey: .incomeTotal)
        case let .created(id):
            try container.encode(id, forKey: .id)
        case let .balanceAdjusted(before, after):
            try container.encode(before, forKey: .balanceBefore)
            try container.encode(after, forKey: .balanceAfter)
        case .succeeded:
            break
        case let .recurringRuleSearchResult(total, items):
            try container.encode(total, forKey: .total)
            try container.encode(items, forKey: .items)
        case let .recurringRuleSaved(id, status, nextDueDate, recordedTransactionIds):
            try container.encode(id, forKey: .id)
            try container.encode(status, forKey: .status)
            try container.encode(nextDueDate, forKey: .nextDueDate)
            try container.encode(recordedTransactionIds, forKey: .recordedTransactionIds)
        case let .subscriptionSearchResult(total, monthlyTotal, yearlyTotal, items):
            try container.encode(total, forKey: .total)
            try container.encode(monthlyTotal, forKey: .monthlyTotal)
            try container.encode(yearlyTotal, forKey: .yearlyTotal)
            try container.encode(items, forKey: .items)
        case let .subscriptionSaved(id, status, nextChargeDate, recurringRuleId, recordedTransactionIds):
            try container.encode(id, forKey: .id)
            try container.encode(status, forKey: .status)
            try container.encode(nextChargeDate, forKey: .nextChargeDate)
            try container.encode(recurringRuleId, forKey: .recurringRuleId)
            try container.encode(recordedTransactionIds, forKey: .recordedTransactionIds)
        }
    }
}

/// 一次工具执行结果，`name` 必须与对应调用一致。
nonisolated struct VoiceToolResult: Encodable, Equatable, Sendable {
    /// 对应的调用 id。
    var toolCallId: String

    /// 对应的工具名称。
    var name: VoiceToolName

    /// 执行输出。
    var output: VoiceToolOutput
}

// MARK: - 会话事件、请求与响应

/// 会话中的一条事件，按发生顺序排列；每个工具调用后面紧跟它的执行结果。
nonisolated enum VoiceSessionEvent: Encodable, Equatable, Sendable {
    /// 用户说的话；点选候选项时为该项的 label，并带上候选项 id。
    case user(text: String, selectedOptionId: String?)

    /// 带图片的一句话；只保留到这一轮结束，或这一轮的追问得到回答为止，之后换成不带图片的 `user`。
    /// 快捷指令截图记账时带 `screenshot`，服务端用自己的默认说明代替 `text`。
    case userWithImages(text: String, images: [VoiceSessionImage], screenshot: VoiceScreenshotRequest? = nil)

    /// 之前轮次的回复、追问或 App 本地生成的结果提示。
    case assistant(text: String)

    /// 服务端下发、App 已执行的工具调用。
    case toolCall(VoiceToolCall)

    /// 工具执行结果。
    case toolResult(VoiceToolResult)

    /// 是不是带图片的一句话。
    var hasImages: Bool {
        if case .userWithImages = self { return true }
        return false
    }

    private enum CodingKeys: String, CodingKey {
        case kind, text, selectedOptionId, images, screenshot, toolCall, toolResult
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .user(text, selectedOptionId):
            try container.encode("user", forKey: .kind)
            try container.encode(text, forKey: .text)
            try container.encodeIfPresent(selectedOptionId, forKey: .selectedOptionId)
        case let .userWithImages(text, images, screenshot):
            try container.encode("user", forKey: .kind)
            try container.encode(text, forKey: .text)
            try container.encode(images, forKey: .images)
            try container.encodeIfPresent(screenshot, forKey: .screenshot)
        case let .assistant(text):
            try container.encode("assistant", forKey: .kind)
            try container.encode(text, forKey: .text)
        case let .toolCall(call):
            try container.encode("tool_call", forKey: .kind)
            try container.encode(call, forKey: .toolCall)
        case let .toolResult(result):
            try container.encode("tool_result", forKey: .kind)
            try container.encode(result, forKey: .toolResult)
        }
    }
}

/// 随一句话发给 AI 服务的一张图片。
nonisolated struct VoiceSessionImage: Encodable, Equatable, Sendable {
    /// 图片内容的 base64 编码，不含 `data:` 前缀。
    var data: String

    /// 图片类型。
    var mediaType: String
}

/// 快捷指令截图记账随图发的标记，编码成空对象：服务端看到它，就用自己的默认说明代替 `text`。
nonisolated struct VoiceScreenshotRequest: Encodable, Equatable, Sendable {}

/// 上下文中的一个账户。
nonisolated struct VoiceAccountOption: Encodable, Equatable, Sendable {
    /// 账户 UUID 字符串。
    var id: String

    /// 账户名称，最多 50 字。
    var name: String

    /// 是否可以新增或改入流水。
    var isActive: Bool

    /// 账户类型，即 `AccountType.rawValue`，最多 32 字；服务端不认识的类型按资产处理。
    var type: String

    /// 当前余额，带符号、最多两位小数的十进制字符串；信用卡、负债为欠款金额。
    ///
    /// 服务端据此回答余额、总资产等问题，每一步都要按本地最新余额发送。
    var balance: String

    /// 最近一次手动记收支的日期 `YYYY-MM-DD`（按记录时间），见 `VoiceSessionContext.lastUsedDates(in:timeZone:)`；
    /// 没记过时不发送。
    ///
    /// 用户说的名称能对上几个账户（只说「招行」，储蓄卡、信用卡都有）时，模型选最近用的那张，不再追问。
    /// 老版本服务端不认识这个字段，会直接忽略。
    var lastUsedDate: String? = nil

    /// 用户关掉了这个账户的「计入净资产」时为 `true`，计入时不发送。
    ///
    /// 服务端据此把它排除在资产、负债、净资产合计之外；目前的服务端还不认识这个字段，会直接忽略，合计里仍算着它。
    var excludedFromNetWorth: Bool? = nil

    /// 外币账户自己的币种（ISO 4217，例如 `EUR`）；普通账户不发送。外币账户的 `balance` 按这个币种记。
    ///
    /// 服务端据此告诉模型这是外币账户：报余额写这个币种，往里记收支时 `currency` 填它，转账金额按转出账户的币种。
    /// 老版本服务端不认识这个字段，会直接忽略。
    var currency: String? = nil

    /// 外币账户余额按本机今天的汇率折成账本币种的金额（十进制字符串）；普通账户、本机没有汇率时不发送。
    ///
    /// 服务端合计资产、负债、净资产时用它代替 `balance`；没有它的外币账户不算进合计。
    var convertedBalance: String? = nil

    /// 卡号后四位（1 到 4 位 ASCII 数字）；没设置的不发送。
    ///
    /// 付款截图里常写着「招商银行储蓄卡(1234)」，服务端据此按尾号选账户。老版本服务端不认识这个字段，会直接忽略。
    var lastFourDigits: String? = nil
}

/// 上下文中的一个分类；支出与收入下的 key 可能相同，需与 `type` 一起确定。
nonisolated struct VoiceCategoryOption: Encodable, Equatable, Sendable {
    /// 分类 key。
    var id: String

    /// 当前语言下的分类名称，最多 50 字。
    var name: String

    /// 所属收支方向。
    var type: VoiceEntryType
}

/// 向服务端声明的客户端能力；服务端只会下发声明过的工具。
nonisolated enum VoiceSessionCapability: String, Encodable, Equatable, Sendable {
    /// 账户工具：调整余额、转账、新建、修改、删除账户。声明后每个账户都必须带类型和余额。
    case accountTools = "account_tools"

    /// 周期记账工具：查询、新建、修改（含暂停、恢复）、删除周期记账。规则不放进上下文，由模型按需查询。
    case recurringTools = "recurring_tools"

    /// 订阅工具：查询、新建、修改（含取消、恢复、开关自动记账）、删除订阅。订阅不放进上下文，由模型按需查询；
    /// 声明后周期记账查询结果的每条规则都带 `subscriptionId`。
    case subscriptionTools = "subscription_tools"

    /// 外币：记账、周期记账、订阅的新建和修改可以带 `currency`（用户说的外币），由 App 按本机汇率折成账本币种；
    /// 声明后查询结果里的外币记录带 `originalAmount`、`originalCurrency`。
    case foreignCurrency = "foreign_currency"

    /// 外币账户：账户页能选币种新建外币账户（会员功能），上下文里外币账户带 `currency`、`convertedBalance`。
    /// 语音只建主货币账户；声明后用户要建外币账户时，服务端请用户到 App 里新建，不会建成主货币账户。
    case foreignAccounts = "foreign_accounts"

    /// 订阅的更多周期：新建、修改订阅时还可以是每两个月、每半年、每两年、每三年。
    /// 没声明的旧版本解码不了这几个值，服务端不会下发给它们。
    case subscriptionCycles = "subscription_cycles"

    /// 近似查询：流水查询一笔都不满足时，返回最接近的几笔并带 `isApproximate: true`，服务端让模型请用户挑。
    /// 关键词也按读音匹配，语音听成同音字也能查到。
    case approximateSearch = "approximate_search"

    /// 建议新分类：没有合适的分类时，`create_transaction` 可以带 `suggestedCategoryName`，
    /// 这笔照样记到「其他」，结果里提供一键新建这个分类并把这笔移过去。
    case categorySuggestions = "category_suggestions"

    /// 当前版本声明的能力；声明某项能力前，它对应的工具必须都能解码和执行。
    static let declared: [VoiceSessionCapability] = [
        .accountTools, .recurringTools, .subscriptionTools, .foreignCurrency, .foreignAccounts, .subscriptionCycles,
        .approximateSearch, .categorySuggestions
    ]
}

/// 一次请求：会话上下文与截至目前的全部事件。
nonisolated struct VoiceSessionTurnRequest: Encodable, Equatable, Sendable {
    /// 界面语言：目前只有 `zh-Hans` 或 `en`（繁体界面暂时发 `zh-Hans`，等服务端支持后再改发 `zh-Hant`），由 `VoiceSessionContext.localeCode(for:)` 换算。
    var locale: String

    /// 客户端支持的能力。
    var capabilities: [VoiceSessionCapability]

    /// 设备本地时刻，带时区偏移的 ISO 8601。
    var now: String

    /// 默认记账账户；没有时编码为 `null`。
    var defaultAccountId: String?

    /// 全部账户，最多 50 个。
    var accounts: [VoiceAccountOption]

    /// 未删除的分类，最多 100 个。
    var categories: [VoiceCategoryOption]

    /// 本次会话的全部事件，最多 80 条。
    var events: [VoiceSessionEvent]

    /// 账本币种，ISO 4217 三位大写字母；模型按它记账，用户说的货币单位不换算。总是编码，服务端不带时按 `CNY` 处理。
    var currency: String

    /// 手机所在地区新建账户时能选的机构（与添加账户页一致），语音新建账户时模型从里面挑；为空时不编码。
    ///
    /// 服务端不带这个字段时按大陆的银行、钱包处理；旧服务端不认识时直接忽略。
    var accountTemplates: [VoiceAccountTemplateOption] = []

    /// 用户亲手给商家或用途定过的分类、账户（「记住的习惯」）；为空时不编码。
    ///
    /// 和账户列表一样每一步按本地最新状态发送。老版本服务端不认识这个字段，会直接忽略。
    var noteHabits: [VoiceNoteHabit] = []

    /// 用户亲手给付款方式定过的账户；会话里有图片时才发送，为空时不编码。老版本服务端会直接忽略。
    var paymentHabits: [VoicePaymentHabit] = []

    /// 这一轮用户输入的来源；服务端只用来给点数明细里的扣点写标题（语音记账、截图记账等），不影响处理。为空时不编码。
    ///
    /// 老版本服务端不认识这个字段，会直接忽略。
    var source: VoiceInputSource? = nil

    private enum CodingKeys: String, CodingKey {
        case locale, capabilities, now, defaultAccountId, accounts, categories, events, currency, accountTemplates
        case noteHabits, paymentHabits, source
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(locale, forKey: .locale)
        try container.encode(capabilities, forKey: .capabilities)
        try container.encode(now, forKey: .now)
        try container.encode(defaultAccountId, forKey: .defaultAccountId)
        try container.encode(accounts, forKey: .accounts)
        try container.encode(categories, forKey: .categories)
        try container.encode(events, forKey: .events)
        try container.encode(currency, forKey: .currency)
        if !accountTemplates.isEmpty {
            try container.encode(accountTemplates, forKey: .accountTemplates)
        }
        if !noteHabits.isEmpty {
            try container.encode(noteHabits, forKey: .noteHabits)
        }
        if !paymentHabits.isEmpty {
            try container.encode(paymentHabits, forKey: .paymentHabits)
        }
        try container.encodeIfPresent(source, forKey: .source)
    }
}

/// 一轮 AI 记账的用户输入来自哪里，见 `VoiceSessionTurnRequest.source`。
///
/// 服务端把它记在这一轮扣点的流水上（`AICreditEntry.reason`），点数明细据此区分「语音记账」「截图记账」等。
nonisolated enum VoiceInputSource: String, Codable, Equatable, Sendable {
    /// 按住说话。
    case voice

    /// 打字，或点选追问的候选项。
    case text

    /// 在聊天页发图片（包括订阅页「截图导入」）。
    case image

    /// 快捷指令截图记账（敲两下手机背面）。
    case screenshot
}

/// 用户亲手给某个商家或用途定过的分类、账户，至少有一样；AI 优先照它选。
nonisolated struct VoiceNoteHabit: Encodable, Equatable, Sendable {
    /// 备注，多是商家或用途，例如「瑞幸」。
    var note: String

    /// 收支方向。
    var type: VoiceEntryType

    /// 用户给它选的分类 key，一定在这次发送的分类里；只定过账户、或分类不固定时不发送，AI 按这次的内容选。
    var categoryId: String? = nil

    /// 用户给它选的账户 UUID 字符串；就是默认记账账户、或没定过时不发送，由服务端按平常的规则选。
    var accountId: String? = nil
}

/// 用户亲手定过的：截图里写着某种付款方式时记到哪个账户。
nonisolated struct VoicePaymentHabit: Encodable, Equatable, Sendable {
    /// 截图里的付款方式，例如「招商银行(9999)」。
    var method: String

    /// 账户 UUID 字符串。
    var accountId: String
}

/// 新建账户时能选的一个机构。
nonisolated struct VoiceAccountTemplateOption: Encodable, Equatable, Sendable {
    /// 完整模板编号「类型.代码」，例如 `debitCard.chase`，即 `AccountTemplate.id`。
    var id: String

    /// App 里显示的机构名称，最多 50 字。
    var name: String
}

/// 追问时供用户点选的候选项。
nonisolated struct VoiceAskOption: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// 候选项 id，例如候选流水的 UUID 字符串。
    var id: String

    /// 展示文字。
    var label: String
}

/// 与工具调用一起下发的追问，例如「午饭 28，打车」中缺金额的那笔。
nonisolated struct VoiceFollowUpAsk: Decodable, Equatable, Sendable {
    /// 要问用户的问题。
    var question: String

    /// 供用户点选的候选项；可为空，表示只需语音回答。
    var options: [VoiceAskOption]

    private enum CodingKeys: String, CodingKey {
        case question, options
    }

    /// 创建追问。
    ///
    /// - Parameters:
    ///   - question: 要问用户的问题。
    ///   - options: 候选项。
    init(question: String, options: [VoiceAskOption] = []) {
        self.question = question
        self.options = options
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        question = try container.decode(String.self, forKey: .question)
        options = try container.decodeIfPresent([VoiceAskOption].self, forKey: .options) ?? []
    }
}

/// 一次响应。
nonisolated enum VoiceSessionTurnResponse: Decodable, Equatable, Sendable {
    /// 需要 App 依次执行的工具调用。
    ///
    /// `canFinishLocally` 为真且全部成功时在本地结束本轮；带 `followUpAsk` 且全部成功时直接显示追问、结束本轮，
    /// 两者都省去一次请求。有任一调用失败时都要带结果继续请求。
    case toolCalls([VoiceToolCall], canFinishLocally: Bool, followUpAsk: VoiceFollowUpAsk? = nil)

    /// 追问，本轮结束，等待用户回答。
    case ask(question: String, options: [VoiceAskOption])

    /// 本轮回复。
    case reply(text: String)

    /// 没有启用的账户，这一轮什么都没写入：显示这段话并引导用户新建账户。
    case accountRequired(text: String)

    private enum CodingKeys: String, CodingKey {
        case status, toolCalls, canFinishLocally, ask, question, options, text
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let status = try container.decode(String.self, forKey: .status)
        switch status {
        case "tool_calls":
            self = try .toolCalls(
                container.decode([VoiceToolCall].self, forKey: .toolCalls),
                // 旧版本服务端没有该字段，按需要继续请求处理
                canFinishLocally: container.decodeIfPresent(Bool.self, forKey: .canFinishLocally) ?? false,
                followUpAsk: container.decodeIfPresent(VoiceFollowUpAsk.self, forKey: .ask)
            )
        case "ask":
            self = try .ask(
                question: container.decode(String.self, forKey: .question),
                options: container.decodeIfPresent([VoiceAskOption].self, forKey: .options) ?? []
            )
        case "reply":
            self = try .reply(text: container.decode(String.self, forKey: .text))
        case "account_required":
            self = try .accountRequired(text: container.decode(String.self, forKey: .text))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .status, in: container, debugDescription: "未知的响应状态：\(status)"
            )
        }
    }
}

/// 契约上限，与服务端保持一致。
nonisolated enum VoiceSessionLimits {
    /// 一次会话最多的事件数。
    static let maxEvents = 80

    /// 事件数达到这里后，下一轮开始新的对话段；留出余量给一张账单记很多笔的情况。
    static let segmentEventLimit = 40

    /// 用户一句话的最大长度。
    static let maxUserTextLength = 500

    /// 一轮最多发送的图片数。
    static let maxImages = 3

    /// 单张图片压缩后的最大字节数；base64 后要小于服务端的单张上限（1,300,000）。
    static let maxImageBytes = 950_000

    /// assistant 事件文字的最大长度。
    static let maxAssistantTextLength = 1000

    /// 最多发送的账户数。
    static let maxAccounts = 50

    /// 最多发送的分类数。
    static let maxCategories = 100

    /// 最多发送几条商家习惯；每条约十个 token，再多用处不大，只会让请求变长。
    static let maxNoteHabits = 40

    /// 最多发送几条付款方式习惯。
    static let maxPaymentHabits = 20

    /// 账户、分类名称的最大长度。
    static let maxOptionNameLength = 50

    /// 账户类型的最大长度。
    static let maxAccountTypeLength = 32

    /// 查询结果中备注的最大长度。
    static let maxResultNoteLength = 200

    /// 新增、修改写入的备注最大长度。
    static let maxWrittenNoteLength = 30
}
