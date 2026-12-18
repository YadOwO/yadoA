import Foundation

/// 读 xlsx：每张可见工作表读成一张文字表。共享字符串（含富文本）、日期样式、`date1904`、合并单元格，表格本身用 `XMLParser` 流式解析。
nonisolated enum BillImportXLSXReader {
    /// 一行最多读多少列，再往右的格不要（有的表把格式刷到 XFD 列）。
    static let maxColumns = 512

    /// 压缩包是不是 xlsx：有 `[Content_Types].xml` 和 `xl/` 下的文件。
    static func isWorkbook(_ archive: BillImportZipArchive) -> Bool {
        archive.entry(named: "[Content_Types].xml") != nil
            && archive.entries.contains { $0.name.hasPrefix("xl/") }
    }

    /// 读出每张可见的表；合并单元格的值抄到整个区域。
    ///
    /// - Parameters:
    ///   - archive: xlsx 的 zip。
    ///   - password: 条目加密时用（xlsx 本身一般不加密）。
    ///   - maxRows: 所有表加起来最多多少行（整行全空的不算）。
    /// - Returns: 按工作簿顺序的可见工作表（没有可见表时是第一张隐藏表），每格已清理。
    /// - Throws: `BillImportReadError`。
    static func read(
        _ archive: BillImportZipArchive,
        password: String?,
        maxRows: Int = BillImportLimits.maxRows
    ) throws -> [(name: String, rows: [[String]])] {
        let workbook = try parseWorkbook(archive, password: password)
        let worksheets = Self.sheetEntries(in: archive, workbook: workbook, password: password)
        guard !worksheets.isEmpty else { throw BillImportReadError.unreadable }

        var sharedStrings: [String] = []
        if let entry = archive.entry(named: "xl/sharedStrings.xml") {
            sharedStrings = try parseSharedStrings(archive.contents(of: entry, password: password))
        }
        var styles: [CellStyle] = []
        if let entry = archive.entry(named: "xl/styles.xml") {
            styles = try parseStyles(archive.contents(of: entry, password: password))
        }

        var result: [(name: String, rows: [[String]])] = []
        var totalRows = 0
        var failed = false
        for worksheet in worksheets {
            let sheetBytes = try archive.contents(of: worksheet.entry, password: password)
            let delegate = SheetParserDelegate(
                sharedStrings: sharedStrings,
                styles: styles,
                date1904: workbook.date1904,
                maxRows: maxRows
            )
            let parser = XMLParser(data: Data(sheetBytes))
            parser.shouldResolveExternalEntities = false
            parser.delegate = delegate
            let succeeded = parser.parse()
            if delegate.exceededRows {
                throw BillImportReadError.tooLarge
            }
            guard succeeded || !delegate.rows.isEmpty else {
                failed = true
                continue
            }

            var rows = delegate.rows
            if !delegate.mergeRanges.isEmpty {
                // 空行已经丢了，按原来的行号放回稀疏表再抄合并单元格的值
                var grid: [Int: [String]] = [:]
                for (index, row) in rows.enumerated() {
                    grid[delegate.rowNumbers[index]] = row
                }
                BillImportMergedCells.fill(&grid, ranges: delegate.mergeRanges)
                rows = BillImportMergedCells.compact(grid)
            }
            totalRows += rows.count
            guard totalRows <= maxRows else { throw BillImportReadError.tooLarge }
            result.append((worksheet.name, rows))
        }
        if result.isEmpty, failed { throw BillImportReadError.unreadable }
        return result
    }

    // MARK: - 工作簿

    /// `xl/workbook.xml` 里要用的东西。
    nonisolated struct Workbook: Sendable {
        /// 是否 1904 日期体系。
        var date1904: Bool
        /// 按顺序的表：关系 ID 和是否隐藏。
        var sheets: [Sheet]
    }

    /// 工作簿里的一张表。
    nonisolated struct Sheet: Sendable {
        /// 工作表名。
        var name: String
        /// 在 `workbook.xml.rels` 里的关系 ID。
        var relationID: String
        /// 是否隐藏。
        var hidden: Bool
    }

    /// 读 `xl/workbook.xml`；没有这个文件时当作只有一张默认表。
    static func parseWorkbook(_ archive: BillImportZipArchive, password: String?) throws -> Workbook {
        guard let entry = archive.entry(named: "xl/workbook.xml") else {
            return Workbook(date1904: false, sheets: [])
        }
        let bytes = try archive.contents(of: entry, password: password)
        var workbook = Workbook(date1904: false, sheets: [])
        visitElements(in: bytes) { name, attributes, _ in
            switch name {
            case "workbookPr":
                let value = BillImportXLSXReader.attribute("date1904", in: attributes)?.lowercased()
                workbook.date1904 = value == "1" || value == "true"
            case "sheet":
                guard let relationID = BillImportXLSXReader.attribute("id", in: attributes) else { return }
                let state = BillImportXLSXReader.attribute("state", in: attributes) ?? "visible"
                let name = BillImportXLSXReader.attribute("name", in: attributes) ?? ""
                workbook.sheets.append(Sheet(name: name, relationID: relationID, hidden: state != "visible"))
            default:
                break
            }
        }
        return workbook
    }

    /// 找每张可见表对应的条目（按工作簿顺序）；一张都对不上时退回第一张隐藏表，再退回 `xl/worksheets/` 下的第一个文件。
    private static func sheetEntries(
        in archive: BillImportZipArchive,
        workbook: Workbook,
        password: String?
    ) -> [(name: String, entry: BillImportZipArchive.Entry)] {
        var targets: [String: String] = [:]
        if let entry = archive.entry(named: "xl/_rels/workbook.xml.rels"),
           let bytes = try? archive.contents(of: entry, password: password) {
            visitElements(in: bytes) { name, attributes, _ in
                guard name == "Relationship",
                      let id = BillImportXLSXReader.attribute("Id", in: attributes),
                      let target = BillImportXLSXReader.attribute("Target", in: attributes)
                else { return }
                targets[id] = target
            }
        }

        func resolve(_ sheet: Sheet) -> (name: String, entry: BillImportZipArchive.Entry)? {
            guard let target = targets[sheet.relationID],
                  let entry = archive.entry(named: resolvedPath(target))
            else { return nil }
            return (sheet.name, entry)
        }

        let visible = workbook.sheets.filter { !$0.hidden }.compactMap { resolve($0) }
        if !visible.isEmpty { return visible }
        if let hidden = workbook.sheets.filter({ $0.hidden }).compactMap({ resolve($0) }).first {
            return [hidden]
        }
        if let entry = archive.entries
            .filter({ $0.name.hasPrefix("xl/worksheets/") && $0.name.hasSuffix(".xml") && !$0.name.contains("_rels") })
            .min(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            return [("Sheet1", entry)]
        }
        return []
    }

    /// 关系里的 Target 换成 zip 里的路径：`/xl/...` 去掉开头斜杠，相对路径接在 `xl/` 后面。
    static func resolvedPath(_ target: String) -> String {
        if target.hasPrefix("/") {
            return String(target.dropFirst())
        }
        var parts = ["xl"]
        for component in target.split(separator: "/") {
            if component == ".." {
                if !parts.isEmpty { parts.removeLast() }
            } else if component != "." {
                parts.append(String(component))
            }
        }
        return parts.joined(separator: "/")
    }

    // MARK: - 共享字符串

    /// 读 `xl/sharedStrings.xml`：每个 `<si>` 是一条，富文本的多段 `<r><t>` 接起来，注音 `<rPh>` 不要。
    static func parseSharedStrings(_ bytes: [UInt8]) throws -> [String] {
        let delegate = SharedStringsDelegate()
        let parser = XMLParser(data: Data(bytes))
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() || !delegate.strings.isEmpty else { throw BillImportReadError.unreadable }
        return delegate.strings
    }

    // MARK: - 样式

    /// 一个单元格样式（`cellXfs` 里的一项）对数字的读法。
    nonisolated enum CellStyle: Equatable, Sendable {
        /// 普通数字。
        case number
        /// 日期（可带时间）。
        case date
        /// 只有时间。
        case time
    }

    /// 读 `xl/styles.xml`：`cellXfs` 里每个 `xf` 的 numFmtId 换成日期 / 时间 / 普通数字。
    static func parseStyles(_ bytes: [UInt8]) throws -> [CellStyle] {
        var customFormats: [Int: String] = [:]
        var formatIDs: [Int] = []
        visitElements(in: bytes) { name, attributes, parents in
            if name == "numFmt",
               let id = BillImportXLSXReader.attribute("numFmtId", in: attributes).flatMap({ Int($0) }),
               let code = BillImportXLSXReader.attribute("formatCode", in: attributes) {
                customFormats[id] = code
            } else if name == "xf", parents.last == "cellXfs" {
                formatIDs.append(BillImportXLSXReader.attribute("numFmtId", in: attributes).flatMap { Int($0) } ?? 0)
            }
        }
        return formatIDs.map { style(forFormatID: $0, customFormats: customFormats) }
    }

    /// 一个 numFmtId 是日期、时间还是普通数字。
    ///
    /// 内置 14–17、22 是日期，18–21、45–47 是时间；自定义格式看去掉引号、方括号和转义后的格式码。
    static func style(forFormatID id: Int, customFormats: [Int: String]) -> CellStyle {
        if let code = customFormats[id] {
            return style(forFormatCode: code)
        }
        switch id {
        case 14...17, 22, 27...36, 50...58: return .date
        case 18...21, 45...47: return .time
        default: return .number
        }
    }

    /// 自定义格式码是不是日期：去掉 `"…"`、`[…]`、`\x`、`_x`、`*x` 后，含 y、d 算日期，含 h、s 算时间，只有 m 也算日期（月份）。
    static func style(forFormatCode code: String) -> CellStyle {
        var cleaned = ""
        var iterator = code.makeIterator()
        var inQuotes = false
        var inBrackets = false
        while let character = iterator.next() {
            if inQuotes {
                if character == "\"" { inQuotes = false }
                continue
            }
            if inBrackets {
                if character == "]" { inBrackets = false }
                continue
            }
            switch character {
            case "\"": inQuotes = true
            case "[": inBrackets = true
            case "\\", "_", "*": _ = iterator.next()
            default: cleaned.append(character)
            }
        }
        let lowered = cleaned.lowercased()
        // 只看第一段（正数的格式），够判断
        let firstSection = lowered.split(separator: ";", omittingEmptySubsequences: false).first.map(String.init) ?? lowered
        if firstSection.contains("y") || firstSection.contains("d") { return .date }
        if firstSection.contains("h") || firstSection.contains("s") { return .time }
        if firstSection.contains("m") { return .date }
        return .number
    }

    // MARK: - 单元格的值

    /// 数字格按显示的样子写成文字：普通数字原样；科学计数法或浮点尾巴（`28.499999999999996`）按 15 位有效数字整理。
    static func displayNumber(_ raw: String) -> String {
        guard raw.contains("E") || raw.contains("e") || raw.utf8.count > 16 else { return raw }
        guard let value = Double(raw), value.isFinite else { return raw }
        let rounded = String(format: "%.15g", value)
        guard let decimal = Decimal(string: rounded, locale: Locale(identifier: "en_US_POSIX")) else { return rounded }
        return decimal.description
    }

    /// 日期、时间样式的数字格写成文字：日期 `yyyy-MM-dd HH:mm:ss`（没有时刻的只写日期），不到一天的时间格写 `HH:mm:ss`。
    static func displayDate(_ raw: String, style: CellStyle, date1904: Bool) -> String {
        guard let serial = Double(raw) else { return raw }
        return displayDate(serial: serial, style: style, date1904: date1904) ?? raw
    }

    /// 同上，直接给序列号（xls 读出来的就是数）；序列号超出范围时为 nil。
    static func displayDate(serial: Double, style: CellStyle, date1904: Bool) -> String? {
        guard let value = BillImportDateMath.excelSerial(serial, date1904: date1904) else { return nil }
        if style == .time, serial < 1 {
            return value.timeText
        }
        return value.secondOfDay == 0 && style == .date ? value.dateText : value.dateTimeText
    }

    /// `C5` 这种引用里的列号（0 起）；没有字母时为 nil。
    static func columnIndex(fromReference reference: String) -> Int? {
        var value = 0
        var hasLetter = false
        for byte in reference.utf8 {
            if byte >= 65, byte <= 90 {
                value = value * 26 + Int(byte - 64)
            } else if byte >= 97, byte <= 122 {
                value = value * 26 + Int(byte - 96)
            } else {
                break
            }
            hasLetter = true
            if value > 20_000 { return nil }
        }
        return hasLetter ? value - 1 : nil
    }

    // MARK: - XML 小工具

    /// 去掉命名空间前缀（`x:sheet` → `sheet`）。
    static func localName(_ name: String) -> String {
        guard let colon = name.lastIndex(of: ":") else { return name }
        return String(name[name.index(after: colon)...])
    }

    /// 按本地名取属性（`r:id` 用 `id` 也能取到）。
    static func attribute(_ name: String, in attributes: [String: String]) -> String? {
        if let value = attributes[name] { return value }
        return attributes.first { localName($0.key) == name }?.value
    }

    /// 遍历 XML 里每个元素的开头：本地名、属性、外层元素的本地名（由外到内）。
    static func visitElements(
        in bytes: [UInt8],
        _ visit: @escaping (_ name: String, _ attributes: [String: String], _ parents: [String]) -> Void
    ) {
        let delegate = ElementVisitorDelegate(visit: visit)
        let parser = XMLParser(data: Data(bytes))
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        _ = parser.parse()
    }
}

// MARK: - XMLParser 代理

/// 只关心元素开头的通用代理。
private nonisolated final class ElementVisitorDelegate: NSObject, XMLParserDelegate {
    private let visit: (String, [String: String], [String]) -> Void
    private var stack: [String] = []

    init(visit: @escaping (String, [String: String], [String]) -> Void) {
        self.visit = visit
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = BillImportXLSXReader.localName(elementName)
        visit(name, attributeDict, stack)
        stack.append(name)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if !stack.isEmpty { stack.removeLast() }
    }
}

/// 读共享字符串的代理。
private nonisolated final class SharedStringsDelegate: NSObject, XMLParserDelegate {
    private(set) var strings: [String] = []
    private var current = ""
    private var inItem = false
    private var inPhonetic = false
    private var capturing = false

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch BillImportXLSXReader.localName(elementName) {
        case "si":
            inItem = true
            current = ""
        case "rPh":
            inPhonetic = true
        case "t":
            capturing = inItem && !inPhonetic
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturing { current += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch BillImportXLSXReader.localName(elementName) {
        case "si":
            strings.append(current)
            inItem = false
            current = ""
        case "rPh":
            inPhonetic = false
        case "t":
            capturing = false
        default:
            break
        }
    }
}

/// 流式读表格的代理：按 `r="C5"` 放格，中间空的补 ""，整行全空的行丢掉。
private nonisolated final class SheetParserDelegate: NSObject, XMLParserDelegate {
    private let sharedStrings: [String]
    private let styles: [BillImportXLSXReader.CellStyle]
    private let date1904: Bool
    private let maxRows: Int

    private(set) var rows: [[String]] = []
    /// 和 `rows` 一一对应的行号（0 起），合并单元格要按行号找。
    private(set) var rowNumbers: [Int] = []
    private(set) var mergeRanges: [BillImportMergeRange] = []
    private(set) var exceededRows = false

    private var currentRowNumber = 0
    private var lastRowNumber = -1
    private var row: [String] = []
    private var nextColumn = 0
    private var cellColumn = 0
    private var cellType = ""
    private var cellStyle = 0
    private var valueText = ""
    private var inlineText = ""
    private var hasValue = false
    private var capturingValue = false
    private var capturingInline = false
    private var inInlineString = false
    private var inPhonetic = false

    init(sharedStrings: [String], styles: [BillImportXLSXReader.CellStyle], date1904: Bool, maxRows: Int) {
        self.sharedStrings = sharedStrings
        self.styles = styles
        self.date1904 = date1904
        self.maxRows = maxRows
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch BillImportXLSXReader.localName(elementName) {
        case "row":
            row = []
            nextColumn = 0
            if let number = attributeDict["r"].flatMap({ Int($0) }),
               (1...BillImportMergedCells.maxIndexValue).contains(number) {
                currentRowNumber = number - 1
            } else {
                currentRowNumber = lastRowNumber + 1
            }
            lastRowNumber = currentRowNumber
        case "mergeCell":
            if mergeRanges.count < 100_000,
               let range = attributeDict["ref"].flatMap({ BillImportMergedCells.range(fromReference: $0) }) {
                mergeRanges.append(range)
            }
        case "c":
            cellColumn = attributeDict["r"].flatMap { BillImportXLSXReader.columnIndex(fromReference: $0) } ?? nextColumn
            cellType = attributeDict["t"] ?? ""
            cellStyle = attributeDict["s"].flatMap { Int($0) } ?? 0
            valueText = ""
            inlineText = ""
            hasValue = false
        case "v":
            capturingValue = true
            hasValue = true
        case "is":
            inInlineString = true
            hasValue = true
        case "rPh":
            inPhonetic = true
        case "t":
            capturingInline = inInlineString && !inPhonetic
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturingValue {
            valueText += string
        } else if capturingInline {
            inlineText += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch BillImportXLSXReader.localName(elementName) {
        case "v":
            capturingValue = false
        case "t":
            capturingInline = false
        case "rPh":
            inPhonetic = false
        case "is":
            inInlineString = false
        case "c":
            finishCell()
        case "row":
            finishRow(parser)
        default:
            break
        }
    }

    /// 一格读完：按类型算出文字，放进当前行。
    private func finishCell() {
        nextColumn = cellColumn + 1
        guard hasValue, cellColumn < BillImportXLSXReader.maxColumns else { return }
        let text = BillImportCellText.clean(displayText())
        guard !text.isEmpty else { return }
        if row.count <= cellColumn {
            row.append(contentsOf: repeatElement("", count: cellColumn - row.count + 1))
        }
        row[cellColumn] = text
    }

    /// 按单元格类型取显示的文字。
    private func displayText() -> String {
        switch cellType {
        case "s":
            let index = Int(valueText.trimmingCharacters(in: .whitespaces)) ?? -1
            return sharedStrings.indices.contains(index) ? sharedStrings[index] : ""
        case "inlineStr":
            return inlineText
        case "b":
            return valueText == "1" ? "TRUE" : "FALSE"
        case "str", "e", "d":
            return valueText
        default:
            let raw = valueText.trimmingCharacters(in: .whitespaces)
            guard !raw.isEmpty else { return "" }
            let style = styles.indices.contains(cellStyle) ? styles[cellStyle] : .number
            switch style {
            case .number:
                return BillImportXLSXReader.displayNumber(raw)
            case .date, .time:
                return BillImportXLSXReader.displayDate(raw, style: style, date1904: date1904)
            }
        }
    }

    /// 一行读完：去掉行尾空格，整行空的丢掉，超过行数上限就停。
    private func finishRow(_ parser: XMLParser) {
        while let last = row.last, last.isEmpty {
            row.removeLast()
        }
        guard !row.isEmpty else { return }
        guard rows.count < maxRows else {
            exceededRows = true
            parser.abortParsing()
            return
        }
        rows.append(row)
        rowNumbers.append(currentRowNumber)
        row = []
    }
}
