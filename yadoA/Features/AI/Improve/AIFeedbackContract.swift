import Foundation

/// 对一轮 AI 结果点赞还是点踩。
nonisolated enum AIFeedbackRating: String, Codable, Equatable, Sendable {
    /// 记得对。
    case up

    /// 哪里不对。
    case down
}

/// 点踩时选的原因，与 yado_ai `voice-session/improve/schemas.ts` 的 `FEEDBACK_REASONS` 一致。
nonisolated enum AIFeedbackReason: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 金额不对。
    case amount

    /// 分类不对。
    case category

    /// 账户不对。
    case account

    /// 日期不对。
    case date

    /// 支出、收入弄反了。
    case direction

    /// 没听懂。
    case misunderstood

    /// 其他。
    case other

    var id: String { rawValue }

    /// 选项文字的本地化 key。
    var titleKey: String { "ai.feedback.reason.\(rawValue)" }
}

/// AI 记完后用户自己动的手。
nonisolated enum AIFeedbackCorrection: String, Codable, Equatable, Sendable {
    /// 改了。
    case edited

    /// 点了撤销。
    case undone

    /// 删了。
    case deleted
}

/// 用户改了哪一项。
nonisolated enum AIFeedbackChangedField: String, Codable, CaseIterable, Sendable {
    /// 金额或币种。
    case amount

    /// 分类。
    case category

    /// 账户。
    case account

    /// 记账日。
    case date

    /// 支出、收入。
    case direction

    /// 备注。
    case note
}

/// 附上的那一句和 AI 的处理结果；账户名、余额、卡号、电话已经在手机上遮掉（见 `AIFeedbackMasker`），不含图片。
nonisolated struct AIFeedbackSample: Codable, Equatable, Sendable {
    /// 当时能选的一个账户；编号只在这一条里有用，不是账本里的真实 ID，也不带余额和卡号。
    nonisolated struct Account: Codable, Equatable, Sendable {
        /// 这一条里的编号，例如 `a1`。
        let id: String

        /// 遮过的名称：机构自带的名称照写，用户自己起的换成「储蓄卡1」这样的叫法。
        let name: String

        /// 账户类型，即 `AccountType.rawValue`。
        let type: String
    }

    /// 当时能选的一个分类。
    nonisolated struct Category: Codable, Equatable, Sendable {
        /// 分类 key。
        let id: String

        /// 分类名称。
        let name: String

        /// 支出还是收入。
        let type: VoiceEntryType
    }

    /// 一笔流水。
    nonisolated struct Entry: Codable, Equatable, Sendable {
        /// 支出还是收入。
        var type: VoiceEntryType

        /// 金额，十进制字符串；外币记账时是原币金额。
        var amount: String

        /// 外币记账时的币种；按账本币种记的为 nil。
        var currency: String?

        /// 分类 key。
        var categoryId: String

        /// 账户在这一条里的编号；没有对应的（新建的、停用的）为 nil。
        var accountId: String?

        /// 记账日 `YYYY-MM-DD`。
        var date: String

        /// 备注。
        var note: String?
    }

    /// 重做一遍要用到的东西。
    nonisolated struct Scene: Codable, Equatable, Sendable {
        /// 界面语言，取值同 `VoiceSessionTurnRequest.locale`。
        var locale: String

        /// 账本币种。
        var currency: String

        /// 说这句话的那天 `YYYY-MM-DD`。
        var today: String

        /// 当时声明的能力。
        var capabilities: [String]

        /// 启用中的账户。
        var accounts: [Account]

        /// 默认记账账户的编号。
        var defaultAccountId: String?

        /// App 自带的分类，加上这几笔用到的自定义分类。
        var categories: [Category]

        /// 上一句；这一句是在回答 AI 的追问时才有。
        var previousText: String?

        /// AI 的追问；这一句是在回答它时才有。
        var question: String?

        /// 用户说的这一句。
        var text: String
    }

    /// 重做一遍要用到的东西。
    var scene: Scene

    /// AI 的回复或追问，里面的数字都遮掉了。
    var reply: String?

    /// AI 记的。
    var entries: [Entry]

    /// 用户改完的样子，和 `entries` 一一对应，删掉的为 nil；没改过、整句撤销的为 nil。
    var corrected: [Entry?]?
}

/// 交给服务端的一条反馈，`POST /v1/yadoa/voice-session/feedback` 的请求体；同一个编号再交时服务端整条换掉。
nonisolated struct AIFeedbackSubmission: Codable, Equatable, Sendable {
    /// 给这一句随机生成的编号：只存在这台手机上，用来改原因和删除。不能用轮次 ID，那个和账号对得上。
    let id: UUID

    /// 赞或踩；只是自己改了、没点赞踩时为 nil。
    var rating: AIFeedbackRating?

    /// 点踩时选的原因。
    var reasons: [AIFeedbackReason]

    /// 用户自己动的手；只有打开了「帮忙改进 AI」才有。
    var correction: AIFeedbackCorrection?

    /// 改了哪几项。
    var changedFields: [AIFeedbackChangedField]

    /// 这一句是怎么输入的。
    var inputSource: VoiceInputSource

    /// 用的模型档位。
    var tier: String

    /// 界面语言。
    var locale: String

    /// 附上的那一句；用户同意了才有。
    var sample: AIFeedbackSample?

    private enum CodingKeys: String, CodingKey {
        case id, rating, reasons, correction, changedFields, inputSource, tier, locale, sample
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // 服务端的 UUID 一律小写
        try container.encode(id.uuidString.lowercased(), forKey: .id)
        // 没点赞踩要写明 null，服务端据此认出是「只是自己改了」
        try container.encode(rating, forKey: .rating)
        try container.encode(reasons, forKey: .reasons)
        try container.encodeIfPresent(correction, forKey: .correction)
        try container.encode(changedFields, forKey: .changedFields)
        try container.encode(inputSource, forKey: .inputSource)
        try container.encode(tier, forKey: .tier)
        try container.encode(locale, forKey: .locale)
        try container.encodeIfPresent(sample, forKey: .sample)
    }
}
