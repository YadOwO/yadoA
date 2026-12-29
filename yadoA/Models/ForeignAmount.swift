import Foundation

/// 一笔外币记录的原币信息：原币金额、原币币种，以及记账那一刻锁定的汇率。
///
/// 外币记账的做法是「一笔记两个数」：记录自己的 `amount` 永远是主货币（账本币种）金额，余额、统计、
/// 搜索都只用它；这里的原币信息只用来显示，以及改原币金额时按锁定的汇率重算主货币金额。
/// 汇率的意思是「1 原币 = 多少主货币」。规则见 `docs/rules/multi-currency-rules.md`。
nonisolated struct ForeignAmount: Hashable, Sendable {
    /// 大于零的原币金额，最多两位小数（无小数的币种是整数）；全额退款的支出是 0。
    let amount: Decimal

    /// 原币的 ISO 4217 代码，和主货币不同。
    let currencyCode: String

    /// 1 原币折合多少主货币，大于零，最多 `rateSignificantDigits` 位有效数字。
    let rate: Decimal

    /// 汇率保留的有效数字位数。手改主货币金额时汇率由「主货币金额 ÷ 原币金额」反算，
    /// 位数留够才能保证再乘回去时四舍五入得到同一个主货币金额。
    static let rateSignificantDigits = 12

    /// 校验三个持久化字段，任何一个缺失或不合法时返回 `nil`（当作普通的主货币记录）。
    ///
    /// - Parameters:
    ///   - amount: 原币金额，必须大于零。
    ///   - currencyCode: 原币代码，必须是三位大写字母。
    ///   - rate: 汇率，必须大于零。
    ///   - allowsZero: 原币金额能不能是 0；只有全额退款的支出传 `true`。
    init?(amount: Decimal?, currencyCode: String?, rate: Decimal?, allowsZero: Bool = false) {
        guard let amount, amount > 0 || (allowsZero && amount == 0),
              let currencyCode, BookkeepingCurrency.isWellFormed(currencyCode),
              let rate, rate > 0
        else { return nil }
        self.amount = amount
        self.currencyCode = currencyCode
        self.rate = Self.roundedRate(rate)
    }

    /// 按锁定的汇率折成主货币金额，四舍五入到主货币的输入小数位（日元、韩元取整）。
    ///
    /// - Parameter mainCurrencyCode: 主货币代码，决定保留几位小数。
    /// - Returns: 主货币金额；原币金额和汇率都大于零，但结果太小时可能舍入成零，调用方要检查。
    func convertedAmount(into mainCurrencyCode: String) -> Decimal {
        Self.converting(amount, rate: rate, into: mainCurrencyCode)
    }

    /// 用户手改主货币金额后的原币信息：原币金额不变，汇率按「主货币金额 ÷ 原币金额」反算。
    ///
    /// - Parameter convertedAmount: 用户填的主货币金额，必须大于零。
    /// - Returns: 换了汇率的原币信息；金额不合法时返回 `nil`。
    func replacingConvertedAmount(_ convertedAmount: Decimal) -> ForeignAmount? {
        guard let rate = Self.rate(from: amount, to: convertedAmount) else { return nil }
        return ForeignAmount(amount: amount, currencyCode: currencyCode, rate: rate)
    }

    /// 按汇率把一笔原币金额折成主货币金额，四舍五入到主货币的输入小数位。
    ///
    /// - Parameters:
    ///   - amount: 原币金额。
    ///   - rate: 1 原币折合多少主货币。
    ///   - mainCurrencyCode: 主货币代码。
    /// - Returns: 主货币金额。
    static func converting(_ amount: Decimal, rate: Decimal, into mainCurrencyCode: String) -> Decimal {
        rounded(amount * rate, fractionDigits: BookkeepingCurrency.inputFractionDigits(for: mainCurrencyCode))
    }

    /// 由原币金额和主货币金额反算汇率。
    ///
    /// - Parameters:
    ///   - originalAmount: 原币金额，必须大于零。
    ///   - convertedAmount: 主货币金额，必须大于零。
    /// - Returns: 保留 `rateSignificantDigits` 位有效数字的汇率；任一金额不大于零时为 `nil`。
    static func rate(from originalAmount: Decimal, to convertedAmount: Decimal) -> Decimal? {
        guard originalAmount > 0, convertedAmount > 0 else { return nil }
        return roundedRate(convertedAmount / originalAmount)
    }

    /// 把汇率保留到 `rateSignificantDigits` 位有效数字，避免除法产生的超长小数进库和同步内容。
    ///
    /// - Parameter rate: 原始汇率，必须大于零；不大于零时原样返回。
    /// - Returns: 四舍五入后的汇率。
    static func roundedRate(_ rate: Decimal) -> Decimal {
        guard rate > 0 else { return rate }
        let magnitude = Int((log10(NSDecimalNumber(decimal: rate).doubleValue)).rounded(.down))
        // 有效数字从数量级那一位往右数，例如 0.00006150 的数量级是 -5，保留到小数点后 16 位
        let scale = max(0, rateSignificantDigits - 1 - magnitude)
        return rounded(rate, fractionDigits: scale)
    }

    /// 四舍五入（五入远离零）到指定小数位。
    ///
    /// - Parameters:
    ///   - value: 原始值。
    ///   - fractionDigits: 保留的小数位数。
    /// - Returns: 舍入后的值。
    static func rounded(_ value: Decimal, fractionDigits: Int) -> Decimal {
        var source = value
        var result = Decimal()
        NSDecimalRound(&result, &source, fractionDigits, .plain)
        return result
    }
}

/// 记账表单里选的外币：币种，以及本机算出来的或用户填的汇率。
///
/// 汇率为空表示本机还没有这个币种的汇率（例如第一次打开就没网），用户要自己填主货币金额才能保存。
nonisolated struct ForeignCurrencySelection: Hashable, Sendable {
    /// 原币的 ISO 4217 代码，和主货币不同。
    var currencyCode: String

    /// 1 原币折合多少主货币；为空时还不能保存。
    var rate: Decimal?

    /// 已有的原币信息对应的选择，编辑旧记录时用。
    ///
    /// - Parameter foreign: 记录上的原币信息。
    init(_ foreign: ForeignAmount) {
        currencyCode = foreign.currencyCode
        rate = foreign.rate
    }

    /// 成员逐一初始化。
    init(currencyCode: String, rate: Decimal?) {
        self.currencyCode = currencyCode
        self.rate = rate
    }

    /// 配上原币金额后的原币信息；没有汇率或金额不合法时为 `nil`。
    ///
    /// - Parameters:
    ///   - amount: 表单里填的原币金额；有退款时是退款之后的。
    ///   - allowsZero: 原币金额能不能是 0；只有全额退款的支出传 `true`。
    /// - Returns: 可以保存的原币信息。
    func foreignAmount(amount: Decimal?, allowsZero: Bool = false) -> ForeignAmount? {
        ForeignAmount(amount: amount, currencyCode: currencyCode, rate: rate, allowsZero: allowsZero)
    }
}

extension ForeignAmount {
    /// 把一笔收支对到外币账户上：返回按账户币种记的原币信息，主货币金额不变。
    ///
    /// 外币账户的余额按它自己的币种增减，所以记在它上面的收支必须带着账户币种的原币。
    /// 记账表单会把币种锁成账户的币种，不需要这一步；语音、周期记账（规则的币种和账户不同）等没锁币种的入口靠它补：
    /// - 原币已经是账户币种：原样返回。
    /// - 按主货币记的：主货币金额按本机汇率折成账户币种。
    /// - 原币是第三种币：原币金额按本机汇率折成账户币种（第三种币的原币不再保留）。
    /// 锁定的汇率按「主货币金额 ÷ 账户币种金额」反算，乘回去正好是原来的主货币金额。
    /// - Parameters:
    ///   - mainAmount: 收支的主货币金额，大于零。
    ///   - foreign: 收支原来的原币信息；按主货币记的为 `nil`。
    ///   - accountCurrencyCode: 外币账户的币种。
    ///   - mainCurrencyCode: 主货币代码。
    ///   - rate: 查汇率，1 `from` 折合多少 `to`。
    /// - Returns: 账户币种的原币信息；缺汇率、或折算后舍入成零时为 `nil`。
    static func fitted(
        mainAmount: Decimal,
        foreign: ForeignAmount?,
        accountCurrencyCode: String,
        mainCurrencyCode: String,
        rate: (_ from: String, _ to: String) -> Decimal?
    ) -> ForeignAmount? {
        if let foreign, foreign.currencyCode == accountCurrencyCode { return foreign }
        let sourceCode = foreign?.currencyCode ?? mainCurrencyCode
        let sourceAmount = foreign?.amount ?? mainAmount
        guard let crossRate = rate(sourceCode, accountCurrencyCode), crossRate > 0 else { return nil }
        let accountAmount = rounded(
            sourceAmount * crossRate,
            fractionDigits: BookkeepingCurrency.inputFractionDigits(for: accountCurrencyCode)
        )
        guard let lockedRate = Self.rate(from: accountAmount, to: mainAmount) else { return nil }
        return ForeignAmount(amount: accountAmount, currencyCode: accountCurrencyCode, rate: lockedRate)
    }
}
