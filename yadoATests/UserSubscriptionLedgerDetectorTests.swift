import Foundation
import Testing
@testable import yadoA

/// 从账本里找疑似订阅：分堆、找周期、看金额、看还在不在扣，以及「不是」的记录、扣费渠道的猜测和「新」字。
@Suite("账本里找订阅")
@MainActor
struct UserSubscriptionLedgerDetectorTests {
    /// 测试里记账用的账户。
    private static let accountID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    /// 一笔支出。
    private static func expense(
        _ day: Int,
        _ amount: Decimal,
        _ note: String = "Netflix",
        category: String? = ExpenseCategory.entertainment.rawValue,
        foreign: ForeignAmount? = nil
    ) -> UserSubscriptionLedgerExpense {
        UserSubscriptionLedgerExpense(
            day: day,
            amount: amount,
            foreign: foreign,
            note: note,
            accountID: accountID,
            categoryKey: category
        )
    }

    /// 只给支出和今天，其余用空值。
    private static func detect(
        _ expenses: [UserSubscriptionLedgerExpense],
        today: Int,
        existingNames: [String] = [],
        dismissedKeys: Set<String> = []
    ) -> [UserSubscriptionLedgerCandidate] {
        UserSubscriptionLedgerDetector.candidates(
            expenses: expenses,
            existingNames: existingNames,
            dismissedKeys: dismissedKeys,
            today: today
        )
    }

    // MARK: - 归组

    @Test("识别算法可以放到后台线程跑，结果和主线程一样")
    func detectorRunsOffMainActor() async {
        let expenses = [
            Self.expense(20260915, 68, "Netflix"),
            Self.expense(20261015, 68, "netflix会员"),
            Self.expense(20261116, 68, "Netflix"),
            Self.expense(20261215, 68, "Netflix 12月"),
        ]
        let expected = Self.detect(expenses, today: 20261218)
        let background = await Task.detached(priority: .utility) {
            UserSubscriptionLedgerDetector.candidates(
                expenses: expenses,
                existingNames: [],
                dismissedKeys: [],
                today: 20261218
            )
        }.value
        #expect(background == expected)
        #expect(!background.isEmpty)
    }

    @Test("备注去掉大小写、全角、日期写法和「会员」这类词后归成一堆")
    func normalizedKey() {
        #expect(UserSubscriptionLedgerDetector.normalizedKey("Netflix 会员") == "netflix")
        #expect(UserSubscriptionLedgerDetector.normalizedKey("ＮＥＴＦＬＩＸ") == "netflix")
        #expect(UserSubscriptionLedgerDetector.normalizedKey("Netflix 12月") == "netflix")
        #expect(UserSubscriptionLedgerDetector.normalizedKey("爱奇艺VIP会员 12月份") == "爱奇艺")
        #expect(UserSubscriptionLedgerDetector.normalizedKey("連續包月 Spotify") == "spotify")
        #expect(UserSubscriptionLedgerDetector.normalizedKey("会员") == "")
    }

    // MARK: - 按月

    @Test("按月扣、金额一样、最近还在扣：认出来，下次扣费按常见的那天往后推")
    func monthly() throws {
        let found = Self.detect([
            Self.expense(20260915, 68, "Netflix"),
            Self.expense(20261015, 68, "netflix会员"),
            Self.expense(20261116, 68, "Netflix"),
            Self.expense(20261215, 68, "Netflix 12月"),
        ], today: 20261218)
        let candidate = try #require(found.first)
        #expect(found.count == 1)
        #expect(candidate.key == "netflix")
        #expect(candidate.name == "Netflix")
        #expect(candidate.frequency == .monthly)
        #expect(candidate.amount == 68)
        #expect(candidate.occurrenceCount == 4)
        #expect(candidate.lastChargeDay == 20261215)
        #expect(candidate.nextChargeDay == 20270115)
        #expect(candidate.previousAmount == nil)
        #expect(candidate.accountID == Self.accountID)
    }

    @Test("涨过一次价：按新价，记下原来的价格和从哪笔开始")
    func priceChange() throws {
        let found = Self.detect([
            Self.expense(20260703, 15, "网易云音乐"),
            Self.expense(20260803, 15, "网易云音乐"),
            Self.expense(20260903, 15, "网易云音乐"),
            Self.expense(20261003, 18, "网易云音乐"),
            Self.expense(20261103, 18, "网易云音乐"),
            Self.expense(20261203, 18, "网易云音乐"),
        ], today: 20261210)
        let candidate = try #require(found.first)
        #expect(candidate.amount == 18)
        #expect(candidate.previousAmount == 15)
        #expect(candidate.priceChangedDay == 20261003)
        #expect(candidate.occurrenceCount == 6)
        #expect(candidate.nextChargeDay == 20270103)
    }

    @Test("漏记一期还算规律，漏记两次就只看后面那段")
    func skippedPeriod() throws {
        let oneGap = Self.detect([
            Self.expense(20260615, 30),
            Self.expense(20260715, 30),
            Self.expense(20260915, 30),
            Self.expense(20261015, 30),
            Self.expense(20261115, 30),
        ], today: 20261120)
        #expect(try #require(oneGap.first).occurrenceCount == 5)

        let twoGaps = Self.detect([
            Self.expense(20260315, 30),
            Self.expense(20260515, 30),
            Self.expense(20260715, 30),
            Self.expense(20260815, 30),
            Self.expense(20260915, 30),
        ], today: 20260920)
        #expect(try #require(twoGaps.first).occurrenceCount == 4)
    }

    @Test("这期提前几天扣了：下次扣费从下个月常见的那天算；今天刚扣的从下个月算")
    func nextChargeAfterEarlyOrTodayCharge() throws {
        let early = Self.detect([
            Self.expense(20260915, 25),
            Self.expense(20261015, 25),
            Self.expense(20261115, 25),
            Self.expense(20261212, 25),
        ], today: 20261213)
        #expect(try #require(early.first).nextChargeDay == 20270115)

        let today = Self.detect([
            Self.expense(20260910, 25),
            Self.expense(20261010, 25),
            Self.expense(20261110, 25),
            Self.expense(20261210, 25),
        ], today: 20261210)
        #expect(try #require(today.first).nextChargeDay == 20270110)
    }

    // MARK: - 按周、按年

    @Test("每周一同样的金额认成按周；每周金额都不一样的不算")
    func weekly() throws {
        let days = [20261109, 20261116, 20261123, 20261130, 20261207]
        let parking = Self.detect(days.map { Self.expense($0, 50, "停车费") }, today: 20261210)
        let candidate = try #require(parking.first)
        #expect(candidate.frequency == .weekly)
        #expect(candidate.occurrenceCount == 5)
        #expect(candidate.nextChargeDay == 20261214)

        let amounts: [Decimal] = [85.5, 120, 66, 98, 101]
        let groceries = Self.detect(zip(days, amounts).map { Self.expense($0, $1, "超市") }, today: 20261210)
        #expect(groceries.isEmpty)
    }

    @Test("按年扣的两笔就算，日子差几天也行")
    func yearly() throws {
        let found = Self.detect([
            Self.expense(20250312, 298, "百度网盘"),
            Self.expense(20260310, 298, "百度网盘"),
        ], today: 20261210)
        let candidate = try #require(found.first)
        #expect(candidate.frequency == .yearly)
        #expect(candidate.occurrenceCount == 2)
        #expect(candidate.nextChargeDay == 20270310)
    }

    @Test("外币记的比原币金额，折算后的金额随汇率浮动也不影响")
    func foreignCurrency() throws {
        let usd: (Decimal) -> ForeignAmount? = { ForeignAmount(amount: 20, currencyCode: "USD", rate: $0) }
        let found = Self.detect([
            Self.expense(20261005, 146.2, "ChatGPT", foreign: usd(7.31)),
            Self.expense(20261105, 144.8, "ChatGPT", foreign: usd(7.24)),
            Self.expense(20261205, 145.5, "ChatGPT", foreign: usd(7.275)),
        ], today: 20261208)
        let candidate = try #require(found.first)
        #expect(candidate.amount == 145.5)
        #expect(candidate.foreign?.amount == 20)
        #expect(candidate.foreign?.currencyCode == "USD")
        #expect(candidate.previousAmount == nil)
    }

    // MARK: - 不算的

    @Test("停了的、次数不够的不算")
    func stoppedOrTooFew() {
        let stopped = Self.detect([
            Self.expense(20260515, 68),
            Self.expense(20260615, 68),
            Self.expense(20260715, 68),
            Self.expense(20260815, 68),
        ], today: 20261210)
        #expect(stopped.isEmpty)

        let tooFew = Self.detect([
            Self.expense(20261115, 68),
            Self.expense(20261215, 68),
        ], today: 20261218)
        #expect(tooFew.isEmpty)
    }

    @Test("已经有同名订阅、点过「不是」、房租这类分类的都不提")
    func excluded() {
        let netflix = [
            Self.expense(20260915, 68),
            Self.expense(20261015, 68),
            Self.expense(20261115, 68),
            Self.expense(20261215, 68),
        ]
        #expect(Self.detect(netflix, today: 20261218, existingNames: ["Netflix 会员"]).isEmpty)
        #expect(Self.detect(netflix, today: 20261218, dismissedKeys: ["netflix"]).isEmpty)

        let chatGPT = netflix.map { Self.expense($0.day, 146, "ChatGPT") }
        #expect(Self.detect(chatGPT, today: 20261218, existingNames: ["ChatGPT Plus"]).isEmpty)

        let rent = netflix.map { Self.expense($0.day, 3000, "房租", category: ExpenseCategory.housing.rawValue) }
        #expect(Self.detect(rent, today: 20261218).isEmpty)
    }

    // MARK: - 候选上的说明

    @Test("变价那一行：涨价写涨到，降价写降到")
    func priceChangeText() throws {
        let locale = Locale(identifier: "zh-Hans")
        let candidate = try #require(Self.detect([
            Self.expense(20260703, 15, "网易云音乐"),
            Self.expense(20260803, 15, "网易云音乐"),
            Self.expense(20261003, 18, "网易云音乐"),
            Self.expense(20261103, 18, "网易云音乐"),
        ], today: 20261110).first)
        let text = try #require(UserSubscriptionLedgerCandidatePresentation.priceChangeText(
            for: candidate,
            ledgerCurrencyCode: "CNY",
            locale: locale
        ))
        #expect(text.contains("18"))
        #expect(text.contains("15"))
    }

    // MARK: - 「不是」、扣费渠道和「新」字

    @Test("点过「不是」的记在本机，重复点不重复记")
    func dismissals() throws {
        let suiteName = "UserSubscriptionLedgerDetectorTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserSubscriptionLedgerDismissals(defaults: defaults)
        store.dismiss("netflix")
        store.dismiss("netflix")
        store.dismiss("spotify")
        let expected: Set<String> = ["netflix", "spotify"]
        #expect(store.keys == expected)
        #expect(defaults.stringArray(forKey: UserSubscriptionLedgerDismissals.storageKey)?.count == 2)
    }

    @Test("扣费渠道按备注和账户猜")
    func suggestedChannel() {
        let guess = UserSubscriptionLedgerScan.suggestedChannel
        #expect(guess("iCloud+ 200GB", "creditCard.cmb", .creditCard) == .appStore)
        #expect(guess("爱奇艺", "virtualAccount.alipay", .virtualAccount) == .alipay)
        #expect(guess("爱奇艺", "creditCard.huabei", .creditCard) == .alipay)
        #expect(guess("腾讯视频", "virtualAccount.wechat", .virtualAccount) == .wechat)
        #expect(guess("Netflix", "creditCard.cmb", .creditCard) == .card)
        #expect(guess("Netflix", nil, .cash) == .other)
        #expect(guess("爱奇艺", "creditCard.fenfu", .creditCard) == .wechat)
        #expect(guess("爱奇艺", "creditCard.douyinyuefu", .creditCard) == .other)
        #expect(guess("爱奇艺", "creditCard.baitiao", .creditCard) == .other)
        #expect(guess("爱奇艺", "creditCard.otherpaylater", .creditCard) == .other)
    }

    @Test("「新」字：第一次出现起 30 天内显示，用过就不显示")
    func featureNewMark() throws {
        let suiteName = "FeatureNewMarkStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = FeatureNewMarkStore(defaults: defaults)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(store.isNew(.subscriptionScreenshotImport, now: start))
        #expect(store.isNew(.subscriptionScreenshotImport, now: start.addingTimeInterval(29 * 86_400)))
        #expect(!store.isNew(.subscriptionScreenshotImport, now: start.addingTimeInterval(31 * 86_400)))

        let fresh = FeatureNewMarkStore(defaults: defaults)
        defaults.removePersistentDomain(forName: suiteName)
        #expect(fresh.isNew(.subscriptionScreenshotImport, now: start))
        fresh.noteUsed(.subscriptionScreenshotImport)
        #expect(!fresh.isNew(.subscriptionScreenshotImport, now: start))
    }
}
