import Foundation
import Observation
import SwiftData

/// 赞、踩和「帮忙改进 AI」：记着 AI 刚处理的几轮，用户点了赞踩、或自己改掉时，交给服务端。
///
/// 规则（`docs/rules/voice-bookkeeping-session-rules.md`「赞踩和帮忙改进 AI」）：
/// - 「帮忙改进 AI」默认关，按账号记在本机。开着时，点踩的那句、AI 记完 24 小时内用户自己改掉或撤销的那句会交上去；
///   关着时自己改账什么都不交，点踩只交原因，用户当场答应才附上那一句。
/// - 只收出错的，记对的一句都不交；不含图片；账户名、余额、卡号、电话在手机上先遮掉（`AIFeedbackMasker`）。
/// - 不带账号：编号随机生成，只有这台手机知道。关掉开关时，据此请服务端把这台手机交过的句子都删掉。
///
/// 不在改账的地方挂钩子，而是隔一会儿对照一次账本：记下 AI 记完时的样子，和现在的比。
///
/// 点赞踩要跟手，所以点下去只改内存里的这一轮（`AIFeedbackMark`）；存文件在后台，查账本和联网等动画播完再做（`reconcileSoon`）。
@MainActor
@Observable
final class AIFeedbackStore {
    /// 本机记着的内容；还没读过文件时为 nil。
    @ObservationIgnored private var loadedJournal: AIFeedbackJournal?

    /// 本机记着的内容；改动后在后台存文件。界面不直接看它，看 `mark(for:)`，免得动一条全部重画。
    private var journal: AIFeedbackJournal {
        get {
            if let loadedJournal { return loadedJournal }
            let journal = file.load()
            loadedJournal = journal
            return journal
        }
        set {
            loadedJournal = newValue
            writer.save(newValue)
        }
    }

    /// 界面正在用的几轮赞踩，按轮次取。
    @ObservationIgnored private var marks: [UUID: AIFeedbackMark] = [:]

    /// 打开了「帮忙改进 AI」的账号，条目是「服务器地区:用户 ID」。
    private var improveAccounts: Set<String>

    /// 是否正在对照账本、交反馈；同一时刻只有一次。
    @ObservationIgnored private var isReconciling = false

    /// 正在交的时候又有新的动作：这次完了再来一遍。
    @ObservationIgnored private var needsReconcile = false

    /// 等一会儿再对照账本的那一次；又有新的动作时重新等。
    @ObservationIgnored private var scheduledReconcile: Task<Void, Never>?

    private let api: any AIFeedbackSending
    private let file: AIFeedbackJournalFile
    private let writer: AIFeedbackJournalWriter
    private let defaults: UserDefaults
    private let currentOwner: () -> String?
    private let isNetworkAllowed: () -> Bool
    private let now: () -> Date

    /// 保存打开了「帮忙改进 AI」的账号的本机偏好键；以后收集的内容变多时换新键，重新征得同意。
    static let improveStorageKey = "ai.improveAccounts.2026-12"

    /// 点完赞踩、AI 记完一轮后，等这么久再查账本、联网：这时动画早播完了，连着点几下也只交一次。
    static let settleDelay: Duration = .seconds(2)

    /// 作废的旧键：以前只在开发环境有的「帮助改进 AI」，收集的内容不一样，不能当成同意了新的。
    static let retiredStorageKey = "ai.traceConsentUserIDs"

    /// 创建。
    ///
    /// - Parameters:
    ///   - api: 赞踩接口。
    ///   - file: 本机记录存在哪里。
    ///   - defaults: 开关存在哪里。
    ///   - currentOwner: 读取当前登录账号的账号键；没登录为 nil。
    ///   - isNetworkAllowed: 现在能不能联网。
    ///   - now: 时间源。
    init(
        api: any AIFeedbackSending,
        file: AIFeedbackJournalFile = .production,
        defaults: UserDefaults = .standard,
        currentOwner: @escaping () -> String?,
        isNetworkAllowed: @escaping () -> Bool = { true },
        now: @escaping () -> Date = { .now }
    ) {
        self.api = api
        self.file = file
        writer = AIFeedbackJournalWriter(file: file)
        self.defaults = defaults
        self.currentOwner = currentOwner
        self.isNetworkAllowed = isNetworkAllowed
        self.now = now
        improveAccounts = Set(defaults.stringArray(forKey: Self.improveStorageKey) ?? [])
        defaults.removeObject(forKey: Self.retiredStorageKey)
    }

    /// 用登录状态创建。
    ///
    /// - Parameters:
    ///   - authStore: 全局登录状态。
    ///   - isNetworkAllowed: 现在能不能联网。
    convenience init(authStore: AuthStore, isNetworkAllowed: @escaping () -> Bool) {
        self.init(
            api: AIFeedbackAPI { try await authStore.accessTokenForAIService() },
            currentOwner: { authStore.userID.map { ServerRegion.current.accountKey(for: $0) } },
            isNetworkAllowed: isNetworkAllowed
        )
    }

    // MARK: - 开关

    /// 当前账号是否打开了「帮忙改进 AI」；没登录为 false。
    var isImproveEnabled: Bool {
        currentOwner().map(improveAccounts.contains) ?? false
    }

    /// 打开或关闭当前账号的「帮忙改进 AI」；没登录时不做任何事。
    ///
    /// 打开只管之后的，之前的几轮不补交；关掉时请服务端把这台手机交过的句子都删掉。
    ///
    /// - Parameter isEnabled: 是否打开。
    func setImproveEnabled(_ isEnabled: Bool) {
        guard let owner = currentOwner(), isEnabled != improveAccounts.contains(owner) else { return }
        if isEnabled {
            improveAccounts.insert(owner)
        } else {
            improveAccounts.remove(owner)
            withdraw(owner)
        }
        defaults.set(improveAccounts.sorted(), forKey: Self.improveStorageKey)
        if !isEnabled { Task { await syncDeletions() } }
    }

    /// 注销账号前调用：关掉开关，并请服务端删掉这台手机交过的全部反馈。删不成也不拦注销，句子 30 天后自己会删。
    func forgetCurrentAccount() async {
        guard let owner = currentOwner() else { return }
        improveAccounts.remove(owner)
        defaults.set(improveAccounts.sorted(), forKey: Self.improveStorageKey)
        withdraw(owner)
        var next = journal
        next.pendingDeletions += next.records.filter { $0.owner == owner && $0.submitted != nil }.map(\.feedbackID)
        next.records.removeAll { $0.owner == owner }
        journal = next
        syncMarks()
        await syncDeletions()
    }

    // MARK: - 记下一轮

    /// AI 处理完一轮：遮好记在本机。没登录（免费试用）时不记，也就没有赞踩。
    ///
    /// - Parameters:
    ///   - material: 这一轮的材料。
    ///   - container: 本地财务容器，读刚记上的流水。
    ///   - locale: 界面语言。
    func record(_ material: AIFeedbackMaterial, container: ModelContainer, locale: Locale) {
        guard let owner = currentOwner() else { return }
        let context = container.makeManualSaveContext()
        let record = withExtendedLifetime(context) {
            AIFeedbackBuilder.record(
                from: material,
                owner: owner,
                isImproveEnabled: improveAccounts.contains(owner),
                locale: locale,
                // 读不出来时当作没有新记的流水：这一轮照样能点赞踩，只是看不出用户有没有自己改
                transactions: Self.transactions(material.created.map(\.transactionID), in: context) ?? [:]
            )
        }
        var next = journal
        next.records.append(record)
        next.prune(now: now())
        journal = next
        syncMarks()
    }

    /// 用户撤销了一轮。
    ///
    /// - Parameter turnID: 那一轮。
    func noteUndone(turnID: UUID) {
        update(turnID) { $0.isUndone = true }
    }

    /// 账本被换掉、清空，或对话记录被清空：之前的几轮对不上了，不再记着，也不当成用户改过。
    func forgetRecords() {
        journal.records = []
        syncMarks()
    }

    // MARK: - 赞踩

    /// 界面上这一轮的赞踩；没登录、没记着这一轮时为 nil，不显示。
    ///
    /// 可以在画界面时直接取：同一轮总是同一个对象，取它不会让这一屏跟着别的轮次重画。
    ///
    /// - Parameter turnID: 那一轮。
    func mark(for turnID: UUID) -> AIFeedbackMark? {
        guard let record = entry(for: turnID) else { return nil }
        if let mark = marks[turnID] { return mark }
        let mark = AIFeedbackMark(record: record)
        marks[turnID] = mark
        return mark
    }

    /// 当前账号这一轮在本机的记录。
    ///
    /// - Parameter turnID: 那一轮。
    func entry(for turnID: UUID) -> AIFeedbackRecord? {
        guard let owner = currentOwner() else { return nil }
        return journal.records.first { $0.turnID == turnID && $0.owner == owner }
    }

    /// 点赞、点踩，或再点一次取消；换成赞或取消时，之前选的原因和答应附上的句子都作废。
    ///
    /// - Parameters:
    ///   - rating: 赞、踩，取消为 nil。
    ///   - turnID: 那一轮。
    func rate(_ rating: AIFeedbackRating?, turnID: UUID) {
        update(turnID) { record in
            record.rating = rating
            if rating != .down {
                record.reasons = []
                record.isSampleAttached = false
            }
        }
    }

    /// 点踩后选原因，可以选几个；再点一次取消。
    ///
    /// - Parameters:
    ///   - reason: 点的那个原因。
    ///   - turnID: 那一轮。
    func toggleReason(_ reason: AIFeedbackReason, turnID: UUID) {
        update(turnID) { record in
            guard record.rating == .down else { return }
            if let index = record.reasons.firstIndex(of: reason) {
                record.reasons.remove(at: index)
            } else {
                record.reasons.append(reason)
            }
        }
    }

    /// 没打开开关时，点踩后答应附上这一句。
    ///
    /// - Parameter turnID: 那一轮。
    func attachSample(turnID: UUID) {
        update(turnID) { record in
            guard record.rating == .down else { return }
            record.isSampleAttached = true
        }
    }

    // MARK: - 对照账本、交反馈

    /// 过一会儿再对照账本、交反馈；这期间又来一次就重新等。App 退到后台时会马上来一次，不会因为还在等就漏掉。
    ///
    /// - Parameter container: 本地财务容器。
    func reconcileSoon(container: ModelContainer) {
        scheduledReconcile?.cancel()
        scheduledReconcile = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.settleDelay)) != nil, let self else { return }
            // 开始交了就不再让后来的动作取消它，免得交到一半断掉、不知道交成没有
            scheduledReconcile = nil
            await reconcile(container: container)
        }
    }

    /// 对照账本现在的样子，把该交的交上去、该删的删掉；过了 24 小时的最后看一次就不再记着。
    ///
    /// 打开 App、退到后台时马上来一次；又说了一句、点了赞踩时等动画播完再来（`reconcileSoon`）。网络不好没交成的留着，下次再交。
    ///
    /// - Parameter container: 本地财务容器。
    func reconcile(container: ModelContainer) async {
        guard !isReconciling else {
            needsReconcile = true
            return
        }
        isReconciling = true
        defer { isReconciling = false }
        await loadJournal()
        repeat {
            needsReconcile = false
            await syncDeletions()
            await submitChanges(container: container)
        } while needsReconcile
        var next = journal
        if next.prune(now: now()) {
            journal = next
            syncMarks()
        }
    }

    /// 在后台读出本机的记录；启动时先读好，打开聊天页不用等读文件。
    private func loadJournal() async {
        guard loadedJournal == nil else { return }
        let file = file
        let loaded = await Task.detached(priority: .utility) { file.load() }.value
        // 读的时候界面已经先读过、改过了，以那一份为准
        if loadedJournal == nil { loadedJournal = loaded }
    }

    /// 算出该交的，和服务端有的不一样才交。
    private func submitChanges(container: ModelContainer) async {
        guard isNetworkAllowed(), let owner = currentOwner() else { return }
        let records = journal.records.filter { $0.owner == owner }
        guard !records.isEmpty else { return }
        // 先一起算一遍：大多数时候一条要交的都没有，不用逐条去查账本
        let ids = Self.drafts(for: records, container: container).filter(\.isChanged).map(\.record.turnID)
        for id in ids {
            // 上一条在联网，这期间用户可能又点了、又改了账：每条都按最新的重算
            guard currentOwner() == owner,
                  let record = journal.records.first(where: { $0.turnID == id }),
                  let draft = Self.drafts(for: [record], container: container).first, draft.isChanged
            else { continue }
            guard let submission = draft.submission else {
                // 取消了赞踩，也没有别的可说：请服务端删掉
                journal.pendingDeletions.append(record.feedbackID)
                store(id) {
                    $0.submitted = nil
                    $0.feedbackID = UUID()
                }
                await syncDeletions()
                continue
            }
            do {
                try await api.submit(submission)
            } catch {
                continue
            }
            // 等的时候关掉了开关：刚交上去的也要删
            guard submission.sample == nil && submission.correction == nil || isAllowed(turnID: id) else {
                journal.pendingDeletions.append(submission.id)
                await syncDeletions()
                continue
            }
            // 等的时候撤回过、换了编号的，不再记成交过
            guard journal.records.first(where: { $0.turnID == id })?.feedbackID == submission.id else {
                journal.pendingDeletions.append(submission.id)
                await syncDeletions()
                continue
            }
            store(id) { $0.submitted = submission }
            if submission.sample != nil || submission.correction != nil {
                journal.receipts.removeAll { $0.feedbackID == submission.id }
                journal.receipts.append(AIFeedbackReceipt(feedbackID: submission.id, owner: owner, submittedAt: now()))
            }
        }
    }

    /// 一条记录和它现在该交的一份。
    private struct Draft {
        /// 本机的一条。
        let record: AIFeedbackRecord

        /// 该交的；没什么可交的为 nil。
        let submission: AIFeedbackSubmission?

        /// 和服务端有的是不是不一样。
        var isChanged: Bool { submission != record.submitted }
    }

    /// 算出这几条现在该交什么；要对照的流水一次查完。账本读不出来时，要对照的那几条不在结果里，不能当成都删了。
    private static func drafts(for records: [AIFeedbackRecord], container: ModelContainer) -> [Draft] {
        // 没打开「帮忙改进 AI」的几轮不看用户改没改账，也就不用查账本
        let ids = records.filter(\.isImproveEnabled).flatMap { $0.tracked.map(\.transactionID) }
        let context = container.makeManualSaveContext()
        return withExtendedLifetime(context) {
            let found = transactions(ids, in: context)
            var drafts: [Draft] = []
            for record in records {
                var current: [UUID: AIFeedbackSample.Entry] = [:]
                if record.isImproveEnabled {
                    guard let found else { continue }
                    current = AIFeedbackBuilder.currentEntries(of: record, in: found)
                }
                drafts.append(Draft(
                    record: record, submission: AIFeedbackBuilder.submission(for: record, current: current)
                ))
            }
            return drafts
        }
    }

    /// 请服务端删掉攒着的；删不成留着下次。
    private func syncDeletions() async {
        let ids = journal.pendingDeletions
        guard !ids.isEmpty, isNetworkAllowed(), currentOwner() != nil else { return }
        guard (try? await api.delete(ids)) != nil else { return }
        journal.pendingDeletions.removeAll { ids.contains($0) }
    }

    /// 交出去的句子现在还算不算用户同意的：开关还开着，或那一条是当场答应附上的。
    private func isAllowed(turnID: UUID) -> Bool {
        guard let record = journal.records.first(where: { $0.turnID == turnID }) else { return false }
        return record.isImproveEnabled || record.isSampleAttached
    }

    /// 撤回一个账号交过的句子：排进要删的；还记着的几轮之后也不再带句子，点过的赞踩会重新交一份只有选项的。
    private func withdraw(_ owner: String) {
        var next = journal
        next.pendingDeletions += next.receipts.filter { $0.owner == owner }.map(\.feedbackID)
        next.receipts.removeAll { $0.owner == owner }
        for index in next.records.indices where next.records[index].owner == owner {
            next.records[index].isImproveEnabled = false
            next.records[index].isSampleAttached = false
            if next.records[index].submitted?.sample != nil || next.records[index].submitted?.correction != nil {
                next.records[index].submitted = nil
                next.records[index].feedbackID = UUID()
            }
        }
        journal = next
        syncMarks()
    }

    /// 让界面上的几轮跟上现在的记录；不再记着的收起来。
    private func syncMarks() {
        for (turnID, mark) in marks {
            let record = journal.records.first { $0.turnID == turnID }
            mark.update(from: record)
            if record == nil { marks[turnID] = nil }
        }
    }

    /// 改当前账号的一条记录。
    private func update(_ turnID: UUID, _ mutation: (inout AIFeedbackRecord) -> Void) {
        guard entry(for: turnID) != nil else { return }
        store(turnID, mutation)
    }

    /// 改一条记录：存下来，界面上的这一轮跟着变。
    private func store(_ turnID: UUID, _ mutation: (inout AIFeedbackRecord) -> Void) {
        var next = journal
        guard let index = next.records.firstIndex(where: { $0.turnID == turnID }) else { return }
        mutation(&next.records[index])
        marks[turnID]?.update(from: next.records[index])
        journal = next
    }

    /// 按 ID 读流水；账本读不出来时为 nil，和「都删了」区分开。
    private static func transactions(_ ids: [UUID], in context: ModelContext) -> [UUID: AccountTransaction]? {
        guard !ids.isEmpty else { return [:] }
        guard let found = try? context.fetch(FetchDescriptor<AccountTransaction>(
            predicate: #Predicate { ids.contains($0.id) }
        )) else { return nil }
        return Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

extension VoiceSession {
    /// 把每一轮的材料和撤销交给赞踩：又说了一句时，顺带看之前几轮有没有被改掉。
    ///
    /// - Parameters:
    ///   - feedback: 赞踩；预览、测试没有时不接。
    ///   - container: 本地财务容器。
    func observeFeedback(with feedback: AIFeedbackStore?, container: ModelContainer) {
        guard let feedback else { return }
        onTurnMaterial = { [weak self] material in
            feedback.record(material, container: container, locale: self?.locale ?? .current)
            feedback.reconcileSoon(container: container)
        }
        onTurnUndone = { turnID in
            feedback.noteUndone(turnID: turnID)
            feedback.reconcileSoon(container: container)
        }
    }
}
