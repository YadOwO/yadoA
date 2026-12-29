import Foundation

/// 本机识别按规则猜分类：页面上写的分类（太笼统的、写着「转账红包」的先放着）→ 退款 → 关键词 → 转账、红包归人情 → 太笼统的页面分类 → 平台最常花在哪。
///
/// 只在没记过这个商家时用（`ScreenshotLocalBookkeeper.categoryKey`）；关键词在 `ScreenshotRules.CategoryWords`，顺序就是优先级。
nonisolated enum ScreenshotCategoryKeywords {
    /// 猜出的一个分类。
    nonisolated struct Guess: Equatable, Sendable {
        /// 预置分类 key。
        var key: String
        /// 只凭平台名猜的，记的时候标成猜的。
        var isPlatformOnly = false
        /// 只凭页面上太笼统的分类猜的（「日用百货」）：能问 AI 就问，不能问时按它记，标成猜的。
        var isVague = false
        /// 只凭是转账、红包猜的人情：看得出给了谁、看不出花在哪，能问 AI 就问。
        var isTransferOnly = false

        /// 是不是说不准、有 AI 时该问 AI 的。
        var isUnsure: Bool { isVague || isTransferOnly }
    }

    /// 猜一笔花在哪，按可信程度排列；调用方用第一个账本里还有的。
    ///
    /// - Parameters:
    ///   - receipt: 读出的一笔。
    ///   - isVarying: 用户给这个商家来回换过分类（什么都卖的商家）：商家名说明不了买了什么，只看页面上写的分类和商品。
    static func guesses(for receipt: ScreenshotReceipt, isVarying: Bool = false) -> [Guess] {
        let isIncome = receipt.direction == .income
        var guesses: [Guess] = []
        var vagueKey: String?
        var transferKey = receipt.isTransfer && !isVarying ? (isIncome ? "gifts" : "socialGifts") : nil
        if let platform = receipt.platformCategory {
            let kind: BillImportKind = isIncome ? .income : .expense
            let mapped = BillImportBuiltInFormat.alipayCategoryMap.first { $0.source == platform && $0.kind == kind }
            // 支付宝归「其他」的说明不了什么，接着往下猜
            let key = mapped?.target == "other" ? nil : mapped?.target
            if !isIncome, ScreenshotRulesStore.current.category.vague.contains(platform) {
                vagueKey = key
            } else if platform.contains("转账") {
                transferKey = key ?? transferKey
            } else if let key {
                guesses.append(Guess(key: key))
            }
        }
        if isIncome, receipt.isRefund { guesses.append(Guess(key: "refund")) }
        let texts = isVarying ? [receipt.item] : [receipt.merchant, receipt.item, receipt.fullName]
        // 转给「早餐店」和付给它一样，对上支出关键词就算准；收入的关键词里有「转账」，对上了说明不了什么
        if let matched = Self.key(for: texts.compactMap { $0 }, isIncome: isIncome) {
            guesses.append(Guess(key: matched, isTransferOnly: isIncome && receipt.isTransfer))
        }
        if let transferKey { guesses.append(Guess(key: transferKey, isTransferOnly: true)) }
        // 排在平台前面：页面写着「日用百货」的「美团」多半不是吃的，别按平台归餐饮
        if let vagueKey { guesses.append(Guess(key: vagueKey, isVague: true)) }
        if !isIncome, !isVarying, let platform = platformKey(for: receipt.merchant) {
            guesses.append(Guess(key: platform, isPlatformOnly: true))
        }
        return guesses
    }

    /// 是不是转给个人：页面是转账，对方名字又对不上支出关键词；转给「早餐店」和付给它一样，不算。
    ///
    /// 用户自建的分类名也算关键词，由调用方另外看。
    static func isToPerson(_ receipt: ScreenshotReceipt) -> Bool {
        receipt.isTransferPage && receipt.direction == .expense
            && key(for: [receipt.merchant, receipt.fullName].compactMap { $0 }, isIncome: false) == nil
    }

    /// 商家是不是只写了平台名，是的话按平台最常花在哪猜一个支出分类。
    ///
    /// - Parameter merchant: 商家名。
    /// - Returns: 预置支出分类 key；不是这些平台时为 nil。
    static func platformKey(for merchant: String?) -> String? {
        guard let merchant else { return nil }
        return ScreenshotRulesStore.current.category.platforms
            .first { platform in platform.keywords.contains { merchant.contains($0) } }?.key
    }

    /// 按关键词找预置分类 key；依次看各段文字，先找到的为准。
    ///
    /// - Parameters:
    ///   - texts: 商家、商品说明、收款方全称等，按可信程度排列。
    ///   - isIncome: 是不是收入。
    /// - Returns: 预置分类 key；都对不上时为 nil。
    static func key(for texts: [String], isIncome: Bool) -> String? {
        let words = ScreenshotRulesStore.current.category
        for text in texts where !text.isEmpty {
            for entry in isIncome ? words.income : words.expense
            where entry.keywords.contains(where: { text.localizedCaseInsensitiveContains($0) }) {
                return entry.key
            }
        }
        return nil
    }
}
