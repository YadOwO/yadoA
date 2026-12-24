import Foundation
import os

/// AI 刚处理完的一轮留下的材料；由 `VoiceSession` 在一轮结束时交出，只在内存里用一下就遮掉。
struct AIFeedbackMaterial {
    /// 这一轮的标识（`VoiceSession.Turn.id`），只在本机用。
    let turnID: UUID

    /// 这一轮发出的时刻。
    let createdAt: Date

    /// 用户说的话；只发图片时为空。
    let text: String

    /// 是否带图片；带图片的不留句子。
    let hasImages: Bool

    /// 上一句；这一句是在回答 AI 的追问时才有。
    let previousText: String?

    /// AI 的追问；这一句是在回答它时才有。
    let question: String?

    /// AI 的回复或追问。
    let reply: String?

    /// 这一轮第一次发出的请求：当时的账户、分类、日期都在里面。
    let request: VoiceSessionTurnRequest

    /// 这一句怎么输入的。
    let source: VoiceInputSource

    /// 这一句用的档位。
    let tier: AIModelTier

    /// 新记上的流水：流水 ID 和 AI 给的参数，按记的先后。
    let created: [(transactionID: UUID, input: VoiceCreateTransactionInput)]
}

/// 本机记着的一轮：用来显示赞踩，和 24 小时内看用户有没有自己改掉。
///
/// 句子写进来之前已经遮过；只存在这台手机上，过期就删，见 `AIFeedbackJournal`。
nonisolated struct AIFeedbackRecord: Codable, Equatable, Identifiable, Sendable {
    /// AI 新记的一笔：当时的样子和它在账本里的编号。
    nonisolated struct TrackedEntry: Codable, Equatable, Sendable {
        /// 账本里的流水 ID，只在本机用，不交出去。
        let transactionID: UUID

        /// AI 记完时的样子，和现在的比。
        var baseline: AIFeedbackSample.Entry

        /// AI 建议新建的分类；用户点了新建、挪过去不算改错。
        var suggestedCategoryName: String?
    }

    /// 这一轮的标识。
    let turnID: UUID

    /// 交出去时用的编号，随机生成，和 `turnID` 没有关系；撤回以后换新的，免得晚到的删除把重新交的也删了。
    var feedbackID: UUID

    /// 属于哪个账号（`ServerRegion.accountKey(for:)`）；换了账号不交别人的。
    let owner: String

    /// 这一轮发出的时刻。
    let createdAt: Date

    /// 这一轮发出时「帮忙改进 AI」是不是开着；开着才会把用户自己改掉的交上去，后来才打开的不补交，关掉时一起改成 false。
    var isImproveEnabled: Bool

    /// 这一句怎么输入的。
    let inputSource: VoiceInputSource

    /// 用的档位。
    let tier: String

    /// 界面语言。
    let locale: String

    /// 遮过的句子；带图片的为 nil。
    let sample: AIFeedbackSample?

    /// 真实账户 ID 到 `sample` 里编号的对应，只在本机用。
    let accountAliases: [String: String]

    /// 当时把哪些账户名换成了什么；用户后来改的备注照样换，只在本机用。
    let replacements: [AIFeedbackMasker.Replacement]

    /// 用户自己建的分类；交出去时只带用到的，只在本机用。
    let customCategories: [AIFeedbackSample.Category]

    /// AI 新记的几笔。
    var tracked: [TrackedEntry]

    /// 用户点了赞还是踩。
    var rating: AIFeedbackRating?

    /// 点踩时选的原因。
    var reasons: [AIFeedbackReason] = []

    /// 没打开「帮忙改进 AI」时，用户当场答应附上这一句。
    var isSampleAttached = false

    /// 是否点了撤销。
    var isUndone = false

    /// 服务端现在有的那一份；没交过为 nil。和要交的一样时不再交。
    var submitted: AIFeedbackSubmission?

    var id: UUID { turnID }
}

/// 交过、服务端还可能留着句子的一条：关掉「帮忙改进 AI」时据此请服务端删掉。
nonisolated struct AIFeedbackReceipt: Codable, Equatable, Sendable {
    /// 交出去时用的编号。
    let feedbackID: UUID

    /// 属于哪个账号。
    let owner: String

    /// 交的时刻。
    let submittedAt: Date
}

/// 本机记着的全部内容。
nonisolated struct AIFeedbackJournal: Codable, Equatable, Sendable {
    /// 一轮记多久：能点赞踩、自己改了算「刚记完就改」都是这么久。
    static let recordLifetime: TimeInterval = 24 * 60 * 60

    /// 服务端留句子留多久，回执也记这么久；与 yado_ai 的 `SAMPLE_RETENTION_DAYS` 一致。
    static let receiptLifetime: TimeInterval = 30 * 24 * 60 * 60

    /// 最多记几轮，超出时丢最早的。
    static let maxRecords = 60

    /// 记着的几轮，旧的在前。
    var records: [AIFeedbackRecord] = []

    /// 交过的回执。
    var receipts: [AIFeedbackReceipt] = []

    /// 等着请服务端删掉、还没删成的编号；网络不好时留着下次再删。
    var pendingDeletions: [UUID] = []

    /// 去掉过期的。
    ///
    /// - Parameter now: 当前时刻。
    /// - Returns: 是否去掉了什么。
    @discardableResult
    mutating func prune(now: Date) -> Bool {
        let countBefore = records.count + receipts.count
        records.removeAll { now.timeIntervalSince($0.createdAt) >= Self.recordLifetime }
        if records.count > Self.maxRecords {
            records.removeFirst(records.count - Self.maxRecords)
        }
        receipts.removeAll { now.timeIntervalSince($0.submittedAt) >= Self.receiptLifetime }
        return records.count + receipts.count != countBefore
    }
}

/// 把 `AIFeedbackJournal` 存成一个文件：放在应用支持目录，不进 iCloud 备份，重启后第一次解锁前读不到。
nonisolated struct AIFeedbackJournalFile: Sendable {
    /// 保存位置；为 nil 时只留在内存里（测试、预览）。
    let url: URL?

    /// App 用的保存位置。
    static let production = AIFeedbackJournalFile(
        url: URL.applicationSupportDirectory.appending(path: "AIFeedback/journal.json")
    )

    /// 读出来；没有或读不懂时为空的。
    func load() -> AIFeedbackJournal {
        guard let url, let data = try? Data(contentsOf: url) else { return AIFeedbackJournal() }
        return (try? JSONDecoder().decode(AIFeedbackJournal.self, from: data)) ?? AIFeedbackJournal()
    }

    /// 写进去；写不成只影响赞踩，不影响记账，所以不向外抛错。
    ///
    /// - Parameter journal: 要存的内容。
    func save(_ journal: AIFeedbackJournal) {
        guard var url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(journal).write(
                to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            // 存不下时这几轮只在这次打开期间有效
        }
    }
}

/// 在后台按先后存 `AIFeedbackJournal`：点一下就存一次，编码和写文件都不占主线程。连着存几次时只写最新的一份。
nonisolated final class AIFeedbackJournalWriter: Sendable {
    /// 存到哪里。
    private let file: AIFeedbackJournalFile

    /// 等着写的最新一份；写完为 nil。
    private let pending = OSAllocatedUnfairLock<AIFeedbackJournal?>(initialState: nil)

    /// 一份写完才写下一份，旧的不会盖掉新的。
    private let queue = DispatchQueue(label: "ai.feedback.journal", qos: .utility)

    /// 创建。
    ///
    /// - Parameter file: 存到哪里。
    init(file: AIFeedbackJournalFile) {
        self.file = file
    }

    /// 排队存一份，马上返回。
    ///
    /// - Parameter journal: 要存的内容。
    func save(_ journal: AIFeedbackJournal) {
        guard file.url != nil else { return }
        pending.withLock { $0 = journal }
        queue.async { [self] in
            let next = pending.withLock { value in
                defer { value = nil }
                return value
            }
            if let next { file.save(next) }
        }
    }

    /// 等排着队的都写完；给测试用。
    func flush() {
        queue.sync {}
    }
}
