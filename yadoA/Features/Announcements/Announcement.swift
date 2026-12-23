import Foundation

/// 公告里「去看看」能打开的 App 内页面。
///
/// 代号由管理后台填，和 yado_console `APP_PAGES` 的 id 一致；旧版 App 不认识新代号时不显示这个按钮。
nonisolated enum AnnouncementPage: String, Equatable, Sendable {
    /// 预算。
    case budget
    /// 豆架。
    case beanShelf
    /// 账单。
    case bills
    /// 订阅。
    case subscriptions
    /// 会员页。
    case membership
    /// AI 点数。
    case aiPoints
    /// 每日签到，要登录。
    case checkIn
}

/// 一条公告：管理后台发布，打开 App 时弹出。文字、视频的语言已经由 yado_hub 按请求里的界面语言选好。
nonisolated struct Announcement: Decodable, Equatable, Identifiable, Sendable {
    /// 类型，决定弹层顶上的小字；先后顺序由 yado_hub 排好。
    enum Kind: String, Equatable, Sendable {
        /// 新功能：只弹给更新上来的老用户。
        case feature
        /// 通知。
        case notice
        /// 祝福。
        case greeting
        /// 礼物。
        case gift

        /// 弹层顶上小字的文案键。
        var titleKey: String {
            switch self {
            case .feature: "announcement.kind.feature"
            case .notice: "announcement.kind.notice"
            case .greeting: "announcement.kind.greeting"
            case .gift: "announcement.kind.gift"
            }
        }
    }

    /// 一段视频和它的静态图；视频放不了时显示静态图。
    struct Clip: Decodable, Equatable, Sendable {
        /// 无声短视频的地址。
        let videoUrl: URL
        /// 静态图的地址。
        let imageUrl: URL
    }

    /// 浅色、深色各一段；没有深色时用浅色。
    struct Media: Decodable, Equatable, Sendable {
        let light: Clip
        let dark: Clip?

        /// 当前外观该用哪一段。
        ///
        /// - Parameter isDark: 是不是深色外观。
        func clip(isDark: Bool) -> Clip {
            isDark ? dark ?? light : light
        }
    }

    /// 主按钮去哪。
    enum Action: Equatable, Sendable {
        /// 打开 App 里的一页。
        case page(AnnouncementPage)
        /// 打开网页，只认 https。
        case web(URL)
    }

    /// 礼物：点数、会员，至少有一样。
    struct Gift: Decodable, Equatable, Sendable {
        /// 送的点数；不送为 0。
        let points: Int
        /// 点数从领取时起有效几天。
        let pointsValidDays: Int
        /// 送的会员天数；不送为 0。
        let membershipDays: Int
    }

    let id: UUID
    let kind: Kind
    /// 最低 App 版本；用它判断是不是更新上来的老用户，见 `AnnouncementStore.canShow`。
    let minVersion: String?
    let title: String
    /// 正文；没有时为 nil。
    let body: String?
    let media: Media?
    /// 主按钮；没有、或这个版本不认识时为 nil，只剩「知道了」。
    let action: Action?
    let gift: Gift?

    init(
        id: UUID,
        kind: Kind,
        minVersion: String? = nil,
        title: String,
        body: String? = nil,
        media: Media? = nil,
        action: Action? = nil,
        gift: Gift? = nil
    ) {
        self.id = id
        self.kind = kind
        self.minVersion = minVersion
        self.title = title
        self.body = body
        self.media = media
        self.action = action
        self.gift = gift
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, minVersion, title, body, media, action, gift
    }

    /// 主按钮在响应里的样子。
    private struct RawAction: Decodable {
        let kind: String
        let page: String?
        let url: URL?
    }

    /// 类型、页面以后会增加：不认识的类型按通知显示，不认识的跳转当作没有。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = Kind(rawValue: try container.decode(String.self, forKey: .type)) ?? .notice
        minVersion = try container.decodeIfPresent(String.self, forKey: .minVersion)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decodeIfPresent(String.self, forKey: .body)
        // 视频只是锦上添花，结构不对时照样弹文字
        media = (try? container.decodeIfPresent(Media.self, forKey: .media)) ?? nil
        gift = try container.decodeIfPresent(Gift.self, forKey: .gift)
        let raw = (try? container.decodeIfPresent(RawAction.self, forKey: .action)) ?? nil
        action = Self.action(from: raw)
    }

    private static func action(from raw: RawAction?) -> Action? {
        guard let raw else { return nil }
        switch raw.kind {
        case "page":
            return raw.page.flatMap(AnnouncementPage.init(rawValue:)).map(Action.page)
        case "web":
            guard let url = raw.url, url.scheme == "https" else { return nil }
            return .web(url)
        default:
            return nil
        }
    }
}

extension Announcement {
    /// 「开发」页预览用的新功能示例。
    static let previewFeature = Announcement(
        id: UUID(),
        kind: .feature,
        minVersion: "1.8",
        title: "预算，就是一条墨线",
        body: "浓的是还能花的，淡的是花掉的。",
        action: .page(.budget)
    )

    /// 「开发」页预览用的礼物示例。
    static let previewGift = Announcement(
        id: UUID(),
        kind: .greeting,
        title: "新年快乐",
        body: "谢谢你陪芽豆走到新的一年。",
        gift: Gift(points: 60, pointsValidDays: 30, membershipDays: 7)
    )
}

/// 领到的礼物。
nonisolated struct AnnouncementGiftResult: Decodable, Equatable, Sendable {
    /// 单独送的点数，不含会员带的。
    let points: Int
    /// 送的会员天数。
    let membershipDays: Int
    /// 会员带的、这次到账的点数；没送会员时为 0。
    let membershipPoints: Int
    /// 送的会员到什么时候；没送会员、或正在订阅先存着时为 nil。
    let membershipExpiresAt: Date?

    init(points: Int, membershipDays: Int, membershipPoints: Int = 0, membershipExpiresAt: Date?) {
        self.points = points
        self.membershipDays = membershipDays
        self.membershipPoints = membershipPoints
        self.membershipExpiresAt = membershipExpiresAt
    }

    private enum CodingKeys: String, CodingKey {
        case points, membershipDays, membershipPoints, membershipExpiresAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        points = try container.decode(Int.self, forKey: .points)
        membershipDays = try container.decode(Int.self, forKey: .membershipDays)
        membershipPoints = try container.decodeIfPresent(Int.self, forKey: .membershipPoints) ?? 0
        let rawDate = try container.decodeIfPresent(String.self, forKey: .membershipExpiresAt)
        membershipExpiresAt = rawDate.flatMap {
            try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        }
    }
}
