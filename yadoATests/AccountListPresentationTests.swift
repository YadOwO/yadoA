import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import yadoA

@Suite("账户列表展示", .serialized)
@MainActor
struct AccountListPresentationTests {
    /// 可改名模板账户在切换语言后仍应保留用户填写的名称。
    @Test("虚拟与投资账户保留自定义名称", arguments: [AccountType.virtualAccount, .investment])
    func editableTemplatePreservesCustomName(accountType: AccountType) throws {
        let template = try #require(accountType.templates.first)
        let account = makeAccount(
            typeRawValue: accountType.rawValue,
            templateID: template.id,
            name: "我的专用账户"
        )
        for localeID in ["en", "zh-Hans"] {
            let row = AccountListPresentation.row(for: account, locale: Locale(identifier: localeID))
            #expect(row.name == "我的专用账户")
            #expect(row.icon.symbolName == template.symbolName)
        }
        account.name = "修改后的账户"
        #expect(AccountListPresentation.row(for: account).name == "修改后的账户")
    }

    @Test("空与非空状态始终只提供一个主要添加入口")
    func addActionStateHasExactlyOneEntryPoint() {
        #expect(AccountListState.showsInlineAdd(accountCount: 0))
        #expect(!AccountListState.showsToolbarAdd(accountCount: 0))
        #expect(!AccountListState.showsInlineAdd(accountCount: 2))
        #expect(AccountListState.showsToolbarAdd(accountCount: 2))
    }

    @Test("显式语言环境可解析列表文案且未知键安全回退")
    func listLocalizationHonorsLocaleAndFallsBackForUnknownKey() {
        #expect(
            AccountLocalization.string(
                "account.list.title",
                locale: Locale(identifier: "en")
            ) == "Accounts"
        )
        #expect(
            AccountLocalization.string(
                "account.list.title",
                locale: Locale(identifier: "zh-Hans")
            ) == "账户"
        )
        #expect(
            AccountLocalization.string(
                "account.list.missing-key",
                locale: Locale(identifier: "en")
            ) == "account.list.missing-key"
        )
        #expect(
            AccountLocalization.string(
                "account.summary.net_assets",
                locale: Locale(identifier: "zh-Hans")
            ) == "净资产"
        )
    }

    @Test("账户列表汇总资产、负债并突出计算净资产")
    func summaryAggregatesAssetsLiabilitiesAndNetAssets() {
        let summary = AccountSummaryPresentation.summary(
            for: [
                makeAccount(typeRawValue: AccountType.cash.rawValue, balance: 100),
                makeAccount(typeRawValue: AccountType.investment.rawValue, balance: 50),
                makeAccount(typeRawValue: AccountType.creditCard.rawValue, balance: 30),
                makeAccount(typeRawValue: AccountType.liability.rawValue, balance: 20)
            ],
            locale: Locale(identifier: "en_US"),
            currencyCode: "CNY"
        )

        #expect(summary.assets == 150)
        #expect(summary.liabilities == 50)
        #expect(summary.netAssets == 100)
        #expect(summary.formattedNetAssets.contains("100"))
        #expect(summary.formattedAssets.contains("150"))
        #expect(summary.formattedLiabilities.contains("50"))
        #expect(summary.accessibilityLabel.contains("Net assets"))
        #expect(summary.accessibilityLabel.contains("Liabilities"))
    }

    @Test("未知账户类型的余额不会从资产汇总中丢失")
    func unknownAccountTypeFallsBackToAssets() {
        let summary = AccountSummaryPresentation.summary(
            for: [makeAccount(typeRawValue: "futureType", balance: 40)],
            locale: Locale(identifier: "en_US"),
            currencyCode: "CNY"
        )

        #expect(summary.assets == 40)
        #expect(summary.liabilities == 0)
        #expect(summary.netAssets == 40)
    }

    @Test("汇总可以额外加上芽豆有物的物品估值：资产和净资产都加上它，负债不变；不传或传 0 与原来一致")
    func summaryAddsItemValuationToAssets() {
        let accounts = [
            makeAccount(typeRawValue: AccountType.cash.rawValue, balance: 100),
            makeAccount(typeRawValue: AccountType.investment.rawValue, balance: 50),
            makeAccount(typeRawValue: AccountType.creditCard.rawValue, balance: 30),
            makeAccount(typeRawValue: AccountType.liability.rawValue, balance: 20)
        ]
        let locale = Locale(identifier: "en_US")

        let base = AccountSummaryPresentation.summary(for: accounts, locale: locale, currencyCode: "CNY")
        let withValuation = AccountSummaryPresentation.summary(for: accounts, additionalAssets: 840, locale: locale, currencyCode: "CNY")

        #expect(base.assets == 150)
        #expect(withValuation.assets == 990)
        #expect(withValuation.netAssets == 940)
        #expect(withValuation.liabilities == 50)
        #expect(withValuation.liabilities == base.liabilities)
        #expect(withValuation.assets == base.assets + 840)
        #expect(withValuation.netAssets == base.netAssets + 840)
        #expect(withValuation.formattedAssets.contains("990"))
        #expect(withValuation.formattedNetAssets.contains("940"))

        #expect(AccountSummaryPresentation.summary(for: accounts, additionalAssets: .zero, locale: locale, currencyCode: "CNY") == base)
    }

    @Test("估值只加进启用账户的汇总：停用账户仍然不算，没有账户时资产就是估值本身")
    func itemValuationOnTopOfActiveAccountsOnly() {
        let deactivated = Account(
            id: UUID(),
            typeRawValue: AccountType.cash.rawValue,
            templateID: nil,
            name: "旧钱包",
            note: nil,
            lastFourDigits: nil,
            balance: 9_999,
            currencyCode: "CNY",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1),
            deactivatedAt: Date(timeIntervalSince1970: 2)
        )
        let locale = Locale(identifier: "en_US")

        let summary = AccountSummaryPresentation.summary(for: [deactivated], additionalAssets: 500, locale: locale, currencyCode: "CNY")
        #expect(summary.assets == 500)
        #expect(summary.liabilities == 0)
        #expect(summary.netAssets == 500)
    }

    /// 防止关掉「计入净资产」的账户（公积金、替别人保管的钱这类）还被算进汇总卡片的资产、负债和净资产。
    @Test("关掉「计入净资产」的资产和负债账户都不进汇总，物品估值照常加上")
    func summarySkipsAccountsExcludedFromNetWorth() {
        let housingFund = makeAccount(typeRawValue: AccountType.customAsset.rawValue, name: "公积金", balance: 30_000)
        housingFund.excludedFromNetWorth = true
        let advance = makeAccount(typeRawValue: AccountType.liability.rawValue, name: "替朋友垫付", balance: 800)
        advance.excludedFromNetWorth = true
        let accounts = [
            makeAccount(typeRawValue: AccountType.cash.rawValue, balance: 100),
            makeAccount(typeRawValue: AccountType.creditCard.rawValue, balance: 30),
            housingFund,
            advance,
        ]
        let locale = Locale(identifier: "en_US")

        let summary = AccountSummaryPresentation.summary(for: accounts, locale: locale, currencyCode: "CNY")
        #expect(summary.assets == 100)
        #expect(summary.liabilities == 30)
        #expect(summary.netAssets == 70)

        let withValuation = AccountSummaryPresentation.summary(
            for: accounts,
            additionalAssets: 500,
            locale: locale,
            currencyCode: "CNY"
        )
        #expect(withValuation.assets == 600)
        #expect(withValuation.netAssets == 570)

        // 只剩不计入的账户时汇总为零
        let onlyExcluded = AccountSummaryPresentation.summary(for: [housingFund, advance], locale: locale, currencyCode: "CNY")
        #expect(onlyExcluded.assets == 0)
        #expect(onlyExcluded.liabilities == 0)
        #expect(onlyExcluded.netAssets == 0)
    }

    /// 不计入净资产的账户仍留在账户列表里，余额照常显示，只是金额上方的标签换成「不计入净资产」。
    @Test("不计入净资产的账户仍在列表里，金额照常显示，标签换成「不计入净资产」")
    func excludedAccountStaysListedWithNotCountedLabel() {
        let housingFund = makeAccount(typeRawValue: AccountType.customAsset.rawValue, name: "公积金", balance: 30_000)
        housingFund.excludedFromNetWorth = true
        let advance = makeAccount(typeRawValue: AccountType.liability.rawValue, name: "替朋友垫付", balance: 800)
        advance.excludedFromNetWorth = true
        let cash = makeAccount(typeRawValue: AccountType.cash.rawValue, balance: 100)

        let sorted = AccountListPresentation.sorted([housingFund, advance, cash], order: .default)
        #expect(Set(sorted.map(\.id)) == [housingFund.id, advance.id, cash.id])

        let english = Locale(identifier: "en_US")
        let fundRow = AccountListPresentation.row(for: housingFund, locale: english)
        #expect(fundRow.amountLabel == "Not in net worth")
        #expect(fundRow.amountAccessibilityLabel.contains("Not in net worth"))
        #expect(fundRow.formattedAmount.contains("30,000"))

        let advanceRow = AccountListPresentation.row(for: advance, locale: english)
        #expect(advanceRow.amountLabel == "Not in net worth")
        #expect(advanceRow.formattedAmount.contains("800"))

        let chinese = Locale(identifier: "zh-Hans")
        #expect(AccountListPresentation.row(for: housingFund, locale: chinese).amountLabel == "不计入净资产")
        #expect(AccountListPresentation.row(for: cash, locale: chinese).amountLabel != "不计入净资产")

        // 详情页复用同一行数据，余额上方也是这个标签
        let detail = AccountDetailPresentationFactory.detail(for: housingFund, locale: english)
        #expect(detail.amountLabel == "Not in net worth")
        #expect(detail.formattedAmount.contains("30,000"))
    }

    @Test("账户列表只保留启用账户，并按统一顺序排列")
    func sortedKeepsActiveAccountsInDisplayOrder() {
        let credit = makeAccount(typeRawValue: AccountType.creditCard.rawValue)
        let cash = makeAccount(typeRawValue: AccountType.cash.rawValue)
        let deactivated = makeAccount(typeRawValue: AccountType.cash.rawValue)
        deactivated.deactivatedAt = Date(timeIntervalSince1970: 200)

        let result = AccountListPresentation.sorted([credit, deactivated, cash], order: .default)

        #expect(result.map(\.id) == [cash.id, credit.id])
    }

    @Test("已知模板本地化并显示品牌图标和掩码后缀")
    func knownTemplateUsesLocalizedBrandPresentation() {
        let account = makeAccount(
            typeRawValue: AccountType.debitCard.rawValue,
            templateID: "debitCard.ccb",
            name: "创建时的建设银行",
            lastFourDigits: "1234"
        )

        let english = AccountListPresentation.row(
            for: account,
            locale: Locale(identifier: "en")
        )
        let chinese = AccountListPresentation.row(
            for: account,
            locale: Locale(identifier: "zh-Hans")
        )

        // 银行的卡名称带上卡种，下面一行只写尾号
        #expect(english.name == "China Construction Bank Debit Card")
        #expect(chinese.name == "建设银行储蓄卡")
        #expect(english.icon.brandImageName == "BrandCCB")
        #expect(english.detail == "•••• 1234")
        #expect(chinese.detail == "•••• 1234")
    }

    @Test("模板缺失或未知时保留名称并使用类型图标")
    func missingTemplateFallsBackToPersistedNameAndTypeIcon() {
        let account = makeAccount(
            typeRawValue: AccountType.virtualAccount.rawValue,
            templateID: "virtualAccount.removed",
            name: "  已清理的旧账户  "
        )
        account.name = "已清理的旧账户"

        let presentation = AccountListPresentation.row(for: account)

        #expect(presentation.name == "已清理的旧账户")
        #expect(presentation.icon.brandImageName == nil)
        #expect(presentation.icon.symbolName == AccountType.virtualAccount.symbolName)
    }

    @Test("负债保持正数并明确展示与播报债务语义")
    func positiveLiabilityUsesDebtSemantics() {
        let account = makeAccount(
            typeRawValue: AccountType.liability.rawValue,
            name: "房贷",
            balance: 2800
        )

        let presentation = AccountListPresentation.row(
            for: account,
            locale: Locale(identifier: "en_US")
        )

        #expect(account.balance == 2800)
        #expect(presentation.amountLabel == "Debt")
        #expect(presentation.amountAccessibilityLabel.contains("Debt"))
        #expect(presentation.formattedAmount.contains("2,800"))
        #expect(!presentation.formattedAmount.contains("-"))
    }

    @Test("只有拉低净资产的金额上负向色：欠款和透支，资产余额与溢缴不上色")
    func onlyDebtAndOverdraftUseNegativeTone() {
        let cases: [(String, Decimal, AmountTone)] = [
            (AccountType.cash.rawValue, 100, .neutral),
            (AccountType.debitCard.rawValue, -20, .negative),
            (AccountType.creditCard.rawValue, 30, .negative),
            (AccountType.creditCard.rawValue, -10, .neutral),
            (AccountType.liability.rawValue, 0, .neutral),
            ("futureType", -5, .negative)
        ]

        for (typeRawValue, balance, tone) in cases {
            let account = makeAccount(typeRawValue: typeRawValue, balance: balance)
            #expect(AccountListPresentation.row(for: account).amountTone == tone)
            #expect(AccountDetailPresentationFactory.detail(for: account).amountTone == tone)
        }
    }

    @Test("汇总卡片只在有欠款或净资产为负时上负向色")
    func summaryTonesHighlightOnlyNegativeSide() {
        let healthy = AccountSummaryPresentation.summary(assets: 100, liabilities: 0, currencyCode: "CNY")
        #expect(healthy.netAssetsTone == .neutral)
        #expect(healthy.liabilitiesTone == .neutral)

        let indebted = AccountSummaryPresentation.summary(assets: 100, liabilities: 300, currencyCode: "CNY")
        #expect(indebted.netAssetsTone == .negative)
        #expect(indebted.liabilitiesTone == .negative)
    }

    @Test("未知持久类型安全降级且金额标签可访问")
    func unknownTypeHasSafeFallback() {
        let account = makeAccount(typeRawValue: "futureType", name: "未来账户")

        let presentation = AccountListPresentation.row(
            for: account,
            locale: Locale(identifier: "en_US")
        )

        #expect(presentation.name == "未来账户")
        #expect(presentation.detail == "Unknown Account")
        #expect(presentation.icon.symbolName == "questionmark.circle.fill")
        #expect(presentation.amountAccessibilityLabel.contains("Amount"))
        #expect(presentation.amountAccessibilityLabel.contains("40"))
    }

    @Test("真实容器中仓库保存可被查询并立即转换为列表行")
    func repositorySaveFeedsRealQueryAndPresentation() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let queryContext = ModelContext(dataContainer.modelContainer)
        let repository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)
        let draft = AccountDraft(
            id: UUID(),
            accountType: .cash,
            name: "现金",
            amountText: "40"
        )

        #expect(try queryContext.fetch(FetchDescriptor<Account>()).isEmpty)
        try repository.save(draft, locale: Locale(identifier: "en_US"))

        let queriedAccounts = try queryContext.fetch(FetchDescriptor<Account>())
        let rows = AccountListPresentation.sorted(queriedAccounts, order: .default).map {
            AccountListPresentation.row(for: $0, locale: Locale(identifier: "en_US"))
        }

        #expect(rows.map(\.id) == [draft.id])
        #expect(rows.first?.name == "现金")
        #expect(rows.first?.formattedAmount.contains("40") == true)
    }

    @Test("记账不更新时间戳或改变账户相对顺序")
    func expenseSaveDoesNotReorderAccounts() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let accountRepository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)
        let firstID = UUID()
        let secondID = UUID()
        let firstUpdatedAt = Date(timeIntervalSince1970: 200)
        let secondUpdatedAt = Date(timeIntervalSince1970: 100)
        try accountRepository.save(
            AccountDraft(
                id: firstID,
                accountType: .cash,
                name: "账户 A",
                amountText: "100"
            ),
            locale: Locale(identifier: "en_US"),
            now: firstUpdatedAt
        )
        try accountRepository.save(
            AccountDraft(
                id: secondID,
                accountType: .cash,
                name: "账户 B",
                amountText: "100"
            ),
            locale: Locale(identifier: "en_US"),
            now: secondUpdatedAt
        )
        let expenseRepository = LocalExpenseRepository(container: dataContainer.modelContainer)

        try expenseRepository.save(
            DiningExpenseDraft(
                accountID: secondID,
                amountText: "10",
                transactionDay: 20260813
            )
        )

        let queryContext = ModelContext(dataContainer.modelContainer)
        let accounts = try queryContext.fetch(FetchDescriptor<Account>())
        let sortedAccounts = AccountListPresentation.sorted(accounts, order: .default)
        let first = try #require(accounts.first { $0.id == firstID })
        let second = try #require(accounts.first { $0.id == secondID })
        // 同一分类内先创建的在前：账户 B 创建得更早。
        #expect(sortedAccounts.map(\.id) == [secondID, firstID])
        #expect(first.updatedAt == firstUpdatedAt)
        #expect(second.updatedAt == secondUpdatedAt)
        #expect(second.balance == Decimal(90))
    }

    @Test("余额调整不更新时间戳或改变账户相对顺序")
    func balanceAdjustmentDoesNotReorderAccounts() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let accountRepository = LocalAccountRepository(container: dataContainer.modelContainer, defaults: LedgerTestDefaults.cny)
        let firstID = UUID()
        let secondID = UUID()
        let firstUpdatedAt = Date(timeIntervalSince1970: 200)
        let secondUpdatedAt = Date(timeIntervalSince1970: 100)
        try accountRepository.save(
            AccountDraft(
                id: firstID,
                accountType: .cash,
                name: "账户 A",
                amountText: "100"
            ),
            locale: Locale(identifier: "en_US"),
            now: firstUpdatedAt
        )
        try accountRepository.save(
            AccountDraft(
                id: secondID,
                accountType: .cash,
                name: "账户 B",
                amountText: "100"
            ),
            locale: Locale(identifier: "en_US"),
            now: secondUpdatedAt
        )

        _ = try LocalBalanceAdjustmentRepository(
            container: dataContainer.modelContainer
        ).save(
            BalanceAdjustmentDraft(accountID: secondID, amountText: "120")
        )

        let accounts = try ModelContext(dataContainer.modelContainer).fetch(
            FetchDescriptor<Account>()
        )
        let sortedAccounts = AccountListPresentation.sorted(accounts, order: .default)
        let first = try #require(accounts.first { $0.id == firstID })
        let second = try #require(accounts.first { $0.id == secondID })
        // 同一分类内先创建的在前：账户 B 创建得更早。
        #expect(sortedAccounts.map(\.id) == [secondID, firstID])
        #expect(first.updatedAt == firstUpdatedAt)
        #expect(second.updatedAt == secondUpdatedAt)
        #expect(second.balance == Decimal(120))
    }

    @Test("只有信用卡、负债的负数欠款算填错，资产透支和未知类型不提示")
    func negativeDebtOnlyForDebtTypes() {
        #expect(NegativeDebtHint.isNegativeDebt(accountType: .creditCard, balance: -1))
        #expect(NegativeDebtHint.isNegativeDebt(accountType: .liability, balance: Decimal(string: "-0.01")!))
        #expect(!NegativeDebtHint.isNegativeDebt(accountType: .creditCard, balance: 0))
        #expect(!NegativeDebtHint.isNegativeDebt(accountType: .liability, balance: 5000))
        for assetType in AccountType.allCases where assetType.expenseBalanceEffect == .decreaseValue {
            #expect(!NegativeDebtHint.isNegativeDebt(accountType: assetType, balance: -100))
        }
        #expect(!NegativeDebtHint.isNegativeDebt(accountType: nil, balance: -100))
    }

    @Test("提示只列启用中、计入净资产、欠款为负、没确认过的账户，并保持显示顺序")
    func negativeDebtAccountsSkipInactiveAndDismissed() {
        let huabei = makeAccount(typeRawValue: AccountType.creditCard.rawValue, name: "花呗", balance: -3000)
        let loan = makeAccount(typeRawValue: AccountType.liability.rawValue, name: "房贷", balance: -200_000)
        let dismissed = makeAccount(typeRawValue: AccountType.creditCard.rawValue, name: "溢缴的卡", balance: -50)
        let inactive = makeAccount(typeRawValue: AccountType.liability.rawValue, name: "已停用", balance: -10)
        inactive.deactivatedAt = Date(timeIntervalSince1970: 200)
        let owed = makeAccount(typeRawValue: AccountType.creditCard.rawValue, name: "正常欠款", balance: 800)
        let overdrawn = makeAccount(typeRawValue: AccountType.debitCard.rawValue, name: "透支的储蓄卡", balance: -20)
        // 不计入净资产的账户欠款为负也不影响净资产，不提示
        let excluded = makeAccount(typeRawValue: AccountType.liability.rawValue, name: "替朋友垫付", balance: -500)
        excluded.excludedFromNetWorth = true

        let result = NegativeDebtHint.accounts(
            in: [loan, owed, dismissed, overdrawn, inactive, excluded, huabei],
            dismissedIDs: [dismissed.id]
        )
        #expect(result.map(\.id) == [loan.id, huabei.id])
    }

    @Test("已确认账户的本机存储可以往返，坏片段被忽略，同一集合得到同一个值")
    func dismissedIDsRoundTrip() {
        let first = UUID()
        let second = UUID()
        let stored = NegativeDebtHint.storedValue(for: [first, second])
        #expect(NegativeDebtHint.dismissedIDs(from: stored) == [first, second])
        #expect(stored == NegativeDebtHint.storedValue(for: [second, first]))
        #expect(NegativeDebtHint.dismissedIDs(from: "") == [])
        #expect(NegativeDebtHint.dismissedIDs(from: "not-a-uuid,\(first.uuidString)") == [first])
    }

    @Test("列表提示里的账户名带引号，按语言连成一串")
    func negativeDebtNamesAreQuotedAndJoined() {
        let zh = NegativeDebtHint.quotedNames(["花呗", "招行信用卡"], locale: Locale(identifier: "zh-Hans"))
        #expect(zh.contains("「花呗」"))
        #expect(zh.contains("「招行信用卡」"))
        let en = NegativeDebtHint.quotedNames(["Huabei"], locale: Locale(identifier: "en"))
        #expect(en == "“Huabei”")
        let message = AccountLocalization.formatted(
            "account.negative_debt.list.message", value: en, locale: Locale(identifier: "en")
        )
        #expect(message.hasPrefix("The amount owed on “Huabei”"))
    }

    /// 构造已持久化形态的账户，用于隔离展示层边界。
    private func makeAccount(
        id: UUID = UUID(),
        typeRawValue: String = AccountType.cash.rawValue,
        templateID: String? = nil,
        name: String = "现金",
        lastFourDigits: String? = nil,
        balance: Decimal = 40,
        updatedAt: Date = Date(timeIntervalSince1970: 100)
    ) -> Account {
        Account(
            id: id,
            typeRawValue: typeRawValue,
            templateID: templateID,
            name: name,
            note: nil,
            lastFourDigits: lastFourDigits,
            balance: balance,
            currencyCode: "CNY",
            createdAt: updatedAt,
            updatedAt: updatedAt
        )
    }
}
