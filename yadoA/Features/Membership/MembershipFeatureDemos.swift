import SwiftUI

// 会员功能演示：每个功能一段，用真组件塞示例数据，自己动起来。
// 动画由 `.task` 里的循环推进，弹层关掉或换成会员页时任务取消、循环停下；开了「减弱动态效果」时直接停在演示完的样子。

// MARK: - 分类统计

/// 分类统计的演示：图表页那张环形图卡片，“手指”依次点前三个分类的图例，圆心换成这一类的金额，最后点回总额。
struct CategoryBreakdownFeatureDemo: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 当前选中的分类；nil 时圆心写总额。
    @State private var selectedID: String?

    @State private var tap = FeatureDemoTap()

    var body: some View {
        let items = MembershipFeatureSamples.expenseCategories(locale: locale, currencyCode: currencyCode)
        FeatureDemoFrame(seed: 9, drawsBox: false, tap: tap) {
            CategoryBreakdownCard(
                items: items,
                totalTitleKey: "chart.summary.total",
                isCompact: true,
                demoSelectionID: selectedID
            )
        }
        .task { await play(items) }
    }

    /// 一轮：停一下，依次点前三类，再点一次最后那类回到总额，循环。
    private func play(_ items: [CategoryRankingItem]) async {
        let ids = CategoryBreakdownPresentation(items: items, locale: locale).segments.prefix(3).map(\.id)
        guard let lastID = ids.last else { return }
        guard !reduceMotion else {
            selectedID = ids.first
            return
        }
        while await featureDemoPause(1.2) {
            for id in ids {
                tap.press(legendTarget(id))
                guard await featureDemoPause(0.15) else { return }
                selectedID = id
                guard await featureDemoPause(1.5) else { return }
            }
            tap.press(legendTarget(lastID))
            guard await featureDemoPause(0.15) else { return }
            selectedID = nil
            guard await featureDemoPause(0.6) else { return }
        }
    }

    /// 图例那一行的“手指”目标，和 `ShareDonutBreakdown` 登记的一致。
    private func legendTarget(_ id: String) -> String {
        "category-breakdown-legend-\(id)"
    }
}

// MARK: - 资产分析

/// 资产分析的演示：「净资产 / 资产 / 负债」自己轮着切，走势跟着重画；净资产下面是资产负债率，资产、负债下面是按账户的排行。
struct AssetAnalysisFeatureDemo: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 当前 tab。
    @State private var metric: NetWorthTrendMetric = .netAssets

    @State private var tap = FeatureDemoTap()

    var body: some View {
        FeatureDemoFrame(seed: 41, tap: tap) {
            VStack(alignment: .leading, spacing: 14) {
                LedgerSwitch(
                    label: AccountLocalization.string("account.analysis.tab.accessibility", locale: locale),
                    selection: $metric,
                    options: NetWorthTrendMetric.allCases.map {
                        .init(value: $0, title: $0.title(locale: locale), identifier: tabTarget($0))
                    }
                )
                .frame(maxWidth: .infinity)

                BalanceTrendPanel(
                    title: metric.title(locale: locale),
                    series: MembershipFeatureSamples.netWorthTrend(metric, calendar: calendar, currencyCode: currencyCode),
                    chartHeight: 96
                ) {
                    EmptyView()
                }

                // 三块叠在一起只换透明度，高度按最高的那块定，切 tab 时弹层不跟着变高变矮
                ZStack(alignment: .topLeading) {
                    DebtRatioCard(
                        analysis: AssetAnalysisPresentation(
                            assets: MembershipFeatureSamples.amount(MembershipFeatureSamples.assetsTotal, currencyCode: currencyCode),
                            liabilities: MembershipFeatureSamples.amount(MembershipFeatureSamples.liabilitiesTotal, currencyCode: currencyCode)
                        ),
                        isEmbedded: true
                    )
                    .opacity(metric == .netAssets ? 1 : 0)
                    ranking(.assets)
                        .opacity(metric == .assets ? 1 : 0)
                    ranking(.liabilities)
                        .opacity(metric == .liabilities ? 1 : 0)
                }
                .padding(.top, 4)
                .animation(.easeInOut(duration: 0.25), value: metric)
            }
        }
        .task { await play() }
    }

    /// 资产或负债按账户的排行：和资产分析页一样，名称、占比、金额，下面一道比例线。
    private func ranking(_ side: NetWorthTrendMetric) -> some View {
        let rows = MembershipFeatureSamples.accountRanking(side)
        let total = side == .liabilities ? MembershipFeatureSamples.liabilitiesTotal : MembershipFeatureSamples.assetsTotal
        let maximum = rows.first.map { NSDecimalNumber(decimal: $0.amount / total).doubleValue } ?? 1
        return VStack(alignment: .leading, spacing: 12) {
            Text(AccountLocalization.string(
                side == .liabilities ? "account.analysis.ranking.liabilities" : "account.analysis.ranking.assets",
                locale: locale
            ))
            .font(.system(.headline, design: .serif))
            .ledgerHeadingRule(seed: 47)

            ForEach(rows, id: \.type) { row in
                let share = NSDecimalNumber(decimal: row.amount / total).doubleValue
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(row.type.title(locale: locale))
                            .font(.subheadline.weight(.medium))
                        Text(share.formatted(.percent.precision(.fractionLength(1)).locale(locale)))
                            .font(.system(.caption, design: .serif).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(
                            MembershipFeatureSamples.amount(row.amount, currencyCode: currencyCode)
                                .formattedCurrency(locale: locale, currencyCode: currencyCode)
                        )
                        .font(.system(.subheadline, design: .serif).monospacedDigit())
                        .amountTone(side == .liabilities ? .negative : .neutral)
                    }
                    LedgerRankingBar(value: min(share / maximum, 1), seed: row.type.rawValue.handDrawnSeed)
                }
            }
        }
    }

    /// 一轮：每个 tab 停 2.8 秒，“手指”点下一个 tab，循环。
    private func play() async {
        guard !reduceMotion else { return }
        let order: [NetWorthTrendMetric] = [.assets, .liabilities, .netAssets]
        while !Task.isCancelled {
            for next in order {
                guard await featureDemoPause(2.8) else { return }
                tap.press(tabTarget(next))
                guard await featureDemoPause(0.15) else { return }
                metric = next
            }
        }
    }

    /// tab 的“手指”目标，同时是这个选项的自动化标识。
    private func tabTarget(_ metric: NetWorthTrendMetric) -> String {
        "membership-preview-asset-tab-\(metric.rawValue)"
    }
}

// MARK: - 订阅页、周期记账

/// 订阅页日历的演示：顶部「概览 | 日历」停在日历，下面是本月月历，“手指”依次点两个有扣费的日子，再点回今天，循环。
///
/// 概览人人都有，演示只讲会员才有的月历；免费版上限写在要点里。
struct SubscriptionsFeatureDemo: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 月历选中的日子 `YYYYMMDD`；为 nil 时选今天。
    @State private var selectedDay: Int?

    @State private var tap = FeatureDemoTap()

    var body: some View {
        let sample = MembershipFeatureSamples.subscriptionPage(locale: locale, calendar: calendar, currencyCode: currencyCode)
        FeatureDemoFrame(seed: 43, tap: tap) {
            VStack(spacing: 12) {
                LedgerSwitch(
                    label: text("subscription.mode.accessibility"),
                    selection: .constant(UserSubscriptionPageMode.calendar),
                    options: UserSubscriptionPageMode.allCases.map {
                        .init(value: $0, title: text($0.titleKey), identifier: modeTarget($0))
                    }
                )
                .frame(maxWidth: .infinity)

                UserSubscriptionCalendarGridView(
                    presentation: sample.month,
                    selectedTransactionDay: selectedDay ?? sample.month.defaultSelectedTransactionDay(today: sample.today),
                    onSelectDay: { _ in }
                )
            }
        }
        .task { await play(sample) }
    }

    /// 一轮：依次点两个有扣费的日子，再点回今天，循环。
    private func play(_ sample: MembershipFeatureSamples.SubscriptionPageSample) async {
        guard !reduceMotion else { return }
        let todayCell = sample.month.days.first { $0.isToday }
        while await featureDemoPause(1.2) {
            for cell in sample.tappedDays {
                tap.press("subscription-calendar-day-\(cell.day)")
                guard await featureDemoPause(0.15) else { return }
                selectedDay = cell.transactionDay
                guard await featureDemoPause(1.5) else { return }
            }
            if let todayCell {
                tap.press("subscription-calendar-day-\(todayCell.day)")
                guard await featureDemoPause(0.15) else { return }
            }
            selectedDay = nil
            guard await featureDemoPause(0.6) else { return }
        }
    }

    /// 「概览 / 日历」的“手指”目标，同时是这个选项的自动化标识。
    private func modeTarget(_ mode: UserSubscriptionPageMode) -> String {
        "membership-preview-subscription-mode-\(mode.rawValue)"
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 周期记账不限条数的演示：规则一条条写上来，第 3 条后面一道「免费版到这里」，后面照样继续写。
struct RecurringRulesFeatureDemo: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 已经写上来几条。
    @State private var shownCount = 0

    var body: some View {
        let rows = MembershipFeatureSamples.recurringRules(locale: locale, calendar: calendar, currencyCode: currencyCode)
        FeatureDemoFrame(seed: 47, tap: FeatureDemoTap()) {
            VStack(alignment: .leading, spacing: 0) {
                Text(AccountLocalization.string("recurring.title", locale: locale))
                    .font(.system(.headline, design: .serif))
                    .ledgerHeadingRule(seed: 19)
                    .padding(.bottom, 4)

                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    VStack(spacing: 0) {
                        if index == MembershipLimits.freeRecurringRules {
                            FeatureDemoLimitLine(seed: 130)
                                .opacity(shownCount > index ? 1 : 0)
                        } else if index > 0 {
                            HandDrawnRule(seed: 400 &+ UInt64(index))
                                .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                                .frame(height: 3)
                                .opacity(shownCount > index ? 1 : 0)
                        }
                        RecurringRuleRow(row: row)
                            .padding(.vertical, 6)
                            .opacity(shownCount > index ? 1 : 0)
                            .offset(y: shownCount > index ? 0 : 8)
                    }
                }
            }
        }
        .task { await playStacking(count: rows.count, limit: MembershipLimits.freeRecurringRules, shownCount: $shownCount, reduceMotion: reduceMotion) }
    }
}

/// 周期记账演示的一轮：一条条排上来，过了免费版上限多停一下，排满后停 2.6 秒收起，循环。
///
/// - Parameters:
///   - count: 一共几条。
///   - limit: 免费版上限。
///   - shownCount: 已经排上来几条。
///   - reduceMotion: 是否减弱动态效果；是的话直接全部排好。
private func playStacking(count: Int, limit: Int, shownCount: Binding<Int>, reduceMotion: Bool) async {
    guard !reduceMotion else {
        shownCount.wrappedValue = count
        return
    }
    while await featureDemoPause(0.5) {
        for index in 1 ... count {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { shownCount.wrappedValue = index }
            guard await featureDemoPause(index == limit ? 0.9 : 0.42) else { return }
        }
        guard await featureDemoPause(2.6) else { return }
        withAnimation(.easeOut(duration: 0.3)) { shownCount.wrappedValue = 0 }
    }
}

// MARK: - 分类预算

/// 分类预算的演示：三个分类各一条墨线，先是满的，再扣到各自花掉的地方；停一会儿「购物」又花一笔，线扣完、从头画出一截红的，循环。
struct CategoryBudgetsFeatureDemo: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 放到第几步：0 还没花，1 花到各自的位置，2 购物花超。
    @State private var step = 0

    /// 示例：分类、每月预算、两步各花了多少，按人民币写。
    private static let samples: [(category: ExpenseCategory, budget: Decimal, spent: [Decimal])] = [
        (.dining, 1_800, [0, 1_280, 1_280]),
        (.shopping, 1_000, [0, 760, 1_120]),
        (.transportation, 500, [0, 210, 210]),
    ]

    var body: some View {
        FeatureDemoFrame(seed: 61, tap: FeatureDemoTap()) {
            VStack(alignment: .leading, spacing: 0) {
                Text(AccountLocalization.string("budget.category.title", locale: locale))
                    .font(.system(.headline, design: .serif))
                ForEach(statuses) { status in
                    BudgetCategoryRow(category: status, currencyCode: currencyCode) {}
                }
            }
        }
        .task { await play() }
    }

    /// 这一步每个分类的样子，金额换成账本币种。
    private var statuses: [BudgetCategoryStatus] {
        Self.samples.map { sample in
            BudgetCategoryStatus(
                key: sample.category.rawValue,
                title: BookkeepingCategoryCatalog.presets
                    .resolvedItem(direction: .expense, key: sample.category.rawValue)
                    .title(locale: locale),
                budget: MembershipFeatureSamples.amount(sample.budget, currencyCode: currencyCode),
                spent: sample.spent[step] == 0
                    ? 0
                    : MembershipFeatureSamples.amount(sample.spent[step], currencyCode: currencyCode)
            )
        }
    }

    /// 循环播放；减弱动态效果时直接停在最后一步。
    private func play() async {
        guard !reduceMotion else {
            step = 2
            return
        }
        while await featureDemoPause(0.7) {
            withAnimation(.easeInOut(duration: 0.4)) { step = 1 }
            guard await featureDemoPause(1.8) else { return }
            withAnimation(.easeInOut(duration: 0.4)) { step = 2 }
            guard await featureDemoPause(2.6) else { return }
            withAnimation(.easeInOut(duration: 0.4)) { step = 0 }
        }
    }
}

// MARK: - 外币

/// 外币记账的演示：记账页的金额和币种按钮，“手指”点币种，金额换成美元、欧元、日元，下面一行跟着折算；
/// 每换一种就记下一笔，落进下面的列表（首页流水的样子，副行写原币金额，刚记的打红勾）。
struct ForeignCurrencyFeatureDemo: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 金额框里现在是第几笔。
    @State private var step = 0

    /// 已经记下几笔。
    @State private var recordedCount = 0

    /// 刚记下的那一笔，打红勾。
    @State private var markedID: UUID?

    /// 每次打勾的标识，同一行再记一次也重新播放。
    @State private var markToken: UUID?

    @State private var tap = FeatureDemoTap()

    var body: some View {
        let spends = MembershipFeatureSamples.foreignSpends(ledgerCurrencyCode: currencyCode, locale: locale)
        let current = spends[min(step, spends.count - 1)]
        FeatureDemoFrame(seed: 49, tap: tap) {
            VStack(spacing: 6) {
                Text(current.inputText(locale: locale))
                    .font(.system(.largeTitle, design: .serif, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity)

                HandDrawnRule(seed: 61)
                    .stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                    .frame(height: 3)

                EntryCurrencyControls(
                    mainCurrencyCode: currencyCode,
                    selection: ForeignCurrencySelection(currencyCode: current.currencyCode, rate: current.rate),
                    amount: current.amount,
                    identifierPrefix: "membership-preview",
                    onSelectCurrency: { _ in },
                    onUpdateRate: { _ in }
                )

                VStack(spacing: 0) {
                    ForEach(Array(spends.enumerated()), id: \.element.row.id) { index, spend in
                        VStack(spacing: 0) {
                            if index > 0 {
                                HandDrawnRule(seed: 600 &+ UInt64(index))
                                    .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                                    .frame(height: 3)
                            }
                            HomeOverviewRowContent(
                                row: spend.row,
                                mark: markedID == spend.row.id ? .added : nil,
                                markToken: markedID == spend.row.id ? markToken : nil
                            )
                            .padding(.vertical, 6)
                        }
                        .opacity(recordedCount > index ? 1 : 0)
                        .offset(y: recordedCount > index ? 0 : 8)
                    }
                }
                .padding(.top, 8)
            }
        }
        .task { await play(count: spends.count) }
    }

    /// 一轮：点币种 → 金额换成这一种 → 记下一笔，三种都记完后停 2.4 秒收起，循环。
    private func play(count: Int) async {
        guard !reduceMotion else {
            recordedCount = count
            return
        }
        while await featureDemoPause(0.8) {
            for index in 0 ..< count {
                tap.press("membership-preview-currency")
                guard await featureDemoPause(0.2) else { return }
                withAnimation(.snappy(duration: 0.3)) { step = index }
                guard await featureDemoPause(1.0) else { return }
                markedID = MembershipFeatureSamples.foreignSpends(ledgerCurrencyCode: currencyCode, locale: locale)[index].row.id
                markToken = UUID()
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { recordedCount = index + 1 }
                guard await featureDemoPause(1.4) else { return }
            }
            guard await featureDemoPause(2.4) else { return }
            markedID = nil
            withAnimation(.easeOut(duration: 0.3)) { recordedCount = 0 }
        }
    }
}

// MARK: - 年度报告

/// 年度报告的演示：「每个月」那排墨线柱，“手指”轮着点「收入 / 结余 / 支出」，柱子和上方的月均跟着换。
struct YearReportFeatureDemo: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 柱子看哪一项。
    @State private var metric: BillReportMetric = .expense

    @State private var tap = FeatureDemoTap()

    var body: some View {
        let year = calendar.component(.year, from: .now) - 1
        let months = MembershipFeatureSamples.yearReportMonths(year: year, currencyCode: currencyCode)
        let average = months.reduce(Decimal.zero) { $0 + metric.value(of: $1.totals) } / Decimal(months.count)
        let text = BillReportText(locale: locale, calendar: calendar, currencyCode: currencyCode)
        FeatureDemoFrame(seed: 53, tap: tap) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    Text(text.string("bill.report.months.title"))
                        .font(.system(.headline, design: .serif))
                    Spacer(minLength: 8)
                    BillReportMetricSwitch(metric: $metric, identifierPrefix: "membership-preview-year-metric")
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(text.format("bill.report.months.average", metric.title(locale: locale)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(text.money(average))
                        .font(.system(.title3, design: .serif, weight: .medium).monospacedDigit())
                        .contentTransition(.numericText())
                }

                BillReportMonthBars(
                    months: months,
                    metric: metric,
                    average: average,
                    selectedID: nil,
                    monthTitle: { text.monthTitle($0) },
                    amountText: { text.money($0) }
                )
            }
            .animation(.easeInOut(duration: 0.25), value: metric)
        }
        .task { await play() }
    }

    /// 一轮：每一项停 2.8 秒，“手指”点下一项，循环。
    private func play() async {
        guard !reduceMotion else { return }
        let order: [BillReportMetric] = [.income, .balance, .expense]
        while !Task.isCancelled {
            for next in order {
                guard await featureDemoPause(2.8) else { return }
                tap.press("membership-preview-year-metric-\(next.rawValue)")
                guard await featureDemoPause(0.15) else { return }
                metric = next
            }
        }
    }
}

// MARK: - 导出为 Excel

/// 导出为 Excel 的演示：一张表格文件，“手指”点「导出」后明细一行行写进表里（日期、类型、分类、金额），
/// 再点下面的「账户」页签换成账户表，停一会儿点回「明细」，从头再来。
///
/// 两张表叠在一起只换透明度，行也一直占着位置，演示弹层的高度不跟着跳。示例金额按账本币种换算取整，写成两位小数，和导出的表格一样。
struct ExcelExportFeatureDemo: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 表格里的两张表。
    enum Sheet: String, CaseIterable, Hashable {
        /// 明细表。
        case entries

        /// 账户表。
        case accounts

        /// 页签文字的本地化键，和导出文件里的表名一样。
        var titleKey: String { "excel_export.sheet.\(rawValue)" }
    }

    /// 明细表已经写上几行。
    @State private var shownCount = 0

    /// 现在看的是哪张表。
    @State private var sheet: Sheet = .entries

    @State private var tap = FeatureDemoTap()

    /// “手指”点的导出按钮。
    private static let exportTarget = "excel-export-demo-export"

    var body: some View {
        let sample = MembershipFeatureSamples.excelSheet(locale: locale, calendar: calendar, currencyCode: currencyCode)
        FeatureDemoFrame(seed: 59, tap: tap) {
            VStack(alignment: .leading, spacing: 12) {
                fileSlip(sample.fileName)

                ZStack(alignment: .topLeading) {
                    entriesTable(sample.entries)
                        .opacity(sheet == .entries ? 1 : 0)
                    accountsTable(sample.accounts)
                        .opacity(sheet == .accounts ? 1 : 0)
                }
                .animation(.easeInOut(duration: 0.25), value: sheet)

                sheetSwitch

                exportButton
            }
        }
        .task { await play(rowCount: sample.entries.count) }
    }

    /// 文件小票：表格图标和文件名。
    private func fileSlip(_ fileName: String) -> some View {
        HStack(spacing: 10) {
            BillImportBlobIcon(systemName: "tablecells", seed: 63, size: 32)
            Text(fileName)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
    }

    /// 明细表：表头加粗，下面一道线，再往下是几行示例记录（没写上的行先透明）。
    private func entriesTable(_ rows: [MembershipFeatureSamples.ExcelEntrySample]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 7) {
            GridRow {
                Group {
                    Text(text("excel_export.column.date"))
                    Text(text("excel_export.column.type"))
                    Text(text("excel_export.column.category"))
                    Text(text("excel_export.column.amount"))
                        .gridColumnAlignment(.trailing)
                }
                .font(.caption.weight(.semibold))
            }
            tableRule(seed: 151)
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                GridRow {
                    Group {
                        Text(row.date)
                        Text(row.type)
                        Text(row.category)
                        Text(row.amount)
                    }
                    .opacity(shownCount > index ? 1 : 0)
                    .offset(y: shownCount > index ? 0 : 6)
                }
            }
        }
        .font(.caption.monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    /// 账户表：名称、币种、余额 / 欠款。
    private func accountsTable(_ rows: [MembershipFeatureSamples.ExcelAccountSample]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 7) {
            GridRow {
                Group {
                    Text(text("excel_export.account_column.name"))
                    Text(text("excel_export.account_column.currency"))
                    Text(text("excel_export.account_column.balance"))
                        .gridColumnAlignment(.trailing)
                }
                .font(.caption.weight(.semibold))
            }
            tableRule(seed: 157)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    Text(row.name)
                    Text(row.currencyCode)
                    Text(row.balance)
                }
            }
        }
        .font(.caption.monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    /// 表头下面的一道铅笔线。
    private func tableRule(seed: UInt64) -> some View {
        HandDrawnRule(seed: seed)
            .stroke(Color.primary.opacity(0.4), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
            .frame(height: 3)
    }

    /// 表格底下的页签「明细 | 账户」，像表格软件里切工作表。
    private var sheetSwitch: some View {
        let options: [LedgerSwitch<Sheet>.Option] = Sheet.allCases.map { sheet in
            LedgerSwitch<Sheet>.Option(value: sheet, title: text(sheet.titleKey), identifier: sheetTarget(sheet))
        }
        return LedgerSwitch(label: text("excel_export.entry.title"), selection: $sheet, options: options, size: .compact)
    }

    /// 「导出」按钮。
    private var exportButton: some View {
        Text(text("excel_export.action"))
            .font(.subheadline.weight(.semibold))
            .onAccentForeground()
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(Capsule().fill(Color.accentColor))
            .featureDemoTapTarget(Self.exportTarget)
    }

    /// 一轮：点导出 → 明细一行行写上来 → 点「账户」看账户表 → 点回「明细」→ 收起，循环。
    private func play(rowCount: Int) async {
        guard !reduceMotion else {
            shownCount = rowCount
            return
        }
        while await featureDemoPause(0.9) {
            tap.press(Self.exportTarget)
            guard await featureDemoPause(0.25) else { return }
            for index in 0 ..< rowCount {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { shownCount = index + 1 }
                guard await featureDemoPause(0.32) else { return }
            }
            guard await featureDemoPause(1.2) else { return }
            tap.press(sheetTarget(.accounts))
            guard await featureDemoPause(0.15) else { return }
            sheet = .accounts
            guard await featureDemoPause(2.2) else { return }
            tap.press(sheetTarget(.entries))
            guard await featureDemoPause(0.15) else { return }
            sheet = .entries
            guard await featureDemoPause(1.0) else { return }
            withAnimation(.easeOut(duration: 0.3)) { shownCount = 0 }
        }
    }

    /// 页签的“手指”目标，同时是这个选项的自动化标识。
    private func sheetTarget(_ sheet: Sheet) -> String {
        "membership-preview-excel-sheet-\(sheet.rawValue)"
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

// MARK: - 示例数据

/// 会员功能演示的示例数据：金额按人民币写好，换成账本币种后取个整（账本是美元时写 $ 并按汇率换成差不多的数），文字按当前语言。
///
/// 只给演示用，不写进账本；名称尽量用已有的分类、账户类型名称，少加文案。
enum MembershipFeatureSamples {
    // MARK: 金额

    /// 本机从没取到汇率时兜底用的大致汇率：1 美元合多少该币。只用来让示例金额看着合理，不参与记账。
    static let fallbackUSDRates: [String: Decimal] = [
        "USD": 1, "CNY": 7.2, "HKD": 7.8, "TWD": 32, "MOP": 8, "JPY": 150, "KRW": 1380,
        "EUR": 0.92, "GBP": 0.79, "SGD": 1.34, "MYR": 4.4, "THB": 34, "PHP": 57,
        "CAD": 1.37, "AUD": 1.52, "NZD": 1.66, "CHF": 0.88,
    ]

    /// 两种币之间的汇率（1 `from` 合多少 `to`）：先用本机汇率，没有时用兜底的大致汇率，都没有时为 nil。
    ///
    /// - Parameters:
    ///   - from: 原币代码。
    ///   - to: 目标币代码。
    static func exchangeRate(from: String, to: String) -> Decimal? {
        guard from != to else { return 1 }
        if let rate = ExchangeRateStore.shared.rate(from: from, to: to) { return rate }
        guard let fromPerUSD = fallbackUSDRates[from], let toPerUSD = fallbackUSDRates[to], fromPerUSD > 0 else { return nil }
        return toPerUSD / fromPerUSD
    }

    /// 把按人民币写的示例金额换成账本币种，用本机汇率。
    ///
    /// - Parameters:
    ///   - cny: 人民币金额。
    ///   - currencyCode: 账本币种。
    static func amount(_ cny: Decimal, currencyCode: String) -> Decimal {
        amount(cny, currencyCode: currencyCode, rate: exchangeRate(from: "CNY", to: currencyCode))
    }

    /// 把按人民币写的示例金额按给定汇率换成账本币种并取整：一千以上取到十位，一百以上取到个位，其余按币种的小数位。
    ///
    /// - Parameters:
    ///   - cny: 人民币金额。
    ///   - currencyCode: 账本币种。
    ///   - rate: 1 人民币合多少账本币种；为 nil 时数字不变，只换符号。
    /// - Returns: 账本币种的示例金额。
    static func amount(_ cny: Decimal, currencyCode: String, rate: Decimal?) -> Decimal {
        guard currencyCode != "CNY", let rate, rate > 0 else { return cny }
        let value = cny * rate
        let magnitude = value < 0 ? -value : value
        if magnitude >= 1000 {
            return ForeignAmount.rounded(value / 10, fractionDigits: 0) * 10
        }
        if magnitude >= 100 {
            return ForeignAmount.rounded(value, fractionDigits: 0)
        }
        return ForeignAmount.rounded(value, fractionDigits: BookkeepingCurrency.inputFractionDigits(for: currencyCode))
    }

    // MARK: 年度报告

    /// 一整年 12 个月的收支（人民币写好再换成账本币种）：1 月有年终奖，2 月过年人情多，11 月购物多。
    ///
    /// - Parameters:
    ///   - year: 示例用的年份，取去年，12 个月都已过完。
    ///   - currencyCode: 账本币种。
    static func yearReportMonths(year: Int, currencyCode: String) -> [BillReportMonth] {
        let figures: [(income: Decimal, expense: Decimal)] = [
            (39_000, 6_570), (19_050, 9_840), (15_130, 7_650), (15_000, 7_940),
            (16_130, 7_170), (15_720, 6_760), (15_280, 8_070), (15_000, 6_720),
            (16_420, 7_010), (16_460, 6_870), (15_720, 9_440), (15_010, 7_380),
        ]
        return figures.enumerated().compactMap { index, figure in
            guard let month = HomeMonth(year: year, month: index + 1) else { return nil }
            return BillReportMonth(
                month: month,
                totals: BillTotals(
                    income: amount(figure.income, currencyCode: currencyCode),
                    expense: amount(figure.expense, currencyCode: currencyCode),
                    transactionCount: 1
                ),
                isInProgress: false,
                isFuture: false
            )
        }
    }

    // MARK: 分类统计

    /// 一个月的支出按分类：餐饮最多，后面几类合起来进「其他」。
    static func expenseCategories(locale: Locale, currencyCode: String) -> [CategoryRankingItem] {
        let spends: [(ExpenseCategory, Decimal)] = [
            (.dining, 1820), (.shopping, 960), (.transportation, 540), (.entertainment, 430),
            (.household, 380), (.medical, 300), (.communication, 200), (.pets, 170),
        ]
        return spends.map { category, cny in
            let item = BookkeepingCategoryCatalog.presets.resolvedItem(direction: .expense, key: category.rawValue)
            return CategoryRankingItem(
                id: item.id,
                title: item.title(locale: locale),
                symbolName: item.symbolName,
                amount: amount(cny, currencyCode: currencyCode)
            )
        }
    }

    // MARK: 资产分析

    /// 资产合计（人民币）。
    static let assetsTotal: Decimal = 112_920

    /// 负债合计（人民币），负债率约 23.5%。
    static let liabilitiesTotal: Decimal = 26_500

    /// 排行里的一行：账户类型（名称用类型名）和余额（人民币）。
    struct AccountSample {
        /// 账户类型。
        let type: AccountType

        /// 余额（人民币）；负债一侧是欠款。
        let amount: Decimal
    }

    /// 资产或负债按账户的排行，从多到少。
    ///
    /// - Parameter side: 资产或负债；净资产按资产处理。
    static func accountRanking(_ side: NetWorthTrendMetric) -> [AccountSample] {
        if side == .liabilities {
            return [AccountSample(type: .liability, amount: 18_000), AccountSample(type: .creditCard, amount: 8_500)]
        }
        return [
            AccountSample(type: .debitCard, amount: 58_300),
            AccountSample(type: .investment, amount: 32_000),
            AccountSample(type: .virtualAccount, amount: 12_620),
        ]
    }

    /// 近三个月的走势：净资产、资产往上走，欠款慢慢还少。
    ///
    /// - Parameters:
    ///   - metric: 哪一种金额。
    ///   - calendar: 日历。
    ///   - currencyCode: 账本币种。
    static func netWorthTrend(_ metric: NetWorthTrendMetric, calendar: Calendar, currencyCode: String) -> BalanceTrendSeries {
        let thousands: [Decimal] = switch metric {
        case .netAssets: [80.2, 80.9, 80.4, 81.6, 82.3, 81.9, 83.1, 83.8, 84.6, 84.2, 85.5, 86.42]
        case .assets: [107.8, 108.3, 108.1, 109.0, 109.8, 109.5, 110.6, 111.2, 111.9, 111.6, 112.4, 112.92]
        case .liabilities: [27.63, 27.55, 27.5, 27.38, 27.3, 27.18, 27.05, 26.95, 26.84, 26.72, 26.6, 26.5]
        }
        let today = calendar.startOfDay(for: .now)
        let points = thousands.enumerated().compactMap { index, value -> BalanceTrendPoint? in
            guard let date = calendar.date(byAdding: .day, value: -(thousands.count - 1 - index) * 8, to: today) else { return nil }
            return BalanceTrendPoint(
                day: TransactionDay.encode(date, calendar: calendar),
                date: date,
                amount: amount(value * 1000, currencyCode: currencyCode)
            )
        }
        return BalanceTrendSeries(points: points, direction: metric.direction)
    }

    // MARK: 订阅

    /// 订阅页演示用的一份示例：本月月历，是拿示例订阅跑一遍订阅页真实的排期和展示逻辑得到的。
    struct SubscriptionPageSample {
        /// 今天的 `YYYYMMDD`。
        let today: Int

        /// 今天所在自然月的月历。
        let month: UserSubscriptionCalendarMonthPresentation

        /// 演示里“手指”在月历上依次点的日子：本月有扣费、又不是今天的前两天。
        var tappedDays: [UserSubscriptionCalendarDayCell] {
            Array(month.days.filter { !$0.occurrences.isEmpty && !$0.isToday }.prefix(2))
        }
    }

    /// 四个按月扣费的示例订阅（比免费版上限多一个）：视频会员 6 天前扣过，其余三个在接下来十来天里扣。
    ///
    /// 只给演示用，不写进账本。扣费日从今天往前后推，所以不管今天是几号，本月月历上每个订阅都正好有一笔。
    ///
    /// - Parameters:
    ///   - now: 现在；测试时传固定日期。
    ///   - locale: 名称和日期用的语言。
    ///   - calendar: 日历。
    ///   - currencyCode: 账本币种。
    static func subscriptionPage(
        now: Date = .now,
        locale: Locale,
        calendar: Calendar,
        currencyCode: String
    ) -> SubscriptionPageSample {
        let samples: [(String, UserSubscriptionCategory, UserSubscriptionChannel, Decimal, Int)] = [
            ("video", .media, .appStore, 25, -6),
            ("music", .media, .appStore, 15, 2),
            ("cloud", .cloud, .appStore, 21, 6),
            ("ai", .ai, .card, 140, 11),
        ]
        let today = TransactionDay.encode(now, calendar: calendar)
        let startOfToday = calendar.startOfDay(for: now)
        let subscriptions = samples.enumerated().map { index, sample in
            let (key, category, channel, cny, days) = sample
            let chargeDate = calendar.date(byAdding: .day, value: days, to: startOfToday) ?? startOfToday
            return UserSubscription(
                id: sampleID(20 + index),
                name: text("membership.preview.sample.subscription.\(key)", locale),
                amount: amount(cny, currencyCode: currencyCode),
                frequencyRawValue: RecurringFrequency.monthly.rawValue,
                anchorDay: TransactionDay.encode(chargeDate, calendar: calendar),
                categoryRawValue: category.rawValue,
                channelRawValue: channel.rawValue,
                statusRawValue: UserSubscriptionStatus.active.rawValue,
                accessEndDay: nil,
                reminderDaysBefore: nil,
                note: nil,
                recurringRuleID: nil,
                createdAt: now,
                updatedAt: now
            )
        }
        return SubscriptionPageSample(
            today: today,
            month: UserSubscriptionCalendarPresentation.monthPresentation(
                subscriptions: subscriptions,
                existingRuleIDs: [],
                month: HomeMonth.containing(now, calendar: calendar, locale: locale),
                today: today,
                ledgerCurrencyCode: currencyCode,
                locale: locale,
                calendar: calendar
            )
        )
    }

    // MARK: 周期记账

    /// 五条示例周期记账：房租、工资、话费、健身、保险，第四条起超过免费版上限。
    static func recurringRules(locale: Locale, calendar: Calendar, currencyCode: String) -> [RecurringRuleRowPresentation] {
        let samples: [(String, BookkeepingEntryType, String, Decimal, RecurringFrequency, Int)] = [
            ("rent", .expense, ExpenseCategory.housing.rawValue, 3000, .monthly, 23),
            ("salary", .income, IncomeCategory.salary.rawValue, 12000, .monthly, 2),
            ("phone", .expense, ExpenseCategory.communication.rawValue, 58, .monthly, 7),
            ("gym", .expense, ExpenseCategory.entertainment.rawValue, 30, .weekly, 4),
            ("insurance", .expense, ExpenseCategory.medical.rawValue, 2400, .yearly, 84),
        ]
        let today = calendar.startOfDay(for: .now)
        return samples.enumerated().map { index, sample in
            let (key, direction, categoryKey, cny, frequency, days) = sample
            let item = BookkeepingCategoryCatalog.presets.resolvedItem(direction: direction, key: categoryKey)
            let value = amount(cny, currencyCode: currencyCode)
            let date = calendar.date(byAdding: .day, value: days, to: today) ?? today
            let subtitle = [
                text(frequency.titleKey, locale),
                AccountLocalization.formatted(
                    "recurring.row.next",
                    value: BookkeepingDateFormatting.shortDate(date, locale: locale, calendar: calendar),
                    locale: locale
                ),
            ].joined(separator: " · ")
            return RecurringRuleRowPresentation(
                id: sampleID(index),
                title: text("membership.preview.sample.rule.\(key)", locale),
                symbolName: item.symbolName,
                formattedAmount: (direction == .expense ? -value : value)
                    .formattedCurrency(locale: locale, currencyCode: currencyCode),
                subtitle: subtitle,
                status: .active
            )
        }
    }

    // MARK: 外币

    /// 一笔示例外币支出。
    struct ForeignSpend {
        /// 原币代码。
        let currencyCode: String

        /// 原币金额。
        let amount: Decimal

        /// 1 原币合多少账本币种。
        let rate: Decimal

        /// 记下以后在列表里的样子。
        let row: HomeOverviewRowPresentation

        /// 金额框里的写法：按原币的小数位，不带符号。
        func inputText(locale: Locale) -> String {
            let digits = BookkeepingCurrency.inputFractionDigits(for: currencyCode)
            return amount.formatted(.number.precision(.fractionLength(digits)).locale(locale))
        }
    }

    /// 三笔外币支出：美元午饭、欧元咖啡、日元打车（和账本同币的换成英镑、港币），都折成账本币种。
    static func foreignSpends(ledgerCurrencyCode: String, locale: Locale) -> [ForeignSpend] {
        let candidates: [(String, Decimal, String, ExpenseCategory)] = [
            ("USD", 12.5, "onboarding.sample.lunch", .dining),
            ("EUR", 3.2, "onboarding.sample.coffee", .dining),
            ("JPY", 1800, "onboarding.sample.taxi", .transportation),
            ("GBP", 9.5, "onboarding.sample.lunch", .dining),
            ("HKD", 68, "onboarding.sample.taxi", .transportation),
        ]
        return candidates
            .filter { $0.0 != ledgerCurrencyCode }
            .prefix(3)
            .enumerated()
            .map { index, candidate in
                let (code, original, noteKey, category) = candidate
                let rate = ForeignAmount.roundedRate(exchangeRate(from: code, to: ledgerCurrencyCode) ?? 1)
                let converted = ForeignAmount.converting(original, rate: rate, into: ledgerCurrencyCode)
                let item = BookkeepingCategoryCatalog.presets.resolvedItem(direction: .expense, key: category.rawValue)
                let lines = BookkeepingEntryLines(
                    note: text(noteKey, locale),
                    categoryTitle: item.title(locale: locale),
                    originalAmountText: original.formattedCurrency(locale: locale, currencyCode: code)
                )
                let formattedAmount = (-converted).formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode)
                return ForeignSpend(
                    currencyCode: code,
                    amount: original,
                    rate: rate,
                    row: HomeOverviewRowPresentation(
                        id: sampleID(10 + index),
                        title: lines.title,
                        symbolName: item.symbolName,
                        formattedAmount: formattedAmount,
                        subtitle: lines.subtitle,
                        accessibilityLabel: [lines.title, lines.subtitle, formattedAmount].compactMap { $0 }.joined(separator: ", ")
                    )
                )
            }
    }

    // MARK: 导出为 Excel

    /// 表格演示里明细表的一行，已经写成表格里的样子。
    struct ExcelEntrySample {
        /// 日期，`yyyy-MM-dd`。
        let date: String

        /// 类型：支出或收入。
        let type: String

        /// 分类名称。
        let category: String

        /// 两位小数的金额。
        let amount: String
    }

    /// 表格演示里账户表的一行。
    struct ExcelAccountSample {
        /// 账户名称（用账户类型名）。
        let name: String

        /// 币种代码。
        let currencyCode: String

        /// 两位小数的余额或欠款。
        let balance: String
    }

    /// 表格演示的一份示例：文件名和两张表的内容。
    struct ExcelSheetSample {
        /// 导出文件名，和真正导出时一样。
        let fileName: String

        /// 明细表的四行。
        let entries: [ExcelEntrySample]

        /// 账户表的三行。
        let accounts: [ExcelAccountSample]
    }

    /// 表格演示的示例：这几天的午饭、打车、工资、购物四笔，加储蓄卡、现金、信用卡三个账户。
    ///
    /// - Parameters:
    ///   - now: 现在；测试时传固定日期。
    ///   - locale: 文字用的语言。
    ///   - calendar: 日历。
    ///   - currencyCode: 账本币种。
    static func excelSheet(now: Date = .now, locale: Locale, calendar: Calendar, currencyCode: String) -> ExcelSheetSample {
        let spends: [(days: Int, direction: BookkeepingEntryType, category: String, cny: Decimal)] = [
            (-5, .expense, ExpenseCategory.dining.rawValue, 38),
            (-4, .expense, ExpenseCategory.transportation.rawValue, 26),
            (-2, .income, IncomeCategory.salary.rawValue, 12_000),
            (0, .expense, ExpenseCategory.shopping.rawValue, 268),
        ]
        let today = calendar.startOfDay(for: now)
        let entries: [ExcelEntrySample] = spends.map { spend in
            let date = calendar.date(byAdding: .day, value: spend.days, to: today) ?? today
            let day = TransactionDay.encode(date, calendar: calendar)
            let item = BookkeepingCategoryCatalog.presets.resolvedItem(direction: spend.direction, key: spend.category)
            return ExcelEntrySample(
                date: BillImportDateMath.LocalDateTime(year: day / 10_000, month: day / 100 % 100, day: day % 100, secondOfDay: 0).dateText,
                type: text(spend.direction == .income ? "excel_export.type.income" : "excel_export.type.expense", locale),
                category: item.title(locale: locale),
                amount: excelAmount(amount(spend.cny, currencyCode: currencyCode), locale: locale)
            )
        }
        let balances: [(AccountType, Decimal)] = [(.debitCard, 58_300), (.cash, 1_260), (.creditCard, 8_500)]
        let accounts: [ExcelAccountSample] = balances.map { type, cny in
            ExcelAccountSample(
                name: type.title(locale: locale),
                currencyCode: currencyCode,
                balance: excelAmount(amount(cny, currencyCode: currencyCode), locale: locale)
            )
        }
        return ExcelSheetSample(
            fileName: ExcelExportService.fileName(exportedAt: now, locale: locale, calendar: calendar),
            entries: entries,
            accounts: accounts
        )
    }

    /// 金额写成表格里「#,##0.00」的样子。
    private static func excelAmount(_ value: Decimal, locale: Locale) -> String {
        value.formatted(.number.precision(.fractionLength(2)).locale(locale))
    }

    // MARK: 私有

    /// 示例行的固定 UUID，手绘色块每次一样。
    private static func sampleID(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "6F1D2C6E-0000-4000-8000-%012d", 700 + index)) ?? UUID()
    }

    private static func text(_ key: String, _ locale: Locale) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

// MARK: - DeepSeek

/// DeepSeek 的演示：和模型选择页那张卡一样的墨海，鲸鱼自己扎下去、墨水涨满，过一会儿水再退回去，循环。
///
/// 没有示例数据，不写「示例」；内容靠标题和要点讲清楚，读屏跳过。
struct DeepSeekFeatureDemo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 墨水是否涨满。
    @State private var isFilled = false

    /// 演示区的高度。
    private static let height: CGFloat = 200

    /// 鲸鱼画板的宽度。
    private static let whaleWidth: CGFloat = 138

    var body: some View {
        InkSeaSurface(isSelected: isFilled, seed: 67, layout: Self.layout) { _ in
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: Self.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task { await play() }
    }

    /// 水面在中间偏下一点，鲸鱼居中。
    private static func layout(_ size: CGSize) -> InkSeaLayout {
        let whale = CGRect(
            x: (size.width - whaleWidth) / 2,
            y: 30,
            width: whaleWidth,
            height: whaleWidth * InkWhale.heightRatio
        )
        return InkSeaLayout(size: size, restLevel: 104, whale: whale)
    }

    /// 一轮：停一下，扎下去，涨满后停几秒，再退回来。
    private func play() async {
        guard !reduceMotion else {
            isFilled = true
            return
        }
        while await featureDemoPause(1.6) {
            isFilled = true
            guard await featureDemoPause(4.4) else { return }
            isFilled = false
        }
    }
}
