import Foundation

/// 登录（Logto）与各后端的配置，以及只在部分环境开放的功能入口，按环境取值，见 `AppEnvironment`。
///
/// 每套环境有自己的 Logto：线上的与 yadoI 共用同一租户（同一账号两个 App 通用）；dev 的部署在 Mac mini 上，
/// 账号、应用都与线上无关。线上又分美国、广州两套服务器，按登录时定下的 `ServerRegion` 选（`prodGlobal` / `prodMainland`）。
/// 业务代码只读 `AuthConfig.endpoint` 这类当前环境、当前地区的值，不要自己按环境或地区分支，也不要把地址缓存下来：
/// 未登录时地区可能在下次登录时改变。
nonisolated enum AuthConfig {
    /// 随环境变化的一组取值。
    nonisolated struct Values: Sendable {
        /// Logto 服务地址（不含路径），OIDC issuer 由 Logto 拼成 `{endpoint}/oidc`。
        let endpoint: String

        /// Logto Console 中 yadoA 原生应用的 App ID；每套 Logto 的应用是独立的。
        let appId: String

        /// 登录完成后的回调地址，必须与 Logto 应用配置中的 Redirect URI 完全一致。
        ///
        /// scheme 必须全小写：SDK 内部会对 scheme 调用 `lowercased()`，
        /// 若写成 Bundle ID 原样的 `com.yado.yadoA`，回调将无法匹配。
        let redirectUri: String

        /// AI 交互服务（yado_ai）的地址（不含路径）。
        let aiServiceEndpoint: String

        /// yadoA 后端（yadoA_be，云端同步）的地址（不含路径）。
        let syncServiceEndpoint: String

        /// 芽豆公共服务（yado_hub）的地址（不含路径）。
        let hubServiceEndpoint: String

        /// 这套环境是否提供“帮助改进 AI”（向 yado_ai 发送 `X-AI-Trace-Consent`，由服务端把内容上报给 Langfuse）。
        ///
        /// Langfuse 写进隐私政策和第三方共享清单之前，线上必须为 false；之后要开，先改政策并部署，再把 prod 改为 true。
        let isAITraceConsentAvailable: Bool

        /// 这套环境是否开放邮箱账号：登录页的「邮箱登录」按钮，以及「账号与安全」里绑定 / 更换邮箱的入口。
        ///
        /// 依赖 Logto 支持 OIDC step-up（只有 Apple 的用户验证身份要用，OIDC discovery 里要有 `acr_values_supported`）、
        /// 配好邮件连接器，以及账户中心的 email 字段为 Edit，见 `docs/todos/2026-10-18-auth-profile-todo.md`
        /// 的「Logto 后台配置清单」。两套环境都已配好（线上 2026-11-20 升到 Logto 1.46.0）。为 false 时邮箱行只读显示。
        let isEmailAccountAvailable: Bool

        /// 这套环境是否开放在「账号与安全」里设置 / 修改密码（Account API `POST /api/my-account/password`）。
        ///
        /// 需要 Logto 账户中心的 password 字段为 Edit；绑定了邮箱的账号要先用邮箱验证码验证身份，所以也依赖邮件连接器。
        /// 为 false 时密码行只读显示。
        let isPasswordChangeAvailable: Bool

        /// 这套 Logto 里 Apple 社交连接器的 ID，「账号与安全」里关联 Apple 用；nil 表示这套环境不开放 App 内关联。
        ///
        /// 关联时 Apple 授权完回到 `{endpoint}/callback/{连接器 ID}`，这个地址要在 Apple 开发者后台的 Services ID 里登记为
        /// Return URL；Logto 不会再跳回 App，由云服务器 nginx 把 `state` 以 `yadoa_` 开头的回程 302 到
        /// `{redirectUri 的 scheme}://apple-link?…`（dev 的规则在 Air 上 `~/yado-dev-tools/server/install-dev-proxy.sh`）。
        /// 线上的规则在云服务器 `/opt/yado/nginx/conf.d/accounts.yado1225.top.conf`。
        /// dev 清空 Logto 数据后连接器 ID 会变，要跟着改。
        let appleSocialConnectorID: String?

        /// 这套环境的设置页「关于」里是否显示「重看引导」。
        ///
        /// 线上暂时只藏入口，首次引导和重看模式（`OnboardingStore(mode: .replay)`）的代码都保留；要放回来时把 prod 改为 true。
        let isOnboardingReplayAvailable: Bool

        /// 这套环境的语音会话卡片上，耗时概要那一行能不能点开整棵耗时树（`VoiceTurnTimingView`）。
        ///
        /// 耗时概要本身只在 DEBUG 包和 TestFlight 包显示（`VoiceTimingFeature.isSummaryVisible`），这里只管能不能展开：
        /// 线上环境（DebugProd、TestFlight 包）只留总耗时，免得卡片被耗时明细撑高；要逐步细看去「开发 → 语音耗时」。
        let isVoiceTimingDetailAvailable: Bool

        /// 截图记账设置页「立即添加」打开的快捷指令模板（iCloud 共享链接），点开后系统直接显示「添加快捷指令」。
        ///
        /// 模板里第二步「交给芽豆账本」写死了 App 的 Bundle ID，dev 包和线上包各要一份；
        /// 链接只能在快捷指令 App 里「共享 → 拷贝 iCloud 链接」生成，模板源文件和生成方法见仓库 `shortcuts/README.md`。
        /// 这是中文名「芽豆账本截图记账」的那份，App 界面是中文时用。
        let screenshotShortcutTemplateURL: String

        /// 英文名「Yado Asset Screenshot Bookkeeping」的那份，App 界面不是中文时用；
        /// 加到快捷指令里的名字就是用户在「轻点背面」列表里要找的名字，和引导页文字对得上。
        let screenshotShortcutTemplateURLEnglish: String
    }

    // 各套取值对模块内可见（而非 private），测试可以同时断言各套环境；业务代码只读下面的当前值。

    /// dev 环境：Mac mini 上的整套服务，对外是公网域名（`dev-` 开头），由云服务器的 nginx 转发到 mini。
    /// 设备不需要装 Tailscale，能上网就能访问。
    static let dev = Values(
        endpoint: "https://dev-accounts.yado1225.top",
        appId: "7snnjg90shlsuamug4zez",
        redirectUri: "com.yado.yadoa.dev://callback",
        aiServiceEndpoint: "https://dev-ai-api.yado1225.top",
        syncServiceEndpoint: "https://dev-yadoa-api.yado1225.top",
        hubServiceEndpoint: "https://dev-hub-api.yado1225.top",
        isAITraceConsentAvailable: true,
        isEmailAccountAvailable: true,
        isPasswordChangeAvailable: true,
        appleSocialConnectorID: "5h6hh92rverfc70a38tk8",
        isOnboardingReplayAvailable: true,
        isVoiceTimingDetailAvailable: true,
        // 交给 dev 包（top.yado1225.yadoA.dev）的模板
        screenshotShortcutTemplateURL: "https://www.icloud.com/shortcuts/a33c965ea06f4e6a8d0031b17d01b412",
        screenshotShortcutTemplateURLEnglish: "https://www.icloud.com/shortcuts/0b2aa94371de47148f85c6ab7a2d0188"
    )

    /// 线上环境的美国服务器：中国大陆以外的账号（`ServerRegion.global`）。
    ///
    /// 主域名一直指向美国，不认地区的旧版本 App 也连这里。
    static let prodGlobal = Values(
        endpoint: "https://accounts.yado1225.top",
        appId: "rgne9x102v0qrifpqakl6",
        redirectUri: "com.yado.yadoa://callback",
        aiServiceEndpoint: "https://ai-api.yado1225.top",
        syncServiceEndpoint: "https://yadoa-api.yado1225.top",
        hubServiceEndpoint: "https://hub-api.yado1225.top",
        isAITraceConsentAvailable: false,
        isEmailAccountAvailable: true,
        isPasswordChangeAvailable: true,
        appleSocialConnectorID: "iyxaim1nvvp792xmq1fjr",
        isOnboardingReplayAvailable: false,
        isVoiceTimingDetailAvailable: false,
        screenshotShortcutTemplateURL: "https://www.icloud.com/shortcuts/371a7a6fae0e47b8b494db824d28bd0d",
        screenshotShortcutTemplateURLEnglish: "https://www.icloud.com/shortcuts/3a7e41966d834a4592d82856baba9bd2"
    )

    /// 线上环境的广州服务器：App Store 地区为中国大陆的账号（`ServerRegion.mainland`），域名在美国那套前面加 `cn-`。
    ///
    /// 广州的 Logto 是从美国复制过去的，应用 ID、回调地址、Apple 连接器 ID 都和美国相同，只换域名；
    /// 各开关也和美国保持一致。Apple 关联的回程 `{endpoint}/callback/{连接器 ID}` 要在 Apple 开发者后台另外登记一次。
    static let prodMainland = Values(
        endpoint: "https://cn-accounts.yado1225.top",
        appId: prodGlobal.appId,
        redirectUri: prodGlobal.redirectUri,
        aiServiceEndpoint: "https://cn-ai-api.yado1225.top",
        syncServiceEndpoint: "https://cn-yadoa-api.yado1225.top",
        hubServiceEndpoint: "https://cn-hub-api.yado1225.top",
        isAITraceConsentAvailable: prodGlobal.isAITraceConsentAvailable,
        isEmailAccountAvailable: prodGlobal.isEmailAccountAvailable,
        isPasswordChangeAvailable: prodGlobal.isPasswordChangeAvailable,
        appleSocialConnectorID: prodGlobal.appleSocialConnectorID,
        isOnboardingReplayAvailable: prodGlobal.isOnboardingReplayAvailable,
        isVoiceTimingDetailAvailable: prodGlobal.isVoiceTimingDetailAvailable,
        screenshotShortcutTemplateURL: prodGlobal.screenshotShortcutTemplateURL,
        screenshotShortcutTemplateURLEnglish: prodGlobal.screenshotShortcutTemplateURLEnglish
    )

    /// 某个环境、某个服务器地区对应的取值。
    ///
    /// - Parameters:
    ///   - environment: 构建所连的环境。
    ///   - region: 服务器地区；dev 环境只有一套服务，忽略它。
    /// - Returns: 对应的一组取值。
    static func values(for environment: AppEnvironment, region: ServerRegion) -> Values {
        switch (environment, region) {
        case (.dev, _): dev
        case (.prod, .global): prodGlobal
        case (.prod, .mainland): prodMainland
        }
    }

    /// 当前环境、当前服务器地区（`ServerRegion.current`）的取值。
    ///
    /// 线上环境的地区在登录时定下、退出登录前不变，所以每次读到的都和当前登录凭证是同一套服务器。
    static var current: Values {
        values(for: AppEnvironment.current, region: ServerRegion.current)
    }

    /// Logto 服务地址（不含路径）。
    static var endpoint: String { current.endpoint }

    /// Logto Console 中 yadoA 原生应用的 App ID。
    static var appId: String { current.appId }

    /// 登录完成后的回调地址。
    static var redirectUri: String { current.redirectUri }

    /// AI 交互服务（yado_ai）在 Logto 中注册的 API resource 标识；调用 AI 接口时请求它的 access token。
    ///
    /// 它只是标识字符串，不要求可访问，两套环境用同一个值。
    /// 登录时必须一并申请该 resource，否则 refresh token 无法换取它的 access token；
    /// 新增 resource 前已登录的设备需要重新登录一次。
    static let aiServiceResource = "https://api.yado1225.top/ai"

    /// 用户求助邮箱：本地账本打不开时，阻断页「发邮件联系我们」的收件人，打不开邮件时也显示这个地址供拷贝。
    ///
    /// 所有环境都用同一个地址，和 yado_run 官网的 `contact.email`、法律文档里的联系邮箱一致。
    /// Swift 代码里只在这里写这个地址，其他地方一律读 `AuthConfig.supportEmail`。
    static let supportEmail = "yado.support@gmail.com"

    /// AI 交互服务在当前环境的地址（不含路径）。
    static var aiServiceEndpoint: String { current.aiServiceEndpoint }

    /// AI 交互服务在当前环境的地址，供发请求用。
    static var aiServiceURL: URL { url(aiServiceEndpoint, name: "aiServiceEndpoint") }

    /// 当前环境下某个服务器地区的 AI 交互服务地址，供未登录时发请求用（会员页不带凭证、AI 试用带游客头）。
    ///
    /// 未登录时没有登录时定下的地区，地区按 App Store 地区现算，见 `ServerRegion.resolvedFromStorefront(read:)`。
    /// dev 环境只有一套服务，忽略地区。
    ///
    /// - Parameter region: 服务器地区。
    /// - Returns: 地址（不含路径）。
    static func aiServiceURL(for region: ServerRegion) -> URL {
        url(values(for: AppEnvironment.current, region: region).aiServiceEndpoint, name: "aiServiceEndpoint")
    }

    /// yadoA 后端（yadoA_be，云端同步）在 Logto 中注册的 API resource 标识；调用同步接口时请求它的 access token。
    ///
    /// 与后端的 `LOGTO_AUDIENCE` 逐字一致，两套环境用同一个值；登录时同样必须一并申请，新增前已登录的设备需要重新登录一次。
    static let syncServiceResource = "https://api.yado1225.top/yadoa"

    /// yadoA 后端在当前环境的地址（不含路径）。
    static var syncServiceEndpoint: String { current.syncServiceEndpoint }

    /// yadoA 后端在当前环境的地址，供发请求用。
    static var syncServiceURL: URL { url(syncServiceEndpoint, name: "syncServiceEndpoint") }

    /// 芽豆公共服务（yado_hub：意见反馈等各产品共用的功能）在 Logto 中注册的 API resource 标识；调用公共服务接口时请求它的 access token。
    ///
    /// 与后端的 `LOGTO_AUDIENCE` 逐字一致，两套环境用同一个值；登录时同样必须一并申请，新增前已登录的设备需要重新登录一次。
    /// Logto 后台必须先建好这个 resource：登录时申请了不存在的 resource，整个登录都会失败。
    static let hubServiceResource = "https://api.yado1225.top/hub"

    /// 芽豆公共服务在当前环境的地址（不含路径）。
    static var hubServiceEndpoint: String { current.hubServiceEndpoint }

    /// 芽豆公共服务在当前环境的地址，供发请求用。
    static var hubServiceURL: URL { url(hubServiceEndpoint, name: "hubServiceEndpoint") }

    /// 当前环境是否提供“帮助改进 AI”；为 false 时没有入口和页面，也不会带上报头。
    static var isAITraceConsentAvailable: Bool { current.isAITraceConsentAvailable }

    /// 当前环境是否开放邮箱账号（邮箱登录、绑定 / 更换邮箱）；为 false 时没有这两个入口，邮箱行只读。
    static var isEmailAccountAvailable: Bool { current.isEmailAccountAvailable }

    /// 当前环境是否开放设置 / 修改密码；为 false 时密码行只读。
    static var isPasswordChangeAvailable: Bool { current.isPasswordChangeAvailable }

    /// 当前环境 Apple 社交连接器的 ID；nil 时「账号与安全」里没有关联 Apple 的入口。
    static var appleSocialConnectorID: String? { current.appleSocialConnectorID }

    /// 当前环境是否开放在 App 内关联 Apple。
    static var isAppleLinkAvailable: Bool { appleSocialConnectorID != nil }

    /// 当前环境的设置页是否显示「重看引导」。
    static var isOnboardingReplayAvailable: Bool { current.isOnboardingReplayAvailable }

    /// 当前环境的语音耗时概要能不能点开明细；为 false 时只显示一行概要。
    static var isVoiceTimingDetailAvailable: Bool { current.isVoiceTimingDetailAvailable }

    /// 当前环境截图记账「立即添加」打开的快捷指令模板：App 界面是中文（简体、繁体）时用中文名的那份，其他语言用英文名的那份。
    ///
    /// - Parameter locale: App 里选的语言。
    /// - Returns: 模板的 iCloud 链接。
    static func screenshotShortcutTemplateURL(for locale: Locale) -> URL {
        if locale.language.languageCode == .chinese {
            return url(current.screenshotShortcutTemplateURL, name: "screenshotShortcutTemplateURL")
        }
        return url(current.screenshotShortcutTemplateURLEnglish, name: "screenshotShortcutTemplateURLEnglish")
    }

    /// 登录回调地址的 scheme（如 `com.yado.yadoa.dev`）；关联 Apple 时云服务器 nginx 也跳回这个 scheme，
    /// `ASWebAuthenticationSession` 据此识别回程。
    static var callbackScheme: String { URL(string: redirectUri)?.scheme ?? "" }

    /// 把写死的地址转成 URL；地址是常量，非法即为配置写错，应尽早暴露。
    private static func url(_ text: String, name: String) -> URL {
        guard let url = URL(string: text) else {
            preconditionFailure("AuthConfig.\(name) 不是合法 URL：\(text)")
        }
        return url
    }
}
