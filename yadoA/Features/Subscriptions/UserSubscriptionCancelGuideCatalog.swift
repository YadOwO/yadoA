import Foundation

/// 服务端下发的一个扣费渠道的退订做法，字段照 yado_ai `GET /v1/yadoa/cancel-guides` 的响应。
nonisolated struct ServedCancelGuide: Codable, Equatable, Sendable {
    /// 几步做法，按顺序。
    var steps: [ServedText]

    /// 步骤下面的一句提醒。
    var note: ServedText

    /// 能不能用：没有步骤、缺一种语言的不要，用 App 自带的。
    var isUsable: Bool {
        !steps.isEmpty && steps.allSatisfy(\.isComplete) && note.isComplete
    }
}

/// 「怎么退订」的做法：从 yado_ai 取，App 自带的一份（`UserSubscriptionCancelGuide`）在没取到时兜底。
///
/// - App 打开、回到前台时取一次（一小时内取过的不再取），不带账号，也不上传任何内容；取不到时用上次的，不提示。
/// - 只有步骤和提醒从服务端来，按钮由 App 决定。
/// - 内容是公开的、和用户无关，清除本地数据时不用删。
@Observable
final class UserSubscriptionCancelGuideCatalog {
    /// 接口路径。
    static let path = "v1/yadoa/cancel-guides"

    /// 上次取到的响应存在偏好设置里的键。
    static let storageKey = "subscription.cancelGuides"

    /// 隔多久才再取一次；开发版每次都取，管理端刚发布的马上能看到。
    #if ENV_DEV
    static let refreshInterval: TimeInterval = 0
    #else
    static let refreshInterval: TimeInterval = 60 * 60
    #endif

    /// 全 App 共用的一份。跑测试和 UI 自动化时是空的、也不去取，画面和断言不受下载过的内容影响。
    static let shared = UserSubscriptionCancelGuideCatalog(defaults: isDisabled ? nil : .standard)

    /// 是否只用自带的。
    private static var isDisabled: Bool {
        #if DEBUG
        AppRegion.isRunningTests
        #else
        false
        #endif
    }

    /// 各渠道的做法，键是 `UserSubscriptionChannel.rawValue`；从没取到过时是空的。
    private var guides: [String: ServedCancelGuide] = [:]

    /// 存上次取到的响应；为 nil 时只放在内存里。
    @ObservationIgnored private let defaults: UserDefaults?

    /// 上次取到的时刻，只记在内存里：App 重新启动就再取一次。
    @ObservationIgnored private var fetchedAt: Date?

    /// 创建并读出本机存的那份。
    ///
    /// - Parameter defaults: 偏好设置；为 nil 时不读也不存，测试可注入临时的一份。
    init(defaults: UserDefaults?) {
        self.defaults = defaults
        guides = defaults?.data(forKey: Self.storageKey).flatMap(Self.decode) ?? [:]
    }

    /// 某个渠道下发的做法；从没取到过、这个渠道的写错了时为 nil，用自带的。
    func guide(for channel: UserSubscriptionChannel) -> ServedCancelGuide? {
        guides[channel.rawValue]
    }

    /// 取一次最新的；取不到、内容不对时保留手上这份。
    ///
    /// 调用前要先确认允许联网。
    ///
    /// - Parameters:
    ///   - isSignedIn: 是否已登录，决定连哪套服务器。
    ///   - now: 现在的时刻。
    ///   - endpoint: AI 服务地址；为空时按登录状态取，测试可注入。
    ///   - session: 网络会话；测试可注入。
    func refresh(isSignedIn: Bool, now: Date = .now, endpoint: URL? = nil, session: URLSession = .shared) async {
        if endpoint == nil {
            guard !Self.isDisabled else { return }
            if let fetchedAt, now.timeIntervalSince(fetchedAt) < Self.refreshInterval { return }
        }
        guard let data = await ScreenshotServerContent.fetch(
            Self.path, isSignedIn: isSignedIn, endpoint: endpoint, session: session
        ), let latest = Self.decode(data) else { return }
        fetchedAt = now
        guard latest != guides else { return }
        guides = latest
        defaults?.set(data, forKey: Self.storageKey)
    }

    /// 读一份响应；写错的那个渠道跳过，一个能用的都没有时为 nil。
    private static func decode(_ data: Data) -> [String: ServedCancelGuide]? {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        let usable = response.guides.compactMapValues(\.value)
        return usable.isEmpty ? nil : usable
    }

    /// 接口的响应。
    private nonisolated struct Response: Decodable {
        let guides: [String: LossyGuide]
    }

    /// 读不出来、不能用时留空的一个渠道。
    private nonisolated struct LossyGuide: Decodable {
        let value: ServedCancelGuide?

        init(from decoder: Decoder) throws {
            value = (try? ServedCancelGuide(from: decoder)).flatMap { $0.isUsable ? $0 : nil }
        }
    }
}
