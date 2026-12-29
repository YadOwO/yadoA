import SwiftData
import SwiftUI

/// 首页的日历：点顶部的月份打开，每格写当天的结余，点一天在下面列出那天的每一笔。
///
/// 换月也在这里：左右滑或点箭头翻一个月，点年月打开原来的滚轮；关掉后首页停在翻到的那个月。
/// 规则见 `docs/rules/home-calendar-rules.md`。
struct HomeCalendarView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var environmentCalendar
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 横着滑过这么远就翻一个月；一次滑动只翻一次。
    private static let flipDistance: CGFloat = 40

    /// 新的月份从旁边多远的地方滑进来。
    private static let flipOffset: CGFloat = 60

    /// 解析分类名称与图标的目录。
    let catalog: BookkeepingCategoryCatalog

    /// 当前账户快照，判断哪些流水还能修改。
    let accounts: [Account]

    /// 首页正在播放的变更提示；在日历里改了一笔，同样划掉旧值、写上新值。
    let rowMarks: [HomeRowMark]

    /// 今天；由首页给出，跨过零点时跟着换。
    let today: Date

    /// 翻到了别的月份，首页在底下跟着换。
    let onMonthChange: (HomeMonth) -> Void

    /// 为点到的一笔准备半屏小票；这笔流水改不了时返回 `nil`，改为进入详情。
    let makeQuickEdit: (UUID, BookkeepingEntryFormField?) -> HomeQuickEditRequest?

    /// 保存小票里的修改；失败时抛出，小票保留草稿并提示重试。
    let onSaveQuickEdit: (DiningExpenseEditDraft) throws -> Void

    /// 关掉日历再打开这笔流水的详情；不在两栏容器里（例如预览）时为空，不提供这个入口。
    let onOpenDetail: ((UUID) -> Void)?

    /// 当前展示的月份。
    @State private var month: HomeMonth

    /// 首页现在停在哪个月，避免重复通知。
    @State private var reportedMonth: HomeMonth

    /// 用户点过的一天；换月时清空，落到那个月的默认一天。
    @State private var pickedDay: Int?

    /// 新月份滑进来的起点：往后翻从右边来，往前翻从左边来。
    @State private var flipStartOffset = Self.flipOffset

    /// 这次横滑从哪里开始；手指抬起后为 `nil`。
    @State private var swipeStartX: CGFloat?

    /// 这次横滑是否已经翻过一个月。
    @State private var hasFlipped = false

    /// 是否打开年月滚轮。
    @State private var isPickingMonth = false

    /// 正在半屏小票里修改的流水；存在首页，首页要收起日历前先看有没有正在改的。
    @Binding private var quickEdit: HomeQuickEditRequest?

    /// 创建日历。
    ///
    /// - Parameters:
    ///   - initialMonth: 首页正在看的月份。
    ///   - catalog: 解析分类名称与图标的目录。
    ///   - accounts: 当前账户快照。
    ///   - rowMarks: 首页正在播放的变更提示。
    ///   - today: 今天。
    ///   - quickEdit: 正在半屏小票里修改的流水。
    ///   - onMonthChange: 翻到别的月份后的回调。
    ///   - makeQuickEdit: 为点到的一笔准备半屏小票。
    ///   - onSaveQuickEdit: 保存小票里的修改。
    ///   - onOpenDetail: 关掉日历并打开详情；为空时不提供入口。
    init(
        initialMonth: HomeMonth,
        catalog: BookkeepingCategoryCatalog,
        accounts: [Account],
        rowMarks: [HomeRowMark],
        today: Date,
        quickEdit: Binding<HomeQuickEditRequest?>,
        onMonthChange: @escaping (HomeMonth) -> Void,
        makeQuickEdit: @escaping (UUID, BookkeepingEntryFormField?) -> HomeQuickEditRequest?,
        onSaveQuickEdit: @escaping (DiningExpenseEditDraft) throws -> Void,
        onOpenDetail: ((UUID) -> Void)?
    ) {
        self.catalog = catalog
        self.accounts = accounts
        self.rowMarks = rowMarks
        self.today = today
        self.onMonthChange = onMonthChange
        self.makeQuickEdit = makeQuickEdit
        self.onSaveQuickEdit = onSaveQuickEdit
        self.onOpenDetail = onOpenDetail
        _quickEdit = quickEdit
        _month = State(initialValue: initialMonth)
        _reportedMonth = State(initialValue: initialMonth)
    }

    /// 今天的 `YYYYMMDD` 业务日。
    private var todayValue: Int {
        TransactionDay.encode(today, calendar: environmentCalendar)
    }

    /// 今天所在的月份。
    private var currentMonth: HomeMonth {
        HomeMonth.containing(today, calendar: environmentCalendar, locale: locale)
    }

    /// 大字号或高度很矮时月历占掉大半屏，改为和明细一起滚动。
    private var scrollsGrid: Bool {
        dynamicTypeSize.isAccessibilitySize || verticalSizeClass == .compact
    }

    var body: some View {
        NavigationStack {
            HomeMonthQuery(
                month: month,
                catalog: catalog,
                accounts: accounts,
                deletedRows: []
            ) { overview, _, editableTransactionIDs in
                page(overview: overview, editableTransactionIDs: editableTransactionIDs)
            }
            .paperPage()
            // 标题只供辅助功能使用，导航栏中部是年月和左右箭头
            .navigationTitle(text("home.calendar.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        // 改完分类记住了习惯之类的提示挂在根导航上，会被日历盖住，这里也显示一份
        .appToastCenterHost()
        .sheet(isPresented: $isPickingMonth) {
            NavigationStack {
                HomeMonthPickerView(
                    initialMonth: month,
                    onCancel: { isPickingMonth = false },
                    onConfirm: { picked in
                        isPickingMonth = false
                        show(picked)
                    }
                )
            }
        }
        .sheet(item: $quickEdit) { request in
            HomeQuickEditSheet(
                request: request,
                onOpenDetail: onOpenDetail.map { openDetail in { openDetail(request.draft.id) } },
                save: { draft in
                    try onSaveQuickEdit(draft)
                    // 日期改到别处时跟过去，不然这一笔就从眼前消失了
                    pick(draft.transactionDay)
                    // 首页保存时已经切过去了，马上对上，免得接着翻回来时以为没换过
                    reportMonth()
                }
            )
        }
        // 连着翻几个月时首页不用每次都跟着重画，停下来再换；收起日历时首页已经是翻到的那个月
        .task(id: month) {
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
            reportMonth()
        }
        .onDisappear(perform: reportMonth)
    }

    /// 顶部：关闭、翻月和年月、不在本月时回到今天。
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(text("common.close"), systemImage: "xmark") {
                reportMonth()
                dismiss()
            }
            .accessibilityIdentifier("home-calendar-close")
        }

        ToolbarItem(placement: .principal) {
            HStack(spacing: 0) {
                flipButton(by: -1, titleKey: "home.calendar.previous_month", systemImage: "chevron.left")
                    .accessibilityIdentifier("home-calendar-previous")
                HomeMonthSelectorButton(
                    formattedMonth: month.formatted(locale: locale, calendar: environmentCalendar),
                    identifier: "home-calendar-month"
                ) {
                    isPickingMonth = true
                }
                flipButton(by: 1, titleKey: "home.calendar.next_month", systemImage: "chevron.right")
                    .accessibilityIdentifier("home-calendar-next")
            }
            // 导航栏一行放不下更大的字
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }

        if month != currentMonth {
            ToolbarItem(placement: .topBarTrailing) {
                Button(text("home.calendar.today"), systemImage: "calendar") {
                    show(currentMonth)
                }
                .labelStyle(.titleOnly)
                .accessibilityIdentifier("home-calendar-today")
            }
        }
    }

    /// 年月两边的箭头，翻一个月。
    private func flipButton(by count: Int, titleKey: String, systemImage: String) -> some View {
        Button {
            flip(by: count)
        } label: {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text(titleKey))
    }

    /// 月历和选中那天的明细。
    ///
    /// - Parameters:
    ///   - overview: 当前月份的收支投影。
    ///   - editableTransactionIDs: 当前月份里可以修改的流水。
    private func page(
        overview: HomeOverviewMonthPresentation,
        editableTransactionIDs: Set<UUID>
    ) -> some View {
        let presentation = HomeCalendarMonthPresentation(
            overview: overview,
            today: todayValue,
            currencyCode: ledgerCurrencyCode,
            locale: locale,
            calendar: environmentCalendar
        )
        let selectedDay = presentation.selectedDay(picked: pickedDay)

        return VStack(spacing: 0) {
            if !scrollsGrid {
                monthGrid(presentation, selectedDay: selectedDay)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: ReadableContentWidth.maxContentWidth)
            }

            ScrollView {
                VStack(spacing: 0) {
                    if scrollsGrid {
                        monthGrid(presentation, selectedDay: selectedDay)
                            // 月历比明细宽一点，格子里的数字放得下
                            .padding(.horizontal, -8)
                    }
                    dayDetail(
                        HomeCalendarMonthPresentation.dayGroup(
                            for: selectedDay, in: overview, locale: locale, calendar: environmentCalendar
                        ),
                        editableTransactionIDs: editableTransactionIDs
                    )
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            // 换一天从头看起；月历也在里面滚动时不能重建，否则点一下就跳回顶部
            .id(scrollsGrid ? 0 : selectedDay)
            // 挂在重建的那一层外面，换一天时量好的宽度不丢
            .readableContentWidth()
        }
        .appHaptic(.selection, trigger: selectedDay)
    }

    /// 翻月时新的一页从旁边滑进来，旧的一页原地淡出；减少动态效果时只淡入淡出。
    private var flipTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .offset(x: flipStartOffset).combined(with: .opacity),
            removal: .opacity
        )
    }

    /// 可以左右滑动翻月的月历。
    private func monthGrid(_ presentation: HomeCalendarMonthPresentation, selectedDay: Int) -> some View {
        ZStack(alignment: .top) {
            HomeCalendarGrid(presentation: presentation, selectedDay: selectedDay, onSelect: pick)
                .id(presentation.month)
                .transition(flipTransition)
        }
        // 一格只有屏幕的七分之一宽，再大的字也放不下；下面的明细和读屏不受这个限制
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .clipped()
        .contentShape(Rectangle())
        .gesture(
            HorizontalScrubGesture(
                onChanged: { swipe(to: $0.x) },
                onEnded: {
                    swipeStartX = nil
                    hasFlipped = false
                }
            )
        )
    }

    /// 选中那天的日期行和每一笔，样子和首页明细一致。
    @ViewBuilder
    private func dayDetail(_ day: HomeOverviewDayPresentation, editableTransactionIDs: Set<UUID>) -> some View {
        HomeOverviewDayHeader(
            day: day,
            isToday: day.transactionDay == todayValue,
            identifierPrefix: "home-calendar-detail"
        )
        .padding(.horizontal, 2)
        .padding(.top, 14)

        if day.rows.isEmpty {
            Text(text(day.transactionDay > todayValue ? "home.calendar.day.future" : "home.calendar.day.empty"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
                .accessibilityIdentifier("home-calendar-empty")
        } else {
            ForEach(day.rows) { row in
                let mark = rowMarks.last { $0.transactionID == row.id }
                HomeCalendarEntryRow(
                    row: row,
                    mark: mark,
                    isEditable: editableTransactionIDs.contains(row.id),
                    showsRule: row.id != day.rows.last?.id,
                    onEdit: { beginEdit(row.id, focus: $0) },
                    onOpenDetail: onOpenDetail
                )
            }
        }
    }
}

// MARK: - 翻月和点选

extension HomeCalendarView {
    /// 按当前应用语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }

    /// 告诉首页翻到了哪个月；没换过就不通知，免得盖掉首页自己切到的月份。
    private func reportMonth() {
        guard month != reportedMonth else { return }
        reportedMonth = month
        onMonthChange(month)
    }

    /// 往前或往后翻一个月。
    private func flip(by count: Int) {
        guard let target = month.adding(months: count, calendar: environmentCalendar) else { return }
        show(target)
    }

    /// 切到某个月。
    ///
    /// - Parameters:
    ///   - target: 要看的月份。
    ///   - day: 同时选中的一天；为空时落到那个月的默认一天。
    private func show(_ target: HomeMonth, picking day: Int? = nil) {
        guard target != month else {
            pickedDay = day
            return
        }
        flipStartOffset = target < month ? -Self.flipOffset : Self.flipOffset
        withAnimation(reduceMotion ? .easeOut(duration: 0.18) : .snappy(duration: 0.3)) {
            month = target
            pickedDay = day
        }
    }

    /// 选中一天；不在当前月份时翻过去。
    ///
    /// - Parameter transactionDay: `YYYYMMDD` 业务日。
    private func pick(_ transactionDay: Int) {
        show(HomeMonth(value: transactionDay / 100) ?? month, picking: transactionDay)
    }

    /// 手指横着滑过一小段就翻月，往左是下个月、往右是上个月；手指不抬起不会接着翻。
    ///
    /// - Parameter x: 手指现在的横坐标。
    private func swipe(to x: CGFloat) {
        guard let start = swipeStartX else {
            swipeStartX = x
            return
        }
        guard !hasFlipped, abs(x - start) >= Self.flipDistance else { return }
        hasFlipped = true
        flip(by: x < start ? 1 : -1)
    }

    /// 点了一笔可以修改的流水：打开半屏小票；改不了的（例如币种和账本不同）退回详情。
    ///
    /// - Parameters:
    ///   - transactionID: 流水 UUID。
    ///   - focus: 点的是金额或备注时，小票打开后停在那一项。
    private func beginEdit(_ transactionID: UUID, focus: BookkeepingEntryFormField?) {
        if let request = makeQuickEdit(transactionID, focus) {
            quickEdit = request
        } else {
            onOpenDetail?(transactionID)
        }
    }
}

/// 一个月的七列月历：日号下面写当天结余，选中的一天圈一个手绘框，今天下面划一道红线。
private struct HomeCalendarGrid: View {
    /// 一格的高度，跟着字号走。
    @ScaledMetric(relativeTo: .body) private var cellHeight: CGFloat = 54

    /// 当前月份的展示数据。
    let presentation: HomeCalendarMonthPresentation

    /// 选中的 `YYYYMMDD` 业务日。
    let selectedDay: Int

    /// 点了某一天。
    let onSelect: (Int) -> Void

    /// 七列等宽，格子之间不留缝，小字才放得下。
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                ForEach(Array(presentation.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 6)
            .accessibilityHidden(true)

            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(0 ..< presentation.leadingBlankCount, id: \.self) { _ in
                    Color.clear
                        .frame(height: cellHeight)
                        .accessibilityHidden(true)
                }
                ForEach(presentation.days) { cell in
                    dayButton(cell)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-calendar-grid")
    }

    /// 一天的格子。
    private func dayButton(_ cell: HomeCalendarDayCell) -> some View {
        let isSelected = cell.transactionDay == selectedDay
        let hasEntries = cell.balance != nil

        return Button {
            onSelect(cell.transactionDay)
        } label: {
            VStack(spacing: 3) {
                Text(cell.day, format: .number)
                    .font(.system(.body, design: .serif, weight: cell.isToday ? .bold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(hasEntries || cell.isToday ? Color.primary : Color.secondary)
                    .opacity(cell.isFuture && !hasEntries ? 0.6 : 1)
                    .overlay(alignment: .bottom) {
                        if cell.isToday {
                            Capsule()
                                .fill(Color(.ledgerRed))
                                .frame(width: 14, height: 2)
                                .offset(y: 1)
                        }
                    }
                // 没有记账也占着这一行，日号才对得齐
                Text(cell.balanceText ?? " ")
                    .font(.system(.caption2, design: .serif))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                    .amountTone(cell.tone)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: cellHeight)
            .background {
                if isSelected {
                    selectionFrame(seed: UInt64(cell.transactionDay))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cell.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("home-calendar-day-\(cell.transactionDay)")
    }

    /// 选中那天的手绘框。
    private func selectionFrame(seed: UInt64) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.primary.opacity(0.07))
            HandDrawnBox(cornerRadius: 13, seed: seed)
                .stroke(
                    Color.primary.opacity(0.8),
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
                )
        }
        .padding(.horizontal, 1)
        .padding(.vertical, 2)
        .accessibilityHidden(true)
    }
}

/// 日历下面的一笔：样子和首页明细的行一致。能改的点一下弹出半屏小票，只能查看的关掉日历进入详情。
private struct HomeCalendarEntryRow: View {
    @Environment(\.locale) private var locale

    /// 已完成本地化的首页行数据。
    let row: HomeOverviewRowPresentation

    /// 这一行正在播放的变更提示；为空时保持默认样式。
    let mark: HomeRowMark?

    /// 这一笔是否可以修改。
    let isEditable: Bool

    /// 下面要不要画账本横线；当天最后一笔不画。
    let showsRule: Bool

    /// 点了可以修改的一笔；点的是金额或备注时带上它。
    let onEdit: (BookkeepingEntryFormField?) -> Void

    /// 打开这笔流水的详情；为空时只能查看的行点了没有反应。
    let onOpenDetail: ((UUID) -> Void)?

    var body: some View {
        Button {
            if isEditable {
                onEdit(nil)
            } else {
                onOpenDetail?(row.id)
            }
        } label: {
            HomeOverviewRowContent(
                row: row,
                mark: mark?.kind,
                markToken: mark?.token,
                onTapField: isEditable ? { onEdit($0) } : nil
            )
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 2)
        .overlay(alignment: .bottom) {
            if showsRule {
                HandDrawnRule(seed: row.id.handDrawnSeed)
                    .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .frame(height: 3)
                    .padding(.horizontal, 2)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityHint(
            AccountLocalization.formatted(
                isEditable ? "home.transaction.edit.hint" : "bookkeeping.detail.open",
                value: row.title,
                locale: locale
            )
        )
        .accessibilityIdentifier("home-calendar-transaction-\(row.id.uuidString)")
    }
}
