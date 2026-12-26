import Foundation

/// 交反馈、删反馈的能力；测试注入假实现。
protocol AIFeedbackSending {
    /// 交一条反馈；同一个编号再交时服务端整条换掉。
    ///
    /// - Parameter submission: 要交的内容。
    /// - Throws: 没交成时抛出，留着下次再交。
    func submit(_ submission: AIFeedbackSubmission) async throws

    /// 请服务端删掉这几条反馈和附上的句子；没有的编号服务端会忽略。
    ///
    /// - Parameter ids: 交的时候用的编号。
    /// - Throws: 没删成时抛出，留着下次再删。
    func delete(_ ids: [UUID]) async throws
}

/// 调用 yado_ai 赞踩接口的网络客户端。
///
/// 要登录才能交，但服务端不记是谁交的；编号只放在请求体里，不放在路径上，免得进了访问日志又对得上。
final class AIFeedbackAPI: AIFeedbackSending {
    /// 单次请求的超时时长；接口只写数据库，不调用模型。
    static let requestTimeout: TimeInterval = 10

    /// 一次最多删几条，和服务端的上限一致。
    static let maxDeletionCount = 200

    /// 指定的 AI 服务地址；为空时用当前环境的 `AuthConfig.aiServiceURL`。
    private let endpointOverride: URL?

    /// 网络会话；测试可注入。
    private let session: URLSession

    /// 获取 AI 服务 access token 的动作。
    private let accessToken: () async throws -> String

    /// 创建客户端。
    ///
    /// - Parameters:
    ///   - endpoint: AI 服务地址；为空时用当前环境的地址。
    ///   - session: 网络会话。
    ///   - accessToken: 获取 access token 的动作。
    init(endpoint: URL? = nil, session: URLSession = .shared, accessToken: @escaping () async throws -> String) {
        endpointOverride = endpoint
        self.session = session
        self.accessToken = accessToken
    }

    func submit(_ submission: AIFeedbackSubmission) async throws {
        try await send(path: "v1/yadoa/voice-session/feedback", body: JSONEncoder().encode(submission))
    }

    func delete(_ ids: [UUID]) async throws {
        for start in stride(from: 0, to: ids.count, by: Self.maxDeletionCount) {
            let batch = ids[start..<min(start + Self.maxDeletionCount, ids.count)].map { $0.uuidString.lowercased() }
            try await send(path: "v1/yadoa/voice-session/feedback/delete", body: JSONEncoder().encode(["ids": batch]))
        }
    }

    /// 构造一次请求。
    ///
    /// - Parameters:
    ///   - path: 接口路径。
    ///   - body: JSON 请求体。
    ///   - token: access token。
    func makeURLRequest(path: String, body: Data, token: String) -> URLRequest {
        var request = URLRequest(url: (endpointOverride ?? AuthConfig.aiServiceURL).appending(path: path))
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        AppVersion.apply(to: &request)
        request.httpBody = body
        return request
    }

    /// 发一次请求，成功时服务端回 204。
    private func send(path: String, body: Data) async throws {
        let request = makeURLRequest(path: path, body: body, token: try await accessToken())
        let (_, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if (200..<300).contains(httpResponse.statusCode) { return }
        // 内容不合格、太多了：再交多少次也一样，当作交过了，不反复重试
        if [400, 413, 422].contains(httpResponse.statusCode) { return }
        throw URLError(.badServerResponse)
    }
}
