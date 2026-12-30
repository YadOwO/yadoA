import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 验证记账礼包：按动手记账的那天数天数、哪些流水不算、哪个月能开，以及点数状态怎么查、怎么开。
@Suite("记账礼包")
@MainActor
struct LedgerGiftTests {
    /// 东八区公历，和运行测试的机器时区无关。
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }()

    // MARK: - 数天数

    @Test("同一天记多少笔都只算一天，不要求连续，数满 7 天就停")
    func countsDistinctDays() async throws {
        let context = try makeContext()
        for day in [1, 1, 1, 3, 8, 9, 20] { try insert(savedAt: date(2026, 12, day), into: context) }
        #expect(await recordedDays(in: context) == 5)

        for day in 21...30 { try insert(savedAt: date(2026, 12, day), into: context) }
        #expect(await recordedDays(in: context) == LedgerGift.requiredDays)
    }

    @Test("看动手记账的那天，不看账上的日期：一次补记、导入一整月只算一天")
    func countsBySavedDay() async throws {
        let context = try makeContext()
        for day in 1...28 {
            try insert(savedAt: date(2026, 12, 22), transactionDay: 20261100 + day, into: context)
        }
        #expect(await recordedDays(in: context) == 1)
    }

    @Test("周期记账自动入账的不算；别的月份记的不算")
    func skipsRecurringAndOtherMonths() async throws {
        let context = try makeContext()
        for day in 1...10 {
            try insert(savedAt: date(2026, 12, day), recurringRuleID: UUID(), into: context)
            try insert(savedAt: date(2026, 11, day), into: context)
            try insert(savedAt: date(2027, 1, day), into: context)
        }
        #expect(await recordedDays(in: context) == 0)
    }

    @Test("半夜前后记的两笔算两天")
    func splitsAtLocalMidnight() async throws {
        let context = try makeContext()
        let midnight = calendar.startOfDay(for: date(2026, 12, 10))
        try insert(savedAt: midnight.addingTimeInterval(-60), into: context)
        try insert(savedAt: midnight.addingTimeInterval(60), into: context)
        #expect(await recordedDays(in: context) == 2)
    }

    @Test("上个月和这个月记满的都列出来，从旧到新；已经知道的不再数")
    func listsEarnedMonths() async throws {
        let context = try makeContext()
        for day in 1...7 { try insert(savedAt: date(2026, 12, day), into: context) }
        for day in 1...6 { try insert(savedAt: date(2027, 1, day), into: context) }
        let now = date(2027, 1, 20)
        #expect(await LedgerGift.earnedMonths(known: [], context: context, now: now, calendar: calendar) == ["2026-12"])

        try insert(savedAt: date(2027, 1, 7), into: context)
        #expect(
            await LedgerGift.earnedMonths(known: ["2026-12"], context: context, now: now, calendar: calendar)
                == ["2026-12", "2027-01"]
        )
        // 二月起只看一月和二月
        #expect(
            await LedgerGift.earnedMonths(known: [], context: context, now: date(2027, 2, 3), calendar: calendar)
                == ["2027-01"]
        )
    }

    // MARK: - 首页那一句

    @Test("每个礼包从第一次写出来起写三天，下个月的礼包重新算")
    func hintLastsThreeDays() throws {
        let suiteName = "LedgerGiftTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let shown = date(2026, 12, 22)
        LedgerGiftHomeHint.markShown(month: "2026-12", now: shown, defaults: defaults)
        // 之后每次出现不改第一次的时刻
        LedgerGiftHomeHint.markShown(month: "2026-12", now: shown.addingTimeInterval(86_400), defaults: defaults)

        let month = defaults.string(forKey: LedgerGiftHomeHint.monthKey) ?? ""
        let shownAt = defaults.double(forKey: LedgerGiftHomeHint.shownAtKey)
        func isVisible(_ gift: String, afterDays days: Double) -> Bool {
            LedgerGiftHomeHint.isVisible(
                month: gift, shownMonth: month, shownAt: shownAt, now: shown.addingTimeInterval(days * 86_400)
            )
        }
        #expect(isVisible("2026-12", afterDays: 2.9))
        #expect(!isVisible("2026-12", afterDays: 3))
        #expect(isVisible("2027-01", afterDays: 20))
    }

    @Test("点了「×」这个月的礼包不再写，下个月的照常写")
    func dismissedHintStaysHidden() throws {
        let suiteName = "LedgerGiftTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let shown = date(2026, 12, 22)
        LedgerGiftHomeHint.markShown(month: "2026-12", now: shown, defaults: defaults)
        LedgerGiftHomeHint.dismiss(month: "2026-12", defaults: defaults)
        // 页面重绘时又走一遍「写出来了」，不会让它重新开始算三天
        LedgerGiftHomeHint.markShown(month: "2026-12", now: shown, defaults: defaults)

        let month = defaults.string(forKey: LedgerGiftHomeHint.monthKey) ?? ""
        let shownAt = defaults.double(forKey: LedgerGiftHomeHint.shownAtKey)
        #expect(!LedgerGiftHomeHint.isVisible(month: "2026-12", shownMonth: month, shownAt: shownAt, now: shown))
        #expect(LedgerGiftHomeHint.isVisible(month: "2027-01", shownMonth: month, shownAt: shownAt, now: date(2027, 1, 8)))
    }

    // MARK: - 点数状态

    @Test("没记满时不发请求；记满后查一次，礼包列进待开，月份没变不重复查")
    func fetchesStatusOnlyWhenEarned() async {
        let api = LedgerGiftFakeAPI()
        let store = makeStore(api: api)
        await store.refreshLedgerGift(earnedMonths: [])
        #expect(api.statusCalls == 0)
        #expect(store.ledgerGift == nil)

        await store.refreshLedgerGift(earnedMonths: ["2026-12"])
        await store.refreshLedgerGift(earnedMonths: ["2026-12"])
        #expect(api.statusCalls == 1)
        #expect(store.ledgerGift?.checkInDate == "2026-12")
        #expect(store.unopenedGifts.map(\.tier) == [.ledger])
    }

    @Test("服务端说这个月领过了就没有礼包；查询失败下次再查")
    func respectsServerState() async {
        let api = LedgerGiftFakeAPI()
        api.statusResults = [.failure(.network), .success(.init(openableMonths: ["2026-11"], validDays: 30))]
        let store = makeStore(api: api)
        await store.refreshLedgerGift(earnedMonths: ["2026-12"])
        #expect(store.ledgerGift == nil)
        await store.refreshLedgerGift(earnedMonths: ["2026-12"])
        #expect(api.statusCalls == 2)
        #expect(store.ledgerGift == nil)
    }

    @Test("打开后余额和批次更新，这个月的礼包不再列出")
    func opensGift() async throws {
        let api = LedgerGiftFakeAPI()
        let store = makeStore(api: api)
        await store.refreshLedgerGift(earnedMonths: ["2026-12"])
        let gift = try #require(store.ledgerGift)

        let result = try await store.openGift(gift).get()
        #expect(api.openedMonths == ["2026-12"])
        #expect(result.points == 36)
        #expect(result.gift.isFinished)
        #expect(result.gift.tier == .ledger)
        #expect(store.balance == 136)
        #expect(store.lots.contains { $0.reason == "ledger_gift" && $0.points == 36 })
        #expect(store.ledgerGift == nil)
    }

    @Test("开不了（409）时清掉状态，下次重新查")
    func conflictDropsStatus() async throws {
        let api = LedgerGiftFakeAPI()
        api.openResult = .failure(.invalidContract)
        let store = makeStore(api: api)
        await store.refreshLedgerGift(earnedMonths: ["2026-12"])
        let gift = try #require(store.ledgerGift)
        #expect(await store.openGift(gift) == .failure(.invalidContract))
        #expect(store.ledgerGift == nil)
        await store.refreshLedgerGift(earnedMonths: ["2026-12"])
        #expect(api.statusCalls == 2)
    }

    @Test("退出登录后刷新签到状态时，记账礼包一起清掉")
    func signOutClearsGift() async {
        let api = LedgerGiftFakeAPI()
        let defaults = UserDefaults(suiteName: "LedgerGiftTests.\(UUID().uuidString)") ?? .standard
        var userID: String? = "user"
        let store = AIPointsStore(api: api, defaults: defaults, currentUserID: { userID })
        await store.refreshLedgerGift(earnedMonths: ["2026-12"])
        #expect(store.ledgerGift != nil)

        userID = nil
        await store.refreshCheckInStatus()
        #expect(store.ledgerGift == nil)
        #expect(store.ledgerGiftEarnedMonths.isEmpty)
    }

    @Test("开礼包之前发出的刷新晚回来时丢弃，领过的礼包不会重新出现")
    func staleStatusRefreshDoesNotRestoreOpenedGift() async throws {
        let api = LedgerGiftFakeAPI()
        let store = makeStore(api: api)
        await store.refreshLedgerGift(earnedMonths: ["2026-12"])
        let gift = try #require(store.ledgerGift)

        // 记满的月份变了，再发一次请求并挂起
        let gate = AsyncSaveGate()
        api.statusGate = gate
        let staleRefresh = Task { await store.refreshLedgerGift(earnedMonths: ["2026-11", "2026-12"]) }
        while !gate.hasStarted {
            await Task.yield()
        }

        _ = await store.openGift(gift)
        gate.resume()
        await staleRefresh.value
        #expect(store.ledgerGift == nil)
        #expect(store.ledgerGiftStatus?.openableMonths.contains("2026-12") == false)
    }

    @Test("按服务端契约解码")
    func decodesContract() throws {
        let status = try JSONDecoder().decode(
            AILedgerGiftStatus.self,
            from: Data(#"{"openableMonths":["2026-12","2026-11"],"requiredDays":7,"validDays":30}"#.utf8)
        )
        #expect(status == AILedgerGiftStatus(openableMonths: ["2026-12", "2026-11"], validDays: 30))
        let result = try JSONDecoder().decode(
            AILedgerGiftOpenResult.self,
            from: Data(#"""
            {"month":"2026-12","points":36,"isDuplicate":false,"balance":136,
             "createdAt":"2026-12-22T02:40:00.000Z","expiresAt":"2027-01-21T02:40:00.000Z"}
            """#.utf8)
        )
        #expect(result.points == 36)
        #expect(result.expiresAt.timeIntervalSince(result.createdAt) == 30 * 86_400)
    }

    // MARK: - 辅助

    /// 2026 年 12 月记过账的天数。
    private func recordedDays(in context: ModelContext) async -> Int {
        let current = LedgerGift.months(now: date(2026, 12, 22), calendar: calendar).current
        return await LedgerGift.recordedDays(in: current, context: context, calendar: calendar)
    }

    /// 某天中午。
    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    /// 空账本。
    private func makeContext() throws -> ModelContext {
        ModelContext(try AccountDataContainer.inMemory().modelContainer)
    }

    /// 存一笔支出。
    private func insert(
        savedAt: Date,
        transactionDay: Int = 20261201,
        recurringRuleID: UUID? = nil,
        into context: ModelContext
    ) throws {
        let transaction = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: UUID(), category: .dining,
            amount: 20, currencyCode: "CNY", transactionDay: transactionDay, savedAt: savedAt
        )
        transaction.recurringRuleID = recurringRuleID
        context.insert(transaction)
        try context.save()
    }

    /// 登录着的点数状态。
    private func makeStore(api: LedgerGiftFakeAPI) -> AIPointsStore {
        let defaults = UserDefaults(suiteName: "LedgerGiftTests.\(UUID().uuidString)") ?? .standard
        return AIPointsStore(api: api, defaults: defaults, currentUserID: { "user" })
    }
}

/// 只回记账礼包和余额的点数接口。
@MainActor
private final class LedgerGiftFakeAPI: AIBillingFetching {
    /// 依次返回的状态；用完后重复最后一个。
    var statusResults: [Result<AILedgerGiftStatus, AIBillingAPIError>] = [
        .success(.init(openableMonths: ["2026-12", "2026-11"], validDays: 30)),
    ]

    /// 打开的结果。
    var openResult: Result<AILedgerGiftOpenResult, AIBillingAPIError> = .success(.init(
        month: "2026-12", points: 36, isDuplicate: false, balance: 136,
        createdAt: .now, expiresAt: .now.addingTimeInterval(30 * 86_400)
    ))

    /// 查状态的次数。
    private(set) var statusCalls = 0

    /// 不为空时，查状态挂起到用例恢复，模拟晚回来的请求。
    var statusGate: AsyncSaveGate?

    /// 依次打开过的月份。
    private(set) var openedMonths: [String] = []

    func fetchLedgerGiftStatus() async throws -> AILedgerGiftStatus {
        let index = min(statusCalls, statusResults.count - 1)
        statusCalls += 1
        if let statusGate {
            await statusGate.wait()
        }
        return try statusResults[index].get()
    }

    func openLedgerGift(month: String) async throws -> AILedgerGiftOpenResult {
        openedMonths.append(month)
        return try openResult.get()
    }

    func fetchWallet() async throws -> AIWallet { AIWallet(balance: 100) }
    func fetchEntries(cursor: String?) async throws -> AICreditEntryPage { throw AIBillingAPIError.network }
    func fetchModelTiers() async throws -> AIModelTierList { throw AIBillingAPIError.network }
    func fetchCheckInStatus() async throws -> AICheckInStatus { throw AIBillingAPIError.network }
    func checkIn(useCard: Bool) async throws -> AICheckInResult { throw AIBillingAPIError.network }
    func fetchCheckInHistory(month: String) async throws -> AICheckInMonth { throw AIBillingAPIError.network }
    func openCheckInGift(id: String, seq: Int) async throws -> AICheckInGiftOpenResult { throw AIBillingAPIError.network }
    func fetchImproveGiftStatus() async throws -> AIImproveGiftStatus { throw AIBillingAPIError.network }
    func claimImproveGift() async throws -> AIOneTimeGiftResult { throw AIBillingAPIError.network }
    func fetchJarGiftStatus(month: String) async throws -> AIJarGiftStatus { throw AIBillingAPIError.network }
    func claimJarGift(month: String) async throws -> AIOneTimeGiftResult { throw AIBillingAPIError.network }
    func resetCheckInForTesting(_ options: AICheckInResetOptions) async throws -> AICheckInStatus { throw AIBillingAPIError.network }
}
