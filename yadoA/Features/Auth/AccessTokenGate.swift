import Foundation

/// 登录凭证的总闸：换 access token、退出登录这些会动凭证的操作都在这里排队，同一时间只做一件。
///
/// Logto 每换一次 access token 就发一个新的 refresh token，旧的只宽限 3 秒；过了 3 秒再用旧的，整个登录都会作废。
/// SDK 自己不排队：冷启动时同步、AI、反馈各换各的，拿的是同一个 refresh token，网一慢就会有一个超过 3 秒。
/// 排队以后，后一个总是等前一个把新的 refresh token 存好才开始。
///
/// 没收到回复时，新的 refresh token 可能已经发出来、只是没收到：趁宽限期还没过马上再换一次；
/// 仍然不行，就让这时排着队的一起失败，不逐个去等超时。
@MainActor
final class AccessTokenGate {
    /// 换 token 时没收到服务器的回复（断网、超时、连接中断）；服务器回了错误不算。
    nonisolated struct NoResponse: Error {}

    /// 没收到回复后，离第一次发出不到这么久才再试一次：宽限期是 3 秒，留 1 秒给路上。
    static let retryWindow: TimeInterval = 2

    /// 换到的 access token 和它在本机时钟上的到期时间。
    private struct CachedToken {
        let value: String
        let expiresAt: Date
    }

    /// 还能用的 access token，键是 resource；不带 resource 的 token 看不出有效期，不存在这里。
    private var cachedTokens: [String: CachedToken] = [:]

    /// 队尾的那件操作，新来的等它做完。
    private var lastOperation: Task<Void, Never>?

    /// 没收到回复的次数；排队期间变了，说明前面刚有一个没收到回复。
    private var noResponseCount = 0

    /// 取当前时间，测试时替换。
    private let now: () -> Date

    /// 再试之前等多久，给手机在 Wi-Fi 和蜂窝网络之间切换留点时间。
    private let retryDelay: Duration

    /// - Parameters:
    ///   - retryDelay: 没收到回复后，再试之前等多久。
    ///   - now: 取当前时间的动作。
    init(retryDelay: Duration = .milliseconds(500), now: @escaping () -> Date = { Date() }) {
        self.retryDelay = retryDelay
        self.now = now
    }

    /// 取 access token：有没过期的直接给，不用排队；没有就排队换一个。
    ///
    /// 调用方中途取消不影响已经开始的这次换取，新的 refresh token 照样会存下来。
    ///
    /// - Parameters:
    ///   - resource: API resource 标识；nil 表示 Logto 自身的用户接口。
    ///   - refresh: 换一个 token 并把新的 refresh token 存好；没收到服务器回复时抛出 `NoResponse`。
    /// - Returns: access token。
    /// - Throws: 没收到回复时为 `ServiceAuthError.unavailable`；其他错误是 `refresh` 抛出的原样。
    func token(for resource: String?, refresh: @escaping () async throws -> String) async throws -> String {
        if let token = validToken(for: resource) { return token }
        let noResponseCountBefore = noResponseCount
        let result: Result<String, any Error> = await exclusively { [self] in
            // 排在前面的刚好换到了同一个
            if let token = validToken(for: resource) { return .success(token) }
            guard noResponseCount == noResponseCountBefore else { return .failure(ServiceAuthError.unavailable) }
            do {
                return .success(try await refreshedToken(for: resource, refresh: refresh))
            } catch is NoResponse {
                noResponseCount += 1
                return .failure(ServiceAuthError.unavailable)
            } catch {
                return .failure(error)
            }
        }
        return try result.get()
    }

    /// 等前面的都做完，再单独执行一件会动凭证的操作（退出登录等）；期间 App 切到后台也尽量做完。
    ///
    /// - Parameter operation: 要执行的操作；里面不能再调用本方法或 `token(for:refresh:)`，会一直等自己。
    /// - Returns: `operation` 的返回值。
    func exclusively<Value: Sendable>(_ operation: @escaping () async -> Value) async -> Value {
        let previous = lastOperation
        let task = Task {
            await previous?.value
            let backgroundTime = BackgroundTimeHold(name: "login-credentials")
            defer { backgroundTime.release() }
            return await operation()
        }
        lastOperation = Task { _ = await task.value }
        return await task.value
    }

    /// 丢掉存着的全部 access token；本机凭证清空后调用。
    func forgetTokens() {
        cachedTokens = [:]
    }

    /// 换一个 token 并记下来；没收到回复、宽限期还没过时再试一次。
    private func refreshedToken(for resource: String?, refresh: () async throws -> String) async throws -> String {
        let startedAt = now()
        let token: String
        do {
            token = try await refresh()
        } catch is NoResponse where now().timeIntervalSince(startedAt) < Self.retryWindow {
            try? await Task.sleep(for: retryDelay)
            token = try await refresh()
        }
        // SDK 也可能给回它自己存的同一个，这时不能重新起算有效期
        if let resource, cachedTokens[resource]?.value != token, let lifetime = Self.lifetime(of: token) {
            cachedTokens[resource] = CachedToken(value: token, expiresAt: startedAt.addingTimeInterval(lifetime))
        }
        return token
    }

    /// 存着的、还没过期的 token；没有时为 nil。
    private func validToken(for resource: String?) -> String? {
        guard let resource, let cached = cachedTokens[resource], now() < cached.expiresAt else { return nil }
        return cached.value
    }

    /// 从 JWT 里读有效时长（`exp - iat`），不直接用 `exp`：手机时间可能不准。
    ///
    /// - Parameter token: access token。
    /// - Returns: 有效秒数；不是 JWT 或缺这两项时为 nil。
    nonisolated static func lifetime(of token: String) -> TimeInterval? {
        let segments = token.split(separator: ".")
        guard segments.count == 3 else { return nil }
        var payload = segments[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let issuedAt = claims["iat"] as? Double,
              let expiresAt = claims["exp"] as? Double
        else { return nil }
        return expiresAt - issuedAt
    }
}
