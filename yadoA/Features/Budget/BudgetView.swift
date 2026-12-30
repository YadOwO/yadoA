import SwiftData
import SwiftUI

/// 预算页：没设过时直接是定预算的尺子，定好以后尺子上的墨线落成一道通到月底的坡。
///
/// 每月总预算人人免费，给分类单独设预算是会员功能；会员到期后已经设好的分类预算照常显示、可以取消，要改要加先看功能演示。
/// 从「我的」进来，设过以后点首页的汇总框也进来。规则见 `docs/rules/budget-rules.md`。
///
/// 这一层只读库、算好这个月要画的内容，交给 `BudgetPage`：拖尺子、拉豆子时页面每一帧都在变，
/// 这个月的流水不用跟着一遍遍重新加。
struct BudgetView: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    @Query private var budgets: [SpendingBudget]
    @Query private var categories: [BookkeepingCategory]
    /// 本月的收支。
    @Query private var monthTransactions: [AccountTransaction]

    /// 刚存好、查询还没刷新出来的总预算。
    @State private var savedTotal: Decimal?

    /// 手势提示看过没有，存在本机。
    static let gestureTipKey = "budget.tip.used"

    init(now: Date = .now) {
        let month = HomeMonth.containing(now, calendar: .current)
        _monthTransactions = Query(HomeOverviewPresentation.descriptor(for: month))
    }

    var body: some View {
        let catalog = BookkeepingCategoryCatalog(categories: categories)
        BudgetPage(
            presentation: BudgetMonthPresentation(
                budgets: budgets,
                savedTotal: savedTotal,
                transactions: monthTransactions,
                calendar: calendar,
                locale: locale,
                catalog: catalog
            ),
            budgets: budgets,
            catalog: catalog,
            monthTransactions: monthTransactions,
            savedTotal: $savedTotal
        )
    }
}

/// 预算页的内容和手势，见 `BudgetView`。
private struct BudgetPage: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    /// 两栏时右栏根页面要关掉自己用它。
    @Environment(\.tabDetailClose) private var closeDetail
    /// 会员：分类预算只给会员，没注入时不锁。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 这个月要画的内容。
    let presentation: BudgetMonthPresentation

    /// 全部预算。
    let budgets: [SpendingBudget]

    /// 分类目录。
    let catalog: BookkeepingCategoryCatalog

    /// 本月的收支，刚存好预算时重新算一次进度用。
    let monthTransactions: [AccountTransaction]

    /// 刚存好、查询还没刷新出来的总预算。
    @Binding var savedTotal: Decimal?

    /// 页面现在在做什么。
    private enum Stage: Equatable {
        /// 看这个月的预算。
        case overview
        /// 定预算；`nil` 是每月总预算，否则是某个支出分类。
        case setting(categoryKey: String?)
    }

    @State private var stage: Stage = .overview

    /// 是否已经按有没有预算决定过一开始看什么。
    @State private var didAppear = false

    /// 墨线画到了哪一步。
    @State private var line = BudgetLineValues(ruler: 0, unfold: 0, spent: 0)

    /// 正在定的金额。
    @State private var amount: Decimal = 0

    /// 尺子的刻度。
    @State private var scale = BudgetRulerScale(typicalAmount: 5_000)

    /// 尺子离零多远。
    @State private var rulerOffset: CGFloat = 0

    /// 尺子上标的参照。
    @State private var reference = BudgetReference()

    /// 正把豆子往下拉时，假设再花多少；没在拉时为 0。
    @State private var pullAmount: Decimal = 0

    /// 正在左右滑看哪一天；没在滑时为 `nil`。
    @State private var scrubDay: Int?

    /// 用过一次手势就不再提示。
    @AppStorage(BudgetView.gestureTipKey) private var didUseGestures = false

    /// 首页的框上次重画是哪个月；第一次定好预算时清零，回到首页就画一圈。
    @AppStorage(HomeBudgetFrameStore.drawnMonthKey) private var drawnMonth = 0

    /// 点了数字，正在用键盘输入。
    @State private var typedText = ""
    /// 键盘输入时的算式。
    @State private var calculator = AmountCalculator()
    @FocusState private var isTyping: Bool

    @State private var isRemoveConfirmationPresented = false
    @State private var isFailed = false
    @State private var isPresentingFeaturePreview = false

    /// 整数部分最多输几位：够日元、越南盾这类数字大的币种用，首页那行小字也还写得下。
    private static let maximumIntegerDigits = 9

    /// 分类预算是否对当前用户锁着。
    private var isCategoryLocked: Bool {
        !(membership?.isMember ?? true)
    }

    /// 文案工具，和账单报告共用。
    private var text: BillReportText {
        BillReportText(locale: locale, calendar: calendar, currencyCode: currencyCode)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    if case let .setting(categoryKey) = stage {
                        settingHeadline(categoryKey: categoryKey)
                            .transition(.opacity)
                    } else if let status = presentation.status {
                        overviewHeadline(status, presentation: presentation)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 158, alignment: .top)

                chart(presentation)

                if stage == .overview, let status = presentation.status {
                    overviewDetails(status, presentation: presentation)
                        .transition(.opacity)
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .readableContentWidth()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if case let .setting(categoryKey) = stage {
                settingActions(categoryKey: categoryKey)
                    .transition(.opacity)
            }
        }
        .paperPage()
        .navigationTitle(title(presentation.status))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar(hasTotal: presentation.status != nil) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("budget-page")
        .onAppear { start(with: presentation.status) }
        .onChange(of: presentation.status) { _, status in
            statusChanged(status)
        }
        .onChange(of: budgets.first(where: \.isTotal)?.amount) { _, stored in
            // 查询刷新出来了，改用库里的
            if stored != nil { savedTotal = nil }
        }
        .onChange(of: isTyping) { _, isTyping in
            // 输完了：数字太小、挤在零旁边时换一套细一点的刻度
            if !isTyping {
                calculator.finish()
                scale = scale.fitted(to: amount)
            }
        }
        .confirmationDialog(
            text.string("budget.remove.title"),
            isPresented: $isRemoveConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button(text.string("budget.remove"), role: .destructive) { remove(categoryKey: nil) }
                .accessibilityIdentifier("budget-remove-confirm")
            Button(text.string("common.cancel"), role: .cancel) {}
        } message: {
            Text(text.string("budget.remove.message"))
        }
        .alert(text.string("budget.failed"), isPresented: $isFailed) {
            Button(text.string("common.close"), role: .cancel) {}
        }
        .membershipFeaturePreview(.categoryBudgets, isPresented: $isPresentingFeaturePreview)
    }

    // MARK: - 顶部

    /// 「12月预算」；还没设时是「预算」。
    private func title(_ status: BudgetMonthStatus?) -> String {
        guard stage == .overview, let status else { return text.string("budget.title") }
        return text.format("budget.title.month_format", text.monthTitle(status.month))
    }

    @ToolbarContentBuilder
    private func toolbar(hasTotal: Bool) -> some ToolbarContent {
        if stage == .overview, hasTotal {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    beginSetting(categoryKey: nil)
                } label: {
                    Label(text.string("budget.edit"), systemImage: "pencil")
                }
                .accessibilityIdentifier("budget-edit")
            }
        } else if stage != .overview, hasTotal {
            // 改到一半不想改了，回到预算页
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showOverview()
                } label: {
                    Label(text.string("common.cancel"), systemImage: "xmark")
                }
                .accessibilityIdentifier("budget-setting-cancel")
            }
        }
        ToolbarItemGroup(placement: .keyboard) {
            if isTyping {
                AmountOperatorKeys.keys(identifierPrefix: "budget", locale: locale, text: typedBinding)
            }
            Spacer()
            Button(text.string("common.done")) { isTyping = false }
        }
    }

    // MARK: - 定预算

    /// 问一句、大号金额、平均每天多少。
    private func settingHeadline(categoryKey: String?) -> some View {
        VStack(spacing: 6) {
            Text(settingQuestion(categoryKey: categoryKey))
                .font(.system(.title3, design: .serif, weight: .semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            amountField
            Text(settingCaption)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
    }

    /// 金额下面的小字：正在输入算式时写结果，平时写平均每天多少，没有金额时写提示。
    /// 三种共用一行，下面的尺子不会跟着上下跳。
    private var settingCaption: String {
        if let result = calculator.result { return "= \(text.money(result))" }
        guard amount > 0 else { return text.string("budget.set.hint") }
        return text.format("budget.set.daily_format", dailyMoney(amount / 30))
    }

    /// 「每个月打算花多少」「餐饮，每个月打算花多少」。
    private func settingQuestion(categoryKey: String?) -> String {
        guard let categoryKey else { return text.string("budget.set.total") }
        let item = catalog.resolvedItem(direction: .expense, key: categoryKey)
        return text.format("budget.set.category_format", item.title(locale: locale))
    }

    /// 大号金额：平时跟着尺子走，点一下换成键盘输入。
    private var amountField: some View {
        ZStack {
            TextField(text.string("budget.set.total"), text: typedBinding, prompt: Text(verbatim: "0"))
                .keyboardType(BookkeepingCurrency.inputFractionDigits(for: currencyCode) > 0 ? .decimalPad : .numberPad)
                .focused($isTyping)
                .opacity(isTyping ? 1 : 0)
                .accessibilityHidden(!isTyping)
                .accessibilityIdentifier("budget-amount-field")
            if !isTyping {
                Button {
                    typedText = NSDecimalNumber(decimal: amount).stringValue
                        .replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
                    if amount == 0 { typedText = "" }
                    isTyping = true
                } label: {
                    Text(formattedAmount)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(text.string("budget.set.amount.hint"))
                .accessibilityIdentifier("budget-amount")
            }
        }
        .font(.system(size: 58, weight: .semibold, design: .serif))
        .monospacedDigit()
        .multilineTextAlignment(.center)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(maxWidth: .infinity, minHeight: 72)
    }

    /// 尺子上的整数不写小数；手动输入了小数才写。
    private var formattedAmount: String {
        amount == ForeignAmount.rounded(amount, fractionDigits: 0) ? text.wholeMoney(amount) : text.money(amount)
    }

    /// 键盘输入：不合法的字符不收，合法的立刻变成金额，尺子跟着滑过去；带运算符时按算式的结果算。
    private var typedBinding: Binding<String> {
        Binding {
            typedText
        } set: { newText in
            let digits = BookkeepingCurrency.inputFractionDigits(for: currencyCode)
            let separator = locale.decimalSeparator ?? "."
            // 先在副本上算，这次输入不收时算式保持原样
            var next = calculator
            guard isTyping,
                  let amountText = next.receive(newText, decimalSeparator: separator, fractionDigits: digits),
                  let normalized = AccountAmountParser.normalizedLiveAmountText(
                      amountText, decimalSeparator: ".", fractionDigits: digits
                  ),
                  normalized.prefix(while: { $0 != "." }).count <= Self.maximumIntegerDigits
            else { return }
            calculator = next
            typedText = AmountExpression.localizedText(next.expression ?? normalized, decimalSeparator: separator)
            let number = normalized.hasSuffix(".") ? String(normalized.dropLast()) : normalized
            amount = AccountAmountParser.cnyAmount(fromNormalized: number, fractionDigits: digits) ?? 0
        }
    }

    /// 贴在底部的两个按钮：定下来；先不设，或取消已有的预算。
    private func settingActions(categoryKey: String?) -> some View {
        let stored = budgets.first { $0.categoryKey == categoryKey }
        return VStack(spacing: 4) {
            Button(text.string("budget.set.confirm")) {
                confirm(categoryKey: categoryKey)
            }
            .buttonStyle(InkCapsuleButtonStyle(isFullWidth: true))
            .disabled(amount <= 0)
            .accessibilityIdentifier("budget-confirm")

            Button {
                if stored == nil {
                    skipSetting(categoryKey: categoryKey)
                } else if categoryKey == nil {
                    isRemoveConfirmationPresented = true
                } else {
                    remove(categoryKey: categoryKey)
                }
            } label: {
                Text(text.string(stored == nil ? "budget.set.skip" : "budget.remove"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(stored == nil ? "budget-skip" : "budget-remove")
        }
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .frame(maxWidth: ReadableContentWidth.maxContentWidth)
        .frame(maxWidth: .infinity)
        .background(Color(.paperBackground))
    }

    /// 能吸住尺子的参照。
    private var references: [Decimal] {
        [reference.lastMonth, reference.average].compactMap { $0 }.filter { $0 > 0 }
    }

    /// 尺子上标出来的参照。
    private var rulerNotes: [BudgetLineCanvas.RulerNote] {
        var notes: [BudgetLineCanvas.RulerNote] = []
        if let lastMonth = reference.lastMonth, lastMonth > 0 {
            notes.append(.init(
                offset: scale.offset(of: lastMonth),
                title: text.format("budget.set.last_month_format", text.wholeMoney(lastMonth))
            ))
        }
        if let average = reference.average, average > 0, average != reference.lastMonth {
            notes.append(.init(
                offset: scale.offset(of: average),
                title: text.format("budget.set.average_format", text.wholeMoney(average))
            ))
        }
        return notes
    }

    // MARK: - 墨线

    /// 墨线、尺子和手势；定预算和看预算是同一块画布，线才能从一个样子变成另一个样子。
    private func chart(_ presentation: BudgetMonthPresentation) -> some View {
        let status = presentation.status
        let budget = status?.budget ?? 0
        return BudgetLineCanvas(
            values: line,
            cumulative: presentation.cumulative.map { BudgetMonthStatus.fraction($0, of: budget) },
            dayCount: status?.dayCount ?? 30,
            runsOutDay: status?.runsOutDay,
            rulerOffset: rulerOffset,
            rulerNotes: rulerNotes,
            dayTitle: { text.dayNumber($0) },
            runsOutTitle: { day in
                text.format("budget.runs_out_format", dayTitle(day, in: status))
            },
            pullTitle: pullAmount > 0 ? "−\(text.wholeMoney(pullAmount))" : nil,
            todayTitle: text.string("budget.today")
        )
        .accessibilityHidden(true)
        .overlay(alignment: .top) {
            if stage != .overview {
                BudgetRuler(scale: $scale, references: references, amount: $amount, offset: $rulerOffset)
                    .frame(height: BudgetLineCanvas.height - BudgetLineCanvas.rulerY - 20)
                    .padding(.top, BudgetLineCanvas.rulerY + 20)
                    .transition(.opacity)
            }
        }
        .overlay {
            if stage == .overview, let status {
                gestureArea(status, presentation: presentation)
            }
        }
        .coordinateSpace(.named(BudgetChartGesture.coordinateSpace))
        .frame(height: BudgetLineCanvas.height)
    }

    /// 坡上的手势区域：整块左右滑，豆子附近还能往下拉。
    private func gestureArea(_ status: BudgetMonthStatus, presentation: BudgetMonthPresentation) -> some View {
        GeometryReader { proxy in
            let plot = BudgetPlot(size: proxy.size, dayCount: status.dayCount)
            let beanX = plot.point(day: Double(status.today), remaining: 0).x
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(BudgetChartGesture(recognizesPullDown: false) { handle($0, plot: plot, status: status) })
                Color.clear
                    .frame(width: 112, height: proxy.size.height)
                    .contentShape(Rectangle())
                    .gesture(BudgetChartGesture(recognizesPullDown: true) { handle($0, plot: plot, status: status) })
                    .offset(x: beanX - 56)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.string("budget.chart.accessibility"))
        .accessibilityValue(chartValue(status, presentation: presentation))
        .accessibilityAdjustableAction { direction in
            // 读屏用户上下轻扫，一天一天看
            let current = scrubDay ?? status.today
            switch direction {
            case .increment: setScrub(min(current + 1, status.dayCount), status: status)
            case .decrement: setScrub(max(current - 1, 1), status: status)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("budget-chart")
    }

    /// 读屏念的那一天和剩余。
    private func chartValue(_ status: BudgetMonthStatus, presentation: BudgetMonthPresentation) -> String {
        let day = scrubDay ?? status.today
        return "\(dayTitle(day, in: status)) \(text.money(presentation.remaining(onDay: day)))"
    }

    /// 处理坡上的手势。
    private func handle(_ event: BudgetChartGesture.Event, plot: BudgetPlot, status: BudgetMonthStatus) {
        switch event {
        case let .scrub(x):
            didUseGestures = true
            let day = plot.day(atX: x)
            if scrubDay == nil {
                // 手指不一定按在豆子上，豆子先赶过来
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) { line.scrub = day - Double(status.today) }
            } else {
                line.scrub = day - Double(status.today)
            }
            let shown = min(max(Int(day.rounded()), 1), status.dayCount)
            if shown != scrubDay {
                scrubDay = shown
                AppHaptics.play(.selection)
            }
        case let .pull(distance):
            guard !status.isOver else { return }
            didUseGestures = true
            pull(by: distance, plot: plot, status: status)
        case .ended:
            release()
        }
    }

    /// 拉豆子：拉得越远，假设花得越多；最多拉到不够花再多一点。
    private func pull(by distance: CGFloat, plot: BudgetPlot, status: BudgetMonthStatus) {
        let budget = BudgetMonthStatus.double(status.budget)
        let limit = BudgetMonthStatus.double(status.remaining) / budget + 0.06
        let fraction = min(max(Double((distance - 8) / plot.area.height) * 0.8, 0), limit)
        line.pull = fraction

        let unit = pullScale(for: status).pullUnit
        let steps = Int((fraction * budget / BudgetMonthStatus.double(unit)).rounded(.down))
        let newAmount = Decimal(steps) * unit
        guard newAmount != pullAmount else { return }
        let wasEnough = pullAmount <= status.remaining
        let isEnough = newAmount <= status.remaining
        if pullAmount == 0 {
            AppHaptics.play(.begin)
        } else if wasEnough, !isEnough {
            AppHaptics.play(.warning)
        } else if steps % 5 == 0 {
            AppHaptics.play(.selection)
        }
        pullAmount = newAmount
    }

    /// 试花的金额按预算大小取整，和尺子同一套刻度。
    private func pullScale(for status: BudgetMonthStatus) -> BudgetRulerScale {
        BudgetRulerScale(typicalAmount: status.budget)
    }

    /// 松手：豆子弹回今天。
    private func release() {
        if pullAmount > 0 { AppHaptics.play(.dismiss) }
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.42)) { line.pull = 0 }
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.82)) { line.scrub = 0 }
        pullAmount = 0
        scrubDay = nil
    }

    /// 读屏逐日查看。
    private func setScrub(_ day: Int, status: BudgetMonthStatus) {
        scrubDay = day == status.today ? nil : day
        line.scrub = Double(day - status.today)
    }

    // MARK: - 看预算

    /// 大字：还能花多少；拉豆子、左右滑时换成对应的说法。
    private func overviewHeadline(_ status: BudgetMonthStatus, presentation: BudgetMonthPresentation) -> some View {
        let headline = headline(status, presentation: presentation)
        return VStack(alignment: .leading, spacing: 4) {
            Text(headline.label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(headline.amount)
                .font(.system(size: 46, weight: .semibold, design: .serif))
                .monospacedDigit()
                .foregroundStyle(headline.isWarning ? Color(.ledgerRed) : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityIdentifier("budget-headline-amount")
            Text(headline.detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("budget-headline")
    }

    /// 顶部三行字。
    private struct Headline {
        let label: String
        let amount: String
        let detail: String
        var isWarning = false
    }

    /// 现在该写哪三行。
    private func headline(_ status: BudgetMonthStatus, presentation: BudgetMonthPresentation) -> Headline {
        if let day = scrubDay {
            let title = dayTitle(day, in: status)
            let left = presentation.remaining(onDay: day)
            if day > status.today {
                return Headline(
                    label: text.format("budget.scrub.future_title_format", title),
                    amount: text.wholeMoney(left),
                    detail: text.string("budget.scrub.future_detail")
                )
            }
            return Headline(
                label: title,
                amount: text.money(left),
                detail: text.format("budget.scrub.past_detail_format", text.money(presentation.dailySpent[day - 1])),
                isWarning: left < 0
            )
        }
        if pullAmount > 0 {
            let label = text.format("budget.pull.title_format", text.wholeMoney(pullAmount))
            let left = status.remaining - pullAmount
            if left < 0 {
                return Headline(
                    label: label,
                    amount: text.format("budget.pull.short_format", text.money(-left)),
                    detail: text.string("budget.pull.short_detail"),
                    isWarning: true
                )
            }
            let daily = status.dailyAllowance(afterSpending: pullAmount)
            return Headline(
                label: label,
                amount: text.money(left),
                detail: text.format(
                    "budget.pull.detail_format",
                    dailyMoney(daily),
                    dailyMoney(status.dailyAllowance() - daily)
                )
            )
        }
        let days = status.daysLeft.formatted(.number.locale(locale))
        if status.isOver {
            return Headline(
                label: text.string("budget.over"),
                amount: text.money(-status.remaining),
                detail: text.format("budget.over.detail_format", days),
                isWarning: true
            )
        }
        // 今天那句和首页、小组件写同一个数
        let today = status.todayBudget
        let detail = switch today.state {
        case let .overToday(amount):
            text.format("budget.left.over_today_format", todayMoney(amount), dailyMoney(today.dailyFromTomorrow))
        case let .left(amount), let .overMonth(amount):
            text.format("budget.left.detail_format", days, todayMoney(amount))
        }
        return Headline(
            label: text.string("budget.left"),
            amount: text.money(status.remaining),
            detail: detail
        )
    }

    /// 坡下面：手势提示和分类预算。
    private func overviewDetails(_ status: BudgetMonthStatus, presentation: BudgetMonthPresentation) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !didUseGestures, !status.isOver {
                Text(text.string("budget.tip"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }

            HStack(spacing: 8) {
                Text(text.string("budget.category.title"))
                    .font(.system(.headline, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                if isCategoryLocked { MembershipBadge() }
                Spacer(minLength: 8)
                addCategoryButton(presentation.availableCategories)
            }
            .padding(.top, 28)

            ForEach(presentation.categories) { category in
                BudgetCategoryRow(category: category, currencyCode: currencyCode) {
                    if isCategoryLocked {
                        isPresentingFeaturePreview = true
                    } else {
                        beginSetting(categoryKey: category.key)
                    }
                }
                .contextMenu {
                    // 会员到期后也能取消已经设好的
                    Button(role: .destructive) {
                        remove(categoryKey: category.key)
                    } label: {
                        Label(text.string("budget.remove"), systemImage: "trash")
                    }
                }
            }
        }
        .padding(.horizontal, 24)
    }

    /// 「＋ 单独设一个」：会员点开选分类，非会员看功能演示。
    @ViewBuilder
    private func addCategoryButton(_ items: [BookkeepingCategoryItem]) -> some View {
        let label = Label(text.string("budget.category.add"), systemImage: "plus")
            .font(.subheadline.weight(.medium))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        if isCategoryLocked {
            Button { isPresentingFeaturePreview = true } label: { label }
                .buttonStyle(.plain)
                .accessibilityHint(text.string("membership.locked.hint"))
                .accessibilityIdentifier("budget-category-add")
        } else if !items.isEmpty {
            Menu {
                ForEach(items) { item in
                    Button {
                        beginSetting(categoryKey: item.key)
                    } label: {
                        Label(item.title(locale: locale), systemImage: item.symbolName)
                    }
                }
            } label: {
                label
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("budget-category-add")
        }
    }

    /// 「12月8日」。
    private func dayTitle(_ day: Int, in status: BudgetMonthStatus?) -> String {
        guard let status else { return text.dayNumber(day) }
        return text.dayTitle(status.month.value * 100 + day)
    }

    /// 每天约多少：十块以上只写整数，再小的保留小数。
    private func dailyMoney(_ amount: Decimal) -> String {
        BudgetDailyText.string(amount, locale: locale, currencyCode: currencyCode)
    }

    /// 今天还能花、多花了多少：有零头才写小数。
    private func todayMoney(_ amount: Decimal) -> String {
        BudgetToday.money(amount, locale: locale, currencyCode: currencyCode)
    }

    // MARK: - 动作

    /// 第一次出现：没有总预算就直接定，有就让墨线从首页的框展开成坡。
    private func start(with status: BudgetMonthStatus?) {
        guard !didAppear else { return }
        didAppear = true
        guard let status else {
            line = BudgetLineValues(ruler: 1, unfold: 1, spent: 0)
            prepareSetting(categoryKey: nil)
            stage = .setting(categoryKey: nil)
            return
        }
        line = BudgetLineValues(ruler: 0, unfold: reduceMotion ? 1 : 0, spent: status.spentFraction)
        guard !reduceMotion else { return }
        // 等页面推进来一半再展开，看得到是那个框变过来的
        withAnimation(.spring(response: 0.62, dampingFraction: 0.8).delay(0.24)) { line.unfold = 1 }
    }

    /// 预算或这个月的支出变了：坡跟着落到新的位置；总预算没了就回到尺子。
    private func statusChanged(_ status: BudgetMonthStatus?) {
        guard didAppear, stage == .overview else { return }
        if let status {
            withAnimation(reduceMotion ? nil : .spring(response: 0.7, dampingFraction: 0.85)) {
                line.spent = status.spentFraction
            }
        } else {
            beginSetting(categoryKey: nil)
        }
    }

    /// 算好参照、刻度和一开始的金额。
    private func prepareSetting(categoryKey: String?) {
        let month = HomeMonth.containing(.now, calendar: calendar)
        let range = BudgetReference.dayRange(before: month)
        let transactions = (try? modelContext.fetch(
            AccountTransaction.bookkeepingEntriesDescriptor(from: range.lowerBound, through: range.upperBound)
        )) ?? []
        reference = BudgetReference(transactions: transactions, month: month, categoryKey: categoryKey)

        let stored = budgets.first { $0.categoryKey == categoryKey }?.amount
        // 没有记录可参照时，按人民币五千（分类一千）换成账本币种估一个
        let typical = stored ?? reference.lastMonth ?? reference.average
            ?? MembershipFeatureSamples.amount(categoryKey == nil ? 5_000 : 1_000, currencyCode: currencyCode)
        scale = BudgetRulerScale(typicalAmount: typical)
        amount = stored ?? scale.amount(atOffset: scale.offset(of: typical), references: [])
        rulerOffset = scale.offset(of: amount)
        typedText = ""
    }

    /// 从看预算换到定预算：坡收回成尺子上的一条直线。
    private func beginSetting(categoryKey: String?) {
        prepareSetting(categoryKey: categoryKey)
        // 读屏逐日查看没有松手事件，在这里清掉临时状态，回到看预算时从今天看起
        scrubDay = nil
        pullAmount = 0
        withAnimation(reduceMotion ? nil : .spring(response: 0.52, dampingFraction: 0.84)) {
            stage = .setting(categoryKey: categoryKey)
            line.ruler = 1
            line.unfold = 1
            line.spent = 0
            line.pull = 0
            line.scrub = 0
        }
    }

    /// 回到看预算：直线先落成一整条坡，再把花掉的那段变淡。
    ///
    /// - Parameter status: 刚存好的总预算算出来的进度；为 `nil` 时用现在的。
    private func showOverview(_ status: BudgetMonthStatus? = nil) {
        isTyping = false
        guard let target = status ?? presentation.status else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.8)) {
            stage = .overview
            line.ruler = 0
            line.unfold = 1
        }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.9).delay(0.3)) {
            line.spent = target.spentFraction
        }
    }

    /// 定下来：存好，再回到看预算。
    private func confirm(categoryKey: String?) {
        guard amount > 0 else { return }
        let previous = budgets.first { $0.categoryKey == categoryKey }?.amount
        do {
            try LocalBudgetRepository(container: modelContext.container).setBudget(amount, categoryKey: categoryKey)
        } catch {
            AppHaptics.play(.error)
            isFailed = true
            return
        }
        AppHaptics.play(.landing)
        // 金额没改就只是回去看，不用说改好了
        if previous != amount {
            showToast(previous == nil ? "budget.toast.set" : "budget.toast.changed", categoryKey: categoryKey)
        }
        guard categoryKey == nil else {
            showOverview()
            return
        }
        if previous != amount { savedTotal = amount }
        if previous == nil { drawnMonth = 0 }
        showOverview(BudgetMonthPresentation(
            budgets: budgets,
            savedTotal: amount,
            transactions: monthTransactions,
            calendar: calendar,
            locale: locale,
            catalog: catalog
        ).status)
    }

    /// 先不设：总预算直接关掉这一页，分类预算回到看预算。
    private func skipSetting(categoryKey: String?) {
        guard categoryKey == nil else {
            showOverview()
            return
        }
        close()
    }

    /// 取消一条预算；取消总预算后关掉这一页。
    private func remove(categoryKey: String?) {
        do {
            try LocalBudgetRepository(container: modelContext.container).removeBudget(categoryKey: categoryKey)
        } catch {
            AppHaptics.play(.error)
            isFailed = true
            return
        }
        AppHaptics.play(.destructive)
        showToast("budget.toast.removed", categoryKey: categoryKey)
        if categoryKey == nil {
            savedTotal = nil
            close()
        } else if stage != .overview {
            showOverview()
        }
    }

    /// 弹一条轻提示；分类预算写上是哪个分类的。取消总预算会关掉这一页，所以交给 `AppToastCenter`。
    ///
    /// - Parameters:
    ///   - key: 总预算的文案；分类的是它后面加 `.category_format`。
    ///   - categoryKey: 哪个支出分类；`nil` 是每月总预算。
    private func showToast(_ key: String, categoryKey: String?) {
        guard let categoryKey else {
            AppToastCenter.shared.show(.success(text.string(key)))
            return
        }
        let title = catalog.resolvedItem(direction: .expense, key: categoryKey).title(locale: locale)
        AppToastCenter.shared.show(.success(text.format("\(key).category_format", title)))
    }

    /// 关掉这一页；两栏时右栏根页面要经过容器关。
    private func close() {
        isTyping = false
        if let closeDetail {
            closeDetail()
        } else {
            dismiss()
        }
    }
}

/// 一个分类预算的一行：名称、还剩多少，行底那条线就是它的预算。会员功能演示也用它。
struct BudgetCategoryRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 这个分类的进度。
    let category: BudgetCategoryStatus

    /// 账本币种。
    let currencyCode: String

    /// 点这一行。
    let action: () -> Void

    /// 墨线画到哪了；出现时从一整条黑的开始扣。
    @State private var shownFraction: Double = 0

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    Text(category.title)
                        .font(.body)
                    Spacer(minLength: 8)
                    Text(AccountLocalization.formatted(
                        category.isOver ? "budget.category.over_format" : "budget.category.left_format",
                        value: abs(category.remaining).formattedCurrency(locale: locale, currencyCode: currencyCode),
                        locale: locale
                    ))
                    .font(.system(.callout, design: .serif).monospacedDigit())
                    .foregroundStyle(category.isOver ? Color(.ledgerRed) : .primary)
                    .contentTransition(.numericText())
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                BudgetRowInk(spent: shownFraction, seed: category.key.handDrawnSeed)
            }
            .padding(.top, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("budget-category-\(category.key)")
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.8).delay(0.25)) {
                shownFraction = category.spentFraction
            }
        }
        .onChange(of: category.spentFraction) { _, fraction in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.5)) { shownFraction = fraction }
        }
    }
}

/// 预算页「每天约 ¥213」里的金额怎么写；今天还能花多少用 `BudgetToday.money`。
enum BudgetDailyText {
    /// 十块以上往下取整写整数，再小的按币种保留小数。
    ///
    /// - Parameters:
    ///   - amount: 平均到每天的金额。
    ///   - locale: 语言环境。
    ///   - currencyCode: 账本币种。
    static func string(_ amount: Decimal, locale: Locale, currencyCode: String) -> String {
        guard amount >= 10 else { return amount.formattedCurrency(locale: locale, currencyCode: currencyCode) }
        return amount.formatted(
            .currency(code: currencyCode).precision(.fractionLength(0)).rounded(rule: .down).locale(locale)
        )
    }
}

#if DEBUG
#Preview("预算") {
    NavigationStack {
        BudgetView()
    }
    .environment(\.locale, Locale(identifier: "zh-Hans"))
    .modelContainer(try! AccountDataContainer.inMemory().modelContainer)
}
#endif
