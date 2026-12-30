import SwiftUI

// MARK: - 皮肤

/// 节日皮肤：几个一级页面的框顶、会员印和头像上的小装饰。画在 App 里，显示哪个、到哪天由管理后台指定，用户没有开关。
///
/// 原始值是和 yado_hub（`modules/skins/schemas.ts` 的 `SKIN_IDS`）约好的代号，发布后不能改名；加新皮肤要两边一起加。
nonisolated enum AppSkin: String, CaseIterable, Sendable {
    /// 圣诞：积雪、冬青、彩灯、圣诞帽，见 `ChristmasDecoration.swift`。
    case christmas

    /// 2027 新年：框线上站着「2027」，0 是一颗发芽的豆，另有派对帽，见 `NewYear2027Decoration.swift`。
    case newYear2027 = "new-year-2027"
}

private nonisolated struct AppSkinKey: EnvironmentKey {
    static let defaultValue: AppSkin? = nil
}

extension EnvironmentValues {
    /// 现在显示的皮肤，nil 表示什么都不显示；只由 `AppTabView` 写入，页面只读。默认没有，预览和首次引导里保持原样。
    nonisolated var appSkin: AppSkin? {
        get { self[AppSkinKey.self] }
        set { self[AppSkinKey.self] = newValue }
    }
}

// MARK: - 后台的设置

/// 管理后台指定的皮肤，照 yado_hub `GET /v1/skins/{product}` 的响应原样存下来。
nonisolated struct AppSkinSetting: Codable, Equatable, Sendable {
    /// 皮肤代号；nil 表示什么都不显示。
    var skin: String?

    /// 显示到哪一天（含），`YYYY-MM-DD`，按手机当地的公历日期算；nil 表示一直显示。
    var lastDay: String?

    /// 这一刻该显示的皮肤：没指定、不认识（App 比较旧）、过了最后一天都不显示。
    ///
    /// - Parameters:
    ///   - date: 要判断的时刻。
    ///   - timeZone: 按哪个时区换算日期，默认手机当前时区。
    func visibleSkin(at date: Date, timeZone: TimeZone = .current) -> AppSkin? {
        guard let skin = skin.flatMap(AppSkin.init(rawValue:)) else { return nil }
        guard let lastDay else { return skin }
        // 固定用公历，避免设备用农历、佛历时年月日含义不同；补齐位数后按文字比大小就是按日期比
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let today = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return today <= lastDay ? skin : nil
    }
}

/// 现在用哪个皮肤：打开 App、回到前台时向 yado_hub 问一次，记在本机，没联网时用上次问到的；从没问到过就什么都不显示。
@Observable
final class AppSkinStore {
    /// 全 App 共用的一份。
    static let shared = AppSkinStore()

    /// 上次问到的设置在偏好设置里的键。
    static let storageKey = "appSkin.setting"

    /// 单次请求的超时：取不到就用上次的，下次再问。
    static let requestTimeout: TimeInterval = 10

    /// 上次问到的设置。
    private(set) var setting: AppSkinSetting?

    /// 偏好设置；测试注入临时的一份。
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        setting = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(AppSkinSetting.self, from: $0) }
    }

    /// 向 yado_hub 问一次现在用哪个皮肤；不带账号和设备标识，取不到时保留上次的，不提示。
    ///
    /// 调用前要先确认允许联网。登录后问账号所在的服务器，没登录时按 App Store 地区现算该问哪套。
    ///
    /// - Parameters:
    ///   - isSignedIn: 是否已登录。
    ///   - endpoint: 服务地址；为空时按登录状态取，测试可注入。
    ///   - session: 网络会话；测试可注入。
    func refresh(isSignedIn: Bool, endpoint: URL? = nil, session: URLSession = .shared) async {
        let baseURL: URL
        if let endpoint {
            baseURL = endpoint
        } else if isSignedIn {
            baseURL = AuthConfig.hubServiceURL
        } else {
            baseURL = AuthConfig.hubServiceURL(for: await GuestAITrial.resolveRegion())
        }
        var request = URLRequest(url: baseURL.appending(path: "v1/skins/\(AnnouncementAPI.product)"))
        request.timeoutInterval = Self.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AppVersion.apply(to: &request)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let latest = try? JSONDecoder().decode(AppSkinSetting.self, from: data),
              !Task.isCancelled
        else { return }
        guard latest != setting else { return }
        defaults.set(try? JSONEncoder().encode(latest), forKey: Self.storageKey)
        // 页面已经在屏幕上了，框上面多留的位置慢慢让出来，不跳一下
        withAnimation(.smooth(duration: 0.35)) {
            setting = latest
        }
    }

    /// 此刻显示哪个皮肤：UI 自动化、截图和录宣传视频时只看启动参数，保持画面稳定；开发页指定过时按指定，否则听后台的。
    ///
    /// - Parameters:
    ///   - date: 当前时刻。
    ///   - debugOverride: 开发页的手动指定（`AppSkinDebugOverride`）；没指定为 nil，正式包不看它。
    func visibleSkin(at date: Date, debugOverride: String?) -> AppSkin? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing-in-memory") {
            return AppSkin.allCases.first { arguments.contains("--ui-testing-skin-\($0.rawValue)") }
        }
        if let debugOverride {
            return AppSkin(rawValue: debugOverride)
        }
        #endif
        return setting?.visibleSkin(at: date)
    }
}

/// 开发页手动指定皮肤；只有调试包会读写。
nonisolated enum AppSkinDebugOverride {
    /// 存储键；值是皮肤代号，或 `hidden`，没存表示听后台的。
    static let storageKey = "debug.appSkin"

    /// 一直不显示。
    static let hidden = "hidden"
}
