import Foundation
import Testing
@testable import yadoA

/// 验证系统评分弹窗的时机：一共只弹一次、收下记账礼包后弹、别的时候各自的天数门槛，以及后台截图记账留到打开 App 再判断。
@Suite("评分弹窗")
@MainActor
struct ReviewPromptTests {
    // MARK: - 判定规则

    @Test("没弹过时：收下记账礼包就弹，看完罐子或分享要 7 天，记完一笔要 14 天", arguments: [
        (0, false, false), (6, false, false), (7, true, false), (13, true, false), (14, true, true), (60, true, true),
    ])
    func requiresRecordedDays(days: Int, achievement: Bool, entry: Bool) {
        let policy = ReviewPromptPolicy(recordedDayCount: days)
        #expect(policy.shouldPrompt(at: .ledgerGift))
        #expect(policy.shouldPrompt(at: .achievement) == achievement)
        #expect(policy.shouldPrompt(at: .entry) == entry)
    }

    @Test("弹过就不再弹，什么时候都一样")
    func promptsOnlyOnce() {
        let policy = ReviewPromptPolicy(recordedDayCount: 500, promptedAt: Self.day(0))
        #expect(!policy.shouldPrompt(at: .ledgerGift))
        #expect(!policy.shouldPrompt(at: .achievement))
        #expect(!policy.shouldPrompt(at: .entry))
    }

    // MARK: - 记天数

    @Test("同一天记多少笔都只算一天，0 笔不算")
    func countsEachDayOnce() throws {
        let store = try Self.makeStore()
        store.recordSuccessfulEntries(0, now: Self.day(0))
        #expect(store.policy.recordedDayCount == 0)

        store.recordSuccessfulEntries(30, now: Self.day(0))
        store.recordSuccessfulEntries(1, now: Self.day(0))
        store.recordBackgroundEntry(now: Self.day(0))
        #expect(store.policy.recordedDayCount == 1)
        #expect(!store.isRequestPending)

        // 中间空几天没关系，不要求连续
        store.recordSuccessfulEntries(1, now: Self.day(5))
        #expect(store.policy.recordedDayCount == 2)
    }

    @Test("一直没碰上有成就感的时候，第 14 天记完一笔才待弹")
    func entryPromptsAtFourteenDays() throws {
        let store = try Self.makeStore()
        Self.recordDays(13, in: store)
        #expect(!store.isRequestPending)

        store.recordSuccessfulEntries(1, now: Self.day(13))
        #expect(store.isRequestPending)
    }

    // MARK: - 有成就感的时候

    @Test("看完盖好的一罐，离开时才待弹；没停下来看的不弹")
    func jarPromptsAfterLeaving() throws {
        let store = try Self.makeStore()
        Self.recordDays(7, in: store)

        store.finishJarViewing()
        #expect(!store.isRequestPending)

        store.markFinishedJarSeen()
        #expect(!store.isRequestPending)
        store.finishJarViewing()
        #expect(store.isRequestPending)
    }

    @Test("从罐子页接着去看报告、去记一笔时不弹")
    func discardedJarDoesNotPrompt() throws {
        let store = try Self.makeStore()
        Self.recordDays(7, in: store)
        store.markFinishedJarSeen()
        store.discardSeenJar()
        store.finishJarViewing()
        #expect(!store.isRequestPending)
    }

    @Test("没记满 7 天时看完罐子不弹，这次看过的也不留到以后")
    func jarNeedsEnoughDays() throws {
        let store = try Self.makeStore()
        Self.recordDays(6, in: store)
        store.markFinishedJarSeen()
        store.finishJarViewing()
        #expect(!store.isRequestPending)

        store.recordSuccessfulEntries(1, now: Self.day(6))
        store.finishJarViewing()
        #expect(!store.isRequestPending)
    }

    @Test("分享图存好或发出后，记满 7 天的待弹")
    func sharePromptsAtSevenDays() throws {
        let store = try Self.makeStore()
        Self.recordDays(6, in: store)
        store.recordShare()
        #expect(!store.isRequestPending)

        store.recordSuccessfulEntries(1, now: Self.day(6))
        store.recordShare()
        #expect(store.isRequestPending)
    }

    // MARK: - 记账礼包

    @Test("收下记账礼包就待弹，不用另外记满天数")
    func ledgerGiftPrompts() throws {
        let store = try Self.makeStore()
        store.recordLedgerGiftCollected()
        #expect(store.isRequestPending)
    }

    // MARK: - 弹出与放弃

    @Test("弹过以后，下个月的礼包、分享、记账都不再待弹，重开 App 也一样")
    func markPromptedStopsForever() throws {
        let defaults = try Self.isolatedDefaults()
        let store = ReviewPromptStore(defaults: defaults, isEnabled: true)
        store.recordLedgerGiftCollected()
        store.markPrompted(now: Self.day(0))
        #expect(!store.isRequestPending)
        #expect(store.policy.promptedAt == Self.day(0))

        let relaunched = ReviewPromptStore(defaults: defaults, isEnabled: true)
        Self.recordDays(200, in: relaunched)
        relaunched.recordShare()
        relaunched.recordLedgerGiftCollected()
        #expect(!relaunched.isRequestPending)
    }

    @Test("旧版本弹过的人升级后也不再弹")
    func honorsPromptFromOlderVersions() throws {
        let defaults = try Self.isolatedDefaults()
        defaults.set(Self.day(0), forKey: "reviewPrompt.lastPromptedAt")
        let store = ReviewPromptStore(defaults: defaults, isEnabled: true)
        store.recordLedgerGiftCollected()
        #expect(!store.isRequestPending)
    }

    @Test("等不到合适时机放弃时不记为弹过，下次还会待弹")
    func cancelPendingKeepsEligibility() throws {
        let store = try Self.makeStore()
        Self.recordDays(14, in: store)
        store.cancelPending()
        #expect(!store.isRequestPending)
        #expect(store.policy.promptedAt == nil)

        store.recordSuccessfulEntries(1, now: Self.day(13))
        #expect(store.isRequestPending)
    }

    @Test("未启用（UI 自动化）时不记天数也不待弹")
    func disabledStoreIgnoresEverything() throws {
        let store = try ReviewPromptStore(defaults: Self.isolatedDefaults(), isEnabled: false)
        Self.recordDays(20, in: store)
        store.recordBackgroundEntry(now: Self.day(20))
        store.evaluateBackgroundEntries()
        store.recordShare()
        store.recordLedgerGiftCollected()
        #expect(store.policy.recordedDayCount == 0)
        #expect(!store.isRequestPending)
    }

    // MARK: - 后台截图记账

    @Test("后台记满 14 天不会马上待弹，打开 App 时才待弹，且只判断一次")
    func backgroundEntriesWaitForForeground() throws {
        let store = try Self.makeStore()
        for offset in 0..<14 { store.recordBackgroundEntry(now: Self.day(offset)) }
        #expect(store.policy.recordedDayCount == 14)
        #expect(!store.isRequestPending)

        store.evaluateBackgroundEntries()
        #expect(store.isRequestPending)
        store.cancelPending()
        store.evaluateBackgroundEntries()
        #expect(!store.isRequestPending)
    }

    @Test("没在后台记过账时，单纯打开 App 不弹")
    func openingAppAloneDoesNotPrompt() throws {
        let store = try Self.makeStore()
        Self.recordDays(14, in: store)
        store.cancelPending()
        store.evaluateBackgroundEntries()
        #expect(!store.isRequestPending)
    }

    // MARK: - 辅助

    /// 用独立存储创建一个启用的评分状态。
    private static func makeStore() throws -> ReviewPromptStore {
        try ReviewPromptStore(defaults: isolatedDefaults(), isEnabled: true)
    }

    /// 从基准日起连着几天，每天记一笔。
    private static func recordDays(_ count: Int, in store: ReviewPromptStore) {
        for offset in 0..<count { store.recordSuccessfulEntries(1, now: day(offset)) }
    }

    /// 基准时间往后第几天。
    private static func day(_ offset: Int) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000).addingTimeInterval(TimeInterval(offset) * 24 * 60 * 60)
    }

    /// 每个用例独立的 UserDefaults。
    private static func isolatedDefaults() throws -> UserDefaults {
        let suiteName = "ReviewPromptTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }
}
