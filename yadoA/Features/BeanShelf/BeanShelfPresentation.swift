import Foundation

/// 有活动的月份：这个月记满几天账，罐子就贴上封条，成为特别版。
///
/// 只看账本里这个月有几天记过账，不另外存「拿到了没有」：以后补记也算，删到不够天数会变回普通罐子，换手机、恢复备份后也还在。
struct BeanJarEdition: Equatable {
    /// 新年第一罐：2027 年 1 月记满 10 天。
    static let newYear = BeanJarEdition(month: HomeMonth(year: 2027, month: 1)!, requiredDays: 10)

    /// 全部活动月份。
    static let all = [newYear]

    /// 哪个月。
    let month: HomeMonth

    /// 要记满几天。
    let requiredDays: Int

    /// 某个月的活动；没有活动时为 `nil`。
    ///
    /// - Parameter month: 自然年月。
    static func edition(for month: HomeMonth) -> BeanJarEdition? {
        all.first { $0.month == month }
    }

    /// 某个月已经封好的特别版；没有活动或没记满时为 `nil`。
    ///
    /// - Parameters:
    ///   - month: 自然年月。
    ///   - recordedDays: 这个月有几天记过账。
    static func sealed(month: HomeMonth, recordedDays: Int) -> BeanJarEdition? {
        edition(for: month).flatMap { $0.daysLeft(recordedDays: recordedDays) == 0 ? $0 : nil }
    }

    /// 还差几天；已经记满时为 0。
    ///
    /// - Parameter recordedDays: 这个月有几天记过账。
    func daysLeft(recordedDays: Int) -> Int {
        max(0, requiredDays - recordedDays)
    }
}

/// 豆架上的一罐：一个自然月的全部支出，一笔一颗豆。按年月当名字。
struct BeanShelfJar: Identifiable, Equatable {
    /// 哪个月。
    let month: HomeMonth

    /// 这个月的每一笔支出，次序和月度报告一样。
    let beans: [BillShareBean]

    /// 金额最大的一笔；没有支出时为 `nil`。
    let largestID: UUID?

    /// 这个月有几天记过账，收入和支出都算。
    let recordedDays: Int

    /// 是不是这个月；这个月还没过完，盖子开着。
    let isCurrent: Bool

    /// 稳定标识 `YYYYMM`。
    var id: Int { month.value }

    /// 这个月的活动；没有时为 `nil`。
    var edition: BeanJarEdition? {
        BeanJarEdition.edition(for: month)
    }

    /// 是不是已经贴上封条的特别版。
    var isSealed: Bool {
        BeanJarEdition.sealed(month: month, recordedDays: recordedDays) != nil
    }

    /// 活动进行中、还没记满时还差几天；其余为 `nil`。月份过完了没记满就是普通罐子，不再催。
    var daysLeftToSeal: Int? {
        guard isCurrent, !isSealed else { return nil }
        return edition?.daysLeft(recordedDays: recordedDays)
    }

    /// 盖子现在的样子。
    var closure: BeanJarClosure {
        if isSealed { return .sealed }
        return isCurrent ? .open : .closed
    }

    /// 摆豆子要的数据。
    var pile: BeanJarPileRequest {
        BeanJarPileRequest(beans: beans, largestID: largestID, seed: UInt64(month.value))
    }
}

/// 豆架上的一年。
struct BeanShelfYear: Identifiable, Equatable {
    /// 自然年。
    let year: Int

    /// 这一年的罐子，从早到晚。
    let jars: [BeanShelfJar]

    var id: Int { year }

    /// 这一年一共几颗豆。
    var beanCount: Int {
        jars.reduce(0) { $0 + $1.beans.count }
    }
}

/// 豆架的纯展示投影：有支出的月份各一罐，加上这个月的一罐（空着也在）；之后的月份不上架。
///
/// 每次都按账本现算，不存任何东西：改旧账、补记、导入之后，那个月的罐子跟着变。
struct BeanShelfPresentation {
    /// 全部罐子，从早到晚；最后一只总是这个月的。
    let jars: [BeanShelfJar]

    /// 一个月里累积的东西。
    private struct Month {
        /// 每笔支出：业务日和豆子。
        var expenses: [(day: Int, amount: Decimal, id: UUID)] = []
        /// 记过账的业务日。
        var days: Set<Int> = []
    }

    /// 单次遍历按月归好，排除无效日期和损坏载荷，口径和账单页、月度报告一致。
    ///
    /// - Parameters:
    ///   - transactions: 全部收支。
    ///   - now: 判断哪个月是「这个月」。
    ///   - calendar: 提供时区的日历。
    ///   - locale: 语言环境。
    init(
        transactions: [AccountTransaction],
        now: Date = .now,
        calendar sourceCalendar: Calendar = .current,
        locale: Locale = .current
    ) {
        let calendar = TransactionDay.gregorianCalendar(basedOn: sourceCalendar, locale: locale)
        let currentMonth = HomeMonth.containing(now, calendar: calendar)
        var dayCache = TransactionDay.DateCache(calendar: calendar)
        var months: [HomeMonth: Month] = [currentMonth: Month()]
        for transaction in transactions {
            let day = transaction.transactionDay
            guard dayCache.date(for: day) != nil,
                  let month = HomeMonth(value: day / 100), month <= currentMonth,
                  let bookkeeping = try? transaction.validatedPayload().bookkeepingAmount
            else { continue }
            months[month, default: Month()].days.insert(day)
            if bookkeeping.entryType == .expense {
                months[month, default: Month()].expenses.append((day, bookkeeping.amount, transaction.id))
            }
        }

        jars = months
            .filter { $0.key == currentMonth || !$0.value.expenses.isEmpty }
            .sorted { $0.key < $1.key }
            .map { month, content in
                let expenses = content.expenses.sorted {
                    $0.day == $1.day ? $0.id.uuidString < $1.id.uuidString : $0.day < $1.day
                }
                // 和月度报告「最大的几笔」同一个挑法：金额相同取日期晚的，再按标识
                let largest = expenses.max {
                    if $0.amount != $1.amount { return $0.amount < $1.amount }
                    if $0.day != $1.day { return $0.day < $1.day }
                    return $0.id.uuidString > $1.id.uuidString
                }
                return BeanShelfJar(
                    month: month,
                    beans: expenses.map { BillShareBean(id: $0.id, amount: $0.amount.doubleValue) },
                    largestID: largest?.id,
                    recordedDays: content.days.count,
                    isCurrent: month == currentMonth
                )
            }
    }

    /// 按年分好，新的一年在最上面。
    var years: [BeanShelfYear] {
        Dictionary(grouping: jars, by: \.month.year)
            .map { BeanShelfYear(year: $0.key, jars: $0.value) }
            .sorted { $0.year > $1.year }
    }

    /// 装了豆子的罐子有几只；这个月还空着时不算。
    var filledCount: Int {
        jars.filter { !$0.beans.isEmpty }.count
    }
}
