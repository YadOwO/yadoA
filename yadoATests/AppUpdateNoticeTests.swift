import Foundation
import Testing
@testable import yadoA

/// 验证「发现新版本」：版本号比较、店面顺序、查询结果解析，以及弹出、3 天提醒间隔、跳过版本和查询间隔。
@Suite("发现新版本")
@MainActor
struct AppUpdateNoticeTests {
    // MARK: - 版本号与查询

    @Test("版本号逐段按数字比较，缺的段当 0")
    func comparesVersionsNumerically() {
        #expect(AppStoreLookup.isVersion("1.2.0", newerThan: "1.1.9"))
        #expect(AppStoreLookup.isVersion("1.10", newerThan: "1.9"))
        #expect(AppStoreLookup.isVersion("2", newerThan: "1.99.99"))
        #expect(AppStoreLookup.isVersion("1.2.1", newerThan: "1.2"))
        #expect(!AppStoreLookup.isVersion("1.2", newerThan: "1.2.0"))
        #expect(!AppStoreLookup.isVersion("1.2.0", newerThan: "1.2.0"))
        #expect(!AppStoreLookup.isVersion("1.1", newerThan: "1.2"))
        // 读不到版本号时不当作有新版本
        #expect(!AppStoreLookup.isVersion("", newerThan: "1.0"))
        #expect(!AppStoreLookup.isVersion("1.0", newerThan: ""))
    }

    @Test("先查系统地区的店面，查不到再查美国店面，不重复")
    func ordersCountryCodes() {
        #expect(AppStoreLookup.fallbackCountryCodes == ["us"])
        #expect(AppStoreLookup.countryCodes(region: Locale.Region("CN")) == ["cn", "us"])
        #expect(AppStoreLookup.countryCodes(region: Locale.Region("JP")) == ["jp", "us"])
        #expect(AppStoreLookup.countryCodes(region: Locale.Region("US")) == ["us"])
        #expect(AppStoreLookup.countryCodes(region: nil) == ["us"])
    }

    @Test("查询地址带 Bundle ID 和店面代码")
    func buildsLookupURL() throws {
        let url = try #require(AppStoreLookup.url(bundleID: "top.yado1225.yadoA", countryCode: "cn"))
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.host == "itunes.apple.com")
        #expect(components.path == "/lookup")
        #expect(components.queryItems?.first { $0.name == "bundleId" }?.value == "top.yado1225.yadoA")
        #expect(components.queryItems?.first { $0.name == "country" }?.value == "cn")
    }

    @Test("解析查询结果：取版本号、更新说明和产品页；说明为空时当作没有")
    func parsesLookupResult() throws {
        let release = try #require(try AppStoreLookup.parse(Self.lookupJSON(version: "1.3.0", notes: "  修复问题  ")))
        #expect(release.version == "1.3.0")
        #expect(release.releaseNotes == "修复问题")
        #expect(release.storeURL.absoluteString == "https://apps.apple.com/cn/app/id1234567890")

        let withoutNotes = try #require(try AppStoreLookup.parse(Self.lookupJSON(version: "1.3.0", notes: " ")))
        #expect(withoutNotes.releaseNotes == nil)
    }

    @Test("店面里没有本 App 时解析为 nil，格式不对时抛错")
    func parsesEmptyAndMalformedResults() throws {
        #expect(try AppStoreLookup.parse(Data(#"{"resultCount":0,"results":[]}"#.utf8)) == nil)
        #expect(throws: DecodingError.self) {
            try AppStoreLookup.parse(Data("not json".utf8))
        }
    }

    // MARK: - 弹出时机

    @Test("App Store 上有更新的版本时弹出；弹过之后 3 天内不再弹，过了 3 天再弹")
    func remindsAgainAfterInterval() async throws {
        let defaults = try Self.isolatedDefaults()
        let log = RequestLog()
        let first = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")

        await first.checkIfNeeded(now: Self.day(0))
        // 查完后「正在查」标记已清掉，截图记账介绍才不会一直等
        #expect(!first.isChecking)
        let release = try #require(first.pendingRelease)
        #expect(release.version == "1.3.0")
        #expect(first.storeURL == release.storeURL)
        // 查到后先待弹，界面空出来时才真正弹出
        #expect(first.presentedRelease == nil)
        first.presentPending()
        #expect(first.presentedRelease == release)
        #expect(first.pendingRelease == nil)
        first.markShown(release, now: Self.day(0))

        // 下次启动、过了 2 天 20 小时：查了 App Store，但还在 3 天间隔里，不弹
        let second = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")
        await second.checkIfNeeded(now: Self.day(2).addingTimeInterval(20 * 60 * 60))
        #expect(!second.isChecking)
        #expect(second.pendingRelease == nil)
        #expect(log.count == 2)

        // 过了 3 天：离上次查询才 4 小时，没查 App Store，也用上次的结果再弹，带着更新说明
        let third = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")
        await third.checkIfNeeded(now: Self.day(3))
        #expect(log.count == 2)
        #expect(third.pendingRelease?.version == "1.3.0")
        #expect(third.pendingRelease?.releaseNotes == "修复问题")
    }

    @Test("跳过这个版本后不再弹，「我的」页照样显示；出了更新的版本照常弹")
    func skipsVersionUntilNewerRelease() async throws {
        let defaults = try Self.isolatedDefaults()
        let log = RequestLog()
        let first = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")
        await first.checkIfNeeded(now: Self.day(0))
        let release = try #require(first.pendingRelease)
        first.presentPending()
        first.markShown(release, now: Self.day(0))
        first.skip(release)

        let afterInterval = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")
        await afterInterval.checkIfNeeded(now: Self.day(10))
        #expect(afterInterval.pendingRelease == nil)
        #expect(afterInterval.availableRelease?.version == "1.3.0")

        let newer = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.4.0")
        await newer.checkIfNeeded(now: Self.day(20))
        #expect(newer.pendingRelease?.version == "1.4.0")
    }

    @Test("跳过版本会清掉 3 天等待：3 天内出了更新的版本马上弹，被跳过的版本仍不弹")
    func skipClearsRemindWaitForNewerRelease() async throws {
        let defaults = try Self.isolatedDefaults()
        let log = RequestLog()
        let first = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")
        await first.checkIfNeeded(now: Self.day(0))
        let release = try #require(first.pendingRelease)
        first.presentPending()
        first.markShown(release, now: Self.day(0))
        first.skip(release)

        // 第 1 天 App Store 上还是 1.3.0：被跳过的版本不弹
        let sameVersion = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")
        await sameVersion.checkIfNeeded(now: Self.day(1))
        #expect(sameVersion.pendingRelease == nil)

        // 第 2 天（还在 markShown 记下的 3 天里）App Store 已经出了 1.4.0：不用等到第 3 天。
        // 离上一次查询整整一天，超过 6 小时的查询间隔，这次真的会去查
        let newer = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.4.0")
        await newer.checkIfNeeded(now: Self.day(2))
        #expect(log.count == 3)
        #expect(newer.pendingRelease?.version == "1.4.0")
    }

    @Test("从小组件或截图记账打开的那次不弹，已经待弹的也撤掉")
    func suppressesForWidgetOrScreenshotLaunch() async throws {
        let defaults = try Self.isolatedDefaults()
        let before = Self.makeNotice(defaults: defaults, log: RequestLog(), remoteVersion: "1.3.0")
        before.suppressForThisVisit()
        await before.checkIfNeeded(now: Self.day(0))
        #expect(before.pendingRelease == nil)
        #expect(before.availableRelease?.version == "1.3.0")

        let after = Self.makeNotice(defaults: defaults, log: RequestLog(), remoteVersion: "1.3.0")
        await after.checkIfNeeded(now: Self.day(0))
        #expect(after.pendingRelease != nil)
        after.suppressForThisVisit()
        #expect(after.pendingRelease == nil)
    }

    @Test("旧版记下的「弹过的版本」清掉，这个版本还会再提醒")
    func clearsLegacyNotifiedVersion() async throws {
        let defaults = try Self.isolatedDefaults()
        defaults.set("1.3.0", forKey: AppUpdateNotice.legacyNotifiedVersionKey)
        let notice = Self.makeNotice(defaults: defaults, log: RequestLog(), remoteVersion: "1.3.0")
        #expect(defaults.string(forKey: AppUpdateNotice.legacyNotifiedVersionKey) == nil)
        await notice.checkIfNeeded(now: Self.day(0))
        #expect(notice.pendingRelease?.version == "1.3.0")
    }

    @Test("App Store 上的版本不比本机新时不弹")
    func ignoresSameOrOlderVersion() async throws {
        let defaults = try Self.isolatedDefaults()
        let notice = Self.makeNotice(defaults: defaults, log: RequestLog(), remoteVersion: "1.2.0")
        await notice.checkIfNeeded(now: Self.day(0))
        #expect(notice.pendingRelease == nil)
    }

    @Test("6 小时内只查一次，重启 App 也一样；过了 6 小时再查")
    func throttlesChecks() async throws {
        let defaults = try Self.isolatedDefaults()
        let log = RequestLog()
        let notice = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.2.0")
        await notice.checkIfNeeded(now: Self.day(0))
        await notice.checkIfNeeded(now: Self.day(0).addingTimeInterval(60))
        #expect(log.count == 1)

        let nextLaunch = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")
        await nextLaunch.checkIfNeeded(now: Self.day(0).addingTimeInterval(5 * 60 * 60))
        #expect(log.count == 1)
        #expect(nextLaunch.pendingRelease == nil)

        await nextLaunch.checkIfNeeded(now: Self.day(0).addingTimeInterval(6 * 60 * 60))
        #expect(log.count == 2)
        #expect(nextLaunch.pendingRelease?.version == "1.3.0")
    }

    @Test("App 一直没被关掉：后来出了新版本，回到前台时会查到并弹出，3 天后再提醒")
    func checksAgainWithoutRelaunch() async throws {
        let defaults = try Self.isolatedDefaults()
        let remote = RemoteVersion("1.2.0")
        let notice = Self.makeNotice(defaults: defaults, remote: remote)
        await notice.checkIfNeeded(now: Self.day(0))
        #expect(notice.pendingRelease == nil)
        notice.endVisit()

        remote.set("1.3.0")
        await notice.checkIfNeeded(now: Self.day(1))
        let release = try #require(notice.pendingRelease)
        #expect(release.version == "1.3.0")
        notice.presentPending()
        notice.markShown(release, now: Self.day(1))
        notice.presentedRelease = nil
        notice.endVisit()

        await notice.checkIfNeeded(now: Self.day(3))
        #expect(notice.pendingRelease == nil)
        await notice.checkIfNeeded(now: Self.day(4))
        #expect(notice.pendingRelease?.version == "1.3.0")

        // 弹层还开着时又判断一次，不重复排队
        notice.presentPending()
        await notice.checkIfNeeded(now: Self.day(4).addingTimeInterval(60))
        #expect(notice.pendingRelease == nil)
    }

    @Test("从小组件打开的那次不弹；退到后台后再正常打开，不用重启也照常弹")
    func suppressionEndsWithVisit() async throws {
        let defaults = try Self.isolatedDefaults()
        let notice = Self.makeNotice(defaults: defaults, log: RequestLog(), remoteVersion: "1.3.0")
        notice.suppressForThisVisit()
        await notice.checkIfNeeded(now: Self.day(0))
        #expect(notice.pendingRelease == nil)

        notice.endVisit()
        #expect(!notice.isSuppressedThisVisit)
        await notice.checkIfNeeded(now: Self.day(0).addingTimeInterval(60))
        #expect(notice.pendingRelease?.version == "1.3.0")

        // 点小组件回来时，跳转在回到前台之前就到了，要管住接下来这次
        notice.endVisit()
        notice.suppressForThisVisit()
        await notice.checkIfNeeded(now: Self.day(0).addingTimeInterval(120))
        #expect(notice.pendingRelease == nil)
    }

    @Test("专门来记一笔的：记上以后才算记完；来看东西的、正常打开的不受影响；退到后台后重新算")
    func tracksEntryVisit() throws {
        let notice = Self.makeNotice(defaults: try Self.isolatedDefaults(), log: RequestLog(), remoteVersion: "1.3.0")
        notice.noteEntrySaved()
        #expect(notice.entryVisit == .other)

        notice.suppressForThisVisit(isForEntry: true)
        #expect(notice.isSuppressedThisVisit)
        #expect(notice.entryVisit == .recording)
        notice.noteEntrySaved()
        #expect(notice.entryVisit == .saved)
        // 「发现新版本」仍然整次不弹
        #expect(notice.isSuppressedThisVisit)

        notice.endVisit()
        #expect(notice.entryVisit == .other)
        notice.suppressForThisVisit()
        notice.noteEntrySaved()
        #expect(notice.entryVisit == .other)
    }

    @Test("开发页预览的示例版本不会在回到前台时自动再弹")
    func doesNotRequeuePreviewRelease() async throws {
        let defaults = try Self.isolatedDefaults()
        let notice = Self.makeNotice(defaults: defaults, log: RequestLog(), remoteVersion: "1.2.0")
        // 先查一次记下查询时间，下一次判断不再查，示例版本留在内存里
        await notice.checkIfNeeded(now: Self.day(0))

        notice.presentPreview()
        notice.presentedRelease = nil
        notice.endVisit()

        await notice.checkIfNeeded(now: Self.day(0).addingTimeInterval(60))
        #expect(notice.pendingRelease == nil)
        #expect(notice.availableRelease?.version == AppStoreRelease.preview.version)
    }

    @Test("中途被取消不算查过：不记查询时间，同一次启动里再判断照常弹")
    func retriesAfterCancellation() async throws {
        let defaults = try Self.isolatedDefaults()
        let log = RequestLog()
        let notice = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")
        let check = Task { await notice.checkIfNeeded(after: .seconds(60), now: Self.day(0)) }
        check.cancel()
        await check.value
        #expect(log.count == 0)
        #expect(notice.pendingRelease == nil)
        #expect(!notice.isChecking)
        #expect(defaults.object(forKey: AppUpdateNotice.lastCheckedKey) == nil)

        await notice.checkIfNeeded(now: Self.day(0))
        #expect(notice.pendingRelease?.version == "1.3.0")
    }

    @Test("查询失败不记查询时间，下次再试")
    func retriesAfterFailure() async throws {
        let defaults = try Self.isolatedDefaults()
        let log = RequestLog()
        let failing = AppUpdateNotice(
            defaults: defaults,
            currentVersion: "1.2.0",
            bundleID: "top.yado1225.yadoA",
            countryCodes: ["cn"],
            fetch: { url in
                log.record(url)
                throw URLError(.notConnectedToInternet)
            },
            upgradePrompt: AppUpdatePrompt()
        )
        await failing.checkIfNeeded(now: Self.day(0))
        #expect(defaults.object(forKey: AppUpdateNotice.lastCheckedKey) == nil)

        let retry = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")
        await retry.checkIfNeeded(now: Self.day(0).addingTimeInterval(60))
        #expect(log.count == 2)
        #expect(retry.pendingRelease?.version == "1.3.0")
    }

    @Test("这次打开弹过 426 提示时不再叠一个新版本弹层；下次回到前台照常弹")
    func skipsWhenUpgradeRequiredAlreadyPrompted() async throws {
        let defaults = try Self.isolatedDefaults()
        let upgradePrompt = AppUpdatePrompt()
        upgradePrompt.present()
        let notice = Self.makeNotice(
            defaults: defaults,
            log: RequestLog(),
            remoteVersion: "1.3.0",
            upgradePrompt: upgradePrompt
        )
        await notice.checkIfNeeded(now: Self.day(0))
        #expect(notice.pendingRelease == nil)

        notice.endVisit()
        await notice.checkIfNeeded(now: Self.day(0).addingTimeInterval(60))
        #expect(notice.pendingRelease?.version == "1.3.0")
    }

    @Test("第一个店面查不到时查下一个")
    func fallsBackToNextStorefront() async throws {
        let defaults = try Self.isolatedDefaults()
        let log = RequestLog()
        let notice = AppUpdateNotice(
            defaults: defaults,
            currentVersion: "1.2.0",
            bundleID: "top.yado1225.yadoA",
            countryCodes: ["us", "cn"],
            fetch: { url in
                log.record(url)
                return url.absoluteString.contains("country=cn")
                    ? Self.lookupJSON(version: "1.3.0", notes: nil)
                    : Data(#"{"resultCount":0,"results":[]}"#.utf8)
            },
            upgradePrompt: AppUpdatePrompt()
        )
        await notice.checkIfNeeded(now: Self.day(0))
        #expect(log.count == 2)
        #expect(notice.pendingRelease?.version == "1.3.0")
    }

    // MARK: - 「我的」页的「新版本可用」

    @Test("有更新的版本时「我的」页一直显示，跳过了、下次启动不查也照样显示")
    func keepsAvailableReleaseUntilUpdated() async throws {
        let defaults = try Self.isolatedDefaults()
        let log = RequestLog()
        let first = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")
        #expect(first.availableRelease == nil)
        await first.checkIfNeeded(now: Self.day(0))
        #expect(first.availableRelease?.version == "1.3.0")
        let release = try #require(first.pendingRelease)
        first.presentPending()
        first.markShown(release, now: Self.day(0))
        first.skip(release)

        // 下次启动才过 1 小时，不查也能从上次的结果显示
        let nextLaunch = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")
        await nextLaunch.checkIfNeeded(now: Self.day(0).addingTimeInterval(60 * 60))
        #expect(log.count == 1)
        #expect(nextLaunch.pendingRelease == nil)
        #expect(nextLaunch.availableRelease?.version == "1.3.0")
        #expect(nextLaunch.availableRelease?.storeURL == release.storeURL)

        // 过了一天再查，跳过的版本不再弹，但这一行还在
        let later = Self.makeNotice(defaults: defaults, log: log, remoteVersion: "1.3.0")
        await later.checkIfNeeded(now: Self.day(2))
        #expect(later.pendingRelease == nil)
        #expect(later.availableRelease?.version == "1.3.0")
    }

    @Test("本机更新到 App Store 上的版本后不再显示「新版本可用」")
    func hidesAvailableReleaseAfterUpdating() async throws {
        let defaults = try Self.isolatedDefaults()
        let notice = Self.makeNotice(defaults: defaults, log: RequestLog(), remoteVersion: "1.3.0")
        await notice.checkIfNeeded(now: Self.day(0))
        #expect(notice.availableRelease != nil)

        let updated = AppUpdateNotice(
            defaults: defaults,
            currentVersion: "1.3.0",
            bundleID: "top.yado1225.yadoA",
            countryCodes: ["cn"],
            fetch: { _ in Self.lookupJSON(version: "1.3.0", notes: nil) },
            upgradePrompt: AppUpdatePrompt()
        )
        #expect(updated.availableRelease == nil)
    }

    @Test("426 提示弹过时不叠弹层，但「我的」页照样显示「新版本可用」")
    func showsAvailableReleaseEvenWhenUpgradePrompted() async throws {
        let defaults = try Self.isolatedDefaults()
        let upgradePrompt = AppUpdatePrompt()
        upgradePrompt.present()
        let notice = Self.makeNotice(
            defaults: defaults,
            log: RequestLog(),
            remoteVersion: "1.3.0",
            upgradePrompt: upgradePrompt
        )
        await notice.checkIfNeeded(now: Self.day(0))
        #expect(notice.pendingRelease == nil)
        #expect(notice.availableRelease?.version == "1.3.0")
    }

    @Test("App Store 上查不到本 App 时清掉之前的「新版本可用」")
    func clearsAvailableReleaseWhenNotFound() async throws {
        let defaults = try Self.isolatedDefaults()
        let first = Self.makeNotice(defaults: defaults, log: RequestLog(), remoteVersion: "1.3.0")
        await first.checkIfNeeded(now: Self.day(0))
        #expect(first.availableRelease != nil)

        let missing = AppUpdateNotice(
            defaults: defaults,
            currentVersion: "1.2.0",
            bundleID: "top.yado1225.yadoA",
            countryCodes: ["cn"],
            fetch: { _ in Data(#"{"resultCount":0,"results":[]}"#.utf8) },
            upgradePrompt: AppUpdatePrompt()
        )
        #expect(missing.availableRelease != nil)
        await missing.checkIfNeeded(now: Self.day(2))
        #expect(missing.availableRelease == nil)
        #expect(defaults.string(forKey: AppUpdateNotice.latestVersionKey) == nil)
    }

    // MARK: - 辅助

    /// 本机版本固定为 1.2.0、只查中国大陆店面的提示状态，查询返回指定版本。
    private static func makeNotice(
        defaults: UserDefaults,
        log: RequestLog,
        remoteVersion: String,
        upgradePrompt: AppUpdatePrompt? = nil
    ) -> AppUpdateNotice {
        AppUpdateNotice(
            defaults: defaults,
            currentVersion: "1.2.0",
            bundleID: "top.yado1225.yadoA",
            countryCodes: ["cn"],
            fetch: { url in
                log.record(url)
                return lookupJSON(version: remoteVersion, notes: "修复问题")
            },
            // 不碰 shared：别的测试会让 shared 弹过 426
            upgradePrompt: upgradePrompt ?? AppUpdatePrompt()
        )
    }

    /// 同上，但 App Store 上的版本号可以中途改，用来模拟 App 没关时发了新版。
    private static func makeNotice(defaults: UserDefaults, remote: RemoteVersion) -> AppUpdateNotice {
        AppUpdateNotice(
            defaults: defaults,
            currentVersion: "1.2.0",
            bundleID: "top.yado1225.yadoA",
            countryCodes: ["cn"],
            fetch: { _ in lookupJSON(version: remote.current, notes: nil) },
            upgradePrompt: AppUpdatePrompt()
        )
    }

    /// 一份查询结果 JSON。
    nonisolated private static func lookupJSON(version: String, notes: String?) -> Data {
        var result: [String: Any] = [
            "version": version,
            "trackViewUrl": "https://apps.apple.com/cn/app/id1234567890",
            "trackId": 1_234_567_890,
        ]
        if let notes {
            result["releaseNotes"] = notes
        }
        let payload: [String: Any] = ["resultCount": 1, "results": [result]]
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
    }

    /// 基准时间往后第几天。
    private static func day(_ offset: Int) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000).addingTimeInterval(TimeInterval(offset) * 24 * 60 * 60)
    }

    /// 每个用例独立的 UserDefaults。
    private static func isolatedDefaults() throws -> UserDefaults {
        let suiteName = "AppUpdateNoticeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }
}

/// 假的 App Store 版本号，可以中途改；查询闭包要求 Sendable，用锁保护。
nonisolated private final class RemoteVersion: @unchecked Sendable {
    private let lock = NSLock()
    private var version: String

    init(_ version: String) {
        self.version = version
    }

    /// 现在的版本号。
    var current: String {
        lock.withLock { version }
    }

    /// 换成新的版本号。
    func set(_ version: String) {
        lock.withLock { self.version = version }
    }
}

/// 记下假请求发了几次；查询闭包要求 Sendable，用锁保护。
private final class RequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    /// 已经发出的请求数。
    var count: Int {
        lock.withLock { urls.count }
    }

    /// 记一次请求。
    func record(_ url: URL) {
        lock.withLock { urls.append(url) }
    }
}
