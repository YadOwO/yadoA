import Foundation

/// 表格里一格的值。
///
/// 只有导出账单用得到的几种：文字、两位小数的金额、日期、空格。不写公式，文字一律按「内联字符串」写，
/// 以 `=` 开头的备注也只是文字，不会被表格软件当成公式执行。
nonisolated enum XLSXCell: Equatable, Sendable {
    /// 一段文字；去掉 XML 不允许的控制字符，超过 Excel 单格上限的部分截掉。
    case text(String)

    /// 数字，按「#,##0.00」两位小数显示，单元格里存的是真实数值，可以直接求和。
    case number(Decimal)

    /// 日期，`YYYYMMDD` 业务日；写成 Excel 日期序列号，按「yyyy-mm-dd」显示。不是有效日期时按文字写出原值。
    case date(Int)

    /// 空格，不写进文件。
    case empty
}

/// 一列：表头文字和列宽。
nonisolated struct XLSXColumn: Equatable, Sendable {
    /// 表头文字，写在第一行并加粗。
    var header: String

    /// 列宽，单位是 Excel 的「字符宽度」；一个汉字大约占 2。
    var width: Double
}

/// 一张工作表：表名、列和数据行（不含表头）。
nonisolated struct XLSXSheet: Equatable, Sendable {
    /// 工作表名；写出时去掉 Excel 不允许的字符并截到 31 个字。
    var name: String

    /// 从左到右的列。
    var columns: [XLSXColumn]

    /// 数据行；每行的格数可以少于列数，缺的当空格。
    var rows: [[XLSXCell]]
}

/// 自己拼出最小可用的 xlsx（Office Open XML 工作簿）：内容类型、关系、工作簿、样式和各张工作表，再打成 zip。
///
/// 文字用内联字符串（`t="inlineStr"`），不需要共享字符串表；第一行是加粗的表头并冻结，
/// 金额是两位小数的数字格，日期是真正的日期格。纯值计算，可以在后台线程调用。
nonisolated enum XLSXWriter {
    /// 单元格文字的上限（UTF-16 单元），超过时 Excel 打不开文件。
    static let maxCellTextLength = 32_767

    /// 工作表名的长度上限。
    static let maxSheetNameLength = 31

    /// `styles.xml` 里各单元格样式的序号，和 `stylesXML` 的 `cellXfs` 顺序一致。
    nonisolated enum Style {
        /// 默认样式。
        static let normal = 0
        /// 加粗的表头。
        static let header = 1
        /// 日期「yyyy-mm-dd」。
        static let date = 2
        /// 金额「#,##0.00」。
        static let amount = 3
    }

    /// 自定义的日期格式编号；164 起是留给自定义格式的。
    static let dateFormatID = 164

    /// 1970-01-01 在 Excel 1900 日期体系里的序列号。
    private static let unixEpochSerial = 25_569

    /// 生成整份 xlsx 文件。
    ///
    /// - Parameters:
    ///   - sheets: 按顺序的工作表，至少一张；第一张是打开时默认显示的那张。
    ///   - modifiedAt: 压缩包里各文件的修改时间。
    ///   - calendar: 换算修改时间用的日历（取它的时区）。
    /// - Returns: xlsx 文件的字节。
    /// - Throws: 没有工作表，或文件大到 zip 装不下时抛 `XLSXWriterError`。
    static func workbook(sheets: [XLSXSheet], modifiedAt: Date, calendar: Calendar) throws -> Data {
        guard !sheets.isEmpty else { throw XLSXWriterError.noSheets }
        let names = uniqueSheetNames(sheets.map(\.name))

        var files: [XLSXZipWriter.File] = [
            .init(path: "[Content_Types].xml", bytes: Array(contentTypesXML(sheetCount: sheets.count).utf8)),
            .init(path: "_rels/.rels", bytes: Array(rootRelationshipsXML.utf8)),
            .init(path: "xl/workbook.xml", bytes: Array(workbookXML(sheetNames: names).utf8)),
            .init(path: "xl/_rels/workbook.xml.rels", bytes: Array(workbookRelationshipsXML(sheetCount: sheets.count).utf8)),
            .init(path: "xl/styles.xml", bytes: Array(stylesXML.utf8)),
        ]
        for (index, sheet) in sheets.enumerated() {
            // 每张表单独一层 autoreleasepool：几万行时拼 XML 产生的临时对象随表释放
            let bytes = autoreleasepool { worksheetXML(sheet, isSelected: index == 0) }
            files.append(.init(path: "xl/worksheets/sheet\(index + 1).xml", bytes: bytes))
        }
        return Data(try XLSXZipWriter.archive(files, modifiedAt: modifiedAt, calendar: calendar))
    }

    // MARK: - 单元格引用

    /// 列号（0 起）换成列字母：0 → A，25 → Z，26 → AA，701 → ZZ，702 → AAA。
    ///
    /// - Parameter index: 列号，不能是负数。
    /// - Returns: 列字母。
    static func columnName(_ index: Int) -> String {
        var number = max(index, 0) + 1
        var scalars: [Unicode.Scalar] = []
        while number > 0 {
            let remainder = (number - 1) % 26
            scalars.append(Unicode.Scalar(UInt8(65 + remainder)))
            number = (number - 1) / 26
        }
        var name = ""
        name.unicodeScalars.append(contentsOf: scalars.reversed())
        return name
    }

    /// 单元格引用，例如第 0 列第 1 行是 `A1`。
    ///
    /// - Parameters:
    ///   - column: 列号（0 起）。
    ///   - row: 行号（1 起，和 Excel 一致）。
    static func cellReference(column: Int, row: Int) -> String {
        "\(columnName(column))\(row)"
    }

    // MARK: - 值

    /// 业务日 `YYYYMMDD` 换成 Excel 1900 日期体系的序列号；不是有效日期或早于 1900-03-01 时为 nil。
    ///
    /// 1900-03-01 以前的序列号受 Excel 把 1900 年当闰年的老错影响，账单用不到，直接按文字写。
    static func excelSerial(forDay day: Int) -> Int? {
        guard day >= 19_000_301, TransactionDay.isValid(day) else { return nil }
        return BillImportDateMath.days(year: day / 10_000, month: day / 100 % 100, day: day % 100) + unixEpochSerial
    }

    /// 金额写进 `<v>` 的文字：不带千分位、小数点固定是「.」，不随语言变化。
    static func numberText(_ value: Decimal) -> String {
        value.description
    }

    /// 转义一段要写进 XML 的文字：`& < > "` 换成实体，XML 1.0 不允许的字符（大部分控制字符、U+FFFE、U+FFFF）直接去掉。
    ///
    /// - Parameter text: 原文。
    /// - Returns: 可以放进元素内容或双引号属性里的文字。
    static func escaped(_ text: String) -> String {
        var buffer = XMLBuffer()
        buffer.appendEscaped(text)
        return String(decoding: buffer.bytes, as: UTF8.self)
    }

    /// 超过单格上限的文字截掉多出来的部分（按 UTF-16 单元数，不拆开一个字符）。
    static func clipped(_ text: String) -> String {
        guard text.utf16.count > maxCellTextLength else { return text }
        var length = 0
        var result = ""
        for character in text {
            let width = character.utf16.count
            guard length + width <= maxCellTextLength else { break }
            result.append(character)
            length += width
        }
        return result
    }

    /// 工作表名里 Excel 不允许的字符。
    private static let forbiddenSheetNameCharacters = CharacterSet(charactersIn: "[]:*?/\\")

    /// 工作表名：去掉 `[]:*?/\`，截到 31 个字，空的用「Sheet序号」，重名的后面加序号。
    static func uniqueSheetNames(_ names: [String]) -> [String] {
        var used = Set<String>()
        return names.enumerated().map { index, raw in
            var name = ""
            name.unicodeScalars.append(contentsOf: raw.unicodeScalars.filter { !forbiddenSheetNameCharacters.contains($0) })
            name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxSheetNameLength))
            if name.isEmpty { name = "Sheet\(index + 1)" }
            var candidate = name
            var suffix = 2
            while used.contains(candidate.lowercased()) {
                let tail = " (\(suffix))"
                candidate = String(name.prefix(maxSheetNameLength - tail.count)) + tail
                suffix += 1
            }
            used.insert(candidate.lowercased())
            return candidate
        }
    }

    // MARK: - 工作表

    /// 一张工作表的 XML：冻结首行、列宽、加粗表头，下面逐行写数据。
    ///
    /// - Parameters:
    ///   - sheet: 工作表。
    ///   - isSelected: 是不是打开文件时默认选中的那张。
    static func worksheetXML(_ sheet: XLSXSheet, isSelected: Bool) -> [UInt8] {
        let columnCount = max(sheet.columns.count, sheet.rows.map(\.count).max() ?? 0, 1)
        let columnNames = (0..<columnCount).map(columnName)
        let lastRow = sheet.rows.count + 1

        var buffer = XMLBuffer()
        // 每格大约 40 字节，先留够，几万行时少几次扩容
        buffer.bytes.reserveCapacity(1_024 + lastRow * columnCount * 40)
        buffer.append(xmlDeclaration)
        buffer.append("<worksheet xmlns=\"\(mainNamespace)\" xmlns:r=\"\(relationshipNamespace)\">")
        buffer.append("<dimension ref=\"A1:\(columnNames[columnCount - 1])\(lastRow)\"/>")
        let selectedAttribute = isSelected ? " tabSelected=\"1\"" : ""
        buffer.append("<sheetViews><sheetView workbookViewId=\"0\"\(selectedAttribute)>")
        buffer.append("<pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/>")
        buffer.append("<selection pane=\"bottomLeft\" activeCell=\"A2\" sqref=\"A2\"/>")
        buffer.append("</sheetView></sheetViews>")
        buffer.append("<sheetFormatPr defaultRowHeight=\"15\"/>")
        if !sheet.columns.isEmpty {
            buffer.append("<cols>")
            for (index, column) in sheet.columns.enumerated() {
                let width = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), max(column.width, 1))
                buffer.append("<col min=\"\(index + 1)\" max=\"\(index + 1)\" width=\"\(width)\" customWidth=\"1\"/>")
            }
            buffer.append("</cols>")
        }
        buffer.append("<sheetData>")

        buffer.append("<row r=\"1\">")
        for (index, column) in sheet.columns.enumerated() {
            appendCell(.text(column.header), reference: "\(columnNames[index])1", style: Style.header, to: &buffer)
        }
        buffer.append("</row>")

        for (offset, row) in sheet.rows.enumerated() {
            let rowNumber = offset + 2
            buffer.append("<row r=\"\(rowNumber)\">")
            for (index, cell) in row.enumerated() where index < columnCount {
                appendCell(cell, reference: "\(columnNames[index])\(rowNumber)", style: nil, to: &buffer)
            }
            buffer.append("</row>")
        }

        buffer.append("</sheetData></worksheet>")
        return buffer.bytes
    }

    /// 写一格；空格不写。
    ///
    /// - Parameters:
    ///   - cell: 值。
    ///   - reference: 单元格引用。
    ///   - style: 要强制使用的样式（表头）；为 nil 时按值的类型选。
    ///   - buffer: 写到哪里。
    private static func appendCell(_ cell: XLSXCell, reference: String, style: Int?, to buffer: inout XMLBuffer) {
        switch cell {
        case .empty:
            return
        case let .text(text):
            let value = clipped(text)
            guard !value.isEmpty else { return }
            buffer.append("<c r=\"\(reference)\"")
            if let style, style != Style.normal { buffer.append(" s=\"\(style)\"") }
            // 首尾有空白时要声明保留，否则 Excel 会把它们去掉
            let preserves = value.unicodeScalars.first.map(isXMLWhitespace) == true
                || value.unicodeScalars.last.map(isXMLWhitespace) == true
            buffer.append(preserves ? " t=\"inlineStr\"><is><t xml:space=\"preserve\">" : " t=\"inlineStr\"><is><t>")
            buffer.appendEscaped(value)
            buffer.append("</t></is></c>")
        case let .number(value):
            buffer.append("<c r=\"\(reference)\" s=\"\(style ?? Style.amount)\"><v>\(numberText(value))</v></c>")
        case let .date(day):
            guard let serial = excelSerial(forDay: day) else {
                appendCell(.text(String(day)), reference: reference, style: style, to: &buffer)
                return
            }
            buffer.append("<c r=\"\(reference)\" s=\"\(style ?? Style.date)\"><v>\(serial)</v></c>")
        }
    }

    /// 是不是 XML 里会被当成可去掉的空白。
    private static func isXMLWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r"
    }

    // MARK: - 固定部件

    private static let xmlDeclaration = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
    private static let mainNamespace = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let relationshipNamespace = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let packageRelationshipNamespace = "http://schemas.openxmlformats.org/package/2006/relationships"

    /// `[Content_Types].xml`：声明工作簿、样式和每张工作表的类型。
    private static func contentTypesXML(sheetCount: Int) -> String {
        var xml = xmlDeclaration
        xml += "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
        xml += "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
        xml += "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        xml += "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>"
        xml += "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>"
        for index in 1...sheetCount {
            xml += "<Override PartName=\"/xl/worksheets/sheet\(index).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }
        xml += "</Types>"
        return xml
    }

    /// `_rels/.rels`：包的入口指向工作簿。
    private static let rootRelationshipsXML: String = [
        xmlDeclaration,
        "<Relationships xmlns=\"\(packageRelationshipNamespace)\">",
        "<Relationship Id=\"rId1\" Type=\"\(relationshipNamespace)/officeDocument\" Target=\"xl/workbook.xml\"/>",
        "</Relationships>",
    ].joined()

    /// `xl/workbook.xml`：按顺序列出各张表，第 n 张对应关系 `rIdn`。
    private static func workbookXML(sheetNames: [String]) -> String {
        var xml = xmlDeclaration
        xml += "<workbook xmlns=\"\(mainNamespace)\" xmlns:r=\"\(relationshipNamespace)\">"
        xml += "<bookViews><workbookView activeTab=\"0\"/></bookViews><sheets>"
        for (index, name) in sheetNames.enumerated() {
            xml += "<sheet name=\"\(escaped(name))\" sheetId=\"\(index + 1)\" r:id=\"rId\(index + 1)\"/>"
        }
        xml += "</sheets></workbook>"
        return xml
    }

    /// `xl/_rels/workbook.xml.rels`：`rId1…rIdn` 是各张表，最后一个是样式。
    private static func workbookRelationshipsXML(sheetCount: Int) -> String {
        var xml = xmlDeclaration
        xml += "<Relationships xmlns=\"\(packageRelationshipNamespace)\">"
        for index in 1...sheetCount {
            xml += "<Relationship Id=\"rId\(index)\" Type=\"\(relationshipNamespace)/worksheet\" Target=\"worksheets/sheet\(index).xml\"/>"
        }
        xml += "<Relationship Id=\"rId\(sheetCount + 1)\" Type=\"\(relationshipNamespace)/styles\" Target=\"styles.xml\"/>"
        xml += "</Relationships>"
        return xml
    }

    /// `xl/styles.xml`：默认、加粗表头、日期「yyyy-mm-dd」、金额「#,##0.00」（内置格式 4）四种单元格样式。
    private static let stylesXML: String = [
        xmlDeclaration,
        "<styleSheet xmlns=\"\(mainNamespace)\">",
        "<numFmts count=\"1\"><numFmt numFmtId=\"\(dateFormatID)\" formatCode=\"yyyy-mm-dd\"/></numFmts>",
        "<fonts count=\"2\">",
        "<font><sz val=\"11\"/><name val=\"Calibri\"/><family val=\"2\"/></font>",
        "<font><b/><sz val=\"11\"/><name val=\"Calibri\"/><family val=\"2\"/></font>",
        "</fonts>",
        "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>",
        "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>",
        "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>",
        "<cellXfs count=\"4\">",
        "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>",
        "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\"/>",
        "<xf numFmtId=\"\(dateFormatID)\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/>",
        "<xf numFmtId=\"4\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/>",
        "</cellXfs>",
        "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles>",
        "</styleSheet>",
    ].joined()
}

/// 生成 xlsx 时的错误。
nonisolated enum XLSXWriterError: Error, Equatable {
    /// 一张工作表都没有。
    case noSheets

    /// 文件或条目超过普通 zip 的 4 GB / 65535 个条目上限。
    case tooLarge
}

/// 往字节数组里拼 XML，比反复拼 `String` 快，几万行时也不卡。
private nonisolated struct XMLBuffer {
    /// 已经写好的 UTF-8 字节。
    var bytes: [UInt8] = []

    /// 原样追加一段（调用方保证不需要转义）。
    mutating func append(_ text: String) {
        bytes.append(contentsOf: text.utf8)
    }

    /// 转义后追加一段文字，去掉 XML 1.0 不允许的字符。
    mutating func appendEscaped(_ text: String) {
        // 大多数文字没有要处理的字符，整段直接追加；0xEF 是 U+F000–U+FFFF 的首字节，含 U+FFFE、U+FFFF，交给逐字处理
        let needsWork = text.utf8.contains { byte in
            byte < 0x20 || byte == 0x26 || byte == 0x3C || byte == 0x3E || byte == 0x22 || byte == 0xEF
        }
        guard needsWork else {
            bytes.append(contentsOf: text.utf8)
            return
        }
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": append("&amp;")
            case "<": append("&lt;")
            case ">": append("&gt;")
            case "\"": append("&quot;")
            default:
                guard Self.isAllowed(scalar) else { continue }
                UTF8.encode(scalar) { bytes.append($0) }
            }
        }
    }

    /// XML 1.0 允许的字符：制表、换行、回车，U+0020–U+D7FF，U+E000–U+FFFD，U+10000 以上。
    private static func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x9, 0xA, 0xD, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: true
        default: false
        }
    }
}
