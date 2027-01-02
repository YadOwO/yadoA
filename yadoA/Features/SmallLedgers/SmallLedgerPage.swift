import SwiftData
import SwiftUI

/// 首页翻开一本小账本时的样子：一共花了多少、每一笔；「钱花在哪」收成一行，设一次就不动的都在右上角「…」的「账本设置」里。
///
/// 不分月份，从第一笔到最后一笔都在这一页；没有走势图，图表页也不跟着换。
/// 每一笔和首页明细是同一套行（`HomeDayGroupSections`）：点金额、备注直接改那一项，左滑删除，长按看详情、再记一笔，变更提示也一样。
struct SmallLedgerPage: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 语音记账共享状态；卡片上点选的流水通过它交给首页定位。
    @Environment(VoiceBookkeepingState.self) private var voice
    /// 打开二级页面（详情）的动作；只在两栏容器的左栏里有值，预览里为 nil。
    @Environment(\.tabRouteOpen) private var openRoute
    /// 两栏展开时右栏正显示的页面；收成一栏时为 nil。
    @Environment(\.tabRouteSelection) private var selectedRoute

    /// 用户最近一次选择的金额显隐状态，和首页汇总框共用。
    @AppStorage("home.summary.amountsVisible") private var areAmountsVisible = false

    /// 这本里的全部收支。
    @Query private var transactions: [AccountTransaction]

    @Query private var categories: [BookkeepingCategory]

    /// 账户名称，以及判断哪些流水还能修改。
    @Query private var accounts: [Account]

    /// 翻开的那本。
    let ledger: SmallLedger

    /// 现在弹着哪一层；右上角的「…」在首页的导航栏里，由首页传进来。
    let presenter: SmallLedgerPagePresenter

    /// 长按选择「再记一笔」后，带着预填好的草稿进入新增页面；不在两栏容器里时才用它。
    let onRepeatEntry: (DiningExpenseDraft) -> Void

    /// 在「账本设置」里确认了删除。
    let onDelete: () -> Void

    /// 点一行弹出的半屏小票。
    @State private var quickEdit: HomeQuickEditRequest?

    /// 小票里要看详情：等它收起后再打开。
    @State private var pendingDetailID: UUID?

    /// 等待确认的删除。
    @State private var deletion = HomeEntryDeletion()

    /// 正在播放的变更提示和删除残影。
    @State private var markPlayer = HomeRowMarkPlayer()

    /// 要滚到的那几笔：刚记下或改了日期、在语音卡片上点了它，或刚从小组件、截图提示点进来；到期后清除。
    @State private var scrollRequest: HomeScrollRequest?

    /// 这一页是否在屏幕上；被记账页盖住时先不取提示，回来再播。
    @State private var isVisible = false

    /// 小组件、截图提示上点了一笔：在这本里时由这一页弹小票。
    @State private var widgetRouter = WidgetLaunchRouter.shared

    /// 是否打开「按日期添加」。
    @State private var isAddingEntries = false

    /// 悬浮麦克风按钮占用的底部高度，列表末尾据此留白；麦克风在 Tab Bar 附属栏里时为 0。
    @State private var micClearance: CGFloat = 76

    /// 创建这一页。
    ///
    /// - Parameters:
    ///   - ledger: 翻开的那本。
    ///   - presenter: 现在弹着哪一层。
    ///   - onRepeatEntry: 选择「再记一笔」后的导航动作。
    ///   - onDelete: 在「账本设置」里确认了删除。
    init(
        ledger: SmallLedger,
        presenter: SmallLedgerPagePresenter,
        onRepeatEntry: @escaping (DiningExpenseDraft) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.ledger = ledger
        self.presenter = presenter
        self.onRepeatEntry = onRepeatEntry
        self.onDelete = onDelete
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
        let entries = HomeOverviewPresentation(
            transactions: transactions, calendar: calendar, locale: locale, catalog: catalog
        ).allDays(retaining: markPlayer.deletedRows)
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
                save: { present([try operations.save($0)], animated: true) }
            )
        }
        .homeEntryDeletionAlerts($deletion, operations: operations) { entry in
            markPlayer.play(entry, reduceMotion: reduceMotion)
        }
        .sheet(isPresented: $isAddingEntries) {
            SmallLedgerAddEntriesView(ledger: openLedger, countsInMonth: ledger.countsInMonth)
        }
        .modifier(SmallLedgerPageSheets(presenter: presenter, ledger: openLedger, onDelete: onDelete))
        .onAppear {
            isVisible = true
            HomeRecentEntryHighlight.shared.homeDidAppear()
            // 刚翻过来、或从别的页面返回，带动画滚动会和转场叠加
            showRecentChanges(animated: false)
            takePendingRequests(animated: false)
        }
        .onDisappear {
            isVisible = false
            HomeRecentEntryHighlight.shared.homeDidDisappear()
        }
        .onChange(of: HomeRecentEntryHighlight.shared.pending) { _, _ in showRecentChanges(animated: true) }
        .onChange(of: voice.pendingLocate) { _, _ in takePendingRequests(animated: true) }
        .onChange(of: widgetRouter.pendingQuickEdit) { _, _ in takePendingRequests(animated: true) }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(ledger.name)
                    .font(.system(.headline, design: .serif))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    /// 改、删、再记一笔时要做的事，和首页共用。
    private var operations: HomeEntryOperations {
        HomeEntryOperations(
            modelContext: modelContext,
            accounts: accounts,
            catalog: BookkeepingCategoryCatalog(categories: categories),
            ledgerCurrencyCode: currencyCode,
            locale: locale,
            calendar: calendar
        )
    }

    /// 取走刚新增、修改、删除的流水并播放提示；不在这本里的一并取走、不播，免得翻回日常时才跳出来。
    private func showRecentChanges(animated: Bool) {
        guard isVisible else { return }
        present(HomeRecentEntryHighlight.shared.consume(), animated: animated)
    }

    /// 取走要在这本里定位、要弹小票的一笔；不在这本里的留着，首页会翻到它所在的那本。
    private func takePendingRequests(animated: Bool) {
        guard isVisible else { return }
        if let change = voice.pendingLocate, let transaction = entry(change.transactionID) {
            voice.pendingLocate = nil
            present([HomeRecentEntryHighlight.Entry(
                id: transaction.id,
                transactionDay: transaction.transactionDay,
                // 修改不再对比旧值：之后的轮次可能又改过，只补笔迹提示「就是这笔」
                change: change.kind == .updated ? .updated(previous: nil) : .added,
                savedAt: .now
            )], animated: animated)
        }
        if let id = widgetRouter.pendingQuickEdit, let transaction = entry(id), quickEdit == nil {
            widgetRouter.pendingQuickEdit = nil
            present([HomeRecentEntryHighlight.Entry(
                id: id, transactionDay: transaction.transactionDay, change: .updated(previous: nil), savedAt: .now
            )], animated: animated)
            beginQuickEdit(id, focus: nil)
        }
    }

    /// 读出这本里的一笔；不在这本里时为 `nil`。查询可能还没刷新到刚记下的一笔，单独读。
    private func entry(_ id: UUID) -> AccountTransaction? {
        operations.transaction(id: id).flatMap { $0.smallLedgerID == ledger.id ? $0 : nil }
    }

    /// 播放一批变更的提示，只播这本里的；要滚过去的，滚到其中排得最靠上的一笔。
    ///
    /// - Parameters:
    ///   - changes: 流水变更。
    ///   - animated: 是否带动画滚动。
    private func present(_ changes: [HomeRecentEntryHighlight.Entry], animated: Bool) {
        let changes = changes.filter { change in
            if case let .deleted(row) = change.change { return row.row.smallLedgerID == ledger.id }
            return entry(change.id) != nil
        }
        for change in changes {
            markPlayer.play(change, reduceMotion: reduceMotion)
        }
        let targets = Set(changes.filter(\.scrollsIntoView).map(\.id))
        guard !targets.isEmpty else { return }
        let request = HomeScrollRequest(transactionIDs: targets, isAnimated: animated && !reduceMotion)
        scrollRequest = request
        Task {
            try? await Task.sleep(for: HomeRowMarkPlayer.highlightLifetime)
            if scrollRequest == request { scrollRequest = nil }
        }
    }

    /// 每一行的点按、左滑和长按，和首页明细一样。
    private var rowActions: HomeRowActions {
        HomeRowActions(
            editableTransactionIDs: HomeOverviewPresentation.editableTransactionIDs(
                transactions: transactions, accounts: accounts, ledgerCurrencyCode: currencyCode
            ),
            onEdit: beginQuickEdit,
            onOpenDetail: openRoute.map { open in
                { (transactionID: UUID) in open(HomeRoute.transactionDetail(transactionID)) }
            },
            onRepeat: repeatEntry,
            onDelete: { deletion.ask(about: $0) }
        )
    }

    /// 点了一笔：弹出半屏小票，两栏展开时在右栏打开同一张；改不了的（账户停用、币种不同）看详情。
    private func beginQuickEdit(_ transactionID: UUID, focus: BookkeepingEntryFormField?) {
        if let request = operations.openQuickEdit(
            transactionID: transactionID, focus: focus, openRoute: openRoute, selectedRoute: selectedRoute
        ) {
            quickEdit = request
        }
    }

    /// 以一笔流水为模板再记一笔，还记在这本里。
    private func repeatEntry(_ transactionID: UUID) {
        guard let draft = operations.repeatDraft(of: transactionID) else { return }
        // 在两栏容器里经过容器打开：右栏还有没保存的内容时先问一句
        if let openRoute {
            openRoute(HomeRoute.repeatEntry(draft))
        } else {
            onRepeatEntry(draft)
        }
    }

    /// 汇总和按日明细。
    private func list(_ entries: HomeOverviewAllDaysPresentation, catalog: BookkeepingCategoryCatalog) -> some View {
        let ranking = SmallLedgerRanking(transactions: transactions, locale: locale, calendar: calendar, catalog: catalog)
        return ScrollViewReader { proxy in
            List {
                Section {
                    VStack(spacing: 0) {
                        summaryCard(entries, ranking: ranking)
                            // 纸条压在框底下
                            .zIndex(1)
                        SmallLedgerMissedSlip(ledger: openLedger, presenter: presenter)
                            .padding(.top, -2)
                    }
                }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                HomeDayGroupSections(dayGroups: entries.dayGroups, rowMarks: markPlayer.marks, rowActions: rowActions)
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(HomeDayGroupSections.sectionSpacing)
            .contentMargins(.top, 8, for: .scrollContent)
            .contentMargins(.bottom, VoiceMicPlacement.usesCornerDock ? 0 : micClearance, for: .scrollContent)
            .readableListWidth()
            .accessibilityIdentifier("small-ledger-list")
            // 刚记下的一笔可能晚于提示才出现在查询里，跟着行是否出现来滚
            .onChange(of: scrollRequest.flatMap { HomeScrollTarget($0, in: entries.dayGroups) }, initial: true) { previous, target in
                guard let target, target.needsScroll(after: previous, in: entries.dayGroups) else { return }
                // 等列表完成本轮布局后再滚动
                Task { @MainActor in
                    withAnimation(target.request.isAnimated ? .easeInOut(duration: 0.35) : nil) {
                        proxy.scrollTo(target.transactionID, anchor: .center)
                    }
                }
            }
        }
    }

    /// 汇总框：一共花了多少、从哪天到哪天、几笔，「默认记到这本」开着时多一小行，最下面一行写花得最多的那一类。
    private func summaryCard(_ entries: HomeOverviewAllDaysPresentation, ranking: SmallLedgerRanking) -> some View {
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
            }
            Text(areAmountsVisible
                ? entries.expenseTotal.formattedCurrency(locale: locale, currencyCode: currencyCode)
                : text("home.summary.mask"))
                .font(.system(.largeTitle, design: .serif, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .accessibilityIdentifier("small-ledger-total")
            Text(summaryDetail(entries, days: ranking.days))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            SmallLedgerDefaultNote(ledger: openLedger) { presenter.sheet = .defaultPeriod(turnsOn: false) }
            if let headline = ranking.headline(locale: locale) {
                rankingRow(headline)
                    .padding(.top, 12)
            } else {
                Spacer().frame(height: 14)
            }
        }
        // 没有支出时不写「钱花在哪」那一行，框仍然撑满
        .frame(maxWidth: .infinity, alignment: .leading)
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

    /// 「钱花在哪」收成的一行：只写花得最多的那一类，点开看完整排行。
    private func rankingRow(_ headline: String) -> some View {
        VStack(spacing: 0) {
            HandDrawnRule(seed: 31)
                .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
                .accessibilityHidden(true)
            Button { presenter.sheet = .ranking } label: {
                HStack(spacing: 8) {
                    Text(text("smallLedger.page.categories"))
                    Spacer(minLength: 8)
                    Text(headline)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    LedgerChevron()
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("small-ledger-ranking")
        }
    }

    /// 汇总下面的小字：日期范围、笔数，有收入时再写收入。
    private func summaryDetail(_ entries: HomeOverviewAllDaysPresentation, days: String?) -> String {
        var parts: [String] = []
        if let days { parts.append(days) }
        parts.append(String(format: text("smallLedger.page.count"), locale: locale, entries.count))
        if entries.incomeTotal > 0, areAmountsVisible {
            parts.append(String(
                format: text("bookkeeping.search.summary.income"),
                locale: locale,
                entries.incomeTotal.formattedCurrency(locale: locale, currencyCode: currencyCode)
            ))
        }
        return parts.joined(separator: " · ")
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
                    .multilineTextAlignment(.center)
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
                    SmallLedgerDefaultRow(ledger: openLedger) { presenter.sheet = .defaultPeriod(turnsOn: false) }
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
                    SmallLedgerMissedSlip(ledger: openLedger, presenter: presenter)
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

    /// 小票收起后打开它请求的详情页。
    private func openPendingDetail() {
        guard let pendingDetailID else { return }
        self.pendingDetailID = nil
        openRoute?(HomeRoute.transactionDetail(pendingDetailID))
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
