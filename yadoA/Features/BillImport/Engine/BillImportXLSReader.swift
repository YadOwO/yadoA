import Foundation

/// 读老 Excel（.xls，OLE2 外壳里的 BIFF8）：每张可见的工作表读成一张文字表。
///
/// 只认 Excel 97 及以后的 `Workbook` 数据流；只有 `Book`（Excel 5/95 的 BIFF5）、带密码（FILEPASS）和 Office 加密的文件抛 `unsupportedType`。
/// 数字和日期读成和 xlsx 读法一样的文字。
nonisolated enum BillImportXLSReader {
    // MARK: - 记录类型

    private static let recordBOF = 0x0809
    private static let recordEOF = 0x000A
    private static let recordContinue = 0x003C
    private static let recordBoundSheet = 0x0085
    private static let recordSST = 0x00FC
    private static let recordFormat = 0x041E
    private static let recordXF = 0x00E0
    private static let recordDateMode = 0x0022
    private static let recordFilePass = 0x002F
    private static let recordLabelSST = 0x00FD
    private static let recordLabel = 0x0204
    private static let recordRString = 0x00D6
    private static let recordNumber = 0x0203
    private static let recordRK = 0x027E
    private static let recordMulRK = 0x00BD
    private static let recordFormula = 0x0006
    private static let recordString = 0x0207
    private static let recordBoolErr = 0x0205
    private static let recordMergedCells = 0x00E5

    /// 一条记录：类型和数据在流里的位置。
    private nonisolated struct Record {
        var type: Int
        var start: Int
        var length: Int
        var end: Int { start + length }
    }

    /// 工作簿里的一张表（BOUNDSHEET）。
    private nonisolated struct BoundSheet {
        var name: String
        var offset: Int
        var hidden: Bool
        var isWorksheet: Bool
    }

    /// 工作簿全局部分读出来的东西。
    private nonisolated struct Globals {
        var sharedStrings: [String] = []
        var formatIDs: [Int] = []
        var customFormats: [Int: String] = [:]
        var date1904 = false
        var sheets: [BoundSheet] = []
    }

    // MARK: - 入口

    /// 读出每张可见工作表。
    ///
    /// - Parameters:
    ///   - bytes: 整个 .xls 文件。
    ///   - maxRows: 所有表加起来最多多少行（整行全空的不算）。
    /// - Returns: 按工作簿顺序的可见工作表，每格已清理。
    /// - Throws: `BillImportReadError`：不是 Excel 97+ 或加密抛 `unsupportedType`，结构坏了抛 `unreadable`，行太多抛 `tooLarge`。
    static func read(_ bytes: [UInt8], maxRows: Int = BillImportLimits.maxRows) throws -> [(name: String, rows: [[String]])] {
        let file = try BillImportCompoundFile(bytes: bytes)
        if file.hasStream(named: "EncryptionInfo") || file.hasStream(named: "EncryptedPackage") {
            throw BillImportReadError.unsupportedType
        }
        // 没有 Workbook 只有 Book 是 Excel 5/95；两个都没有说明不是表格文件
        guard let data = try file.stream(named: "Workbook") else { throw BillImportReadError.unsupportedType }

        let globals = try parseGlobals(data)
        let styles = globals.formatIDs.map {
            BillImportXLSXReader.style(forFormatID: $0, customFormats: globals.customFormats)
        }

        var targets = globals.sheets.filter { $0.isWorksheet && !$0.hidden }
        if targets.isEmpty, let firstHidden = globals.sheets.first(where: { $0.isWorksheet }) {
            targets = [firstHidden]
        }

        var result: [(name: String, rows: [[String]])] = []
        var totalRows = 0
        for sheet in targets {
            let rows = try readSheet(data, offset: sheet.offset, globals: globals, styles: styles)
            totalRows += rows.count
            guard totalRows <= maxRows else { throw BillImportReadError.tooLarge }
            result.append((sheet.name, rows))
        }
        return result
    }

    // MARK: - 记录

    /// 取 `offset` 处的记录；不够一条（被截断）返回 nil。
    private static func record(in data: [UInt8], at offset: Int) -> Record? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        let length = Int(BillImportLittleEndian.u16(data, offset + 2))
        guard offset + 4 + length <= data.count else { return nil }
        return Record(type: Int(BillImportLittleEndian.u16(data, offset)), start: offset + 4, length: length)
    }

    // MARK: - 工作簿全局部分

    /// 读全局部分：文件版本、表清单、共享字符串、格式、1904。
    private static func parseGlobals(_ data: [UInt8]) throws -> Globals {
        typealias LE = BillImportLittleEndian
        var globals = Globals()
        var offset = 0
        var depth = 0
        var seenBOF = false

        scan: while let rec = record(in: data, at: offset) {
            offset = rec.end
            if !seenBOF {
                // 第一条必须是 BOF，版本 0x0600 才是 BIFF8
                guard rec.type == recordBOF, rec.length >= 4, LE.u16(data, rec.start) == 0x0600 else {
                    throw BillImportReadError.unsupportedType
                }
                seenBOF = true
                depth = 1
                continue
            }
            switch rec.type {
            case recordBOF:
                depth += 1
            case recordEOF:
                depth -= 1
                if depth <= 0 { break scan }
            case recordFilePass where depth == 1:
                throw BillImportReadError.unsupportedType
            case recordSST where depth == 1:
                var segments = [rec]
                while let follow = record(in: data, at: offset), follow.type == recordContinue {
                    segments.append(follow)
                    offset = follow.end
                }
                globals.sharedStrings = try parseSharedStrings(data, segments: segments)
            case recordBoundSheet where depth == 1:
                if let sheet = parseBoundSheet(data, rec) { globals.sheets.append(sheet) }
            case recordFormat where depth == 1:
                if rec.length >= 2,
                   let code = unicodeString(data, at: rec.start + 2, end: rec.end, lengthIsByte: false) {
                    globals.customFormats[Int(LE.u16(data, rec.start))] = code
                }
            case recordXF where depth == 1:
                if rec.length >= 4 { globals.formatIDs.append(Int(LE.u16(data, rec.start + 2))) }
            case recordDateMode where depth == 1:
                if rec.length >= 2 { globals.date1904 = LE.u16(data, rec.start) == 1 }
            default:
                break
            }
        }
        guard seenBOF else { throw BillImportReadError.unsupportedType }
        return globals
    }

    /// BOUNDSHEET：表在流里的位置、隐藏状态、类型（0 工作表）、名字。
    private static func parseBoundSheet(_ data: [UInt8], _ rec: Record) -> BoundSheet? {
        guard rec.length >= 8 else { return nil }
        let offset = Int(BillImportLittleEndian.u32(data, rec.start))
        let hidden = data[rec.start + 4] & 0x03 != 0
        let isWorksheet = data[rec.start + 5] == 0
        let name = unicodeString(data, at: rec.start + 6, end: rec.end, lengthIsByte: true) ?? ""
        return BoundSheet(name: name, offset: offset, hidden: hidden, isWorksheet: isWorksheet)
    }

    /// 读 SST 和它后面的 CONTINUE：字符串可能被切在两条记录之间，续上的那条记录开头多一个编码字节。
    ///
    /// 把所有段拼成一块，记下每一段的开头位置；读字符时碰到段边界且字还没读完，就先读一个新的编码字节。
    /// 富文本的格式串和 ExtRst 里的边界没有编码字节，按字节数直接跳过。
    private static func parseSharedStrings(_ data: [UInt8], segments: [Record]) throws -> [String] {
        typealias LE = BillImportLittleEndian
        var combined: [UInt8] = []
        var boundaries: [Int] = []
        for (index, segment) in segments.enumerated() {
            if index > 0 { boundaries.append(combined.count) }
            combined.append(contentsOf: data[segment.start..<segment.end])
        }
        guard combined.count >= 8 else { throw BillImportReadError.unreadable }

        // 每条字符串至少 3 个字节，声明的条数比字节数还多就是乱写的
        let declared = Int(LE.u32(combined, 4))
        guard declared <= (combined.count - 8) / 3 else { throw BillImportReadError.unreadable }

        var strings: [String] = []
        // 预分配设上限：声明的条数来自文件，不能直接拿来申请内存
        strings.reserveCapacity(min(declared, 65_536))
        var position = 8
        var boundaryIndex = 0

        while strings.count < declared, position < combined.count {
            guard position + 3 <= combined.count else { throw BillImportReadError.unreadable }
            let length = Int(LE.u16(combined, position))
            let flags = combined[position + 2]
            position += 3

            var runCount = 0
            var extraSize = 0
            if flags & 0x08 != 0 {
                guard position + 2 <= combined.count else { throw BillImportReadError.unreadable }
                runCount = Int(LE.u16(combined, position))
                position += 2
            }
            if flags & 0x04 != 0 {
                guard position + 4 <= combined.count else { throw BillImportReadError.unreadable }
                extraSize = Int(LE.u32(combined, position))
                position += 4
            }

            var wide = flags & 0x01 != 0
            var remaining = length
            var units: [UInt16] = []
            units.reserveCapacity(length)
            while true {
                // 只跳过已经读过的边界：position 正好落在边界上（字符串头部恰好在上一段末尾结束）时不能跳，
                // 下面要先把新段开头的编码字节读掉，再读字符
                while boundaryIndex < boundaries.count, boundaries[boundaryIndex] < position {
                    boundaryIndex += 1
                }
                let segmentEnd = boundaryIndex < boundaries.count ? boundaries[boundaryIndex] : combined.count
                let width = wide ? 2 : 1
                let take = min(remaining, (segmentEnd - position) / width)
                if take > 0 {
                    for index in 0..<take {
                        if wide {
                            units.append(LE.u16(combined, position + 2 * index))
                        } else {
                            units.append(UInt16(combined[position + index]))
                        }
                    }
                    position += take * width
                    remaining -= take
                }
                if remaining == 0 { break }
                // 这一段读完了字还没完（含头部恰好在段末结束、一个字都没读）：必须正好在段边界上，下一个字节是新的编码字节
                guard boundaryIndex < boundaries.count, position == segmentEnd, position < combined.count else {
                    throw BillImportReadError.unreadable
                }
                wide = combined[position] & 0x01 != 0
                position += 1
            }
            strings.append(String(decoding: units, as: UTF16.self))
            // 富文本格式串（每段 4 字节）和 ExtRst：跳过；最后一条被截断时不追究
            position = min(position + 4 * runCount + extraSize, combined.count)
        }
        return strings
    }

    /// 读记录里的 XLUnicodeString：长度（1 或 2 字节）、编码字节、字符。放不下返回 nil。
    private static func unicodeString(_ data: [UInt8], at offset: Int, end: Int, lengthIsByte: Bool) -> String? {
        var position = offset
        let length: Int
        if lengthIsByte {
            guard position + 1 <= end else { return nil }
            length = Int(data[position])
            position += 1
        } else {
            guard position + 2 <= end else { return nil }
            length = Int(BillImportLittleEndian.u16(data, position))
            position += 2
        }
        if length == 0 { return "" }
        guard position + 1 <= end else { return nil }
        let wide = data[position] & 0x01 != 0
        position += 1
        let byteCount = length * (wide ? 2 : 1)
        guard position + byteCount <= end else { return nil }
        var units: [UInt16] = []
        units.reserveCapacity(length)
        for index in 0..<length {
            if wide {
                units.append(BillImportLittleEndian.u16(data, position + 2 * index))
            } else {
                units.append(UInt16(data[position + index]))
            }
        }
        return String(decoding: units, as: UTF16.self)
    }

    // MARK: - 工作表

    /// 读一张工作表：从 BOF 到配对的 EOF，里面嵌套的子流（图表等）不看。
    private static func readSheet(
        _ data: [UInt8],
        offset start: Int,
        globals: Globals,
        styles: [BillImportXLSXReader.CellStyle]
    ) throws -> [[String]] {
        typealias LE = BillImportLittleEndian
        guard let first = record(in: data, at: start), first.type == recordBOF else {
            throw BillImportReadError.unreadable
        }

        var grid: [Int: [String]] = [:]
        var merges: [BillImportMergeRange] = []
        var pendingFormula: (row: Int, column: Int)?
        var offset = start
        var depth = 0

        func numberText(_ value: Double, format: Int) -> String {
            guard value.isFinite else { return "" }
            let raw: String
            if value == value.rounded(), abs(value) < 1e15 {
                raw = String(Int64(value))
            } else {
                raw = "\(value)"
            }
            let style = styles.indices.contains(format) ? styles[format] : .number
            switch style {
            case .number:
                return BillImportXLSXReader.displayNumber(raw)
            case .date, .time:
                return BillImportXLSXReader.displayDate(serial: value, style: style, date1904: globals.date1904) ?? raw
            }
        }

        func put(_ row: Int, _ column: Int, _ text: String) {
            BillImportMergedCells.setCell(&grid, row: row, column: column, text: text)
        }

        scan: while let rec = record(in: data, at: offset) {
            offset = rec.end
            if rec.type == recordBOF {
                depth += 1
                continue
            }
            if rec.type == recordEOF {
                depth -= 1
                if depth <= 0 { break scan }
                continue
            }
            guard depth == 1 else { continue }

            let base = rec.start
            switch rec.type {
            case recordLabelSST:
                pendingFormula = nil
                guard rec.length >= 10 else { continue }
                let index = Int(LE.u32(data, base + 6))
                if globals.sharedStrings.indices.contains(index) {
                    put(Int(LE.u16(data, base)), Int(LE.u16(data, base + 2)), globals.sharedStrings[index])
                }
            case recordLabel, recordRString:
                pendingFormula = nil
                guard rec.length >= 8 else { continue }
                if let text = unicodeString(data, at: base + 6, end: rec.end, lengthIsByte: false) {
                    put(Int(LE.u16(data, base)), Int(LE.u16(data, base + 2)), text)
                }
            case recordNumber:
                pendingFormula = nil
                guard rec.length >= 14 else { continue }
                put(
                    Int(LE.u16(data, base)), Int(LE.u16(data, base + 2)),
                    numberText(LE.f64(data, base + 6), format: Int(LE.u16(data, base + 4)))
                )
            case recordRK:
                pendingFormula = nil
                guard rec.length >= 10 else { continue }
                put(
                    Int(LE.u16(data, base)), Int(LE.u16(data, base + 2)),
                    numberText(rkValue(LE.u32(data, base + 6)), format: Int(LE.u16(data, base + 4)))
                )
            case recordMulRK:
                pendingFormula = nil
                guard rec.length >= 12 else { continue }
                let row = Int(LE.u16(data, base))
                let firstColumn = Int(LE.u16(data, base + 2))
                // 每项 6 字节（XF 2 + RK 4），最后 2 字节是末列号
                let count = (rec.length - 6) / 6
                for index in 0..<count {
                    let itemStart = base + 4 + 6 * index
                    put(
                        row, firstColumn + index,
                        numberText(rkValue(LE.u32(data, itemStart + 2)), format: Int(LE.u16(data, itemStart)))
                    )
                }
            case recordFormula:
                pendingFormula = nil
                guard rec.length >= 14 else { continue }
                let row = Int(LE.u16(data, base))
                let column = Int(LE.u16(data, base + 2))
                if data[base + 12] == 0xFF, data[base + 13] == 0xFF {
                    // 不是数字的缓存结果：0 字符串（在后面的 STRING 记录里）、1 布尔、2 错误、3 空
                    switch data[base + 6] {
                    case 0: pendingFormula = (row, column)
                    case 1: put(row, column, data[base + 8] != 0 ? "TRUE" : "FALSE")
                    default: break
                    }
                } else {
                    put(row, column, numberText(LE.f64(data, base + 6), format: Int(LE.u16(data, base + 4))))
                }
            case recordString:
                if let target = pendingFormula,
                   let text = unicodeString(data, at: base, end: rec.end, lengthIsByte: false) {
                    put(target.row, target.column, text)
                }
                pendingFormula = nil
            case recordBoolErr:
                pendingFormula = nil
                guard rec.length >= 8 else { continue }
                // 第 7 字节是 0 时是布尔，1 时是错误（错误读成空）
                if data[base + 7] == 0 {
                    put(Int(LE.u16(data, base)), Int(LE.u16(data, base + 2)), data[base + 6] != 0 ? "TRUE" : "FALSE")
                }
            case recordMergedCells:
                guard rec.length >= 2 else { continue }
                let count = min(Int(LE.u16(data, base)), (rec.length - 2) / 8)
                for index in 0..<count {
                    let itemStart = base + 2 + 8 * index
                    merges.append(BillImportMergeRange(
                        firstRow: Int(LE.u16(data, itemStart)),
                        lastRow: Int(LE.u16(data, itemStart + 2)),
                        firstColumn: Int(LE.u16(data, itemStart + 4)),
                        lastColumn: Int(LE.u16(data, itemStart + 6))
                    ))
                }
            default:
                break
            }
        }

        if !merges.isEmpty {
            BillImportMergedCells.fill(&grid, ranges: merges)
        }
        return BillImportMergedCells.compact(grid)
    }

    /// RK 数：低 2 位是标记（bit0 除以 100，bit1 是整数），其余是 30 位整数或 IEEE 浮点的高 30 位。
    private static func rkValue(_ rk: UInt32) -> Double {
        var value: Double
        if rk & 0x02 != 0 {
            value = Double(Int32(bitPattern: rk) >> 2)
        } else {
            value = Double(bitPattern: UInt64(rk & 0xFFFF_FFFC) << 32)
        }
        if rk & 0x01 != 0 { value /= 100 }
        return value
    }
}
