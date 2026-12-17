import Compression
import Foundation

/// 最小的 zip 读取：读中央目录，按名字取条目，解压「存储」和 deflate 两种方法，支持传统 ZipCrypto 和 WinZip AES 密码。
///
/// xlsx 本身就是 zip，带密码的压缩包也走这里。整份文件已经在内存里（不超过 30 MB），条目按需解出。
nonisolated struct BillImportZipArchive {
    /// 一个条目解压后最多多少字节；xlsx 的表格 XML 比压缩后大得多，留足余量，再大就算文件太大。
    static let maxEntryBytes = 256 * 1024 * 1024

    /// 中央目录里的一个条目。
    nonisolated struct Entry: Equatable, Sendable {
        /// 条目路径（`/` 分隔）。
        var name: String
        /// 通用标志位：bit 0 加密，bit 3 带数据描述符。
        var flags: UInt16
        /// 压缩方法：0 存储，8 deflate，99 WinZip AES（实际方法在 `aes` 里）。
        var method: UInt16
        /// DOS 格式的修改时间，传统加密带数据描述符时用它的高字节做校验。
        var modifiedTime: UInt16
        var crc32: UInt32
        var compressedSize: Int
        var uncompressedSize: Int
        /// 本地文件头的位置。
        var localHeaderOffset: Int
        /// WinZip AES 的额外字段；没有为 nil。
        var aes: AESInfo?

        /// 条目是否加密。
        var isEncrypted: Bool { flags & 0x0001 != 0 }
        /// 是不是文件夹。
        var isDirectory: Bool { name.hasSuffix("/") }
        /// 路径最后一段（文件名）。
        var fileName: String { name.split(separator: "/").last.map(String.init) ?? name }
    }

    /// WinZip AES 额外字段（0x9901）。
    nonisolated struct AESInfo: Equatable, Sendable {
        /// 1 = AE-1（存 CRC），2 = AE-2（CRC 为 0、不校验）。
        var version: UInt16
        /// 1 = AES-128，2 = AES-192，3 = AES-256。
        var strength: UInt8
        /// 加密前的实际压缩方法。
        var method: UInt16
    }

    /// 整份压缩包的字节。
    let bytes: [UInt8]
    /// 按中央目录顺序的全部条目。
    let entries: [Entry]

    /// 是不是 zip：本地文件头 `PK\x03\x04`，或空压缩包的目录结尾 `PK\x05\x06`。
    static func looksLikeZip(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 4, bytes[0] == 0x50, bytes[1] == 0x4B else { return false }
        return (bytes[2] == 0x03 && bytes[3] == 0x04) || (bytes[2] == 0x05 && bytes[3] == 0x06)
    }

    /// 读中央目录。
    ///
    /// - Parameter bytes: 整份 zip。
    /// - Throws: 找不到目录或目录损坏时抛 `BillImportReadError.unreadable`。
    init(bytes: [UInt8]) throws {
        let reader = ZipBytes(bytes: bytes)
        guard let endRecord = Self.endOfCentralDirectory(in: bytes) else { throw BillImportReadError.unreadable }

        var directorySize = Int(try reader.u32(endRecord + 12))
        var directoryOffset = Int(try reader.u32(endRecord + 16))
        // ZIP64：目录结尾前 20 字节是 ZIP64 定位记录
        if directoryOffset == 0xFFFF_FFFF || directorySize == 0xFFFF_FFFF,
           endRecord >= 20,
           (try? reader.u32(endRecord - 20)) == 0x0706_4B50 {
            let zip64Record = try Self.position(try reader.u64(endRecord - 20 + 8), within: bytes.count)
            guard (try? reader.u32(zip64Record)) == 0x0606_4B50 else { throw BillImportReadError.unreadable }
            directorySize = try Self.position(try reader.u64(zip64Record + 40), within: bytes.count)
            directoryOffset = try Self.position(try reader.u64(zip64Record + 48), within: bytes.count)
        }
        // 前面拼了别的数据（自解压包等）时目录的实际位置要往后挪
        if (try? reader.u32(directoryOffset)) != 0x0201_4B50,
           endRecord - directorySize >= 0,
           (try? reader.u32(endRecord - directorySize)) == 0x0201_4B50 {
            directoryOffset = endRecord - directorySize
        }

        var entries: [Entry] = []
        var position = directoryOffset
        while position + 46 <= bytes.count, (try? reader.u32(position)) == 0x0201_4B50 {
            let flags = try reader.u16(position + 8)
            let method = try reader.u16(position + 10)
            let modifiedTime = try reader.u16(position + 12)
            let crc = try reader.u32(position + 16)
            var compressedSize = Int(try reader.u32(position + 20))
            var uncompressedSize = Int(try reader.u32(position + 24))
            let nameLength = Int(try reader.u16(position + 28))
            let extraLength = Int(try reader.u16(position + 30))
            let commentLength = Int(try reader.u16(position + 32))
            var localHeaderOffset = Int(try reader.u32(position + 42))

            let nameStart = position + 46
            let extraStart = nameStart + nameLength
            let next = extraStart + extraLength + commentLength
            guard next <= bytes.count else { throw BillImportReadError.unreadable }
            let name = Self.decodeName(bytes[nameStart..<extraStart], isUTF8: flags & 0x0800 != 0)

            var aes: AESInfo?
            var extra = extraStart
            while extra + 4 <= extraStart + extraLength {
                let id = try reader.u16(extra)
                let size = Int(try reader.u16(extra + 2))
                let dataStart = extra + 4
                guard dataStart + size <= extraStart + extraLength else { break }
                if id == 0x0001 {
                    // ZIP64 扩展：只有目录里写成 0xFFFFFFFF 的字段才出现，按固定顺序
                    var field = dataStart
                    if uncompressedSize == 0xFFFF_FFFF, field + 8 <= dataStart + size {
                        uncompressedSize = Int(clamping: try reader.u64(field))
                        field += 8
                    }
                    if compressedSize == 0xFFFF_FFFF, field + 8 <= dataStart + size {
                        compressedSize = try Self.position(try reader.u64(field), within: bytes.count)
                        field += 8
                    }
                    if localHeaderOffset == 0xFFFF_FFFF, field + 8 <= dataStart + size {
                        localHeaderOffset = try Self.position(try reader.u64(field), within: bytes.count)
                    }
                } else if id == 0x9901, size >= 7 {
                    aes = AESInfo(
                        version: try reader.u16(dataStart),
                        strength: try reader.u8(dataStart + 4),
                        method: try reader.u16(dataStart + 5)
                    )
                }
                extra = dataStart + size
            }

            entries.append(Entry(
                name: name,
                flags: flags,
                method: method,
                modifiedTime: modifiedTime,
                crc32: crc,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localHeaderOffset,
                aes: aes
            ))
            position = next
        }

        self.bytes = bytes
        self.entries = entries
    }

    /// 按完整路径找条目（不分大小写，xlsx 里偶尔有大小写不一的写法）。
    func entry(named name: String) -> Entry? {
        entries.first { $0.name == name } ?? entries.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// 解出一个条目的内容。
    ///
    /// - Parameters:
    ///   - entry: 要解的条目。
    ///   - password: 压缩包密码；条目没加密时不用。
    /// - Returns: 解压后的字节。
    /// - Throws: 加密但没给密码抛 `needsPassword`，密码不对抛 `wrongPassword`，太大抛 `tooLarge`，其他抛 `unreadable`。
    func contents(of entry: Entry, password: String?) throws -> [UInt8] {
        let reader = ZipBytes(bytes: bytes)
        let header = entry.localHeaderOffset
        guard (try? reader.u32(header)) == 0x0403_4B50 else { throw BillImportReadError.unreadable }
        let nameLength = Int(try reader.u16(header + 26))
        let extraLength = Int(try reader.u16(header + 28))
        let start = header + 30 + nameLength + extraLength
        guard entry.compressedSize >= 0, entry.compressedSize <= bytes.count - start else {
            throw BillImportReadError.unreadable
        }
        guard entry.uncompressedSize <= Self.maxEntryBytes else { throw BillImportReadError.tooLarge }

        var payload = Array(bytes[start..<(start + entry.compressedSize)])
        var method = entry.method
        var checksCRC = false
        if entry.isEncrypted {
            guard let password, !password.isEmpty else { throw BillImportReadError.needsPassword }
            let passwordBytes = Array(password.utf8)
            if method == 99, let aes = entry.aes {
                payload = try BillImportZipCrypto.decryptWinZipAES(payload[...], password: passwordBytes, strength: aes.strength)
                method = aes.method
                // AE-2 不存 CRC，靠 HMAC 认证码校验
                checksCRC = aes.version != 2
            } else if entry.flags & 0x0040 != 0 {
                // PKWARE 强加密，不支持
                throw BillImportReadError.unsupportedType
            } else {
                let crcCheck = UInt8(entry.crc32 >> 24)
                let timeCheck = UInt8(entry.modifiedTime >> 8)
                // 带数据描述符时按规范用修改时间，但有的工具照样用 CRC，两个都认，最后再核 CRC
                let checks: [UInt8] = entry.flags & 0x0008 != 0 ? [timeCheck, crcCheck] : [crcCheck]
                payload = try BillImportZipCrypto.decryptTraditional(payload[...], password: passwordBytes, checkBytes: checks)
                checksCRC = true
            }
        }

        let output: [UInt8]
        do {
            switch method {
            case 0:
                output = payload
            case 8:
                output = try Self.inflate(payload, expectedSize: entry.uncompressedSize, limit: Self.maxEntryBytes)
            default:
                throw BillImportReadError.unreadable
            }
        } catch BillImportReadError.tooLarge {
            throw BillImportReadError.tooLarge
        } catch {
            // 错密码偶尔蒙过校验字节，解出来的是乱码，解压就会失败
            throw entry.isEncrypted ? BillImportReadError.wrongPassword : BillImportReadError.unreadable
        }

        if checksCRC, BillImportCRC32.checksum(output) != entry.crc32 {
            throw BillImportReadError.wrongPassword
        }
        return output
    }

    /// 解原始 deflate（zip 里不带 zlib 头），流式输出，超过 `limit` 抛 `tooLarge`。
    ///
    /// Compression 框架的 `COMPRESSION_ZLIB` 解的就是不带头的原始 deflate。
    static func inflate(_ input: [UInt8], expectedSize: Int, limit: Int) throws -> [UInt8] {
        guard !input.isEmpty else { return [] }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) != COMPRESSION_STATUS_ERROR else {
            throw BillImportReadError.unreadable
        }
        defer { compression_stream_destroy(stream) }

        let chunkSize = 256 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { buffer.deallocate() }

        var output: [UInt8] = []
        output.reserveCapacity(min(max(expectedSize, 0), limit))
        try input.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            stream.pointee.src_ptr = base
            stream.pointee.src_size = source.count
            stream.pointee.dst_ptr = buffer
            stream.pointee.dst_size = chunkSize
            while true {
                let sourceBefore = stream.pointee.src_size
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                guard status != COMPRESSION_STATUS_ERROR else { throw BillImportReadError.unreadable }
                let produced = chunkSize - stream.pointee.dst_size
                if produced > 0 {
                    output.append(contentsOf: UnsafeBufferPointer(start: buffer, count: produced))
                    guard output.count <= limit else { throw BillImportReadError.tooLarge }
                }
                if status == COMPRESSION_STATUS_END { return }
                // 没吃进输入也没吐出东西：数据被截断了
                if produced == 0, stream.pointee.src_size == sourceBefore { throw BillImportReadError.unreadable }
                stream.pointee.dst_ptr = buffer
                stream.pointee.dst_size = chunkSize
            }
        }
        return output
    }

    /// 把 ZIP64 里读出的偏移或大小转成 `Int`，超过整份文件长度的一律算损坏。
    ///
    /// 损坏或构造的文件可能写成 `0xFFFFFFFFFFFFFFFF`，直接夹到 `Int.max` 后再做加法会溢出崩溃；
    /// 先限制在文件长度以内，后面的偏移运算就不会溢出。
    ///
    /// - Parameters:
    ///   - value: 从 zip 里读出的 64 位偏移或大小。
    ///   - count: 整份 zip 的字节数。
    /// - Returns: 不超过 `count` 的值。
    /// - Throws: 超过文件长度时抛 `BillImportReadError.unreadable`。
    private static func position(_ value: UInt64, within count: Int) throws -> Int {
        guard value <= UInt64(count) else { throw BillImportReadError.unreadable }
        return Int(value)
    }

    /// 从文件尾往前找中央目录结尾记录（`PK\x05\x06`），最多往前找 64 KB 注释。
    private static func endOfCentralDirectory(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        let lowest = max(0, bytes.count - 22 - 65_535)
        var position = bytes.count - 22
        while position >= lowest {
            if bytes[position] == 0x50, bytes[position + 1] == 0x4B,
               bytes[position + 2] == 0x05, bytes[position + 3] == 0x06 {
                return position
            }
            position -= 1
        }
        return nil
    }

    /// 条目名：标了 UTF-8 或本身是合法 UTF-8 就按 UTF-8，否则按 GB18030（中文 Windows 打的包），再不行逐字节兜底。
    private static func decodeName(_ raw: ArraySlice<UInt8>, isUTF8: Bool) -> String {
        let name: String
        if let utf8 = String(bytes: raw, encoding: .utf8) {
            name = utf8
        } else if !isUTF8, let gb = String(bytes: raw, encoding: BillImportTextEncoding.gb18030) {
            name = gb
        } else {
            name = String(decoding: raw, as: UTF8.self)
        }
        return name.replacingOccurrences(of: "\\", with: "/")
    }
}

/// 按小端读 zip 里的整数，越界抛 `unreadable`。
private nonisolated struct ZipBytes {
    let bytes: [UInt8]

    func u8(_ offset: Int) throws -> UInt8 {
        guard offset >= 0, offset < bytes.count else { throw BillImportReadError.unreadable }
        return bytes[offset]
    }

    func u16(_ offset: Int) throws -> UInt16 {
        guard offset >= 0, offset <= bytes.count - 2 else { throw BillImportReadError.unreadable }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    func u32(_ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset <= bytes.count - 4 else { throw BillImportReadError.unreadable }
        var value: UInt32 = 0
        for index in (0..<4).reversed() {
            value = (value << 8) | UInt32(bytes[offset + index])
        }
        return value
    }

    func u64(_ offset: Int) throws -> UInt64 {
        guard offset >= 0, offset <= bytes.count - 8 else { throw BillImportReadError.unreadable }
        var value: UInt64 = 0
        for index in (0..<8).reversed() {
            value = (value << 8) | UInt64(bytes[offset + index])
        }
        return value
    }
}
