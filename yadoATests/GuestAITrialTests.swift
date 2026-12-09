import Foundation
import Testing
@testable import yadoA

/// 未登录试用 AI 记账：响应头解析、“已用完”错误的映射、次数缓存，以及未登录请求的身份和请求头。
@Suite("未登录免费试用 AI")
@MainActor
struct GuestAITrialTests {
    // MARK: - 响应头与错误码

    @Test("从响应头读剩余次数：整数照读，负数按 0，没有或认不出时为 nil")
    func parsesRemainingHeader() throws {
        let url = try #require(URL(string: "https://example.invalid"))
        func response(_ headers: [String: String]) -> HTTPURLResponse? {
            HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)
        }

        let three = try #require(response(["X-AI-Guest-Trial-Remaining": "3"]))
        let lowercased = try #require(response(["x-ai-guest-trial-remaining": " 0 "]))
        let negative = try #require(response(["X-AI-Guest-Trial-Remaining": "-1"]))
        let garbage = try #require(response(["X-AI-Guest-Trial-Remaining": "abc"]))
        let missing = try #require(response([:]))

        #expect(GuestAITrial.remaining(from: three) == 3)
        #expect(GuestAITrial.remaining(from: lowercased) == 0)
        #expect(GuestAITrial.remaining(from: negative) == 0)
        #expect(GuestAITrial.remaining(from: garbage) == nil)
        #expect(GuestAITrial.remaining(from: missing) == nil)
    }

    @Test("403 GUEST_TRIAL_EXHAUSTED 不分 used_up、unavailable 都算用完；其他 403 和 401 照旧")
    func mapsExhaustedError() {
        let usedUp = Data(#"{"code":"GUEST_TRIAL_EXHAUSTED","message":"x","details":{"reason":"used_up"}}"#.utf8)
        let unavailable = Data(#"{"code":"GUEST_TRIAL_EXHAUSTED","message":"x","details":{"reason":"unavailable"}}"#.utf8)
        let noReason = Data(#"{"code":"GUEST_TRIAL_EXHAUSTED","message":"x"}"#.utf8)
        let otherForbidden = Data(#"{"code":"FORBIDDEN","message":"x"}"#.utf8)

        #expect(VoiceSessionAPI.error(statusCode: 403, body: usedUp, isGuest: true) == .guestTrialExhausted)
        #expect(VoiceSessionAPI.error(statusCode: 403, body: unavailable, isGuest: true) == .guestTrialExhausted)
        #expect(VoiceSessionAPI.error(statusCode: 403, body: noReason) == .guestTrialExhausted)
        #expect(VoiceSessionAPI.error(statusCode: 403, body: otherForbidden) == .invalidContract)
        // 只有 403 才认这个错误码
        #expect(VoiceSessionAPI.error(statusCode: 429, body: usedUp) == .rateLimited(isDaily: false))
        // 未登录没有登录凭证可失效，401 不提示重新登录；已登录照旧
        #expect(VoiceSessionAPI.error(statusCode: 401, body: Data(), isGuest: true) == .serviceUnavailable)
        #expect(VoiceSessionAPI.error(statusCode: 401, body: Data()) == .unauthorized)
    }

    @Test("试用用完的失败提示要登录，文案三种语言都有")
    func exhaustedFailureRequiresSignIn() {
        #expect(VoiceSessionFailure.guestTrialExhausted.requiresSignIn)
        for identifier in ["zh-Hans", "zh-Hant", "en"] {
            let message = VoiceSessionFailure.guestTrialExhausted.message(locale: Locale(identifier: identifier))
            #expect(message != "voice.failure.guestTrialExhausted")
        }
    }

    // MARK: - 次数缓存

    @Test("记下的剩余次数按地区存起来，下次创建时先显示它；另一套服务器的不受影响")
    func cachesRemainingPerRegion() {
        let defaults = Self.makeDefaults()
        let global = Self.makeStore(defaults: defaults, region: .global)
        #expect(global.remaining == nil)
        #expect(global.limit == GuestAITrial.defaultLimit)
        #expect(global.counterText(locale: Locale(identifier: "zh-Hans")) == nil)

        global.recordRemaining(3)

        let reopened = Self.makeStore(defaults: defaults, region: .global)
        #expect(reopened.remaining == 3)
        #expect(!reopened.isUsedUp)

        defaults.set(ServerRegion.mainland.rawValue, forKey: GuestAITrialStore.regionStorageKey)
        let mainland = Self.makeStore(defaults: defaults, region: .mainland)
        #expect(mainland.region == .mainland)
        #expect(mainland.remaining == nil)
    }

    @Test("剩余次数的文案：还有次数时带数字，用完时说已用完")
    func formatsCounterText() {
        let store = Self.makeStore(defaults: Self.makeDefaults(), region: .global)
        let zh = Locale(identifier: "zh-Hans")
        let en = Locale(identifier: "en")

        store.recordRemaining(3)
        #expect(store.counterText(locale: zh) == "免费试用还剩 3 次")
        #expect(store.counterText(locale: en) == "3 free tries left")
        store.recordRemaining(1)
        #expect(store.counterText(locale: en) == "1 free try left")
        store.recordRemaining(0)
        #expect(store.isUsedUp)
        #expect(store.counterText(locale: zh) == "免费试用已用完")
    }

    @Test("用掉最后一次时留一次待提示，取走后清空；服务端回“已用完”时不另外留")
    func usedUpNoticeOnlyOnce() {
        let store = Self.makeStore(defaults: Self.makeDefaults(), region: .global)

        store.recordRemaining(1)
        #expect(!store.takeUsedUpNotice())
        store.recordRemaining(0)
        #expect(store.takeUsedUpNotice())
        #expect(!store.takeUsedUpNotice())
        // 已经是 0 时再收到 0 不重复提示
        store.recordRemaining(0)
        #expect(!store.takeUsedUpNotice())

        let other = Self.makeStore(defaults: Self.makeDefaults(), region: .global)
        other.recordRemaining(2)
        other.markUsedUp()
        #expect(other.isUsedUp)
        #expect(!other.takeUsedUpNotice())
    }

    @Test("查询剩余次数：用服务端的上限和次数；间隔内不重复查，失败保留上次的数字")
    func refreshAppliesStatusAndThrottles() async {
        let defaults = Self.makeDefaults()
        var now = Date(timeIntervalSince1970: 1_000)
        var fetchCount = 0
        var nextResult: Result<GuestAITrialStatus, Error> = .success(GuestAITrialStatus(limit: 6, remaining: 4))
        let store = GuestAITrialStore(
            defaults: defaults,
            deviceID: { "device-1" },
            makeDeviceCheckToken: { nil },
            resolveRegion: { .global },
            fetchStatus: { _ in
                fetchCount += 1
                return try nextResult.get()
            },
            endpoint: { _ in URL(string: "https://example.invalid")! },
            now: { now }
        )

        await store.refresh()
        #expect(fetchCount == 1)
        #expect(store.limit == 6)
        #expect(store.remaining == 4)
        // 查询结果不算“刚用完”
        #expect(!store.takeUsedUpNotice())

        now.addTimeInterval(10)
        await store.refresh()
        #expect(fetchCount == 1)

        nextResult = .failure(URLError(.notConnectedToInternet))
        await store.refresh(force: true)
        #expect(fetchCount == 2)
        #expect(store.remaining == 4)

        let reopened = Self.makeStore(defaults: defaults, region: .global)
        #expect(reopened.limit == 6)
        #expect(reopened.remaining == 4)
    }

    @Test("按 App Store 地区判断出的地区和上次不同时，换用那套服务器缓存的次数并记下新地区")
    func switchesCacheWhenRegionChanges() async {
        let defaults = Self.makeDefaults()
        Self.makeStore(defaults: defaults, region: .global).recordRemaining(1)
        defaults.set(ServerRegion.global.rawValue, forKey: GuestAITrialStore.regionStorageKey)
        let store = GuestAITrialStore(
            defaults: defaults,
            deviceID: { nil },
            makeDeviceCheckToken: { nil },
            resolveRegion: { .mainland },
            fetchStatus: { _ in throw URLError(.notConnectedToInternet) }
        )
        #expect(store.region == .global)
        #expect(store.remaining == 1)

        await store.refresh()

        #expect(store.region == .mainland)
        #expect(store.remaining == nil)
        #expect(defaults.string(forKey: GuestAITrialStore.regionStorageKey) == ServerRegion.mainland.rawValue)
    }

    // MARK: - 请求身份

    @Test("同一句的续步沿用 DeviceCheck 令牌，新的一句重新生成；地址取试用所在地区")
    func reusesDeviceCheckTokenWithinTurn() async throws {
        var tokenCount = 0
        let store = GuestAITrialStore(
            defaults: Self.makeDefaults(),
            deviceID: { "device-1" },
            makeDeviceCheckToken: {
                tokenCount += 1
                return "token-\(tokenCount)"
            },
            resolveRegion: { .mainland },
            endpoint: { region in URL(string: "https://\(region.rawValue).example.invalid")! }
        )
        let firstTurn = UUID()

        let first = try #require(await store.credentials(forTurn: firstTurn))
        let continuation = try #require(await store.credentials(forTurn: firstTurn))
        let nextTurn = try #require(await store.credentials(forTurn: UUID()))

        #expect(first.deviceID == "device-1")
        #expect(first.deviceCheckToken == "token-1")
        #expect(continuation.deviceCheckToken == "token-1")
        #expect(nextTurn.deviceCheckToken == "token-2")
        #expect(first.endpoint.host() == "mainland.example.invalid")
    }

    @Test("拿不到设备 ID 时没有试用身份，未登录请求不发出")
    func noCredentialsWithoutDeviceID() async {
        let store = GuestAITrialStore(
            defaults: Self.makeDefaults(),
            deviceID: { nil },
            makeDeviceCheckToken: { "token" },
            resolveRegion: { .global }
        )
        #expect(await store.credentials(forTurn: UUID()) == nil)
    }

    @Test("未登录的请求头：带设备 ID 和 DeviceCheck 令牌，不带 Authorization、模型档位和“帮助改进 AI”")
    func guestRequestHeaders() throws {
        let guestEndpoint = try #require(URL(string: "https://guest.example.invalid"))
        let api = VoiceSessionAPI(isTraceConsented: { true }) { "token" }
        let credentials = GuestAICredentials(deviceID: "device-1", deviceCheckToken: "dc-token", endpoint: guestEndpoint)

        let request = try api.makeURLRequest(
            Self.request, turnID: UUID(), tier: .precise, trace: Self.trace(), identity: .guest(credentials)
        )

        #expect(request.url?.host() == "guest.example.invalid")
        #expect(request.url?.path() == "/v1/yadoa/voice-session/turn")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "X-Guest-Device-Id") == "device-1")
        #expect(request.value(forHTTPHeaderField: "X-DeviceCheck-Token") == "dc-token")
        #expect(request.value(forHTTPHeaderField: VoiceSessionAPI.tierHeader) == nil)
        #expect(request.value(forHTTPHeaderField: VoiceSessionAPI.traceConsentHeader) == nil)
        #expect(request.value(forHTTPHeaderField: VoiceSessionAPI.turnIDHeader) != nil)

        // 模拟器不支持 DeviceCheck：不带令牌头
        let simulator = GuestAICredentials(deviceID: "device-1", deviceCheckToken: nil, endpoint: guestEndpoint)
        let simulatorRequest = try api.makeURLRequest(
            Self.request, turnID: UUID(), tier: nil, trace: Self.trace(), identity: .guest(simulator)
        )
        #expect(simulatorRequest.value(forHTTPHeaderField: "X-DeviceCheck-Token") == nil)
    }

    @Test("未登录发一句：走试用身份，用响应头更新剩余次数")
    func guestSendRecordsRemaining() async throws {
        let endpoint = StubURLProtocol.register(
            statusCode: 200,
            body: Data(#"{"status":"reply","text":"已记 1 笔"}"#.utf8),
            headers: ["X-AI-Guest-Trial-Remaining": "2"]
        )
        let trial = FakeGuestTrial(endpoint: endpoint)
        let api = VoiceSessionAPI(session: StubURLProtocol.makeSession(), guestTrial: trial) {
            throw ServiceAuthError.notSignedIn
        }

        let response = try await api.send(Self.request, turnID: UUID(), tier: .precise, trace: Self.trace())

        #expect(response == .reply(text: "已记 1 笔"))
        #expect(trial.recorded == [2])
        #expect(trial.usedUpCount == 0)
        let sent = try #require(StubURLProtocol.recordedRequests(for: endpoint).first)
        #expect(sent.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(sent.value(forHTTPHeaderField: "X-Guest-Device-Id") == "device-1")
    }

    @Test("未登录时服务端回试用已用完：按已用完失败，并把剩余次数记为 0")
    func guestSendExhausted() async {
        let endpoint = StubURLProtocol.register(
            statusCode: 403,
            body: Data(#"{"code":"GUEST_TRIAL_EXHAUSTED","message":"x","details":{"reason":"used_up"}}"#.utf8),
            headers: ["X-AI-Guest-Trial-Remaining": "0"]
        )
        let trial = FakeGuestTrial(endpoint: endpoint)
        let api = VoiceSessionAPI(session: StubURLProtocol.makeSession(), guestTrial: trial) {
            throw ServiceAuthError.notSignedIn
        }

        await #expect(throws: VoiceSessionAPIError.guestTrialExhausted) {
            try await api.send(Self.request, turnID: UUID(), tier: nil, trace: Self.trace())
        }
        #expect(trial.usedUpCount == 1)
        // 错误响应的头不当成“用掉了最后一次”，免得同一次用完提示两遍
        #expect(trial.recorded.isEmpty)
    }

    @Test("已登录时不碰免费试用：带登录凭证，不带设备 ID，也不读剩余次数")
    func signedInIgnoresGuestTrial() async throws {
        let endpoint = StubURLProtocol.register(
            statusCode: 200,
            body: Data(#"{"status":"reply","text":"ok"}"#.utf8),
            headers: ["X-AI-Guest-Trial-Remaining": "4"]
        )
        let trial = FakeGuestTrial(endpoint: endpoint)
        let api = VoiceSessionAPI(endpoint: endpoint, session: StubURLProtocol.makeSession(), guestTrial: trial) {
            "account-token"
        }

        _ = try await api.send(Self.request, turnID: UUID(), tier: nil, trace: Self.trace())

        #expect(trial.credentialRequests == 0)
        #expect(trial.recorded.isEmpty)
        let sent = try #require(StubURLProtocol.recordedRequests(for: endpoint).first)
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer account-token")
        #expect(sent.value(forHTTPHeaderField: "X-Guest-Device-Id") == nil)
    }

    @Test("未登录又拿不到试用身份：仍按未登录失败，不发请求")
    func guestWithoutCredentialsFails() async {
        let endpoint = StubURLProtocol.register(statusCode: 200)
        let trial = FakeGuestTrial(endpoint: endpoint, hasCredentials: false)
        let api = VoiceSessionAPI(session: StubURLProtocol.makeSession(), guestTrial: trial) {
            throw ServiceAuthError.notSignedIn
        }

        await #expect(throws: VoiceSessionAPIError.notSignedIn) {
            try await api.send(Self.request, turnID: UUID(), tier: nil, trace: Self.trace())
        }
        #expect(StubURLProtocol.recordedRequests(for: endpoint).isEmpty)
    }

    // MARK: - 辅助

    /// 一句话的会话请求。
    private static let request = VoiceSessionTurnRequest(
        locale: "zh-Hans", capabilities: [], now: "2026-12-08T12:30:00+08:00", defaultAccountId: nil,
        accounts: [], categories: [], events: [.user(text: "午饭 28", selectedOptionId: nil)], currency: "CNY"
    )

    /// 新的追踪信息。
    private static func trace() -> VoiceRequestTrace {
        VoiceRequestTrace(sessionID: "S", turn: 1, request: 1)
    }

    /// 每个测试独立的 UserDefaults。
    private static func makeDefaults() -> UserDefaults {
        let suite = "GuestAITrialTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// 不联网、不碰钥匙串的试用状态；地区固定为给定值。
    ///
    /// - Parameters:
    ///   - defaults: 保存次数的存储。
    ///   - region: 判断出的地区。
    private static func makeStore(defaults: UserDefaults, region: ServerRegion) -> GuestAITrialStore {
        if defaults.string(forKey: GuestAITrialStore.regionStorageKey) == nil {
            defaults.set(region.rawValue, forKey: GuestAITrialStore.regionStorageKey)
        }
        return GuestAITrialStore(
            defaults: defaults,
            deviceID: { nil },
            makeDeviceCheckToken: { nil },
            resolveRegion: { region },
            fetchStatus: { _ in throw URLError(.notConnectedToInternet) }
        )
    }

    /// 记录调用的假试用：身份固定指向给定地址。
    @MainActor
    private final class FakeGuestTrial: GuestAITrialProviding {
        /// 身份里的服务地址。
        let endpoint: URL

        /// 是否给出身份。
        let hasCredentials: Bool

        /// 取身份的次数。
        private(set) var credentialRequests = 0

        /// 记下的剩余次数。
        private(set) var recorded: [Int] = []

        /// 被标记用完的次数。
        private(set) var usedUpCount = 0

        init(endpoint: URL, hasCredentials: Bool = true) {
            self.endpoint = endpoint
            self.hasCredentials = hasCredentials
        }

        func credentials(forTurn turnID: UUID) async -> GuestAICredentials? {
            credentialRequests += 1
            guard hasCredentials else { return nil }
            return GuestAICredentials(deviceID: "device-1", deviceCheckToken: nil, endpoint: endpoint)
        }

        func recordRemaining(_ remaining: Int) {
            recorded.append(remaining)
        }

        func markUsedUp() {
            usedUpCount += 1
        }
    }
}
