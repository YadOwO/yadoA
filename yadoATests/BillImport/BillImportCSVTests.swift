import Foundation
import Testing
@testable import yadoA

/// 读 CSV：编码识别、分隔符、RFC 4180 引号、格子清理、按内容认类型。
struct BillImportCSVTests {
    @Test("引号、转义引号、引号里换行、CRLF")
    func quotedCells() throws {
        let text = "a,\"b \"\"x\"\" c\",\"line1\nline2\"\r\n1,2,3\r\n"
        let rows = try BillImportCSVParser.parse(text)
        let expected: [[String]] = [["a", "b \"x\" c", "line1\nline2"], ["1", "2", "3"]]
        #expect(rows == expected)
    }

    @Test("只有 CR 的换行、整行全空的行丢掉")
    func carriageReturnAndBlankRows() throws {
        let rows = try BillImportCSVParser.parse("a,b\r,,\r\rc,d")
        let expected: [[String]] = [["a", "b"], ["c", "d"]]
        #expect(rows == expected)
    }

    @Test("UTF-8 BOM 去掉，第一格不带 BOM")
    func utf8BOM() throws {
        var bytes: [UInt8] = [0xEF, 0xBB, 0xBF]
        bytes.append(contentsOf: Array("日期,金额\n2024-01-01,12.00\n".utf8))
        let table = try BillImportFileReader.read(data: Data(bytes), fileName: "bom.csv", password: nil)
        #expect(table.rows.first?.first == "日期")
        #expect(table.rows.count == 2)
    }

    @Test("UTF-16 LE 带 BOM")
    func utf16LittleEndian() throws {
        var data = Data([0xFF, 0xFE])
        data.append("日期,金额\n2024-01-01,12.00".data(using: .utf16LittleEndian) ?? Data())
        let table = try BillImportFileReader.read(data: data, fileName: "utf16.csv", password: nil)
        let expected: [[String]] = [["日期", "金额"], ["2024-01-01", "12.00"]]
        #expect(table.rows == expected)
    }

    @Test("GB18030 字节（支付宝导出）")
    func gb18030() throws {
        let text = "交易时间,交易分类,金额\n2024-01-01 12:00:00,餐饮美食,28.00\n"
        let data = try #require(text.data(using: BillImportTextEncoding.gb18030))
        // 确认真的是 GBK 字节，不是合法 UTF-8
        #expect(String(data: data, encoding: .utf8) == nil)
        let table = try BillImportFileReader.read(data: data, fileName: "alipay.csv", password: nil)
        let expected: [[String]] = [["交易时间", "交易分类", "金额"], ["2024-01-01 12:00:00", "餐饮美食", "28.00"]]
        #expect(table.rows == expected)
    }

    @Test("Big5 字节（台湾老 App 导出，无 BOM、无编码声明）按 Big5 解，不被当成 GB18030")
    func big5() throws {
        let text = "交易時間,金額,備註\n2026-01-01,100,的確\n"
        let data = try #require(text.data(using: BillImportTextEncoding.big5))
        #expect(String(data: data, encoding: .utf8) == nil)
        #expect(BillImportTextEncoding.decode(data) == text)
    }

    @Test("简体 GB18030 字节仍按 GB18030 解（汉字数一样或更多时不改成 Big5）")
    func gb18030StaysGB18030() throws {
        let text = "交易时间,金额,备注：午饭\n2026-01-01,100,日期\n"
        let data = try #require(text.data(using: BillImportTextEncoding.gb18030))
        #expect(BillImportTextEncoding.decode(data) == text)
    }

    @Test("制表符分隔")
    func tabDelimited() throws {
        let rows = try BillImportCSVParser.parse("日期\t金额\t备注\n2024-01-01\t12.00\t午饭\n")
        let expected: [[String]] = [["日期", "金额", "备注"], ["2024-01-01", "12.00", "午饭"]]
        #expect(rows == expected)
    }

    @Test("分号分隔")
    func semicolonDelimited() throws {
        let rows = try BillImportCSVParser.parse("Date;Amount;Note\n05/03/2024;12,50;Lunch\n")
        let expected: [[String]] = [["Date", "Amount", "Note"], ["05/03/2024", "12,50", "Lunch"]]
        #expect(rows == expected)
    }

    @Test("引号里的制表符不算分隔符（微信单号后面带 \\t）")
    func tabsInsideQuotesDoNotWin() throws {
        let text = "\"4200001\t\",\"a\",b\n\"4200002\t\",\"c\",d\n\"4200003\t\",\"e\",f\n"
        let rows = try BillImportCSVParser.parse(text)
        let expected: [[String]] = [["4200001", "a", "b"], ["4200002", "c", "d"], ["4200003", "e", "f"]]
        #expect(rows == expected)
    }

    @Test("开头说明行没有分隔符，不影响选分隔符")
    func leadingDescriptionLines() {
        let text = "说明第一行\n说明第二行\n说明第三行\n日期,金额,备注\n2024-01-01,1,a\n2024-01-02,2,b\n"
        #expect(BillImportCSVParser.detectDelimiter(Array(text.utf8)) == 0x2C)
    }

    @Test("去首尾空白和制表符，去掉 Excel 的 =\"…\" 包装")
    func cellCleaning() throws {
        let rows = try BillImportCSVParser.parse("  a  ,=\"00123\",\t4200001\t,\"=\"\"0456\"\"\"\n")
        let expected: [[String]] = [["a", "00123", "4200001", "0456"]]
        #expect(rows == expected)
        #expect(BillImportCellText.clean("\u{3000}全角空格\u{3000}") == "全角空格")
    }

    @Test("超过行数上限算文件太大")
    func tooManyRows() {
        #expect(throws: BillImportReadError.tooLarge) {
            try BillImportCSVParser.parse("a\nb\nc\n", maxRows: 2)
        }
    }

    @Test("按内容认类型：空文件、老 xls、PDF、图片")
    func unsupportedContent() {
        #expect(throws: BillImportReadError.empty) {
            try BillImportFileReader.read(data: Data(), fileName: "empty.csv", password: nil)
        }
        #expect(throws: BillImportReadError.empty) {
            try BillImportFileReader.read(data: Data("\n\n,,\n".utf8), fileName: "blank.csv", password: nil)
        }
        let xls = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0, 0, 0, 0])
        // 只有文件头的 OLE 文件：认得是老 Excel 外壳，但被截断读不出
        #expect(throws: BillImportReadError.unreadable) {
            try BillImportFileReader.read(data: xls, fileName: "old.xls", password: nil)
        }
        #expect(throws: BillImportReadError.unsupportedType) {
            try BillImportFileReader.read(data: Data("%PDF-1.7\n".utf8), fileName: "bill.csv", password: nil)
        }
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        #expect(throws: BillImportReadError.unsupportedType) {
            try BillImportFileReader.read(data: png, fileName: "shot.png", password: nil)
        }
    }

    @Test("扩展名不对也按内容读：xlsx 改成 .csv 照样读出")
    func contentWinsOverExtension() throws {
        let data = try BillImportTestSupport.xlsx(
            sheetXML: "<row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c></row>",
            sharedStrings: ["日期"]
        )
        let table = try BillImportFileReader.read(data: data, fileName: "renamed.csv", password: nil)
        let expected: [[String]] = [["日期"]]
        #expect(table.rows == expected)
    }
}
