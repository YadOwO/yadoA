import Foundation

/// 通过 yado_hub 保存头像、昵称失败的原因，界面按类型展示本地化文案。
nonisolated enum ProfileUpdateError: Error, Equatable {
    /// 选中的文件无法作为图片读取，或处理后的 JPEG 不被 hub 接受（hub 返回 400 / 413）。
    case invalidImage
    /// 当前未登录或登录已失效，需要重新登录。
    case notSignedIn
    /// 图片没有通过内容审核（hub 返回 422 `CONTENT_REJECTED`，`details.field` 为 `avatar`）。
    case avatarRejected
    /// 昵称没有通过内容审核（hub 返回 422 `CONTENT_REJECTED`，`details.field` 为 `name`）。
    case nameRejected
    /// 改得太频繁，被 hub 限流（429）。
    case rateLimited
    /// 内容审核服务暂时不可用（hub 返回 502 `CONTENT_MODERATION_UNAVAILABLE`），稍后再试。
    case moderationUnavailable
    /// 服务端还没开放换头像（hub 返回 503 `SERVICE_NOT_CONFIGURED`）。
    case avatarUnavailable
    /// App 版本低于服务端要求（426），全局的更新提示已弹出。
    case upgradeRequired
    /// 网络不可用或请求超时。
    case network
    /// 其他失败：写 Logto 失败（502 `PROFILE_UPDATE_FAILED`）、其他 5xx、响应不符合契约等，稍后再试。
    case saveFailed

    /// 对应的 `Localizable.xcstrings` 键。
    var localizationKey: String {
        switch self {
        case .invalidImage: "profile.avatar.error.invalid_image"
        case .notSignedIn: "profile.avatar.error.not_signed_in"
        case .avatarRejected: "profile.avatar.error.rejected"
        case .nameRejected: "profile.edit.error.name_rejected"
        case .rateLimited: "profile.edit.error.rate_limited"
        case .moderationUnavailable: "profile.edit.error.moderation_unavailable"
        case .avatarUnavailable: "profile.avatar.error.not_configured"
        case .upgradeRequired: "appUpdate.inline"
        case .network: "profile.edit.error.network"
        case .saveFailed: "profile.edit.error.unknown"
        }
    }
}

/// 调用 yado_hub 资料接口的网络客户端：换头像、改昵称。
///
/// hub 收到后先审核（广州服务器交给阿里云内容安全，美国服务器不审），通过了才用 Logto Management API 写进资料，
/// 所以 App 不再自己调 Logto Account API 改昵称和头像（Logto 账户中心里这两个字段是只读的）。
/// 头像图片由 hub 存进对象存储（广州用阿里云 OSS，美国用腾讯云 COS），换头像时 hub 会删掉这个用户以前的头像文件。
final class ProfileAPI {
    /// 客户端用到的接口。
    enum Route: Equatable {
        /// `PUT /v1/profile/{product}/avatar`：请求体是 JPEG 原始字节。
        case avatar

        /// `PUT /v1/profile/{product}/name`：请求体是 `{"name": …}`。
        case name

        /// 接口路径，产品代号在路径里。
        var path: String {
            switch self {
            case .avatar: "v1/profile/\(ProfileAPI.product)/avatar"
            case .name: "v1/profile/\(ProfileAPI.product)/name"
            }
        }

        /// 请求体的 Content-Type。
        var contentType: String {
            switch self {
            case .avatar: "image/jpeg"
            case .name: "application/json"
            }
        }
    }

    /// 本产品代号，与 yado_hub `config/products.ts` 的 `PRODUCT_CODES` 一致。
    static let product = "yadoa"

    /// 头像 JPEG 的大小上限（字节），与 hub 一致：1 MiB。图片在后台线程处理时也要读它，所以不隔离在主线程。
    nonisolated static let avatarMaxBytes = 1_048_576

    /// 单次请求的超时时长；广州服务器上 hub 要先等阿里云审核（通常 1～3 秒），留足余量。
    static let requestTimeout: TimeInterval = 30

    /// 换头像接口的 200 响应：hub 审核通过并写进 Logto 后的公开地址。
    private struct AvatarResponse: Decodable {
        let avatarUrl: String
    }

    /// 改昵称接口的请求体和 200 响应：清空时 `name` 为 null。
    struct NameBody: Codable, Equatable {
        /// 昵称；nil 表示清空。
        let name: String?

        /// 显式写出 null，hub 靠它区分「清空」和「少传了字段」。
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(name, forKey: .name)
        }
    }

    /// hub 统一的错误响应体，只取判断要用的字段。
    private struct ErrorBody: Decodable {
        /// 附加信息。
        struct Details: Decodable {
            /// 审核没通过的字段：`avatar` 或 `name`。
            let field: String?
        }

        let code: String?
        let details: Details?
    }

    /// 指定的服务地址（不含路径）；为空时用当前环境的 `AuthConfig.hubServiceURL`。
    private let endpointOverride: URL?

    /// 网络会话；测试可注入。
    private let session: URLSession

    /// 获取公共服务 access token 的动作。
    private let accessToken: () async throws -> String

    /// 创建客户端。
    ///
    /// - Parameters:
    ///   - endpoint: 服务地址；为空时用当前环境的 `AuthConfig.hubServiceURL`。
    ///   - session: 网络会话。
    ///   - accessToken: 获取 hub access token 的动作，抛出 `ServiceAuthError`。
    init(
        endpoint: URL? = nil,
        session: URLSession = .shared,
        accessToken: @escaping () async throws -> String
    ) {
        self.endpointOverride = endpoint
        self.session = session
        self.accessToken = accessToken
    }

    /// 换头像：把处理好的 JPEG 交给 hub，审核通过后 hub 写进 Logto 资料。
    ///
    /// - Parameter jpegData: `AvatarImageProcessor` 输出的 JPEG。
    /// - Returns: 新头像的公开地址。
    /// - Throws: `ProfileUpdateError`；审核没通过时为 `.avatarRejected`。
    func updateAvatar(jpegData: Data) async throws -> URL {
        let response: AvatarResponse = try await perform(.avatar, body: jpegData)
        guard let url = URL(string: response.avatarUrl), url.scheme == "https" || url.scheme == "http" else {
            throw ProfileUpdateError.saveFailed
        }
        return url
    }

    /// 改昵称：hub 去掉首尾空白，审核通过后写进 Logto 资料。
    ///
    /// - Parameter name: 新昵称；nil 表示清空。
    /// - Returns: hub 保存后的昵称；清空后为 nil。
    /// - Throws: `ProfileUpdateError`；审核没通过时为 `.nameRejected`。
    func updateName(_ name: String?) async throws -> String? {
        let body: Data
        do {
            body = try JSONEncoder().encode(NameBody(name: name))
        } catch {
            throw ProfileUpdateError.saveFailed
        }
        let response: NameBody = try await perform(.name, body: body)
        return response.name
    }

    /// 构造接口请求。
    ///
    /// - Parameters:
    ///   - route: 接口。
    ///   - body: 请求体：头像是 JPEG 原始字节，昵称是 JSON。
    ///   - token: hub access token。
    /// - Returns: 带鉴权头、版本头和超时设置的 PUT 请求。
    func makeURLRequest(_ route: Route, body: Data, token: String) -> URLRequest {
        var request = URLRequest(url: (endpointOverride ?? AuthConfig.hubServiceURL).appending(path: route.path))
        request.httpMethod = "PUT"
        request.timeoutInterval = Self.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(route.contentType, forHTTPHeaderField: "Content-Type")
        AppVersion.apply(to: &request)
        request.httpBody = body
        return request
    }

    /// 把非 200 响应映射为界面可处理的错误。
    ///
    /// - Parameters:
    ///   - route: 出错的接口：400 / 413 对头像来说是图片不被接受，503 对头像来说是功能还没开放。
    ///   - statusCode: HTTP 状态码。
    ///   - body: 响应体，用来读错误码 `code` 和 `details.field`；解析不了时按状态码归类。
    /// - Returns: 对应的错误。
    static func error(route: Route, statusCode: Int, body: Data) -> ProfileUpdateError {
        let errorBody = try? JSONDecoder().decode(ErrorBody.self, from: body)
        switch statusCode {
        case 400, 413:
            return route == .avatar ? .invalidImage : .saveFailed
        case 401:
            return .notSignedIn
        case 422 where errorBody?.code == "CONTENT_REJECTED":
            // 以 details.field 为准；没带时按请求的接口判断
            let field = errorBody?.details?.field ?? (route == .avatar ? "avatar" : "name")
            return field == "avatar" ? .avatarRejected : .nameRejected
        case 426:
            return .upgradeRequired
        case 429:
            return .rateLimited
        case 502 where errorBody?.code == "CONTENT_MODERATION_UNAVAILABLE":
            return .moderationUnavailable
        case 503 where route == .avatar && errorBody?.code == "SERVICE_NOT_CONFIGURED":
            return .avatarUnavailable
        default:
            return .saveFailed
        }
    }

    /// 获取凭证、发出请求并解码 200 响应。
    ///
    /// - Parameters:
    ///   - route: 接口。
    ///   - body: 已编码的请求体。
    /// - Returns: 解码后的响应。
    /// - Throws: `ProfileUpdateError`。
    private func perform<Response: Decodable>(_ route: Route, body: Data) async throws -> Response {
        let token: String
        do {
            token = try await accessToken()
        } catch ServiceAuthError.notSignedIn, ServiceAuthError.sessionExpired {
            throw ProfileUpdateError.notSignedIn
        } catch {
            throw ProfileUpdateError.network
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: makeURLRequest(route, body: body, token: token))
        } catch {
            throw ProfileUpdateError.network
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ProfileUpdateError.saveFailed
        }
        if AppUpdatePrompt.checkUpgradeRequired(httpResponse) {
            throw ProfileUpdateError.upgradeRequired
        }
        guard httpResponse.statusCode == 200 else {
            throw Self.error(route: route, statusCode: httpResponse.statusCode, body: data)
        }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw ProfileUpdateError.saveFailed
        }
    }
}
