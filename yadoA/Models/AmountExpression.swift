import Foundation

/// 金额输入框里的简单算式，例如 `28+15` 或 `120÷3`；所有填金额的地方共用（见 `AmountCalculator`），不写入任何数据。
enum AmountExpression {
    /// 键盘上方提供的运算符。
    enum Operator: String, CaseIterable, Identifiable {
        /// 加。
        case add = "+"

        /// 减，显示用减号而不是连字符。
        case subtract = "−"

        /// 乘。
        case multiply = "×"

        /// 除。
        case divide = "÷"

        /// SwiftUI 列表使用符号作为标识。
        var id: String { rawValue }

        /// VoiceOver 朗读的本地化键。
        var accessibilityKey: String {
            switch self {
            case .add: "expense.entry.operator.add"
            case .subtract: "expense.entry.operator.subtract"
            case .multiply: "expense.entry.operator.multiply"
            case .divide: "expense.entry.operator.divide"
            }
        }
    }

    /// 算式里的一个词：数字或运算符。
    private enum Token: Equatable {
        case number(Decimal)
        case operation(Operator)
    }

    /// 文字里是否带运算符；不带时按普通金额处理。
    ///
    /// - Parameter text: 输入框的文字。
    static func containsOperator(_ text: String) -> Bool {
        text.contains { Operator(rawValue: String($0)) != nil }
    }

    /// 在算式末尾加一个运算符；末尾已经是运算符时替换它。
    ///
    /// - Parameters:
    ///   - operation: 要加的运算符。
    ///   - text: 当前文字，使用英文句点。
    /// - Returns: 新的文字；还没有输入数字时返回 `nil`，算式不能以运算符开头。
    static func appending(_ operation: Operator, to text: String) -> String? {
        var result = text
        if let last = result.last, Operator(rawValue: String(last)) != nil {
            result.removeLast()
        }
        guard let last = result.last, last.isNumber else { return nil }
        return result + operation.rawValue
    }

    /// 判断编辑中的文字能否继续作为算式：只有数字、小数点和运算符，每个数字最多 `fractionDigits` 位小数。
    ///
    /// 末尾的运算符和小数点属于合法的编辑中状态；`fractionDigits` 为 0 时不接受小数点。
    ///
    /// - Parameters:
    ///   - text: 输入框的文字，使用英文句点。
    ///   - fractionDigits: 允许的小数位数，取 `BookkeepingCurrency.inputFractionDigits(for:)`；默认是存储精度两位。
    static func isValidInput(_ text: String, fractionDigits: Int = 2) -> Bool {
        var currentDigits: Int?
        var hasDigitInNumber = false
        for character in text {
            if character == "." {
                guard fractionDigits > 0, currentDigits == nil else { return false }
                currentDigits = 0
            } else if character >= "0", character <= "9" {
                hasDigitInNumber = true
                if let digits = currentDigits {
                    guard digits < fractionDigits else { return false }
                    currentDigits = digits + 1
                }
            } else if Operator(rawValue: String(character)) != nil {
                guard hasDigitInNumber else { return false }
                currentDigits = nil
                hasDigitInNumber = false
            } else {
                return false
            }
        }
        return true
    }

    /// 没有小数的币种里，丢掉算式中每个数字的小数点和小数部分；有小数位的币种原样返回。
    ///
    /// 打开一笔带小数的旧金额（例如 12.5）再点运算符时，「12.5+」在无小数币种里是非法输入；
    /// 先过一遍这里变成「12+」，旧金额里的小数就不会卡住算式。
    ///
    /// - Parameters:
    ///   - text: 输入框的文字，使用英文句点。
    ///   - fractionDigits: 允许的小数位数；为 0 时才会丢小数。
    static func droppingFractionDigits(from text: String, fractionDigits: Int) -> String {
        guard fractionDigits == 0 else { return text }
        var result = ""
        var isInFraction = false
        for character in text {
            if character == "." {
                isInFraction = true
                continue
            }
            if Operator(rawValue: String(character)) != nil {
                isInFraction = false
            }
            if !isInFraction {
                result.append(character)
            }
        }
        return result
    }

    /// 计算算式的结果：先乘除后加减，四舍五入到 `fractionDigits` 位小数；末尾多余的运算符忽略。
    ///
    /// - Parameters:
    ///   - text: 算式，使用英文句点。
    ///   - fractionDigits: 结果保留的小数位数；默认是存储精度两位，无小数的币种传 0。
    /// - Returns: 大于零的结果；算式不完整、除以零、溢出或结果不大于零时返回 `nil`。
    static func result(of text: String, fractionDigits: Int = 2) -> Decimal? {
        signedResult(of: text, fractionDigits: fractionDigits).flatMap { $0 > 0 ? $0 : nil }
    }

    /// 计算算式的结果，规则同 `result(of:fractionDigits:)`，但结果可以是零或负数，给余额这类金额用。
    ///
    /// - Parameters:
    ///   - text: 算式，使用英文句点，不带开头的负号。
    ///   - startsNegative: 第一个数前面是否有负号，例如余额 -100 加 30 时算成 -70。
    ///   - fractionDigits: 结果保留的小数位数；默认是存储精度两位，无小数的币种传 0。
    /// - Returns: 算式的结果；算式不完整、除以零或溢出时返回 `nil`。
    static func signedResult(of text: String, startsNegative: Bool = false, fractionDigits: Int = 2) -> Decimal? {
        guard var tokens = tokens(of: text) else { return nil }
        if case .operation? = tokens.last { tokens.removeLast() }
        guard !tokens.isEmpty else { return nil }

        // 先把乘除合并成项，剩下的项只需要加减
        var terms: [(sign: Operator, value: Decimal)] = []
        var pendingSign: Operator = startsNegative ? .subtract : .add
        var index = 0
        while index < tokens.count {
            guard case let .number(number) = tokens[index] else { return nil }
            var value = number
            index += 1
            while index + 1 < tokens.count,
                  case let .operation(operation) = tokens[index],
                  operation == .multiply || operation == .divide,
                  case let .number(right) = tokens[index + 1] {
                guard let combined = calculate(value, operation, right) else { return nil }
                value = combined
                index += 2
            }
            terms.append((pendingSign, value))
            if index < tokens.count {
                guard case let .operation(operation) = tokens[index] else { return nil }
                pendingSign = operation
                index += 1
            }
        }

        var total = Decimal.zero
        for term in terms {
            guard let next = calculate(total, term.sign, term.value) else { return nil }
            total = next
        }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &total, fractionDigits, .plain)
        return rounded
    }

    /// 把结果写成金额字段使用的文字：英文句点、没有多余的零。
    ///
    /// - Parameter amount: 金额。
    static func amountText(_ amount: Decimal) -> String {
        var value = amount
        return NSDecimalString(&value, Locale(identifier: "en_US_POSIX"))
    }

    /// 把使用英文句点的金额或算式换成当前语言的小数点，给直接显示草稿文字的输入框用。
    ///
    /// - Parameters:
    ///   - text: 使用英文句点的文字。
    ///   - decimalSeparator: 当前语言的小数点。
    static func localizedText(_ text: String, decimalSeparator: String) -> String {
        decimalSeparator == "." ? text : text.replacingOccurrences(of: ".", with: decimalSeparator)
    }

    /// 把文字拆成数字和运算符；数字写法不合法时返回 `nil`。
    private static func tokens(of text: String) -> [Token]? {
        var tokens: [Token] = []
        var number = ""
        func flushNumber() -> Bool {
            guard !number.isEmpty else { return true }
            guard let value = Decimal(string: number, locale: Locale(identifier: "en_US_POSIX")) else { return false }
            tokens.append(.number(value))
            number = ""
            return true
        }
        for character in text {
            if let operation = Operator(rawValue: String(character)) {
                guard flushNumber() else { return nil }
                tokens.append(.operation(operation))
            } else {
                number.append(character)
            }
        }
        guard flushNumber() else { return nil }
        return tokens
    }

    /// 计算一步；除不尽时接受精度损失，最后统一四舍五入，溢出和除以零返回 `nil`。
    private static func calculate(_ lhs: Decimal, _ operation: Operator, _ rhs: Decimal) -> Decimal? {
        var left = lhs
        var right = rhs
        var result = Decimal()
        let error = switch operation {
        case .add: NSDecimalAdd(&result, &left, &right, .plain)
        case .subtract: NSDecimalSubtract(&result, &left, &right, .plain)
        case .multiply: NSDecimalMultiply(&result, &left, &right, .plain)
        case .divide: NSDecimalDivide(&result, &left, &right, .plain)
        }
        return error == .noError || error == .lossOfPrecision ? result : nil
    }
}
