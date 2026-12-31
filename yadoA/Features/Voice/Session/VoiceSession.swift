import Foundation
import Observation
import os
import SwiftData

/// 一轮无法完成时的原因，界面据此给出提示和后续操作。
enum VoiceSessionFailure: Equatable {
    /// 需要先登录。
    case signInRequired

    /// 登录已失效，需要重新登录。
    case sessionExpired

    /// 超过调用限额；`isDaily` 为真表示当天的次数已用完。
    case rateLimited(isDaily: Bool)

    /// 会话内容过长，需要结束后重新开始。
    case sessionTooLong

    /// AI 点数不足。
    case insufficientPoints

    /// 会员专属的模型，当前账号不是会员；下一句会换回别的模型（见 `AIPointsStore.noteMembersOnlyRefused()`）。
    case membershipRequired

    /// AI 今天有点忙（全站总量已用完），稍后再试。
    case capacityExhausted

    /// AI 正在升级中（管理员暂停了 AI），稍后再试。
    case aiPaused

    /// 本轮已失效（例如处理时间过长），需要重说一遍。
    case turnInvalid

    /// AI 服务暂时不可用或请求超时。
    case serviceUnavailable

    /// 网络不可用。
    case network

    /// App 版本过低，需要升级后才能使用语音记账。
    case upgradeRequired

    /// 未登录的免费试用已用完，需要登录后继续使用 AI 记账。
    case guestTrialExhausted
}

/// 一次语音记账会话：维护发给 AI 服务的事件记录，在本地执行工具调用，并支持逐轮撤销。
///
/// 规则见 `docs/rules/voice-bookkeeping-session-rules.md`。服务端不保存会话，每一步都发送全部事件。
@MainActor
@Observable
final class VoiceSession {
    /// 一轮对话：用户说的一句话，以及它带来的结果与流水变更。
    struct Turn: Identifiable, Equatable {
        /// 一轮的处理结果。
        enum Outcome: Equatable {
            /// 正在处理。
            case processing

            /// 本轮回复。
            case reply(String)

            /// 追问，等待用户回答；可能带候选项。
            case ask(question: String, options: [VoiceAskOption])

            /// 没有启用的账户，这句话没能处理；界面提供新建账户，建好后重新发送这句话。
            case accountRequired(String)

            /// 本轮没有完成。
            case failed(VoiceSessionFailure)
        }

        /// 处理中进行到哪一步；只显示客户端确实知道的阶段，聊天页据此显示状态。
        enum Phase: Equatable {
            /// 已发出，等模型回复。
            case thinking

            /// 模型要查账，本机查完后等它看结果。
            case searching

            /// 已写入一部分，等模型决定后续。
            case writing
        }

        /// 稳定标识。
        let id = UUID()

        /// 用户说的话（或点选的候选项文字）；只发图片、快捷指令截图记账时为空。
        let userText: String

        /// 这一轮附带的图片文件名，文件保存在 `AIChatImageStore`。
        var imageFileNames: [String] = []

        /// 用户发出这一轮的时刻。
        var createdAt: Date = .now

        /// 这一轮记到哪本。
        var ledger = VoiceLedgerTarget.daily

        /// 处理结果。
        var outcome: Outcome = .processing

        /// 处理中进行到哪一步。
        var phase: Phase = .thinking

        /// 这一轮用的模型档位；没带档位、或没发出请求时为 nil。聊天页据此换等待时的样子。
        var tier: AIModelTier?

        /// 本轮查询汇总的结果；不改动数据，只用于展示。
        var insights: [AIChatInsight] = []

        /// 本轮成功写入的改动（收支流水与账户相关），按执行顺序排列。
        var changes: [VoiceChange] = []

        /// 本轮是否已被撤销。
        var isUndone = false

        /// 本轮的事件是否仍在会话记录中；失败且没有写入的轮次、已撤销的轮次会被移出。
        var isInContext = true

        /// 本轮是否只完成了一部分：有工具调用失败，或已写入后请求失败、按已执行的内容结束。这样的轮次不自动收起卡片。
        var isPartiallyCompleted = false

        /// 本轮是否有新建订阅或周期记账被免费版上限拦下（工具回传 `membership_required`）；界面据此在这一轮下面给出开通会员的入口。
        var requiresMembership = false

        /// 本轮第一条事件在会话记录中的位置。
        let eventStartIndex: Int

        /// 本轮的耗时；处理结束后才有。
        var timing: VoiceTurnTiming?

        /// 本轮顺利新记上的收支笔数，评分弹窗据此判断今天记过账没有（见 `ReviewPromptStore`）。
        ///
        /// 只算以回复结束、没有调用失败或中途失败、没被撤销的一轮里新增的流水；修改、删除、查询、账户和周期记账的改动不算，
        /// 追问、要新建账户、没能完成的一轮都为 0。
        var successfulCreatedEntryCount: Int {
            guard case .reply = outcome, !isPartiallyCompleted, !isUndone else { return 0 }
            return changes.filter { $0.entryChange?.kind == .created }.count
        }

        /// 本轮最终展示给用户的文字：回复、追问或空。
        var displayText: String? {
            switch outcome {
            case let .reply(text), let .accountRequired(text): text
            case let .ask(question, _): question
            case .processing, .failed: nil
            }
        }
    }

    /// 卡片上的结果不用用户再做什么时，闲置这么久就收起首页卡片；对话段不结束，接着说还能引用刚才的内容。
    ///
    /// 够读完一两行结果、决定要不要撤销；收起后对话和撤销在聊天页里都还在。闲置从最近一轮结束（或撤销、确认账户）算起，
    /// 界面上开着弹层、按着麦克风或手指在卡片上时暂停，恢复后重新计时。
    static let cardIdleTimeout: TimeInterval = 10

    /// 卡片还在等用户回应（见 `isCardAwaitingUser`）或开着读屏时，收起卡片前闲置的时长。
    static let cardExtendedIdleTimeout: TimeInterval = 120

    /// 超过该时长没有新的一轮，当前对话段结束，模型上下文和撤销都清掉；对话记录保留在聊天页。
    static let contextIdleTimeout: TimeInterval = 30 * 60

    /// 一轮最多发送的请求数，防止服务端异常时无限循环。
    static let maxRequestsPerTurn = 10

    /// 当前对话段的全部轮次，包括已撤销和失败的，按时间顺序排列。
    private(set) var turns: [Turn] = []

    /// 首页卡片从第几轮开始显示；卡片收起时推到末尾，之前的轮次只在聊天页显示。
    private var cardStartIndex = 0

    /// 发给 AI 服务的事件记录。
    private(set) var events: [VoiceSessionEvent] = []

    /// 是否正在处理一轮。
    private(set) var isProcessing = false

    /// 最近一轮结束的时间，用于判断会话是否已闲置。
    private(set) var lastActivityAt: Date?

    /// 最近一次撤销失败；界面展示提示后清除。
    var hasUndoFailure = false

    /// 每次结束会话递增；等待网络期间会话被结束时，用它丢弃过期的结果。
    private var generation = 0

    /// 会话标识，随请求头发给服务端，服务端日志据此把同一会话的请求串起来；结束会话后重新生成。
    private var sessionID = UUID()

    /// 本会话已经处理的句数，作为句序号随请求头发给服务端。
    private var turnCount = 0

    private let container: ModelContainer
    private let api: VoiceSessionTurnSending
    /// 按这句话的入口读取要用的模型档位；每句开始时取一次，为 nil 时由服务端按默认档位处理。
    private let modelTier: (AIModelScope) -> AIModelTier?
    /// 读取当前账号是否是会员，交给工具执行器判断免费版的新建上限；每次新建时现读。
    private let isMember: () -> Bool
    private let highlight: HomeRecentEntryHighlight
    /// 「记住的习惯」：发请求时带上，用户在这里改了分类、账户时学；为 nil 时不带也不学。
    private let habits: BookkeepingHabitStore?
    private let now: () -> Date
    /// 写入「语音耗时」的记录；未启用语音耗时（`VoiceTimingFeature.isEnabled`）时为空，不保存耗时。
    private let timingStore: VoiceTimingStore?

    /// 写入「AI 过程」的记录：说的话、每一步的工具和结果。启用条件和 `timingStore` 一样，未启用时为空，不保存内容。
    private let traceStore: VoiceTraceStore?

    /// 对话记录；每轮结束和撤销时写入。测试和预览可以不提供。
    let history: AIChatHistoryStore?

    /// 每轮处理结束（会话没在等待期间被结束）时回调，传入结束的这一轮；根导航据此给评分弹窗记天数。为 nil 时不回调。
    var onTurnFinished: (@MainActor (Turn) -> Void)?

    /// AI 处理完一轮时回调，带上这一轮的材料（说的话、当时的账户和分类、记上的流水），供点赞点踩用；没得到 AI 结果的不回调。
    /// 材料里有用户的原话，接的人要先遮好再存。为 nil 时不回调。
    var onTurnMaterial: (@MainActor (AIFeedbackMaterial) -> Void)?

    /// 用户撤销一轮后回调，传入那一轮的标识。为 nil 时不回调。
    var onTurnUndone: (@MainActor (UUID) -> Void)?

    /// 界面语言，决定分类名称、结果提示和 AI 回复的语言。
    var locale: Locale

    /// 记账日换算使用的日历。
    var calendar: Calendar

    /// 创建会话。
    ///
    /// - Parameters:
    ///   - container: 应用持有的本地财务容器。
    ///   - api: 会话接口。
    ///   - modelTier: 按入口读取模型档位的动作，通常是 `AIPointsStore.requestTier(for:)`；默认不带档位。
    ///   - isMember: 读取当前账号是否是会员的动作，通常读 `MembershipStore.isMember`；默认按会员处理，不拦新建。
    ///   - locale: 界面语言。
    ///   - calendar: 记账日使用的日历。
    ///   - highlight: 首页变更提示通道；为空时用 App 共用的那一个。
    ///   - timingStore: 耗时记录；为空时启用了语音耗时则使用 App 共用的记录，否则不保存。
    ///   - traceStore: 过程记录；为空时和耗时记录一样取默认值，但指定了 `timingStore` 时（测试）不写进 App 共用的记录。
    ///   - history: 对话记录；为空时不保存。
    ///   - habits: 「记住的习惯」；为空时不带给 AI，也不学。
    ///   - now: 时间源。
    init(
        container: ModelContainer,
        api: VoiceSessionTurnSending,
        modelTier: @escaping (AIModelScope) -> AIModelTier? = { _ in nil },
        isMember: @escaping () -> Bool = { true },
        locale: Locale = .current,
        calendar: Calendar = .current,
        highlight: HomeRecentEntryHighlight? = nil,
        timingStore: VoiceTimingStore? = nil,
        traceStore: VoiceTraceStore? = nil,
        history: AIChatHistoryStore? = nil,
        habits: BookkeepingHabitStore? = nil,
        now: @escaping () -> Date = { .now }
    ) {
        self.container = container
        self.api = api
        self.modelTier = modelTier
        self.isMember = isMember
        self.locale = locale
        self.calendar = calendar
        self.highlight = highlight ?? .shared
        // 默认参数在非隔离上下文中求值，碰不到主线程隔离的共用记录，所以在初始化体内取默认值
        self.timingStore = timingStore ?? (VoiceTimingFeature.isEnabled ? .shared : nil)
        self.traceStore = traceStore ?? (timingStore == nil && VoiceTimingFeature.isEnabled ? .shared : nil)
        self.history = history
        self.habits = habits
        self.now = now
    }

    /// 首页卡片要显示的轮次。
    var cardTurns: ArraySlice<Turn> { turns[min(cardStartIndex, turns.count)...] }

    /// 会话卡片是否有内容需要展示。
    var isActive: Bool { !cardTurns.isEmpty }

    /// 最近的一轮。
    var latestTurn: Turn? { turns.last }

    /// 可以撤销的一轮：仍在会话记录中的最后一轮，且有写入。
    var undoableTurn: Turn? {
        guard !isProcessing, let turn = turns.last(where: \.isInContext), !turn.changes.isEmpty else { return nil }
        return turn
    }

    /// 本会话中仍然有效的改动（不含已撤销的轮次）。
    var activeChanges: [VoiceChange] {
        turns.filter { !$0.isUndone }.flatMap(\.changes)
    }

    /// 读取当前上下文，供语音识别取专有名词。
    func currentContext() -> VoiceSessionContext {
        VoiceSessionContext.make(container: container, locale: locale, habits: habits?.activeHabits ?? [])
    }

    /// 发送用户的一句话并处理到本轮结束。
    ///
    /// - Parameters:
    ///   - rawText: 语音转写或输入的文字；去掉首尾空白后为空时忽略。
    ///   - selectedOption: 回答追问时点选的候选项。
    ///   - speechFinalizeDuration: 松手到拿到最终识别文字的耗时，计入本轮耗时；点选候选项时为空。
    ///   - images: 随这句话发送的图片；有图片时文字可以为空。
    ///   - scope: 这句话从哪个入口发出，决定用哪边选的模型档位；同一个对话段里两边的句子可以用不同档位。
    ///   - source: 这句话的来源，用于点数明细的标题；不传时按 `VoiceSession.inputSource(images:speechFinalizeDuration:)` 推断。
    ///   - screenshot: 快捷指令截图记账时传，要和 `images` 一起。这时 `rawText` 是默认说明，不是用户说的话，不记进这一轮的 `userText`。
    ///   - knownFields: 截图记账时本机已经认准的几项；传了就只记这一笔，AI 给的参数写进账本前用它盖住。
    ///   - adjustingCalls: 截图记账时在写进账本前再改一次 AI 要做的操作，并带回每笔是怎么定下来的。
    ///   - ledger: 这句话记到哪本；默认日常。
    func send(
        _ rawText: String,
        selectedOption: VoiceAskOption? = nil,
        speechFinalizeDuration: Duration? = nil,
        images: [VoiceImageUpload] = [],
        scope: AIModelScope = .quickVoice,
        source: VoiceInputSource? = nil,
        screenshot: VoiceScreenshotRequest? = nil,
        knownFields: ScreenshotKnownFields? = nil,
        adjustingCalls: (([VoiceToolCall]) -> ScreenshotAIAdjustment)? = nil,
        ledger: VoiceLedgerTarget = .daily
    ) async {
        let text = String(
            rawText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(VoiceSessionLimits.maxUserTextLength)
        )
        guard !isProcessing, !text.isEmpty || !images.isEmpty else { return }
        endIfIdle()
        // 事件多了就悄悄开新段，不让用户看到“对话太长”；正在等回答的追问要接着答完，不能丢上下文
        if events.count >= VoiceSessionLimits.segmentEventLimit, !isAwaitingAnswer {
            end()
        }
        // 一次请求带的图片有上限，新发图片时不再保留上一轮追问留下的图片
        if !images.isEmpty {
            removeImagesFromEvents()
        }

        let turnGeneration = generation
        // 这一句是在回答追问时，留下问的是什么、上一句说的是什么，光看「30」看不出在说什么
        let answeredTurn = isAwaitingAnswer ? turns.last : nil
        let turnID = appendTurn(Turn(
            userText: screenshot == nil ? text : "",
            imageFileNames: images.map(\.fileName),
            createdAt: now(),
            ledger: ledger,
            eventStartIndex: events.count
        ))
        // 追加用户这句话后，还要给服务端的追问或工具调用留出空间
        guard events.count + 2 <= VoiceSessionLimits.maxEvents else {
            finishTurn(turnID, failure: .sessionTooLong)
            saveToHistory(turnID)
            return
        }
        isProcessing = true
        let source = source ?? Self.inputSource(images: images, speechFinalizeDuration: speechFinalizeDuration)
        /// 这一轮第一次发出的请求：账户、分类是记账之前的样子。
        var firstRequest: VoiceSessionTurnRequest?
        defer {
            if turnGeneration == generation {
                isProcessing = false
                lastActivityAt = now()
                // 要在去掉图片、写记录之前：材料取自这一轮的事件
                if let firstRequest {
                    reportMaterial(turnID, request: firstRequest, source: source, hasImages: !images.isEmpty, answeredTurn: answeredTurn)
                }
                // 追问时模型还要看图片才能接着处理，等回答之后再去掉；回答失败、可以重发时也留着
                if !isAwaitingAnswer, latestTurn?.isInContext == true {
                    removeImagesFromEvents()
                }
                saveToHistory(turnID)
                if let onTurnFinished, let turn = turns.first(where: { $0.id == turnID }) {
                    onTurnFinished(turn)
                }
            }
        }
        turnCount += 1
        let turnIndex = turnCount
        // 一句话一个计费轮次：这句的续步沿用，用户下一句（包括回答追问）重新生成
        let billingTurnID = UUID()
        // 档位与计费轮次一起在这句开始时确定：处理期间用户换了档位，续步仍沿用，否则服务端会判为不一致
        let tier = modelTier(scope)
        updateTurn(turnID) { $0.tier = tier }
        let turnStartedAt = VoiceTimingClock.now
        let signposter = VoiceTimingLog.signposter
        let turnSignpost = signposter.beginInterval("VoiceTurn", id: signposter.makeSignpostID(), "turn \(turnIndex)")
        var requestTimings: [VoiceRequestTiming] = []
        /// 每一步的响应和执行结果，给「AI 过程」用；先原样收着，本轮结束才整理。
        var exchanges: [VoiceTraceExchange] = []
        // 每个返回点都要记下本轮耗时；会话已结束的不再记
        defer {
            signposter.endInterval("VoiceTurn", turnSignpost)
            if turnGeneration == generation {
                recordTiming(
                    turnID,
                    turnIndex: turnIndex,
                    speechFinalizeDuration: speechFinalizeDuration,
                    processingMs: VoiceTimingClock.milliseconds(since: turnStartedAt),
                    requests: requestTimings
                )
                recordTrace(turnID, source: source, firstRequest: firstRequest, exchanges: exchanges)
            }
        }
        events.append(userEvent(text: text, selectedOption: selectedOption, images: images, screenshot: screenshot))

        var executor = makeExecutor()
        executor.ledger = ledger
        do {
            for requestIndex in 1...Self.maxRequestsPerTurn {
                let requestStartedAt = VoiceTimingClock.now
                let request = makeRequest(source: source)
                if firstRequest == nil { firstRequest = request }
                let buildMs = VoiceTimingClock.milliseconds(since: requestStartedAt)
                let trace = VoiceRequestTrace(sessionID: sessionID.uuidString, turn: turnIndex, request: requestIndex)
                let requestSignpost = signposter.beginInterval(
                    "VoiceRequest", id: signposter.makeSignpostID(), "request \(requestIndex)"
                )
                let response: VoiceSessionTurnResponse
                do {
                    response = try await api.send(request, turnID: billingTurnID, tier: tier, trace: trace)
                } catch {
                    signposter.endInterval("VoiceRequest", requestSignpost)
                    requestTimings.append(Self.requestTiming(trace, outcome: .failed, buildMs: buildMs, startedAt: requestStartedAt))
                    throw error
                }
                signposter.endInterval("VoiceRequest", requestSignpost)
                requestTimings.append(Self.requestTiming(
                    trace, outcome: response.timingOutcome, buildMs: buildMs, startedAt: requestStartedAt
                ))
                // 等待期间会话已结束（例如关闭卡片或进入二级页面），结果不再展示
                guard turnGeneration == generation else { return }
                exchanges.append(VoiceTraceExchange(requestIndex: requestIndex, response: response))
                switch response {
                case let .toolCalls(receivedCalls, canFinishLocally, followUpAsk):
                    let hasChanges = turns.first(where: { $0.id == turnID })?.changes.isEmpty == false
                    let knownCalls = knownFields?.reconciled(receivedCalls, isRecorded: hasChanges) ?? receivedCalls
                    let adjustment = adjustingCalls?(knownCalls)
                    let calls = adjustment?.calls ?? knownCalls
                    // 截图里认准的那笔已经记上，或 AI 要做的不是记这一笔：到此为止，没记上的由截图记账接着问用户
                    if calls.isEmpty, knownFields != nil {
                        if hasChanges {
                            finishTurnLocally(turnID)
                        } else {
                            updateTurn(turnID) { $0.outcome = .reply("") }
                        }
                        return
                    }
                    let executionStartedAt = VoiceTimingClock.now
                    let executionSignpost = signposter.beginInterval("VoiceExecute", id: signposter.makeSignpostID())
                    let firstEventIndex = events.count
                    let traces = adjustment?.traces ?? VoiceSessionContext.habitTraces(
                        of: calls, sent: request.noteHabits, habits: habits
                    )
                    let isAllSucceeded = executeToolCalls(calls, with: executor, turnID: turnID, traces: traces)
                    exchanges[exchanges.count - 1].results = events[firstEventIndex...].compactMap { event in
                        guard case let .toolResult(result) = event else { return nil }
                        return result
                    }
                    signposter.endInterval("VoiceExecute", executionSignpost)
                    requestTimings[requestTimings.count - 1].toolCallCount = calls.count
                    requestTimings[requestTimings.count - 1].executionMs = VoiceTimingClock.milliseconds(since: executionStartedAt)
                    let nextPhase: Turn.Phase = calls.contains(where: \.isQuery) ? .searching : .writing
                    updateTurn(turnID) { $0.phase = nextPhase }
                    // 截图里认准的只有这一笔，记上就完，不用再问 AI 一次，也不接着追问
                    if knownFields != nil, isAllSucceeded {
                        finishTurnLocally(turnID)
                        return
                    }
                    // 随调用下发的追问：全部成功时直接显示，不必为同一个问题再请求一次
                    if let followUpAsk, isAllSucceeded {
                        askUser(turnID, question: followUpAsk.question, options: followUpAsk.options)
                        return
                    }
                    if canFinishLocally, isAllSucceeded {
                        finishTurnLocally(turnID)
                        return
                    }
                case let .ask(question, options):
                    askUser(turnID, question: question, options: options)
                    return
                case let .reply(text):
                    appendAssistantEvent(text)
                    updateTurn(turnID) { $0.outcome = .reply(text) }
                    return
                case let .accountRequired(text):
                    finishAccountRequired(turnID, text: text)
                    return
                }
            }
            finishTurn(turnID, failure: .serviceUnavailable)
        } catch {
            guard turnGeneration == generation else { return }
            finishTurn(turnID, failure: Self.failure(for: error))
        }
    }

    /// 依次执行一批工具调用：把调用和结果写进会话记录，把洞察和改动记入本轮，收支改动顺带在首页标出。
    ///
    /// - Parameters:
    ///   - calls: 服务端这次下发的工具调用，按顺序执行。
    ///   - executor: 本轮共用的工具执行器。
    ///   - turnID: 改动记入的那一轮。
    ///   - traces: 每笔新增是怎么定下来的，按工具调用的 id 取；和习惯、截图没关系的没有。
    /// - Returns: 是否全部调用都成功。
    private func executeToolCalls(
        _ calls: [VoiceToolCall],
        with executor: VoiceToolExecutor,
        turnID: UUID,
        traces: [String: BookkeepingHabitTrace]
    ) -> Bool {
        var isAllSucceeded = true
        var subscriptionChanges: [VoiceSubscriptionChange] = []
        defer {
            if !subscriptionChanges.isEmpty {
                rescheduleSubscriptionReminders(
                    requestsAuthorization: subscriptionChanges.contains(where: \.hasReminder)
                )
            }
        }
        for call in calls {
            let execution = executor.execute(call)
            events.append(.toolCall(call))
            events.append(.toolResult(execution.result))
            isAllSucceeded = isAllSucceeded && execution.result.output.isSuccess
            learnHabits(from: call, change: execution.change?.entryChange, traces: traces)
            if !execution.result.output.isSuccess {
                updateTurn(turnID) { $0.isPartiallyCompleted = true }
            }
            // 免费版上限拦下的新建：回复下面给开通会员的入口
            if execution.result.output == .failure(.membershipRequired) {
                updateTurn(turnID) { $0.requiresMembership = true }
            }
            if let insight = execution.insight {
                updateTurn(turnID) { $0.insights.append(insight) }
            }
            // 新建或修改周期记账时，规则后面跟着当场记入的流水，一并记入本轮
            for change in execution.changes {
                updateTurn(turnID) { $0.changes.append(change) }
                if let subscriptionChange = change.subscriptionChange {
                    subscriptionChanges.append(subscriptionChange)
                }
                // 余额调整、转账、账户与周期记账的改动不在首页明细中展示，只有收支流水需要提示
                if let entryHighlight = change.entryChange?.highlight {
                    highlight.mark(entryHighlight)
                }
            }
        }
        return isAllSucceeded
    }

    /// 撤销最近一轮的全部写入，并把这一轮移出会话记录，模型不会再引用已撤销的流水。
    ///
    /// 失败时数据保持撤销前的状态，`hasUndoFailure` 置为真。
    func undoLatestTurn() {
        guard let turn = undoableTurn else { return }
        let executor = makeExecutor()
        do {
            let highlights = try executor.revert(turn.changes)
            for entryHighlight in highlights {
                highlight.mark(entryHighlight)
            }
        } catch {
            hasUndoFailure = true
            return
        }
        // 撤销的新增、修改上选过的分类和账户不算习惯
        for change in turn.changes.compactMap(\.entryChange) where change.kind != .deleted {
            habits?.forget(transactionID: change.transactionID)
        }
        events.removeSubrange(turn.eventStartIndex...)
        updateTurn(turn.id) {
            $0.isUndone = true
            $0.isInContext = false
        }
        lastActivityAt = now()
        saveToHistory(turn.id)
        onTurnUndone?(turn.id)
        if turn.changes.contains(where: { $0.subscriptionChange != nil }) {
            rescheduleSubscriptionReminders(requestsAuthorization: false)
        }
    }

    /// 订阅有改动后重排扣费提醒，与编辑页保存、删除后一致；这次设了提醒的，先确认通知权限。
    ///
    /// 还没问过权限时系统弹一次窗；之前拒绝过的不再弹，提醒照样存着，到系统设置里打开通知后就会按时提醒。
    ///
    /// - Parameter requestsAuthorization: 是否先请求通知权限。
    private func rescheduleSubscriptionReminders(requestsAuthorization: Bool) {
        let container = container
        let locale = locale
        let calendar = calendar
        Task {
            if requestsAuthorization {
                _ = await BookkeepingReminderScheduler.requestAuthorization()
            }
            await UserSubscriptionReminderScheduler.reschedule(container: container, locale: locale, calendar: calendar)
        }
    }

    /// 确认一笔新记流水的账户：在本机直接改，不请求模型、不扣点，也不新增一轮。
    ///
    /// 同时改写会话记录里当初的那次新增，下一轮模型看到的就是确认后的账户；事件条数不变，撤销仍按原位置截断。
    ///
    /// - Parameters:
    ///   - turnID: 这笔流水所在的一轮。
    ///   - changeID: 这笔流水的改动标识。
    ///   - accountID: 用户选的账户。
    /// - Returns: 是否改成功；处理中、这一轮已撤销、流水或账户不可用时为 false，数据不变。
    func confirmInferredAccount(turnID: UUID, changeID: UUID, accountID: UUID) -> Bool {
        guard let (changeIndex, entry) = editableCreatedEntry(turnID: turnID, changeID: changeID),
              entry.inferredFields.contains(.account)
        else { return false }
        let executor = makeExecutor()
        let execution = executor.execute(.updateTransaction(id: UUID().uuidString, input: VoiceUpdateTransactionInput(
            id: entry.transactionID.uuidString,
            patch: VoiceTransactionPatch(accountId: accountID.uuidString)
        )))
        guard execution.result.output.isSuccess, let updated = execution.change?.entryChange else { return false }
        rewriteCreateEvent(transactionID: entry.transactionID) { input in
            input.accountId = accountID.uuidString
            input.inferredFields.removeAll { $0 == .account }
        }
        if let chosen = habitEntry(entry.transactionID) {
            habits?.learnAccount(of: chosen, source: .edited, at: now())
        }
        // 仍是原来那次新增：撤销照旧删除这笔，只有展示内容跟着变
        let confirmed = VoiceEntryChange(
            id: entry.id,
            kind: entry.kind,
            transactionID: entry.transactionID,
            transactionDay: entry.transactionDay,
            row: updated.row,
            accountName: updated.accountName,
            label: entry.label,
            formattedAmount: entry.formattedAmount,
            inferredFields: entry.inferredFields.filter { $0 != .account },
            inverse: entry.inverse,
            highlight: entry.highlight,
            suggestedCategoryName: entry.suggestedCategoryName
        )
        updateTurn(turnID) { $0.changes[changeIndex] = .entry(confirmed) }
        lastActivityAt = now()
        saveToHistory(turnID)
        return true
    }

    /// 新建 AI 建议的分类，并把这笔新记的流水从「其他」移过去：在本机直接做，不请求模型、不扣点，也不新增一轮。
    ///
    /// 同方向已有同名分类时直接移过去，不重复建。同时改写会话记录里当初的那次新增，下一轮模型看到的就是新分类。
    /// 撤销这一轮只删掉这笔流水，建好的分类留着。
    ///
    /// - Parameters:
    ///   - turnID: 这笔流水所在的一轮。
    ///   - changeID: 这笔流水的改动标识。
    /// - Returns: 是否成功；处理中、这一轮已撤销、没有建议或流水不可用时为 false。
    func createSuggestedCategory(turnID: UUID, changeID: UUID) -> Bool {
        guard let (changeIndex, entry) = editableCreatedEntry(turnID: turnID, changeID: changeID),
              entry.inferredFields.contains(.category),
              let name = entry.suggestedCategoryName
        else { return false }
        guard let categoryKey = makeExecutor().suggestedCategoryKey(named: name, for: entry.transactionID),
              settleCreatedEntry(entry, at: changeIndex, turnID: turnID, type: nil, categoryKey: categoryKey) != nil
        else { return false }
        // 点了新建就是用户定的：下次同一个商家直接归进去
        if let chosen = habitEntry(entry.transactionID) {
            habits?.learnCategory(of: chosen, source: .edited, at: now())
        }
        return true
    }

    /// 从这次工具调用里学习惯：用户让 AI 改的那笔，改到哪里就记到哪里；新记的一笔，留着它是怎么定下来的。
    ///
    /// AI 新记时自己选的分类、账户不学，那不是用户定的。
    private func learnHabits(from call: VoiceToolCall, change: VoiceEntryChange?, traces: [String: BookkeepingHabitTrace]) {
        guard let habits, let change else { return }
        switch (call, change.inverse) {
        case let (.createTransaction(id, _), _):
            if let trace = traces[id] { habits.track(trace, transactionID: change.transactionID) }
        case let (.updateTransaction, .replace(previous)):
            if let current = habitEntry(change.transactionID) {
                habits.learnEdit(from: BookkeepingHabitEntry(previous), to: current, at: now())
            }
        default:
            break
        }
    }

    /// 一笔流水现在的样子，学习惯时用；读不出来或不是收支时为 nil。
    private func habitEntry(_ transactionID: UUID) -> BookkeepingHabitEntry? {
        let context = container.makeManualSaveContext()
        return withExtendedLifetime(context) {
            (try? context.transaction(id: transactionID)).flatMap { BookkeepingHabitEntry(transaction: $0) }
        }
    }

    /// 用户给一笔新记的流水定下收支或分类：在本机直接改，不请求模型、不扣点，也不新增一轮。
    ///
    /// 截图记账在后台弹窗问到答案后用。和确认账户一样改写会话记录里当初的那次新增，对话记录里看到的也是改过的样子。
    ///
    /// - Parameters:
    ///   - turnID: 这笔流水所在的一轮。
    ///   - changeID: 这笔流水的改动标识。
    ///   - type: 用户选的收支；为 nil 时不改。换了方向时要同时给出新方向的分类。
    ///   - categoryKey: 用户选的分类；为 nil 时不改。
    /// - Returns: 改过之后的这笔新增；处理中、这一轮已撤销或流水不可用时为 nil，数据不变。
    func confirmInferredCategory(
        turnID: UUID,
        changeID: UUID,
        type: VoiceEntryType?,
        categoryKey: String?
    ) -> VoiceEntryChange? {
        guard let (changeIndex, entry) = editableCreatedEntry(turnID: turnID, changeID: changeID) else { return nil }
        return settleCreatedEntry(entry, at: changeIndex, turnID: turnID, type: type, categoryKey: categoryKey)
    }

    /// 找到一笔还能就地改的新记流水：没有在处理下一句、这一轮没撤销，并且这项改动是新增流水。
    ///
    /// - Parameters:
    ///   - turnID: 这笔流水所在的一轮。
    ///   - changeID: 这笔流水的改动标识。
    /// - Returns: 改动在这一轮里的位置和这笔新增；不能改时为 nil。
    private func editableCreatedEntry(turnID: UUID, changeID: UUID) -> (changeIndex: Int, entry: VoiceEntryChange)? {
        guard !isProcessing,
              let turn = turns.first(where: { $0.id == turnID }),
              !turn.isUndone,
              let changeIndex = turn.changes.firstIndex(where: { $0.id == changeID }),
              let entry = turn.changes[changeIndex].entryChange,
              entry.kind == .created
        else { return nil }
        return (changeIndex, entry)
    }

    /// 改一笔新记流水的收支、分类，并让会话记录、这一轮的结果和对话记录都跟着变；没改成时为 nil，数据不变。
    private func settleCreatedEntry(
        _ entry: VoiceEntryChange,
        at changeIndex: Int,
        turnID: UUID,
        type: VoiceEntryType?,
        categoryKey: String?
    ) -> VoiceEntryChange? {
        let execution = makeExecutor().execute(.updateTransaction(id: UUID().uuidString, input: VoiceUpdateTransactionInput(
            id: entry.transactionID.uuidString,
            patch: VoiceTransactionPatch(type: type, categoryId: categoryKey)
        )))
        guard execution.result.output.isSuccess, let updated = execution.change?.entryChange else { return nil }
        var confirmed: Set<VoiceInferredField> = []
        if type != nil { confirmed.insert(.type) }
        if categoryKey != nil { confirmed.insert(.category) }
        rewriteCreateEvent(transactionID: entry.transactionID) { input in
            if let type { input.type = type }
            if let categoryKey {
                input.categoryId = categoryKey
                input.suggestedCategoryName = nil
            }
            input.inferredFields.removeAll { confirmed.contains($0) }
        }
        let settled = entry.confirming(confirmed, with: updated)
        updateTurn(turnID) { $0.changes[changeIndex] = .entry(settled) }
        lastActivityAt = now()
        saveToHistory(turnID)
        return settled
    }

    /// 读取今天的收支概况，聊天页顶部显示。
    func todaySummary() -> VoiceTodaySummary {
        makeExecutor().todaySummary()
    }

    /// 用户关闭卡片（点关闭、点卡片外或进入二级页面）：只收起卡片，对话段不结束；
    /// 这一轮还在处理时才结束对话段，放弃这一轮的结果。
    func closeCard() {
        if isProcessing {
            end()
        } else {
            cardStartIndex = turns.count
        }
    }

    /// 让已结束的轮次不再显示在卡片上；还在处理的一轮保留，它的结果仍要出现。
    ///
    /// 用于卡片闲置、记账顺利完成后立即收起，以及从聊天页回到一级页面：这些轮次都能在聊天页看到。
    func hideFinishedCardTurns() {
        cardStartIndex = isProcessing ? max(turns.count - 1, 0) : turns.count
    }

    /// 结束当前对话段：清空上下文和撤销。等待中的请求返回后会被丢弃，已写入的流水和对话记录保留。
    func end() {
        generation += 1
        sessionID = UUID()
        turnCount = 0
        turns = []
        cardStartIndex = 0
        events = []
        isProcessing = false
        lastActivityAt = nil
        hasUndoFailure = false
    }

    /// 卡片上是否还有等用户回应的内容：最近一轮在追问、因为没有账户没记上、没能完成，或者新建被免费版上限拦下。
    ///
    /// 这时用户多半还在想怎么回答，或者要去点登录、新建账户、手动记账、开通会员，卡片按 `cardExtendedIdleTimeout` 收起。
    /// 账户待确认不算：没说账户就按默认账户记，几乎每笔都标待确认，算进来短时长就用不上了；收起后也能在聊天页改。
    var isCardAwaitingUser: Bool {
        guard let latest = cardTurns.last, !latest.isUndone else { return false }
        switch latest.outcome {
        case .ask, .accountRequired, .failed: return true
        case .reply: return latest.requiresMembership
        case .processing: return false
        }
    }

    /// 卡片上刚结束、不用用户再看的一轮记账：只改了收支流水（记、改、删），除账户外没有待确认的字段，
    /// 也没有查询结果要看。没有这样的一轮时为 nil。
    ///
    /// 一级页面据此立即收起卡片、改浮出一条轻提示（见 `VoiceBookkeepingHost`）；追问、要新建账户、没能完成，
    /// 或金额、收支类型、分类待确认时卡片照常留着等用户。账户待确认不算，理由同 `isCardAwaitingUser`；
    /// 账户、周期记账、订阅这些改动卡片上的说明更多，也照常留着；有调用失败或中途失败的轮次也照常留着。
    var quietlyCompletedCardTurn: Turn? {
        guard !isProcessing, let latest = cardTurns.last, !latest.isUndone, case .reply = latest.outcome,
              !latest.isPartiallyCompleted, latest.insights.isEmpty, !latest.changes.isEmpty
        else { return nil }
        let entries = latest.changes.compactMap(\.entryChange)
        guard entries.count == latest.changes.count,
              entries.allSatisfy({ $0.inferredFields.allSatisfy { $0 == .account } })
        else { return nil }
        return latest
    }

    /// 首页卡片现在闲置多久后收起。
    ///
    /// - Parameter isVoiceOverRunning: 是否开着读屏；读屏念完结果、再找到撤销按钮要更久。
    /// - Returns: 还在等用户回应或开着读屏时为 `cardExtendedIdleTimeout`，其余为 `cardIdleTimeout`。
    func currentCardIdleTimeout(isVoiceOverRunning: Bool) -> TimeInterval {
        #if DEBUG
        // 截 App Store 宣传图时卡片多留一会儿
        if AppStoreScreenshotFixture.holdsHighlights { return Self.cardExtendedIdleTimeout }
        #endif
        return isVoiceOverRunning || isCardAwaitingUser ? Self.cardExtendedIdleTimeout : Self.cardIdleTimeout
    }

    /// 闲置超过 `currentCardIdleTimeout(isVoiceOverRunning:)` 时收起首页卡片。
    ///
    /// - Parameter isVoiceOverRunning: 是否开着读屏。
    func hideCardIfIdle(isVoiceOverRunning: Bool = false) {
        guard !isProcessing, let lastActivityAt,
              now().timeIntervalSince(lastActivityAt) >= currentCardIdleTimeout(isVoiceOverRunning: isVoiceOverRunning)
        else { return }
        cardStartIndex = turns.count
    }

    /// 闲置超过 `contextIdleTimeout` 时结束当前对话段。
    func endIfIdle() {
        guard !isProcessing, let lastActivityAt, now().timeIntervalSince(lastActivityAt) >= Self.contextIdleTimeout
        else { return }
        end()
    }

    // MARK: - 私有方法

    /// 最近一轮是否是还没回答的追问。
    private var isAwaitingAnswer: Bool {
        if case .ask = latestTurn?.outcome { return true }
        return false
    }

    /// 把这一轮的材料交给 `onTurnMaterial`；没能完成、没有 AI 结果的不交。
    ///
    /// - Parameters:
    ///   - id: 本轮标识。
    ///   - request: 这一轮第一次发出的请求。
    ///   - source: 这一句的来源。
    ///   - hasImages: 是否带图片。
    ///   - answeredTurn: 这一句在回答哪一轮的追问；不是回答追问时为 nil。
    private func reportMaterial(
        _ id: UUID,
        request: VoiceSessionTurnRequest,
        source: VoiceInputSource,
        hasImages: Bool,
        answeredTurn: Turn?
    ) {
        guard let onTurnMaterial, let turn = turns.first(where: { $0.id == id }), turn.failure == nil,
              turn.outcome != .processing
        else { return }
        onTurnMaterial(AIFeedbackMaterial(
            turnID: id,
            createdAt: turn.createdAt,
            text: turn.userText,
            hasImages: hasImages,
            previousText: answeredTurn.map(\.userText).flatMap { $0.isEmpty ? nil : $0 },
            question: answeredTurn?.displayText,
            reply: turn.displayText,
            request: request,
            source: source,
            tier: turn.tier ?? .appDefault,
            created: turn.isInContext ? createdEntries(from: turn.eventStartIndex) : []
        ))
    }

    /// 会话记录里从某一条开始、顺利记上的流水：流水 ID 和 AI 给的参数。
    ///
    /// - Parameter startIndex: 从第几条事件开始看。
    private func createdEntries(from startIndex: Int) -> [(transactionID: UUID, input: VoiceCreateTransactionInput)] {
        // 每个工具调用后面紧跟它的执行结果
        events.indices.dropFirst(startIndex).dropLast().compactMap { index in
            guard case let .toolCall(.createTransaction(id, input)) = events[index],
                  case let .toolResult(result) = events[index + 1],
                  result.toolCallId == id,
                  case let .created(createdID) = result.output,
                  let transactionID = UUID(uuidString: createdID)
            else { return nil }
            return (transactionID, input)
        }
    }

    /// 改写会话记录里新增这笔流水的那次调用，例如换成用户确认的账户、新建的分类，并去掉对应的待确认标记。
    ///
    /// - Parameters:
    ///   - transactionID: 新记的流水。
    ///   - rewrite: 改写那次调用的参数。
    private func rewriteCreateEvent(transactionID: UUID, _ rewrite: (inout VoiceCreateTransactionInput) -> Void) {
        let createdOutput = VoiceToolOutput.created(id: transactionID.uuidString)
        // 每个工具调用后面紧跟它的执行结果
        for index in events.indices.dropLast() {
            guard case let .toolCall(.createTransaction(id, input)) = events[index],
                  case let .toolResult(result) = events[index + 1],
                  result.toolCallId == id,
                  result.output == createdOutput
            else { continue }
            var rewritten = input
            rewrite(&rewritten)
            events[index] = .toolCall(.createTransaction(id: id, input: rewritten))
            return
        }
    }

    /// 生成用户这句话的事件；只发图片时用一句默认说明，服务端要求文字不能为空。
    private func userEvent(
        text: String,
        selectedOption: VoiceAskOption?,
        images: [VoiceImageUpload],
        screenshot: VoiceScreenshotRequest?
    ) -> VoiceSessionEvent {
        guard !images.isEmpty else { return .user(text: text, selectedOptionId: selectedOption?.id) }
        return .userWithImages(
            text: text.isEmpty ? AccountLocalization.string("voice.chat.image.prompt", locale: locale) : text,
            images: images.map {
                VoiceSessionImage(data: $0.data.base64EncodedString(), mediaType: VoiceImageUpload.mediaType)
            },
            screenshot: screenshot
        )
    }

    /// 把事件里的图片去掉，只留文字和一句说明：服务端不保存会话，留着的话每一轮都要重发图片。
    private func removeImagesFromEvents() {
        let note = AccountLocalization.string("voice.chat.image.contextNote", locale: locale)
        events = events.map { event in
            guard case let .userWithImages(text, _, _) = event else { return event }
            let maxTextLength = VoiceSessionLimits.maxUserTextLength - note.count
            return .user(text: String(text.prefix(maxTextLength)) + note, selectedOptionId: nil)
        }
    }

    /// 以引导新建账户结束本轮。
    ///
    /// 没有写入时把本轮移出会话记录：模型看到「还没有账户」会照着再说一遍，变成没有按钮的普通回复，建好账户后也记不上。
    ///
    /// - Parameters:
    ///   - id: 本轮标识。
    ///   - text: 引导文字。
    private func finishAccountRequired(_ id: UUID, text: String) {
        guard let turn = turns.first(where: { $0.id == id }) else { return }
        if turn.changes.isEmpty {
            events.removeSubrange(turn.eventStartIndex...)
        } else {
            appendAssistantEvent(text)
        }
        updateTurn(id) {
            $0.outcome = .accountRequired(text)
            $0.isInContext = !turn.changes.isEmpty
        }
    }

    /// 把一轮写入对话记录。
    private func saveToHistory(_ id: UUID) {
        guard let turn = turns.first(where: { $0.id == id }) else { return }
        history?.save(turn, locale: locale)
    }

    /// 没指定来源时按这句的内容推断：带图片的算发图片，有识别收尾耗时的算说话，其余（打字、点选候选项、重发）算打字。
    ///
    /// - Parameters:
    ///   - images: 随这句话发送的图片。
    ///   - speechFinalizeDuration: 松手到拿到最终识别文字的耗时；不是说话发出的为空。
    /// - Returns: 这句话的来源。
    static func inputSource(images: [VoiceImageUpload], speechFinalizeDuration: Duration?) -> VoiceInputSource {
        if !images.isEmpty { return .image }
        return speechFinalizeDuration == nil ? .text : .voice
    }

    /// 生成本步请求。
    ///
    /// - Parameter source: 这一轮用户输入的来源，同一轮的续步都带同一个。
    private func makeRequest(source: VoiceInputSource) -> VoiceSessionTurnRequest {
        let context = currentContext()
        return VoiceSessionTurnRequest(
            locale: VoiceSessionContext.localeCode(for: locale),
            capabilities: VoiceSessionCapability.declared,
            now: VoiceSessionContext.timestamp(now(), timeZone: calendar.timeZone),
            defaultAccountId: context.defaultAccountID,
            accounts: context.accounts,
            categories: context.categories,
            events: events,
            currency: context.currencyCode,
            accountTemplates: context.accountTemplates,
            noteHabits: context.noteHabits,
            // 只有看得到图片时才用得上付款方式
            paymentHabits: events.contains(where: \.hasImages) ? context.paymentHabits : [],
            source: source
        )
    }

    /// 创建执行工具调用的执行器，币种取当前账本币种；读取失败时按 CNY 处理，与请求里带的币种一致。
    private func makeExecutor() -> VoiceToolExecutor {
        VoiceToolExecutor(
            container: container,
            locale: locale,
            calendar: calendar,
            currencyCode: BookkeepingCurrency.currentOrFallback(in: container.makeManualSaveContext()),
            now: now,
            isMember: isMember
        )
    }

    /// 由追踪信息生成一次请求的耗时。
    ///
    /// - Parameters:
    ///   - trace: 网络层填回的耗时。
    ///   - outcome: 这次请求的结果。
    ///   - buildMs: 组装请求的耗时。
    ///   - startedAt: 开始组装请求的时刻。
    /// - Returns: 一次请求的耗时。
    private static func requestTiming(
        _ trace: VoiceRequestTrace,
        outcome: VoiceRequestTiming.Outcome,
        buildMs: Double,
        startedAt: ContinuousClock.Instant
    ) -> VoiceRequestTiming {
        VoiceRequestTiming(
            index: trace.request,
            durationMs: VoiceTimingClock.milliseconds(since: startedAt),
            buildMs: buildMs,
            tokenMs: trace.tokenMs,
            transportMs: trace.transportMs,
            network: trace.network,
            server: trace.server,
            requestID: trace.requestID,
            statusCode: trace.statusCode,
            outcome: outcome
        )
    }

    /// 记下本轮耗时：挂到这一轮上供卡片显示，写系统日志，可见时存入耗时记录。
    ///
    /// - Parameters:
    ///   - id: 本轮标识。
    ///   - turnIndex: 会话中的第几句。
    ///   - speechFinalizeDuration: 松手到拿到最终识别文字的耗时。
    ///   - processingMs: 开始处理到本轮结束的耗时。
    ///   - requests: 本轮的全部请求。
    private func recordTiming(
        _ id: UUID,
        turnIndex: Int,
        speechFinalizeDuration: Duration?,
        processingMs: Double,
        requests: [VoiceRequestTiming]
    ) {
        guard let turn = turns.first(where: { $0.id == id }) else { return }
        let outcome: VoiceTurnTiming.Outcome = switch turn.outcome {
        case .ask: .ask
        case .failed: .failed
        case .reply, .accountRequired, .processing: .reply
        }
        let timing = VoiceTurnTiming(
            id: id,
            recordedAt: now(),
            sessionID: sessionID.uuidString,
            turnIndex: turnIndex,
            speechFinalizeMs: speechFinalizeDuration.map { VoiceTimingClock.milliseconds($0) },
            processingMs: processingMs,
            requests: requests,
            outcome: outcome
        )
        updateTurn(id) { $0.timing = timing }
        VoiceTimingLog.log(timing)
        timingStore?.append(timing)
    }

    /// 记下本轮的内容，供「开发 → AI 过程」翻看；没启用、或请求还没发出去时什么都不做。
    ///
    /// - Parameters:
    ///   - id: 本轮标识，与本轮耗时记录相同。
    ///   - source: 这句话的来源。
    ///   - firstRequest: 本轮第一次发出的请求。
    ///   - exchanges: 各步的响应与执行结果。
    private func recordTrace(
        _ id: UUID,
        source: VoiceInputSource,
        firstRequest: VoiceSessionTurnRequest?,
        exchanges: [VoiceTraceExchange]
    ) {
        guard let traceStore, let firstRequest, let turn = turns.first(where: { $0.id == id }) else { return }
        var resultText = turn.displayText
        if case let .failed(failure) = turn.outcome {
            resultText = failure.message(locale: locale)
        }
        traceStore.append(VoiceTurnTrace(
            id: id,
            userText: turn.userText,
            source: source,
            tier: turn.tier?.rawValue,
            firstRequest: firstRequest,
            exchanges: exchanges,
            resultText: resultText
        ))
    }

    private func appendTurn(_ turn: Turn) -> UUID {
        turns.append(turn)
        return turn.id
    }

    private func updateTurn(_ id: UUID, _ mutation: (inout Turn) -> Void) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        mutation(&turns[index])
    }

    /// 追加一条 assistant 事件，文字按服务端契约截到 `VoiceSessionLimits.maxAssistantTextLength` 以内。
    /// - Parameter text: 要写入会话记录的助手文字。
    private func appendAssistantEvent(_ text: String) {
        events.append(.assistant(text: String(text.prefix(VoiceSessionLimits.maxAssistantTextLength))))
    }

    /// 以追问结束本轮：问题追加为 assistant 事件，等待用户下一轮回答。
    ///
    /// - Parameters:
    ///   - id: 本轮标识。
    ///   - question: 要问用户的问题。
    ///   - options: 供用户点选的候选项。
    private func askUser(_ id: UUID, question: String, options: [VoiceAskOption]) {
        appendAssistantEvent(question)
        updateTurn(id) { $0.outcome = .ask(question: question, options: options) }
    }

    /// 本步全部写入成功且服务端允许时，在本地生成结果提示并结束本轮，省去一次请求。
    private func finishTurnLocally(_ id: UUID) {
        guard let turn = turns.first(where: { $0.id == id }) else { return }
        let summary = VoiceSessionSummary.text(for: turn.changes, locale: locale)
        appendAssistantEvent(summary)
        updateTurn(id) { $0.outcome = .reply(summary) }
    }

    /// 本轮无法完成：还没写入时把本轮移出会话记录，可以重说；已经写入时保留写入并按已执行的内容提示。
    private func finishTurn(_ id: UUID, failure: VoiceSessionFailure) {
        guard let turn = turns.first(where: { $0.id == id }) else { return }
        if turn.changes.isEmpty {
            if events.count > turn.eventStartIndex {
                events.removeSubrange(turn.eventStartIndex...)
            }
            updateTurn(id) {
                $0.outcome = .failed(failure)
                $0.isInContext = false
            }
        } else {
            updateTurn(id) { $0.isPartiallyCompleted = true }
            finishTurnLocally(id)
        }
    }

    /// 把接口错误映射为界面提示。
    private static func failure(for error: Error) -> VoiceSessionFailure {
        switch error as? VoiceSessionAPIError {
        case .notSignedIn: .signInRequired
        case .sessionExpired, .unauthorized: .sessionExpired
        case let .rateLimited(isDaily): .rateLimited(isDaily: isDaily)
        case .sessionTooLong: .sessionTooLong
        case .insufficientPoints: .insufficientPoints
        case .membershipRequired: .membershipRequired
        case .capacityExhausted: .capacityExhausted
        case .aiPaused: .aiPaused
        case .turnInvalid: .turnInvalid
        case .network: .network
        case .upgradeRequired: .upgradeRequired
        case .guestTrialExhausted: .guestTrialExhausted
        case .serviceUnavailable, .timeout, .invalidContract, nil: .serviceUnavailable
        }
    }
}

/// 随一句话发送的一张图片：压缩好的内容和它在本机的文件名。
struct VoiceImageUpload: Equatable {
    /// 压缩后的图片类型。
    static let mediaType = "image/jpeg"

    /// 本机文件名，记录里据此显示图片。
    let fileName: String

    /// 压缩好的 JPEG。
    let data: Data
}

/// 在本地生成一轮的结果提示，例如「已记 2 笔：午饭 ¥28.00、打车 ¥35.00」。
enum VoiceSessionSummary {
    /// 生成结果提示：先按执行顺序逐句说明周期记账和订阅的改动，再按新增、修改、删除分段说明收支流水，
    /// 最后逐句说明账户相关的改动。
    ///
    /// 周期记账和订阅放在最前面：当场记入的流水紧跟在后面，读起来是「已新建周期记账：房租…；已记 1 笔：房租…」。
    ///
    /// - Parameters:
    ///   - changes: 本轮的改动，按执行顺序排列。
    ///   - locale: 文案使用的语言环境。
    ///   - includesCategory: 每笔流水后面是否带上分类，例如「星巴克 ¥25.00（餐饮）」；没写备注、已经用分类称呼的不重复写。
    ///   - includesAccount: 每笔流水后面是否带上账户；两样都带时是「星巴克 ¥25.00（餐饮 · 微信）」。截图记账的通知用，聊天页都不带。
    /// - Returns: 本地化提示；没有改动时为「这句话我没能处理」一类的兜底文案。
    static func text(
        for changes: [VoiceChange],
        locale: Locale,
        includesCategory: Bool = false,
        includesAccount: Bool = false
    ) -> String {
        let entries = changes.compactMap(\.entryChange)
        func item(_ change: VoiceEntryChange) -> Item {
            var item = Item(change)
            // 首页行的副行就是分类名称，没写备注时为 nil：这时主行、这里的称呼已经是分类
            if includesCategory { item.categoryName = change.row?.subtitle }
            if includesAccount { item.accountName = change.accountName }
            return item
        }
        let recurringSentences = changes.compactMap { change -> String? in
            switch change {
            case let .recurring(recurringChange): recurringChange.summary
            case let .subscription(subscriptionChange): subscriptionChange.summary
            case .entry, .account: nil
            }
        }
        let accountSentences = changes.compactMap { change -> String? in
            guard case let .account(accountChange) = change else { return nil }
            return accountChange.summary
        }
        guard !recurringSentences.isEmpty || !accountSentences.isEmpty else {
            return text(forItems: entries.map(item), locale: locale)
        }
        let entryText = entries.isEmpty ? [] : [text(forItems: entries.map(item), locale: locale)]
        return (recurringSentences + entryText + accountSentences)
            .joined(separator: AccountLocalization.string("voice.summary.separator", locale: locale))
    }

    /// 结果提示里的一笔变更：只需要类型、称呼和金额，首次引导的演示也用它生成同样的提示。
    struct Item: Equatable {
        /// 变更类型。
        let kind: VoiceEntryChange.Kind

        /// 称呼这笔流水的文字，例如「午饭」。
        let label: String

        /// 不带正负号的本地化金额。
        let formattedAmount: String

        /// 跟在金额后面的分类名称，例如「餐饮」；为 nil 时不带。
        var categoryName: String? = nil

        /// 跟在金额后面的账户名称，例如「微信」；为 nil 时不带。
        var accountName: String? = nil
    }

    /// 按变更摘要生成结果提示。
    ///
    /// - Parameters:
    ///   - changes: 本轮的变更摘要，按执行顺序排列。
    ///   - locale: 文案使用的语言环境。
    /// - Returns: 本地化提示；没有变更时为兜底文案。
    static func text(forItems changes: [Item], locale: Locale) -> String {
        let listFormatter = ListFormatter()
        listFormatter.locale = locale
        func items(_ kind: VoiceEntryChange.Kind) -> [String] {
            changes.filter { $0.kind == kind }.map { change in
                let item = "\(change.label) \(change.formattedAmount)"
                let details = [change.categoryName, change.accountName].compactMap { $0 }.filter { !$0.isEmpty }
                guard !details.isEmpty else { return item }
                return String(
                    format: AccountLocalization.string("voice.summary.item_account", locale: locale),
                    locale: locale,
                    item,
                    details.joined(separator: " · ")
                )
            }
        }
        func list(_ items: [String]) -> String {
            listFormatter.string(from: items) ?? items.joined(separator: ", ")
        }
        var parts: [String] = []
        let created = items(.created)
        if !created.isEmpty {
            parts.append(String(
                format: AccountLocalization.string("voice.summary.created", locale: locale),
                locale: locale,
                created.count,
                list(created)
            ))
        }
        let updated = items(.updated)
        if !updated.isEmpty {
            parts.append(AccountLocalization.formatted("voice.summary.updated", value: list(updated), locale: locale))
        }
        let deleted = items(.deleted)
        if !deleted.isEmpty {
            parts.append(AccountLocalization.formatted("voice.summary.deleted", value: list(deleted), locale: locale))
        }
        guard !parts.isEmpty else { return AccountLocalization.string("voice.summary.none", locale: locale) }
        return parts.joined(separator: AccountLocalization.string("voice.summary.separator", locale: locale))
    }
}

extension VoiceSessionSummary.Item {
    /// 由一笔收支流水的改动生成摘要。
    fileprivate init(_ change: VoiceEntryChange) {
        self.init(kind: change.kind, label: change.label, formattedAmount: change.formattedAmount)
    }
}

extension VoiceToolCall {
    /// 是否只读账本：查询流水、汇总，或查询周期记账、订阅。
    fileprivate var isQuery: Bool {
        switch self {
        case .searchTransactions, .summarizeTransactions, .searchRecurringRules, .searchSubscriptions: true
        default: false
        }
    }
}

extension VoiceSessionTurnResponse {
    /// 耗时记录中这次请求的结果。
    fileprivate var timingOutcome: VoiceRequestTiming.Outcome {
        switch self {
        case .toolCalls: .toolCalls
        case .ask: .ask
        case .reply, .accountRequired: .reply
        }
    }
}
