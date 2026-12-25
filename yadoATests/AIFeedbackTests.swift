import Foundation
import Observation
import SwiftData
import Testing
@testable import yadoA

/// 赞踩和「帮忙改进 AI」：遮掉什么、什么时候交、交什么、关掉后删什么。句子都是编的。
@Suite("赞踩和帮忙改进 AI", .serialized)
@MainActor
struct AIFeedbackTests {
    // MARK: - 遮掉

    @Test("机构自带的账户名照写，用户自己起的换成类型加序号，话里提到的一起换；停用的不带")
    func masksAccountNames() {
        let masker = AIFeedbackMasker(options: [
            Self.account("W", "微信", type: .virtualAccount),
            Self.account("C1", "招商银行储蓄卡（1234）", type: .debitCard),
            Self.account("C2", "招商银行储蓄卡（5678）", type: .debitCard),
            Self.account("X", "老婆的卡", type: .debitCard),
            Self.account("Y", "旧钱包", type: .cash, isActive: false)
        ], locale: Self.locale)

        let names: [String] = ["微信", "招商银行储蓄卡", "招商银行储蓄卡2", "储蓄卡1"]
        #expect(masker.accounts.map(\.name) == names)
        #expect(masker.aliases["X"] == "a4")
        #expect(masker.aliases["Y"] == nil)
        #expect(masker.mask("老婆的卡买菜 38") == "储蓄卡1买菜 38")
        #expect(masker.mask("招商银行储蓄卡（1234）付了 20") == "招商银行储蓄卡付了 20")
        #expect(masker.mask("招商银行储蓄卡（5678）付了 20") == "招商银行储蓄卡2付了 20")
        #expect(masker.mask("招商银行储蓄卡付了 20") == "招商银行储蓄卡付了 20")
    }

    @Test("电话、卡号、尾号、邮箱、网址遮掉，金额和日期留着；说到余额时数字全遮")
    func masksNumbers() {
        let masker = AIFeedbackMasker(replacements: [])
        #expect(masker.mask("午饭 28.5 微信") == "午饭 28.5 微信")
        #expect(masker.mask("转给 138 0013 8000 一百块") == "转给 ＊ 一百块")
        #expect(masker.mask("尾号1234的卡付了 60") == "尾号＊的卡付了 60")
        #expect(masker.mask("2026-12-24 打车 35") == "2026-12-24 打车 35")
        #expect(masker.mask("发票寄 a.b@c.com 花了 20") == "发票寄 ＊ 花了 20")
        #expect(masker.mask("把微信余额改成 5,000.50") == "把微信余额改成 ＊")
        #expect(masker.maskReply("你的微信还有 1,234.5 元") == "你的微信还有 ＊ 元")
    }

    // MARK: - 打开了开关

    @Test("打开了开关：AI 记完用户自己改了，交那一句和改完的样子；记对的不交")
    func submitsCorrectedEntry() async throws {
        let fixture = try Fixture()
        fixture.store.setImproveEnabled(true)
        let turnID = try fixture.record("火锅一共 88，AA", amount: 88, note: "火锅")

        await fixture.store.reconcile(container: fixture.container)
        #expect(fixture.api.submissions.isEmpty)

        try fixture.edit(turnID) {
            $0.amount = 44
            $0.accountID = fixture.customAccountID
        }
        await fixture.store.reconcile(container: fixture.container)

        let submission = try #require(fixture.api.submissions.first)
        #expect(submission.rating == nil)
        #expect(submission.correction == .edited)
        let fields: [AIFeedbackChangedField] = [.amount, .account]
        #expect(submission.changedFields == fields)
        #expect(submission.id != turnID)
        let sample = try #require(submission.sample)
        #expect(sample.scene.text == "火锅一共 88，AA")
        #expect(sample.entries.first?.amount == "88")
        let corrected = try #require(sample.corrected?.first ?? nil)
        #expect(corrected.amount == "44")
        #expect(corrected.accountId == "a2")

        // 没再改就不重复交
        await fixture.store.reconcile(container: fixture.container)
        #expect(fixture.api.submissions.count == 1)
    }

    @Test("交出去的内容里没有真实的流水、账户 ID，没有自己起的账户名和余额")
    func submissionHasNoPrivateData() async throws {
        let fixture = try Fixture()
        fixture.store.setImproveEnabled(true)
        let turnID = try fixture.record("老婆的卡买菜 38", amount: 38, note: "老婆的卡买菜")
        try fixture.edit(turnID) { $0.amount = 39 }
        await fixture.store.reconcile(container: fixture.container)

        let submission = try #require(fixture.api.submissions.first)
        let body = try #require(String(data: JSONEncoder().encode(submission), encoding: .utf8))
        let secrets: [String] = [
            "老婆", "7777", fixture.accountID.uuidString, fixture.customAccountID.uuidString,
            turnID.uuidString, turnID.uuidString.lowercased(), "user-1"
        ]
        for secret in secrets {
            #expect(!body.contains(secret), "不该带上：\(secret)")
        }
        #expect(body.contains("\"rating\":null"))
        #expect(body.contains(submission.id.uuidString.lowercased()))
    }

    @Test("只补写备注、挪到之后才建的分类或账户，不算 AI 记错")
    func ignoresChangesAICouldNotKnow() async throws {
        let fixture = try Fixture()
        fixture.store.setImproveEnabled(true)
        let turnID = try fixture.record("打车 26", amount: 26, note: "打车")
        try fixture.edit(turnID) {
            $0.note = "打车去机场"
            $0.categoryRawValue = "custom.6a1f0c1e-0000-4000-8000-000000000001"
            $0.accountID = UUID()
        }
        await fixture.store.reconcile(container: fixture.container)
        #expect(fixture.api.submissions.isEmpty)
    }

    @Test("撤销、整笔删掉各算一种，都带那一句")
    func submitsUndoneAndDeleted() async throws {
        let fixture = try Fixture()
        fixture.store.setImproveEnabled(true)
        let undone = try fixture.record("早饭 12", amount: 12)
        let deleted = try fixture.record("午饭 35", amount: 35)
        try fixture.delete(undone)
        fixture.store.noteUndone(turnID: undone)
        try fixture.delete(deleted)
        await fixture.store.reconcile(container: fixture.container)

        let corrections: [AIFeedbackCorrection?] = [.undone, .deleted]
        #expect(fixture.api.submissions.map(\.correction) == corrections)
        #expect(fixture.api.submissions.allSatisfy { $0.sample != nil && $0.sample?.corrected == nil })
    }

    @Test("带图片的不留句子，只交改了哪几项")
    func imageTurnsCarryNoSample() async throws {
        let fixture = try Fixture()
        fixture.store.setImproveEnabled(true)
        let turnID = try fixture.record("", amount: 25, hasImages: true)
        try fixture.edit(turnID) { $0.categoryRawValue = "shopping" }
        await fixture.store.reconcile(container: fixture.container)

        let submission = try #require(fixture.api.submissions.first)
        #expect(submission.sample == nil)
        let fields: [AIFeedbackChangedField] = [.category]
        #expect(submission.changedFields == fields)
    }

    @Test("过了 24 小时的最后看一次就不再记着，也没有赞踩")
    func forgetsAfterOneDay() async throws {
        let fixture = try Fixture()
        fixture.store.setImproveEnabled(true)
        let turnID = try fixture.record("午饭 28", amount: 28)
        #expect(fixture.store.entry(for: turnID) != nil)

        fixture.clock.date += AIFeedbackJournal.recordLifetime
        await fixture.store.reconcile(container: fixture.container)
        #expect(fixture.store.entry(for: turnID) == nil)
    }

    // MARK: - 没打开开关

    @Test("没打开开关：自己改账什么都不交；点踩只交原因，答应附上才带那一句")
    func keepsQuietWhenOff() async throws {
        let fixture = try Fixture()
        let turnID = try fixture.record("午饭 28", amount: 28)
        try fixture.edit(turnID) { $0.amount = 82 }
        await fixture.store.reconcile(container: fixture.container)
        #expect(fixture.api.submissions.isEmpty)

        fixture.store.rate(.down, turnID: turnID)
        fixture.store.toggleReason(.amount, turnID: turnID)
        await fixture.store.reconcile(container: fixture.container)
        let first = try #require(fixture.api.submissions.last)
        #expect(first.rating == .down)
        let reasons: [AIFeedbackReason] = [.amount]
        #expect(first.reasons == reasons)
        #expect(first.sample == nil)
        #expect(first.correction == nil)
        #expect(first.changedFields.isEmpty)

        fixture.store.attachSample(turnID: turnID)
        await fixture.store.reconcile(container: fixture.container)
        let second = try #require(fixture.api.submissions.last)
        #expect(second.id == first.id)
        #expect(second.sample?.scene.text == "午饭 28")
        #expect(second.sample?.corrected == nil)
    }

    @Test("点赞不带句子，再点一次取消时请服务端删掉")
    func thumbsUpCarriesNothing() async throws {
        let fixture = try Fixture()
        fixture.store.setImproveEnabled(true)
        let turnID = try fixture.record("午饭 28", amount: 28)
        fixture.store.rate(.up, turnID: turnID)
        await fixture.store.reconcile(container: fixture.container)
        let submission = try #require(fixture.api.submissions.last)
        #expect(submission.rating == .up)
        #expect(submission.sample == nil)

        fixture.store.rate(nil, turnID: turnID)
        await fixture.store.reconcile(container: fixture.container)
        #expect(fixture.api.deletions == [submission.id])
    }

    @Test("后来才打开开关的，之前的几轮不补交")
    func doesNotBackfill() async throws {
        let fixture = try Fixture()
        let turnID = try fixture.record("午饭 28", amount: 28)
        fixture.store.setImproveEnabled(true)
        try fixture.edit(turnID) { $0.amount = 82 }
        await fixture.store.reconcile(container: fixture.container)
        #expect(fixture.api.submissions.isEmpty)
    }

    // MARK: - 关掉、换账号、注销

    @Test("关掉开关：这台手机交过的句子都请服务端删掉，点过的踩重新交一份不带句子的")
    func withdrawsWhenTurnedOff() async throws {
        let fixture = try Fixture()
        fixture.store.setImproveEnabled(true)
        let edited = try fixture.record("午饭 28", amount: 28)
        let rated = try fixture.record("打车 30", amount: 30)
        try fixture.edit(edited) { $0.amount = 82 }
        fixture.store.rate(.down, turnID: rated)
        await fixture.store.reconcile(container: fixture.container)
        let sent = fixture.api.submissions.map(\.id)
        #expect(sent.count == 2)

        fixture.store.setImproveEnabled(false)
        await fixture.store.reconcile(container: fixture.container)
        #expect(Set(fixture.api.deletions) == Set(sent))
        #expect(fixture.api.submissions.count == 3)
        #expect(fixture.api.submissions.last?.rating == .down)
        #expect(fixture.api.submissions.last?.sample == nil)
    }

    @Test("没联上网时留着，下次再交；要删的也留着下次再删")
    func retriesLater() async throws {
        let fixture = try Fixture()
        fixture.store.setImproveEnabled(true)
        let turnID = try fixture.record("午饭 28", amount: 28)
        fixture.store.rate(.down, turnID: turnID)
        fixture.api.isFailing = true
        await fixture.store.reconcile(container: fixture.container)
        #expect(fixture.api.submissions.isEmpty)

        fixture.api.isFailing = false
        await fixture.store.reconcile(container: fixture.container)
        #expect(fixture.api.submissions.count == 1)

        fixture.api.isFailing = true
        await fixture.store.forgetCurrentAccount()
        #expect(fixture.api.deletions.isEmpty)
        fixture.api.isFailing = false
        await fixture.store.reconcile(container: fixture.container)
        #expect(!fixture.api.deletions.isEmpty)
    }

    @Test("开关和记录按账号分开：换账号看不到别人的，没登录时不记")
    func separatesAccounts() throws {
        let fixture = try Fixture()
        fixture.store.setImproveEnabled(true)
        let turnID = try fixture.record("午饭 28", amount: 28)
        fixture.owner.value = "global:user-2"
        #expect(!fixture.store.isImproveEnabled)
        #expect(fixture.store.entry(for: turnID) == nil)

        fixture.owner.value = nil
        let guestTurn = try fixture.record("打车 30", amount: 30)
        fixture.owner.value = "global:user-1"
        #expect(fixture.store.isImproveEnabled)
        #expect(fixture.store.entry(for: guestTurn) == nil)
        #expect(fixture.store.entry(for: turnID) != nil)
    }

    @Test("以前开发环境的旧授权不算数，启动时清掉")
    func dropsRetiredConsent() {
        let defaults = UserDefaults.isolated()
        defaults.set(["user-1"], forKey: AIFeedbackStore.retiredStorageKey)
        let store = AIFeedbackStore(
            api: FakeFeedbackAPI(), file: AIFeedbackJournalFile(url: nil), defaults: defaults,
            currentOwner: { "global:user-1" }
        )
        #expect(!store.isImproveEnabled)
        #expect(defaults.object(forKey: AIFeedbackStore.retiredStorageKey) == nil)
    }

    @Test("账本被换掉后忘掉之前的几轮，不当成用户都删了")
    func forgetsWhenLedgerReplaced() async throws {
        let fixture = try Fixture()
        fixture.store.setImproveEnabled(true)
        let turnID = try fixture.record("午饭 28", amount: 28)
        fixture.store.forgetRecords()
        try fixture.delete(turnID)
        await fixture.store.reconcile(container: fixture.container)
        #expect(fixture.api.submissions.isEmpty)
    }

    // MARK: - 会话交出的材料

    // MARK: - 界面上的赞踩

    @Test("界面上每一轮各看各的：同一轮总是同一个对象，点这一轮不动别的轮次")
    func marksAreIndependent() throws {
        let fixture = try Fixture()
        let first = try fixture.record("午饭 28", amount: 28)
        let second = try fixture.record("打车 26", amount: 26)
        let mark = try #require(fixture.store.mark(for: first))
        let other = try #require(fixture.store.mark(for: second))
        #expect(fixture.store.mark(for: first) === mark)
        #expect(fixture.store.mark(for: UUID()) == nil)

        let otherChanges = Box(0)
        withObservationTracking {
            _ = (other.rating, other.reasons, other.isSampleAttached, other.asksForSample, other.isActive)
        } onChange: {
            MainActor.assumeIsolated { otherChanges.value += 1 }
        }
        fixture.store.rate(.down, turnID: first)
        fixture.store.toggleReason(.account, turnID: first)
        #expect(mark.rating == .down)
        #expect(mark.isPicked(anyOf: [.account]))
        #expect(!mark.isPicked(anyOf: [.amount, .direction]))
        #expect(mark.asksForSample)
        fixture.store.attachSample(turnID: first)
        #expect(mark.isSampleAttached)
        #expect(otherChanges.value == 0)

        // 再点一次取消：原因和答应附上的句子一起作废，圈也擦掉
        fixture.store.rate(nil, turnID: first)
        #expect(mark.rating == nil)
        #expect(mark.reasons.isEmpty)
        #expect(!mark.isSampleAttached)
        #expect(!mark.isPicked(anyOf: [.account]))
    }

    @Test("打开了开关、或者带图片没有句子的，点踩后不问要不要附上；关掉开关后又会问")
    func asksForSampleOnlyWhenNeeded() throws {
        let fixture = try Fixture()
        let image = try fixture.record("", amount: 25, hasImages: true)
        #expect(fixture.store.mark(for: image)?.asksForSample == false)

        fixture.store.setImproveEnabled(true)
        let turnID = try fixture.record("午饭 28", amount: 28)
        let mark = try #require(fixture.store.mark(for: turnID))
        #expect(!mark.asksForSample)
        fixture.store.setImproveEnabled(false)
        #expect(mark.asksForSample)
    }

    @Test("过了 24 小时、账本被换掉后，界面上的赞踩收起来")
    func marksRetireWithRecords() async throws {
        let fixture = try Fixture()
        let expiredID = try fixture.record("午饭 28", amount: 28)
        let expired = try #require(fixture.store.mark(for: expiredID))
        fixture.clock.date += AIFeedbackJournal.recordLifetime
        await fixture.store.reconcile(container: fixture.container)
        #expect(!expired.isActive)

        let replacedID = try fixture.record("打车 26", amount: 26)
        let replaced = try #require(fixture.store.mark(for: replacedID))
        #expect(replaced.isActive)
        fixture.store.forgetRecords()
        #expect(!replaced.isActive)
        #expect(fixture.store.mark(for: replacedID) == nil)
    }

    @Test("在后台存文件：连着点几下存的是最后的样子，重新打开还在")
    func savesInBackground() throws {
        let url = URL.temporaryDirectory.appending(path: "AIFeedbackTests-\(UUID().uuidString)/journal.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let file = AIFeedbackJournalFile(url: url)
        let writer = AIFeedbackJournalWriter(file: file)
        var journal = AIFeedbackJournal()
        for _ in 0..<20 {
            journal.pendingDeletions.append(UUID())
            writer.save(journal)
        }
        writer.flush()
        #expect(file.load() == journal)
    }

    @Test("能选的原因只列结果里有的：记了账全列，查账没有账户，只有一句回复时只剩没听懂和其他")
    func reasonsMatchResult() {
        func snapshot(changes: [AIChatChangeSnapshot]) -> AIChatTurnSnapshot {
            AIChatTurnSnapshot(
                id: UUID(), createdAt: .now, userText: "午饭 28", imageFileNames: [], resultText: "好的",
                isFailed: false, isUndone: false, changes: changes
            )
        }
        let entry = AIChatChangeSnapshot(
            id: UUID(), kind: .created, targetID: UUID(), symbolName: nil, title: "午饭", formattedAmount: "¥28.00",
            transactionDay: 20_261_224, accountName: "微信", inferredFields: [], accountAction: nil, accountDetail: nil
        )
        #expect(snapshot(changes: [entry]).feedbackReasons == AIFeedbackReason.allCases)
        let replyOnly: [AIFeedbackReason] = [.misunderstood, .other]
        #expect(snapshot(changes: []).feedbackReasons == replyOnly)
    }

    @Test("语音会话把这一轮交给赞踩：带上当时的账户、记上的流水；回答追问的带上问的是什么")
    func sessionReportsMaterial() async throws {
        let fixture = try Fixture()
        let api = ScriptedVoiceAPI()
        api.responses = [
            .ask(question: "打车花了多少钱？", options: []),
            .toolCalls([.createTransaction(id: "c1", input: VoiceCreateTransactionInput(
                type: .expense, amount: "30", accountId: fixture.accountID.uuidString, categoryId: "transportation",
                date: "2026-12-24", note: "打车", inferredFields: []
            ))], canFinishLocally: true)
        ]
        let session = VoiceSession(container: fixture.container, api: api, locale: Self.locale)
        var materials: [AIFeedbackMaterial] = []
        session.onTurnMaterial = { materials.append($0) }

        await session.send("打车")
        await session.send("30")

        #expect(materials.count == 2)
        let answer = try #require(materials.last)
        #expect(answer.text == "30")
        #expect(answer.previousText == "打车")
        #expect(answer.question == "打车花了多少钱？")
        #expect(answer.created.count == 1)
        #expect(answer.request.accounts.contains { $0.id == fixture.accountID.uuidString })
        #expect(materials.first?.question == nil)
        #expect(materials.first?.reply == "打车花了多少钱？")

        var undone: [UUID] = []
        session.onTurnUndone = { undone.append($0) }
        session.undoLatestTurn()
        #expect(undone == [answer.turnID])
    }

    // MARK: - 夹具

    private static let locale = Locale(identifier: "zh-Hans")

    /// 一个发给 AI 的账户选项。
    private static func account(
        _ id: String, _ name: String, type: AccountType, isActive: Bool = true
    ) -> VoiceAccountOption {
        VoiceAccountOption(id: id, name: name, isActive: isActive, type: type.rawValue, balance: "7777")
    }

    /// 内存账本、假接口和可以拨快的时钟。
    @MainActor
    private struct Fixture {
        let container: ModelContainer
        let accountID = UUID()
        let customAccountID = UUID()
        let api = FakeFeedbackAPI()
        let clock = Box(Date(timeIntervalSince1970: 1_798_100_000))
        let owner = Box<String?>("global:user-1")
        let entries = Box<[UUID: UUID]>([:])
        let store: AIFeedbackStore

        init() throws {
            container = try AccountDataContainer.inMemory().modelContainer
            let context = ModelContext(container)
            for (id, name, created) in [(accountID, "现金", 1.0), (customAccountID, "老婆的卡", 2.0)] {
                context.insert(Account(
                    id: id, typeRawValue: (id == accountID ? AccountType.cash : .debitCard).rawValue, templateID: nil,
                    name: name, note: nil, lastFourDigits: nil, balance: 7777, currencyCode: "CNY",
                    createdAt: Date(timeIntervalSince1970: created), updatedAt: .now
                ))
            }
            try context.save()
            let clock = clock
            let owner = owner
            store = AIFeedbackStore(
                api: api, file: AIFeedbackJournalFile(url: nil), defaults: .isolated(),
                currentOwner: { owner.value }, now: { clock.date }
            )
        }

        /// AI 记上一笔，交给赞踩。
        func record(_ text: String, amount: Decimal, note: String? = nil, hasImages: Bool = false) throws -> UUID {
            let context = ModelContext(container)
            let transactionID = UUID()
            context.insert(try AccountTransaction.validatingExpense(
                id: transactionID, accountID: accountID, categoryKey: "dining", amount: amount, currencyCode: "CNY",
                transactionDay: 20_261_224, note: note ?? "", savedAt: clock.date
            ))
            try context.save()
            let turnID = UUID()
            entries.value[turnID] = transactionID
            let voiceContext = VoiceSessionContext.make(container: container, locale: AIFeedbackTests.locale)
            let request = VoiceSessionTurnRequest(
                locale: "zh-Hans", capabilities: VoiceSessionCapability.declared, now: "2026-12-24T12:30:00+08:00",
                defaultAccountId: voiceContext.defaultAccountID, accounts: voiceContext.accounts,
                categories: voiceContext.categories, events: [.user(text: text, selectedOptionId: nil)], currency: "CNY"
            )
            store.record(
                AIFeedbackMaterial(
                    turnID: turnID, createdAt: clock.date, text: text, hasImages: hasImages, previousText: nil,
                    question: nil, reply: "已记 1 笔", request: request, source: hasImages ? .screenshot : .voice,
                    tier: .precise,
                    created: [(transactionID, VoiceCreateTransactionInput(
                        type: .expense, amount: "\(amount)", accountId: accountID.uuidString, categoryId: "dining",
                        date: "2026-12-24", note: note, inferredFields: []
                    ))]
                ),
                container: container, locale: AIFeedbackTests.locale
            )
            return turnID
        }

        /// 用户自己改了这一轮记的那笔。
        func edit(_ turnID: UUID, _ change: (AccountTransaction) -> Void) throws {
            let context = ModelContext(container)
            change(try #require(try transaction(turnID, in: context)))
            try context.save()
        }

        /// 用户删掉了这一轮记的那笔。
        func delete(_ turnID: UUID) throws {
            let context = ModelContext(container)
            context.delete(try #require(try transaction(turnID, in: context)))
            try context.save()
        }

        private func transaction(_ turnID: UUID, in context: ModelContext) throws -> AccountTransaction? {
            let id = entries.value[turnID]
            return try context.fetch(FetchDescriptor<AccountTransaction>()).first { $0.id == id }
        }
    }
}

private extension UserDefaults {
    /// 每个用例独立的本机偏好，用例之间互不影响。
    static func isolated() -> UserDefaults {
        let suiteName = "AIFeedbackTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("无法创建测试用的偏好存储")
        }
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }
}

/// 用例中途可以改的值。
@MainActor
private final class Box<Value> {
    var value: Value

    init(_ value: Value) { self.value = value }
}

extension Box where Value == Date {
    /// 当前时刻。
    var date: Date {
        get { value }
        set { value = newValue }
    }
}

/// 记下交了什么、删了什么的假接口。
@MainActor
private final class FakeFeedbackAPI: AIFeedbackSending {
    /// 交上来的，按先后。
    private(set) var submissions: [AIFeedbackSubmission] = []

    /// 要求删的编号，按先后。
    private(set) var deletions: [UUID] = []

    /// 是否装作没联上网。
    var isFailing = false

    func submit(_ submission: AIFeedbackSubmission) async throws {
        if isFailing { throw URLError(.notConnectedToInternet) }
        submissions.append(submission)
    }

    func delete(_ ids: [UUID]) async throws {
        if isFailing { throw URLError(.notConnectedToInternet) }
        deletions += ids
    }
}

/// 按先后返回预设响应的会话接口。
@MainActor
private final class ScriptedVoiceAPI: VoiceSessionTurnSending {
    /// 依次返回的响应。
    var responses: [VoiceSessionTurnResponse] = []

    func send(
        _ request: VoiceSessionTurnRequest, turnID: UUID, tier: AIModelTier?, trace: VoiceRequestTrace
    ) async throws -> VoiceSessionTurnResponse {
        guard !responses.isEmpty else { throw VoiceSessionAPIError.serviceUnavailable }
        return responses.removeFirst()
    }
}
