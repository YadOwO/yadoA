import Foundation

/// 读 SpreadsheetML 2003（Excel 2003 的「XML 电子表格」，常被存成 `.xls`）：每张可见工作表读成一张文字表。
///
/// 认 `Row` / `Cell` 的 `ss:Index`、`ss:MergeAcross` / `ss:MergeDown`（值抄到被占的格）；`DateTime` 写成 `yyyy-MM-dd HH:mm:ss`，数字照原文。
nonisolated enum BillImportSpreadsheetMLReader {
    /// 开头多少字符里找标记。
    private static let probeLength = 4096

    /// 文字是不是 SpreadsheetML：以 `<?xml` 开头，开头一段里有 `<Workbook` 和 `urn:schemas-microsoft-com:office:spreadsheet`。
    static func looksLikeSpreadsheetML(_ text: String) -> Bool {
        let head = String(decoding: Array(text.utf8.prefix(probeLength)), as: UTF8.self).lowercased()
        let trimmed = head.drop { $0.isWhitespace || $0 == "\u{FEFF}" }
        return trimmed.hasPrefix("<?xml")
            && head.contains("<workbook")
            && head.contains("urn:schemas-microsoft-com:office:spreadsheet")
    }

    /// 读出每张可见工作表。
    ///
    /// - Parameters:
    ///   - text: 已解码的 XML 文字（里面声明的编码不用管，这里去掉声明按 UTF-8 解析）。
    ///   - maxRows: 所有表加起来最多多少行。
    /// - Returns: 按顺序的可见工作表。
    /// - Throws: 解析不出任何表抛 `unreadable`，行太多抛 `tooLarge`。
    static func read(_ text: String, maxRows: Int = BillImportLimits.maxRows) throws -> [(name: String, rows: [[String]])] {
        var body = Array(text.utf8)
        // 文字已经解成 Unicode，XML 声明里的 encoding 不能再信（GBK 的声明配 UTF-8 字节会解错），整句去掉
        var start = 0
        while start < body.count, body[start] == 0x20 || body[start] == 0x09 || body[start] == 0x0A || body[start] == 0x0D {
            start += 1
        }
        if body.count >= start + 5, Array(body[start..<(start + 5)]) == Array("<?xml".utf8) {
            var index = start + 5
            while index + 1 < body.count, !(body[index] == 0x3F && body[index + 1] == 0x3E) { index += 1 }
            if index + 1 < body.count { body.removeFirst(index + 2) }
        }

        let delegate = SheetsDelegate(maxRows: maxRows)
        let parser = XMLParser(data: Data(body))
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        let succeeded = parser.parse()
        if delegate.exceededRows { throw BillImportReadError.tooLarge }
        guard succeeded || !delegate.sheets.isEmpty else { throw BillImportReadError.unreadable }

        var visible = delegate.sheets.filter { !$0.hidden }
        if visible.isEmpty, let first = delegate.sheets.first { visible = [first] }
        var totalRows = 0
        for sheet in visible {
            totalRows += sheet.rows.count
            guard totalRows <= maxRows else { throw BillImportReadError.tooLarge }
        }
        return visible.map { ($0.name, $0.rows) }
    }

    /// 一个 `DateTime` 值（`2024-03-05T12:30:00.000`）写成 `yyyy-MM-dd HH:mm:ss`：T 换成空格，去掉小数和时区；没有时间的原样。
    static func dateTimeText(_ raw: String) -> String {
        guard let separator = raw.firstIndex(where: { $0 == "T" || $0 == "t" }) else { return raw }
        let date = raw[raw.startIndex..<separator]
        var time = String(raw[raw.index(after: separator)...])
        if let cut = time.firstIndex(where: { $0 == "." || $0 == "Z" || $0 == "z" || $0 == "+" }) {
            time = String(time[time.startIndex..<cut])
        }
        // `12:30:00-08:00` 这种带负号的时区
        if time.count > 8 { time = String(time.prefix(8)) }
        return time.isEmpty ? String(date) : "\(date) \(time)"
    }

    // MARK: - XML 代理

    /// 读完的一张表。
    fileprivate nonisolated struct SheetResult {
        var name: String
        var hidden: Bool
        var rows: [[String]]
    }

    fileprivate nonisolated final class SheetsDelegate: NSObject, XMLParserDelegate {
        private let maxRows: Int
        private(set) var sheets: [SheetResult] = []
        private(set) var exceededRows = false

        // 当前工作表
        private var inWorksheet = false
        private var sheetName = ""
        private var sheetHidden = false
        private var sawTable = false
        private var grid: [Int: [String]] = [:]
        private var merges: [BillImportMergeRange] = []
        private var inTable = false

        // 当前行、格
        private var rowNumber = -1
        private var columnNumber = 0
        private var cellRow = 0
        private var cellColumn = 0
        private var mergeAcross = 0
        private var mergeDown = 0
        private var cellOpen = false
        private var inComment = false

        // 当前 Data
        private var dataType = ""
        private var dataText = ""
        private var dataDepth = 0
        private var cellText = ""

        // WorksheetOptions/Visible
        private var capturingVisible = false
        private var visibleText = ""

        init(maxRows: Int) {
            self.maxRows = maxRows
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            if dataDepth > 0 {
                // Data 里嵌着 <B>、<Font> 这类富文本标签，文字照收
                dataDepth += 1
                return
            }
            switch BillImportXLSXReader.localName(elementName) {
            case "Worksheet":
                inWorksheet = true
                sheetName = BillImportXLSXReader.attribute("Name", in: attributeDict) ?? ""
                sheetHidden = false
                sawTable = false
                grid = [:]
                merges = []
                rowNumber = -1
            case "Table":
                // 一张工作表只读第一个 Table
                inTable = inWorksheet && !sawTable
                sawTable = true
            case "Row":
                guard inTable else { return }
                if let index = BillImportXLSXReader.attribute("Index", in: attributeDict).flatMap({ Int($0) }),
                   (1...BillImportMergedCells.maxIndexValue).contains(index) {
                    rowNumber = index - 1
                } else {
                    rowNumber += 1
                }
                columnNumber = 0
            case "Cell":
                guard inTable else { return }
                if let index = BillImportXLSXReader.attribute("Index", in: attributeDict).flatMap({ Int($0) }),
                   (1...BillImportMergedCells.maxIndexValue).contains(index) {
                    columnNumber = index - 1
                }
                cellRow = max(rowNumber, 0)
                cellColumn = columnNumber
                // 跨度来自文件，钳到上限，后面 cellRow + mergeDown 这类加法才不会溢出
                mergeAcross = min(
                    max(BillImportXLSXReader.attribute("MergeAcross", in: attributeDict).flatMap { Int($0) } ?? 0, 0),
                    BillImportMergedCells.maxIndexValue
                )
                mergeDown = min(
                    max(BillImportXLSXReader.attribute("MergeDown", in: attributeDict).flatMap { Int($0) } ?? 0, 0),
                    BillImportMergedCells.maxIndexValue
                )
                cellOpen = true
                cellText = ""
                dataType = ""
            case "Comment":
                inComment = true
            case "Data":
                guard cellOpen, !inComment else { return }
                dataType = BillImportXLSXReader.attribute("Type", in: attributeDict) ?? "String"
                dataText = ""
                dataDepth = 1
            case "Visible":
                if inWorksheet {
                    capturingVisible = true
                    visibleText = ""
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if dataDepth > 0 {
                dataText += string
            } else if capturingVisible {
                visibleText += string
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if dataDepth > 0 {
                dataDepth -= 1
                if dataDepth == 0 { finishData() }
                return
            }
            switch BillImportXLSXReader.localName(elementName) {
            case "Cell":
                guard cellOpen else { return }
                cellOpen = false
                BillImportMergedCells.setCell(&grid, row: cellRow, column: cellColumn, text: cellText)
                if mergeAcross > 0 || mergeDown > 0 {
                    merges.append(BillImportMergeRange(
                        firstRow: cellRow,
                        lastRow: cellRow + mergeDown,
                        firstColumn: cellColumn,
                        lastColumn: cellColumn + mergeAcross
                    ))
                }
                columnNumber = cellColumn + mergeAcross + 1
            case "Comment":
                inComment = false
            case "Table":
                inTable = false
            case "Visible":
                capturingVisible = false
                let state = visibleText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                sheetHidden = state == "sheethidden" || state == "sheetveryhidden"
            case "Worksheet":
                finishSheet(parser)
            default:
                break
            }
        }

        /// 一个 Data 读完：按类型整理文字。
        private func finishData() {
            switch dataType {
            case "DateTime":
                cellText = BillImportSpreadsheetMLReader.dateTimeText(dataText.trimmingCharacters(in: .whitespacesAndNewlines))
            case "Boolean":
                let value = dataText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                cellText = value == "1" || value == "true" ? "TRUE" : "FALSE"
            default:
                cellText = dataText
            }
        }

        /// 一张工作表读完：抄合并单元格的值，整理成行。
        private func finishSheet(_ parser: XMLParser) {
            guard inWorksheet else { return }
            inWorksheet = false
            if !merges.isEmpty {
                BillImportMergedCells.fill(&grid, ranges: merges)
            }
            let rows = BillImportMergedCells.compact(grid)
            if rows.count > maxRows {
                exceededRows = true
                parser.abortParsing()
                return
            }
            sheets.append(SheetResult(name: sheetName, hidden: sheetHidden, rows: rows))
            grid = [:]
            merges = []
        }
    }
}
