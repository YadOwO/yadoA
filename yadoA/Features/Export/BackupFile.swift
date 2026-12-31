import Foundation
import SwiftData

private extension UUID {
    /// 备份格式要求的小写连字符 UUID 字符串。
    nonisolated var backupJSONString: String {
        uuidString.lowercased()
    }
}

/// 备份格式版本号的演进规则边界。
///
/// 只新增可选字段时保持 `current` 不变；删除或改变既有字段语义时必须递增，
/// 由未来导入功能按版本迁移。该版本与 SwiftData schema 版本各自独立演进。
nonisolated enum BackupFormatVersion {
    /// 首版备份格式版本。
    static let current = 1
}

/// 备份文件的顶层信封：格式版本、导出元数据与全部业务数据。
///
/// 信封是备份格式的稳定契约：未来版本只允许追加可选字段，
/// 旧文件在新版本 App 中解码不得整体失效。
nonisolated struct BackupFile: Codable, Equatable, Sendable {
    /// 备份格式版本，读取端据此决定迁移策略。
    let formatVersion: Int

    /// 导出完成时间（UTC，含小数秒）。
    let exportedAt: Date

    /// 生成该备份的 App 营销版本（`CFBundleShortVersionString`）。
    let appVersion: String

    /// 生成该备份的 App 构建号（`CFBundleVersion`）；营销版本静态时的主要诊断值。
    let appBuild: String

    /// 全部账户，包含启用与已停用账户。
    let accounts: [BackupAccount]

    /// 全部账户流水，包含支出、收入与余额调整。
    let transactions: [BackupTransaction]

    /// canonical 默认记账账户偏好；为 `nil` 表示存储中还没有偏好记录。
    let bookkeepingPreference: BackupBookkeepingPreference?

    /// 全部分类设置，包含预置分类的排序、自定义分类以及删除墓碑。
    let categories: [BackupCategory]

    /// 全部周期记账规则，包含已暂停和已结束的。
    let recurringRules: [BackupRecurringRule]

    /// 全部订阅，包含已取消的；旧文件没有这一项时为空。
    let subscriptions: [BackupSubscription]

    /// 每月预算，包含总预算和分类预算；旧文件没有这一项时为空。
    let budgets: [BackupBudget]

    /// 全部小账本；旧文件没有这一项时为空。
    let smallLedgers: [BackupSmallLedger]

    /// 哪笔流水在哪本小账本里；旧文件没有这一项时为空，流水都在日常里。
    let smallLedgerLinks: [BackupSmallLedgerLink]

    /// 从完整业务快照构造备份信封。
    init(
        formatVersion: Int = BackupFormatVersion.current,
        exportedAt: Date,
        appVersion: String,
        appBuild: String,
        accounts: [BackupAccount],
        transactions: [BackupTransaction],
        bookkeepingPreference: BackupBookkeepingPreference?,
        categories: [BackupCategory] = [],
        recurringRules: [BackupRecurringRule] = [],
        subscriptions: [BackupSubscription] = [],
        budgets: [BackupBudget] = [],
        smallLedgers: [BackupSmallLedger] = [],
        smallLedgerLinks: [BackupSmallLedgerLink] = []
    ) {
        self.formatVersion = formatVersion
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.accounts = accounts
        self.transactions = transactions
        self.bookkeepingPreference = bookkeepingPreference
        self.categories = categories
        self.recurringRules = recurringRules
        self.subscriptions = subscriptions
        self.budgets = budgets
        self.smallLedgers = smallLedgers
        self.smallLedgerLinks = smallLedgerLinks
    }

    /// 从备份 JSON 解码信封。
    ///
    /// 身份与元数据字段严格解码；数据数组允许缺省（向前兼容空集合），
    /// 未来新增的可选字段由各 DTO 自行容忍。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try container.decode(Int.self, forKey: .formatVersion)
        exportedAt = try container.decode(Date.self, forKey: .exportedAt)
        appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion) ?? ""
        appBuild = try container.decodeIfPresent(String.self, forKey: .appBuild) ?? ""
        accounts = try container.decodeIfPresent([BackupAccount].self, forKey: .accounts) ?? []
        transactions = try container.decodeIfPresent([BackupTransaction].self, forKey: .transactions) ?? []
        bookkeepingPreference = try container.decodeIfPresent(
            BackupBookkeepingPreference.self,
            forKey: .bookkeepingPreference
        )
        categories = try container.decodeIfPresent([BackupCategory].self, forKey: .categories) ?? []
        recurringRules = try container.decodeIfPresent([BackupRecurringRule].self, forKey: .recurringRules) ?? []
        subscriptions = try container.decodeIfPresent([BackupSubscription].self, forKey: .subscriptions) ?? []
        budgets = try container.decodeIfPresent([BackupBudget].self, forKey: .budgets) ?? []
        smallLedgers = try container.decodeIfPresent([BackupSmallLedger].self, forKey: .smallLedgers) ?? []
        smallLedgerLinks = try container.decodeIfPresent([BackupSmallLedgerLink].self, forKey: .smallLedgerLinks) ?? []
    }
}

/// 备份中的账户值快照；字段与 `Account` 的持久化列一一镜像。
///
/// 只携带可长期解释的业务字段，不包含任何派生展示状态；
/// 金额使用精确十进制的字符串表达，避免浮点与语言环境差异。
nonisolated struct BackupAccount: Codable, Equatable, Sendable {
    /// 跨导出与导入保持稳定的账户标识；不得重新生成。
    let id: UUID

    /// `AccountType.rawValue` 的持久化原文。
    let type: String

    /// 静态模板稳定标识；直接创建的账户为 `nil`。
    let templateID: String?

    /// 账户展示名称。
    let name: String

    /// 可选备注。
    let note: String?

    /// 可选卡号后缀。
    let lastFourDigits: String?

    /// 精确十进制余额的字符串表达（`Decimal.description`）。
    ///
    /// 只是导出时的缓存值；导入时以期初余额和流水重算，不直接采用。
    let balance: String

    /// 期初余额的字符串表达；旧文件缺少时为 `nil`，导入端由 `balance` 和流水倒推。
    let openingBalance: String?

    /// ISO 4217 货币代码。
    let currencyCode: String

    /// 账户创建时间。
    let createdAt: Date

    /// 账户资料最近一次更新时间。
    let updatedAt: Date

    /// 停用时间；为 `nil` 表示账户仍处于启用状态。
    let deactivatedAt: Date?

    /// 用户是否关掉了「计入净资产」，镜像 `Account.excludedFromNetWorth`。
    ///
    /// 只在为 `true` 时写出这个键；旧文件、旧版本同步来的记录缺这个键时按 `false`（计入）读。
    /// 计入的账户编码结果和加这个字段之前逐字节相同，同步台账里已有的内容哈希不会因为升级而变，
    /// 也就不会把所有账户当成本地修改重新推送。
    let excludedFromNetWorth: Bool

    /// 外币账户的币种，镜像 `Account.foreignCurrencyCode`；普通账户为 `nil`。
    ///
    /// 只有外币账户才写出这个键，普通账户的编码结果和加这个字段之前逐字节相同（理由同 `excludedFromNetWorth`）。
    /// 旧版本 App 不认识它，会把外币账户当普通账户显示。
    let foreignCurrencyCode: String?

    /// 从持久化账户生成值快照。
    init(_ account: Account) {
        id = account.id
        type = account.typeRawValue
        templateID = account.templateID
        name = account.name
        note = account.note
        lastFourDigits = account.lastFourDigits
        balance = account.balance.description
        openingBalance = account.openingBalance.description
        currencyCode = account.currencyCode
        createdAt = account.createdAt
        updatedAt = account.updatedAt
        deactivatedAt = account.deactivatedAt
        excludedFromNetWorth = account.excludedFromNetWorth
        foreignCurrencyCode = account.isForeignCurrency ? account.foreignCurrencyCode : nil
    }

    /// 编码账户快照；所有字段都写入，`nil` 可选值以 JSON `null` 保留。
    ///
    /// 例外是 `excludedFromNetWorth` 和 `foreignCurrencyCode`：只在不计入净资产、是外币账户时写出，原因见属性的说明。
    ///
    /// UUID 显式使用小写连字符字符串，避免依赖 Foundation 默认编码的大小写。
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id.backupJSONString, forKey: .id)
        try container.encode(type, forKey: .type)
        try container.encode(templateID, forKey: .templateID)
        try container.encode(name, forKey: .name)
        try container.encode(note, forKey: .note)
        try container.encode(lastFourDigits, forKey: .lastFourDigits)
        try container.encode(balance, forKey: .balance)
        try container.encode(openingBalance, forKey: .openingBalance)
        try container.encode(currencyCode, forKey: .currencyCode)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(deactivatedAt, forKey: .deactivatedAt)
        if excludedFromNetWorth {
            try container.encode(true, forKey: .excludedFromNetWorth)
        }
        try container.encodeIfPresent(foreignCurrencyCode, forKey: .foreignCurrencyCode)
    }

    /// 成员逐一初始化，供测试构造精确夹具。
    init(
        id: UUID,
        type: String,
        templateID: String?,
        name: String,
        note: String?,
        lastFourDigits: String?,
        balance: String,
        openingBalance: String? = nil,
        currencyCode: String,
        createdAt: Date,
        updatedAt: Date,
        deactivatedAt: Date?,
        excludedFromNetWorth: Bool = false,
        foreignCurrencyCode: String? = nil
    ) {
        self.id = id
        self.type = type
        self.templateID = templateID
        self.name = name
        self.note = note
        self.lastFourDigits = lastFourDigits
        self.balance = balance
        self.openingBalance = openingBalance
        self.currencyCode = currencyCode
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deactivatedAt = deactivatedAt
        self.excludedFromNetWorth = excludedFromNetWorth
        self.foreignCurrencyCode = foreignCurrencyCode
    }

    /// 从备份 JSON 解码账户快照。
    ///
    /// 身份字段严格解码；内容字段在旧文件缺少时使用安全默认值，
    /// 保证未来追加可选字段不会让旧版本解码整体失效。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        templateID = try container.decodeIfPresent(String.self, forKey: .templateID)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        note = try container.decodeIfPresent(String.self, forKey: .note)
        lastFourDigits = try container.decodeIfPresent(String.self, forKey: .lastFourDigits)
        balance = try container.decodeIfPresent(String.self, forKey: .balance) ?? "0"
        openingBalance = try container.decodeIfPresent(String.self, forKey: .openingBalance)
        currencyCode = try container.decodeIfPresent(String.self, forKey: .currencyCode) ?? BookkeepingCurrency.fallbackCode
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        deactivatedAt = try container.decodeIfPresent(Date.self, forKey: .deactivatedAt)
        excludedFromNetWorth = try container.decodeIfPresent(Bool.self, forKey: .excludedFromNetWorth) ?? false
        // 格式不对的币种按普通账户收下，不让整条记录解码失败
        foreignCurrencyCode = (try? container.decodeIfPresent(String.self, forKey: .foreignCurrencyCode))
            .flatMap { BookkeepingCurrency.isWellFormed($0) ? $0 : nil }
    }
}

/// 备份中的账户流水量值快照；字段与 `AccountTransaction` 的持久化列一一镜像。
///
/// 类型与分类保存 rawValue 原文（如 `"diningExpense"`），由导入端按当前
/// 版本的枚举解释；字段矩阵的合法性校验与 `validatedPayload()` 一致。
nonisolated struct BackupTransaction: Codable, Equatable, Sendable {
    /// 跨导出与导入保持稳定的流水标识；不得重新生成。
    let id: UUID

    /// 流水绑定账户的稳定 UUID。
    let accountID: UUID

    /// `AccountTransactionType.rawValue` 的持久化原文。
    let type: String

    /// 支出或收入分类 rawValue 原文；余额调整为 `nil`。
    let category: String?

    /// 支出/收入的正数字符串金额；其他类型为 `nil`。
    let amount: String?

    /// 余额调整前值的字符串金额；其他类型为 `nil`。
    let balanceBefore: String?

    /// 余额调整后值的字符串金额；其他类型为 `nil`。
    let balanceAfter: String?

    /// 带符号差额的字符串金额；其他类型为 `nil`。
    let balanceDelta: String?

    /// 转账的转入账户 UUID；其他类型为 `nil`。
    let counterpartAccountID: UUID?

    /// ISO 4217 货币代码。
    let currencyCode: String

    /// `YYYYMMDD` 公历业务日整数。
    let transactionDay: Int

    /// 可选备注。
    let note: String?

    /// 流水首次保存时间，用于同业务日内排序。
    let savedAt: Date

    /// 生成这笔流水的周期记账规则；手动记的流水为 `nil`。
    let recurringRuleID: UUID?

    /// 外币记账的原币信息；普通记录为 `nil`。
    let foreign: BackupForeignAmount?

    /// 跨币种转账时转入账户收到的金额（`Decimal.description`）；其他流水为 `nil`，只在有值时写出。
    let counterpartAmount: String?

    /// 这笔支出退回来的金额（`Decimal.description`）；没有退款时为 `nil`，只在有值时写出。
    let refundedAmount: String?

    /// 从持久化流水生成值快照。
    init(_ transaction: AccountTransaction) {
        id = transaction.id
        accountID = transaction.accountID
        type = transaction.typeRawValue
        category = transaction.categoryRawValue
        amount = transaction.amount?.description
        balanceBefore = transaction.balanceBefore?.description
        balanceAfter = transaction.balanceAfter?.description
        balanceDelta = transaction.balanceDelta?.description
        counterpartAccountID = transaction.counterpartAccountID
        currencyCode = transaction.currencyCode
        transactionDay = transaction.transactionDay
        note = transaction.note
        savedAt = transaction.savedAt
        recurringRuleID = transaction.recurringRuleID
        foreign = transaction.foreignAmount.map(BackupForeignAmount.init)
        counterpartAmount = transaction.transactionType == .transfer ? transaction.counterpartAmount?.description : nil
        refundedAmount = transaction.refund?.amount.description
    }

    /// 编码流水快照；所有字段都写入，`nil` 可选值以 JSON `null` 保留。
    ///
    /// 只有后来新增的 `recurringRuleID`、原币字段、转入金额和退款金额在为空时省略：普通流水的内容哈希不变，升级后不会被当成修改重新上传。
    /// UUID 显式使用小写连字符字符串，避免依赖 Foundation 默认编码的大小写。
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id.backupJSONString, forKey: .id)
        try container.encode(accountID.backupJSONString, forKey: .accountID)
        try container.encode(type, forKey: .type)
        try container.encode(category, forKey: .category)
        try container.encode(amount, forKey: .amount)
        try container.encode(balanceBefore, forKey: .balanceBefore)
        try container.encode(balanceAfter, forKey: .balanceAfter)
        try container.encode(balanceDelta, forKey: .balanceDelta)
        try container.encode(counterpartAccountID?.backupJSONString, forKey: .counterpartAccountID)
        try container.encode(currencyCode, forKey: .currencyCode)
        try container.encode(transactionDay, forKey: .transactionDay)
        try container.encode(note, forKey: .note)
        try container.encode(savedAt, forKey: .savedAt)
        try container.encodeIfPresent(recurringRuleID?.backupJSONString, forKey: .recurringRuleID)
        try foreign?.encode(to: &container, amountKey: .originalAmount, currencyKey: .originalCurrencyCode, rateKey: .exchangeRate)
        try container.encodeIfPresent(counterpartAmount, forKey: .counterpartAmount)
        try container.encodeIfPresent(refundedAmount, forKey: .refundedAmount)
    }

    /// 成员逐一初始化，供测试构造精确夹具。
    init(
        id: UUID,
        accountID: UUID,
        type: String,
        category: String?,
        amount: String?,
        balanceBefore: String?,
        balanceAfter: String?,
        balanceDelta: String?,
        counterpartAccountID: UUID? = nil,
        currencyCode: String,
        transactionDay: Int,
        note: String?,
        savedAt: Date,
        recurringRuleID: UUID? = nil,
        foreign: BackupForeignAmount? = nil,
        counterpartAmount: String? = nil,
        refundedAmount: String? = nil
    ) {
        self.refundedAmount = refundedAmount
        self.foreign = foreign
        self.counterpartAmount = counterpartAmount
        self.id = id
        self.accountID = accountID
        self.type = type
        self.category = category
        self.amount = amount
        self.balanceBefore = balanceBefore
        self.balanceAfter = balanceAfter
        self.balanceDelta = balanceDelta
        self.counterpartAccountID = counterpartAccountID
        self.currencyCode = currencyCode
        self.transactionDay = transactionDay
        self.note = note
        self.savedAt = savedAt
        self.recurringRuleID = recurringRuleID
    }

    /// 从备份 JSON 解码流水快照。
    ///
    /// 身份与账户绑定字段严格解码；内容字段在旧文件缺少时使用安全默认值。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        accountID = try container.decode(UUID.self, forKey: .accountID)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        category = try container.decodeIfPresent(String.self, forKey: .category)
        amount = try container.decodeIfPresent(String.self, forKey: .amount)
        balanceBefore = try container.decodeIfPresent(String.self, forKey: .balanceBefore)
        balanceAfter = try container.decodeIfPresent(String.self, forKey: .balanceAfter)
        balanceDelta = try container.decodeIfPresent(String.self, forKey: .balanceDelta)
        counterpartAccountID = try container.decodeIfPresent(UUID.self, forKey: .counterpartAccountID)
        currencyCode = try container.decodeIfPresent(String.self, forKey: .currencyCode) ?? BookkeepingCurrency.fallbackCode
        transactionDay = try container.decodeIfPresent(Int.self, forKey: .transactionDay) ?? 0
        note = try container.decodeIfPresent(String.self, forKey: .note)
        savedAt = try container.decodeIfPresent(Date.self, forKey: .savedAt) ?? .distantPast
        recurringRuleID = try container.decodeIfPresent(UUID.self, forKey: .recurringRuleID)
        foreign = try BackupForeignAmount.decode(
            from: container, amountKey: .originalAmount, currencyKey: .originalCurrencyCode, rateKey: .exchangeRate
        )
        counterpartAmount = try? container.decodeIfPresent(String.self, forKey: .counterpartAmount)
        refundedAmount = try? container.decodeIfPresent(String.self, forKey: .refundedAmount)
    }
}

/// 备份中的周期记账规则快照；字段与 `RecurringRule` 的持久化列一一镜像。云端同步也用它作为内容格式。
nonisolated struct BackupRecurringRule: Codable, Equatable, Sendable {
    /// 规则的稳定标识；不得重新生成，每期流水的标识由它计算。
    let id: UUID

    /// `BookkeepingEntryType.rawValue`。
    let entryType: String

    /// 记入账户的 UUID；账户可能已被删除，由展示层提示。
    let accountID: UUID

    /// 收支分类 key。
    let categoryKey: String

    /// 每期金额的字符串表达（`Decimal.description`）。
    let amount: String

    /// 可选备注。
    let note: String?

    /// `RecurringFrequency.rawValue`；未来新增的频率原样保留，不认识的规则不生成。
    let frequency: String

    /// 排期起始日的 `YYYYMMDD`。
    let anchorDay: Int

    /// 下一期的 `YYYYMMDD`。
    let nextDueDay: Int

    /// 结束日期的 `YYYYMMDD`；为 `nil` 表示一直重复。
    let endDay: Int?

    /// 暂停时间；为 `nil` 表示正常生成。
    let pausedAt: Date?

    /// 规则创建时间。
    let createdAt: Date

    /// 最近一次修改时间。
    let updatedAt: Date

    /// 外币的原币金额、币种和汇率；普通记录为 `nil`。
    let foreign: BackupForeignAmount?

    /// 从持久化规则生成值快照。
    init(_ rule: RecurringRule) {
        id = rule.id
        entryType = rule.entryTypeRawValue
        accountID = rule.accountID
        categoryKey = rule.categoryKey
        amount = rule.amount.description
        note = rule.note
        frequency = rule.frequencyRawValue
        anchorDay = rule.anchorDay
        nextDueDay = rule.nextDueDay
        endDay = rule.endDay
        pausedAt = rule.pausedAt
        createdAt = rule.createdAt
        updatedAt = rule.updatedAt
        foreign = rule.foreignAmount.map(BackupForeignAmount.init)
    }

    /// 编码规则快照；所有字段都写入，`nil` 可选值以 JSON `null` 保留。
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id.backupJSONString, forKey: .id)
        try container.encode(entryType, forKey: .entryType)
        try container.encode(accountID.backupJSONString, forKey: .accountID)
        try container.encode(categoryKey, forKey: .categoryKey)
        try container.encode(amount, forKey: .amount)
        try container.encode(note, forKey: .note)
        try container.encode(frequency, forKey: .frequency)
        try container.encode(anchorDay, forKey: .anchorDay)
        try container.encode(nextDueDay, forKey: .nextDueDay)
        try container.encode(endDay, forKey: .endDay)
        try container.encode(pausedAt, forKey: .pausedAt)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        // 原币字段为空时省略，普通记录的内容哈希不变，升级后不会被当成修改重新上传
        try foreign?.encode(to: &container, amountKey: .originalAmount, currencyKey: .originalCurrencyCode, rateKey: .exchangeRate)
    }

    /// 从备份 JSON 解码规则快照；身份字段严格解码，其余字段缺省时使用安全默认值，由校验拦下。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        entryType = try container.decodeIfPresent(String.self, forKey: .entryType) ?? ""
        accountID = try container.decode(UUID.self, forKey: .accountID)
        categoryKey = try container.decodeIfPresent(String.self, forKey: .categoryKey) ?? ""
        amount = try container.decodeIfPresent(String.self, forKey: .amount) ?? ""
        note = try container.decodeIfPresent(String.self, forKey: .note)
        frequency = try container.decodeIfPresent(String.self, forKey: .frequency) ?? ""
        anchorDay = try container.decodeIfPresent(Int.self, forKey: .anchorDay) ?? 0
        nextDueDay = try container.decodeIfPresent(Int.self, forKey: .nextDueDay) ?? 0
        endDay = try container.decodeIfPresent(Int.self, forKey: .endDay)
        pausedAt = try container.decodeIfPresent(Date.self, forKey: .pausedAt)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        foreign = try BackupForeignAmount.decode(
            from: container, amountKey: .originalAmount, currencyKey: .originalCurrencyCode, rateKey: .exchangeRate
        )
    }

    /// 稳定 JSON 键名。
    enum CodingKeys: String, CodingKey {
        case id
        case entryType
        case accountID
        case categoryKey
        case amount
        case note
        case frequency
        case anchorDay
        case nextDueDay
        case endDay
        case pausedAt
        case createdAt
        case updatedAt
        case originalAmount
        case originalCurrencyCode
        case exchangeRate
    }
}

/// 备份中的小账本快照；字段与 `SmallLedger` 的持久化列一一镜像，也是同步类型 `small_ledger` 的内容。
nonisolated struct BackupSmallLedger: Codable, Equatable, Sendable {
    /// 小账本的稳定标识。
    let id: UUID

    /// 用户起的名字。
    let name: String

    /// 里面的流水算不算进每月收支。
    let countsInMonth: Bool

    /// 建的时间。
    let createdAt: Date

    /// 最近一次修改时间。
    let updatedAt: Date

    /// 从持久化小账本生成值快照。
    init(_ ledger: SmallLedger) {
        id = ledger.id
        name = ledger.name
        countsInMonth = ledger.countsInMonth
        createdAt = ledger.createdAt
        updatedAt = ledger.updatedAt
    }

    /// 编码小账本快照。
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id.backupJSONString, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(countsInMonth, forKey: .countsInMonth)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    /// 从备份 JSON 解码；标识严格解码，其余字段缺省时使用安全默认值，由校验拦下。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        countsInMonth = try container.decodeIfPresent(Bool.self, forKey: .countsInMonth) ?? false
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
    }

    /// 稳定 JSON 键名。
    enum CodingKeys: String, CodingKey {
        case id
        case name
        case countsInMonth
        case createdAt
        case updatedAt
    }
}

/// 备份中的「流水在哪本小账本里」；也是同步类型 `small_ledger_link` 的内容。
nonisolated struct BackupSmallLedgerLink: Codable, Equatable, Sendable {
    /// 流水的标识。
    let id: UUID

    /// 所在小账本的标识。
    let smallLedgerID: UUID

    /// 从持久化关系生成值快照。
    init(_ link: SmallLedgerLink) {
        id = link.id
        smallLedgerID = link.smallLedgerID
    }

    /// 编码关系快照。
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id.backupJSONString, forKey: .id)
        try container.encode(smallLedgerID.backupJSONString, forKey: .smallLedgerID)
    }

    /// 稳定 JSON 键名。
    enum CodingKeys: String, CodingKey {
        case id
        case smallLedgerID
    }
}

/// 备份中的预算快照；字段与 `SpendingBudget` 的持久化列一一镜像，也是同步类型 `budget` 的内容。
nonisolated struct BackupBudget: Codable, Equatable, Sendable {
    /// 预算的稳定标识，由分类推出。
    let id: UUID

    /// 管哪个支出分类；`nil` 是每月总预算。
    let categoryKey: String?

    /// 每月金额的字符串表达（`Decimal.description`），按账本币种。
    let amount: String

    /// 第一次设的时间。
    let createdAt: Date

    /// 最近一次修改时间。
    let updatedAt: Date

    /// 从持久化预算生成值快照。
    init(_ budget: SpendingBudget) {
        id = budget.id
        categoryKey = budget.categoryKey
        amount = budget.amount.description
        createdAt = budget.createdAt
        updatedAt = budget.updatedAt
    }

    /// 编码预算快照；没有分类时写 JSON `null`。
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id.backupJSONString, forKey: .id)
        try container.encode(categoryKey, forKey: .categoryKey)
        try container.encode(amount, forKey: .amount)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    /// 从备份 JSON 解码预算快照；标识严格解码，其余字段缺省时使用安全默认值，由校验拦下。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        categoryKey = try container.decodeIfPresent(String.self, forKey: .categoryKey)
        amount = try container.decodeIfPresent(String.self, forKey: .amount) ?? ""
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
    }

    /// 稳定 JSON 键名。
    enum CodingKeys: String, CodingKey {
        case id
        case categoryKey
        case amount
        case createdAt
        case updatedAt
    }
}

/// 备份中的订阅快照；字段与 `UserSubscription` 的持久化列一一镜像，也是同步类型 `subscription` 的内容。
nonisolated struct BackupSubscription: Codable, Equatable, Sendable {
    /// 订阅的稳定标识；不得重新生成。
    let id: UUID

    /// 名称。
    let name: String

    /// 每期金额的字符串表达（`Decimal.description`）。
    let amount: String

    /// `RecurringFrequency.rawValue`；不认识的原样保留，只展示不计算。
    let frequency: String

    /// 排期起始的扣费日 `YYYYMMDD`；试用中时是试用结束日。
    let anchorDay: Int

    /// `UserSubscriptionCategory.rawValue`；不认识的按「其他」展示。
    let category: String

    /// `UserSubscriptionChannel.rawValue`；不认识的按「其他」展示。
    let channel: String

    /// `UserSubscriptionStatus.rawValue`。
    let status: String

    /// 已取消时还能用到的那天 `YYYYMMDD`。
    let accessEndDay: Int?

    /// 提前几天提醒扣费；为 `nil` 表示不提醒。
    let reminderDaysBefore: Int?

    /// 可选备注。
    let note: String?

    /// 订阅管理的周期记账规则；规则可能不在同一份数据里，读取时要判空。
    let recurringRuleID: UUID?

    /// 创建时间。
    let createdAt: Date

    /// 最近一次修改时间。
    let updatedAt: Date

    /// 外币的原币金额、币种和汇率；普通记录为 `nil`。
    let foreign: BackupForeignAmount?

    /// 开始订阅的日子 `YYYYMMDD`；没填时为 `nil`，编码时省略。V6（App 1.3）新增，旧版本读不到也不写回。
    let startDay: Int?

    /// 价格变化，按生效日从早到晚；没有时为空，编码时省略。V6（App 1.3）新增，旧版本读不到也不写回。
    let priceHistory: [UserSubscriptionPriceChange]

    /// 试用结束日 `YYYYMMDD`；没试用过时为 `nil`，编码时省略。V7（App 1.4）新增，旧版本读不到也不写回。
    let trialEndDay: Int?

    /// 从持久化订阅生成值快照。
    init(_ subscription: UserSubscription) {
        id = subscription.id
        name = subscription.name
        amount = subscription.amount.description
        frequency = subscription.frequencyRawValue
        anchorDay = subscription.anchorDay
        category = subscription.categoryRawValue
        channel = subscription.channelRawValue
        status = subscription.statusRawValue
        accessEndDay = subscription.accessEndDay
        reminderDaysBefore = subscription.reminderDaysBefore
        note = subscription.note
        recurringRuleID = subscription.recurringRuleID
        createdAt = subscription.createdAt
        updatedAt = subscription.updatedAt
        foreign = subscription.foreignAmount.map(BackupForeignAmount.init)
        startDay = subscription.startDay
        priceHistory = subscription.priceHistory
        trialEndDay = subscription.trialEndDay
    }

    /// 编码订阅快照；所有字段都写入，`nil` 可选值以 JSON `null` 保留。
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id.backupJSONString, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(amount, forKey: .amount)
        try container.encode(frequency, forKey: .frequency)
        try container.encode(anchorDay, forKey: .anchorDay)
        try container.encode(category, forKey: .category)
        try container.encode(channel, forKey: .channel)
        try container.encode(status, forKey: .status)
        try container.encode(accessEndDay, forKey: .accessEndDay)
        try container.encode(reminderDaysBefore, forKey: .reminderDaysBefore)
        try container.encode(note, forKey: .note)
        try container.encode(recurringRuleID?.backupJSONString, forKey: .recurringRuleID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        // 原币字段为空时省略，普通记录的内容哈希不变，升级后不会被当成修改重新上传
        try foreign?.encode(to: &container, amountKey: .originalAmount, currencyKey: .originalCurrencyCode, rateKey: .exchangeRate)
        // 开始日、价格变化同理：没有时省略，没用到的订阅内容哈希不变
        if let startDay {
            try container.encode(startDay, forKey: .startDay)
        }
        if !priceHistory.isEmpty {
            try container.encode(priceHistory, forKey: .priceHistory)
        }
        // 试用结束日同理：没有时省略，没用到的订阅内容哈希不变
        if let trialEndDay {
            try container.encode(trialEndDay, forKey: .trialEndDay)
        }
    }

    /// 从备份 JSON 解码订阅快照；身份字段严格解码，其余字段缺省时使用安全默认值，由校验拦下。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        amount = try container.decodeIfPresent(String.self, forKey: .amount) ?? ""
        frequency = try container.decodeIfPresent(String.self, forKey: .frequency) ?? ""
        anchorDay = try container.decodeIfPresent(Int.self, forKey: .anchorDay) ?? 0
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? ""
        channel = try container.decodeIfPresent(String.self, forKey: .channel) ?? ""
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
        accessEndDay = try container.decodeIfPresent(Int.self, forKey: .accessEndDay)
        reminderDaysBefore = try container.decodeIfPresent(Int.self, forKey: .reminderDaysBefore)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        recurringRuleID = try container.decodeIfPresent(UUID.self, forKey: .recurringRuleID)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        foreign = try BackupForeignAmount.decode(
            from: container, amountKey: .originalAmount, currencyKey: .originalCurrencyCode, rateKey: .exchangeRate
        )
        // 新加的两项读不出来时当作没有，不让整条订阅失败
        startDay = (try? container.decodeIfPresent(Int.self, forKey: .startDay)) ?? nil
        priceHistory = ((try? container.decodeIfPresent([UserSubscriptionPriceChangeEntry].self, forKey: .priceHistory)) ?? nil)?
            .compactMap(\.change) ?? []
        // 读不出来时当作没有，不让整条订阅失败
        trialEndDay = (try? container.decodeIfPresent(Int.self, forKey: .trialEndDay)) ?? nil
    }

    /// 稳定 JSON 键名。
    enum CodingKeys: String, CodingKey {
        case id
        case name
        case amount
        case frequency
        case anchorDay
        case category
        case channel
        case status
        case accessEndDay
        case reminderDaysBefore
        case note
        case recurringRuleID
        case createdAt
        case updatedAt
        case originalAmount
        case originalCurrencyCode
        case exchangeRate
        case startDay
        case priceHistory
        case trialEndDay
    }
}

/// 备份中的分类设置快照；字段与 `BookkeepingCategory` 的持久化列一一镜像。
nonisolated struct BackupCategory: Codable, Equatable, Sendable {
    /// 分类行的稳定标识；预置分类由「方向 + key」派生。
    let id: UUID

    /// `BookkeepingEntryType.rawValue`。
    let direction: String

    /// 流水引用的分类 key。
    let key: String

    /// 自定义分类名称；预置分类为 `nil`。
    let customName: String?

    /// 分类图标。
    let symbolName: String

    /// 同方向内的展示顺序。
    let sortIndex: Int

    /// 最近一次修改时间。
    let updatedAt: Date

    /// 删除时间；非空表示墓碑。
    let deletedAt: Date?

    /// 删除时流水迁往的分类 key；已删除但为 `nil` 表示流水随分类一并删除。
    let replacementKey: String?

    /// 从持久化分类生成值快照。
    init(_ category: BookkeepingCategory) {
        id = category.id
        direction = category.directionRawValue
        key = category.key
        customName = category.customName
        symbolName = category.symbolName
        sortIndex = category.sortIndex
        updatedAt = category.updatedAt
        deletedAt = category.deletedAt
        replacementKey = category.replacementKey
    }

    /// 成员逐一初始化，供测试构造精确夹具。
    init(
        id: UUID,
        direction: String,
        key: String,
        customName: String?,
        symbolName: String,
        sortIndex: Int,
        updatedAt: Date,
        deletedAt: Date?,
        replacementKey: String?
    ) {
        self.id = id
        self.direction = direction
        self.key = key
        self.customName = customName
        self.symbolName = symbolName
        self.sortIndex = sortIndex
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.replacementKey = replacementKey
    }

    /// 编码分类快照；所有字段都写入，`nil` 可选值以 JSON `null` 保留。
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id.backupJSONString, forKey: .id)
        try container.encode(direction, forKey: .direction)
        try container.encode(key, forKey: .key)
        try container.encode(customName, forKey: .customName)
        try container.encode(symbolName, forKey: .symbolName)
        try container.encode(sortIndex, forKey: .sortIndex)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(deletedAt, forKey: .deletedAt)
        try container.encode(replacementKey, forKey: .replacementKey)
    }

    /// 从备份 JSON 解码分类快照；身份字段严格解码，其余字段缺省时使用安全默认值。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        direction = try container.decode(String.self, forKey: .direction)
        key = try container.decode(String.self, forKey: .key)
        customName = try container.decodeIfPresent(String.self, forKey: .customName)
        symbolName = try container.decodeIfPresent(String.self, forKey: .symbolName) ?? ""
        sortIndex = try container.decodeIfPresent(Int.self, forKey: .sortIndex) ?? 0
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        deletedAt = try container.decodeIfPresent(Date.self, forKey: .deletedAt)
        replacementKey = try container.decodeIfPresent(String.self, forKey: .replacementKey)
    }
}

/// 备份中的默认记账账户偏好。
///
/// 三种状态通过信封与键值组合表达：信封键缺省表示无偏好记录；
/// 对象内 `defaultAccountID` 为 JSON `null` 表示明确无默认；
/// 有值表示指针原值（含失效指针，由导入端重新解析，不在导出时修复）。
nonisolated struct BackupBookkeepingPreference: Codable, Equatable, Sendable {
    /// 默认账户稳定 UUID；为 `nil` 时编码为显式 JSON `null`。
    let defaultAccountID: UUID?

    /// 用户调整过的账户分类顺序（`AccountType.rawValue`）；为 `nil` 表示沿用默认顺序，编码时省略该键。
    let accountTypeOrder: [String]?

    /// 成员逐一初始化，供测试构造精确夹具。
    init(defaultAccountID: UUID?, accountTypeOrder: [String]? = nil) {
        self.defaultAccountID = defaultAccountID
        self.accountTypeOrder = accountTypeOrder
    }

    /// 由持久化偏好生成快照，备份导出和同步共用。
    init(_ preference: BookkeepingPreference) {
        self.init(
            defaultAccountID: preference.defaultAccountID,
            accountTypeOrder: preference.accountTypeOrder
        )
    }

    /// 从备份 JSON 解码偏好；键缺省与显式 `null` 都解析为无默认，分类顺序缺省时沿用默认顺序。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        defaultAccountID = try container.decodeIfPresent(UUID.self, forKey: .defaultAccountID)
        accountTypeOrder = try container.decodeIfPresent([String].self, forKey: .accountTypeOrder)
    }

    /// 编码偏好；`defaultAccountID` 为 `nil` 时写出显式 JSON `null`。
    ///
    /// 不能使用合成编码：合成的可选编码会省略键，导致“明确无默认”
    /// 与“键缺失”两种状态在文件中不可区分。
    /// 分类顺序为空时省略键，未调整过顺序的偏好与旧格式逐字节相同，同步内容哈希不变。
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(
            defaultAccountID?.backupJSONString,
            forKey: .defaultAccountID
        )
        try container.encodeIfPresent(accountTypeOrder, forKey: .accountTypeOrder)
    }
}

extension BackupFile {
    /// 信封的稳定 JSON 键名。
    enum CodingKeys: String, CodingKey {
        case formatVersion
        case exportedAt
        case appVersion
        case appBuild
        case accounts
        case transactions
        case bookkeepingPreference
        case categories
        case recurringRules
        case subscriptions
        case budgets
        case smallLedgers
        case smallLedgerLinks
    }
}

extension BackupAccount {
    /// 账户快照的稳定 JSON 键名。
    enum CodingKeys: String, CodingKey {
        case id
        case type
        case templateID
        case name
        case note
        case lastFourDigits
        case balance
        case openingBalance
        case currencyCode
        case createdAt
        case updatedAt
        case deactivatedAt
        case excludedFromNetWorth
        case foreignCurrencyCode
    }
}

extension BackupTransaction {
    /// 流水快照的稳定 JSON 键名。
    enum CodingKeys: String, CodingKey {
        case id
        case accountID
        case type
        case category
        case amount
        case balanceBefore
        case balanceAfter
        case balanceDelta
        case counterpartAccountID
        case currencyCode
        case transactionDay
        case note
        case savedAt
        case recurringRuleID
        case originalAmount
        case originalCurrencyCode
        case exchangeRate
        case counterpartAmount
        case refundedAmount
    }
}

extension BackupCategory {
    /// 分类快照的稳定 JSON 键名。
    enum CodingKeys: String, CodingKey {
        case id
        case direction
        case key
        case customName
        case symbolName
        case sortIndex
        case updatedAt
        case deletedAt
        case replacementKey
    }
}

extension BackupBookkeepingPreference {
    /// 偏好快照的稳定 JSON 键名。
    enum CodingKeys: String, CodingKey {
        case defaultAccountID
        case accountTypeOrder
    }
}

/// 备份和同步内容里的原币字段，流水、周期记账规则和订阅共用。
///
/// 三个值都按字符串存（和金额一样），只有三个都在时才算外币记录；解码时任何一个缺失就当普通记录。
/// 值不合法时恢复备份和应用同步记录不报错，按普通记录收下（主货币金额 `amount` 仍然可用）。
nonisolated struct BackupForeignAmount: Equatable, Sendable {
    /// 原币金额的十进制字符串。
    let originalAmount: String

    /// 原币的 ISO 4217 代码。
    let originalCurrencyCode: String

    /// 汇率（1 原币折合多少主货币）的十进制字符串。
    let exchangeRate: String

    /// 从已校验的原币信息生成。
    init(_ foreign: ForeignAmount) {
        originalAmount = foreign.amount.description
        originalCurrencyCode = foreign.currencyCode
        exchangeRate = foreign.rate.description
    }

    /// 成员逐一初始化，供测试构造夹具。
    init(originalAmount: String, originalCurrencyCode: String, exchangeRate: String) {
        self.originalAmount = originalAmount
        self.originalCurrencyCode = originalCurrencyCode
        self.exchangeRate = exchangeRate
    }

    /// 校验后的原币信息；任何一个值不合法时为 `nil`，调用方按普通记录处理。
    var validated: ForeignAmount? { validated(allowsZero: false) }

    /// 校验后的原币信息；任何一个值不合法时为 `nil`。
    ///
    /// - Parameter allowsZero: 原币金额能不能是 0；只有全额退款的支出传 `true`。
    func validated(allowsZero: Bool) -> ForeignAmount? {
        let posix = Locale(identifier: "en_US_POSIX")
        guard let amount = Decimal(string: originalAmount, locale: posix),
              AccountAmountParser.hasCNYPrecision(amount),
              let rate = Decimal(string: exchangeRate, locale: posix)
        else { return nil }
        return ForeignAmount(amount: amount, currencyCode: originalCurrencyCode, rate: rate, allowsZero: allowsZero)
    }

    /// 从记录的容器里读三个原币字段；任何一个缺失时为 `nil`。
    static func decode<Key: CodingKey>(
        from container: KeyedDecodingContainer<Key>,
        amountKey: Key,
        currencyKey: Key,
        rateKey: Key
    ) throws -> BackupForeignAmount? {
        guard let amount = try container.decodeIfPresent(String.self, forKey: amountKey),
              let currency = try container.decodeIfPresent(String.self, forKey: currencyKey),
              let rate = try container.decodeIfPresent(String.self, forKey: rateKey)
        else { return nil }
        return BackupForeignAmount(originalAmount: amount, originalCurrencyCode: currency, exchangeRate: rate)
    }

    /// 把三个原币字段写进记录的容器。
    func encode<Key: CodingKey>(
        to container: inout KeyedEncodingContainer<Key>,
        amountKey: Key,
        currencyKey: Key,
        rateKey: Key
    ) throws {
        try container.encode(originalAmount, forKey: amountKey)
        try container.encode(originalCurrencyCode, forKey: currencyKey)
        try container.encode(exchangeRate, forKey: rateKey)
    }
}
