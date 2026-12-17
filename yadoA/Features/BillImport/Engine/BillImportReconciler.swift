import Foundation

/// 和账本里已有的收支对一遍：同一份文件导两次时认出已记过的，现场记账开始以后的默认不导入。
nonisolated enum BillImportReconciler {
    /// 查重的键：业务日、收支、金额、整理后的备注。
    nonisolated struct MatchKey: Hashable, Sendable {
        var day: Int
        var kind: BillImportKind
        var amount: Decimal
        /// `BillImportNormalize.noteKey` 整理后的备注。
        var note: String

        static func == (lhs: MatchKey, rhs: MatchKey) -> Bool {
            lhs.day == rhs.day && lhs.kind == rhs.kind && lhs.amount == rhs.amount && lhs.note == rhs.note
        }

        /// 金额不进哈希：`Decimal` 的 12.5 和 12.50 相等，但内部写法不同，哈希不一定一样；
        /// 同一天、同方向、同备注的账本来就少，比较时再按金额区分。
        func hash(into hasher: inout Hasher) {
            hasher.combine(day)
            hasher.combine(kind)
            hasher.combine(note)
        }
    }

    /// 和账本对一遍。
    ///
    /// 先查重：按（业务日、收/支、金额、整理后的备注）做多重集合匹配，账本里同样的两笔只能抵掉文件里两笔；文件内部的行互相不去重。
    /// 再看开始记账日：没查出重复、业务日在开始记账日当天或之后的，归到 `afterStart`。
    ///
    /// - Parameters:
    ///   - conversion: 转换结果。
    ///   - existing: 账本里已有的收支。
    ///   - calendar: 判断保存时间是哪一天用的日历（取它的时区）。
    /// - Returns: 可以导入的、已记过的、开始记账日之后的。
    static func reconcile(
        _ conversion: BillImportConversion,
        existing: [BillImportExistingEntry],
        calendar: Calendar
    ) -> BillImportReconciliation {
        let firstLiveDay = Self.startDay(of: existing, calendar: calendar)

        var remaining: [MatchKey: Int] = [:]
        remaining.reserveCapacity(existing.count)
        for entry in existing {
            remaining[Self.key(day: entry.day, kind: entry.kind, amount: entry.amount, note: entry.note), default: 0] += 1
        }

        var result = BillImportReconciliation(importable: [], duplicates: [], afterStart: [], startDay: firstLiveDay)
        result.importable.reserveCapacity(conversion.candidates.count)
        for candidate in conversion.candidates {
            let matchKey = Self.key(day: candidate.day, kind: candidate.kind, amount: candidate.amount, note: candidate.note)
            if let count = remaining[matchKey], count > 0 {
                remaining[matchKey] = count - 1
                result.duplicates.append(candidate)
            } else if let firstLiveDay, candidate.day >= firstLiveDay {
                result.afterStart.append(candidate)
            } else {
                result.importable.append(candidate)
            }
        }
        return result
    }

    /// 开始记账日：现场记的账里最早的业务日；没有现场记的账为 nil。
    ///
    /// 「现场记的」= 保存时间在 `calendar` 时区下的本地日期减去业务日不超过 `BillImportLimits.liveEntryMaxLagDays` 天
    /// （保存在业务日之前的也算，例如提前记的账）。
    static func startDay(of existing: [BillImportExistingEntry], calendar: Calendar) -> Int? {
        var earliest: Int?
        for entry in existing {
            guard TransactionDay.isValid(entry.day), isLiveEntry(entry, timeZone: calendar.timeZone) else { continue }
            if earliest.map({ entry.day < $0 }) ?? true {
                earliest = entry.day
            }
        }
        return earliest
    }

    /// 这笔是不是在芽豆里现场记的。
    static func isLiveEntry(_ entry: BillImportExistingEntry, timeZone: TimeZone) -> Bool {
        guard let saved = BillImportDateMath.unix(entry.savedAt.timeIntervalSince1970, timeZone: timeZone) else {
            return false
        }
        let savedDayNumber = BillImportDateMath.days(year: saved.year, month: saved.month, day: saved.day)
        let businessDayNumber = BillImportDateMath.days(
            year: entry.day / 10_000,
            month: entry.day / 100 % 100,
            day: entry.day % 100
        )
        return savedDayNumber - businessDayNumber <= BillImportLimits.liveEntryMaxLagDays
    }

    /// 组一个查重键。
    static func key(day: Int, kind: BillImportKind, amount: Decimal, note: String) -> MatchKey {
        MatchKey(day: day, kind: kind, amount: amount < 0 ? -amount : amount, note: BillImportNormalize.noteKey(note))
    }
}
