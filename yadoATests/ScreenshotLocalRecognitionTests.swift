import Foundation
import SwiftData
import Testing
import UIKit
@testable import yadoA

/// 本机识别：读付款页文字、对账户、选分类、写进账本。
///
/// 三张真实截图的文字和位置（微信转账待收款、支付宝转账成功带广告、支付宝美团账单详情）
/// 是在 Mac 上用系统文字识别（zh-Hans + en-US，accurate）跑出来的原样结果，包括认错的状态栏和全角括号。
@MainActor
struct ScreenshotLocalRecognitionTests {
    private let locale = Locale(identifier: "zh-Hans")
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    /// 「记住的习惯」：每条测试各用一份临时的，不碰 App 自己存的。
    private let habits: BookkeepingHabitStore

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: "screenshot-habits-\(UUID().uuidString)"))
        habits = BookkeepingHabitStore(defaults: defaults)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    // MARK: - 读页面

    @Test("微信转账待收款：金额、对方是转账的人，按支出、转账")
    func parsesWeChatTransfer() throws {
        let receipt = try #require(ScreenshotReceiptParser.parse(Self.weChatTransfer))
        #expect(receipt.direction == .expense)
        #expect(receipt.amount == Decimal(string: "0.01"))
        #expect(receipt.merchant == "唐加红")
        #expect(receipt.isTransfer)
        #expect(receipt.paymentMethod == nil)
        #expect(receipt.transactionDay == nil)
    }

    @Test("微信转账详情：「某某已收款」「待某某收款」都是付出去的，备注写某某，不写「你」「对方」")
    func parsesWeChatTransferDetail() throws {
        for lines in [Self.weChatTransferReceived, Self.weChatTransferPending] {
            let receipt = try #require(ScreenshotReceiptParser.parse(lines))
            #expect(receipt.direction == .expense)
            #expect(!receipt.isDirectionUncertain)
            #expect(receipt.merchant == "巷口面馆")
            #expect(receipt.isTransfer)
            #expect(receipt.transactionDay == 20261220)
            #expect(ScreenshotReceiptParser.pageDoubt(about: receipt, in: lines) == nil)
        }
        #expect(ScreenshotReceiptParser.transferCounterparty(in: "待唐加红确认收款") == "唐加红")
        #expect(ScreenshotReceiptParser.transferCounterparty(in: "待收款") == nil)
        for text in ["已收款", "你已收款", "对方已收款", "付款成功，商家已收款", "1天内对方未收款，将退还给你。提醒对方收款"] {
            #expect(ScreenshotReceiptParser.transferCounterparty(in: text) == nil)
        }
        func page(_ status: String) throws -> ScreenshotReceipt {
            try #require(ScreenshotReceiptParser.parse([
                line(status, 0.40, 0.251, 0.20, 0.017), line("¥2.00", 0.355, 0.295, 0.283, 0.046),
                line("转账时间", 0.07, 0.40, 0.13, 0.018), line("账单详情", 0.43, 0.914, 0.13, 0.016)
            ]))
        }
        #expect(try page("你已收款").direction == .income)
        let other = try page("待对方收款")
        #expect(other.direction == .expense)
        #expect(other.merchant == nil)
        // 别人转来、自己还没收的不当支出
        #expect(try page("待你收款").isDirectionUncertain)
        #expect(try page("待你收款").merchant == nil)
    }

    @Test("支付宝转账成功：广告里的「10元」「20元红包」不当金额，收款方去掉遮住的部分")
    func parsesAlipayTransferWithAds() throws {
        let receipt = try #require(ScreenshotReceiptParser.parse(Self.alipayTransfer))
        #expect(receipt.direction == .expense)
        #expect(receipt.amount == Decimal(string: "0.01"))
        #expect(receipt.merchant == "hh")
        #expect(receipt.paymentMethod == "余额宝(转出资金付款)")
        #expect(receipt.isTransfer)
    }

    @Test("支付宝账单详情：金额上方的商家、付款方式、支付时间、商品说明、收款方全称")
    func parsesAlipayBillDetail() throws {
        let receipt = try #require(ScreenshotReceiptParser.parse(Self.alipayMeituan))
        #expect(receipt.direction == .expense)
        #expect(receipt.amount == Decimal(string: "14.90"))
        #expect(receipt.merchant == "美团")
        #expect(receipt.paymentMethod == "招商银行信用卡(4412)")
        #expect(receipt.transactionDay == 20261220)
        #expect(receipt.item == "必胜汉堡-美团App-26122011200700001")
        #expect(receipt.fullName == "北京三快在线科技有限公司")
        #expect(!receipt.isTransfer)
    }

    @Test("微信账单详情：中文日期、零钱付款")
    func parsesWeChatBillDetail() throws {
        let receipt = try #require(ScreenshotReceiptParser.parse([
            line("星巴克", 0.40, 0.20, 0.20, 0.025),
            line("-25.00", 0.33, 0.25, 0.34, 0.05),
            line("当前状态", 0.06, 0.35, 0.15, 0.022), line("支付成功", 0.35, 0.35, 0.15, 0.022),
            line("支付时间", 0.06, 0.39, 0.15, 0.022), line("2026年12月18日 08:12:45", 0.35, 0.39, 0.40, 0.022),
            line("商品", 0.06, 0.43, 0.08, 0.022), line("星巴克咖啡", 0.35, 0.43, 0.20, 0.022),
            line("商户全称", 0.06, 0.47, 0.15, 0.022), line("上海星巴克咖啡经营有限公司", 0.35, 0.47, 0.45, 0.022),
            line("支付方式", 0.06, 0.51, 0.15, 0.022), line("零钱", 0.35, 0.51, 0.08, 0.022)
        ]))
        #expect(receipt.merchant == "星巴克")
        #expect(receipt.amount == Decimal(25))
        #expect(receipt.transactionDay == 20261218)
        #expect(receipt.item == "星巴克咖啡")
        #expect(receipt.fullName == "上海星巴克咖啡经营有限公司")
        #expect(receipt.paymentMethod == "零钱")
    }

    @Test("带正号或写着退款成功的是收入；没有大金额时读「支付金额」一栏")
    func parsesIncomeAndLabeledAmount() throws {
        let refund = try #require(ScreenshotReceiptParser.parse([
            line("星巴克", 0.40, 0.20, 0.20, 0.025),
            line("+25.00", 0.33, 0.25, 0.34, 0.05),
            line("退款成功", 0.40, 0.32, 0.20, 0.022),
            line("退款时间", 0.06, 0.40, 0.15, 0.022), line("2026-12-19 10:00:00", 0.35, 0.40, 0.40, 0.022)
        ]))
        #expect(refund.direction == .income)
        #expect(refund.isRefund)
        #expect(refund.transactionDay == 20261219)

        let labeled = try #require(ScreenshotReceiptParser.parse([
            line("支付成功", 0.40, 0.10, 0.20, 0.025),
            line("支付金额", 0.06, 0.30, 0.15, 0.022), line("¥36.50", 0.60, 0.30, 0.20, 0.022)
        ]))
        #expect(labeled.amount == Decimal(string: "36.50"))
        #expect(labeled.direction == .expense)
    }

    @Test("不是付款页、付款没成功、只有广告里的小金额时不记")
    func rejectsNonPayments() {
        #expect(ScreenshotReceiptParser.parse([
            line("今天天气不错", 0.10, 0.20, 0.50, 0.022),
            line("¥25.00", 0.30, 0.30, 0.40, 0.05)
        ]) == nil)
        #expect(ScreenshotReceiptParser.parse([
            line("交易关闭", 0.40, 0.32, 0.20, 0.022),
            line("-25.00", 0.33, 0.25, 0.34, 0.05),
            line("支付时间", 0.06, 0.40, 0.15, 0.022)
        ]) == nil)
        #expect(ScreenshotReceiptParser.parse([
            line("支付成功", 0.40, 0.10, 0.20, 0.022),
            line("满10元可用", 0.10, 0.40, 0.30, 0.022),
            line("10元", 0.70, 0.40, 0.10, 0.022)
        ]) == nil)
    }

    @Test("金额：带符号、货币符号、元、千分位；光秃秃的整数和时间不算")
    func parsesAmountText() {
        typealias Amount = ScreenshotReceiptParser.ParsedAmount
        #expect(ScreenshotReceiptParser.parsedAmount("¥0.01") == Amount(value: Decimal(string: "0.01")!, sign: nil))
        #expect(ScreenshotReceiptParser.parsedAmount("-14.90") == Amount(value: Decimal(string: "14.90")!, sign: .minus))
        #expect(ScreenshotReceiptParser.parsedAmount("+1,234.50") == Amount(value: Decimal(string: "1234.50")!, sign: .plus))
        #expect(ScreenshotReceiptParser.parsedAmount("￥ 8") == Amount(value: 8, sign: nil))
        #expect(ScreenshotReceiptParser.parsedAmount("10元") == Amount(value: 10, sign: nil))
        #expect(ScreenshotReceiptParser.parsedAmount("Y25.00") == Amount(value: 25, sign: nil))
        #expect(ScreenshotReceiptParser.parsedAmount("2026") == nil)
        #expect(ScreenshotReceiptParser.parsedAmount("19:39") == nil)
        #expect(ScreenshotReceiptParser.parsedAmount("12.5") == nil)
        #expect(ScreenshotReceiptParser.parsedAmount("最高领20元红包") == nil)
        #expect(ScreenshotReceiptParser.cleanedName("hh(**红)") == "hh")
        #expect(ScreenshotReceiptParser.cleanedName("星巴克(国贸店)") == "星巴克(国贸店)")
        #expect(ScreenshotReceiptParser.correctedBrand("Iuckin coffee") == "luckin coffee")
        #expect(ScreenshotReceiptParser.correctedBrand("IuCkin coffee") == "luckin coffee")
        #expect(ScreenshotReceiptParser.correctedBrand("lucky coffee") == "lucky coffee")
    }

    // MARK: - 对账户

    @Test("账户：用户定过的最准，其次卡号尾号、名字、零钱余额宝这类别名；对不上用默认账户或唯一账户，但不用现金")
    func matchesAccounts() {
        let credit = ScreenshotAccountCandidate(id: UUID(), name: "招商银行信用卡", templateID: "creditCard.cmb", lastFourDigits: "4412")
        let debit = ScreenshotAccountCandidate(id: UUID(), name: "招商银行储蓄卡", templateID: "debitCard.cmb", lastFourDigits: "8888")
        let wechat = ScreenshotAccountCandidate(id: UUID(), name: "微信", templateID: "virtualAccount.wechat")
        let alipay = ScreenshotAccountCandidate(id: UUID(), name: "支付宝", templateID: "virtualAccount.alipay")
        let huabei = ScreenshotAccountCandidate(id: UUID(), name: "花呗", templateID: "creditCard.huabei")
        let cash = ScreenshotAccountCandidate(id: UUID(), name: "现金", isCash: true)
        let all = [credit, debit, wechat, alipay, huabei]

        func decide(
            _ payment: String?, _ candidates: [ScreenshotAccountCandidate] = all, defaultID: UUID? = nil
        ) -> ScreenshotAccountDecision {
            .decide(
                paymentMethod: payment, wallet: nil, merchant: "早餐店", isIncome: false, in: candidates, habits: habits,
                defaultID: defaultID, canAddAccount: true
            )
        }
        #expect(decide("招商银行信用卡(4412)").accountID == credit.id)
        #expect(decide("零钱").accountID == wechat.id)
        #expect(decide("零钱通").accountID == wechat.id)
        #expect(decide("余额宝(转出资金付款)").accountID == alipay.id)
        #expect(decide("花呗").accountID == huabei.id)
        for payment in ["招商银行信用卡(4412)", "零钱", "花呗"] {
            #expect(!decide(payment).isGuessed)
            #expect(decide(payment).method == payment)
        }

        // 信用支付只认它自己的账户：没有「微信分付」时不记到微信，先问要不要添加
        let fenfu = ScreenshotAccountCandidate(id: UUID(), name: "微信分付", templateID: "creditCard.fenfu")
        let meituan = ScreenshotAccountCandidate(id: UUID(), name: "Meituan Pay Later", templateID: "creditCard.meituanyuefu")
        #expect(decide("分付", all + [fenfu]).accountID == fenfu.id)
        #expect(decide("微信分付").pending?.newAccount?.templateIDs == ["creditCard.fenfu"])
        #expect(decide("美团月付", all + [meituan]).accountID == meituan.id)
        #expect(decide("抖音月付").pending?.newAccount?.templateIDs == ["creditCard.douyinyuefu"])
        // 用户自己起名、建成别的类型的也认
        let loan = ScreenshotAccountCandidate(id: UUID(), name: "我的抖音月付")
        #expect(decide("抖音月付", all + [loan]).accountID == loan.id)

        // 对得上好几个的挑最像的，算猜的；没填尾号的卡就当是它，卡种不一样的是另一张卡
        #expect(decide("招商银行").isGuessed)
        #expect(!decide("招商银行").hasEvidence)
        let onlyDebit = ScreenshotAccountCandidate(id: UUID(), name: "招商银行", templateID: "debitCard.cmb")
        #expect(decide("招商银行储蓄卡(1111)", [onlyDebit, wechat]).accountID == onlyDebit.id)
        #expect(decide("招商银行信用卡(1111)", [onlyDebit, wechat]).pending?.newAccount?.templateIDs == ["creditCard.cmb"])

        // 没写付款方式、认不出是哪个 App：默认账户、唯一账户；都没有时让用户自己选
        #expect(decide(nil, defaultID: alipay.id).accountID == alipay.id)
        #expect(!decide(nil, defaultID: alipay.id).hasEvidence)
        #expect(decide(nil).accountID == nil)
        #expect(decide(nil, [credit]).accountID == credit.id)
        #expect(decide(nil, [credit]).hasEvidence)

        // 现金没有依据不算，默认的、唯一的都一样；写着现金支付的算
        for decision in [decide(nil, [cash]), decide(nil, [cash, wechat], defaultID: cash.id)] {
            #expect(decision.accountID == Account.unlinkedID)
            #expect(decision.pending == .unknown(method: nil))
            #expect(!decision.hasEvidence)
        }
        #expect(decide("现金支付", [cash, wechat]).accountID == cash.id)
        #expect(decide("现金抵用券", [cash]).accountID == Account.unlinkedID)

        // 用户亲手定过的比规则优先，已经不能记的不用
        habits.learnAskedPaymentMethod("招商银行信用卡(4412)", accountID: debit.id, transactionID: UUID(), at: now)
        #expect(decide("招商银行信用卡(4412)").accountID == debit.id)
        #expect(decide("招商银行信用卡(4412)").habitID == habits.habits.first?.id)
        #expect(decide("招商银行信用卡(4412)", [credit, wechat]).accountID == credit.id)

        #expect(ScreenshotAccountMatcher.lastFourDigits(in: "招商银行信用卡（4412）") == "4412")
        #expect(ScreenshotAccountMatcher.lastFourDigits(in: "储蓄卡 尾号1234") == "1234")
    }

    // MARK: - 写进账本

    @Test("美团账单详情：按尾号记到招行信用卡，没定过时按商品说明猜成餐饮；只看流水不学，用户定过才跟着改")
    func recordsBillDetailAndLearnsCategory() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let container = dataContainer.modelContainer
        let credit = try insertAccount(.creditCard, template: "creditCard.cmb", name: "招商银行", lastFour: "4412", in: container)
        _ = try insertAccount(.virtualAccount, template: "virtualAccount.wechat", name: "微信", in: container)

        let first = ScreenshotLocalBookkeeper.record(
            lines: Self.alipayMeituan, habits: habits, container: container, locale: locale, calendar: calendar, now: now
        )
        guard case let .recorded(change, _, _) = first else {
            Issue.record("没有记上：\(first)")
            return
        }
        let context = ModelContext(container)
        let transaction = try #require(try context.transaction(id: change.transactionID))
        #expect(transaction.accountID == credit)
        #expect(transaction.categoryRawValue == ExpenseCategory.dining.rawValue)
        #expect(transaction.note == "美团")
        #expect(transaction.transactionDay == 20261220)
        #expect(transaction.amount == Decimal(string: "14.90"))

        // 流水里的分类变了（例如删分类时跟着挪过去）不算用户定的，下次照旧猜
        transaction.categoryRawValue = ExpenseCategory.travel.rawValue
        try context.save()
        #expect(try recordedCategory(after: 30, in: container) == ExpenseCategory.dining.rawValue)

        // 来回换过、不固定的商家，商品说明里看得出来就按商品说明，不照上次选的
        let varied = BookkeepingHabitStore(defaults: try #require(UserDefaults(suiteName: "habits-\(UUID().uuidString)")))
        let entry = try #require(BookkeepingHabitEntry(transaction: transaction))
        for key in ["pets", "clothing", "pets"] {
            var picked = entry
            picked.transactionID = UUID()
            picked.categoryKey = key
            varied.learnCategory(of: picked, source: .edited)
        }
        let receipt = try #require(ScreenshotReceiptParser.parse(Self.alipayMeituan))
        #expect(ScreenshotLocalBookkeeper.categoryKey(
            for: receipt, direction: .expense, catalog: .presets, habits: varied
        ).key != "pets")

        habits.learnCategory(of: entry, source: .edited)
        let second = ScreenshotLocalBookkeeper.record(
            lines: Self.alipayMeituan, habits: habits, container: container, locale: locale, calendar: calendar,
            now: now.addingTimeInterval(60)
        )
        guard case let .recorded(secondChange, _, _) = second else {
            Issue.record("第二次没有记上：\(second)")
            return
        }
        let learned = try #require(try ModelContext(container).transaction(id: secondChange.transactionID))
        #expect(learned.categoryRawValue == ExpenseCategory.travel.rawValue)
    }

    /// 过几秒再记一次美团那张，返回记到的分类。
    private func recordedCategory(after seconds: TimeInterval, in container: ModelContainer) throws -> String? {
        let result = ScreenshotLocalBookkeeper.record(
            lines: Self.alipayMeituan, habits: habits, container: container, locale: locale, calendar: calendar,
            now: now.addingTimeInterval(seconds)
        )
        guard case let .recorded(change, _, _) = result else { return nil }
        let recorded = try ModelContext(container).transaction(id: change.transactionID)
        return recorded?.categoryRawValue
    }

    @Test("灵动岛里显示这一笔：备注、账户 · 分类、金额；记过了换成另一种提示；流水不在了不显示")
    func resultActivityContent() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let container = dataContainer.modelContainer
        _ = try insertAccount(.creditCard, template: "creditCard.cmb", name: "招商银行", lastFour: "4412", in: container)
        let result = ScreenshotLocalBookkeeper.record(
            lines: Self.alipayMeituan, habits: habits, container: container, locale: locale, calendar: calendar, now: now
        )
        guard case let .recorded(change, _, _) = result else {
            Issue.record("没有记上：\(result)")
            return
        }
        let recorded = try #require(ScreenshotResultActivity.contentState(
            transactionID: change.transactionID, kind: .recorded, locale: locale, container: container
        ))
        #expect(recorded.title == "美团")
        // 分类在前、账户在后：账户名长时截掉的是账户的尾巴
        #expect(recorded.subtitle.hasPrefix("餐饮 · "))
        #expect(recorded.subtitle.contains("招商银行"))
        #expect(recorded.amount.contains("14.90"))
        #expect(!recorded.isDuplicate)
        #expect(recorded.status == AccountLocalization.string("shortcut.screenshot.activity.recorded", locale: locale))
        #expect(recorded.transactionID == change.transactionID)

        let duplicate = try #require(ScreenshotResultActivity.contentState(
            transactionID: change.transactionID, kind: .duplicate, locale: locale, container: container
        ))
        #expect(duplicate.isDuplicate)
        #expect(duplicate.status == AccountLocalization.string("shortcut.screenshot.activity.duplicate", locale: locale))
        #expect(duplicate.appName == AccountLocalization.string(AccountLocalization.appNameKey, locale: locale))

        #expect(ScreenshotResultActivity.contentState(
            transactionID: UUID(), kind: .recorded, locale: locale, container: container
        ) == nil)
    }

    @Test("账本里还没有的卡和钱包：认得出是什么的才算；有可能就是它的账户时不算")
    func detectsMissingAccount() throws {
        let credit = ScreenshotAccountCandidate(id: UUID(), name: "招商银行信用卡", templateID: "creditCard.cmb", lastFourDigits: "4412")
        let noTail = ScreenshotAccountCandidate(id: UUID(), name: "China Merchants Bank Debit Card", templateID: "debitCard.cmb")
        let wechat = ScreenshotAccountCandidate(id: UUID(), name: "微信", templateID: "virtualAccount.wechat")
        func detect(
            _ method: String?, _ candidates: [ScreenshotAccountCandidate], wallet: ScreenshotWallet? = nil
        ) -> ScreenshotNewAccount? {
            ScreenshotNewAccount.detect(paymentMethod: method, wallet: wallet, in: candidates)
        }
        // 尾号不一样是另一张卡；写明了卡种的只有一种，只写银行名的两种都给
        let other = try #require(detect("招商银行信用卡(1234)", [credit, wechat]))
        #expect(other.templateIDs == ["creditCard.cmb"])
        #expect(other.lastFourDigits == "1234")
        #expect(other.note == nil)
        #expect(detect("招商银行(9999)", [credit])?.templateIDs == ["debitCard.cmb", "creditCard.cmb"])
        // 模板里没有的银行建成「其他银行」，银行名写进备注
        let unlisted = try #require(detect("平安银行储蓄卡(5678)", [credit, noTail]))
        #expect(unlisted.templateIDs == ["debitCard.other"])
        #expect(unlisted.note == "平安银行储蓄卡")
        #expect(detect("招商银行信用卡(4412)", [credit]) == nil)
        #expect(detect("招商银行储蓄卡(5678)", [noTail]) == nil)

        #expect(detect("零钱", [credit])?.templateIDs == ["virtualAccount.wechat"])
        #expect(detect("零钱", [wechat]) == nil)
        #expect(detect("花呗", [wechat])?.templateIDs == ["creditCard.huabei"])
        // 认错的字不拿去问用户
        #expect(detect("天额", [credit]) == nil)

        // 页面没写付款方式：看是哪个钱包的页面
        #expect(detect(nil, [credit], wallet: .wechat)?.method == "微信")
        #expect(detect(nil, [wechat], wallet: .wechat) == nil)
        #expect(detect(nil, [credit]) == nil)
    }

    @Test("付款方式对不上的先记到「不关联账户」；没写付款方式、又没有默认账户和唯一账户时不记；只有一个账户时转账记到它、归人情")
    func handlesAccountFallbacks() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let container = dataContainer.modelContainer
        _ = try insertAccount(.creditCard, template: "creditCard.cmb", name: "招商银行", lastFour: "4412", in: container)
        _ = try insertAccount(.debitCard, template: "debitCard.icbc", name: "工商银行", in: container)
        #expect(ScreenshotLocalBookkeeper.record(
            lines: Self.weChatTransfer, habits: habits, container: container, locale: locale, calendar: calendar, now: now
        ) == .noAccount(paymentMethod: nil))
        guard case let .recorded(unlinked, _, pending?) = ScreenshotLocalBookkeeper.record(
            lines: Self.alipayTransfer, habits: habits, container: container, locale: locale, calendar: calendar, now: now
        ) else {
            Issue.record("账本里没有支付宝时应先记到「不关联账户」")
            return
        }
        #expect(pending.newAccount?.templateIDs == ["virtualAccount.alipay"])
        #expect(try ModelContext(container).transaction(id: unlinked.transactionID)?.accountID == Account.unlinkedID)

        let singleData = try AccountDataContainer.inMemory()
        let single = singleData.modelContainer
        let wechat = try insertAccount(.virtualAccount, template: "virtualAccount.wechat", name: "微信", in: single)
        let result = ScreenshotLocalBookkeeper.record(
            lines: Self.weChatTransfer, habits: habits, container: single, locale: locale, calendar: calendar, now: now
        )
        guard case let .recorded(change, _, _) = result else {
            Issue.record("没有记上：\(result)")
            return
        }
        let transaction = try #require(try ModelContext(single).transaction(id: change.transactionID))
        #expect(transaction.accountID == wechat)
        #expect(transaction.categoryRawValue == ExpenseCategory.socialGifts.rawValue)
        #expect(transaction.note == "唐加红")
        #expect(transaction.transactionDay == TransactionDay.encode(now, calendar: calendar))

        #expect(ScreenshotLocalBookkeeper.record(
            lines: [line("今天天气不错", 0.10, 0.20, 0.50, 0.022)], habits: habits, container: single, locale: locale
        ) == .unrecognized)
    }

    @Test("账本不是人民币、本机又没有人民币汇率：不是「账本打不开」，打开 App 手动记")
    func reportsMissingExchangeRateInsteadOfLedgerFailure() async throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let container = dataContainer.modelContainer
        // XTS 是 ISO 留给测试用的代码，任何汇率表里都没有；最早的账户币种就是账本币种
        _ = try insertAccount(.virtualAccount, template: "virtualAccount.wechat", name: "微信", currencyCode: "XTS", in: container)

        #expect(ScreenshotLocalBookkeeper.record(
            lines: Self.weChatTransfer, habits: habits, container: container, locale: locale, calendar: calendar, now: now
        ) == .exchangeRateUnavailable)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<AccountTransaction>()) == 0)

        let suite = "screenshot-local-rate-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let outcome = try await ScreenshotAutoBookkeeper.record(
            imageData(),
            dependencies: ScreenshotAutoBookkeepingDependencies(),
            duplicates: ScreenshotDuplicateGuard(defaults: defaults),
            mode: .onDevice,
            habits: habits,
            openContainer: { dataContainer },
            recognizeText: { _ in Self.weChatTransfer }
        )
        let appLocale = ScreenshotAutoBookkeeper.appLocale()
        #expect(outcome == .needsApp(AccountLocalization.string("shortcut.screenshot.local.no_rate", locale: appLocale)))
    }

    @Test("选了本机识别：没登录也能记，不碰 AI；同一张截图再记提示重复；没认出时打开 App 手动记")
    func onDeviceModeRecordsWithoutSignIn() async throws {
        let suite = "screenshot-local-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let guardian = ScreenshotDuplicateGuard(defaults: defaults)
        let dataContainer = try AccountDataContainer.inMemory()
        _ = try insertAccount(.creditCard, template: "creditCard.cmb", name: "招商银行", lastFour: "4412", in: dataContainer.modelContainer)
        let image = imageData()

        let outcome = try await ScreenshotAutoBookkeeper.record(
            image,
            dependencies: ScreenshotAutoBookkeepingDependencies(),
            duplicates: guardian,
            mode: .onDevice,
            habits: habits,
            openContainer: { dataContainer },
            recognizeText: { _ in Self.alipayMeituan }
        )
        guard case let .recorded(message, transactionID, isSingleEntry) = outcome else {
            Issue.record("没有记上：\(outcome)")
            return
        }
        #expect(message.contains("美团"))
        #expect(transactionID != nil)
        #expect(isSingleEntry)

        let again = try await ScreenshotAutoBookkeeper.record(
            image,
            dependencies: ScreenshotAutoBookkeepingDependencies(),
            duplicates: guardian,
            mode: .onDevice,
            habits: habits,
            openContainer: { dataContainer },
            recognizeText: { _ in Self.alipayMeituan }
        )
        guard case let .duplicate(_, duplicateID) = again else {
            Issue.record("没有提示重复：\(again)")
            return
        }
        #expect(duplicateID == transactionID)

        let unrecognized = try await ScreenshotAutoBookkeeper.record(
            imageData(color: .systemRed),
            dependencies: ScreenshotAutoBookkeepingDependencies(),
            duplicates: guardian,
            mode: .onDevice,
            habits: habits,
            openContainer: { dataContainer },
            recognizeText: { _ in [] }
        )
        let appLocale = ScreenshotAutoBookkeeper.appLocale()
        #expect(unrecognized == .needsApp(AccountLocalization.string("shortcut.screenshot.local.unrecognized", locale: appLocale)))
    }

    @Test("识别方式没选过时用 AI 识别，存的值认不出时也用 AI 识别")
    func recognitionModeDefaultsToAI() throws {
        let suite = "screenshot-mode-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(ScreenshotRecognitionMode.current(defaults: defaults) == .ai)
        defaults.set(ScreenshotRecognitionMode.onDevice.rawValue, forKey: ScreenshotRecognitionMode.storageKey)
        #expect(ScreenshotRecognitionMode.current(defaults: defaults) == .onDevice)
        defaults.set("ocr", forKey: ScreenshotRecognitionMode.storageKey)
        #expect(ScreenshotRecognitionMode.current(defaults: defaults) == .ai)
    }

    // MARK: - AI 识别先在本机看一遍

    @Test("支付宝付款成功：商家在金额下面那行的左边；写了付款方式、优惠券的金额不算")
    func parsesAlipayPaidPage() throws {
        let receipt = try #require(ScreenshotReceiptParser.parse(Self.alipayPaid))
        #expect(receipt.amount == Decimal(string: "26.10"))
        #expect(receipt.merchant == "美团")
        #expect(receipt.paymentMethod == "招商银行信用卡 (4412)")
        #expect(ScreenshotReceiptParser.pageDoubt(about: receipt, in: Self.alipayPaid) == nil)
    }

    @Test("页面没读懂的整张交给 AI：提现、退款、两个一样醒目的金额、两遍认的数不一样、没有小数")
    func reportsDoubtsOnThePage() throws {
        func doubt(_ lines: [ScreenshotTextLine]) throws -> ScreenshotLocalDoubt? {
            ScreenshotReceiptParser.pageDoubt(about: try #require(ScreenshotReceiptParser.parse(lines)), in: lines)
        }
        #expect(try doubt(Self.weChatPaid) == nil)
        #expect(try doubt(Self.alipayMeituan) == nil)
        // 转账给人读得懂，只是看不出花在哪
        #expect(try doubt(Self.weChatTransfer) == nil)
        #expect(try doubt(Self.weChatPaid + [line("零钱提现", 0.30, 0.60, 0.20, 0.018)]) == .unsupported)
        #expect(try doubt(Self.weChatPaid + [line("已退款", 0.30, 0.60, 0.20, 0.018)]) == .unsupported)
        #expect(try doubt(Self.alipayPaid + [line("¥18.00", 0.35, 0.60, 0.29, 0.036)]) == .amount)
        func replacingHero(_ change: (inout ScreenshotTextLine) -> Void) -> [ScreenshotTextLine] {
            Self.weChatPaid.map { item in
                var item = item
                if item.text == "¥9.90" { change(&item) }
                return item
            }
        }
        #expect(try doubt(replacingHero { $0.isAmountDisputed = true }) == .amount)
        #expect(try doubt(replacingHero { $0.text = "¥990" }) == .amount)
        #expect(ScreenshotReceiptParser.isOwnTransfer(in: [line("零钱提现", 0.30, 0.20, 0.20, 0.018)]))
        #expect(!ScreenshotReceiptParser.isOwnTransfer(in: Self.alipayTransfer))
    }

    @Test("样样有依据才记：微信付款页记到微信账户、账户标成猜的；认不出是哪个 App 或看不出花在哪就不记")
    func recordsOnlyWhenCertain() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let container = dataContainer.modelContainer
        let wechat = try insertAccount(.virtualAccount, template: "virtualAccount.wechat", name: "微信", in: container)
        let credit = try insertAccount(.creditCard, template: "creditCard.cmb", name: "招商银行", lastFour: "4412", in: container)
        func record(_ lines: [ScreenshotTextLine], _ wallet: ScreenshotWallet?) -> ScreenshotLocalResult {
            ScreenshotLocalBookkeeper.record(
                lines: lines, wallet: wallet, onlyIfCertain: true, habits: habits, container: container,
                locale: locale, calendar: calendar, now: now
            )
        }
        #expect(record([], nil) == .uncertain(.notPaymentPage, known: nil))
        guard case let .uncertain(.account, noAccount?) = record(Self.weChatPaid, nil),
              case let .uncertain(.category, noCategory?) = record(Self.alipayUnknownShop, .alipay),
              case let .uncertain(.category, transfer?) = record(Self.weChatTransfer, .wechat)
        else {
            Issue.record("读懂了页面、只差一项时应带上认准的几项")
            return
        }
        #expect(noAccount.account == nil)
        #expect(noAccount.categoryKey == ExpenseCategory.dining.rawValue)
        #expect(noCategory.account?.accountID == credit)
        #expect(noCategory.account?.isGuessed == false)
        #expect(!noCategory.isToPerson)
        #expect(noCategory.amount == Decimal(string: "26.10"))
        #expect(noCategory.type == .expense)
        #expect(noCategory.categoryKey == nil)
        #expect(noCategory.merchant == "云帆商贸")
        #expect(transfer.account?.accountID == wechat)
        #expect(transfer.account?.isGuessed == true)
        #expect(transfer.categoryKey == nil)
        #expect(transfer.isToPerson)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<AccountTransaction>()) == 0)

        guard case let .recorded(change, _, _) = record(Self.weChatPaid, .wechat) else {
            Issue.record("微信付款页应直接记上")
            return
        }
        let transaction = try #require(try ModelContext(container).transaction(id: change.transactionID))
        #expect(transaction.accountID == wechat)
        #expect(transaction.categoryRawValue == ExpenseCategory.dining.rawValue)
        #expect(transaction.amount == Decimal(string: "9.90"))
        #expect(change.inferredFields == [.account])

        // 只写了平台名：按平台最常花在哪记，标成猜的，不交给 AI
        guard case let .recorded(platform, _, _) = record(Self.alipayPaid, .alipay) else {
            Issue.record("支付宝美团付款页应直接记上")
            return
        }
        let meituan = try #require(try ModelContext(container).transaction(id: platform.transactionID))
        #expect(meituan.accountID == credit)
        #expect(meituan.categoryRawValue == ExpenseCategory.dining.rawValue)
        #expect(platform.inferredFields == [.category])

        // 页面分类写着「日用百货」、关键词又对不上：太笼统，交给 AI 定分类；不能问 AI 时按它记，标成猜的
        let vague = ScreenshotLocalBookkeeper.record(
            lines: Self.alipaySnack, onlyIfCertain: true, habits: habits, container: container,
            locale: locale, calendar: calendar, now: now
        )
        guard case let .uncertain(.category, snack?) = vague else {
            Issue.record("只写着「日用百货」的应交给 AI 定分类")
            return
        }
        #expect(snack.account?.accountID == credit)
        #expect(snack.amount == 5)
        #expect(snack.categoryKey == nil)
        guard case let .recorded(guessed, _, _) = ScreenshotLocalBookkeeper.record(
            lines: Self.alipaySnack, habits: habits, container: container, locale: locale, calendar: calendar, now: now
        ) else {
            Issue.record("不问 AI 时应照样记上")
            return
        }
        let snackEntry = try #require(try ModelContext(container).transaction(id: guessed.transactionID))
        #expect(snackEntry.categoryRawValue == ExpenseCategory.dailyNecessities.rawValue)
        #expect(guessed.inferredFields == [.category])

        // 账本里没有这张卡、又看不出花在哪：账户定成「不关联账户」，AI 只补分类，记完再问要不要添加
        let otherData = try AccountDataContainer.inMemory()
        _ = try insertAccount(.virtualAccount, template: "virtualAccount.wechat", name: "微信", in: otherData.modelContainer)
        guard case let .uncertain(.category, missing?) = ScreenshotLocalBookkeeper.record(
            lines: Self.alipayUnknownShop, wallet: .alipay, onlyIfCertain: true, habits: habits,
            container: otherData.modelContainer, locale: locale, calendar: calendar, now: now
        ) else {
            Issue.record("没有这张卡时不该拿账户去问 AI")
            return
        }
        #expect(missing.account?.accountID == Account.unlinkedID)
        #expect(missing.account?.isGuessed == true)
        #expect(missing.paymentMethod != nil)
        #expect(missing.account?.pending?.newAccount?.templateIDs == ["creditCard.cmb"])
    }

    @Test("转账给「面馆」：有微信账户的在手机上直接记成餐饮；没有的先不关联账户、问要不要添加，都不交给 AI")
    func recordsTransferToShopOnDevice() throws {
        for lines in [Self.weChatTransferReceived, Self.weChatTransferPending] {
            for hasWeChat in [true, false] {
                let dataContainer = try AccountDataContainer.inMemory()
                let container = dataContainer.modelContainer
                _ = try insertAccount(.cash, template: nil, name: "现金", in: container)
                let wechat = hasWeChat
                    ? try insertAccount(.virtualAccount, template: "virtualAccount.wechat", name: "微信", in: container)
                    : nil
                let result = ScreenshotLocalBookkeeper.record(
                    lines: lines, wallet: .wechat, onlyIfCertain: true, habits: habits, container: container,
                    locale: locale, calendar: calendar, now: now
                )
                guard case let .recorded(change, _, pending) = result else {
                    Issue.record("应在手机上直接记上：\(result)")
                    continue
                }
                let transaction = try #require(try ModelContext(container).transaction(id: change.transactionID))
                #expect(transaction.accountID == (wechat ?? Account.unlinkedID))
                #expect(transaction.categoryRawValue == ExpenseCategory.dining.rawValue)
                #expect(pending?.newAccount?.templateIDs == (hasWeChat ? nil : ["virtualAccount.wechat"]))
            }
        }
    }

    @Test("付款方式记到了现金，后来才新建微信、招行卡：以后记到新建的账户；账户先有的仍照习惯记到现金")
    func followsAccountCreatedAfterHabit() throws {
        for isAccountNewer in [true, false] {
            let dataContainer = try AccountDataContainer.inMemory()
            let container = dataContainer.modelContainer
            let createdAt = now.addingTimeInterval(isAccountNewer ? 60 : -60)
            let cash = try insertAccount(.cash, template: nil, name: "现金", in: container)
            let wechat = try insertAccount(
                .virtualAccount, template: "virtualAccount.wechat", name: "微信", createdAt: createdAt, in: container
            )
            let credit = try insertAccount(
                .creditCard, template: "creditCard.cmb", name: "招商银行", lastFour: "4412", createdAt: createdAt, in: container
            )
            for method in ["微信", "招商银行信用卡(4412)"] {
                habits.learnAskedPaymentMethod(method, accountID: cash, transactionID: UUID(), at: now)
            }
            // 微信付款页没写付款方式，照旧标成猜的
            let pages: [(lines: [ScreenshotTextLine], wallet: ScreenshotWallet, account: UUID, isGuess: Bool)] = [
                (Self.weChatPaid, .wechat, wechat, true), (Self.alipayMeituan, .alipay, credit, false)
            ]
            for page in pages {
                let result = ScreenshotLocalBookkeeper.record(
                    lines: page.lines, wallet: page.wallet, habits: habits, container: container,
                    locale: locale, calendar: calendar, now: now
                )
                guard case let .recorded(change, _, pending) = result else {
                    Issue.record("没有记上：\(result)")
                    continue
                }
                let transaction = try #require(try ModelContext(container).transaction(id: change.transactionID))
                #expect(transaction.accountID == (isAccountNewer ? page.account : cash))
                #expect(change.inferredFields.contains(.account) == (isAccountNewer && page.isGuess))
                #expect(pending == nil)
            }
        }
    }

    @Test("看颜色认钱包：微信绿的字、支付宝蓝的底；别家的绿色和没有颜色的不认")
    func detectsWalletByColor() async {
        func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> UIColor {
            UIColor(red: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
        }
        let status = [line("支付成功", 0.40, 0.077, 0.22, 0.022)]
        func detect(_ text: UIColor, on background: UIColor) async -> ScreenshotWallet? {
            await ScreenshotWalletDetector.detect(paidPage(text: text, background: background), lines: status)
        }
        #expect(await detect(color(7, 193, 96), on: .white) == .wechat)
        #expect(await detect(color(7, 193, 96), on: color(35, 35, 35)) == .wechat)
        #expect(await detect(.white, on: color(22, 119, 255)) == .alipay)
        // 系统绿的成功页是别的 App；支付宝的蓝色只当字、不当底时也不算
        #expect(await detect(color(52, 199, 89), on: .white) == nil)
        #expect(await detect(color(22, 119, 255), on: .white) == nil)
        #expect(await detect(.black, on: .white) == nil)
        #expect(await ScreenshotWalletDetector.detect(paidPage(text: color(7, 193, 96), background: .white), lines: []) == nil)
    }

    @Test("微信转账页：「某某已收款」看正上方的绿色标志，还没收款的看只有微信才写的字")
    func detectsWeChatTransferPage() async {
        func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> UIColor {
            UIColor(red: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
        }
        func detect(_ icon: UIColor, _ lines: [ScreenshotTextLine], on background: UIColor = .white) async -> ScreenshotWallet? {
            await ScreenshotWalletDetector.detect(transferPage(icon: icon, background: background), lines: lines)
        }
        let green = color(7, 193, 96)
        let waiting = color(16, 174, 255)
        #expect(await detect(green, Self.weChatTransferReceived) == .wechat)
        #expect(await detect(green, Self.weChatTransferReceived, on: color(25, 25, 25)) == .wechat)
        #expect(await detect(waiting, Self.weChatTransferPending) == .wechat)
        // 别的 App 的绿色、蓝色标志不算
        #expect(await detect(color(52, 199, 89), Self.weChatTransferReceived) == nil)
        #expect(await detect(color(22, 119, 255), Self.weChatTransferReceived) == nil)
        #expect(await detect(green, [line("交易成功", 0.40, 0.251, 0.20, 0.017)]) == nil)
    }

    /// 微信转账页的上半部分：状态那行字正上方画一个圆形标志。
    private func transferPage(icon: UIColor, background: UIColor) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 400, height: 869)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            background.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            icon.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 177, y: 137, width: 46, height: 46))
        }
    }

    /// 付款成功页的顶部：在「支付成功」的位置画几道竖条当作笔画。
    private func paidPage(text: UIColor, background: UIColor) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 400, height: 860)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            background.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            text.setFill()
            for index in 0..<8 { context.fill(CGRect(x: 160 + index * 11, y: 68, width: 4, height: 16)) }
        }
    }

    @Test("选了 AI 识别：本机有把握的直接记，没登录也行；拿不准的照旧走 AI，不碰账本")
    func aiModeRecordsLocallyWhenCertain() async throws {
        let suite = "screenshot-local-first-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let guardian = ScreenshotDuplicateGuard(defaults: defaults)
        let dataContainer = try AccountDataContainer.inMemory()
        _ = try insertAccount(.creditCard, template: "creditCard.cmb", name: "招商银行", lastFour: "4412", in: dataContainer.modelContainer)
        func record(_ image: Data, _ lines: [ScreenshotTextLine]) async throws -> ScreenshotAutoBookkeepingOutcome {
            try await ScreenshotAutoBookkeeper.record(
                image,
                dependencies: ScreenshotAutoBookkeepingDependencies(),
                duplicates: guardian,
                mode: .ai,
                habits: habits,
                openContainer: { dataContainer },
                recognizeText: { _ in lines }
            )
        }
        let image = imageData()
        guard case let .recorded(message, transactionID, _) = try await record(image, Self.alipayMeituan) else {
            Issue.record("有把握的应直接记上")
            return
        }
        #expect(message.contains("美团"))
        guard case let .duplicate(_, duplicateID) = try await record(image, Self.alipayMeituan) else {
            Issue.record("同一张截图应提示重复")
            return
        }
        #expect(duplicateID == transactionID)

        // 拿不准的走到 AI 那一步；没登记登录状态，改为打开 App
        #expect(try await record(imageData(color: .systemRed), Self.weChatTransfer) == .needsApp(nil))
        #expect(try ModelContext(dataContainer.modelContainer).fetchCount(FetchDescriptor<AccountTransaction>()) == 1)
    }

    @Test("AI 改不了认准的几项：金额、收支、账户用本机的，分类用 AI 的；多记的、转账都不要")
    func knownFieldsOverrideAI() throws {
        let account = UUID()
        let known = ScreenshotKnownFields(
            amount: try #require(Decimal(string: "26.10")), type: .expense, account: .init(accountID: account),
            categoryKey: nil, merchant: "美团", paymentMethod: "招商银行信用卡(4412)", date: nil
        )
        func input(_ amount: String, _ type: VoiceEntryType, _ category: String) -> VoiceCreateTransactionInput {
            VoiceCreateTransactionInput(
                type: type, amount: amount, accountId: UUID().uuidString, categoryId: category, date: "2026-12-29",
                note: "外卖", inferredFields: [.account, .category]
            )
        }
        let calls: [VoiceToolCall] = [
            .createTransaction(id: "a", input: input("10", .expense, "shopping")),
            .createTransaction(id: "b", input: input("26.10", .expense, "dining"))
        ]
        let result = known.reconciled(calls, isRecorded: false)
        guard result.count == 1, case let .createTransaction(id, fixed) = result[0] else {
            Issue.record("应只剩一笔")
            return
        }
        #expect(id == "b")
        #expect(Decimal(string: fixed.amount) == known.amount)
        #expect(fixed.accountId == account.uuidString)
        #expect(fixed.categoryId == "dining")
        #expect(fixed.note == "美团")
        #expect(fixed.date == "2026-12-29")
        #expect(fixed.inferredFields == [.category])
        #expect(known.reconciled(calls, isRecorded: true).isEmpty)
        #expect(known.reconciled([], isRecorded: false).isEmpty)

        // AI 看反了方向：方向用本机的，它挑的收入分类对不上，归「其他」并标成猜的
        let reversed = known.applied(to: input("2610", .income, "salary"))
        #expect(reversed.type == .expense)
        #expect(Decimal(string: reversed.amount) == known.amount)
        #expect(reversed.categoryId == BookkeepingCategoryKey.other)
        #expect(reversed.inferredFields == [.category])
    }

    @Test("「微信 → 现金」照着记的一笔改成微信：那条马上作废，别的店不再进现金；小票上看得到照的是哪条")
    func editingEntryVoidsWalletHabit() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let container = dataContainer.modelContainer
        let cash = try insertAccount(.cash, template: nil, name: "现金", in: container)
        let wechat = try insertAccount(.virtualAccount, template: "virtualAccount.wechat", name: "微信", in: container)
        habits.learnAskedPaymentMethod("微信", accountID: cash, transactionID: UUID(), at: now)

        let old = try recordedEntry(Self.weChatPaid, .wechat, in: container)
        #expect(old.accountID == cash)
        #expect(habits.appliedHabits(of: old).map(\.name) == ["微信"])
        var new = old
        new.accountID = wechat
        #expect(habits.learnEdit(from: old, to: new) == .accountDropped(name: "微信", accountID: cash))
        #expect(habits.appliedHabits(of: new).isEmpty)
        #expect(try recordedEntry(Self.weChatTransferReceived, .wechat, in: container).accountID == wechat)
    }

    @Test("记在微信账户上的改成招行卡：是这家店的（微信里绑的卡），连着两次才记住，不是「微信 → 招行」")
    func learnsBoundCardForMerchant() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let container = dataContainer.modelContainer
        let wechat = try insertAccount(.virtualAccount, template: "virtualAccount.wechat", name: "微信", in: container)
        let credit = try insertAccount(.creditCard, template: "creditCard.cmb", name: "招商银行", lastFour: "4412", in: container)
        for _ in 0..<2 {
            let old = try recordedEntry(Self.weChatPaid, .wechat, in: container)
            #expect(old.accountID == wechat)
            var new = old
            new.accountID = credit
            habits.learnEdit(from: old, to: new)
        }
        #expect(try recordedEntry(Self.weChatPaid, .wechat, in: container).accountID == credit)
        #expect(try recordedEntry(Self.weChatTransferReceived, .wechat, in: container).accountID == wechat)
    }

    @Test("默认账户是现金、又认不出是哪个 App：先问 AI；不问 AI 时先不关联账户，不进现金")
    func neverFallsBackToCash() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let container = dataContainer.modelContainer
        let cash = try insertAccount(.cash, template: nil, name: "现金", in: container)
        guard case .uncertain(.account, _) = ScreenshotLocalBookkeeper.record(
            lines: Self.weChatPaid, onlyIfCertain: true, habits: habits, container: container, locale: locale,
            calendar: calendar, now: now
        ) else {
            Issue.record("只有现金账户、认不出 App 时应先问 AI")
            return
        }
        let entry = try recordedEntry(Self.weChatPaid, nil, in: container)
        #expect(entry.accountID == Account.unlinkedID)
        #expect(entry.accountID != cash)
    }

    @Test("转给个人的改一次分类不算，连着两次才照着记；自建分类的名字写在店名里的归它，比关键词优先")
    func personAndCustomCategories() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let container = dataContainer.modelContainer
        _ = try insertAccount(.virtualAccount, template: "virtualAccount.wechat", name: "微信", in: container)
        for round in 0..<3 {
            let old = try recordedEntry(Self.weChatTransfer, .wechat, in: container)
            let expected = round < 2 ? ExpenseCategory.socialGifts : .dining
            #expect(old.categoryKey == expected.rawValue)
            var new = old
            new.categoryKey = ExpenseCategory.dining.rawValue
            if round < 2 { habits.learnEdit(from: old, to: new) }
        }

        func item(_ key: String, _ name: String, isDeleted: Bool = false) -> BookkeepingCategoryItem {
            BookkeepingCategoryItem(
                direction: .expense, key: key, customName: name, symbolName: "tag", sortIndex: 99, isDeleted: isDeleted
            )
        }
        let catalog = BookkeepingCategoryCatalog(items: [
            item("custom.a", "面馆"), item("custom.b", "巷口面馆"), item("custom.c", "巷口面馆已", isDeleted: true),
            item("custom.d", "Pet")
        ])
        let receipt = try #require(ScreenshotReceiptParser.parse(Self.weChatTransferReceived))
        let choice = ScreenshotLocalBookkeeper.categoryKey(for: receipt, direction: .expense, catalog: catalog, habits: habits)
        #expect(choice == .init(key: "custom.b"))
        #expect(!ScreenshotLocalBookkeeper.isToPerson(receipt, catalog: .presets))
        func custom(_ text: String) -> String? {
            ScreenshotLocalBookkeeper.customCategoryKey(in: [text], direction: .expense, catalog: catalog)
        }
        #expect(custom("My PET shop") == "custom.d")
        #expect(custom("Petrol 95") == nil)
    }

    @Test("AI 记的几笔：用户定过的账户、分类盖过 AI 的；没有依据的现金不用，账本里没有的钱包先不关联账户再问")
    func adjustsEntriesFromAI() throws {
        let dataContainer = try AccountDataContainer.inMemory()
        let container = dataContainer.modelContainer
        let cash = try insertAccount(.cash, template: nil, name: "现金", in: container)
        func input(_ method: String?, _ account: UUID, payPage: String? = nil) -> VoiceCreateTransactionInput {
            var input = VoiceCreateTransactionInput(
                type: .expense, amount: "2", accountId: account.uuidString, categoryId: "dining", date: "2026-12-20",
                note: "巷口面馆", inferredFields: [.account, .category]
            )
            input.paymentMethod = method
            input.payPage = payPage
            return input
        }
        func adjust(
            _ inputs: [VoiceCreateTransactionInput], in container: ModelContainer
        ) -> (inputs: [VoiceCreateTransactionInput], adjustment: ScreenshotAIAdjustment) {
            let calls = inputs.enumerated().map { VoiceToolCall.createTransaction(id: "\($0.offset)", input: $0.element) }
            let adjustment = ScreenshotAIEntryRules.adjust(
                calls, known: nil, wallet: nil, container: container, locale: locale, habits: habits
            )
            let adjusted = adjustment.calls.compactMap { call -> VoiceCreateTransactionInput? in
                guard case let .createTransaction(_, input) = call else { return nil }
                return input
            }
            return (adjusted, adjustment)
        }

        // 只认出是微信、写着「零钱」、写着没有的卡，都先不关联账户
        for (method, template) in [
            ("微信", "virtualAccount.wechat"), ("零钱", "virtualAccount.wechat"), ("招商银行信用卡(4412)", "creditCard.cmb")
        ] {
            let result = adjust([input(method, cash)], in: container)
            #expect(result.inputs.first?.accountId == Account.unlinkedID.uuidString)
            #expect(result.inputs.first?.inferredFields == [.category, .account])
            #expect(result.adjustment.pendings.first?.newAccount?.templateIDs == [template])
        }
        // 没写、认不出是什么的也不进现金；一次记几笔的一样
        let unknown = adjust([input(nil, cash), input("天额", cash)], in: container)
        #expect(unknown.inputs.allSatisfy { $0.accountId == Account.unlinkedID.uuidString })
        let pendings: [ScreenshotPendingAccount] = [.unknown(method: nil), .unknown(method: "天额")]
        #expect(unknown.adjustment.pendings == pendings)

        // 用户在弹窗里定过的照着记，不再问；改过的分类也盖过 AI 的
        habits.learnAskedPaymentMethod("微信", accountID: cash, transactionID: UUID(), at: now)
        habits.learnCategory(
            of: BookkeepingHabitEntry(
                transactionID: UUID(), note: "巷口面馆", isIncome: false, categoryKey: "shopping", accountID: cash
            ),
            source: .edited, at: now
        )
        let remembered = adjust([input("微信", cash)], in: container)
        #expect(remembered.inputs.first?.accountId == cash.uuidString)
        #expect(remembered.inputs.first?.categoryId == "shopping")
        #expect(remembered.inputs.first?.inferredFields.isEmpty == true)
        #expect(remembered.adjustment.pendings.isEmpty)
        let trace = try #require(remembered.adjustment.traces["0"])
        #expect(trace.method == "微信")
        #expect(trace.account?.value == cash)
        #expect(trace.category?.value == "shopping")

        // 账本里有微信：AI 认出是微信的页面就记到微信，不听它给的现金
        let otherData = try AccountDataContainer.inMemory()
        let otherCash = try insertAccount(.cash, template: nil, name: "现金", in: otherData.modelContainer)
        let wechat = try insertAccount(.virtualAccount, template: "virtualAccount.wechat", name: "微信", in: otherData.modelContainer)
        for page in [input(nil, otherCash, payPage: "wechat"), input("零钱", otherCash), input(nil, wechat)] {
            #expect(adjust([page], in: otherData.modelContainer).inputs.first?.accountId == wechat.uuidString)
        }
    }

    /// 在手机上记一张，返回这笔现在的样子。
    private func recordedEntry(
        _ lines: [ScreenshotTextLine],
        _ wallet: ScreenshotWallet?,
        in container: ModelContainer
    ) throws -> BookkeepingHabitEntry {
        let result = ScreenshotLocalBookkeeper.record(
            lines: lines, wallet: wallet, habits: habits, container: container, locale: locale, calendar: calendar, now: now
        )
        guard case let .recorded(change, _, _) = result else {
            Issue.record("没有记上：\(result)")
            throw CancellationError()
        }
        let found = try ModelContext(container).transaction(id: change.transactionID)
        let transaction = try #require(found)
        let entry = BookkeepingHabitEntry(transaction: transaction)
        return try #require(entry)
    }

    // MARK: - 夹具

    private func line(_ text: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double) -> ScreenshotTextLine {
        ScreenshotTextLine(text: text, minX: x, minY: y, width: width, height: height)
    }

    private static func ocr(_ text: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double) -> ScreenshotTextLine {
        ScreenshotTextLine(text: text, minX: x, minY: y, width: width, height: height)
    }

    private func insertAccount(
        _ type: AccountType,
        template: String?,
        name: String,
        lastFour: String? = nil,
        currencyCode: String = "CNY",
        createdAt: Date? = nil,
        in container: ModelContainer
    ) throws -> UUID {
        let account = Account(
            id: UUID(), typeRawValue: type.rawValue, templateID: template, name: name,
            note: nil, lastFourDigits: lastFour, balance: 1000, currencyCode: currencyCode,
            createdAt: createdAt ?? now, updatedAt: now
        )
        let context = ModelContext(container)
        context.insert(account)
        try context.save()
        return account.id
    }

    /// 能解码的纯色图，只用来算指纹；文字由 `recognizeText` 注入。
    private func imageData(color: UIColor = .systemBlue) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 40, height: 80)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// 微信付款成功：页面上没有「微信」两个字，也没写付款方式（921×2000）。
    static let weChatPaid: [ScreenshotTextLine] = [
        ocr("14:454", 0.11, 0.025, 0.16, 0.019),
        ocr("• 支付成功", 0.39, 0.077, 0.22, 0.022),
        ocr("luckin coffee", 0.38, 0.176, 0.23, 0.016),
        ocr("¥9.90", 0.35, 0.216, 0.29, 0.047),
        ocr("心摇一摇，有优惠", 0.32, 0.344, 0.39, 0.038),
        ocr("返回商家", 0.42, 0.829, 0.16, 0.020)
    ]

    /// 支付宝付款成功，下面是优惠券和积分（921×2000，位置照截图量的）。
    static let alipayPaid: [ScreenshotTextLine] = [
        ocr("14:32", 0.137, 0.018, 0.107, 0.017),
        ocr("支付成功", 0.446, 0.076, 0.161, 0.019),
        ocr("完成", 0.897, 0.066, 0.068, 0.016),
        ocr("¥26.10", 0.341, 0.124, 0.313, 0.040),
        ocr("美团", 0.055, 0.199, 0.061, 0.015),
        ocr("¥ 26.10", 0.830, 0.200, 0.115, 0.013),
        ocr("付款方式", 0.055, 0.225, 0.125, 0.015),
        ocr("招商银行信用卡 (4412) >", 0.592, 0.224, 0.355, 0.017),
        ocr("加入粉丝群得5张共63.00元优惠券", 0.063, 0.258, 0.404, 0.014),
        ocr("10元", 0.254, 0.287, 0.082, 0.016),
        ocr("外卖大额神券10元...", 0.351, 0.286, 0.336, 0.017),
        ocr("+15", 0.254, 0.388, 0.075, 0.016),
        ocr("支付宝积分", 0.346, 0.387, 0.184, 0.017),
        ocr("完成", 0.461, 0.928, 0.076, 0.017)
    ]

    /// 同一页，换成看不出卖什么的商家。
    static let alipayUnknownShop: [ScreenshotTextLine] = alipayPaid.map { item in
        var item = item
        if item.text == "美团" { item.text = "云帆商贸" }
        return item
    }

    /// 支付宝账单详情：自动售货机买的零食，页面分类写着「日用百货」。
    static let alipaySnack: [ScreenshotTextLine] = [
        ocr("账单详情", 0.417, 0.079, 0.164, 0.0190),
        ocr("高边", 0.461, 0.205, 0.075, 0.0170),
        ocr("-5.00", 0.405, 0.242, 0.190, 0.0330),
        ocr("自动扣款成功", 0.390, 0.290, 0.219, 0.0165),
        ocr("支付时间", 0.063, 0.397, 0.139, 0.0160),
        ocr("2026-12-29 09:36:31", 0.308, 0.397, 0.340, 0.0160),
        ocr("付款方式", 0.063, 0.435, 0.139, 0.0160),
        ocr("招商银行信用卡(4412)", 0.308, 0.435, 0.360, 0.0160),
        ocr("商品说明", 0.063, 0.474, 0.139, 0.0160),
        ocr("牛海哥鲍烧八爪鱼24g x 2", 0.308, 0.474, 0.392, 0.0160),
        ocr("账单分类", 0.063, 0.685, 0.139, 0.0160),
        ocr("日用百货", 0.761, 0.685, 0.139, 0.0160)
    ]

    /// 微信转账、对方还没收款（921×2000）。
    static let weChatTransfer: [ScreenshotTextLine] = [
        ocr("19:394", 0.113, 0.026, 0.155, 0.0177),
        ocr("：！！！5GA", 0.700, 0.025, 0.130, 0.0193),
        ocr("• 支付成功", 0.400, 0.076, 0.212, 0.0202),
        ocr("待唐加红确认收款", 0.347, 0.200, 0.309, 0.0190),
        ocr("¥0.01", 0.365, 0.245, 0.264, 0.0463),
        ocr("完成", 0.461, 0.831, 0.082, 0.0176)
    ]

    /// 微信转账详情、对方已经收款（1280×2781）；店名和时间换过。
    static let weChatTransferReceived: [ScreenshotTextLine] = [
        ocr("19:57 4", 0.114, 0.026, 0.152, 0.018),
        ocr("巷口面馆已收款", 0.388, 0.251, 0.221, 0.017),
        ocr("¥2.00", 0.355, 0.295, 0.283, 0.046),
        ocr("转账时间", 0.069, 0.398, 0.133, 0.018),
        ocr("收款时间", 0.072, 0.424, 0.129, 0.018),
        ocr("2026年12月20日 19:56:05", 0.530, 0.400, 0.397, 0.016),
        ocr("2026年12月20日 19:56:24", 0.527, 0.426, 0.401, 0.016),
        ocr("账单详情", 0.432, 0.914, 0.133, 0.016)
    ]

    /// 微信转账详情、对方还没收款（1280×2781）；店名和时间换过。
    static let weChatTransferPending: [ScreenshotTextLine] = [
        ocr("20:09イ", 0.107, 0.026, 0.161, 0.018),
        ocr("待巷口面馆收款", 0.388, 0.251, 0.221, 0.017),
        ocr("¥1.00", 0.362, 0.296, 0.269, 0.045),
        ocr("1天内对方未收款，将退还给你。提醒对方收款", 0.177, 0.360, 0.640, 0.020),
        ocr("转账时间", 0.069, 0.429, 0.133, 0.018),
        ocr("2026年12月20日 20:08:59", 0.524, 0.430, 0.404, 0.016),
        ocr("账单详情", 0.432, 0.914, 0.133, 0.017)
    ]

    /// 支付宝转账成功，下面是优惠券和外卖广告（921×2000）。
    static let alipayTransfer: [ScreenshotTextLine] = [
        ocr("19:39イ", 0.110, 0.026, 0.158, 0.0178),
        ocr("：！！！5GA", 0.697, 0.024, 0.133, 0.0197),
        ocr("回首页", 0.864, 0.065, 0.104, 0.0176),
        ocr("• 转账成功", 0.388, 0.075, 0.224, 0.0220),
        ocr("¥0.01", 0.369, 0.123, 0.250, 0.0460),
        ocr("收款方", 0.054, 0.198, 0.098, 0.0176),
        ocr("交易方式", 0.054, 0.224, 0.132, 0.0177),
        ocr("支付有礼", 0.060, 0.269, 0.155, 0.0207),
        ocr("hh（**红）", 0.817, 0.199, 0.129, 0.0162),
        ocr("余额宝（转出资金付款）", 0.628, 0.224, 0.322, 0.0177),
        ocr("维达超韧抽纸优惠券", 0.278, 0.328, 0.338, 0.0190),
        ocr("满10元可用，6.9元带走3包", 0.278, 0.351, 0.366, 0.0206),
        ocr("10元", 0.776, 0.322, 0.091, 0.0191),
        ocr("免费领", 0.773, 0.354, 0.101, 0.0176),
        ocr("最高领20元红包", 0.151, 0.452, 0.697, 0.0465),
        ocr("淘宝", 0.325, 0.506, 0.076, 0.0177),
        ocr("闪购", 0.319, 0.525, 0.079, 0.0177),
        ocr("外卖餐补", 0.442, 0.514, 0.164, 0.0192),
        ocr("广告く", 0.868, 0.449, 0.063, 0.0105),
        ocr("CaCala®", 0.246, 0.593, 0.088, 0.0175),
        ocr("摇动或点击查看详情", 0.379, 0.636, 0.306, 0.0220),
        ocr("淘宝", 0.082, 0.693, 0.069, 0.0162),
        ocr("闪购", 0.079, 0.709, 0.073, 0.0147),
        ocr("淘宝闪购", 0.192, 0.694, 0.149, 0.0182),
        ocr("闪购搜【外卖餐补】领外卖券", 0.192, 0.719, 0.416, 0.0160),
        ocr("去领取", 0.804, 0.706, 0.107, 0.0176),
        ocr("完成", 0.461, 0.927, 0.082, 0.0189)
    ]

    /// 支付宝账单详情：美团外卖，招行信用卡付款（1320×1756）。
    static let alipayMeituan: [ScreenshotTextLine] = [
        ocr("19:384", 0.112, 0.045, 0.153, 0.0251),
        ocr("：！！！ 5GA 47", 0.696, 0.037, 0.225, 0.0362),
        ocr("账单详情", 0.408, 0.123, 0.173, 0.0448),
        ocr("全部账单", 0.808, 0.130, 0.144, 0.0293),
        ocr("美团", 0.456, 0.248, 0.087, 0.0337),
        ocr("美团", 0.464, 0.336, 0.072, 0.0276),
        ocr("-14.90", 0.369, 0.389, 0.250, 0.0697),
        ocr("交易成功", 0.427, 0.472, 0.147, 0.0288),
        ocr("支付时间", 0.062, 0.559, 0.135, 0.0250),
        ocr("付款方式", 0.062, 0.622, 0.137, 0.0266),
        ocr("商品说明", 0.062, 0.683, 0.137, 0.0294),
        ocr("支付奖励", 0.062, 0.785, 0.139, 0.0308),
        ocr("收款方全称", 0.062, 0.862, 0.174, 0.0295),
        ocr("2026-12-20 18:36:27", 0.309, 0.560, 0.339, 0.0236),
        ocr("招商银行信用卡（4412）>", 0.309, 0.622, 0.366, 0.0264),
        ocr("必胜汉堡-美团App-26122011200700001", 0.307, 0.684, 0.625, 0.0309),
        ocr("301774800671948", 0.308, 0.725, 0.288, 0.0264),
        ocr("v 立即领取10积分", 0.313, 0.792, 0.289, 0.0291),
        ocr("北京三快在线科技有限公司", 0.308, 0.863, 0.408, 0.0279),
        ocr("更多～", 0.449, 0.920, 0.106, 0.0247)
    ]
}
