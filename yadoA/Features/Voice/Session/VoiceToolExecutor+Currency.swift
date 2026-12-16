import Foundation

/// 语音工具里的外币：AI 只认出用户说的币种（`currency`），折算由 App 用本机汇率做。
///
/// - 新建：`currency` 为空或等于账本币种时按账本币种记；否则 `amount` 是原币金额，按本机最新汇率折成账本币种。
/// - 修改：`currency` 不出现表示币种不变（只改金额时按记录现在的币种理解，外币记录沿用当初锁定的汇率）；
///   等于账本币种表示改回账本币种；其他代码表示改成这种外币（没给金额时原来的数字按新币种理解）。
/// - 本机没有这种币的汇率时返回 `exchange_rate_unavailable`，什么都不写。
/// 规则见 `docs/rules/multi-currency-rules.md` 和语音会话规则。
extension VoiceToolExecutor {
    /// 新建时用：把金额和币种换成要写入的主货币金额与原币信息。
    ///
    /// - Parameters:
    ///   - amountText: 契约里的金额字符串。
    ///   - currency: AI 给的币种；为空表示账本币种。
    /// - Returns: 主货币金额和原币信息（账本币种时为 `nil`），或错误码。
    func resolvedAmount(
        _ amountText: String,
        currency: String?
    ) -> Result<(amount: Decimal, foreign: ForeignAmount?), VoiceToolErrorCode> {
        switch foreignCode(currency) {
        case let .failure(code):
            return .failure(code)
        case .success(nil):
            guard let amount = Self.amount(from: amountText, fractionDigits: amountFractionDigits) else {
                return .failure(.invalidInput)
            }
            return .success((amount, nil))
        case let .success(code?):
            guard let original = Self.amount(from: amountText, fractionDigits: BookkeepingCurrency.inputFractionDigits(for: code))
            else { return .failure(.invalidInput) }
            guard let rate = latestRate(from: code) else { return .failure(.exchangeRateUnavailable) }
            return converted(original, code: code, rate: rate)
        }
    }

    /// 修改时用：按记录原来的主货币金额和原币信息，算出改完后的主货币金额与原币信息。
    ///
    /// - Parameters:
    ///   - previousAmount: 记录原来的主货币金额。
    ///   - previousForeign: 记录原来的原币信息；普通记录为 `nil`。
    ///   - amountText: 新金额；为空表示不改。
    ///   - currency: 币种的修改；为空表示不改。
    /// - Returns: 改完后的主货币金额和原币信息，或错误码；金额和币种都没改时原样返回。
    func resolvedAmountChange(
        previousAmount: Decimal,
        previousForeign: ForeignAmount?,
        amountText: String?,
        currency: String?
    ) -> Result<(amount: Decimal, foreign: ForeignAmount?), VoiceToolErrorCode> {
        guard amountText != nil || currency != nil else { return .success((previousAmount, previousForeign)) }
        // 改完后用哪种币：没给币种时沿用记录现在的
        let target: String?
        if currency == nil {
            target = previousForeign?.currencyCode
        } else {
            switch foreignCode(currency) {
            case let .failure(code): return .failure(code)
            case let .success(code): target = code
            }
        }
        let typedText = amountText
        guard let target else {
            // 改完是账本币种：没给金额时原来的数字按账本币种理解
            if let typedText {
                guard let amount = Self.amount(from: typedText, fractionDigits: amountFractionDigits) else {
                    return .failure(.invalidInput)
                }
                return .success((amount, nil))
            }
            let reinterpreted = previousForeign?.amount ?? previousAmount
            guard AccountAmountParser.hasCNYPrecision(reinterpreted),
                  amountFractionDigits > 0 || reinterpreted == ForeignAmount.rounded(reinterpreted, fractionDigits: 0)
            else { return .failure(.invalidInput) }
            return .success((reinterpreted, nil))
        }
        let original: Decimal
        if let typedText {
            guard let amount = Self.amount(from: typedText, fractionDigits: BookkeepingCurrency.inputFractionDigits(for: target))
            else { return .failure(.invalidInput) }
            original = amount
        } else {
            original = previousForeign?.amount ?? previousAmount
        }
        // 币种没变时沿用当初锁定的汇率，换了币种才用最新汇率
        let rate: Decimal
        if let previousForeign, previousForeign.currencyCode == target {
            rate = previousForeign.rate
        } else if let latest = latestRate(from: target) {
            rate = latest
        } else {
            return .failure(.exchangeRateUnavailable)
        }
        return converted(original, code: target, rate: rate)
    }

    /// 修改周期记账时用：把金额和币种的修改换成仓库认的形式（金额按改完后的币种，币种带汇率）。
    ///
    /// - Parameters:
    ///   - rule: 要改的规则。
    ///   - amountText: 新金额；为空表示不改。
    ///   - currency: 币种的修改；为空表示不改。
    /// - Returns: 新金额和币种的修改，或错误码。
    func recurringAmountChange(
        of rule: RecurringRule,
        amountText: String?,
        currency: String?
    ) -> Result<(amount: Decimal?, currency: RecurringRuleChange.Clearable<ForeignCurrencySelection>?), VoiceToolErrorCode> {
        let current = rule.foreignAmount
        let currencyChange: RecurringRuleChange.Clearable<ForeignCurrencySelection>?
        let targetCode: String?
        if currency == nil {
            currencyChange = nil
            targetCode = current?.currencyCode
        } else {
            switch foreignCode(currency) {
            case let .failure(code):
                return .failure(code)
            case .success(nil):
                currencyChange = .clear
                targetCode = nil
            case let .success(code?):
                if let current, current.currencyCode == code {
                    currencyChange = nil
                } else if let rate = latestRate(from: code) {
                    currencyChange = .set(ForeignCurrencySelection(currencyCode: code, rate: rate))
                } else {
                    return .failure(.exchangeRateUnavailable)
                }
                targetCode = code
            }
        }
        guard let amountText else { return .success((nil, currencyChange)) }
        let digits = BookkeepingCurrency.inputFractionDigits(for: targetCode ?? currencyCode)
        guard let amount = Self.amount(from: amountText, fractionDigits: digits) else { return .failure(.invalidInput) }
        return .success((amount, currencyChange))
    }

    /// 查询结果里外币记录的原币字段：原币金额（十进制字符串）和大写的原币代码；普通记录都为 `nil`。
    ///
    /// - Parameter foreign: 记录上的原币信息。
    /// - Returns: 原币金额和代码。
    func originalFields(_ foreign: ForeignAmount?) -> (amount: String?, currency: String?) {
        guard let foreign, foreign.currencyCode != currencyCode else { return (nil, nil) }
        return (Self.amountString(foreign.amount), foreign.currencyCode)
    }

    /// 结果卡片里外币记录的金额写法：「€20.00 → $21.63」；普通记录只有主货币金额。
    ///
    /// - Parameters:
    ///   - amount: 主货币金额，可以带负号。
    ///   - foreign: 原币信息。
    /// - Returns: 金额文字。
    func formattedAmount(_ amount: Decimal, foreign: ForeignAmount?) -> String {
        guard let foreign, foreign.currencyCode != currencyCode else { return formattedAmount(amount) }
        let original = foreign.amount.formattedCurrency(locale: locale, currencyCode: foreign.currencyCode)
        return "\(original) → \(formattedAmount(amount))"
    }

    /// AI 给的币种：为空或等于账本币种时是 `nil`（按账本币种记）；格式不对时返回 `invalid_input`。
    private func foreignCode(_ currency: String?) -> Result<String?, VoiceToolErrorCode> {
        guard let currency else { return .success(nil) }
        let code = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard BookkeepingCurrency.isWellFormed(code) else { return .failure(.invalidInput) }
        return .success(code == currencyCode ? nil : code)
    }

    /// 本机最新汇率：1 外币折合多少账本币种。
    private func latestRate(from code: String) -> Decimal? {
        exchangeRate?(code, currencyCode) ?? ExchangeRateStore.shared.rate(from: code, to: currencyCode)
    }

    /// 按汇率折算，折算后舍入成零时按非法金额处理。
    private func converted(
        _ original: Decimal,
        code: String,
        rate: Decimal
    ) -> Result<(amount: Decimal, foreign: ForeignAmount?), VoiceToolErrorCode> {
        guard let foreign = ForeignAmount(amount: original, currencyCode: code, rate: rate) else {
            return .failure(.invalidInput)
        }
        let amount = foreign.convertedAmount(into: currencyCode)
        guard amount > 0 else { return .failure(.invalidInput) }
        return .success((amount, foreign))
    }
}
