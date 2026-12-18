import Foundation

/// 读账单文件：按内容判断是 CSV、xlsx、老 xls、网页表格、XML 电子表格还是装着它们的压缩包（不只看扩展名），读成一张文字表。
///
/// 工作簿里有好几张可见工作表时，表头相同的合成一张（见 `BillImportSheetMerger`）。
nonisolated enum BillImportFileReader {
    /// 读一个账单文件。
    ///
    /// - Parameters:
    ///   - url: 文件地址（调用方负责安全作用域）。
    ///   - password: 压缩包密码；没有为 nil。
    /// - Returns: 读出来的表。
    /// - Throws: 只抛 `BillImportReadError`。
    static func read(from url: URL, password: String?) throws -> BillImportTable {
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > BillImportLimits.maxFileBytes {
            throw BillImportReadError.tooLarge
        }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw BillImportReadError.unreadable
        }
        return try read(data: data, fileName: url.lastPathComponent, password: password)
    }

    /// 从内存里的字节读（测试和压缩包里的文件走这里）。
    ///
    /// - Parameters:
    ///   - data: 文件字节。
    ///   - fileName: 文件名，带回表里给页面和 AI 看。
    ///   - password: 压缩包密码。
    /// - Throws: 只抛 `BillImportReadError`。
    static func read(data: Data, fileName: String, password: String?) throws -> BillImportTable {
        guard data.count <= BillImportLimits.maxFileBytes else { throw BillImportReadError.tooLarge }
        guard !data.isEmpty else { throw BillImportReadError.empty }

        let head = [UInt8](data.prefix(16))
        if BillImportZipArchive.looksLikeZip(head) {
            return try readZip([UInt8](data), fileName: fileName, password: password)
        }
        if BillImportCompoundFile.hasSignature(head) || head.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) {
            return try readXLS([UInt8](data), fileName: fileName)
        }
        if isUnsupportedBinary(head) {
            throw BillImportReadError.unsupportedType
        }
        return try readText(data, fileName: fileName)
    }

    /// 读文本类的表格：SpreadsheetML、网页表格、CSV（含制表符、分号分隔）。
    private static func readText(_ data: Data, fileName: String) throws -> BillImportTable {
        guard var text = BillImportTextEncoding.decode(data) else { throw BillImportReadError.unreadable }
        // 解出来的可能是桥接的 NSString，换成连续的 UTF-8 存储，后面按字节扫快很多
        text.makeContiguousUTF8()
        // 文字里夹着大量 NUL 多半是没认出的二进制文件
        if text.utf8.prefix(4096).filter({ $0 == 0 }).count > 16 {
            throw BillImportReadError.unsupportedType
        }
        if BillImportSpreadsheetMLReader.looksLikeSpreadsheetML(text) {
            return try table(from: BillImportSpreadsheetMLReader.read(text), fileName: fileName)
        }
        if BillImportHTMLTableReader.looksLikeHTML(text) {
            let rows = try BillImportHTMLTableReader.read(text)
            guard rows.count <= BillImportLimits.maxRows else { throw BillImportReadError.tooLarge }
            return BillImportTable(fileName: fileName, rows: rows)
        }
        let rows = try BillImportCSVParser.parse(text)
        guard !rows.isEmpty else { throw BillImportReadError.empty }
        return BillImportTable(fileName: fileName, rows: rows)
    }

    /// 读老 .xls（OLE2 里的 BIFF8）。
    private static func readXLS(_ bytes: [UInt8], fileName: String) throws -> BillImportTable {
        try table(from: BillImportXLSReader.read(bytes), fileName: fileName)
    }

    /// 读 xlsx 的 zip。
    private static func readXLSX(_ archive: BillImportZipArchive, password: String?, fileName: String) throws -> BillImportTable {
        try table(from: BillImportXLSXReader.read(archive, password: password), fileName: fileName)
    }

    /// 把一个工作簿的各张表合成一张表：没有内容抛 `empty`，超过行数上限抛 `tooLarge`。
    private static func table(
        from sheets: [(name: String, rows: [[String]])],
        fileName: String
    ) throws -> BillImportTable {
        let merged = BillImportSheetMerger.merge(sheets)
        guard !merged.rows.isEmpty else { throw BillImportReadError.empty }
        guard merged.rows.count <= BillImportLimits.maxRows else { throw BillImportReadError.tooLarge }
        return BillImportTable(fileName: fileName, rows: merged.rows, ignoredSheets: merged.ignoredSheets)
    }

    /// 压缩包里认的表格文件扩展名：优先 csv / xlsx / xls，其次网页和 XML。
    private static let preferredExtensions: Set<String> = ["csv", "xlsx", "xls"]
    private static let fallbackExtensions: Set<String> = ["html", "htm", "xml"]

    /// 读 zip：是 xlsx 就读可见的表，否则当压缩包，取里面第一个 .csv / .xlsx / .xls，没有再取 .html / .htm / .xml。
    private static func readZip(_ bytes: [UInt8], fileName: String, password: String?) throws -> BillImportTable {
        let archive = try BillImportZipArchive(bytes: bytes)
        guard !archive.entries.isEmpty else { throw BillImportReadError.empty }

        if BillImportXLSXReader.isWorkbook(archive) {
            return try readXLSX(archive, password: password, fileName: fileName)
        }

        let candidates = archive.entries.filter { entry in
            guard !entry.isDirectory, !entry.name.hasPrefix("__MACOSX/") else { return false }
            let name = entry.fileName
            guard !name.hasPrefix("._") else { return false }
            let ext = (name as NSString).pathExtension.lowercased()
            return preferredExtensions.contains(ext) || fallbackExtensions.contains(ext)
        }
        let preferred = candidates.first {
            preferredExtensions.contains(($0.fileName as NSString).pathExtension.lowercased())
        }
        guard let entry = preferred ?? candidates.first else { throw BillImportReadError.unsupportedType }
        let contents = try archive.contents(of: entry, password: password)
        guard !contents.isEmpty else { throw BillImportReadError.empty }

        let ext = (entry.fileName as NSString).pathExtension.lowercased()
        if ext == "xlsx" {
            guard BillImportZipArchive.looksLikeZip(contents) else { throw BillImportReadError.unsupportedType }
            let inner = try BillImportZipArchive(bytes: contents)
            guard BillImportXLSXReader.isWorkbook(inner) else { throw BillImportReadError.unsupportedType }
            // 压缩包里的 xlsx 自己不加密，密码只用在外层
            return try readXLSX(inner, password: nil, fileName: entry.fileName)
        }
        // 压缩包里的老 xls 是 OLE 文件；也可能是改了扩展名的网页或 XML
        if ext == "xls", BillImportCompoundFile.hasSignature(Array(contents.prefix(16))) {
            return try readXLS(contents, fileName: entry.fileName)
        }
        return try readText(Data(contents), fileName: entry.fileName)
    }

    /// 认得出、但不支持的二进制格式：PDF、常见图片。
    private static func isUnsupportedBinary(_ head: [UInt8]) -> Bool {
        func starts(with prefix: [UInt8]) -> Bool {
            head.count >= prefix.count && Array(head.prefix(prefix.count)) == prefix
        }
        if starts(with: [0x25, 0x50, 0x44, 0x46]) { return true }          // %PDF
        if starts(with: [0x89, 0x50, 0x4E, 0x47]) { return true }          // PNG
        if starts(with: [0xFF, 0xD8, 0xFF]) { return true }                // JPEG
        if starts(with: [0x47, 0x49, 0x46, 0x38]) { return true }          // GIF
        if starts(with: [0x52, 0x61, 0x72, 0x21]) { return true }          // RAR
        if starts(with: [0x37, 0x7A, 0xBC, 0xAF]) { return true }          // 7z
        if starts(with: [0x1F, 0x8B]) { return true }                      // gzip
        if head.count >= 12, Array(head[4..<8]) == [0x66, 0x74, 0x79, 0x70] { return true } // HEIC、MP4 等 ftyp 容器
        return false
    }
}
