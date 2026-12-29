import Foundation

/// 从服务端取截图记账用的公开内容（默认说明、识别规则）：不用登录、不带账号、不扣点。
enum ScreenshotServerContent {
    /// 识别规则的接口路径。
    static let rulesPath = "v1/yadoa/voice-session/screenshot-rules"

    /// 单次请求的超时：取不到就用手上这份，不让用户等。
    static let requestTimeout: TimeInterval = 10

    /// 隔多久才再取一次规则；开发版每次都取，管理端刚发布的马上能试。
    #if ENV_DEV
    static let rulesInterval: TimeInterval = 0
    #else
    static let rulesInterval: TimeInterval = 60 * 60
    #endif

    /// 上次取到规则的时刻，只记在内存里：App 重新启动就再取一次。
    private static var rulesFetchedAt: Date?

    /// 取一次最新的识别规则存下，下一张截图起用；一小时内取过的不再取，取不到时保留手上这份，不提示。
    ///
    /// 调用前要先确认允许联网。
    ///
    /// - Parameters:
    ///   - isSignedIn: 是否已登录。
    ///   - now: 现在的时刻。
    ///   - endpoint: AI 服务地址；为空时按登录状态取，测试可注入。
    ///   - session: 网络会话；测试可注入。
    ///   - defaults: 偏好设置；测试注入临时的一份。
    static func refreshRules(
        isSignedIn: Bool,
        now: Date = .now,
        endpoint: URL? = nil,
        session: URLSession = .shared,
        defaults: UserDefaults = .standard
    ) async {
        if endpoint == nil, let rulesFetchedAt, now.timeIntervalSince(rulesFetchedAt) < rulesInterval { return }
        guard let data = await fetch(rulesPath, isSignedIn: isSignedIn, endpoint: endpoint, session: session),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object.keys.contains("version"), object.keys.contains("rules")
        else { return }
        if endpoint == nil { rulesFetchedAt = now }
        if ScreenshotRulesStore.release(from: data) != nil {
            defaults.set(data, forKey: ScreenshotRulesStore.storageKey)
        } else if object["rules"] is NSNull {
            // 服务端退回到了没发布过的状态，跟着用自带的
            defaults.removeObject(forKey: ScreenshotRulesStore.storageKey)
        }
    }

    /// 取一次；没登录时本机没存地区，按 App Store 地区现算该连哪套服务器。
    ///
    /// - Returns: 响应正文；没联网、服务端没有这个接口时为 nil。
    static func fetch(_ path: String, isSignedIn: Bool, endpoint: URL?, session: URLSession) async -> Data? {
        let baseURL: URL
        if let endpoint {
            baseURL = endpoint
        } else if isSignedIn {
            baseURL = AuthConfig.aiServiceURL
        } else {
            baseURL = AuthConfig.aiServiceURL(for: await GuestAITrial.resolveRegion())
        }
        var request = URLRequest(url: baseURL.appending(path: path))
        request.timeoutInterval = requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AppVersion.apply(to: &request)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return data
    }
}
