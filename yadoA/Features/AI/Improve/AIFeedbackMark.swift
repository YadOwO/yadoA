import Foundation
import Observation

/// 一轮结果上的赞踩，给界面看的那一份。
///
/// 每一轮单独一个对象：点一下只有这一轮的拇指、选项和红圈重画，别的轮次和整个聊天页都不动。
/// 只由 `AIFeedbackStore` 改；界面拿着它读，要改时调 `AIFeedbackStore` 的动作。
@MainActor
@Observable
final class AIFeedbackMark {
    /// 哪一轮。
    let turnID: UUID

    /// 点了赞还是踩；没点为 nil。
    private(set) var rating: AIFeedbackRating?

    /// 点踩时选的原因。
    private(set) var reasons: Set<AIFeedbackReason>

    /// 点踩后要不要问「附上这一句」：打开了「帮忙改进 AI」的不用问，带图片、没有句子可附的也不问。
    private(set) var asksForSample: Bool

    /// 是否答应附上这一句。
    private(set) var isSampleAttached: Bool

    /// 还能不能点；过了 24 小时、账本被换掉或记录被清空后为 false，赞踩收起来。
    private(set) var isActive = true

    /// 按本机的一条记录创建。
    ///
    /// - Parameter record: 本机的一条。
    init(record: AIFeedbackRecord) {
        turnID = record.turnID
        rating = record.rating
        reasons = Set(record.reasons)
        asksForSample = Self.asksForSample(record)
        isSampleAttached = record.isSampleAttached
    }

    /// 跟上本机的记录；没变的不写，免得白白重画。
    ///
    /// - Parameter record: 现在的记录；已经不记着了为 nil。
    func update(from record: AIFeedbackRecord?) {
        guard let record else {
            if isActive { isActive = false }
            return
        }
        if rating != record.rating { rating = record.rating }
        let newReasons = Set(record.reasons)
        if reasons != newReasons { reasons = newReasons }
        let newAsksForSample = Self.asksForSample(record)
        if asksForSample != newAsksForSample { asksForSample = newAsksForSample }
        if isSampleAttached != record.isSampleAttached { isSampleAttached = record.isSampleAttached }
    }

    /// 这几个原因里有没有选中的；没点踩时一律没有。
    ///
    /// - Parameter candidates: 要看的原因。
    func isPicked(anyOf candidates: Set<AIFeedbackReason>) -> Bool {
        rating == .down && !reasons.isDisjoint(with: candidates)
    }

    private static func asksForSample(_ record: AIFeedbackRecord) -> Bool {
        !record.isImproveEnabled && record.sample != nil
    }
}
