import Foundation

/// 导入时的日期换算：公历和「1970-01-01 起的天数」互转、Excel 序列号、Unix 时间戳。
///
/// 全部手写整数运算，不建 `Calendar`、`DateFormatter`，10 万行时也快。
nonisolated enum BillImportDateMath {
    /// 一个本地日期时间（没有时区），秒数是当天第几秒。
    nonisolated struct LocalDateTime: Equatable, Sendable {
        var year: Int
        var month: Int
        var day: Int
        /// 当天第几秒（0..<86400）。
        var secondOfDay: Int

        /// 业务日 `YYYYMMDD`。
        var businessDay: Int { year * 10_000 + month * 100 + day }

        /// 当天第几分钟。
        var minuteOfDay: Int { secondOfDay / 60 }

        /// `yyyy-MM-dd HH:mm:ss`。
        var dateTimeText: String { "\(dateText) \(timeText)" }

        /// `yyyy-MM-dd`。
        var dateText: String {
            "\(pad(year, 4))-\(pad(month, 2))-\(pad(day, 2))"
        }

        /// `HH:mm:ss`。
        var timeText: String {
            "\(pad(secondOfDay / 3600, 2)):\(pad(secondOfDay / 60 % 60, 2)):\(pad(secondOfDay % 60, 2))"
        }

        private func pad(_ value: Int, _ width: Int) -> String {
            let text = String(value)
            return text.count >= width ? text : String(repeating: "0", count: width - text.count) + text
        }
    }

    /// 1970-01-01 起的天数换成公历年月日（Howard Hinnant 的 civil_from_days）。
    static func civil(fromDays days: Int) -> (year: Int, month: Int, day: Int) {
        let shifted = days + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthPart = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * monthPart + 2) / 5 + 1
        let month = monthPart < 10 ? monthPart + 3 : monthPart - 9
        let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        return (year, month, day)
    }

    /// 公历年月日换成 1970-01-01 起的天数（days_from_civil）。
    static func days(year: Int, month: Int, day: Int) -> Int {
        let adjustedYear = month <= 2 ? year - 1 : year
        let era = (adjustedYear >= 0 ? adjustedYear : adjustedYear - 399) / 400
        let yearOfEra = adjustedYear - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// Excel 序列号换成本地日期时间（序列号本身就是墙上时间，不涉及时区）。
    ///
    /// 1900 体系沿用 Excel 的错：把 1900 年当闰年，序列号 60 是不存在的 1900-02-29，这里当成 2 月 28 日；
    /// 60 以前的日子比 61 以后的少算一天。1904 体系从 1904-01-01 算 0。
    ///
    /// - Parameters:
    ///   - serial: 序列号，小数部分是一天里的时刻。
    ///   - date1904: 是否 1904 体系（Mac 老版 Excel）。
    /// - Returns: 序列号不是有限数或超出合理范围时为 nil。
    static func excelSerial(_ serial: Double, date1904: Bool = false) -> LocalDateTime? {
        guard serial.isFinite, serial >= 0, serial < 2_958_466 else { return nil }
        var whole = Int(serial.rounded(.down))
        var seconds = Int(((serial - Double(whole)) * 86_400).rounded())
        if seconds >= 86_400 {
            whole += 1
            seconds -= 86_400
        }
        let dayNumber: Int
        if date1904 {
            dayNumber = whole - 24_107
        } else if whole >= 61 {
            dayNumber = whole - 25_569
        } else if whole == 60 {
            dayNumber = 59 - 25_568
        } else {
            dayNumber = whole - 25_568
        }
        let parts = civil(fromDays: dayNumber)
        return LocalDateTime(year: parts.year, month: parts.month, day: parts.day, secondOfDay: seconds)
    }

    /// Unix 时间戳（秒）换成指定时区的本地日期时间。
    ///
    /// - Parameters:
    ///   - seconds: 1970-01-01 UTC 起的秒数。
    ///   - timeZone: 换算业务日用的时区。
    static func unix(_ seconds: Double, timeZone: TimeZone) -> LocalDateTime? {
        guard seconds.isFinite, abs(seconds) < 253_402_300_800 else { return nil }
        let offset = timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: seconds))
        let local = Int(seconds.rounded(.down)) + offset
        let dayNumber = local >= 0 ? local / 86_400 : (local - 86_399) / 86_400
        let secondOfDay = local - dayNumber * 86_400
        let parts = civil(fromDays: dayNumber)
        return LocalDateTime(year: parts.year, month: parts.month, day: parts.day, secondOfDay: secondOfDay)
    }
}
