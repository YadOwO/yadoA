import Charts
import Observation
import SwiftData
import SwiftUI

/// 图表 Tab，按周、月或年展示真实收支趋势。
struct ChartView: View {
    @Environment(\.calendar) private var environmentCalendar
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    /// 会员：分类统计页只给会员，非会员点入口先打开会员功能演示。没注入时不锁。
    @Environment(MembershipStore.self) private var membership: MembershipStore?
    /// 最多取一条收支，仅用于判断账本是否为空；空账本时整页换成引导，分类统计入口也随之隐藏。
    @Query private var anyBookkeepingEntry: [AccountTransaction]
    @Query private var categories: [BookkeepingCategory]

    /// 当前展示的收支类型，默认支出。
    @State private var selectedEntryType: BookkeepingEntryType = .expense

    /// 当前使用的周、月或年周期，默认保持原有月视图。
    @State private var selectedPeriod: ChartPeriod = .month

    /// 当前周期定位使用的业务日编码；首次展示时由真实流水决定。
    @State private var selectedAnchorDay: Int?

    /// 月视图下是否展示月份滚轮选择器。
    @State private var isMonthPickerPresented = false

    /// 是否打开分类统计的会员功能演示（非会员点分类统计入口时）。
    @State private var isPresentingFeaturePreview = false

    /// 账本完全没有收支时空状态里的"记一笔"操作，由根导航切到首页的记账页。
    private let onAddEntry: () -> Void

    /// - Parameter onAddEntry: 用户在空状态点击"记一笔"时的回调。
    init(onAddEntry: @escaping () -> Void = {}) {
        self.onAddEntry = onAddEntry
        var descriptor = ChartOverviewPresentation.descriptor()
        descriptor.fetchLimit = 1
        _anyBookkeepingEntry = Query(descriptor)
        _categories = Query()
    }

    var body: some View {
        let selectedAnchorDate = selectedAnchorDay.flatMap {
            TransactionDay.date(
                from: $0,
                calendar: environmentCalendar,
                locale: locale
            )
        }

        Group {
            if anyBookkeepingEntry.isEmpty {
                // 账本里一笔收支都没有：筛选和空坐标轴没有意义，整页换成引导。
                ChartEmptyState(onAddEntry: onAddEntry)
            } else {
                // 只读取当前周期的流水；工具栏和月份选择器要用投影里的周期日期，跟着内容一起放在查询里面
                ChartPeriodQuery(
                    period: selectedPeriod,
                    entryType: selectedEntryType,
                    anchorDate: selectedAnchorDate,
                    calendar: environmentCalendar,
                    locale: locale,
                    currencyCode: currencyCode,
                    catalog: BookkeepingCategoryCatalog(categories: categories)
                ) { chart, _ in
                    chartContent(chart)
                }
            }
        }
        .paperPage()
        .navigationTitle(AppTab.charts.title(locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .membershipFeaturePreview(.categoryBreakdown, isPresented: $isPresentingFeaturePreview)
    }

    /// 账本有收支时的图表内容，连同分类统计入口和月份选择器。
    ///
    /// - Parameter chart: 当前周期的图表投影。
    @ViewBuilder
    private func chartContent(_ chart: ChartOverviewPresentation) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ChartFilterSwitches(
                    entryType: Binding(
                        get: { selectedEntryType },
                        set: { entryType in
                            // 切换收支时保留当前显示日期，便于比较同一周期。
                            selectAnchorDate(chart.anchorDate)
                            selectedEntryType = entryType
                        }
                    ),
                    period: $selectedPeriod
                )

                ChartTrendCard(chart: chart)

                // 当前周期没有记录时趋势卡已经给出提示，不再重复一段空的分类排行。
                if chart.transactionCount > 0 {
                    CategoryRankingView(
                        title: AccountLocalization.string(
                            selectedEntryType == .expense
                                ? "category.ranking.expense.title"
                                : "category.ranking.income.title",
                            locale: locale
                        ),
                        items: chart.categoryRanking,
                        currencyCode: currencyCode
                    ) { item in
                        // 点一个分类，看它在当前周期里的每一笔
                        ChartsRoute.categoryEntries(
                            entryType: selectedEntryType,
                            categoryID: item.id,
                            period: selectedPeriod,
                            anchorDay: TransactionDay.encode(chart.anchorDate, calendar: environmentCalendar)
                        )
                    }
                }
            }
            .padding(.horizontal, 20)
            // 切换自己有 44pt 高，上面不用再留白
            .padding(.bottom, 16)
        }
        // 图表始终是单栏；宽屏时居中排成阅读宽度，内容自己带 20pt 左右留白
        .readableContentWidth()
        .toolbar {
            // 时间切换放在标题的位置，和记账页的月份一致；底部标签已经写着「图表」，标题只给返回按钮和读屏用
            ToolbarItem(placement: .principal) {
                ChartTimeSelector(
                    chart: chart,
                    onSelectPrevious: { shiftPeriod(from: chart.anchorDate, by: -1) },
                    onSelectNext: { shiftPeriod(from: chart.anchorDate, by: 1) },
                    onSelectMonth: { isMonthPickerPresented = true },
                    isInNavigationBar: true
                )
            }
            // 空账本不会走到这里，分类统计入口随空状态一起隐藏。
            ToolbarItem(placement: .topBarTrailing) {
                if membership?.isMember ?? true {
                    NavigationLink(
                        value: ChartsRoute.categoryBreakdown(
                            entryType: selectedEntryType,
                            period: selectedPeriod,
                            anchorDay: TransactionDay.encode(chart.anchorDate, calendar: environmentCalendar)
                        )
                    ) {
                        Label(
                            AccountLocalization.string("chart.category.title", locale: locale),
                            systemImage: "chart.pie"
                        )
                    }
                    .accessibilityIdentifier("chart-category-breakdown-entry")
                } else {
                    // 工具栏按钮要同时给标题和图标（iPhone Duo 竖排），不放自定义的会员标识；点开是会员功能演示
                    Button {
                        isPresentingFeaturePreview = true
                    } label: {
                        Label(
                            AccountLocalization.string("chart.category.title", locale: locale),
                            systemImage: "chart.pie"
                        )
                    }
                    .accessibilityHint(AccountLocalization.string("membership.locked.hint", locale: locale))
                    .accessibilityIdentifier("chart-category-breakdown-entry")
                }
            }
        }
        .sheet(isPresented: $isMonthPickerPresented) {
            NavigationStack {
                HomeMonthPickerView(
                    initialMonth: activeMonth(for: chart.anchorDate),
                    onCancel: {
                        isMonthPickerPresented = false
                    },
                    onConfirm: { month in
                        selectAnchorDate(
                            month.firstDate(calendar: environmentCalendar)
                                ?? chart.anchorDate
                        )
                        isMonthPickerPresented = false
                    }
                )
            }
        }
    }

    /// 往前或往后挪一个周期。
    ///
    /// - Parameters:
    ///   - anchorDate: 当前周期的日期。
    ///   - value: 负数往前，正数往后。
    private func shiftPeriod(from anchorDate: Date, by value: Int) {
        selectAnchorDate(ChartOverviewPresentation.shiftedAnchorDate(
            anchorDate,
            period: selectedPeriod,
            by: value,
            calendar: environmentCalendar
        ))
    }

    /// 将日期转换为月份滚轮需要的有效自然年月。
    private func activeMonth(for date: Date) -> HomeMonth {
        HomeMonth.containing(date, calendar: environmentCalendar, locale: locale)
    }

    /// 将绝对日期保存为业务日，避免运行期间切换时区后周期漂移。
    private func selectAnchorDate(_ date: Date?) {
        selectedAnchorDay = date.map {
            TransactionDay.encode($0, calendar: environmentCalendar)
        }
    }
}

/// 只读取一个周期流水的图表查询外壳；图表页、分类统计和分类明细共用。
///
/// 还没选定日期时，用三条只取一笔的查询推算初始周期（规则同 `ChartOverviewPresentation.initialAnchorDate`），
/// 保存新流水后这些查询自动刷新，初始周期随之变化，与以前每次重算全部流水的效果相同。
/// 选定日期后这三条查询什么也不读。外壳的视图层级始终不变，切换周期和日期不会重建里面的内容。
struct ChartPeriodQuery<Content: View>: View {
    /// 本月内所选类型的任意一笔，只在推算初始周期时读取。
    @Query private var currentMonthEntries: [AccountTransaction]

    /// 本月之前所选类型最晚的一笔，只在推算初始周期时读取。
    @Query private var latestEntryBefore: [AccountTransaction]

    /// 本月之后所选类型最早的一笔，只在推算初始周期时读取。
    @Query private var earliestEntryAfter: [AccountTransaction]

    /// 当前周、月或年周期。
    private let period: ChartPeriod

    /// 要统计的收支类型。
    private let entryType: BookkeepingEntryType

    /// 已选定的周期日期；为空时按真实流水推算。
    private let anchorDate: Date?

    /// 推算初始周期时的“现在”。
    private let now: Date

    /// 提供时区和周起始规则的日历。
    private let calendar: Calendar

    /// 图表使用的语言环境。
    private let locale: Locale

    /// 金额展示使用的账本币种。
    private let currencyCode: String

    /// 分类排行解析名称与图标使用的分类目录。
    private let catalog: BookkeepingCategoryCatalog

    /// 用当前周期的投影和这个周期内所选类型的原始流水生成内容。
    private let content: (ChartOverviewPresentation, [AccountTransaction]) -> Content

    /// 创建周期查询。
    ///
    /// - Parameters:
    ///   - period: 当前周、月或年周期。
    ///   - entryType: 要统计的收支类型。
    ///   - anchorDate: 已选定的周期日期；为空时按真实流水推算初始周期。
    ///   - now: 推算初始周期时的当前日期。
    ///   - calendar: 提供时区和周起始规则的日历。
    ///   - locale: 图表使用的语言环境。
    ///   - currencyCode: 金额展示使用的账本币种。
    ///   - catalog: 分类目录。
    ///   - content: 内容；第二个参数是当前周期内所选类型的原始流水，分类明细用它列出每一笔。
    init(
        period: ChartPeriod,
        entryType: BookkeepingEntryType,
        anchorDate: Date?,
        now: Date = .now,
        calendar: Calendar,
        locale: Locale,
        currencyCode: String,
        catalog: BookkeepingCategoryCatalog,
        @ViewBuilder content: @escaping (ChartOverviewPresentation, [AccountTransaction]) -> Content
    ) {
        self.period = period
        self.entryType = entryType
        self.anchorDate = anchorDate
        self.now = now
        self.calendar = calendar
        self.locale = locale
        self.currencyCode = currencyCode
        self.catalog = catalog
        self.content = content
        // 已选定日期时不需要推算初始周期，三条查询换成什么也不读的版本
        var descriptors = ChartOverviewPresentation.InitialAnchorDescriptors.matchingNothing
        if anchorDate == nil,
           let initialDescriptors = ChartOverviewPresentation.initialAnchorDescriptors(
               entryType: entryType,
               now: now,
               calendar: calendar,
               locale: locale
           ) {
            descriptors = initialDescriptors
        }
        _currentMonthEntries = Query(descriptors.currentMonth)
        _latestEntryBefore = Query(descriptors.latestBefore)
        _earliestEntryAfter = Query(descriptors.earliestAfter)
    }

    var body: some View {
        let resolvedAnchorDate = anchorDate ?? ChartOverviewPresentation.initialAnchorDate(
            currentMonthHasEntries: !currentMonthEntries.isEmpty,
            latestDayBefore: latestEntryBefore.first?.transactionDay,
            earliestDayAfter: earliestEntryAfter.first?.transactionDay,
            now: now,
            calendar: calendar,
            locale: locale
        )
        ChartPeriodRangeQuery(
            period: period,
            entryType: entryType,
            anchorDate: resolvedAnchorDate,
            calendar: calendar,
            locale: locale,
            currencyCode: currencyCode,
            catalog: catalog,
            content: content
        )
    }
}

/// 按已确定的周期日期只读取这个周期内所选类型的流水，并生成图表投影。
private struct ChartPeriodRangeQuery<Content: View>: View {
    /// 当前周期内所选类型的收支。
    @Query private var transactions: [AccountTransaction]

    /// 当前周、月或年周期。
    private let period: ChartPeriod

    /// 要统计的收支类型。
    private let entryType: BookkeepingEntryType

    /// 定位周期的日期。
    private let anchorDate: Date

    /// 提供时区和周起始规则的日历。
    private let calendar: Calendar

    /// 图表使用的语言环境。
    private let locale: Locale

    /// 金额展示使用的账本币种。
    private let currencyCode: String

    /// 分类目录。
    private let catalog: BookkeepingCategoryCatalog

    /// 用投影和原始流水生成内容。
    private let content: (ChartOverviewPresentation, [AccountTransaction]) -> Content

    /// 按周期范围建立查询。
    init(
        period: ChartPeriod,
        entryType: BookkeepingEntryType,
        anchorDate: Date,
        calendar: Calendar,
        locale: Locale,
        currencyCode: String,
        catalog: BookkeepingCategoryCatalog,
        content: @escaping (ChartOverviewPresentation, [AccountTransaction]) -> Content
    ) {
        self.period = period
        self.entryType = entryType
        self.anchorDate = anchorDate
        self.calendar = calendar
        self.locale = locale
        self.currencyCode = currencyCode
        self.catalog = catalog
        self.content = content
        _transactions = Query(ChartOverviewPresentation.descriptor(
            period: period,
            entryType: entryType,
            anchorDate: anchorDate,
            calendar: calendar,
            locale: locale
        ))
    }

    var body: some View {
        content(
            ChartOverviewPresentation(
                period: period,
                entryType: entryType,
                anchorDate: anchorDate,
                transactions: transactions,
                calendar: calendar,
                locale: locale,
                currencyCode: currencyCode,
                catalog: catalog
            ),
            transactions
        )
    }
}

/// 账本里还没有任何收支时的图表空状态，引导用户去记第一笔。
private struct ChartEmptyState: View {
    @Environment(\.locale) private var locale

    /// 点击"记一笔"的回调。
    let onAddEntry: () -> Void

    var body: some View {
        ContentUnavailableView {
            // 与首页、账单空状态一致的排版，图标换成手绘趋势图。
            Label {
                Text(AccountLocalization.string("chart.empty.title", locale: locale))
            } icon: {
                HandDrawnTrendIllustration()
            }
        } description: {
            Text(AccountLocalization.string("chart.empty.message", locale: locale))
        } actions: {
            Button(action: onAddEntry) {
                Label(AccountLocalization.string("expense.entry.action", locale: locale), systemImage: "plus")
            }
            .accessibilityIdentifier("chart-empty-add")
        }
        // 先声明为容器，空状态的标识才不会覆盖内部「记一笔」按钮的标识。
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chart-empty")
    }
}

/// 图表页顶部的两组切换：左边是较大的"支出 / 收入"，右边是较小的"周 / 月 / 年"。
///
/// 两组用字号区分主次并排成一行；辅助功能字号等放不下的情况改为上下两行。
struct ChartFilterSwitches: View {
    /// 当前选中的收支类型。
    @Binding var entryType: BookkeepingEntryType

    /// 当前选中的图表周期。
    @Binding var period: ChartPeriod

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                ChartEntryTypePicker(selection: $entryType)
                Spacer(minLength: 12)
                ChartPeriodPicker(selection: $period)
            }
            VStack(alignment: .leading, spacing: 0) {
                ChartEntryTypePicker(selection: $entryType)
                ChartPeriodPicker(selection: $period)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 图表页顶部的支出、收入切换。
struct ChartEntryTypePicker: View {
    @Environment(\.locale) private var locale

    /// 当前选中的收支类型。
    @Binding var selection: BookkeepingEntryType

    var body: some View {
        LedgerSwitch(
            label: AccountLocalization.string("bookkeeping.entry.type", locale: locale),
            selection: $selection,
            options: BookkeepingEntryType.ledgerSwitchOptions(
                identifier: "chart-entry-type-picker",
                locale: locale
            )
        )
    }
}

/// 图表页顶部的周、月、年切换。
struct ChartPeriodPicker: View {
    @Environment(\.locale) private var locale

    /// 当前选中的图表周期。
    @Binding var selection: ChartPeriod

    var body: some View {
        LedgerSwitch(
            label: AccountLocalization.string("chart.period.accessibility", locale: locale),
            selection: $selection,
            options: ChartPeriod.allCases.map {
                .init(
                    value: $0,
                    title: $0.title(locale: locale),
                    identifier: "chart-period-picker-\($0.rawValue)"
                )
            },
            size: .compact
        )
    }
}

/// 图表时间切换控制，左右按钮按当前周、月或年移动。
struct ChartTimeSelector: View {
    @Environment(\.locale) private var locale

    /// 当前周期的完整展示投影。
    let chart: ChartOverviewPresentation

    /// 向前移动一个周期的回调。
    let onSelectPrevious: () -> Void

    /// 向后移动一个周期的回调。
    let onSelectNext: () -> Void

    /// 月视图下直接打开月份选择器的回调。
    let onSelectMonth: () -> Void

    /// 是否放在导航栏中间：左右箭头紧挨着标题，不撑满整行，周标题用短的。
    var isInNavigationBar = false

    var body: some View {
        HStack(spacing: isInNavigationBar ? 0 : 8) {
            Button(action: onSelectPrevious) {
                arrow("chevron.left")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                Text(AccountLocalization.string("chart.time.previous", locale: locale))
            )

            timeLabel

            Button(action: onSelectNext) {
                arrow("chevron.right")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                Text(AccountLocalization.string("chart.time.next", locale: locale))
            )
        }
        .foregroundStyle(.primary)
    }

    /// 左右箭头；导航栏里窄一点，给标题留地方。
    private func arrow(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(isInNavigationBar ? .subheadline.weight(.semibold) : .body)
            .frame(width: isInNavigationBar ? 36 : 44, height: 44)
            .contentShape(Rectangle())
    }

    /// 标题占多宽：导航栏里跟着文字走，页面里撑满两个箭头之间。
    private var labelMaxWidth: CGFloat? { isInNavigationBar ? nil : .infinity }

    /// 月视图允许直接选择月份，周和年保持只读范围标题。
    @ViewBuilder
    private var timeLabel: some View {
        if chart.period == .month {
            Button(action: onSelectMonth) {
                HStack(spacing: 6) {
                    periodTitle
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: labelMaxWidth, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(periodAccessibilityLabel))
            .accessibilityIdentifier("chart-time-selector")
        } else {
            periodTitle
                .frame(maxWidth: labelMaxWidth, minHeight: 44)
                .accessibilityLabel(Text(periodAccessibilityLabel))
                .accessibilityIdentifier("chart-time-selector")
        }
    }

    /// 当前周范围、月份或年份标题。
    private var periodTitle: some View {
        Text(isInNavigationBar ? chart.formattedShortPeriod : chart.formattedPeriod)
            .font(.system(.headline, design: .serif))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    /// 当前周期标题的完整辅助功能播报文本。
    private var periodAccessibilityLabel: String {
        AccountLocalization.formatted(
            "chart.time.selector.accessibility",
            value: chart.formattedPeriod,
            locale: locale
        )
    }
}

/// 趋势卡片顶部的收支摘要，突出总额，笔数作为次级信息。
///
/// 没选中时写整个周期的总额和笔数；在趋势图上点按或滑动选中某一天（年视图为某个月）后，
/// 标题换成那天的完整日期，金额和笔数换成那天的，与余额走势选中某天时换掉上方金额一致。
private struct ChartSummaryHeader: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 当前周期的完整展示投影。
    let chart: ChartOverviewPresentation

    /// 趋势图上的选中状态；只有这里和选中层读它，选中变化时折线不重画。
    let selection: ChartTrendSelection

    var body: some View {
        let selected = chart.point(bucketValue: selection.bucketValue)
        let title = selected?.formattedDetailLabel
            ?? AccountLocalization.string(chart.totalTitleLocalizationKey, locale: locale)
        let amount = selected?.formattedAmount ?? formattedTotal
        let countValue = selected?.transactionCount ?? chart.transactionCount
        let count = countValue.formatted(.number.locale(locale))
        let recordsTitle = AccountLocalization.string("chart.summary.records", locale: locale)

        // 标题、金额、笔数写成一行，把高度留给下面；大字号一行放不下时分行写
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            // 标题和金额都压在一行内，选中前后卡片高度不变
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(amount)
                .font(.system(.title2, design: .serif, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .layoutPriority(1)
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            Text(AccountLocalization.formatted(
                countValue == 1 ? "chart.summary.count.one" : "chart.summary.count",
                value: count,
                locale: locale
            ))
            .font(.system(.footnote, design: .serif).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text([
            AccountLocalization.string(chart.summaryTitleLocalizationKey, locale: locale),
            title,
            amount,
            recordsTitle,
            count
        ].joined(separator: ", ")))
        .accessibilityIdentifier("chart-summary-card")
    }

    /// 当前周期收支总额的本地化货币金额。
    private var formattedTotal: String {
        chart.totalAmount.formattedCurrency(locale: locale, currencyCode: currencyCode)
    }
}

/// 将当前周期总额与收支趋势合并展示；没有对应流水的时间桶仍按零绘制。
private struct ChartTrendCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.appSkin) private var skin
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 当前周期的完整展示投影。
    let chart: ChartOverviewPresentation

    /// 趋势图上选中的时间桶；这一层只把它交给摘要和选中层，自己不读，选中变化时整张卡片不用重算。
    @State private var selection = ChartTrendSelection()

    /// 折线那一段的高度：趋势只需看出起伏，矮一些让下面的分类排行在首屏露出来。
    private static let plotHeight: CGFloat = 80

    /// 图里一行小字占的高度，跟着字号走：最高那天上面写金额、底下写日期各占一行。
    @ScaledMetric(relativeTo: .caption2) private var labelHeight: CGFloat = 16

    /// 整张图的高度；没有记录时也占这么高，切换周期时卡片不跳。
    private var chartHeight: CGFloat { Self.plotHeight + labelHeight * 2 }

    /// 框上挂哪个皮肤的装饰；无障碍大字号下上面的切换会换行、没有空当，和首页一样不挂。
    private var boxSkin: AppSkin? { dynamicTypeSize.isAccessibilitySize ? nil : skin }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ChartSummaryHeader(chart: chart, selection: selection)

            if chart.transactionCount == 0 {
                // 当前周期没有记录：不画一张全是零的折线。
                Text(AccountLocalization.string("category.ranking.empty", locale: locale))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: chartHeight)
                    .accessibilityIdentifier("chart-period-empty")
            } else {
                trendChart
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            HandDrawnBox(cornerRadius: 22, seed: 5)
                .stroke(
                    Color.primary.opacity(0.85),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                )
        }
        // 有皮肤时框顶放装饰；框底不挂东西，下面紧挨着分类统计
        .skinBoxDecoration(boxSkin, showsBottom: false, placement: .chartsTrend)
        .padding(.top, SkinDecorationLayout.topGap(boxSkin))
        // 换了周期、时间、收支类型或流水变了以后，旧的选中点可能不在新的折线上，统一清掉。
        // 时间桶和金额都在 points 里，周期和时间变了桶就变，流水变了金额就变；
        // 收支两边金额恰好相同（例如全是零）时 points 不变，所以收支类型单独看。
        .onChange(of: chart.points) { _, _ in
            selection.bucketValue = nil
        }
        .onChange(of: chart.entryType) { _, _ in
            selection.bucketValue = nil
        }
    }

    /// 当前周期的收支折线。
    ///
    /// 折线和数据点不读选中状态；选中的竖线和圆点画在单独的一层（`ChartTrendSelectionLayer`），换一个点时只重画那一层。
    /// 最高的一天画到顶，特别大的那天断开画，见 `ChartTrendScale`。
    private var trendChart: some View {
        let scale = ChartTrendScale(points: chart.points)
        return Chart(chart.points) { point in
            LineMark(
                x: .value(
                    AccountLocalization.string("chart.axis.period", locale: locale),
                    point.formattedLabel
                ),
                y: .value(
                    chart.entryType.localizedTitle(locale: locale),
                    scale.plottedAmount(of: point)
                )
            )
            .foregroundStyle(Color.accentColor)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.linear)
            .accessibilityHidden(true)

            // 一个月三十来个点挤在一起，只留线；周和年点少，标出来好找
            if chart.period != .month {
                PointMark(
                    x: .value(
                        AccountLocalization.string("chart.axis.period", locale: locale),
                        point.formattedLabel
                    ),
                    y: .value(
                        chart.entryType.localizedTitle(locale: locale),
                        scale.plottedAmount(of: point)
                    )
                )
                .foregroundStyle(Color.accentColor)
                .symbolSize(16)
                // 读屏改由选中层整体播报，上下轻扫逐点查看，不再一个点一个元素
                .accessibilityHidden(true)
            }
        }
        .chartYScale(domain: scale.domain(headroom: labelHeight / Self.plotHeight))
        // 不写刻度：最高那天旁边有金额，点哪天上面换成哪天的，省下左边一列
        .chartYAxis {
            AxisMarks(values: [0.0]) { _ in
                // 底线压到和账本横线一样淡，让墨色折线成为唯一的重笔。
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .foregroundStyle(Color.primary.opacity(0.14))
            }
        }
        .chartXAxis {
            AxisMarks(values: xAxisLabelValues) { value in
                AxisValueLabel(
                    centered: false,
                    collisionResolution: .greedy(minimumSpacing: 8)
                ) {
                    if let label = value.as(String.self) {
                        Text(label)
                            .font(.system(.caption2, design: .serif).monospacedDigit())
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let plotFrame = proxy.plotFrame.map({ geometry[$0] }) {
                    ChartTrendPeakLayer(
                        chart: chart,
                        scale: scale,
                        proxy: proxy,
                        plotFrame: plotFrame,
                        selection: selection
                    )
                    ChartTrendSelectionLayer(
                        chart: chart,
                        scale: scale,
                        proxy: proxy,
                        plotFrame: plotFrame,
                        selection: selection,
                        accessibilityTitle: AccountLocalization.string(
                            chart.chartTitleLocalizationKey,
                            locale: locale
                        )
                    )
                }
            }
        }
        .frame(height: chartHeight)
        // 图里有可调节的读屏元素，先声明为容器再加标识，避免标识盖掉里面的元素
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chart-\(chart.entryType.rawValue)-\(chart.period.rawValue)")
    }

    /// 月视图先减少日期刻度，其余周期由系统按实际标签宽度避让；折线仍使用全部数据点。
    private var xAxisLabelValues: [String] {
        chart.period == .month
            ? chart.monthlyXAxisLabelValues
            : chart.points.map(\.formattedLabel)
    }

}

/// 收支趋势图上选中的那一天（年视图为那个月）。
///
/// 放在可观察对象里而不是 `@State` 绑定：只有读了它的摘要和选中层会跟着刷新，折线本身不受影响。
@Observable
final class ChartTrendSelection {
    /// 选中的时间桶，日为 `YYYYMMDD`、月为 `YYYYMM`；没选中时为 `nil`。
    var bucketValue: Int?

    /// 是否正在左右滑动查看；滑动中逐点切换不震动。
    var isScrubbing = false
}

/// 盖在折线上的一层：最高那天旁边写金额；特别大的那天把线断开一小截，说明它没有按比例画。
private struct ChartTrendPeakLayer: View {
    /// 当前周期的完整展示投影。
    let chart: ChartOverviewPresentation

    /// 纵向比例，决定哪天断开、哪天写金额。
    let scale: ChartTrendScale

    /// 图表坐标换算。
    let proxy: ChartProxy

    /// 绘图区在这一层里的位置和大小。
    let plotFrame: CGRect

    /// 选中状态；正选中的那天金额已经写在上面，这里不再重复。
    let selection: ChartTrendSelection

    var body: some View {
        // 在画布外面读：画布里读的变化不一定会触发重画
        let selectedBucket = selection.bucketValue
        Canvas { context, _ in
            for bucket in scale.cutBuckets {
                guard let center = position(ofBucket: bucket) else { continue }
                drawCut(in: context, below: center)
            }
            // 从大到小写，写不下的那个不写；断口还在，点一下就能看到金额
            var written: [CGRect] = []
            for bucket in scale.labeledBuckets {
                guard let point = chart.point(bucketValue: bucket), let center = position(ofBucket: bucket) else { continue }
                context.fill(
                    Path(ellipseIn: CGRect(x: center.x - 2.6, y: center.y - 2.6, width: 5.2, height: 5.2)),
                    with: .color(.accentColor)
                )
                guard bucket != selectedBucket else { continue }
                let label = context.resolve(
                    Text(verbatim: "\(point.formattedLabel) · \(point.formattedAmount)")
                        .font(.system(.caption2, design: .serif).monospacedDigit())
                        .foregroundStyle(Color.primary)
                )
                let size = label.measure(in: CGSize(width: plotFrame.width, height: .greatestFiniteMagnitude))
                let x = min(max(center.x - size.width / 2, plotFrame.minX), plotFrame.maxX - size.width)
                let frame = CGRect(x: x, y: center.y - 3 - size.height, width: size.width, height: size.height)
                guard !written.contains(where: { $0.insetBy(dx: -8, dy: 0).intersects(frame) }) else { continue }
                context.draw(label, in: frame)
                written.append(frame)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 一个时间桶画在这一层里的位置。
    private func position(ofBucket bucket: Int) -> CGPoint? {
        guard let point = chart.point(bucketValue: bucket),
              let x = proxy.position(forX: point.formattedLabel),
              let y = proxy.position(forY: scale.plottedAmount(of: point))
        else { return nil }
        return CGPoint(x: plotFrame.minX + x, y: plotFrame.minY + y)
    }

    /// 在顶点下面把线断开：先用纸色斜着擦掉一截，再在两边各画一短划。
    ///
    /// - Parameters:
    ///   - context: 画布。
    ///   - center: 顶点的位置。
    private func drawCut(in context: GraphicsContext, below center: CGPoint) {
        /// 顶点下面 `offset` 处的一道斜线，左低右高。
        func slash(_ offset: CGFloat, halfWidth: CGFloat) -> Path {
            Path { path in
                path.move(to: CGPoint(x: center.x - halfWidth, y: center.y + offset + 2.6))
                path.addLine(to: CGPoint(x: center.x + halfWidth, y: center.y + offset - 2.6))
            }
        }

        context.stroke(slash(11, halfWidth: 10), with: .color(Color(.paperBackground)), style: StrokeStyle(lineWidth: 5))
        for offset in [8.0, 14.0] {
            context.stroke(
                slash(offset, halfWidth: 8),
                with: .color(.primary),
                style: StrokeStyle(lineWidth: 1.2, lineCap: .round)
            )
        }
    }
}

/// 盖在收支趋势图上的一层：画选中点的竖线和圆点，接点按、左右滑动和读屏的上下轻扫。
///
/// 手势和画法与余额走势的选中层（`BalanceTrendSelectionLayer`）一致；
/// 不同的是横轴是按标题排开的分类轴，找最近的点时比较每个点在屏幕上的横坐标。
private struct ChartTrendSelectionLayer: View {
    /// 点按已选中的点附近多远算「点在它上面」：手指宽度左右，点中就收起选中。
    private static let deselectTolerance: CGFloat = 22

    /// 当前周期的完整展示投影。
    let chart: ChartOverviewPresentation

    /// 纵向比例；断开画的那天圆点也停在顶上。
    let scale: ChartTrendScale

    /// 图表坐标换算。
    let proxy: ChartProxy

    /// 绘图区在这一层里的位置和大小。
    let plotFrame: CGRect

    /// 选中状态。
    let selection: ChartTrendSelection

    /// 读屏念的图表名称，例如「每日支出」「每月收入」。
    let accessibilityTitle: String

    var body: some View {
        let selected = chart.point(bucketValue: selection.bucketValue)

        Rectangle()
            .fill(.clear)
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { value in
                    toggleSelection(atPlotX: value.location.x - plotFrame.minX)
                }
            )
            .gesture(
                HorizontalScrubGesture(
                    onChanged: { location in
                        if !selection.isScrubbing { selection.isScrubbing = true }
                        select(atPlotX: location.x - plotFrame.minX)
                    },
                    // 松手后停在最后看的那个点，金额留在上方方便细看；点一下那个点收起
                    onEnded: { selection.isScrubbing = false }
                )
            )
            .overlay {
                if let selected {
                    marker(for: selected)
                        .allowsHitTesting(false)
                }
            }
            // 点按换一个点震一下；滑动时只在开始那一下震，逐点划过不震
            .appHaptic(.selection, trigger: selection.bucketValue) { _, bucketValue in
                bucketValue != nil && !selection.isScrubbing
            }
            .appHaptic(.selection, trigger: selection.isScrubbing) { _, isScrubbing in isScrubbing }
            // 读屏：整张图是一个可调节的元素，上下轻扫逐点查看，上方摘要跟着变
            .accessibilityElement()
            .accessibilityLabel(accessibilityTitle)
            .accessibilityValue(spokenValue(for: selected))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    selection.bucketValue = chart.point(steppingFrom: selection.bucketValue, by: 1)?.bucketValue
                case .decrement:
                    selection.bucketValue = chart.point(steppingFrom: selection.bucketValue, by: -1)?.bucketValue
                @unknown default:
                    break
                }
            }
    }

    /// 选中点的竖线和圆点，样式与余额走势相同。
    ///
    /// - Parameter point: 选中的点。
    @ViewBuilder
    private func marker(for point: ChartPointPresentation) -> some View {
        if let x = plotX(of: point), let y = proxy.position(forY: scale.plottedAmount(of: point)) {
            let center = CGPoint(x: plotFrame.minX + x, y: plotFrame.minY + y)
            // 竖线只画到折线能到的最高处，不穿过上面写的金额
            let lineTop = plotFrame.minY + (proxy.position(forY: scale.top) ?? 0)
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: center.x, y: lineTop))
                    path.addLine(to: CGPoint(x: center.x, y: plotFrame.maxY))
                }
                .stroke(Color.primary.opacity(0.35), style: StrokeStyle(lineWidth: 1, lineCap: .round))

                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 8, height: 8)
                    .position(center)
            }
        }
    }

    /// 点按：点在已选中的点上收起选中，点别处换成离点按处最近的点。
    ///
    /// - Parameter x: 点按处在绘图区里的横坐标。
    private func toggleSelection(atPlotX x: CGFloat) {
        let bucketValue = chart.bucketValue(
            afterTapAtX: x,
            selectedBucketValue: selection.bucketValue,
            tolerance: Self.deselectTolerance,
            position: { plotX(of: $0) }
        )
        if bucketValue != selection.bucketValue {
            selection.bucketValue = bucketValue
        }
    }

    /// 选中横坐标处最近的点；手指滑出绘图区两端时停在第一个或最后一个点。
    ///
    /// - Parameter x: 在绘图区里的横坐标。
    private func select(atPlotX x: CGFloat) {
        guard let point = chart.point(nearestX: x, position: { plotX(of: $0) }),
              point.bucketValue != selection.bucketValue
        else { return }
        selection.bucketValue = point.bucketValue
    }

    /// 某个点在绘图区里的横坐标；分类轴上是这个点所在那一格的中线。
    ///
    /// - Parameter point: 图表上的点。
    private func plotX(of point: ChartPointPresentation) -> CGFloat? {
        proxy.position(forX: point.formattedLabel)
    }

    /// 读屏念的当前值：选中时念完整日期和金额，没选中时念当前周期。
    ///
    /// - Parameter point: 选中的点；没选中时为 `nil`。
    private func spokenValue(for point: ChartPointPresentation?) -> String {
        guard let point else { return chart.formattedPeriod }
        return [point.formattedDetailLabel, point.formattedAmount].joined(separator: ", ")
    }
}

extension Decimal {
    /// 将精确金额转换为图表绘制所需的 Double；金额本身仍以 Decimal 保存和展示。收支趋势和余额走势共用。
    var doubleValue: Double {
        NSDecimalNumber(decimal: self).doubleValue
    }
}

#Preview {
    NavigationStack {
        ChartView()
            .navigationDestination(for: ChartsRoute.self) { $0.destination }
    }
    .modelContainer(
        for: [Account.self, AccountTransaction.self, BookkeepingPreference.self],
        inMemory: true
    )
}

#if DEBUG
#Preview("Spending trend · populated") {
    if let container = try? HomeDesignPreviewData.makeContainer() {
        NavigationStack {
            ChartView()
                .navigationDestination(for: ChartsRoute.self) { $0.destination }
        }
        .modelContainer(container)
        .environment(\.locale, Locale(identifier: "zh-Hans"))
    }
}
#endif
