import Foundation

/// 本机已经认准的几项：这张截图交给 AI 时，AI 只补剩下的，写进账本前由这里把认准的盖回去。
///
/// 只在页面读懂了、只是个别项拿不准时才有；没见过的页面、提现、还款、退款时没有，由 AI 整张看。
/// 不靠提示词叮嘱 AI 照抄，也不管服务端是哪个版本，认准的都改不掉。
struct ScreenshotKnownFields: Equatable {
    /// 金额，账本币种。
    var amount: Decimal

    /// 收支方向；说不清时为 nil，由 AI 定。
    var type: VoiceEntryType?

    /// 账户是怎么定的；对不上时为 nil，由 AI 定。只认出了是哪个钱包的页面时，付的可能是里面绑的卡：
    /// 照样记到钱包，标成猜的。账本里还没有那张卡、那个钱包时是「不关联账户」，记上以后要问用户。
    var account: ScreenshotAccountDecision?

    /// 分类；看不出花在哪时为 nil，由 AI 定。
    var categoryKey: String?

    /// 商家或对方，用作备注：和本机直接记的一样，「记住的习惯」下次才对得上。
    var merchant: String?

    /// 截图里写的付款方式。
    var paymentMethod: String?

    /// 页面上写的记账日 `YYYY-MM-DD`；没写时为 nil。
    var date: String?

    /// 是不是转给个人，见 `BookkeepingHabit.isPerson`。
    var isToPerson = false

    /// 用认准的几项盖住 AI 给的参数。
    ///
    /// - Parameter input: AI 给的新增流水。
    /// - Returns: 认准的几项换成本机的、其余照 AI 的。
    func applied(to input: VoiceCreateTransactionInput) -> VoiceCreateTransactionInput {
        var result = input
        var guessed = input.inferredFields
        func settle(_ field: VoiceInferredField) { guessed.removeAll { $0 == field } }

        result.amount = NSDecimalNumber(decimal: amount).stringValue
        result.currency = nil
        settle(.amount)
        if let type {
            // AI 把方向看反了，它按那个方向挑的分类就对不上了
            if type != input.type, categoryKey == nil {
                result.categoryId = BookkeepingCategoryKey.other
                result.suggestedCategoryName = nil
                settle(.category)
                guessed.append(.category)
            }
            result.type = type
            settle(.type)
        }
        if let account, let accountID = account.accountID {
            result.accountId = accountID.uuidString
            settle(.account)
            if account.isGuessed { guessed.append(.account) }
        }
        if let categoryKey {
            result.categoryId = categoryKey
            result.suggestedCategoryName = nil
            settle(.category)
        }
        if let merchant { result.note = merchant }
        if let paymentMethod { result.paymentMethod = paymentMethod }
        if let date { result.date = date }
        result.inferredFields = guessed
        return result
    }

    /// 把 AI 这一步要做的事收成只记这一笔：本机认准了页面上只有一笔，多记的、转账、改账户都不要。
    ///
    /// - Parameters:
    ///   - calls: AI 这一步的全部操作。
    ///   - isRecorded: 这一轮前面是不是已经记上了；记上了就什么都不再做。
    /// - Returns: 盖好认准几项的一笔；AI 没有要记的为空。
    func reconciled(_ calls: [VoiceToolCall], isRecorded: Bool) -> [VoiceToolCall] {
        guard !isRecorded else { return [] }
        let creations = calls.compactMap { call -> (id: String, input: VoiceCreateTransactionInput)? in
            guard case let .createTransaction(id, input) = call else { return nil }
            return (id, input)
        }
        // AI 拆成几笔时，用金额对得上的那笔的分类
        let match = creations.first { Decimal(string: $0.input.amount, locale: Locale(identifier: "en_US_POSIX")) == amount }
        guard let chosen = match ?? creations.first else { return [] }
        return [.createTransaction(id: chosen.id, input: applied(to: chosen.input))]
    }
}
