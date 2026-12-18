import Foundation

/// 读网页格式的表格：很多银行把一个 HTML 页面存成 `.xls` 让人下载。
///
/// 手写的单遍扫描，不用正则，不用 `XMLParser`（网页不是合法 XML）。取行数最多的那个 `<table>`；
/// `rowspan` / `colspan` 把值抄进被占的格；`<br>` 当空格；`<script>`、`<style>` 里的内容不要；实体按常见写法还原。
nonisolated enum BillImportHTMLTableReader {
    /// 开头多少字节里找 `<table`。
    private static let probeLength = 2048
    /// 一格最多占几列。
    private static let maxSpan = 512

    /// 文字像不像网页表格：去掉空白后以 `<html`、`<!doctype html`、`<table` 开头，或前 2 KB 里有 `<table` 或 `<html`（不分大小写）。
    ///
    /// 认前 2 KB 里的 `<html`，是为了开头带 `<?xml ...?>`、`<!-- saved from url=... -->` 或 `<head>` 很长、`<table` 在 2 KB 之后的网页。
    static func looksLikeHTML(_ text: String) -> Bool {
        var head = Array(text.utf8.prefix(probeLength + 64))
        // 去掉开头的空白和 BOM
        var start = 0
        while start < head.count, isSpace(head[start]) || head[start] == 0xEF || head[start] == 0xBB || head[start] == 0xBF {
            start += 1
        }
        head = Array(head[start...])
        let lowered = String(decoding: head.prefix(probeLength).map { lower($0) }, as: UTF8.self)
        if lowered.hasPrefix("<html") || lowered.hasPrefix("<!doctype html") || lowered.hasPrefix("<table") {
            return true
        }
        return lowered.contains("<table") || lowered.contains("<html")
    }

    /// 解析网页，取行数最多的表。
    ///
    /// - Parameters:
    ///   - text: 已解码的网页文字。
    ///   - maxRows: 所有表加起来最多多少行。
    /// - Returns: 那张表的非空行，每格已清理。
    /// - Throws: 没有表抛 `unsupportedType`，行太多抛 `tooLarge`。
    static func read(_ text: String, maxRows: Int = BillImportLimits.maxRows) throws -> [[String]] {
        let bytes = Array(text.utf8)
        var parser = Parser(bytes: bytes, maxRows: maxRows)
        try parser.run()
        var best: [[String]] = []
        for table in parser.finished where table.count > best.count {
            best = table
        }
        guard !best.isEmpty else { throw BillImportReadError.unsupportedType }
        return best
    }

    // MARK: - 字节小工具

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C
    }

    private static func lower(_ byte: UInt8) -> UInt8 {
        byte >= 65 && byte <= 90 ? byte + 32 : byte
    }

    private static func isNameByte(_ byte: UInt8) -> Bool {
        (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) || byte == 0x3A || byte == 0x2D
    }

    // MARK: - 表的搭建

    /// 一个还没排版的格。
    private nonisolated struct RawCell {
        var text: String
        var rowSpan: Int
        var columnSpan: Int
    }

    /// 正在读的一张表。
    private nonisolated struct TableBuilder {
        var rows: [[RawCell]] = []
        var currentRow: [RawCell]?
        var cellBytes: [UInt8]?
        var cellRowSpan = 1
        var cellColumnSpan = 1

        /// 收掉正在读的格。
        mutating func finishCell() {
            guard let bytes = cellBytes else { return }
            let text = BillImportHTMLTableReader.plainText(bytes)
            if currentRow == nil { currentRow = [] }
            currentRow?.append(RawCell(text: text, rowSpan: cellRowSpan, columnSpan: cellColumnSpan))
            cellBytes = nil
        }

        /// 收掉正在读的行。
        mutating func finishRow() {
            finishCell()
            if let row = currentRow { rows.append(row) }
            currentRow = nil
        }

        /// 排版：`rowspan` / `colspan` 占住的格抄上原来的值，整行空的丢掉，去掉行尾的空格。
        func layout() -> [[String]] {
            var result: [[String]] = []
            // 列号 → （要抄的值, 还要抄几行）
            var carried: [Int: (value: String, remaining: Int)] = [:]
            for rawRow in rows {
                var cells: [String] = []
                var column = 0

                func place(_ value: String, at index: Int) {
                    guard index < BillImportXLSXReader.maxColumns else { return }
                    if cells.count <= index {
                        cells.append(contentsOf: repeatElement("", count: index - cells.count + 1))
                    }
                    cells[index] = value
                }

                func usePending(at index: Int) -> Bool {
                    guard let carry = carried[index] else { return false }
                    place(carry.value, at: index)
                    if carry.remaining <= 1 {
                        carried[index] = nil
                    } else {
                        carried[index] = (carry.value, carry.remaining - 1)
                    }
                    return true
                }

                for cell in rawRow {
                    while usePending(at: column) { column += 1 }
                    for offset in 0..<cell.columnSpan {
                        place(cell.text, at: column + offset)
                        if cell.rowSpan > 1 {
                            carried[column + offset] = (cell.text, cell.rowSpan - 1)
                        }
                    }
                    column += cell.columnSpan
                }
                // 这一行右边还被上面的格占着的
                for index in carried.keys.sorted() where index >= column {
                    _ = usePending(at: index)
                }

                while let last = cells.last, last.isEmpty {
                    cells.removeLast()
                }
                if !cells.isEmpty { result.append(cells) }
            }
            return result
        }
    }

    // MARK: - 扫描

    /// 单遍扫描器。
    private nonisolated struct Parser {
        let bytes: [UInt8]
        let maxRows: Int
        var stack: [TableBuilder] = []
        var finished: [[[String]]] = []
        /// 已经收掉的表一共多少行。
        var finishedRows = 0

        init(bytes: [UInt8], maxRows: Int) {
            self.bytes = bytes
            self.maxRows = maxRows
        }

        mutating func run() throws {
            var index = 0
            let count = bytes.count
            while index < count {
                let byte = bytes[index]
                guard byte == 0x3C else {
                    // 普通文字：攒到正在读的格里
                    var end = index
                    while end < count, bytes[end] != 0x3C { end += 1 }
                    if !stack.isEmpty, stack[stack.count - 1].cellBytes != nil {
                        stack[stack.count - 1].cellBytes?.append(contentsOf: bytes[index..<end])
                    }
                    index = end
                    continue
                }

                // 注释
                if hasPrefix("<!--", at: index) {
                    index = find("-->", from: index + 4).map { $0 + 3 } ?? count
                    continue
                }
                guard index + 1 < count else { break }
                let next = bytes[index + 1]
                // <!DOCTYPE …>、<?xml …?>
                if next == 0x21 || next == 0x3F {
                    index = find(">", from: index + 2).map { $0 + 1 } ?? count
                    continue
                }
                let isClosing = next == 0x2F
                let nameStart = index + (isClosing ? 2 : 1)
                guard nameStart < count, BillImportHTMLTableReader.isNameByte(bytes[nameStart]) else {
                    // 孤零零的 `<`，当文字
                    if !stack.isEmpty, stack[stack.count - 1].cellBytes != nil {
                        stack[stack.count - 1].cellBytes?.append(byte)
                    }
                    index += 1
                    continue
                }
                var nameEnd = nameStart
                while nameEnd < count, BillImportHTMLTableReader.isNameByte(bytes[nameEnd]) { nameEnd += 1 }
                let name = String(decoding: bytes[nameStart..<nameEnd].map { BillImportHTMLTableReader.lower($0) }, as: UTF8.self)

                // 标签结束的 `>`（属性值里的引号要避开）
                var tagEnd = nameEnd
                var quote: UInt8 = 0
                while tagEnd < count {
                    let current = bytes[tagEnd]
                    if quote != 0 {
                        if current == quote { quote = 0 }
                    } else if current == 0x22 || current == 0x27 {
                        quote = current
                    } else if current == 0x3E {
                        break
                    }
                    tagEnd += 1
                }
                guard tagEnd < count else { break }
                let attributes = bytes[nameEnd..<tagEnd]
                index = tagEnd + 1

                if isClosing {
                    try handleClose(name)
                } else {
                    if name == "script" || name == "style" {
                        // 里面的内容整段不要
                        index = find("</" + name, from: index) ?? count
                        continue
                    }
                    try handleOpen(name, attributes: attributes)
                }
            }
            // 没写结束标签的表也收掉
            while !stack.isEmpty {
                try closeTable()
            }
        }

        private mutating func handleOpen(_ name: String, attributes: ArraySlice<UInt8>) throws {
            switch name {
            case "table":
                stack.append(TableBuilder())
            case "tr":
                guard !stack.isEmpty else { return }
                stack[stack.count - 1].finishRow()
                stack[stack.count - 1].currentRow = []
                try checkRowLimit()
            case "td", "th":
                guard !stack.isEmpty else { return }
                stack[stack.count - 1].finishCell()
                stack[stack.count - 1].cellBytes = []
                stack[stack.count - 1].cellRowSpan = spanValue("rowspan", in: attributes)
                stack[stack.count - 1].cellColumnSpan = spanValue("colspan", in: attributes)
            case "br", "p", "div", "li":
                if !stack.isEmpty, stack[stack.count - 1].cellBytes != nil {
                    stack[stack.count - 1].cellBytes?.append(0x20)
                }
            default:
                break
            }
        }

        private mutating func handleClose(_ name: String) throws {
            switch name {
            case "td", "th":
                guard !stack.isEmpty else { return }
                stack[stack.count - 1].finishCell()
            case "tr":
                guard !stack.isEmpty else { return }
                stack[stack.count - 1].finishRow()
                try checkRowLimit()
            case "table":
                try closeTable()
            case "p", "div", "li":
                if !stack.isEmpty, stack[stack.count - 1].cellBytes != nil {
                    stack[stack.count - 1].cellBytes?.append(0x20)
                }
            default:
                break
            }
        }

        /// 收掉最里面的表，排版后放进结果。
        private mutating func closeTable() throws {
            guard var builder = stack.popLast() else { return }
            builder.finishRow()
            finishedRows += builder.rows.count
            finished.append(builder.layout())
        }

        /// 行数超过上限的两倍（空行也算，排版后再按非空行数查一次）抛 `tooLarge`。
        private func checkRowLimit() throws {
            let current = finishedRows + stack.reduce(0) { $0 + $1.rows.count }
            guard current <= maxRows * 2 else { throw BillImportReadError.tooLarge }
        }

        /// `rowspan="3"` 这类属性的值，限制在 1…512；没有或写坏了是 1。
        private func spanValue(_ key: String, in attributes: ArraySlice<UInt8>) -> Int {
            let target = Array(key.utf8)
            var index = attributes.startIndex
            let end = attributes.endIndex
            while index < end {
                // 属性名
                while index < end, BillImportHTMLTableReader.isSpace(attributes[index]) || attributes[index] == 0x2F { index += 1 }
                let nameStart = index
                while index < end, attributes[index] != 0x3D, !BillImportHTMLTableReader.isSpace(attributes[index]) { index += 1 }
                let nameBytes = attributes[nameStart..<index].map { BillImportHTMLTableReader.lower($0) }
                while index < end, BillImportHTMLTableReader.isSpace(attributes[index]) { index += 1 }
                guard index < end, attributes[index] == 0x3D else { continue }
                index += 1
                while index < end, BillImportHTMLTableReader.isSpace(attributes[index]) { index += 1 }
                // 属性值：带引号或不带
                var valueBytes: [UInt8] = []
                if index < end, attributes[index] == 0x22 || attributes[index] == 0x27 {
                    let quote = attributes[index]
                    index += 1
                    while index < end, attributes[index] != quote {
                        valueBytes.append(attributes[index])
                        index += 1
                    }
                    if index < end { index += 1 }
                } else {
                    while index < end, !BillImportHTMLTableReader.isSpace(attributes[index]) {
                        valueBytes.append(attributes[index])
                        index += 1
                    }
                }
                if nameBytes == target {
                    var value = 0
                    for byte in valueBytes {
                        guard byte >= 48, byte <= 57 else { break }
                        value = min(value * 10 + Int(byte) - 48, 100_000)
                    }
                    return min(max(value, 1), BillImportHTMLTableReader.maxSpan)
                }
            }
            return 1
        }

        private func hasPrefix(_ prefix: String, at index: Int) -> Bool {
            let needle = Array(prefix.utf8)
            guard index + needle.count <= bytes.count else { return false }
            for offset in 0..<needle.count where bytes[index + offset] != needle[offset] {
                return false
            }
            return true
        }

        /// 从 `start` 往后找第一个 `needle`（ASCII，不分大小写）的位置。
        private func find(_ needle: String, from start: Int) -> Int? {
            let target = Array(needle.utf8).map { BillImportHTMLTableReader.lower($0) }
            guard !target.isEmpty, start >= 0, bytes.count >= target.count else { return nil }
            var index = start
            let last = bytes.count - target.count
            while index <= last {
                var matched = true
                for offset in 0..<target.count where BillImportHTMLTableReader.lower(bytes[index + offset]) != target[offset] {
                    matched = false
                    break
                }
                if matched { return index }
                index += 1
            }
            return nil
        }
    }

    // MARK: - 格里的文字

    /// 一格的原始字节变成文字：还原实体、空白（含不换行空格）合成一个空格、去首尾。
    fileprivate static func plainText(_ bytes: [UInt8]) -> String {
        var scalars = String.UnicodeScalarView()
        let decoded = decodeEntities(String(decoding: bytes, as: UTF8.self))
        var lastWasSpace = false
        for scalar in decoded.unicodeScalars {
            let isBlank = scalar == "\u{00A0}" || scalar == "\u{3000}" || scalar == "\u{FEFF}"
                || scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r"
            if isBlank {
                if !lastWasSpace { scalars.append(" ") }
                lastWasSpace = true
            } else {
                scalars.append(scalar)
                lastWasSpace = false
            }
        }
        return BillImportCellText.clean(String(scalars))
    }

    /// 还原 `&nbsp; &amp; &lt; &gt; &quot; &apos; &#123; &#x7B;`（和 `&yen;` 等几个常见的）；不认识的原样留着。
    static func decodeEntities(_ text: String) -> String {
        guard text.utf8.contains(0x26) else { return text }
        let bytes = Array(text.utf8)
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            guard byte == 0x26 else {
                result.append(byte)
                index += 1
                continue
            }
            // 往后最多 12 个字节里找 `;`
            var end = index + 1
            let limit = min(bytes.count, index + 13)
            while end < limit, bytes[end] != 0x3B, bytes[end] != 0x26, bytes[end] != 0x20 { end += 1 }
            guard end < limit, bytes[end] == 0x3B, end > index + 1 else {
                result.append(byte)
                index += 1
                continue
            }
            let name = String(decoding: bytes[(index + 1)..<end], as: UTF8.self)
            if let replacement = entityText(name) {
                result.append(contentsOf: Array(replacement.utf8))
                index = end + 1
            } else {
                result.append(byte)
                index += 1
            }
        }
        return String(decoding: result, as: UTF8.self)
    }

    /// 一个实体的内容（不含 `&` 和 `;`）对应的文字。
    private static func entityText(_ name: String) -> String? {
        switch name {
        case "nbsp", "ensp", "emsp", "thinsp": return " "
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "yen": return "¥"
        case "ldquo", "rdquo": return "\""
        default: break
        }
        guard name.hasPrefix("#") else { return nil }
        let digits = name.dropFirst()
        let value: UInt32?
        if digits.hasPrefix("x") || digits.hasPrefix("X") {
            value = UInt32(digits.dropFirst(), radix: 16)
        } else {
            value = UInt32(digits, radix: 10)
        }
        guard let value, let scalar = Unicode.Scalar(value) else { return nil }
        return String(Character(scalar))
    }
}
