import Charts
import SwiftData
import SwiftUI

/// 账单报告：账单里点一个月份进月度报告，点年度报告入口进年度报告（会员功能，入口处已判断）。
///
/// 和图表 Tab 分工：图表是自己翻着看（选支出或收入、看走势），报告直接把结论写出来——收入支出放一起、和上一期比、挑出变化最大的地方。
/// 从上往下：一句话小结 → 结余框和上一期对比 → 花钱的节奏（月）或每个月（年）→ 钱花在哪 → 钱从哪来 → 几个数 → 最大的几笔（月）。
/// 顶部左右箭头翻到上一期、下一期；月度报告右上角可以把这个月分享成一张图（`BillShareView`）。所有数字都在本机算，不调用 AI。
struct BillReportView: View {
    /// 正在看的这一期；左右箭头改它。
    @State private var scope: BillReportScope

    /// 以账单里点的那一期打开。
    ///
    /// - Parameter scope: 月份或年份。
    init(scope: BillReportScope) {
        _scope = State(initialValue: scope)
    }

    var body: some View {
        // 内容按这一期建查询；换一期时外壳不变，只换里面读的那段流水
        BillReportContent(scope: scope) { scope = $0 }
    }
}

/// 按这一期建查询并排出整页报告。
private struct BillReportContent: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 这一期和上一期的收支。
    @Query private var transactions: [AccountTransaction]
    /// 这一期之前最晚的一笔，只用来判断能不能往前翻。
    @Query private var earlierEntry: [AccountTransaction]
    /// 这一期之后最早的一笔，只用来判断能不能往后翻。
    @Query private var laterEntry: [AccountTransaction]
    /// 订阅，用它们的周期记账规则认出订阅扣费。
    @Query private var subscriptions: [UserSubscription]
    /// 账户，「最大的几笔」写账户名称。
    @Query private var accounts: [Account]
    /// 自定义分类，解析分类名称和图标。
    @Query private var categories: [BookkeepingCategory]

    /// 正在看的这一期。
    let scope: BillReportScope

    /// 翻到别的一期。
    let onSelectScope: (BillReportScope) -> Void

    /// 点开的那一笔；不为空时推入记账详情。
    @State private var openedTransactionID: UUID?

    /// 正在分享的月度图；不为空时打开分享页。
    @State private var shareContent: BillShareContent?

    /// 分享图里豆子的大小看什么，和豆架用同一个选择。
    @AppStorage(BeanMeasure.storageKey) private var beanMeasure = BeanMeasure.standard

    /// 以这一期建查询：读上一期第一天到这一期最后一天的收支。
    ///
    /// - Parameters:
    ///   - scope: 月份或年份。
    ///   - onSelectScope: 翻到别的一期。
    init(scope: BillReportScope, onSelectScope: @escaping (BillReportScope) -> Void) {
        self.scope = scope
        self.onSelectScope = onSelectScope
        _transactions = Query(AccountTransaction.bookkeepingEntriesDescriptor(
            from: scope.previous.startDay,
            through: scope.endDay
        ))
        _earlierEntry = Query(AccountTransaction.latestBookkeepingEntryDescriptor(before: scope.startDay))
        _laterEntry = Query(AccountTransaction.earliestBookkeepingEntryDescriptor(after: scope.endDay))
        _subscriptions = Query()
        _accounts = Query(BookkeepingSearchPresentation.accountDescriptor())
        _categories = Query()
    }

    var body: some View {
        let report = BillReportPresentation(
            transactions: transactions,
            scope: scope,
            subscriptionRuleIDs: Set(subscriptions.compactMap(\.recurringRuleID)),
            calendar: calendar,
            locale: locale,
            catalog: BookkeepingCategoryCatalog(categories: categories)
        )
        let text = BillReportText(locale: locale, calendar: calendar, currencyCode: currencyCode)

        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                periodSelector(report: report, text: text)

                if report.totals.transactionCount == 0 {
                    emptyState
                } else {
                    Text(text.summary(of: report))
                        .font(.body)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2)
                        .accessibilityIdentifier("bill-report-summary-text")

                    BillSummaryCard(
                        title: AccountLocalization.string(
                            scope.isYear ? "bill.report.summary.year" : "bill.report.summary.month",
                            locale: locale
                        ),
                        totals: report.totals,
                        identifierPrefix: "bill-report-summary",
                        footer: {
                            // 收入、支出和上一期比
                            if let comparison = text.comparison(of: report) {
                                Text(comparison)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, -6)
                                    .accessibilityIdentifier("bill-report-comparison")
                            }
                        }
                    )

                    if let pace = report.pace {
                        BillReportPaceSection(pace: pace, scope: scope, isInProgress: report.isInProgress, text: text)
                    }

                    if scope.isYear {
                        BillReportMonthsSection(report: report, text: text)
                    }

                    if !report.expenseRanking.isEmpty {
                        let note: ((CategoryRankingItem) -> String?)? = !report.isCompleted || !report.hasPrevious
                            ? nil
                            : { text.change(report.expenseChangeRatio(for: $0)) }
                        CategoryRankingView(
                            title: AccountLocalization.string("bill.report.spending.title", locale: locale),
                            items: report.expenseRanking,
                            currencyCode: currencyCode,
                            visibleLimit: 5,
                            note: note
                        ) { item in
                            ProfileRoute.billCategoryEntries(
                                entryType: .expense,
                                categoryID: item.id,
                                period: scope.chartPeriod,
                                anchorDay: scope.startDay
                            )
                        }
                    }

                    if !report.incomeRanking.isEmpty {
                        CategoryRankingView(
                            title: AccountLocalization.string("bill.report.income.title", locale: locale),
                            items: report.incomeRanking,
                            currencyCode: currencyCode,
                            visibleLimit: 5
                        ) { item in
                            ProfileRoute.billCategoryEntries(
                                entryType: .income,
                                categoryID: item.id,
                                period: scope.chartPeriod,
                                anchorDay: scope.startDay
                            )
                        }
                    }

                    factsSection(report: report, text: text)

                    if !scope.isYear, !report.largestExpenses.isEmpty {
                        largestSection(report: report, text: text)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        // 宽屏时和图表页一样居中排成阅读宽度，内容自己带 20pt 左右留白
        .readableContentWidth()
        .paperPage()
        .navigationTitle(AccountLocalization.string(
            scope.isYear ? "bill.report.year.title" : "bill.report.month.title",
            locale: locale
        ))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openedTransactionID) { transactionID in
            BookkeepingTransactionDetailView(transactionID: transactionID)
        }
        .toolbar { shareToolbar(report: report, text: text) }
        .sheet(item: $shareContent) { content in
            BillShareView(content: content)
        }
        .sensoryFeedback(.selection, trigger: scope)
    }

    // MARK: - 分享

    /// 右上角的分享按钮，只有记过账的月度报告才有；年度报告没有分享图。
    @ToolbarContentBuilder
    private func shareToolbar(report: BillReportPresentation, text: BillReportText) -> some ToolbarContent {
        if !scope.isYear, !report.days.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button(text.string("bill.share.title"), systemImage: "square.and.arrow.up") {
                    shareContent = BillShareContent(report: report, text: text, measure: beanMeasure)
                }
                .accessibilityIdentifier("bill-report-share")
            }
        }
    }

    // MARK: - 顶部翻页

    /// 「‹ 2026年11月 ›」，没过完的一期下面写「截至 12月13日」，还没开始的写「还没开始」。
    ///
    /// 往前翻要这一期之前还有收支；往后翻要下一期已经开始，或之后还有收支（提前记的）。
    private func periodSelector(report: BillReportPresentation, text: BillReportText) -> some View {
        let today = TransactionDay.encode(.now, calendar: calendar)
        let canGoBack = !earlierEntry.isEmpty
        let canGoForward = scope.next.startDay <= today || !laterEntry.isEmpty
        return HStack(spacing: 4) {
            periodButton(
                symbol: "chevron.left",
                labelKey: scope.isYear ? "bill.report.previous.year" : "bill.report.previous.month",
                isEnabled: canGoBack,
                identifier: "bill-report-previous"
            ) {
                onSelectScope(scope.previous)
            }
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                Text(text.periodTitle(scope))
                    .font(.system(.title3, design: .serif, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("bill-report-period")
                if report.isInProgress {
                    Text(AccountLocalization.formatted(
                        "bill.report.asOf",
                        value: text.dayTitle(today),
                        locale: locale
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else if report.isUpcoming {
                    Text(AccountLocalization.string("bill.report.upcoming", locale: locale))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            Spacer(minLength: 0)
            periodButton(
                symbol: "chevron.right",
                labelKey: scope.isYear ? "bill.report.next.year" : "bill.report.next.month",
                isEnabled: canGoForward,
                identifier: "bill-report-next"
            ) {
                onSelectScope(scope.next)
            }
        }
        .frame(minHeight: 52)
    }

    /// 翻页按钮：44pt 点击区，不能翻时变淡。
    private func periodButton(
        symbol: String,
        labelKey: String,
        isEnabled: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isEnabled ? Color.primary : Color.secondary.opacity(0.4))
        .disabled(!isEnabled)
        .accessibilityLabel(AccountLocalization.string(labelKey, locale: locale))
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 空状态

    /// 这一期没有收支：与账单页空状态一致，图标是手绘小票。
    private var emptyState: some View {
        ContentUnavailableView {
            Label {
                Text(AccountLocalization.string("bill.report.empty.title", locale: locale))
            } icon: {
                HandDrawnSlipIllustration()
            }
        } description: {
            Text(AccountLocalization.string(
                scope.isYear ? "bill.report.empty.year" : "bill.report.empty.month",
                locale: locale
            ))
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("bill-report-empty")
    }

    // MARK: - 几个数

    /// 两列四格：月度是日均、记账天数、花得最多的一天、订阅扣费（没有时换成最常记的分类）；
    /// 年度是记账天数、最大的一笔、最常记的分类、订阅全年（没有时换成日均）。还没开始的一期不写日均。
    private func factsSection(report: BillReportPresentation, text: BillReportText) -> some View {
        var facts: [BillReportFact] = []
        let recorded = BillReportFact(
            id: "recorded",
            title: text.string("bill.report.fact.recorded"),
            value: text.format("bill.report.fact.recorded.value", report.recordedDays.formatted(.number.locale(locale))),
            detail: text.format("bill.report.fact.recorded.detail", report.totals.transactionCount.formatted(.number.locale(locale)))
        )
        let dailyAverage = BillReportFact(
            id: "daily-average",
            title: text.string("bill.report.fact.dailyAverage"),
            value: text.money(report.dailyAverageExpense),
            detail: text.format("bill.report.fact.dailyAverage.detail", report.elapsedDays.formatted(.number.locale(locale)))
        )
        let frequent = report.mostFrequentExpense.map { frequent in
            BillReportFact(
                id: "frequent",
                title: text.string("bill.report.fact.frequent"),
                value: frequent.item.title,
                detail: text.format("bill.report.fact.frequent.detail", frequent.count.formatted(.number.locale(locale)))
            )
        }
        let subscriptions = report.subscriptionCharges.map { charges in
            BillReportFact(
                id: "subscriptions",
                title: text.string(scope.isYear ? "bill.report.fact.subscriptions.year" : "bill.report.fact.subscriptions"),
                value: text.money(charges.amount),
                detail: text.format(
                    "bill.report.fact.subscriptions.detail",
                    charges.subscriptionCount.formatted(.number.locale(locale))
                )
            )
        }
        if scope.isYear {
            facts.append(recorded)
            if let largest = report.largestExpenses.first {
                facts.append(BillReportFact(
                    id: "largest",
                    title: text.string("bill.report.fact.largest"),
                    value: text.money(largest.amount),
                    detail: [text.dayTitle(largest.transactionDay), largest.lines.title].joined(separator: " · ")
                ))
            }
            if let frequent { facts.append(frequent) }
            if let fourth = subscriptions ?? (report.isUpcoming ? nil : dailyAverage) { facts.append(fourth) }
        } else {
            if !report.isUpcoming { facts.append(dailyAverage) }
            facts.append(recorded)
            if let peak = report.peakExpenseDay {
                facts.append(BillReportFact(
                    id: "peak-day",
                    title: text.string("bill.report.fact.peakDay"),
                    value: text.dayTitle(peak.day),
                    detail: text.money(peak.amount)
                ))
            }
            if let fourth = subscriptions ?? frequent { facts.append(fourth) }
        }

        return VStack(alignment: .leading, spacing: 4) {
            Text(text.string(scope.isYear ? "bill.report.facts.year" : "bill.report.facts.month"))
                .font(.system(.headline, design: .serif))
                .accessibilityAddTraits(.isHeader)
                .ledgerHeadingRule(seed: 63)
            BillReportFactGrid(facts: facts, isStacked: dynamicTypeSize.isAccessibilitySize)
        }
        .padding(.horizontal, 2)
    }

    // MARK: - 最大的几笔

    /// 金额最大的几笔支出，点一笔推入记账详情。
    private func largestSection(report: BillReportPresentation, text: BillReportText) -> some View {
        let accountNames = Dictionary(accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return VStack(alignment: .leading, spacing: 10) {
            Text(text.string("bill.report.largest.title"))
                .font(.system(.headline, design: .serif))
                .accessibilityAddTraits(.isHeader)
                .ledgerHeadingRule(seed: 66)
            ForEach(report.largestExpenses) { entry in
                let detail = [text.dayTitle(entry.transactionDay), accountNames[entry.accountID]]
                    .compactMap { $0 }
                    .joined(separator: " · ")
                let amount = (-entry.amount).formattedCurrency(locale: locale, currencyCode: currencyCode)
                Button {
                    openedTransactionID = entry.id
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: entry.symbolName)
                            .font(.body.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 38, height: 38)
                            .background(Color.accentColor.opacity(0.08), in: HandDrawnBlob(seed: entry.id.handDrawnSeed))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.lines.title)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(amount)
                            .font(.system(.body, design: .serif).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .layoutPriority(1)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([entry.lines.title, detail, amount].joined(separator: ", "))
                .accessibilityHint(AccountLocalization.formatted("bookkeeping.detail.open", value: entry.lines.title, locale: locale))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("bill-report-largest-\(entry.id.uuidString)")
            }
        }
        .padding(.horizontal, 2)
    }
}

// MARK: - 文案

/// 报告里的日期、金额和成句的文案，按当前语言、日历和账本币种格式化。
struct BillReportText {
    let locale: Locale
    let calendar: Calendar
    let currencyCode: String

    /// 取一条文案。
    func string(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }

    /// 把几个参数依次填进一条文案。
    func format(_ key: String, _ arguments: String...) -> String {
        String(format: string(key), locale: locale, arguments: arguments)
    }

    /// 带小数的金额，例如「¥1,234.50」。
    func money(_ amount: Decimal) -> String {
        amount.formattedCurrency(locale: locale, currencyCode: currencyCode)
    }

    /// 取整的金额，写进句子里，例如「¥9,444」。
    func wholeMoney(_ amount: Decimal) -> String {
        amount.formatted(.currency(code: currencyCode).precision(.fractionLength(0)).locale(locale))
    }

    /// 比例写成整数百分比，例如「40%」。
    func percent(_ ratio: Double) -> String {
        ratio.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    /// 和上一期比的变化：「↑12%」「↓8%」，四舍五入后为零写「持平」；没法比时为 `nil`。
    func change(_ ratio: Double?) -> String? {
        guard let ratio, ratio.isFinite else { return nil }
        let rounded = (abs(ratio) * 100).rounded()
        guard rounded > 0 else { return string("bill.report.change.flat") }
        return format(ratio > 0 ? "bill.report.change.up" : "bill.report.change.down", percent(abs(ratio)))
    }

    /// 顶部大标题：「2026年11月」「2026年」。
    func periodTitle(_ scope: BillReportScope) -> String {
        switch scope {
        case let .month(month): month.formatted(locale: locale, calendar: calendar)
        case let .year(year): formatted(day: year * 10_000 + 101, template: "y")
        }
    }

    /// 句子里提到这一期的短名称：「11月」「2026年」。
    func shortTitle(_ scope: BillReportScope) -> String {
        switch scope {
        case let .month(month): monthTitle(month)
        case let .year(year): formatted(day: year * 10_000 + 101, template: "y")
        }
    }

    /// 月份短名称：「11月」「Nov」。
    func monthTitle(_ month: HomeMonth) -> String {
        formatted(day: month.value * 100 + 1, template: "MMM")
    }

    /// 月份全称，写在分享图标题里：「十一月」「November」。
    func fullMonthTitle(_ month: HomeMonth) -> String {
        formatted(day: month.value * 100 + 1, template: "MMMM")
    }

    /// 某一天：「11月18日」「Nov 18」。
    func dayTitle(_ day: Int) -> String {
        formatted(day: day, template: "MMMd")
    }

    /// 横轴上的几号：「18日」「18」。
    func dayNumber(_ day: Int) -> String {
        format("bill.report.pace.axisDay", day.formatted(.number.locale(locale)))
    }

    /// 按模板格式化业务日；解析不了时写数字。
    private func formatted(day: Int, template: String) -> String {
        guard let date = TransactionDay.date(from: day, calendar: calendar, locale: locale) else { return String(day) }
        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar, locale: locale)
        return BookkeepingDateFormatting.formatter(template: template, locale: locale, calendar: gregorian).string(from: date)
    }

    /// 结余框底部和上一期的对比：过完的一期整期比「收入 ↓5% · 支出 ↑37%（和10月比）」，
    /// 没过完的一期只算到今天、和上一期同一天比「…（和11月同期比）」（半个月和整月比没有意义）。
    ///
    /// 还没开始的一期不比；上一期（同期）没有收支、或两项都没法比时为 `nil`。
    func comparison(of report: BillReportPresentation) -> String? {
        let pair: (current: BillTotals, previous: BillTotals, key: String)
        if let sameTime = report.sameTime {
            pair = (sameTime.current, sameTime.previous, "bill.report.compare.sameTime")
        } else if report.isCompleted, report.hasPrevious {
            pair = (report.totals, report.previousTotals, "bill.report.compare")
        } else {
            return nil
        }
        let parts = [
            change(BillReportPresentation.changeRatio(current: pair.current.income, previous: pair.previous.income))
                .map { format("bill.report.compare.income", $0) },
            change(BillReportPresentation.changeRatio(current: pair.current.expense, previous: pair.previous.expense))
                .map { format("bill.report.compare.expense", $0) },
        ].compactMap { $0 }
        guard !parts.isEmpty else { return nil }
        return format(pair.key, parts.joined(separator: " · "), shortTitle(report.scope.previous))
    }

    /// 一句话小结，关键数字加粗。
    ///
    /// 过完的一期：花了多少、比上一期多或少、主要多（少）在哪一类；没过完的：到今天花了多少、比上一期同期多或少、哪一类最多；
    /// 还没开始的：已经提前记了多少、哪一类最多。后面接收入存下了几成（还没开始的不写）；
    /// 年度再写花得最多和最省的月份。各段文案自带标点，按顺序直接拼起来。
    func summary(of report: BillReportPresentation) -> AttributedString {
        let scope = report.scope
        let name = escaped(shortTitle(scope))
        let previousName = escaped(shortTitle(scope.previous))
        let spent = escaped(wholeMoney(report.totals.expense))
        var parts: [String] = []

        if report.totals.expense == 0 {
            parts.append(format("bill.report.say.noExpense", name))
        } else if report.isUpcoming {
            parts.append(format("bill.report.say.upcoming", name, spent))
            if let top = report.expenseRanking.first {
                parts.append(format("bill.report.say.topCategory", escaped(top.title)))
            }
        } else if report.isInProgress {
            // 「到今天花了」和下面的同期比用同一个口径（截至今天），不含提前记的账，免得同一句话前后矛盾
            let spentSoFar = escaped(wholeMoney(report.sameTime?.current.expense ?? report.totals.expense))
            if scope.isYear {
                parts.append(format("bill.report.say.yearSoFar", name, spentSoFar))
            } else {
                parts.append(format(
                    "bill.report.say.monthSoFar",
                    name,
                    report.elapsedDays.formatted(.number.locale(locale)),
                    spentSoFar
                ))
            }
            if let sameTime = report.sameTime, sameTime.previous.expense > 0 {
                let difference = sameTime.current.expense - sameTime.previous.expense
                if difference != 0 {
                    parts.append(format(
                        difference > 0 ? "bill.report.say.moreSameTime" : "bill.report.say.lessSameTime",
                        previousName,
                        escaped(wholeMoney(abs(difference)))
                    ))
                }
            }
            if let top = report.expenseRanking.first {
                parts.append(format("bill.report.say.topCategory", escaped(top.title)))
            }
        } else {
            parts.append(format("bill.report.say.spent", name, spent))
            let difference = report.totals.expense - report.previousTotals.expense
            if report.previousTotals.expense > 0, difference != 0 {
                parts.append(format(
                    difference > 0 ? "bill.report.say.more" : "bill.report.say.less",
                    previousName,
                    escaped(wholeMoney(abs(difference)))
                ))
                // 只在方向一致时写「主要多（少）在哪」，免得「少花了，主要多在购物」前后打架
                if let change = report.biggestCategoryChange, (change.delta > 0) == (difference > 0) {
                    parts.append(format(
                        change.delta > 0 ? "bill.report.say.driverUp" : "bill.report.say.driverDown",
                        escaped(change.item.title),
                        escaped(wholeMoney(abs(change.delta)))
                    ))
                }
            }
        }
        parts.append(string("bill.report.say.end"))

        if !report.isUpcoming, let rate = report.savingsRate {
            parts.append(rate >= 0
                ? format("bill.report.say.saved", escaped(percent(rate)))
                : string("bill.report.say.overspent"))
        }
        if scope.isYear, let busiest = report.busiestMonth, let leanest = report.leanestMonth {
            parts.append(format(
                "bill.report.say.months",
                escaped(monthTitle(busiest.month)),
                escaped(monthTitle(leanest.month))
            ))
        }

        let markdown = parts.joined()
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options))
            ?? AttributedString(markdown.replacingOccurrences(of: "**", with: ""))
    }

    /// 填进句子的名称、金额可能带 Markdown 记号（例如自定义分类名里的 `*`），先转义，只让文案自己的 `**` 生效。
    private func escaped(_ value: String) -> String {
        var result = ""
        for character in value {
            if "\\`*_[]<>#~".contains(character) {
                result.append("\\")
            }
            result.append(character)
        }
        return result
    }
}

// MARK: - 花钱的节奏

/// 月度报告的「花钱的节奏」：这个月逐日累计的支出（实线），上个月（虚线），没过完时一段淡点线估到月底。
///
/// 手指在图上按住左右滑看任意一天，上方的数字换成那天的累计和上个月同一天；松手后回到结论。
private struct BillReportPaceSection: View {
    @Environment(\.locale) private var locale

    /// 两个月的逐日累计。
    let pace: BillReportPace

    /// 这一期（某个月）。
    let scope: BillReportScope

    /// 这个月是否还没过完。
    let isInProgress: Bool

    /// 文案。
    let text: BillReportText

    /// 图上按住的那一天（1 起）。
    @State private var selectedDay: Int?

    var body: some View {
        let monthName = text.shortTitle(scope)
        let previousName = text.shortTitle(scope.previous)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(text.string("bill.report.pace.title"))
                    .font(.system(.headline, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text(text.string("bill.report.pace.caption"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .ledgerHeadingRule(seed: 60)

            header(previousName: previousName)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("bill-report-pace-header")

            legend(monthName: monthName, previousName: previousName)

            chart
                .frame(height: 160)
                // 结论已经写在上方，图本身不再逐点播报
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 2)
        .onChange(of: pace) { _, _ in
            selectedDay = nil
        }
    }

    /// 按住的那天，夹在横轴范围里。
    private var clampedDay: Int? {
        selectedDay.map { min(max($0, 1), pace.axisDays) }
    }

    /// 图上方的结论：没按住时写「全月比 10 月 多 ¥2,571」或「到 13 日，比 11 月同期 少 ¥2,181 · 照这个速度，月底约 ¥7,249」；
    /// 按住某天时写那天的累计和上个月同一天。
    private func header(previousName: String) -> some View {
        let caption: String
        let value: String
        var detail: String?
        var tone = AmountTone.neutral

        if let day = clampedDay {
            if day <= pace.current.count || !pace.hasPrevious {
                // 按在这个月已经过去的日子上；没过完的月份按到今天以后，没有上个月可看时停在今天
                let currentDay = min(day, pace.current.count)
                caption = text.format("bill.report.pace.dayTotal", text.dayTitle(scope.startDay + currentDay - 1))
                value = text.money(pace.current[currentDay - 1])
                if pace.hasPrevious, currentDay <= pace.previous.count {
                    detail = text.format(
                        "bill.report.pace.sameDay",
                        previousName,
                        text.money(pace.previous[currentDay - 1])
                    )
                }
            } else {
                // 这个月还没到的日子只剩上个月那条线；上个月短一些时停在它的最后一天
                let previousDay = min(day, pace.previous.count)
                caption = text.format("bill.report.pace.dayTotal", text.dayTitle(scope.previous.startDay + previousDay - 1))
                value = text.money(pace.previous[previousDay - 1])
            }
        } else {
            let spent = pace.current.last ?? 0
            if pace.hasPrevious {
                let reference = isInProgress
                    ? pace.previous[min(pace.current.count, pace.previous.count) - 1]
                    : pace.previous.last ?? 0
                let difference = spent - reference
                caption = isInProgress
                    ? text.format(
                        "bill.report.pace.soFar",
                        pace.current.count.formatted(.number.locale(locale)),
                        previousName
                    )
                    : text.format("bill.report.pace.whole", previousName)
                if difference == 0 {
                    value = text.string("bill.report.change.flat")
                } else {
                    value = text.format(
                        difference > 0 ? "bill.report.pace.more" : "bill.report.pace.less",
                        text.money(abs(difference))
                    )
                    // 和账单里结余的正负颜色反过来：多花了算负向
                    tone = difference > 0 ? .negative : .positive
                }
            } else {
                caption = text.string("bill.report.pace.cumulative")
                value = text.money(spent)
            }
            if let projected = pace.projectedTotal {
                detail = text.format("bill.report.pace.projection", text.wholeMoney(projected))
            }
        }

        return VStack(alignment: .leading, spacing: 4) {
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.title3, design: .serif, weight: .medium).monospacedDigit())
                .amountTone(tone)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(detail ?? " ")
                .font(.caption)
                .foregroundStyle(.secondary)
                // 没有这一行时也占着位置，按住、松手时下面的图不上下跳
                .opacity(detail == nil ? 0 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 图例：实线是这个月，虚线是上个月。
    private func legend(monthName: String, previousName: String) -> some View {
        HStack(spacing: 16) {
            legendItem(monthName, dash: [], opacity: 1)
            if pace.hasPrevious {
                legendItem(previousName, dash: [4, 4], opacity: 0.45)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    /// 一条小线段加名称。
    private func legendItem(_ title: String, dash: [CGFloat], opacity: Double) -> some View {
        HStack(spacing: 6) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1.5))
                path.addLine(to: CGPoint(x: 18, y: 1.5))
            }
            .stroke(Color.primary.opacity(opacity), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: dash))
            .frame(width: 18, height: 3)
            Text(title)
        }
    }

    /// 两条累计线、估算线和按住时的竖线、圆点。
    private var chart: some View {
        let dayLabel = text.string("bill.report.pace.axis")
        let amountLabel = text.string("bill.expense")
        return Chart {
            ForEach(Array(pace.previous.enumerated()), id: \.offset) { index, value in
                LineMark(
                    x: .value(dayLabel, index + 1),
                    y: .value(amountLabel, value.doubleValue),
                    series: .value("series", "previous")
                )
                .foregroundStyle(Color.primary.opacity(0.4))
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: [4, 4]))
            }

            // 从今天的累计连到月底的估算，一段淡点线
            if let projected = pace.projectedTotal, let spent = pace.current.last {
                LineMark(
                    x: .value(dayLabel, pace.current.count),
                    y: .value(amountLabel, spent.doubleValue),
                    series: .value("series", "projection")
                )
                .foregroundStyle(Color.primary.opacity(0.3))
                .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [1, 5]))
                LineMark(
                    x: .value(dayLabel, pace.daysInMonth),
                    y: .value(amountLabel, projected.doubleValue),
                    series: .value("series", "projection")
                )
                .foregroundStyle(Color.primary.opacity(0.3))
                .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [1, 5]))
            }

            ForEach(Array(pace.current.enumerated()), id: \.offset) { index, value in
                LineMark(
                    x: .value(dayLabel, index + 1),
                    y: .value(amountLabel, value.doubleValue),
                    series: .value("series", "current")
                )
                .foregroundStyle(Color.accentColor)
                .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            }

            if let day = clampedDay {
                RuleMark(x: .value(dayLabel, day))
                    .foregroundStyle(Color.primary.opacity(0.25))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                if pace.hasPrevious, day <= pace.previous.count {
                    PointMark(x: .value(dayLabel, day), y: .value(amountLabel, pace.previous[day - 1].doubleValue))
                        .foregroundStyle(Color.primary.opacity(0.45))
                        .symbolSize(30)
                }
                if day <= pace.current.count {
                    PointMark(x: .value(dayLabel, day), y: .value(amountLabel, pace.current[day - 1].doubleValue))
                        .foregroundStyle(Color.accentColor)
                        .symbolSize(44)
                }
            }
        }
        .chartXScale(domain: 1...max(pace.axisDays, 2))
        .chartYScale(domain: .automatic(includesZero: true))
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: [1, 10, 20, pace.axisDays]) { value in
                AxisValueLabel {
                    if let day = value.as(Int.self) {
                        Text(text.dayNumber(day))
                            .font(.system(.caption2, design: .serif).monospacedDigit())
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartXSelection(value: $selectedDay)
        .sensoryFeedback(.selection, trigger: clampedDay)
    }
}

// MARK: - 每个月

/// 年度报告的「每个月」：右上角切换看支出、收入还是结余，下面一排 12 根墨线柱和一道月均虚线。
///
/// 点一根柱子，上方换成那个月的数，旁边「看月报」推入那个月的月度报告；再点一次收起。
private struct BillReportMonthsSection: View {
    @Environment(\.locale) private var locale

    /// 年度报告。
    let report: BillReportPresentation

    /// 文案。
    let text: BillReportText

    /// 柱子看哪一项。
    @State private var metric: BillReportMetric = .expense

    /// 点中的月份 `YYYYMM`。
    @State private var selectedID: Int?

    var body: some View {
        let selected = report.months.first { $0.id == selectedID }
        let average = report.monthlyAverage(of: metric)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text(text.string("bill.report.months.title"))
                    .font(.system(.headline, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                BillReportMetricSwitch(metric: $metric, identifierPrefix: "bill-report-metric")
            }
            .ledgerHeadingRule(seed: 71)

            summaryRow(selected: selected, average: average)

            BillReportMonthBars(
                months: report.months,
                metric: metric,
                average: average,
                selectedID: selectedID,
                monthTitle: { text.monthTitle($0) },
                amountText: { text.money($0) }
            ) { month in
                selectedID = selectedID == month.id ? nil : month.id
            }
        }
        .padding(.horizontal, 2)
        .sensoryFeedback(.selection, trigger: selectedID)
        .onChange(of: report.scope) { _, _ in
            selectedID = nil
        }
    }

    /// 柱子上方一行：点中月份时写这个月的数和「看月报」，没点时写月均和提示，还没有月均时只写提示。
    ///
    /// 几种状态高度相同：左边总占着「小标题 + 金额」两行（只有提示时留空），整行居中对齐、至少 44pt，
    /// 提示最多两行。这样点柱子换月份、取消选中时，下面的柱子不会上下跳。
    private func summaryRow(selected: BillReportMonth?, average: Decimal?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if let selected {
                summary(
                    caption: [text.monthTitle(selected.month), metric.title(locale: locale)].joined(separator: " · "),
                    amount: metric.value(of: selected.totals)
                )
                Spacer(minLength: 8)
                NavigationLink(value: ProfileRoute.billReport(.month(selected.month))) {
                    HStack(spacing: 4) {
                        Text(text.string("bill.report.months.open"))
                            .font(.subheadline)
                        LedgerChevron()
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bill-report-open-month")
            } else if let average {
                summary(
                    caption: text.format("bill.report.months.average", metric.title(locale: locale)),
                    amount: average
                )
                Spacer(minLength: 8)
                hint
                    .multilineTextAlignment(.trailing)
            } else {
                // 隐藏的两行只用来撑住高度，点中月份后左边换成金额时这一行不变高
                ZStack(alignment: .leading) {
                    summary(caption: " ", amount: 0)
                        .hidden()
                    hint
                }
                Spacer(minLength: 0)
            }
        }
        .frame(minHeight: 44)
    }

    /// 「点柱子看那个月」。
    private var hint: some View {
        Text(text.string("bill.report.months.hint"))
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
    }

    /// 柱子上方的一个数：小标题加衬线金额，结余按正负上色。
    ///
    /// 两行都按满字号占住高度：月份名、金额太长缩小字号时，这一块也不变矮。
    private func summary(caption: String, amount: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .leading) {
                Text(verbatim: " ")
                    .hidden()
                Text(caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            ZStack(alignment: .leading) {
                Text(verbatim: "0")
                    .hidden()
                Text(text.money(amount))
                    .amountTone(metric == .balance ? AmountTone(signOf: amount) : .neutral)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .font(.system(.title3, design: .serif, weight: .medium).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }
}

/// 「支出 / 收入 / 结余」小切换，年度报告和它的会员功能演示共用。
struct BillReportMetricSwitch: View {
    @Environment(\.locale) private var locale

    /// 当前看哪一项。
    @Binding var metric: BillReportMetric

    /// 自动化标识前缀，每个选项是 `<前缀>-<rawValue>`；演示里同时是“手指”的目标。
    let identifierPrefix: String

    var body: some View {
        LedgerSwitch(
            label: AccountLocalization.string("bill.report.metric.accessibility", locale: locale),
            selection: $metric,
            options: BillReportMetric.allCases.map {
                .init(value: $0, title: $0.title(locale: locale), identifier: "\(identifierPrefix)-\($0.rawValue)")
            },
            size: .compact
        )
        .fixedSize()
    }
}

/// 12 个月一排墨线柱：每根是一笔竖着的手画粗线，高度按所选一项，结余为负时往下画；一道虚线是月均。
///
/// 没过完的月份、提前记了账的未来月份画得淡，其余还没到的月份不画；点中一根时其余变淡。年度报告和会员功能演示共用，演示不传 `onSelect`。
struct BillReportMonthBars: View {
    @Environment(\.locale) private var locale

    /// 柱子区的高度。
    static let plotHeight: CGFloat = 140

    /// 1 到 12 月。
    let months: [BillReportMonth]

    /// 看哪一项。
    let metric: BillReportMetric

    /// 月均；为 `nil` 时不画虚线。
    let average: Decimal?

    /// 点中的月份 `YYYYMM`。
    let selectedID: Int?

    /// 读屏念的月份名称。
    let monthTitle: (HomeMonth) -> String

    /// 读屏念的金额。
    let amountText: (Decimal) -> String

    /// 点了一根柱子；为 `nil` 时柱子不能点（演示）。
    var onSelect: ((BillReportMonth) -> Void)?

    var body: some View {
        let values = months.map { metric.value(of: $0.totals).doubleValue }
        let averageValue = average?.doubleValue
        let upper = max(values.max() ?? 0, averageValue ?? 0, 0)
        let lower = min(values.min() ?? 0, averageValue ?? 0, 0)
        let span = upper - lower > 0 ? upper - lower : 1
        // 零线到顶部的距离；没有负数时零线就在底部
        let baseline = Self.plotHeight * upper / span

        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                if lower < 0 {
                    HandDrawnRule(seed: 70)
                        .stroke(Color.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                        .frame(height: 3)
                        .offset(y: baseline - 1.5)
                        .accessibilityHidden(true)
                }
                HStack(spacing: 0) {
                    ForEach(months) { month in
                        column(month, span: span, baseline: baseline)
                    }
                }
                if let averageValue {
                    HandDrawnRule(seed: 77)
                        .stroke(
                            Color.primary.opacity(0.35),
                            style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 5])
                        )
                        .frame(height: 3)
                        .offset(y: baseline - Self.plotHeight * averageValue / span - 1.5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(height: Self.plotHeight)

            HStack(spacing: 0) {
                ForEach(months) { month in
                    Text(month.month.month.formatted(.number))
                        .font(.system(.caption2, design: .serif).monospacedDigit())
                        .fontWeight(month.id == selectedID ? .semibold : .regular)
                        .foregroundStyle(month.id == selectedID ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
        .animation(.easeInOut(duration: 0.25), value: metric)
    }

    /// 一个月的柱子；整列都是点击区。没记过账的月份什么都不画，也不能点（点了只会看到 0 和一页空报告）。
    private func column(_ month: BillReportMonth, span: Double, baseline: CGFloat) -> some View {
        let value = metric.value(of: month.totals).doubleValue
        let height = Self.plotHeight * abs(value) / span
        let isEmpty = month.totals.transactionCount == 0
        let isHidden = month.isFuture && isEmpty
        let opacity: Double = if let selectedID, selectedID != month.id {
            0.25
        } else if !month.isCompleted {
            0.35
        } else {
            0.85
        }

        return Button {
            onSelect?(month)
        } label: {
            ZStack(alignment: .top) {
                Color.clear
                if !isHidden, height > 0 {
                    HandDrawnRule(seed: UInt64(month.id), axis: .vertical)
                        .stroke(Color.primary.opacity(opacity), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .frame(width: 8, height: max(height, 3))
                        .offset(y: value >= 0 ? baseline - max(height, 3) : baseline)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onSelect == nil || isEmpty)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([monthTitle(month.month), metric.title(locale: locale), amountText(metric.value(of: month.totals))]
            .joined(separator: ", "))
        .accessibilityAddTraits(month.id == selectedID ? [.isButton, .isSelected] : .isButton)
        .accessibilityHidden(isHidden)
        .accessibilityIdentifier("bill-report-month-\(month.id)")
    }
}

// MARK: - 几个数

/// 「这个月」「这一年」里的一格。
struct BillReportFact: Identifiable {
    /// 稳定标识。
    let id: String
    /// 小标题。
    let title: String
    /// 衬线大字。
    let value: String
    /// 下面一行小字。
    let detail: String?
}

/// 两列的几格数，中间和行间各一道淡手画线；大字号时改成一列。
private struct BillReportFactGrid: View {
    /// 要写的几格，按行从左到右。
    let facts: [BillReportFact]

    /// 是否排成一列（辅助功能字号）。
    let isStacked: Bool

    var body: some View {
        let columns = isStacked ? 1 : 2
        let rows = stride(from: 0, to: facts.count, by: columns).map { Array(facts[$0..<min($0 + columns, facts.count)]) }
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 {
                    HandDrawnRule(seed: UInt64(80 + index))
                        .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                        .frame(height: 3)
                        .accessibilityHidden(true)
                }
                HStack(alignment: .top, spacing: 0) {
                    cell(row[0])
                    if columns == 2 {
                        HandDrawnRule(seed: UInt64(90 + index), axis: .vertical)
                            .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                            .frame(width: 3)
                            .padding(.vertical, 10)
                            .accessibilityHidden(true)
                        if row.count > 1 {
                            cell(row[1])
                                .padding(.leading, 16)
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 一格：小标题、衬线大字、小字。
    private func cell(_ fact: BillReportFact) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(fact.title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(fact.value)
                .font(.system(.title3, design: .serif, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let detail = fact.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 14)
        .padding(.trailing, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("bill-report-fact-\(fact.id)")
    }
}

#if DEBUG
#Preview("Monthly report") {
    NavigationStack {
        BillReportView(scope: .month(HomeMonth.containing(.now, calendar: .current)))
            .navigationDestination(for: ProfileRoute.self) { $0.destination }
    }
    .modelContainer(try! HomeDesignPreviewData.makeContainer())
    .environment(\.locale, Locale(identifier: "zh-Hans"))
}

#Preview("Annual report · Dark") {
    NavigationStack {
        BillReportView(scope: .year(Calendar.current.component(.year, from: .now)))
            .navigationDestination(for: ProfileRoute.self) { $0.destination }
    }
    .modelContainer(try! HomeDesignPreviewData.makeContainer())
    .preferredColorScheme(.dark)
}
#endif
