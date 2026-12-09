import Foundation
import Observation

/// 未登录发起 AI 请求的能力：取这次请求的身份，并把服务端带回的剩余次数记下来。语音会话接口经它发未登录请求。
@MainActor
protocol GuestAITrialProviding: AnyObject {
    /// 取一次未登录请求的身份。
    ///
    /// - Parameter turnID: 计费轮次 ID：新的一句生成新的 DeviceCheck 令牌，同一句的续步沿用。
    /// - Returns: 身份；本机拿不到设备 ID 时为 nil，这时不发请求。
    func credentials(forTurn turnID: UUID) async -> GuestAICredentials?

    /// 记下服务端响应头带回的剩余次数。
    ///
    /// - Parameter remaining: 这次请求之后还剩几次。
    func recordRemaining(_ remaining: Int)

    /// 服务端回了“免费试用已用完”：剩余次数记为 0。
    func markUsedUp()
}

/// 未登录时 AI 免费试用的状态：还剩几次、上限几次、连哪套服务器，供语音区域、聊天页和“AI 记账说明”显示。
///
/// 剩余次数以服务端为准：语音区域出现时查一次（`refresh()`），每次未登录请求用响应头就地更新；
/// 最近一次的数字按服务器地区存在 UserDefaults 里，下次打开时先显示它，不用等网络。登录后界面不再显示这些。
@MainActor
@Observable
final class GuestAITrialStore: GuestAITrialProviding {
    /// 每台设备的试用上限；服务端下发过时用下发的，否则是 `GuestAITrial.defaultLimit`。
    private(set) var limit: Int

    /// 还剩几次；还没查到过时为 nil，界面不显示次数。
    private(set) var remaining: Int?

    /// 未登录时所连的服务器地区；先用上次判断的结果（没有时按手机地区估一个），`refresh()` 时按 App Store 地区重新判断。
    ///
    /// “AI 记账说明”的同意（`ServerRegion.guestAccountKey`）和缓存的次数都按它分开记。
    private(set) var region: ServerRegion

    /// 试用是不是刚用完、还没提示过：服务端带回的剩余次数从大于 0 变成 0 时为 true，
    /// 根导航等这一轮结束后弹一次“试用已用完”，取走后清空（`takeUsedUpNotice()`）。
    private(set) var hasPendingUsedUpNotice = false

    /// 试用是否已经用完：已知剩余 0 次。还不知道时不算用完，照常发请求，由服务端判断。
    var isUsedUp: Bool {
        remaining.map { $0 <= 0 } ?? false
    }

    /// 两次查询之间至少隔多久；四个一级页面各有一份语音区域，来回切换 Tab 时不重复查。
    static let refreshInterval: TimeInterval = 60

    /// 存放未登录地区的 UserDefaults 键。
    static let regionStorageKey = "guestAITrial.serverRegion"

    /// 某套服务器上缓存的剩余次数的 UserDefaults 键。
    static func remainingStorageKey(for region: ServerRegion) -> String {
        "guestAITrial.remaining.\(region.rawValue)"
    }

    /// 某套服务器上缓存的次数上限的 UserDefaults 键。
    static func limitStorageKey(for region: ServerRegion) -> String {
        "guestAITrial.limit.\(region.rawValue)"
    }

    /// 保存次数和地区的本机偏好。
    private let defaults: UserDefaults

    /// 读取本机试用设备 ID 的动作。
    private let deviceID: () -> String?

    /// 生成 DeviceCheck 令牌的动作。
    private let makeDeviceCheckToken: () async -> String?

    /// 判断未登录地区的动作。
    private let resolveRegion: () async -> ServerRegion

    /// 查询剩余次数的动作。
    private let fetchStatus: (GuestAICredentials) async throws -> GuestAITrialStatus

    /// 某个地区的 AI 服务地址。
    private let endpoint: (ServerRegion) -> URL

    /// 当前时刻；测试可注入。
    private let now: () -> Date

    /// 本次启动判断地区的任务；判断一次后沿用，下次启动再判断。
    private var regionTask: Task<ServerRegion, Never>?

    /// 进行中的查询；同时触发的查询共用这一次。
    private var refreshTask: Task<Void, Never>?

    /// 最近一次查询成功的时刻。
    private var lastRefreshAt: Date?

    /// 上一次生成 DeviceCheck 令牌的计费轮次和令牌；同一句的续步沿用。
    private var cachedToken: (turnID: UUID, token: String?)?

    /// 创建试用状态，读出上次的地区和次数；不联网，也不碰钥匙串。
    ///
    /// - Parameters:
    ///   - defaults: 保存次数和地区的本机偏好；测试传入独立的存储。
    ///   - deviceID: 读取本机试用设备 ID 的动作，默认读钥匙串。
    ///   - makeDeviceCheckToken: 生成 DeviceCheck 令牌的动作。
    ///   - resolveRegion: 判断未登录地区的动作，默认与登录时同一套规则。
    ///   - fetchStatus: 查询剩余次数的动作，默认请求 `GET /v1/guest-trial`。
    ///   - endpoint: 某个地区的 AI 服务地址，默认取当前环境的 `AuthConfig`。
    ///   - now: 当前时刻。
    init(
        defaults: UserDefaults = .standard,
        deviceID: @escaping () -> String? = { GuestDeviceID.current() },
        makeDeviceCheckToken: @escaping () async -> String? = { await GuestAITrial.makeDeviceCheckToken() },
        resolveRegion: @escaping () async -> ServerRegion = { await GuestAITrial.resolveRegion() },
        fetchStatus: @escaping (GuestAICredentials) async throws -> GuestAITrialStatus = {
            try await GuestAITrialAPI().fetchStatus(credentials: $0)
        },
        endpoint: @escaping (ServerRegion) -> URL = { AuthConfig.aiServiceURL(for: $0) },
        now: @escaping () -> Date = { .now }
    ) {
        self.defaults = defaults
        self.deviceID = deviceID
        self.makeDeviceCheckToken = makeDeviceCheckToken
        self.resolveRegion = resolveRegion
        self.fetchStatus = fetchStatus
        self.endpoint = endpoint
        self.now = now
        let region = defaults.string(forKey: Self.regionStorageKey).flatMap(ServerRegion.init(rawValue:))
            ?? ServerRegion.debugOverride
            ?? ServerRegion.forPhoneRegion(code: AppRegion.code)
        self.region = region
        limit = Self.storedLimit(in: defaults, region: region)
        remaining = Self.storedRemaining(in: defaults, region: region)
    }

    // MARK: - 查询

    /// 查一次剩余次数：先按 App Store 地区确认连哪套服务器，再请求服务端；离上次成功不到 `refreshInterval` 时不查。
    ///
    /// 失败时保留上次的数字。只在未登录、允许联网时调用（语音区域只在允许联网时出现）。
    ///
    /// - Parameter force: 是否忽略间隔，例如刚退出登录时。
    func refresh(force: Bool = false) async {
        if let refreshTask {
            await refreshTask.value
            return
        }
        if !force, let lastRefreshAt, now().timeIntervalSince(lastRefreshAt) < Self.refreshInterval {
            return
        }
        let task = Task { await performRefresh() }
        refreshTask = task
        await task.value
        refreshTask = nil
    }

    /// 实际执行一次查询。
    private func performRefresh() async {
        guard let credentials = await makeCredentials(deviceCheckToken: await makeDeviceCheckToken()) else { return }
        let requestRegion = region
        guard let status = try? await fetchStatus(credentials) else { return }
        // 查询期间地区变了，结果属于另一套服务器，丢弃
        guard requestRegion == region else { return }
        lastRefreshAt = now()
        apply(remaining: status.remaining, limit: status.limit, notifiesUsedUp: false)
    }

    // MARK: - GuestAITrialProviding

    func credentials(forTurn turnID: UUID) async -> GuestAICredentials? {
        let token: String?
        if let cachedToken, cachedToken.turnID == turnID {
            token = cachedToken.token
        } else {
            token = await makeDeviceCheckToken()
            cachedToken = (turnID, token)
        }
        return await makeCredentials(deviceCheckToken: token)
    }

    func recordRemaining(_ remaining: Int) {
        apply(remaining: remaining, limit: nil, notifiesUsedUp: true)
    }

    func markUsedUp() {
        // 这一轮会以“试用已用完”失败，由失败本身弹提示，这里不再留待提示
        apply(remaining: 0, limit: nil, notifiesUsedUp: false)
    }

    /// 语音区域和聊天输入栏上显示的次数，例如「免费试用还剩 3 次」，用完时为「免费试用已用完」。
    ///
    /// - Parameter locale: 文案使用的语言环境。
    /// - Returns: 文案；还没查到次数时为 nil，不显示。
    func counterText(locale: Locale) -> String? {
        #if DEBUG
        // 截 App Store 图时不显示试用次数（演示数据没有真实的试用状态）
        if AppStoreScreenshotFixture.isEnabled { return nil }
        #endif
        guard let remaining else { return nil }
        guard remaining > 0 else { return AccountLocalization.string("voice.guestTrial.usedUp", locale: locale) }
        return String(format: AccountLocalization.string("voice.guestTrial.remaining", locale: locale), locale: locale, remaining)
    }

    /// 取走“试用刚用完”的提示：有待提示的返回 true 并清空，同一次用完只提示一次。
    func takeUsedUpNotice() -> Bool {
        defer { hasPendingUsedUpNotice = false }
        return hasPendingUsedUpNotice
    }

    // MARK: - 私有方法

    /// 组装一次请求的身份；地区还没在本次启动判断过时先判断。
    ///
    /// - Parameter deviceCheckToken: 这次请求带的 DeviceCheck 令牌。
    /// - Returns: 身份；拿不到设备 ID 时为 nil。
    private func makeCredentials(deviceCheckToken: String?) async -> GuestAICredentials? {
        let region = await currentRegion()
        guard let deviceID = deviceID() else { return nil }
        return GuestAICredentials(deviceID: deviceID, deviceCheckToken: deviceCheckToken, endpoint: endpoint(region))
    }

    /// 本次启动判断出的地区；第一次调用时判断（最多等 `ServerRegion.storefrontTimeout`），之后沿用。
    ///
    /// 和上次不同时改用新地区，存下来，并换成新地区缓存的次数。
    private func currentRegion() async -> ServerRegion {
        let task = regionTask ?? Task { await resolveRegion() }
        regionTask = task
        let resolved = await task.value
        if resolved != region {
            region = resolved
            limit = Self.storedLimit(in: defaults, region: resolved)
            remaining = Self.storedRemaining(in: defaults, region: resolved)
            hasPendingUsedUpNotice = false
            lastRefreshAt = nil
        }
        defaults.set(resolved.rawValue, forKey: Self.regionStorageKey)
        return resolved
    }

    /// 记下新的次数并存起来。
    ///
    /// - Parameters:
    ///   - remaining: 剩余次数，负数按 0。
    ///   - limit: 次数上限；为 nil 时不变。
    ///   - notifiesUsedUp: 从还有次数（或还不知道）变成 0 时是否留一个待提示；只有用掉最后一次的那句话才留。
    private func apply(remaining newRemaining: Int, limit newLimit: Int?, notifiesUsedUp: Bool) {
        let clamped = max(0, newRemaining)
        if notifiesUsedUp, clamped == 0, remaining.map({ $0 > 0 }) ?? true {
            hasPendingUsedUpNotice = true
        }
        remaining = clamped
        defaults.set(clamped, forKey: Self.remainingStorageKey(for: region))
        if let newLimit, newLimit > 0 {
            limit = newLimit
            defaults.set(newLimit, forKey: Self.limitStorageKey(for: region))
        }
    }

    /// 读取某个地区缓存的剩余次数；没存过为 nil。
    private static func storedRemaining(in defaults: UserDefaults, region: ServerRegion) -> Int? {
        let key = remainingStorageKey(for: region)
        guard defaults.object(forKey: key) != nil else { return nil }
        return max(0, defaults.integer(forKey: key))
    }

    /// 读取某个地区缓存的次数上限；没存过时用默认上限。
    private static func storedLimit(in defaults: UserDefaults, region: ServerRegion) -> Int {
        let stored = defaults.integer(forKey: limitStorageKey(for: region))
        return stored > 0 ? stored : GuestAITrial.defaultLimit
    }
}
