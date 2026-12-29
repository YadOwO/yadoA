import Foundation

/// 有活动的月份：这个月记满几天账，罐子就贴上封条，成为特别版。
///
/// 只看账本里这个月有几天记过账，不另外存「拿到了没有」：以后补记也算，删到不够天数会变回普通罐子，换手机、恢复备份后也还在。
struct BeanJarEdition: Equatable {
    /// 新年第一罐：2027 年 1 月记满 10 天。
    static let newYear = BeanJarEdition(
        month: HomeMonth(year: 2027, month: 1)!,
        requiredDays: 10,
        gift: BeanJarGift(month: "2027-01", lastDay: 20_270_228)
    )

    /// 全部活动月份。
    static let all = [newYear]

    /// 哪个月。
    let month: HomeMonth

    /// 要记满几天。
    let requiredDays: Int

    /// 封好送的点数。
    let gift: BeanJarGift

    /// 某个月的活动；没有活动时为 `nil`。
    ///
    /// - Parameter month: 自然年月。
    static func edition(for month: HomeMonth) -> BeanJarEdition? {
        #if DEBUG
        if let edition = BeanJarEditionDebug.edition, edition.month == month { return edition }
        #endif
        return all.first { $0.month == month }
    }

    /// 今天能领点数的活动：从活动月份开始，到能领的最后一天；没有时为 `nil`。
    ///
    /// - Parameter today: 今天的 `YYYYMMDD`。
    static func withGift(on today: Int) -> BeanJarEdition? {
        var editions = all
        #if DEBUG
        if let edition = BeanJarEditionDebug.edition { editions.insert(edition, at: 0) }
        #endif
        return editions.first { today / 100 >= $0.month.value && today <= $0.gift.lastDay }
    }

    /// 某个月已经封好的特别版；没有活动或没记满时为 `nil`。
    ///
    /// - Parameters:
    ///   - month: 自然年月。
    ///   - recordedDays: 这个月有几天记过账。
    static func sealed(month: HomeMonth, recordedDays: Int) -> BeanJarEdition? {
        edition(for: month).flatMap { $0.daysLeft(recordedDays: recordedDays) == 0 ? $0 : nil }
    }

    /// 到今天为止有没有可能记满：活动月份的日子还没过够天数时，月初不用多读这个月的流水。
    ///
    /// - Parameter today: 今天的 `YYYYMMDD`。
    func canBeSealed(on today: Int) -> Bool {
        today / 100 > month.value || (today / 100 == month.value && today % 100 >= requiredDays)
    }

    /// 还差几天；已经记满时为 0。
    ///
    /// - Parameter recordedDays: 这个月有几天记过账。
    func daysLeft(recordedDays: Int) -> Int {
        max(0, requiredDays - recordedDays)
    }
}

/// 封好活动月份的罐子送的一份 AI 点数。送几点、领过没有以服务端为准（`AIPointsStore.refreshJarGift`），
/// 这里只写查哪一份，和没登录时提醒到哪天。
struct BeanJarGift: Equatable {
    /// 服务端认的活动月份，`YYYY-MM`，和 yado_ai `BILLING_CONFIG.jarGifts` 对应。
    let month: String

    /// 能领的最后一天 `YYYYMMDD`；过了以后不再请没登录的人去登录领取。
    let lastDay: Int

    /// 今天还在不在能领的日子里。
    ///
    /// - Parameters:
    ///   - now: 现在。
    ///   - calendar: 提供时区的日历。
    func isAvailable(now: Date = .now, calendar: Calendar = .current) -> Bool {
        TransactionDay.encode(now, calendar: TransactionDay.gregorianCalendar(basedOn: calendar)) <= lastDay
    }
}

#if DEBUG
/// 「开发」页测封罐用的开关，只在开发包里有。
enum BeanJarEditionDebug {
    /// 「把这个月当作新年第一罐」的存储键。
    static let storageKey = "developer.beanJar.treatsCurrentMonthAsNewYear"

    /// 打开时，这个月记过一天账就封罐，领的还是新年第一罐那份点数；没打开时为 `nil`。
    static var edition: BeanJarEdition? {
        guard UserDefaults.standard.bool(forKey: storageKey) else { return nil }
        return BeanJarEdition(
            month: HomeMonth.containing(.now, calendar: .current),
            requiredDays: 1,
            gift: BeanJarEdition.newYear.gift
        )
    }

    /// 忘掉播过的封罐动画和看过的罐子，可以从头再走一遍。
    static func reset() {
        UserDefaults.standard.removeObject(forKey: BeanJarCeremonyStore.key)
        UserDefaults.standard.removeObject(forKey: BeanShelfHomeHint.seenKey)
    }
}
#endif

/// 豆架上的一罐：一个自然月，记过账的一天一颗豆。按年月当名字。
struct BeanShelfJar: Identifiable, Equatable {
    /// 哪个月。
    let month: HomeMonth

    /// 这个月记过账的日子，从早到晚；收入和支出都算。
    let days: [BeanJarDay]

    /// 是不是这个月；这个月还没过完，盖子开着。
    let isCurrent: Bool

    /// 稳定标识 `YYYYMM`。
    var id: Int { month.value }

    /// 这个月有几天记过账，也就是几颗豆。
    var recordedDays: Int { days.count }

    /// 这个月的收支。
    var totals: BillTotals {
        days.reduce(into: BillTotals()) { $0.add($1.totals) }
    }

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
    ///
    /// - Parameter measure: 大小看什么。
    func pile(by measure: BeanMeasure) -> BeanJarPileRequest {
        BeanJarPileRequest(month: month, days: days, measure: measure)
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
        var totalsByDay: [Int: BillTotals] = [:]
        for transaction in transactions {
            let day = transaction.transactionDay
            guard scope.contains(day: day), dayCache.date(for: day) != nil,
                  let bookkeeping = try? transaction.validatedPayload().bookkeepingAmount
            else { continue }
            totalsByDay[day, default: BillTotals()]
                .add(BillTotals(entryType: bookkeeping.entryType, amount: bookkeeping.amount))
        }
        self.init(month: month, days: BeanJarDay.sorted(totalsByDay), isCurrent: isCurrent)
    }

    /// 上不上架：记过账的月份各一罐，这个月空着也在。
    var belongsOnShelf: Bool {
        isCurrent || !days.isEmpty
    }
}

/// 豆架上的一年。
struct BeanShelfYear: Identifiable, Equatable {
    /// 自然年。
    let year: Int

    /// 这一年的罐子，从新到旧。
    let jars: [BeanShelfJar]

    var id: Int { year }

    /// 这一年架上各罐合起来的收支。
    var totals: BillTotals {
        jars.reduce(into: BillTotals()) { $0.add($1.totals) }
    }
}

/// 豆架的纯展示投影：记过账的月份各一罐，加上这个月的一罐（空着也在）；之后的月份不上架。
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
        jars.filter { !$0.days.isEmpty }.count
    }
}
