import Foundation

/// 导入账单时调 AI 失败的原因，流程按它决定停下、要登录还是降级继续。
enum BillImportAIError: Error, Equatable {
    /// 没登录：导入账单的 AI 步骤只给登录用户用，没有未登录试用。
    case notSignedIn

    /// 登录过期，或服务端拒绝了凭证（401），要重新登录。
    case sessionExpired

    /// 今天用 AI 认账单的次数用完了（429），明天再试。
    case dailyLimit

    /// AI 暂时用不了：管理员暂停了 AI、旧服务端没有这两个接口（404）、网络错误、超时或响应不符合契约。
    case unavailable
}

/// 导入账单要调的两个 AI 接口；流程测试注入假实现。
///
/// 两个接口都不扣点，由服务方出钱，每人每天有上限；服务端不存账单内容、不上报追踪。
protocol BillImportAIClient {
    /// 让 AI 看文件开头几十行，写一份对照表（`POST /v1/yadoa/bill-import/recipe`）。
    ///
    /// - Parameter request: 由 `BillImportSampler` 挑好的样本，补救时带上旧对照表和失败的行。
    /// - Returns: 对照表；`recognized == false` 表示看不出是账单。
    /// - Throws: `BillImportAIError`。
    func recipe(_ request: BillImportRecipeRequest) async throws -> BillImportRecipe

    /// 让 AI 按商家名或对方分类名定分类（`POST /v1/yadoa/bill-import/categorize`）。
    ///
    /// - Parameter request: 一批最多 300 个名字和账本的分类。
    /// - Returns: 认得出的那些名字的分类，认不出的不在里面。
    /// - Throws: `BillImportAIError`。
    func categorize(_ request: BillImportCategorizeRequest) async throws -> [BillImportCategorizeResult]
}

/// 调 yado_ai `/v1/yadoa/bill-import/*` 的网络客户端。
///
/// 带登录凭证和版本号，不带模型档位和「帮助改进 AI」：这两个接口不扣点、不上报追踪。
struct BillImportAPI: BillImportAIClient {
    /// 认格式接口的路径。
    static let recipePath = "v1/yadoa/bill-import/recipe"

    /// 定分类接口的路径。
    static let categorizePath = "v1/yadoa/bill-import/categorize"

    /// 单次请求的超时：服务端要调一次文本模型，和语音会话一样给足 60 秒。
    static let requestTimeout: TimeInterval = 60

    /// 每日上限用完时服务端返回的错误码，与 yado_ai 导入账单接口一致。
    static let dailyLimitCode = "BILL_IMPORT_DAILY_LIMIT"

    /// 指定的 AI 服务地址（不含路径）；为空时用当前环境的 `AuthConfig.aiServiceURL`。
    private let endpointOverride: URL?

    /// 网络会话；测试可注入。
    private let session: URLSession

    /// 获取 AI 服务 access token 的动作，抛出 `ServiceAuthError`。
    private let accessToken: () async throws -> String

    /// 创建客户端。
    ///
    /// - Parameters:
    ///   - endpoint: AI 服务地址；为空时用当前环境、当前服务器地区的地址。
    ///   - session: 网络会话。
    ///   - accessToken: 获取 access token 的动作；未登录抛 `ServiceAuthError.notSignedIn`。
    init(
        endpoint: URL? = nil,
        session: URLSession = .shared,
        accessToken: @escaping () async throws -> String
    ) {
        self.endpointOverride = endpoint
        self.session = session
        self.accessToken = accessToken
    }

    func recipe(_ request: BillImportRecipeRequest) async throws -> BillImportRecipe {
        // 首次和补救的请求都在这里按服务端 128 KB 的上限缩一遍
        let body = BillImportSampler.fittedToBodyLimit(request)
        let data = try await post(path: Self.recipePath, body: body)
        guard let recipe = try? JSONDecoder().decode(BillImportRecipe.self, from: data) else {
            throw BillImportAIError.unavailable
        }
        return recipe
    }

    func categorize(_ request: BillImportCategorizeRequest) async throws -> [BillImportCategorizeResult] {
        let data = try await post(path: Self.categorizePath, body: request)
        guard let response = try? JSONDecoder().decode(BillImportCategorizeResponse.self, from: data) else {
            throw BillImportAIError.unavailable
        }
        return response.results
    }

    /// 带登录凭证发一个 JSON POST 请求，返回 200 响应的正文。
    ///
    /// - Parameters:
    ///   - path: 接口路径。
    ///   - body: 请求体。
    /// - Returns: 响应正文。
    /// - Throws: `BillImportAIError`。
    private func post(path: String, body: some Encodable) async throws -> Data {
        let token: String
        do {
            token = try await accessToken()
        } catch ServiceAuthError.notSignedIn {
            throw BillImportAIError.notSignedIn
        } catch ServiceAuthError.sessionExpired {
            throw BillImportAIError.sessionExpired
        } catch {
            throw BillImportAIError.unavailable
        }

        let request: URLRequest
        do {
            request = try makeRequest(path: path, body: body, token: token)
        } catch {
            throw BillImportAIError.unavailable
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw BillImportAIError.unavailable
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BillImportAIError.unavailable
        }
        guard httpResponse.statusCode == 200 else {
            throw Self.error(statusCode: httpResponse.statusCode, body: data)
        }
        return data
    }

    /// 构造一次请求：地址、方法、超时、JSON 正文、登录凭证和版本号。
    ///
    /// - Parameters:
    ///   - path: 接口路径。
    ///   - body: 请求体。
    ///   - token: access token。
    /// - Returns: 可以直接发出的请求。
    /// - Throws: 请求体编码失败时抛出编码错误。
    func makeRequest(path: String, body: some Encodable, token: String) throws -> URLRequest {
        let endpoint = endpointOverride ?? AuthConfig.aiServiceURL
        var request = URLRequest(url: endpoint.appending(path: path))
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        AppVersion.apply(to: &request)
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// 把非 200 响应换成流程能处理的错误。
    ///
    /// - 401：凭证被拒，要重新登录。
    /// - 429：每日上限用完（`BILL_IMPORT_DAILY_LIMIT`，或限流规则是 `per_day`）；明确是按分钟、同时请求数限流的按暂时用不了处理。
    /// - 其他（503 的 AI 暂停或全站额度用完、404 的旧服务端、5xx、426 要升级）：AI 暂时用不了，内置格式照样能导。
    ///
    /// - Parameters:
    ///   - statusCode: HTTP 状态码。
    ///   - body: 错误响应体 `{ code, message, details? }`。
    /// - Returns: 对应的错误。
    static func error(statusCode: Int, body: Data) -> BillImportAIError {
        switch statusCode {
        case 401:
            return .sessionExpired
        case 429:
            guard let errorBody = try? JSONDecoder().decode(BillImportErrorBody.self, from: body) else {
                return .dailyLimit
            }
            if errorBody.code == dailyLimitCode { return .dailyLimit }
            if let rule = errorBody.details?.rule, rule != "per_day" { return .unavailable }
            return .dailyLimit
        default:
            return .unavailable
        }
    }
}

/// 服务端统一错误响应里要读的部分。
private nonisolated struct BillImportErrorBody: Decodable {
    /// 错误详情。
    nonisolated struct Details: Decodable {
        /// 限流规则：`per_minute`、`per_day` 或 `concurrent`。
        let rule: String?
    }

    /// 错误码。
    let code: String?

    /// 错误详情。
    let details: Details?
}
