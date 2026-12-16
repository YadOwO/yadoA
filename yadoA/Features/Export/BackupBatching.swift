import Foundation

/// 备份导出、恢复、撤销快照和清除里逐条处理大量记录时的分块规则。
///
/// 每块套一层 `autoreleasepool`，块内产生的临时对象随块释放，
/// 几万条流水时内存峰值不会随记录数一路涨上去。
nonisolated enum BackupBatching {
    /// 每块处理的记录数。
    static let chunkSize = 500

    /// 把数组按块交给 `body` 处理，每块包在独立的 `autoreleasepool` 里。
    ///
    /// - Parameters:
    ///   - items: 要逐条处理的记录。
    ///   - body: 处理一块记录的动作；抛错时立即停止，后面的块不再处理。
    /// - Throws: `body` 抛出的错误原样抛出。
    static func forEachChunk<Element>(
        of items: [Element],
        _ body: (ArraySlice<Element>) throws -> Void
    ) rethrows {
        var start = items.startIndex
        while start < items.endIndex {
            let end = min(start + chunkSize, items.endIndex)
            try autoreleasepool {
                try body(items[start..<end])
            }
            start = end
        }
    }

    /// 逐条转换数组，每块包在独立的 `autoreleasepool` 里；结果顺序与输入一致。
    ///
    /// - Parameters:
    ///   - items: 要转换的记录。
    ///   - transform: 单条记录的转换。
    /// - Returns: 转换后的数组。
    /// - Throws: `transform` 抛出的错误原样抛出。
    static func map<Element, Result>(
        _ items: [Element],
        _ transform: (Element) throws -> Result
    ) rethrows -> [Result] {
        var results: [Result] = []
        results.reserveCapacity(items.count)
        try forEachChunk(of: items) { chunk in
            for item in chunk {
                results.append(try transform(item))
            }
        }
        return results
    }
}
