import Foundation
import SwiftData
import Testing
@testable import yadoA

@Suite("本地数据版本化 schema 与迁移", .serialized)
@MainActor
struct FinanceSchemaMigrationTests {
    /// 防止给本地库加上迁移计划后，开发机上不带迁移计划建出来的旧库打不开，或重开后数据丢失、变形。
    ///
    /// 先用 `FinanceSchemaV1.schema` 不带迁移计划建文件库，模拟现有开发机上的库，写入四类记录后关掉；
    /// 再用带迁移计划的 `AccountDataContainer.fileBacked(storeURL:)` 重开（一路迁到最新版本），记录数和关键字段必须保持不变。
    @Test("V1 旧库用带迁移计划的文件容器重开后数据不变，并迁到最新版本")
    func reopensV1StoreWithMigrationPlan() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appending(path: "accounts.store")

        let accountID = UUID()
        let transactionID = UUID()
        let ruleID = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_794_700_800)
        let balance = try #require(Decimal(string: "1234.56"))
        let expenseAmount = try #require(Decimal(string: "23.45"))

        // 旧库放在独立作用域里，出作用域即关闭，之后才重开。
        do {
            let configuration = ModelConfiguration(
                "FinanceSchemaV9",
                schema: FinanceSchemaV1.schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            // 故意不带迁移计划，模拟现有开发机上的库。
            let legacy = try ModelContainer(
                for: FinanceSchemaV1.schema,
                configurations: [configuration]
            )
            let context = ModelContext(legacy)
            // V1 的账户是冻结副本，没有「计入净资产」
            context.insert(
                FinanceSchemaV2.Account(
                    id: accountID,
                    typeRawValue: AccountType.debitCard.rawValue,
                    templateID: nil,
                    name: "工资卡",
                    note: "日常",
                    lastFourDigits: "8765",
                    balance: balance,
                    openingBalance: 1000,
                    currencyCode: "CNY",
                    createdAt: timestamp,
                    updatedAt: timestamp
                )
            )
            context.insert(
                try AccountTransaction.validatingExpense(
                    id: transactionID,
                    accountID: accountID,
                    category: .dining,
                    amount: expenseAmount,
                    currencyCode: "CNY",
                    transactionDay: 20261115,
                    note: "午饭",
                    savedAt: timestamp
                )
            )
            context.insert(
                RecurringRule(
                    id: ruleID,
                    entryTypeRawValue: BookkeepingEntryType.expense.rawValue,
                    accountID: accountID,
                    categoryKey: ExpenseCategory.housing.rawValue,
                    amount: 3000,
                    note: "房租",
                    frequencyRawValue: RecurringFrequency.monthly.rawValue,
                    anchorDay: 20261101,
                    nextDueDay: 20261201,
                    endDay: nil,
                    pausedAt: nil,
                    createdAt: timestamp,
                    updatedAt: timestamp
                )
            )
            context.insert(
                SyncLedgerEntry(
                    entityType: .account,
                    recordID: accountID,
                    modifiedAt: timestamp,
                    payloadHash: "hash-account"
                )
            )
            try context.save()
        }

        let reopened = try AccountDataContainer.fileBacked(storeURL: storeURL)
        #expect(reopened.storage == .file(storeURL))
        let context = ModelContext(reopened.modelContainer)

        #expect(try context.fetchCount(FetchDescriptor<Account>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<AccountTransaction>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<RecurringRule>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<SyncLedgerEntry>()) == 1)

        let account = try #require(try context.fetch(FetchDescriptor<Account>()).first)
        #expect(account.id == accountID)
        #expect(account.name == "工资卡")
        #expect(account.balance == balance)
        #expect(account.openingBalance == 1000)
        #expect(account.lastFourDigits == "8765")
        #expect(account.typeRawValue == AccountType.debitCard.rawValue)
        #expect(account.createdAt == timestamp)
        // V3 新增的「计入净资产」迁移后取默认值：计入
        #expect(account.excludedFromNetWorth == false)
        #expect(account.countsTowardNetWorth)

        let transaction = try #require(try context.fetch(FetchDescriptor<AccountTransaction>()).first)
        #expect(transaction.id == transactionID)
        #expect(transaction.accountID == accountID)
        #expect(transaction.amount == expenseAmount)
        #expect(transaction.categoryRawValue == ExpenseCategory.dining.rawValue)
        #expect(transaction.transactionDay == 20261115)
        #expect(transaction.note == "午饭")

        let rule = try #require(try context.fetch(FetchDescriptor<RecurringRule>()).first)
        #expect(rule.id == ruleID)
        #expect(rule.accountID == accountID)
        #expect(rule.amount == 3000)
        #expect(rule.categoryKey == ExpenseCategory.housing.rawValue)
        #expect(rule.frequencyRawValue == RecurringFrequency.monthly.rawValue)
        #expect(rule.nextDueDay == 20261201)
        #expect(rule.endDay == nil)

        let ledger = try #require(try context.fetch(FetchDescriptor<SyncLedgerEntry>()).first)
        #expect(ledger.key == SyncLedgerEntry.key(entityType: .account, recordID: accountID))
        #expect(ledger.recordID == accountID)
        #expect(ledger.payloadHash == "hash-account")
        #expect(ledger.revision == 1)
        #expect(ledger.pushedRevision == 0)

        // V1 库迁到 V2 后多出空的订阅表，可以直接写入
        #expect(try context.fetchCount(FetchDescriptor<UserSubscription>()) == 0)
        context.insert(
            UserSubscription(
                id: UUID(),
                name: "ChatGPT Plus",
                amount: 140,
                frequencyRawValue: RecurringFrequency.monthly.rawValue,
                anchorDay: 20261205,
                categoryRawValue: UserSubscriptionCategory.ai.rawValue,
                channelRawValue: UserSubscriptionChannel.appStore.rawValue,
                statusRawValue: UserSubscriptionStatus.active.rawValue,
                accessEndDay: nil,
                reminderDaysBefore: 3,
                note: nil,
                recurringRuleID: nil,
                createdAt: timestamp,
                updatedAt: timestamp
            )
        )
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<UserSubscription>()) == 1)
    }

    /// 防止给账户加「计入净资产」后，已经是 V2 的库（1.0 用户手机上的库）打不开，或老账户迁移后变成不计入。
    ///
    /// 先用 `FinanceSchemaV2.schema` 建文件库，写入两个账户（一个启用、一个停用）和一条订阅后关掉；
    /// 再用 `AccountDataContainer.fileBacked(storeURL:)` 重开，记录数、关键字段不变，两个账户都是计入净资产，
    /// 新字段可以改成不计入并保存。
    @Test("V2 库迁到 V3 后账户数据不变，老账户都计入净资产")
    func migratesV2StoreToV3WithAccountsCountedInNetWorth() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appending(path: "accounts.store")

        let activeID = UUID()
        let deactivatedID = UUID()
        let subscriptionID = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_796_000_000)
        let balance = try #require(Decimal(string: "56789.01"))

        // 旧库放在独立作用域里，出作用域即关闭，之后才重开。
        do {
            let configuration = ModelConfiguration(
                "FinanceSchemaV9",
                schema: FinanceSchemaV2.schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            let legacy = try ModelContainer(
                for: FinanceSchemaV2.schema,
                configurations: [configuration]
            )
            let context = ModelContext(legacy)
            context.insert(
                FinanceSchemaV2.Account(
                    id: activeID,
                    typeRawValue: AccountType.customAsset.rawValue,
                    templateID: nil,
                    name: "公积金",
                    note: "单位代缴",
                    lastFourDigits: nil,
                    balance: balance,
                    openingBalance: 50000,
                    currencyCode: "CNY",
                    createdAt: timestamp,
                    updatedAt: timestamp
                )
            )
            context.insert(
                FinanceSchemaV2.Account(
                    id: deactivatedID,
                    typeRawValue: AccountType.creditCard.rawValue,
                    templateID: nil,
                    name: "旧信用卡",
                    note: nil,
                    lastFourDigits: "1111",
                    balance: 0,
                    currencyCode: "CNY",
                    createdAt: timestamp,
                    updatedAt: timestamp,
                    deactivatedAt: timestamp
                )
            )
            context.insert(
                UserSubscription(
                    id: subscriptionID,
                    name: "iCloud+",
                    amount: 6,
                    frequencyRawValue: RecurringFrequency.monthly.rawValue,
                    anchorDay: 20261201,
                    categoryRawValue: UserSubscriptionCategory.ai.rawValue,
                    channelRawValue: UserSubscriptionChannel.appStore.rawValue,
                    statusRawValue: UserSubscriptionStatus.active.rawValue,
                    accessEndDay: nil,
                    reminderDaysBefore: 1,
                    note: nil,
                    recurringRuleID: nil,
                    createdAt: timestamp,
                    updatedAt: timestamp
                )
            )
            try context.save()
        }

        let reopened = try AccountDataContainer.fileBacked(storeURL: storeURL)
        let context = ModelContext(reopened.modelContainer)

        #expect(try context.fetchCount(FetchDescriptor<Account>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<UserSubscription>()) == 1)

        let accounts = try context.fetch(FetchDescriptor<Account>())
        let active = try #require(accounts.first { $0.id == activeID })
        #expect(active.name == "公积金")
        #expect(active.note == "单位代缴")
        #expect(active.balance == balance)
        #expect(active.openingBalance == 50000)
        #expect(active.typeRawValue == AccountType.customAsset.rawValue)
        #expect(active.excludedFromNetWorth == false)
        #expect(active.countsTowardNetWorth)

        let deactivated = try #require(accounts.first { $0.id == deactivatedID })
        #expect(deactivated.lastFourDigits == "1111")
        #expect(deactivated.deactivatedAt == timestamp)
        #expect(deactivated.excludedFromNetWorth == false)
        // 停用账户本来就不计入，与新字段无关
        #expect(!deactivated.countsTowardNetWorth)

        let subscription = try #require(try context.fetch(FetchDescriptor<UserSubscription>()).first)
        #expect(subscription.id == subscriptionID)
        #expect(subscription.name == "iCloud+")

        // 迁移后新字段可以正常写入并读回
        active.excludedFromNetWorth = true
        try context.save()
        let verify = ModelContext(reopened.modelContainer)
        let reread = try #require(try verify.fetch(FetchDescriptor<Account>()).first { $0.id == activeID })
        #expect(reread.excludedFromNetWorth)
        #expect(!reread.countsTowardNetWorth)
    }

    /// 防止新增版本时忘记同步更新当前 schema，或迁移计划与容器各自指向不同版本。
    ///
    /// 当前 schema 必须取自迁移计划里的最新版本：目前是 V1（9.0.0）、V2（10.0.0）和 V3（11.0.0）三个版本、两步迁移，
    /// V3 包含全部 8 个顶层模型；带迁移计划的内存容器也必须能正常创建。
    @Test("当前 schema 指向迁移计划里的最新版本 11.0.0")
    func currentSchemaIsLatestVersionedSchema() throws {
        #expect(FinanceSchemaV1.versionIdentifier == Schema.Version(9, 0, 0))
        #expect(FinanceSchemaV2.versionIdentifier == Schema.Version(10, 0, 0))
        #expect(FinanceSchemaV3.versionIdentifier == Schema.Version(11, 0, 0))

        let latest = try #require(FinanceMigrationPlan.schemas.last)
        #expect(ObjectIdentifier(latest) == ObjectIdentifier(FinanceSchemaV3.self))
        #expect(FinanceMigrationPlan.schemas.count == 3)
        #expect(FinanceMigrationPlan.stages.count == 2)
        #expect(
            Set(AccountDataContainer.schema.entities.map(\.name)) == [
                "Account",
                "AccountTransaction",
                "BookkeepingPreference",
                "BookkeepingCategory",
                "RecurringRule",
                "SyncLedgerEntry",
                "AIChatTurnRecord",
                "UserSubscription",
            ]
        )

        let container = try AccountDataContainer.inMemory()
        #expect(container.storage == .inMemory)
    }
}
