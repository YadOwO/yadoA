import Foundation

/// 语音记账会话接口调用失败的原因，界面据此给出提示。
enum VoiceSessionAPIError: Error, Equatable {
    /// 当前未登录。
    case notSignedIn

    /// 登录已失效，本地凭证已清除，需要重新登录。
    case sessionExpired

    /// AI 服务拒绝了身份凭证。
    case unauthorized

    /// 超过调用限额；`isDaily` 为真表示当天的次数已用完。
    case rateLimited(isDaily: Bool)

    /// 会话内容过长，需要结束后重新开始。
    case sessionTooLong

    /// AI 点数不足，服务端没有调用模型。
    case insufficientPoints

    /// 选的是会员专属的模型，而服务端认定当前账号不是会员；没有调用模型、没有扣点。
    case membershipRequired

    /// AI 服务今天的总量已用完，服务端没有调用模型。
    case capacityExhausted

    /// 管理员暂停了 AI（AI 正在升级中），服务端没有调用模型、没有扣点，稍后再试。
    case aiPaused

    /// 计费轮次不合法（超时、超过请求次数上限或与首次请求不一致），本轮需要结束后重说。
    case turnInvalid

    /// 模型调用失败、超时或服务尚未配置模型。
    case serviceUnavailable

    /// 请求超时。
    case timeout

    /// 网络不可用。
    case network

    /// 请求或响应不符合契约，属于程序错误。
    case invalidContract

    /// App 版本低于服务端要求，需要升级后才能使用语音记账。
    case upgradeRequired

    /// 未登录的免费试用次数已用完（或这台设备不能试用），要登录后才能继续用 AI。
    case guestTrialExhausted
}

/// 一次会话请求以谁的身份发出。
enum VoiceRequestIdentity: Equatable {
    /// 已登录：带 AI 服务的 access token。
    case account(token: String)

    /// 未登录试用：带设备 ID 和 DeviceCheck 令牌，不带 Authorization。
    case guest(GuestAICredentials)
}

/// 发送一步会话请求的能力；测试注入假实现驱动会话循环。
protocol VoiceSessionTurnSending {
    /// 发送一步请求。
    ///
    /// - Parameters:
    ///   - request: 会话上下文与全部事件。
    ///   - turnID: 计费轮次 ID：用户每说一句（包括回答追问）生成新的，同一句的续步沿用，服务端据此每句只扣一次点数。
    ///   - tier: 模型档位：每句开始时取用户所选，同一句的续步沿用（中途换档位服务端会拒绝）；为 nil 时不带档位，
    ///     服务端按默认档位处理。
    ///   - trace: 追踪信息：带上会话、句序号与请求序号，并填回各段耗时；失败时也填回已经测到的部分。
    /// - Returns: 工具调用、追问或回复。
    /// - Throws: `VoiceSessionAPIError`。
    func send(
        _ request: VoiceSessionTurnRequest,
        turnID: UUID,
        tier: AIModelTier?,
        trace: VoiceRequestTrace
    ) async throws -> VoiceSessionTurnResponse
}

/// 调用 yado_ai `POST /v1/yadoa/voice-session/turn` 的网络客户端。
final class VoiceSessionAPI: VoiceSessionTurnSending {
    /// 指定的 AI 服务地址（不含路径）；为空时用当前环境的 `AuthConfig.aiServiceURL`。
    private let endpointOverride: URL?

    /// 网络会话；测试可注入。
    private let session: URLSession

    /// 获取 AI 服务 access token 的动作。
    private let accessToken: () async throws -> String

    /// 每次请求开始时取一个余额回报动作；回报动作记着发起请求时的账号，响应回来时已换账号就丢弃。
    ///
    /// 服务端带回的余额来自扣点成功的响应头，或点数不足时错误详情里的余额。
    private let pointsReporter: () -> (Int) -> Void

    /// 读取当前账号是否授权上报本次内容；默认未授权。
    private let isTraceConsented: () -> Bool

    /// 未登录时的免费试用；为 nil 时未登录直接按 `notSignedIn` 失败。
    private let guestTrial: (any GuestAITrialProviding)?

    /// 单次请求的超时时长，与服务端单次模型调用的超时、nginx 的读取超时一致。
    ///
    /// 服务端一步最多调用模型两次；第一次的调用不合法、纠正重试又把总时长拖过这里时，这一轮按超时失败，没有写入数据。
    static let requestTimeout: TimeInterval = 60

    /// 计费轮次 ID 的请求头，与 yado_ai `shared/billing/headers.ts` 一致。
    static let turnIDHeader = "X-AI-Turn-Id"

    /// 模型档位的请求头，与 yado_ai `shared/ai/model-header.ts` 一致。
    static let tierHeader = "X-AI-Tier"

    /// “帮助改进 AI”授权的请求头，与 yado_ai `shared/ai/trace-consent.ts` 一致；未授权时不带。
    static let traceConsentHeader = "X-AI-Trace-Consent"

    /// 结算后余额的响应头，与 yado_ai `shared/billing/headers.ts` 一致；只在实际扣点模式下返回。
    static let pointsBalanceHeader = "X-AI-Points-Balance"

    /// 管理员暂停了 AI 时的错误码，与 yado_ai `shared/errors.ts` 一致。
    static let aiPausedCode = "AI_PAUSED"

    /// 不是会员却用了会员专属模型时，服务端 403 的错误码。
    static let membershipRequiredCode = "MEMBERSHIP_REQUIRED"

    /// 管理员暂停了 AI 时，语音会话回复里 `reason` 的取值，与 yado_ai 语音会话的响应契约一致。
    static let aiPausedReason = "ai_paused"

    /// 创建客户端。
    ///
    /// - Parameters:
    ///   - endpoint: AI 服务地址；为空时用当前环境的 `AuthConfig.aiServiceURL`。
    ///   - session: 网络会话。
    ///   - pointsReporter: 每次请求开始时取余额回报动作，用于就地刷新点数显示；通常是 `AIPointsStore.balanceReporter()`。
    ///   - isTraceConsented: 读取当前账号是否打开了“帮助改进 AI”；通常是 `AIPointsStore.isTraceConsented`。
    ///   - guestTrial: 未登录时的免费试用，通常是 `GuestAITrialStore`；为 nil 时未登录不发请求。
    ///   - accessToken: 获取 access token 的动作，抛出 `ServiceAuthError`；未登录时抛出 `notSignedIn`，这时改走免费试用。
    init(
        endpoint: URL? = nil,
        session: URLSession = .shared,
        pointsReporter: @escaping () -> (Int) -> Void = { { _ in } },
        isTraceConsented: @escaping () -> Bool = { false },
        guestTrial: (any GuestAITrialProviding)? = nil,
        accessToken: @escaping () async throws -> String
    ) {
        self.endpointOverride = endpoint
        self.session = session
        self.pointsReporter = pointsReporter
        self.isTraceConsented = isTraceConsented
        self.guestTrial = guestTrial
        self.accessToken = accessToken
    }

    /// 本次请求要连的地址。
    private var endpoint: URL {
        endpointOverride ?? AuthConfig.aiServiceURL
    }

    func send(
        _ request: VoiceSessionTurnRequest,
        turnID: UUID,
        tier: AIModelTier?,
        trace: VoiceRequestTrace
    ) async throws -> VoiceSessionTurnResponse {
        // 在取凭证前记下账号：请求期间换了账号，带回的余额不会记到新账号上
        let reportPointsBalance = pointsReporter()
        let tokenStartedAt = VoiceTimingClock.now
        let identity: VoiceRequestIdentity
        do {
            // 成功、失败都记下：凭证过期后刷新慢、最终失败时，正需要看出时间耗在这一段
            defer { trace.tokenMs = VoiceTimingClock.milliseconds(since: tokenStartedAt) }
            identity = try await requestIdentity(turnID: turnID)
        }

        let urlRequest: URLRequest
        do {
            urlRequest = try makeURLRequest(request, turnID: turnID, tier: tier, trace: trace, identity: identity)
        } catch {
            throw VoiceSessionAPIError.invalidContract
        }
        let isGuest = if case .guest = identity { true } else { false }

        let data: Data
        let response: URLResponse
        let metrics = VoiceTaskMetricsCollector()
        let transportStartedAt = VoiceTimingClock.now
        // 记下网络耗时；请求失败时也记，超时这类情况正需要看卡在哪一段
        func recordTransport() {
            trace.transportMs = VoiceTimingClock.milliseconds(since: transportStartedAt)
            trace.network = metrics.timing
        }
        do {
            (data, response) = try await session.data(for: urlRequest, delegate: metrics)
        } catch let error as URLError where error.code == .timedOut {
            recordTransport()
            throw VoiceSessionAPIError.timeout
        } catch {
            recordTransport()
            throw VoiceSessionAPIError.network
        }
        recordTransport()
        guard let httpResponse = response as? HTTPURLResponse else {
            throw VoiceSessionAPIError.invalidContract
        }
        trace.record(httpResponse)
        // 扣点已在服务端结算，先回报余额，响应体解码失败也不影响余额显示
        if let balance = Self.pointsBalance(from: httpResponse, body: data) {
            reportPointsBalance(balance)
        }
        // 未登录：成功的响应头带着用掉这次之后还剩几次；“已用完”的错误另外记，免得同一次用完提示两遍
        if isGuest, httpResponse.statusCode == 200, let remaining = GuestAITrial.remaining(from: httpResponse) {
            guestTrial?.recordRemaining(remaining)
        }
        if AppUpdatePrompt.checkUpgradeRequired(httpResponse) {
            throw VoiceSessionAPIError.upgradeRequired
        }
        guard httpResponse.statusCode == 200 else {
            let error = Self.error(statusCode: httpResponse.statusCode, body: data, isGuest: isGuest)
            if error == .guestTrialExhausted {
                guestTrial?.markUsedUp()
            }
            throw error
        }
        return try Self.decodeResponse(data)
    }

    /// 解码 200 响应。
    ///
    /// 管理员暂停了 AI 时，服务端不调模型、不扣点，回一条带 `reason: "ai_paused"` 的普通回复（旧版 App 照常把它当回复显示）。
    /// 这里改按 `aiPaused` 失败处理：提示用 App 自己的文案，这句话不留在会话上下文里，恢复后可以重说，
    /// 模型以后也不会把这句没处理的话当成还要补记的内容。
    ///
    /// - Parameter data: 响应体。
    /// - Returns: 工具调用、追问或回复。
    /// - Throws: `VoiceSessionAPIError`：AI 暂停时为 `aiPaused`，不符合契约时为 `invalidContract`。
    static func decodeResponse(_ data: Data) throws -> VoiceSessionTurnResponse {
        let decoder = JSONDecoder()
        guard let response = try? decoder.decode(VoiceSessionTurnResponse.self, from: data) else {
            throw VoiceSessionAPIError.invalidContract
        }
        if case .reply = response,
           (try? decoder.decode(VoiceSessionReplyReason.self, from: data))?.reason == aiPausedReason {
            throw VoiceSessionAPIError.aiPaused
        }
        return response
    }

    /// 取这次请求的身份：已登录用 access token；未登录且接上了免费试用时改用试用身份。
    ///
    /// - Parameter turnID: 计费轮次 ID；未登录时新的一句生成新的 DeviceCheck 令牌。
    /// - Returns: 请求身份。
    /// - Throws: `VoiceSessionAPIError`：未登录又没有试用身份时为 `notSignedIn`，登录失效为 `sessionExpired`，其他为 `network`。
    private func requestIdentity(turnID: UUID) async throws -> VoiceRequestIdentity {
        do {
            return .account(token: try await accessToken())
        } catch ServiceAuthError.notSignedIn {
            guard let guestTrial, let credentials = await guestTrial.credentials(forTurn: turnID) else {
                throw VoiceSessionAPIError.notSignedIn
            }
            return .guest(credentials)
        } catch ServiceAuthError.sessionExpired {
            throw VoiceSessionAPIError.sessionExpired
        } catch {
            throw VoiceSessionAPIError.network
        }
    }

    /// 以登录身份构造一次会话请求，见 `makeURLRequest(_:turnID:tier:trace:identity:)`。
    ///
    /// - Parameters:
    ///   - request: 会话请求内容。
    ///   - turnID: 计费轮次 ID。
    ///   - tier: 用户选择的模型档位；为空时不带请求头，由服务端决定。
    ///   - trace: 本次请求的追踪信息。
    ///   - token: access token。
    /// - Returns: 带鉴权头和追踪头的 POST 请求。
    /// - Throws: 请求内容编码失败时抛出编码错误。
    func makeURLRequest(
        _ request: VoiceSessionTurnRequest,
        turnID: UUID,
        tier: AIModelTier?,
        trace: VoiceRequestTrace,
        token: String
    ) throws -> URLRequest {
        try makeURLRequest(request, turnID: turnID, tier: tier, trace: trace, identity: .account(token: token))
    }

    /// 构造一次会话请求；“帮助改进 AI”的授权在此时读取，开关变化从下一次请求生效。
    ///
    /// 未登录试用时连试用所在地区的服务器，带设备 ID 和 DeviceCheck 令牌、不带 Authorization；
    /// 也不带模型档位和“帮助改进 AI”：试用不扣点数，档位由服务端决定，授权只属于登录账号。
    ///
    /// - Parameters:
    ///   - request: 会话请求内容。
    ///   - turnID: 计费轮次 ID。
    ///   - tier: 用户选择的模型档位；为空时不带请求头，由服务端决定。未登录时忽略。
    ///   - trace: 本次请求的追踪信息。
    ///   - identity: 请求身份。
    /// - Returns: 带鉴权头和追踪头的 POST 请求。
    /// - Throws: 请求内容编码失败时抛出编码错误。
    func makeURLRequest(
        _ request: VoiceSessionTurnRequest,
        turnID: UUID,
        tier: AIModelTier?,
        trace: VoiceRequestTrace,
        identity: VoiceRequestIdentity
    ) throws -> URLRequest {
        let baseURL = switch identity {
        case .account: endpoint
        case let .guest(credentials): endpointOverride ?? credentials.endpoint
        }
        var urlRequest = URLRequest(url: baseURL.appending(path: "v1/yadoa/voice-session/turn"))
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = Self.requestTimeout
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        AppVersion.apply(to: &urlRequest)
        urlRequest.setValue(turnID.uuidString, forHTTPHeaderField: Self.turnIDHeader)
        switch identity {
        case let .account(token):
            urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let tier {
                urlRequest.setValue(tier.rawValue, forHTTPHeaderField: Self.tierHeader)
            }
            if isTraceConsented() {
                urlRequest.setValue("1", forHTTPHeaderField: Self.traceConsentHeader)
            }
        case let .guest(credentials):
            credentials.apply(to: &urlRequest)
        }
        // 服务端日志据此把同一句话的多次请求串起来
        urlRequest.setValue(trace.sessionID, forHTTPHeaderField: VoiceRequestTrace.Header.sessionID)
        urlRequest.setValue(String(trace.turn), forHTTPHeaderField: VoiceRequestTrace.Header.turn)
        urlRequest.setValue(String(trace.request), forHTTPHeaderField: VoiceRequestTrace.Header.request)
        urlRequest.httpBody = try JSONEncoder().encode(request)
        return urlRequest
    }

    /// 从响应中读出服务端结算后的余额。
    ///
    /// - Parameters:
    ///   - response: HTTP 响应，200 时从 `X-AI-Points-Balance` 响应头读取。
    ///   - body: 响应体，402 时从错误详情的 `balance` 读取。
    /// - Returns: 余额；模拟模式、结算失败或其他状态码时为 nil。
    static func pointsBalance(from response: HTTPURLResponse, body: Data) -> Int? {
        switch response.statusCode {
        case 200:
            return response.value(forHTTPHeaderField: pointsBalanceHeader).flatMap { Int($0) }
        case 402:
            return (try? JSONDecoder().decode(VoiceSessionErrorBody.self, from: body))?.details?.balance
        default:
            return nil
        }
    }

    /// 把非 200 响应映射为界面可处理的错误。
    ///
    /// - Parameters:
    ///   - statusCode: HTTP 状态码。
    ///   - body: 错误响应体 `{ code, message, details? }`。
    ///   - isGuest: 是否是未登录试用的请求；未登录时没有登录凭证可失效，401 按服务不可用处理，不提示重新登录。
    /// - Returns: 对应的错误。
    static func error(statusCode: Int, body: Data, isGuest: Bool = false) -> VoiceSessionAPIError {
        if GuestAITrial.isExhausted(statusCode: statusCode, body: body) {
            return .guestTrialExhausted
        }
        switch statusCode {
        case 401:
            return isGuest ? .serviceUnavailable : .unauthorized
        case 402:
            return .insufficientPoints
        case 403:
            let code = (try? JSONDecoder().decode(VoiceSessionErrorBody.self, from: body))?.code
            return code == membershipRequiredCode ? .membershipRequired : .invalidContract
        case 409:
            return .turnInvalid
        case 413:
            return .sessionTooLong
        case 426:
            return .upgradeRequired
        case 429:
            let errorBody = try? JSONDecoder().decode(VoiceSessionErrorBody.self, from: body)
            return .rateLimited(isDaily: errorBody?.details?.rule == "per_day")
        case 503:
            // 全站总量用完、管理员暂停了 AI 各有单独的提示；AI_NOT_CONFIGURED、BILLING_UNAVAILABLE 等其他 503 仍是服务不可用。
            // 暂停时语音会话平常回 200 的普通回复（见 decodeResponse），只有请求进来后才暂停时才会是这个 503
            let code = (try? JSONDecoder().decode(VoiceSessionErrorBody.self, from: body))?.code
            if code == "AI_CAPACITY_EXHAUSTED" {
                return .capacityExhausted
            }
            return code == aiPausedCode ? .aiPaused : .serviceUnavailable
        case 502:
            return .serviceUnavailable
        default:
            return .invalidContract
        }
    }
}

/// 服务端回复里标明「没调模型、直接回这句」的原因；平常没有，AI 暂停时为 `ai_paused`。
private nonisolated struct VoiceSessionReplyReason: Decodable {
    /// 原因。
    let reason: String?
}

/// 服务端统一错误响应中需要读取的部分。
private nonisolated struct VoiceSessionErrorBody: Decodable {
    /// 错误详情；不同错误码带不同字段。
    nonisolated struct Details: Decodable {
        /// 限流错误触发的规则：`per_minute`、`per_day` 或 `concurrent`（同时进行的请求过多）；只有 `per_day` 当作每日用完。
        let rule: String?

        /// 点数不足时的当前余额。
        let balance: Int?
    }

    /// 错误码。
    let code: String

    /// 错误详情。
    let details: Details?
}
