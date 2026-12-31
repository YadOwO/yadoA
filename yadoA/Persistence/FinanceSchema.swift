import Foundation
import SwiftData

/// 本地财务库的第一个显式版本，在 1.0 上线前冻结，版本号沿用开发期的 9.0.0。
///
/// V3 给流水和周期记账规则加了原币字段，所以这两个模型冻结成本枚举里的嵌套类
/// `FinanceSchemaV1.AccountTransaction`、`FinanceSchemaV1.RecurringRule`（V1、V2 两版里它们一样）；
/// V4 给账户加了「计入净资产」，账户改用冻结在 `FinanceSchemaV2.Account` 的副本（V1 到 V3 的账户字段完全一样）；
/// 其余模型没改，仍直接引用顶层模型（参见 AGENTS.md「本地数据模型改动」）。
enum FinanceSchemaV1: VersionedSchema {
    /// 版本号，沿用开发期的 9.0.0，开发机上已有的库就是这个版本。
    static let versionIdentifier = Schema.Version(9, 0, 0)

    /// 本版本包含的全部顶层模型：账户、类型化流水、默认账户偏好、收支分类设置、周期记账规则、同步台账和 AI 对话记录。
    static var models: [any PersistentModel.Type] {
        [
            FinanceSchemaV2.Account.self,
            FinanceSchemaV1.AccountTransaction.self,
            BookkeepingPreference.self,
            BookkeepingCategory.self,
            FinanceSchemaV1.RecurringRule.self,
            SyncLedgerEntry.self,
            AIChatTurnRecord.self,
        ]
    }

    /// 本版本的 Schema 实例，供容器配置和迁移测试建旧库使用。
    static var schema: Schema {
        Schema(versionedSchema: Self.self)
    }

    /// V1、V2 的账户流水，只用于迁移，禁止修改字段。
    @Model
    final class AccountTransaction {
        @Attribute(.unique) var id: UUID
        var accountID: UUID
        var typeRawValue: String
        var categoryRawValue: String?
        var amount: Decimal?
        var balanceBefore: Decimal?
        var balanceAfter: Decimal?
        var balanceDelta: Decimal?
        var counterpartAccountID: UUID?
        var currencyCode: String
        var transactionDay: Int
        var note: String?
        var savedAt: Date
        var recurringRuleID: UUID?

        init(
            id: UUID,
            accountID: UUID,
            typeRawValue: String,
            categoryRawValue: String?,
            amount: Decimal?,
            balanceBefore: Decimal?,
            balanceAfter: Decimal?,
            balanceDelta: Decimal?,
            counterpartAccountID: UUID?,
            currencyCode: String,
            transactionDay: Int,
            note: String?,
            savedAt: Date,
            recurringRuleID: UUID?
        ) {
            self.id = id
            self.accountID = accountID
            self.typeRawValue = typeRawValue
            self.categoryRawValue = categoryRawValue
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
    }

    /// V1、V2 的周期记账规则，只用于迁移，禁止修改字段。
    @Model
    final class RecurringRule {
        @Attribute(.unique) var id: UUID
        var entryTypeRawValue: String
        var accountID: UUID
        var categoryKey: String
        var amount: Decimal
        var note: String?
        var frequencyRawValue: String
        var anchorDay: Int
        var nextDueDay: Int
        var endDay: Int?
        var pausedAt: Date?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID,
            entryTypeRawValue: String,
            accountID: UUID,
            categoryKey: String,
            amount: Decimal,
            note: String?,
            frequencyRawValue: String,
            anchorDay: Int,
            nextDueDay: Int,
            endDay: Int?,
            pausedAt: Date?,
            createdAt: Date,
            updatedAt: Date
        ) {
            self.id = id
            self.entryTypeRawValue = entryTypeRawValue
            self.accountID = accountID
            self.categoryKey = categoryKey
            self.amount = amount
            self.note = note
            self.frequencyRawValue = frequencyRawValue
            self.anchorDay = anchorDay
            self.nextDueDay = nextDueDay
            self.endDay = endDay
            self.pausedAt = pausedAt
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }
}

/// 本地财务库第二版：在 V1 的基础上新增订阅（`UserSubscription`），其余模型不变。
///
/// 只加了一个新模型，从 V1 轻量迁移即可。V3 改了流水、周期记账规则和订阅：前两个引用 V1 冻结的副本，
/// 订阅冻结成本枚举里的嵌套类 `FinanceSchemaV2.UserSubscription`。V4 改了账户，冻结成本枚举里的嵌套类
/// `FinanceSchemaV2.Account`，V1 到 V3 都引用它。
enum FinanceSchemaV2: VersionedSchema {
    /// 版本号，比 V1 的 9.0.0 大。
    static let versionIdentifier = Schema.Version(10, 0, 0)

    /// 本版本包含的全部顶层模型：V1 的 7 个模型加上订阅。
    static var models: [any PersistentModel.Type] {
        [
            FinanceSchemaV2.Account.self,
            FinanceSchemaV1.AccountTransaction.self,
            BookkeepingPreference.self,
            BookkeepingCategory.self,
            FinanceSchemaV1.RecurringRule.self,
            SyncLedgerEntry.self,
            AIChatTurnRecord.self,
            FinanceSchemaV2.UserSubscription.self,
        ]
    }

    /// 本版本的 Schema 实例，供容器配置和迁移测试建库使用。
    static var schema: Schema {
        Schema(versionedSchema: Self.self)
    }

    /// V2 的订阅，只用于迁移，禁止修改字段。
    @Model
    final class UserSubscription {
        @Attribute(.unique) var id: UUID
        var name: String
        var amount: Decimal
        var frequencyRawValue: String
        var anchorDay: Int
        var categoryRawValue: String
        var channelRawValue: String
        var statusRawValue: String
        var accessEndDay: Int?
        var reminderDaysBefore: Int?
        var note: String?
        var recurringRuleID: UUID?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID,
            name: String,
            amount: Decimal,
            frequencyRawValue: String,
            anchorDay: Int,
            categoryRawValue: String,
            channelRawValue: String,
            statusRawValue: String,
            accessEndDay: Int?,
            reminderDaysBefore: Int?,
            note: String?,
            recurringRuleID: UUID?,
            createdAt: Date,
            updatedAt: Date
        ) {
            self.id = id
            self.name = name
            self.amount = amount
            self.frequencyRawValue = frequencyRawValue
            self.anchorDay = anchorDay
            self.categoryRawValue = categoryRawValue
            self.channelRawValue = channelRawValue
            self.statusRawValue = statusRawValue
            self.accessEndDay = accessEndDay
            self.reminderDaysBefore = reminderDaysBefore
            self.note = note
            self.recurringRuleID = recurringRuleID
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

    /// V1、V2、V3 的账户，只用于迁移和迁移测试建旧库，禁止修改字段。
    ///
    /// 照抄 V4 改动前顶层 `Account` 的存储属性和初始化方法，没有「计入净资产」。
    @Model
    final class Account {
        @Attribute(.unique) var id: UUID
        var typeRawValue: String
        var templateID: String?
        var name: String
        var note: String?
        var lastFourDigits: String?
        var balance: Decimal
        var openingBalance: Decimal
        var currencyCode: String
        var createdAt: Date
        var updatedAt: Date
        var deactivatedAt: Date?

        init(
            id: UUID,
            typeRawValue: String,
            templateID: String?,
            name: String,
            note: String?,
            lastFourDigits: String?,
            balance: Decimal,
            openingBalance: Decimal? = nil,
            currencyCode: String,
            createdAt: Date,
            updatedAt: Date,
            deactivatedAt: Date? = nil
        ) {
            self.id = id
            self.typeRawValue = typeRawValue
            self.templateID = templateID
            self.name = name
            self.note = note
            self.lastFourDigits = lastFourDigits
            self.balance = balance
            self.openingBalance = openingBalance ?? balance
            self.currencyCode = currencyCode
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.deactivatedAt = deactivatedAt
        }
    }
}

/// 本地财务库第三版：流水、周期记账规则和订阅各加三个可空的原币字段（原币金额、原币币种、汇率），支持外币记账。
///
/// 只加可空字段，从 V2 轻量迁移即可，老记录三个字段都是空，按普通的主货币记录处理。
/// V4 改了账户，这里的账户引用 `FinanceSchemaV2.Account` 冻结的副本；V5 改了流水，流水冻结成本枚举里的嵌套类
/// `FinanceSchemaV3.AccountTransaction`（V3、V4 两版里一样）；V6 改了订阅，订阅冻结成本枚举里的嵌套类
/// `FinanceSchemaV3.UserSubscription`（V3 到 V5 三版里一样）；其余直接引用顶层模型。
enum FinanceSchemaV3: VersionedSchema {
    /// 版本号，比 V2 的 10.0.0 大。
    static let versionIdentifier = Schema.Version(11, 0, 0)

    /// 本版本包含的全部模型，和 V2 是同一组；账户和流水是冻结的副本。
    static var models: [any PersistentModel.Type] {
        [
            FinanceSchemaV2.Account.self,
            FinanceSchemaV3.AccountTransaction.self,
            BookkeepingPreference.self,
            BookkeepingCategory.self,
            RecurringRule.self,
            SyncLedgerEntry.self,
            AIChatTurnRecord.self,
            FinanceSchemaV3.UserSubscription.self,
        ]
    }

    /// 本版本的 Schema 实例，供容器配置和迁移测试建库使用。
    static var schema: Schema {
        Schema(versionedSchema: Self.self)
    }

    /// V3、V4 的账户流水，只用于迁移和迁移测试建旧库，禁止修改字段。
    ///
    /// 照抄 V5 改动前顶层 `AccountTransaction` 的存储属性，没有跨币种转账的转入金额。
    @Model
    final class AccountTransaction {
        @Attribute(.unique) var id: UUID
        var accountID: UUID
        var typeRawValue: String
        var categoryRawValue: String?
        var amount: Decimal?
        var balanceBefore: Decimal?
        var balanceAfter: Decimal?
        var balanceDelta: Decimal?
        var counterpartAccountID: UUID?
        var currencyCode: String
        var transactionDay: Int
        var note: String?
        var savedAt: Date
        var recurringRuleID: UUID?
        var originalAmount: Decimal?
        var originalCurrencyCode: String?
        var exchangeRate: Decimal?

        init(
            id: UUID,
            accountID: UUID,
            typeRawValue: String,
            categoryRawValue: String?,
            amount: Decimal?,
            balanceBefore: Decimal?,
            balanceAfter: Decimal?,
            balanceDelta: Decimal?,
            counterpartAccountID: UUID?,
            currencyCode: String,
            transactionDay: Int,
            note: String?,
            savedAt: Date,
            recurringRuleID: UUID? = nil,
            originalAmount: Decimal? = nil,
            originalCurrencyCode: String? = nil,
            exchangeRate: Decimal? = nil
        ) {
            self.id = id
            self.accountID = accountID
            self.typeRawValue = typeRawValue
            self.categoryRawValue = categoryRawValue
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
            self.originalAmount = originalAmount
            self.originalCurrencyCode = originalCurrencyCode
            self.exchangeRate = exchangeRate
        }
    }

    /// V3、V4、V5 的订阅，只用于迁移和迁移测试建旧库，禁止修改字段。
    ///
    /// 照抄 V6 改动前顶层 `UserSubscription` 的存储属性和初始化方法：有原币三个字段，没有开始日和价格变化。
    @Model
    final class UserSubscription {
        @Attribute(.unique) var id: UUID
        var name: String
        var amount: Decimal
        var originalAmount: Decimal?
        var originalCurrencyCode: String?
        var exchangeRate: Decimal?
        var frequencyRawValue: String
        var anchorDay: Int
        var categoryRawValue: String
        var channelRawValue: String
        var statusRawValue: String
        var accessEndDay: Int?
        var reminderDaysBefore: Int?
        var note: String?
        var recurringRuleID: UUID?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID,
            name: String,
            amount: Decimal,
            frequencyRawValue: String,
            anchorDay: Int,
            categoryRawValue: String,
            channelRawValue: String,
            statusRawValue: String,
            accessEndDay: Int?,
            reminderDaysBefore: Int?,
            note: String?,
            recurringRuleID: UUID?,
            createdAt: Date,
            updatedAt: Date
        ) {
            self.id = id
            self.name = name
            self.amount = amount
            self.frequencyRawValue = frequencyRawValue
            self.anchorDay = anchorDay
            self.categoryRawValue = categoryRawValue
            self.channelRawValue = channelRawValue
            self.statusRawValue = statusRawValue
            self.accessEndDay = accessEndDay
            self.reminderDaysBefore = reminderDaysBefore
            self.note = note
            self.recurringRuleID = recurringRuleID
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }
}

/// 本地财务库第四版：账户新增「计入净资产」开关（`Account.excludedFromNetWorth`，默认 `false` 即计入），其余模型不变。
///
/// 只加了一个带默认值的字段，从 V3 轻量迁移即可，老账户迁移后都是计入。
/// V5 改了账户和流水：账户冻结成本枚举里的嵌套类 `FinanceSchemaV4.Account`，流水引用 `FinanceSchemaV3.AccountTransaction`；
/// V6 改了订阅，订阅引用 `FinanceSchemaV3.UserSubscription`。
enum FinanceSchemaV4: VersionedSchema {
    /// 版本号，比 V3 的 11.0.0 大。
    static let versionIdentifier = Schema.Version(12, 0, 0)

    /// 本版本包含的全部模型，与 V3 是同样的 8 个；账户和流水是冻结的副本。
    static var models: [any PersistentModel.Type] {
        [
            FinanceSchemaV4.Account.self,
            FinanceSchemaV3.AccountTransaction.self,
            BookkeepingPreference.self,
            BookkeepingCategory.self,
            RecurringRule.self,
            SyncLedgerEntry.self,
            AIChatTurnRecord.self,
            FinanceSchemaV3.UserSubscription.self,
        ]
    }

    /// 本版本的 Schema 实例，供容器配置和迁移测试建库使用。
    static var schema: Schema {
        Schema(versionedSchema: Self.self)
    }

    /// V4 的账户，只用于迁移和迁移测试建旧库，禁止修改字段。
    ///
    /// 照抄 V5 改动前顶层 `Account` 的存储属性和初始化方法，有「计入净资产」，没有外币币种。
    @Model
    final class Account {
        @Attribute(.unique) var id: UUID
        var typeRawValue: String
        var templateID: String?
        var name: String
        var note: String?
        var lastFourDigits: String?
        var balance: Decimal
        var openingBalance: Decimal
        var currencyCode: String
        var createdAt: Date
        var updatedAt: Date
        var deactivatedAt: Date?
        var excludedFromNetWorth: Bool = false

        init(
            id: UUID,
            typeRawValue: String,
            templateID: String?,
            name: String,
            note: String?,
            lastFourDigits: String?,
            balance: Decimal,
            openingBalance: Decimal? = nil,
            currencyCode: String,
            createdAt: Date,
            updatedAt: Date,
            deactivatedAt: Date? = nil,
            excludedFromNetWorth: Bool = false
        ) {
            self.id = id
            self.typeRawValue = typeRawValue
            self.templateID = templateID
            self.name = name
            self.note = note
            self.lastFourDigits = lastFourDigits
            self.balance = balance
            self.openingBalance = openingBalance ?? balance
            self.currencyCode = currencyCode
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.deactivatedAt = deactivatedAt
            self.excludedFromNetWorth = excludedFromNetWorth
        }
    }
}

/// 本地财务库第五版：账户加外币币种（`Account.foreignCurrencyCode`），流水加跨币种转账的转入金额
/// （`AccountTransaction.counterpartAmount`），支持外币账户。
///
/// 两个都是可空字段，从 V4 轻量迁移即可，老账户都是普通账户、老转账都是同币种。
/// V6 改了订阅，订阅引用 `FinanceSchemaV3.UserSubscription` 冻结的副本；V9 改了流水，流水冻结成本枚举里的嵌套类
/// `FinanceSchemaV5.AccountTransaction`（V5 到 V8 四版里一样）；其余直接引用顶层模型。
enum FinanceSchemaV5: VersionedSchema {
    /// 版本号，比 V4 的 12.0.0 大。
    static let versionIdentifier = Schema.Version(13, 0, 0)

    /// 本版本包含的全部模型，与 V4 是同样的 8 个；订阅是冻结的副本。
    static var models: [any PersistentModel.Type] {
        [
            Account.self,
            FinanceSchemaV5.AccountTransaction.self,
            BookkeepingPreference.self,
            BookkeepingCategory.self,
            RecurringRule.self,
            SyncLedgerEntry.self,
            AIChatTurnRecord.self,
            FinanceSchemaV3.UserSubscription.self,
        ]
    }

    /// 本版本的 Schema 实例，供容器配置和迁移测试建库使用。
    static var schema: Schema {
        Schema(versionedSchema: Self.self)
    }

    /// V5 到 V8 的账户流水，只用于迁移和迁移测试建旧库，禁止修改字段。
    ///
    /// 照抄 V9 改动前顶层 `AccountTransaction` 的存储属性：有跨币种转账的转入金额，没有退款金额。
    @Model
    final class AccountTransaction {
        @Attribute(.unique) var id: UUID
        var accountID: UUID
        var typeRawValue: String
        var categoryRawValue: String?
        var amount: Decimal?
        var balanceBefore: Decimal?
        var balanceAfter: Decimal?
        var balanceDelta: Decimal?
        var counterpartAccountID: UUID?
        var currencyCode: String
        var transactionDay: Int
        var note: String?
        var savedAt: Date
        var recurringRuleID: UUID?
        var originalAmount: Decimal?
        var originalCurrencyCode: String?
        var exchangeRate: Decimal?
        var counterpartAmount: Decimal?

        init(
            id: UUID,
            accountID: UUID,
            typeRawValue: String,
            categoryRawValue: String?,
            amount: Decimal?,
            balanceBefore: Decimal?,
            balanceAfter: Decimal?,
            balanceDelta: Decimal?,
            counterpartAccountID: UUID?,
            currencyCode: String,
            transactionDay: Int,
            note: String?,
            savedAt: Date,
            recurringRuleID: UUID? = nil,
            originalAmount: Decimal? = nil,
            originalCurrencyCode: String? = nil,
            exchangeRate: Decimal? = nil,
            counterpartAmount: Decimal? = nil
        ) {
            self.id = id
            self.accountID = accountID
            self.typeRawValue = typeRawValue
            self.categoryRawValue = categoryRawValue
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
            self.originalAmount = originalAmount
            self.originalCurrencyCode = originalCurrencyCode
            self.exchangeRate = exchangeRate
            self.counterpartAmount = counterpartAmount
        }
    }
}

/// 本地财务库第六版：订阅加开始日（`UserSubscription.startDay`）和价格变化（`UserSubscription.priceHistoryData`），
/// 供详情页算累计已付、列出涨价记录。
///
/// 两个都是可空字段，从 V5 轻量迁移即可，老订阅都没填开始日、没有价格变化。
/// V7 改了订阅（加试用结束日），订阅冻结成本枚举里的嵌套类 `FinanceSchemaV6.UserSubscription`；
/// V9 改了流水，流水引用 `FinanceSchemaV5.AccountTransaction`；其余直接引用顶层模型。
enum FinanceSchemaV6: VersionedSchema {
    /// 版本号，比 V5 的 13.0.0 大。
    static let versionIdentifier = Schema.Version(14, 0, 0)

    /// 本版本包含的全部顶层模型，与 V5 是同样的 8 个；订阅是冻结的副本。
    static var models: [any PersistentModel.Type] {
        [
            Account.self,
            FinanceSchemaV5.AccountTransaction.self,
            BookkeepingPreference.self,
            BookkeepingCategory.self,
            RecurringRule.self,
            SyncLedgerEntry.self,
            AIChatTurnRecord.self,
            FinanceSchemaV6.UserSubscription.self,
        ]
    }

    /// 本版本的 Schema 实例，供容器配置和迁移测试建库使用。
    static var schema: Schema {
        Schema(versionedSchema: Self.self)
    }

    /// V6 的订阅，只用于迁移和迁移测试建旧库，禁止修改字段。
    ///
    /// 照抄 V7 改动前顶层 `UserSubscription` 的存储属性和初始化方法：有外币三个字段、开始日和价格变化，没有试用结束日。
    @Model
    final class UserSubscription {
        @Attribute(.unique) var id: UUID
        var name: String
        var amount: Decimal
        var originalAmount: Decimal?
        var originalCurrencyCode: String?
        var exchangeRate: Decimal?
        var frequencyRawValue: String
        var anchorDay: Int
        var categoryRawValue: String
        var channelRawValue: String
        var statusRawValue: String
        var accessEndDay: Int?
        var reminderDaysBefore: Int?
        var note: String?
        var recurringRuleID: UUID?
        var startDay: Int?
        var priceHistoryData: Data?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID,
            name: String,
            amount: Decimal,
            frequencyRawValue: String,
            anchorDay: Int,
            categoryRawValue: String,
            channelRawValue: String,
            statusRawValue: String,
            accessEndDay: Int?,
            reminderDaysBefore: Int?,
            note: String?,
            recurringRuleID: UUID?,
            createdAt: Date,
            updatedAt: Date,
            startDay: Int? = nil,
            priceHistoryData: Data? = nil
        ) {
            self.id = id
            self.name = name
            self.amount = amount
            self.frequencyRawValue = frequencyRawValue
            self.anchorDay = anchorDay
            self.categoryRawValue = categoryRawValue
            self.channelRawValue = channelRawValue
            self.statusRawValue = statusRawValue
            self.accessEndDay = accessEndDay
            self.reminderDaysBefore = reminderDaysBefore
            self.note = note
            self.recurringRuleID = recurringRuleID
            self.createdAt = createdAt
            self.updatedAt = updatedAt
            self.startDay = startDay
            self.priceHistoryData = priceHistoryData
        }
    }
}

/// 本地财务库第七版：订阅加试用结束日（`UserSubscription.trialEndDay`），
/// 记下曾经是试用的订阅哪天结束试用，算累计已付时跳过试用期，不再把试用开始那天当成一次推算扣费。
///
/// 只加一个可空字段，从 V6 轻量迁移即可，老订阅没有试用结束日，仍按原样推算。V8 只新增模型；
/// V9 改了流水，流水引用 `FinanceSchemaV5.AccountTransaction`；其余直接引用顶层模型。
enum FinanceSchemaV7: VersionedSchema {
    /// 版本号，比 V6 的 14.0.0 大。
    static let versionIdentifier = Schema.Version(15, 0, 0)

    /// 本版本包含的全部顶层模型，与 V6 是同样的 8 个。
    static var models: [any PersistentModel.Type] {
        [
            Account.self,
            FinanceSchemaV5.AccountTransaction.self,
            BookkeepingPreference.self,
            BookkeepingCategory.self,
            RecurringRule.self,
            SyncLedgerEntry.self,
            AIChatTurnRecord.self,
            UserSubscription.self,
        ]
    }

    /// 本版本的 Schema 实例，供容器配置和迁移测试建库使用。
    static var schema: Schema {
        Schema(versionedSchema: Self.self)
    }
}

/// 本地财务库第八版：新增每月预算（`SpendingBudget`）。
///
/// 只多一个模型，原有模型都没改，从 V7 轻量迁移即可。V9 改了流水，流水引用 `FinanceSchemaV5.AccountTransaction`；其余直接引用顶层模型。
enum FinanceSchemaV8: VersionedSchema {
    /// 版本号，比 V7 的 15.0.0 大。
    static let versionIdentifier = Schema.Version(16, 0, 0)

    /// 本版本包含的全部模型：V7 的 8 个加上预算；流水是冻结的副本。
    static var models: [any PersistentModel.Type] {
        [
            Account.self,
            FinanceSchemaV5.AccountTransaction.self,
            BookkeepingPreference.self,
            BookkeepingCategory.self,
            RecurringRule.self,
            SyncLedgerEntry.self,
            AIChatTurnRecord.self,
            UserSubscription.self,
            SpendingBudget.self,
        ]
    }

    /// 本版本的 Schema 实例，供容器配置和迁移测试建库使用。
    static var schema: Schema {
        Schema(versionedSchema: Self.self)
    }
}

/// 本地财务库第九版：流水加退款金额（`AccountTransaction.refundedAmount`），支持在原来那笔支出上记退款。
///
/// 只加一个可空字段，从 V8 轻量迁移即可，老流水都没有退款。V10 又改了流水，所以流水冻结成本枚举里的
/// `FinanceSchemaV9.AccountTransaction`；其余直接引用顶层模型。
enum FinanceSchemaV9: VersionedSchema {
    /// 版本号，比 V8 的 16.0.0 大。
    static let versionIdentifier = Schema.Version(17, 0, 0)

    /// 本版本包含的全部模型，与 V8 是同样的 9 个；流水是冻结的副本。
    static var models: [any PersistentModel.Type] {
        [
            Account.self,
            FinanceSchemaV9.AccountTransaction.self,
            BookkeepingPreference.self,
            BookkeepingCategory.self,
            RecurringRule.self,
            SyncLedgerEntry.self,
            AIChatTurnRecord.self,
            UserSubscription.self,
            SpendingBudget.self,
        ]
    }

    /// 本版本的 Schema 实例，供容器配置和迁移测试建库使用。
    static var schema: Schema {
        Schema(versionedSchema: Self.self)
    }

    /// V9 的账户流水，只用于迁移，禁止修改字段。
    @Model
    final class AccountTransaction {
        @Attribute(.unique) var id: UUID
        var accountID: UUID
        var typeRawValue: String
        var categoryRawValue: String?
        var amount: Decimal?
        var balanceBefore: Decimal?
        var balanceAfter: Decimal?
        var balanceDelta: Decimal?
        var counterpartAccountID: UUID?
        var currencyCode: String
        var transactionDay: Int
        var note: String?
        var savedAt: Date
        var recurringRuleID: UUID?
        var originalAmount: Decimal?
        var originalCurrencyCode: String?
        var exchangeRate: Decimal?
        var counterpartAmount: Decimal?
        var refundedAmount: Decimal?

        init(
            id: UUID,
            accountID: UUID,
            typeRawValue: String,
            categoryRawValue: String?,
            amount: Decimal?,
            balanceBefore: Decimal?,
            balanceAfter: Decimal?,
            balanceDelta: Decimal?,
            counterpartAccountID: UUID?,
            currencyCode: String,
            transactionDay: Int,
            note: String?,
            savedAt: Date,
            recurringRuleID: UUID? = nil,
            originalAmount: Decimal? = nil,
            originalCurrencyCode: String? = nil,
            exchangeRate: Decimal? = nil,
            counterpartAmount: Decimal? = nil,
            refundedAmount: Decimal? = nil
        ) {
            self.id = id
            self.accountID = accountID
            self.typeRawValue = typeRawValue
            self.categoryRawValue = categoryRawValue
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
            self.originalAmount = originalAmount
            self.originalCurrencyCode = originalCurrencyCode
            self.exchangeRate = exchangeRate
            self.counterpartAmount = counterpartAmount
            self.refundedAmount = refundedAmount
        }
    }
}

/// 本地财务库第十版：多账本。新增小账本（`SmallLedger`）和「流水在哪本里」（`SmallLedgerLink`），
/// 流水加两个只在本机用的缓存字段（`smallLedgerID`、`isKeptApart`）。
///
/// 只新增模型、可空字段和带默认值的字段，从 V9 轻量迁移即可，老流水都在日常里。它是当前最新版本，`models` 直接引用顶层模型。
enum FinanceSchemaV10: VersionedSchema {
    /// 版本号，比 V9 的 17.0.0 大。
    static let versionIdentifier = Schema.Version(18, 0, 0)

    /// 本版本包含的全部顶层模型：V9 的 9 个加上小账本和流水的归属。
    static var models: [any PersistentModel.Type] {
        [
            Account.self,
            AccountTransaction.self,
            BookkeepingPreference.self,
            BookkeepingCategory.self,
            RecurringRule.self,
            SyncLedgerEntry.self,
            AIChatTurnRecord.self,
            UserSubscription.self,
            SpendingBudget.self,
            SmallLedger.self,
            SmallLedgerLink.self,
        ]
    }

    /// 本版本的 Schema 实例，供容器配置和迁移测试建库使用。
    static var schema: Schema {
        Schema(versionedSchema: Self.self)
    }
}

/// 本地财务库的迁移计划，`AccountDataContainer` 的文件容器和内存容器都按它打开。
///
/// 以后的版本只往 `schemas` 末尾追加，已发布的版本不替换、不删除；
/// 每加一个版本，要在 `stages` 里追加对应的 lightweight 或 custom 步骤。
enum FinanceMigrationPlan: SchemaMigrationPlan {
    /// 按发布顺序排列的全部版本，最后一个是当前最新版本。
    static var schemas: [any VersionedSchema.Type] {
        [
            FinanceSchemaV1.self,
            FinanceSchemaV2.self,
            FinanceSchemaV3.self,
            FinanceSchemaV4.self,
            FinanceSchemaV5.self,
            FinanceSchemaV6.self,
            FinanceSchemaV7.self,
            FinanceSchemaV8.self,
            FinanceSchemaV9.self,
            FinanceSchemaV10.self,
        ]
    }

    /// 相邻版本之间的迁移步骤。
    static var stages: [MigrationStage] {
        [
            // V2 只新增订阅模型，轻量迁移
            .lightweight(fromVersion: FinanceSchemaV1.self, toVersion: FinanceSchemaV2.self),
            // V3 只给三个模型加可空的原币字段，轻量迁移
            .lightweight(fromVersion: FinanceSchemaV2.self, toVersion: FinanceSchemaV3.self),
            // V4 只给账户加一个带默认值的字段，轻量迁移
            .lightweight(fromVersion: FinanceSchemaV3.self, toVersion: FinanceSchemaV4.self),
            // V5 只给账户、流水各加一个可空字段，轻量迁移
            .lightweight(fromVersion: FinanceSchemaV4.self, toVersion: FinanceSchemaV5.self),
            // V6 只给订阅加两个可空字段，轻量迁移
            .lightweight(fromVersion: FinanceSchemaV5.self, toVersion: FinanceSchemaV6.self),
            // V7 只给订阅加一个可空字段（试用结束日），轻量迁移
            .lightweight(fromVersion: FinanceSchemaV6.self, toVersion: FinanceSchemaV7.self),
            // V8 只新增预算模型，轻量迁移
            .lightweight(fromVersion: FinanceSchemaV7.self, toVersion: FinanceSchemaV8.self),
            // V9 只给流水加一个可空字段（退款金额），轻量迁移
            .lightweight(fromVersion: FinanceSchemaV8.self, toVersion: FinanceSchemaV9.self),
            // V10 新增两个多账本模型，流水加一个可空字段和一个带默认值的字段，轻量迁移
            .lightweight(fromVersion: FinanceSchemaV9.self, toVersion: FinanceSchemaV10.self),
        ]
    }
}
