import Foundation
import Testing
@testable import yadoA

/// 验证系统评分弹窗的时机：累计笔数门槛、同一版本只弹一次、两次之间的最短间隔，计数和待弹状态，以及后台截图记账留到打开 App 再判断。
@Suite("评分弹窗")
@MainActor
struct ReviewPromptTests {
    // MARK: - 判定规则

    @Test("门槛是 5 笔、间隔 120 天")
    func usesAgreedThresholds() {
        #expect(ReviewPromptPolicy.entryThreshold == 5)
        #expect(ReviewPromptPolicy.minimumInterval == 120 * 24 * 60 * 60)
    }

    @Test("没弹过时累计笔数达到门槛才弹")
    func requiresEntryThreshold() {
        let now = Self.day(0)
        #expect(!ReviewPromptPolicy(successfulEntryCount: 0).shouldPrompt(currentVersion: "1.1", now: now))
        #expect(!ReviewPromptPolicy(successfulEntryCount: 4).shouldPrompt(currentVersion: "1.1", now: now))
        #expect(ReviewPromptPolicy(successfulEntryCount: 5).shouldPrompt(currentVersion: "1.1", now: now))
        #expect(ReviewPromptPolicy(successfulEntryCount: 30).shouldPrompt(currentVersion: "1.1", now: now))
    }

    @Test("同一个营销版本弹过就不再弹，过多久都一样")
    func skipsSameVersion() {
        let policy = ReviewPromptPolicy(successfulEntryCount: 50, lastPromptedAt: Self.day(0), lastPromptedVersion: "1.1")
        #expect(!policy.shouldPrompt(currentVersion: "1.1", now: Self.day(400)))
    }

    @Test("换了版本也要距上次满 120 天才弹")
    func requiresMinimumInterval() {
        let policy = ReviewPromptPolicy(successfulEntryCount: 50, lastPromptedAt: Self.day(0), lastPromptedVersion: "1.1")
        #expect(!policy.shouldPrompt(currentVersion: "1.2", now: Self.day(119)))
        #expect(policy.shouldPrompt(currentVersion: "1.2", now: Self.day(120)))
    }

    @Test("读不到本机版本号时不弹")
    func skipsEmptyVersion() {
        #expect(!ReviewPromptPolicy(successfulEntryCount: 50).shouldPrompt(currentVersion: "", now: Self.day(0)))
    }

    // MARK: - 计数与待弹

    @Test("累计到第 5 笔时标记待弹，0 笔不计数")
    func marksPendingAtThreshold() throws {
        let store = try Self.makeStore(version: "1.1")

        store.recordSuccessfulEntries(3, now: Self.day(0))
        store.recordSuccessfulEntries(0, now: Self.day(0))
        #expect(store.policy.successfulEntryCount == 3)
        #expect(!store.isRequestPending)

        store.recordSuccessfulEntries(2, now: Self.day(1))
        #expect(store.policy.successfulEntryCount == 5)
        #expect(store.isRequestPending)
    }

    @Test("弹出后记下时间和版本，同一版本之后再记账不再待弹")
    func markPromptedStopsSameVersion() throws {
        let defaults = try Self.isolatedDefaults()
        let store = ReviewPromptStore(defaults: defaults, currentVersion: "1.1", isEnabled: true)
        store.recordSuccessfulEntries(5, now: Self.day(0))
        #expect(store.isRequestPending)

        store.markPrompted(now: Self.day(0))
        #expect(!store.isRequestPending)
        #expect(store.policy.lastPromptedVersion == "1.1")
        #expect(store.policy.lastPromptedAt == Self.day(0))

        store.recordSuccessfulEntries(1, now: Self.day(200))
        #expect(!store.isRequestPending)

        // 升级到新版本：满 120 天后再记一笔才待弹
        let upgraded = ReviewPromptStore(defaults: defaults, currentVersion: "1.2", isEnabled: true)
        upgraded.recordSuccessfulEntries(1, now: Self.day(100))
        #expect(!upgraded.isRequestPending)
        upgraded.recordSuccessfulEntries(1, now: Self.day(121))
        #expect(upgraded.isRequestPending)
    }

    @Test("等不到合适时机放弃时不记为弹过，下次记账成功还会待弹")
    func cancelPendingKeepsEligibility() throws {
        let store = try Self.makeStore(version: "1.1")
        store.recordSuccessfulEntries(5, now: Self.day(0))
        store.cancelPending()
        #expect(!store.isRequestPending)
        #expect(store.policy.lastPromptedAt == nil)

        store.recordSuccessfulEntries(1, now: Self.day(0))
        #expect(store.isRequestPending)
    }

    @Test("未启用（UI 自动化）时不计数也不待弹")
    func disabledStoreIgnoresEntries() throws {
        let store = try ReviewPromptStore(defaults: Self.isolatedDefaults(), currentVersion: "1.1", isEnabled: false)
        store.recordSuccessfulEntries(10, now: Self.day(0))
        store.recordBackgroundEntry()
        store.evaluateBackgroundEntries(now: Self.day(0))
        #expect(store.policy.successfulEntryCount == 0)
        #expect(!store.isRequestPending)
    }

    // MARK: - 后台截图记账

    @Test("后台记满 5 笔不会马上待弹，打开 App 时才待弹")
    func backgroundEntriesWaitForForeground() throws {
        let store = try Self.makeStore(version: "1.6")
        for _ in 0..<5 { store.recordBackgroundEntry() }
        #expect(store.policy.successfulEntryCount == 5)
        #expect(!store.isRequestPending)

        store.evaluateBackgroundEntries(now: Self.day(0))
        #expect(store.isRequestPending)
    }

    @Test("后台没记满 5 笔时打开 App 不弹，之后在 App 里记的接着累计")
    func backgroundEntriesShareCount() throws {
        let store = try Self.makeStore(version: "1.6")
        for _ in 0..<4 { store.recordBackgroundEntry() }
        store.evaluateBackgroundEntries(now: Self.day(0))
        #expect(!store.isRequestPending)

        store.recordSuccessfulEntries(1, now: Self.day(0))
        #expect(store.isRequestPending)
    }

    @Test("没在后台记过账时，单纯打开 App 不弹；后台记过的也只判断一次")
    func openingAppAloneDoesNotPrompt() throws {
        let store = try Self.makeStore(version: "1.6")
        store.recordSuccessfulEntries(5, now: Self.day(0))
        store.cancelPending()
        store.evaluateBackgroundEntries(now: Self.day(0))
        #expect(!store.isRequestPending)

        store.recordBackgroundEntry()
        store.evaluateBackgroundEntries(now: Self.day(0))
        #expect(store.isRequestPending)
        store.cancelPending()
        store.evaluateBackgroundEntries(now: Self.day(0))
        #expect(!store.isRequestPending)
    }

    // MARK: - 辅助

    /// 用独立存储创建一个启用的评分状态。
    private static func makeStore(version: String) throws -> ReviewPromptStore {
        try ReviewPromptStore(defaults: isolatedDefaults(), currentVersion: version, isEnabled: true)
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
