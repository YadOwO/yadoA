import Foundation
import SwiftData

/// 图表页支持的时间聚合周期。
enum ChartPeriod: String, CaseIterable, Identifiable, Hashable {
    /// 按自然周查看每日收支。
    case week

    /// 按自然月查看每日收支。
    case month

    /// 按自然年查看每月收支。
    case year

    /// 分段选择器使用的稳定标识。
    var id: Self { self }

    /// 周、月、年标题对应的稳定本地化键。
    var titleLocalizationKey: String {
        "chart.period.\(rawValue)"
    }

    /// 日历移动和区间计算使用的组件。
    var calendarComponent: Calendar.Component {
        switch self {
        case .week:
            .weekOfYear
        case .month:
            .month
        case .year:
            .year
        }
    }

    /// 当前语言环境下的周期标题。
    func title(locale: Locale = .current) -> String {
        AccountLocalization.string(titleLocalizationKey, locale: locale)
    }
}

/// 图表页单个时间桶的收支展示数据。
struct ChartPointPresentation: Identifiable, Equatable {
    /// 日使用 `YYYYMMDD`、月使用 `YYYYMM` 的稳定时间桶标识。
    let bucketValue: Int

    /// 当前语言环境下的横轴标题。
    let formattedLabel: String

    /// 选中这个点时显示和播报的完整时间，例如「8月19日周三」「2026年8月」；
    /// 横轴标题为了省地方只写「19」「周三」，单独拿出来看不出是哪天。
    let formattedDetailLabel: String

    /// 当前时间桶内所选类型的有效流水的精确金额。
    let amount: Decimal

    /// 当前语言环境下的货币金额，选中这个点时显示，也用于辅助功能播报。
    let formattedAmount: String

    /// 当前时间桶内所选类型的有效流水笔数，选中这个点时替换摘要里整个周期的笔数。
    let transactionCount: Int

    /// 图表点使用的稳定标识。
    var id: Int { bucketValue }
}

/// 图表页当前周期的纯展示投影。
struct ChartOverviewPresentation: Equatable {
    /// 读取支出和收入；余额调整不参与图表统计，聚合不依赖持久化排序。
    static func descriptor() -> FetchDescriptor<AccountTransaction> {
        AccountTransaction.bookkeepingEntriesDescriptor()
    }

    /// 当前展示的收支类型。
    let entryType: BookkeepingEntryType

    /// 当前使用的周、月或年周期。
    let period: ChartPeriod

    /// 当前周期定位使用的日期。
    let anchorDate: Date

    /// 当前语言环境下的周期范围标题。
    let formattedPeriod: String

    /// 导航栏里用的周期标题：周写不下完整日期，今年的省去年份，其余和 `formattedPeriod` 一样。
    let formattedShortPeriod: String

    /// 当前周期包含起止两天的业务日范围；分类明细按它筛出与排行榜同一周期的流水。日历推算失败时为 `nil`。
    let dayRange: BookkeepingSearchDateRange?

    /// 当前周期所选类型的有效流水的精确总额。
    let totalAmount: Decimal

    /// 当前周期所选类型的有效流水的数量。
    let transactionCount: Int

    /// 按时间正序排列的图表点。
    let points: [ChartPointPresentation]

    /// 与趋势图使用同一周期、收支类型和校验规则的分类排行。
    let categoryRanking: [CategoryRankingItem]

    /// 概览卡片根据收支类型选择标题。
    var summaryTitleLocalizationKey: String {
        entryType == .expense ? "chart.summary.title" : "chart.income.summary.title"
    }

    /// 总额标签根据收支类型选择标题。
    var totalTitleLocalizationKey: String {
        entryType == .expense ? "chart.summary.total" : "chart.income.summary.total"
    }

    /// 趋势图根据收支类型和周期选择标题。
    var chartTitleLocalizationKey: String {
        switch (entryType, period) {
        case (.expense, .week), (.expense, .month): "chart.daily.title"
        case (.expense, .year): "chart.monthly.title"
        case (.income, .week), (.income, .month): "chart.income.daily.title"
        case (.income, .year): "chart.income.monthly.title"
        }
    }

    /// 月视图每隔五天显示日期并保留月末；与月末不足五天的刻度省略，避免短月份尾部拥挤。
    var monthlyXAxisLabelValues: [String] {
        guard period == .month,
              let firstPoint = points.first,
              let lastPoint = points.last
        else {
            return []
        }

        let firstDay = firstPoint.bucketValue % 100
        let lastDay = lastPoint.bucketValue % 100
        return points.compactMap { point in
            let day = point.bucketValue % 100
            guard point.id == lastPoint.id
                    || ((day - firstDay).isMultiple(of: 5) && lastDay - day >= 5)
            else {
                return nil
            }
            return point.formattedLabel
        }
    }

    /// 从原始账户流水生成周、月或年的收支展示数据。
    ///
    /// 只有通过 `validatedPayload()` 校验且匹配所选收支类型的流水会进入图表；余额调整、
    /// 未知类型、损坏字段和无效业务日都会被安全排除。
    ///
    /// - Parameters:
    ///   - period: 当前周、月或年周期。
    ///   - entryType: 要统计的收支类型，默认支出。
    ///   - anchorDate: 定位当前周期的日期；为空时根据所选类型的真实流水自动选择。
    ///   - transactions: 跨账户查询得到的原始流水。
    ///   - now: 没有显式锚点时用于选择初始周期的当前日期。
    ///   - calendar: 提供时区和周起始规则的日历。
    ///   - locale: 用于周期、横轴和金额展示的语言环境。
    ///   - currencyCode: 金额展示使用的账本币种。
    ///   - catalog: 分类排行解析名称与图标使用的分类目录。
    init(
        period: ChartPeriod,
        entryType: BookkeepingEntryType = .expense,
        anchorDate: Date? = nil,
        transactions: [AccountTransaction],
        now: Date = .now,
        calendar sourceCalendar: Calendar = .current,
        locale: Locale = .current,
        currencyCode: String,
        catalog: BookkeepingCategoryCatalog = .presets
    ) {
        let calendar = Self.chartCalendar(
            basedOn: sourceCalendar,
            locale: locale
        )
        var dayCache = TransactionDay.DateCache(calendar: calendar, locale: locale)
        let validTransactions = transactions.compactMap {
            Self.validTransaction(for: $0, entryType: entryType, dayCache: &dayCache)
        }
        let resolvedAnchorDate = anchorDate ?? Self.initialAnchorDate(
            dates: validTransactions.map(\.date),
            now: now,
            calendar: calendar
        )
        let interval = Self.interval(
            for: period,
            containing: resolvedAnchorDate,
            calendar: calendar
        )
        let periodTransactions = validTransactions.filter { transaction in
            transaction.date >= interval.start && transaction.date < interval.end
        }
        let groupedTransactions = Dictionary(grouping: periodTransactions) { transaction in
            Self.bucketStart(for: transaction.date, period: period, calendar: calendar)
        }
        let bucketDates = Self.bucketDates(
            for: period,
            interval: interval,
            calendar: calendar
        )

        self.entryType = entryType
        self.period = period
        self.anchorDate = resolvedAnchorDate
        self.formattedPeriod = Self.formattedPeriod(
            interval,
            period: period,
            locale: locale,
            calendar: calendar
        )
        self.formattedShortPeriod = period == .week
            ? Self.formattedShortWeek(interval, now: now, locale: locale, calendar: calendar)
            : formattedPeriod
        self.dayRange = Self.dayRange(of: interval, calendar: calendar)
        self.totalAmount = periodTransactions.reduce(into: Decimal.zero) { total, transaction in
            total += transaction.amount
        }
        self.transactionCount = periodTransactions.count
        self.categoryRanking = CategoryRankingItem.ranked(
            Dictionary(grouping: periodTransactions, by: \.categoryID)
                .compactMap { categoryID, transactions in
                    // 分类名称与图标按分类解析一次，不随流水数量增长。
                    guard let payload = transactions.first?.payload else { return nil }
                    return CategoryRankingItem(
                        categoryID: categoryID,
                        payload: payload,
                        amount: transactions.reduce(Decimal.zero) { $0 + $1.amount },
                        locale: locale,
                        catalog: catalog
                    )
                }
        )
        let pointFormatter = Self.pointFormatter(
            for: period,
            locale: locale,
            calendar: calendar
        )
        let pointDetailFormatter = Self.pointDetailFormatter(
            for: period,
            locale: locale,
            calendar: calendar
        )
        self.points = bucketDates.map { bucketDate in
            let bucketTransactions = groupedTransactions[bucketDate, default: []]
            let amount = bucketTransactions.reduce(
                into: Decimal.zero
            ) { total, transaction in
                total += transaction.amount
            }
            return ChartPointPresentation(
                bucketValue: Self.bucketValue(
                    for: bucketDate,
                    period: period,
                    calendar: calendar
                ),
                formattedLabel: pointFormatter.string(from: bucketDate),
                formattedDetailLabel: pointDetailFormatter.string(from: bucketDate),
                amount: amount,
                formattedAmount: amount.formattedCurrency(locale: locale, currencyCode: currencyCode),
                transactionCount: bucketTransactions.count
            )
        }
    }

    /// 根据所选类型的真实流水选择首次进入图表时的日期锚点。
    ///
    /// 当前月有数据时保留当前日期；否则优先最近历史流水，再选择最早未来流水，
    /// 完全没有所选类型的有效流水时仍使用当前日期。
    static func initialAnchorDate(
        transactions: [AccountTransaction],
        entryType: BookkeepingEntryType = .expense,
        now: Date = .now,
        calendar sourceCalendar: Calendar = .current,
        locale: Locale = .current
    ) -> Date {
        let calendar = chartCalendar(basedOn: sourceCalendar, locale: locale)
        var dayCache = TransactionDay.DateCache(calendar: calendar, locale: locale)
        let dates = transactions.compactMap {
            validTransaction(for: $0, entryType: entryType, dayCache: &dayCache)?.date
        }
        return initialAnchorDate(dates: dates, now: now, calendar: calendar)
    }

    /// 从已校验流水选择首次进入图表时的日期锚点。
    private static func initialAnchorDate(
        dates: [Date],
        now: Date,
        calendar: Calendar
    ) -> Date {
        let currentMonth = interval(for: .month, containing: now, calendar: calendar)

        if dates.contains(where: { $0 >= currentMonth.start && $0 < currentMonth.end }) {
            return now
        }
        if let previousDate = dates.filter({ $0 < currentMonth.start }).max() {
            return previousDate
        }
        return dates.filter({ $0 >= currentMonth.end }).min() ?? now
    }

    /// 按当前周期向前或向后移动日期锚点。
    ///
    /// - Parameters:
    ///   - anchorDate: 当前周期定位日期。
    ///   - period: 当前周、月或年周期。
    ///   - value: 移动数量，负数向前、正数向后。
    ///   - calendar: 提供时区和周起始规则的日历。
    /// - Returns: 移动后的日期；日历无法表示时返回 `nil`。
    static func shiftedAnchorDate(
        _ anchorDate: Date,
        period: ChartPeriod,
        by value: Int,
        calendar sourceCalendar: Calendar
    ) -> Date? {
        let calendar = chartCalendar(basedOn: sourceCalendar, locale: sourceCalendar.locale)
        return calendar.date(
            byAdding: period.calendarComponent,
            value: value,
            to: anchorDate
        )
    }

    /// 已完成有效日期和载荷解码的流水。
    private struct ValidTransaction {
        /// 当前时区下的业务日日期。
        let date: Date

        /// 经领域模型确认的精确金额。
        let amount: Decimal

        /// 含收支方向前缀的分类标识，避免两种“其他”分类冲突。
        let categoryID: String

        /// 已校验的收支载荷，分类排行按分类解析名称与图标时使用。
        let payload: AccountTransactionPayload
    }

    /// 保留来源日历的时区与周规则，并统一使用公历。
    private static func chartCalendar(
        basedOn sourceCalendar: Calendar,
        locale: Locale?
    ) -> Calendar {
        var calendar = TransactionDay.gregorianCalendar(
            basedOn: sourceCalendar,
            locale: locale
        )
        calendar.firstWeekday = sourceCalendar.firstWeekday
        calendar.minimumDaysInFirstWeek = sourceCalendar.minimumDaysInFirstWeek
        return calendar
    }

    /// 严格解码单笔所选类型的真实流水。
    ///
    /// - Parameters:
    ///   - transaction: 跨账户查询得到的原始流水。
    ///   - entryType: 要统计的收支类型。
    ///   - dayCache: 绑定图表日历的业务日缓存，同一业务日只解析一次。
    private static func validTransaction(
        for transaction: AccountTransaction,
        entryType: BookkeepingEntryType,
        dayCache: inout TransactionDay.DateCache
    ) -> ValidTransaction? {
        guard let date = dayCache.date(for: transaction.transactionDay),
              let payload = try? transaction.validatedPayload(),
              let entry = payload.bookkeepingAmount,
              entry.entryType == entryType,
              let categoryID = payload.categoryID
        else {
            return nil
        }
        return ValidTransaction(
            date: date,
            amount: entry.amount,
            categoryID: categoryID,
            payload: payload
        )
    }

    /// 把周期的半开区间换成包含起止两天的业务日范围；日历推算失败时为 `nil`。
    ///
    /// - Parameters:
    ///   - interval: 周期的半开区间。
    ///   - calendar: 已统一为图表公历的日历。
    private static func dayRange(of interval: DateInterval, calendar: Calendar) -> BookkeepingSearchDateRange? {
        // 区间右端是开的，最后一天是结束时刻的前一天
        calendar.date(byAdding: .day, value: -1, to: interval.end).flatMap { lastDate in
            BookkeepingSearchDateRange(
                startDay: TransactionDay.encode(interval.start, calendar: calendar),
                endDay: TransactionDay.encode(lastDate, calendar: calendar)
            )
        }
    }

    /// 返回日期所在周、月或年的半开区间。
    private static func interval(
        for period: ChartPeriod,
        containing date: Date,
        calendar: Calendar
    ) -> DateInterval {
        calendar.dateInterval(of: period.calendarComponent, for: date)
            ?? DateInterval(
                start: calendar.startOfDay(for: date),
                duration: 24 * 60 * 60
            )
    }

    /// 返回流水在当前周期下所属的日或月起点。
    private static func bucketStart(
        for date: Date,
        period: ChartPeriod,
        calendar: Calendar
    ) -> Date {
        switch period {
        case .week, .month:
            calendar.startOfDay(for: date)
        case .year:
            calendar.dateInterval(of: .month, for: date)?.start
                ?? calendar.startOfDay(for: date)
        }
    }

    /// 生成当前周期实际需要绘制的时间桶。
    private static func bucketDates(
        for period: ChartPeriod,
        interval: DateInterval,
        calendar: Calendar
    ) -> [Date] {
        switch period {
        case .week, .month:
            dates(in: interval, advancing: .day, calendar: calendar)
        case .year:
            dates(in: interval, advancing: .month, calendar: calendar)
        }
    }

    /// 从区间起点按指定日历组件生成有序时间桶。
    private static func dates(
        in interval: DateInterval,
        advancing component: Calendar.Component,
        calendar: Calendar
    ) -> [Date] {
        var result: [Date] = []
        var date = interval.start
        while date < interval.end {
            result.append(date)
            guard let nextDate = calendar.date(
                byAdding: component,
                value: 1,
                to: date
            ), nextDate > date else {
                break
            }
            date = nextDate
        }
        return result
    }

    /// 生成日或月时间桶的稳定整数标识。
    private static func bucketValue(
        for date: Date,
        period: ChartPeriod,
        calendar: Calendar
    ) -> Int {
        switch period {
        case .week, .month:
            return TransactionDay.encode(date, calendar: calendar)
        case .year:
            let components = calendar.dateComponents([.year, .month], from: date)
            return (components.year ?? 1970) * 100 + (components.month ?? 1)
        }
    }

    /// 本地化当前周范围、月份或年份标题。
    private static func formattedPeriod(
        _ interval: DateInterval,
        period: ChartPeriod,
        locale: Locale,
        calendar: Calendar
    ) -> String {
        switch period {
        case .week:
            let formatter = weekFormatter(locale: locale, calendar: calendar)
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return formatter.string(from: interval.start, to: lastDay(of: interval, calendar: calendar))
        case .month:
            return formattedDate(
                interval.start,
                template: "MMMM yyyy",
                locale: locale,
                calendar: calendar
            )
        case .year:
            return formattedDate(
                interval.start,
                template: "yyyy",
                locale: locale,
                calendar: calendar
            )
        }
    }

    /// 导航栏里的周标题，例如「12月21日至27日」；这一周和今年不沾边时带上年份。
    private static func formattedShortWeek(
        _ interval: DateInterval,
        now: Date,
        locale: Locale,
        calendar: Calendar
    ) -> String {
        let end = lastDay(of: interval, calendar: calendar)
        let isThisYear = [interval.start, end].contains {
            calendar.isDate($0, equalTo: now, toGranularity: .year)
        }
        let formatter = weekFormatter(locale: locale, calendar: calendar)
        formatter.dateTemplate = isThisYear ? "MMMd" : "yMMMd"
        return formatter.string(from: interval.start, to: end)
    }

    /// 周标题共用的起止日期格式器，写成什么样由调用方再定。
    private static func weekFormatter(locale: Locale, calendar: Calendar) -> DateIntervalFormatter {
        let formatter = DateIntervalFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        return formatter
    }

    /// 周期的最后一天；区间右端是开的，往前退一天。
    private static func lastDay(of interval: DateInterval, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
    }

    /// 创建单次投影内复用的横轴日期格式器。
    private static func pointFormatter(
        for period: ChartPeriod,
        locale: Locale,
        calendar: Calendar
    ) -> DateFormatter {
        let template: String
        switch period {
        case .week:
            template = "EEE"
        case .month:
            template = "d"
        case .year:
            template = "MMM"
        }
        return dateFormatter(template: template, locale: locale, calendar: calendar)
    }

    /// 创建单次投影内复用的选中点完整时间格式器：日带月份和星期，月带年份。
    ///
    /// 月视图的年月已经写在时间切换里，日这里不再重复年份。
    private static func pointDetailFormatter(
        for period: ChartPeriod,
        locale: Locale,
        calendar: Calendar
    ) -> DateFormatter {
        let template: String
        switch period {
        case .week, .month:
            template = "MMMdEEE"
        case .year:
            template = "yMMM"
        }
        return dateFormatter(template: template, locale: locale, calendar: calendar)
    }

    /// 使用明确日历、时区和语言环境格式化日期。
    private static func formattedDate(
        _ date: Date,
        template: String,
        locale: Locale,
        calendar: Calendar
    ) -> String {
        dateFormatter(template: template, locale: locale, calendar: calendar)
            .string(from: date)
    }

    /// 创建使用明确日历、时区和语言环境的日期格式器。
    private static func dateFormatter(
        template: String,
        locale: Locale,
        calendar: Calendar
    ) -> DateFormatter {
        BookkeepingDateFormatting.formatter(template: template, locale: locale, calendar: calendar)
    }
}

// MARK: - 按周期读取

extension ChartOverviewPresentation {
    /// 首次进入图表、还没有选定日期时，判断初始周期要看的三条“只取一笔”的查询。
    ///
    /// 与 `initialAnchorDate(transactions:...)` 同一规则：本月有所选类型的收支就看本月，
    /// 否则看此前最近的一笔，再否则看此后最早的一笔；三条查询都只读一行，不必把整个账本读进内存。
    struct InitialAnchorDescriptors {
        /// 本月内所选类型的任意一笔。
        let currentMonth: FetchDescriptor<AccountTransaction>

        /// 本月之前所选类型最晚的一笔。
        let latestBefore: FetchDescriptor<AccountTransaction>

        /// 本月之后所选类型最早的一笔。
        let earliestAfter: FetchDescriptor<AccountTransaction>

        /// 已经选定日期、不需要推算初始周期时使用：三条查询都什么也不读。
        static var matchingNothing: InitialAnchorDescriptors {
            InitialAnchorDescriptors(
                currentMonth: ChartOverviewPresentation.emptyDescriptor(),
                latestBefore: ChartOverviewPresentation.emptyDescriptor(),
                earliestAfter: ChartOverviewPresentation.emptyDescriptor()
            )
        }
    }

    /// 周期包含起止两天的业务日范围，与 `dayRange` 属性同一算法；页面据此只查询这一段时间的流水。
    ///
    /// - Parameters:
    ///   - period: 周、月或年周期。
    ///   - anchorDate: 定位周期的日期。
    ///   - sourceCalendar: 提供时区和周起始规则的日历。
    ///   - locale: 图表使用的语言环境。
    /// - Returns: 周期的业务日范围；日历推算失败时为 `nil`。
    static func dayRange(
        for period: ChartPeriod,
        containing anchorDate: Date,
        calendar sourceCalendar: Calendar,
        locale: Locale
    ) -> BookkeepingSearchDateRange? {
        let calendar = chartCalendar(basedOn: sourceCalendar, locale: locale)
        return dayRange(
            of: interval(for: period, containing: anchorDate, calendar: calendar),
            calendar: calendar
        )
    }

    /// 只读取一个周期内、所选收支类型的流水；趋势、总额和排行都只用当前周期，不需要更早或更晚的历史。
    ///
    /// - Parameters:
    ///   - period: 周、月或年周期。
    ///   - entryType: 要统计的收支类型。
    ///   - anchorDate: 定位周期的日期。
    ///   - calendar: 提供时区和周起始规则的日历。
    ///   - locale: 图表使用的语言环境。
    /// - Returns: 周期范围的查询；日历推算失败时退回读取全部收支，由投影自己按周期筛选。
    static func descriptor(
        period: ChartPeriod,
        entryType: BookkeepingEntryType,
        anchorDate: Date,
        calendar: Calendar,
        locale: Locale
    ) -> FetchDescriptor<AccountTransaction> {
        guard let range = dayRange(for: period, containing: anchorDate, calendar: calendar, locale: locale) else {
            return descriptor()
        }
        return AccountTransaction.bookkeepingEntriesDescriptor(
            from: range.startDay,
            through: range.endDay,
            entryType: entryType
        )
    }

    /// 推算初始周期用的三条只取一笔的查询。
    ///
    /// - Parameters:
    ///   - entryType: 要统计的收支类型。
    ///   - now: 当前日期，决定“本月”。
    ///   - calendar: 提供时区的日历。
    ///   - locale: 图表使用的语言环境。
    /// - Returns: 三条查询；本月范围推算失败时为 `nil`。
    static func initialAnchorDescriptors(
        entryType: BookkeepingEntryType,
        now: Date,
        calendar: Calendar,
        locale: Locale
    ) -> InitialAnchorDescriptors? {
        guard let month = dayRange(for: .month, containing: now, calendar: calendar, locale: locale) else {
            return nil
        }
        var currentMonth = AccountTransaction.bookkeepingEntriesDescriptor(
            from: month.startDay,
            through: month.endDay,
            entryType: entryType,
            sortBy: []
        )
        currentMonth.fetchLimit = 1
        return InitialAnchorDescriptors(
            currentMonth: currentMonth,
            latestBefore: AccountTransaction.latestBookkeepingEntryDescriptor(
                before: month.startDay,
                entryType: entryType
            ),
            earliestAfter: AccountTransaction.earliestBookkeepingEntryDescriptor(
                after: month.endDay,
                entryType: entryType
            )
        )
    }

    /// 根据三条只取一笔的查询结果选出首次进入图表时的日期锚点，规则与 `initialAnchorDate(transactions:...)` 相同。
    ///
    /// - Parameters:
    ///   - currentMonthHasEntries: 本月是否有所选类型的收支。
    ///   - latestDayBefore: 本月之前最晚一笔的 `YYYYMMDD`；没有时为 `nil`。
    ///   - earliestDayAfter: 本月之后最早一笔的 `YYYYMMDD`；没有时为 `nil`。
    ///   - now: 当前日期。
    ///   - sourceCalendar: 提供时区的日历。
    ///   - locale: 图表使用的语言环境。
    /// - Returns: 本月有数据时为 `now`，否则为最近历史或最早未来那一天，都没有时为 `now`。
    static func initialAnchorDate(
        currentMonthHasEntries: Bool,
        latestDayBefore: Int?,
        earliestDayAfter: Int?,
        now: Date,
        calendar sourceCalendar: Calendar,
        locale: Locale
    ) -> Date {
        guard !currentMonthHasEntries else { return now }
        let calendar = chartCalendar(basedOn: sourceCalendar, locale: locale)
        for day in [latestDayBefore, earliestDayAfter].compactMap({ $0 }) {
            if let date = TransactionDay.date(from: day, calendar: calendar, locale: locale) {
                return date
            }
        }
        return now
    }

    /// 什么也不读的查询：按唯一标识找一个不会出现的全零 UUID，走 `id` 的唯一索引，不扫描整表。
    ///
    /// 不用捕获的布尔常量（如 `false && ...`）：SwiftData 能否把纯常量条件翻译成 SQL 没有把握，翻译失败会直接崩溃。
    private static func emptyDescriptor() -> FetchDescriptor<AccountTransaction> {
        let impossibleID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        var descriptor = FetchDescriptor(
            predicate: #Predicate<AccountTransaction> { transaction in
                transaction.id == impossibleID
            }
        )
        descriptor.fetchLimit = 1
        return descriptor
    }
}

// MARK: - 趋势图选中

extension ChartOverviewPresentation {
    /// 某个时间桶对应的点；当前周期没有这个桶或传入 `nil` 时为 `nil`。
    ///
    /// - Parameter bucketValue: 日为 `YYYYMMDD`、月为 `YYYYMM` 的时间桶标识。
    func point(bucketValue: Int?) -> ChartPointPresentation? {
        guard let bucketValue else { return nil }
        return points.first { $0.bucketValue == bucketValue }
    }

    /// 离手指横坐标最近的点，供点按、左右滑动趋势图时选中；没有点时为 `nil`。
    ///
    /// 横轴是按标题排开的分类轴，按标题反查位置并不可靠，这里改为比较每个点画在屏幕上的横坐标；
    /// 手指滑出绘图区两端时自然落在第一个或最后一个点上。一个周期最多三十一个点，逐个比较即可。
    ///
    /// - Parameters:
    ///   - x: 手指在绘图区里的横坐标。
    ///   - position: 某个点在绘图区里的横坐标；算不出时返回 `nil`，这个点不参与比较。
    /// - Returns: 横坐标最接近的点；两边一样近时取较早的一个。
    func point(
        nearestX x: CGFloat,
        position: (ChartPointPresentation) -> CGFloat?
    ) -> ChartPointPresentation? {
        var nearest: (point: ChartPointPresentation, distance: CGFloat)?
        for point in points {
            guard let pointX = position(point) else { continue }
            let distance = abs(pointX - x)
            if nearest.map({ distance < $0.distance }) ?? true {
                nearest = (point, distance)
            }
        }
        return nearest?.point
    }

    /// 点按趋势图后应选中的时间桶。
    ///
    /// 点在已选中的点上（离它不超过 `tolerance`）收起选中；否则换成离点按处最近的点。
    /// 只有最近的点就是已选中的点时才收起，月视图点和点挨得近，点旁边一天会换过去而不是收起。
    ///
    /// - Parameters:
    ///   - x: 点按处在绘图区里的横坐标。
    ///   - selectedBucketValue: 当前选中的时间桶；没选中时为 `nil`。
    ///   - tolerance: 离已选中的点多近算点在它上面，大约一根手指宽。
    ///   - position: 某个点在绘图区里的横坐标。
    /// - Returns: 点按后选中的时间桶；`nil` 表示收起选中。
    func bucketValue(
        afterTapAtX x: CGFloat,
        selectedBucketValue: Int?,
        tolerance: CGFloat,
        position: (ChartPointPresentation) -> CGFloat?
    ) -> Int? {
        guard let nearest = point(nearestX: x, position: position) else { return selectedBucketValue }
        if nearest.bucketValue == selectedBucketValue,
           let selectedX = position(nearest),
           abs(selectedX - x) <= tolerance {
            return nil
        }
        return nearest.bucketValue
    }

    /// 读屏上下轻扫时换到的点：从选中的点往后或往前挪，到头就停在头上。
    ///
    /// 还没选中时，往后从第一个点开始，往前从最后一个点开始，和读周期的顺序一致。
    ///
    /// - Parameters:
    ///   - bucketValue: 当前选中的时间桶；没选中时为 `nil`。
    ///   - offset: 往后为正，往前为负。
    /// - Returns: 挪到的点；没有点时为 `nil`。
    func point(steppingFrom bucketValue: Int?, by offset: Int) -> ChartPointPresentation? {
        guard !points.isEmpty else { return nil }
        guard let bucketValue, let index = points.firstIndex(where: { $0.bucketValue == bucketValue }) else {
            return offset >= 0 ? points.first : points.last
        }
        return points[min(max(index + offset, 0), points.count - 1)]
    }
}
