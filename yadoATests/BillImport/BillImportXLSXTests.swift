import Foundation
import Testing
@testable import yadoA

/// 读 xlsx：共享字符串（含富文本、注音）、日期样式、inlineStr、布尔、空格补位。
struct BillImportXLSXTests {
    @Test("共享字符串、日期样式、inlineStr、布尔、中间空格补 \"\"，整行空的丢掉")
    func readsSheet() throws {
        // 共享字符串：0 日期、1 金额、2 富文本（「富」+「文本」）、3 注（注音不要）
        let sheet = """
        <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="D1" t="inlineStr"><is><t>备注</t></is></c></row>
        <row r="2"><c r="A2" s="1"><v>45356</v></c><c r="B2" s="3"><v>28.5</v></c><c r="D2" t="inlineStr"><is><r><t>午</t></r><r><t>饭</t></r></is></c></row>
        <row r="3"><c r="A3" s="2"><v>45356.5</v></c><c r="B3"><v>-12</v></c><c r="C3" t="b"><v>1</v></c><c r="D3" t="s"><v>2</v></c></row>
        <row r="4"><c r="A4" t="str"><f>A1</f><v>公式结果</v></c><c r="C4" t="s"><v>3</v></c></row>
        <row r="6"><c r="A6" s="1"/></row>
        """
        let data = try BillImportTestSupport.xlsx(sheetXML: sheet, sharedStrings: ["日期", "金额"])
        let table = try BillImportFileReader.read(data: data, fileName: "记账导出.xlsx", password: nil)

        #expect(table.fileName == "记账导出.xlsx")
        let expected: [[String]] = [
            ["日期", "金额", "", "备注"],
            ["2024-03-05", "28.5", "", "午饭"],
            ["2024-03-05 12:00:00", "-12", "TRUE", "富文本"],
            ["公式结果", "", "注"],
        ]
        #expect(table.rows == expected)
    }

    @Test("1904 日期体系")
    func date1904() throws {
        let sheet = "<row r=\"1\"><c r=\"A1\" s=\"1\"><v>0</v></c><c r=\"B1\" s=\"2\"><v>1.25</v></c></row>"
        let data = try BillImportTestSupport.xlsx(sheetXML: sheet, sharedStrings: [], date1904: true)
        let table = try BillImportFileReader.read(data: data, fileName: "mac.xlsx", password: nil)
        let expected: [[String]] = [["1904-01-01", "1904-01-02 06:00:00"]]
        #expect(table.rows == expected)
    }

    @Test("Excel 序列号：1900-02-29 那个坑")
    func excelSerialQuirk() {
        #expect(BillImportDateMath.excelSerial(1)?.businessDay == 19_000_101)
        #expect(BillImportDateMath.excelSerial(59)?.businessDay == 19_000_228)
        #expect(BillImportDateMath.excelSerial(60)?.businessDay == 19_000_228)
        #expect(BillImportDateMath.excelSerial(61)?.businessDay == 19_000_301)
        #expect(BillImportDateMath.excelSerial(45356)?.businessDay == 20_240_305)
        #expect(BillImportDateMath.excelSerial(45356.75)?.minuteOfDay == 18 * 60)
    }

    @Test("自定义格式码：去掉引号、方括号后判断日期")
    func customFormatCodes() {
        #expect(BillImportXLSXReader.style(forFormatCode: "yyyy\"年\"m\"月\"d\"日\"") == .date)
        #expect(BillImportXLSXReader.style(forFormatCode: "[$-F800]dddd, mmmm dd, yyyy") == .date)
        #expect(BillImportXLSXReader.style(forFormatCode: "h:mm:ss") == .time)
        #expect(BillImportXLSXReader.style(forFormatCode: "#,##0.00\"元\"") == .number)
        #expect(BillImportXLSXReader.style(forFormatCode: "[Red]¥#,##0.00;[Blue]-¥#,##0.00") == .number)
        #expect(BillImportXLSXReader.style(forFormatID: 14, customFormats: [:]) == .date)
        #expect(BillImportXLSXReader.style(forFormatID: 20, customFormats: [:]) == .time)
        #expect(BillImportXLSXReader.style(forFormatID: 4, customFormats: [:]) == .number)
    }

    @Test("数字按显示的样子：科学计数法、浮点尾巴")
    func numberDisplay() {
        #expect(BillImportXLSXReader.displayNumber("28.5") == "28.5")
        #expect(BillImportXLSXReader.displayNumber("28.499999999999996") == "28.5")
        #expect(BillImportXLSXReader.displayNumber("1.5E3") == "1500")
    }

    @Test("单元格引用的列号")
    func columnReference() {
        #expect(BillImportXLSXReader.columnIndex(fromReference: "A1") == 0)
        #expect(BillImportXLSXReader.columnIndex(fromReference: "Z9") == 25)
        #expect(BillImportXLSXReader.columnIndex(fromReference: "AA10") == 26)
        #expect(BillImportXLSXReader.columnIndex(fromReference: "12") == nil)
    }
}
