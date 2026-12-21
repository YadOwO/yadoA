import Compression
import Foundation

/// 把 xlsx 的几个部件打成 zip：每个文件用原始 deflate 压缩（压不小时原样存储），算 CRC-32，写中央目录。
///
/// 只写普通 zip（不带 ZIP64、不加密），文件名按 UTF-8 标记。读的一侧是 `BillImportZipArchive`，CRC 和它共用 `BillImportCRC32`。
/// 纯值计算，可以在后台线程调用。
nonisolated enum XLSXZipWriter {
    /// 压缩包里的一个文件。
    nonisolated struct File: Equatable, Sendable {
        /// 包里的路径，`/` 分隔。
        var path: String

        /// 文件内容。
        var bytes: [UInt8]
    }

    /// 压缩方法：0 存储，8 deflate。
    private static let storeMethod: UInt16 = 0
    private static let deflateMethod: UInt16 = 8

    /// 「解压需要的版本」写 2.0：deflate 和文件夹都够用。
    private static let versionNeeded: UInt16 = 20

    /// 通用标志位 bit 11：文件名是 UTF-8。
    private static let utf8NameFlag: UInt16 = 0x0800

    /// 打包。
    ///
    /// - Parameters:
    ///   - files: 按顺序写进去的文件。
    ///   - modifiedAt: 各文件的修改时间。
    ///   - calendar: 换算修改时间用的日历（取它的时区，统一按公历）。
    /// - Returns: 整份 zip 的字节。
    /// - Throws: 条目超过 65535 个或任一大小、偏移超过 4 GB 时抛 `XLSXWriterError.tooLarge`。
    static func archive(_ files: [File], modifiedAt: Date, calendar: Calendar) throws -> [UInt8] {
        guard files.count <= Int(UInt16.max) else { throw XLSXWriterError.tooLarge }
        let (dosTime, dosDate) = dosDateTime(modifiedAt, calendar: calendar)

        var output = ZipByteWriter()
        var central = ZipByteWriter()
        for file in files {
            let name = Array(file.path.utf8)
            let crc = BillImportCRC32.checksum(file.bytes)
            let compressed = deflate(file.bytes)
            let usesDeflate = compressed.map { $0.count < file.bytes.count } ?? false
            let payload = usesDeflate ? compressed ?? file.bytes : file.bytes
            let method = usesDeflate ? deflateMethod : storeMethod

            let localHeaderOffset = try fit(output.bytes.count)
            let compressedSize = try fit(payload.count)
            let uncompressedSize = try fit(file.bytes.count)
            guard name.count <= Int(UInt16.max) else { throw XLSXWriterError.tooLarge }

            // 本地文件头
            output.u32(0x0403_4B50)
            output.u16(versionNeeded)
            output.u16(utf8NameFlag)
            output.u16(method)
            output.u16(dosTime)
            output.u16(dosDate)
            output.u32(crc)
            output.u32(compressedSize)
            output.u32(uncompressedSize)
            output.u16(UInt16(name.count))
            output.u16(0)
            output.append(name)
            output.append(payload)

            // 中央目录里的同一条
            central.u32(0x0201_4B50)
            central.u16(versionNeeded)
            central.u16(versionNeeded)
            central.u16(utf8NameFlag)
            central.u16(method)
            central.u16(dosTime)
            central.u16(dosDate)
            central.u32(crc)
            central.u32(compressedSize)
            central.u32(uncompressedSize)
            central.u16(UInt16(name.count))
            central.u16(0)
            central.u16(0)
            central.u16(0)
            central.u16(0)
            central.u32(0)
            central.u32(localHeaderOffset)
            central.append(name)
        }

        let directoryOffset = try fit(output.bytes.count)
        let directorySize = try fit(central.bytes.count)
        output.append(central.bytes)
        _ = try fit(output.bytes.count)

        // 目录结尾
        output.u32(0x0605_4B50)
        output.u16(0)
        output.u16(0)
        output.u16(UInt16(files.count))
        output.u16(UInt16(files.count))
        output.u32(directorySize)
        output.u32(directoryOffset)
        output.u16(0)
        return output.bytes
    }

    /// 原始 deflate 压缩（zip 里不带 zlib 头）；空内容或压缩失败时为 nil，调用方改用存储。
    ///
    /// Compression 框架的 `COMPRESSION_ZLIB` 编出来的就是不带头的原始 deflate，和 `BillImportZipArchive.inflate` 对应。
    static func deflate(_ input: [UInt8]) -> [UInt8]? {
        guard !input.isEmpty else { return nil }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB) != COMPRESSION_STATUS_ERROR else {
            return nil
        }
        defer { compression_stream_destroy(stream) }

        let chunkSize = 256 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { buffer.deallocate() }

        var output: [UInt8] = []
        output.reserveCapacity(input.count / 4)
        let finished = input.withUnsafeBufferPointer { source -> Bool in
            guard let base = source.baseAddress else { return false }
            stream.pointee.src_ptr = base
            stream.pointee.src_size = source.count
            stream.pointee.dst_ptr = buffer
            stream.pointee.dst_size = chunkSize
            while true {
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                guard status != COMPRESSION_STATUS_ERROR else { return false }
                let produced = chunkSize - stream.pointee.dst_size
                if produced > 0 {
                    output.append(contentsOf: UnsafeBufferPointer(start: buffer, count: produced))
                }
                if status == COMPRESSION_STATUS_END { return true }
                stream.pointee.dst_ptr = buffer
                stream.pointee.dst_size = chunkSize
            }
        }
        return finished ? output : nil
    }

    /// 修改时间换成 zip 用的 DOS 时间、日期；1980 年以前的按 1980-01-01 写，2107 年以后的按 2107 年写。
    ///
    /// - Parameters:
    ///   - date: 修改时间。
    ///   - calendar: 取时区用的日历。
    /// - Returns: DOS 格式的时间（时、分、秒/2）和日期（年-1980、月、日）。
    static func dosDateTime(_ date: Date, calendar source: Calendar) -> (time: UInt16, date: UInt16) {
        let calendar = TransactionDay.gregorianCalendar(basedOn: source)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard let year = parts.year, year >= 1980 else { return (0, UInt16(1 << 5 | 1)) }
        let clampedYear = min(year, 2107)
        let time = (parts.hour ?? 0) << 11 | (parts.minute ?? 0) << 5 | (parts.second ?? 0) / 2
        let day = (clampedYear - 1980) << 9 | (parts.month ?? 1) << 5 | (parts.day ?? 1)
        return (UInt16(truncatingIfNeeded: time), UInt16(truncatingIfNeeded: day))
    }

    /// 大小或偏移放进 zip 的 32 位字段；超过 4 GB 时抛错（普通 zip 装不下）。
    private static func fit(_ value: Int) throws -> UInt32 {
        guard value >= 0, value < Int(UInt32.max) else { throw XLSXWriterError.tooLarge }
        return UInt32(value)
    }
}

/// 按小端往后追加 zip 字段。
private nonisolated struct ZipByteWriter {
    var bytes: [UInt8] = []

    mutating func u16(_ value: UInt16) {
        bytes.append(UInt8(value & 0xFF))
        bytes.append(UInt8(value >> 8))
    }

    mutating func u32(_ value: UInt32) {
        for shift in stride(from: 0, to: 32, by: 8) {
            bytes.append(UInt8((value >> UInt32(shift)) & 0xFF))
        }
    }

    mutating func append(_ other: [UInt8]) {
        bytes.append(contentsOf: other)
    }
}
