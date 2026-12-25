import Foundation
import SwiftData
import Testing
import UIKit
@testable import yadoA

/// 截图记账认不准时弹窗问用户：收支、分类先记上再问，对不上账户、没认出付款信息时先问再记。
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

    // MARK: - 账户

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

        init() throws {
            container = try AccountDataContainer.inMemory()
            let defaults = try #require(UserDefaults(suiteName: "screenshot-ask-\(UUID().uuidString)"))
            duplicates = ScreenshotDuplicateGuard(defaults: defaults)
        }

        /// 用本机识别记一张截图，文字直接给；颜色不同的算不同的截图。
        func record(
            _ lines: [ScreenshotTextLine],
            color: UIColor = .systemBlue,
            answers: ScriptedAnswers
        ) async throws -> ScreenshotAutoBookkeepingOutcome {
            try await ScreenshotAutoBookkeeper.record(
                Self.imageData(color: color),
                dependencies: ScreenshotAutoBookkeepingDependencies(),
                duplicates: duplicates,
                mode: .onDevice,
                asker: answers.asker,
                openContainer: { container },
                recognizeText: { _ in lines }
            )
        }

        func insertAccount(
            _ name: String,
            template: String,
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
