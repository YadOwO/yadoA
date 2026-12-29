import Foundation

/// 从付款截图的文字里读出的一笔。
nonisolated struct ScreenshotReceipt: Equatable, Sendable {
    /// 收支方向；本机识别不能用 App 的 `BookkeepingEntryType`（它的 Equatable 属于主线程），单独列一份。
    nonisolated enum Direction: Equatable, Sendable {
        case expense
        case income
    }

    /// 收支方向：金额带负号或没带符号的付款是支出，带正号、收款、退款是收入。
    var direction: Direction

    /// 收支方向是不是没看准：金额没带正负号，页面上的字样又说不清钱是进来还是出去。记的时候先按 `direction`，再问用户。
    var isDirectionUncertain: Bool

    /// 大于零的金额：页面上的人民币金额，或用户自己填的账本币种金额。
    var amount: Decimal

    /// 这笔的商家或对方，用作备注：金额上方的名字、「待某某确认收款」里的人、「收款方」一栏；遮了的「(**红)」去掉。
    var merchant: String?

    /// 「收款方全称」「商户全称」，只用来猜分类。
    var fullName: String?

    /// 「商品说明」「商品」「转账说明」，只用来猜分类。
    var item: String?

    /// 「付款方式」「支付方式」「交易方式」一栏，例如「招商银行信用卡(4412)」「零钱」，用来对账户。
    var paymentMethod: String?

    /// 页面上写的分类，例如支付宝的「账单分类：餐饮美食」。
    var platformCategory: String?

    /// 「支付时间」等读出的记账日 `YYYYMMDD`；没有时为 nil，按今天记。
    var transactionDay: Int?

    /// 是不是转账、红包这类给人的钱。
    var isTransfer: Bool

    /// 是不是退款。
    var isRefund: Bool
}

/// 本机规则拿不准、要交给 AI 的原因。
nonisolated enum ScreenshotLocalDoubt: String, Equatable, Sendable {
    /// 没有付款字样、没付成，或文字读不出来。
    case notPaymentPage
    /// 提现、还款、退款这类，规则处理不了。
    case unsupported
    /// 主金额不明显，或有好几个。
    case amount
    /// 说不清是付出去还是收进来。
    case direction
    /// 没读出商家。
    case merchant
    /// 付款方式对不上账户，也认不出是哪个 App。
    case account
    /// 看不出花在哪。
    case category
    /// 用户写了「给 AI 的补充」，只有 AI 看得懂。
    case note
    /// 没记成：缺汇率、保存出错。
    case notSaved
}

/// 按固定规则读微信、支付宝等付款结果页和账单详情页。
///
/// 只看文字和位置，不认哪个 App：
/// - 金额是页面上字最大、只写着金额（「¥25.00」「-14.90」）的那段，比别的字至少大一半，广告里的「10元」字小，不会被当成金额；
/// - 「付款方式」「支付时间」这类标签，值在同一行右边；
/// - 商家是金额正上方居中的那段字（跳过「支付成功」这类状态）。
/// 页面上没有付款字样、或者写着失败、关闭的，不当付款页，返回 nil。
nonisolated enum ScreenshotReceiptParser {
    /// 页面上的一栏。
    nonisolated enum Field: Equatable, Sendable {
        case merchant
        case fullName
        case payment
        case time
        case item
        case category
        case amount
    }

    /// 顶部状态栏（时间、信号、电量）大致的下沿，在它上面的字都不看。
    static let statusBarBottom = 0.06

    /// 金额的字至少要比页面上字的中位数大多少倍，才算这一页的主金额。
    static let heroAmountScale = 1.5

    /// 付款页上一定会有的字样，一个都没有的截图不当付款页。
    static let pageMarkers = [
        "支付成功", "付款成功", "交易成功", "转账成功", "收款成功", "退款成功", "支付完成", "付款完成", "交易完成",
        "已支付", "已收款", "已存入", "已退款", "确认收款", "账单详情", "交易详情",
        "支付时间", "付款时间", "交易时间", "付款方式", "支付方式", "交易方式", "收款方", "商户全称", "付款卡"
    ]

    /// 没付成的字样，有就不记。
    static let failureMarkers = [
        "支付失败", "付款失败", "交易失败", "转账失败", "交易关闭", "已关闭", "已取消", "待支付", "待付款", "已撤销"
    ]

    /// 没带正负号时，表示钱进来的字样。「确认收款」「对方已收款」是付款人看到的，不算。
    static let incomeMarkers = ["收款成功", "你已收款", "已存入"]

    /// 没带正负号时，表示退款的字样。退款页上常常还写着原来的付款方式，所以有它就是收入，不再看付款字样。
    static let refundMarkers = ["退款成功", "已退款", "退款到账"]

    /// 没带正负号时，表示钱付出去的字样；收款方、商户这几栏也只有付款的人看得到。
    static let expenseMarkers = [
        "支付成功", "付款成功", "转账成功", "支付完成", "付款完成", "已支付", "实付",
        "付款方式", "支付方式", "付款卡", "扣款卡", "支付卡", "付款账户", "收款方", "收款人", "商户全称"
    ]

    /// 金额上方不当商家的状态字样。
    static let statusMarkers = [
        "成功", "失败", "完成", "处理中", "等待", "详情", "已收款", "确认收款", "已存入", "退款", "回首页", "全部账单", "已支付"
    ]

    /// 各栏的标签；同一行认标签时最长的先比，「收款方全称」不会被当成「收款方」。
    static let labels = labelList.sorted { $0.name.count > $1.name.count }

    /// 各栏的标签，按栏排列。
    private static let labelList: [(name: String, field: Field)] = [
        ("收款方全称", .fullName), ("商户全称", .fullName),
        ("收款方", .merchant), ("收款人", .merchant), ("商户名称", .merchant), ("商家", .merchant),
        ("交易对方", .merchant), ("对方账户", .merchant),
        ("付款方式", .payment), ("支付方式", .payment), ("交易方式", .payment), ("付款卡", .payment),
        ("扣款卡", .payment), ("支付卡", .payment), ("付款账户", .payment),
        ("支付时间", .time), ("付款时间", .time), ("交易时间", .time), ("转账时间", .time), ("创建时间", .time),
        ("收款时间", .time), ("到账时间", .time), ("退款时间", .time),
        ("商品说明", .item), ("商品名称", .item), ("商品", .item), ("转账说明", .item), ("转账备注", .item),
        ("付款说明", .item),
        ("账单分类", .category), ("交易分类", .category),
        ("支付金额", .amount), ("付款金额", .amount), ("实付金额", .amount), ("交易金额", .amount), ("订单金额", .amount)
    ]

    /// 读一张截图。
    ///
    /// - Parameter rawLines: 文字识别的结果。
    /// - Returns: 读出的一笔；不是付款页、付款没成功或找不到金额时为 nil。
    static func parse(_ rawLines: [ScreenshotTextLine]) -> ScreenshotReceipt? {
        let lines = cleanedLines(rawLines)
        let texts = lines.map(\.text)
        guard texts.contains(where: { text in pageMarkers.contains { text.contains($0) } }),
              !texts.contains(where: { text in failureMarkers.contains { text.contains($0) } })
        else { return nil }

        let fields = labeledFields(in: lines)
        let hero = heroAmount(in: lines)
        guard let amount = hero?.amount ?? fields[.amount].flatMap({ parsedAmount($0) }) else { return nil }
        return receipt(in: lines, fields: fields, amount: amount, hero: hero?.line)
    }

    /// 规则处理不了的字样：提现、还款、充值是在自己的账户之间转，退款要找到原来那笔，几笔合在一起的要分开记。
    static let unsupportedMarkers = ["提现", "还款", "充值", "转入成功", "转出成功", "转出到", "退款", "合并支付", "合并付款", "亲属卡", "亲情卡", "代付"]

    /// 整行以这些字结尾的，是在自己的账户之间转钱，不是收支。
    static let ownTransferSuffixes = ["提现", "提现成功", "还款", "还款成功", "转入成功", "转出成功"]

    /// 这一页是不是没读懂：有一项时整张交给 AI，本机读出的都不作数。
    ///
    /// 只看页面本身；读懂了的，账户、分类等哪几项拿得准由 `ScreenshotLocalBookkeeper` 接着看。
    ///
    /// - Parameters:
    ///   - receipt: `parse` 从同一张截图读出的一笔。
    ///   - rawLines: 文字识别的结果。
    /// - Returns: 没读懂的原因；读懂了为 nil。
    static func pageDoubt(about receipt: ScreenshotReceipt, in rawLines: [ScreenshotTextLine]) -> ScreenshotLocalDoubt? {
        let lines = cleanedLines(rawLines)
        if receipt.isRefund || lines.contains(where: { line in unsupportedMarkers.contains { line.text.contains($0) } }) {
            return .unsupported
        }
        // 微信、支付宝的金额总写两位小数；没有的可能是小数点没认出来，9.90 会变成 990
        guard let hero = heroAmount(in: lines), hero.amount.value == receipt.amount, hasCents(hero.line.text),
              !isAmountUnclear(in: rawLines)
        else { return .amount }
        return nil
    }

    /// 主金额靠不住：放大再认一遍的数不一样，或旁边还有一个差不多大的数，分不清该记哪个。
    static func isAmountUnclear(in rawLines: [ScreenshotTextLine]) -> Bool {
        let lines = cleanedLines(rawLines)
        guard let hero = heroAmount(in: lines) else { return false }
        return hero.line.isAmountDisputed || lines.contains { line in
            guard line != hero.line, let other = parsedAmount(line.text) else { return false }
            return other.value != hero.amount.value && line.height >= hero.line.height * 0.7
        }
    }

    /// 是不是提现、还款这类在自己的账户之间转钱的页面。
    static func isOwnTransfer(in rawLines: [ScreenshotTextLine]) -> Bool {
        cleanedLines(rawLines).contains { line in ownTransferSuffixes.contains { line.text.hasSuffix($0) } }
    }

    /// 页面主金额所在的那段字，原样返回；没有时为 nil。
    static func heroLine(in rawLines: [ScreenshotTextLine]) -> ScreenshotTextLine? {
        guard let hero = heroAmount(in: cleanedLines(rawLines))?.line else { return nil }
        return rawLines.first { $0.minX == hero.minX && $0.minY == hero.minY && $0.height == hero.height }
    }

    /// 金额是不是写了两位小数。
    private static func hasCents(_ text: String) -> Bool {
        let digits = text.filter { $0.isASCII && ($0.isNumber || $0 == ".") }
        return digits.split(separator: ".", omittingEmptySubsequences: false).last?.count == 2 && digits.contains(".")
    }

    /// 没认出金额、由用户自己填时，页面上还能读出的商家、付款方式、时间照样用上。
    ///
    /// - Parameters:
    ///   - rawLines: 文字识别的结果；什么都没读到时为空。
    ///   - typedAmount: 用户填的金额。
    /// - Returns: 这一笔；读不出的几项为 nil。
    static func receipt(from rawLines: [ScreenshotTextLine], typedAmount: Decimal) -> ScreenshotReceipt {
        let lines = cleanedLines(rawLines)
        return receipt(
            in: lines,
            fields: labeledFields(in: lines),
            amount: ParsedAmount(value: typedAmount, sign: nil),
            hero: nil
        )
    }

    /// 清理每段文字，去掉空的和顶部状态栏里的。
    private static func cleanedLines(_ rawLines: [ScreenshotTextLine]) -> [ScreenshotTextLine] {
        rawLines.compactMap { line -> ScreenshotTextLine? in
            var cleaned = line
            cleaned.text = normalized(line.text)
            guard !cleaned.text.isEmpty, cleaned.maxY > statusBarBottom else { return nil }
            return cleaned
        }
    }

    /// 金额定下来之后，把其他几项读齐。
    ///
    /// - Parameters:
    ///   - lines: 清理过的文字。
    ///   - fields: 各栏的值。
    ///   - amount: 这一笔的金额。
    ///   - hero: 页面主金额所在的那段字，商家名在它上方；金额不是从主金额读的时候为 nil。
    private static func receipt(
        in lines: [ScreenshotTextLine],
        fields: [Field: String],
        amount: ParsedAmount,
        hero: ScreenshotTextLine?
    ) -> ScreenshotReceipt {
        let texts = lines.map(\.text)
        let flow = direction(sign: amount.sign, texts: texts)
        let counterparty = lines.lazy.compactMap { transferCounterparty(in: $0.text) }.first
        let title = hero.flatMap { titleMerchant(above: $0, in: lines) }
        let row = hero.flatMap { rowMerchant(below: $0, amount: amount.value, in: lines) }
        let merchant = [counterparty, title, fields[.merchant], row, fields[.fullName]]
            .lazy
            .compactMap { name in name.flatMap { cleanedName($0) } }
            .first
            .map { correctedBrand($0) }
        let platformCategory = fields[.category]
        return ScreenshotReceipt(
            direction: flow.value,
            isDirectionUncertain: flow.isUncertain,
            amount: amount.value,
            merchant: merchant,
            fullName: fields[.fullName],
            item: fields[.item],
            paymentMethod: fields[.payment],
            platformCategory: platformCategory,
            transactionDay: fields[.time].flatMap { BillImportValueParser.parseDate($0, order: .ymd)?.day },
            isTransfer: counterparty != nil
                || texts.contains { $0.contains("转账") || $0.contains("红包") }
                || platformCategory?.contains("转账") == true,
            isRefund: texts.contains { $0.contains("退款") }
        )
    }

    // MARK: - 收支方向

    /// 看钱是进来还是出去：先看金额的正负号，没有时看页面上的字样。
    ///
    /// 进来、出去的字样都有，或一个都没有时算没看准：有进来的字样先按收入，否则先按支出。
    ///
    /// - Parameters:
    ///   - sign: 金额的正负号。
    ///   - texts: 页面上的文字。
    /// - Returns: 方向，和是不是没看准。
    static func direction(sign: Sign?, texts: [String]) -> (value: ScreenshotReceipt.Direction, isUncertain: Bool) {
        switch sign {
        case .some(.minus): return (.expense, false)
        case .some(.plus): return (.income, false)
        case nil: break
        }
        if texts.contains(where: { text in refundMarkers.contains { text.contains($0) } }) { return (.income, false) }
        let isIncome = texts.contains { text in incomeMarkers.contains { text.contains($0) } }
        let isExpense = texts.contains(where: isPaidOut)
        return (isIncome ? .income : .expense, isIncome == isExpense)
    }

    /// 这段字是不是付款的人才看得到的：「支付成功」「付款方式」「待某某确认收款」「某某已收款」等。
    private static func isPaidOut(_ text: String) -> Bool {
        // 「收款方式」是收款的人看到的，别当成「收款方」
        let text = text.replacingOccurrences(of: "收款方式", with: "")
        if expenseMarkers.contains(where: { text.contains($0) }) { return true }
        if let counterparty = transferCounterparty(in: text), counterparty != "你" { return true }
        return text.hasSuffix("已收款") && text != "已收款" && !text.hasSuffix("你已收款")
    }

    // MARK: - 文字清理

    /// 统一全角括号、冒号，去掉图标被认成的前导符号（「• 支付成功」）和结尾的箭头（「招商银行信用卡(4412) >」）。
    static func normalized(_ text: String) -> String {
        var result = ""
        for character in text {
            switch character {
            case "（": result.append("(")
            case "）": result.append(")")
            case "：": result.append(":")
            case "\u{3000}": result.append(" ")
            default: result.append(character)
            }
        }
        let leading: Set<Character> = ["•", "·", "●", "○", "◎", "✓", "✔", "√", "<", "〈", "‹", "＜"]
        let trailing: Set<Character> = [">", "〉", "›", "＞", "~", "～", "∨", "⌄"]
        var trimmed = Substring(result)
        while let first = trimmed.first, first.isWhitespace || leading.contains(first) {
            trimmed.removeFirst()
        }
        while let last = trimmed.last, last.isWhitespace || trailing.contains(last) {
            trimmed.removeLast()
        }
        return String(trimmed)
    }

    /// 文字识别常把字母认错的店名（「luckin」认成「Iuckin」「luCkin」），对得上就换回正确写法：
    /// 名字每次不一样，记住的习惯对不上，记进账本也不好看。
    static let latinBrands = ["luckin coffee"]

    /// 店名只差在容易认混的字母（I、l、1、|，O、0，大小写）时，换成正确写法；对不上的原样返回。
    static func correctedBrand(_ name: String) -> String {
        func folded(_ text: String) -> String {
            String(text.lowercased().compactMap { character -> Character? in
                switch character {
                case "i", "1", "|": "l"
                case "0": "o"
                default: character.isWhitespace ? nil : character
                }
            })
        }
        let key = folded(name)
        return latinBrands.first { folded($0) == key } ?? name
    }

    /// 商家名去掉遮住的部分：「hh(**红)」→「hh」；剩下空的为 nil。
    static func cleanedName(_ name: String) -> String? {
        var result = ""
        var group = ""
        var depth = 0
        for character in name {
            if character == "(" {
                depth += 1
                group.append(character)
            } else if depth > 0 {
                group.append(character)
                if character == ")" {
                    depth -= 1
                    if depth == 0 {
                        if !group.contains("*") { result += group }
                        group = ""
                    }
                }
            } else {
                result.append(character)
            }
        }
        result += group
        let cleaned = result.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? nil : cleaned
    }

    // MARK: - 标签和值

    /// 一行是不是某一栏的标签；标签和值连在一起（「收款方: 星巴克」）时顺带给出值。
    nonisolated struct LabelMatch: Equatable, Sendable {
        var field: Field
        var inlineValue: String
    }

    /// 认一行的标签：整行就是标签，或者标签后面跟着冒号、空格和值。
    static func label(of text: String) -> LabelMatch? {
        for label in labels {
            if text == label.name { return LabelMatch(field: label.field, inlineValue: "") }
            guard text.hasPrefix(label.name) else { continue }
            let rest = text.dropFirst(label.name.count)
            guard let first = rest.first, first == ":" || first.isWhitespace else { continue }
            let value = rest.dropFirst().trimmingCharacters(in: .whitespaces)
            return LabelMatch(field: label.field, inlineValue: value)
        }
        return nil
    }

    /// 各栏的值：标签同一行右边最近的那段字；同一栏出现多次时取最上面的。
    static func labeledFields(in lines: [ScreenshotTextLine]) -> [Field: String] {
        var fields: [Field: String] = [:]
        for line in lines.sorted(by: { $0.minY < $1.minY }) {
            guard let match = label(of: line.text), fields[match.field] == nil else { continue }
            if !match.inlineValue.isEmpty {
                fields[match.field] = match.inlineValue
                continue
            }
            let value = lines
                .filter { other in
                    other != line
                        && other.minX >= line.maxX - 0.01
                        && abs(other.midY - line.midY) <= max(line.height, other.height) * 0.6
                        && label(of: other.text) == nil
                }
                .min { $0.minX < $1.minX }
            if let value { fields[match.field] = value.text }
        }
        return fields
    }

    // MARK: - 金额

    /// 金额的正负号。
    nonisolated enum Sign: Equatable, Sendable {
        case minus
        case plus
    }

    /// 读出的一个金额。
    nonisolated struct ParsedAmount: Equatable, Sendable {
        var value: Decimal
        var sign: Sign?
    }

    /// 这一段字是不是只写着一个金额：可带正负号、「¥」（文字识别偶尔认成「Y」）、「元」、千分位逗号，最多两位小数。
    ///
    /// 光秃秃的整数（「2026」「47」）不算，要带两位小数、货币符号或正负号之一。
    static func parsedAmount(_ text: String) -> ParsedAmount? {
        let minusSigns: Set<Character> = ["-", "−", "–", "—", "－"]
        let plusSigns: Set<Character> = ["+", "＋"]
        let currencySigns: Set<Character> = ["¥", "￥", "Y"]
        var rest = Substring(text.filter { !$0.isWhitespace })
        var sign: Sign?
        var hasCurrency = false
        func takeSign() {
            guard sign == nil, let first = rest.first else { return }
            if minusSigns.contains(first) {
                sign = .minus
                rest.removeFirst()
            } else if plusSigns.contains(first) {
                sign = .plus
                rest.removeFirst()
            }
        }
        takeSign()
        if let first = rest.first, currencySigns.contains(first) {
            hasCurrency = true
            rest.removeFirst()
        }
        takeSign()
        if rest.last == "元" {
            hasCurrency = true
            rest.removeLast()
        }
        guard !rest.isEmpty,
              rest.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "," || $0 == ".") })
        else { return nil }
        let parts = rest.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, let integer = parts.first, integer.first?.isNumber == true else { return nil }
        let fraction = parts.count == 2 ? parts[1] : nil
        if let fraction {
            guard (1...2).contains(fraction.count), !fraction.contains(",") else { return nil }
        }
        guard fraction?.count == 2 || hasCurrency || sign != nil else { return nil }
        let digits = integer.replacingOccurrences(of: ",", with: "") + (fraction.map { "." + $0 } ?? "")
        guard let value = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
        return ParsedAmount(value: value, sign: sign)
    }

    /// 页面的主金额：只写着金额、字最大的那段，而且比字号的中位数大一半以上；没有这样的为 nil。
    static func heroAmount(in lines: [ScreenshotTextLine]) -> (line: ScreenshotTextLine, amount: ParsedAmount)? {
        let candidates = lines.compactMap { line in parsedAmount(line.text).map { (line: line, amount: $0) } }
        guard let best = candidates.max(by: { $0.line.height < $1.line.height }) else { return nil }
        let heights = lines.map(\.height).sorted()
        let median = heights[heights.count / 2]
        guard best.line.height >= median * heroAmountScale else { return nil }
        return best
    }

    // MARK: - 商家

    /// 「待唐加红确认收款」「转账给唐加红」里的人；不是这种句子时为 nil。
    static func transferCounterparty(in text: String) -> String? {
        if text.hasPrefix("待"), text.hasSuffix("确认收款") {
            let name = text.dropFirst().dropLast("确认收款".count)
            return name.isEmpty ? nil : String(name)
        }
        if text.hasPrefix("转账给") {
            let name = text.dropFirst("转账给".count).trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
        return nil
    }

    /// 金额下面写着「美团　¥26.10」的那一行左边的字：支付宝付款成功页把商家写在这里，右边再写一遍金额。
    static func rowMerchant(
        below hero: ScreenshotTextLine,
        amount: Decimal,
        in lines: [ScreenshotTextLine]
    ) -> String? {
        for value in lines where value != hero && value.minY >= hero.maxY && parsedAmount(value.text)?.value == amount {
            let name = lines
                .filter { line in
                    line != value && line.maxX <= value.minX
                        && abs(line.midY - value.midY) <= max(line.height, value.height) * 0.6
                }
                .min { $0.minX < $1.minX }?.text
            guard let name, label(of: name) == nil, !name.contains("金额"), !name.contains("合计"), !name.contains("优惠"),
                  !statusMarkers.contains(where: { name.contains($0) })
            else { continue }
            return name
        }
        return nil
    }

    /// 金额正上方、居中的那段字：账单详情页和付款结果页都把商家名写在这里。跳过「支付成功」这类状态，最多往上看两段。
    static func titleMerchant(above hero: ScreenshotTextLine, in lines: [ScreenshotTextLine]) -> String? {
        let above = lines
            .filter { line in
                line != hero
                    && line.maxY <= hero.minY + hero.height * 0.2
                    && hero.minY - line.maxY <= hero.height * 2.5
                    && abs(line.midX - 0.5) < 0.2
            }
            .sorted { $0.maxY > $1.maxY }
        for line in above.prefix(2) {
            let text = line.text
            if statusMarkers.contains(where: { text.contains($0) }) || parsedAmount(text) != nil || label(of: text) != nil {
                continue
            }
            return text
        }
        return nil
    }
}
