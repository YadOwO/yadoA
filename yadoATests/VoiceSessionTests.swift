import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 用假接口驱动语音记账会话循环：本地结束本轮、追问、失败处理、撤销与闲置结束。
@Suite("语音记账会话", .serialized)
@MainActor
struct VoiceSessionTests {
    @Test("canFinishLocally 且全部成功时只请求一次，在本地生成结果并追加为 assistant 事件")
    func finishesLocallyWithSingleRequest() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.toolCalls([fixture.createCall("c1", amount: "28", note: "午饭")], canFinishLocally: true))]
        _ = HomeRecentEntryHighlight.shared.consume()
        // 用户正看着首页时语音记账才登记首页提示
        HomeRecentEntryHighlight.shared.homeDidAppear()
        defer { HomeRecentEntryHighlight.shared.homeDidDisappear() }

        await fixture.session.send("  午饭 28  ")

        #expect(fixture.api.requests.count == 1)
        let request = try #require(fixture.api.requests.first)
        #expect(request.locale == "zh-Hans")
        #expect(request.events == [.user(text: "午饭 28", selectedOptionId: nil)])
        #expect(request.accounts.map(\.isActive) == [true, true, false])
        #expect(request.accounts.map(\.id).dropFirst().first == Account.unlinkedID.uuidString)
        #expect(request.defaultAccountId == nil)

        let turn = try #require(fixture.session.latestTurn)
        guard case let .reply(text) = turn.outcome else {
            Issue.record("应在本地结束本轮")
            return
        }
        #expect(text.contains("午饭"))
        #expect(turn.changes.count == 1)
        #expect(fixture.session.events.count == 4)
        #expect(fixture.session.events.last == .assistant(text: text))
        #expect(!fixture.session.isProcessing)
        #expect(try fixture.balance() == 72)
        #expect(HomeRecentEntryHighlight.shared.consume().count == 1)
    }

    @Test("不能本地结束时带结果继续请求，直到追问")
    func continuesUntilAsk() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.toolCalls([fixture.createCall("c1", amount: "28")], canFinishLocally: false)),
            .success(.ask(question: "打车花了多少钱？", options: [])),
        ]

        await fixture.session.send("午饭 28，还打了车")

        #expect(fixture.api.requests.count == 2)
        let second = try #require(fixture.api.requests.last)
        guard case .toolResult? = second.events.last else {
            Issue.record("第二次请求应以执行结果结尾")
            return
        }
        #expect(fixture.session.latestTurn?.outcome == .ask(question: "打车花了多少钱？", options: []))
        #expect(fixture.session.latestTurn?.offersManualEntry == true)
        #expect(fixture.session.events.last == .assistant(text: "打车花了多少钱？"))
    }

    @Test("随调用下发的追问：全部成功时只请求一次，直接显示追问")
    func followUpAskEndsTurnWithoutRequest() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.toolCalls(
            [fixture.createCall("c1", amount: "28", note: "午饭")],
            canFinishLocally: false,
            followUpAsk: VoiceFollowUpAsk(question: "打车花了多少钱？")
        ))]

        await fixture.session.send("午饭 28，打车")

        #expect(fixture.api.requests.count == 1)
        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.outcome == .ask(question: "打车花了多少钱？", options: []))
        #expect(turn.changes.count == 1)
        #expect(fixture.session.events.count == 4)
        #expect(fixture.session.events.last == .assistant(text: "打车花了多少钱？"))
        #expect(try fixture.balance() == 72)
        #expect(!fixture.session.isProcessing)
    }

    @Test("随调用下发追问但有调用失败时忽略追问，带结果继续请求")
    func followUpAskIgnoredOnFailure() async throws {
        let fixture = try Fixture()
        let inactiveCall = VoiceToolCall.createTransaction(id: "c1", input: VoiceCreateTransactionInput(
            type: .expense, amount: "28", accountId: fixture.inactiveAccountID.uuidString, categoryId: "dining",
            date: "2026-10-20", note: nil, inferredFields: []
        ))
        fixture.api.responses = [
            .success(.toolCalls(
                [inactiveCall],
                canFinishLocally: false,
                followUpAsk: VoiceFollowUpAsk(question: "打车花了多少钱？")
            )),
            .success(.reply(text: "这个账户已停用")),
        ]

        await fixture.session.send("午饭 28 用旧卡，打车")

        #expect(fixture.api.requests.count == 2)
        #expect(fixture.session.latestTurn?.outcome == .reply("这个账户已停用"))
    }

    @Test("工具执行失败时即使允许本地结束也要继续请求，让模型告知用户")
    func toolFailureRequiresFollowUp() async throws {
        let fixture = try Fixture()
        let inactiveCall = VoiceToolCall.createTransaction(id: "c1", input: VoiceCreateTransactionInput(
            type: .expense, amount: "28", accountId: fixture.inactiveAccountID.uuidString, categoryId: "dining",
            date: "2026-10-20", note: nil, inferredFields: []
        ))
        fixture.api.responses = [
            .success(.toolCalls([inactiveCall], canFinishLocally: true)),
            .success(.reply(text: "这个账户已停用")),
        ]

        await fixture.session.send("午饭 28 用旧卡")

        #expect(fixture.api.requests.count == 2)
        #expect(fixture.session.latestTurn?.outcome == .reply("这个账户已停用"))
        #expect(fixture.session.latestTurn?.changes.isEmpty == true)
    }

    @Test("还没写入就失败时移出本轮事件，可以重说")
    func failureBeforeWriteDropsTurnEvents() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.failure(.rateLimited(isDaily: true))]

        await fixture.session.send("午饭 28")

        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.outcome == .failed(.rateLimited(isDaily: true)))
        #expect(!turn.isInContext)
        #expect(fixture.session.events.isEmpty)
        #expect(fixture.session.undoableTurn == nil)
    }

    @Test("全站总量用完时本轮失败，提示稍后再试")
    func capacityExhaustedFailsTurn() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.failure(.capacityExhausted)]

        await fixture.session.send("午饭 28")

        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.outcome == .failed(.capacityExhausted))
        #expect(!turn.isInContext)
        #expect(fixture.session.events.isEmpty)
    }

    @Test("AI 暂停时本轮失败，提示 AI 正在升级中，这句话不留在上下文里，不改动数据")
    func aiPausedFailsTurn() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.failure(.aiPaused)]

        await fixture.session.send("午饭 28")

        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.outcome == .failed(.aiPaused))
        #expect(turn.failure?.message(locale: Locale(identifier: "zh-Hans")) == "AI 正在升级中，请稍后再试。")
        #expect(turn.failure?.message(locale: Locale(identifier: "en")) == "AI is being upgraded. Please try again later.")
        #expect(!turn.isInContext)
        #expect(fixture.session.events.isEmpty)
        #expect(try fixture.balance() == 100)
    }

    @Test("未登录的免费试用已用完时本轮失败，提示登录，这句话不留在上下文里")
    func guestTrialExhaustedFailsTurn() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.failure(.guestTrialExhausted)]

        await fixture.session.send("午饭 28")

        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.outcome == .failed(.guestTrialExhausted))
        #expect(turn.failure?.requiresSignIn == true)
        #expect(!turn.isInContext)
        #expect(fixture.session.events.isEmpty)
    }

    @Test("计费轮次 ID：同一句的续步沿用，回答追问时换新的")
    func reusesBillingTurnIDWithinSentence() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.toolCalls([fixture.createCall("c1", amount: "28")], canFinishLocally: false)),
            .success(.ask(question: "打车花了多少钱？", options: [])),
            .success(.toolCalls([fixture.createCall("c2", amount: "25")], canFinishLocally: true)),
        ]

        await fixture.session.send("午饭 28，还打了车")
        await fixture.session.send("25")

        let turnIDs = fixture.api.turnIDs
        #expect(turnIDs.count == 3)
        #expect(turnIDs[0] == turnIDs[1])
        #expect(turnIDs[2] != turnIDs[0])
    }

    @Test("模型档位：每句开始时取一次，同一句的续步沿用，下一句才用新选的档位")
    func capturesModelTierPerSentence() async throws {
        let fixture = try Fixture()
        fixture.tierChoice.tiers[.quickVoice] = .precise
        fixture.api.responses = [
            .success(.toolCalls([fixture.createCall("c1", amount: "28")], canFinishLocally: false)),
            .success(.ask(question: "打车花了多少钱？", options: [])),
            .success(.toolCalls([fixture.createCall("c2", amount: "25")], canFinishLocally: true)),
        ]

        await fixture.session.send("午饭 28，还打了车")
        fixture.tierChoice.tiers[.quickVoice] = .standard
        await fixture.session.send("25")

        #expect(fixture.api.tiers == [.precise, .precise, .standard])
    }

    @Test("模型档位按这句话的入口取：聊天页发出的用 AI 对话的档位，同一个对话段里前后两句可以不同")
    func picksModelTierByScope() async throws {
        let fixture = try Fixture()
        fixture.tierChoice.tiers = [.quickVoice: .standard, .chat: .precise]
        fixture.api.responses = [
            .success(.reply(text: "这个月花了 128 元")),
            .success(.reply(text: "上个月花了 96 元")),
        ]

        await fixture.session.send("这个月花了多少", scope: .chat)
        await fixture.session.send("上个月呢", scope: .quickVoice)

        #expect(fixture.api.tiers == [.precise, .standard])
    }

    @Test("点数不足时不改动数据，移出本轮事件，可以手动记账或重说")
    func insufficientPointsDropsTurn() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.failure(.insufficientPoints)]

        await fixture.session.send("午饭 28")

        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.outcome == .failed(.insufficientPoints))
        #expect(turn.offersManualEntry)
        #expect(!turn.isInContext)
        #expect(fixture.session.events.isEmpty)
        #expect(try fixture.balance() == 100)
    }

    @Test("会员专属的模型被服务端拒绝：不改动数据，提示已换回别的模型；这一轮记着用的是哪个档位")
    func membershipRequiredDropsTurn() async throws {
        let fixture = try Fixture()
        fixture.tierChoice.tiers = [.chat: .deepseek]
        fixture.api.responses = [.failure(.membershipRequired)]

        await fixture.session.send("午饭 28", scope: .chat)

        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.tier == .deepseek)
        #expect(turn.outcome == .failed(.membershipRequired))
        #expect(turn.failure?.requiresSignIn == false)
        #expect(
            turn.failure?.message(locale: Locale(identifier: "zh-Hans"))
                == "这个账号还不是会员，用不了 DeepSeek，已换回别的模型，没有扣点。请再试一次。"
        )
        #expect(turn.offersManualEntry)
        #expect(!turn.isInContext)
        #expect(fixture.session.events.isEmpty)
        #expect(try fixture.balance() == 100)
    }

    @Test("App 版本过低时本轮失败为需要更新，不改动数据，移出本轮事件")
    func upgradeRequiredFailsTurnWithoutWriting() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.failure(.upgradeRequired)]

        await fixture.session.send("午饭 28")

        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.outcome == .failed(.upgradeRequired))
        #expect(turn.failure?.message(locale: Locale(identifier: "zh-Hans")) == "需要更新 App 后才能使用")
        #expect(!turn.isInContext)
        #expect(fixture.session.events.isEmpty)
        #expect(try fixture.balance() == 100)
    }

    @Test("已经写入后请求失败时保留写入，按已执行内容提示结果")
    func failureAfterWriteKeepsChanges() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.toolCalls([fixture.createCall("c1", amount: "28", note: "午饭")], canFinishLocally: false)),
            .failure(.timeout),
        ]

        await fixture.session.send("午饭 28")

        let turn = try #require(fixture.session.latestTurn)
        guard case let .reply(text) = turn.outcome else {
            Issue.record("应按已执行内容提示")
            return
        }
        #expect(text.contains("午饭"))
        #expect(try fixture.balance() == 72)
        #expect(fixture.session.events.last == .assistant(text: text))
        #expect(fixture.session.undoableTurn?.id == turn.id)
    }

    @Test("撤销一轮回滚全部写入，并把本轮事件移出会话记录")
    func undoRevertsTurn() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.toolCalls([
            fixture.createCall("c1", amount: "28"),
            fixture.createCall("c2", amount: "35"),
        ], canFinishLocally: true))]
        await fixture.session.send("午饭 28，打车 35")
        #expect(try fixture.balance() == 37)

        fixture.session.undoLatestTurn()

        #expect(try fixture.balance() == 100)
        #expect(try ModelContext(fixture.container).fetchCount(FetchDescriptor<AccountTransaction>()) == 0)
        #expect(fixture.session.events.isEmpty)
        #expect(fixture.session.latestTurn?.isUndone == true)
        #expect(fixture.session.undoableTurn == nil)
        #expect(fixture.session.activeChanges.isEmpty)
        #expect(!fixture.session.hasUndoFailure)
    }

    // MARK: - 评分弹窗计数

    @Test("评分计数：顺利记上几笔就算几笔，每轮结束时回调")
    func countsSuccessfulEntriesForReviewPrompt() async throws {
        let fixture = try Fixture()
        let store = try Self.reviewPromptStore()
        fixture.session.onTurnFinished = { turn in
            store.recordSuccessfulEntries(turn.successfulCreatedEntryCount)
        }
        fixture.api.responses = [.success(.toolCalls([
            fixture.createCall("c1", amount: "28", note: "午饭"),
            fixture.createCall("c2", amount: "15", note: "咖啡"),
        ], canFinishLocally: true))]

        await fixture.session.send("午饭 28，咖啡 15")

        #expect(fixture.session.latestTurn?.successfulCreatedEntryCount == 2)
        #expect(store.policy.recordedDayCount == 1)
    }

    @Test("评分计数：没写入就失败、追问、已写入后失败都不算")
    func skipsUnsuccessfulTurnsForReviewPrompt() async throws {
        let store = try Self.reviewPromptStore()

        let failed = try Fixture()
        failed.session.onTurnFinished = { store.recordSuccessfulEntries($0.successfulCreatedEntryCount) }
        failed.api.responses = [.failure(.rateLimited(isDaily: true))]
        await failed.session.send("午饭 28")
        #expect(failed.session.latestTurn?.successfulCreatedEntryCount == 0)

        let asked = try Fixture()
        asked.session.onTurnFinished = { store.recordSuccessfulEntries($0.successfulCreatedEntryCount) }
        asked.api.responses = [
            .success(.toolCalls([asked.createCall("c1", amount: "28")], canFinishLocally: false)),
            .success(.ask(question: "打车花了多少钱？", options: [])),
        ]
        await asked.session.send("午饭 28，还打了车")
        #expect(asked.session.latestTurn?.changes.count == 1)
        #expect(asked.session.latestTurn?.successfulCreatedEntryCount == 0)

        let interrupted = try Fixture()
        interrupted.session.onTurnFinished = { store.recordSuccessfulEntries($0.successfulCreatedEntryCount) }
        interrupted.api.responses = [
            .success(.toolCalls([interrupted.createCall("c1", amount: "28")], canFinishLocally: false)),
            .failure(.timeout),
        ]
        await interrupted.session.send("午饭 28")
        #expect(interrupted.session.latestTurn?.isPartiallyCompleted == true)
        #expect(interrupted.session.latestTurn?.successfulCreatedEntryCount == 0)

        #expect(store.policy.recordedDayCount == 0)
    }

    @Test("评分计数：撤销后的一轮不算")
    func undoneTurnHasNoSuccessfulEntries() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.toolCalls([fixture.createCall("c1", amount: "28")], canFinishLocally: true))]
        await fixture.session.send("午饭 28")
        #expect(fixture.session.latestTurn?.successfulCreatedEntryCount == 1)

        fixture.session.undoLatestTurn()

        #expect(fixture.session.latestTurn?.successfulCreatedEntryCount == 0)
    }

    /// 用独立存储创建一个启用的评分状态，不碰 App 共用的计数。
    private static func reviewPromptStore() throws -> ReviewPromptStore {
        let suiteName = "VoiceSessionTests.reviewPrompt.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return ReviewPromptStore(defaults: defaults, isEnabled: true)
    }

    @Test("引导新建账户的一轮：要新建账户、不提供手动记账，不进入上下文，再说一次同样的请求")
    func keepsAccountRequiredTurnOutOfContext() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.accountRequired(text: "还没有可用的账户")),
            .success(.accountRequired(text: "还没有可用的账户")),
        ]

        await fixture.session.send("打车 30")

        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.requiresAccount)
        #expect(!turn.offersManualEntry)
        #expect(turn.resultText(locale: fixture.session.locale) == "还没有可用的账户")
        #expect(fixture.session.events.isEmpty)

        await fixture.session.send("打车 30")

        // 模型看不到上一次的引导，不会照抄成没有按钮的普通回复
        #expect(fixture.api.requests.last?.events == [.user(text: "打车 30", selectedOptionId: nil)])
        #expect(fixture.session.latestTurn?.requiresAccount == true)
        #expect(fixture.session.turns.count == 2)
    }

    @Test("这一轮已经有写入时才要新建账户：保留写入和上下文，仍然可以撤销")
    func keepsWrittenTurnWhenAccountRequired() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.toolCalls([fixture.createCall("c1", amount: "28", note: "午饭")], canFinishLocally: false)),
            .success(.accountRequired(text: "还没有可用的账户")),
        ]

        await fixture.session.send("午饭 28")

        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.requiresAccount)
        #expect(turn.isInContext)
        #expect(turn.changes.count == 1)
        #expect(fixture.session.events.last == .assistant(text: "还没有可用的账户"))
        #expect(fixture.session.undoableTurn?.id == turn.id)
    }

    @Test("回复后闲置 10 秒只收起卡片，上下文保留；闲置 30 分钟才结束对话段")
    func hidesCardThenEndsWhenIdle() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.reply(text: "我只能帮你记账"))]
        await fixture.session.send("你好")
        #expect(fixture.session.isActive)
        #expect(!fixture.session.isCardAwaitingUser)
        #expect(fixture.session.currentCardIdleTimeout(isVoiceOverRunning: false) == VoiceSession.cardIdleTimeout)

        fixture.clock.date = fixture.clock.date.addingTimeInterval(VoiceSession.cardIdleTimeout - 1)
        fixture.session.hideCardIfIdle()
        #expect(fixture.session.isActive)

        fixture.clock.date = fixture.clock.date.addingTimeInterval(1)
        fixture.session.hideCardIfIdle()
        fixture.session.endIfIdle()
        #expect(!fixture.session.isActive)
        #expect(!fixture.session.events.isEmpty)
        #expect(fixture.session.turns.count == 1)

        fixture.clock.date = fixture.clock.date.addingTimeInterval(VoiceSession.contextIdleTimeout)
        fixture.session.endIfIdle()
        #expect(fixture.session.events.isEmpty)
        #expect(fixture.session.turns.isEmpty)
    }

    @Test("追问还没回答时卡片按 2 分钟收起")
    func keepsCardLongerWhileAsking() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.ask(question: "打车花了多少钱？", options: []))]
        await fixture.session.send("打车")
        #expect(fixture.session.isCardAwaitingUser)
        #expect(
            fixture.session.currentCardIdleTimeout(isVoiceOverRunning: false) == VoiceSession.cardExtendedIdleTimeout
        )

        fixture.clock.date = fixture.clock.date.addingTimeInterval(VoiceSession.cardIdleTimeout)
        fixture.session.hideCardIfIdle()
        #expect(fixture.session.isActive)

        fixture.clock.date = fixture.clock.date.addingTimeInterval(
            VoiceSession.cardExtendedIdleTimeout - VoiceSession.cardIdleTimeout
        )
        fixture.session.hideCardIfIdle()
        #expect(!fixture.session.isActive)
    }

    @Test("没能完成的一轮要用户处理，卡片按 2 分钟收起")
    func keepsCardLongerAfterFailure() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.failure(.insufficientPoints)]
        await fixture.session.send("午饭 28")
        #expect(fixture.session.isCardAwaitingUser)

        fixture.clock.date = fixture.clock.date.addingTimeInterval(VoiceSession.cardIdleTimeout)
        fixture.session.hideCardIfIdle()
        #expect(fixture.session.isActive)
    }

    @Test("账户待确认不延长卡片，仍按 10 秒收起")
    func inferredAccountUsesShortCardTimeout() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.toolCalls([
            fixture.createCall("c1", amount: "28", inferredFields: [.account]),
        ], canFinishLocally: true))]
        await fixture.session.send("午饭 28")
        #expect(fixture.session.latestTurn?.changes.first?.entryChange?.inferredFields == [.account])
        #expect(!fixture.session.isCardAwaitingUser)

        fixture.clock.date = fixture.clock.date.addingTimeInterval(VoiceSession.cardIdleTimeout)
        fixture.session.hideCardIfIdle()
        #expect(!fixture.session.isActive)
    }

    @Test("记好一笔、只有账户待确认时算顺利完成，轻提示写明记了哪笔，收起卡片后对话段还在")
    func quietlyCompletedEntryHidesCard() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.toolCalls([
            fixture.createCall("c1", amount: "28", note: "午饭", inferredFields: [.account]),
        ], canFinishLocally: true))]
        await fixture.session.send("午饭 28")

        let turn = try #require(fixture.session.quietlyCompletedCardTurn)
        let message = turn.completionToastText(locale: fixture.session.locale, includesTiming: false)
        #expect(message.contains("午饭"))
        #expect(message.contains("28"))
        let timed = turn.completionToastText(locale: fixture.session.locale, includesTiming: true)
        #expect(timed.hasPrefix(message + " · "))

        fixture.session.hideFinishedCardTurns()
        #expect(!fixture.session.isActive)
        #expect(fixture.session.turns.count == 1)
        #expect(fixture.session.undoableTurn?.id == turn.id)
    }

    @Test("一句话记了几笔，轻提示只写笔数")
    func quietlyCompletedMultipleEntries() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.toolCalls([
            fixture.createCall("c1", amount: "28", note: "午饭"),
            fixture.createCall("c2", amount: "15", note: "咖啡"),
        ], canFinishLocally: true))]
        await fixture.session.send("午饭 28，咖啡 15")

        let turn = try #require(fixture.session.quietlyCompletedCardTurn)
        let message = turn.completionToastText(locale: fixture.session.locale, includesTiming: false)
        #expect(message.contains("2"))
        #expect(!message.contains("午饭"))
    }

    @Test("翻开着小账本时一句话记了几笔，轻提示写明记到了哪本和笔数")
    func quietlyCompletedMultipleEntriesMentionLedger() async throws {
        let fixture = try Fixture()
        let ledgerID = try LocalSmallLedgerRepository(container: fixture.container)
            .create(name: "日本旅行", countsInMonth: false)
        fixture.api.responses = [.success(.toolCalls([
            fixture.createCall("c1", amount: "28", note: "午饭"),
            fixture.createCall("c2", amount: "15", note: "咖啡"),
        ], canFinishLocally: true))]
        await fixture.session.send(
            "午饭 28，咖啡 15",
            ledger: VoiceLedgerTarget(id: ledgerID, name: "日本旅行", isMentioned: true)
        )

        let turn = try #require(fixture.session.quietlyCompletedCardTurn)
        let message = turn.completionToastText(locale: fixture.session.locale, includesTiming: false)
        #expect(message.contains("日本旅行"))
        #expect(message.contains("2"))
        #expect(!message.contains("午饭"))
    }

    @Test("金额、收支类型或分类待确认时不算顺利完成，卡片留着")
    func inferredFieldsKeepCard() async throws {
        for field in [VoiceInferredField.amount, .type, .category] {
            let fixture = try Fixture()
            fixture.api.responses = [.success(.toolCalls([
                fixture.createCall("c1", amount: "28", inferredFields: [.account, field]),
            ], canFinishLocally: true))]
            await fixture.session.send("午饭 28")
            #expect(fixture.session.quietlyCompletedCardTurn == nil, "\(field)")
        }
    }

    @Test("有一笔没记上时不算顺利完成")
    func partialToolFailureKeepsCard() async throws {
        let fixture = try Fixture()
        let failingCall = VoiceToolCall.createTransaction(id: "c2", input: VoiceCreateTransactionInput(
            type: .expense, amount: "15", accountId: "not-a-uuid", categoryId: "dining",
            date: "2026-10-20", note: nil, inferredFields: []
        ))
        fixture.api.responses = [
            .success(.toolCalls([fixture.createCall("c1", amount: "28"), failingCall], canFinishLocally: true)),
            .success(.reply(text: "咖啡那笔没记上")),
        ]

        await fixture.session.send("午饭 28，咖啡 15")

        #expect(fixture.session.latestTurn?.changes.count == 1)
        #expect(fixture.session.quietlyCompletedCardTurn == nil)
    }

    @Test("免费版新建周期记账被上限拦下：结果回传 membership_required，本轮标出要开通会员，卡片按 2 分钟收起")
    func membershipRequiredMarksTurn() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.toolCalls(
                [fixture.recurringCall("r1"), fixture.recurringCall("r2"), fixture.recurringCall("r3")],
                canFinishLocally: true
            )),
        ]
        await fixture.session.send("房租、物业、停车费每月都记上")
        #expect(fixture.session.latestTurn?.requiresMembership == false)

        // 会话进行中变成免费版：执行器每次新建时现读会员状态
        fixture.membership.isMember = false
        let reply = "免费版最多 3 条周期记账，开通芽豆账本会员后不限。"
        fixture.api.responses = [
            .success(.toolCalls([fixture.recurringCall("r4")], canFinishLocally: true)),
            .success(.reply(text: reply)),
        ]
        await fixture.session.send("网费每月 100 也记上")

        let request = try #require(fixture.api.requests.last)
        guard case let .toolResult(result)? = request.events.last else {
            Issue.record("第二次请求应以执行结果结尾")
            return
        }
        #expect(result.output == .failure(.membershipRequired))
        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.outcome == .reply(reply))
        #expect(turn.requiresMembership)
        #expect(turn.changes.isEmpty)
        #expect(fixture.session.quietlyCompletedCardTurn == nil)
        #expect(fixture.session.isCardAwaitingUser)
        #expect(try ModelContext(fixture.container).fetchCount(FetchDescriptor<RecurringRule>()) == 3)
    }

    @Test("已写入后请求失败时不算顺利完成")
    func failureAfterWriteKeepsCard() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.toolCalls([fixture.createCall("c1", amount: "28", note: "午饭")], canFinishLocally: false)),
            .failure(.timeout),
        ]

        await fixture.session.send("午饭 28")

        #expect(fixture.session.latestTurn?.changes.count == 1)
        #expect(fixture.session.quietlyCompletedCardTurn == nil)
    }

    @Test("追问、没有改动的回复、查询结果都不算顺利完成")
    func nonBookkeepingTurnsKeepCard() async throws {
        let asking = try Fixture()
        asking.api.responses = [.success(.ask(question: "打车花了多少钱？", options: []))]
        await asking.session.send("打车")
        #expect(asking.session.quietlyCompletedCardTurn == nil)

        let chatting = try Fixture()
        chatting.api.responses = [.success(.reply(text: "我只能帮你记账"))]
        await chatting.session.send("你好")
        #expect(chatting.session.quietlyCompletedCardTurn == nil)

        let querying = try Fixture()
        querying.api.responses = [
            .success(.toolCalls([querying.summarizeCall("s1")], canFinishLocally: false)),
            .success(.reply(text: "这个月花了 ¥0")),
        ]
        await querying.session.send("这个月花了多少")
        #expect(querying.session.quietlyCompletedCardTurn == nil)
    }

    @Test("开着读屏时卡片按 2 分钟收起")
    func keepsCardLongerWithVoiceOver() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.reply(text: "我只能帮你记账"))]
        await fixture.session.send("你好")
        #expect(
            fixture.session.currentCardIdleTimeout(isVoiceOverRunning: true) == VoiceSession.cardExtendedIdleTimeout
        )

        fixture.clock.date = fixture.clock.date.addingTimeInterval(VoiceSession.cardIdleTimeout)
        fixture.session.hideCardIfIdle(isVoiceOverRunning: true)
        #expect(fixture.session.isActive)

        fixture.session.hideCardIfIdle(isVoiceOverRunning: false)
        #expect(!fixture.session.isActive)
    }

    @Test("关闭卡片后接着说，卡片只显示新的一轮，模型仍能看到之前的内容")
    func closingCardKeepsContext() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.reply(text: "第一句")),
            .success(.reply(text: "第二句")),
        ]
        await fixture.session.send("一")
        fixture.session.closeCard()
        #expect(!fixture.session.isActive)

        await fixture.session.send("二")

        #expect(fixture.session.cardTurns.map(\.userText) == ["二"])
        #expect(fixture.session.turns.count == 2)
        let lastRequest = try #require(fixture.api.requests.last)
        #expect(lastRequest.events.contains(.user(text: "一", selectedOptionId: nil)))
    }

    @Test("事件数达到上限后自动开新段，不提示对话太长")
    func rollsOverToNewSegment() async throws {
        let fixture = try Fixture()
        fixture.api.responses = Array(
            repeating: .success(.reply(text: "好")),
            count: VoiceSessionLimits.segmentEventLimit / 2 + 1
        )
        for index in 0..<(VoiceSessionLimits.segmentEventLimit / 2) {
            await fixture.session.send("第 \(index) 句")
        }
        #expect(fixture.session.events.count == VoiceSessionLimits.segmentEventLimit)

        await fixture.session.send("新的一句")

        #expect(fixture.session.turns.map(\.userText) == ["新的一句"])
        #expect(fixture.session.latestTurn?.outcome == .reply("好"))
        #expect(fixture.api.requests.last?.events.count == 1)
    }

    @Test("等待回答追问时不开新段，回答能接上追问")
    func keepsSegmentWhileAwaitingAnswer() async throws {
        let fixture = try Fixture()
        let replyCount = VoiceSessionLimits.segmentEventLimit / 2 - 1
        fixture.api.responses = Array(repeating: .success(.reply(text: "好")), count: replyCount) + [
            .success(.ask(question: "多少钱？", options: [])),
            .success(.reply(text: "记好了")),
        ]
        for index in 0..<replyCount {
            await fixture.session.send("第 \(index) 句")
        }
        await fixture.session.send("打车")
        #expect(fixture.session.events.count == VoiceSessionLimits.segmentEventLimit)

        await fixture.session.send("35")

        #expect(fixture.session.turns.count == replyCount + 2)
        #expect(fixture.api.requests.last?.events.count == VoiceSessionLimits.segmentEventLimit + 1)
    }

    @Test("图片随这一轮发送，结束后从事件里去掉")
    func removesImagesAfterTurn() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.reply(text: "没有找到可以记账的内容")),
            .success(.reply(text: "好")),
        ]
        let image = VoiceImageUpload(fileName: "a.jpg", data: Data([1, 2, 3]))

        await fixture.session.send("", images: [image])

        #expect(fixture.session.latestTurn?.userText == "")
        #expect(fixture.session.latestTurn?.imageFileNames == ["a.jpg"])
        let firstRequest = try #require(fixture.api.requests.first)
        let expected = VoiceSessionImage(data: Data([1, 2, 3]).base64EncodedString(), mediaType: "image/jpeg")
        guard case let .userWithImages(text, images, screenshot) = firstRequest.events.first else {
            Issue.record("第一条事件应该带图片")
            return
        }
        #expect(!text.isEmpty)
        #expect(images == [expected])
        #expect(screenshot == nil)

        await fixture.session.send("好的")

        let lastRequest = try #require(fixture.api.requests.last)
        #expect(!lastRequest.events.contains { event in
            if case .userWithImages = event { return true }
            return false
        })
    }

    @Test("截图记账：默认说明随图发出，但不算用户说的话")
    func sendsScreenshotRequest() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.reply(text: "没有找到付款记录"))]

        await fixture.session.send(
            "默认说明",
            images: [VoiceImageUpload(fileName: "screenshot-a.jpg", data: Data([1]))],
            source: .screenshot,
            screenshot: VoiceScreenshotRequest()
        )

        #expect(fixture.session.latestTurn?.userText == "")
        let request = try #require(fixture.api.requests.first)
        guard case let .userWithImages(text, _, screenshot) = request.events.first else {
            Issue.record("第一条事件应该带图片")
            return
        }
        #expect(text == "默认说明")
        #expect(screenshot != nil)
        #expect(request.source == .screenshot)
    }

    @Test("以追问结束时保留图片，回答之后才去掉")
    func keepsImagesWhileAwaitingAnswer() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.ask(question: "第二笔多少钱？", options: [])),
            .success(.reply(text: "记好了")),
        ]
        let image = VoiceImageUpload(fileName: "a.jpg", data: Data([1]))

        await fixture.session.send("记一下", images: [image])
        await fixture.session.send("35")

        let answerRequest = try #require(fixture.api.requests.last)
        #expect(answerRequest.events.contains { event in
            if case .userWithImages = event { return true }
            return false
        })
        #expect(!fixture.session.events.contains { event in
            if case .userWithImages = event { return true }
            return false
        })
    }

    @Test("每轮结束和撤销都写入对话记录，结束对话段后记录还在")
    func savesTurnsToHistory() async throws {
        let fixture = try Fixture()
        let history = AIChatHistoryStore(
            container: fixture.container,
            images: AIChatImageStore(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
        )
        let session = VoiceSession(
            container: fixture.container,
            api: fixture.api,
            locale: Locale(identifier: "zh-Hans"),
            timingStore: fixture.timingStore,
            history: history,
            now: { fixture.clock.date }
        )
        fixture.api.responses = [.success(.toolCalls(
            [fixture.createCall("c1", amount: "28", note: "午饭")], canFinishLocally: true
        ))]

        await session.send("午饭 28")

        history.loadLatest()
        let saved = try #require(history.turns.first)
        #expect(saved.userText == "午饭 28")
        #expect(saved.changes.count == 1)
        #expect(!saved.isUndone)

        session.undoLatestTurn()
        history.loadLatest()
        #expect(history.turns.first?.isUndone == true)

        session.end()
        history.loadLatest()
        #expect(history.turns.count == 1)
        #expect(session.turns.isEmpty)
    }

    @Test("空白输入不发送")
    func ignoresBlankInput() async throws {
        let fixture = try Fixture()
        await fixture.session.send("   ")
        #expect(fixture.api.requests.isEmpty)
        #expect(!fixture.session.isActive)
    }

    @Test("本地结果提示按新增、修改、删除分段")
    func summaryText() {
        let locale = Locale(identifier: "zh-Hans")
        func change(_ kind: VoiceEntryChange.Kind, _ label: String) -> VoiceChange {
            .entry(VoiceEntryChange(
                kind: kind, transactionID: UUID(), transactionDay: 20261020, row: nil, accountName: nil, label: label,
                formattedAmount: "¥1.00", inferredFields: [], inverse: .delete(UUID()), highlight: nil
            ))
        }
        let text = VoiceSessionSummary.text(
            for: [change(.created, "午饭"), change(.created, "打车"), change(.deleted, "奶茶")],
            locale: locale
        )
        #expect(text.contains("2"))
        #expect(text.contains("午饭"))
        #expect(text.contains("打车"))
        #expect(text.contains("奶茶"))
        #expect(VoiceSessionSummary.text(for: [], locale: locale).isEmpty == false)
    }

    @Test("AI 过程：每一步留下工具、参数、结果和回复，标识与耗时记录相同")
    func recordsTurnTrace() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.toolCalls([fixture.summarizeCall("c1")], canFinishLocally: false)),
            .success(.toolCalls([fixture.createCall("c2", amount: "28", note: "午饭")], canFinishLocally: true)),
        ]

        await fixture.session.send("看看这个月花了多少，再记午饭 28", source: .voice)

        let trace = try #require(fixture.traceStore.records.first)
        #expect(fixture.traceStore.records.count == 1)
        #expect(trace.id == fixture.timingStore.records.first?.id)
        #expect(trace.userText == "看看这个月花了多少，再记午饭 28")
        #expect(trace.source == .voice)
        #expect(trace.request.contains("午饭 28"))
        #expect(trace.resultText == fixture.session.latestTurn?.displayText)

        let requestIndexes: [Int] = trace.steps.map(\.requestIndex)
        #expect(requestIndexes == [1, 2])
        let query = try #require(trace.steps.first)
        let queryCall = try #require(query.calls.first)
        #expect(queryCall.toolName == "summarize_transactions")
        #expect(queryCall.input.contains("2026-10-31"))
        #expect(queryCall.output?.contains("expenseTotal") == true)
        #expect(!query.endsOnPhone)
        let write = try #require(trace.steps.last)
        #expect(write.calls.first?.isSuccess == true)
        #expect(write.endsOnPhone)
    }

    @Test("AI 过程：请求失败时留下说的话和失败提示，没有步骤")
    func recordsTraceOfFailedTurn() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.failure(.serviceUnavailable)]

        await fixture.session.send("午饭 28")

        let trace = try #require(fixture.traceStore.records.first)
        #expect(trace.userText == "午饭 28")
        #expect(trace.steps.isEmpty)
        #expect(trace.resultText?.isEmpty == false)
    }

    @Test("AI 过程：图片只留大小，不留内容")
    func traceDropsImageData() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.reply(text: "没有找到可以记账的内容"))]
        let image = VoiceImageUpload(fileName: "receipt.jpg", data: Data(repeating: 7, count: 30_720))

        await fixture.session.send("", images: [image])

        let trace = try #require(fixture.traceStore.records.first)
        #expect(trace.source == .image)
        #expect(trace.request.contains("30 KB"))
        #expect(!trace.request.contains(image.data.base64EncodedString()))
        #expect(trace.steps.first?.reply == "没有找到可以记账的内容")
    }

    @Test("每句记录耗时：请求带句序号与请求序号，结束会话后重新编号")
    func recordsTurnTiming() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.toolCalls([fixture.createCall("c1", amount: "28")], canFinishLocally: false)),
            .success(.reply(text: "已记 1 笔")),
            .success(.reply(text: "好的")),
        ]

        await fixture.session.send("午饭 28", speechFinalizeDuration: .milliseconds(180))
        await fixture.session.send("没事了")

        let traces = fixture.api.traces
        #expect(traces.map(\.turn) == [1, 1, 2])
        #expect(traces.map(\.request) == [1, 2, 1])
        #expect(Set(traces.map(\.sessionID)).count == 1)

        let first = try #require(fixture.session.turns.first?.timing)
        #expect(first.turnIndex == 1)
        #expect(first.outcome == .reply)
        #expect(first.speechFinalizeMs == 180)
        #expect(first.requests.map(\.outcome) == [.toolCalls, .reply])
        #expect(first.requests.first?.toolCallCount == 1)
        #expect(first.requests.first?.executionMs != nil)
        #expect(first.requests.last?.executionMs == nil)
        #expect(first.requests.first?.server?.totalMs == 2104)
        #expect(first.requests.first?.requestID == "req-1")
        #expect(first.totalMs >= 180)
        #expect(fixture.session.turns.last?.timing?.speechFinalizeMs == nil)
        #expect(fixture.timingStore.records.map(\.turnIndex) == [1, 2])

        fixture.session.end()
        fixture.api.responses = [.failure(.serviceUnavailable)]
        await fixture.session.send("午饭 28")

        let afterEnd = try #require(fixture.api.traces.last)
        #expect(afterEnd.turn == 1)
        #expect(afterEnd.sessionID != traces[0].sessionID)
        let failed = try #require(fixture.session.latestTurn?.timing)
        #expect(failed.outcome == .failed)
        #expect(failed.requests.map(\.outcome) == [.failed])
    }

    // MARK: - 聊天页

    @Test("查账：只请求模型要求的次数，本机算出合计、分布和与上一期的差额")
    func buildsQueryInsightLocally() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.toolCalls(
                [fixture.createCall("c1", amount: "28"), fixture.createCall("c2", amount: "50", date: "2026-09-05")],
                canFinishLocally: true
            )),
            .success(.toolCalls([fixture.summarizeCall("s1")], canFinishLocally: false)),
            .success(.reply(text: "这个月花了 ¥28")),
        ]
        await fixture.session.send("午饭 28，上个月 50")
        await fixture.session.send("这个月花了多少")

        #expect(fixture.api.requests.count == 3)
        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.phase == .searching)
        let insight = try #require(turn.insights.first)
        #expect(insight.comparison?.isLess == true)
        // 范围只算到今天（10 月 20 日），分成 3 段，分布的合计与汇总一致
        #expect(insight.buckets.count == 3)
        #expect(insight.buckets.map(\.value).reduce(0, +) == 28)
        #expect(AIChatTurnSnapshot(turn: turn, locale: fixture.session.locale).insight == insight)
    }

    @Test("一轮查了多次时不展示查账结果，避免只画其中一次让人误读")
    func hidesInsightWhenQueriedTwice() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [
            .success(.toolCalls([fixture.summarizeCall("s1"), fixture.summarizeCall("s2")], canFinishLocally: false)),
            .success(.reply(text: "比较结果")),
        ]
        await fixture.session.send("这个月和上个月比")

        let turn = try #require(fixture.session.latestTurn)
        #expect(turn.insights.count == 2)
        #expect(AIChatTurnSnapshot(turn: turn, locale: fixture.session.locale).insight == nil)
    }

    @Test("今天的概况只算今天的支出")
    func summarizesToday() async throws {
        let fixture = try Fixture()
        #expect(fixture.session.todaySummary().entryCount == 0)
        fixture.api.responses = [.success(.toolCalls(
            [fixture.createCall("c1", amount: "28"), fixture.createCall("c2", amount: "50", date: "2026-09-05")],
            canFinishLocally: true
        ))]
        await fixture.session.send("午饭 28，上个月 50")

        let summary = fixture.session.todaySummary()
        #expect(summary.entryCount == 1)
        #expect(summary.formattedExpense.contains("28"))
    }

    @Test("处理中的阶段从等模型开始")
    func startsThinking() {
        #expect(VoiceSession.Turn(userText: "午饭", eventStartIndex: 0).phase == .thinking)
    }

    @Test("就地确认账户：不请求模型，余额移到新账户，上下文改写，撤销仍然有效")
    func confirmsInferredAccountLocally() async throws {
        let fixture = try Fixture()
        let walletID = try fixture.insertAccount(name: "微信", balance: 50)
        fixture.api.responses = [.success(.toolCalls(
            [fixture.createCall("c1", amount: "28", inferredFields: [.account])], canFinishLocally: true
        ))]
        await fixture.session.send("午饭 28")
        let turn = try #require(fixture.session.latestTurn)
        let changeID = try #require(turn.changes.first?.id)
        let eventCount = fixture.session.events.count

        let isConfirmed = fixture.session.confirmInferredAccount(turnID: turn.id, changeID: changeID, accountID: walletID)

        #expect(isConfirmed)
        #expect(fixture.api.requests.count == 1)
        #expect(try fixture.balance() == 100)
        #expect(try fixture.balance(of: walletID) == 22)
        let entry = try #require(fixture.session.latestTurn?.changes.first?.entryChange)
        #expect(entry.id == changeID)
        #expect(entry.accountName == "微信")
        #expect(entry.inferredFields.isEmpty)
        #expect(fixture.session.events.count == eventCount)
        guard case let .toolCall(.createTransaction(_, input)) = fixture.session.events[1] else {
            Issue.record("第二条事件应是那次新增")
            return
        }
        #expect(input.accountId == walletID.uuidString)
        #expect(input.inferredFields.isEmpty)

        fixture.session.undoLatestTurn()
        #expect(fixture.session.latestTurn?.isUndone == true)
        #expect(try fixture.balance(of: walletID) == 50)
        #expect(try fixture.balance() == 100)
    }

    @Test("账户不是待确认、或这一轮已撤销时，不能就地确认")
    func rejectsConfirmationWithoutInferredAccount() async throws {
        let fixture = try Fixture()
        let walletID = try fixture.insertAccount(name: "微信", balance: 50)
        fixture.api.responses = [
            .success(.toolCalls([fixture.createCall("c1", amount: "28")], canFinishLocally: true)),
            .success(.toolCalls(
                [fixture.createCall("c2", amount: "35", inferredFields: [.account])], canFinishLocally: true
            )),
        ]
        await fixture.session.send("午饭 28")
        let settled = try #require(fixture.session.latestTurn)
        let settledChangeID = try #require(settled.changes.first?.id)
        #expect(!fixture.session.confirmInferredAccount(turnID: settled.id, changeID: settledChangeID, accountID: walletID))

        await fixture.session.send("打车 35")
        let inferred = try #require(fixture.session.latestTurn)
        let inferredChangeID = try #require(inferred.changes.first?.id)
        fixture.session.undoLatestTurn()
        #expect(!fixture.session.confirmInferredAccount(turnID: inferred.id, changeID: inferredChangeID, accountID: walletID))
        #expect(try fixture.balance(of: walletID) == 50)
    }

    @Test("就地新建建议的分类：不请求模型，新分类带图标，这笔移过去，上下文改写，撤销只删流水")
    func createsSuggestedCategoryLocally() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.toolCalls(
            [fixture.createCall(
                "c1", amount: "50", note: "托班", categoryId: "other",
                inferredFields: [.category], suggestedCategoryName: " 育儿 "
            )],
            canFinishLocally: true
        ))]
        await fixture.session.send("托班 50")
        let turn = try #require(fixture.session.latestTurn)
        let change = try #require(turn.changes.first?.entryChange)
        #expect(change.suggestedCategoryName == "育儿")
        #expect(AIChatChangeSnapshot(change: .entry(change)).suggestedCategoryName == "育儿")
        let eventCount = fixture.session.events.count

        #expect(fixture.session.createSuggestedCategory(turnID: turn.id, changeID: change.id))

        #expect(fixture.api.requests.count == 1)
        #expect(fixture.session.events.count == eventCount)
        let catalog = VoiceToolExecutor.catalog(in: ModelContext(fixture.container))
        let created = try #require(catalog.items(for: .expense).first { $0.title(locale: fixture.session.locale) == "育儿" })
        #expect(created.symbolName == "figure.child")
        let transaction = try #require(try ModelContext(fixture.container).transaction(id: change.transactionID))
        #expect(transaction.categoryRawValue == created.key)

        let moved = try #require(fixture.session.latestTurn?.changes.first?.entryChange)
        #expect(moved.id == change.id)
        #expect(moved.inferredFields.isEmpty)
        #expect(moved.suggestedCategoryName == nil)
        guard case let .toolCall(.createTransaction(_, input)) = fixture.session.events[1] else {
            Issue.record("第二条事件应是那次新增")
            return
        }
        #expect(input.categoryId == created.key)
        #expect(input.inferredFields.isEmpty)
        #expect(input.suggestedCategoryName == nil)
        // 建好以后不能再建一次
        #expect(!fixture.session.createSuggestedCategory(turnID: turn.id, changeID: change.id))

        fixture.session.undoLatestTurn()
        #expect(try ModelContext(fixture.container).transaction(id: change.transactionID) == nil)
        #expect(VoiceToolExecutor.catalog(in: ModelContext(fixture.container)).items(for: .expense).contains { $0.key == created.key })
        #expect(try fixture.balance() == 100)
    }

    @Test("就地定下收支和分类：不请求模型，流水和上下文一起改，仍是原来那次新增，撤销照样删掉")
    func confirmsInferredTypeAndCategoryLocally() async throws {
        let fixture = try Fixture()
        fixture.api.responses = [.success(.toolCalls(
            [fixture.createCall("c1", amount: "50", categoryId: "other", inferredFields: [.type, .category])],
            canFinishLocally: true
        ))]
        await fixture.session.send("50")
        let turn = try #require(fixture.session.latestTurn)
        let change = try #require(turn.changes.first?.entryChange)

        let settled = try #require(fixture.session.confirmInferredCategory(
            turnID: turn.id, changeID: change.id, type: .income, categoryKey: IncomeCategory.salary.rawValue
        ))

        #expect(fixture.api.requests.count == 1)
        #expect(settled.id == change.id)
        #expect(settled.kind == .created)
        #expect(settled.inferredFields.isEmpty)
        #expect(settled.label != change.label)
        #expect(fixture.session.latestTurn?.changes == [.entry(settled)])
        #expect(try fixture.balance() == 150)
        guard case let .toolCall(.createTransaction(_, input)) = fixture.session.events[1] else {
            Issue.record("第二条事件应是那次新增")
            return
        }
        #expect(input.type == .income)
        #expect(input.categoryId == IncomeCategory.salary.rawValue)
        #expect(input.inferredFields.isEmpty)

        fixture.session.undoLatestTurn()
        #expect(try ModelContext(fixture.container).transaction(id: change.transactionID) == nil)
        #expect(try fixture.balance() == 100)
        // 撤销以后不能再改
        #expect(fixture.session.confirmInferredCategory(
            turnID: turn.id, changeID: change.id, type: nil, categoryKey: IncomeCategory.bonus.rawValue
        ) == nil)
    }

    @Test("同名分类已经有了就直接移过去；分类不是兜底的或名称太长时不提供新建")
    func reusesExistingCategoryForSuggestion() async throws {
        let fixture = try Fixture()
        let existingKey = try LocalCategoryRepository(container: fixture.container).create(
            name: "装修", symbolName: "paintbrush", direction: .expense, locale: fixture.session.locale
        )
        fixture.api.responses = [
            .success(.toolCalls(
                [fixture.createCall(
                    "c1", amount: "50", note: "刷墙", categoryId: "other",
                    inferredFields: [.category], suggestedCategoryName: "装修"
                )],
                canFinishLocally: true
            )),
            .success(.toolCalls(
                [
                    fixture.createCall("c2", amount: "20", suggestedCategoryName: "装修"),
                    fixture.createCall(
                        "c3", amount: "30", categoryId: "other",
                        inferredFields: [.category], suggestedCategoryName: "一二三四五六七八九十一"
                    ),
                ],
                canFinishLocally: true
            )),
        ]
        await fixture.session.send("刷墙 50")
        let turn = try #require(fixture.session.latestTurn)
        let change = try #require(turn.changes.first?.entryChange)
        #expect(fixture.session.createSuggestedCategory(turnID: turn.id, changeID: change.id))
        let transaction = try #require(try ModelContext(fixture.container).transaction(id: change.transactionID))
        #expect(transaction.categoryRawValue == existingKey)
        let names = VoiceToolExecutor.catalog(in: ModelContext(fixture.container)).items(for: .expense)
            .map { $0.title(locale: fixture.session.locale) }
        #expect(names.filter { $0 == "装修" }.count == 1)

        await fixture.session.send("餐饮 20，杂项 30")
        let later = try #require(fixture.session.latestTurn)
        #expect(later.changes.compactMap(\.entryChange).allSatisfy { $0.suggestedCategoryName == nil })
    }

    @Test("建议分类的图标按名称从图标库挑，找不到时用通用图标")
    func picksSymbolForSuggestedCategory() {
        let locale = Locale(identifier: "zh-Hans")
        #expect(VoiceToolExecutor.suggestedCategorySymbol(for: "宠物", locale: locale) == "pawprint")
        #expect(VoiceToolExecutor.suggestedCategorySymbol(for: "宠物用品", locale: locale) == "pawprint")
        #expect(VoiceToolExecutor.suggestedCategorySymbol(for: "装修", locale: locale) == "hammer")
        #expect(
            VoiceToolExecutor.suggestedCategorySymbol(for: "zzz", locale: locale)
                == VoiceToolExecutor.suggestedCategoryFallbackSymbol
        )
        #expect(VoiceToolExecutor.suggestedCategoryName("  ") == nil)
        #expect(VoiceToolExecutor.suggestedCategoryName("一二三四五六七八九十一") == nil)
        #expect(VoiceToolExecutor.suggestedCategoryName(" 育儿 ") == "育儿")
    }

    // MARK: - 辅助

    /// 一次测试使用的容器、账户、时钟、模型档位与假接口。
    @MainActor
    private final class Fixture {
        let container: ModelContainer
        let accountID: UUID
        let inactiveAccountID: UUID
        let api: FakeVoiceSessionAPI
        let clock: TestClock
        let tierChoice: TestTierChoice
        let membership: TestMembership
        let timingStore = VoiceTimingStore(fileURL: nil)
        let traceStore = VoiceTraceStore(fileURL: nil)
        let session: VoiceSession

        init() throws {
            container = try AccountDataContainer.inMemory().modelContainer
            let context = ModelContext(container)
            let active = Account(
                id: UUID(), typeRawValue: AccountType.cash.rawValue, templateID: nil, name: "现金",
                note: nil, lastFourDigits: nil, balance: 100, currencyCode: "CNY",
                createdAt: Date(timeIntervalSince1970: 1), updatedAt: .now
            )
            let inactive = Account(
                id: UUID(), typeRawValue: AccountType.cash.rawValue, templateID: nil, name: "旧卡",
                note: nil, lastFourDigits: nil, balance: 0, currencyCode: "CNY",
                createdAt: Date(timeIntervalSince1970: 0), updatedAt: .now, deactivatedAt: .now
            )
            context.insert(active)
            context.insert(inactive)
            try context.save()
            accountID = active.id
            inactiveAccountID = inactive.id

            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let api = FakeVoiceSessionAPI()
            let clock = TestClock()
            let tierChoice = TestTierChoice()
            let membership = TestMembership()
            self.api = api
            self.clock = clock
            self.tierChoice = tierChoice
            self.membership = membership
            session = VoiceSession(
                container: container,
                api: api,
                modelTier: { scope in tierChoice.tiers[scope] },
                isMember: { membership.isMember },
                locale: Locale(identifier: "zh-Hans"),
                calendar: calendar,
                timingStore: timingStore,
                traceStore: traceStore,
                now: { clock.date }
            )
        }

        func createCall(
            _ id: String,
            amount: String,
            note: String? = nil,
            date: String = "2026-10-20",
            categoryId: String = "dining",
            inferredFields: [VoiceInferredField] = [],
            suggestedCategoryName: String? = nil
        ) -> VoiceToolCall {
            var input = VoiceCreateTransactionInput(
                type: .expense, amount: amount, accountId: accountID.uuidString, categoryId: categoryId,
                date: date, note: note, inferredFields: inferredFields
            )
            input.suggestedCategoryName = suggestedCategoryName
            return .createTransaction(id: id, input: input)
        }

        /// 新建一条下一期在以后的每月周期记账的调用。
        func recurringCall(_ id: String) -> VoiceToolCall {
            .createRecurringRule(id: id, input: VoiceCreateRecurringRuleInput(
                type: .expense, amount: "100", accountId: accountID.uuidString, categoryId: "dining", note: nil,
                frequency: .monthly, nextDueDate: "2026-11-01", endDate: nil, inferredFields: []
            ))
        }

        /// 汇总这个月的调用。
        func summarizeCall(_ id: String) -> VoiceToolCall {
            .summarizeTransactions(id: id, input: VoiceSummarizeTransactionsInput(
                filter: VoiceTransactionFilter(dateFrom: "2026-10-01", dateTo: "2026-10-31")
            ))
        }

        /// 再加一个启用的账户。
        func insertAccount(name: String, balance: Decimal) throws -> UUID {
            let context = ModelContext(container)
            let account = Account(
                id: UUID(), typeRawValue: AccountType.cash.rawValue, templateID: nil, name: name,
                note: nil, lastFourDigits: nil, balance: balance, currencyCode: "CNY",
                createdAt: Date(timeIntervalSince1970: 2), updatedAt: .now
            )
            context.insert(account)
            try context.save()
            return account.id
        }

        func balance() throws -> Decimal {
            try balance(of: accountID)
        }

        func balance(of id: UUID) throws -> Decimal {
            try #require(ModelContext(container).fetch(FetchDescriptor<Account>()).first { $0.id == id }).balance
        }
    }
}

/// 可手动推进的时钟。
@MainActor
private final class TestClock {
    /// 当前时间。
    var date = Date(timeIntervalSince1970: 1_792_470_600)
}

/// 用户为各入口选的模型档位，用例中途可以改。
@MainActor
private final class TestTierChoice {
    /// 各入口当前的档位；没有的入口不带档位。
    var tiers: [AIModelScope: AIModelTier] = [:]
}

/// 当前账号是否是会员，用例中途可以改。
@MainActor
private final class TestMembership {
    /// 是否是会员；默认是，不受免费版上限影响。
    var isMember = true
}

/// 按顺序返回预设响应、记录每次请求的假接口；预设用完后视为服务不可用。
@MainActor
private final class FakeVoiceSessionAPI: VoiceSessionTurnSending {
    /// 依次返回的响应。
    var responses: [Result<VoiceSessionTurnResponse, VoiceSessionAPIError>] = []

    /// 收到的请求。
    private(set) var requests: [VoiceSessionTurnRequest] = []

    /// 每次请求的追踪信息。
    private(set) var traces: [VoiceRequestTrace] = []

    /// 每次请求带的计费轮次 ID。
    private(set) var turnIDs: [UUID] = []

    /// 每次请求带的模型档位。
    private(set) var tiers: [AIModelTier?] = []

    /// 每次请求填回的服务端耗时，模拟响应头中的 `Server-Timing`。
    var serverTiming = "pre;dur=1.2, prepare;dur=0.4, ttft-1;dur=900, gen-1;dur=1200;desc=\"in=3000 out=96\", check-1;dur=2, total;dur=2104"

    func send(
        _ request: VoiceSessionTurnRequest,
        turnID: UUID,
        tier: AIModelTier?,
        trace: VoiceRequestTrace
    ) async throws -> VoiceSessionTurnResponse {
        requests.append(request)
        traces.append(trace)
        turnIDs.append(turnID)
        tiers.append(tier)
        trace.server = VoiceServerTiming.parse(serverTiming)
        trace.requestID = "req-\(traces.count)"
        guard !responses.isEmpty else { throw VoiceSessionAPIError.serviceUnavailable }
        return try responses.removeFirst().get()
    }
}
