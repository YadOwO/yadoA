import Foundation
import SwiftData
import Testing
@testable import yadoA

@Suite("Account 持久化边界", .serialized)
@MainActor
struct AccountPersistenceTests {
    /// 表单禁用保存与仓库最终校验必须同时阻止无法按分调整的初始余额。
    @Test("创建账户拒绝超出 CNY 精度的余额", arguments: [
        ("en_US", "100.001"), ("de_DE", "100,001")
    ])
    func rejectsExcessPrecision(localeID: String, amountText: String) throws {
        let locale = Locale(identifier: localeID)
        let dataContainer = try AccountDataContainer.inMemory()
        let repository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)
        var draft = AccountDraft(accountType: .cash, name: "现金", amountText: amountText)

        #expect(!draft.isFormValid(locale: locale))
        #expect(throws: AccountValidationError.invalidAmount) {
            try repository.save(draft, locale: locale)
        }
        #expect(try repository.accounts().isEmpty)
        #expect(try repository.defaultCandidates().isEmpty)

        draft.amountText = localeID == "de_DE" ? "100,01" : "100.01"
        #expect(draft.isFormValid(locale: locale))
        try repository.save(draft, locale: locale)
        #expect(try repository.account(id: draft.id)?.balance == Decimal(string: "100.01"))
    }

    /// 余额不是必填项：没填或只有空白时按 0 建账户，填了非法金额仍拒绝。
    @Test("创建账户时余额没填按 0 保存")
    func blankOpeningBalanceSavesAsZero() throws {
        let locale = Locale(identifier: "en_US")
        let dataContainer = try AccountDataContainer.inMemory()
        let repository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)
        let draft = AccountDraft(accountType: .cash, name: "现金", amountText: "  ")

        #expect(draft.isFormValid(locale: locale))
        try repository.save(draft, locale: locale)
        let account = try #require(try repository.account(id: draft.id))
        #expect(account.balance == 0)
        #expect(account.openingBalance == 0)

        #expect(AccountDraft.openingBalance(from: "", locale: locale) == 0)
        #expect(AccountDraft.openingBalance(from: "12.5", locale: locale) == Decimal(string: "12.5"))
        #expect(AccountDraft.openingBalance(from: "-1", locale: locale) == nil)
    }

    @Test("一个账户都没有时自动建现金账户并设为默认")
    func createsStarterCashAccountWhenEmpty() throws {
        let locale = Locale(identifier: "zh-Hans")
        let dataContainer = try AccountDataContainer.inMemory()
        let repository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)

        let starterID = try #require(try repository.createStarterAccountIfNeeded(locale: locale))
        let account = try #require(try repository.account(id: starterID))
        #expect(account.accountType == .cash)
        #expect(account.name == AccountType.cash.title(locale: locale))
        #expect(account.balance == 0)
        #expect(try repository.defaultResolution() == .valid(starterID))

        // 再调用一次不会重复建
        #expect(try repository.createStarterAccountIfNeeded(locale: locale) == nil)
        #expect(try repository.accounts().count == 1)
    }

    @Test("已有账户时不自动建现金账户")
    func skipsStarterAccountWhenAccountsExist() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let repository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)
        let wechat = AccountDraft(
            accountType: .virtualAccount,
            template: AccountTemplate.virtualAccounts[1],
            amountText: "10"
        )
        try repository.save(wechat, locale: Locale(identifier: "en_US"))

        #expect(try repository.createStarterAccountIfNeeded() == nil)
        #expect(try repository.accounts().map(\.id) == [wechat.id])
    }

    @Test("内存存储显式保存并拒绝重复 UUID")
    func savesAndRejectsDuplicateID() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let repository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)
        let id = UUID()
        let draft = AccountDraft(
            id: id,
            accountType: .cash,
            name: "现金",
            amountText: "40"
        )

        try repository.save(draft, locale: Locale(identifier: "en_US"))
        #expect(try repository.accounts().map(\.id) == [id])
        #expect(throws: AccountRepositoryError.duplicateID(id)) {
            try repository.save(draft, locale: Locale(identifier: "en_US"))
        }
        #expect(try repository.accounts().map(\.id) == [id])
    }

    @Test("编辑账户仅更新资料并保留余额、类型和创建时间")
    func updatesProfileWithoutChangingFinancialIdentity() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let repository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)
        let id = UUID()
        let createdAt = Date(timeIntervalSince1970: 100)
        let updatedAt = Date(timeIntervalSince1970: 200)
        try repository.save(
            AccountDraft(
                id: id,
                accountType: .cash,
                name: "现金",
                note: "旧备注",
                amountText: "40"
            ),
            now: createdAt
        )

        let original = try #require(try repository.account(id: id))
        var edit = AccountEditDraft(account: original)
        edit.name = "  旅行现金  "
        edit.note = "  备用  "
        edit.lastFourDigits = " 8x765 "

        try repository.update(edit, now: updatedAt)

        let account = try #require(try repository.account(id: id))
        #expect(account.name == "旅行现金")
        #expect(account.note == "备用")
        #expect(account.lastFourDigits == "8765")
        #expect(account.balance == 40)
        #expect(account.typeRawValue == AccountType.cash.rawValue)
        #expect(account.createdAt == createdAt)
        #expect(account.updatedAt == updatedAt)
    }

    /// 防止编辑页的「计入净资产」开关没和名称、备注一起保存，或只改名称时把已关掉的开关重置。
    @Test("编辑资料可以关掉、再打开「计入净资产」；只改名称的草稿保留原来的设置")
    func updatesCountsTowardNetWorthWithProfile() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let repository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)
        let id = UUID()
        try repository.save(
            AccountDraft(id: id, accountType: .customAsset, name: "公积金", amountText: "30000")
        )

        let created = try #require(try repository.account(id: id))
        #expect(created.excludedFromNetWorth == false)
        #expect(AccountEditDraft(account: created).countsTowardNetWorth)

        var exclude = AccountEditDraft(account: created)
        exclude.countsTowardNetWorth = false
        try repository.update(exclude)
        let excluded = try #require(try repository.account(id: id))
        #expect(excluded.excludedFromNetWorth)
        #expect(!excluded.countsTowardNetWorth)
        #expect(excluded.isActive)
        #expect(excluded.balance == 30000)

        // 语音这类只改名称的流程从账户取草稿，不碰开关
        var rename = AccountEditDraft(account: excluded)
        #expect(rename.countsTowardNetWorth == false)
        rename.name = "住房公积金"
        try repository.update(rename)
        let renamed = try #require(try repository.account(id: id))
        #expect(renamed.name == "住房公积金")
        #expect(renamed.excludedFromNetWorth)

        var include = AccountEditDraft(account: renamed)
        include.countsTowardNetWorth = true
        try repository.update(include)
        #expect(try repository.account(id: id)?.excludedFromNetWorth == false)
    }

    @Test("编辑保存失败会回滚资料并支持同一草稿重试")
    func failedUpdateRollsBackAndRetrySucceeds() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let seedRepository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)
        let id = UUID()
        try seedRepository.save(
            AccountDraft(
                id: id,
                accountType: .cash,
                name: "现金",
                amountText: "40"
            )
        )

        var shouldFail = true
        let repository = LocalAccountRepository(
            container: dataContainer.modelContainer,
            beforeSave: {
                if shouldFail { throw InjectedSaveFailure() }
            },
            defaults: LedgerTestDefaults.cny
        )
        var edit = AccountEditDraft(account: try #require(try repository.account(id: id)))
        edit.name = "旅行现金"

        #expect(throws: InjectedSaveFailure.self) {
            try repository.update(edit)
        }
        #expect(try repository.account(id: id)?.name == "现金")

        shouldFail = false
        try repository.update(edit)
        #expect(try repository.account(id: id)?.name == "旅行现金")
    }

    @Test("保存失败会回滚，使用同一草稿重试只生成一条记录")
    func failedSaveRollsBackAndRetryDoesNotDuplicate() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        var shouldFail = true
        let repository = LocalAccountRepository(
            container: dataContainer.modelContainer,
            beforeSave: {
                if shouldFail { throw InjectedSaveFailure() }
            },
            defaults: LedgerTestDefaults.cny
        )
        let draft = AccountDraft(
            id: UUID(),
            accountType: .creditCard,
            template: AccountTemplate.creditInstitutions[0],
            name: "信用账户",
            amountText: "2800"
        )

        #expect(throws: InjectedSaveFailure.self) {
            try repository.save(draft, locale: Locale(identifier: "en_US"))
        }
        #expect(try repository.accounts().isEmpty)

        shouldFail = false
        try repository.save(draft, locale: Locale(identifier: "en_US"))

        #expect(try repository.accounts().map(\.id) == [draft.id])
    }

    @Test("失败插入不会被自动保存机会变成幽灵记录")
    func failedInsertCannotAutosave() throws {
        let storeURL = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }
        let dataContainer = try AccountDataContainer.fileBacked(storeURL: storeURL)
        let repository = LocalAccountRepository(
            container: dataContainer.modelContainer,
            beforeSave: { throw InjectedSaveFailure() },
            defaults: LedgerTestDefaults.cny
        )
        let draft = AccountDraft(
            accountType: .cash,
            name: "不应保存",
            amountText: "10"
        )

        #expect(repository.modelContext.autosaveEnabled == false)
        #expect(throws: InjectedSaveFailure.self) {
            try repository.save(draft, locale: Locale(identifier: "en_US"))
        }
        #expect(try repository.accounts().isEmpty)

        let reopened = try AccountDataContainer.fileBacked(storeURL: storeURL)
        let reopenedRepository = LocalAccountRepository(container: reopened.modelContainer, defaults: LedgerTestDefaults.cny)
        #expect(try reopenedRepository.accounts().isEmpty)
    }

    @Test("文件容器重建后保留全部字段")
    func fileContainerPersistsAfterReopen() throws {
        let storeURL = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }
        let id = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_786_435_400)
        let draft = AccountDraft(
            id: id,
            accountType: .debitCard,
            template: AccountTemplate.banks(for: .debitCard)[1],
            name: "  日常卡  ",
            note: "  生活费  ",
            lastFourDigits: " 8x765 ",
            amountText: "1234.56"
        )

        do {
            let dataContainer = try AccountDataContainer.fileBacked(storeURL: storeURL)
            let repository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)
            try repository.save(
                draft,
                locale: Locale(identifier: "en_US"),
                now: timestamp
            )
        }

        let reopened = try AccountDataContainer.fileBacked(storeURL: storeURL)
        let repository = LocalAccountRepository(container: reopened.modelContainer, defaults: LedgerTestDefaults.cny)
        let account = try #require(try repository.account(id: id))

        #expect(account.typeRawValue == AccountType.debitCard.rawValue)
        #expect(account.templateID == draft.template?.id)
        #expect(account.name == "日常卡")
        #expect(account.note == "生活费")
        #expect(account.lastFourDigits == "8765")
        #expect(account.balance == Decimal(string: "1234.56"))
        #expect(account.currencyCode == "CNY")
        #expect(account.createdAt == timestamp)
        #expect(account.updatedAt == timestamp)
    }

    @Test("V4 文件容器重开后保留默认、停用状态和历史流水")
    func fileContainerPersistsBookkeepingLifecycleAfterReopen() throws {
        let storeURL = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }
        let accountID = UUID()
        let deactivatedAt = Date(timeIntervalSince1970: 1_786_435_500)

        do {
            let dataContainer = try AccountDataContainer.fileBacked(storeURL: storeURL)
            let repository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)
            try repository.save(
                AccountDraft(
                    id: accountID,
                    accountType: .cash,
                    name: "历史现金",
                    amountText: "10"
                )
            )
            try LocalExpenseRepository(container: dataContainer.modelContainer).save(
                DiningExpenseDraft(
                    id: UUID(),
                    accountID: accountID,
                    amountText: "10",
                    transactionDay: 20260821
                )
            )
            try repository.dispose(
                AccountDisposalExpectation(
                    accountID: accountID,
                    action: .deactivate,
                    expectedDefaultAccountID: accountID,
                    replacementAccountID: nil,
                    allowsNoDefault: true
                ),
                now: deactivatedAt
            )
        }

        let reopened = try AccountDataContainer.fileBacked(storeURL: storeURL)
        let repository = LocalAccountRepository(container: reopened.modelContainer, defaults: LedgerTestDefaults.cny)
        let account = try #require(try repository.account(id: accountID))

        #expect(account.deactivatedAt == deactivatedAt)
        #expect(account.balance == .zero)
        #expect(try repository.defaultResolution() == .none)
        #expect(
            try ModelContext(reopened.modelContainer)
                .fetchCount(FetchDescriptor<AccountTransaction>()) == 1
        )
    }

    @Test("生产存储与内存存储必须显式区分")
    func storageKindsAreExplicit() throws {
        let storeURL = temporaryStoreURL()
        let fileContainer = try AccountDataContainer.fileBacked(storeURL: storeURL)
        let memoryContainer = try AccountDataContainer.inMemory()

        #expect(fileContainer.storage == .file(storeURL))
        #expect(memoryContainer.storage == .inMemory)
    }

    @Test("重复初始化失败保留已有文件并维持阻断状态")
    func repeatedBootstrapFailurePreservesStore() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appending(path: "accounts.store")
        let sentinel = Data("existing-store".utf8)
        try sentinel.write(to: storeURL)
        var attempts = 0
        let bootstrap = LocalDataBootstrap {
            attempts += 1
            throw InjectedSaveFailure()
        }

        await bootstrap.activate()
        await bootstrap.retry()

        #expect(attempts == 2)
        #expect(bootstrap.phase == .failed(attempts: 2))
        #expect(bootstrap.failureKind == .dataPreserved)
        #expect(bootstrap.dataContainer == nil)
        #expect(bootstrap.lastFailure != nil)
        #expect(try Data(contentsOf: storeURL) == sentinel)
    }

    @Test("就绪后重复激活不会重建容器")
    func readyBootstrapDoesNotActivateTwice() async throws {
        var attempts = 0
        let storeURL = temporaryStoreURL()
        let bootstrap = LocalDataBootstrap {
            attempts += 1
            return try AccountDataContainer.fileBacked(storeURL: storeURL)
        }

        await bootstrap.activate()
        await bootstrap.activate()

        #expect(attempts == 1)
        #expect(bootstrap.phase == .ready)
        #expect(bootstrap.dataContainer?.storage == .file(storeURL))
    }

    @Test("生产引导拒绝临时存储")
    func bootstrapRejectsEphemeralStore() async throws {
        let bootstrap = LocalDataBootstrap {
            try AccountDataContainer.inMemory()
        }

        await bootstrap.activate()

        #expect(bootstrap.phase == .failed(attempts: 1))
        #expect(bootstrap.failureKind == .retryable)
        #expect(bootstrap.dataContainer == nil)
    }

    @Test("阻断状态文案支持中英文")
    func bootstrapCopyIsLocalized() {
        #expect(
            AccountLocalization.string(
                "local_data.error.retry_message",
                locale: Locale(identifier: "en")
            ).contains("Retry")
        )
        #expect(
            AccountLocalization.string(
                "local_data.error.title",
                locale: Locale(identifier: "en")
            ) == "Local Data Unavailable"
        )
        #expect(
            AccountLocalization.string(
                "local_data.error.title",
                locale: Locale(identifier: "zh-Hans")
            ) == "本地数据暂不可用"
        )
        #expect(
            AccountLocalization.string(
                "local_data.error.protection_message",
                locale: Locale(identifier: "en")
            ).contains("preserved")
        )
        #expect(
            AccountLocalization.string(
                "local_data.error.protection_message",
                locale: Locale(identifier: "zh-Hans")
            ).contains("保留")
        )
    }

    private func temporaryStoreURL() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
            .appending(path: "accounts.store")
    }
}

private struct InjectedSaveFailure: Error {}
