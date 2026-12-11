import Foundation

/// 外币账户的余额折成主货币：总资产、净资产、净资产走势和资产分析都按今天的汇率折算后再加。
///
/// 外币账户的余额按它自己的币种记（`Account.balanceCurrencyCode`），只有加总、比较时才折算；
/// 折算结果按主货币的小数位四舍五入。本机还没有这种币的汇率时折不了，由调用方决定怎么提示。
/// 规则见 `docs/rules/multi-currency-rules.md`。
enum AccountBalanceConversion {
    /// 一笔按某币种记的金额折成主货币。
    ///
    /// - Parameters:
    ///   - amount: 金额，可以为负。
    ///   - currencyCode: 金额的币种。
    ///   - mainCurrencyCode: 主货币代码。
    ///   - rate: 查汇率：1 外币折合多少主货币。
    /// - Returns: 主货币金额；币种就是主货币时原样返回，没有汇率时为 `nil`。
    static func mainAmount(
        _ amount: Decimal,
        currencyCode: String,
        mainCurrencyCode: String,
        rate: (_ from: String) -> Decimal?
    ) -> Decimal? {
        guard currencyCode != mainCurrencyCode else { return amount }
        guard let rate = rate(currencyCode), rate > 0 else { return nil }
        return ForeignAmount.converting(amount, rate: rate, into: mainCurrencyCode)
    }

    /// 账户余额折成主货币：普通账户原样返回，外币账户按汇率折算。
    ///
    /// - Parameters:
    ///   - account: 账户。
    ///   - mainCurrencyCode: 主货币代码。
    ///   - rate: 查汇率：1 外币折合多少主货币。
    /// - Returns: 主货币金额；外币账户没有汇率时为 `nil`。
    static func mainBalance(
        of account: Account,
        mainCurrencyCode: String,
        rate: (_ from: String) -> Decimal?
    ) -> Decimal? {
        mainAmount(account.balance, currencyCode: account.balanceCurrencyCode, mainCurrencyCode: mainCurrencyCode, rate: rate)
    }

    /// 外币账户余额下面的小字「≈ ¥3,580.00」；普通账户或没有汇率时为 `nil`。
    ///
    /// - Parameters:
    ///   - account: 账户。
    ///   - mainCurrencyCode: 主货币代码。
    ///   - locale: 金额格式的语言环境。
    ///   - rate: 查汇率：1 外币折合多少主货币。
    /// - Returns: 折算说明。
    static func approximateText(
        for account: Account,
        mainCurrencyCode: String,
        locale: Locale,
        rate: (_ from: String) -> Decimal?
    ) -> String? {
        guard account.isForeignCurrency,
              let converted = mainBalance(of: account, mainCurrencyCode: mainCurrencyCode, rate: rate)
        else { return nil }
        return "≈ \(converted.formattedCurrency(locale: locale, currencyCode: mainCurrencyCode))"
    }
}
