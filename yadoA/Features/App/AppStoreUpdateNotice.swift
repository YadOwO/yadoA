import Foundation
import Observation
import SwiftUI
import UIKit

/// App Store 上的一个版本：「发现新版本」弹层要显示的内容。
nonisolated struct AppStoreRelease: Equatable, Identifiable, Sendable {
    /// 营销版本号，例如 `1.2.0`。
    let version: String

    /// 这个版本的更新说明（App Store Connect 里填的「此版本的新增内容」）；没填时为 nil，弹层不显示这一段。
    let releaseNotes: String?

    /// App Store 产品页地址，「前往 App Store 更新」打开它。
    let storeURL: URL

    /// 用版本号区分。
    var id: String { version }

    /// 「开发」页预览弹层用的示例版本，不联网。
    static let preview = AppStoreRelease(
        version: "9.9.0",
        releaseNotes: "· 豆架：一天一颗豆，一个月一罐\n· 1 月有新年特别版的罐子\n· 月度报告可以分享成图片\n· 记过账的账户也能永久删除\n· 银行卡可以更换所属银行",
        storeURL: URL(string: "https://apps.apple.com/")!
    )
}

/// 向 App Store 查询本 App 最新版本：用 Bundle ID 调 iTunes Lookup 接口，不需要 App Store 数字 ID。
///
/// 接口按店面（国家 / 地区）返回结果，App 没在某个店面上架时那个店面查不到；
/// 先查系统地区对应的店面，查不到再查 `fallbackCountryCodes` 里的店面。
nonisolated enum AppStoreLookup {
    /// 系统地区的店面查不到时再试的店面：首发不上中国大陆店面，美国是主要店面。
    static let fallbackCountryCodes = ["us"]

    /// 单次查询的超时时间；查不到就算了，不影响使用。
    static let timeout: TimeInterval = 10

    /// 拼出查询地址。
    ///
    /// - Parameters:
    ///   - bundleID: 本 App 的 Bundle ID。
    ///   - countryCode: 两位店面代码（小写），例如 `us`。
    /// - Returns: iTunes Lookup 接口地址。
    static func url(bundleID: String, countryCode: String) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "country", value: countryCode),
        ]
        return components?.url
    }

    /// 依次要查的店面：先系统地区，再兜底店面，去重。
    ///
    /// - Parameter region: 系统地区，通常取 `AppRegion.locale.region`；不是两位国家代码时跳过。
    static func countryCodes(region: Locale.Region?) -> [String] {
        var codes: [String] = []
        if let identifier = region?.identifier, identifier.count == 2, identifier.allSatisfy(\.isLetter) {
            codes.append(identifier.lowercased())
        }
        for code in fallbackCountryCodes where !codes.contains(code) {
            codes.append(code)
        }
        return codes
    }

    /// 解析查询结果。
    ///
    /// - Parameter data: 接口返回的 JSON。
    /// - Returns: 查到的版本；这个店面没有本 App，或缺版本号、产品页地址时为 nil。
    /// - Throws: 返回的不是约定格式的 JSON 时抛出 `DecodingError`。
    static func parse(_ data: Data) throws -> AppStoreRelease? {
        let response = try JSONDecoder().decode(LookupResponse.self, from: data)
        guard let result = response.results.first,
              let version = result.version?.trimmingCharacters(in: .whitespacesAndNewlines), !version.isEmpty,
              let urlString = result.trackViewUrl, let storeURL = URL(string: urlString)
        else { return nil }
        let notes = result.releaseNotes?.trimmingCharacters(in: .whitespacesAndNewlines)
        return AppStoreRelease(
            version: version,
            releaseNotes: notes?.isEmpty == false ? notes : nil,
            storeURL: storeURL
        )
    }

    /// 比较两个营销版本号：按点分段逐段比数字，位数不同时缺的段当 0（`1.2` 与 `1.2.0` 相同）。
    ///
    /// - Parameters:
    ///   - candidate: App Store 上的版本号。
    ///   - current: 本机安装的版本号。
    /// - Returns: `candidate` 比 `current` 新时为 true；任一方为空时为 false。
    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let lhs = components(of: candidate)
        let rhs = components(of: current)
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    /// 依次查各店面，返回第一个查到的版本。
    ///
    /// - Parameters:
    ///   - bundleID: 本 App 的 Bundle ID。
    ///   - countryCodes: 依次要查的店面。
    ///   - fetch: 发请求取回数据，测试可以替换。
    /// - Returns: 查到的版本；各店面都没有本 App 时为 nil。
    /// - Throws: 网络出错或返回格式不对时抛出，调用方据此不记录「已检查」，下次打开再试。
    static func latestRelease(
        bundleID: String,
        countryCodes: [String],
        fetch: @Sendable (URL) async throws -> Data
    ) async throws -> AppStoreRelease? {
        for code in countryCodes {
            guard let url = url(bundleID: bundleID, countryCode: code) else { continue }
            let data = try await fetch(url)
            if let release = try parse(data) {
                return release
            }
        }
        return nil
    }

    /// 默认的请求方式：不用缓存，超时 `timeout` 秒，非 200 当作出错。
    ///
    /// - Parameter url: 查询地址。
    /// - Returns: 响应数据。
    /// - Throws: 网络错误，或 HTTP 状态码不是 200 时的 `URLError(.badServerResponse)`。
    @concurrent
    static func fetch(_ url: URL) async throws -> Data {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    /// 版本号按点拆成数字；某段不是数字时取它开头的数字部分，没有就当 0。
    private static func components(of version: String) -> [Int] {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return trimmed.split(separator: ".", omittingEmptySubsequences: false).map { part in
            Int(part.prefix { $0.isASCII && $0.isNumber }) ?? 0
        }
    }

    /// iTunes Lookup 接口的返回，只取用到的字段。
    nonisolated private struct LookupResponse: Decodable {
        let results: [LookupResult]
    }

    /// 查询结果里的一个 App。
    nonisolated private struct LookupResult: Decodable {
        let version: String?
        let releaseNotes: String?
        let trackViewUrl: String?
    }
}

/// 「发现新版本」提示的全局状态：每次打开 App（冷启动，或从后台回到前台）都看一次要不要弹，有比本机新的版本时弹出说明。
///
/// - 和 `AppUpdatePrompt`（接口返回 426、必须更新）不同，这里只是告知，关掉后照常使用。
/// - 不能只在冷启动时看：App 常常一直留在后台，几天都是同一个进程，只看一次就会一直弹不出来。
///   退到后台算这次打开结束（`endVisit()`），下次回到前台重新判断。
/// - 本机没更新前每次打开都可能弹：弹出过一次后 `remindInterval`（3 天）内不再弹，点「跳过这个版本」后这个版本不再弹，
///   出了更新的版本照常弹。隔 `checkInterval`（6 小时）才再查一次 App Store，没查的那几次用上次查到的结果；
///   查询失败或中途被打断不计数，下次打开再试。
/// - 从小组件、控制中心按钮、截图记账、外部链接打开 App 的那次不弹（`suppressForThisVisit()`），免得挡住记账；切走再正常打开就恢复。
/// - 只在允许联网（同意了隐私政策或不需要同意的地区）、首次引导和同意卡都结束后才查，见 `AppUpdateNoticeModifier`。
/// - 查到后先记为待弹（`pendingRelease`），等界面上没有别的弹层（记账页、聊天页、登录页、426 提示等）时才真正弹出：
///   弹层挂在根视图上，别的弹层还开着时 SwiftUI 弹不出来，这个版本会就此错过。
/// - 查到的产品页地址存下来，426 提示里没有配置 App Store 数字 ID 时也能跳转。
/// - 查到的版本号也存下来：只要本机还没更新，「我的」页底部就一直显示「新版本可用」（`availableRelease`），不受「只弹一次」限制。
@MainActor
@Observable
final class AppUpdateNotice {
    /// 应用内唯一的提示通道。
    static let shared = AppUpdateNotice()

    /// 上次查询成功的时间的存储键。
    nonisolated static let lastCheckedKey = "appUpdate.notice.lastCheckedAt"

    /// 用户点了「跳过这个版本」的版本号的存储键。
    nonisolated static let skippedVersionKey = "appUpdate.notice.skippedVersion"

    /// 弹层下次可以再弹的时间的存储键；弹出时记为 `remindInterval` 之后。
    nonisolated static let remindAfterKey = "appUpdate.notice.remindAfter"

    /// 旧版「每个版本只弹一次」记下的版本号的存储键；现在不用了，启动时清掉。
    nonisolated static let legacyNotifiedVersionKey = "appUpdate.notice.notifiedVersion"

    /// 上次查到的 App Store 产品页地址的存储键。
    nonisolated static let storeURLKey = "appUpdate.notice.storeURL"

    /// 上次查到的 App Store 版本号的存储键；隔几小时才查一次，没查的那几次靠它显示「有新版本」和弹层。
    nonisolated static let latestVersionKey = "appUpdate.notice.latestVersion"

    /// 上次查到的更新说明的存储键；没查的那几次弹层也能显示说明。
    nonisolated static let releaseNotesKey = "appUpdate.notice.releaseNotes"

    /// 弹出一次后，隔多久才再弹：3 天。
    nonisolated static let remindInterval: TimeInterval = 3 * 24 * 60 * 60

    /// 两次查询的最短间隔：6 小时。苹果的查询接口自己还有最长一天的缓存，这里再隔太久，发版后要很晚才提醒得到。
    nonisolated static let checkInterval: TimeInterval = 6 * 60 * 60

    /// 正在弹出的新版本；为 nil 时不显示弹层。
    var presentedRelease: AppStoreRelease?

    /// App Store 上比本机新的版本，「我的」页底部据此显示「新版本可用 · 前往更新」，弹层也弹它；没有更新的版本时为 nil。
    ///
    /// 「我的」页这一行不管弹没弹过、跳没跳过、426 提示有没有出过，只要还没更新就一直显示。
    /// 启动时从上次查到的版本号、更新说明和产品页地址算出来，本机更新到这个版本后自然消失。
    private(set) var availableRelease: AppStoreRelease?

    /// 已经查到、还没弹出的新版本：等界面上没有别的弹层时由 `presentPending()` 弹出；没有待弹的版本时为 nil。
    private(set) var pendingRelease: AppStoreRelease?

    /// 正在进行的判断有几个：切走又马上回来时，被取消的上一个可能还没收尾，新的已经开始，所以用计数。
    private var activeCheckCount = 0

    /// 正在判断要不要弹（含开头的等待和等网络返回）；截图记账介绍等它有结论再决定弹不弹，免得先弹介绍、查到新版本后又接着弹一层。
    ///
    /// 判断一直没开始（不允许联网、UI 自动化）时保持 false，介绍照常走自己的流程。
    var isChecking: Bool { activeCheckCount > 0 }

    /// 这次打开是从小组件、控制中心按钮、截图记账或外部链接来的：退到后台之前不弹。截图记账介绍（`ScreenshotIntroNotice`）也看它。
    private(set) var isSuppressedThisVisit = false

    /// 这次打开是不是专门来记一笔的。
    enum EntryVisit: Equatable {
        /// 不是。
        case other

        /// 点控制中心按钮或小组件来记一笔，还没记上。
        case recording

        /// 来记的那一笔已经记上了。
        case saved
    }

    /// 这次打开是不是专门来记一笔的。公告看它：记的时候不打扰，记上以后再弹（`AnnouncementModifier`）；「发现新版本」仍然整次不弹。
    private(set) var entryVisit: EntryVisit = .other

    /// 426「需要更新」提示是在之前某次打开时弹的：只有弹出它的那次打开不再叠「发现新版本」，之后照常弹。
    private var isUpgradePromptFromEarlierVisit = false

    /// 本次启动已经弹过「发现新版本」：截图记账介绍这次就不接着弹了，免得连弹两层。
    private(set) var hasPresentedThisLaunch = false

    /// 保存查询时间、查到的版本、跳过的版本、下次可弹的时间和产品页地址。
    private let defaults: UserDefaults

    /// 本机安装的营销版本号。
    private let currentVersion: String

    /// 本 App 的 Bundle ID；dev 包的 Bundle ID 没有上架，查不到结果，不会弹。
    private let bundleID: String?

    /// 依次要查的店面。
    private let countryCodes: [String]

    /// 发请求取回数据。
    private let fetch: @Sendable (URL) async throws -> Data

    /// 426「需要更新」提示；它这次打开弹过时不再叠一个。nil 时用 `AppUpdatePrompt.shared`。
    private let upgradePrompt: AppUpdatePrompt?

    /// 创建提示状态。
    ///
    /// - Parameters:
    ///   - defaults: 保存状态的存储，测试传入隔离实例。
    ///   - currentVersion: 本机营销版本号。
    ///   - bundleID: 本 App 的 Bundle ID。
    ///   - countryCodes: 依次要查的店面；nil 时按系统地区和兜底店面生成。
    ///   - fetch: 发请求取回数据，测试可以替换。
    ///   - upgradePrompt: 426「需要更新」提示，测试传入独立实例；nil 时用 `AppUpdatePrompt.shared`。
    init(
        defaults: UserDefaults = .standard,
        currentVersion: String = AppVersion.marketingVersion,
        bundleID: String? = Bundle.main.bundleIdentifier,
        countryCodes: [String]? = nil,
        fetch: @escaping @Sendable (URL) async throws -> Data = { try await AppStoreLookup.fetch($0) },
        upgradePrompt: AppUpdatePrompt? = nil
    ) {
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.bundleID = bundleID
        self.countryCodes = countryCodes ?? AppStoreLookup.countryCodes(region: AppRegion.locale.region)
        self.fetch = fetch
        self.upgradePrompt = upgradePrompt
        defaults.removeObject(forKey: Self.legacyNotifiedVersionKey)
        if let version = defaults.string(forKey: Self.latestVersionKey),
           let storeURL = defaults.url(forKey: Self.storeURLKey) {
            availableRelease = Self.newerRelease(
                AppStoreRelease(
                    version: version,
                    releaseNotes: defaults.string(forKey: Self.releaseNotesKey),
                    storeURL: storeURL
                ),
                currentVersion: currentVersion
            )
        }
    }

    /// 查到的版本比本机新时原样返回，否则为 nil。
    ///
    /// - Parameters:
    ///   - release: App Store 上的版本。
    ///   - currentVersion: 本机营销版本号。
    private static func newerRelease(_ release: AppStoreRelease, currentVersion: String) -> AppStoreRelease? {
        AppStoreLookup.isVersion(release.version, newerThan: currentVersion) ? release : nil
    }

    /// 上次查到的 App Store 产品页地址；还没查到过时为 nil。
    var storeURL: URL? {
        defaults.url(forKey: Self.storeURLKey)
    }

    /// 需要时查一次 App Store，再看要不要弹：有比本机新的版本、没被跳过、不在 3 天的间隔里，就记为待弹（`pendingRelease`），
    /// 由调用方挑没有别的弹层的时候弹出。
    ///
    /// 每次打开 App 都会调用，可以重复调；距上次查询成功不到 `checkInterval` 时不查 App Store，用上次查到的结果。
    /// 这次打开已经弹过 426 提示，或是从小组件、截图记账等打开的，不弹。
    /// 所在的 Task 中途被取消（切到后台、弹出登录页）时不下结论，下次调用重新判断。
    ///
    /// - Parameters:
    ///   - delay: 先等多久再判断，让启动动画走完；等的时候 `isChecking` 已经是 true。
    ///   - now: 当前时间，测试可以指定。
    func checkIfNeeded(after delay: Duration = .zero, now: Date = .now) async {
        activeCheckCount += 1
        // 各条返回路径（含提前 return）都要减掉；待弹的版本在返回前已经记好，等的一方看到 false 时 pendingRelease 已就位
        defer { activeCheckCount -= 1 }
        if delay > .zero {
            try? await Task.sleep(for: delay)
        }
        guard !Task.isCancelled else { return }
        await refreshFromAppStoreIfDue(now: now)
        guard !Task.isCancelled else { return }

        // 重新判断：上次记下的待弹版本可能已经过时
        pendingRelease = nil
        let isUpgradePromptedThisVisit = (upgradePrompt ?? .shared).hasPrompted && !isUpgradePromptFromEarlierVisit
        guard let release = availableRelease,
              // 「开发」页的示例版本只在点预览时弹出，从不自动排队
              release != .preview,
              presentedRelease == nil,
              !isSuppressedThisVisit,
              defaults.string(forKey: Self.skippedVersionKey) != release.version,
              !isUpgradePromptedThisVisit
        else { return }
        if let remindAfter = defaults.object(forKey: Self.remindAfterKey) as? Date, now < remindAfter {
            return
        }
        pendingRelease = release
    }

    /// 距上次查询成功超过 `checkInterval` 时查一次 App Store，更新 `availableRelease` 和存下的结果。
    ///
    /// - Parameter now: 当前时间。
    private func refreshFromAppStoreIfDue(now: Date) async {
        if let lastChecked = defaults.object(forKey: Self.lastCheckedKey) as? Date,
           now.timeIntervalSince(lastChecked) < Self.checkInterval {
            return
        }
        guard let bundleID, !currentVersion.isEmpty else { return }

        let release: AppStoreRelease?
        do {
            release = try await AppStoreLookup.latestRelease(bundleID: bundleID, countryCodes: countryCodes, fetch: fetch)
        } catch {
            // 网络不通、格式不对或中途被取消：不记查询时间，下次打开再试；这次用上次查到的结果
            return
        }
        defaults.set(now, forKey: Self.lastCheckedKey)
        guard let release else {
            // 各店面都查不到（下架等）：不再提示有新版本；产品页地址留着给 426 提示用
            defaults.removeObject(forKey: Self.latestVersionKey)
            defaults.removeObject(forKey: Self.releaseNotesKey)
            availableRelease = nil
            return
        }
        defaults.set(release.storeURL, forKey: Self.storeURLKey)
        defaults.set(release.version, forKey: Self.latestVersionKey)
        defaults.set(release.releaseNotes, forKey: Self.releaseNotesKey)
        availableRelease = Self.newerRelease(release, currentVersion: currentVersion)
    }

    /// 这次打开是从小组件、控制中心按钮、截图记账或外部链接来的：这次不弹，已经待弹的也撤掉；切走再正常打开照常弹。
    ///
    /// - Parameter isForEntry: 是不是专门来记一笔的；是的话公告等记上以后再弹。
    func suppressForThisVisit(isForEntry: Bool = false) {
        isSuppressedThisVisit = true
        entryVisit = isForEntry ? .recording : .other
        pendingRelease = nil
    }

    /// 用户刚记上一笔（说的、手动填的都算）。
    func noteEntrySaved() {
        guard entryVisit == .recording else { return }
        entryVisit = .saved
    }

    /// 这次打开已经弹过公告：不再弹，下次打开重新判断。
    func postponeToNextVisit() {
        pendingRelease = nil
    }

    /// App 从前台退到后台，这次打开结束：「这次不弹」到此为止，待弹的版本也撤掉，下次回到前台重新判断。
    ///
    /// 要在退到后台时调用，不能等回到前台：点小组件回来时，跳转可能比「已回到前台」先到，那时再清会把刚记下的「这次不弹」清掉。
    func endVisit() {
        isSuppressedThisVisit = false
        entryVisit = .other
        isUpgradePromptFromEarlierVisit = (upgradePrompt ?? .shared).hasPrompted
        pendingRelease = nil
    }

    /// 弹出待弹的新版本；没有待弹的版本时什么也不做。
    func presentPending() {
        guard let pendingRelease else { return }
        self.pendingRelease = nil
        presentedRelease = pendingRelease
        hasPresentedThisLaunch = true
    }

    /// 弹层真正显示出来时调用：`remindInterval`（3 天）内不再弹。点「前往更新」「稍后提醒」或下滑关掉都按这个来。
    ///
    /// - Parameters:
    ///   - release: 正在显示的版本。
    ///   - now: 当前时间，测试可以指定。
    func markShown(_ release: AppStoreRelease, now: Date = .now) {
        guard release != .preview else { return }
        defaults.set(now.addingTimeInterval(Self.remindInterval), forKey: Self.remindAfterKey)
    }

    /// 「跳过这个版本」：这个版本不再弹，出了更新的版本照常弹；「我的」页的「新版本可用」照旧显示。
    ///
    /// 同时清掉 `markShown` 记下的 3 天等待：被跳过的版本由 `skippedVersionKey` 拦着，等待期只会让随后出的更新版本被延后提醒。
    ///
    /// - Parameter release: 要跳过的版本。
    func skip(_ release: AppStoreRelease) {
        guard release != .preview else { return }
        defaults.set(release.version, forKey: Self.skippedVersionKey)
        defaults.removeObject(forKey: Self.remindAfterKey)
    }

    /// 「开发」页预览：用示例版本弹出弹层，同时让「我的」页底部出现「新版本可用」那一行（重启 App 后消失）；不联网、不记录。
    func presentPreview() {
        presentedRelease = .preview
        availableRelease = .preview
    }
}

/// 在应用根视图上挂「发现新版本」弹层，并在每次打开 App（冷启动、从后台回到前台）时判断一次要不要弹。
///
/// 允许联网、首次引导和隐私政策同意卡都结束后才查；UI 自动化（`--ui-testing-in-memory`）下不查，免得弹层挡住用例。
/// 查到新版本时如果界面上正开着别的弹层，每隔几秒看一次，等它们都关掉再弹。
struct AppUpdateNoticeModifier: ViewModifier {
    /// 启动动画和引导收尾的过渡要多久；等它们走完再判断，弹层不和它们抢。
    private static let settleDelay: Duration = .seconds(2)

    @Environment(\.scenePhase) private var scenePhase

    /// 全局提示状态。
    @State private var notice = AppUpdateNotice.shared

    /// App 是否在前台：变为 active 时为 true，退到后台才为 false。
    ///
    /// 下拉通知中心、面容 ID 这类短暂的 inactive 不算离开，免得反复重来。
    @State private var isInForeground = false

    /// 现在能不能查：允许联网，而且首次引导、同意卡和登录页都不在屏幕上。
    let canCheck: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase, initial: true) { _, phase in
                switch phase {
                case .active:
                    isInForeground = true
                case .background:
                    // 只有真的从前台离开才算这次打开结束：在后台被拉起时一开始就是 background，那时「这次不弹」可能刚记下
                    guard isInForeground else { return }
                    isInForeground = false
                    notice.endVisit()
                default:
                    break
                }
            }
            // 回到前台、或 canCheck 变回 true 时重新判断一次；切到后台或 canCheck 变 false 时取消
            .task(id: CheckTrigger(canCheck: canCheck, isInForeground: isInForeground)) {
                guard canCheck, isInForeground, !LaunchPopupTiming.isUITesting else { return }
                await notice.checkIfNeeded(after: Self.settleDelay)
                // 查到时用户可能已经打开了记账页、聊天页等弹层，从根视图弹不出来：等它们都关掉再弹
                while notice.pendingRelease != nil, !Task.isCancelled {
                    // 公告先弹；弹过公告，这次就不再叠一个
                    if AnnouncementStore.shared.hasPresentedThisVisit {
                        notice.postponeToNextVisit()
                        break
                    }
                    if !AnnouncementStore.shared.isDeciding, LaunchPopupTiming.isScreenFree {
                        notice.presentPending()
                        break
                    }
                    try? await Task.sleep(for: LaunchPopupTiming.retryInterval)
                }
            }
            .sheet(item: $notice.presentedRelease) { release in
                AppUpdateAvailableSheet(
                    release: release,
                    onSkip: { notice.skip(release) },
                    onClose: { notice.presentedRelease = nil }
                )
                .onAppear { notice.markShown(release) }
            }
    }

    /// 重新判断的触发条件：任何一项变化都取消上一次、重新来。
    private struct CheckTrigger: Equatable {
        /// 现在能不能查。
        let canCheck: Bool

        /// App 是否在前台。
        let isInForeground: Bool
    }
}

/// 「发现新版本」弹层：版本号、更新说明，以及「前往 App Store 更新」「稍后提醒」「跳过这个版本」。
///
/// 高度跟着内容走，一打开三个按钮都看得到；更新说明很长或字号很大、一屏放不下时，弹层最高到整屏，里面可以滚动；颜色都用系统语义色，浅色、深色外观自动适配。
struct AppUpdateAvailableSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL

    /// 要介绍的版本。
    let release: AppStoreRelease

    /// 「跳过这个版本」：记下跳过，之后由 `onClose` 关掉弹层。
    var onSkip: () -> Void = {}

    /// 关闭弹层。
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            header

            if let notes = release.releaseNotes {
                releaseNotes(notes)
            }

            actions
        }
        .lightConsentSheet()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("app-update-notice")
    }

    /// 品牌图标、标题和版本号。
    private var header: some View {
        VStack(spacing: 12) {
            Image("BrandMark")
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)

            Text(text("appUpdate.notice.title"))
                .font(.system(.title3, design: .serif, weight: .semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            Text(String(format: text("appUpdate.notice.version"), locale: locale, release.version))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    /// 「更新内容」和 App Store 上填的说明。
    ///
    /// - Parameter notes: 更新说明。
    private func releaseNotes(_ notes: String) -> some View {
        LedgerCard(seed: 211) {
            VStack(alignment: .leading, spacing: 8) {
                Text(text("appUpdate.notice.notes"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(notes)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .ledgerCardRow()
        }
    }

    /// 去更新、稍后提醒和跳过这个版本。
    private var actions: some View {
        VStack(spacing: 12) {
            Button(text("appUpdate.notice.update")) {
                openURL(release.storeURL)
                onClose()
            }
            .buttonStyle(InkCapsuleButtonStyle())
            .accessibilityIdentifier("app-update-notice-update")

            Button(text("appUpdate.notice.later")) {
                onClose()
            }
            .font(.body)
            .foregroundStyle(.secondary)
            .frame(minHeight: 44)
            .accessibilityIdentifier("app-update-notice-later")

            Button(text("appUpdate.notice.skip")) {
                onSkip()
                onClose()
            }
            .font(.footnote)
            .foregroundStyle(.tertiary)
            .frame(minHeight: 44)
            .accessibilityIdentifier("app-update-notice-skip")
        }
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

#Preview {
    Color.clear
        .sheet(isPresented: .constant(true)) {
            AppUpdateAvailableSheet(release: .preview) {}
        }
}
