import Foundation
import SwiftData

/// 本地财务库的第一个显式版本，在 1.0 上线前冻结，版本号沿用开发期的 9.0.0。
///
/// V3 给账户加了「计入净资产」，账户改用冻结在 `FinanceSchemaV2.Account` 的副本（V1、V2 的账户字段完全一样）；
/// 其余 6 个模型到目前都没改，`models` 仍直接引用顶层模型。
/// 以后哪个版本要改其中某个模型，要先把它复制成嵌套 `@Model` 类冻结住，再改顶层模型
/// （参见 AGENTS.md「本地数据模型改动」）。
enum FinanceSchemaV1: VersionedSchema {
    /// 版本号，沿用开发期的 9.0.0，开发机上已有的库就是这个版本。
    static let versionIdentifier = Schema.Version(9, 0, 0)

    /// 本版本包含的全部模型：账户（冻结副本）、类型化流水、默认账户偏好、收支分类设置、周期记账规则、同步台账和 AI 对话记录。
    static var models: [any PersistentModel.Type] {
        [
            FinanceSchemaV2.Account.self,
            AccountTransaction.self,
            BookkeepingPreference.self,
            BookkeepingCategory.self,
            RecurringRule.self,
            SyncLedgerEntry.self,
            AIChatTurnRecord.self,
        ]
    }

    /// 本版本的 Schema 实例，供容器配置和迁移测试建旧库使用。
    static var schema: Schema {
        Schema(versionedSchema: Self.self)
    }
}

/// 本地财务库第二版：在 V1 的基础上新增订阅（`UserSubscription`），其余模型不变。
///
/// 只加了一个新模型，从 V1 轻量迁移即可。V3 改了账户，这里的账户换成下面冻结的 `Account` 副本，其余仍引用顶层模型。
enum FinanceSchemaV2: VersionedSchema {
    /// 版本号，比 V1 的 9.0.0 大。
    static let versionIdentifier = Schema.Version(10, 0, 0)

    /// 本版本包含的全部模型：V1 的 7 个模型加上订阅；账户是本枚举里冻结的副本。
    static var models: [any PersistentModel.Type] {
        [
            FinanceSchemaV2.Account.self,
            AccountTransaction.self,
            BookkeepingPreference.self,
            BookkeepingCategory.self,
            RecurringRule.self,
            SyncLedgerEntry.self,
            AIChatTurnRecord.self,
            UserSubscription.self,
        ]
    }

    /// 本版本的 Schema 实例，供迁移测试建旧库使用。
    static var schema: Schema {
        Schema(versionedSchema: Self.self)
    }

    /// V1、V2 的账户，只用于迁移和迁移测试建旧库，禁止修改字段。
    ///
    /// 照抄 V3 改动前顶层 `Account` 的存储属性和初始化方法，没有「计入净资产」。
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

/// 本地财务库第三版：账户新增「计入净资产」开关（`Account.excludedFromNetWorth`，默认 `false` 即计入），其余模型不变。
///
/// 只加了一个带默认值的字段，从 V2 轻量迁移即可，老账户迁移后都是计入。它是当前最新版本，`models` 直接引用顶层模型。
enum FinanceSchemaV3: VersionedSchema {
    /// 版本号，比 V2 的 10.0.0 大。
    static let versionIdentifier = Schema.Version(11, 0, 0)

    /// 本版本包含的全部顶层模型，与 V2 是同样的 8 个。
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
            // V3 只给账户加一个带默认值的字段，轻量迁移
            .lightweight(fromVersion: FinanceSchemaV2.self, toVersion: FinanceSchemaV3.self),
        ]
    }
}
