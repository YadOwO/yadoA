import Foundation
import Testing
@testable import yadoA

/// 订阅服务图标：本机记录的键、什么时候再问、要查哪些名字、图标地址核对，向 yado_ai 查询并记下结果，以及「图标不对」。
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

    @Test("该不该再问：没查过要问；找到的 30 天后、没找到的 7 天后再问")
    func needsLookupFollowsRecheckIntervals() {
        let url = URL(string: Self.iconURLString)
        let found29 = SubscriptionIconStore.Entry(iconURL: url, checkedAt: Self.now.addingTimeInterval(-29 * Self.day))
        let found30 = SubscriptionIconStore.Entry(iconURL: url, checkedAt: Self.now.addingTimeInterval(-30 * Self.day))
        let missing6 = SubscriptionIconStore.Entry(iconURL: nil, checkedAt: Self.now.addingTimeInterval(-6 * Self.day))
        let missing7 = SubscriptionIconStore.Entry(iconURL: nil, checkedAt: Self.now.addingTimeInterval(-7 * Self.day))

        #expect(SubscriptionIconStore.needsLookup(nil, now: Self.now))
        #expect(!SubscriptionIconStore.needsLookup(found29, now: Self.now))
        #expect(SubscriptionIconStore.needsLookup(found30, now: Self.now))
        #expect(!SubscriptionIconStore.needsLookup(missing6, now: Self.now))
        #expect(SubscriptionIconStore.needsLookup(missing7, now: Self.now))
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
        await store.refresh(
            names: ["Netflix", "健身房"],
            region: Self.region,
            api: api,
            now: Self.now.addingTimeInterval(Self.day)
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

    @Test("用户说过不对的图标：不显示，按没找到的间隔 7 天后再问")
    func rejectedIconIsHiddenAndRecheckedAfterSevenDays() {
        let url = URL(string: Self.iconURLString)
        let rejected = SubscriptionIconStore.Entry(iconURL: url, checkedAt: Self.now, rejectedIconURL: url)
        let otherIcon = SubscriptionIconStore.Entry(
            iconURL: URL(string: "https://is1-ssl.mzstatic.com/image/thumb/b/AppIcon.png/128x128bb.png"),
            checkedAt: Self.now,
            rejectedIconURL: url
        )

        #expect(rejected.visibleIconURL == nil)
        #expect(otherIcon.visibleIconURL != nil)
        #expect(!SubscriptionIconStore.needsLookup(rejected, now: Self.now.addingTimeInterval(6 * Self.day)))
        #expect(SubscriptionIconStore.needsLookup(rejected, now: Self.now.addingTimeInterval(7 * Self.day)))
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
        #expect(sent == ["name": "Netflix"])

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

    @Test("清除本地数据时清掉本机记录")
    func clearRemovesStoredEntries() throws {
        let defaults = try Self.makeDefaults()
        defaults.set(Data("{}".utf8), forKey: SubscriptionIconStore.storageKey)

        SubscriptionIconStore.clear(in: defaults)

        #expect(defaults.data(forKey: SubscriptionIconStore.storageKey) == nil)
    }
}
