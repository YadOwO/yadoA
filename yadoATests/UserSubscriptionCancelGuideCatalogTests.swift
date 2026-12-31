import Foundation
import Testing
@testable import yadoA

/// 服务端下发的「怎么退订」：取到了就用它，没取到、写错的渠道用自带的，存在本机。
@MainActor
struct UserSubscriptionCancelGuideCatalogTests {
    /// 简体中文。
    private let chinese = Locale(identifier: "zh-Hans")

    /// 一句话在响应里的样子。
    private func sentence(_ text: String) -> String {
        #"{"zh-Hans":"\#(text)","zh-Hant":"\#(text)（繁）","en":"\#(text) EN"}"#
    }

    /// 支付宝两步的一份响应；`others` 是接在后面的其他渠道。
    private func body(_ step: String, others: String = "") -> Data {
        Data("""
        {"guides":{"alipay":{"steps":[\(sentence(step)),\(sentence("第二步"))],"note":\(sentence("提醒"))}\(others)}}
        """.utf8)
    }

    /// 从只回这份内容的服务取一次，返回服务地址。
    @discardableResult
    private func refresh(_ catalog: UserSubscriptionCancelGuideCatalog, body: Data, statusCode: Int = 200) async -> URL {
        let endpoint = StubURLProtocol.register(statusCode: statusCode, body: body)
        await catalog.refresh(isSignedIn: false, endpoint: endpoint, session: StubURLProtocol.makeSession())
        return endpoint
    }

    /// 某个渠道最后显示出来的步骤。
    private func steps(
        _ channel: UserSubscriptionChannel, in catalog: UserSubscriptionCancelGuideCatalog, locale: Locale
    ) -> [String] {
        UserSubscriptionCancelGuide.guide(for: channel, website: nil)
            .steps(served: catalog.guide(for: channel), locale: locale)
    }

    @Test("从没取到过时用自带的，每个渠道三种语言都有")
    func fallsBackToBuiltIn() {
        let catalog = UserSubscriptionCancelGuideCatalog(defaults: nil)
        for channel in UserSubscriptionChannel.allCases {
            #expect(catalog.guide(for: channel) == nil)
            #expect(UserSubscriptionCancelGuideCatalog.shared.guide(for: channel) == nil)
            for language in ["zh-Hans", "zh-Hant", "en"] {
                let locale = Locale(identifier: language)
                let shown = steps(channel, in: catalog, locale: locale)
                    + [UserSubscriptionCancelGuide.guide(for: channel, website: nil).note(served: nil, locale: locale)]
                #expect(shown.count >= 3)
                #expect(shown.allSatisfy { !$0.isEmpty && !$0.hasPrefix("subscription.guide") })
            }
        }
    }

    @Test("取到以后用下发的，按界面语言选，不带账号；没下发的渠道仍用自带的")
    func usesServedGuides() async throws {
        let catalog = UserSubscriptionCancelGuideCatalog(defaults: nil)
        let endpoint = await refresh(catalog, body: body("新的第一步"))
        #expect(steps(.alipay, in: catalog, locale: chinese) == ["新的第一步", "第二步"])
        #expect(steps(.alipay, in: catalog, locale: Locale(identifier: "zh-Hant")).first == "新的第一步（繁）")
        #expect(steps(.alipay, in: catalog, locale: Locale(identifier: "en")).first == "新的第一步 EN")
        let guide = UserSubscriptionCancelGuide.guide(for: .alipay, website: nil)
        #expect(guide.note(served: catalog.guide(for: .alipay), locale: chinese) == "提醒")
        #expect(catalog.guide(for: .wechat) == nil)

        let request = try #require(StubURLProtocol.recordedRequests(for: endpoint).first)
        #expect(request.url?.path() == "/v1/yadoa/cancel-guides")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("没有步骤、缺语言的渠道跳过，不影响别的")
    func skipsBadChannels() async {
        let catalog = UserSubscriptionCancelGuideCatalog(defaults: nil)
        await refresh(catalog, body: body("第一步", others: """
        ,"wechat":{"steps":[],"note":\(sentence("提醒"))},"card":{"steps":[{"zh-Hans":"只有简体"}],"note":\(sentence("提醒"))}
        """))
        #expect(catalog.guide(for: .alipay) != nil)
        #expect(catalog.guide(for: .wechat) == nil)
        #expect(catalog.guide(for: .card) == nil)
    }

    @Test("存在本机，重新打开还在；取失败、内容不对时保留手上这份")
    func keepsLastGood() async throws {
        let suite = "cancel-guides-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        await refresh(UserSubscriptionCancelGuideCatalog(defaults: defaults), body: body("存下的"))

        let reopened = UserSubscriptionCancelGuideCatalog(defaults: defaults)
        #expect(steps(.alipay, in: reopened, locale: chinese).first == "存下的")
        await refresh(reopened, body: body("出错"), statusCode: 500)
        await refresh(reopened, body: Data("{}".utf8))
        await refresh(reopened, body: Data(#"{"guides":{}}"#.utf8))
        #expect(steps(.alipay, in: reopened, locale: chinese).first == "存下的")
    }
}
