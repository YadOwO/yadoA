import Foundation

/// 把一格文字读成日期、金额、币种的宽松规则。全部手写扫描，不建正则和 DateFormatter，10 万行也快。
nonisolated enum BillImportValueParser {
    // MARK: - 日期

    /// 读出的一个日期：业务日和一天里的第几分钟（读不出时间为 nil）。
    nonisolated struct ParsedDate: Equatable, Sendable {
        /// 业务日 `YYYYMMDD`，已用 `TransactionDay.isValid` 校验过。
        var day: Int
        var minuteOfDay: Int?
    }

    /// 格子里的一段连续数字。
    nonisolated struct DigitGroup: Equatable, Sendable {
        var value: Int
        /// 有几位（判断四位年份、`20240305` 这种连写）。
        var digits: Int
    }

    /// 从格子里抽出各段数字，顺带认出英文月份名和上午 / 下午。
    nonisolated struct DateFields: Equatable, Sendable {
        var groups: [DigitGroup] = []
        /// 英文月份名（Jan…Dec）对应的月份。
        var monthName: Int?
        /// 写了「下午」「PM」为 true，「上午」「AM」为 false，没写为 nil。
        var isAfternoon: Bool?
        /// 夹着日期以外的文字（如「导出时间：[2024-02-01 10:00:00]」），这种格子不当日期读。
        var hasOtherText = false
        /// 第一段紧跟着「:」「时」「点」的数字是第几段，也就是时间从哪段开始；没有时间为 nil。
        ///
        /// 用来认出没写年份的日期：「03-05 12:01」时间前只有两段，不能当成 2003 年 5 月 12 日。
        var timeStartGroup: Int?
    }

    /// 紧跟在数字后面、说明这段数字是小时的记号。
    private static let hourMarkers: Set<Unicode.Scalar> = [":", "：", "时", "時", "点", "點"]

    /// 日期格子里允许出现的记号和中文字：分隔符、年月日时分秒、上午下午、星期几。
    private static let dateScalars: Set<Unicode.Scalar> = Set(
        "-/.:,+()'－／．：，（）年月日号時时分秒点點上下午晚早凌晨中星期周週一二三四五六七天".unicodeScalars
    )

    /// 英文月份名的前三个字母。
    private static let monthAbbreviations = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// 抽数字段：容忍 `-` `/` `.` 年月日、空格、`T` 等任意分隔；全角数字也认。
    static func dateFields(_ text: String) -> DateFields {
        var fields = DateFields()
        var value = 0
        var digits = 0
        var letters = ""

        func flushDigits() {
            if digits > 0 {
                fields.groups.append(DigitGroup(value: value, digits: digits))
                value = 0
                digits = 0
            }
        }

        func flushLetters() {
            guard !letters.isEmpty else { return }
            let lowered = letters.lowercased()
            if lowered == "pm" || lowered == "p" {
                fields.isAfternoon = true
            } else if lowered == "am" || lowered == "a" {
                fields.isAfternoon = false
            } else if lowered.count >= 3, let index = monthAbbreviations.firstIndex(of: String(lowered.prefix(3))) {
                fields.monthName = index + 1
            }
            letters = ""
        }

        for scalar in text.unicodeScalars {
            var digit: Int?
            switch scalar.value {
            case 0x30...0x39: digit = Int(scalar.value - 0x30)
            case 0xFF10...0xFF19: digit = Int(scalar.value - 0xFF10)
            default: digit = nil
            }
            if let digit {
                flushLetters()
                // 超长数字段（单号之类）不当日期
                if digits < 15 {
                    value = value * 10 + digit
                }
                digits += 1
                continue
            }
            let endsDigits = digits > 0
            flushDigits()
            if endsDigits, fields.timeStartGroup == nil, hourMarkers.contains(scalar) {
                fields.timeStartGroup = fields.groups.count - 1
            }
            if (scalar.value >= 0x41 && scalar.value <= 0x5A) || (scalar.value >= 0x61 && scalar.value <= 0x7A) {
                letters.unicodeScalars.append(scalar)
                continue
            }
            flushLetters()
            switch scalar {
            case "下", "晚":
                fields.isAfternoon = true
            case "上", "早", "凌":
                fields.isAfternoon = false
            default:
                break
            }
            if !scalar.properties.isWhitespace, !dateScalars.contains(scalar) {
                fields.hasOtherText = true
            }
        }
        flushDigits()
        flushLetters()
        // 「T」是 ISO 8601 日期和时间的分隔，上面当字母收了，不影响月份名
        return fields
    }

    /// 年月日三段的顺序（解析时用；`excelSerial` 等数字日期不走这里）。
    nonisolated enum FieldOrder: Equatable, Sendable {
        case ymd
        case mdy
        case dmy
    }

    /// 按顺序读一格日期。
    ///
    /// 第一段有三位以上（四位年份）时不管 `order` 都按年月日读；两位年份当 20xx；后面可带时:分(:秒)。
    ///
    /// - Parameters:
    ///   - text: 格子文字。
    ///   - order: 年月日的顺序。
    /// - Returns: 读不出或不是真实日期时为 nil。
    static func parseDate(_ text: String, order: FieldOrder) -> ParsedDate? {
        let fields = dateFields(text)
        var groups = fields.groups
        guard !groups.isEmpty, !fields.hasOtherText else { return nil }

        // 时间前面的段数：没写年份（「03-05 12:01」「3月5日 12时」「Mar 5 12:01」）读不出是哪一年，不猜
        let isPacked = groups[0].digits == 8 || groups[0].digits == 12 || groups[0].digits == 14
        if !isPacked, let timeStart = fields.timeStartGroup {
            let needed = fields.monthName == nil ? 3 : 2
            guard timeStart >= needed else { return nil }
        }

        // 连写：20240305、202403051201、20240305120102
        if isPacked {
            let packed = groups[0]
            var parts: [DigitGroup] = []
            let text = String(packed.value)
            guard text.count == packed.digits else { return nil }
            var index = text.startIndex
            for width in [4, 2, 2, 2, 2, 2].prefix(packed.digits == 8 ? 3 : (packed.digits == 12 ? 5 : 6)) {
                let end = text.index(index, offsetBy: width)
                parts.append(DigitGroup(value: Int(text[index..<end]) ?? 0, digits: width))
                index = end
            }
            groups = parts + groups.dropFirst()
        }

        let year: DigitGroup
        let month: Int
        let day: Int
        let timeStart: Int
        if let monthName = fields.monthName {
            // 「05 Mar 2024」「Mar 5, 2024」「2024-Mar-05」：数字里四位的是年，另一个是日
            guard groups.count >= 2 else { return nil }
            month = monthName
            if groups[0].digits >= 3 {
                year = groups[0]
                day = groups[1].value
            } else if groups[1].digits >= 3 || order != .ymd {
                day = groups[0].value
                year = groups[1]
            } else {
                year = groups[0]
                day = groups[1].value
            }
            timeStart = 2
        } else {
            guard groups.count >= 3 else { return nil }
            if groups[0].digits >= 3 {
                year = groups[0]
                month = groups[1].value
                day = groups[2].value
            } else {
                switch order {
                case .ymd:
                    year = groups[0]
                    month = groups[1].value
                    day = groups[2].value
                case .mdy:
                    month = groups[0].value
                    day = groups[1].value
                    year = groups[2]
                case .dmy:
                    day = groups[0].value
                    month = groups[1].value
                    year = groups[2]
                }
            }
            timeStart = 3
        }

        var yearValue = year.value
        if year.digits <= 2 {
            yearValue += 2000
        } else if year.digits != 4 {
            return nil
        }
        let businessDay = yearValue * 10_000 + month * 100 + day
        guard (1...12).contains(month), (1...31).contains(day), TransactionDay.isValid(businessDay) else { return nil }

        var minute: Int?
        if groups.count >= timeStart + 2 {
            var hour = groups[timeStart].value
            let minuteValue = groups[timeStart + 1].value
            if let isAfternoon = fields.isAfternoon {
                if isAfternoon, hour < 12 { hour += 12 }
                if !isAfternoon, hour == 12 { hour = 0 }
            }
            if (0..<24).contains(hour), (0..<60).contains(minuteValue) {
                minute = hour * 60 + minuteValue
            }
        }
        return ParsedDate(day: businessDay, minuteOfDay: minute)
    }

    /// 读单独一列的时间：`12:01`、`12:01:30`、`下午 3:05`，或 Excel 的不到 1 的小数。
    static func parseTime(_ text: String) -> Int? {
        if let fraction = Double(text), fraction >= 0, fraction < 1 {
            return min(Int((fraction * 1440).rounded()), 1439)
        }
        let fields = dateFields(text)
        guard fields.groups.count >= 2, !fields.hasOtherText else { return nil }
        var hour = fields.groups[0].value
        let minute = fields.groups[1].value
        if let isAfternoon = fields.isAfternoon {
            if isAfternoon, hour < 12 { hour += 12 }
            if !isAfternoon, hour == 12 { hour = 0 }
        }
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    /// 按对照表的顺序读一格日期，数字日期（Excel 序列号、Unix 时间戳）也在这里换算。
    ///
    /// 数字日期的格子不是纯数字时（例如 xlsx 已经按日期样式读成文字），退回按年月日宽松读。
    ///
    /// - Parameters:
    ///   - text: 格子文字。
    ///   - order: 对照表给的顺序。
    ///   - timeZone: Unix 时间戳换业务日用的时区。
    static func parseDate(_ text: String, order: BillImportRecipe.DateOrder, timeZone: TimeZone) -> ParsedDate? {
        switch order {
        case .ymd: return parseDate(text, order: FieldOrder.ymd)
        case .mdy: return parseDate(text, order: FieldOrder.mdy)
        case .dmy: return parseDate(text, order: FieldOrder.dmy)
        case .excelSerial, .unixSeconds, .unixMillis:
            guard let number = Double(text) else { return parseDate(text, order: FieldOrder.ymd) }
            let local: BillImportDateMath.LocalDateTime?
            switch order {
            case .excelSerial:
                // Excel 序列号本身就是墙上时间，不用时区换算
                local = BillImportDateMath.excelSerial(number)
            case .unixMillis:
                local = BillImportDateMath.unix(number / 1000, timeZone: timeZone)
            default:
                local = BillImportDateMath.unix(number, timeZone: timeZone)
            }
            guard let local, TransactionDay.isValid(local.businessDay) else { return nil }
            return ParsedDate(day: local.businessDay, minuteOfDay: local.minuteOfDay)
        }
    }

    // MARK: - 金额

    /// 读一格金额，带正负。
    ///
    /// 去掉 ¥ ￥ 元 CNY RMB 等货币标记、千分位逗号、空格、加号；`(12.00)` 和尾随负号 `12.00-` 表示负数；
    /// 只有逗号、逗号后 1–2 位时当小数点（`12,50`），逗号和句点都有时后出现的是小数点。
    ///
    /// - Parameter raw: 格子文字。
    /// - Returns: 读不出时为 nil。
    static func parseSignedAmount(_ raw: String) -> Decimal? {
        var number = ""
        var negative = false
        var openParenthesis = false
        var closedParenthesis = false
        var letters = ""
        var sawDigit = false
        var finishedNumber = false

        for scalar in raw.unicodeScalars {
            switch scalar.value {
            case 0x30...0x39:
                guard !finishedNumber else { return nil }
                number.unicodeScalars.append(scalar)
                sawDigit = true
            case 0xFF10...0xFF19:
                guard !finishedNumber, let ascii = Unicode.Scalar(scalar.value - 0xFF10 + 0x30) else { return nil }
                number.unicodeScalars.append(ascii)
                sawDigit = true
            case 0x2E, 0xFF0E: // . ．
                guard !finishedNumber else { return nil }
                number.append(".")
            case 0x2C, 0xFF0C: // , ，
                guard !finishedNumber else { return nil }
                number.append(",")
            case 0x2D, 0x2212, 0xFF0D: // - − －
                if sawDigit { finishedNumber = true }
                guard !negative else { return nil }
                negative = true
            case 0x28, 0xFF08: // ( （
                guard !sawDigit, !openParenthesis else { return nil }
                openParenthesis = true
            case 0x29, 0xFF09: // ) ）
                guard openParenthesis, !closedParenthesis else { return nil }
                closedParenthesis = true
                finishedNumber = true
            case 0x2B, 0x20, 0x09, 0xA0, 0x3000, 0x27, 0x2019: // + 空格 制表符 不换行空格 全角空格 瑞士千分位
                if sawDigit, scalar.value != 0x20, scalar.value != 0x27, scalar.value != 0x2019, scalar.value != 0xA0 {
                    finishedNumber = true
                }
            case 0x41...0x5A, 0x61...0x7A:
                // 币种代码（CNY、RMB、USD、US$ 的 US…），最后整体核对
                letters.unicodeScalars.append(scalar)
                guard letters.count <= 4 else { return nil }
                if sawDigit { finishedNumber = true }
            case 0x5143, 0x5706, 0x5186: // 元 圆 円
                if sawDigit { finishedNumber = true }
            default:
                // 货币符号（¥ ￥ $ € £ ₩…）不影响数字
                guard scalar.properties.generalCategory == .currencySymbol else { return nil }
            }
        }
        guard sawDigit, openParenthesis == closedParenthesis else { return nil }
        guard letters.isEmpty || amountLetterTokens.contains(letters.uppercased()) else { return nil }
        if openParenthesis { negative = true }

        guard let canonical = canonicalNumber(number) else { return nil }
        guard let value = Decimal(string: canonical, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return negative ? -value : value
    }

    /// 金额格子里允许出现的字母：币种代码和「US$」「HK$」这类写法的前缀。
    private static let amountLetterTokens: Set<String> = [
        "CNY", "RMB", "USD", "HKD", "TWD", "MOP", "EUR", "GBP", "JPY", "KRW", "AUD", "CAD", "SGD", "NZD",
        "THB", "INR", "RUB", "CHF", "US", "HK", "NT", "AU", "CA", "NZ", "JP", "A", "C", "S", "R",
    ]

    /// 把只含数字、句点、逗号的文字整理成 `123.45`：去千分位，认出逗号小数点。
    private static func canonicalNumber(_ text: String) -> String? {
        let commaCount = text.filter { $0 == "," }.count
        let dotCount = text.filter { $0 == "." }.count
        var result: String
        if commaCount > 0, dotCount > 0 {
            // 两种都有：后出现的是小数点
            guard let lastComma = text.lastIndex(of: ","), let lastDot = text.lastIndex(of: ".") else { return nil }
            if lastComma > lastDot {
                guard commaCount == 1 else { return nil }
                result = text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {
                guard dotCount == 1 else { return nil }
                result = text.replacingOccurrences(of: ",", with: "")
            }
        } else if commaCount == 1, let comma = text.firstIndex(of: ",") {
            let decimals = text.distance(from: text.index(after: comma), to: text.endIndex)
            result = (1...2).contains(decimals)
                ? text.replacingOccurrences(of: ",", with: ".")
                : text.replacingOccurrences(of: ",", with: "")
        } else {
            guard dotCount <= 1 else { return nil }
            result = text.replacingOccurrences(of: ",", with: "")
        }
        guard result.contains(where: \.isNumber) else { return nil }
        if result.hasPrefix(".") { result = "0" + result }
        if result.hasSuffix(".") { result.removeLast() }
        return result
    }

    // MARK: - 币种

    /// 金额格子里明写的币种。
    nonisolated enum CurrencyMarker: Equatable, Sendable {
        /// 明确的币种代码。
        case code(String)
        /// 只有「$」：各种元（美元、港元、新台币…）都这么写。
        case dollar
        /// 只有「¥」「￥」：人民币和日元都这么写。
        case yen
    }

    /// 前面的更具体，先匹配（HK$、CA$ 要在 A$、$ 之前）。
    private static let amountMarkers: [(token: String, code: String)] = [
        ("HK$", "HKD"), ("HKD", "HKD"), ("NT$", "TWD"), ("TWD", "TWD"), ("MOP", "MOP"),
        ("US$", "USD"), ("USD", "USD"), ("CA$", "CAD"), ("CAD", "CAD"), ("AU$", "AUD"), ("AUD", "AUD"),
        ("NZ$", "NZD"), ("NZD", "NZD"), ("SGD", "SGD"), ("S$", "SGD"), ("A$", "AUD"), ("C$", "CAD"),
        ("€", "EUR"), ("EUR", "EUR"), ("£", "GBP"), ("GBP", "GBP"),
        ("JP¥", "JPY"), ("JPY", "JPY"), ("円", "JPY"), ("₩", "KRW"), ("KRW", "KRW"),
        ("฿", "THB"), ("THB", "THB"), ("₹", "INR"), ("INR", "INR"), ("₽", "RUB"), ("RUB", "RUB"),
        ("CHF", "CHF"), ("CNY", "CNY"), ("RMB", "CNY"), ("元", "CNY"),
    ]

    /// 金额格子里有没有明写币种。
    ///
    /// - Parameter text: 金额格子。
    /// - Returns: 只有数字时为 nil。
    static func currencyMarker(inAmount text: String) -> CurrencyMarker? {
        // 只有数字和常见记号时不用往下找
        let hasMarker = text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x30...0x39, 0x2E, 0x2C, 0x2D, 0x2B, 0x20, 0x28, 0x29: false
            default: true
            }
        }
        guard hasMarker else { return nil }
        let upper = text.uppercased()
        for marker in amountMarkers where upper.contains(marker.token) {
            return .code(marker.code)
        }
        if upper.contains("$") { return .dollar }
        if upper.contains("¥") || upper.contains("￥") { return .yen }
        return nil
    }

    /// 用「$」写金额的币种。
    private static let dollarCurrencies: Set<String> = ["USD", "HKD", "TWD", "AUD", "CAD", "SGD", "NZD", "MOP"]

    /// 金额格子明写的币种和账本不一样时，返回那个币种；一样或没写时为 nil。
    static func foreignCurrency(inAmount text: String, ledgerCurrency: String) -> String? {
        let ledger = ledgerCurrency.uppercased()
        switch currencyMarker(inAmount: text) {
        case nil:
            return nil
        case .dollar:
            return dollarCurrencies.contains(ledger) ? nil : "USD"
        case .yen:
            return ledger == "CNY" || ledger == "JPY" ? nil : "CNY"
        case .code(let code):
            return code == ledger ? nil : code
        }
    }

    /// 币种列的中文名、符号对应的代码；按顺序匹配，具体的在前（「港元」要在「元」之前）。
    private static let currencyNames: [(token: String, code: String)] = [
        ("人民币", "CNY"), ("港币", "HKD"), ("港元", "HKD"), ("HK$", "HKD"), ("新台币", "TWD"), ("台币", "TWD"),
        ("NT$", "TWD"), ("澳门元", "MOP"), ("澳门币", "MOP"), ("澳元", "AUD"), ("澳币", "AUD"), ("加元", "CAD"),
        ("加币", "CAD"), ("新加坡元", "SGD"), ("新币", "SGD"), ("新西兰元", "NZD"), ("美元", "USD"), ("美金", "USD"),
        ("US$", "USD"), ("欧元", "EUR"), ("€", "EUR"), ("英镑", "GBP"), ("£", "GBP"), ("日元", "JPY"), ("日币", "JPY"),
        ("円", "JPY"), ("韩元", "KRW"), ("₩", "KRW"), ("泰铢", "THB"), ("瑞士法郎", "CHF"), ("卢布", "RUB"),
        ("RMB", "CNY"), ("¥", "CNY"), ("￥", "CNY"), ("$", "USD"), ("元", "CNY"),
    ]

    /// 币种列的格子归一化成代码：人民币 / RMB / CNY / ¥ → CNY，美元 / USD / $ → USD 等。
    ///
    /// - Parameter text: 币种格子。
    /// - Returns: 空格子为 nil；认不出的原样返回（大写、去空白）。
    static func normalizedCurrency(_ text: String) -> String? {
        let compact = BillImportNormalize.compact(text).uppercased()
        guard !compact.isEmpty, !BillImportNormalize.isPlaceholder(compact) else { return nil }
        if compact.count == 3, compact.allSatisfy({ $0 >= "A" && $0 <= "Z" }) {
            return compact == "RMB" ? "CNY" : compact
        }
        for name in currencyNames where compact.contains(name.token) {
            return name.code
        }
        return compact
    }
}
