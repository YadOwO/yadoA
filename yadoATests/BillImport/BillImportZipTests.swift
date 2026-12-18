import Compression
import Foundation
import Testing
@testable import yadoA

/// 压缩包：取第一个表格文件、传统 ZipCrypto 和 WinZip AES 密码、deflate 解压，以及加解密用到的已知向量。
struct BillImportZipTests {
    private let csv = Array("日期,金额\n2024-01-01,12.00\n".utf8)

    @Test("压缩包里取第一个 .csv，跳过 __MACOSX 和 ._ 开头的")
    func picksFirstTable() throws {
        let data = try BillImportTestSupport.zip([
            .init(name: "__MACOSX/._账单.csv", data: [0, 1, 2]),
            .init(name: "说明.txt", data: Array("readme".utf8)),
            .init(name: "导出/._账单.csv", data: [0, 1, 2]),
            .init(name: "导出/账单.csv", data: csv),
        ])
        let table = try BillImportFileReader.read(data: data, fileName: "导出.zip", password: nil)
        #expect(table.fileName == "账单.csv")
        let expected: [[String]] = [["日期", "金额"], ["2024-01-01", "12.00"]]
        #expect(table.rows == expected)
    }

    @Test("压缩包里没有表格文件")
    func noTableInside() throws {
        let data = try BillImportTestSupport.zip([.init(name: "照片.jpg", data: [0xFF, 0xD8, 0xFF])])
        #expect(throws: BillImportReadError.unsupportedType) {
            try BillImportFileReader.read(data: data, fileName: "photos.zip", password: nil)
        }
    }

    @Test("压缩包里的 xlsx")
    func xlsxInsideArchive() throws {
        let workbook = try BillImportTestSupport.xlsx(
            sheetXML: "<row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c></row>",
            sharedStrings: ["交易时间"]
        )
        let data = try BillImportTestSupport.zip([.init(name: "微信支付账单.xlsx", data: [UInt8](workbook))])
        let table = try BillImportFileReader.read(data: data, fileName: "微信支付账单.zip", password: nil)
        #expect(table.fileName == "微信支付账单.xlsx")
        #expect(table.rows.first?.first == "交易时间")
    }

    @Test("传统 ZipCrypto：密码对读出，没给要密码，错了说密码不对")
    func zipCrypto() throws {
        let data = try BillImportTestSupport.zip([
            .init(name: "账单.csv", data: csv, encryption: .zipCrypto(password: "yado2024", usesTimeCheck: false)),
        ])
        let table = try BillImportFileReader.read(data: data, fileName: "账单.zip", password: "yado2024")
        #expect(table.rows.count == 2)
        #expect(throws: BillImportReadError.needsPassword) {
            try BillImportFileReader.read(data: data, fileName: "账单.zip", password: nil)
        }
        #expect(throws: BillImportReadError.needsPassword) {
            try BillImportFileReader.read(data: data, fileName: "账单.zip", password: "")
        }
        #expect(throws: BillImportReadError.wrongPassword) {
            try BillImportFileReader.read(data: data, fileName: "账单.zip", password: "wrong")
        }
    }

    @Test("传统 ZipCrypto 带数据描述符时用修改时间的高字节校验")
    func zipCryptoTimeCheck() throws {
        let data = try BillImportTestSupport.zip([
            .init(name: "账单.csv", data: csv, encryption: .zipCrypto(password: "密码", usesTimeCheck: true)),
        ])
        let table = try BillImportFileReader.read(data: data, fileName: "账单.zip", password: "密码")
        #expect(table.rows.count == 2)
    }

    @Test("WinZip AES-256：密码对读出，校验值不对说密码不对")
    func winZipAES() throws {
        let data = try BillImportTestSupport.zip([
            .init(name: "账单.csv", data: csv, encryption: .aes(password: "s3cret", strength: 3)),
        ])
        let table = try BillImportFileReader.read(data: data, fileName: "账单.zip", password: "s3cret")
        let expected: [[String]] = [["日期", "金额"], ["2024-01-01", "12.00"]]
        #expect(table.rows == expected)
        #expect(throws: BillImportReadError.needsPassword) {
            try BillImportFileReader.read(data: data, fileName: "账单.zip", password: nil)
        }
        #expect(throws: BillImportReadError.wrongPassword) {
            try BillImportFileReader.read(data: data, fileName: "账单.zip", password: "S3cret")
        }
    }

    @Test("WinZip AES-128")
    func winZipAES128() throws {
        let data = try BillImportTestSupport.zip([
            .init(name: "账单.csv", data: csv, encryption: .aes(password: "pw", strength: 1)),
        ])
        let table = try BillImportFileReader.read(data: data, fileName: "账单.zip", password: "pw")
        #expect(table.rows.count == 2)
    }

    @Test("deflate 解压（Compression 压出的原始 deflate 往返）")
    func inflateRoundTrip() throws {
        let source = Array(String(repeating: "2024-01-01,餐饮,28.00\n", count: 2000).utf8)
        var compressed = [UInt8](repeating: 0, count: source.count + 1024)
        let compressedCount = compressed.withUnsafeMutableBufferPointer { destination in
            source.withUnsafeBufferPointer { input in
                compression_encode_buffer(
                    destination.baseAddress!, destination.count,
                    input.baseAddress!, input.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        #expect(compressedCount > 0)
        let output = try BillImportZipArchive.inflate(
            Array(compressed.prefix(compressedCount)),
            expectedSize: source.count,
            limit: BillImportZipArchive.maxEntryBytes
        )
        #expect(output == source)
        #expect(throws: BillImportReadError.tooLarge) {
            try BillImportZipArchive.inflate(Array(compressed.prefix(compressedCount)), expectedSize: 0, limit: 100)
        }
    }

    @Test("ZIP64 定位记录里的偏移写成 0xFFFFFFFFFFFFFFFF：报打不开，不崩溃")
    func zip64OverflowingOffset() {
        // ZIP64 定位记录（20 字节）：签名、磁盘号、ZIP64 目录结尾的偏移（全 FF）、磁盘总数
        var bytes: [UInt8] = [0x50, 0x4B, 0x06, 0x07]
        bytes += [0, 0, 0, 0]
        bytes += [UInt8](repeating: 0xFF, count: 8)
        bytes += [1, 0, 0, 0]
        // 目录结尾（22 字节）：目录大小和偏移都写成 0xFFFFFFFF，要去读 ZIP64
        bytes += [0x50, 0x4B, 0x05, 0x06]
        bytes += [0, 0, 0, 0, 0, 0, 0, 0]
        bytes += [0xFF, 0xFF, 0xFF, 0xFF]
        bytes += [0xFF, 0xFF, 0xFF, 0xFF]
        bytes += [0, 0]
        #expect(throws: BillImportReadError.unreadable) {
            _ = try BillImportZipArchive(bytes: bytes)
        }
    }

    // MARK: - 已知向量

    @Test("CRC-32 已知向量")
    func crcVector() {
        #expect(BillImportCRC32.checksum(Array("123456789".utf8)) == 0xCBF4_3926)
    }

    @Test("PBKDF2-HMAC-SHA1 已知向量（RFC 6070）")
    func pbkdf2Vector() throws {
        let derived = try BillImportZipCrypto.pbkdf2SHA1(
            password: Array("password".utf8),
            salt: Array("salt".utf8),
            rounds: 2,
            length: 20
        )
        #expect(derived == BillImportTestSupport.bytes(hex: "ea6c014dc72d6f8ccd1ed92ace1d41f0d8de8957"))
    }

    @Test("HMAC-SHA1 已知向量（RFC 2202）")
    func hmacVector() {
        let mac = BillImportZipCrypto.hmacSHA1(
            key: Array("Jefe".utf8),
            data: Array("what do ya want for nothing?".utf8)
        )
        #expect(mac == BillImportTestSupport.bytes(hex: "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79"))
    }

    @Test("AES-128 单块已知向量（FIPS-197）")
    func aesVector() throws {
        let cipher = try BillImportZipCrypto.aesECBEncrypt(
            BillImportTestSupport.bytes(hex: "00112233445566778899aabbccddeeff"),
            key: BillImportTestSupport.bytes(hex: "000102030405060708090a0b0c0d0e0f")
        )
        #expect(cipher == BillImportTestSupport.bytes(hex: "69c4e0d86a7b0430d8cdb78070b4c55a"))
    }

    @Test("AES-CTR 计数器小端、从 1 开始：第一块密钥流就是加密后的计数器 1")
    func aesCounterLayout() throws {
        let key = BillImportTestSupport.bytes(hex: "000102030405060708090a0b0c0d0e0f")
        var counterOne = [UInt8](repeating: 0, count: 16)
        counterOne[0] = 1
        var counterTwo = [UInt8](repeating: 0, count: 16)
        counterTwo[0] = 2
        let keystream = try BillImportZipCrypto.aesECBEncrypt(counterOne + counterTwo, key: key)
        let zeros = [UInt8](repeating: 0, count: 20)
        let output = try BillImportZipCrypto.aesCTR(zeros, key: key)
        #expect(output == Array(keystream.prefix(20)))
    }
}
