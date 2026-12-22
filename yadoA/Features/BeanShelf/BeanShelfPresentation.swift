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

extension BeanShelfJar {
    /// 用一个月的流水装好一罐，排除无效日期和损坏载荷，口径和账单页、月度报告一致。
    ///
    /// - Parameters:
    ///   - month: 哪个月。
    ///   - transactions: 这个月的收支，次序不限；不在这个月里的会跳过。
    ///   - isCurrent: 是不是这个月。
    ///   - dayCache: 校验业务日用的缓存。
    init(
        month: HomeMonth,
        transactions: [AccountTransaction],
        isCurrent: Bool,
        dayCache: inout TransactionDay.DateCache
    ) {
        let scope = BillReportScope.month(month)
        var expenses: [(day: Int, amount: Decimal, id: UUID)] = []
        var days: Set<Int> = []
        for transaction in transactions {
            let day = transaction.transactionDay
            guard scope.contains(day: day), dayCache.date(for: day) != nil,
                  let bookkeeping = try? transaction.validatedPayload().bookkeepingAmount
            else { continue }
            days.insert(day)
            if bookkeeping.entryType == .expense {
                expenses.append((day, bookkeeping.amount, transaction.id))
            }
        }
        expenses.sort { $0.day == $1.day ? $0.id.uuidString < $1.id.uuidString : $0.day < $1.day }
        // 和月度报告「最大的几笔」同一个挑法：金额相同取日期晚的，再按标识
        let largest = expenses.max {
            if $0.amount != $1.amount { return $0.amount < $1.amount }
            if $0.day != $1.day { return $0.day < $1.day }
            return $0.id.uuidString > $1.id.uuidString
        }
        self.init(
            month: month,
            beans: expenses.map { BillShareBean(id: $0.id, amount: $0.amount.doubleValue) },
            largestID: largest?.id,
            recordedDays: days.count,
            isCurrent: isCurrent
        )
    }

    /// 上不上架：有支出的月份各一罐，这个月空着也在。
    var belongsOnShelf: Bool {
        isCurrent || !beans.isEmpty
    }
}

/// 豆架上的一年。
struct BeanShelfYear: Identifiable, Equatable {
    /// 自然年。
    let year: Int

    /// 这一年的罐子，从新到旧。
    let jars: [BeanShelfJar]

    var id: Int { year }

    /// 这一年一共几颗豆。
    var beanCount: Int {
        jars.reduce(0) { $0 + $1.beans.count }
    }
}

/// 豆架的纯展示投影：有支出的月份各一罐，加上这个月的一罐（空着也在）；之后的月份不上架。
///
/// 罐子都按账本现算，不另外存：改旧账、补记、导入之后，那个月的罐子跟着变。界面上用 `BeanShelfStore` 读好的一份。
struct BeanShelfPresentation: Equatable {
    /// 全部罐子，从新到旧；第一只总是这个月的。
    let jars: [BeanShelfJar]

    /// - Parameter jars: 已经装好的罐子，从新到旧，第一只是这个月的。
    init(jars: [BeanShelfJar]) {
        self.jars = jars
    }

    /// 由流水直接建立，测试用；界面上走 `BeanShelfStore`，不一次读完整本账。
    ///
    /// - Parameters:
    ///   - transactions: 全部收支。
    ///   - now: 判断哪个月是「这个月」。
    ///   - calendar: 提供时区的日历。
    init(transactions: [AccountTransaction], now: Date = .now, calendar: Calendar = .current) {
        let currentMonth = HomeMonth.containing(now, calendar: calendar)
        let transactionsByMonth = Dictionary(grouping: transactions) { $0.transactionDay / 100 }
        let months = Set(transactionsByMonth.keys.compactMap { HomeMonth(value: $0) })
            .filter { $0 <= currentMonth }
            .union([currentMonth])
        var dayCache = TransactionDay.DateCache(calendar: TransactionDay.gregorianCalendar(basedOn: calendar))
        var jars: [BeanShelfJar] = []
        for month in months.sorted(by: >) {
            let jar = BeanShelfJar(
                month: month,
                transactions: transactionsByMonth[month.value] ?? [],
                isCurrent: month == currentMonth,
                dayCache: &dayCache
            )
            if jar.belongsOnShelf { jars.append(jar) }
        }
        self.init(jars: jars)
    }

    /// 按年分好，年和月都从新到旧：最新的一罐在左上角。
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
