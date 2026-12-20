import CoreFoundation
import Foundation

/// 账单文件里文字的编码识别。
nonisolated enum BillImportTextEncoding {
    /// GB18030（兼容 GBK、GB2312），支付宝、老版微信导出的 CSV 用它。
    static let gb18030 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
    )

    /// Big5（繁体中文 Windows 导出的表格）。
    static let big5 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))
    )

    /// 把文件字节解成文字。
    ///
    /// 依次试：UTF-8 BOM、UTF-16 LE/BE BOM、文件自己声明的编码、合法 UTF-8；然后 GB18030 和 Big5 都试，两种都能解出时取汉字更多的那种
    /// （一样多取 GB18030）；再试 Windows-1252，最后按 Latin-1 兜底（任何字节都能解）。
    ///
    /// - Parameter data: 文件字节。
    /// - Returns: 解出的文字，已去掉 BOM；UTF-16 BOM 后的内容解不出时为 nil。
    static func decode(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(3))
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            return String(decoding: data.dropFirst(3), as: UTF8.self)
        }
        if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xFE {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
        }
        if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian)
        }
        // HTML 或 XML 自己声明了编码（`<meta charset=gbk>`、`<?xml encoding="gb2312"?>`）就照它解，解不出再往下试
        if let declared = declaredEncoding(in: data), let text = String(data: data, encoding: declared) {
            return text
        }
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        // GB18030 几乎能无错解开常见的 Big5 字节，不能先试到谁就用谁：两种都解得开时比汉字数
        let gbText = String(data: data, encoding: gb18030)
        let big5Text = String(data: data, encoding: big5)
        if let gbText, let big5Text {
            return hanCount(big5Text) > hanCount(gbText) ? big5Text : gbText
        }
        if let text = gbText ?? big5Text {
            return text
        }
        if let text = String(data: data, encoding: .windowsCP1252) {
            return text
        }
        return String(data: data, encoding: .isoLatin1)
    }

    /// 文字里常用汉字（U+4E00…U+9FFF）的个数，用来在 GB18030 和 Big5 的解码结果里挑对的那个。
    ///
    /// Big5 的字节按 GB18030 解会变成假名、制表符和私用区字符，汉字少；解对了汉字更多。
    /// 数一样多时 `decode` 取 GB18030，支付宝这类 GBK 文件不受影响。
    ///
    /// - Parameter text: 解出的文字。
    /// - Returns: 汉字个数。
    private static func hanCount(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { count, scalar in
            (0x4E00 ... 0x9FFF).contains(scalar.value) ? count + 1 : count
        }
    }
}

nonisolated extension BillImportTextEncoding {
    /// 看文件开头 2 KB 里 HTML 的 `<meta charset=…>` / `content="…; charset=…"`，或 XML 声明里的 `encoding="…"`。
    ///
    /// 只有开头出现 `<meta` 或 `<?xml` 才找，普通 CSV 不受影响。只认中文账单常见的几种：GBK 系、Big5、UTF-8、Windows-1252 / Latin-1。
    ///
    /// - Parameter data: 文件字节。
    /// - Returns: 声明的编码；没有声明或不认识为 nil。
    static func declaredEncoding(in data: Data) -> String.Encoding? {
        guard let head = String(data: data.prefix(2048), encoding: .isoLatin1)?.lowercased(),
              head.contains("<meta") || head.contains("<?xml")
        else { return nil }
        for key in ["charset=", "encoding="] {
            guard let range = head.range(of: key) else { continue }
            var name = ""
            for character in head[range.upperBound...] {
                if name.isEmpty, character == "\"" || character == "'" || character == " " { continue }
                guard character.isASCII, character.isLetter || character.isNumber || character == "-" || character == "_" else { break }
                name.append(character)
            }
            switch name {
            case "gbk", "gb2312", "gb18030", "gb_2312-80", "x-gbk":
                return gb18030
            case "big5", "big5-hkscs":
                return big5
            case "utf-8", "utf8":
                return .utf8
            case "iso-8859-1", "latin1", "windows-1252":
                return .windowsCP1252
            default:
                continue
            }
        }
        return nil
    }
}

/// 一格文字的清理规则，CSV 和 xlsx 共用。
nonisolated enum BillImportCellText {
    /// 去掉首尾的这些字符：空白、换行、制表符，加上零宽空格和 BOM。
    private static let trimSet: CharacterSet = {
        var set = CharacterSet.whitespacesAndNewlines
        set.insert(charactersIn: "\u{FEFF}\u{200B}")
        return set
    }()

    /// 清理一格：去首尾空白和制表符（微信、支付宝的单号前后常带 `\t`），去掉 Excel 的 `="123"` 包装。
    ///
    /// - Parameter raw: 读出来的原样文字。
    /// - Returns: 清理后的文字。
    static func clean(_ raw: String) -> String {
        var value = trimmed(raw)
        if value.hasPrefix("=\""), value.hasSuffix("\""), value.unicodeScalars.count >= 3 {
            value = trimmed(String(value.dropFirst(2).dropLast()))
        }
        return value
    }

    /// 去首尾空白；两头都不是空白时原样返回，省掉大多数格的 Foundation 调用。
    static func trimmed(_ raw: String) -> String {
        guard let first = raw.unicodeScalars.first, let last = raw.unicodeScalars.last else { return raw }
        guard trimSet.contains(first) || trimSet.contains(last) else { return raw }
        return raw.trimmingCharacters(in: trimSet)
    }
}

/// CSV 解析：选分隔符、按 RFC 4180 拆格（引号、`""` 转义、引号里换行）、CRLF/LF/CR 都认。
nonisolated enum BillImportCSVParser {
    /// 候选的分隔符：逗号、制表符、分号。
    static let delimiters: [UInt8] = [0x2C, 0x09, 0x3B]

    /// 解析一整份 CSV 文字。
    ///
    /// 每格按 `BillImportCellText.clean` 清理；整行全空的行丢掉。
    ///
    /// - Parameters:
    ///   - text: 已解码的文字。
    ///   - maxRows: 最多多少行（不含丢掉的空行）。
    /// - Returns: 全部非空行。
    /// - Throws: 超过 `maxRows` 抛 `BillImportReadError.tooLarge`。
    static func parse(_ text: String, maxRows: Int = BillImportLimits.maxRows) throws -> [[String]] {
        let bytes = Array(text.utf8)
        let delimiter = detectDelimiter(bytes)
        let quote: UInt8 = 0x22
        let carriageReturn: UInt8 = 0x0D
        let lineFeed: UInt8 = 0x0A

        var rows: [[String]] = []
        var row: [String] = []
        var cell: [UInt8] = []
        var inQuotes = false
        // 这一格到目前只有空白（引号出现在格首时才当作引号开头）
        var cellIsBlank = true

        func finishCell() {
            let value = BillImportCellText.clean(String(decoding: cell, as: UTF8.self))
            row.append(value)
            cell.removeAll(keepingCapacity: true)
            cellIsBlank = true
        }

        func finishRow() throws {
            finishCell()
            if row.contains(where: { !$0.isEmpty }) {
                guard rows.count < maxRows else { throw BillImportReadError.tooLarge }
                rows.append(row)
            }
            row = []
            row.reserveCapacity(16)
        }

        let count = bytes.count
        var index = 0
        while index < count {
            let byte = bytes[index]
            if inQuotes {
                if byte == quote {
                    if index + 1 < count, bytes[index + 1] == quote {
                        cell.append(quote)
                        index += 2
                        continue
                    }
                    inQuotes = false
                } else {
                    cell.append(byte)
                }
                index += 1
                continue
            }

            switch byte {
            case quote:
                if cellIsBlank {
                    // 格首（前面只有空白）的引号：进入引号段，丢掉前面的空白
                    cell.removeAll(keepingCapacity: true)
                    inQuotes = true
                    cellIsBlank = false
                } else {
                    cell.append(byte)
                }
            case delimiter:
                finishCell()
            case carriageReturn:
                try finishRow()
                if index + 1 < count, bytes[index + 1] == lineFeed {
                    index += 1
                }
            case lineFeed:
                try finishRow()
            default:
                cell.append(byte)
                if byte != 0x20, byte != 0x09 {
                    cellIsBlank = false
                }
            }
            index += 1
        }
        if !cell.isEmpty || !row.isEmpty || inQuotes {
            try finishRow()
        }
        return rows
    }

    /// 在前 50 行里选分隔符：每行（引号外）出现的次数最稳定的那个。
    ///
    /// 先看「出现次数等于众数的行」有几行，多的胜；一样多时众数大的胜；都没有出现时用逗号。
    /// 开头的说明行通常一个分隔符都没有，只统计出现过的行，免得被说明行带偏。
    static func detectDelimiter(_ bytes: [UInt8], sampleLines: Int = 50) -> UInt8 {
        let quote: UInt8 = 0x22
        var counts: [[Int]] = Array(repeating: [], count: delimiters.count)
        var current = [Int](repeating: 0, count: delimiters.count)
        var inQuotes = false
        var lines = 0
        var index = 0
        var lineHasContent = false

        func finishLine() {
            if lineHasContent {
                for slot in delimiters.indices {
                    counts[slot].append(current[slot])
                }
                lines += 1
            }
            current = [Int](repeating: 0, count: delimiters.count)
            lineHasContent = false
        }

        while index < bytes.count, lines < sampleLines {
            let byte = bytes[index]
            if byte == quote {
                inQuotes.toggle()
                lineHasContent = true
            } else if !inQuotes, byte == 0x0A || byte == 0x0D {
                finishLine()
            } else if !inQuotes, let slot = delimiters.firstIndex(of: byte) {
                current[slot] += 1
                lineHasContent = true
            } else if byte != 0x20 {
                lineHasContent = true
            }
            index += 1
        }
        if lines < sampleLines {
            finishLine()
        }

        var best: (delimiter: UInt8, stableLines: Int, mode: Int) = (delimiters[0], 0, 0)
        for slot in delimiters.indices {
            var frequency: [Int: Int] = [:]
            for value in counts[slot] where value > 0 {
                frequency[value, default: 0] += 1
            }
            guard let top = frequency.max(by: { lhs, rhs in
                lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key < rhs.key
            }) else { continue }
            if top.value > best.stableLines || (top.value == best.stableLines && top.key > best.mode) {
                best = (delimiters[slot], top.value, top.key)
            }
        }
        return best.delimiter
    }
}
