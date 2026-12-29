import Foundation
import Testing
@testable import yadoA

/// 换 access token 的排队规则：同一时间只换一个、没收到回复只在宽限期内再试一次、失败不误当成登录失效。
///
/// 只测排队本身，用假的换取动作，不发网络请求，也不碰钥匙串。
@Suite("登录凭证排队")
@MainActor
struct AccessTokenGateTests {
    @Test("几个服务同时要 token：一个一个换，后一个用的是前一个换到的 refresh token")
    func refreshesOneAtATime() async throws {
        let gate = AccessTokenGate(retryDelay: .zero)
        let server = RotatingServer()

        async let ai = gate.token(for: "ai") { try await server.refresh() }
        async let sync = gate.token(for: "sync") { try await server.refresh() }
        async let hub = gate.token(for: "hub") { try await server.refresh() }
        async let account = gate.token(for: nil) { try await server.refresh() }
        let tokens = try await [ai, sync, hub, account]

        #expect(Set(tokens).count == 4)
        #expect(server.maxConcurrentCount == 1)
        // 每个 refresh token 只用一次，最后存下的是没用过的那个
        #expect(server.usedRefreshTokens.count == 4)
        #expect(Set(server.usedRefreshTokens).count == 4)
        #expect(!server.usedRefreshTokens.contains(server.storedRefreshToken))
    }

    @Test("同一个服务同时要几次：只换一次，大家用同一个")
    func sharesOneRefreshForSameResource() async throws {
        let gate = AccessTokenGate(retryDelay: .zero)
        let server = RotatingServer()

        async let first = gate.token(for: "ai") { try await server.refresh() }
        async let second = gate.token(for: "ai") { try await server.refresh() }
        async let third = gate.token(for: "ai") { try await server.refresh() }
        let tokens = try await [first, second, third]

        #expect(Set(tokens).count == 1)
        #expect(server.usedRefreshTokens.count == 1)
    }

    @Test("没过期的直接用，过期了才换；手机时间不准也按有效时长算")
    func reusesTokenUntilExpired() async throws {
        var now = Date(timeIntervalSince1970: 0)
        let gate = AccessTokenGate(retryDelay: .zero, now: { now })
        let server = RotatingServer()

        let first = try await gate.token(for: "ai") { try await server.refresh() }
        now.addTimeInterval(RotatingServer.tokenLifetime - 1)
        let second = try await gate.token(for: "ai") { try await server.refresh() }
        #expect(first == second)

        now.addTimeInterval(1)
        let third = try await gate.token(for: "ai") { try await server.refresh() }
        #expect(third != first)
        #expect(server.usedRefreshTokens.count == 2)
    }

    @Test("没收到回复：马上再试一次，成功就当没发生")
    func retriesOnceWhenReplyIsLost() async throws {
        let gate = AccessTokenGate(retryDelay: .zero)
        var attempts = 0

        let token = try await gate.token(for: "ai") {
            attempts += 1
            if attempts == 1 { throw AccessTokenGate.NoResponse() }
            return "token"
        }

        #expect(token == "token")
        #expect(attempts == 2)
    }

    @Test("一直断网：报暂时不可用，不算登录失效；恢复后照常能换")
    func reportsUnavailableWhenOffline() async throws {
        let gate = AccessTokenGate(retryDelay: .zero)
        var attempts = 0

        await #expect(throws: ServiceAuthError.unavailable) {
            try await gate.token(for: "ai") {
                attempts += 1
                throw AccessTokenGate.NoResponse()
            }
        }
        #expect(attempts == 2)

        let token = try await gate.token(for: "ai") { "token" }
        #expect(token == "token")
    }

    @Test("过了宽限期才知道没收到回复：不再试")
    func doesNotRetryAfterGracePeriod() async {
        var now = Date(timeIntervalSince1970: 0)
        let gate = AccessTokenGate(retryDelay: .zero, now: { now })
        var attempts = 0

        await #expect(throws: ServiceAuthError.unavailable) {
            try await gate.token(for: "ai") {
                attempts += 1
                now.addTimeInterval(AccessTokenGate.retryWindow)
                throw AccessTokenGate.NoResponse()
            }
        }
        #expect(attempts == 1)
    }

    @Test("前面的没收到回复：排着队的一起失败，不再逐个去试")
    func failsWaitersTogetherWhenReplyIsLost() async {
        let gate = AccessTokenGate(retryDelay: .zero)
        let door = Door()
        var waiterAttempts = 0

        let first = Task {
            try await gate.token(for: "ai") {
                await door.wait()
                throw AccessTokenGate.NoResponse()
            }
        }
        await door.waitUntilReached()
        let waiter = Task {
            try await gate.token(for: "sync") {
                waiterAttempts += 1
                return "token"
            }
        }
        await Task.yield()
        door.open()

        await #expect(throws: ServiceAuthError.unavailable) { try await first.value }
        await #expect(throws: ServiceAuthError.unavailable) { try await waiter.value }
        #expect(waiterAttempts == 0)
    }

    @Test("服务器明确回了错误：原样抛出、不重试，也不连累排在后面的")
    func passesServerErrorThrough() async throws {
        let gate = AccessTokenGate(retryDelay: .zero)
        var attempts = 0

        let expired = Task {
            try await gate.token(for: "ai") {
                attempts += 1
                throw ServiceAuthError.sessionExpired
            }
        }
        let other = Task { try await gate.token(for: "sync") { "token" } }

        await #expect(throws: ServiceAuthError.sessionExpired) { try await expired.value }
        let otherToken = try await other.value
        #expect(otherToken == "token")
        #expect(attempts == 1)
    }

    @Test("页面关掉、调用方取消：已经开始的照样换完并留下来")
    func finishesRefreshAfterCallerCancels() async throws {
        let gate = AccessTokenGate(retryDelay: .zero)
        let door = Door()
        let token = RotatingServer.makeToken(serial: 1)

        let caller = Task {
            try await gate.token(for: "ai") {
                await door.wait()
                return token
            }
        }
        await door.waitUntilReached()
        caller.cancel()
        door.open()
        _ = try? await caller.value

        let next = try await gate.token(for: "ai") {
            Issue.record("已经换到的应该直接用")
            return ""
        }
        #expect(next == token)
    }

    @Test("退出登录排在正在换的后面，清空后不再给出旧 token")
    func signOutWaitsForRefresh() async throws {
        let gate = AccessTokenGate(retryDelay: .zero)
        let door = Door()
        var events: [String] = []

        let refresh = Task {
            try await gate.token(for: "ai") {
                await door.wait()
                events.append("换好了")
                return RotatingServer.makeToken(serial: 1)
            }
        }
        await door.waitUntilReached()
        let signOut = Task {
            await gate.exclusively { events.append("清空凭证") }
            gate.forgetTokens()
        }
        await Task.yield()
        door.open()
        _ = try await refresh.value
        await signOut.value

        let expectedEvents: [String] = ["换好了", "清空凭证"]
        #expect(events == expectedEvents)
        let next = try await gate.token(for: "ai") { "新登录的" }
        #expect(next == "新登录的")
    }

    @Test("读不出有效时长的 token 不留着")
    func readsLifetimeFromToken() {
        #expect(AccessTokenGate.lifetime(of: RotatingServer.makeToken(serial: 1)) == RotatingServer.tokenLifetime)
        #expect(AccessTokenGate.lifetime(of: "opaque-token") == nil)
        #expect(AccessTokenGate.lifetime(of: "a.b.c") == nil)
    }

    @Test("只有 400 加明确的错误码才算登录失效，网关错误、限流、别的状态码都不算")
    func onlyExplicitRejectionCountsAsRevoked() {
        let invalidGrant = Data(#"{"code":"oidc.invalid_grant","error":"invalid_grant"}"#.utf8)
        #expect(AuthStore.isRevokedTokenResponse(statusCode: 400, body: invalidGrant))
        for statusCode in [401, 403, 429, 500, 502, 503, 504] {
            #expect(!AuthStore.isRevokedTokenResponse(statusCode: statusCode, body: invalidGrant))
        }
        #expect(!AuthStore.isRevokedTokenResponse(statusCode: 400, body: Data("<html>Bad Request</html>".utf8)))
    }
}

/// 每换一次就发新 refresh token 的假服务器，同时扮演 App 里存 refresh token 的地方。
@MainActor
private final class RotatingServer {
    /// 发出的 access token 有效多久。
    static let tokenLifetime: TimeInterval = 3600

    /// App 现在存着的 refresh token。
    private(set) var storedRefreshToken = "refresh-0"

    /// 每次换 token 时交上来的 refresh token。
    private(set) var usedRefreshTokens: [String] = []

    /// 同时在换的最多有几个。
    private(set) var maxConcurrentCount = 0

    private var concurrentCount = 0

    /// 像 SDK 那样换一次：先读出手里的 refresh token，等网络，再存下新的。
    func refresh() async throws -> String {
        usedRefreshTokens.append(storedRefreshToken)
        let serial = usedRefreshTokens.count
        concurrentCount += 1
        maxConcurrentCount = max(maxConcurrentCount, concurrentCount)
        try await Task.sleep(for: .milliseconds(5))
        concurrentCount -= 1
        storedRefreshToken = "refresh-\(serial)"
        return Self.makeToken(serial: serial)
    }

    /// 造一个只有签发、到期时间的 JWT；签发时间故意和测试里的手机时间对不上。
    static func makeToken(serial: Int) -> String {
        let issuedAt = 1_800_000_000
        let claims = #"{"jti":"\#(serial)","iat":\#(issuedAt),"exp":\#(issuedAt + Int(tokenLifetime))}"#
        let payload = Data(claims.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "header.\(payload).signature"
    }
}

/// 让假的换取动作停在半路，等测试放行。
@MainActor
private final class Door {
    private var isOpen = false
    private var isReached = false

    /// 停在这里，直到 `open()`。
    func wait() async {
        isReached = true
        while !isOpen { await Task.yield() }
    }

    /// 等到有人停在门口。
    func waitUntilReached() async {
        while !isReached { await Task.yield() }
    }

    /// 放行。
    func open() {
        isOpen = true
    }
}
