import Foundation
import SwiftData
import Testing
import UIKit
@testable import yadoA

/// 截图记账认不准时弹窗问用户：收支、分类、账户先记上再问，完全对不上账户、没认出付款信息时先问再记；
/// 本机识别答过的记住，一样的不再问，没问的在提示里写明哪几项是猜的。
@Suite("截图记账弹窗提问")
@MainActor
struct ScreenshotAskTests {
    /// 弹窗文案跟 App 界面语言走，测试里照样现取。
    private var locale: Locale { ScreenshotAutoBookkeeper.appLocale() }

    @Test("随 App 带的默认说明三种语言都不超过字数上限：旧服务端照它办，超过的结尾会被截掉")
    func promptFitsTextLimit() {
        for identifier in ["en", "zh-Hans", "zh-Hant"] {
            let prompt = AccountLocalization.string(
                "shortcut.screenshot.auto.prompt", locale: Locale(identifier: identifier)
            )
            #expect(prompt.count > 50, "\(identifier)")
            #expect(prompt.count <= VoiceSessionLimits.maxUserTextLength, "\(identifier)")
        }
    }

    // MARK: - 收支方向

    @Test("收支方向：有正负号的看符号，没有的看字样；两种字样都有或都没有时算没看准")
    func directionCertainty() {
        func check(
            _ texts: [String],
            sign: ScreenshotReceiptParser.Sign? = nil,
            _ direction: ScreenshotReceipt.Direction,
            isUncertain: Bool
        ) {
            let result = ScreenshotReceiptParser.direction(sign: sign, texts: texts)
            #expect(result.value == direction, "\(texts)")
            #expect(result.isUncertain == isUncertain, "\(texts)")
        }
        check(["收款成功"], sign: .minus, .expense, isUncertain: false)
        check(["付款方式"], sign: .plus, .income, isUncertain: false)
        check(["支付成功", "待唐加红确认收款"], .expense, isUncertain: false)
        check(["待唐加红确认收款"], .expense, isUncertain: false)
        check(["小王已收款"], .expense, isUncertain: false)
        check(["你已收款", "已存入零钱"], .income, isUncertain: false)
        check(["收款成功", "收款方式"], .income, isUncertain: false)
        // 退款页上还写着原来的付款方式
        check(["退款成功", "付款方式"], .income, isUncertain: false)
        check(["交易成功", "账单详情"], .expense, isUncertain: true)
        check(["待你确认收款"], .expense, isUncertain: true)
        check(["收款成功", "付款方式"], .income, isUncertain: true)
    }

    @Test("收支没看准：先按支出记上，选了收入就改成收入、再问收入的分类，余额跟着变")
    func asksDirectionThenCategory() async throws {
        let fixture = try Fixture()
        let account = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        let income = text("bookkeeping.entry.type.income")
        let salary = try #require(categoryTitle(.income, IncomeCategory.salary.rawValue))
        let answers = ScriptedAnswers([.choice(income), .choice(salary)])

        let outcome = try await fixture.record(Self.unsignedBill, answers: answers)

        let transaction = try fixture.recordedTransaction(outcome)
        #expect(transaction.transactionType == .income)
        #expect(transaction.categoryRawValue == IncomeCategory.salary.rawValue)
        #expect(try fixture.balance(of: account) == 1088)
        #expect(answers.asked.count == 2)
        // 问之前已经记上，问题里写着是哪一笔
        #expect(answers.asked.first?.question.contains("88") == true)
        let directions: [String] = [text("bookkeeping.entry.type.expense"), income]
        #expect(answers.asked.first?.options == directions)
    }

    // MARK: - 分类

    @Test("分类落到「其他」：列出全部支出分类让用户选；同一个商家下次按选过的记，不再问")
    func asksCategoryOnceForMerchant() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        let dining = try #require(categoryTitle(.expense, ExpenseCategory.dining.rawValue))
        let answers = ScriptedAnswers([.choice(dining)])

        let first = try await fixture.record(Self.unknownMerchant, answers: answers)
        #expect(try fixture.recordedTransaction(first).categoryRawValue == ExpenseCategory.dining.rawValue)
        let asked = try #require(answers.asked.first)
        #expect(asked.options.count == BookkeepingCategoryCatalog.presets.items(for: .expense).count)
        #expect(asked.options.last == categoryTitle(.expense, BookkeepingCategoryKey.other))

        let second = try await fixture.record(Self.unknownMerchant, color: .systemRed, answers: answers)
        #expect(try fixture.recordedTransaction(second).categoryRawValue == ExpenseCategory.dining.rawValue)
        #expect(answers.asked.count == 1)
    }

    @Test("问分类时关掉弹窗：这笔照样记在「其他」，算重复截图；同一个商家下次再问")
    func dismissingCategoryKeepsEntry() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        let answers = ScriptedAnswers([.dismiss, .dismiss])

        let outcome = try await fixture.record(Self.unknownMerchant, answers: answers)
        #expect(try fixture.recordedTransaction(outcome).categoryRawValue == BookkeepingCategoryKey.other)

        guard case .duplicate = try await fixture.record(Self.unknownMerchant, answers: answers) else {
            Issue.record("同一张截图应提示记过了")
            return
        }
        #expect(answers.asked.count == 1)
        _ = try await fixture.record(Self.unknownMerchant, color: .systemRed, answers: answers)
        #expect(answers.asked.count == 2)
    }

    @Test("都认准了就不问")
    func certainEntryIsNotAsked() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertAccount("招商银行", template: "creditCard.cmb", type: .creditCard, lastFour: "4412")
        let answers = ScriptedAnswers([])
        let outcome = try await fixture.record(ScreenshotLocalRecognitionTests.alipayMeituan, answers: answers)
        #expect(try fixture.recordedTransaction(outcome).categoryRawValue == ExpenseCategory.dining.rawValue)
        #expect(answers.asked.isEmpty)
    }

    @Test("用户亲自选了「其他」：同一个商家下次照样记在「其他」，不再问")
    func remembersChosenOther() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        let other = try #require(categoryTitle(.expense, BookkeepingCategoryKey.other))
        let answers = ScriptedAnswers([.choice(other)])
        _ = try await fixture.record(Self.unknownMerchant, answers: answers)
        let second = try await fixture.record(Self.unknownMerchant, color: .systemRed, answers: answers)
        #expect(try fixture.recordedTransaction(second).categoryRawValue == BookkeepingCategoryKey.other)
        #expect(answers.asked.count == 1)
    }

    // MARK: - 账户

    @Test("付款方式对得上两个账户：先记上再问，猜的那个排第一；选过之后一样的付款方式不再问")
    func asksAccountOncePerPaymentMethod() async throws {
        let fixture = try Fixture()
        let accounts = try fixture.insertCMBCards()
        let answers = ScriptedAnswers([.dismiss])

        // 关掉弹窗：这笔在猜的账户上，提示里写明账户是猜的
        let first = try await fixture.record(Self.starbucksByCMB, answers: answers)
        let guessedID = try fixture.recordedTransaction(first).accountID
        #expect(accounts.contains(guessedID))
        let question = try #require(answers.asked.first)
        #expect(question.question.contains("招商银行(9999)"))
        #expect(question.options.count == 2)
        #expect(question.options.first == fixture.accountName(guessedID, locale: locale))
        #expect(message(first).contains(guessNote([.account])))

        // 再截一次还问，这次选另一个：余额跟着变，提示里不再说是猜的
        let otherID = try #require(accounts.first { $0 != guessedID })
        let otherName = try #require(fixture.accountName(otherID, locale: locale))
        answers.append(.choice(otherName))
        let second = try await fixture.record(Self.starbucksByCMB, color: .systemRed, answers: answers)
        #expect(try fixture.recordedTransaction(second).accountID == otherID)
        #expect(message(second).contains(otherName))
        #expect(!message(second).contains(guessNote([.account])))
        #expect(answers.asked.count == 2)

        // 第三次不问
        let third = try await fixture.record(Self.starbucksByCMB, color: .systemGreen, answers: answers)
        #expect(try fixture.recordedTransaction(third).accountID == otherID)
        #expect(answers.asked.count == 2)
    }

    @Test("用户在 App 里把那笔改到别的账户：连着两次改成同一个，这种付款方式以后就记到那个账户，不再问")
    func followsCorrectedAccount() async throws {
        let fixture = try Fixture()
        let accounts = try fixture.insertCMBCards()
        let answers = ScriptedAnswers([.dismiss, .dismiss])
        let first = try await fixture.record(Self.starbucksByCMB, answers: answers)
        let recorded = try fixture.recordedTransaction(first)
        let correctedID = try #require(accounts.first { $0 != recorded.accountID })
        try fixture.move(recorded.id, to: correctedID)

        let second = try await fixture.record(Self.starbucksByCMB, color: .systemRed, answers: answers)
        #expect(answers.asked.count == 2)
        try fixture.move(try fixture.recordedTransaction(second).id, to: correctedID)

        let third = try await fixture.record(Self.starbucksByCMB, color: .systemGreen, answers: answers)
        #expect(try fixture.recordedTransaction(third).accountID == correctedID)
        #expect(answers.asked.count == 2)
    }

    @Test("默认账户是现金、认不出是哪个 App：先不关联账户再问记到哪；关掉弹窗的写明原因；同一家店连着两次选现金就记住")
    func asksInsteadOfUsingCash() async throws {
        let fixture = try Fixture()
        let cash = try fixture.insertAccount("现金", template: nil, type: .cash)
        try fixture.setDefaultAccount(cash)
        let page = ScreenshotLocalRecognitionTests.weChatTransferReceived
        let cashName = try #require(fixture.accountName(cash, locale: locale))
        let answers = ScriptedAnswers([.dismiss, .choice(cashName), .choice(cashName)])

        let first = try await fixture.record(page, answers: answers)
        #expect(try fixture.recordedTransaction(first).accountID == Account.unlinkedID)
        #expect(try fixture.balance(of: cash) == 1000)
        #expect(message(first).contains(text("shortcut.screenshot.auto.account_unknown")))
        #expect(!message(first).contains(guessNote([.account])))
        let options: [String] = [cashName, text("account.unlinked.name")]
        #expect(answers.asked.first?.options == options)
        #expect(answers.asked.first?.question.contains(text("shortcut.screenshot.ask.account")) == true)

        for color in [UIColor.systemRed, .systemGreen, .systemOrange] {
            let outcome = try await fixture.record(page, color: color, answers: answers)
            #expect(try fixture.recordedTransaction(outcome).accountID == cash)
        }
        #expect(answers.asked.count == 3)
    }

    @Test("没写付款方式、认不出是哪个 App：弹窗里同一家店连着两次选「不关联账户」就记住，不再问")
    func remembersUnlinkedChoiceForMerchant() async throws {
        let fixture = try Fixture()
        let cash = try fixture.insertAccount("现金", template: nil, type: .cash)
        try fixture.setDefaultAccount(cash)
        let page = ScreenshotLocalRecognitionTests.weChatTransferReceived
        let unlinked = text("account.unlinked.name")
        let answers = ScriptedAnswers([.choice(unlinked), .choice(unlinked)])

        for color in [UIColor.systemRed, .systemGreen, .systemOrange] {
            let outcome = try await fixture.record(page, color: color, answers: answers)
            #expect(try fixture.recordedTransaction(outcome).accountID == Account.unlinkedID)
        }
        #expect(answers.asked.count == 2)
    }

    @Test("截图没写付款方式：直接记到默认账户，不问，提示里写明账户是猜的；只有一个账户时不写")
    func recordsToDefaultAccountWithoutAsking() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertCMBCards()
        let wallet = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        try fixture.setDefaultAccount(wallet)
        let answers = ScriptedAnswers([])
        let outcome = try await fixture.record(ScreenshotLocalRecognitionTests.weChatTransfer, answers: answers)
        #expect(try fixture.recordedTransaction(outcome).accountID == wallet)
        #expect(answers.asked.isEmpty)
        #expect(message(outcome).contains(guessNote([.account])))

        let single = try Fixture()
        _ = try single.insertAccount("微信", template: "virtualAccount.wechat")
        let certain = try await single.record(ScreenshotLocalRecognitionTests.weChatTransfer, answers: answers)
        #expect(!message(certain).contains(guessNote([.account])))
    }

    @Test("提示里写明哪几项是猜的，按金额、收支、分类、账户的顺序；都认准了原样返回")
    func notesGuessedFields() {
        let locale = Locale(identifier: "zh-Hans")
        func note(_ fields: Set<VoiceInferredField>, hasSingleAccount: Bool = false) -> String {
            ScreenshotAutoBookkeeper.noting(fields, in: "已记 1 笔", hasSingleAccount: hasSingleAccount, locale: locale)
        }
        #expect(note([]) == "已记 1 笔")
        #expect(note([.account]) == "已记 1 笔。账户是猜的，点开可以改。")
        #expect(note([.account, .category]) == "已记 1 笔。分类和账户是猜的，点开可以改。")
        #expect(note([.account], hasSingleAccount: true) == "已记 1 笔")
    }

    @Test("对不上账户：列出账户让用户选，记到选的那个；选「不记了」什么都不写")
    func asksAccountBeforeRecording() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertAccount("招商银行", template: "creditCard.cmb", type: .creditCard, lastFour: "4412")
        let debit = try fixture.insertAccount("工商银行", template: "debitCard.icbc", type: .debitCard)
        let names = ScreenshotLocalBookkeeper.accountCandidates(in: fixture.container.modelContainer, locale: locale)
        let debitName = try #require(names.first { $0.id == debit }?.name)
        let skip = text("shortcut.screenshot.ask.skip")
        let answers = ScriptedAnswers([.choice(skip), .choice(debitName)])

        #expect(try await fixture.record(ScreenshotLocalRecognitionTests.weChatTransfer, answers: answers) == .skipped)
        #expect(try fixture.transactionCount() == 0)
        let accountOptions: [String] = names.map { $0.name } + [skip]
        #expect(answers.asked.first?.options == accountOptions)

        // 没记的不算记过，再截一次照样能记
        let outcome = try await fixture.record(ScreenshotLocalRecognitionTests.weChatTransfer, answers: answers)
        #expect(try fixture.recordedTransaction(outcome).accountID == debit)
    }

    // MARK: - 账本里还没有的卡和钱包

    @Test("账本里没有这张卡：选添加就照截图建好、这笔记进去，提示余额从 0 算起；下次直接记到这张卡")
    func addsMissingCard() async throws {
        let fixture = try Fixture()
        let wallet = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        try fixture.setDefaultAccount(wallet)
        let answers = ScriptedAnswers([.choice(text("shortcut.screenshot.ask.new_account.add"))])

        let first = try await fixture.record(ScreenshotLocalRecognitionTests.alipayPaid, mode: .ai, answers: answers)
        let accountID = try fixture.recordedTransaction(first).accountID
        let context = ModelContext(fixture.container.modelContainer)
        let found = try context.account(id: accountID)
        let card = try #require(found)
        #expect(card.templateID == "creditCard.cmb")
        #expect(card.lastFourDigits == "4412")
        #expect(card.balance == Decimal(string: "26.10"))
        #expect(try fixture.balance(of: wallet) == 1000)
        #expect(message(first).contains(text("shortcut.screenshot.auto.account_added")))
        // 只有分类是猜的，账户不算
        #expect(message(first).contains(guessNote([.category])))
        let options: [String] = [
            text("shortcut.screenshot.ask.new_account.add"),
            text("shortcut.screenshot.ask.new_account.existing"),
            text("account.unlinked.name")
        ]
        #expect(answers.asked.first?.options == options)
        #expect(answers.asked.first?.question.contains("4412") == true)

        let second = try await fixture.record(
            ScreenshotLocalRecognitionTests.alipayPaid, color: .systemRed, mode: .ai, answers: answers
        )
        #expect(try fixture.recordedTransaction(second).accountID == accountID)
        #expect(answers.asked.count == 1)
    }

    @Test("账本里没有这张卡：选不关联账户就记住，下次不再问，提示里也不说账户是猜的")
    func remembersUnlinkedChoice() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        let answers = ScriptedAnswers([.choice(text("account.unlinked.name"))])
        for color in [UIColor.systemBlue, .systemRed] {
            let outcome = try await fixture.record(
                ScreenshotLocalRecognitionTests.alipayPaid, color: color, mode: .ai, answers: answers
            )
            #expect(try fixture.recordedTransaction(outcome).accountID == Account.unlinkedID)
            #expect(message(outcome).contains(text("account.unlinked.name")))
            #expect(message(outcome).contains(guessNote([.category])))
        }
        #expect(answers.asked.count == 1)
    }

    @Test("账本里没有这张卡：关掉弹窗的留在「不关联账户」并写明原因，下次再问；选已有的账户就记住那个")
    func asksAgainAfterDismissingMissingCard() async throws {
        let fixture = try Fixture()
        let wallet = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        let walletName = try #require(fixture.accountName(wallet, locale: locale))
        let answers = ScriptedAnswers([
            .dismiss, .choice(text("shortcut.screenshot.ask.new_account.existing")), .choice(walletName)
        ])
        let page = ScreenshotLocalRecognitionTests.alipayPaid

        let first = try await fixture.record(page, mode: .ai, answers: answers)
        #expect(try fixture.recordedTransaction(first).accountID == Account.unlinkedID)
        let method = try #require(ScreenshotReceiptParser.parse(page)?.paymentMethod)
        #expect(message(first).contains(AccountLocalization.formatted(
            "shortcut.screenshot.auto.account_missing", value: method, locale: locale
        )))

        for color in [UIColor.systemRed, .systemGreen] {
            let outcome = try await fixture.record(page, color: color, mode: .ai, answers: answers)
            #expect(try fixture.recordedTransaction(outcome).accountID == wallet)
        }
        #expect(answers.asked.count == 3)
    }

    @Test("只写了银行名：储蓄卡、信用卡各给一项，选哪种就建哪种")
    func offersBothCardTypes() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        let answers = ScriptedAnswers([.choice(text("shortcut.screenshot.ask.new_account.add_debit"))])
        let outcome = try await fixture.record(Self.starbucksByCMB, answers: answers)
        let accountID = try fixture.recordedTransaction(outcome).accountID
        let context = ModelContext(fixture.container.modelContainer)
        #expect(try context.account(id: accountID)?.templateID == "debitCard.cmb")
        let options: [String] = [
            text("shortcut.screenshot.ask.new_account.add_debit"),
            text("shortcut.screenshot.ask.new_account.add_credit"),
            text("shortcut.screenshot.ask.new_account.existing"),
            text("account.unlinked.name")
        ]
        #expect(answers.asked.first?.options == options)
    }

    // MARK: - 没认出付款信息

    @Test("没认出：没登录时不给「交给 AI」；自己填金额后照样记上，读得出的收款方用作备注")
    func typesAmountWhenUnrecognized() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        let typeAmount = text("shortcut.screenshot.ask.type_amount")
        let dining = try #require(categoryTitle(.expense, ExpenseCategory.dining.rawValue))
        // 填了 0 再问一次
        let answers = ScriptedAnswers([.choice(typeAmount), .amount(0), .amount(12.345), .choice(dining)])

        let outcome = try await fixture.record([
            Self.line("收款方", 0.06, 0.40, 0.15, 0.022), Self.line("阿强小铺", 0.35, 0.40, 0.20, 0.022)
        ], answers: answers)

        let transaction = try fixture.recordedTransaction(outcome)
        #expect(transaction.amount == Decimal(string: "12.35") || transaction.amount == Decimal(string: "12.34"))
        #expect(transaction.note == "阿强小铺")
        #expect(transaction.transactionType == .expense)
        #expect(transaction.categoryRawValue == ExpenseCategory.dining.rawValue)
        let choices: [String] = [
            typeAmount, text("shortcut.screenshot.ask.open_app"), text("shortcut.screenshot.ask.skip")
        ]
        #expect(answers.asked.first?.options == choices)
    }

    @Test("没认出：选打开 App 时不带说明直接打开；关掉弹窗时抛出错误，什么都不写")
    func opensAppOrDismissesWhenUnrecognized() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        let answers = ScriptedAnswers([.choice(text("shortcut.screenshot.ask.open_app")), .dismiss])
        #expect(try await fixture.record([], answers: answers) == .needsApp(nil))
        await #expect(throws: CancellationError.self) {
            _ = try await fixture.record([], answers: answers)
        }
        #expect(try fixture.transactionCount() == 0)
    }

    @Test("本机识别：主金额没写两位小数的，先问怎么记，选「不记了」什么都不写")
    func asksWhenAmountHasNoCents() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        let answers = ScriptedAnswers([.choice(text("shortcut.screenshot.ask.skip"))])
        let page: [ScreenshotTextLine] = [
            Self.line("阿强小铺", 0.40, 0.20, 0.20, 0.022),
            Self.line("¥990", 0.35, 0.25, 0.30, 0.05),
            Self.line("支付成功", 0.42, 0.32, 0.16, 0.022),
            Self.line("支付方式", 0.06, 0.40, 0.15, 0.022), Self.line("零钱", 0.35, 0.40, 0.08, 0.022)
        ]

        #expect(try await fixture.record(page, answers: answers) == .skipped)
        #expect(try fixture.transactionCount() == 0)
        #expect(answers.asked.count == 1)
    }

    // MARK: - 多账本

    @Test("指定了小账本（现在没有入口这样传）：记到那本，问过收支再改也还在那本，提示里写明；两种识别方式、自己填金额都一样")
    func recordsIntoOpenLedger() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        let tripID = try LocalSmallLedgerRepository(container: fixture.container.modelContainer)
            .create(name: "日本旅行", countsInMonth: false)
        let trip = VoiceLedgerTarget(id: tripID, name: "日本旅行", isMentioned: true)
        let line = AccountLocalization.formatted("shortcut.screenshot.auto.ledger", value: "日本旅行", locale: locale)
        let income = text("bookkeeping.entry.type.income")
        let salary = try #require(categoryTitle(.income, IncomeCategory.salary.rawValue))

        let asked = try await fixture.record(
            Self.unsignedBill, ledger: trip, answers: ScriptedAnswers([.choice(income), .choice(salary)])
        )
        #expect(try fixture.recordedTransaction(asked).transactionType == .income)
        #expect(try fixture.recordedTransaction(asked).smallLedgerID == tripID)
        #expect(message(asked).contains(line))

        // 交给 AI 的开关开着、本机样样认得准的
        _ = try fixture.insertAccount("招商银行", template: "creditCard.cmb", type: .creditCard, lastFour: "4412")
        let certain = try await fixture.record(
            ScreenshotLocalRecognitionTests.alipayMeituan, color: .systemRed, mode: .ai, ledger: trip,
            answers: ScriptedAnswers([])
        )
        #expect(try fixture.recordedTransaction(certain).smallLedgerID == tripID)
        #expect(message(certain).contains(line))

        let other = try #require(categoryTitle(.expense, BookkeepingCategoryKey.other))
        let wallet = try #require(ScreenshotLocalBookkeeper.accountCandidates(
            in: fixture.container.modelContainer, locale: locale
        ).first?.name)
        let typed = try await fixture.record([], color: .systemYellow, ledger: trip, answers: ScriptedAnswers([
            .choice(text("shortcut.screenshot.ask.type_amount")), .amount(30), .choice(wallet), .choice(other),
        ]))
        #expect(try fixture.recordedTransaction(typed).smallLedgerID == tripID)
    }

    @Test("那本刚在别处删了：记到日常，提示写日常；没指定时记到日常，提示里没有这一句")
    func recordsIntoDailyWhenLedgerIsGone() async throws {
        let fixture = try Fixture()
        _ = try fixture.insertAccount("招商银行", template: "creditCard.cmb", type: .creditCard, lastFour: "4412")
        let gone = VoiceLedgerTarget(id: UUID(), name: "日本旅行", isMentioned: true)
        let page = ScreenshotLocalRecognitionTests.alipayMeituan
        let daily = AccountLocalization.formatted(
            "shortcut.screenshot.auto.ledger", value: text("smallLedger.daily"), locale: locale
        )

        let outcome = try await fixture.record(page, ledger: gone, answers: ScriptedAnswers([]))
        #expect(try fixture.recordedTransaction(outcome).smallLedgerID == nil)
        #expect(message(outcome).contains(daily))
        #expect(!message(outcome).contains("日本旅行"))

        let plain = try await fixture.record(page, color: .systemRed, answers: ScriptedAnswers([]))
        #expect(try fixture.recordedTransaction(plain).smallLedgerID == nil)
        #expect(!message(plain).contains(daily))
    }

    // MARK: - 弹窗

    @Test("弹窗弹不出来：一律改为打开 App 手动记，不会没有下文；分类弹不出来时这笔照样在")
    func opensAppWhenPromptIsNotShown() async throws {
        let fixture = try Fixture()
        let wallet = try fixture.insertAccount("微信", template: "virtualAccount.wechat")
        let typeAmount = text("shortcut.screenshot.ask.type_amount")

        // 选了「自己填金额」，输入框弹不出来
        let amountNotShown = ScriptedAnswers([.choice(typeAmount), .notShown])
        #expect(try await fixture.record([], answers: amountNotShown) == .needsApp(nil))
        #expect(amountNotShown.asked.count == 2)

        // 第一个弹窗就弹不出来时，说明为什么要打开 App
        let reason = text("shortcut.screenshot.ask.unrecognized")
        #expect(try await fixture.record([], answers: ScriptedAnswers([.notShown])) == .needsApp(reason))
        #expect(try fixture.transactionCount() == 0)

        let outcome = try await fixture.record(Self.unknownMerchant, answers: ScriptedAnswers([.notShown]))
        let transaction = try fixture.recordedTransaction(outcome)
        #expect(transaction.accountID == wallet)
        #expect(transaction.categoryRawValue == BookkeepingCategoryKey.other)
    }

    @Test("马上抛错算没弹出来，过了一会儿才抛错算用户关掉")
    func detectsPromptThatWasNotShown() async throws {
        await #expect(throws: ScreenshotAskerError.notShown) {
            _ = try await ScreenshotAsker.detectingNotShown(within: .seconds(60)) { () async throws -> String in
                throw CancellationError()
            }
        }
        await #expect(throws: CancellationError.self) {
            _ = try await ScreenshotAsker.detectingNotShown(within: .zero) { () async throws -> String in
                throw CancellationError()
            }
        }
        let answer = try await ScreenshotAsker.detectingNotShown { "餐饮" }
        #expect(answer == "餐饮")
    }

    @Test("选项文字一样时加上序号，金额按币种的小数位取整，零和负数不要")
    func askerHelpers() {
        let unique: [String] = ["招商银行", "微信", "招商银行 2", "招商银行 3"]
        #expect(ScreenshotAsker.uniqueLabels(["招商银行", "微信", "招商银行", "招商银行"]) == unique)
        #expect(ScreenshotAsker.amount(from: 0.1, currencyCode: "CNY") == Decimal(string: "0.1"))
        #expect(ScreenshotAsker.amount(from: 1280, currencyCode: "JPY") == Decimal(1280))
        #expect(ScreenshotAsker.amount(from: 0.001, currencyCode: "CNY") == nil)
        #expect(ScreenshotAsker.amount(from: -5, currencyCode: "CNY") == nil)
        #expect(ScreenshotAsker.amount(from: .nan, currencyCode: "CNY") == nil)
    }

    // MARK: - 夹具

    /// 一个只有内存账本的本机识别环境；没登录，重复截图记在临时偏好设置里。
    @MainActor
    private struct Fixture {
        let container: AccountDataContainer
        let duplicates: ScreenshotDuplicateGuard
        let habits: BookkeepingHabitStore

        init() throws {
            container = try AccountDataContainer.inMemory()
            let defaults = try #require(UserDefaults(suiteName: "screenshot-ask-\(UUID().uuidString)"))
            duplicates = ScreenshotDuplicateGuard(defaults: defaults)
            habits = BookkeepingHabitStore(defaults: defaults)
        }

        /// 用本机识别记一张截图，文字直接给；颜色不同的算不同的截图。
        /// 默认颜色必须是中性色：蓝色、绿色会被认成支付宝、微信的页面。
        func record(
            _ lines: [ScreenshotTextLine],
            color: UIColor = .white,
            mode: ScreenshotRecognitionMode = .onDevice,
            ledger: VoiceLedgerTarget = .daily,
            answers: ScriptedAnswers
        ) async throws -> ScreenshotAutoBookkeepingOutcome {
            try await ScreenshotAutoBookkeeper.record(
                Self.imageData(color: color),
                dependencies: ScreenshotAutoBookkeepingDependencies(),
                duplicates: duplicates,
                mode: mode,
                asker: answers.asker,
                habits: habits,
                ledger: ledger,
                openContainer: { container },
                recognizeText: { _ in lines }
            )
        }

        func insertAccount(
            _ name: String,
            template: String?,
            type: AccountType = .virtualAccount,
            lastFour: String? = nil
        ) throws -> UUID {
            let now = Date(timeIntervalSince1970: 1_797_000_000)
            let account = Account(
                id: UUID(), typeRawValue: type.rawValue, templateID: template, name: name,
                note: nil, lastFourDigits: lastFour, balance: 1000, currencyCode: "CNY",
                createdAt: now, updatedAt: now
            )
            let context = ModelContext(container.modelContainer)
            context.insert(account)
            try context.save()
            return account.id
        }

        /// 两个名字都带「招商银行」的账户，只凭付款方式分不清是哪一个。银行卡账户总是按界面语言显示机构名、
        /// 不看自定义名，所以这里用钱包类账户，英文界面下名字也保持不变。
        func insertCMBCards() throws -> [UUID] {
            let first = try insertAccount("招商银行日常卡", template: "virtualAccount.paypal")
            let second = try insertAccount("招商银行工资卡", template: "virtualAccount.paypal")
            return [first, second]
        }

        func setDefaultAccount(_ id: UUID) throws {
            let context = ModelContext(container.modelContainer)
            context.insert(BookkeepingPreference(defaultAccountID: id))
            try context.save()
        }

        /// 用户在 App 里把一笔流水改到别的账户；编辑页保存后会照着学。
        func move(_ transactionID: UUID, to accountID: UUID) throws {
            let context = ModelContext(container.modelContainer)
            let found = try context.transaction(id: transactionID)
            let transaction = try #require(found)
            let old = BookkeepingHabitEntry(transaction: transaction)
            transaction.accountID = accountID
            try context.save()
            let before = try #require(old)
            var after = before
            after.accountID = accountID
            habits.learnEdit(from: before, to: after)
        }

        func accountName(_ id: UUID, locale: Locale) -> String? {
            ScreenshotLocalBookkeeper.accountCandidates(in: container.modelContainer, locale: locale)
                .first { $0.id == id }?.name
        }

        func recordedTransaction(_ outcome: ScreenshotAutoBookkeepingOutcome) throws -> AccountTransaction {
            guard case let .recorded(_, transactionID, _) = outcome else {
                Issue.record("没有记上：\(outcome)")
                throw CancellationError()
            }
            let id = try #require(transactionID)
            let transaction = try container.modelContainer.mainContext.transaction(id: id)
            return try #require(transaction)
        }

        func transactionCount() throws -> Int {
            try ModelContext(container.modelContainer).fetchCount(FetchDescriptor<AccountTransaction>())
        }

        func balance(of accountID: UUID) throws -> Decimal? {
            try ModelContext(container.modelContainer).account(id: accountID)?.balance
        }

        /// 能解码的纯色图，只用来算指纹。
        private static func imageData(color: UIColor) -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: 40, height: 80)
            return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                color.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
        }
    }

    private func text(_ key: String) -> String { AccountLocalization.string(key, locale: locale) }

    /// 记上之后给用户的提示；没记上时为空。
    private func message(_ outcome: ScreenshotAutoBookkeepingOutcome) -> String {
        guard case let .recorded(message, _, _) = outcome else { return "" }
        return message
    }

    /// 提示结尾写明哪几项是猜的那一句，跟 App 界面语言走。
    private func guessNote(_ fields: Set<VoiceInferredField>) -> String {
        ScreenshotAutoBookkeeper.noting(fields, in: "", hasSingleAccount: false, locale: locale)
    }

    /// 预置分类在当前语言下的名称。
    private func categoryTitle(_ direction: BookkeepingEntryType, _ key: String) -> String? {
        BookkeepingCategoryCatalog.presets.item(direction: direction, key: key)?.title(locale: locale)
    }

    private static func line(_ text: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double) -> ScreenshotTextLine {
        ScreenshotTextLine(text: text, minX: x, minY: y, width: width, height: height)
    }

    /// 金额没有正负号、也看不出是付款还是收款的账单详情。
    private static let unsignedBill: [ScreenshotTextLine] = [
        line("账单详情", 0.40, 0.10, 0.20, 0.022),
        line("阿强", 0.42, 0.20, 0.16, 0.022),
        line("88.00", 0.35, 0.25, 0.30, 0.05),
        line("交易成功", 0.42, 0.32, 0.16, 0.022),
        line("交易时间", 0.06, 0.40, 0.15, 0.022), line("2026-12-20 12:00:00", 0.35, 0.40, 0.40, 0.022)
    ]

    /// 分类认得出、付款方式只写了「招商银行」和一个没登记过的尾号。
    private static let starbucksByCMB: [ScreenshotTextLine] = [
        line("星巴克", 0.40, 0.20, 0.20, 0.022),
        line("-25.00", 0.35, 0.25, 0.30, 0.05),
        line("支付成功", 0.42, 0.32, 0.16, 0.022),
        line("支付方式", 0.06, 0.40, 0.15, 0.022), line("招商银行(9999)", 0.35, 0.40, 0.25, 0.022)
    ]

    /// 关键词表里没有的商家，分类只能落到「其他」。
    private static let unknownMerchant: [ScreenshotTextLine] = [
        line("阿强小铺", 0.40, 0.20, 0.20, 0.022),
        line("-18.00", 0.35, 0.25, 0.30, 0.05),
        line("支付成功", 0.42, 0.32, 0.16, 0.022),
        line("支付方式", 0.06, 0.40, 0.15, 0.022), line("零钱", 0.35, 0.40, 0.08, 0.022)
    ]
}

/// 按顺序给出写好的回答，并记下问过什么；没有写好的回答时当作用户关掉弹窗。
@MainActor
private final class ScriptedAnswers {
    /// 一个写好的回答。
    enum Answer {
        /// 选这一项。
        case choice(String)

        /// 填这个数。
        case amount(Double)

        /// 关掉弹窗。
        case dismiss

        /// 系统没把弹窗弹出来。
        case notShown
    }

    /// 问过的一个问题；填金额的没有选项。
    struct Asked {
        let question: String
        let options: [String]
    }

    private var answers: [Answer]
    private(set) var asked: [Asked] = []

    init(_ answers: [Answer]) {
        self.answers = answers
    }

    /// 接着写一个回答。
    func append(_ answer: Answer) {
        answers.append(answer)
    }

    var asker: ScreenshotAsker {
        ScreenshotAsker(
            choose: { question, options in
                self.asked.append(Asked(question: question, options: options))
                let answer = self.next()
                guard case let .choice(label) = answer else { throw Self.error(for: answer) }
                return label
            },
            enterAmount: { question in
                self.asked.append(Asked(question: question, options: []))
                let answer = self.next()
                guard case let .amount(value) = answer else { throw Self.error(for: answer) }
                return value
            }
        )
    }

    /// 没有给出回答时抛出的错误。
    private static func error(for answer: Answer) -> any Error {
        if case .notShown = answer { return ScreenshotAskerError.notShown }
        return CancellationError()
    }

    private func next() -> Answer {
        answers.isEmpty ? .dismiss : answers.removeFirst()
    }
}
