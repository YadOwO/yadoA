import Foundation

/// 一句话处理过程的内容：用户说了什么、发出去什么、每一步用了哪些工具、参数和结果、最后显示了什么。
///
/// 和只含耗时的 `VoiceTurnTiming` 分开存：这里有用户说的话和账本内容，只在能看到「开发」页的包里记，只留在本机，不导出、不上传。
/// 两者用同一个 `id`，「开发 → AI 过程」据此合在一起显示。
nonisolated struct VoiceTurnTrace: Codable, Equatable, Sendable, Identifiable {
    /// 一次工具调用和它在手机上的执行结果。
    nonisolated struct Call: Codable, Equatable, Sendable, Identifiable {
        /// 服务端给的调用 id。
        let id: String

        /// 工具名，与 `VoiceToolName` 的原始值一致。
        let toolName: String

        /// 调用参数，排好版的 JSON。
        let input: String

        /// 执行结果，排好版的 JSON；没有执行到时为空。
        let output: String?

        /// 是否执行成功。
        let isSuccess: Bool
    }

    /// 一次请求拿到的回应。
    nonisolated struct Step: Codable, Equatable, Sendable {
        /// 这句话的第几次请求，与 `VoiceRequestTiming.index` 对应。
        let requestIndex: Int

        /// 这一步的工具调用，按执行顺序排列。
        let calls: [Call]

        /// 追问用户的问题；没有追问时为空。
        let question: String?

        /// 模型或服务端的回复；没有回复时为空。
        let reply: String?

        /// 全部执行成功后由手机直接显示结果，没有再请求一次。
        let endsOnPhone: Bool
    }

    /// 与会话中这一轮的标识、这一句的 `VoiceTurnTiming.id` 相同。
    let id: UUID

    /// 用户说的话；只发图片、快捷指令截图记账时为空。
    let userText: String

    /// 这句话从哪里来。
    let source: VoiceInputSource

    /// 模型档位的原始值；没带档位时为空。
    let tier: String?

    /// 第一次请求的内容，排好版的 JSON；图片换成大小说明。
    let request: String

    /// 每一步，按先后排列；失败的请求没有对应的一步。
    let steps: [Step]

    /// 最后显示给用户的文字。
    let resultText: String?
}

/// 处理过程中先原样收着的一步，结束后才换成 `VoiceTurnTrace.Step`，不拖慢记账。
nonisolated struct VoiceTraceExchange: Sendable {
    /// 这句话的第几次请求。
    let requestIndex: Int

    /// 服务端的响应。
    let response: VoiceSessionTurnResponse

    /// 这一步工具调用的执行结果。
    var results: [VoiceToolResult] = []
}

extension VoiceTurnTrace {
    /// 由一句话的请求和各步响应生成。
    ///
    /// - Parameters:
    ///   - id: 本轮标识。
    ///   - userText: 用户说的话。
    ///   - source: 这句话从哪里来。
    ///   - tier: 模型档位的原始值。
    ///   - firstRequest: 第一次发出的请求。
    ///   - exchanges: 各步的响应与执行结果。
    ///   - resultText: 最后显示给用户的文字。
    nonisolated init(
        id: UUID,
        userText: String,
        source: VoiceInputSource,
        tier: String?,
        firstRequest: VoiceSessionTurnRequest,
        exchanges: [VoiceTraceExchange],
        resultText: String?
    ) {
        self.init(
            id: id,
            userText: userText,
            source: source,
            tier: tier,
            request: Self.json(Self.withoutImageData(firstRequest)) ?? "",
            steps: exchanges.map(Self.step),
            resultText: resultText
        )
    }

    /// 把一步的响应和执行结果换成可以保存、显示的样子。
    private nonisolated static func step(_ exchange: VoiceTraceExchange) -> Step {
        var calls: [Call] = []
        var question: String?
        var reply: String?
        var endsOnPhone = false
        switch exchange.response {
        case let .toolCalls(toolCalls, canFinishLocally, followUpAsk):
            calls = toolCalls.map { call in
                let result = exchange.results.first { $0.toolCallId == call.id }
                return Call(
                    id: call.id,
                    toolName: call.name.rawValue,
                    input: json(call, key: "input") ?? "",
                    output: result.flatMap { json($0.output) },
                    isSuccess: result?.output.isSuccess ?? false
                )
            }
            question = followUpAsk?.question
            endsOnPhone = canFinishLocally && calls.allSatisfy { $0.isSuccess }
        case let .ask(text, _):
            question = text
        case let .reply(text), let .accountRequired(text):
            reply = text
        }
        return Step(
            requestIndex: exchange.requestIndex, calls: calls, question: question, reply: reply, endsOnPhone: endsOnPhone
        )
    }

    /// 图片内容换成大小说明：一张图就有上百万个字符，存下来没有用处。
    private nonisolated static func withoutImageData(_ request: VoiceSessionTurnRequest) -> VoiceSessionTurnRequest {
        var copy = request
        copy.events = request.events.map { event in
            guard case let .userWithImages(text, images, screenshot) = event else { return event }
            let placeholders = images.map { image in
                VoiceSessionImage(data: "<\(image.data.utf8.count * 3 / 4 / 1024) KB>", mediaType: image.mediaType)
            }
            return .userWithImages(text: text, images: placeholders, screenshot: screenshot)
        }
        return copy
    }

    /// 编码成排好版的 JSON。
    ///
    /// - Parameters:
    ///   - value: 要编码的内容。
    ///   - key: 只取最外层的这个字段；为空时取全部。
    /// - Returns: JSON 文字；编码失败或没有这个字段时为空。
    private nonisolated static func json(_ value: some Encodable, key: String? = nil) -> String? {
        guard let data = try? JSONEncoder().encode(value),
              var object = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        if let key {
            guard let field = (object as? [String: Any])?[key] else { return nil }
            object = field
        }
        guard JSONSerialization.isValidJSONObject(object),
              let formatted = try? JSONSerialization.data(
                  withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
              )
        else { return nil }
        return String(decoding: formatted, as: UTF8.self)
    }
}
