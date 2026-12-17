import SwiftUI
import UIKit

/// 订阅服务的真实图标：先看本机的图标库名单（`SubscriptionIconCatalog`），名单里没有的按订阅名去 yado_ai 查
/// （服务端先查自己的图标库，再去 App Store 找，没有 App 的服务取官网图标），查到后替换列表里的分类图标。
/// 官网图标存在 yado_ai 上，App 从 AI 服务地址下载，不直接连官网。本机只记路径，用时按当前的 AI 服务地址补全。
///
/// - 只把订阅名和地区发给服务端，不发金额、日期等别的订阅信息；没登录、离线模式下不查，照旧显示分类图标。
/// - 结果按「地区 + 订阅名」记在本机 `UserDefaults`，不进 SwiftData、不同步：图标由名字推出来，
///   换台设备按名字再查一次就有，不用改本地库和同步协议。改了订阅名就按新名字重新查。
/// - 找到的 30 天后再核对一次（服务可能换图标，核对期间照旧显示旧图标），没找到的 1 天后再问（服务端补上图标后很快能看到；
///   服务端对没找到的名字会记几天，这期间再问不调模型），
///   服务端说「稍后再试」的不记、下次打开订阅页再问。
/// - 用户在长按菜单里点「图标不对」：本机马上换回分类图标并告诉服务端（服务端攒够几个人的报错会停用这个叫法）；
///   1 天后再问，服务端给的还是同一个图标就继续不显示，换了别的才显示；
///   管理员在说不对之后看过这个图标、认定没错（服务端给的 `reviewedAt` 晚于说不对的时刻）的，清掉「不对」照常显示。
/// - 按名字新查到（或换了）图标的订阅记进「刚找到的图标」，订阅页顶部说一声，点开可以逐个说不对，
///   见 `SubscriptionIconFindingRow`。点开过或过了 3 天就不再提。
/// - 图片走 `URLSession` 的默认缓存（Apple 图片 CDN 和 yado_ai 给的缓存期都很长），解码后的图片留在内存里。
@Observable
final class SubscriptionIconStore {
    /// 本机记下的一个名字的查询结果。
    nonisolated struct Entry: Codable, Equatable, Sendable {
        /// 图标地址；为 `nil` 表示服务端确认没有对得上的 App。
        let iconURL: URL?

        /// 查询的时刻，用来判断该不该再问一次。
        let checkedAt: Date

        /// 用户说过「图标不对」的图标地址；服务端再给同一个地址时也不显示。旧记录里没有这一项，读出来为 `nil`。
        var rejectedIconURL: URL? = nil

        /// 用户说「图标不对」的时刻：管理员在这之后看过同一个图标时清掉「不对」。
        /// 加这一项之前说的不对没有记时刻，读出来为 `nil`，管理员看过一次就清掉。
        var rejectedAt: Date? = nil

        /// 图标所属服务的官方名（App Store 上的 App 名或官网服务名）；旧记录、没找到时为 `nil`。
        var appName: String? = nil

        /// 图标取自官网时的官网（如「cursor.com」）；来自 App Store、旧记录时为 `nil`。
        var website: String? = nil

        /// 图标从哪来；没找到或不知道时为 `nil`。
        var source: SubscriptionIconSource? {
            SubscriptionIconSource(appName: appName, website: website)
        }

        /// 要显示的图标地址：没找到或被用户说过不对时为 `nil`。
        var visibleIconURL: URL? {
            guard let iconURL, iconURL != rejectedIconURL else { return nil }
            return iconURL
        }
    }

    /// App 里共用的一份：订阅概览票据、扇形卡叠、编辑页都读它。
    static let shared = SubscriptionIconStore()

    /// 本机记录所用的 `UserDefaults` 键。
    nonisolated static let storageKey = "subscription.serviceIcon.entries.v1"

    /// 找到图标的名字多久后再核对一次。
    nonisolated static let foundRecheckInterval: TimeInterval = 30 * 24 * 60 * 60

    /// 没找到图标（或用户说过不对）的名字多久后再问一次。
    nonisolated static let notFoundRecheckInterval: TimeInterval = 24 * 60 * 60

    /// 本机最多记多少个名字，超出时删最早查的。
    nonisolated static let maxEntries = 300

    /// 「刚找到的图标」所用的 `UserDefaults` 键。
    nonisolated static let recentFindsStorageKey = "subscription.serviceIcon.recentFinds.v1"

    /// 刚找到的图标在订阅页顶部提几天。
    nonisolated static let findNoticeInterval: TimeInterval = 3 * 24 * 60 * 60

    /// 「刚找到的图标」最多记几个。
    nonisolated static let maxRecentFinds = 20

    /// 按名字新查到（或换了）图标的一个订阅。
    nonisolated struct RecentFind: Codable, Equatable, Sendable {
        /// 本机记录的键，见 `cacheKey(name:region:)`。
        let key: String

        /// 查询时发出的订阅名（去掉了首尾空白）。
        let name: String

        /// 当时查到的图标地址，保持本机记录里的形式；用户说过不对或又换了图标后，这一条就不再提。
        let iconURL: URL

        /// 查到的时刻。
        let foundAt: Date

        /// 用户是否已经点开看过。
        var isSeen = false
    }

    /// 「图标不对」的撤销凭据：记着说不对之前的那条记录。
    nonisolated struct Rejection: Equatable, Sendable {
        /// 本机记录的键。
        let key: String

        /// 说不对之前的记录；之前没有（图标来自本机名单）时为 `nil`。
        let previous: Entry?
    }

    /// 已查过的名字，键见 `cacheKey(name:region:)`。
    private(set) var entries: [String: Entry]

    /// 按名字新查到图标的订阅，先查到的在前。
    private(set) var recentFinds: [RecentFind]

    /// 已下载并解码的图标，按图标地址存。
    private var images: [URL: UIImage] = [:]

    /// 正在下载的图标地址，避免同一张图同时下载几次。
    @ObservationIgnored private var loadingImageURLs: Set<URL> = []

    /// 是否正在向服务端查询，避免页面反复出现时并发查询。
    @ObservationIgnored private var isRefreshing = false

    /// 本机记录被清空的次数：查询途中清过数据时，查回来的结果整批丢掉。
    @ObservationIgnored private var generation = 0

    /// 保存记录的 `UserDefaults`。
    @ObservationIgnored private let defaults: UserDefaults

    /// 下载图标用的网络会话。
    @ObservationIgnored private let session: URLSession

    /// 本机的图标库名单。
    @ObservationIgnored private let catalog: SubscriptionIconCatalog

    /// 创建图标仓库并读出本机记录。
    ///
    /// - Parameters:
    ///   - defaults: 保存记录的 `UserDefaults`；测试可注入独立套件。
    ///   - session: 下载图标用的网络会话。
    ///   - catalog: 本机的图标库名单。
    init(defaults: UserDefaults = .standard, session: URLSession = .shared, catalog: SubscriptionIconCatalog = .shared) {
        self.defaults = defaults
        self.session = session
        self.catalog = catalog
        self.entries = Self.loadEntries(from: defaults)
        self.recentFinds = Self.loadRecentFinds(from: defaults)
    }

    // MARK: - 读取

    /// 某个订阅名要显示的图标地址；没查到、用户说过不对时为 `nil`。
    ///
    /// 服务端按名字查到过图标的以服务端为准；没查过或服务端说没有的，看本机名单里有没有。
    /// 用户说过不对的地址不管来自哪里都不显示。
    ///
    /// - Parameters:
    ///   - name: 订阅名。
    ///   - region: 地区代码，默认取 `AppRegion.code`。
    /// - Returns: 图标地址；官网图标已按当前的 AI 服务地址补全。
    func iconURL(forName name: String, region: String = SubscriptionIconStore.currentRegion) -> URL? {
        storedIconURL(forName: name, region: region).map { Self.resolvedIconURL($0) }
    }

    /// 某个订阅名要显示的图标地址，保持本机记录里的形式（官网图标只是路径，不补全）。
    ///
    /// 和「说过不对」的地址比对都用这个形式：换了服务器地区再查到同一个路径时也能认出来。
    ///
    /// - Parameters:
    ///   - name: 订阅名。
    ///   - region: 地区代码。
    /// - Returns: 记录形式的图标地址；没查到、用户说过不对时为 `nil`。
    private func storedIconURL(forName name: String, region: String) -> URL? {
        let entry = entries[Self.cacheKey(name: name, region: region)]
        if let found = entry?.iconURL {
            return found == entry?.rejectedIconURL ? nil : found
        }
        guard let listed = catalog.service(forName: name)?.iconURL, listed != entry?.rejectedIconURL else { return nil }
        return listed
    }

    /// 已下载好的图标；还没下载时为 `nil`。
    ///
    /// - Parameter url: 图标地址。
    /// - Returns: 解码后的图片。
    func image(for url: URL) -> UIImage? {
        images[url]
    }

    /// 某个订阅名的图标从哪来：按名字查到的看服务端给的说明，本机名单里的就是名单里那个 App。
    ///
    /// 说过不对之后也照样能取到，写意见反馈的草稿要用。
    ///
    /// - Parameters:
    ///   - name: 订阅名。
    ///   - region: 地区代码。
    /// - Returns: 来源；不知道时为 `nil`。
    func iconSource(forName name: String, region: String = SubscriptionIconStore.currentRegion) -> SubscriptionIconSource? {
        let entry = entries[Self.cacheKey(name: name, region: region)]
        if entry?.iconURL != nil {
            return entry?.source
        }
        return catalog.service(forName: name).flatMap { SubscriptionIconSource(appName: $0.name, website: nil) }
    }

    /// 订阅页顶部要提的「刚找到的图标」：没点开看过、3 天内找到、订阅还在、显示的还是当时那个图标。
    ///
    /// - Parameters:
    ///   - names: 当前全部订阅名。
    ///   - region: 地区代码。
    ///   - now: 当前时刻。
    /// - Returns: 要提的，先找到的在前。
    func findsToAnnounce(
        names: [String],
        region: String = SubscriptionIconStore.currentRegion,
        now: Date = .now
    ) -> [RecentFind] {
        let current = Set(names.map { Self.cacheKey(name: $0, region: region) })
        return recentFinds.filter { find in
            !find.isSeen
                && now.timeIntervalSince(find.foundAt) < Self.findNoticeInterval
                && current.contains(find.key)
                && entries[find.key]?.visibleIconURL == find.iconURL
        }
    }

    /// 用户点开看过了：这几个不再在订阅页顶部提。
    ///
    /// - Parameter keys: 看过的记录键。
    func markFindsSeen(_ keys: Set<String>) {
        guard recentFinds.contains(where: { keys.contains($0.key) && !$0.isSeen }) else { return }
        recentFinds = recentFinds.map { find in
            var find = find
            if keys.contains(find.key) {
                find.isSeen = true
            }
            return find
        }
        saveRecentFinds()
    }

    // MARK: - 查询与下载

    /// 把还没查过或该再问一次的订阅名发给服务端，记下结果。
    ///
    /// 失败（没网、没登录、服务端出错）时什么都不记、不提示，下次打开订阅页再试。
    ///
    /// - Parameters:
    ///   - names: 当前全部订阅名。
    ///   - region: 地区代码。
    ///   - api: 查询接口。
    ///   - now: 当前时刻，测试可注入。
    func refresh(names: [String], region: String, api: SubscriptionIconAPI, now: Date = .now) async {
        guard !isRefreshing else { return }
        // 本机名单里有、又没按名字查过的，不用再问服务端
        let pending = Self.namesNeedingLookup(names, region: region, entries: entries, now: now).filter { name in
            entries[Self.cacheKey(name: name, region: region)] != nil || catalog.service(forName: name) == nil
        }
        guard !pending.isEmpty else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        // 这里只收集本次查到的结果，网络都回来了再并进最新的记录：等待期间可能有人点了「图标不对」或清了数据
        let startGeneration = generation
        var results: [String: Entry] = [:]
        // 按发出的顺序记，「刚找到」的顺序和订阅列表一致
        var orderedKeys: [String] = []
        var sentNames: [String: String] = [:]
        // 管理员最近一次认定图标没错的时刻，用来清掉之前说的「不对」；不存进本机记录
        var reviewedTimes: [String: Date] = [:]
        for batch in pending.chunked(into: SubscriptionIconAPI.maxNamesPerRequest) {
            guard let icons = try? await api.lookup(names: batch, region: region) else { break }
            for icon in icons {
                let key = Self.cacheKey(name: icon.name, region: region)
                if sentNames.updateValue(icon.name, forKey: key) == nil {
                    orderedKeys.append(key)
                }
                switch icon.status {
                case .found:
                    // 地址不合法时当作没找到，避免反复查
                    // 官网图标只记路径，不记当时的服务器域名：换了服务器地区后按新地址补全
                    results[key] = Entry(
                        iconURL: icon.iconUrl.flatMap { Self.validatedIconURL($0, base: nil) },
                        checkedAt: now,
                        appName: icon.appName,
                        website: icon.website
                    )
                    reviewedTimes[key] = icon.reviewedDate
                case .notFound:
                    results[key] = Entry(iconURL: nil, checkedAt: now)
                case .retryLater, .unknown:
                    continue
                }
            }
        }
        guard generation == startGeneration else { return }
        var merged = entries
        var finds = recentFinds
        for key in orderedKeys {
            guard let result = results[key] else { continue }
            // 用户说过不对的地址一直记着：服务端还给同一个就继续不显示，除非管理员在那之后看过、认定没错
            let isRejectionCleared = Self.isRejectionCleared(
                entries[key],
                iconURL: result.iconURL,
                reviewedAt: reviewedTimes[key]
            )
            let entry = Entry(
                iconURL: result.iconURL,
                checkedAt: result.checkedAt,
                rejectedIconURL: isRejectionCleared ? nil : entries[key]?.rejectedIconURL,
                rejectedAt: isRejectionCleared ? nil : entries[key]?.rejectedAt,
                appName: result.appName,
                website: result.website
            )
            merged[key] = entry
            // 这个名字原来显示的图标（含本机名单里的）和现在的不一样，才算新找到
            if let name = sentNames[key],
               let found = entry.visibleIconURL,
               found != storedIconURL(forName: name, region: region) {
                finds.removeAll { $0.key == key }
                finds.append(RecentFind(key: key, name: name, iconURL: found, foundAt: now))
            }
        }
        if merged != entries {
            entries = Self.trimmed(merged)
            saveEntries()
        }
        let trimmedFinds = Self.trimmedFinds(finds, now: now)
        if trimmedFinds != recentFinds {
            recentFinds = trimmedFinds
            saveRecentFinds()
        }
    }

    /// 用户点了「图标不对」：本机马上换回分类图标，再告诉服务端；告诉失败也不影响本机，不提示。
    ///
    /// 记下被否掉的地址并把查询时刻改成现在，1 天后再问服务端，换了别的图标才显示。
    ///
    /// - Parameters:
    ///   - name: 订阅名。
    ///   - region: 地区代码。
    ///   - api: 报错接口。
    ///   - now: 当前时刻，测试可注入。
    func reportWrongIcon(
        name: String,
        region: String = SubscriptionIconStore.currentRegion,
        api: SubscriptionIconAPI,
        now: Date = .now
    ) async {
        guard rejectIcon(name: name, region: region, now: now) != nil else { return }
        try? await api.report(name: name.trimmingCharacters(in: .whitespacesAndNewlines), region: region)
    }

    /// 只在本机说不对：马上换回分类图标，不告诉服务端。「刚找到的图标」清单里用，关上清单时再统一报告，中途可以撤销。
    ///
    /// - Parameters:
    ///   - name: 订阅名。
    ///   - region: 地区代码。
    ///   - now: 当前时刻，测试可注入。
    /// - Returns: 撤销凭据；这个名字本来就没显示图标时为 `nil`。
    @discardableResult
    func rejectIcon(
        name: String,
        region: String = SubscriptionIconStore.currentRegion,
        now: Date = .now
    ) -> Rejection? {
        let key = Self.cacheKey(name: name, region: region)
        guard let url = storedIconURL(forName: name, region: region) else { return nil }
        let previous = entries[key]
        // 来源留着：写意见反馈的草稿要说现在用的是哪个图标
        let source = iconSource(forName: name, region: region)
        entries[key] = Entry(
            iconURL: url,
            checkedAt: now,
            rejectedIconURL: url,
            rejectedAt: now,
            appName: source?.appName,
            website: source?.website
        )
        saveEntries()
        return Rejection(key: key, previous: previous)
    }

    /// 撤销本机的「不对」：记录恢复成说不对之前的样子。
    ///
    /// - Parameter rejection: `rejectIcon` 给的凭据。
    func undoRejection(_ rejection: Rejection) {
        entries[rejection.key] = rejection.previous
        saveEntries()
    }

    /// 下载并解码一张图标；已有或正在下载时直接返回，失败时保持显示分类图标。
    ///
    /// - Parameter url: 图标地址。
    func loadImage(for url: URL) async {
        guard images[url] == nil, !loadingImageURLs.contains(url) else { return }
        loadingImageURLs.insert(url)
        defer { loadingImageURLs.remove(url) }

        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let image = UIImage(data: data) else { return }
        images[url] = image
    }

    // MARK: - 清除

    /// 清空本机记录：清除本地数据时调用，订阅都删了，订阅名也不该留在本机。
    ///
    /// - Parameter defaults: 保存记录的 `UserDefaults`。
    static func clear(in defaults: UserDefaults) {
        defaults.removeObject(forKey: storageKey)
        defaults.removeObject(forKey: recentFindsStorageKey)
        if defaults === UserDefaults.standard {
            shared.generation += 1
            shared.entries = [:]
            shared.recentFinds = []
            shared.images = [:]
        }
    }

    // MARK: - 规则（纯函数，便于测试）

    /// 当前地区代码：手机地区（开发包可模拟），取不到时按美区。
    nonisolated static var currentRegion: String {
        AppRegion.code ?? "US"
    }

    /// 本机记录的键：地区加上归一化的订阅名（去首尾空白、连续空白合成一个、小写）。
    ///
    /// - Parameters:
    ///   - name: 订阅名。
    ///   - region: 地区代码。
    /// - Returns: 键；订阅名为空时也有值，但不会被查询。
    nonisolated static func cacheKey(name: String, region: String) -> String {
        let normalized = name
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .lowercased()
        return "\(region.uppercased())|\(normalized)"
    }

    /// 一条记录是不是该再问一次：没查过、找到的过了 30 天、没找到或被用户说过不对的过了 1 天。
    ///
    /// - Parameters:
    ///   - entry: 本机记录。
    ///   - now: 当前时刻。
    /// - Returns: 该查时为 `true`。
    nonisolated static func needsLookup(_ entry: Entry?, now: Date) -> Bool {
        guard let entry else { return true }
        let interval = entry.visibleIconURL == nil ? notFoundRecheckInterval : foundRecheckInterval
        return now.timeIntervalSince(entry.checkedAt) >= interval
    }

    /// 服务端这次给的图标能不能清掉之前说的「不对」：给的就是说过不对的那个地址，且管理员在说不对之后看过、认定没错。
    ///
    /// 给的是别的地址时不用清（本来就会显示）；没说过不对、管理员没看过、看在说不对之前的都不清。
    /// 没记说不对时刻的旧记录，管理员看过就清。
    ///
    /// - Parameters:
    ///   - entry: 本机原来的记录。
    ///   - iconURL: 服务端这次给的图标地址（记录形式）。
    ///   - reviewedAt: 服务端给的管理员最近一次认定图标没错的时刻。
    /// - Returns: 该清掉时为 `true`。
    nonisolated static func isRejectionCleared(_ entry: Entry?, iconURL: URL?, reviewedAt: Date?) -> Bool {
        guard let rejected = entry?.rejectedIconURL, let iconURL, iconURL == rejected, let reviewedAt else { return false }
        return reviewedAt > (entry?.rejectedAt ?? .distantPast)
    }

    /// 从全部订阅名里挑出要发给服务端的：去空白、按归一化后的名字去重、只留该查的。
    ///
    /// - Parameters:
    ///   - names: 全部订阅名。
    ///   - region: 地区代码。
    ///   - entries: 本机记录。
    ///   - now: 当前时刻。
    /// - Returns: 要查的订阅名（去掉首尾空白），保持原顺序。
    nonisolated static func namesNeedingLookup(
        _ names: [String],
        region: String,
        entries: [String: Entry],
        now: Date
    ) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = cacheKey(name: trimmed, region: region)
            guard seen.insert(key).inserted, needsLookup(entries[key], now: now) else { continue }
            result.append(trimmed)
        }
        return result
    }

    /// yado_ai 上官网图标的路径前缀，和服务端一致。
    nonisolated static let ownImagePathPrefix = "/v1/yadoa/subscription-icons/images/"

    /// 只认两种地址，和服务端的核对一致：https 的 Apple 图片 CDN 地址；
    /// 或 yado_ai 上的官网图标路径（`ownImagePathPrefix` 加 32 位十六进制的文件名），按 AI 服务地址补全。
    ///
    /// - Parameters:
    ///   - value: 服务端返回的地址。
    ///   - base: 补全官网图标路径用的 AI 服务地址，默认当前环境、当前服务器地区的；
    ///     为 `nil` 时官网图标保持路径原样（不带域名的相对地址），用于存进本机记录。
    /// - Returns: 合格的地址；否则为 `nil`。
    nonisolated static func validatedIconURL(_ value: String, base: URL? = AuthConfig.aiServiceURL) -> URL? {
        if value.hasPrefix(ownImagePathPrefix) {
            let file = value.dropFirst(ownImagePathPrefix.count)
            guard file.wholeMatch(of: #/[0-9a-f]{32}\.(png|jpg)/#) != nil else { return nil }
            guard let base else { return URL(string: value) }
            return URL(string: value, relativeTo: base)?.absoluteURL
        }
        guard let url = URL(string: value),
              url.scheme == "https",
              let host = url.host(),
              host.hasSuffix(".mzstatic.com") else { return nil }
        return url
    }

    /// 把本机记录里的图标地址补成能下载的地址：官网图标只记了路径，按 AI 服务地址补全；
    /// 其他地址（Apple 图片 CDN、已带域名的旧记录）原样返回。
    ///
    /// - Parameters:
    ///   - url: 本机记录里的图标地址。
    ///   - base: 补全用的 AI 服务地址，默认当前环境、当前服务器地区的。
    /// - Returns: 补全后的地址。
    nonisolated static func resolvedIconURL(_ url: URL, base: URL = AuthConfig.aiServiceURL) -> URL {
        guard url.host() == nil, url.relativeString.hasPrefix(ownImagePathPrefix) else { return url }
        return URL(string: url.relativeString, relativeTo: base)?.absoluteURL ?? url
    }

    /// 超出条数上限时删掉最早查的记录。
    ///
    /// - Parameter entries: 全部记录。
    /// - Returns: 不超过 `maxEntries` 条的记录。
    nonisolated static func trimmed(_ entries: [String: Entry]) -> [String: Entry] {
        guard entries.count > maxEntries else { return entries }
        let kept = entries
            .sorted { $0.value.checkedAt > $1.value.checkedAt }
            .prefix(maxEntries)
        return Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }

    /// 去掉过了提示期的「刚找到」，最多留 `maxRecentFinds` 个最近的。
    ///
    /// - Parameters:
    ///   - finds: 全部「刚找到」，先找到的在前。
    ///   - now: 当前时刻。
    /// - Returns: 留下的，顺序不变。
    nonisolated static func trimmedFinds(_ finds: [RecentFind], now: Date) -> [RecentFind] {
        let fresh = finds.filter { now.timeIntervalSince($0.foundAt) < findNoticeInterval }
        return Array(fresh.suffix(maxRecentFinds))
    }

    // MARK: - 持久化

    /// 从 `UserDefaults` 读出记录；没有或读不出来时为空。
    private static func loadEntries(from defaults: UserDefaults) -> [String: Entry] {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return decoded
    }

    /// 把记录写回 `UserDefaults`。
    private func saveEntries() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    /// 从 `UserDefaults` 读出「刚找到的图标」；没有或读不出来时为空。
    private static func loadRecentFinds(from defaults: UserDefaults) -> [RecentFind] {
        guard let data = defaults.data(forKey: recentFindsStorageKey),
              let decoded = try? JSONDecoder().decode([RecentFind].self, from: data) else { return [] }
        return decoded
    }

    /// 把「刚找到的图标」写回 `UserDefaults`。
    private func saveRecentFinds() {
        guard let data = try? JSONEncoder().encode(recentFinds) else { return }
        defaults.set(data, forKey: Self.recentFindsStorageKey)
    }
}

/// yado_ai 的订阅图标接口：`POST /v1/yadoa/subscription-icons/lookup` 查图标、`/report` 报告图标不对，
/// `GET /catalog` 下载图标库名单。
///
/// 不扣点：服务端先查自己的图标库，查不到再去 App Store 搜、必要时问模型认名字，费用由服务端承担。
nonisolated struct SubscriptionIconAPI: Sendable {
    /// 一次最多查几个名字，与服务端一致。
    static let maxNamesPerRequest = 20

    /// 单次请求的超时时长：库里没有的名字服务端要搜 App Store、可能还要问模型，在后台查，不赶时间。
    static let requestTimeout: TimeInterval = 30

    /// 服务端对一个名字的回答。
    enum Status: String, Decodable, Sendable {
        /// 找到了图标。
        case found
        /// 确认没有对得上的 App。
        case notFound = "not_found"
        /// 这次没查，下次再问。
        case retryLater = "retry_later"
        /// 以后服务端新增的状态，按「下次再问」处理。
        case unknown

        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Status(rawValue: raw) ?? .unknown
        }
    }

    /// 一个名字的查询结果。
    struct Icon: Decodable, Sendable {
        /// 请求里的订阅名（服务端去掉了首尾空白）。
        let name: String
        /// 查询状态。
        let status: Status
        /// 找到时的图标地址。
        let iconUrl: String?
        /// 找到时服务的官方名；旧版服务端没有这一项。
        let appName: String?
        /// 图标取自官网时的官网（如「cursor.com」）；来自 App Store 或旧版服务端时为 `nil`。
        let website: String?
        /// 管理员最近一次认定这个图标没错的时刻（ISO 8601）；没人看过、没找到或旧版服务端时为 `nil`。
        let reviewedAt: String?

        /// `reviewedAt` 解析成时刻；格式不对时为 `nil`（当作没人看过）。
        var reviewedDate: Date? {
            reviewedAt.flatMap(SubscriptionIconAPI.parseTimestamp)
        }
    }

    /// 服务端时刻的格式：带毫秒的 UTC ISO 8601（如 `2026-12-17T03:32:54.717Z`）。
    ///
    /// `ISO8601DateFormatter` 可以跨线程共用。
    nonisolated(unsafe) private static let fractionalTimestampFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// 不带毫秒的 ISO 8601，兜底用。
    nonisolated(unsafe) private static let plainTimestampFormatter = ISO8601DateFormatter()

    /// 解析服务端给的 ISO 8601 时刻，带不带毫秒都认。
    ///
    /// - Parameter value: 时刻字符串。
    /// - Returns: 时刻；格式不对时为 `nil`。
    static func parseTimestamp(_ value: String) -> Date? {
        fractionalTimestampFormatter.date(from: value) ?? plainTimestampFormatter.date(from: value)
    }

    /// 查询失败的原因；调用方一律静默忽略。
    enum Failure: Error {
        /// 没登录或登录过期。
        case notSignedIn
        /// 网络错误、非 200 响应或响应不符合契约。
        case unavailable
    }

    /// 查询请求体。
    private struct RequestBody: Encodable {
        let names: [String]
        let region: String
    }

    /// 报错请求体。
    private struct ReportBody: Encodable {
        let name: String
        /// 查图标时用的地区：名字不在服务端的库里时，服务端记进「没找到」给管理员看要用。
        let region: String
    }

    /// 响应体。
    private struct ResponseBody: Decodable {
        let icons: [Icon]
    }

    /// 名单里的一个服务，原样存进本机名单文件。
    struct CatalogService: Codable, Equatable, Sendable {
        /// 正式名称。
        let name: String
        /// 128px 图标地址，用之前要按 `SubscriptionIconStore.validatedIconURL` 核对。
        let iconUrl: String
        /// 分类的原始值；服务端不知道时为 `nil`。
        let category: String?
        /// 归一化后的叫法，正式名称的在前。
        let keys: [String]
    }

    /// 下载名单的响应。
    struct CatalogResponse: Decodable, Sendable {
        /// 名单的版本号。
        let version: String
        /// 为 `true` 时手上那份就是最新的，`services` 为空。
        let isUnchanged: Bool
        /// 服务，越常见的越靠前。
        let services: [CatalogService]
    }

    /// AI 服务地址（不含路径）。
    let endpoint: URL

    /// 网络会话。
    let session: URLSession

    /// 获取 AI 服务 access token 的动作。
    let accessToken: @Sendable () async throws -> String

    /// 创建接口。
    ///
    /// - Parameters:
    ///   - endpoint: AI 服务地址；默认当前环境、当前服务器地区的地址。
    ///   - session: 网络会话。
    ///   - accessToken: 获取 access token 的动作。
    init(
        endpoint: URL = AuthConfig.aiServiceURL,
        session: URLSession = .shared,
        accessToken: @escaping @Sendable () async throws -> String
    ) {
        self.endpoint = endpoint
        self.session = session
        self.accessToken = accessToken
    }

    /// 查一批订阅名的图标。
    ///
    /// - Parameters:
    ///   - names: 订阅名，不超过 `maxNamesPerRequest` 个。
    ///   - region: 两位地区代码。
    /// - Returns: 每个名字的结果。
    /// - Throws: `Failure`。
    func lookup(names: [String], region: String) async throws -> [Icon] {
        let data = try await post(path: "v1/yadoa/subscription-icons/lookup", body: RequestBody(names: names, region: region))
        guard let body = try? JSONDecoder().decode(ResponseBody.self, from: data) else {
            throw Failure.unavailable
        }
        return body.icons
    }

    /// 报告某个订阅显示的图标不对。
    ///
    /// - Parameters:
    ///   - name: 订阅名。
    ///   - region: 查图标时用的地区代码。
    /// - Throws: `Failure`。
    func report(name: String, region: String) async throws {
        _ = try await post(path: "v1/yadoa/subscription-icons/report", body: ReportBody(name: name, region: region))
    }

    /// 下载图标库名单。
    ///
    /// - Parameter version: 手上那份的版本号；没有时为 `nil`。
    /// - Returns: 名单，或「没变」。
    /// - Throws: `Failure`。
    func catalog(version: String?) async throws -> CatalogResponse {
        var url = endpoint.appending(path: "v1/yadoa/subscription-icons/catalog")
        if let version {
            url.append(queryItems: [URLQueryItem(name: "version", value: version)])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let data = try await send(request)
        guard let body = try? JSONDecoder().decode(CatalogResponse.self, from: data) else {
            throw Failure.unavailable
        }
        return body
    }

    /// 带登录凭证发一个 JSON POST 请求，返回 200 响应的正文。
    ///
    /// - Parameters:
    ///   - path: 接口路径。
    ///   - body: 请求体。
    /// - Returns: 响应正文。
    /// - Throws: 见 `send(_:)`。
    private func post(path: String, body: some Encodable) async throws -> Data {
        var request = URLRequest(url: endpoint.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(body)
        return try await send(request)
    }

    /// 带上登录凭证、版本号和超时发出请求，返回 200 响应的正文。
    ///
    /// - Parameter original: 已设好地址、方法和请求体的请求。
    /// - Returns: 响应正文。
    /// - Throws: 拿不到 access token 时为 `Failure.notSignedIn`，网络错误或非 200 时为 `Failure.unavailable`。
    private func send(_ original: URLRequest) async throws -> Data {
        let token: String
        do {
            token = try await accessToken()
        } catch {
            throw Failure.notSignedIn
        }
        var request = original
        request.timeoutInterval = Self.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        AppVersion.apply(to: &request)

        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure.unavailable
        }
        return data
    }
}

/// 订阅的服务图标：查到真实 App 图标时显示圆角图标，否则显示传入的分类图标。
///
/// 离线模式下一律显示分类图标，不去下载图片。图标只是装饰，读屏不念；整行变淡、选中态等由外层处理。
struct SubscriptionServiceIcon<Fallback: View>: View {
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?

    /// 显示哪个图标：按订阅名查，或由调用方直接给地址（编辑页要先隐藏用户说不对的图标）。
    private enum Source {
        /// 按订阅名查。
        case name(String)
        /// 直接给地址；为 `nil` 时显示分类图标。
        case url(URL?)
    }

    /// 图标来源。
    private let source: Source

    /// 图标边长。
    private let size: CGFloat

    /// 图标出现时是否像盖章一样落下（编辑页认出服务时用）；列表里不动。
    private let animatesArrival: Bool

    /// 没有真实图标时显示的分类图标。
    private let fallback: Fallback

    /// 按订阅名显示服务图标。
    ///
    /// - Parameters:
    ///   - name: 订阅名。
    ///   - size: 图标边长。
    ///   - fallback: 没有真实图标时显示的分类图标。
    init(name: String, size: CGFloat, @ViewBuilder fallback: () -> Fallback) {
        source = .name(name)
        self.size = size
        animatesArrival = false
        self.fallback = fallback()
    }

    /// 显示给定地址的图标。
    ///
    /// - Parameters:
    ///   - iconURL: 图标地址；为 `nil` 时显示分类图标。
    ///   - size: 图标边长。
    ///   - animatesArrival: 图标出现、消失时是否带盖章似的动画。
    ///   - fallback: 没有真实图标时显示的分类图标。
    init(iconURL: URL?, size: CGFloat, animatesArrival: Bool = false, @ViewBuilder fallback: () -> Fallback) {
        source = .url(iconURL)
        self.size = size
        self.animatesArrival = animatesArrival
        self.fallback = fallback()
    }

    var body: some View {
        let store = SubscriptionIconStore.shared
        let url = resolvedURL(store: store)
        let image = url.flatMap { store.image(for: $0) }
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)

        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(shape)
                    // 白底图标放在纸色背景上要有一道细边才看得出轮廓
                    .overlay { shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5) }
                    .transition(animatesArrival ? .subscriptionIconStamp : .identity)
            } else {
                fallback
                    .transition(animatesArrival ? .opacity.combined(with: .scale(scale: 0.7)) : .identity)
            }
        }
        // 盖章：先放大、略歪着出现，压下去时稍微回弹再落定
        .animation(animatesArrival ? .spring(response: 0.42, dampingFraction: 0.58) : nil, value: image)
        .accessibilityHidden(true)
        .task(id: url) {
            if let url {
                await store.loadImage(for: url)
            }
        }
    }

    /// 要显示的图标地址：离线模式下不显示。
    private func resolvedURL(store: SubscriptionIconStore) -> URL? {
        guard privacyAgreement?.allowsNetwork ?? true else { return nil }
        switch source {
        case .name(let name):
            return store.iconURL(forName: name)
        case .url(let url):
            return url
        }
    }
}

private extension AnyTransition {
    /// 图标像盖章一样落下：从放大、略歪、透明到原样；消失时缩小淡出。
    static var subscriptionIconStamp: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: SubscriptionIconStampModifier(progress: 0),
                identity: SubscriptionIconStampModifier(progress: 1)
            ),
            removal: .opacity.combined(with: .scale(scale: 0.82))
        )
    }
}

/// 盖章动画的一帧：`progress` 从 0 到 1，弹簧动画越过 1 时略微压扁再回弹。
private struct SubscriptionIconStampModifier: ViewModifier {
    /// 动画进度。
    let progress: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(1 + 0.22 * (1 - progress))
            .rotationEffect(.degrees(-5 * (1 - progress)))
            .opacity(min(1, max(0, progress * 1.6)))
    }
}

/// 订阅行长按菜单里的「图标不对」：只在这一行显示着真实 App 图标时出现。
///
/// 点了本机马上换回分类图标，再在后台告诉服务端；没登录时只在本机换回。
/// 订阅页接着问要不要去意见反馈，见 `subscriptionWrongIconFollowUp()`。
struct SubscriptionWrongIconButton: View {
    @Environment(\.locale) private var locale
    @Environment(AuthStore.self) private var authStore: AuthStore?
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?
    @Environment(\.subscriptionWrongIconFollowUp) private var followUp

    /// 订阅名。
    let name: String

    var body: some View {
        // 离线模式下行里显示的是分类图标，没有可以说不对的
        if privacyAgreement?.allowsNetwork ?? true, SubscriptionIconStore.shared.iconURL(forName: name) != nil {
            Button {
                report()
            } label: {
                Label(AccountLocalization.string("subscription.action.wrong_icon", locale: locale), systemImage: "flag")
            }
        }
    }

    /// 本机换回分类图标并告诉服务端；在订阅页里再问一句要不要去意见反馈。
    private func report() {
        let authStore = authStore
        let api = SubscriptionIconAPI(accessToken: {
            guard let authStore else { throw SubscriptionIconAPI.Failure.notSignedIn }
            return try await authStore.accessTokenForAIService()
        })
        // 先记下图标从哪来，草稿里要写现在用的是哪个图标
        let source = SubscriptionIconStore.shared.iconSource(forName: name)
        Task {
            await SubscriptionIconStore.shared.reportWrongIcon(name: name, api: api)
        }
        followUp?(name: name, source: source)
    }
}

private extension Array {
    /// 按固定大小切成几段，最后一段可能不满。
    ///
    /// - Parameter size: 每段大小，必须大于 0。
    /// - Returns: 切好的段。
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
