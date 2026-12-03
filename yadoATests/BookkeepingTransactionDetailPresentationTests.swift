import Foundation
import Testing
@testable import yadoA

@Suite("记账详情投影", .serialized)
@MainActor
struct BookkeepingTransactionDetailPresentationTests {
    @Test("详情以备注为主标题，并展示方向和完整字段")
    func detailShowsCompleteBookkeepingFields() throws {
        let accountID = UUID()
        let transaction = try AccountTransaction.validatingDiningExpense(
            id: UUID(),
            accountID: accountID,
            amount: Decimal(string: "30.50")!,
            currencyCode: "CNY",
            transactionDay: 20260826,
            note: "工作午餐"
        )
        let account = makeAccount(id: accountID, name: "日常现金")

        let detail = try #require(
            BookkeepingSearchPresentation.detail(
                transactionID: transaction.id,
                transactions: [transaction],
                accounts: [account],
                ledgerCurrencyCode: "CNY",
                calendar: utcCalendar,
                locale: chineseLocale
            )
        )

        #expect(detail.title == "工作午餐")
        #expect(detail.entryType == .expense)
        #expect(detail.categoryTitle == "餐饮")
        #expect(detail.formattedAmount.contains("30.50"))
        #expect(detail.transactionDay == 20260826)
        #expect(detail.accountName == "日常现金")
        #expect(detail.accountIcon == AccountListPresentation.row(for: account, locale: chineseLocale).icon)
        #expect(detail.accountState == .active)
        #expect(detail.note == "工作午餐")
        #expect(detail.canEdit)
        #expect(detail.accessibilityLabel.contains("餐饮"))
        #expect(detail.accessibilityLabel.contains("工作午餐"))
    }

    @Test("银行卡账户在详情里带上品牌图标")
    func detailCarriesBankBrandIcon() throws {
        let accountID = UUID()
        let transaction = try AccountTransaction.validatingDiningExpense(
            id: UUID(),
            accountID: accountID,
            amount: 18,
            currencyCode: "CNY",
            transactionDay: 20260826
        )
        let account = Account(
            id: accountID,
            typeRawValue: AccountType.debitCard.rawValue,
            templateID: "debitCard.cmb",
            name: "招商银行",
            note: nil,
            lastFourDigits: "1234",
            balance: 100,
            currencyCode: "CNY",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1)
        )

        let detail = try #require(
            BookkeepingSearchPresentation.detail(
                transactionID: transaction.id,
                transactions: [transaction],
                accounts: [account],
                ledgerCurrencyCode: "CNY",
                calendar: utcCalendar,
                locale: chineseLocale
            )
        )

        #expect(detail.accountIcon?.brandImageName == "BrandCMB")
        // 银行的卡名称带上卡种，和同一家银行的信用卡分得开
        #expect(detail.accountName == "招商银行储蓄卡")
    }

    @Test("同一家银行有两张储蓄卡时详情里的账户名带尾号")
    func detailDistinguishesSameBankCardsByLastFourDigits() throws {
        let accountID = UUID()
        let transaction = try AccountTransaction.validatingDiningExpense(
            id: UUID(),
            accountID: accountID,
            amount: 18,
            currencyCode: "CNY",
            transactionDay: 20260826
        )
        let accounts = [("1234", accountID), ("5678", UUID())].map { digits, id in
            Account(
                id: id,
                typeRawValue: AccountType.debitCard.rawValue,
                templateID: "debitCard.cmb",
                name: "招商银行",
                note: nil,
                lastFourDigits: digits,
                balance: 100,
                currencyCode: "CNY",
                createdAt: Date(timeIntervalSince1970: 1),
                updatedAt: Date(timeIntervalSince1970: 1)
            )
        }

        let detail = try #require(
            BookkeepingSearchPresentation.detail(
                transactionID: transaction.id,
                transactions: [transaction],
                accounts: accounts,
                ledgerCurrencyCode: "CNY",
                calendar: utcCalendar,
                locale: chineseLocale
            )
        )

        #expect(detail.accountName == "招商银行储蓄卡（1234）")
    }

    @Test("没写备注时详情主标题回退到分类名")
    func detailTitleFallsBackToCategory() throws {
        let accountID = UUID()
        let transaction = try AccountTransaction.validatingDiningExpense(
            id: UUID(),
            accountID: accountID,
            amount: 12,
            currencyCode: "CNY",
            transactionDay: 20260826
        )

        let detail = try #require(
            BookkeepingSearchPresentation.detail(
                transactionID: transaction.id,
                transactions: [transaction],
                accounts: [makeAccount(id: accountID, name: "日常现金")],
                ledgerCurrencyCode: "CNY",
                calendar: utcCalendar,
                locale: chineseLocale
            )
        )

        #expect(detail.title == "餐饮")
        #expect(detail.note == nil)
    }

    @Test("停用和孤立账户详情都保持只读状态")
    func accountLifecycleRemovesEditing() throws {
        let inactiveID = UUID()
        let inactiveTransaction = try AccountTransaction.validatingDiningExpense(
            id: UUID(),
            accountID: inactiveID,
            amount: 10,
            currencyCode: "CNY",
            transactionDay: 20260826
        )
        let inactive = makeAccount(
            id: inactiveID,
            name: "已停用现金",
            deactivatedAt: Date(timeIntervalSince1970: 10)
        )
        let inactiveDetail = try #require(
            BookkeepingSearchPresentation.detail(
                transactionID: inactiveTransaction.id,
                transactions: [inactiveTransaction],
                accounts: [inactive],
                ledgerCurrencyCode: "CNY",
                calendar: utcCalendar,
                locale: englishLocale
            )
        )
        let orphanTransaction = try AccountTransaction.validatingDiningExpense(
            id: UUID(),
            accountID: UUID(),
            amount: 10,
            currencyCode: "CNY",
            transactionDay: 20260826
        )
        let orphanDetail = try #require(
            BookkeepingSearchPresentation.detail(
                transactionID: orphanTransaction.id,
                transactions: [orphanTransaction],
                accounts: [],
                ledgerCurrencyCode: "CNY",
                calendar: utcCalendar,
                locale: chineseLocale
            )
        )

        #expect(inactiveDetail.accountState == .deactivated)
        #expect(inactiveDetail.canEdit == false)
        #expect(orphanDetail.accountState == .unavailable)
        #expect(orphanDetail.accountName == nil)
        #expect(orphanDetail.accountIcon == nil)
        #expect(orphanDetail.canEdit == false)
    }

    @Test("缺失流水不降级到其他记录")
    func missingTransactionDoesNotResolveAnotherRecord() {
        #expect(
            BookkeepingSearchPresentation.detail(
                transactionID: UUID(),
                transactions: [],
                accounts: [],
                ledgerCurrencyCode: "CNY",
                calendar: utcCalendar,
                locale: englishLocale
            ) == nil
        )
    }

    @Test("账户从启用变为停用后详情立即移除编辑能力")
    func accountDeactivationRemovesEditing() throws {
        let accountID = UUID()
        let transaction = try AccountTransaction.validatingDiningExpense(
            id: UUID(),
            accountID: accountID,
            amount: 10,
            currencyCode: "CNY",
            transactionDay: 20260826
        )
        let active = makeAccount(id: accountID, name: "现金")
        let activeDetail = try #require(
            BookkeepingSearchPresentation.detail(
                transactionID: transaction.id,
                transactions: [transaction],
                accounts: [active],
                ledgerCurrencyCode: "CNY",
                calendar: utcCalendar,
                locale: englishLocale
            )
        )
        active.deactivatedAt = Date(timeIntervalSince1970: 20)
        let inactiveDetail = try #require(
            BookkeepingSearchPresentation.detail(
                transactionID: transaction.id,
                transactions: [transaction],
                accounts: [active],
                ledgerCurrencyCode: "CNY",
                calendar: utcCalendar,
                locale: englishLocale
            )
        )

        #expect(activeDetail.canEdit)
        #expect(inactiveDetail.accountState == .deactivated)
        #expect(inactiveDetail.canEdit == false)
    }

    @Test("未知账户类型和非 CNY 数据保持只读")
    func unsupportedMetadataRemovesMutationActions() throws {
        let account = makeAccount(id: UUID(), name: "现金")
        let transaction = try AccountTransaction.validatingIncome(
            id: UUID(), accountID: account.id, category: .bonus,
            amount: 10, currencyCode: "CNY", transactionDay: 20260915
        )
        account.typeRawValue = "futureAccountType"
        let unknown = BookkeepingSearchPresentation.detail(
            transactionID: transaction.id, transactions: [transaction], accounts: [account], ledgerCurrencyCode: "CNY"
        )
        #expect(unknown?.canEdit == false)
        account.typeRawValue = AccountType.cash.rawValue
        account.currencyCode = "USD"
        let unsupportedCurrency = BookkeepingSearchPresentation.detail(
            transactionID: transaction.id, transactions: [transaction], accounts: [account], ledgerCurrencyCode: "CNY"
        )
        #expect(unsupportedCurrency?.canEdit == false)
    }

    private var englishLocale: Locale { Locale(identifier: "en_US") }

    private var chineseLocale: Locale { Locale(identifier: "zh-Hans") }

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }

    private func makeAccount(
        id: UUID,
        name: String,
        deactivatedAt: Date? = nil
    ) -> Account {
        Account(
            id: id,
            typeRawValue: AccountType.cash.rawValue,
            templateID: nil,
            name: name,
            note: nil,
            lastFourDigits: nil,
            balance: 100,
            currencyCode: "CNY",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1),
            deactivatedAt: deactivatedAt
        )
    }
}
