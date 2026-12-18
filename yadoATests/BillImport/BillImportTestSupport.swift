import Foundation
@testable import yadoA

/// 账单导入测试用的小工具：拼 zip（存储方式，可加传统密码或 WinZip AES）、拼 xlsx、拼对照表。
enum BillImportTestSupport {
    // MARK: - zip

    /// 压缩包里的一个文件。
    struct ZipFile {
        var name: String
        var data: [UInt8]
        var encryption: ZipEncryption = .none
    }

    /// 条目的加密方式。
    enum ZipEncryption {
        case none
        /// 传统 ZipCrypto；`usesTimeCheck` 时设通用标志位 bit 3，校验字节用修改时间高字节。
        case zipCrypto(password: String, usesTimeCheck: Bool)
        /// WinZip AES（AE-2），`strength` 1/2/3 = AES-128/192/256。
        case aes(password: String, strength: UInt8)
    }

    /// 固定的修改时间、日期（DOS 格式），时间高字节 0x6A，和 CRC 高字节不同。
    static let dosTime: UInt16 = 0x6A21
    static let dosDate: UInt16 = 0x5865

    /// 按小端往后追加字节。
    struct ByteWriter {
        var bytes: [UInt8] = []

        mutating func u16(_ value: UInt16) {
            bytes.append(contentsOf: BillImportTestSupport.le16(value))
        }

        mutating func u32(_ value: UInt32) {
            bytes.append(contentsOf: BillImportTestSupport.le32(value))
        }

        mutating func append(_ other: [UInt8]) {
            bytes.append(contentsOf: other)
        }
    }

    /// 拼一个「存储」方式的 zip。
    static func zip(_ files: [ZipFile]) throws -> Data {
        var output = ByteWriter()
        var central = ByteWriter()
        for file in files {
            let crc = BillImportCRC32.checksum(file.data)
            var flags: UInt16 = 0x0800
            var method: UInt16 = 0
            var payload = file.data
            var storedCRC = crc
            var extra = ByteWriter()
            switch file.encryption {
            case .none:
                break
            case .zipCrypto(let password, let usesTimeCheck):
                flags |= 0x0001
                if usesTimeCheck { flags |= 0x0008 }
                let check = usesTimeCheck ? UInt8(dosTime >> 8) : UInt8(crc >> 24)
                payload = zipCryptoEncrypt(file.data, password: Array(password.utf8), checkByte: check)
            case .aes(let password, let strength):
                flags |= 0x0001
                method = 99
                storedCRC = 0
                payload = try aesEncrypt(file.data, password: Array(password.utf8), strength: strength)
                extra.u16(0x9901)
                extra.u16(7)
                extra.u16(2)
                extra.append([0x41, 0x45, strength])
                extra.u16(0)
            }
            let name = Array(file.name.utf8)
            let offset = UInt32(output.bytes.count)

            output.u32(0x0403_4B50)
            output.u16(20)
            output.u16(flags)
            output.u16(method)
            output.u16(dosTime)
            output.u16(dosDate)
            output.u32(storedCRC)
            output.u32(UInt32(payload.count))
            output.u32(UInt32(file.data.count))
            output.u16(UInt16(name.count))
            output.u16(UInt16(extra.bytes.count))
            output.append(name)
            output.append(extra.bytes)
            output.append(payload)

            central.u32(0x0201_4B50)
            central.u16(20)
            central.u16(20)
            central.u16(flags)
            central.u16(method)
            central.u16(dosTime)
            central.u16(dosDate)
            central.u32(storedCRC)
            central.u32(UInt32(payload.count))
            central.u32(UInt32(file.data.count))
            central.u16(UInt16(name.count))
            central.u16(UInt16(extra.bytes.count))
            central.u16(0)
            central.u16(0)
            central.u16(0)
            central.u32(0)
            central.u32(offset)
            central.append(name)
            central.append(extra.bytes)
        }
        let centralOffset = UInt32(output.bytes.count)
        output.append(central.bytes)
        output.u32(0x0605_4B50)
        output.u16(0)
        output.u16(0)
        output.u16(UInt16(files.count))
        output.u16(UInt16(files.count))
        output.u32(UInt32(central.bytes.count))
        output.u32(centralOffset)
        output.u16(0)
        return Data(output.bytes)
    }

    /// 测试自己实现的传统 ZipCrypto 加密（和读取端的解密分开写，做往返校验）。
    static func zipCryptoEncrypt(_ plain: [UInt8], password: [UInt8], checkByte: UInt8) -> [UInt8] {
        var keys: (UInt32, UInt32, UInt32) = (0x1234_5678, 0x2345_6789, 0x3456_7890)
        func crc(_ value: UInt32, _ byte: UInt8) -> UInt32 {
            var c = value ^ UInt32(byte)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
            }
            // 先异或再算 8 轮，等价于查 CRC 表
            return c
        }
        func update(_ byte: UInt8) {
            keys.0 = (keys.0 >> 8) ^ crc(keys.0 & 0xFF, byte)
            keys.1 = (keys.1 &+ (keys.0 & 0xFF)) &* 134_775_813 &+ 1
            keys.2 = (keys.2 >> 8) ^ crc(keys.2 & 0xFF, UInt8(truncatingIfNeeded: keys.1 >> 24))
        }
        func stream() -> UInt8 {
            let temp = (keys.2 | 2) & 0xFFFF
            return UInt8(truncatingIfNeeded: (temp &* (temp ^ 1)) >> 8)
        }
        for byte in password { update(byte) }

        var header: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, checkByte]
        var output: [UInt8] = []
        for index in header.indices {
            let plainByte = header[index]
            header[index] = plainByte ^ stream()
            update(plainByte)
        }
        output.append(contentsOf: header)
        for plainByte in plain {
            output.append(plainByte ^ stream())
            update(plainByte)
        }
        return output
    }

    /// WinZip AES 加密：盐 + 校验值 + 密文 + 10 字节认证码。
    static func aesEncrypt(_ plain: [UInt8], password: [UInt8], strength: UInt8) throws -> [UInt8] {
        let keyLength = BillImportZipCrypto.aesKeyLength(strength: strength) ?? 16
        let salt = (0..<(keyLength / 2)).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 5) }
        let keys = try BillImportZipCrypto.winZipAESKeys(password: password, salt: salt, keyLength: keyLength)
        let cipher = try BillImportZipCrypto.aesCTR(plain, key: keys.encryptionKey)
        let mac = Array(BillImportZipCrypto.hmacSHA1(key: keys.macKey, data: cipher).prefix(10))
        var output: [UInt8] = salt
        output.append(contentsOf: keys.verifier)
        output.append(contentsOf: cipher)
        output.append(contentsOf: mac)
        return output
    }

    static func le16(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8(value >> 8)]
    }

    static func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8(value >> 24)]
    }

    /// 十六进制字符串转字节。
    static func bytes(hex: String) -> [UInt8] {
        var result: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            result.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        return result
    }

    // MARK: - xlsx

    /// 拼一个最小的 xlsx：共享字符串、样式（14 = 日期，164 = 自定义日期时间，4 = 数字）、一张表。
    static func xlsx(sheetXML: String, sharedStrings: [String], date1904: Bool = false) throws -> Data {
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="xml" ContentType="application/xml"/></Types>
        """
        let workbook = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><workbookPr date1904="\(date1904 ? "1" : "0")"/><sheets><sheet name="账单" sheetId="1" r:id="rId1"/></sheets></workbook>
        """
        let relationships = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>
        """
        let strings = sharedStrings.map { "<si><t>\($0)</t></si>" }.joined()
        let shared = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\(strings)<si><r><t>富</t></r><r><t>文本</t></r></si><si><t>注</t><rPh><t>ちゅう</t></rPh></si></sst>
        """
        let styles = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><numFmts count="1"><numFmt numFmtId="164" formatCode="yyyy/m/d\\ h:mm;@"/></numFmts><cellStyleXfs count="1"><xf numFmtId="14"/></cellStyleXfs><cellXfs count="4"><xf numFmtId="0"/><xf numFmtId="14"/><xf numFmtId="164"/><xf numFmtId="4"/></cellXfs></styleSheet>
        """
        let sheet = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>\(sheetXML)</sheetData></worksheet>
        """
        return try zip([
            ZipFile(name: "[Content_Types].xml", data: Array(contentTypes.utf8)),
            ZipFile(name: "xl/workbook.xml", data: Array(workbook.utf8)),
            ZipFile(name: "xl/_rels/workbook.xml.rels", data: Array(relationships.utf8)),
            ZipFile(name: "xl/sharedStrings.xml", data: Array(shared.utf8)),
            ZipFile(name: "xl/styles.xml", data: Array(styles.utf8)),
            ZipFile(name: "xl/worksheets/sheet1.xml", data: Array(sheet.utf8)),
        ])
    }

    // MARK: - 对照表

    /// 拼一份对照表，没写的字段取最常见的默认值（第 0 行表头、第 1 行起数据、日期在第 0 列年月日、金额第 1 列带正负）。
    static func recipe(
        headerRow: Int? = 0,
        firstDataRow: Int = 1,
        dateColumn: Int = 0,
        order: BillImportRecipe.DateOrder = .ymd,
        timeColumn: Int? = nil,
        amount: BillImportRecipe.AmountRule = .init(mode: .signed, column: 1, expenseColumn: nil, incomeColumn: nil, negativeIs: .expense),
        direction: BillImportRecipe.DirectionRule? = nil,
        categoryColumn: Int? = nil,
        merchantColumn: Int? = nil,
        noteColumns: [Int] = [],
        currencyColumn: Int? = nil,
        skipRules: [BillImportRecipe.SkipRule] = [],
        categoryMap: [BillImportRecipe.CategoryMapping] = []
    ) -> BillImportRecipe {
        BillImportRecipe(
            headerRow: headerRow,
            firstDataRow: firstDataRow,
            date: .init(column: dateColumn, order: order, timeColumn: timeColumn),
            amount: amount,
            direction: direction,
            categoryColumn: categoryColumn,
            merchantColumn: merchantColumn,
            noteColumns: noteColumns,
            currencyColumn: currencyColumn,
            externalIdColumn: nil,
            skipRules: skipRules,
            categoryMap: categoryMap,
            recognized: true
        )
    }

    /// 拼一笔候选账。
    static func candidate(
        row: Int,
        day: Int,
        minute: Int? = nil,
        kind: BillImportKind = .expense,
        amount: Decimal,
        category: String? = nil,
        merchant: String? = nil,
        note: String = ""
    ) -> BillImportCandidate {
        BillImportCandidate(
            sourceRow: row,
            day: day,
            minuteOfDay: minute,
            kind: kind,
            amount: amount,
            sourceCategory: category,
            merchant: merchant,
            note: note,
            externalID: nil
        )
    }

    /// 读一段 CSV 文字（UTF-8）。
    static func table(csv text: String, fileName: String = "test.csv") throws -> BillImportTable {
        try BillImportFileReader.read(data: Data(text.utf8), fileName: fileName, password: nil)
    }

    /// 十进制数，按 POSIX 解析，避免浮点误差。
    static func decimal(_ text: String) -> Decimal {
        Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) ?? .nan
    }
}
