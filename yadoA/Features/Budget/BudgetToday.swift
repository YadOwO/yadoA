import Foundation

// 本文件同时编进主 App 和小组件扩展（yadoAWidgets），只能依赖 Foundation，不能引用 App 里的其他类型。

/// 总预算落到今天是多少：首页、预算页和预算小组件都用这一份算，三处的数字一定一样。
///
/// 今天的额度在零点就定下来：昨天为止剩下的钱平分到月底，今天这份就是额度。今天花多少就从里面减多少，
/// 没花完或花多了的，明天按剩下的钱重新平分。
nonisolated struct BudgetToday: Equatable, Sendable {
    /// 每月总预算，大于零。
    let budget: Decimal

    /// 这个月已经记的支出；提前记在后面几天的也算。
    let spent: Decimal

    /// 其中记在今天的。提前记在后面几天的不算今天花的，只让每天的额度变少。
    let todaySpent: Decimal

    /// 今天是几号。
    let today: Int

    /// 这个月一共几天。
    let dayCount: Int

    /// 今天该怎么说。
    nonisolated enum State: Equatable, Sendable {
        /// 今天还能花这么多。
        case left(Decimal)

        /// 今天多花了这么多，这个月的预算还没花完。
        case overToday(Decimal)

        /// 这个月花超了这么多。
        case overMonth(Decimal)
    }

    /// 这个月还剩多少；花超了是负数。
    var remaining: Decimal { budget - spent }

    /// 到月底还有几天，今天也算。
    var daysLeft: Int { max(dayCount - today + 1, 1) }

    /// 花掉的比例；花超了大于 1。只给画线用。
    var spentFraction: Double { Self.fraction(spent, of: budget) }

    /// 今天在这个月里的位置，最后一天是 1。
    var dayFraction: Double { Double(today) / Double(max(dayCount, 1)) }

    /// 今天的额度，零点定下来就不变，记今天的账不会改它。
    ///
    /// 十块以上往下取整，花 20 就正好少 20；月底最后一天不取整，剩多少就能花多少。
    var quota: Decimal {
        let beforeToday = max(remaining + todaySpent, 0)
        return daysLeft == 1 ? beforeToday : Self.roundedDown(beforeToday / Decimal(daysLeft))
    }

    /// 今天的额度还剩几成，0 到 1；锁屏的圆环用。
    var quotaLeftFraction: Double {
        min(max(Self.fraction(quota - todaySpent, of: quota), 0), 1)
    }

    /// 明天起每天约能花多少，不会是负数；今天是最后一天时没有明天，返回 0。
    var dailyFromTomorrow: Decimal {
        daysLeft > 1 ? Self.roundedDown(max(remaining, 0) / Decimal(daysLeft - 1)) : 0
    }

    /// 今天该怎么说：这个月花超了先说这个月，再看今天。
    var state: State {
        if remaining < 0 { return .overMonth(-remaining) }
        let left = quota - todaySpent
        return left < 0 ? .overToday(-left) : .left(left)
    }

    /// 某一天所在的月份一共几天。
    ///
    /// - Parameter day: `YYYYMMDD`。
    static func dayCount(ofMonthContaining day: Int) -> Int {
        let calendar = Calendar(identifier: .gregorian)
        let components = DateComponents(year: day / 10_000, month: day / 100 % 100, day: 1)
        return calendar.date(from: components).flatMap { calendar.range(of: .day, in: .month, for: $0)?.count } ?? 30
    }

    /// 金额怎么写：整数不带小数，有零头才写全，今天花了几块几毛都看得出来。
    ///
    /// - Parameters:
    ///   - amount: 金额，不带正负号。
    ///   - locale: 语言环境。
    ///   - currencyCode: 账本币种。
    static func money(_ amount: Decimal, locale: Locale, currencyCode: String) -> String {
        let style = Decimal.FormatStyle.Currency(code: currencyCode, locale: locale)
        return amount.formatted(amount == rounded(amount, scale: 0) ? style.precision(.fractionLength(0)) : style)
    }

    /// 平均到每天的金额：十块以上只留整数，再小的留两位小数，都往下取。
    private static func roundedDown(_ amount: Decimal) -> Decimal {
        rounded(amount, scale: amount >= 10 ? 0 : 2)
    }

    /// 往下取到几位小数；这里的金额都不是负数。
    private static func rounded(_ amount: Decimal, scale: Int) -> Decimal {
        var source = amount
        var result = Decimal()
        NSDecimalRound(&result, &source, scale, .down)
        return result
    }

    /// 金额占多少，只给画线用的浮点数，不参与记账。
    private static func fraction(_ amount: Decimal, of total: Decimal) -> Double {
        total > 0 ? NSDecimalNumber(decimal: amount / total).doubleValue : 0
    }
}
