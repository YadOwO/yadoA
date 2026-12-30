import Foundation
import Testing
@testable import yadoA

/// 各个金额框共用的算式状态。
@Suite("金额框的算式")
@MainActor
struct AmountCalculatorTests {
    @Test("带运算符时返回结果，没有运算符时原样返回并结束算式")
    func receivesExpressionAndPlainText() {
        var calculator = AmountCalculator()
        let sum = calculator.receive("28+15", decimalSeparator: ".", fractionDigits: 2)
        #expect(sum == "43")
        #expect(calculator.expression == "28+15")
        #expect(calculator.result == 43)

        let plain = calculator.receive("28", decimalSeparator: ".", fractionDigits: 2)
        #expect(plain == "28")
        #expect(calculator.expression == nil)
        #expect(calculator.result == nil)
    }

    @Test("用逗号作小数点的语言也能算")
    func acceptsCommaSeparator() {
        var calculator = AmountCalculator()
        let sum = calculator.receive("1,5+2", decimalSeparator: ",", fractionDigits: 2)
        #expect(sum == "3.5")
        #expect(AmountExpression.localizedText("3.5", decimalSeparator: ",") == "3,5")
    }

    @Test("不合法的输入被忽略，原来的算式不变")
    func ignoresInvalidInput() {
        var calculator = AmountCalculator()
        _ = calculator.receive("28+15", decimalSeparator: ".", fractionDigits: 2)
        let rejected = calculator.receive("28+15.123", decimalSeparator: ".", fractionDigits: 2)
        #expect(rejected == nil)
        #expect(calculator.expression == "28+15")
    }

    @Test("结果是零只有允许时才算数，负数都不算")
    func handlesZeroAndNegative() {
        var calculator = AmountCalculator()
        let zero = calculator.receive("5−5", decimalSeparator: ".", fractionDigits: 2)
        #expect(zero == "")
        #expect(calculator.isUnresolved)

        let allowedZero = calculator.receive("5−5", decimalSeparator: ".", fractionDigits: 2, allowsZero: true)
        #expect(allowedZero == "0")
        #expect(!calculator.isUnresolved)

        let negative = calculator.receive("5−9", decimalSeparator: ".", fractionDigits: 2, allowsZero: true)
        #expect(negative == "")
        #expect(calculator.isUnresolved)
    }

    @Test("没有小数的币种里，旧金额的小数不会卡住算式")
    func dropsFractionForZeroDigitCurrency() {
        var calculator = AmountCalculator()
        let sum = calculator.receive("12.5+3", decimalSeparator: ".", fractionDigits: 0)
        #expect(sum == "15")
        #expect(calculator.expression == "12+3")
    }
}
