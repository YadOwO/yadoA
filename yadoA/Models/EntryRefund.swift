import Foundation

/// 一笔支出上记的退款：付了多少、退了多少，都按用户填的币种（外币记录是原币，其余是账本币种）。
///
/// 流水的 `amount`（外币记录还有 `originalAmount`）存的是退款之后实际花的钱，所以余额、统计、预算都不用另外减；
/// 这里的数只用来显示和再次编辑。规则见 `docs/rules/refund-rules.md`。
nonisolated struct EntryRefund: Hashable, Sendable {
    /// 退回来的金额，大于零，不超过 `paidAmount`。
    let amount: Decimal

    /// 退款之前付的金额。
    let paidAmount: Decimal

    /// 两个金额的 ISO 4217 币种代码。
    let currencyCode: String

    /// 是否全退了：这笔算 0 元。
    var isFull: Bool { amount >= paidAmount }

    /// 列表里金额下面的小字：「已退 ¥30.00」，全退时是「已全额退款」。
    ///
    /// - Parameter locale: 语言环境。
    /// - Returns: 本地化的说明。
    @MainActor
    func summaryText(locale: Locale) -> String {
        isFull
            ? AccountLocalization.string("expense.refund.summary.full", locale: locale)
            : AccountLocalization.formatted("expense.refund.summary.format", value: refundedText(locale: locale), locale: locale)
    }

    /// 付了多少，例如「¥100.00」。
    @MainActor
    func paidText(locale: Locale) -> String {
        paidAmount.formattedCurrency(locale: locale, currencyCode: currencyCode)
    }

    /// 退了多少，例如「¥30.00」。
    @MainActor
    func refundedText(locale: Locale) -> String {
        amount.formattedCurrency(locale: locale, currencyCode: currencyCode)
    }
}
