import Foundation

/// 截图记账的默认说明：AI 识别时芽豆随图告诉 AI 的那段话，用户在「给 AI 的补充」页能看、不能改。
///
/// 正本在 yado_ai（`prompt.ts` 的 `SCREENSHOT_PROMPTS`）：认截图时由服务端直接用最新的那份，改了不用等 App 发版。
/// App 从 `GET /v1/yadoa/voice-session/screenshot-prompt` 取一份存在手机里给用户看；还没取到、没联网时用上次存的，
/// 从没取到过时用随 App 带的那份（`shortcut.screenshot.auto.prompt`）。
/// 这里取到的也会随截图放在 `text` 里，只给还不认识 `screenshot` 字段的旧服务端用。
enum ScreenshotDefaultPrompts {
    /// 偏好设置里的键，存 [语言代码: 默认说明]。
    static let storageKey = "screenshotBookkeeping.defaultPrompts"

    /// 取默认说明的接口路径，不用登录、不扣点。
    static let path = "v1/yadoa/voice-session/screenshot-prompt"

    /// 单次请求的超时：取不到就显示手上这份，不让用户等。
    static let requestTimeout: TimeInterval = 10

    /// 接口的响应：三种界面语言一次给全，换语言时不用再取。
    private struct Response: Decodable {
        let prompts: [String: String]
    }

    /// 某种语言的默认说明：先用上次从服务端取到的，没有时用随 App 带的。
    ///
    /// - Parameters:
    ///   - locale: 界面语言。
    ///   - defaults: 偏好设置；测试注入临时的一份。
    static func text(for locale: Locale, defaults: UserDefaults = .standard) -> String {
        let stored = defaults.dictionary(forKey: storageKey)?[BillImportFlowContext.languageTag(for: locale)] as? String
        if let stored, !stored.isEmpty { return stored }
        return AccountLocalization.string("shortcut.screenshot.auto.prompt", locale: locale)
    }

    /// 从服务端取一次最新的默认说明并存下；取不到（没联网、旧服务端没有这个接口）时保留手上这份，不提示。
    ///
    /// 调用前要先确认允许联网。没登录时本机没存地区，按 App Store 地区现算该连哪套服务器。
    ///
    /// - Parameters:
    ///   - isSignedIn: 是否已登录。
    ///   - endpoint: AI 服务地址；为空时按登录状态取，测试可注入。
    ///   - session: 网络会话；测试可注入。
    ///   - defaults: 偏好设置；测试注入临时的一份。
    static func refresh(
        isSignedIn: Bool,
        endpoint: URL? = nil,
        session: URLSession = .shared,
        defaults: UserDefaults = .standard
    ) async {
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
              (response as? HTTPURLResponse)?.statusCode == 200,
              let prompts = try? JSONDecoder().decode(Response.self, from: data).prompts
        else { return }
        let usable = prompts.filter { !$0.value.isEmpty }
        guard !usable.isEmpty else { return }
        defaults.set(usable, forKey: storageKey)
    }
}
