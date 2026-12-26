import Foundation

/// 截图记账弹窗的问题。
enum ScreenshotAskerError: Error, Equatable {
    /// 系统没有把弹窗弹出来，用户什么都没看到；要改用别的办法，不能安静结束。
    case notShown
}

/// 截图记账缺信息时怎么问用户：快捷指令里弹系统的选项列表、金额输入框，测试里换成写好的回答。
///
/// 用户关掉弹窗时，两个动作都抛出系统给的错误；弹窗根本没弹出来时抛出 `ScreenshotAskerError.notShown`。
@MainActor
struct ScreenshotAsker {
    /// 弹窗从请求到抛错不到这么久，就当作没弹出来：用户看到弹窗再关掉，至少要等它出现。
    nonisolated static let notShownThreshold: Duration = .milliseconds(500)

    /// 弹一列选项，返回选中的那一项文字；同一次里各项文字不重复。
    let choose: @MainActor (_ question: String, _ options: [String]) async throws -> String

    /// 弹一个数字输入框，返回填的数。
    let enterAmount: @MainActor (_ question: String) async throws -> Double

    /// 没有地方弹窗时用：一问就当作没弹出来，记上的按猜的记，没认出付款信息的交给手动记。
    static let unavailable = ScreenshotAsker(
        choose: { _, _ in throw ScreenshotAskerError.notShown },
        enterAmount: { _ in throw ScreenshotAskerError.notShown }
    )

    /// 一个选项：显示的文字，和选中后代表什么。
    struct Option<Value> {
        /// 显示的文字。
        let label: String

        /// 选中后代表的值。
        let value: Value
    }

    /// 让用户从几个选项里选一个。
    ///
    /// - Parameters:
    ///   - question: 弹窗上的问题。
    ///   - options: 选项，按显示顺序排列。
    /// - Returns: 选中的那一项代表的值。
    /// - Throws: 用户关掉弹窗或弹不出来时抛出系统的错误。
    func pick<Value>(_ question: String, from options: [Option<Value>]) async throws -> Value {
        let labels = Self.uniqueLabels(options.map(\.label))
        let answer = try await choose(question, labels)
        guard let index = labels.firstIndex(of: answer) else { throw CancellationError() }
        return options[index].value
    }

    /// 让用户填一笔的金额；填了零或负数的再问一次。
    ///
    /// - Parameters:
    ///   - question: 弹窗上的问题。
    ///   - currencyCode: 金额的币种，决定保留几位小数。
    /// - Returns: 大于零的金额。
    /// - Throws: 用户关掉弹窗或弹不出来时抛出系统的错误。
    func amount(_ question: String, currencyCode: String) async throws -> Decimal {
        while true {
            let value = try await enterAmount(question)
            if let amount = Self.amount(from: value, currencyCode: currencyCode) { return amount }
        }
    }

    /// 弹一个系统弹窗，分清「没弹出来」和「用户关掉了」。
    ///
    /// 系统弹不出来时马上抛错，和用户关掉弹窗的错误分不开；不分清的话，用户点了选项之后什么都不会发生。
    ///
    /// - Parameters:
    ///   - threshold: 多快抛错算没弹出来；测试可注入。
    ///   - show: 弹窗的动作。
    /// - Returns: 用户的回答。
    /// - Throws: 没弹出来时抛出 `ScreenshotAskerError.notShown`；用户关掉弹窗时照原样抛出系统的错误。
    static func detectingNotShown<Value: Sendable>(
        within threshold: Duration = notShownThreshold,
        _ show: @MainActor () async throws -> Value
    ) async throws -> Value {
        let start = ContinuousClock.now
        do {
            return try await show()
        } catch {
            guard start.duration(to: .now) < threshold else { throw error }
            throw ScreenshotAskerError.notShown
        }
    }

    /// 选项靠文字对回去，文字一样的（例如两张没填尾号的同名银行卡）从第二个起加上序号。
    ///
    /// - Parameter labels: 原来的文字。
    /// - Returns: 互不相同的文字，顺序不变。
    static func uniqueLabels(_ labels: [String]) -> [String] {
        var used: Set<String> = []
        return labels.map { label in
            var unique = label
            var number = 2
            while !used.insert(unique).inserted {
                unique = "\(label) \(number)"
                number += 1
            }
            return unique
        }
    }

    /// 把输入框给的小数换成金额，按币种的小数位四舍五入；不大于零时为 nil。
    ///
    /// - Parameters:
    ///   - value: 用户填的数。
    ///   - currencyCode: 金额的币种。
    /// - Returns: 能记进账本的金额。
    static func amount(from value: Double, currencyCode: String) -> Decimal? {
        guard value.isFinite else { return nil }
        let digits = BookkeepingCurrency.inputFractionDigits(for: currencyCode)
        // 先写成固定小数位的文字再解析，避免 0.1 这类二进制小数带进零头
        return VoiceToolExecutor.amount(from: String(format: "%.\(digits)f", value), fractionDigits: digits)
    }
}
