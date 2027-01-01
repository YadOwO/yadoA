import SwiftData
import SwiftUI

/// 首页翻开一本小账本时的样子：一共花了多少、钱花在哪、每一笔。
///
/// 不分月份，从第一笔到最后一笔都在这一页；没有走势图，图表页也不跟着换。点一笔弹出和首页一样的半屏小票。
struct SmallLedgerPage: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.modelContext) private var modelContext
    /// 语音记账共享状态；卡片上点选的流水通过它交给首页定位。
    @Environment(VoiceBookkeepingState.self) private var voice
    /// 打开二级页面（详情）的动作；只在两栏容器的左栏里有值，预览里为 nil。
    @Environment(\.tabRouteOpen) private var openRoute

    /// 用户最近一次选择的金额显隐状态，和首页汇总框共用。
    @AppStorage("home.summary.amountsVisible") private var areAmountsVisible = false

    /// 这本里的全部收支。
    @Query private var transactions: [AccountTransaction]

    @Query private var categories: [BookkeepingCategory]

    /// 账户名称，以及判断哪些流水还能修改。
    @Query private var accounts: [Account]

    /// 翻开的那本。
    let ledger: SmallLedger

    /// 点了「单独算 / 算进每月」，打开「怎么算」。
    let onShowCounting: () -> Void

    /// 点一行弹出的半屏小票。
    @State private var quickEdit: HomeQuickEditRequest?

    /// 小票里要看详情：等它收起后再打开。
    @State private var pendingDetailID: UUID?

    /// 要滚到的那一笔：在语音卡片上点了它，或刚从小组件、截图提示点进来。
    @State private var scrollTarget: UUID?

    /// 小组件、截图提示上点了一笔：在这本里时由这一页弹小票。
    @State private var widgetRouter = WidgetLaunchRouter.shared

    /// 是否打开「按日期添加」。
    @State private var isAddingEntries = false

    /// 要不要打开「默认记到这本」。
    @State private var defaultPresenter = SmallLedgerDefaultPresenter()

    /// 悬浮麦克风按钮占用的底部高度，列表末尾据此留白；麦克风在 Tab Bar 附属栏里时为 0。
    @State private var micClearance: CGFloat = 76

    /// 创建这一页。
    ///
    /// - Parameters:
    ///   - ledger: 翻开的那本。
    ///   - onShowCounting: 打开「怎么算」。
    init(ledger: SmallLedger, onShowCounting: @escaping () -> Void) {
        self.ledger = ledger
        self.onShowCounting = onShowCounting
        _transactions = Query(AccountTransaction.smallLedgerEntriesDescriptor(id: ledger.id))
        _accounts = Query(BookkeepingSearchPresentation.accountDescriptor())
        _categories = Query()
    }

    /// 翻开的那本的标识和名字。
    private var openLedger: SmallLedgerShelf.OpenLedger {
        SmallLedgerShelf.OpenLedger(id: ledger.id, name: ledger.name)
    }

    var body: some View {
        let catalog = BookkeepingCategoryCatalog(categories: categories)
        let entries = BookkeepingSearchPresentation(
            transactions: transactions,
            accounts: accounts,
            query: "",
            // 空关键词、没有别的条件时会被当成搜索初始页，给一个包住全部日子的范围
            timeFilter: Self.allDays(of: transactions).map(BookkeepingSearchTimeFilter.custom) ?? .all,
            calendar: calendar,
            locale: locale,
            catalog: catalog
        )
        Group {
            if entries.dayGroups.isEmpty {
                emptyContent
            } else {
                list(entries, catalog: catalog)
            }
        }
        .paperPage()
        .overlay(alignment: .bottom) {
            if !VoiceMicPlacement.usesCornerDock {
                VoiceBookkeepingDock { micClearance = $0 }
            }
        }
        .sheet(item: $quickEdit, onDismiss: openPendingDetail) { request in
            HomeQuickEditSheet(
                request: request,
                onOpenDetail: openRoute == nil ? nil : {
                    pendingDetailID = request.draft.id
                    quickEdit = nil
                },
                save: { draft in
                    try LocalExpenseRepository(container: modelContext.container).update(draft)
                    SmallLedgerMoveNotice.announce(from: request.draft.smallLedgerID, draft: draft, in: modelContext, locale: locale)
                }
            )
        }
        .sheet(isPresented: $isAddingEntries) {
            SmallLedgerAddEntriesView(ledger: openLedger, countsInMonth: ledger.countsInMonth)
        }
        .modifier(SmallLedgerDefaultSheetHost(presenter: defaultPresenter))
        .onAppear {
            // 新记的一笔直接出现在列表里，不另播提示；取走它，免得翻回日常时才跳出来
            _ = HomeRecentEntryHighlight.shared.consume()
            takePendingRequests()
        }
        .onChange(of: HomeRecentEntryHighlight.shared.pending) { _, _ in
            _ = HomeRecentEntryHighlight.shared.consume()
        }
        .onChange(of: voice.pendingLocate) { _, _ in takePendingRequests() }
        .onChange(of: widgetRouter.pendingQuickEdit) { _, _ in takePendingRequests() }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(ledger.name)
                    .font(.system(.headline, design: .serif))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    /// 取走要在这本里定位、要弹小票的一笔；不在这本里的留着，首页会翻到它所在的那本。
    private func takePendingRequests() {
        if let change = voice.pendingLocate, transactions.contains(where: { $0.id == change.transactionID }) {
            voice.pendingLocate = nil
            scrollTarget = change.transactionID
        }
        if let id = widgetRouter.pendingQuickEdit, transactions.contains(where: { $0.id == id }), quickEdit == nil {
            widgetRouter.pendingQuickEdit = nil
            scrollTarget = id
            open(id)
        }
    }

    /// 汇总、分类排行和按日明细。
    private func list(_ entries: BookkeepingSearchPresentation, catalog: BookkeepingCategoryCatalog) -> some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    VStack(spacing: 0) {
                        summaryCard(entries.summary)
                            // 纸条压在框底下
                            .zIndex(1)
                        SmallLedgerMissedSlip(ledger: openLedger, presenter: defaultPresenter)
                            .padding(.top, -2)
                    }
                }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                let ranking = Self.expenseRanking(of: transactions, locale: locale, catalog: catalog)
                if !ranking.isEmpty {
                    Section {
                        CategoryRankingView(
                            title: text("smallLedger.page.categories"), items: ranking, currencyCode: currencyCode
                        )
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2))
                }
                BookkeepingDayGroupSections(
                    dayGroups: entries.dayGroups,
                    identifierPrefix: "small-ledger",
                    onOpen: open
                )
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(22)
            .contentMargins(.top, 8, for: .scrollContent)
            .contentMargins(.bottom, VoiceMicPlacement.usesCornerDock ? 0 : micClearance, for: .scrollContent)
            .readableListWidth()
            .accessibilityIdentifier("small-ledger-list")
            .onChange(of: scrollTarget, initial: true) { _, target in
                guard let target else { return }
                withAnimation { proxy.scrollTo(target, anchor: .center) }
                scrollTarget = nil
            }
        }
    }

    /// 汇总框：一共花了多少、从哪天到哪天、几笔，右上角写现在怎么算，下面两行「按日期添加」「默认记到这本」。
    private func summaryCard(_ summary: BookkeepingSearchSummary?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(text("smallLedger.page.total"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button {
                    areAmountsVisible.toggle()
                } label: {
                    Image(systemName: areAmountsVisible ? "eye" : "eye.slash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(text(areAmountsVisible ? "home.summary.hide" : "home.summary.show"))
                Spacer(minLength: 8)
                Button(action: onShowCounting) {
                    HStack(spacing: 4) {
                        Text(text(ledger.countsInMonth ? "smallLedger.counting.month" : "smallLedger.counting.apart"))
                            .font(.subheadline)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(text("smallLedger.counting.title"))
                .accessibilityIdentifier("small-ledger-counting")
            }
            Text(areAmountsVisible
                ? (summary?.expenseTotal ?? 0).formattedCurrency(locale: locale, currencyCode: currencyCode)
                : text("home.summary.mask"))
                .font(.system(.largeTitle, design: .serif, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .accessibilityIdentifier("small-ledger-total")
            Text(summaryDetail(summary))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
                .padding(.bottom, 12)
            HandDrawnRule(seed: 31)
                .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
            Button { isAddingEntries = true } label: {
                HStack {
                    Text(text("smallLedger.add.title"))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("small-ledger-add")
            HandDrawnRule(seed: 32)
                .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
            SmallLedgerDefaultRow(ledger: openLedger, presenter: defaultPresenter)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .background {
            // 铺纸色，小纸条从底下伸出来时不会透上来
            HandDrawnBox(cornerRadius: 22, seed: 23)
                .fill(Color(.paperBackground))
            HandDrawnBox(cornerRadius: 22, seed: 23)
                .stroke(Color.primary.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .padding(2)
    }

    /// 汇总下面的小字：日期范围、笔数，有收入时再写收入。
    private func summaryDetail(_ summary: BookkeepingSearchSummary?) -> String {
        var parts: [String] = []
        if let days = dayRangeText { parts.append(days) }
        if let summary {
            parts.append(String(format: text("smallLedger.page.count"), locale: locale, summary.count))
            if summary.incomeTotal > 0, areAmountsVisible {
                parts.append(String(
                    format: text("bookkeeping.search.summary.income"),
                    locale: locale,
                    summary.incomeTotal.formattedCurrency(locale: locale, currencyCode: currencyCode)
                ))
            }
        }
        return parts.joined(separator: " · ")
    }

    /// 第一笔到最后一笔的日期；只有一天时写那一天。
    private var dayRangeText: String? {
        let days = transactions.map(\.transactionDay)
        guard let first = days.min().flatMap({ TransactionDay.date(from: $0, calendar: calendar, locale: locale) }),
              let last = days.max().flatMap({ TransactionDay.date(from: $0, calendar: calendar, locale: locale) })
        else { return nil }
        let format = Date.FormatStyle(locale: locale, calendar: calendar).month().day()
        guard first != last else { return first.formatted(format) }
        return (first..<last).formatted(
            Date.IntervalFormatStyle(locale: locale, calendar: calendar).month().day()
        )
    }

    /// 还没有账：画一本空本子，说明怎么把账放进来。
    private var emptyContent: some View {
        ScrollView {
            VStack(spacing: 14) {
                SmallLedgerCover(
                    name: ledger.name,
                    seed: ledger.id.uuidString.handDrawnSeed,
                    size: CGSize(width: 84, height: 108)
                )
                .padding(.bottom, 8)
                Text(text("smallLedger.empty.title"))
                    .font(.system(.title3, design: .serif, weight: .semibold))
                Text(text("smallLedger.empty.message"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                Button(text("smallLedger.add.title")) { isAddingEntries = true }
                    .buttonStyle(InkCapsuleButtonStyle())
                    .padding(.top, 10)
                    .accessibilityIdentifier("small-ledger-add")
                VStack(spacing: 0) {
                    SmallLedgerDefaultRow(ledger: openLedger, presenter: defaultPresenter)
                        .padding(.horizontal, 18)
                        .background {
                            HandDrawnBox(cornerRadius: 18, seed: 33)
                                .fill(Color(.paperBackground))
                            HandDrawnBox(cornerRadius: 18, seed: 33)
                                .stroke(
                                    Color.primary.opacity(0.5),
                                    style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
                                )
                        }
                        .zIndex(1)
                    SmallLedgerMissedSlip(ledger: openLedger, presenter: defaultPresenter)
                }
                .frame(maxWidth: 420)
                .padding(.top, 14)
            }
            .padding(.horizontal, 30)
            .padding(.top, 48)
            .padding(.bottom, micClearance)
            .frame(maxWidth: .infinity)
        }
    }

    /// 点了一笔：能改的弹出小票，两栏展开时在右栏打开同一张；改不了的（所属账户停用、币种不同）看详情。
    private func open(_ transactionID: UUID) {
        guard let transaction = transactions.first(where: { $0.id == transactionID }) else { return }
        let isEditable = HomeOverviewPresentation.editableTransactionIDs(
            transactions: [transaction], accounts: accounts, ledgerCurrencyCode: currencyCode
        ).contains(transactionID)
        guard isEditable, let draft = DiningExpenseEditDraft(
            transaction: transaction,
            ledgerCurrencyCode: currencyCode,
            catalog: BookkeepingCategoryCatalog(categories: categories)
        ) else {
            openRoute?(HomeRoute.transactionDetail(transactionID))
            return
        }
        if let openRoute, openRoute.isExpanded {
            openRoute(HomeRoute.editEntry(draft, focus: nil))
        } else {
            quickEdit = HomeQuickEditRequest(draft: draft, initialFocus: nil)
        }
    }

    /// 小票收起后打开它请求的详情页。
    private func openPendingDetail() {
        guard let pendingDetailID else { return }
        self.pendingDetailID = nil
        openRoute?(HomeRoute.transactionDetail(pendingDetailID))
    }

    /// 支出按分类相加，从多到少。
    static func expenseRanking(
        of transactions: [AccountTransaction],
        locale: Locale,
        catalog: BookkeepingCategoryCatalog
    ) -> [CategoryRankingItem] {
        var totals: [String: (payload: AccountTransactionPayload, amount: Decimal)] = [:]
        for transaction in transactions where transaction.transactionType == .expense {
            guard let payload = try? transaction.validatedPayload(),
                  let amount = payload.bookkeepingAmount?.amount,
                  let categoryID = payload.categoryID
            else { continue }
            totals[categoryID, default: (payload, 0)].amount += amount
        }
        return CategoryRankingItem.ranked(totals.compactMap { categoryID, total in
            CategoryRankingItem(
                categoryID: categoryID, payload: total.payload, amount: total.amount, locale: locale, catalog: catalog
            )
        })
    }

    /// 包住全部流水的日期范围；一笔都没有时给今天。
    private static func allDays(of transactions: [AccountTransaction]) -> BookkeepingSearchDateRange? {
        let days = transactions.map(\.transactionDay)
        let today = TransactionDay.encode(.now, calendar: .current)
        return BookkeepingSearchDateRange(startDay: days.min() ?? today, endDay: days.max() ?? today)
    }

    /// 按应用当前语言解析文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 在编辑页把一笔挪到别的账本后的提示：「已放进日本旅行」「已放回日常」。
///
/// 挪走以后这一行会从眼前的列表里消失，不说一声像是丢了。
@MainActor
enum SmallLedgerMoveNotice {
    /// 换了账本就弹一句；没换时不弹。
    ///
    /// - Parameters:
    ///   - previousID: 改之前在哪本。
    ///   - draft: 保存的草稿。
    ///   - context: 查小账本名字用的 context。
    ///   - locale: 文案使用的语言环境。
    static func announce(from previousID: UUID?, draft: DiningExpenseEditDraft, in context: ModelContext, locale: Locale) {
        guard previousID != draft.smallLedgerID else { return }
        let name = draft.smallLedgerID.flatMap { try? context.smallLedger(id: $0) }?.name
        AppToastCenter.shared.show(.success(
            name.map { AccountLocalization.formatted("smallLedger.toast.moved", value: $0, locale: locale) }
                ?? AccountLocalization.string("smallLedger.toast.returned", locale: locale)
        ))
    }

    /// 新记了一笔、而且用着小账本时，写明记到了哪本；一直在日常里记的人不弹，和以前一样。
    ///
    /// - Parameters:
    ///   - ledgerID: 记到哪本；`nil` 是日常。
    ///   - context: 查小账本名字用的 context。
    ///   - locale: 文案使用的语言环境。
    static func announceNewEntry(in ledgerID: UUID?, context: ModelContext, locale: Locale) {
        let name = ledgerID.flatMap { try? context.smallLedger(id: $0) }?.name
        guard name != nil || SmallLedgerShelf.shared.openLedger != nil else { return }
        AppToastCenter.shared.show(.success(AccountLocalization.formatted(
            "smallLedger.toast.recorded",
            value: name ?? AccountLocalization.string("smallLedger.daily", locale: locale),
            locale: locale
        )))
    }
}
