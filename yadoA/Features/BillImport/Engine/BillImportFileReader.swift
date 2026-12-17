import Foundation

/// 读账单文件：按内容判断是 CSV、xlsx 还是装着它们的压缩包（不只看扩展名），读成一张文字表。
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
        if isUnsupportedBinary(head) {
            throw BillImportReadError.unsupportedType
        }
        return try readCSV(data, fileName: fileName)
    }

    /// 读 CSV（含制表符、分号分隔的文本表格）。
    private static func readCSV(_ data: Data, fileName: String) throws -> BillImportTable {
        guard var text = BillImportTextEncoding.decode(data) else { throw BillImportReadError.unreadable }
        // 解出来的可能是桥接的 NSString，换成连续的 UTF-8 存储，后面按字节扫快很多
        text.makeContiguousUTF8()
        // 文字里夹着大量 NUL 多半是没认出的二进制文件
        if text.utf8.prefix(4096).filter({ $0 == 0 }).count > 16 {
            throw BillImportReadError.unsupportedType
        }
        let rows = try BillImportCSVParser.parse(text)
        guard !rows.isEmpty else { throw BillImportReadError.empty }
        return BillImportTable(fileName: fileName, rows: rows)
    }

    /// 读 zip：是 xlsx 就读第一张表，否则当压缩包，取里面第一个 .csv / .xlsx。
    private static func readZip(_ bytes: [UInt8], fileName: String, password: String?) throws -> BillImportTable {
        let archive = try BillImportZipArchive(bytes: bytes)
        guard !archive.entries.isEmpty else { throw BillImportReadError.empty }

        if BillImportXLSXReader.isWorkbook(archive) {
            let rows = try BillImportXLSXReader.read(archive, password: password)
            guard !rows.isEmpty else { throw BillImportReadError.empty }
            return BillImportTable(fileName: fileName, rows: rows)
        }

        let candidates = archive.entries.filter { entry in
            guard !entry.isDirectory, !entry.name.hasPrefix("__MACOSX/") else { return false }
            let name = entry.fileName
            guard !name.hasPrefix("._") else { return false }
            let ext = (name as NSString).pathExtension.lowercased()
            return ext == "csv" || ext == "xlsx"
        }
        guard let entry = candidates.first else { throw BillImportReadError.unsupportedType }
        let contents = try archive.contents(of: entry, password: password)
        guard !contents.isEmpty else { throw BillImportReadError.empty }

        if (entry.fileName as NSString).pathExtension.lowercased() == "xlsx" {
            guard BillImportZipArchive.looksLikeZip(contents) else { throw BillImportReadError.unsupportedType }
            let inner = try BillImportZipArchive(bytes: contents)
            guard BillImportXLSXReader.isWorkbook(inner) else { throw BillImportReadError.unsupportedType }
            // 压缩包里的 xlsx 自己不加密，密码只用在外层
            let rows = try BillImportXLSXReader.read(inner, password: nil)
            guard !rows.isEmpty else { throw BillImportReadError.empty }
            return BillImportTable(fileName: entry.fileName, rows: rows)
        }
        return try readCSV(Data(contents), fileName: entry.fileName)
    }

    /// 认得出、但不支持的二进制格式：老 .xls（OLE 复合文档，也包括 Office 加密的 xlsx）、PDF、常见图片。
    private static func isUnsupportedBinary(_ head: [UInt8]) -> Bool {
        func starts(with prefix: [UInt8]) -> Bool {
            head.count >= prefix.count && Array(head.prefix(prefix.count)) == prefix
        }
        if starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { return true }          // .xls / 加密的 Office 文件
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
