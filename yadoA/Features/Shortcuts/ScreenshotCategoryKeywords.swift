import Foundation

/// 本机识别按规则猜分类：页面上写的分类（太笼统的先放着）→ 退款 → 关键词 → 转账、红包归人情 → 太笼统的页面分类 → 平台最常花在哪。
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
    }

    /// 猜一笔花在哪，按可信程度排列；调用方用第一个账本里还有的。
    ///
    /// - Parameters:
    ///   - receipt: 读出的一笔。
    ///   - isVarying: 用户给这个商家来回换过分类（什么都卖的商家）：商家名说明不了买了什么，只看页面上写的分类和商品。
    static func guesses(for receipt: ScreenshotReceipt, isVarying: Bool = false) -> [Guess] {
        let isIncome = receipt.direction == .income
        var keys: [String?] = []
        var vagueKey: String?
        if let platform = receipt.platformCategory {
            let kind: BillImportKind = isIncome ? .income : .expense
            let mapped = BillImportBuiltInFormat.alipayCategoryMap.first { $0.source == platform && $0.kind == kind }
            // 支付宝归「其他」的说明不了什么，接着往下猜
            let key = mapped?.target == "other" ? nil : mapped?.target
            if !isIncome, ScreenshotRulesStore.current.category.vague.contains(platform) {
                vagueKey = key
            } else {
                keys.append(key)
            }
        }
        if isIncome, receipt.isRefund { keys.append("refund") }
        let texts = isVarying ? [receipt.item] : [receipt.merchant, receipt.item, receipt.fullName]
        keys.append(key(for: texts.compactMap { $0 }, isIncome: isIncome))
        if receipt.isTransfer, !isVarying { keys.append(isIncome ? "gifts" : "socialGifts") }
        var guesses = keys.compactMap { $0.map { Guess(key: $0) } }
        // 排在平台前面：页面写着「日用百货」的「美团」多半不是吃的，别按平台归餐饮
        if let vagueKey { guesses.append(Guess(key: vagueKey, isVague: true)) }
        if !isIncome, !isVarying, let platform = platformKey(for: receipt.merchant) {
            guesses.append(Guess(key: platform, isPlatformOnly: true))
        }
        return guesses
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
