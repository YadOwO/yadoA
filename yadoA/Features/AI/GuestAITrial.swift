import DeviceCheck
import Foundation
import Security
import StoreKit

/// 未登录试用 AI 记账：每台设备不登录可以免费用几次 AI，用完后要登录芽豆账号，因为 AI 按点数计费、点数存在账号里。
///
/// 服务端（yado_ai）按设备 ID 计次，并用 Apple DeviceCheck 确认请求来自真实设备；这里放请求头、错误码和解析规则，
/// 与 yado_ai 的未登录试用接口逐字一致。手动记账从来不需要账号，不受这里影响。
nonisolated enum GuestAITrial {
    /// 服务端没告诉过次数上限时按这个显示；与 yado_ai 的默认上限一致，服务端下发的 `limit` 优先。
    static let defaultLimit = 5

    /// 未登录请求带的设备 ID 请求头；值是 `GuestDeviceID` 生成的小写 UUID。
    static let deviceIDHeader = "X-Guest-Device-Id"

    /// 未登录请求带的 DeviceCheck 令牌请求头；值是 `DCDevice.generateToken()` 的 base64。模拟器不支持时不带。
    static let deviceCheckTokenHeader = "X-DeviceCheck-Token"

    /// 未登录请求的响应头：这次请求之后还剩几次。
    static let remainingHeader = "X-AI-Guest-Trial-Remaining"

    /// 试用次数用完（或这台设备不能试用）时服务端返回 403 的错误码；`details.reason` 是 `used_up` 或 `unavailable`，都按用完处理。
    static let exhaustedErrorCode = "GUEST_TRIAL_EXHAUSTED"

    /// 查询剩余次数的接口路径：`GET /v1/guest-trial` → `{"limit":5,"remaining":n}`。
    static let statusPath = "v1/guest-trial"

    /// 从响应头读出这次请求之后还剩几次。
    ///
    /// - Parameter response: 未登录请求的 HTTP 响应。
    /// - Returns: 剩余次数，负数按 0；没有这个响应头或认不出时为 nil。
    static func remaining(from response: HTTPURLResponse) -> Int? {
        response.value(forHTTPHeaderField: remainingHeader)
            .flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .map { max(0, $0) }
    }

    /// 错误响应是不是“免费试用已用完”：403 且错误码为 `GUEST_TRIAL_EXHAUSTED`，不区分 `used_up` 和 `unavailable`。
    ///
    /// - Parameters:
    ///   - statusCode: HTTP 状态码。
    ///   - body: 统一错误响应体 `{ code, message, details? }`。
    static func isExhausted(statusCode: Int, body: Data) -> Bool {
        guard statusCode == 403 else { return false }
        return (try? JSONDecoder().decode(ErrorBody.self, from: body))?.code == exhaustedErrorCode
    }

    /// 生成这次请求用的 DeviceCheck 令牌。
    ///
    /// - Returns: 令牌的 base64；设备不支持（模拟器，dev 服务端此时跳过校验）或生成失败时为 nil，请求不带这个头。
    static func makeDeviceCheckToken() async -> String? {
        guard DCDevice.current.isSupported else { return nil }
        return try? await DCDevice.current.generateToken().base64EncodedString()
    }

    /// 未登录时该连哪套服务器：和登录时同一套规则（开发页手动选的优先，其次 App Store 地区，读超时按手机地区），
    /// 但不存成登录用的地区（`ServerRegion.current`），登录时照常重新判断。
    static func resolveRegion() async -> ServerRegion {
        let storefront = await ServerRegion.lookUpStorefront { await Storefront.current?.countryCode }
        return ServerRegion.resolved(
            storefront: storefront,
            phoneRegionCode: AppRegion.code,
            override: ServerRegion.debugOverride
        )
    }

    /// 服务端统一错误响应中需要读取的部分。
    private struct ErrorBody: Decodable {
        /// 错误码。
        let code: String
    }
}

/// 未登录请求的身份：设备 ID、DeviceCheck 令牌和要连的 AI 服务地址，代替登录凭证。
nonisolated struct GuestAICredentials: Equatable, Sendable {
    /// 本机的试用设备 ID（小写 UUID）。
    let deviceID: String

    /// DeviceCheck 令牌的 base64；设备不支持时为 nil。
    let deviceCheckToken: String?

    /// 未登录时所连那套服务器的 AI 服务地址（不含路径）。
    let endpoint: URL

    /// 把身份写进请求头：设备 ID，以及有令牌时的 DeviceCheck 令牌；不带 Authorization。
    ///
    /// - Parameter request: 要发出的请求。
    func apply(to request: inout URLRequest) {
        request.setValue(deviceID, forHTTPHeaderField: GuestAITrial.deviceIDHeader)
        if let deviceCheckToken {
            request.setValue(deviceCheckToken, forHTTPHeaderField: GuestAITrial.deviceCheckTokenHeader)
        }
    }
}

/// 服务端告诉的试用次数。
nonisolated struct GuestAITrialStatus: Decodable, Equatable, Sendable {
    /// 每台设备的试用上限。
    let limit: Int

    /// 还剩几次。
    let remaining: Int
}

/// 本机的试用设备 ID：第一次用时随机生成，存在钥匙串里（只在这台设备、首次解锁后可读），删掉 App 重装也还在，
/// 免得重装一次就重新拿到几次试用。和云同步的设备 ID 无关，也不关联任何账号。
nonisolated enum GuestDeviceID {
    /// 钥匙串条目的服务名。
    private static let service = "\(Bundle.main.bundleIdentifier ?? "yadoA").guest-ai-trial"

    /// 钥匙串条目的账户名。
    private static let account = "device-id"

    /// 读取本机的试用设备 ID，没有时生成并存进钥匙串。
    ///
    /// - Returns: 小写 UUID；钥匙串读写都失败时为 nil（这时不发未登录请求）。
    static func current() -> String? {
        if let existing = read() { return existing }
        let generated = UUID().uuidString.lowercased()
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(generated.utf8),
        ]
        switch SecItemAdd(attributes as CFDictionary, nil) {
        case errSecSuccess:
            return generated
        case errSecDuplicateItem:
            // 同时有两处在生成：以先写进去的为准
            return read()
        default:
            return nil
        }
    }

    /// 读取钥匙串里已有的设备 ID。
    private static func read() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty
        else { return nil }
        return value.lowercased()
    }
}

/// 调用 yado_ai `GET /v1/guest-trial` 查询剩余试用次数的网络客户端。
nonisolated final class GuestAITrialAPI: Sendable {
    /// 网络会话；测试可注入。
    private let session: URLSession

    /// 单次请求的超时时长；只是查次数，不调用模型。
    static let requestTimeout: TimeInterval = 15

    /// - Parameter session: 网络会话。
    init(session: URLSession = .shared) {
        self.session = session
    }

    /// 查询这台设备还剩几次试用。
    ///
    /// - Parameter credentials: 未登录请求的身份。
    /// - Returns: 次数上限和剩余次数；服务端回“已用完”时按剩余 0 返回。
    /// - Throws: 网络失败、非 200 或响应不符合契约时抛出错误，调用方保留上次的数字。
    func fetchStatus(credentials: GuestAICredentials) async throws -> GuestAITrialStatus {
        var request = URLRequest(url: credentials.endpoint.appending(path: GuestAITrial.statusPath))
        request.httpMethod = "GET"
        request.timeoutInterval = Self.requestTimeout
        credentials.apply(to: &request)
        AppVersion.apply(to: &request)
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if GuestAITrial.isExhausted(statusCode: httpResponse.statusCode, body: data) {
            return GuestAITrialStatus(limit: GuestAITrial.defaultLimit, remaining: 0)
        }
        guard httpResponse.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(GuestAITrialStatus.self, from: data)
    }
}
