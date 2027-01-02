import Foundation
import SwiftData

/// 首页使用的自然年月值，独立于具体流水日期和保存时间。
struct HomeMonth: Comparable, Hashable, Sendable {
    /// 自然年的四位数值。
    let year: Int

    /// 自然月，取值范围为 1 到 12。
    let month: Int

    /// 创建有效的自然年月值。
    ///
    /// - Parameters:
    ///   - year: 大于零的公历年份。
    ///   - month: 1 到 12 之间的公历月份。
    init?(year: Int, month: Int) {
        guard year > 0, (1...12).contains(month) else { return nil }
        self.year = year
        self.month = month
    }

    /// 从 `YYYYMM` 整数创建自然年月值。
    ///
    /// - Parameter value: 使用公历年月编码的整数。
    init?(value: Int) {
        self.init(year: value / 100, month: value % 100)
    }

    /// 适合持久化或测试断言的 `YYYYMM` 整数。
    var value: Int { year * 100 + month }

    /// 比较两个自然年月的先后顺序。
    static func < (lhs: HomeMonth, rhs: HomeMonth) -> Bool {
        lhs.year == rhs.year ? lhs.month < rhs.month : lhs.year < rhs.year
    }

    /// 从注入的日期和日历提取自然年月。
    ///
    /// - Parameters:
    ///   - date: 需要转换的日期。
    ///   - calendar: 提供时区的日历。
    ///   - locale: 仅用于保持日期转换的本地化语义。
    /// - Returns: 日期所在的自然年月；无法取得年月时返回 `nil`。
    static func from(
        date: Date,
        calendar sourceCalendar: Calendar,
        locale: Locale = .current
    ) -> HomeMonth? {
        let calendar = TransactionDay.gregorianCalendar(
            basedOn: sourceCalendar,
            locale: locale
        )
        let components = calendar.dateComponents([.year, .month], from: date)
        guard let year = components.year, let month = components.month else { return nil }
        return HomeMonth(year: year, month: month)
    }

    /// 日期取不到年月时使用的兜底月份（1970 年 1 月）；公历下实际不会发生，只为让调用方拿到非可选值。
    static let fallback = HomeMonth(year: 1970, month: 1)!

    /// 从注入的日期和日历提取自然年月，取不到时退回 `fallback`。
    ///
    /// 供月份选择器、账单和图表等只接受非可选年月的地方使用，避免各处重复写兜底和强制解包。
    ///
    /// - Parameters:
    ///   - date: 需要转换的日期。
    ///   - calendar: 提供时区的日历。
    ///   - locale: 仅用于保持日期转换的本地化语义。
    /// - Returns: 日期所在的自然年月。
    static func containing(
        _ date: Date,
        calendar: Calendar,
        locale: Locale = .current
    ) -> HomeMonth {
        from(date: date, calendar: calendar, locale: locale) ?? fallback
    }

    /// 返回该月份在注入日历中的第一天。
    ///
    /// - Parameter calendar: 提供时区和公历规则的日历。
    /// - Returns: 月初日期；年月无法构造时返回 `nil`。
    func firstDate(calendar sourceCalendar: Calendar) -> Date? {
        let calendar = TransactionDay.gregorianCalendar(basedOn: sourceCalendar)
        return calendar.date(from: DateComponents(year: year, month: month, day: 1))
    }

    /// 按自然月移动当前年月，不从业务日或保存时间推断月份。
    ///
    /// - Parameters:
    ///   - count: 要移动的月份数，可为负数。
    ///   - calendar: 提供时区和公历规则的日历。
    /// - Returns: 移动后的年月；无法构造日期时返回 `nil`。
    func adding(months count: Int, calendar: Calendar) -> HomeMonth? {
        guard let date = firstDate(calendar: calendar),
              let shiftedDate = calendar.date(byAdding: .month, value: count, to: date)
        else {
            return nil
        }
        return HomeMonth.from(date: shiftedDate, calendar: calendar)
    }

    /// 使用当前语言环境展示年月标题。
    ///
    /// - Parameters:
    ///   - locale: 月份标题使用的语言环境。
    ///   - calendar: 月份标题使用的公历及时区。
    /// - Returns: 本地化的年月标题；日期格式化失败时返回安全的数字形式。
    func formatted(locale: Locale, calendar sourceCalendar: Calendar) -> String {
        guard let date = firstDate(calendar: sourceCalendar) else {
            return String(format: "%04d-%02d", year, month)
        }

        return BookkeepingDateFormatting.formatter(
            template: "MMMM yyyy",
            locale: locale,
            calendar: TransactionDay.gregorianCalendar(basedOn: sourceCalendar, locale: locale)
        ).string(from: date)
    }
}

/// 首页单条真实收支流水的本地化展示数据。
struct HomeOverviewRowPresentation: Identifiable, Equatable {
    /// 流水稳定标识。
    let id: UUID

    /// 主行文字：备注，没写备注时为分类名称。
    let title: String

    /// 流水分类使用的 SF Symbol 名称。
    let symbolName: String

    /// 使用负向金额表示支出的本地化金额。
    let formattedAmount: String

    /// 副行文字：写了备注时为分类名称，否则为 `nil`。
    let subtitle: String?

    /// 包含主行、金额、日期和副行的完整播报文本。
    let accessibilityLabel: String

    /// 金额下面的退款小字，例如「已退 ¥30.00」；没有退款时为 `nil`。
    var refundText: String? = nil

    /// 所在小账本；首页据此在分类后面写上它的名字。在日常里时为 `nil`。
    var smallLedgerID: UUID? = nil
}

/// 一笔流水修改前后在首页行上可见字段的差异，决定修改提示动画里哪些地方要"划掉旧值、写上新值"。
struct HomeOverviewRowRevision: Equatable {
    /// 修改前的首页行快照。
    let previous: HomeOverviewRowPresentation

    /// 修改后的首页行。
    let current: HomeOverviewRowPresentation

    /// 分类图标是否变化。
    var isSymbolChanged: Bool { previous.symbolName != current.symbolName }

    /// 主行（备注或分类名）是否变化。
    var isTitleChanged: Bool { previous.title != current.title }

    /// 副行是否变化，包括因新增或清空备注而出现、消失。
    var isSubtitleChanged: Bool { previous.subtitle != current.subtitle }

    /// 带收支方向的金额是否变化；收支类型切换时符号变化也算。
    var isAmountChanged: Bool { previous.formattedAmount != current.formattedAmount }

    /// 金额下面的退款小字是否变化；金额同时变时跟着金额一起换，不单独划线。
    var isRefundChanged: Bool { previous.refundText != current.refundText }

    /// 行上是否有任何可见变化；只改了账户或同月日期时为 `false`。
    var hasVisibleChanges: Bool {
        isSymbolChanged || isTitleChanged || isSubtitleChanged || isAmountChanged || isRefundChanged
    }
}

/// 刚被删除的流水在首页的行快照，用于在原位置短暂画出被划掉的残影。
///
/// 删除后流水对象已失效，因此在删除前把展示内容和排序键一并拷贝下来。
struct HomeOverviewDeletedRow: Equatable {
    /// 删除前的首页行展示数据。
    let row: HomeOverviewRowPresentation

    /// 被删除流水的 `YYYYMMDD` 业务日，决定残影所在的日期分组。
    let transactionDay: Int

    /// 被删除流水的保存时间，用于在同日流水中还原原来的位置。
    let savedAt: Date

    /// 当前快照是否应排在指定流水之前，与 `AccountTransactionOrdering.newestFirst` 的同日规则一致。
    ///
    /// - Parameter transaction: 同一业务日内仍然存在的流水。
    /// - Returns: 残影应排在该流水之前时返回 `true`。
    func precedes(_ transaction: AccountTransaction) -> Bool {
        if savedAt != transaction.savedAt {
            return savedAt > transaction.savedAt
        }
        return row.id.uuidString < transaction.id.uuidString
    }
}

/// 首页按业务日分组的明细展示数据。
struct HomeOverviewDayPresentation: Identifiable, Equatable {
    /// 分组使用的 `YYYYMMDD` 业务日。
    let transactionDay: Int

    /// 当前语言环境下的短日期。
    let formattedDate: String

    /// 当前语言环境下的星期标题。
    let formattedWeekday: String

    /// 当前分组的真实收入总额。
    let incomeTotal: Decimal

    /// 当前分组的真实支出总额。
    let expenseTotal: Decimal

    /// 按稳定流水顺序排列的明细行。
    let rows: [HomeOverviewRowPresentation]

    /// 使用业务日作为 SwiftUI 分组标识。
    var id: Int { transactionDay }

    /// 日期右边的当天收支：只写有数的那一边，两边都有才都写，不写「收入 ¥0.00」。
    ///
    /// - Parameters:
    ///   - locale: 当前语言环境。
    ///   - currencyCode: 账本币种。
    func summaryText(locale: Locale, currencyCode: String) -> String {
        let income = incomeTotal.formattedCurrency(locale: locale, currencyCode: currencyCode)
        let expense = expenseTotal.formattedCurrency(locale: locale, currencyCode: currencyCode)
        guard incomeTotal != 0 else {
            return AccountLocalization.formatted("home.day.summary.expense", value: expense, locale: locale)
        }
        guard expenseTotal != 0 else {
            return AccountLocalization.formatted("home.day.summary.income", value: income, locale: locale)
        }
        return String(
            format: AccountLocalization.string("home.day.summary", locale: locale),
            locale: locale,
            income,
            expense
        )
    }
}

/// 首页单个月份的收入、支出和按日明细展示数据。
struct HomeOverviewMonthPresentation: Equatable {
    /// 当前投影对应的自然年月。
    let month: HomeMonth

    /// 当前语言环境下的月份标题。
    let formattedMonth: String

    /// 当前月份的真实收入总额。
    let incomeTotal: Decimal

    /// 当前月份的真实支出总额。
    let expenseTotal: Decimal

    /// 按业务日倒序排列的日期分组。
    let dayGroups: [HomeOverviewDayPresentation]

    /// 当前月份是否没有可展示的真实流水。
    var isEmpty: Bool { dayGroups.isEmpty }

    /// 某一天的支出合计；那天没有流水时是 0。
    ///
    /// - Parameter day: `YYYYMMDD` 业务日。
    func expenseTotal(on day: Int) -> Decimal {
        dayGroups.first { $0.transactionDay == day }?.expenseTotal ?? 0
    }
}

/// 不分月份的全部明细和合计，给一本小账本用。
struct HomeOverviewAllDaysPresentation: Equatable {
    /// 收支笔数，不含删除残影。
    let count: Int

    /// 收入总额。
    let incomeTotal: Decimal

    /// 支出总额。
    let expenseTotal: Decimal

    /// 按业务日倒序排列的日期分组，可能含删除残影。
    let dayGroups: [HomeOverviewDayPresentation]
}

/// 在可用真实数据月份中进行双向最近月份查找的纯导航器。
struct HomeMonthNavigator: Equatable {
    /// 去重后按自然年月升序排列的真实数据月份。
    let availableMonths: [HomeMonth]

    /// 创建一个只依赖真实数据月份集合的导航器。
    ///
    /// - Parameter availableMonths: 有真实收入或支出的月份集合。
    init(availableMonths: some Sequence<HomeMonth>) {
        self.availableMonths = Array(Set(availableMonths)).sorted()
    }

    /// 查找当前月份之前最近的有数据月份。
    ///
    /// - Parameter month: 当前选中的自然月。
    /// - Returns: 更早方向最近的有数据月份；没有匹配项时返回 `nil`。
    func earlierMonth(from month: HomeMonth) -> HomeMonth? {
        availableMonths.last(where: { $0 < month })
    }

    /// 查找当前月份之后最近的有数据月份。
    ///
    /// - Parameter month: 当前选中的自然月。
    /// - Returns: 更晚方向最近的有数据月份；没有匹配项时返回 `nil`。
    func laterMonth(from month: HomeMonth) -> HomeMonth? {
        availableMonths.first(where: { $0 > month })
    }

}

/// 首页跨账户流水的纯展示投影与月份浏览边界。
struct HomeOverviewPresentation {
    /// 跨账户查询所有流水，并保持首页所需的稳定排序。
    ///
    /// - Returns: 可直接提供给 SwiftData `@Query` 或查询上下文的描述符。
    static func descriptor() -> FetchDescriptor<AccountTransaction> {
        FetchDescriptor(sortBy: AccountTransactionOrdering.sortDescriptors)
    }

    /// 只读取某个自然月的收支，供首页按月查询，不再把整个账本读进来。
    ///
    /// 范围取 `YYYYMM00...YYYYMM99`：同一年月前缀的业务日都算这个月，不存在的日期由投影排除；
    /// 与 `earlierEntryDescriptor` / `laterEntryDescriptor` 的边界首尾相接，不重不漏。
    ///
    /// - Parameter month: 要展示的自然年月。
    /// - Returns: 按首页稳定顺序排列的当月收支查询。
    static func descriptor(for month: HomeMonth) -> FetchDescriptor<AccountTransaction> {
        AccountTransaction.bookkeepingEntriesDescriptor(
            from: month.value * 100,
            through: month.value * 100 + 99
        )
    }

    /// 早于这个月的收支里最晚的一笔（最多读一条），用来判断往前最近一个有数据的月份。
    ///
    /// - Parameter month: 当前展示的自然年月。
    static func earlierEntryDescriptor(before month: HomeMonth) -> FetchDescriptor<AccountTransaction> {
        AccountTransaction.latestBookkeepingEntryDescriptor(before: month.value * 100)
    }

    /// 晚于这个月的收支里最早的一笔（最多读一条），用来判断往后最近一个有数据的月份。
    ///
    /// - Parameter month: 当前展示的自然年月。
    static func laterEntryDescriptor(after month: HomeMonth) -> FetchDescriptor<AccountTransaction> {
        AccountTransaction.earliestBookkeepingEntryDescriptor(after: month.value * 100 + 99)
    }

    /// 只用当前月和前后各一个最近的有数据月份组成换月导航，不必知道全部有数据的月份。
    ///
    /// 首页只会往前、往后各跳到最近的一个月，并用“有没有任何月份”判断整个账本是否为空，
    /// 这三项足够得到与全量月份列表相同的结果。
    ///
    /// - Parameters:
    ///   - month: 当前展示的自然年月。
    ///   - monthHasEntries: 当前月是否有可展示的收支。
    ///   - earlierEntryDay: 早于当前月最晚一笔收支的业务日；没有时为 `nil`。
    ///   - laterEntryDay: 晚于当前月最早一笔收支的业务日；没有时为 `nil`。
    /// - Returns: 只包含这几个月份的导航器。
    static func monthNavigator(
        around month: HomeMonth,
        monthHasEntries: Bool,
        earlierEntryDay: Int?,
        laterEntryDay: Int?
    ) -> HomeMonthNavigator {
        var months: [HomeMonth] = []
        if monthHasEntries {
            months.append(month)
        }
        // 查询边界已保证前后两笔不在当前月；年月解不出来的脏业务日直接忽略
        if let earlier = earlierEntryDay.flatMap({ HomeMonth(value: $0 / 100) }), earlier < month {
            months.append(earlier)
        }
        if let later = laterEntryDay.flatMap({ HomeMonth(value: $0 / 100) }), later > month {
            months.append(later)
        }
        return HomeMonthNavigator(availableMonths: months)
    }

    /// 首页第一次出现时展示的月份，规则同 `initialMonth(now:calendar:availableMonths:)`，
    /// 但只读当前月一条、往前最近一条和往后最近一条，不扫描整个账本。
    ///
    /// - Parameters:
    ///   - context: 读取流水的上下文。
    ///   - now: 注入的当前日期。
    ///   - calendar: 提供时区和公历规则的日历。
    /// - Returns: 符合首页初始规则的月份；读取失败时按没有数据处理，停在当前月。
    static func initialMonth(
        in context: ModelContext,
        now: Date = .now,
        calendar sourceCalendar: Calendar = .current
    ) -> HomeMonth {
        let calendar = TransactionDay.gregorianCalendar(basedOn: sourceCalendar)
        let currentMonth = HomeMonth.containing(now, calendar: calendar)
        var currentMonthDescriptor = descriptor(for: currentMonth)
        currentMonthDescriptor.fetchLimit = 1
        // 读取失败只影响首次停在哪个月，按没有数据处理即可
        let hasCurrentMonthEntries = !((try? context.fetch(currentMonthDescriptor)) ?? []).isEmpty
        let earlierDay = (try? context.fetch(earlierEntryDescriptor(before: currentMonth)))?.first?.transactionDay
        let laterDay = (try? context.fetch(laterEntryDescriptor(after: currentMonth)))?.first?.transactionDay
        let navigator = monthNavigator(
            around: currentMonth,
            monthHasEntries: hasCurrentMonthEntries,
            earlierEntryDay: earlierDay,
            laterEntryDay: laterDay
        )
        return initialMonth(now: now, calendar: calendar, availableMonths: navigator.availableMonths)
    }

    /// 当前可以修改或删除的流水，规则与流水详情的 `canEdit` 一致：已停用或已不存在的账户下只能查看。
    ///
    /// - Parameters:
    ///   - transactions: 跨账户查询得到的原始流水。
    ///   - accounts: 当前账户快照。
    ///   - ledgerCurrencyCode: 当前账本币种；币种和它不同的流水只能查看。
    /// - Returns: 可以修改或删除的流水 UUID。
    static func editableTransactionIDs(
        transactions: [AccountTransaction],
        accounts: [Account],
        ledgerCurrencyCode: String
    ) -> Set<UUID> {
        let editableAccountIDs = Set(
            accounts.filter { $0.acceptsBookkeepingEntries(ledgerCurrencyCode: ledgerCurrencyCode) }.map(\.id)
        )
        return Set(
            transactions
                .filter { $0.currencyCode == ledgerCurrencyCode && editableAccountIDs.contains($0.accountID) }
                .map(\.id)
        )
    }

    /// 经过校验并按展示顺序保存的首页真实流水。
    private let validTransactions: [ValidatedTransaction]

    /// 所有包含真实收入或支出的自然月份，按年月升序排列。
    let availableMonths: [HomeMonth]

    /// 注入日期所在月份对应的初始展示月份。
    let initialMonth: HomeMonth

    /// 创建跨账户首页投影。
    ///
    /// 只有 `validatedPayload()` 成功解码出的支出才会进入首页；余额调整、
    /// 未知类型、损坏字段和无效业务日都会被安全排除。
    ///
    /// - Parameters:
    ///   - transactions: 跨账户查询得到的原始流水。
    ///   - now: 用于选择初始月份的注入日期。
    ///   - calendar: 提供时区和公历规则的日历。
    ///   - locale: 用于月份、日期、星期和行展示的语言环境。
    ///   - catalog: 解析分类名称与图标使用的分类目录。
    init(
        transactions: [AccountTransaction],
        now: Date = .now,
        calendar sourceCalendar: Calendar = .current,
        locale: Locale = .current,
        catalog: BookkeepingCategoryCatalog = .presets
    ) {
        let calendar = TransactionDay.gregorianCalendar(
            basedOn: sourceCalendar,
            locale: locale
        )
        // 流水数量远多于业务日数量：日期按业务日解析一次，月份直接取自 `YYYYMM`。
        var dayCache = TransactionDay.DateCache(calendar: calendar, locale: locale)
        let sortedTransactions = AccountTransactionOrdering.sorted(transactions) { $0 }
        let validTransactions = sortedTransactions.compactMap { transaction -> ValidatedTransaction? in
            guard dayCache.date(for: transaction.transactionDay) != nil,
                  let month = HomeMonth(value: transaction.transactionDay / 100),
                  let payload = try? transaction.validatedPayload(),
                  let entry = payload.bookkeepingAmount,
                  let symbolName = payload.categorySymbolName(in: catalog)
            else {
                return nil
            }
            return ValidatedTransaction(
                transaction: transaction,
                month: month,
                payload: payload,
                symbolName: symbolName,
                amount: entry.amount,
                entryType: entry.entryType
            )
        }
        self.validTransactions = validTransactions
        self.availableMonths = HomeMonthNavigator(
            availableMonths: validTransactions.map(\.month)
        ).availableMonths
        self.initialMonth = Self.initialMonth(
            now: now,
            calendar: calendar,
            availableMonths: self.availableMonths
        )
        self.locale = locale
        self.calendar = calendar
        self.catalog = catalog
    }

    /// 生成指定月份的完整展示投影；空月份也会返回可渲染的空状态数据。
    ///
    /// - Parameters:
    ///   - month: 要展示的自然年月，可以是任意有效月份。
    ///   - deletedRows: 需要在原位置保留残影的已删除流水；只插入明细行，不计入任何汇总。
    /// - Returns: 月份标题、精确汇总和按日明细。
    func presentation(
        for month: HomeMonth,
        retaining deletedRows: [HomeOverviewDeletedRow] = []
    ) -> HomeOverviewMonthPresentation {
        let dayGroups = dayGroups(
            of: validTransactions.filter { $0.month == month },
            retaining: deletedRows.filter { HomeMonth(value: $0.transactionDay / 100) == month }
        )
        return HomeOverviewMonthPresentation(
            month: month,
            formattedMonth: month.formatted(locale: locale, calendar: calendar),
            incomeTotal: dayGroups.reduce(into: Decimal.zero) { $0 += $1.incomeTotal },
            expenseTotal: dayGroups.reduce(into: Decimal.zero) { $0 += $1.expenseTotal },
            dayGroups: dayGroups
        )
    }

    /// 生成不分月份的全部明细，给一本小账本用；行和日期标题与首页一样。
    ///
    /// - Parameter deletedRows: 需要在原位置保留残影的已删除流水；只插入明细行，不计入笔数和合计。
    /// - Returns: 笔数、合计和按日明细。
    func allDays(retaining deletedRows: [HomeOverviewDeletedRow] = []) -> HomeOverviewAllDaysPresentation {
        let dayGroups = dayGroups(of: validTransactions, retaining: deletedRows)
        return HomeOverviewAllDaysPresentation(
            count: validTransactions.count,
            incomeTotal: dayGroups.reduce(into: Decimal.zero) { $0 += $1.incomeTotal },
            expenseTotal: dayGroups.reduce(into: Decimal.zero) { $0 += $1.expenseTotal },
            dayGroups: dayGroups
        )
    }

    /// 把流水按业务日倒序分组，并在原位置插回删除残影。
    ///
    /// - Parameters:
    ///   - validTransactions: 要分组的流水，已按首页稳定顺序排列。
    ///   - deletedRows: 需要保留残影的已删除流水。
    private func dayGroups(
        of validTransactions: [ValidatedTransaction],
        retaining deletedRows: [HomeOverviewDeletedRow]
    ) -> [HomeOverviewDayPresentation] {
        let groupedTransactions = Dictionary(grouping: validTransactions, by: \.transaction.transactionDay)
        // 查询尚未刷新时被删流水仍在结果里，不再重复插入残影；残影所在日期可能已没有其他流水，此时仍要为它保留日期分组。
        let deletedRows = deletedRows.filter { candidate in
            !validTransactions.contains { $0.transaction.id == candidate.row.id }
        }
        var transactionDays = Set(groupedTransactions.keys)
        for deletedRow in deletedRows {
            transactionDays.insert(deletedRow.transactionDay)
        }
        let weekdayFormatter = BookkeepingDateFormatting.formatter(
            template: "EEEE",
            locale: locale,
            calendar: calendar
        )
        return transactionDays.sorted(by: >).compactMap {
            transactionDay -> HomeOverviewDayPresentation? in
            guard let date = TransactionDay.date(
                from: transactionDay,
                calendar: calendar,
                locale: locale
            ) else {
                return nil
            }

            let transactions = groupedTransactions[transactionDay, default: []]
            let formattedDate = BookkeepingDateFormatting.shortDate(
                date,
                locale: locale,
                calendar: calendar
            )
            var rows = transactions.map {
                Self.row(for: $0, formattedDate: formattedDate, locale: locale, catalog: catalog)
            }
            // 多条残影按保存时间从新到旧依次插入，每条都插到第一条比它旧的真实流水之前，同日顺序与删除前一致
            let dayDeletedRows = deletedRows
                .filter { $0.transactionDay == transactionDay }
                .sorted { $0.savedAt > $1.savedAt }
            for deletedRow in dayDeletedRows {
                let index = rows.firstIndex { row in
                    transactions.first { $0.transaction.id == row.id }.map { deletedRow.precedes($0.transaction) }
                        ?? false
                } ?? rows.endIndex
                rows.insert(deletedRow.row, at: index)
            }
            let incomeTotal = transactions.reduce(into: Decimal.zero) { total, transaction in
                if transaction.entryType == .income {
                    total += transaction.amount
                }
            }
            let expenseTotal = transactions.reduce(into: Decimal.zero) { total, transaction in
                if transaction.entryType == .expense {
                    total += transaction.amount
                }
            }
            return HomeOverviewDayPresentation(
                transactionDay: transactionDay,
                formattedDate: formattedDate,
                formattedWeekday: weekdayFormatter.string(from: date),
                incomeTotal: incomeTotal,
                expenseTotal: expenseTotal,
                rows: rows
            )
        }
    }

    /// 在删除前为一笔流水生成首页残影快照。
    ///
    /// - Parameters:
    ///   - transaction: 即将删除、仍然有效的原始流水。
    ///   - locale: 标题、金额和日期使用的语言环境。
    ///   - calendar: 日期使用的公历及时区。
    ///   - catalog: 解析分类名称与图标使用的分类目录。
    /// - Returns: 残影快照；流水不会出现在首页时返回 `nil`。
    static func deletedRow(
        for transaction: AccountTransaction,
        locale: Locale = .current,
        calendar: Calendar = .current,
        catalog: BookkeepingCategoryCatalog = .presets
    ) -> HomeOverviewDeletedRow? {
        guard let row = row(for: transaction, locale: locale, calendar: calendar, catalog: catalog)
        else { return nil }
        return HomeOverviewDeletedRow(
            row: row,
            transactionDay: transaction.transactionDay,
            savedAt: transaction.savedAt
        )
    }

    /// 将一笔有效收支流水转换为首页本地化明细行。
    ///
    /// - Parameters:
    ///   - transaction: 需要转换的原始流水。
    ///   - locale: 标题、金额和日期使用的语言环境。
    ///   - calendar: 日期使用的公历及时区。
    ///   - catalog: 解析分类名称与图标使用的分类目录。
    /// - Returns: 可展示的首页行；无效日期、损坏载荷和非真实支出返回 `nil`。
    static func row(
        for transaction: AccountTransaction,
        locale: Locale = .current,
        calendar sourceCalendar: Calendar = .current,
        catalog: BookkeepingCategoryCatalog = .presets
    ) -> HomeOverviewRowPresentation? {
        guard let payload = try? transaction.validatedPayload(),
              let symbolName = payload.categorySymbolName(in: catalog),
              TransactionDay.date(
                  from: transaction.transactionDay,
                  calendar: sourceCalendar,
                  locale: locale
              ) != nil
        else {
            return nil
        }

        return row(
            for: transaction,
            payload: payload,
            symbolName: symbolName,
            formattedDate: AccountTransactionHistoryPresentation.formattedDate(
                transaction.transactionDay,
                locale: locale,
                calendar: sourceCalendar
            ),
            locale: locale,
            catalog: catalog
        )
    }

    /// 把初始化阶段已校验的收支流水转换为首页明细行，不再重复校验载荷。
    private static func row(
        for validated: ValidatedTransaction,
        formattedDate: String,
        locale: Locale,
        catalog: BookkeepingCategoryCatalog
    ) -> HomeOverviewRowPresentation {
        row(
            for: validated.transaction,
            payload: validated.payload,
            symbolName: validated.symbolName,
            formattedDate: formattedDate,
            locale: locale,
            catalog: catalog
        )
    }

    /// 复用账户流水行的标题、金额与播报文本，并补充首页使用的分类图标。
    private static func row(
        for transaction: AccountTransaction,
        payload: AccountTransactionPayload,
        symbolName: String,
        formattedDate: String,
        locale: Locale,
        catalog: BookkeepingCategoryCatalog
    ) -> HomeOverviewRowPresentation {
        let historyRow = AccountTransactionHistoryPresentation.row(
            for: transaction,
            payload: payload,
            formattedDate: formattedDate,
            locale: locale,
            catalog: catalog
        )
        return HomeOverviewRowPresentation(
            id: historyRow.id,
            title: historyRow.title,
            symbolName: symbolName,
            formattedAmount: historyRow.formattedAmount,
            subtitle: historyRow.subtitle,
            accessibilityLabel: historyRow.accessibilityLabel,
            refundText: historyRow.refundText,
            smallLedgerID: transaction.smallLedgerID
        )
    }

    /// 根据当前日期和真实数据月份选择首页首次展示月份。
    ///
    /// 当前月有数据时优先当前月；当前月为空时优先最近历史月份，若没有历史数据
    /// 则选择最早未来数据月份；完全没有数据时保留当前月。
    ///
    /// - Parameters:
    ///   - now: 注入的当前日期。
    ///   - calendar: 提供时区和公历规则的日历。
    ///   - availableMonths: 已确认包含真实流水的月份集合。
    /// - Returns: 符合首页初始规则的月份。
    static func initialMonth(
        now: Date,
        calendar sourceCalendar: Calendar,
        availableMonths: some Sequence<HomeMonth>
    ) -> HomeMonth {
        let calendar = TransactionDay.gregorianCalendar(basedOn: sourceCalendar)
        let currentMonth = HomeMonth.containing(now, calendar: calendar)
        let months = HomeMonthNavigator(availableMonths: availableMonths).availableMonths
        guard !months.contains(currentMonth) else { return currentMonth }
        if let previousMonth = months.last(where: { $0 < currentMonth }) {
            return previousMonth
        }
        return months.first(where: { $0 > currentMonth }) ?? currentMonth
    }

    /// 已完成有效日期、载荷和自然月份解码的收支流水。
    private struct ValidatedTransaction {
        /// 原始流水，供本地化行展示使用。
        let transaction: AccountTransaction

        /// 由业务日解析出的自然月份。
        let month: HomeMonth

        /// 已校验的收支载荷，生成明细行时直接复用。
        let payload: AccountTransactionPayload

        /// 分类使用的系统图标名称。
        let symbolName: String

        /// 经 `validatedPayload()` 确认的精确记账金额。
        let amount: Decimal

        /// 当前流水的收支方向。
        let entryType: BookkeepingEntryType
    }

    /// 首页投影使用的固定语言环境。
    private let locale: Locale

    /// 首页投影使用的固定公历及时区。
    private let calendar: Calendar

    /// 首页投影使用的分类目录。
    private let catalog: BookkeepingCategoryCatalog
}
