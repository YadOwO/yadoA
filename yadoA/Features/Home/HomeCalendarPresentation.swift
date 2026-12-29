import Foundation

/// 首页日历里一天的格子。
struct HomeCalendarDayCell: Identifiable, Equatable {
    /// 自然月内的日号（1...31）。
    let day: Int

    /// 对应的 `YYYYMMDD` 业务日。
    let transactionDay: Int

    /// 是否为今天。
    let isToday: Bool

    /// 是否晚于今天；以后的日子也可能提前记了账。
    let isFuture: Bool

    /// 这一天的收入减支出；没有记账时为 `nil`，收支刚好抵掉时是 0。
    let balance: Decimal?

    /// 格子里日号下面的小字；没有记账时为 `nil`。
    let balanceText: String?

    /// 读屏念的完整一句：日期，加上带币种的结余或「没有记账」。
    let accessibilityLabel: String

    /// 使用业务日作为格子标识。
    var id: Int { transactionDay }

    /// 上不上色：只有进账多于支出的日子上色。多数日子只有支出，两边都上色整页会变成一种颜色。
    var tone: AmountTone {
        guard let balance, balance > 0 else { return .neutral }
        return .positive
    }
}

/// 首页日历一个自然月的展示数据，数字全部来自首页同一个月的投影，两处口径一致。
struct HomeCalendarMonthPresentation: Equatable {
    /// 当前展示的自然年月。
    let month: HomeMonth

    /// 当前语言环境下的月份标题。
    let formattedMonth: String

    /// 按每周起始日排好的星期简写。
    let weekdaySymbols: [String]

    /// 1 号前面要空几格（0...6）。
    let leadingBlankCount: Int

    /// 当月每一天的格子，从 1 号到月末。
    let days: [HomeCalendarDayCell]

    /// 由首页的月份投影排出这个月的日历。
    ///
    /// - Parameters:
    ///   - overview: 首页同一个月的收支投影。
    ///   - today: 今天的 `YYYYMMDD` 业务日。
    ///   - currencyCode: 账本币种，决定小数位数和读屏念的金额。
    ///   - locale: 星期、日期和金额使用的语言环境。
    ///   - calendar: 提供每周从星期几开始。
    init(
        overview: HomeOverviewMonthPresentation,
        today: Int,
        currencyCode: String,
        locale: Locale,
        calendar: Calendar
    ) {
        let month = overview.month
        let grid = CheckInCalendarMonth(year: month.year, month: month.month)
        let groups = Dictionary(uniqueKeysWithValues: overview.dayGroups.map { ($0.transactionDay, $0) })

        self.month = month
        formattedMonth = overview.formattedMonth
        weekdaySymbols = CheckInCalendarMonth.weekdaySymbols(firstWeekday: calendar.firstWeekday, locale: locale)
        leadingBlankCount = grid?.leadingBlankCount(firstWeekday: calendar.firstWeekday) ?? 0
        days = (1...(grid?.dayCount ?? 30)).map { day in
            let transactionDay = month.value * 100 + day
            let balance = groups[transactionDay].map { $0.incomeTotal - $0.expenseTotal }
            let spokenDate = grid?.spokenDate(day: day, locale: locale) ?? "\(day)"
            let accessibilityLabel = if let balance {
                String(
                    format: AccountLocalization.string("home.calendar.day.balance", locale: locale),
                    locale: locale,
                    spokenDate,
                    balance.formattedCurrency(locale: locale, currencyCode: currencyCode)
                )
            } else {
                AccountLocalization.formatted("home.calendar.day.no_entries", value: spokenDate, locale: locale)
            }
            return HomeCalendarDayCell(
                day: day,
                transactionDay: transactionDay,
                isToday: transactionDay == today,
                isFuture: transactionDay > today,
                balance: balance,
                balanceText: balance.map { Self.cellText(for: $0, currencyCode: currencyCode, locale: locale) },
                accessibilityLabel: accessibilityLabel
            )
        }
    }

    /// 日历下面列哪一天：点过的那天还在这个月就是它；否则本月是今天，别的月份是最晚记过账的一天，整月没记是 1 号。
    ///
    /// - Parameter pickedDay: 用户点过的 `YYYYMMDD` 业务日；换了月份或还没点过时为 `nil`。
    /// - Returns: 一定落在这个月里的业务日。
    func selectedDay(picked pickedDay: Int?) -> Int {
        if let pickedDay, days.contains(where: { $0.transactionDay == pickedDay }) { return pickedDay }
        let fallback = days.first(where: \.isToday) ?? days.last { $0.balance != nil } ?? days.first
        return fallback?.transactionDay ?? month.value * 100 + 1
    }

    /// 某一天的明细分组；那天没有记账时给一个空分组，日期和星期照样写得出来。
    ///
    /// - Parameters:
    ///   - transactionDay: `YYYYMMDD` 业务日。
    ///   - overview: 首页同一个月的收支投影。
    ///   - locale: 日期和星期使用的语言环境。
    ///   - calendar: 提供时区和公历规则的日历。
    static func dayGroup(
        for transactionDay: Int,
        in overview: HomeOverviewMonthPresentation,
        locale: Locale,
        calendar sourceCalendar: Calendar
    ) -> HomeOverviewDayPresentation {
        if let group = overview.dayGroups.first(where: { $0.transactionDay == transactionDay }) { return group }
        let calendar = TransactionDay.gregorianCalendar(basedOn: sourceCalendar, locale: locale)
        let date = TransactionDay.date(from: transactionDay, calendar: calendar, locale: locale)
        return HomeOverviewDayPresentation(
            transactionDay: transactionDay,
            formattedDate: date.map {
                BookkeepingDateFormatting.shortDate($0, locale: locale, calendar: calendar)
            } ?? "",
            formattedWeekday: date.map {
                BookkeepingDateFormatting.formatter(template: "EEEE", locale: locale, calendar: calendar).string(from: $0)
            } ?? "",
            incomeTotal: 0,
            expenseTotal: 0,
            rows: []
        )
    }

    /// 格子里的结余：格子只有五十来点宽，不写货币符号，数字越大写得越粗。
    ///
    /// 整数不写小数；满一千不写小数；满十万写成「+12.7万」「+126.9K」。准确的数在日历下面的明细里。
    ///
    /// - Parameters:
    ///   - balance: 当天的收入减支出。
    ///   - currencyCode: 账本币种，决定小数写几位。
    ///   - locale: 数字使用的语言环境。
    static func cellText(for balance: Decimal, currencyCode: String, locale: Locale) -> String {
        let style = Decimal.FormatStyle(locale: locale).sign(strategy: .always(includingZero: false))
        let magnitude = abs(balance)
        if magnitude >= 100_000 {
            return balance.formatted(style.notation(.compactName).precision(.fractionLength(0 ... 1)))
        }
        if magnitude >= 1_000 {
            return balance.formatted(style.precision(.fractionLength(0)))
        }
        var source = balance
        var whole = Decimal()
        NSDecimalRound(&whole, &source, 0, .plain)
        let digits = whole == balance ? 0 : BookkeepingCurrency.inputFractionDigits(for: currencyCode)
        return balance.formatted(style.precision(.fractionLength(digits)))
    }
}
