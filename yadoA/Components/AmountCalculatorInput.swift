import SwiftUI

/// 金额输入框的算式状态：全 App 能填金额的地方共用，输入框里带运算符时按算式算，结果实时交给草稿。
///
/// 每个金额框各持有一份。输入框显示 `expression ?? 草稿里的金额`，离开输入框时调用 `finish()` 换成结果。
/// 能填负数的「调整余额」正负单独维护，算式放在 `BalanceAdjustmentFlow` 里，不用这个类型。
struct AmountCalculator: Equatable {
    /// 正在输入的算式，例如 `28+15`，使用英文句点；普通金额时为空。
    private(set) var expression: String?

    /// 算式当前的结果；没有算式或算不出来时为空。
    private(set) var result: Decimal?

    /// 正在输入算式但算不出能用的结果（除以零、结果是负数等），这时不能保存。
    var isUnresolved: Bool { expression != nil && result == nil }

    /// 接收输入框的文字，返回要写进草稿的金额。
    ///
    /// - Parameters:
    ///   - input: 输入框当前的文字。
    ///   - decimalSeparator: 当前语言的小数点。
    ///   - fractionDigits: 允许的小数位数，取 `BookkeepingCurrency.inputFractionDigits(for:)`。
    ///   - allowsZero: 结果是 0 时算不算数；期初余额可以是 0，其余金额不行。
    /// - Returns: 使用英文句点的金额文字：没有运算符时是归一后的输入，
    ///   算式算不出结果时是空字符串。写法不合法、这次输入应当忽略时返回 `nil`，原来的算式不变。
    mutating func receive(
        _ input: String,
        decimalSeparator: String,
        fractionDigits: Int,
        allowsZero: Bool = false
    ) -> String? {
        let plain = AccountAmountParser.canonicalized(input, decimalSeparator: decimalSeparator)
        guard AmountExpression.containsOperator(plain) else {
            guard let normalized = AccountAmountParser.normalizedLiveAmountText(
                plain, decimalSeparator: ".", fractionDigits: fractionDigits
            ) else { return nil }
            finish()
            return normalized
        }
        // 无小数的币种里，旧金额带的小数不能卡住算式：先把小数部分丢掉
        let canonical = AmountExpression.droppingFractionDigits(from: plain, fractionDigits: fractionDigits)
        guard AmountExpression.isValidInput(canonical, fractionDigits: fractionDigits) else { return nil }
        expression = canonical
        result = AmountExpression.signedResult(of: canonical, fractionDigits: fractionDigits)
            .flatMap { $0 > 0 || (allowsZero && $0 == 0) ? $0 : nil }
        return result.map { AmountExpression.amountText($0) } ?? ""
    }

    /// 结束算式：输入框换回草稿里的金额。
    mutating func finish() {
        expression = nil
        result = nil
    }
}

extension Binding where Value == AmountCalculator {
    /// 给输入框用的文字：正在输入算式时显示算式，否则显示草稿里的金额；算式的结果实时写回草稿。
    ///
    /// - Parameters:
    ///   - amountText: 草稿里的金额文字；写回时用当前语言的小数点。
    ///   - locale: 决定小数点写法的语言环境。
    ///   - fractionDigits: 允许的小数位数，取 `BookkeepingCurrency.inputFractionDigits(for:)`。
    ///   - allowsZero: 算式结果是 0 时算不算数。
    /// - Returns: 输入框绑定的文字。文字没变时不写回，光是点进输入框不会改掉旧金额。
    func inputText(
        for amountText: Binding<String>,
        locale: Locale,
        fractionDigits: Int,
        allowsZero: Bool = false
    ) -> Binding<String> {
        let decimalSeparator = locale.decimalSeparator ?? "."
        let displayedText = {
            wrappedValue.expression.map {
                AmountExpression.localizedText($0, decimalSeparator: decimalSeparator)
            } ?? amountText.wrappedValue
        }
        return Binding<String>(
            get: displayedText,
            set: { input in
                guard input != displayedText(),
                      let received = wrappedValue.receive(
                          input,
                          decimalSeparator: decimalSeparator,
                          fractionDigits: fractionDigits,
                          allowsZero: allowsZero
                      )
                else { return }
                amountText.wrappedValue = AmountExpression.localizedText(received, decimalSeparator: decimalSeparator)
            }
        )
    }
}

/// 键盘上方的加减乘除，放在 `ToolbarItemGroup(placement: .keyboard)` 里，只在金额框有焦点时显示。
enum AmountOperatorKeys {
    /// 页面刚打开就自动聚焦金额框之前先等一下。
    ///
    /// 页面出现的同一刻就聚焦，键盘会比它上方的工具栏先到，加减乘除和「完成」都不出来，要换个输入框才恢复
    /// （iOS 27.2 模拟器上实测，晚 50 毫秒就正常）。
    ///
    /// - Returns: 可以聚焦时为 `true`；等的时候页面关了为 `false`。
    static func waitBeforeInitialFocus() async -> Bool {
        do {
            try await Task.sleep(for: .milliseconds(150))
            return true
        } catch {
            return false
        }
    }

    /// 四个运算符按钮。
    ///
    /// - Parameters:
    ///   - identifierPrefix: 自动化标识前缀，按钮标识是「前缀-operator-符号」。
    ///   - locale: 朗读文案使用的语言环境。
    ///   - text: 当前金额框的文字；点运算符就是往它末尾加一个符号。
    ///   - onAppend: 加上符号之后调用；自己管选区的输入框要在这里把光标挪到末尾。
    @ViewBuilder
    static func keys(
        identifierPrefix: String,
        locale: Locale,
        text: Binding<String>,
        onAppend: @escaping () -> Void = {}
    ) -> some View {
        ForEach(AmountExpression.Operator.allCases) { operation in
            Button {
                if append(operation, to: text, decimalSeparator: locale.decimalSeparator ?? ".") {
                    onAppend()
                }
            } label: {
                Text(verbatim: operation.rawValue)
                    .font(.title3.weight(.medium))
                    .frame(minWidth: 32)
            }
            .accessibilityLabel(AccountLocalization.string(operation.accessibilityKey, locale: locale))
            .accessibilityIdentifier("\(identifierPrefix)-operator-\(operation.id)")
        }
    }

    /// 往金额框末尾加一个运算符；还没输入数字时什么都不做，返回 `false`。
    private static func append(
        _ operation: AmountExpression.Operator,
        to text: Binding<String>,
        decimalSeparator: String
    ) -> Bool {
        let current = AccountAmountParser.canonicalized(text.wrappedValue, decimalSeparator: decimalSeparator)
        guard let appended = AmountExpression.appending(operation, to: current) else { return false }
        AppHaptics.play(.selection)
        text.wrappedValue = AmountExpression.localizedText(appended, decimalSeparator: decimalSeparator)
        return true
    }
}

/// 金额框下面的「= 结果」小字；没有结果时不占位置。
struct AmountExpressionResult: View {
    @Environment(\.locale) private var locale
    @Environment(\.amountResultScrollProxy) private var scrollProxy

    /// 算式的结果。
    let result: Decimal?

    /// 金额的币种。
    let currencyCode: String

    /// 自动化标识前缀，标识是「前缀-amount-result」。
    let identifierPrefix: String

    /// 和上面的金额对齐：金额居中的地方居中，靠右的地方靠右。
    var alignment: Alignment = .center

    var body: some View {
        if let result {
            Text(verbatim: "= \(result.formattedCurrency(locale: locale, currencyCode: currencyCode))")
                .font(.system(.callout, design: .serif).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: alignment)
                .accessibilityIdentifier("\(identifierPrefix)-amount-result")
                .id(scrollID)
                // 键盘弹着时金额框常常贴着底部的保存栏，结果出现在它下面会被挡住，滚一点露出来
                .onAppear {
                    withAnimation(.easeOut(duration: 0.2)) {
                        scrollProxy?.scrollTo(scrollID)
                    }
                }
        }
    }

    /// 滚动到这一行用的标识。
    private var scrollID: String { "\(identifierPrefix)-amount-result" }
}

extension EnvironmentValues {
    /// 金额框所在页面的滚动控制；页面没加 `revealsAmountResult()` 时为空，结果出现时不滚动。
    @Entry fileprivate var amountResultScrollProxy: ScrollViewProxy?
}

extension View {
    /// 加在金额框所在的 `ScrollView` 上：算式的结果出现时自动滚一点，不让它藏在底部保存栏后面。
    func revealsAmountResult() -> some View {
        ScrollViewReader { proxy in
            environment(\.amountResultScrollProxy, proxy)
        }
    }
}
