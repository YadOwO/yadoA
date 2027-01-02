import SwiftData
import SwiftUI

/// 分类明细：在图表页或分类统计页的排行榜里点一个分类进来，按日列出这个分类在所选周期里的每一笔收支。
///
/// 顶部固定一栏：沿用图表页的周期切换（前后翻、月视图可直接选月份），下面一行小结写笔数、合计和占本期的比例。
/// 列表和记账搜索结果同一写法（`BookkeepingDayGroupSections`），点一笔推入记账详情。
/// 口径与排行榜一致：同一收支方向、同一分类标识、同一周期的有效收支，周期范围取 `ChartOverviewPresentation.dayRange`。
struct CategoryEntriesView: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Query private var accounts: [Account]
    @Query private var categories: [BookkeepingCategory]

    /// 收支方向，决定看的是支出分类还是收入分类。
    let entryType: BookkeepingEntryType

    /// 含收支方向前缀的分类标识，与排行榜相同，例如 `expense.dining`。
    let categoryID: String

    /// 当前周、月或年周期；进来时沿用排行榜所在页面的周期，可在本页切换。
    @State private var period: ChartPeriod

    /// 当前周期定位用的业务日。
    @State private var anchorDay: Int

    /// 月份选择器的展示状态。
    @State private var isMonthPickerPresented = false

    /// 点开的那一笔；不为空时推入记账详情。
    @State private var openedTransactionID: UUID?

    /// 以排行榜所在页面当前的筛选条件初始化，进来看到的就是刚才那个周期。
    ///
    /// - Parameters:
    ///   - entryType: 收支方向。
    ///   - categoryID: 含收支方向前缀的分类标识。
    ///   - period: 周、月或年周期。
    ///   - anchorDay: 定位周期的业务日。
    init(entryType: BookkeepingEntryType, categoryID: String, period: ChartPeriod, anchorDay: Int) {
        self.entryType = entryType
        self.categoryID = categoryID
        _period = State(initialValue: period)
        _anchorDay = State(initialValue: anchorDay)
        _accounts = Query(BookkeepingSearchPresentation.accountDescriptor())
        _categories = Query()
    }

    var body: some View {
        let catalog = BookkeepingCategoryCatalog(categories: categories)
        // 只读取当前周期内这个收支方向的流水，本期合计和这个分类的每一笔都从这一份里算
        ChartPeriodQuery(
            period: period,
            entryType: entryType,
            anchorDate: TransactionDay.date(from: anchorDay, calendar: calendar, locale: locale),
            calendar: calendar,
            locale: locale,
            currencyCode: currencyCode,
            catalog: catalog
        ) { chart, periodTransactions in
            content(chart: chart, periodTransactions: periodTransactions, catalog: catalog)
        }
    }

    /// 当前周期这个分类的明细内容，连同顶部周期切换和月份选择器。
    ///
    /// - Parameters:
    ///   - chart: 当前周期的图表投影，提供周期范围和本期合计。
    ///   - periodTransactions: 当前周期内这个收支方向的原始流水。
    ///   - catalog: 分类目录。
    @ViewBuilder
    private func content(
        chart: ChartOverviewPresentation,
        periodTransactions: [AccountTransaction],
        catalog: BookkeepingCategoryCatalog
    ) -> some View {
        let entries = BookkeepingSearchPresentation(
            transactions: periodTransactions,
            accounts: accounts,
            query: "",
            timeFilter: chart.dayRange.map(BookkeepingSearchTimeFilter.custom) ?? .all,
            entryFilter: entryType == .expense ? .expense : .income,
            categoryID: categoryID,
            calendar: calendar,
            locale: locale,
            catalog: catalog
        )

        List {
            BookkeepingDayGroupSections(
                dayGroups: entries.dayGroups,
                identifierPrefix: "category-entries",
                onOpen: { openedTransactionID = $0 }
            )
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(22)
        .contentMargins(.top, 8, for: .scrollContent)
        // 图表 Tab 始终单栏，宽屏时和图表页一样居中排成阅读宽度
        .readableListWidth()
        .accessibilityIdentifier("category-entries-list")
        .overlay {
            if entries.dayGroups.isEmpty {
                CategoryEntriesEmptyView()
            }
        }
        // 周期切换固定在导航栏下方，明细很长时往下翻也随时能换月份
        .paperTopBar {
            header(chart: chart, summary: entries.summary)
                .frame(maxWidth: ReadableContentWidth.maxContentWidth)
                .frame(maxWidth: .infinity)
        }
        .paperPage()
        .navigationTitle(Self.title(of: categoryID, entryType: entryType, in: catalog, locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openedTransactionID) { transactionID in
            BookkeepingTransactionDetailView(transactionID: transactionID)
        }
        .sheet(isPresented: $isMonthPickerPresented) {
            NavigationStack {
                HomeMonthPickerView(
                    initialMonth: HomeMonth.containing(chart.anchorDate, calendar: calendar, locale: locale),
                    onCancel: { isMonthPickerPresented = false },
                    onConfirm: { month in
                        if let date = month.firstDate(calendar: calendar) {
                            anchorDay = TransactionDay.encode(date, calendar: calendar)
                        }
                        isMonthPickerPresented = false
                    }
                )
            }
        }
    }

    /// 顶部栏：周期切换，下面一行小结（共几笔、合计、占本期的比例）；本期没有记录时只有周期切换。
    ///
    /// - Parameters:
    ///   - chart: 当前周期的图表投影，提供周期标题和本期合计。
    ///   - summary: 这个分类在本期的笔数和合计；没有记录时为空。
    private func header(chart: ChartOverviewPresentation, summary: BookkeepingSearchSummary?) -> some View {
        VStack(spacing: 2) {
            ChartTimeSelector(
                chart: chart,
                onSelectPrevious: { shiftPeriod(by: -1, chart: chart) },
                onSelectNext: { shiftPeriod(by: 1, chart: chart) },
                onSelectMonth: { isMonthPickerPresented = true }
            )

            if let summary {
                Text(Self.summaryText(
                    summary, total: chart.totalAmount, entryType: entryType, locale: locale, currencyCode: currencyCode
                ))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("category-entries-summary")
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    /// 小结文字：和搜索结果同一写法，再加上占同方向合计的比例，例如「共 12 笔 · 支出 ¥1,526.00 · 占 35.6%」。小账本的分类明细也用它。
    ///
    /// - Parameters:
    ///   - summary: 这个分类的笔数和合计。
    ///   - total: 本期（小账本里是整本）同一收支方向的合计。
    ///   - entryType: 收支方向。
    ///   - locale: 文案和金额使用的语言环境。
    ///   - currencyCode: 账本币种。
    static func summaryText(
        _ summary: BookkeepingSearchSummary,
        total: Decimal,
        entryType: BookkeepingEntryType,
        locale: Locale,
        currencyCode: String
    ) -> String {
        let base = summary.formatted(locale: locale, currencyCode: currencyCode)
        let categoryTotal = entryType == .expense ? summary.expenseTotal : summary.incomeTotal
        guard total > 0 else { return base }
        let share = NSDecimalNumber(decimal: categoryTotal / total).doubleValue
        let formattedShare = share.formatted(.percent.precision(.fractionLength(1)).locale(locale))
        return base + " · " + AccountLocalization.formatted(
            "chart.category.entries.share",
            value: formattedShare,
            locale: locale
        )
    }

    /// 导航标题：按当前分类目录解析分类名称，改过名的自定义分类显示新名字；不认识的分类按「其他」显示，和排行榜一致。
    ///
    /// - Parameters:
    ///   - categoryID: 含收支方向前缀的分类标识。
    ///   - entryType: 收支方向。
    ///   - catalog: 当前分类目录。
    ///   - locale: 文案使用的语言环境。
    static func title(
        of categoryID: String,
        entryType: BookkeepingEntryType,
        in catalog: BookkeepingCategoryCatalog,
        locale: Locale
    ) -> String {
        guard let key = categoryKey(from: categoryID, entryType: entryType) else {
            return AccountLocalization.string("chart.category.title", locale: locale)
        }
        return catalog.resolvedItem(direction: entryType, key: key).title(locale: locale)
    }

    /// 从含收支方向前缀的分类标识里取出分类 key，例如 `expense.dining` 得到 `dining`。
    ///
    /// - Parameters:
    ///   - categoryID: 含收支方向前缀的分类标识。
    ///   - entryType: 收支方向。
    /// - Returns: 分类 key；前缀和收支方向对不上时为 `nil`。
    static func categoryKey(from categoryID: String, entryType: BookkeepingEntryType) -> String? {
        let prefix = "\(entryType.rawValue)."
        guard categoryID.hasPrefix(prefix), categoryID.count > prefix.count else { return nil }
        return String(categoryID.dropFirst(prefix.count))
    }

    /// 按当前周期前后移动业务日，沿用图表页的日历和时区规则。
    private func shiftPeriod(by value: Int, chart: ChartOverviewPresentation) {
        if let date = ChartOverviewPresentation.shiftedAnchorDate(
            chart.anchorDate, period: period, by: value, calendar: calendar
        ) {
            anchorDay = TransactionDay.encode(date, calendar: calendar)
        }
    }
}

/// 这个分类一笔都没有（例如翻到了别的月份、刚把最后一笔删了）：沿用首页空状态的手绘账单。
struct CategoryEntriesEmptyView: View {
    @Environment(\.locale) private var locale

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(AccountLocalization.string("category.ranking.empty", locale: locale))
            } icon: {
                HandDrawnSlipIllustration()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("category-entries-empty")
    }
}

#if DEBUG
#Preview("分类明细 · 浅色") {
    NavigationStack {
        CategoryEntriesView(
            entryType: .expense,
            categoryID: "expense.dining",
            period: .month,
            anchorDay: TransactionDay.encode(.now, calendar: .current)
        )
    }
    .modelContainer(try! HomeDesignPreviewData.makeContainer())
    .environment(\.locale, Locale(identifier: "zh-Hans"))
}
#endif
