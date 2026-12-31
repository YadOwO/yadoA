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
            // V1、V2 的账户是冻结副本，没有「计入净资产」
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
            // V3 起流水和周期记账规则改了字段，旧库要用冻结的 V1 副本写入
            context.insert(
                FinanceSchemaV1.AccountTransaction(
                    id: transactionID,
                    accountID: accountID,
                    typeRawValue: AccountTransactionType.expense.rawValue,
                    categoryRawValue: ExpenseCategory.dining.rawValue,
                    amount: expenseAmount,
                    balanceBefore: nil,
                    balanceAfter: nil,
                    balanceDelta: nil,
                    counterpartAccountID: nil,
                    currencyCode: "CNY",
                    transactionDay: 20261115,
                    note: "午饭",
                    savedAt: timestamp,
                    recurringRuleID: nil
                )
            )
            context.insert(
                FinanceSchemaV1.RecurringRule(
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
        // V4 新增的「计入净资产」迁移后取默认值：计入
        #expect(account.excludedFromNetWorth == false)
        #expect(account.countsTowardNetWorth)

        let transaction = try #require(try context.fetch(FetchDescriptor<AccountTransaction>()).first)
        #expect(transaction.id == transactionID)
        #expect(transaction.accountID == accountID)
        #expect(transaction.amount == expenseAmount)
        #expect(transaction.categoryRawValue == ExpenseCategory.dining.rawValue)
        #expect(transaction.transactionDay == 20261115)
        #expect(transaction.note == "午饭")
        #expect(transaction.foreignAmount == nil)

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

    /// 防止外币记账加字段后，已经升到 V2 的库（带订阅）打不开，或老记录被当成外币记录。
    ///
    /// 用 `FinanceSchemaV2.schema` 建文件库，写入流水、周期记账规则和订阅后关掉；再用带迁移计划的容器重开，
    /// 三类记录都在，原币字段都是空，并且可以写入原币信息。
    @Test("V2 旧库迁到 V3 后原币字段为空，可以写入外币记录")
    func migratesV2StoreToV3WithEmptyForeignFields() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appending(path: "accounts.store")

        let accountID = UUID()
        let transactionID = UUID()
        let ruleID = UUID()
        let subscriptionID = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_794_700_800)

        do {
            let configuration = ModelConfiguration(
                "FinanceSchemaV9",
                schema: FinanceSchemaV2.schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            // 不带迁移计划直接建 V2 库，模拟已经升到 V2 的手机
            let legacy = try ModelContainer(
                for: FinanceSchemaV2.schema,
                configurations: [configuration]
            )
            let context = ModelContext(legacy)
            // V1、V2 的账户是冻结副本，没有「计入净资产」
            context.insert(
                FinanceSchemaV2.Account(
                    id: accountID,
                    typeRawValue: AccountType.debitCard.rawValue,
                    templateID: nil,
                    name: "工资卡",
                    note: nil,
                    lastFourDigits: nil,
                    balance: 500,
                    openingBalance: 500,
                    currencyCode: "USD",
                    createdAt: timestamp,
                    updatedAt: timestamp
                )
            )
            context.insert(
                FinanceSchemaV1.AccountTransaction(
                    id: transactionID,
                    accountID: accountID,
                    typeRawValue: AccountTransactionType.expense.rawValue,
                    categoryRawValue: ExpenseCategory.dining.rawValue,
                    amount: 12,
                    balanceBefore: nil,
                    balanceAfter: nil,
                    balanceDelta: nil,
                    counterpartAccountID: nil,
                    currencyCode: "USD",
                    transactionDay: 20261115,
                    note: nil,
                    savedAt: timestamp,
                    recurringRuleID: nil
                )
            )
            context.insert(
                FinanceSchemaV1.RecurringRule(
                    id: ruleID,
                    entryTypeRawValue: BookkeepingEntryType.expense.rawValue,
                    accountID: accountID,
                    categoryKey: ExpenseCategory.housing.rawValue,
                    amount: 1500,
                    note: nil,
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
                FinanceSchemaV2.UserSubscription(
                    id: subscriptionID,
                    name: "Netflix",
                    amount: 15,
                    frequencyRawValue: RecurringFrequency.monthly.rawValue,
                    anchorDay: 20261205,
                    categoryRawValue: UserSubscriptionCategory.media.rawValue,
                    channelRawValue: UserSubscriptionChannel.card.rawValue,
                    statusRawValue: UserSubscriptionStatus.active.rawValue,
                    accessEndDay: nil,
                    reminderDaysBefore: nil,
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

        let transaction = try #require(try context.fetch(FetchDescriptor<AccountTransaction>()).first)
        #expect(transaction.id == transactionID)
        #expect(transaction.amount == 12)
        #expect(transaction.originalAmount == nil)
        #expect(transaction.originalCurrencyCode == nil)
        #expect(transaction.exchangeRate == nil)

        let rule = try #require(try context.fetch(FetchDescriptor<RecurringRule>()).first)
        #expect(rule.id == ruleID)
        #expect(rule.amount == 1500)
        #expect(rule.foreignAmount == nil)

        let subscription = try #require(try context.fetch(FetchDescriptor<UserSubscription>()).first)
        #expect(subscription.id == subscriptionID)
        #expect(subscription.amount == 15)
        #expect(subscription.foreignAmount == nil)

        let rate = try #require(Decimal(string: "1.0815"))
        transaction.setForeignAmount(ForeignAmount(amount: 11, currencyCode: "EUR", rate: rate))
        try context.save()
        let saved = try #require(try context.fetch(FetchDescriptor<AccountTransaction>()).first)
        #expect(saved.foreignAmount == ForeignAmount(amount: 11, currencyCode: "EUR", rate: rate))
    }

    /// 防止给账户加「计入净资产」后，已经是 V3 的库（带外币字段）打不开，或老账户迁移后变成不计入。
    ///
    /// 先用 `FinanceSchemaV3.schema` 建文件库，写入两个账户（一个启用、一个停用）和一条订阅后关掉；
    /// 再用 `AccountDataContainer.fileBacked(storeURL:)` 重开，记录数、关键字段不变，两个账户都是计入净资产，
    /// 新字段可以改成不计入并保存。
    @Test("V3 库迁到 V4 后账户数据不变，老账户都计入净资产")
    func migratesV3StoreToV4WithAccountsCountedInNetWorth() throws {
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
                schema: FinanceSchemaV3.schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            let legacy = try ModelContainer(
                for: FinanceSchemaV3.schema,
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
            // V6 起订阅改了字段，V3 旧库要用冻结的副本写入
            context.insert(
                FinanceSchemaV3.UserSubscription(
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

    /// 防止给账户加外币币种、给流水加转入金额后，已经是 V4 的库打不开，或老账户、老转账迁移后变了样。
    ///
    /// 先用 `FinanceSchemaV4.schema` 建文件库，写入一个账户（关掉了计入净资产）和一笔转账后关掉；
    /// 再用 `AccountDataContainer.fileBacked(storeURL:)` 重开：记录数和关键字段不变，账户是普通账户，
    /// 转账没有转入金额、转入金额就是转出金额；两个新字段可以写入并读回。
    @Test("V4 库迁到 V5 后账户都是普通账户，老转账转入金额等于转出金额")
    func migratesV4StoreToV5WithPlainAccountsAndTransfers() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appending(path: "accounts.store")

        let cashID = UUID()
        let bankID = UUID()
        let transferID = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_797_000_000)
        let amount = try #require(Decimal(string: "120.50"))

        do {
            let configuration = ModelConfiguration(
                "FinanceSchemaV9",
                schema: FinanceSchemaV4.schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            let legacy = try ModelContainer(
                for: FinanceSchemaV4.schema,
                configurations: [configuration]
            )
            let context = ModelContext(legacy)
            context.insert(
                FinanceSchemaV4.Account(
                    id: cashID,
                    typeRawValue: AccountType.cash.rawValue,
                    templateID: nil,
                    name: "现金",
                    note: nil,
                    lastFourDigits: nil,
                    balance: 500,
                    openingBalance: 620.5,
                    currencyCode: "CNY",
                    createdAt: timestamp,
                    updatedAt: timestamp,
                    excludedFromNetWorth: true
                )
            )
            context.insert(
                FinanceSchemaV4.Account(
                    id: bankID,
                    typeRawValue: AccountType.customAsset.rawValue,
                    templateID: nil,
                    name: "存款",
                    note: nil,
                    lastFourDigits: nil,
                    balance: amount,
                    openingBalance: 0,
                    currencyCode: "CNY",
                    createdAt: timestamp,
                    updatedAt: timestamp
                )
            )
            context.insert(
                FinanceSchemaV3.AccountTransaction(
                    id: transferID,
                    accountID: cashID,
                    typeRawValue: AccountTransactionType.transfer.rawValue,
                    categoryRawValue: nil,
                    amount: amount,
                    balanceBefore: nil,
                    balanceAfter: nil,
                    balanceDelta: nil,
                    counterpartAccountID: bankID,
                    currencyCode: "CNY",
                    transactionDay: 20261210,
                    note: "存钱",
                    savedAt: timestamp
                )
            )
            try context.save()
        }

        let reopened = try AccountDataContainer.fileBacked(storeURL: storeURL)
        let context = ModelContext(reopened.modelContainer)

        #expect(try context.fetchCount(FetchDescriptor<Account>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<AccountTransaction>()) == 1)

        let accounts = try context.fetch(FetchDescriptor<Account>())
        let cash = try #require(accounts.first { $0.id == cashID })
        #expect(cash.balance == 500)
        #expect(cash.openingBalance == Decimal(string: "620.5"))
        #expect(cash.excludedFromNetWorth)
        #expect(cash.foreignCurrencyCode == nil)
        #expect(!cash.isForeignCurrency)
        #expect(cash.balanceCurrencyCode == "CNY")

        let transfer = try #require(try context.fetch(FetchDescriptor<AccountTransaction>()).first)
        #expect(transfer.counterpartAccountID == bankID)
        #expect(transfer.counterpartAmount == nil)
        #expect(transfer.transferInAmount(amount) == amount)
        #expect(transfer.note == "存钱")

        // 迁移后新字段可以正常写入并读回
        let bank = try #require(accounts.first { $0.id == bankID })
        bank.foreignCurrencyCode = "USD"
        transfer.counterpartAmount = 17
        try context.save()
        let verify = ModelContext(reopened.modelContainer)
        let rereadBank = try #require(try verify.fetch(FetchDescriptor<Account>()).first { $0.id == bankID })
        #expect(rereadBank.isForeignCurrency)
        #expect(rereadBank.balanceCurrencyCode == "USD")
        let rereadTransfer = try #require(try verify.fetch(FetchDescriptor<AccountTransaction>()).first)
        #expect(rereadTransfer.transferInAmount(amount) == 17)
    }

    /// 防止给订阅加开始日和价格变化后，已经是 V5 的库打不开，或老订阅迁移后变了样。
    ///
    /// 先用 `FinanceSchemaV5.schema` 建文件库，写入一条外币订阅（冻结的 V3 副本）后关掉；
    /// 再用 `AccountDataContainer.fileBacked(storeURL:)` 重开：记录数和关键字段不变，两个新字段都是空；
    /// 新字段可以写入并读回。
    @Test("V5 库迁到 V6 后老订阅没有开始日和价格变化，新字段可以写入")
    func migratesV5StoreToV6WithEmptySubscriptionHistory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appending(path: "accounts.store")

        let subscriptionID = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_797_500_000)
        let rate = try #require(Decimal(string: "7.16"))

        do {
            let configuration = ModelConfiguration(
                "FinanceSchemaV9",
                schema: FinanceSchemaV5.schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            let legacy = try ModelContainer(
                for: FinanceSchemaV5.schema,
                configurations: [configuration]
            )
            let context = ModelContext(legacy)
            let subscription = FinanceSchemaV3.UserSubscription(
                id: subscriptionID,
                name: "ChatGPT Plus",
                amount: 143,
                frequencyRawValue: RecurringFrequency.monthly.rawValue,
                anchorDay: 20261220,
                categoryRawValue: UserSubscriptionCategory.ai.rawValue,
                channelRawValue: UserSubscriptionChannel.card.rawValue,
                statusRawValue: UserSubscriptionStatus.active.rawValue,
                accessEndDay: nil,
                reminderDaysBefore: 3,
                note: "工作用",
                recurringRuleID: nil,
                createdAt: timestamp,
                updatedAt: timestamp
            )
            subscription.originalAmount = 20
            subscription.originalCurrencyCode = "USD"
            subscription.exchangeRate = rate
            context.insert(subscription)
            try context.save()
        }

        let reopened = try AccountDataContainer.fileBacked(storeURL: storeURL)
        let context = ModelContext(reopened.modelContainer)

        #expect(try context.fetchCount(FetchDescriptor<UserSubscription>()) == 1)
        let subscription = try #require(try context.fetch(FetchDescriptor<UserSubscription>()).first)
        #expect(subscription.id == subscriptionID)
        #expect(subscription.name == "ChatGPT Plus")
        #expect(subscription.amount == 143)
        #expect(subscription.anchorDay == 20261220)
        #expect(subscription.reminderDaysBefore == 3)
        #expect(subscription.note == "工作用")
        #expect(subscription.foreignAmount == ForeignAmount(amount: 20, currencyCode: "USD", rate: rate))
        #expect(subscription.createdAt == timestamp)
        // V6 新增的两个字段迁移后都是空
        #expect(subscription.startDay == nil)
        #expect(subscription.priceHistoryData == nil)
        #expect(subscription.priceHistory.isEmpty)

        // 迁移后新字段可以正常写入并读回
        let change = UserSubscriptionPriceChange(effectiveDay: 20261220, previousAmount: 20, amount: 22, currencyCode: "USD")
        subscription.startDay = 20250320
        subscription.priceHistory = [change]
        try context.save()
        let verify = ModelContext(reopened.modelContainer)
        let reread = try #require(try verify.fetch(FetchDescriptor<UserSubscription>()).first)
        #expect(reread.startDay == 20250320)
        let expected: [UserSubscriptionPriceChange] = [change]
        #expect(reread.priceHistory == expected)
    }

    /// 防止给订阅加试用结束日后，已经是 V6 的库打不开，或老订阅迁移后变了样。
    ///
    /// 先用 `FinanceSchemaV6.schema` 建文件库，写入一条有开始日和价格变化、状态是试用的订阅（冻结的 V6 副本）后关掉；
    /// 再用 `AccountDataContainer.fileBacked(storeURL:)` 重开：记录数和关键字段不变，试用结束日为空；
    /// 试用结束日可以写入并读回。
    @Test("V6 库迁到 V7 后老订阅没有试用结束日，原有字段不变，新字段可以写入")
    func migratesV6StoreToV7WithEmptyTrialEndDay() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appending(path: "accounts.store")

        let subscriptionID = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_797_500_000)
        let history = try #require(
            UserSubscriptionPriceHistory.encode([
                UserSubscriptionPriceChange(effectiveDay: 20261218, previousAmount: 15, amount: 18, currencyCode: "CNY"),
            ])
        )

        do {
            let configuration = ModelConfiguration(
                "FinanceSchemaV9",
                schema: FinanceSchemaV6.schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            let legacy = try ModelContainer(
                for: FinanceSchemaV6.schema,
                configurations: [configuration]
            )
            let context = ModelContext(legacy)
            let subscription = FinanceSchemaV6.UserSubscription(
                id: subscriptionID,
                name: "iCloud+",
                amount: 18,
                frequencyRawValue: RecurringFrequency.monthly.rawValue,
                anchorDay: 20261218,
                categoryRawValue: UserSubscriptionCategory.cloud.rawValue,
                channelRawValue: UserSubscriptionChannel.appStore.rawValue,
                statusRawValue: UserSubscriptionStatus.trial.rawValue,
                accessEndDay: nil,
                reminderDaysBefore: 2,
                note: "家庭共享",
                recurringRuleID: nil,
                createdAt: timestamp,
                updatedAt: timestamp,
                startDay: 20261118,
                priceHistoryData: history
            )
            subscription.originalAmount = 3
            subscription.originalCurrencyCode = "USD"
            subscription.exchangeRate = 7
            context.insert(subscription)
            try context.save()
        }

        let reopened = try AccountDataContainer.fileBacked(storeURL: storeURL)
        let context = ModelContext(reopened.modelContainer)

        #expect(try context.fetchCount(FetchDescriptor<UserSubscription>()) == 1)
        let subscription = try #require(try context.fetch(FetchDescriptor<UserSubscription>()).first)
        #expect(subscription.id == subscriptionID)
        #expect(subscription.name == "iCloud+")
        #expect(subscription.amount == 18)
        #expect(subscription.anchorDay == 20261218)
        #expect(subscription.status == .trial)
        #expect(subscription.reminderDaysBefore == 2)
        #expect(subscription.note == "家庭共享")
        #expect(subscription.foreignAmount == ForeignAmount(amount: 3, currencyCode: "USD", rate: 7))
        #expect(subscription.startDay == 20261118)
        #expect(subscription.priceHistoryData == history)
        #expect(subscription.priceHistory.count == 1)
        #expect(subscription.createdAt == timestamp)
        // V7 新增的试用结束日迁移后是空
        #expect(subscription.trialEndDay == nil)

        // 迁移后新字段可以正常写入并读回
        subscription.trialEndDay = 20261218
        try context.save()
        let verify = ModelContext(reopened.modelContainer)
        let reread = try #require(try verify.fetch(FetchDescriptor<UserSubscription>()).first)
        #expect(reread.trialEndDay == 20261218)
        #expect(reread.startDay == 20261118)
    }

    @Test("V7 库迁到 V8 后原有数据不变，没有预算，可以写入预算")
    func migratesV7StoreToV8WithoutBudgets() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appending(path: "accounts.store")
        let ruleID = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_797_000_000)

        do {
            let configuration = ModelConfiguration(
                "FinanceSchemaV9",
                schema: FinanceSchemaV7.schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            let legacy = try ModelContainer(for: FinanceSchemaV7.schema, configurations: [configuration])
            let context = ModelContext(legacy)
            context.insert(RecurringRule(
                id: ruleID,
                entryTypeRawValue: BookkeepingEntryType.expense.rawValue,
                accountID: UUID(),
                categoryKey: ExpenseCategory.dining.rawValue,
                amount: 18,
                note: "早餐",
                frequencyRawValue: RecurringFrequency.monthly.rawValue,
                anchorDay: 20261201,
                nextDueDay: 20270101,
                endDay: nil,
                pausedAt: nil,
                createdAt: timestamp,
                updatedAt: timestamp
            ))
            try context.save()
        }

        let reopened = try AccountDataContainer.fileBacked(storeURL: storeURL)
        let context = ModelContext(reopened.modelContainer)
        let rule = try #require(try context.fetch(FetchDescriptor<RecurringRule>()).first)
        #expect(rule.id == ruleID)
        #expect(rule.amount == 18)
        #expect(try context.fetchCount(FetchDescriptor<SpendingBudget>()) == 0)

        try LocalBudgetRepository(container: reopened.modelContainer).setBudget(6_000, categoryKey: nil)
        let verify = ModelContext(reopened.modelContainer)
        let budget = try #require(try verify.fetch(FetchDescriptor<SpendingBudget>()).first)
        #expect(budget.amount == 6_000)
        #expect(budget.isTotal)
    }

    @Test("V8 库迁到 V9 后流水不变、没有退款，可以写入退款")
    func migratesV8StoreToV9WithoutRefunds() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appending(path: "accounts.store")
        let expenseID = UUID()
        let transferID = UUID()
        let rate = try #require(Decimal(string: "7.8"))

        do {
            let configuration = ModelConfiguration(
                "FinanceSchemaV9",
                schema: FinanceSchemaV8.schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            let legacy = try ModelContainer(for: FinanceSchemaV8.schema, configurations: [configuration])
            let context = ModelContext(legacy)
            context.insert(FinanceSchemaV5.AccountTransaction(
                id: expenseID,
                accountID: UUID(),
                typeRawValue: AccountTransactionType.expense.rawValue,
                categoryRawValue: ExpenseCategory.shopping.rawValue,
                amount: 156,
                balanceBefore: nil,
                balanceAfter: nil,
                balanceDelta: nil,
                counterpartAccountID: nil,
                currencyCode: "CNY",
                transactionDay: 20261226,
                note: "T 恤",
                savedAt: Date(timeIntervalSince1970: 1_797_000_000),
                originalAmount: 20,
                originalCurrencyCode: "EUR",
                exchangeRate: rate
            ))
            context.insert(FinanceSchemaV5.AccountTransaction(
                id: transferID,
                accountID: UUID(),
                typeRawValue: AccountTransactionType.transfer.rawValue,
                categoryRawValue: nil,
                amount: 720,
                balanceBefore: nil,
                balanceAfter: nil,
                balanceDelta: nil,
                counterpartAccountID: UUID(),
                currencyCode: "CNY",
                transactionDay: 20261226,
                note: nil,
                savedAt: Date(timeIntervalSince1970: 1_797_000_100),
                counterpartAmount: 100
            ))
            try context.save()
        }

        let reopened = try AccountDataContainer.fileBacked(storeURL: storeURL)
        let context = ModelContext(reopened.modelContainer)
        #expect(try context.fetchCount(FetchDescriptor<AccountTransaction>()) == 2)
        let expense = try #require(try context.transaction(id: expenseID))
        #expect(expense.amount == 156)
        #expect(expense.note == "T 恤")
        #expect(expense.foreignAmount == ForeignAmount(amount: 20, currencyCode: "EUR", rate: rate))
        #expect(expense.refundedAmount == nil)
        let transfer = try #require(try context.transaction(id: transferID))
        #expect(transfer.counterpartAmount == 100)

        // 迁移后新字段可以正常写入并读回
        expense.refundedAmount = 5
        try context.save()
        let verify = ModelContext(reopened.modelContainer)
        let reread = try #require(try verify.transaction(id: expenseID))
        #expect(reread.refundedAmount == 5)
    }

    @Test("V9 库迁到 V10 后流水、退款都不变，全部在日常里，可以放进小账本")
    func migratesV9StoreToV10WithoutSmallLedgers() throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appending(path: "accounts.store")
        let expenseID = UUID()

        do {
            let configuration = ModelConfiguration(
                "FinanceSchemaV9",
                schema: FinanceSchemaV9.schema,
                url: storeURL,
                cloudKitDatabase: .none
            )
            let legacy = try ModelContainer(for: FinanceSchemaV9.schema, configurations: [configuration])
            let context = ModelContext(legacy)
            context.insert(FinanceSchemaV9.AccountTransaction(
                id: expenseID,
                accountID: UUID(),
                typeRawValue: AccountTransactionType.expense.rawValue,
                categoryRawValue: ExpenseCategory.travel.rawValue,
                amount: 1_680,
                balanceBefore: nil,
                balanceAfter: nil,
                balanceDelta: nil,
                counterpartAccountID: nil,
                currencyCode: "CNY",
                transactionDay: 20261219,
                note: "酒店",
                savedAt: Date(timeIntervalSince1970: 1_797_000_000),
                refundedAmount: 20
            ))
            context.insert(SpendingBudget(
                categoryKey: nil, amount: 6_000,
                createdAt: Date(timeIntervalSince1970: 1_797_000_000), updatedAt: Date(timeIntervalSince1970: 1_797_000_000)
            ))
            try context.save()
        }

        let reopened = try AccountDataContainer.fileBacked(storeURL: storeURL)
        let context = ModelContext(reopened.modelContainer)
        let expense = try #require(try context.transaction(id: expenseID))
        #expect(expense.amount == 1_680)
        #expect(expense.note == "酒店")
        #expect(expense.refundedAmount == 20)
        #expect(expense.smallLedgerID == nil)
        #expect(!expense.isKeptApart)
        #expect(try context.fetchCount(FetchDescriptor<SpendingBudget>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<SmallLedger>()) == 0)
        #expect(try context.fetchCount(AccountTransaction.bookkeepingEntriesDescriptor()) == 1)

        // 迁移后可以新建小账本，把老流水放进去
        let repository = LocalSmallLedgerRepository(container: reopened.modelContainer)
        let ledgerID = try repository.create(name: "日本旅行", countsInMonth: false)
        try repository.move([expenseID], to: ledgerID)
        let verify = ModelContext(reopened.modelContainer)
        #expect(try verify.transaction(id: expenseID)?.smallLedgerID == ledgerID)
        #expect(try verify.fetchCount(AccountTransaction.bookkeepingEntriesDescriptor()) == 0)
    }

    /// 防止新增版本时忘记同步更新当前 schema，或迁移计划与容器各自指向不同版本。
    ///
    /// 当前 schema 必须取自迁移计划里的最新版本：目前是 V1（9.0.0）到 V10（18.0.0）十个版本、九步迁移，
    /// V10 包含全部 11 个顶层模型；带迁移计划的内存容器也必须能正常创建。
    @Test("当前 schema 指向迁移计划里的最新版本 18.0.0")
    func currentSchemaIsLatestVersionedSchema() throws {
        #expect(FinanceSchemaV1.versionIdentifier == Schema.Version(9, 0, 0))
        #expect(FinanceSchemaV2.versionIdentifier == Schema.Version(10, 0, 0))
        #expect(FinanceSchemaV3.versionIdentifier == Schema.Version(11, 0, 0))
        #expect(FinanceSchemaV4.versionIdentifier == Schema.Version(12, 0, 0))
        #expect(FinanceSchemaV5.versionIdentifier == Schema.Version(13, 0, 0))
        #expect(FinanceSchemaV6.versionIdentifier == Schema.Version(14, 0, 0))
        #expect(FinanceSchemaV7.versionIdentifier == Schema.Version(15, 0, 0))
        #expect(FinanceSchemaV8.versionIdentifier == Schema.Version(16, 0, 0))
        #expect(FinanceSchemaV9.versionIdentifier == Schema.Version(17, 0, 0))
        #expect(FinanceSchemaV10.versionIdentifier == Schema.Version(18, 0, 0))

        let latest = try #require(FinanceMigrationPlan.schemas.last)
        #expect(ObjectIdentifier(latest) == ObjectIdentifier(FinanceSchemaV10.self))
        #expect(FinanceMigrationPlan.schemas.count == 10)
        #expect(FinanceMigrationPlan.stages.count == 9)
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
                "SpendingBudget",
                "SmallLedger",
                "SmallLedgerLink",
            ]
        )

        let container = try AccountDataContainer.inMemory()
        #expect(container.storage == .inMemory)
    }
}
