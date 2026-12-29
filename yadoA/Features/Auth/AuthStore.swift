import Foundation
import Logto
import LogtoClient
import Observation
import StoreKit

/// 登录状态中心：封装 Logto 客户端，向界面暴露登录态与用户信息。
///
/// 登录由 SDK 打开 Logto 托管的登录页完成，App 自身不接触用户密码；
/// 凭证的持久化与续期由 SDK 处理（存于 Keychain），但 SDK 不排队，换 token 和退出登录都要经过 `tokenGate`。
/// 登录与否不影响本地账本：记账、账户等数据始终保存在本机，不读取登录身份。
@Observable
final class AuthStore {
    /// 本地是否持有有效凭证。
    private(set) var isAuthenticated: Bool

    /// 已登录用户的资料；未登录或解析失败时为 nil。
    private(set) var profile: AccountProfile?

    /// 已登录用户的展示名称：优先取昵称，没有时取用户名；未登录或资料为空时为 nil。
    var displayName: String? {
        profile?.displayName
    }

    /// 最近一次登录失败的错误详情；用户主动取消登录不计为错误，界面展示后应调用 `dismissError()` 清除。
    private(set) var errorMessage: String?

    /// 是否正在执行登录或退出，用于禁用按钮避免重复触发。
    private(set) var isBusy = false

    /// 正在注销芽豆账号：从调服务端删除到退出登录结束都为 true，由「账号与安全」页的注销流程标记。
    ///
    /// 期间设置页不能退出登录：yado_hub 还在依次删各服务的数据，凭证一清，中途失败时就不能接着用这个账号重试，
    /// 账号会只删一半，本机账本也来不及按用户的选择处理。
    private(set) var isDeletingAccount = false

    /// 正在重新走一遍 Logto 托管页（`reauthenticate`）：从打开托管页之前到处理完结果（含换账号时退出登录）都为 true。
    ///
    /// 期间不发放任何 resource 的 access token：SDK 登录成功后 `sub` 已是托管页里登的账号，
    /// 缓存里却还有原账号的 resource token，换了账号时到退出登录清空凭证之前，不能让同步、AI 等请求拿到它们。
    private var isReauthenticating = false

    /// 本机凭证被清掉后调用，参数是被退出的账号 ID：主动退出登录、凭证失效自动退出、重新登录时换了账号都会触发。
    ///
    /// 用来清理按账号存放、退出后不该留在本机的缓存（例如数据联动的物品估值汇总）。
    /// 只能有一个接收方，由 `DataLinkStore.init(authStore:isNetworkAllowed:)` 设置。
    @ObservationIgnored var onSignedOut: ((String) -> Void)?

    /// 是否可以更换头像：登录了就能换，图片交给 yado_hub 审核和保存（见 `ProfileAPI`）。
    var canChangeAvatar: Bool {
        isAuthenticated
    }

    /// Logto 客户端，连当前服务器地区（`ServerRegion.current`）那套 Logto。
    ///
    /// 只在未登录时按新地区重建（见 `rebuildClientIfEndpointChanged()`）；已登录时地区不变，客户端也不换。
    /// 凭证存在钥匙串里、不分地区，所以存下的地区必须始终和凭证所属的服务器一致。
    private var client: LogtoClient

    /// 建 `client` 时用的 Logto 地址，用来判断地区变了以后要不要重建。
    private var clientEndpoint: String

    /// 换 access token、退出登录都经它排队：几个请求同时拿同一个 refresh token 去换，会让整个登录作废。
    ///
    /// 不要绕过它直接调 `client.getAccessToken`、`client.fetchUserInfo` 或 `client.signOut`。
    private let tokenGate = AccessTokenGate()

    /// 启动时钥匙串还打不开、凭证没读出来（例如手机重启后没解锁过，系统就提前拉起了 App），等 `reloadCredentialsIfUnread()` 补读。
    @ObservationIgnored private var isCredentialUnread = false

    /// 读取 App Store 地区（StoreKit `Storefront.countryCode`）的动作，登录时用来判断服务器地区；读到空值时返回 nil。
    ///
    /// 登录时经 `ServerRegion.lookUpStorefront(timeout:read:)` 调用，最多等 `ServerRegion.storefrontTimeout`。
    private let storefrontCountryCode: @Sendable () async -> String?

    /// 当前是否允许联网：中国大陆地区同意隐私政策之前为 false。
    ///
    /// 为 false 时登录、刷新资料和获取服务凭证都不会发出请求；默认恒为 true，预览和测试无需关心。
    private let isNetworkAllowed: () -> Bool

    /// - Parameters:
    ///   - isNetworkAllowed: 查询当前是否允许联网的闭包，由 App 入口接到隐私政策同意状态上。
    ///   - storefrontCountryCode: 读取 App Store 地区的动作，默认读 StoreKit 当前的 `Storefront`。
    init(
        isNetworkAllowed: @escaping () -> Bool = { true },
        storefrontCountryCode: @escaping @Sendable () async -> String? = { await Storefront.current?.countryCode }
    ) {
        self.isNetworkAllowed = isNetworkAllowed
        self.storefrontCountryCode = storefrontCountryCode
        let client = Self.makeClientMatchingStoredCredentials()
        self.client = client
        clientEndpoint = AuthConfig.endpoint
        isAuthenticated = client.isAuthenticated
        profile = Self.readProfile(from: client)
        isCredentialUnread = !client.isAuthenticated && StoredRefreshToken.read() == .unreadable
        #if DEBUG
        // 截内购审核图时点数页要显示已登录的样子；只改界面状态，没有凭证，真实请求照样会失败
        if AppStoreScreenshotFixture.signsInDemoAccount {
            isAuthenticated = true
            profile = AppStoreScreenshotFixture.demoProfile
        }
        #endif
    }

    /// 启动时没能打开钥匙串的，回到前台时再读一次凭证，免得明明登录着却显示没登录；其他情况什么都不做。
    ///
    /// - Returns: true 表示这次补读了凭证，调用方要接着重做启动时的大陆账号隐私政策同意检查。
    func reloadCredentialsIfUnread() -> Bool {
        guard isCredentialUnread, !isBusy, !client.isAuthenticated, StoredRefreshToken.read() != .unreadable else { return false }
        isCredentialUnread = false
        client = Self.makeClientMatchingStoredCredentials()
        clientEndpoint = AuthConfig.endpoint
        isAuthenticated = client.isAuthenticated
        profile = Self.readProfile(from: client)
        return true
    }

    /// 发起登录，弹出 Logto 托管的登录 / 注册页。
    ///
    /// - Parameter method: 登录方式。第三方方式跳过 Logto 的方式选择，直接进入该连接器；
    ///   邮箱直接进入邮箱输入页；账号密码打开托管页的默认首页。
    func signIn(method: AuthSignInMethod) async {
        guard isNetworkAllowed() else { return }
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        // 打开登录页之前定下这次连哪套服务器：登录页本身就属于那套服务器的 Logto
        await chooseServerRegionForSignIn()

        do {
            try await client.signInWithBrowser(
                redirectUri: AuthConfig.redirectUri,
                directSignIn: method.socialProvider.map {
                    LogtoCore.DirectSignInOptions(method: .social, target: $0.connectorTarget)
                },
                extraParams: method.extraParams
            )
            isAuthenticated = true
            profile = Self.readProfile(from: client)
        } catch {
            isAuthenticated = client.isAuthenticated
            profile = Self.readProfile(from: client)
            // 用户点了关闭不是异常，不必打扰
            errorMessage = Self.isUserCancellation(error) ? nil : Self.describe(error)
        }
    }

    /// 退出登录并清除本机凭证，不触碰本地账本数据。
    func signOut() async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        let signedOutUserID = userID
        await signOutClient()
        isAuthenticated = client.isAuthenticated
        profile = nil
        resetServerRegionAfterSignOut()
        if let signedOutUserID { onSignedOut?(signedOutUserID) }
    }

    // MARK: - 服务器地区

    #if DEBUG
    /// 开发页手动指定服务器地区（nil 表示按 App Store 地区判断），未登录时立即按它切换；已登录时什么都不做。
    ///
    /// 用来拿 DebugProd 包测大陆那套服务器：手动指定的地区会一直保留，之后每次登录都按它来，退出登录也不清掉。
    ///
    /// - Parameter region: 手动指定的地区；nil 表示取消手动指定。
    func setServerRegionOverride(_ region: ServerRegion?) {
        guard !client.isAuthenticated, !isAuthenticated, !isBusy else { return }
        if let region {
            UserDefaults.standard.set(region.rawValue, forKey: ServerRegion.debugOverrideStorageKey)
            ServerRegion.save(region, to: .standard)
        } else {
            UserDefaults.standard.removeObject(forKey: ServerRegion.debugOverrideStorageKey)
            ServerRegion.reset(in: .standard)
        }
        rebuildClientIfEndpointChanged()
    }
    #endif

    /// 登录前定下服务器地区：开发页手动指定过就用它，否则读 App Store 地区（`CHN` 连广州，其他或读到空值连美国；
    /// 5 秒内没读完就按手机地区，`CN` 连广州、其他连美国），存下来，地区变了就按新地区重建 Logto 客户端。
    ///
    /// 已登录时直接返回，绝不切换地区：钥匙串里的凭证属于原来那套服务器。
    private func chooseServerRegionForSignIn() async {
        guard !client.isAuthenticated else { return }
        // StoreKit 偶尔卡住不返回，限时读取，免得登录按钮一直转圈
        let region = await ServerRegion.resolvedFromStorefront(read: storefrontCountryCode)
        // 等待 StoreKit 期间状态可能已变（例如别处登录成功），再确认一次
        guard !client.isAuthenticated else { return }
        ServerRegion.save(region, to: .standard)
        rebuildClientIfEndpointChanged()
    }

    /// 本机凭证清空后清掉存下的服务器地区（回到默认的美国），下次登录时重新判断；客户端跟着换回默认地区。
    ///
    /// 主动退出、注销后的退出、凭证失效被清掉、重新登录时换了账号都会走到这里。
    private func resetServerRegionAfterSignOut() {
        guard !client.isAuthenticated else { return }
        ServerRegion.reset(in: .standard)
        rebuildClientIfEndpointChanged()
    }

    /// 当前地区的 Logto 地址和 `client` 用的不同时重建客户端；已登录时不重建。
    ///
    /// 各后端的地址不用另外处理：业务代码每次请求都读 `AuthConfig` 的当前值。
    private func rebuildClientIfEndpointChanged() {
        guard !client.isAuthenticated, AuthConfig.endpoint != clientEndpoint else { return }
        client = Self.makeClient()
        clientEndpoint = AuthConfig.endpoint
    }

    /// 从 Logto 拉取最新资料，覆盖登录时 ID token 里的快照。
    ///
    /// ID token 只记录登录那一刻的资料，在其他端改过昵称后需靠这里刷新；
    /// 网络等临时失败时静默保留现有资料；凭证已失效（被撤销、用户被删除）时清除本地凭证，界面回到未登录。
    func refreshProfile() async {
        // 重新走托管页期间 `sub` 可能已换成另一个账号，结果由 `reauthenticate` 自己写回
        guard isNetworkAllowed(), !isReauthenticating else { return }
        guard client.isAuthenticated else { return }
        // 不用 SDK 的 `fetchUserInfo()`：它会绕过 `tokenGate` 自己去换 token。凭证失效时 `issueToken` 已经清掉凭证
        guard let token = try? await issueToken(for: nil),
              let endpoint = client.oidcConfig?.userinfoEndpoint,
              let userInfo = try? await LogtoCore.fetchUserInfo(userInfoEndpoint: endpoint, accessToken: token)
        else { return }
        // 等待期间可能已退出登录，此时不能把资料写回
        guard isAuthenticated else { return }
        profile = AccountProfile(
            name: userInfo.name,
            username: userInfo.username,
            avatarURL: userInfo.picture.flatMap(URL.init(string:))
        )
    }

    /// 获取调用 AI 交互服务的 access token；没过期的直接用，过期时用 refresh token 续期。
    ///
    /// - Returns: 面向 `AuthConfig.aiServiceResource` 的 access token。
    /// - Throws: `ServiceAuthError`，见 `accessToken(forResource:)`。
    func accessTokenForAIService() async throws -> String {
        try await accessToken(forResource: AuthConfig.aiServiceResource)
    }

    /// 获取调用 yadoA 后端（云端同步）的 access token；没过期的直接用，过期时用 refresh token 续期。
    ///
    /// - Returns: 面向 `AuthConfig.syncServiceResource` 的 access token。
    /// - Throws: `ServiceAuthError`，见 `accessToken(forResource:)`。
    func accessTokenForSyncService() async throws -> String {
        try await accessToken(forResource: AuthConfig.syncServiceResource)
    }

    /// 获取调用芽豆公共服务（意见反馈等）的 access token；没过期的直接用，过期时用 refresh token 续期。
    ///
    /// - Returns: 面向 `AuthConfig.hubServiceResource` 的 access token。
    /// - Throws: `ServiceAuthError`，见 `accessToken(forResource:)`。
    func accessTokenForHubService() async throws -> String {
        try await accessToken(forResource: AuthConfig.hubServiceResource)
    }

    /// 当前登录用户的稳定 ID（Logto 的 `sub`），同步据此确认本机数据归属于当前账号。
    ///
    /// 未登录或 ID token 解析失败时为 nil。
    var userID: String? {
        guard client.isAuthenticated, let subject = try? client.getIdTokenClaims().sub, !subject.isEmpty else {
            return nil
        }
        return subject
    }

    /// 当前登录的 ID token 原文；未登录时为 nil。
    ///
    /// 重新登录（`reauthenticate(requiringStepUp:requiringFreshLogin:)`）成功后它就是托管页刚签发的那一份，
    /// 注销前的身份验证把它交给 yado_hub 验签。只用来转交，不要显示或写日志。
    var currentIDToken: String? {
        client.isAuthenticated ? client.idToken : nil
    }

    /// 换头像：把处理好的 JPEG 交给 yado_hub，审核通过后 hub 存进对象存储并写进 Logto 资料，成功后立即更新本地资料。
    ///
    /// - Parameter jpegData: `AvatarImageProcessor` 输出的 JPEG 数据。
    /// - Returns: 新头像的公开地址。
    /// - Throws: `ProfileUpdateError`；审核没通过时为 `.avatarRejected`。
    func uploadAvatar(jpegData: Data) async throws -> URL {
        guard isAuthenticated else {
            throw ProfileUpdateError.notSignedIn
        }
        let userID = userID
        let url = try await profileAPI.updateAvatar(jpegData: jpegData)
        // 等待期间可能已退出或换了账号，此时不能把结果写到别人的资料上；只改头像这一项，昵称等保留最新值
        guard isAuthenticated, self.userID == userID else { return url }
        profile?.avatarURL = url
        return url
    }

    /// 改昵称：交给 yado_hub，审核通过后 hub 写进 Logto 资料，成功后立即更新本地资料。
    ///
    /// 用户名同时是登录标识，暂不开放修改（Logto 账户中心里该字段是只读的）；
    /// 后续若开放，需由服务端控制修改频率，见 `docs/todos/2026-10-18-auth-profile-todo.md`。
    /// - Parameter name: 新昵称；nil 表示清空。
    /// - Throws: `ProfileUpdateError`；审核没通过时为 `.nameRejected`。
    func updateName(_ name: String?) async throws {
        guard isAuthenticated else {
            throw ProfileUpdateError.notSignedIn
        }
        let userID = userID
        let saved = try await profileAPI.updateName(name)
        // 同上：只改昵称这一项，头像等保留最新值
        guard isAuthenticated, self.userID == userID else { return }
        profile?.name = saved
    }

    /// 保存头像、昵称用的 yado_hub 资料接口；凭证取自公共服务的 access token。
    private var profileAPI: ProfileAPI {
        ProfileAPI { [weak self] in
            guard let self else { throw ServiceAuthError.notSignedIn }
            return try await self.accessTokenForHubService()
        }
    }

    // MARK: - 账号与安全

    /// 要求重新完成一次身份验证（OIDC step-up）时附加的参数。
    ///
    /// 只有 Apple 等第三方登录的账号没有 Logto 认可的身份验证方式，Logto 托管页收到这个参数后会让用户
    /// 用已关联的方式重新登录，再要求设置已验证的邮箱或密码。需要 Logto 支持 `acr_values`（dev 支持，线上的旧版本不支持）。
    static let stepUpExtraParams = ["acr_values": "urn:logto:acr:1fa"]

    /// 要求托管页重新登录一次时附加的参数。
    ///
    /// OIDC 的 `max_age=0` 要求托管页不沿用已有的登录会话、让用户重新登录；返回的 ID token 带新的 `auth_time`，
    /// yado_hub 据此判断用户是不是刚刚验证过本人（注销前的身份验证用它）。
    static let freshLoginExtraParams = ["max_age": "0"]

    /// 在已登录状态下重新走一遍 Logto 托管页：老会话补上新增的 scope，或为只有 Apple 的账号做 step-up。
    ///
    /// 打开托管页前记下当前 `sub`，回来后比对。SDK 登录成功后会覆盖 ID token 和 refresh token，
    /// 但只重置不带 resource 的 access token，同步、AI、反馈这些 resource 的 token 仍是原账号的缓存。
    /// 用户如果在托管页里登了另一个账号，这时 `userID` 已经是新账号、resource token 却还是原账号的，
    /// 状态不一致，所以直接退出登录（清空全部凭证），不经过退出登录的本机数据处理：
    /// 本机账本和同步绑定原样保留，和登录失效时一样；同步引擎只在绑定账号等于当前登录账号时才请求，
    /// 原账号的本机账本不会同步到新账号。之后用户重新登录原账号即恢复同步，登录别的账号时同步设置页会提示已绑定其他账号。
    ///
    /// SDK 的 `signOut` 会先离开主 actor，登录成功到凭证清空之间有空档；同步引擎只在每轮开始时比对账号，
    /// 之后每个请求各自取 token。所以整个过程（含托管页打开期间）`isReauthenticating` 都为 true，
    /// `accessToken(forResource:)` 一律不发 token，同步等请求按暂时不可用处理、稍后重试。
    ///
    /// - Parameters:
    ///   - requiringStepUp: 是否要求 step-up（附带 `stepUpExtraParams`）。
    ///   - requiringFreshLogin: 是否要求托管页重新登录（附带 `freshLoginExtraParams`），ID token 会带新的 `auth_time`；
    ///     注销前验证身份时为 true，默认 false。
    /// - Returns: 结果；用户关掉托管页时为 `.cancelled`，凭证不变。排队等待期间登录已失效时也返回 `.cancelled`，
    ///   这时凭证已经清掉，不会打开托管页。
    func reauthenticate(requiringStepUp: Bool, requiringFreshLogin: Bool = false) async -> AccountReauthenticationResult {
        guard isNetworkAllowed(), !isBusy, let originalUserID = userID else { return .cancelled }
        isBusy = true
        isReauthenticating = true
        defer {
            isReauthenticating = false
            isBusy = false
        }
        // 等已经在换的 token 换完：它晚于登录成功回来的话，会用旧登录的 refresh token 盖掉新的
        await tokenGate.exclusively {}
        // 等待期间，排在前面的刷新可能发现登录已失效、清掉了凭证（客户端可能已按默认地区重建），不能再用它打开托管页
        guard userID == originalUserID else { return .cancelled }

        var extraParams: [String: String] = [:]
        if requiringStepUp {
            extraParams.merge(Self.stepUpExtraParams) { _, new in new }
        }
        if requiringFreshLogin {
            extraParams.merge(Self.freshLoginExtraParams) { _, new in new }
        }

        do {
            try await client.signInWithBrowser(
                redirectUri: AuthConfig.redirectUri,
                extraParams: extraParams.isEmpty ? nil : extraParams
            )
        } catch {
            // 失败时 SDK 不会改动已有凭证
            isAuthenticated = client.isAuthenticated
            return Self.isUserCancellation(error) ? .cancelled : .failed(Self.describe(error))
        }

        let result = AccountReauthenticationResult.afterSignIn(originalUserID: originalUserID, currentUserID: userID)
        if result == .switchedAccount {
            // SDK 清空全部凭证后再撤销 refresh token，撤销失败可以忽略；signOut 会先离开主 actor，
            // 到它返回之前 `isReauthenticating` 仍为 true，期间不会发放原账号缓存的 resource token
            await signOutClient()
            isAuthenticated = client.isAuthenticated
            profile = nil
            resetServerRegionAfterSignOut()
            onSignedOut?(originalUserID)
        } else {
            isAuthenticated = client.isAuthenticated
            profile = Self.readProfile(from: client)
        }
        return result
    }

    /// 获取调用 Logto Account API（`/api/my-account`、`/api/verifications`）的 access token。
    ///
    /// 不指定 resource，拿到的是访问 Logto 自身用户接口的 token，SDK 会在过期时自动续期。
    ///
    /// - Throws: 不允许联网或网络失败时抛出 `AccountProfileError.network`；未登录或凭证已失效（此时已清除本地凭证）时抛出
    ///   `AccountProfileError.reauthenticationRequired`。
    func accessTokenForAccountAPI() async throws -> String {
        guard isNetworkAllowed() else { throw AccountProfileError.network }
        guard client.isAuthenticated else { throw AccountProfileError.reauthenticationRequired }
        do {
            return try await issueToken(for: nil)
        } catch ServiceAuthError.sessionExpired {
            throw AccountProfileError.reauthenticationRequired
        } catch {
            throw AccountProfileError.network
        }
    }

    /// 标记注销芽豆账号开始或结束，由「账号与安全」页的注销流程在开始时和结束时（含退出登录之后）调用。
    ///
    /// - Parameter inProgress: 是否正在注销。
    func setAccountDeletionInProgress(_ inProgress: Bool) {
        isDeletingAccount = inProgress
    }

    /// 创建「账号与安全」和绑定邮箱流程用的 Account API 客户端，每次调用都用当前登录凭证。
    func makeAccountSecurityClient() -> AccountSecurityClient {
        AccountSecurityClient(api: LogtoAccountAPI(endpoint: Self.endpointURL)) {
            try await self.accessTokenForAccountAPI()
        }
    }

    /// 错误提示展示完毕后清除，避免下次进入页面重复弹出。
    func dismissError() {
        errorMessage = nil
    }

    // MARK: - 私有方法

    /// 获取指定 API resource 的 access token。
    ///
    /// 同意隐私政策之前（`isNetworkAllowed()` 为 false）所有服务凭证都拿不到，
    /// 同步、AI、反馈、注销这些都要先取凭证的接口因此不会出网；这是统一的兜底关口。
    /// 重新走托管页期间（`isReauthenticating`）也不发放，避免托管页里换了账号时把原账号的缓存 token 交出去。
    ///
    /// - Parameter resource: 登录时已申请的 API resource 标识。
    /// - Returns: access token。
    /// - Throws: 不允许联网或正在重新登录时抛出 `ServiceAuthError.unavailable`；未登录时抛出 `ServiceAuthError.notSignedIn`；
    ///   凭证已失效时清除本地凭证并抛出 `ServiceAuthError.sessionExpired`；网络等其他失败抛出 `ServiceAuthError.unavailable`。
    private func accessToken(forResource resource: String) async throws -> String {
        guard isNetworkAllowed(), !isReauthenticating else { throw ServiceAuthError.unavailable }
        guard client.isAuthenticated else { throw ServiceAuthError.notSignedIn }
        return try await issueToken(for: resource)
    }

    /// 经 `tokenGate` 排队取 access token，只在服务器明确说登录无效时才清掉本地凭证。
    ///
    /// - Parameter resource: API resource 标识；nil 表示 Logto 自身的用户接口。
    /// - Returns: access token。
    /// - Throws: 登录失效（含排队期间退出了登录）时为 `ServiceAuthError.sessionExpired`；断网、超时、服务器出错等为 `ServiceAuthError.unavailable`。
    private func issueToken(for resource: String?) async throws -> String {
        try await tokenGate.token(for: resource) { [self] in
            // 轮到时再看一次：排队期间可能已经退出登录，或开始重新走托管页
            guard client.isAuthenticated else { throw ServiceAuthError.sessionExpired }
            guard resource == nil || !isReauthenticating else { throw ServiceAuthError.unavailable }
            do {
                let token = try await client.getAccessToken(for: resource)
                StoredRefreshToken.ensureSaved(client.refreshToken)
                return token
            } catch {
                if Self.isNoResponse(error) { throw AccessTokenGate.NoResponse() }
                throw await clearCredentialsIfRevoked(error) ? ServiceAuthError.sessionExpired : ServiceAuthError.unavailable
            }
        }
    }

    /// 清掉 SDK 存的全部凭证，并撤销远端的 refresh token。
    ///
    /// 排在正在换的 token 后面：它晚于清空回来的话，会把凭证又写回钥匙串。
    /// SDK 先清本机再撤销远端，撤销失败可以忽略。
    private func signOutClient() async {
        await tokenGate.exclusively { [self] in
            _ = await client.signOut()
        }
        tokenGate.forgetTokens()
    }

    /// 凭证已失效时清除本地凭证并回到未登录状态；网络等临时失败不处理。
    ///
    /// 只在 `issueToken` 排到的那次操作里调用，所以直接调 SDK 退出，不再排队。
    ///
    /// - Parameter error: 获取 token 时 SDK 抛出的错误。
    /// - Returns: 是否判定为凭证失效并已清除。
    private func clearCredentialsIfRevoked(_ error: Error) async -> Bool {
        guard Self.isCredentialRevoked(error) else { return false }
        // SDK 手里没有 refresh token，但钥匙串里有、或暂时打不开：是没读出来，不是登录失效
        if client.refreshToken == nil, StoredRefreshToken.read() != .missing { return false }
        let signedOutUserID = userID
        // 远端 refresh token 已不可用，撤销失败可以忽略；SDK 会先清空本地凭证
        await client.signOut()
        tokenGate.forgetTokens()
        isAuthenticated = client.isAuthenticated
        profile = nil
        resetServerRegionAfterSignOut()
        if let signedOutUserID { onSignedOut?(signedOutUserID) }
        return true
    }

    /// 判断错误是否表示本地凭证已不可用，需要重新登录。
    ///
    /// - 本地没有 refresh token；
    /// - Logto token 接口返回 400，且错误为 `invalid_grant`（refresh token 过期、被撤销或用户被删除）
    ///   或 `invalid_target`（登录时没有申请所需的 API resource，例如新增 resource 前已登录的设备）。
    ///
    /// 断网、超时、5xx 都不算。
    static func isCredentialRevoked(_ error: Error) -> Bool {
        guard let tokenError = error as? LogtoClientErrors.AccessToken else { return false }
        if tokenError.type == .noRefreshTokenFound { return true }
        guard case let .withCode(code, _, data)? = tokenError.innerError as? LogtoErrors.Response else { return false }
        return isRevokedTokenResponse(statusCode: code, body: data)
    }

    /// 判断换 token 时是不是没收到服务器的回复（断网、超时、连接中断）。
    ///
    /// SDK 把这些都报成 `notHttpResponse`，不带原来的 `URLError`；取登录配置时断网也算，外面包的是 `OidcConfig`。
    static func isNoResponse(_ error: Error) -> Bool {
        let innerError = (error as? LogtoClientErrors.AccessToken)?.innerError
            ?? (error as? LogtoClientErrors.OidcConfig)?.innerError
        guard case .notHttpResponse? = innerError as? LogtoErrors.Response else { return false }
        return true
    }

    /// 判断 Logto token 接口的错误响应是否表示凭证已不可用。
    ///
    /// - Parameters:
    ///   - statusCode: HTTP 状态码。
    ///   - body: 响应体；标准 OAuth 格式为 `{ "error": "invalid_grant" }`，Logto 也可能返回
    ///     `{ "code": "oidc.invalid_grant" }`。
    /// - Returns: 400 且错误为 `invalid_grant` 或 `invalid_target` 时返回 `true`。
    static func isRevokedTokenResponse(statusCode: Int, body: Data?) -> Bool {
        guard statusCode == 400,
              let body,
              let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        else { return false }
        let errorCodes = [object["error"], object["code"]].compactMap { $0 as? String }
        return errorCodes.contains { code in
            code.hasSuffix("invalid_grant") || code.hasSuffix("invalid_target")
        }
    }

    /// 登录时在 SDK 默认的 openid / offline_access / profile 之外额外申请的 scope。
    ///
    /// - `email`：Account API 返回 `primaryEmail` 和 `hasPrimaryEmail`，「账号与安全」据此显示邮箱；
    /// - `identities`：Account API 返回已关联的社交账号，据此显示 Apple 是否已关联。
    ///
    /// refresh token 的 scope 在登录时就定了，新增 scope 之前登录的设备要重新登录一次才能拿到，
    /// 「账号与安全」页会识别出来并提示重新登录（见 `AccountSecurityInfo.needsReauthentication`）。
    static let additionalScopes = [UserScope.email.rawValue, UserScope.identities.rawValue]

    /// 按钥匙串里的凭证建客户端：凭证属于另一个地区的服务器时，先把存下的地区改过去。
    ///
    /// 删掉重装后存下的地区没了、钥匙串里的凭证还在时会这样。钥匙串不分地区，重建的客户端读到的还是同一份凭证。
    private static func makeClientMatchingStoredCredentials() -> LogtoClient {
        let client = makeClient()
        guard client.isAuthenticated,
              let issuer = try? client.getIdTokenClaims().iss,
              let region = ServerRegion.forIssuer(issuer, environment: AppEnvironment.current),
              region != ServerRegion.current
        else { return client }
        ServerRegion.save(region, to: .standard)
        return makeClient()
    }

    private static func makeClient() -> LogtoClient {
        // LogtoConfig 仅在 endpoint 不是合法 URL 时抛错，属于配置写错，应尽早暴露
        guard let config = try? LogtoConfig(
            endpoint: AuthConfig.endpoint,
            appId: AuthConfig.appId,
            scopes: additionalScopes,
            resources: [AuthConfig.aiServiceResource, AuthConfig.syncServiceResource, AuthConfig.hubServiceResource]
        ) else {
            preconditionFailure("AuthConfig.endpoint 不是合法 URL：\(AuthConfig.endpoint)")
        }
        return LogtoClient(useConfig: config)
    }

    /// Logto 服务地址；`AuthConfig.endpoint` 已在创建客户端时校验过合法性。
    private static var endpointURL: URL {
        guard let url = URL(string: AuthConfig.endpoint) else {
            preconditionFailure("AuthConfig.endpoint 不是合法 URL：\(AuthConfig.endpoint)")
        }
        return url
    }

    /// 从 ID token 中读取登录时的资料快照，未登录或解析失败时返回 nil。
    private static func readProfile(from client: LogtoClient) -> AccountProfile? {
        guard client.isAuthenticated, let claims = try? client.getIdTokenClaims() else {
            return nil
        }
        return AccountProfile(
            name: claims.name,
            username: claims.username,
            avatarURL: claims.picture.flatMap(URL.init(string:))
        )
    }

    /// 判断错误是否为用户主动关闭了登录页。
    ///
    /// iOS 上 SDK 使用内置网页登录会话，用户关掉登录页时 SDK 抛出
    /// `SignIn(type: .authFailed, innerError: nil)`，这是 SDK 中唯一抛该组合的位置，故可据此识别。
    /// 但 SDK 1.2.0 的 `LogtoAuthSession.start()` 会把它再包一层 `SignIn(type: .unknownError, innerError: …)`，
    /// 因此需要沿 `innerError` 逐层向内查找。
    /// 已知局限：页面加载失败时也需要用户手动关闭，同样会被归为取消而不提示。
    private static func isUserCancellation(_ error: Error) -> Bool {
        var current: Error? = error
        while let signInError = current as? LogtoClientErrors.SignIn {
            if signInError.type == .authFailed && signInError.innerError == nil {
                return true
            }
            current = signInError.innerError
        }
        return false
    }

    /// 把错误转成便于排查的详情文本，尽量带上 SDK 的错误类型。
    private static func describe(_ error: Error) -> String {
        guard let signInError = error as? LogtoClientErrors.SignIn else {
            return error.localizedDescription
        }
        guard let innerError = signInError.innerError else {
            return signInError.type.rawValue
        }
        return "\(signInError.type.rawValue): \(innerError.localizedDescription)"
    }
}

/// 获取后端服务（AI 交互服务、yadoA 后端）access token 时的错误。
nonisolated enum ServiceAuthError: Error, Equatable, Sendable {
    /// 当前未登录。
    case notSignedIn

    /// 登录已失效，本地凭证已清除，需要重新登录。
    case sessionExpired

    /// 网络等临时原因导致暂时无法获取 token。
    case unavailable
}
