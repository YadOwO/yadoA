import SwiftData
import SwiftUI

/// 导航栏中部的月份：衬线字加一个向下的小箭头，首页和日历共用。
private struct HomeMonthSelectorLabel: View {
    /// 当前语言环境下的月份标题。
    let formattedMonth: String

    var body: some View {
        HStack(spacing: 6) {
            Text(formattedMonth)
                .font(.system(.headline, design: .serif))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// 日历顶部的月份入口，点开年月滚轮。
struct HomeMonthSelectorButton: View {
    @Environment(\.locale) private var locale

    /// 当前语言环境下的月份标题。
    let formattedMonth: String

    /// 自动化标识。
    let identifier: String

    /// 用户点击月份入口后的回调。
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HomeMonthSelectorLabel(formattedMonth: formattedMonth)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            AccountLocalization.formatted("home.month.selector.accessibility", value: formattedMonth, locale: locale)
        )
        .accessibilityIdentifier(identifier)
    }
}

/// 首页顶部的月份：点一下打开日历；按住弹出最近几个月，点一个直接换过去，不用先进日历。
struct HomeMonthSelectorMenu: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 按住时列几个月，含本月。
    static let recentMonthCount = 6

    /// 首页正在看的月份。
    let month: HomeMonth

    /// 今天，从它往前列月份。
    let today: Date

    /// 点了一下：打开日历。
    let onOpenCalendar: () -> Void

    /// 按住后选了一个月。
    let onSelectMonth: (HomeMonth) -> Void

    /// 按住后要选更早的月份：打开年月滚轮。
    let onPickOtherMonth: () -> Void

    /// 按住时列出的月份：从本月往前，新的在上。
    ///
    /// - Parameters:
    ///   - today: 今天。
    ///   - calendar: 提供时区的日历。
    static func recentMonths(today: Date, calendar: Calendar) -> [HomeMonth] {
        let current = HomeMonth.containing(today, calendar: calendar)
        return (0 ..< recentMonthCount).compactMap { current.adding(months: -$0, calendar: calendar) }
    }

    var body: some View {
        Menu {
            ForEach(Self.recentMonths(today: today, calendar: calendar), id: \.value) { recent in
                Button {
                    onSelectMonth(recent)
                } label: {
                    if recent == month {
                        Label(title(recent), systemImage: "checkmark")
                    } else {
                        Text(title(recent))
                    }
                }
            }
            Divider()
            Button(text("home.month.menu.other"), systemImage: "calendar", action: onPickOtherMonth)
        } label: {
            HomeMonthSelectorLabel(formattedMonth: title(month))
        } primaryAction: {
            onOpenCalendar()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        // 列表从标题往下展开，本月一直在最上面
        .menuOrder(.fixed)
        .accessibilityLabel(
            AccountLocalization.formatted("home.month.selector.accessibility", value: title(month), locale: locale)
        )
        .accessibilityIdentifier("home-month-selector")
    }

    /// 「2026年12月」，与月份投影里的标题同一写法。
    private func title(_ month: HomeMonth) -> String {
        month.formatted(locale: locale, calendar: calendar)
    }

    /// 按应用当前语言解析文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 首页固定头部：单行展示月度支出、收入和金额显隐控制，尽量把空间留给明细。
///
/// 设了每月预算、看的又是本月时，框本身就是预算：花掉的那段变淡，豆子站在今天，点一下进预算页（见 `BudgetFrameInk`）。
///
/// 会员的汇总框右上角盖一枚会员印，像收据上盖的章，只是身份记号，不响应点击。
struct HomeOverviewHeader: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(MembershipStore.self) private var membership: MembershipStore?
    @Environment(\.showsChristmasDecoration) private var showsChristmas
    @Environment(\.ledgerCurrencyCode) private var currencyCode

    /// 用户选择的启动页面；记账页是启动页时汇总框才带装饰。
    @AppStorage(AppStartPage.storageKey) private var startPage: AppStartPage = .home

    /// 当前月份的已本地化展示数据。
    let monthPresentation: HomeOverviewMonthPresentation

    /// 每月预算的进度；没设预算或看的不是本月时为 `nil`，汇总框和原来一样。
    var budget: BudgetMonthStatus?

    /// 是否展示收入和支出的实际金额。
    @Binding var areAmountsVisible: Bool

    /// 上次把预算画满一圈是哪个月。
    @AppStorage(HomeBudgetFrameStore.drawnMonthKey) private var drawnBudgetMonth = 0

    /// 正在重画那一圈时画到了哪一步；平时为 `nil`，直接画成现在的样子。
    @State private var budgetIntro: BudgetFrameValues?

    /// 这次打开以后已经画过的月份；万一本机存不下来，也不会一直停在空白上。
    @State private var playedBudgetMonth: Int?

    /// 上次看到时豆子站在哪天；今天第一次看到时从那里滚过来。
    @AppStorage(HomeBudgetFrameStore.beanDayKey) private var lastBeanDay = 0

    /// 预算引导看过没有，只弹一次。
    @AppStorage(HomeBudgetGuideCard.seenKey) private var didSeeBudgetGuide = false

    /// 是否正从框上弹出预算引导。
    @State private var isBudgetGuidePresented = false

    /// 画圈、滚豆子、弹引导这一串是不是正在走。
    @State private var isPlayingBudget = false

    /// 首页是否正显示在屏幕上；在别的 Tab 上定好预算时不在看不见的地方画。
    @State private var isOnScreen = false

    /// 记账页是不是启动页，是的话框带装饰。
    private var isStartPage: Bool { startPage == .home }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            let notes = budget.map {
                HomeBudgetNotes(status: $0, isVisible: areAmountsVisible, locale: locale, currencyCode: currencyCode)
            }
            let summaryLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            let summary = summaryLayout {
                HomeSummaryColumn(
                    title: AccountLocalization.string("home.summary.expense", locale: locale),
                    amount: monthPresentation.expenseTotal,
                    isVisible: areAmountsVisible,
                    isIncome: false,
                    note: notes?.left,
                    isNoteWarning: notes?.isOver == true,
                    locale: locale
                )

                HomeSummaryColumn(
                    title: AccountLocalization.string("home.summary.income", locale: locale),
                    amount: monthPresentation.incomeTotal,
                    isVisible: areAmountsVisible,
                    isIncome: true,
                    note: notes?.daily,
                    locale: locale
                )
            }

            if budget != nil {
                TabRouteLink(value: HomeRoute.budget, marksSelection: false) {
                    summary.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(AccountLocalization.string("budget.home.hint", locale: locale))
                .accessibilityIdentifier("home-budget-link")
            } else {
                summary
            }

            visibilityButton
        }
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .padding(.vertical, 14)
        // 汇总不垫灰色卡片，用一笔画成的墨线框圈出来；框内铺纸色，流水从下方滑过时不会透上来。
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(.paperBackground))
            if let budget {
                budgetInk(budget, layer: .line)
            } else {
                HandDrawnBox(cornerRadius: 22, seed: 7)
                    .stroke(
                        Color.primary.opacity(0.85),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )
            }
        }
        // 设了预算就不画缝线、不贴胶带：缝线和变淡的墨线分不清，胶带会盖住预算起笔的地方
        .startPageDecoration(isEnabled: isStartPage, cornerRadius: 22, seed: 7, showsTrim: budget == nil)
        // 圣诞季框顶落雪、插冬青，框底挂彩灯；和印一样加在装饰之后压住缝线，按装饰多占的边距找回框本身
        .christmasBoxDecoration(
            isEnabled: showsChristmas,
            showsLights: true,
            boxInsets: StartPageDecorationLayout.outsets(isEnabled: isStartPage),
            placement: .homeSummary
        )
        // 豆子画在雪和彩灯上面，月初走到雪底下时也看得见
        .overlay {
            if let budget {
                budgetInk(budget, layer: .bean)
                    .padding(StartPageDecorationLayout.outsets(isEnabled: isStartPage))
            }
        }
        // 每天、每次回到首页看一次
        .task(id: budget?.dayValue) { await playBudgetSequence() }
        .onChange(of: drawnBudgetMonth) { _, month in
            guard month == 0 else { return }
            playedBudgetMonth = nil
            // 宽屏两栏时首页一直在左边，在右边第一次定好预算也画一圈；不在屏幕上时等回来再画
            guard isOnScreen else { return }
            Task { await playBudgetSequence() }
        }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .popover(isPresented: $isBudgetGuidePresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            HomeBudgetGuideCard { isBudgetGuidePresented = false }
                // 真正弹出来才算看过，弹不出来下次还有机会
                .onAppear { didSeeBudgetGuide = true }
                .presentationCompactAdaptation(.popover)
        }
        // 印加在装饰之后才能压住缝线；按装饰多占的边距找回汇总框本身的右上角
        .overlay(alignment: .topTrailing) {
            if membership?.showsMemberMark == true {
                let outsets = StartPageDecorationLayout.outsets(isEnabled: isStartPage)
                MembershipSeal(
                    size: 30,
                    seed: "home.summary.seal".handDrawnSeed,
                    angle: -9,
                    placement: .homeSummary,
                    wearsSantaHat: showsChristmas
                )
                    // 一半压在框线上、一半落在纸面外
                    .offset(x: -(18 + outsets.trailing), y: -13 + outsets.top)
            }
        }
        .padding(.horizontal, 20)
        // 圣诞季上下多留一点：上面给冬青和印上的帽子，下面给彩灯
        .padding(.top, 8 + (showsChristmas ? ChristmasDecorationLayout.topClearance : 0))
        .padding(.bottom, 16 + (showsChristmas ? ChristmasDecorationLayout.lightsClearance : 0))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-fixed-header")
    }

    /// 框上的预算墨线或豆子；进度变了自己动画过去。
    private func budgetInk(_ budget: BudgetMonthStatus, layer: BudgetFrameInk.Layer) -> some View {
        BudgetFrameInk(values: displayedValues(of: budget), layer: layer)
            // 只盯预算本身的变化（记一笔、改预算）；盯着正在画的进度的话，会盖掉重画那一圈自己的动画
            .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.85), value: BudgetFrameValues(budget))
    }

    /// 现在该画成什么样：正在重画时画到哪算哪；轮到重画、还没开始的那一下先空着，不闪一下画好的样子。
    /// 豆子今天还没滚过时同样先站在上次的位置。
    private func displayedValues(of budget: BudgetMonthStatus) -> BudgetFrameValues {
        if let budgetIntro { return budgetIntro }
        guard !reduceMotion else { return BudgetFrameValues(budget) }
        if needsBudgetIntro(budget) { return .blank }
        if let day = previousBeanDay(budget) { return BudgetFrameValues(budget, beanOn: day) }
        return BudgetFrameValues(budget)
    }

    /// 这个月是不是还没画过那一圈；重新定预算会把本机记录清零，那时再画一次。
    private func needsBudgetIntro(_ budget: BudgetMonthStatus) -> Bool {
        drawnBudgetMonth != budget.month.value && playedBudgetMonth != budget.month.value
    }

    /// 豆子上次停在几号；今天已经走过、或隔了月份时为 `nil`。
    private func previousBeanDay(_ budget: BudgetMonthStatus) -> Int? {
        HomeBudgetFrameStore.previousBeanDay(stored: lastBeanDay, today: budget.dayValue)
    }

    /// 首页露出来以后依次走：该画圈就画一圈，今天还没走过就让豆子滚到今天，第一次有预算时弹出引导。
    private func playBudgetSequence() async {
        guard budget != nil, !isPlayingBudget else { return }
        isPlayingBudget = true
        defer { isPlayingBudget = false }
        await playBudgetIntroIfNeeded()
        await rollBeanIfNeeded()
        guard !didSeeBudgetGuide,
              (try? await Task.sleep(for: .milliseconds(350))) != nil,
              budget != nil, isOnScreen
        else { return }
        isBudgetGuidePresented = true
    }

    /// 今天第一次看到时，豆子从上次的位置沿着框滚到今天。
    private func rollBeanIfNeeded() async {
        guard !Task.isCancelled, let budget else { return }
        let previous = previousBeanDay(budget)
        guard let previous, !reduceMotion else {
            lastBeanDay = budget.dayValue
            return
        }
        budgetIntro = BudgetFrameValues(budget, beanOn: previous)
        lastBeanDay = budget.dayValue
        defer { budgetIntro = nil }
        // 等页面出来站稳了再滚，不然看不见
        guard (try? await Task.sleep(for: .milliseconds(450))) != nil else { return }
        withAnimation(.easeInOut(duration: HomeBudgetFrameStore.rollDuration)) {
            budgetIntro = BudgetFrameValues(self.budget ?? budget)
        }
        guard (try? await Task.sleep(for: .seconds(HomeBudgetFrameStore.rollDuration))) != nil else { return }
        AppHaptics.play(.selection)
    }

    /// 第一次定好预算、每个月第一次看到时，从左上角画满一圈，再把花掉的那段变淡、豆子走到今天。
    private func playBudgetIntroIfNeeded() async {
        guard let budget, budgetIntro == nil, needsBudgetIntro(budget) else { return }
        playedBudgetMonth = budget.month.value
        guard !reduceMotion else {
            drawnBudgetMonth = budget.month.value
            return
        }
        budgetIntro = .blank
        drawnBudgetMonth = budget.month.value
        // 中途离开页面也要收尾，不能停在画了一半的样子
        defer { budgetIntro = nil }
        // 等页面返回的转场走完一大半
        guard (try? await Task.sleep(for: .milliseconds(260))) != nil else { return }
        withAnimation(.easeInOut(duration: HomeBudgetFrameStore.drawDuration)) { budgetIntro = .full }
        guard (try? await Task.sleep(for: .seconds(HomeBudgetFrameStore.drawDuration))) != nil else { return }
        AppHaptics.play(.landing)
        withAnimation(.easeInOut(duration: HomeBudgetFrameStore.settleDuration)) {
            budgetIntro = BudgetFrameValues(self.budget ?? budget)
        }
        try? await Task.sleep(for: .seconds(HomeBudgetFrameStore.settleDuration))
    }

    /// 金额显隐开关；只保留图标本身，点击区域保持 44pt。
    private var visibilityButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                areAmountsVisible.toggle()
            }
        } label: {
            Image(systemName: areAmountsVisible ? "eye" : "eye.slash")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            Text(
                AccountLocalization.string(
                    areAmountsVisible
                        ? "home.summary.hide"
                        : "home.summary.show",
                    locale: locale
                )
            )
        )
        .accessibilityValue(
            Text(
                AccountLocalization.string(
                    areAmountsVisible
                        ? "home.summary.visible"
                        : "home.summary.hidden",
                    locale: locale
                )
            )
        )
        .accessibilityIdentifier("home-summary-visibility")
    }
}

/// 首页顶部单个收入或支出汇总列。
private struct HomeSummaryColumn: View {
    @Environment(\.ledgerCurrencyCode) private var currencyCode

    /// 汇总标题。
    let title: String

    /// 精确的月度金额。
    let amount: Decimal

    /// 是否显示实际金额。
    let isVisible: Bool

    /// 是否为收入列，用于稳定生成自动化标识。
    let isIncome: Bool

    /// 金额下面的一行小字：设了预算时写这个月、今天还能花多少；为 `nil` 时不占位置。
    var note: String?

    /// 小字是否写成红的（花超了）。
    var isNoteWarning = false

    /// 当前语言环境。
    let locale: Locale

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: isIncome ? "arrow.down.left" : "arrow.up.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text(isVisible ? formattedAmount : AccountLocalization.string("home.summary.mask", locale: locale))
                // 金额用衬线数字，像账本上写下的数目。
                .font(.system(.title, design: .serif, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
                .accessibilityLabel(Text(title))
                .accessibilityValue(
                    Text(
                        isVisible
                            ? formattedAmount
                            : AccountLocalization.string("home.summary.hidden", locale: locale)
                    )
                )
                .accessibilityIdentifier(isIncome ? "home-summary-income" : "home-summary-expense")
            if let note {
                Text(note)
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(isNoteWarning ? Color(.ledgerRed) : (isIncome ? .secondary : .primary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                    .accessibilityIdentifier(isIncome ? "home-budget-daily" : "home-budget-left")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 按账本币种格式化金额。
    private var formattedAmount: String {
        amount.formattedCurrency(locale: locale, currencyCode: currencyCode)
    }
}
