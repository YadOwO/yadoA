import Foundation

/// 小端字节读取。调用方先保证 `offset + 宽度 <= bytes.count`，这里不再检查。
nonisolated enum BillImportLittleEndian {
    static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        let b0 = UInt32(bytes[offset])
        let b1 = UInt32(bytes[offset + 1]) << 8
        let b2 = UInt32(bytes[offset + 2]) << 16
        let b3 = UInt32(bytes[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    static func f64(_ bytes: [UInt8], _ offset: Int) -> Double {
        var bits: UInt64 = 0
        for index in 0..<8 {
            bits |= UInt64(bytes[offset + index]) << UInt64(8 * index)
        }
        return Double(bitPattern: bits)
    }
}

/// OLE2 复合文档（老 Office 文件的外壳）：只读，够取出里面的命名数据流。
///
/// 支持 512 / 4096 字节的扇区、DIFAT（含额外的 DIFAT 扇区）、FAT 链、目录、小数据流（mini stream）。
/// 所有读取都做边界检查，扇区链有环或超长一律抛 `unreadable`，不会死循环。
nonisolated struct BillImportCompoundFile: Sendable {
    /// 目录里的一项。
    nonisolated struct Entry: Sendable {
        /// 名字（UTF-16 解出）。
        var name: String
        /// 1 目录、2 数据流、5 根。
        var type: UInt8
        /// 第一个扇区。
        var startSector: UInt32
        /// 数据流字节数。
        var size: Int
    }

    /// 扇区号 `>=` 这个值都是特殊标记（链尾、空闲、FAT 扇区、DIFAT 扇区）。
    private static let firstSpecialSector: UInt32 = 0xFFFF_FFFA

    private let bytes: [UInt8]
    private let sectorSize: Int
    private let miniSectorSize: Int
    private let miniCutoff: Int
    private let fat: [UInt32]
    private let miniFAT: [UInt32]
    private let miniStream: [UInt8]

    /// 目录里全部的项。
    let entries: [Entry]

    /// 文件头是不是复合文档。
    static func hasSignature(_ head: [UInt8]) -> Bool {
        let signature: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
        return head.count >= 8 && Array(head.prefix(8)) == signature
    }

    /// 解析文件头、FAT、目录和小数据流。
    ///
    /// - Parameter bytes: 整个文件。
    /// - Throws: 文件头不对、被截断或结构有环抛 `BillImportReadError.unreadable`。
    init(bytes: [UInt8]) throws {
        guard bytes.count >= 512, Self.hasSignature(bytes) else { throw BillImportReadError.unreadable }
        typealias LE = BillImportLittleEndian

        let sectorShift = Int(LE.u16(bytes, 30))
        let miniShift = Int(LE.u16(bytes, 32))
        guard sectorShift == 9 || sectorShift == 12, miniShift == 6 else { throw BillImportReadError.unreadable }
        let sectorSize = 1 << sectorShift
        let miniSectorSize = 1 << miniShift
        // 文件里除文件头那个扇区外有多少个扇区（最后一个可以不满）
        let totalSectors = (bytes.count + sectorSize - 1) / sectorSize - 1
        guard totalSectors >= 1 else { throw BillImportReadError.unreadable }

        // FAT 扇区的位置：文件头里 109 个，再沿 DIFAT 扇区链往后找
        var fatSectors: [Int] = []
        for index in 0..<109 {
            let id = LE.u32(bytes, 76 + 4 * index)
            if id < Self.firstSpecialSector { fatSectors.append(Int(id)) }
        }
        var difat = LE.u32(bytes, 68)
        var difatVisited = 0
        let idsPerDifat = sectorSize / 4 - 1
        while difat < Self.firstSpecialSector {
            difatVisited += 1
            guard difatVisited <= totalSectors else { throw BillImportReadError.unreadable }
            let offset = (Int(difat) + 1) * sectorSize
            guard offset + sectorSize <= bytes.count else { throw BillImportReadError.unreadable }
            for index in 0..<idsPerDifat {
                let id = LE.u32(bytes, offset + 4 * index)
                if id < Self.firstSpecialSector { fatSectors.append(Int(id)) }
            }
            difat = LE.u32(bytes, offset + 4 * idsPerDifat)
            // FAT 扇区不会比扇区总数多，多了说明有环或乱写
            guard fatSectors.count <= totalSectors else { throw BillImportReadError.unreadable }
        }
        guard fatSectors.count <= totalSectors else { throw BillImportReadError.unreadable }

        var fat: [UInt32] = []
        fat.reserveCapacity(fatSectors.count * (sectorSize / 4))
        for sector in fatSectors {
            let offset = (sector + 1) * sectorSize
            guard offset + sectorSize <= bytes.count else { throw BillImportReadError.unreadable }
            for index in 0..<(sectorSize / 4) {
                fat.append(LE.u32(bytes, offset + 4 * index))
            }
        }

        self.bytes = bytes
        self.sectorSize = sectorSize
        self.miniSectorSize = miniSectorSize
        self.miniCutoff = Int(LE.u32(bytes, 56))
        self.fat = fat

        // 目录
        let directoryBytes = try Self.readChain(
            start: LE.u32(bytes, 48), fat: fat, bytes: bytes, sectorSize: sectorSize, limit: 64 * 1024 * 1024
        )
        var entries: [Entry] = []
        for index in 0..<(directoryBytes.count / 128) {
            let base = index * 128
            let nameBytes = min(max(Int(LE.u16(directoryBytes, base + 64)) - 2, 0), 62) & ~1
            var units: [UInt16] = []
            units.reserveCapacity(nameBytes / 2)
            for unit in 0..<(nameBytes / 2) {
                units.append(LE.u16(directoryBytes, base + 2 * unit))
            }
            entries.append(Entry(
                name: String(decoding: units, as: UTF16.self),
                type: directoryBytes[base + 66],
                startSector: LE.u32(directoryBytes, base + 116),
                size: Int(LE.u32(directoryBytes, base + 120))
            ))
        }
        self.entries = entries

        // 小数据流：根项的数据流；小 FAT：文件头里指的那条链
        var miniStream: [UInt8] = []
        if let root = entries.first, root.type == 5, root.size > 0 {
            miniStream = try Self.readChain(
                start: root.startSector, fat: fat, bytes: bytes, sectorSize: sectorSize, limit: root.size
            )
        }
        self.miniStream = miniStream

        var miniFAT: [UInt32] = []
        let miniFATBytes = try Self.readChain(
            start: LE.u32(bytes, 60), fat: fat, bytes: bytes, sectorSize: sectorSize, limit: 64 * 1024 * 1024
        )
        miniFAT.reserveCapacity(miniFATBytes.count / 4)
        for index in 0..<(miniFATBytes.count / 4) {
            miniFAT.append(LE.u32(miniFATBytes, 4 * index))
        }
        self.miniFAT = miniFAT
    }

    /// 有没有这个名字的数据流（不分大小写）。
    func hasStream(named name: String) -> Bool {
        entries.contains { $0.type == 2 && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// 读一个数据流；没有这个名字返回 nil。
    func stream(named name: String) throws -> [UInt8]? {
        guard let entry = entries.first(where: { $0.type == 2 && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            return nil
        }
        return try read(entry)
    }

    /// 读一个目录项的内容：小于 4096 字节的走小数据流，其余走 FAT 链。
    private func read(_ entry: Entry) throws -> [UInt8] {
        guard entry.size >= 0, entry.size <= bytes.count else { throw BillImportReadError.unreadable }
        guard entry.size > 0 else { return [] }
        if entry.size >= miniCutoff {
            let data = try Self.readChain(
                start: entry.startSector, fat: fat, bytes: bytes, sectorSize: sectorSize, limit: entry.size
            )
            guard data.count >= entry.size else { throw BillImportReadError.unreadable }
            return data
        }

        var result: [UInt8] = []
        var current = entry.startSector
        var steps = 0
        while current < Self.firstSpecialSector {
            steps += 1
            guard steps <= miniFAT.count, Int(current) < miniFAT.count else { throw BillImportReadError.unreadable }
            let offset = Int(current) * miniSectorSize
            guard offset < miniStream.count else { throw BillImportReadError.unreadable }
            result.append(contentsOf: miniStream[offset..<min(offset + miniSectorSize, miniStream.count)])
            if result.count >= entry.size { break }
            current = miniFAT[Int(current)]
        }
        guard result.count >= entry.size else { throw BillImportReadError.unreadable }
        if result.count > entry.size { result.removeLast(result.count - entry.size) }
        return result
    }

    /// 沿 FAT 链读出一串扇区，最多读 `limit` 字节（超出的截掉）。
    ///
    /// 链的长度超过 FAT 的项数就是有环，抛 `unreadable`。
    private static func readChain(
        start: UInt32,
        fat: [UInt32],
        bytes: [UInt8],
        sectorSize: Int,
        limit: Int
    ) throws -> [UInt8] {
        var result: [UInt8] = []
        var current = start
        var steps = 0
        while current < firstSpecialSector {
            steps += 1
            guard steps <= fat.count, Int(current) < fat.count else { throw BillImportReadError.unreadable }
            let offset = (Int(current) + 1) * sectorSize
            guard offset < bytes.count else { throw BillImportReadError.unreadable }
            result.append(contentsOf: bytes[offset..<min(offset + sectorSize, bytes.count)])
            if result.count >= limit { break }
            current = fat[Int(current)]
        }
        if result.count > limit { result.removeLast(result.count - limit) }
        return result
    }
}
