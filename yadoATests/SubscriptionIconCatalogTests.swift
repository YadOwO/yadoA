import Foundation
import Testing
@testable import yadoA

/// 本机的图标库名单：按叫法认服务、打字时的候选、「改成正式名称」的建议，以及向 yado_ai 下载名单。
@Suite("订阅图标库名单")
@MainActor
struct SubscriptionIconCatalogTests {
    /// 测试用的当前时刻。
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// 名单里的 Netflix。
    static let netflix = SubscriptionIconAPI.CatalogService(
        name: "Netflix",
        iconUrl: "https://is1-ssl.mzstatic.com/image/thumb/netflix/128x128bb.png",
        category: "media",
        keys: ["netflix", "奈飞", "网飞"]
    )

    /// 名单里的 ChatGPT。
    static let chatGPT = SubscriptionIconAPI.CatalogService(
        name: "ChatGPT",
        iconUrl: "https://is1-ssl.mzstatic.com/image/thumb/chatgpt/128x128bb.png",
        category: "ai",
        keys: ["chatgpt", "gpt", "openai"]
    )

    /// 名单里的哔哩哔哩。
    static let bilibili = SubscriptionIconAPI.CatalogService(
        name: "哔哩哔哩",
        iconUrl: "https://is1-ssl.mzstatic.com/image/thumb/bili/128x128bb.png",
        category: "media",
        keys: ["哔哩哔哩", "b站", "bilibili"]
    )

    /// 名单里的网易云音乐。
    static let netease = SubscriptionIconAPI.CatalogService(
        name: "网易云音乐",
        iconUrl: "https://is1-ssl.mzstatic.com/image/thumb/netease/128x128bb.png",
        category: "media",
        keys: ["网易云音乐", "网易云"]
    )

    /// 建一份只含给定服务的名单：文件放在临时目录，`UserDefaults` 用独立套件。
    ///
    /// - Parameters:
    ///   - services: 名单里的服务；为空时不写文件。
    ///   - source: 名单来自哪个服务端。
    ///   - checkedAt: 上次问服务端的时刻。
    /// - Returns: 名单。
    static func makeCatalog(
        services: [SubscriptionIconAPI.CatalogService],
        source: String = "https://ai.example.invalid",
        checkedAt: Date = Date(timeIntervalSince1970: 1_800_000_000)
    ) throws -> SubscriptionIconCatalog {
        let fileURL = FileManager.default.temporaryDirectory.appending(path: "catalog-\(UUID().uuidString).json")
        if !services.isEmpty {
            let snapshot = SubscriptionIconCatalog.Snapshot(version: "v1", checkedAt: checkedAt, source: source, services: services)
            try JSONEncoder().encode(snapshot).write(to: fileURL)
        }
        let suite = "SubscriptionIconCatalogTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return SubscriptionIconCatalog(fileURL: fileURL, defaults: defaults)
    }

    /// 连到桩服务的接口。
    private static func makeAPI(endpoint: URL) -> SubscriptionIconAPI {
        SubscriptionIconAPI(endpoint: endpoint, session: StubURLProtocol.makeSession(), accessToken: { "ai-token" })
    }

    @Test("按叫法认服务：去掉套餐说法、大小写和空格都不影响；名单里没有的认不出")
    func matchesByAliasKey() throws {
        let catalog = try Self.makeCatalog(services: [Self.netflix, Self.chatGPT, Self.bilibili])

        #expect(catalog.service(forName: "B站大会员")?.name == "哔哩哔哩")
        #expect(catalog.service(forName: "Chat GPT Plus")?.name == "ChatGPT")
        #expect(catalog.service(forName: "网飞")?.category == .media)
        #expect(catalog.service(forName: "健身房") == nil)
        #expect(catalog.service(forName: "") == nil)
    }

    @Test("打字时的候选：完全对上的在前，其余按名单顺序，最多 3 个；带上用户写的套餐说法")
    func suggestionsPreferExactMatches() throws {
        let catalog = try Self.makeCatalog(services: [Self.netease, Self.netflix, Self.chatGPT, Self.bilibili])

        let typed = catalog.suggestions(for: "网")
        let expectedNames: [String] = ["网易云音乐", "Netflix"]
        let expectedAliases: [String?] = [nil, "网飞"]
        #expect(typed.map(\.name) == expectedNames)
        #expect(typed.map(\.matchedAlias) == expectedAliases)

        let gpt = catalog.suggestions(for: "gpt plus")
        #expect(gpt.map(\.name) == ["ChatGPT plus"])
        #expect(gpt.first?.service.category == .ai)

        #expect(catalog.suggestions(for: "B站大会员").map(\.name) == ["哔哩哔哩大会员"])
    }

    @Test("候选不给的情况：已经是正式名称、只打了一个英文字母、名单里没有")
    func suggestionsSkipUselessCases() throws {
        let catalog = try Self.makeCatalog(services: [Self.netflix, Self.chatGPT])

        #expect(catalog.suggestions(for: "Netflix").isEmpty)
        #expect(catalog.suggestions(for: "n").isEmpty)
        #expect(catalog.suggestions(for: "健身房").isEmpty)
        #expect(catalog.suggestions(for: "  ").isEmpty)
    }

    @Test("改成正式名称：简称、别名才建议，套餐说法照旧；只差大小写的不提；点过「×」的不再提")
    func renameSuggestionRules() throws {
        let catalog = try Self.makeCatalog(services: [Self.netflix, Self.chatGPT, Self.bilibili])

        #expect(catalog.renameSuggestion(for: "GPT")?.name == "ChatGPT")
        #expect(catalog.renameSuggestion(for: "B站大会员")?.name == "哔哩哔哩大会员")
        #expect(catalog.renameSuggestion(for: "网飞VIP")?.name == "Netflix VIP")
        #expect(catalog.renameSuggestion(for: "chatgpt plus") == nil)
        #expect(catalog.renameSuggestion(for: "健身房") == nil)

        catalog.dismissRename(for: "GPT Plus")
        #expect(catalog.renameSuggestion(for: "GPT") == nil)
        #expect(catalog.dismissedRenameKeys == ["gpt"])
    }

    @Test("该不该问服务端：没有名单、换了服务端、过了 3 天")
    func needsRefreshRules() {
        let snapshot = SubscriptionIconCatalog.Snapshot(version: "v1", checkedAt: Self.now, source: "https://a", services: [])

        #expect(SubscriptionIconCatalog.needsRefresh(nil, source: "https://a", now: Self.now))
        #expect(SubscriptionIconCatalog.needsRefresh(snapshot, source: "https://b", now: Self.now))
        #expect(!SubscriptionIconCatalog.needsRefresh(snapshot, source: "https://a", now: Self.now.addingTimeInterval(2 * 24 * 60 * 60)))
        #expect(SubscriptionIconCatalog.needsRefresh(snapshot, source: "https://a", now: Self.now.addingTimeInterval(3 * 24 * 60 * 60)))
    }

    @Test("第一次下载：GET 名单、不带账号和版本号，存进文件，重新打开还在；图标地址不合格的跳过")
    func firstDownloadStoresCatalog() async throws {
        let body = #"{"version":"v9","isUnchanged":false,"services":[{"name":"Netflix","iconUrl":"https://is1-ssl.mzstatic.com/image/thumb/netflix/128x128bb.png","category":"media","keys":["netflix","网飞"]},{"name":"Bad","iconUrl":"http://example.com/a.png","category":null,"keys":["bad"]},{"name":"Future","iconUrl":"https://is1-ssl.mzstatic.com/f/128x128bb.png","category":"games","keys":["future"]}]}"#
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Data(body.utf8))
        let fileURL = FileManager.default.temporaryDirectory.appending(path: "catalog-\(UUID().uuidString).json")
        let catalog = SubscriptionIconCatalog(fileURL: fileURL, defaults: .standard)

        await catalog.refreshIfNeeded(api: Self.makeAPI(endpoint: endpoint), now: Self.now)

        let expectedServiceNames: [String] = ["Netflix", "Future"]
        #expect(catalog.services.map(\.name) == expectedServiceNames)
        #expect(catalog.service(forName: "Future")?.category == nil)
        let request = try #require(StubURLProtocol.recordedRequests(for: endpoint).first)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path() == "/v1/yadoa/subscription-icons/catalog")
        #expect(request.url?.query() == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)

        let reopened = SubscriptionIconCatalog(fileURL: fileURL, defaults: .standard)
        #expect(reopened.service(forName: "网飞")?.name == "Netflix")
    }

    @Test("到时间再问：带上版本号，没变时只记下问过；没到时间不问；失败时名单不动")
    func laterRefreshSendsVersion() async throws {
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Data(#"{"version":"v1","isUnchanged":true,"services":[]}"#.utf8))
        let failing = StubURLProtocol.register(statusCode: 503)
        let catalog = try Self.makeCatalog(services: [Self.netflix], source: endpoint.absoluteString, checkedAt: Self.now)

        await catalog.refreshIfNeeded(api: Self.makeAPI(endpoint: endpoint), now: Self.now.addingTimeInterval(60))
        #expect(StubURLProtocol.recordedRequests(for: endpoint).isEmpty)

        let later = Self.now.addingTimeInterval(SubscriptionIconCatalog.refreshInterval)
        await catalog.refreshIfNeeded(api: Self.makeAPI(endpoint: endpoint), now: later)
        let request = try #require(StubURLProtocol.recordedRequests(for: endpoint).first)
        #expect(request.url?.query() == "version=v1")
        #expect(catalog.service(forName: "Netflix") != nil)

        // 刚问过：同一个服务端 3 天内不再问
        await catalog.refreshIfNeeded(api: Self.makeAPI(endpoint: endpoint), now: later.addingTimeInterval(60))
        #expect(StubURLProtocol.recordedRequests(for: endpoint).count == 1)

        // 换了服务端、请求失败：名单照旧
        await catalog.refreshIfNeeded(api: Self.makeAPI(endpoint: failing), now: later)
        #expect(catalog.service(forName: "Netflix") != nil)
    }

    @Test("自带的名单：读得出来，每个服务都能用，常见的叫法认得出")
    func builtInCatalogIsUsable() throws {
        let builtIn = SubscriptionIconCatalog.loadBuiltIn()
        #expect(builtIn.count >= 200)

        let fileURL = FileManager.default.temporaryDirectory.appending(path: "catalog-\(UUID().uuidString).json")
        let catalog = SubscriptionIconCatalog(fileURL: fileURL, defaults: .standard, builtIn: builtIn)

        // 图标地址不合格的会被跳过，数目对得上说明都合格
        #expect(catalog.services.count == builtIn.count)
        #expect(catalog.services.allSatisfy { $0.category != nil })
        #expect(catalog.service(forName: "B站大会员")?.name == "哔哩哔哩")
        #expect(catalog.service(forName: "网飞")?.name == "Netflix")
    }

    @Test("自带的只兜底：没下载过时用它，下载到新的就换掉；存着下载过的不用它；空名单和请求失败都不换")
    func builtInCatalogIsOnlyAFallback() async throws {
        let body = #"{"version":"v2","isUnchanged":false,"services":[{"name":"ChatGPT","iconUrl":"https://is1-ssl.mzstatic.com/image/thumb/chatgpt/128x128bb.png","category":"ai","keys":["chatgpt"]}]}"#
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Data(body.utf8))
        let empty = StubURLProtocol.register(statusCode: 200, body: Data(#"{"version":"v0","isUnchanged":false,"services":[]}"#.utf8))
        let failing = StubURLProtocol.register(statusCode: 503)
        let fileURL = FileManager.default.temporaryDirectory.appending(path: "catalog-\(UUID().uuidString).json")
        let catalog = SubscriptionIconCatalog(fileURL: fileURL, defaults: .standard, builtIn: [Self.netflix])
        #expect(catalog.service(forName: "网飞")?.name == "Netflix")

        await catalog.refreshIfNeeded(api: Self.makeAPI(endpoint: failing), now: Self.now)
        await catalog.refreshIfNeeded(api: Self.makeAPI(endpoint: empty), now: Self.now)
        #expect(catalog.service(forName: "网飞")?.name == "Netflix")

        // 不给登录凭证也能下载
        let api = SubscriptionIconAPI(endpoint: endpoint, session: StubURLProtocol.makeSession())
        await catalog.refreshIfNeeded(api: api, now: Self.now)
        #expect(catalog.services.map(\.name) == ["ChatGPT"])

        let reopened = SubscriptionIconCatalog(fileURL: fileURL, defaults: .standard, builtIn: [Self.netflix])
        #expect(reopened.services.map(\.name) == ["ChatGPT"])
    }

    @Test("清除本地数据时清掉「不想改」的记录")
    func clearDismissedRenames() throws {
        let suite = "SubscriptionIconCatalogTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(["gpt"], forKey: SubscriptionIconCatalog.dismissedRenamesKey)

        SubscriptionIconCatalog.clearDismissedRenames(in: defaults)

        #expect(defaults.stringArray(forKey: SubscriptionIconCatalog.dismissedRenamesKey) == nil)
    }
}
