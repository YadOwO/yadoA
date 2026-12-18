import Foundation

/// 一个工作簿里有好几张表时的合并规则：表头相同的合成一张，其余的告诉用户没导。xlsx、xls、SpreadsheetML 共用。
///
/// 纯函数，不碰文件。
nonisolated enum BillImportSheetMerger {
    /// 在每张表最前面这么多行里找表头。
    static let headerSearchRows = 30
    /// 表头行至少要有几个不同的非空格（合并单元格的标题复制出来的格都一样，不算表头）。
    static let headerMinCells = 3
    /// 合并后第 0 列表头行里写的字。
    static let sheetColumnTitle = "工作表"

    /// 合并的结果。
    nonisolated struct Merged: Equatable, Sendable {
        /// 合并后的行。
        var rows: [[String]]
        /// 有内容、但表头和主表不一样、没合进来的工作表名。
        var ignoredSheets: [String]
    }

    /// 一张表的统计。
    private nonisolated struct Candidate {
        var index: Int
        var name: String
        var rows: [[String]]
        var contentRows: Int
        var headerRow: Int?
        var header: [String]
    }

    /// 合并多张表。
    ///
    /// - 非空行不到 2 行的表忽略（不报告）；都不够 2 行时，取非空行最多的那张原样返回。
    /// - 非空行最多的是主表；表头（前 30 行里第一个有 3 个以上不同非空格的行，去掉首尾空白和行尾空格后比较）和主表一样的按工作簿顺序合并，其余的名字进 `ignoredSheets`。
    /// - 只有一张合并时原样返回，不加列；两张及以上时在最前面加一列工作表名（表头行写「工作表」，表头上面的行写空）。
    ///
    /// - Parameter sheets: 按工作簿顺序的可见工作表。
    /// - Returns: 合并后的行和没导的工作表名。
    static func merge(_ sheets: [(name: String, rows: [[String]])]) -> Merged {
        var candidates: [Candidate] = []
        for (index, sheet) in sheets.enumerated() {
            let header = findHeader(in: sheet.rows)
            candidates.append(Candidate(
                index: index,
                name: sheet.name,
                rows: sheet.rows,
                contentRows: sheet.rows.filter { hasContent($0) }.count,
                headerRow: header?.row,
                header: header?.cells ?? []
            ))
        }

        let qualified = candidates.filter { $0.contentRows >= 2 }
        guard let base = largest(qualified) else {
            // 没有够格的表：有一张有内容就原样给它（只有一行的表也读）
            guard let only = largest(candidates), only.contentRows > 0 else {
                return Merged(rows: [], ignoredSheets: [])
            }
            return Merged(rows: only.rows, ignoredSheets: [])
        }

        var merging: [Candidate] = []
        var ignored: [String] = []
        for candidate in qualified {
            if candidate.index == base.index {
                merging.append(candidate)
            } else if base.headerRow != nil, candidate.headerRow != nil, candidate.header == base.header {
                merging.append(candidate)
            } else {
                ignored.append(candidate.name)
            }
        }

        guard merging.count > 1 else {
            return Merged(rows: base.rows, ignoredSheets: ignored)
        }

        var rows: [[String]] = []
        for (position, sheet) in merging.enumerated() {
            guard let headerRow = sheet.headerRow else { continue }
            if position == 0 {
                for (index, row) in sheet.rows.enumerated() where hasContent(row) {
                    if index < headerRow {
                        rows.append([""] + row)
                    } else if index == headerRow {
                        rows.append([sheetColumnTitle] + row)
                    } else {
                        rows.append([sheet.name] + row)
                    }
                }
            } else {
                for row in sheet.rows.dropFirst(headerRow + 1) where hasContent(row) {
                    rows.append([sheet.name] + row)
                }
            }
        }
        return Merged(rows: rows, ignoredSheets: ignored)
    }

    /// 非空行最多的那张；一样多取靠前的。
    private static func largest(_ candidates: [Candidate]) -> Candidate? {
        var best: Candidate?
        for candidate in candidates {
            if let current = best {
                if candidate.contentRows > current.contentRows { best = candidate }
            } else {
                best = candidate
            }
        }
        return best
    }

    /// 一行有没有内容（有一格去掉空白后不空）。
    private static func hasContent(_ row: [String]) -> Bool {
        row.contains { !BillImportCellText.trimmed($0).isEmpty }
    }

    /// 前 30 行里第一个像表头的行：行号和整理后的格（去首尾空白，去掉行尾的空格）。
    private static func findHeader(in rows: [[String]]) -> (row: Int, cells: [String])? {
        for (index, row) in rows.prefix(headerSearchRows).enumerated() {
            var cells = row.map { BillImportCellText.trimmed($0) }
            while let last = cells.last, last.isEmpty {
                cells.removeLast()
            }
            let distinct = Set(cells.filter { !$0.isEmpty })
            if distinct.count >= headerMinCells {
                return (index, cells)
            }
        }
        return nil
    }
}

// MARK: - 合并单元格

/// 一个合并区域，行列都是 0 起、含两端。
nonisolated struct BillImportMergeRange: Equatable, Sendable {
    var firstRow: Int
    var lastRow: Int
    var firstColumn: Int
    var lastColumn: Int
}

/// 合并单元格：把左上角的值抄到区域里每一格。xlsx、xls、SpreadsheetML 共用。
///
/// 按行号存的稀疏表：`[行号: 这一行的格]`，空行不占位置。
nonisolated enum BillImportMergedCells {
    /// 所有合并区域加起来最多覆盖多少格，超过的区域不处理（有的表把整列合并）。
    static let maxCoveredCells = 100_000

    /// 文件里写的行号、列号、合并跨度等整数的上限（1 起算）：超过的当作乱写的，防止后面加减时整数溢出崩溃。
    static let maxIndexValue = 10_000_000

    /// 往稀疏表里放一格（不够长的行补 ""）；清理后是空的不放。
    static func setCell(_ grid: inout [Int: [String]], row: Int, column: Int, text: String) {
        guard row >= 0, column >= 0, column < BillImportXLSXReader.maxColumns else { return }
        let cleaned = BillImportCellText.clean(text)
        guard !cleaned.isEmpty else { return }
        let missing = column + 1 - grid[row, default: []].count
        if missing > 0 {
            grid[row, default: []].append(contentsOf: repeatElement("", count: missing))
        }
        grid[row, default: []][column] = cleaned
    }

    /// 把每个区域左上角的值抄到区域里还空着的格。
    ///
    /// - Parameters:
    ///   - grid: 稀疏表。
    ///   - ranges: 合并区域。左上角没有值、区域不合理或超出 `maxCoveredCells` 的跳过。
    static func fill(_ grid: inout [Int: [String]], ranges: [BillImportMergeRange]) {
        var budget = maxCoveredCells
        let columnLimit = BillImportXLSXReader.maxColumns - 1
        for range in ranges {
            guard range.firstRow >= 0, range.firstColumn >= 0,
                  range.lastRow >= range.firstRow, range.lastColumn >= range.firstColumn,
                  range.firstColumn <= columnLimit
            else { continue }
            let lastColumn = min(range.lastColumn, columnLimit)
            let rowCount = range.lastRow - range.firstRow + 1
            // 先比行数再相乘，免得很大的行数相乘溢出
            guard rowCount <= budget else { continue }
            let covered = rowCount * (lastColumn - range.firstColumn + 1)
            guard covered > 1, covered <= budget else { continue }
            budget -= covered

            guard let top = grid[range.firstRow], top.indices.contains(range.firstColumn) else { continue }
            let value = top[range.firstColumn]
            guard !value.isEmpty else { continue }

            for row in range.firstRow...range.lastRow {
                let missing = lastColumn + 1 - grid[row, default: []].count
                if missing > 0 {
                    grid[row, default: []].append(contentsOf: repeatElement("", count: missing))
                }
                for column in range.firstColumn...lastColumn where grid[row, default: []][column].isEmpty {
                    grid[row, default: []][column] = value
                }
            }
        }
    }

    /// 稀疏表按行号排好，去掉行尾的空格，整行空的丢掉。
    static func compact(_ grid: [Int: [String]]) -> [[String]] {
        var rows: [[String]] = []
        rows.reserveCapacity(grid.count)
        for key in grid.keys.sorted() {
            guard var cells = grid[key] else { continue }
            while let last = cells.last, last.isEmpty {
                cells.removeLast()
            }
            if !cells.isEmpty {
                rows.append(cells)
            }
        }
        return rows
    }

    /// `C5` 这种引用换成（行号, 列号），都 0 起；`$` 忽略。
    static func position(fromReference reference: String) -> (row: Int, column: Int)? {
        var column = 0
        var row = 0
        var hasLetter = false
        var hasDigit = false
        for byte in reference.utf8 {
            if byte == 0x24 { continue }
            if (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) {
                guard !hasDigit else { return nil }
                let letter = byte >= 97 ? Int(byte) - 96 : Int(byte) - 64
                column = column * 26 + letter
                hasLetter = true
                if column > 20_000 { return nil }
            } else if byte >= 48, byte <= 57 {
                hasDigit = true
                row = row * 10 + Int(byte) - 48
                if row > maxIndexValue { return nil }
            } else {
                return nil
            }
        }
        guard hasLetter, hasDigit, row >= 1 else { return nil }
        return (row - 1, column - 1)
    }

    /// `A3:A5` 或 `A3` 这种区域引用。
    static func range(fromReference reference: String) -> BillImportMergeRange? {
        let parts = reference.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2,
              let start = position(fromReference: String(parts[0]))
        else { return nil }
        var end = start
        if parts.count == 2 {
            guard let parsed = position(fromReference: String(parts[1])) else { return nil }
            end = parsed
        }
        return BillImportMergeRange(
            firstRow: min(start.row, end.row),
            lastRow: max(start.row, end.row),
            firstColumn: min(start.column, end.column),
            lastColumn: max(start.column, end.column)
        )
    }
}
