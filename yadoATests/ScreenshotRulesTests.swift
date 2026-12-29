import Foundation
import Testing
@testable import yadoA

/// 截图记账的识别规则：App 自带的一份、服务端发来的能不能用、什么时候用哪一份、怎么取。
///
/// 不换全局正在用的规则（`ScreenshotRulesStore.use`）：别的识别测试同时在跑，会互相影响。
@Suite("截图识别规则")
@MainActor
struct ScreenshotRulesTests {
    /// 每个测试单独一份偏好设置，互不影响。
    private static func makeDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "screenshot-rules-\(UUID().uuidString)"))
    }

    /// 接口的响应；默认比自带的晚一秒发布。
    private static func response(version: Int = ScreenshotRules.builtInVersion + 1, rules: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["version": version, "rules": rules])
    }

    /// 自带规则的 JSON，改一处。
    private static func builtInObject(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> [String: Any] {
        let data = try JSONEncoder().encode(ScreenshotRules.builtIn)
        let object = try JSONSerialization.jsonObject(with: data)
        var rules = try #require(object as? [String: Any])
        change(&rules)
        return rules
    }

    @Test("自带的一份能用，转成 JSON 再读回来一样")
    func builtInIsUsable() throws {
        #expect(ScreenshotRules.builtIn.isUsable)
        let merged = ScreenshotRules.merged(from: try Self.builtInObject())
        #expect(merged == ScreenshotRules.builtIn)
    }

    @Test("服务端少给的项用自带的，多给的不管：新旧版本的 App 都能读同一份")
    func mergesMissingFields() throws {
        let merchant: [String: Any] = ["brands": ["MANNER"], "later": 1]
        let partial: [String: Any] = ["merchant": merchant, "future": 1]
        let merged = try #require(ScreenshotRules.merged(from: partial))
        #expect(merged.merchant.brands == ["MANNER"])
        #expect(merged.merchant.skip == ScreenshotRules.builtIn.merchant.skip)
        #expect(merged.category == ScreenshotRules.builtIn.category)
    }

    @Test("有空的字样、空的一组、数不合理、类型不对的整份不要")
    func rejectsBrokenRules() {
        let broken: [[String: Any]] = [
            ["page": ["paid": ["支付成功", " "]]],
            ["page": ["failed": [String]()]],
            ["amount": ["minScale": 0.2]],
            ["wallet": ["wechatHue": [158, 140]]],
            ["wallet": ["wechatHue": [140]]],
            ["wallet": ["alipayShare": 0]],
            ["wallet": ["wechatWords": [""]]],
            ["wallet": ["iconMarkers": [String]()]],
            ["category": ["expense": "dining"]],
            ["category": ["vague": [""]]]
        ]
        for rules in broken {
            #expect(ScreenshotRules.merged(from: rules) == nil)
        }
    }

    @Test("比自带的晚发布才用；没发布过、写坏了的不用")
    func usesNewerRelease() throws {
        let rules = try Self.builtInObject { $0["merchant"] = ["skip": ["成功"], "brands": ["MANNER"]] }
        let newer = ScreenshotRulesStore.release(from: try Self.response(rules: rules))
        #expect(newer?.version == ScreenshotRules.builtInVersion + 1)
        #expect(newer?.rules.merchant.brands == ["MANNER"])

        let older = try Self.response(version: ScreenshotRules.builtInVersion - 1, rules: rules)
        #expect(ScreenshotRulesStore.release(from: older) == nil)
        #expect(ScreenshotRulesStore.release(from: Data(#"{"version":null,"rules":null}"#.utf8)) == nil)
        #expect(ScreenshotRulesStore.release(from: Data("<html>".utf8)) == nil)
    }

    @Test("取到新的存下；服务端退回到没发布过时删掉；取不到、收到坏的时保留手上这份")
    func refreshStoresAndClears() async throws {
        let defaults = try Self.makeDefaults()
        func refresh(_ statusCode: Int, _ body: Data) async -> URL {
            let endpoint = StubURLProtocol.register(statusCode: statusCode, body: body)
            await ScreenshotServerContent.refreshRules(
                isSignedIn: false, endpoint: endpoint, session: StubURLProtocol.makeSession(), defaults: defaults
            )
            return endpoint
        }
        let release = try Self.response(rules: try Self.builtInObject())
        let endpoint = await refresh(200, release)
        #expect(defaults.data(forKey: ScreenshotRulesStore.storageKey) == release)
        let request = try #require(StubURLProtocol.recordedRequests(for: endpoint).first)
        #expect(request.url?.path() == "/v1/yadoa/voice-session/screenshot-rules")
        // 公开内容，不带账号
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)

        let broken = try Self.response(rules: ["page": ["paid": [""]]])
        for (statusCode, body) in [(503, Data()), (404, Data(#"{"code":"NOT_FOUND"}"#.utf8)), (200, Data("<html>".utf8)), (200, broken)] {
            _ = await refresh(statusCode, body)
            #expect(defaults.data(forKey: ScreenshotRulesStore.storageKey) == release)
        }

        _ = await refresh(200, Data(#"{"version":null,"rules":null}"#.utf8))
        #expect(defaults.data(forKey: ScreenshotRulesStore.storageKey) == nil)
    }

    @Test("猜分类的先后：页面上写的、关键词、转账归人情，最后才是平台；来回换过分类的商家只看页面和商品")
    func ordersCategoryGuesses() {
        func receipt(_ merchant: String?, item: String? = nil, platform: String? = nil, isTransfer: Bool = false) -> ScreenshotReceipt {
            ScreenshotReceipt(
                direction: .expense, isDirectionUncertain: false, amount: 10, merchant: merchant, fullName: nil, item: item,
                paymentMethod: nil, platformCategory: platform, transactionDay: nil, isTransfer: isTransfer, isRefund: false
            )
        }
        func keys(_ receipt: ScreenshotReceipt, isVarying: Bool = false) -> [String] {
            ScreenshotCategoryKeywords.guesses(for: receipt, isVarying: isVarying).map(\.key)
        }
        let written: [String] = ["transportation", "dining"]
        #expect(keys(receipt("瑞幸咖啡", platform: "交通出行")) == written)
        // 「日用百货」太笼统：先看关键词，只剩它时标成说不准，也排在平台前面
        let snack: [ScreenshotCategoryKeywords.Guess] = [.init(key: "dailyNecessities", isVague: true)]
        #expect(ScreenshotCategoryKeywords.guesses(for: receipt("高边", platform: "日用百货")) == snack)
        let coffee: [String] = ["dining", "dailyNecessities"]
        #expect(keys(receipt("瑞幸咖啡", platform: "日用百货")) == coffee)
        let meituan: [String] = ["dailyNecessities", "dining"]
        #expect(keys(receipt("美团", platform: "日用百货")) == meituan)
        // 转账：对方名字对得上关键词的算准，只看得出是转账的说不准
        let transfer: [ScreenshotCategoryKeywords.Guess] = [.init(key: "socialGifts", isTransferOnly: true)]
        #expect(ScreenshotCategoryKeywords.guesses(for: receipt("小王", isTransfer: true)) == transfer)
        for platform in [nil, "转账红包"] {
            let breakfast = ScreenshotCategoryKeywords.guesses(for: receipt("早餐店", platform: platform, isTransfer: true))
            #expect(breakfast.first == .init(key: "dining"))
            #expect(breakfast.first?.isUnsure == false)
        }
        let platform = ScreenshotCategoryKeywords.guesses(for: receipt("美团"))
        #expect(platform == [ScreenshotCategoryKeywords.Guess(key: "dining", isPlatformOnly: true)])
        #expect(keys(receipt("美团"), isVarying: true).isEmpty)
    }
}
