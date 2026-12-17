import Foundation
import Testing
@testable import yadoA

/// 订阅服务图标：本机记录的键、什么时候再问、要查哪些名字、图标地址核对，向 yado_ai 查询并记下结果，「图标不对」，
/// 以及「刚找到的图标」和带去意见反馈的草稿。
@Suite("订阅服务图标")
@MainActor
struct SubscriptionIconStoreTests {
    /// 测试用的地区。
    private static let region = "CN"

    /// 测试用的当前时刻。
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// 一天的秒数。
    private static let day: TimeInterval = 24 * 60 * 60

    /// 测试用的图标地址。
    private static let iconURLString = "https://is1-ssl.mzstatic.com/image/thumb/a/AppIcon.png/128x128bb.png"

    /// 服务端返回的三种结果：找到、没找到、稍后再试。
    private static let mixedResponse = Data(
        #"{"icons":[{"name":"Netflix","status":"found","iconUrl":"https://is1-ssl.mzstatic.com/image/thumb/a/AppIcon.png/128x128bb.png","appName":"Netflix"},{"name":"健身房","status":"not_found","iconUrl":null,"appName":null},{"name":"Spotify","status":"retry_later","iconUrl":null,"appName":null}]}"#.utf8
    )

    /// App 发出的请求体。
    private struct SentBody: Decodable {
        let names: [String]
        let region: String
    }

    /// 每个测试一个独立的 `UserDefaults` 套件。
    private static func makeDefaults() throws -> UserDefaults {
        let name = "SubscriptionIconStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// 没有任何服务的本机名单，免得读到测试宿主里真的名单文件。
    private static func makeCatalog() throws -> SubscriptionIconCatalog {
        try SubscriptionIconCatalogTests.makeCatalog(services: [])
    }

    /// 连到桩服务的查询接口。
    private static func makeAPI(endpoint: URL) -> SubscriptionIconAPI {
        SubscriptionIconAPI(endpoint: endpoint, session: StubURLProtocol.makeSession(), accessToken: { "ai-token" })
    }

    @Test("记录的键：去首尾空白、合并空白、小写，按地区分开")
    func cacheKeyNormalizesName() {
        #expect(SubscriptionIconStore.cacheKey(name: "  ChatGPT   Plus ", region: "cn") == "CN|chatgpt plus")
        #expect(SubscriptionIconStore.cacheKey(name: "chatgpt plus", region: "CN") == "CN|chatgpt plus")
        #expect(
            SubscriptionIconStore.cacheKey(name: "Netflix", region: "US")
                != SubscriptionIconStore.cacheKey(name: "Netflix", region: "JP")
        )
    }

    @Test("该不该再问：没查过要问；找到的 30 天后、没找到的 1 天后再问")
    func needsLookupFollowsRecheckIntervals() {
        let url = URL(string: Self.iconURLString)
        let found29 = SubscriptionIconStore.Entry(iconURL: url, checkedAt: Self.now.addingTimeInterval(-29 * Self.day))
        let found30 = SubscriptionIconStore.Entry(iconURL: url, checkedAt: Self.now.addingTimeInterval(-30 * Self.day))
        let missingHours = SubscriptionIconStore.Entry(iconURL: nil, checkedAt: Self.now.addingTimeInterval(-23 * 60 * 60))
        let missingDay = SubscriptionIconStore.Entry(iconURL: nil, checkedAt: Self.now.addingTimeInterval(-Self.day))

        #expect(SubscriptionIconStore.needsLookup(nil, now: Self.now))
        #expect(!SubscriptionIconStore.needsLookup(found29, now: Self.now))
        #expect(SubscriptionIconStore.needsLookup(found30, now: Self.now))
        #expect(!SubscriptionIconStore.needsLookup(missingHours, now: Self.now))
        #expect(SubscriptionIconStore.needsLookup(missingDay, now: Self.now))
    }

    @Test("要查的名字：去掉空名和首尾空白，按归一化去重，跳过还不用再问的")
    func namesNeedingLookupDedupes() {
        let netflixKey = SubscriptionIconStore.cacheKey(name: "Netflix", region: Self.region)
        let entries = [netflixKey: SubscriptionIconStore.Entry(iconURL: nil, checkedAt: Self.now)]

        let names = SubscriptionIconStore.namesNeedingLookup(
            ["Netflix", " ", "ChatGPT Plus", "chatgpt  plus", " Spotify "],
            region: Self.region,
            entries: entries,
            now: Self.now
        )

        let expected: [String] = ["ChatGPT Plus", "Spotify"]
        #expect(names == expected)
    }

    @Test("图标地址只认 https 的 Apple 图片 CDN")
    func validatesIconURL() {
        #expect(SubscriptionIconStore.validatedIconURL(Self.iconURLString) != nil)
        #expect(SubscriptionIconStore.validatedIconURL("http://is1-ssl.mzstatic.com/a.png") == nil)
        #expect(SubscriptionIconStore.validatedIconURL("https://evil.example.com/a.png") == nil)
        #expect(SubscriptionIconStore.validatedIconURL("https://mzstatic.com.evil.example/a.png") == nil)
    }

    @Test("官网图标：yado_ai 上的图片路径按 AI 服务地址补全，路径和文件名不对的不认")
    func validatesOwnImagePath() {
        let base = URL(string: "https://ai-api.yado1225.top")!
        let file = String(repeating: "ab", count: 16) + ".png"

        let url = SubscriptionIconStore.validatedIconURL("/v1/yadoa/subscription-icons/images/\(file)", base: base)

        #expect(url?.absoluteString == "https://ai-api.yado1225.top/v1/yadoa/subscription-icons/images/\(file)")

        // 存进本机记录的形式只有路径，用时再按当前的 AI 服务地址补全
        let stored: URL? = SubscriptionIconStore.validatedIconURL("/v1/yadoa/subscription-icons/images/\(file)", base: nil)
        #expect(stored?.relativeString == "/v1/yadoa/subscription-icons/images/\(file)")
        let storedPath: URL = URL(string: "/v1/yadoa/subscription-icons/images/\(file)")!
        let resolved: URL = SubscriptionIconStore.resolvedIconURL(storedPath, base: base)
        #expect(resolved.absoluteString == "https://ai-api.yado1225.top/v1/yadoa/subscription-icons/images/\(file)")
        let appStoreIcon: URL = URL(string: Self.iconURLString)!
        let resolvedAppStoreIcon: URL = SubscriptionIconStore.resolvedIconURL(appStoreIcon, base: base)
        #expect(resolvedAppStoreIcon == appStoreIcon)
        #expect(SubscriptionIconStore.validatedIconURL("/v1/yadoa/subscription-icons/images/../../secret.png", base: base) == nil)
        #expect(SubscriptionIconStore.validatedIconURL("/v1/yadoa/subscription-icons/images/\(file)?x=1", base: base) == nil)
        #expect(SubscriptionIconStore.validatedIconURL("/v1/other/\(file)", base: base) == nil)
        #expect(SubscriptionIconStore.validatedIconURL("https://evil.example.com/v1/yadoa/subscription-icons/images/\(file)", base: base) == nil)
    }

    @Test("超出上限时删掉最早查的记录")
    func trimmedDropsOldestEntries() {
        var entries: [String: SubscriptionIconStore.Entry] = [:]
        for index in 0...SubscriptionIconStore.maxEntries {
            entries["CN|name-\(index)"] = SubscriptionIconStore.Entry(
                iconURL: nil,
                checkedAt: Self.now.addingTimeInterval(TimeInterval(index))
            )
        }

        let trimmed = SubscriptionIconStore.trimmed(entries)

        #expect(trimmed.count == SubscriptionIconStore.maxEntries)
        #expect(trimmed["CN|name-0"] == nil)
        #expect(trimmed["CN|name-\(SubscriptionIconStore.maxEntries)"] != nil)
    }

    @Test("查询：找到的记地址，没找到的记空，稍后再试的不记；只发名字和地区，记录写进 UserDefaults")
    func refreshRecordsResults() async throws {
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Self.mixedResponse)
        let defaults = try Self.makeDefaults()
        let store = SubscriptionIconStore(defaults: defaults, session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())

        await store.refresh(
            names: ["Netflix", "健身房", "Spotify"],
            region: Self.region,
            api: Self.makeAPI(endpoint: endpoint),
            now: Self.now
        )

        #expect(store.iconURL(forName: "netflix", region: Self.region)?.absoluteString == Self.iconURLString)
        let gymKey = SubscriptionIconStore.cacheKey(name: "健身房", region: Self.region)
        #expect(store.entries[gymKey] == SubscriptionIconStore.Entry(iconURL: nil, checkedAt: Self.now))
        #expect(store.entries[SubscriptionIconStore.cacheKey(name: "Spotify", region: Self.region)] == nil)

        let reloaded = SubscriptionIconStore(defaults: defaults, catalog: try Self.makeCatalog())
        #expect(reloaded.iconURL(forName: "Netflix", region: Self.region)?.absoluteString == Self.iconURLString)

        let requests = StubURLProtocol.recordedRequests(for: endpoint)
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/v1/yadoa/subscription-icons/lookup")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer ai-token")
        let bodyData = try #require(request.httpBody)
        let sent = try JSONDecoder().decode(SentBody.self, from: bodyData)
        let expectedNames: [String] = ["Netflix", "健身房", "Spotify"]
        #expect(sent.names == expectedNames)
        #expect(sent.region == Self.region)
    }

    @Test("都查过且没到再问的时候：不发请求")
    func refreshSkipsWhenNothingPending() async throws {
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Self.mixedResponse)
        let store = SubscriptionIconStore(defaults: try Self.makeDefaults(), session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())
        let api = Self.makeAPI(endpoint: endpoint)

        await store.refresh(names: ["Netflix", "健身房"], region: Self.region, api: api, now: Self.now)
        // 没找到的「健身房」1 天后才再问，半天后还不用
        await store.refresh(
            names: ["Netflix", "健身房"],
            region: Self.region,
            api: api,
            now: Self.now.addingTimeInterval(Self.day / 2)
        )

        #expect(StubURLProtocol.recordedRequests(for: endpoint).count == 1)
    }

    @Test("服务端出错：什么都不记，下次再问")
    func refreshIgnoresFailures() async throws {
        let endpoint = StubURLProtocol.register(statusCode: 503)
        let defaults = try Self.makeDefaults()
        let store = SubscriptionIconStore(defaults: defaults, session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())

        await store.refresh(names: ["Netflix"], region: Self.region, api: Self.makeAPI(endpoint: endpoint), now: Self.now)

        #expect(store.entries.isEmpty)
        #expect(defaults.data(forKey: SubscriptionIconStore.storageKey) == nil)
    }

    @Test("用户说过不对的图标：不显示，按没找到的间隔 1 天后再问")
    func rejectedIconIsHiddenAndRecheckedAfterOneDay() {
        let url = URL(string: Self.iconURLString)
        let rejected = SubscriptionIconStore.Entry(iconURL: url, checkedAt: Self.now, rejectedIconURL: url)
        let otherIcon = SubscriptionIconStore.Entry(
            iconURL: URL(string: "https://is1-ssl.mzstatic.com/image/thumb/b/AppIcon.png/128x128bb.png"),
            checkedAt: Self.now,
            rejectedIconURL: url
        )

        #expect(rejected.visibleIconURL == nil)
        #expect(otherIcon.visibleIconURL != nil)
        #expect(!SubscriptionIconStore.needsLookup(rejected, now: Self.now.addingTimeInterval(23 * 60 * 60)))
        #expect(SubscriptionIconStore.needsLookup(rejected, now: Self.now.addingTimeInterval(Self.day)))
    }

    @Test("旧版本存的记录没有「说过不对」这一项也能读出来")
    func decodesEntriesWithoutRejectedURL() throws {
        let defaults = try Self.makeDefaults()
        let key = SubscriptionIconStore.cacheKey(name: "Netflix", region: Self.region)
        let legacy = #"{"\#(key)":{"iconURL":"\#(Self.iconURLString)","checkedAt":0}}"#
        defaults.set(Data(legacy.utf8), forKey: SubscriptionIconStore.storageKey)

        let store = SubscriptionIconStore(defaults: defaults, catalog: try Self.makeCatalog())

        #expect(store.iconURL(forName: "Netflix", region: Self.region)?.absoluteString == Self.iconURLString)
    }

    @Test("点「图标不对」：本机马上不显示并存下来，向服务端报告订阅名；报告失败也照样不显示")
    func reportWrongIconHidesLocallyAndReports() async throws {
        let lookupEndpoint = StubURLProtocol.register(statusCode: 200, body: Self.mixedResponse)
        let reportEndpoint = StubURLProtocol.register(statusCode: 200, body: Data(#"{"isRecorded":true}"#.utf8))
        let failingEndpoint = StubURLProtocol.register(statusCode: 503)
        let defaults = try Self.makeDefaults()
        let store = SubscriptionIconStore(defaults: defaults, session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())
        await store.refresh(names: ["Netflix"], region: Self.region, api: Self.makeAPI(endpoint: lookupEndpoint), now: Self.now)

        await store.reportWrongIcon(name: " Netflix ", region: Self.region, api: Self.makeAPI(endpoint: reportEndpoint), now: Self.now)

        #expect(store.iconURL(forName: "Netflix", region: Self.region) == nil)
        let reloaded = SubscriptionIconStore(defaults: defaults, catalog: try Self.makeCatalog())
        #expect(reloaded.iconURL(forName: "Netflix", region: Self.region) == nil)
        let requests = StubURLProtocol.recordedRequests(for: reportEndpoint)
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/v1/yadoa/subscription-icons/report")
        let bodyData = try #require(request.httpBody)
        let sent = try JSONDecoder().decode([String: String].self, from: bodyData)
        #expect(sent == ["name": "Netflix", "region": Self.region])

        // 已经不显示了：再点也不会再报
        await store.reportWrongIcon(name: "Netflix", region: Self.region, api: Self.makeAPI(endpoint: failingEndpoint), now: Self.now)
        #expect(StubURLProtocol.recordedRequests(for: failingEndpoint).isEmpty)
    }

    @Test("说过不对之后再问：服务端还给同一个图标就继续不显示，换了别的才显示")
    func refreshKeepsRejectionUntilIconChanges() async throws {
        let lookupEndpoint = StubURLProtocol.register(statusCode: 200, body: Self.mixedResponse)
        let reportEndpoint = StubURLProtocol.register(statusCode: 503)
        let newIcon = "https://is1-ssl.mzstatic.com/image/thumb/b/AppIcon.png/128x128bb.png"
        let changedEndpoint = StubURLProtocol.register(
            statusCode: 200,
            body: Data(#"{"icons":[{"name":"Netflix","status":"found","iconUrl":"\#(newIcon)","appName":"Netflix"}]}"#.utf8)
        )
        let store = SubscriptionIconStore(defaults: try Self.makeDefaults(), session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())
        await store.refresh(names: ["Netflix"], region: Self.region, api: Self.makeAPI(endpoint: lookupEndpoint), now: Self.now)
        await store.reportWrongIcon(name: "Netflix", region: Self.region, api: Self.makeAPI(endpoint: reportEndpoint), now: Self.now)

        let weekLater = Self.now.addingTimeInterval(7 * Self.day)
        await store.refresh(names: ["Netflix"], region: Self.region, api: Self.makeAPI(endpoint: lookupEndpoint), now: weekLater)
        #expect(store.iconURL(forName: "Netflix", region: Self.region) == nil)

        let twoWeeksLater = Self.now.addingTimeInterval(14 * Self.day)
        await store.refresh(names: ["Netflix"], region: Self.region, api: Self.makeAPI(endpoint: changedEndpoint), now: twoWeeksLater)
        #expect(store.iconURL(forName: "Netflix", region: Self.region)?.absoluteString == newIcon)
    }

    /// 服务端给同一个图标、带着管理员看过的时刻的响应。
    private static func reviewedResponse(reviewedAt: String) -> Data {
        Data(#"{"icons":[{"name":"Netflix","status":"found","iconUrl":"\#(iconURLString)","appName":"Netflix","website":null,"reviewedAt":"\#(reviewedAt)"}]}"#.utf8)
    }

    @Test("清掉「不对」的规则：同一个图标、管理员在说不对之后看过才清；没记时刻的旧记录看过就清")
    func rejectionClearedOnlyByLaterReview() throws {
        let url = try #require(URL(string: Self.iconURLString))
        let other = try #require(URL(string: "https://is1-ssl.mzstatic.com/image/thumb/b/AppIcon.png/128x128bb.png"))
        let rejected = SubscriptionIconStore.Entry(iconURL: url, checkedAt: Self.now, rejectedIconURL: url, rejectedAt: Self.now)
        let legacy = SubscriptionIconStore.Entry(iconURL: url, checkedAt: Self.now, rejectedIconURL: url)
        let notRejected = SubscriptionIconStore.Entry(iconURL: url, checkedAt: Self.now)
        let later = Self.now.addingTimeInterval(60)
        let earlier = Self.now.addingTimeInterval(-60)

        #expect(SubscriptionIconStore.isRejectionCleared(rejected, iconURL: url, reviewedAt: later))
        #expect(!SubscriptionIconStore.isRejectionCleared(rejected, iconURL: url, reviewedAt: earlier))
        #expect(!SubscriptionIconStore.isRejectionCleared(rejected, iconURL: url, reviewedAt: nil))
        #expect(!SubscriptionIconStore.isRejectionCleared(rejected, iconURL: other, reviewedAt: later))
        #expect(!SubscriptionIconStore.isRejectionCleared(rejected, iconURL: nil, reviewedAt: later))
        #expect(SubscriptionIconStore.isRejectionCleared(legacy, iconURL: url, reviewedAt: earlier))
        #expect(!SubscriptionIconStore.isRejectionCleared(notRejected, iconURL: url, reviewedAt: later))
        #expect(!SubscriptionIconStore.isRejectionCleared(nil, iconURL: url, reviewedAt: later))
    }

    @Test("说过不对之后管理员认定没错：再问时同一个图标恢复显示并提一句；看在说不对之前的照样不显示")
    func refreshClearsRejectionAfterReview() async throws {
        let lookupEndpoint = StubURLProtocol.register(statusCode: 200, body: Self.mixedResponse)
        let reportEndpoint = StubURLProtocol.register(statusCode: 503)
        // Self.now 是 2027-01-15T08:00:00Z：一个早于说不对，一个晚于
        let reviewedBefore = StubURLProtocol.register(statusCode: 200, body: Self.reviewedResponse(reviewedAt: "2027-01-01T00:00:00.000Z"))
        let reviewedAfter = StubURLProtocol.register(statusCode: 200, body: Self.reviewedResponse(reviewedAt: "2027-01-16T00:00:00.000Z"))
        let defaults = try Self.makeDefaults()
        let store = SubscriptionIconStore(defaults: defaults, session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())
        await store.refresh(names: ["Netflix"], region: Self.region, api: Self.makeAPI(endpoint: lookupEndpoint), now: Self.now)
        await store.reportWrongIcon(name: "Netflix", region: Self.region, api: Self.makeAPI(endpoint: reportEndpoint), now: Self.now)

        await store.refresh(names: ["Netflix"], region: Self.region, api: Self.makeAPI(endpoint: reviewedBefore), now: Self.now.addingTimeInterval(Self.day))
        #expect(store.iconURL(forName: "Netflix", region: Self.region) == nil)

        let twoDaysLater = Self.now.addingTimeInterval(2 * Self.day)
        await store.refresh(names: ["Netflix"], region: Self.region, api: Self.makeAPI(endpoint: reviewedAfter), now: twoDaysLater)
        #expect(store.iconURL(forName: "Netflix", region: Self.region)?.absoluteString == Self.iconURLString)
        let key = SubscriptionIconStore.cacheKey(name: "Netflix", region: Self.region)
        #expect(store.entries[key]?.rejectedIconURL == nil)
        #expect(store.entries[key]?.rejectedAt == nil)
        #expect(store.findsToAnnounce(names: ["Netflix"], region: Self.region, now: twoDaysLater).map(\.name) == ["Netflix"])
        let reloaded = SubscriptionIconStore(defaults: defaults, catalog: try Self.makeCatalog())
        #expect(reloaded.iconURL(forName: "Netflix", region: Self.region)?.absoluteString == Self.iconURLString)
    }

    @Test("旧版本说过不对、没记时刻的记录：管理员看过就恢复显示")
    func refreshClearsLegacyRejectionAfterReview() async throws {
        let defaults = try Self.makeDefaults()
        let key = SubscriptionIconStore.cacheKey(name: "Netflix", region: Self.region)
        let legacy = #"{"\#(key)":{"iconURL":"\#(Self.iconURLString)","rejectedIconURL":"\#(Self.iconURLString)","checkedAt":0}}"#
        defaults.set(Data(legacy.utf8), forKey: SubscriptionIconStore.storageKey)
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Self.reviewedResponse(reviewedAt: "2026-12-17T03:32:54.717Z"))
        let store = SubscriptionIconStore(defaults: defaults, session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())
        #expect(store.iconURL(forName: "Netflix", region: Self.region) == nil)

        await store.refresh(names: ["Netflix"], region: Self.region, api: Self.makeAPI(endpoint: endpoint), now: Self.now)

        #expect(store.iconURL(forName: "Netflix", region: Self.region)?.absoluteString == Self.iconURLString)
    }

    @Test("服务端时刻带不带毫秒都认，格式不对当作没人看过")
    func parsesReviewedTimestamps() {
        let withMilliseconds = SubscriptionIconAPI.parseTimestamp("2026-12-17T03:32:54.717Z")?.timeIntervalSince1970 ?? 0
        #expect(abs(withMilliseconds - 1_797_478_374.717) < 0.001)
        #expect(SubscriptionIconAPI.parseTimestamp("2026-12-17T03:32:54Z") == Date(timeIntervalSince1970: 1_797_478_374))
        #expect(SubscriptionIconAPI.parseTimestamp("昨天") == nil)
    }

    @Test("查询还没回来时点了「图标不对」：结果回来后照样不显示")
    func refreshKeepsRejectionMadeWhileWaiting() async throws {
        let lookupEndpoint = StubURLProtocol.register(statusCode: 200, body: Self.mixedResponse)
        let reportEndpoint = StubURLProtocol.register(statusCode: 200, body: Data(#"{"isRecorded":true}"#.utf8))
        let defaults = try Self.makeDefaults()
        let store = SubscriptionIconStore(defaults: defaults, session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())
        await store.refresh(names: ["Netflix"], region: Self.region, api: Self.makeAPI(endpoint: lookupEndpoint), now: Self.now)

        let region = Self.region
        let later = Self.now.addingTimeInterval(30 * Self.day)
        let reportAPI = Self.makeAPI(endpoint: reportEndpoint)
        // 取 access token 时查询还没回来，趁这个空当点「图标不对」
        let reportingAPI = SubscriptionIconAPI(
            endpoint: lookupEndpoint,
            session: StubURLProtocol.makeSession(),
            accessToken: {
                await store.reportWrongIcon(name: "Netflix", region: region, api: reportAPI, now: later)
                return "ai-token"
            }
        )
        await store.refresh(names: ["Netflix"], region: region, api: reportingAPI, now: later)

        #expect(StubURLProtocol.recordedRequests(for: lookupEndpoint).count == 2)
        #expect(store.iconURL(forName: "Netflix", region: region) == nil)
        let reloaded = SubscriptionIconStore(defaults: defaults, catalog: try Self.makeCatalog())
        #expect(reloaded.iconURL(forName: "Netflix", region: region) == nil)
    }

    @Test("本机名单里有的名字：没按名字查过也显示名单里的图标，也不再发给服务端查")
    func catalogNamesShowIconWithoutLookup() async throws {
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Self.mixedResponse)
        let catalog = try SubscriptionIconCatalogTests.makeCatalog(services: [SubscriptionIconCatalogTests.bilibili])
        let store = SubscriptionIconStore(defaults: try Self.makeDefaults(), session: StubURLProtocol.makeSession(), catalog: catalog)

        #expect(store.iconURL(forName: "B站大会员", region: Self.region)?.absoluteString == SubscriptionIconCatalogTests.bilibili.iconUrl)

        await store.refresh(names: ["B站大会员", "健身房"], region: Self.region, api: Self.makeAPI(endpoint: endpoint), now: Self.now)

        let request = try #require(StubURLProtocol.recordedRequests(for: endpoint).first)
        let sent = try JSONDecoder().decode(SentBody.self, from: try #require(request.httpBody))
        #expect(sent.names == ["健身房"])
    }

    @Test("名单里的图标也能说不对：本机记下后不再显示")
    func reportWrongIconWorksForCatalogIcons() async throws {
        let reportEndpoint = StubURLProtocol.register(statusCode: 200, body: Data(#"{"isRecorded":true}"#.utf8))
        let catalog = try SubscriptionIconCatalogTests.makeCatalog(services: [SubscriptionIconCatalogTests.bilibili])
        let store = SubscriptionIconStore(defaults: try Self.makeDefaults(), session: StubURLProtocol.makeSession(), catalog: catalog)

        await store.reportWrongIcon(name: "B站", region: Self.region, api: Self.makeAPI(endpoint: reportEndpoint), now: Self.now)

        #expect(store.iconURL(forName: "B站", region: Self.region) == nil)
        #expect(store.iconURL(forName: "哔哩哔哩", region: Self.region) != nil)
        #expect(StubURLProtocol.recordedRequests(for: reportEndpoint).count == 1)
    }

    @Test("清除本地数据时清掉本机记录和「刚找到的图标」")
    func clearRemovesStoredEntries() throws {
        let defaults = try Self.makeDefaults()
        defaults.set(Data("{}".utf8), forKey: SubscriptionIconStore.storageKey)
        defaults.set(Data("[]".utf8), forKey: SubscriptionIconStore.recentFindsStorageKey)

        SubscriptionIconStore.clear(in: defaults)

        #expect(defaults.data(forKey: SubscriptionIconStore.storageKey) == nil)
        #expect(defaults.data(forKey: SubscriptionIconStore.recentFindsStorageKey) == nil)
    }

    // MARK: - 刚找到的图标

    /// 官网图标的路径。
    private static let websiteIconPath = "/v1/yadoa/subscription-icons/images/0123456789abcdef0123456789abcdef.png"

    /// 服务端返回：Netflix 来自 App Store，Cursor Pro 取自官网，健身房没找到。
    private static let foundWithSourcesResponse = Data(
        (#"{"icons":[{"name":"Netflix","status":"found","iconUrl":"\#(iconURLString)","appName":"Netflix","website":null},"#
            + #"{"name":"Cursor Pro","status":"found","iconUrl":"\#(websiteIconPath)","appName":"Cursor","website":"cursor.com"},"#
            + #"{"name":"健身房","status":"not_found","iconUrl":null,"appName":null,"website":null}]}"#).utf8
    )

    @Test("新查到图标的记进「刚找到」，带上从哪来；没找到的不记，重启后还在")
    func refreshRecordsRecentFindsWithSources() async throws {
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Self.foundWithSourcesResponse)
        let defaults = try Self.makeDefaults()
        let store = SubscriptionIconStore(defaults: defaults, session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())
        let names = ["Netflix", "Cursor Pro", "健身房"]

        await store.refresh(names: names, region: Self.region, api: Self.makeAPI(endpoint: endpoint), now: Self.now)

        let finds = store.findsToAnnounce(names: names, region: Self.region, now: Self.now)
        #expect(finds.map(\.name) == ["Netflix", "Cursor Pro"])
        #expect(store.iconSource(forName: "Netflix", region: Self.region) == SubscriptionIconSource(appName: "Netflix", website: nil))
        let cursor = try #require(store.iconSource(forName: "cursor pro", region: Self.region))
        #expect(cursor.websiteHost == "cursor.com")
        #expect(store.iconSource(forName: "健身房", region: Self.region) == nil)

        let reloaded = SubscriptionIconStore(defaults: defaults, catalog: try Self.makeCatalog())
        #expect(reloaded.findsToAnnounce(names: names, region: Self.region, now: Self.now).count == 2)
    }

    @Test("30 天后核对还是同一个图标：不算新找到；点开看过的不再提")
    func recheckWithSameIconIsNotAnnouncedAgain() async throws {
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Self.mixedResponse)
        let store = SubscriptionIconStore(defaults: try Self.makeDefaults(), session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())
        let api = Self.makeAPI(endpoint: endpoint)

        await store.refresh(names: ["Netflix"], region: Self.region, api: api, now: Self.now)
        let key = SubscriptionIconStore.cacheKey(name: "Netflix", region: Self.region)
        store.markFindsSeen([key])
        #expect(store.findsToAnnounce(names: ["Netflix"], region: Self.region, now: Self.now).isEmpty)

        let monthLater = Self.now.addingTimeInterval(30 * Self.day)
        await store.refresh(names: ["Netflix"], region: Self.region, api: api, now: monthLater)

        #expect(StubURLProtocol.recordedRequests(for: endpoint).count == 2)
        #expect(store.findsToAnnounce(names: ["Netflix"], region: Self.region, now: monthLater).isEmpty)
    }

    @Test("本机名单里已经显示着同一个图标：按名字查到也不算新找到")
    func catalogIconIsNotAnnounced() async throws {
        let response = Data(
            #"{"icons":[{"name":"B站","status":"found","iconUrl":"\#(SubscriptionIconCatalogTests.bilibili.iconUrl)","appName":"哔哩哔哩"}]}"#.utf8
        )
        let endpoint = StubURLProtocol.register(statusCode: 200, body: response)
        let defaults = try Self.makeDefaults()
        // 名单更新前按名字问过、当时没找到；8 天后该再问了
        let key = SubscriptionIconStore.cacheKey(name: "B站", region: Self.region)
        let old = [key: SubscriptionIconStore.Entry(iconURL: nil, checkedAt: Self.now.addingTimeInterval(-8 * Self.day))]
        defaults.set(try JSONEncoder().encode(old), forKey: SubscriptionIconStore.storageKey)
        let catalog = try SubscriptionIconCatalogTests.makeCatalog(services: [SubscriptionIconCatalogTests.bilibili])
        let store = SubscriptionIconStore(defaults: defaults, session: StubURLProtocol.makeSession(), catalog: catalog)
        #expect(store.iconURL(forName: "B站", region: Self.region)?.absoluteString == SubscriptionIconCatalogTests.bilibili.iconUrl)

        await store.refresh(names: ["B站"], region: Self.region, api: Self.makeAPI(endpoint: endpoint), now: Self.now)

        #expect(StubURLProtocol.recordedRequests(for: endpoint).count == 1)
        #expect(store.entries[key]?.appName == "哔哩哔哩")
        #expect(store.recentFinds.isEmpty)
    }

    @Test("顶部只提：没看过、3 天内、订阅还在、显示的还是当时那个图标")
    func findsToAnnounceFiltersStaleOnes() async throws {
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Self.foundWithSourcesResponse)
        let store = SubscriptionIconStore(defaults: try Self.makeDefaults(), session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())
        await store.refresh(names: ["Netflix", "Cursor Pro"], region: Self.region, api: Self.makeAPI(endpoint: endpoint), now: Self.now)

        #expect(store.findsToAnnounce(names: ["Netflix"], region: Self.region, now: Self.now).map(\.name) == ["Netflix"])
        #expect(store.findsToAnnounce(names: ["Netflix", "Cursor Pro"], region: Self.region, now: Self.now.addingTimeInterval(3 * Self.day)).isEmpty)

        store.rejectIcon(name: "Netflix", region: Self.region, now: Self.now)
        #expect(store.findsToAnnounce(names: ["Netflix", "Cursor Pro"], region: Self.region, now: Self.now).map(\.name) == ["Cursor Pro"])
    }

    @Test("清单里点了不对再撤销：图标回来，记录恢复原样，不发报告")
    func undoRejectionRestoresEntry() async throws {
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Self.foundWithSourcesResponse)
        let store = SubscriptionIconStore(defaults: try Self.makeDefaults(), session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())
        await store.refresh(names: ["Cursor Pro"], region: Self.region, api: Self.makeAPI(endpoint: endpoint), now: Self.now)
        let key = SubscriptionIconStore.cacheKey(name: "Cursor Pro", region: Self.region)
        let before = store.entries[key]

        let rejection = try #require(store.rejectIcon(name: "Cursor Pro", region: Self.region, now: Self.now.addingTimeInterval(60)))
        #expect(store.iconURL(forName: "Cursor Pro", region: Self.region) == nil)
        // 说了不对，来源还在：草稿要写现在用的是哪个图标
        #expect(store.iconSource(forName: "Cursor Pro", region: Self.region)?.websiteHost == "cursor.com")

        store.undoRejection(rejection)
        #expect(store.entries[key] == before)
        #expect(store.iconURL(forName: "Cursor Pro", region: Self.region) != nil)
    }

    @Test("清单关上时只把还说着不对的告诉服务端")
    func findingsSessionReportsOnlyStillRejected() async throws {
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Self.foundWithSourcesResponse)
        let reportEndpoint = StubURLProtocol.register(statusCode: 200, body: Data(#"{"isRecorded":true}"#.utf8))
        let store = SubscriptionIconStore(defaults: try Self.makeDefaults(), session: StubURLProtocol.makeSession(), catalog: try Self.makeCatalog())
        let names = ["Netflix", "Cursor Pro"]
        await store.refresh(names: names, region: Self.region, api: Self.makeAPI(endpoint: endpoint), now: Self.now)
        let findings = store.findsToAnnounce(names: names, region: Self.region, now: Self.now).map { find in
            SubscriptionIconFinding(
                key: find.key,
                name: find.name,
                iconURL: find.iconURL,
                symbolName: "app",
                source: store.iconSource(forName: find.name, region: Self.region)
            )
        }
        let netflix = try #require(findings.first { $0.name == "Netflix" })
        let cursor = try #require(findings.first { $0.name == "Cursor Pro" })
        let session = SubscriptionIconFindingsSession(findings: findings, store: store, region: Self.region)

        session.reject(netflix)
        session.reject(cursor)
        session.undo(cursor)
        await session.reportRejections(api: Self.makeAPI(endpoint: reportEndpoint))

        #expect(session.isRejected(netflix))
        #expect(!session.isRejected(cursor))
        let requests = StubURLProtocol.recordedRequests(for: reportEndpoint)
        #expect(requests.count == 1)
        let sent = try JSONDecoder().decode([String: String].self, from: try #require(requests.first?.httpBody))
        #expect(sent == ["name": "Netflix", "region": Self.region])
    }

    @Test("带去意见反馈的草稿：写明订阅名和现在用的是哪个图标")
    func feedbackDraftMentionsSource() throws {
        let zh = Locale(identifier: "zh-Hans")
        let app = SubscriptionIconSource(appName: "腾讯云IM", website: nil)
        let site = SubscriptionIconSource(appName: "阿里云ECS", website: "aliyun.com/product/ecs")

        #expect(
            SubscriptionIconFeedbackDraft.text(name: " 腾讯云服务器 ", source: app, locale: zh)
                == "订阅「腾讯云服务器」的图标不对，现在用的是 App Store 上「腾讯云IM」的图标。"
        )
        #expect(
            SubscriptionIconFeedbackDraft.text(name: "阿里云ECS", source: site, locale: zh)
                == "订阅「阿里云ECS」的图标不对，现在用的是官网 aliyun.com 上的图标。"
        )
        #expect(SubscriptionIconFeedbackDraft.text(name: "健身房", source: nil, locale: zh) == "订阅「健身房」的图标不对。")
        #expect(site?.text(locale: zh) == "官网 aliyun.com")
        #expect(app?.text(locale: zh) == "App Store 上的「腾讯云IM」")
        #expect(SubscriptionIconSource(appName: " ", website: nil) == nil)
    }
}
