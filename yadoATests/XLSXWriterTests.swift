import Foundation
import Testing
@testable import yadoA

/// 自己写的 xlsx：列字母、XML 转义、日期序列号、工作表名，以及写出来的文件用账单导入的读取器读回来和写进去的一样。
@Suite("xlsx 写入")
struct XLSXWriterTests {
    @Test("列号换列字母：Z 之后是 AA，ZZ 之后是 AAA，最后一列是 XFD")
    func columnNames() {
        #expect(XLSXWriter.columnName(0) == "A")
        #expect(XLSXWriter.columnName(25) == "Z")
        #expect(XLSXWriter.columnName(26) == "AA")
        #expect(XLSXWriter.columnName(51) == "AZ")
        #expect(XLSXWriter.columnName(52) == "BA")
        #expect(XLSXWriter.columnName(701) == "ZZ")
        #expect(XLSXWriter.columnName(702) == "AAA")
        #expect(XLSXWriter.columnName(16_383) == "XFD")
        #expect(XLSXWriter.cellReference(column: 27, row: 10) == "AB10")
    }

    @Test("列字母和账单导入读取器的列号互为逆运算")
    func columnNamesRoundTrip() {
        for index in [0, 1, 25, 26, 27, 255, 701, 702, 16_383] {
            #expect(BillImportXLSXReader.columnIndex(fromReference: XLSXWriter.cellReference(column: index, row: 1)) == index)
        }
    }

    @Test("XML 转义：& < > \" 换成实体，制表、换行留着，控制字符和 U+FFFE、U+FFFF 去掉，汉字和表情原样")
    func escaping() {
        #expect(XLSXWriter.escaped("a & b < c > \"d\"") == "a &amp; b &lt; c &gt; &quot;d&quot;")
        #expect(XLSXWriter.escaped("x\u{0}y\u{1}\u{8}\u{B}\u{1F}z") == "xyz")
        #expect(XLSXWriter.escaped("a\u{FFFE}b\u{FFFF}c") == "abc")
        #expect(XLSXWriter.escaped("a\tb\nc\rd") == "a\tb\nc\rd")
        #expect(XLSXWriter.escaped("午饭🍜 ￥38") == "午饭🍜 ￥38")
        #expect(XLSXWriter.escaped("") == "")
    }

    @Test("超过单格上限的文字截到 32767 个 UTF-16 单元，不拆开表情")
    func clipsLongText() {
        let long = String(repeating: "a", count: 40_000)
        #expect(XLSXWriter.clipped(long).utf16.count == XLSXWriter.maxCellTextLength)
        let emoji = String(repeating: "🍜", count: 20_000)
        let clipped = XLSXWriter.clipped(emoji)
        #expect(clipped.utf16.count <= XLSXWriter.maxCellTextLength)
        #expect(clipped.allSatisfy { character in character == "🍜" })
        #expect(XLSXWriter.clipped("短") == "短")
    }

    @Test("业务日换 Excel 日期序列号：1970-01-01 是 25569，2024-03-05 是 45356；无效日期和 1900-03-01 以前为 nil")
    func excelSerials() {
        #expect(XLSXWriter.excelSerial(forDay: 19_700_101) == 25_569)
        #expect(XLSXWriter.excelSerial(forDay: 20_240_305) == 45_356)
        #expect(XLSXWriter.excelSerial(forDay: 19_000_301) == 61)
        #expect(XLSXWriter.excelSerial(forDay: 19_000_228) == nil)
        #expect(XLSXWriter.excelSerial(forDay: 20_261_232) == nil)
        #expect(XLSXWriter.excelSerial(forDay: 20_260_229) == nil)
        // 和账单导入读取器的换算对得上
        let serial = XLSXWriter.excelSerial(forDay: 20_261_220) ?? 0
        let readBack = BillImportDateMath.excelSerial(Double(serial))?.businessDay
        #expect(readBack == 20_261_220)
    }

    @Test("工作表名去掉 Excel 不允许的字符，截到 31 个字，空名和重名都处理")
    func sheetNames() {
        let names = XLSXWriter.uniqueSheetNames(["a/b", "A:B", " ", String(repeating: "长", count: 40), "明细"])
        let expected: [String] = ["ab", "AB (2)", "Sheet3", String(repeating: "长", count: 31), "明细"]
        #expect(names == expected)
    }

    @Test("压缩包的修改时间按 DOS 格式写，用日历的时区")
    func dosDateTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9, minute: 30, second: 10)))
        let value = XLSXZipWriter.dosDateTime(date, calendar: calendar)
        #expect(value.time == UInt16(9 << 11 | 30 << 5 | 5))
        #expect(value.date == UInt16((2026 - 1980) << 9 | 12 << 5 | 20))
    }

    @Test("写出来的 xlsx 用账单导入的读取器读回来：两张表、表名、日期、金额、特殊字符、空格都对")
    func roundTripThroughBillImportReader() throws {
        let price = try #require(Decimal(string: "12.5"))
        let big = try #require(Decimal(string: "1234567.89"))
        let entries = XLSXSheet(
            name: "明细",
            columns: [
                XLSXColumn(header: "日期", width: 12),
                XLSXColumn(header: "备注", width: 30),
                XLSXColumn(header: "金额", width: 14),
                XLSXColumn(header: "空", width: 8),
                XLSXColumn(header: "Tail", width: 8),
            ],
            rows: [
                [.date(20_240_305), .text("a & b <c> \"d\""), .number(price), .empty, .text("x")],
                [.date(20_261_231), .text("=SUM(A1)"), .number(-91), .empty, .empty],
                [.text("bell\u{7}x"), .empty, .number(big)],
            ]
        )
        let accounts = XLSXSheet(
            name: "账户",
            columns: [XLSXColumn(header: "名称", width: 20), XLSXColumn(header: "余额", width: 14)],
            rows: [[.text("现金"), .number(0)]]
        )
        let data = try XLSXWriter.workbook(sheets: [entries, accounts], modifiedAt: .now, calendar: Calendar(identifier: .gregorian))

        let archive = try BillImportZipArchive(bytes: Array(data))
        #expect(BillImportXLSXReader.isWorkbook(archive))
        let sheets = try BillImportXLSXReader.read(archive, password: nil)
        #expect(sheets.count == 2)
        #expect(sheets.first?.name == "明细")
        #expect(sheets.last?.name == "账户")

        let expectedEntries: [[String]] = [
            ["日期", "备注", "金额", "空", "Tail"],
            ["2024-03-05", "a & b <c> \"d\"", "12.5", "", "x"],
            ["2026-12-31", "=SUM(A1)", "-91"],
            ["bellx", "", "1234567.89"],
        ]
        #expect(sheets.first?.rows == expectedEntries)
        let expectedAccounts: [[String]] = [["名称", "余额"], ["现金", "0"]]
        #expect(sheets.last?.rows == expectedAccounts)
    }

    @Test("表头加粗并冻结首行，列宽写进去，各条目的 CRC 对得上")
    func headerStyleFrozenPaneAndChecksums() throws {
        let sheet = XLSXSheet(
            name: "Entries",
            columns: [XLSXColumn(header: "Date", width: 12), XLSXColumn(header: "Amount", width: 14)],
            rows: [[.date(20_261_220), .number(10)]]
        )
        let data = try XLSXWriter.workbook(sheets: [sheet], modifiedAt: .now, calendar: Calendar(identifier: .gregorian))
        let archive = try BillImportZipArchive(bytes: Array(data))

        let sheetEntry = try #require(archive.entry(named: "xl/worksheets/sheet1.xml"))
        let sheetXML = String(decoding: try archive.contents(of: sheetEntry, password: nil), as: UTF8.self)
        #expect(sheetXML.contains("<pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/>"))
        #expect(sheetXML.contains("<c r=\"A1\" s=\"1\" t=\"inlineStr\"><is><t>Date</t></is></c>"))
        #expect(sheetXML.contains("<col min=\"2\" max=\"2\" width=\"14.00\" customWidth=\"1\"/>"))
        #expect(sheetXML.contains("<c r=\"A2\" s=\"2\"><v>46376</v></c>"))
        #expect(sheetXML.contains("<c r=\"B2\" s=\"3\"><v>10</v></c>"))

        let stylesEntry = try #require(archive.entry(named: "xl/styles.xml"))
        let stylesXML = String(decoding: try archive.contents(of: stylesEntry, password: nil), as: UTF8.self)
        #expect(stylesXML.contains("<b/>"))
        #expect(stylesXML.contains("formatCode=\"yyyy-mm-dd\""))

        for entry in archive.entries {
            let contents = try archive.contents(of: entry, password: nil)
            #expect(BillImportCRC32.checksum(contents) == entry.crc32, "\(entry.name)")
        }
    }

    @Test("几千行时表格 XML 用 deflate 压缩，读回来行数不少")
    func largeSheetIsDeflated() throws {
        let rows: [[XLSXCell]] = (0..<3_000).map { index in
            [.date(20_260_101 + index % 28), .text("第 \(index) 笔"), .number(Decimal(index))]
        }
        let sheet = XLSXSheet(
            name: "明细",
            columns: [XLSXColumn(header: "日期", width: 12), XLSXColumn(header: "备注", width: 20), XLSXColumn(header: "金额", width: 12)],
            rows: rows
        )
        let data = try XLSXWriter.workbook(sheets: [sheet], modifiedAt: .now, calendar: Calendar(identifier: .gregorian))
        let archive = try BillImportZipArchive(bytes: Array(data))
        let entry = try #require(archive.entry(named: "xl/worksheets/sheet1.xml"))
        #expect(entry.method == 8)
        #expect(entry.compressedSize < entry.uncompressedSize)

        let sheets = try BillImportXLSXReader.read(archive, password: nil)
        #expect(sheets.first?.rows.count == 3_001)
        let lastRow: [String] = ["2026-01-04", "第 2999 笔", "2999"]
        #expect(sheets.first?.rows.last == lastRow)
    }

    @Test("没有工作表时报错")
    func requiresSheets() {
        #expect(throws: XLSXWriterError.noSheets) {
            try XLSXWriter.workbook(sheets: [], modifiedAt: .now, calendar: Calendar(identifier: .gregorian))
        }
    }
}
