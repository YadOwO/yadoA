import Foundation

/// 用户对公告做了什么，报给 yado_hub 统计。
nonisolated enum AnnouncementEvent: String, Codable, Sendable {
    /// 弹出来了。
    case shown
    /// 点了主按钮（去看看、查看详情、领取）。
    case primary
    /// 点了「知道了」。
    case acknowledge
    /// 没点按钮就收起来：划掉，或在 iPad 上点了弹层外面。
    case swipe
    /// 老版本报的关掉，分不清点了「知道了」还是划掉。现在不再产生，留着是为了补报升级前没报出去的。
    case dismiss
}

/// 领礼物没成功的原因。
nonisolated enum AnnouncementClaimError: Error, Equatable, Sendable {
    /// 已经结束、已停用，或这个账号不能领；重试没有用。
    case ended
    /// 网络或服务器的问题，可以再试；重试不会重复入账。
    case retryable
}

/// 公告的网络接口，测试里换成假的。
protocol AnnouncementFetching {
    /// 取当前生效的公告，按该弹的先后排好。
    func fetch(language: String, isSignedIn: Bool) async throws -> [Announcement]
    /// 报一次事件；返回 false 表示要留着下次再报。
    func report(_ event: AnnouncementEvent, id: UUID, version: String, isSignedIn: Bool) async -> Bool
    /// 领礼物，失败时抛 `AnnouncementClaimError`。
    func claim(id: UUID) async throws -> AnnouncementGiftResult
}

/// 调 yado_hub `/v1/announcements`：没登录时用公开接口，不带账号和设备标识；登录后带 token，能收到专门发给这个账号的。
struct AnnouncementAPI: AnnouncementFetching {
    /// 本产品代号，与 yado_hub 的 `PRODUCT_CODES` 一致。
    static let product = "yadoa"

    /// 取公告、报事件的超时：公告不急，等不到就下次再说，不挡着「发现新版本」。
    static let requestTimeout: TimeInterval = 5

    /// 领礼物的超时：hub 要等点数服务入账。
    static let claimTimeout: TimeInterval = 20

    /// 网络会话。
    var session: URLSession = .shared

    /// 取 hub 的 access token。
    let accessToken: () async throws -> String

    /// 公告列表的响应；某一条解析不了时只跳过那一条。
    struct Page: Decodable {
        let items: [Announcement]

        private struct Item: Decodable {
            let value: Announcement?

            init(from decoder: Decoder) throws {
                value = try? Announcement(from: decoder)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case items
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            items = try container.decode([Item].self, forKey: .items).compactMap(\.value)
        }
    }

    /// 报事件、领礼物的请求体；领礼物时没有 `event`。
    private struct Body: Encodable {
        let event: AnnouncementEvent?
        let version: String
    }

    func fetch(language: String, isSignedIn: Bool) async throws -> [Announcement] {
        let path = isSignedIn ? "\(Self.product)/mine" : Self.product
        let query = [
            URLQueryItem(name: "version", value: AppVersion.marketingVersion),
            URLQueryItem(name: "language", value: language),
        ]
        let request = try await makeRequest(path: path, query: query, isSignedIn: isSignedIn)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Page.self, from: data).items
    }

    func report(_ event: AnnouncementEvent, id: UUID, version: String, isSignedIn: Bool) async -> Bool {
        let path = "\(Self.product)/\(id.uuidString.lowercased())/\(isSignedIn ? "events" : "guest-events")"
        guard let request = try? await makeRequest(
            path: path,
            body: Body(event: event, version: version),
            isSignedIn: isSignedIn
        ), let (_, response) = try? await session.data(for: request),
        let status = (response as? HTTPURLResponse)?.statusCode else { return false }
        // 登录失效、太频繁、服务器出错的下次再报；其他 4xx（公告没了等）再报也没用
        return status < 500 && status != 401 && status != 429
    }

    func claim(id: UUID) async throws -> AnnouncementGiftResult {
        let data: Data
        let status: Int
        do {
            var request = try await makeRequest(
                path: "\(Self.product)/\(id.uuidString.lowercased())/claim",
                body: Body(event: nil, version: AppVersion.marketingVersion),
                isSignedIn: true
            )
            request.timeoutInterval = Self.claimTimeout
            let (body, response) = try await session.data(for: request)
            data = body
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch {
            throw AnnouncementClaimError.retryable
        }
        if status == 404 || status == 409 { throw AnnouncementClaimError.ended }
        guard status == 200, let result = try? JSONDecoder().decode(AnnouncementGiftResult.self, from: data) else {
            throw AnnouncementClaimError.retryable
        }
        return result
    }

    /// 构造请求：有请求体的是 POST，没有的是 GET；登录时带 token。
    ///
    /// 登录后连账号所在的服务器；没登录时本机没存地区，按 App Store 地区现算该连哪套，不存下来。
    private func makeRequest(
        path: String,
        query: [URLQueryItem] = [],
        body: Body? = nil,
        isSignedIn: Bool
    ) async throws -> URLRequest {
        let baseURL: URL
        if isSignedIn {
            baseURL = AuthConfig.hubServiceURL
        } else {
            baseURL = AuthConfig.hubServiceURL(for: await GuestAITrial.resolveRegion())
        }
        var url = baseURL.appending(path: "v1/announcements/\(path)")
        if !query.isEmpty {
            url.append(queryItems: query)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = Self.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        AppVersion.apply(to: &request)
        if isSignedIn {
            request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        return request
    }
}
