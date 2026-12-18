import Foundation
import Testing
@testable import yadoA

/// 老 xls（BIFF8）、多张工作表合并、合并单元格、网页表格、SpreadsheetML，以及读坏文件时不崩。
struct BillImportWorkbookTests {
    // MARK: - xls

    @Test("xls：三张表，表头相同的合成一张（第 0 列是工作表名），表头不同的进 ignoredSheets；合并的日期抄到每格；RK、MULRK、日期、浮点尾巴")
    func xlsMultipleSheets() throws {
        let data = BillImportXLSFixtures.data(BillImportXLSFixtures.sheets)
        let table = try BillImportFileReader.read(data: data, fileName: "账单.xls", password: nil)
        let expected: [[String]] = [
            ["工作表", "日期", "金额", "备注", "数量"],
            ["支出", "2024-03-05", "28.5", "午饭", "3"],
            ["支出", "2024-03-05", "12", "地铁", "4"],
            ["支出", "2024-03-06 12:30:15", "1234567.25", "咖啡 Latte", "-7"],
            ["支出", "", "0.3", "浮点"],
            ["收入", "2024-03-07", "5000", "工资"],
        ]
        #expect(table.rows == expected)
        #expect(table.ignoredSheets == ["汇总"])
        #expect(table.fileName == "账单.xls")
    }

    @Test("xls：长汉字串跨 CONTINUE 记录，前后字符串都对")
    func xlsLongChineseString() throws {
        let data = BillImportXLSFixtures.data(BillImportXLSFixtures.longString)
        let table = try BillImportFileReader.read(data: data, fileName: "long.xls", password: nil)
        let long = String((0..<4400).map { Character(Unicode.Scalar(UInt32(0x4E00 + ($0 * 7) % 2000))!) })
        let expected: [[String]] = [
            ["日期", "备注", "金额"],
            ["前", long, "1"],
            ["中", "尾部", "2"],
            ["后：尾巴", "短", "3"],
        ]
        #expect(table.rows == expected)
        #expect(table.ignoredSheets.isEmpty)
    }

    @Test("xls：单字节压缩的长字符串跨 CONTINUE")
    func xlsLongAsciiString() throws {
        let data = BillImportXLSFixtures.data(BillImportXLSFixtures.longAscii)
        let table = try BillImportFileReader.read(data: data, fileName: "ascii.xls", password: nil)
        let expected: [[String]] = [
            ["k", "v", "w"],
            ["x", String(repeating: "q", count: 8300) + "END", "y"],
            ["z", "后", "u"],
        ]
        #expect(table.rows == expected)
    }

    @Test("xls：1904 日期体系")
    func xlsDate1904() throws {
        let data = BillImportXLSFixtures.data(BillImportXLSFixtures.mac1904)
        let table = try BillImportFileReader.read(data: data, fileName: "mac.xls", password: nil)
        let expected: [[String]] = [["d", "e", "f"], ["2024-03-05 06:00:00", "1", "2"]]
        #expect(table.rows == expected)
    }

    @Test("xls：压缩包里的 .xls")
    func xlsInsideZip() throws {
        let xls = BillImportXLSFixtures.data(BillImportXLSFixtures.mac1904)
        let zip = try BillImportTestSupport.zip([.init(name: "导出.xls", data: [UInt8](xls))])
        let table = try BillImportFileReader.read(data: zip, fileName: "导出.zip", password: nil)
        #expect(table.fileName == "导出.xls")
        #expect(table.rows.count == 2)
    }

    @Test("xls：文件头被截断、FAT 链自己指自己、SST 条数乱写，都抛错不崩")
    func xlsMalformed() throws {
        let good = [UInt8](BillImportXLSFixtures.data(BillImportXLSFixtures.sheets))

        // 截断在文件头里
        #expect(throws: BillImportReadError.unreadable) {
            try BillImportXLSReader.read(Array(good.prefix(100)))
        }
        // 截断在目录之前：链指到文件外
        #expect(throws: BillImportReadError.self) {
            try BillImportXLSReader.read(Array(good.prefix(1024)))
        }

        // FAT 里每一项都指向自己：目录链是环
        var looped = good
        let fatSector = Int(le32(good, 76))
        let fatOffset = (fatSector + 1) * 512
        for index in 0..<128 {
            let value = UInt32(index)
            for byte in 0..<4 {
                looped[fatOffset + 4 * index + byte] = UInt8((value >> UInt32(8 * byte)) & 0xFF)
            }
        }
        #expect(throws: BillImportReadError.unreadable) {
            try BillImportXLSReader.read(looped)
        }

        // SST 记录（FC 00，长度，总数，不重复数 = 14）：把不重复数改成一个巨大的值
        var bogus = good
        var patched = false
        var index = 512
        while index + 12 < bogus.count {
            if bogus[index] == 0xFC, bogus[index + 1] == 0x00,
               bogus[index + 8] == 14, bogus[index + 9] == 0, bogus[index + 10] == 0, bogus[index + 11] == 0 {
                bogus[index + 8] = 0xFF
                bogus[index + 9] = 0xFF
                bogus[index + 10] = 0xFF
                bogus[index + 11] = 0x0F
                patched = true
                break
            }
            index += 1
        }
        #expect(patched)
        #expect(throws: BillImportReadError.unreadable) {
            try BillImportXLSReader.read(bogus)
        }
    }

    @Test("xls：随便改几个字节不崩（只会抛 BillImportReadError 或读出东西）")
    func xlsFuzzDoesNotCrash() {
        let good = [UInt8](BillImportXLSFixtures.data(BillImportXLSFixtures.sheets))
        var seed: UInt64 = 12345
        for _ in 0..<60 {
            var bytes = good
            for _ in 0..<8 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let position = Int((seed >> 33) % UInt64(bytes.count))
                bytes[position] = UInt8(truncatingIfNeeded: seed >> 20)
            }
            do {
                _ = try BillImportXLSReader.read(bytes)
            } catch is BillImportReadError {
                // 抛读文件的错就行
            } catch {
                Issue.record("抛了别的错：\(error)")
            }
        }
    }

    private func le32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8) | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
    }

    // MARK: - 合并多张表

    private let header = ["日期", "金额", "备注"]

    @Test("合并：非空行最多的是主表，只有一张时原样返回不加列")
    func mergerSingleSheet() {
        let rows = [header, ["2024-03-05", "-1", "a"]]
        let merged = BillImportSheetMerger.merge([("账单", rows)])
        #expect(merged.rows == rows)
        #expect(merged.ignoredSheets.isEmpty)
    }

    @Test("合并：表头上面的说明行第 0 列写空，表头写「工作表」，后面的表去掉自己的表头")
    func mergerPreamble() {
        let expense = [["报表"], header, ["2024-03-05", "-1", "a"], ["2024-03-06", "-2", "b"]]
        let income = [header, ["2024-03-07", "5", "c"]]
        let note = [["项目", "合计", "说明"], ["x", "1", "y"]]
        let tiny = [["只有一行", "x", "y"]]
        let merged = BillImportSheetMerger.merge([("支出", expense), ("收入", income), ("说明", note), ("空", tiny)])
        let expected: [[String]] = [
            ["", "报表"],
            ["工作表", "日期", "金额", "备注"],
            ["支出", "2024-03-05", "-1", "a"],
            ["支出", "2024-03-06", "-2", "b"],
            ["收入", "2024-03-07", "5", "c"],
        ]
        #expect(merged.rows == expected)
        #expect(merged.ignoredSheets == ["说明"])
    }

    @Test("合并：主表是行数最多的那张；表头比较去掉首尾空白和行尾空格；按工作簿顺序合并")
    func mergerBaseIsLargest() {
        let small = [header + [""], ["2024-03-05", "-1", "a"]]
        let large = [[" 日期", "金额 ", "备注"], ["2024-03-06", "-2", "b"], ["2024-03-07", "-3", "c"], ["2024-03-08", "-4", "d"]]
        let merged = BillImportSheetMerger.merge([("小", small), ("大", large)])
        #expect(merged.rows.count == 5)
        #expect(merged.rows[0].first == "工作表")
        #expect(merged.rows[1].first == "小")
        #expect(merged.rows[2].first == "大")
        #expect(merged.ignoredSheets.isEmpty)
    }

    @Test("合并：合并单元格抄出来的标题不算表头；没有够格的表时取内容最多的那张")
    func mergerHeaderNeedsDistinctCells() {
        let rows = [["标题", "标题", "标题"], header, ["2024-03-05", "-1", "a"]]
        let merged = BillImportSheetMerger.merge([("甲", rows), ("乙", [header, ["2024-03-06", "-2", "b"]])])
        #expect(merged.rows.first == ["", "标题", "标题", "标题"])
        #expect(merged.rows[1] == ["工作表", "日期", "金额", "备注"])

        let lonely = BillImportSheetMerger.merge([("空", []), ("一行", [["a", "b"]])])
        #expect(lonely.rows == [["a", "b"]])
    }

    // MARK: - xlsx 多表、合并单元格

    private func sheetXML(rows: String, merges: [String] = []) -> String {
        let mergeXML = merges.isEmpty
            ? ""
            : "<mergeCells count=\"\(merges.count)\">" + merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined() + "</mergeCells>"
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>\(rows)</sheetData>\(mergeXML)</worksheet>"
    }

    private func text(_ reference: String, _ value: String) -> String {
        "<c r=\"\(reference)\" t=\"inlineStr\"><is><t>\(value)</t></is></c>"
    }

    @Test("xlsx：读全部可见表（隐藏的不读），合并单元格的值抄到整个区域")
    func xlsxSheetsAndMerges() throws {
        let sheet1 = sheetXML(
            rows: "<row r=\"1\">\(text("A1", "日期"))\(text("B1", "金额"))\(text("C1", "备注"))</row>"
                + "<row r=\"2\">\(text("A2", "2024-03-05"))<c r=\"B2\"><v>-1</v></c>\(text("C2", "a"))</row>"
                + "<row r=\"3\"><c r=\"B3\"><v>-2</v></c>\(text("C3", "b"))</row>"
                + "<row r=\"4\"><c r=\"B4\"><v>-3</v></c></row>",
            merges: ["A2:A4"]
        )
        let sheet2 = sheetXML(rows: "<row r=\"1\">\(text("A1", "日期"))\(text("B1", "金额"))\(text("C1", "备注"))</row><row r=\"2\">\(text("A2", "2024-03-07"))<c r=\"B2\"><v>5</v></c>\(text("C2", "工资"))</row>")
        let hidden = sheetXML(rows: "<row r=\"1\">\(text("A1", "隐"))</row><row r=\"2\">\(text("A2", "藏"))</row>")
        let workbook = """
        <?xml version="1.0" encoding="UTF-8"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="支出" sheetId="1" r:id="rId1"/><sheet name="收入" sheetId="2" r:id="rId2"/><sheet name="隐藏" sheetId="3" state="hidden" r:id="rId3"/></sheets></workbook>
        """
        let rels = """
        <?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="x" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="x" Target="worksheets/sheet2.xml"/><Relationship Id="rId3" Type="x" Target="worksheets/sheet3.xml"/></Relationships>
        """
        let data = try BillImportTestSupport.zip([
            .init(name: "[Content_Types].xml", data: Array("<Types/>".utf8)),
            .init(name: "xl/workbook.xml", data: Array(workbook.utf8)),
            .init(name: "xl/_rels/workbook.xml.rels", data: Array(rels.utf8)),
            .init(name: "xl/worksheets/sheet1.xml", data: Array(sheet1.utf8)),
            .init(name: "xl/worksheets/sheet2.xml", data: Array(sheet2.utf8)),
            .init(name: "xl/worksheets/sheet3.xml", data: Array(hidden.utf8)),
        ])
        let table = try BillImportFileReader.read(data: data, fileName: "多表.xlsx", password: nil)
        let expected: [[String]] = [
            ["工作表", "日期", "金额", "备注"],
            ["支出", "2024-03-05", "-1", "a"],
            ["支出", "2024-03-05", "-2", "b"],
            ["支出", "2024-03-05", "-3"],
            ["收入", "2024-03-07", "5", "工资"],
        ]
        #expect(table.rows == expected)
        #expect(table.ignoredSheets.isEmpty)
    }

    // MARK: - 网页表格

    @Test("HTML：GBK 声明、取最大的表、rowspan / colspan、实体、br、script")
    func htmlTable() throws {
        let html = """
        <html><head><meta http-equiv="Content-Type" content="text/html; charset=gb2312"><style>td { color: red }</style></head>
        <body><table><tr><td>小表</td></tr></table>
        <table border=1>
        <tr><th>日期</th><th>金额</th><th>备注</th></tr>
        <tr><td rowspan=2>2024-03-05</td><td>-28.50</td><td>午饭 &amp; 咖啡&nbsp;&#x7B;&#123;</td></tr>
        <tr><td>12</td><td colspan="1">a<br>b</td></tr>
        <tr><td colspan=2>合</td><td>z</td></tr>
        <script>var x = "<tr><td>坏</td></tr>";</script>
        </table></body></html>
        """
        let data = try #require(html.data(using: BillImportTextEncoding.gb18030))
        let table = try BillImportFileReader.read(data: data, fileName: "bank.xls", password: nil)
        let expected: [[String]] = [
            ["日期", "金额", "备注"],
            ["2024-03-05", "-28.50", "午饭 & 咖啡 {{"],
            ["2024-03-05", "12", "a b"],
            ["合", "合", "z"],
        ]
        #expect(table.rows == expected)
        #expect(table.fileName == "bank.xls")
    }

    @Test("HTML：标签大写、没有结束标签的行和表也读")
    func htmlSloppy() throws {
        let html = "<TABLE><TR><TD>日期<TD>金额<TR><TD>2024-03-05<TD>-1"
        let table = try BillImportFileReader.read(data: Data(html.utf8), fileName: "a.htm", password: nil)
        let expected: [[String]] = [["日期", "金额"], ["2024-03-05", "-1"]]
        #expect(table.rows == expected)
    }

    @Test("HTML：开头是 XML 声明、<table> 在 2 KB 之后，靠前面的 <html> 也认成网页表格")
    func htmlWithXMLDeclarationAndLongHead() throws {
        let style = String(repeating: "td { color: red; }\n", count: 200)
        let html = "<?xml version=\"1.0\"?>\n<html><head><style>\(style)</style></head><body>"
            + "<table><tr><td>日期</td><td>金额</td></tr><tr><td>2024-03-05</td><td>-1</td></tr></table></body></html>"
        #expect(BillImportHTMLTableReader.looksLikeHTML(html))
        let table = try BillImportFileReader.read(data: Data(html.utf8), fileName: "bank.xls", password: nil)
        let expected: [[String]] = [["日期", "金额"], ["2024-03-05", "-1"]]
        #expect(table.rows == expected)
    }

    // MARK: - SpreadsheetML

    @Test("SpreadsheetML：Index、MergeDown、DateTime、两张表合并")
    func spreadsheetML() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet" xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet">
        <Worksheet ss:Name="支出"><Table>
        <Row><Cell><Data ss:Type="String">日期</Data></Cell><Cell><Data ss:Type="String">金额</Data></Cell><Cell><Data ss:Type="String">备注</Data></Cell></Row>
        <Row><Cell ss:MergeDown="1"><Data ss:Type="DateTime">2024-03-05T00:00:00.000</Data></Cell><Cell><Data ss:Type="Number">-28.5</Data></Cell><Cell ss:Index="3"><Data ss:Type="String">午饭</Data></Cell></Row>
        <Row ss:Index="3"><Cell ss:Index="2"><Data ss:Type="Number">12</Data></Cell><Cell><Data ss:Type="String">地铁</Data></Cell></Row>
        </Table></Worksheet>
        <Worksheet ss:Name="收入"><Table>
        <Row><Cell><Data ss:Type="String">日期</Data></Cell><Cell><Data ss:Type="String">金额</Data></Cell><Cell><Data ss:Type="String">备注</Data></Cell></Row>
        <Row><Cell><Data ss:Type="DateTime">2024-03-07T08:09:10.000</Data></Cell><Cell><Data ss:Type="Number">5000</Data></Cell><Cell><Data ss:Type="String">工资</Data></Cell></Row>
        </Table></Worksheet>
        </Workbook>
        """
        let table = try BillImportFileReader.read(data: Data(xml.utf8), fileName: "old.xls", password: nil)
        let expected: [[String]] = [
            ["工作表", "日期", "金额", "备注"],
            ["支出", "2024-03-05 00:00:00", "-28.5", "午饭"],
            ["支出", "2024-03-05 00:00:00", "12", "地铁"],
            ["收入", "2024-03-07 08:09:10", "5000", "工资"],
        ]
        #expect(table.rows == expected)
        #expect(BillImportSpreadsheetMLReader.dateTimeText("2024-03-07T08:09:10.123+08:00") == "2024-03-07 08:09:10")
    }

    @Test("压缩包里的 HTML 和 XML 也认；有 csv 时优先 csv")
    func zipFallbackExtensions() throws {
        let html = Array("<table><tr><td>日期</td><td>金额</td></tr><tr><td>2024-03-05</td><td>-1</td></tr></table>".utf8)
        let onlyHTML = try BillImportTestSupport.zip([.init(name: "导出.html", data: html)])
        let fromHTML = try BillImportFileReader.read(data: onlyHTML, fileName: "a.zip", password: nil)
        #expect(fromHTML.rows.count == 2)

        let csv = Array("日期,金额\n2024-03-06,-2\n".utf8)
        let both = try BillImportTestSupport.zip([.init(name: "a.html", data: html), .init(name: "b.csv", data: csv)])
        let preferred = try BillImportFileReader.read(data: both, fileName: "a.zip", password: nil)
        #expect(preferred.fileName == "b.csv")
    }
}
