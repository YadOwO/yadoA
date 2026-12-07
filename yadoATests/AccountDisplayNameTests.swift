import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 账户的展示名称：同一家银行的储蓄卡和信用卡要分得清，同名的再靠尾号区分。
@Suite("账户展示名称")
@MainActor
struct AccountDisplayNameTests {
    private let chinese = Locale(identifier: "zh-Hans")
    private let traditional = Locale(identifier: "zh-Hant")
    private let english = Locale(identifier: "en")

    @Test("同一家银行的储蓄卡和信用卡名称带上卡种")
    func bankCardsIncludeCardType() {
        let debit = makeAccount(type: .debitCard, templateID: "debitCard.cmb", name: "招商银行")
        let credit = makeAccount(type: .creditCard, templateID: "creditCard.cmb", name: "招商银行")

        #expect(debit.localizedName(locale: chinese) == "招商银行储蓄卡")
        #expect(credit.localizedName(locale: chinese) == "招商银行信用卡")
        #expect(debit.localizedName(locale: traditional) == "招商銀行金融卡")
        #expect(debit.localizedName(locale: english) == "China Merchants Bank Debit Card")
        #expect(credit.localizedName(locale: english) == "China Merchants Bank Credit Card")
    }

    @Test("海外银行和「其他银行」也带卡种")
    func overseasAndOtherBanksIncludeCardType() {
        let chase = makeAccount(type: .creditCard, templateID: "creditCard.chase", name: "Chase")
        let other = makeAccount(type: .debitCard, templateID: "debitCard.other", name: "其他银行")

        #expect(chase.localizedName(locale: english) == "Chase Credit Card")
        #expect(other.localizedName(locale: chinese) == "其他银行储蓄卡")
    }

    @Test("只有信用账户的机构不带卡种", arguments: ["creditCard.huabei", "creditCard.amex"])
    func creditOnlyInstitutionsKeepTheirName(templateID: String) throws {
        let template = try #require(AccountTemplate.template(id: templateID))
        let account = makeAccount(type: .creditCard, templateID: templateID, name: "旧名称")

        #expect(!template.isBank)
        #expect(account.localizedName(locale: chinese) == template.name(locale: chinese))
    }

    @Test("能改名的账户和找不到模板的卡显示存的名称")
    func editableAndUnknownTemplatesUseStoredName() {
        let wallet = makeAccount(type: .virtualAccount, templateID: "virtualAccount.wechat", name: "零钱")
        let orphan = makeAccount(type: .debitCard, templateID: "debitCard.removed", name: "老银行")

        #expect(wallet.localizedName(locale: chinese) == "零钱")
        #expect(orphan.localizedName(locale: chinese) == "老银行")
    }

    @Test("名称相同的几个账户带上尾号，名称不同的不带")
    func sameNamesGetLastFourDigits() {
        let first = makeAccount(type: .debitCard, templateID: "debitCard.cmb", name: "招商银行", lastFourDigits: "1234")
        let second = makeAccount(type: .debitCard, templateID: "debitCard.cmb", name: "招商银行", lastFourDigits: "5678")
        let credit = makeAccount(type: .creditCard, templateID: "creditCard.cmb", name: "招商银行", lastFourDigits: "9999")

        let names = Account.displayNames(for: [first, second, credit], locale: chinese)

        #expect(names[first.id] == "招商银行储蓄卡（1234）")
        #expect(names[second.id] == "招商银行储蓄卡（5678）")
        #expect(names[credit.id] == "招商银行信用卡")
        #expect(Account.displayNames(for: [first, second], locale: english)[first.id] == "China Merchants Bank Debit Card (1234)")
    }

    @Test("同名账户没填尾号时保持原名，同一个账户出现两次不算同名")
    func sameNamesWithoutDigitsStayUnchanged() {
        let withDigits = makeAccount(type: .debitCard, templateID: "debitCard.cmb", name: "招商银行", lastFourDigits: "1234")
        let withoutDigits = makeAccount(type: .debitCard, templateID: "debitCard.cmb", name: "招商银行")
        let cash = makeAccount(type: .cash, templateID: nil, name: "现金")

        let names = Account.displayNames(for: [withDigits, withoutDigits], locale: chinese)
        #expect(names[withDigits.id] == "招商银行储蓄卡（1234）")
        #expect(names[withoutDigits.id] == "招商银行储蓄卡")

        let duplicated = Account.displayNames(for: [withDigits, withDigits, cash], locale: chinese)
        #expect(duplicated[withDigits.id] == "招商银行储蓄卡")
        #expect(duplicated[cash.id] == "现金")
    }

    @Test("发给 AI 的账户选项用展示名称，并带最近记账日期和「不计入净资产」标记")
    func sessionContextUsesDisplayNamesAndLastUsedDates() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let debit = makeAccount(type: .debitCard, templateID: "debitCard.cmb", name: "招商银行")
        let credit = makeAccount(type: .creditCard, templateID: "creditCard.cmb", name: "招商银行")
        let cash = makeAccount(type: .cash, templateID: nil, name: "现金")
        // 现金关掉了「计入净资产」：选项里带上标记，其余账户不带
        cash.excludedFromNetWorth = true
        for account in [debit, credit, cash] {
            context.insert(account)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let earlier = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 12)))
        let later = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12)))
        // 信用卡：手动记了一笔支出；储蓄卡：早前记过一笔，后来只有转账和周期记账自动记的，不算
        context.insert(try expense(accountID: credit.id, savedAt: later))
        context.insert(try expense(accountID: debit.id, savedAt: earlier))
        let automatic = try expense(accountID: debit.id, savedAt: later)
        automatic.recurringRuleID = UUID()
        context.insert(automatic)
        context.insert(try AccountTransaction.validatingTransfer(
            id: UUID(), fromAccountID: debit.id, toAccountID: cash.id, amount: 10,
            currencyCode: "CNY", transactionDay: 20261201, savedAt: later
        ))
        try context.save()

        let sessionContext = VoiceSessionContext.make(container: container, locale: chinese)
        let options = Dictionary(uniqueKeysWithValues: sessionContext.accounts.map { ($0.id, $0) })

        #expect(options[debit.id.uuidString]?.name == "招商银行储蓄卡")
        #expect(options[credit.id.uuidString]?.name == "招商银行信用卡")
        #expect(options[credit.id.uuidString]?.lastUsedDate == "2026-12-01")
        #expect(options[debit.id.uuidString]?.lastUsedDate == "2026-11-03")
        #expect(options[cash.id.uuidString]?.lastUsedDate == nil)
        #expect(options[cash.id.uuidString]?.excludedFromNetWorth == true)
        #expect(options[debit.id.uuidString]?.excludedFromNetWorth == nil)
    }

    /// 生成尚未插入 context 的账户。
    private func makeAccount(
        type: AccountType,
        templateID: String?,
        name: String,
        lastFourDigits: String? = nil
    ) -> Account {
        Account(
            id: UUID(),
            typeRawValue: type.rawValue,
            templateID: templateID,
            name: name,
            note: nil,
            lastFourDigits: lastFourDigits,
            balance: 100,
            currencyCode: "CNY",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1)
        )
    }

    /// 生成一笔指定记录时间的餐饮支出。
    private func expense(accountID: UUID, savedAt: Date) throws -> AccountTransaction {
        try AccountTransaction.validatingDiningExpense(
            id: UUID(),
            accountID: accountID,
            amount: 12,
            currencyCode: "CNY",
            transactionDay: 20261101,
            savedAt: savedAt
        )
    }
}
