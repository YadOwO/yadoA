import Foundation
import SwiftData

/// 本地财务库的第一个显式版本，在 1.0 上线前冻结，版本号沿用开发期的 9.0.0。
///
/// V3 给流水和周期记账规则加了原币字段，所以这两个模型冻结成本枚举里的嵌套类
/// `FinanceSchemaV1.AccountTransaction`、`FinanceSchemaV1.RecurringRule`（V1、V2 两版里它们一样）；
/// 其余模型没改，仍直接引用顶层模型（参见 AGENTS.md「本地数据模型改动」）。
enum FinanceSchemaV1: VersionedSchema {
    /// 版本号，沿用开发期的 9.0.0，开发机上已有的库就是这个版本。
    static let versionIdentifier = Schema.Version(9, 0, 0)

    /// 本版本包含的全部顶层模型：账户、类型化流水、默认账户偏好、收支分类设置、周期记账规则、同步台账和 AI 对话记录。
    static var models: [any PersistentModel.Type] {
        [
            Account.self,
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
/// 订阅冻结成本枚举里的嵌套类 `FinanceSchemaV2.UserSubscription`。
enum FinanceSchemaV2: VersionedSchema {
    /// 版本号，比 V1 的 9.0.0 大。
    static let versionIdentifier = Schema.Version(10, 0, 0)

    /// 本版本包含的全部顶层模型：V1 的 7 个模型加上订阅。
    static var models: [any PersistentModel.Type] {
        [
            Account.self,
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
}

/// 本地财务库第三版：流水、周期记账规则和订阅各加三个可空的原币字段（原币金额、原币币种、汇率），支持外币记账。
///
/// 只加可空字段，从 V2 轻量迁移即可，老记录三个字段都是空，按普通的主货币记录处理。
/// 它是当前最新版本，`models` 直接引用顶层模型。
enum FinanceSchemaV3: VersionedSchema {
    /// 版本号，比 V2 的 10.0.0 大。
    static let versionIdentifier = Schema.Version(11, 0, 0)

    /// 本版本包含的全部顶层模型，和 V2 是同一组。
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
        [FinanceSchemaV1.self, FinanceSchemaV2.self, FinanceSchemaV3.self]
    }

    /// 相邻版本之间的迁移步骤。
    static var stages: [MigrationStage] {
        [
            // V2 只新增订阅模型，轻量迁移
            .lightweight(fromVersion: FinanceSchemaV1.self, toVersion: FinanceSchemaV2.self),
            // V3 只给三个模型加可空的原币字段，轻量迁移
            .lightweight(fromVersion: FinanceSchemaV2.self, toVersion: FinanceSchemaV3.self),
        ]
    }
}
