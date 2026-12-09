import Foundation
import SwiftData
import Testing
@testable import yadoA

@Suite("备份导入服务", .serialized)
@MainActor
struct BackupImportServiceTests {
    /// 每个用例独享的导出目录，避免并行用例互相清扫文件。
    private func makeExportDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "backup-import-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    /// 构造覆盖启用/停用账户、三类流水与默认偏好的完整夹具。
    private func makeSeededContainer() throws -> AccountDataContainer {
        let container = try AccountDataContainer.inMemory()
        let accountRepository = LocalAccountRepository(container: container.modelContainer, defaults: LedgerTestDefaults.cny)
        let activeID = UUID()
        let deactivatedID = UUID()

        try accountRepository.save(
            AccountDraft(id: activeID, accountType: .cash, name: "现金", amountText: "10"),
            locale: Locale(identifier: "en_US")
        )
        try accountRepository.save(
            AccountDraft(
                id: deactivatedID,
                accountType: .creditCard,
                template: AccountTemplate.creditInstitutions[0],
                name: "信用卡",
                amountText: "0"
            ),
            locale: Locale(identifier: "en_US")
        )
        try LocalExpenseRepository(container: container.modelContainer).save(
            DiningExpenseDraft(
                id: UUID(),
                accountID: activeID,
                entryType: .expense,
                expenseCategoryKey: ExpenseCategory.dining.rawValue,
                amountText: "1.5",
                transactionDay: 20260902
            ),
            savedAt: Date(timeIntervalSince1970: 100)
        )
        try LocalExpenseRepository(container: container.modelContainer).save(
            DiningExpenseDraft(
                id: UUID(),
                accountID: activeID,
                entryType: .income,
                incomeCategoryKey: IncomeCategory.salary.rawValue,
                amountText: "100",
                transactionDay: 20260901
            ),
            savedAt: Date(timeIntervalSince1970: 200)
        )
        _ = try LocalBalanceAdjustmentRepository(container: container.modelContainer).save(
            BalanceAdjustmentDraft(id: UUID(), accountID: activeID, amountText: "200"),
            now: Date(timeIntervalSince1970: 300)
        )
        try accountRepository.dispose(
            AccountDisposalExpectation(
                accountID: deactivatedID,
                action: .deactivate,
                expectedDefaultAccountID: activeID,
                replacementAccountID: nil,
                allowsNoDefault: false
            ),
            now: Date(timeIntervalSince1970: 400)
        )
        return container
    }

    /// 导出容器当前内容并解码为备份信封，作为比较基准。
    private func snapshot(of container: AccountDataContainer) throws -> BackupFile {
        let service = BackupExportService(
            container: container.modelContainer,
            exportDirectory: makeExportDirectory(),
            now: { Date(timeIntervalSince1970: 1_000) }
        )
        return try BackupFileEncoding.decode(Data(contentsOf: service.export()))
    }

    /// 生成只含一个现金账户的最小合法备份，供逐项破坏。
    private func makeBackup(
        formatVersion: Int = BackupFormatVersion.current,
        accounts: [BackupAccount]? = nil,
        transactions: [BackupTransaction] = [],
        preference: BackupBookkeepingPreference? = nil,
        categories: [BackupCategory] = []
    ) -> BackupFile {
        BackupFile(
            formatVersion: formatVersion,
            exportedAt: Date(timeIntervalSince1970: 1_000),
            appVersion: "1.0",
            appBuild: "1",
            accounts: accounts ?? [makeAccount(id: Self.accountID)],
            transactions: transactions,
            bookkeepingPreference: preference,
            categories: categories
        )
    }

    private nonisolated static let accountID = UUID()

    private func makeAccount(
        id: UUID,
        name: String = "现金",
        balance: String = "10",
        currencyCode: String = "CNY",
        excludedFromNetWorth: Bool = false
    ) -> BackupAccount {
        BackupAccount(
            id: id,
            type: AccountType.cash.rawValue,
            templateID: nil,
            name: name,
            note: nil,
            lastFourDigits: nil,
            balance: balance,
            currencyCode: currencyCode,
            createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 20),
            deactivatedAt: nil,
            excludedFromNetWorth: excludedFromNetWorth
        )
    }

    private func makeExpense(
        id: UUID = UUID(),
        accountID: UUID = BackupImportServiceTests.accountID,
        amount: String? = "12.5",
        currencyCode: String = "CNY",
        transactionDay: Int = 20260902
    ) -> BackupTransaction {
        BackupTransaction(
            id: id,
            accountID: accountID,
            type: AccountTransactionType.expense.rawValue,
            category: ExpenseCategory.dining.rawValue,
            amount: amount,
            balanceBefore: nil,
            balanceAfter: nil,
            balanceDelta: nil,
            currencyCode: currencyCode,
            transactionDay: transactionDay,
            note: nil,
            savedAt: Date(timeIntervalSince1970: 30)
        )
    }

    /// 从默认账户转出的一笔转账快照。
    private func makeTransfer(
        id: UUID = UUID(),
        toAccountID: UUID,
        currencyCode: String = "CNY"
    ) -> BackupTransaction {
        BackupTransaction(
            id: id,
            accountID: Self.accountID,
            type: AccountTransactionType.transfer.rawValue,
            category: nil,
            amount: "20",
            balanceBefore: nil,
            balanceAfter: nil,
            balanceDelta: nil,
            counterpartAccountID: toAccountID,
            currencyCode: currencyCode,
            transactionDay: 20261022,
            note: nil,
            savedAt: Date(timeIntervalSince1970: 40)
        )
    }

    private func encode(_ backup: BackupFile) throws -> Data {
        try BackupFileEncoding.makeEncoder().encode(backup)
    }

    /// 把分类的 `updatedAt` 统一抹成固定值，便于比较两次恢复的分类内容。
    ///
    /// 备份里缺少的预置分类在校验时按当时的时间补齐，两次校验相隔几毫秒，`updatedAt` 必然不同；
    /// 比较时只关心其余字段是否一致。
    private func ignoringUpdatedAt(_ categories: [BackupCategory]) -> [BackupCategory] {
        categories.map { category in
            BackupCategory(
                id: category.id,
                direction: category.direction,
                key: category.key,
                customName: category.customName,
                symbolName: category.symbolName,
                sortIndex: category.sortIndex,
                updatedAt: Date(timeIntervalSince1970: 0),
                deletedAt: category.deletedAt,
                replacementKey: category.replacementKey
            )
        }
    }

    @Test("导出后恢复到空设备：账户、流水与偏好完全一致")
    func roundTripIntoEmptyStoreReproducesEverything() async throws {
        let source = try makeSeededContainer()
        let original = try snapshot(of: source)
        let fileURL = makeExportDirectory().appending(path: "source.yadoabackup")
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try encode(original).write(to: fileURL)

        let target = try AccountDataContainer.inMemory()
        let service = BackupImportService(container: target.modelContainer, defaults: LedgerTestDefaults.cny)
        let plan = try await service.prepare(from: fileURL)

        #expect(plan.replacesExistingData == false)
        #expect(plan.accountCount == 2)
        #expect(plan.transactionCount == 3)

        try service.restore(plan)
        let restored = try snapshot(of: target)

        #expect(restored.accounts == original.accounts)
        #expect(restored.transactions == original.transactions)
        #expect(restored.bookkeepingPreference == original.bookkeepingPreference)
    }

    /// 防止恢复备份时「计入净资产」丢失，或旧备份（没有这个键）的账户恢复成不计入。
    @Test("恢复后不计入净资产的账户仍不计入，旧格式缺键的账户恢复为计入，再导出原样保留")
    func restoreKeepsExcludedFromNetWorth() throws {
        let countedID = UUID()
        let excludedID = UUID()
        let backup = makeBackup(accounts: [
            makeAccount(id: countedID, name: "现金"),
            makeAccount(id: excludedID, name: "公积金", balance: "30000", excludedFromNetWorth: true),
        ])
        // 计入的账户编码时不写这个键，和旧版本导出的备份一样
        let data = try encode(backup)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let encodedAccounts = try #require(object["accounts"] as? [[String: Any]])
        #expect(!encodedAccounts[0].keys.contains("excludedFromNetWorth"))

        let target = try AccountDataContainer.inMemory()
        let service = BackupImportService(container: target.modelContainer, defaults: LedgerTestDefaults.cny)
        try service.restore(try service.prepare(from: data))

        let context = ModelContext(target.modelContainer)
        let accounts = try context.fetch(FetchDescriptor<Account>())
        let counted = try #require(accounts.first { $0.id == countedID })
        let excluded = try #require(accounts.first { $0.id == excludedID })
        #expect(counted.excludedFromNetWorth == false)
        #expect(counted.countsTowardNetWorth)
        #expect(excluded.excludedFromNetWorth)
        #expect(!excluded.countsTowardNetWorth)
        // 不计入只影响净资产，账户本身照常启用
        #expect(excluded.isActive)

        let exported = try snapshot(of: target)
        #expect(exported.accounts.first { $0.id == excludedID }?.excludedFromNetWorth == true)
        #expect(exported.accounts.first { $0.id == countedID }?.excludedFromNetWorth == false)
    }

    @Test("恢复整体替换现有数据：同 UUID 覆盖，备份之外的记录删除")
    func restoreReplacesExistingData() throws {
        let container = try makeSeededContainer()
        let original = try snapshot(of: container)
        let activeID = try #require(original.bookkeepingPreference?.defaultAccountID)

        // 备份之后继续记账并新建账户，制造与备份的差异。
        try LocalExpenseRepository(container: container.modelContainer).save(
            DiningExpenseDraft(
                id: UUID(),
                accountID: activeID,
                entryType: .expense,
                expenseCategoryKey: ExpenseCategory.shopping.rawValue,
                amountText: "50",
                transactionDay: 20260903
            ),
            savedAt: Date(timeIntervalSince1970: 500)
        )
        try LocalAccountRepository(container: container.modelContainer, defaults: LedgerTestDefaults.cny).save(
            AccountDraft(id: UUID(), accountType: .cash, name: "备份后新建", amountText: "5"),
            locale: Locale(identifier: "en_US")
        )

        let service = BackupImportService(container: container.modelContainer, defaults: LedgerTestDefaults.cny)
        let plan = try service.prepare(from: try encode(original))
        #expect(plan.replacesExistingData)

        try service.restore(plan)
        let restored = try snapshot(of: container)

        #expect(restored.accounts == original.accounts)
        #expect(restored.transactions == original.transactions)
        #expect(restored.bookkeepingPreference == original.bookkeepingPreference)
    }

    @Test("本机只有订阅、没有账户和流水时，导入不含订阅的备份仍算替换现有数据")
    func subscriptionsCountAsExistingData() throws {
        let container = try AccountDataContainer.inMemory()
        let context = ModelContext(container.modelContainer)
        context.insert(UserSubscription(
            id: UUID(), name: "Netflix", amount: 68, frequencyRawValue: RecurringFrequency.monthly.rawValue,
            anchorDay: 20261028, categoryRawValue: "media", channelRawValue: "appStore", statusRawValue: "active",
            accessEndDay: nil, reminderDaysBefore: nil, note: nil, recurringRuleID: nil, createdAt: .now, updatedAt: .now
        ))
        try context.save()
        let service = BackupImportService(container: container.modelContainer, defaults: LedgerTestDefaults.cny)

        let plan = try service.prepare(from: try encode(makeBackup()))

        #expect(plan.replacesExistingData)
    }

    @Test("备份没有偏好记录时，恢复会移除现有偏好")
    func restoreRemovesPreferenceWhenBackupHasNone() throws {
        let container = try makeSeededContainer()
        let service = BackupImportService(container: container.modelContainer, defaults: LedgerTestDefaults.cny)

        try service.restore(try service.prepare(from: try encode(makeBackup())))

        let context = container.modelContainer.makeManualSaveContext()
        #expect(try context.fetchCount(FetchDescriptor<BookkeepingPreference>()) == 0)
        #expect(try context.fetch(FetchDescriptor<Account>()).map(\.id) == [Self.accountID])
        #expect(try context.fetchCount(FetchDescriptor<AccountTransaction>()) == 0)
    }

    @Test("保存失败时回滚，现有数据保持原样")
    func saveFailureLeavesExistingDataUntouched() throws {
        let container = try makeSeededContainer()
        let original = try snapshot(of: container)
        struct InjectedFailure: Error {}
        let service = BackupImportService(
            container: container.modelContainer,
            beforeSave: { throw InjectedFailure() },
            defaults: LedgerTestDefaults.cny
        )
        let plan = try service.prepare(from: try encode(makeBackup()))

        #expect(throws: BackupImportError.restoreFailed) {
            try service.restore(plan)
        }

        let current = try snapshot(of: container)
        #expect(current.accounts == original.accounts)
        #expect(current.transactions == original.transactions)
        #expect(current.bookkeepingPreference == original.bookkeepingPreference)
    }

    @Test("非备份 JSON 与缺失文件分别报格式错误和读取错误")
    func rejectsUnreadableAndMalformedFiles() async throws {
        let container = try AccountDataContainer.inMemory()
        let service = BackupImportService(container: container.modelContainer, defaults: LedgerTestDefaults.cny)

        #expect(throws: BackupImportError.invalidFormat) {
            try service.prepare(from: Data("{\"hello\":1}".utf8))
        }
        #expect(throws: BackupImportError.invalidFormat) {
            try service.prepare(from: Data("not json".utf8))
        }
        let missingURL = makeExportDirectory().appending(path: "missing.yadoabackup")
        await #expect(throws: BackupImportError.fileUnreadable) {
            try await service.prepare(from: missingURL)
        }
    }

    @Test("超过大小上限的文件不读取内容，直接拒绝；上限以内照常读取")
    func rejectsOversizedFiles() async throws {
        let container = try AccountDataContainer.inMemory()
        let data = try encode(makeBackup(transactions: [makeExpense()]))
        let directory = makeExportDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appending(path: "backup.yadoabackup")
        try data.write(to: fileURL)

        let strict = BackupImportService(
            container: container.modelContainer,
            defaults: LedgerTestDefaults.cny,
            maximumFileSize: data.count - 1
        )
        await #expect(throws: BackupImportError.fileTooLarge) {
            try await strict.prepare(from: fileURL)
        }

        let exact = BackupImportService(
            container: container.modelContainer,
            defaults: LedgerTestDefaults.cny,
            maximumFileSize: data.count
        )
        let plan = try await exact.prepare(from: fileURL)
        #expect(plan.transactionCount == 1)
        #expect(BackupImportService.defaultMaximumFileSize == 100 * 1024 * 1024)
    }

    @Test("恢复复用生成计划时的校验结果，结果与完整校验后恢复一致；同一计划可以再次恢复")
    func restoreReusingPreparedRecordsMatchesFreshValidation() throws {
        let source = try makeSeededContainer()
        let original = try snapshot(of: source)
        let data = try encode(original)

        let prepared = try AccountDataContainer.inMemory()
        let preparedService = BackupImportService(container: prepared.modelContainer, defaults: LedgerTestDefaults.cny)
        let plan = try preparedService.prepare(from: data)
        #expect(plan.preparationID != nil)
        try preparedService.restore(plan)

        let fresh = try AccountDataContainer.inMemory()
        try BackupImportService(container: fresh.modelContainer, defaults: LedgerTestDefaults.cny)
            .restore(BackupImportPlan(backup: original, replacesExistingData: false))

        let viaPrepared = try snapshot(of: prepared)
        let viaFresh = try snapshot(of: fresh)
        #expect(viaPrepared.accounts == viaFresh.accounts)
        #expect(viaPrepared.transactions == viaFresh.transactions)
        let preparedCategories: [BackupCategory] = ignoringUpdatedAt(viaPrepared.categories)
        let freshCategories: [BackupCategory] = ignoringUpdatedAt(viaFresh.categories)
        #expect(preparedCategories == freshCategories)
        #expect(viaPrepared.bookkeepingPreference == viaFresh.bookkeepingPreference)
        #expect(viaPrepared.transactions == original.transactions)

        // 校验结果只用一次：再恢复同一计划时重新校验，不会把已插入过的模型再插一次
        try preparedService.restore(plan)
        #expect(try snapshot(of: prepared).transactions == original.transactions)
    }

    @Test("取消确认后丢弃校验结果，之后恢复同一计划照常完整校验")
    func discardedPreparedRecordsFallBackToValidation() throws {
        let container = try AccountDataContainer.inMemory()
        let service = BackupImportService(container: container.modelContainer, defaults: LedgerTestDefaults.cny)
        let plan = try service.prepare(from: try encode(makeBackup(transactions: [makeExpense()])))

        service.discardPreparedRecords()
        try service.restore(plan)

        let context = ModelContext(container.modelContainer)
        #expect(try context.fetchCount(FetchDescriptor<AccountTransaction>()) == 1)
    }

    @Test("用相同的值覆盖不算修改，值不同才写入")
    func overwriteSkipsUnchangedValues() throws {
        let container = try AccountDataContainer.inMemory()
        let service = BackupImportService(container: container.modelContainer, defaults: LedgerTestDefaults.cny)
        let backup = makeBackup(transactions: [makeExpense()])
        try service.restore(BackupImportPlan(backup: backup, replacesExistingData: false))

        let context = container.modelContainer.makeManualSaveContext()
        let account = try #require(try context.fetch(FetchDescriptor<Account>()).first)
        let transaction = try #require(try context.fetch(FetchDescriptor<AccountTransaction>()).first)
        let same = try BackupImportService.validatedRecords(from: backup)
        let sameAccount = try #require(same.accounts.first)
        let sameTransaction = try #require(same.transactions.first)

        account.overwrite(with: sameAccount)
        transaction.overwrite(with: sameTransaction)
        #expect(context.hasChanges == false)

        let renamed = try BackupImportService.validatedRecords(
            from: makeBackup(accounts: [makeAccount(id: Self.accountID, name: "钱包")])
        )
        let renamedAccount = try #require(renamed.accounts.first)
        account.overwrite(with: renamedAccount)
        #expect(account.name == "钱包")
        #expect(context.hasChanges)
    }

    @Test("金额解析与原来的正则规则逐一一致")
    func decimalParsingMatchesRegexRule() throws {
        let inputs = [
            "0", "-0", "7", "12", "-12", "12.5", "-12.50", "00012.3400", "1234567890.12",
            "", "-", "+1", "+1.5", "1.", "-1.", ".5", "-.5", ".", "1.2.3", "--1", "1-",
            " 1", "1 ", "\t1", "1\n", "1e5", "1E5", "1e-2", "1,5", "1_000", "12abc", "0x10",
            "NaN", "inf", "１２", "١٢", "1.5.", "-1-", "1..2",
        ]
        let posix = Locale(identifier: "en_US_POSIX")
        for text in inputs {
            let regexAccepts = text.wholeMatch(of: #/-?[0-9]+(\.[0-9]+)?/#) != nil
            let expected = regexAccepts ? Decimal(string: text, locale: posix) : nil
            #expect(BackupImportService.isPlainDecimalLiteral(text) == regexAccepts, "\(text)")
            #expect(BackupImportService.decimal(from: text) == expected, "\(text)")
        }
        #expect(BackupImportService.decimal(from: "-12.50") == Decimal(string: "-12.5"))
        #expect(BackupImportService.decimal(from: "+1") == nil)
        #expect(BackupImportService.decimal(from: "1e5") == nil)
        #expect(BackupImportService.decimal(from: " 1") == nil)
        #expect(BackupImportService.decimal(from: "") == nil)
    }

    @Test("拒绝更新版本或非法版本号的备份")
    func rejectsUnsupportedFormatVersions() throws {
        let container = try AccountDataContainer.inMemory()
        let service = BackupImportService(container: container.modelContainer, defaults: LedgerTestDefaults.cny)
        let newer = BackupFormatVersion.current + 1

        #expect(throws: BackupImportError.unsupportedVersion(newer)) {
            try service.prepare(from: try encode(makeBackup(formatVersion: newer)))
        }
        #expect(throws: BackupImportError.unsupportedVersion(0)) {
            try service.prepare(from: try encode(makeBackup(formatVersion: 0)))
        }
    }

    @Test("任一记录不合法时整份备份被拒绝，且不写入任何数据")
    func rejectsInvalidContentWithoutWriting() throws {
        let container = try AccountDataContainer.inMemory()
        let service = BackupImportService(container: container.modelContainer, defaults: LedgerTestDefaults.cny)
        let duplicateTransactionID = UUID()

        let invalidBackups: [BackupFile] = [
            // 重复账户 UUID。
            makeBackup(accounts: [makeAccount(id: Self.accountID), makeAccount(id: Self.accountID)]),
            // 空账户名称。
            makeBackup(accounts: [makeAccount(id: Self.accountID, name: "  ")]),
            // 非法余额字符串。
            makeBackup(accounts: [makeAccount(id: Self.accountID, balance: "12abc")]),
            // 流水指向备份中不存在的账户。
            makeBackup(transactions: [makeExpense(accountID: UUID())]),
            // 重复流水 UUID。
            makeBackup(transactions: [
                makeExpense(id: duplicateTransactionID),
                makeExpense(id: duplicateTransactionID),
            ]),
            // 支出缺少金额。
            makeBackup(transactions: [makeExpense(amount: nil)]),
            // 金额超过两位小数。
            makeBackup(transactions: [makeExpense(amount: "1.234")]),
            // 金额不是纯十进制字符串。
            makeBackup(transactions: [makeExpense(amount: "1e2")]),
            // 一个账本一种币：流水币种和账户币种不一致。
            makeBackup(transactions: [makeExpense(currencyCode: "USD")]),
            // 币种不是三位大写字母。
            makeBackup(transactions: [makeExpense(currencyCode: "usd")]),
            // 非法记账日。
            makeBackup(transactions: [makeExpense(transactionDay: 20261340)]),
            // 转账的转入账户不在备份中。
            makeBackup(transactions: [makeTransfer(toAccountID: UUID())]),
        ]

        for backup in invalidBackups {
            #expect(throws: BackupImportError.invalidContent) {
                try service.prepare(from: try encode(backup))
            }
            // 绕过 prepare 直接恢复也必须被恢复边界的重新校验拦下。
            #expect(throws: BackupImportError.invalidContent) {
                try service.restore(BackupImportPlan(backup: backup, replacesExistingData: false))
            }
        }

        let context = container.modelContainer.makeManualSaveContext()
        #expect(try context.fetchCount(FetchDescriptor<Account>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<AccountTransaction>()) == 0)
    }

    @Test("转账随备份恢复并保留转入账户")
    func restoresTransferWithCounterpart() throws {
        let container = try AccountDataContainer.inMemory()
        let service = BackupImportService(container: container.modelContainer, defaults: LedgerTestDefaults.cny)
        let targetID = UUID()
        let transferID = UUID()
        let backup = makeBackup(
            accounts: [makeAccount(id: Self.accountID), makeAccount(id: targetID, name: "银行卡")],
            transactions: [makeTransfer(id: transferID, toAccountID: targetID)]
        )

        let plan = try service.prepare(from: try encode(backup))
        try service.restore(plan)

        let context = container.modelContainer.makeManualSaveContext()
        let transaction = try #require(try context.transaction(id: transferID))
        #expect(try transaction.validatedPayload() == .transfer(toAccountID: targetID, amount: 20))
        #expect(transaction.accountID == Self.accountID)
    }

    // MARK: - 币种

    @Test("币种不同的备份：确认前能看出账本币种会变，恢复后记录和账本币种都跟着备份走")
    func restoreSwitchesLedgerCurrencyToBackup() throws {
        let container = try AccountDataContainer.inMemory()
        let defaults = LedgerTestDefaults.make(currency: "CNY", name: "restoreUSD")
        try LocalAccountRepository(container: container.modelContainer, defaults: defaults).save(
            AccountDraft(id: UUID(), accountType: .cash, name: "本机现金", amountText: "10"),
            locale: Locale(identifier: "en_US")
        )
        let service = BackupImportService(container: container.modelContainer, defaults: defaults)
        let targetID = UUID()
        let backup = makeBackup(
            accounts: [
                makeAccount(id: Self.accountID, currencyCode: "USD"),
                makeAccount(id: targetID, name: "银行卡", currencyCode: "USD"),
            ],
            transactions: [
                makeExpense(currencyCode: "USD"),
                makeTransfer(toAccountID: targetID, currencyCode: "USD"),
            ]
        )

        let plan = try service.prepare(from: try encode(backup))

        #expect(plan.replacesExistingData)
        #expect(plan.backupCurrencyCode == "USD")
        #expect(plan.currentCurrencyCode == "CNY")
        #expect(plan.changesCurrency)

        try service.restore(plan)

        let context = container.modelContainer.makeManualSaveContext()
        let accounts = try context.fetch(FetchDescriptor<Account>())
        let transactions = try context.fetch(FetchDescriptor<AccountTransaction>())
        #expect(accounts.count == 2)
        #expect(transactions.count == 2)
        #expect(accounts.allSatisfy { $0.currencyCode == "USD" })
        #expect(transactions.allSatisfy { $0.currencyCode == "USD" })
        #expect(try BookkeepingCurrency.current(in: context, defaults: defaults) == "USD")
        #expect(defaults.string(forKey: BookkeepingCurrency.storageKey) == "USD")
    }

    @Test("币种相同的备份不改账本币种")
    func sameCurrencyBackupDoesNotChangeCurrency() throws {
        let container = try AccountDataContainer.inMemory()
        let defaults = LedgerTestDefaults.make(currency: "CNY", name: "restoreSame")
        let service = BackupImportService(container: container.modelContainer, defaults: defaults)

        let plan = try service.prepare(from: try encode(makeBackup(transactions: [makeExpense()])))

        #expect(plan.backupCurrencyCode == "CNY")
        #expect(!plan.changesCurrency)
    }

    @Test("备份里没有账户时没有币种，不改账本币种，也不写本机存的值")
    func backupWithoutAccountsHasNoCurrency() throws {
        let container = try AccountDataContainer.inMemory()
        let defaults = LedgerTestDefaults.make(currency: "EUR", name: "restoreNoAccounts")
        let service = BackupImportService(container: container.modelContainer, defaults: defaults)

        let plan = try service.prepare(from: try encode(makeBackup(accounts: [])))
        try service.restore(plan)

        #expect(plan.backupCurrencyCode == nil)
        #expect(!plan.changesCurrency)
        #expect(defaults.string(forKey: BookkeepingCurrency.storageKey) == "EUR")
    }

    @Test("恢复保存失败时回滚，账本币种和本机存的值保持原样")
    func failedRestoreKeepsCurrency() throws {
        let container = try AccountDataContainer.inMemory()
        let defaults = LedgerTestDefaults.make(currency: "CNY", name: "restoreFailed")
        try LocalAccountRepository(container: container.modelContainer, defaults: defaults).save(
            AccountDraft(id: UUID(), accountType: .cash, name: "本机现金", amountText: "10"),
            locale: Locale(identifier: "en_US")
        )
        struct InjectedFailure: Error {}
        let service = BackupImportService(
            container: container.modelContainer,
            beforeSave: { throw InjectedFailure() },
            defaults: defaults
        )
        let backup = makeBackup(accounts: [makeAccount(id: Self.accountID, currencyCode: "USD")])
        let plan = try service.prepare(from: try encode(backup))

        #expect(throws: BackupImportError.restoreFailed) {
            try service.restore(plan)
        }

        let context = container.modelContainer.makeManualSaveContext()
        #expect(try context.fetch(FetchDescriptor<Account>()).allSatisfy { $0.currencyCode == "CNY" })
        #expect(defaults.string(forKey: BookkeepingCurrency.storageKey) == "CNY")
    }

    // MARK: - 分类

    @Test("自定义分类、排序和删除墓碑（含预置分类、流水一并删除）随备份完整往返")
    func categoriesRoundTrip() throws {
        let source = try makeSeededContainer()
        let categories = LocalCategoryRepository(container: source.modelContainer)
        let coffee = try categories.create(name: "咖啡", symbolName: "mug", direction: .expense)
        let removed = try categories.create(name: "旧分类", symbolName: "tag", direction: .expense)
        try categories.delete(key: removed, direction: .expense, transactions: .migrate(to: "other"))
        try categories.delete(key: "pets", direction: .expense, transactions: .delete)
        try categories.delete(key: "partTime", direction: .income, transactions: .migrate(to: "other"))
        try categories.reorder([coffee, "travel"], direction: .expense)
        let activeID = try #require(try snapshot(of: source).bookkeepingPreference?.defaultAccountID)
        try LocalExpenseRepository(container: source.modelContainer).save(
            DiningExpenseDraft(
                accountID: activeID,
                expenseCategoryKey: coffee,
                amountText: "18",
                transactionDay: 20260905
            ),
            savedAt: Date(timeIntervalSince1970: 600)
        )
        let original = try snapshot(of: source)
        #expect(original.categories.contains { $0.key == removed && $0.deletedAt != nil })

        let target = try AccountDataContainer.inMemory()
        let service = BackupImportService(container: target.modelContainer, defaults: LedgerTestDefaults.cny)
        try service.restore(try service.prepare(from: try encode(original)))
        let restored = try snapshot(of: target)

        #expect(restored.categories == original.categories)
        #expect(restored.transactions == original.transactions)
        let catalog = BookkeepingCategoryCatalog(
            categories: try target.modelContainer.makeManualSaveContext()
                .fetch(FetchDescriptor<BookkeepingCategory>())
        )
        #expect(catalog.items(for: .expense).first?.key == coffee)
        #expect(catalog.item(direction: .expense, key: "pets")?.isDeleted == true)
        #expect(catalog.item(direction: .expense, key: "pets")?.replacementKey == nil)
        #expect(catalog.item(direction: .income, key: "partTime")?.isDeleted == true)
        #expect(!catalog.items(for: .income).contains { $0.key == "partTime" })
    }

    @Test("备份没有分类数据时，分类恢复为预置默认值")
    func missingCategoriesRestorePresetDefaults() throws {
        let container = try makeSeededContainer()
        let categories = LocalCategoryRepository(container: container.modelContainer)
        try categories.create(name: "咖啡", symbolName: "mug", direction: .expense)
        try categories.delete(key: "pets", direction: .expense, transactions: .migrate(to: "other"))
        let service = BackupImportService(container: container.modelContainer, defaults: LedgerTestDefaults.cny)

        try service.restore(try service.prepare(from: try encode(makeBackup())))

        let rows = try container.modelContainer.makeManualSaveContext()
            .fetch(FetchDescriptor<BookkeepingCategory>())
        #expect(rows.count == BookkeepingCategoryKey.allPresets.count)
        #expect(rows.allSatisfy { $0.isPreset && !$0.isTombstoned })
    }

    @Test("流水引用备份中不存在或已删除的分类（含预置分类）时整份拒绝")
    func rejectsTransactionsWithUnknownCustomCategory() throws {
        let service = BackupImportService(container: try AccountDataContainer.inMemory().modelContainer, defaults: LedgerTestDefaults.cny)
        let deletedID = UUID()
        let deletedKey = BookkeepingCategoryKey.customKey(for: deletedID)
        let tombstone = BackupCategory(
            id: deletedID, direction: BookkeepingEntryType.expense.rawValue, key: deletedKey,
            customName: "旧分类", symbolName: "tag", sortIndex: 20,
            updatedAt: Date(timeIntervalSince1970: 40), deletedAt: Date(timeIntervalSince1970: 50),
            replacementKey: "other"
        )
        let deletedPreset = BackupCategory(
            id: BookkeepingCategoryKey.presetID(direction: .expense, key: "pets"),
            direction: BookkeepingEntryType.expense.rawValue, key: "pets",
            customName: nil, symbolName: ExpenseCategory.pets.symbolName, sortIndex: 11,
            updatedAt: Date(timeIntervalSince1970: 40), deletedAt: Date(timeIntervalSince1970: 50),
            replacementKey: "other"
        )
        for key in [BookkeepingCategoryKey.customKey(for: UUID()), deletedKey, "pets"] {
            let transaction = BackupTransaction(
                id: UUID(), accountID: Self.accountID, type: AccountTransactionType.expense.rawValue,
                category: key, amount: "1", balanceBefore: nil, balanceAfter: nil,
                balanceDelta: nil, currencyCode: "CNY", transactionDay: 20260902, note: nil,
                savedAt: Date(timeIntervalSince1970: 30)
            )
            #expect(throws: BackupImportError.invalidContent) {
                try service.prepare(from: try encode(
                    makeBackup(transactions: [transaction], categories: [tombstone, deletedPreset])
                ))
            }
        }
    }

    @Test("分类记录不合法时整份拒绝")
    func rejectsInvalidCategories() throws {
        let service = BackupImportService(container: try AccountDataContainer.inMemory().modelContainer, defaults: LedgerTestDefaults.cny)
        let customID = UUID()
        let valid = BackupCategory(
            id: customID, direction: BookkeepingEntryType.expense.rawValue,
            key: BookkeepingCategoryKey.customKey(for: customID), customName: "咖啡",
            symbolName: "mug", sortIndex: 20,
            updatedAt: Date(timeIntervalSince1970: 40), deletedAt: nil, replacementKey: nil
        )
        let invalidCategories: [BackupCategory] = [
            // 自定义分类没有名称。
            BackupCategory(
                id: valid.id, direction: valid.direction, key: valid.key, customName: "  ",
                symbolName: valid.symbolName, sortIndex: valid.sortIndex,
                updatedAt: valid.updatedAt, deletedAt: nil, replacementKey: nil
            ),
            // 未知方向。
            BackupCategory(
                id: valid.id, direction: "transfer", key: valid.key, customName: valid.customName,
                symbolName: valid.symbolName, sortIndex: valid.sortIndex,
                updatedAt: valid.updatedAt, deletedAt: nil, replacementKey: nil
            ),
            // 预置分类的标识与「方向 + key」不符。
            BackupCategory(
                id: UUID(), direction: BookkeepingEntryType.expense.rawValue, key: "dining", customName: nil,
                symbolName: "fork.knife", sortIndex: 0,
                updatedAt: valid.updatedAt, deletedAt: nil, replacementKey: nil
            ),
            // 「其他」是删除迁移的兜底分类，不能被标记删除。
            BackupCategory(
                id: BookkeepingCategoryKey.presetID(direction: .expense, key: "other"),
                direction: BookkeepingEntryType.expense.rawValue, key: "other", customName: nil,
                symbolName: "ellipsis.circle", sortIndex: 15,
                updatedAt: valid.updatedAt, deletedAt: valid.updatedAt, replacementKey: "dining"
            )
        ]
        for category in invalidCategories {
            #expect(throws: BackupImportError.invalidContent) {
                try service.prepare(from: try encode(makeBackup(categories: [category])))
            }
        }
        #expect(throws: BackupImportError.invalidContent) {
            try service.prepare(from: try encode(makeBackup(categories: [valid, valid])))
        }
        _ = try service.prepare(from: try encode(makeBackup(categories: [valid])))
    }
}
