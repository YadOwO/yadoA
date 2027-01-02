import Combine
import SwiftData
import SwiftUI

/// 从记账页右上角进入的本地记账搜索页。
///
/// 页面从上到下是：系统搜索栏、常驻的筛选条、内容区。内容区在没有任何条件时展示最近搜索和
/// 常用分类，有条件时展示与首页同一写法的按日流水；筛选条在输入关键词时也始终点得到。
///
/// 账本可能有几万笔流水，结果不在 `body` 里算：数据保存后或筛选范围变了才重建一次搜索索引，
/// 输入关键词停顿一下才在后台线程比对，算好后整体替换结果；结果行等列表滚到时才格式化。
struct BookkeepingSearchView: View {
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.calendar) private var environmentCalendar
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    /// 最近的一批收支，只用来在没有搜索条件时凑出常用分类。
    @Query private var recentTransactions: [AccountTransaction]
    @Query private var categories: [BookkeepingCategory]

    /// 系统搜索栏当前实时输入的关键词。
    @State private var query = ""

    /// 已生效的关键词：输入停顿 `queryDebounce` 后才跟上实时输入；清空、点选最近搜索或常用分类、按搜索键时立即生效。
    @State private var committedQuery = ""

    /// 系统搜索界面是否处于激活状态。
    @State private var isSearchPresented = false

    /// 已确认并生效的时间条件。
    @State private var timeFilter: BookkeepingSearchTimeFilter = .all

    /// 已选中的收支方向条件。
    @State private var entryFilter: BookkeepingSearchEntryFilter = .all

    /// 是否展示时间筛选 Sheet。
    @State private var isTimeFilterPresented = false

    /// 本地数据每保存一次加一，触发重建索引和结果。
    @State private var dataVersion = 0

    /// 最近一次建好的搜索索引及其适用范围。
    @State private var cachedIndex: SearchIndexCache?

    /// 最近一次算好的结果；没有搜索条件时清空。条件刚变时先保留上一次的结果，算好后整体替换。
    @State private var results: BookkeepingSearchPresentation?

    /// `results` 对应的条件。
    @State private var resultsKeyShown: ResultsKey?

    /// 最近一批收支凑不满常用分类时，从全部收支里补算的结果。
    @State private var extendedSuggestions: ExtendedSuggestions?

    /// 最近搜索词的存储文本，格式由 `BookkeepingSearchHistory` 约定。
    @AppStorage(BookkeepingSearchHistory.storageKey) private var storedHistory = ""

    /// 请求根级搜索导航栈打开指定流水详情。
    let onOpenTransaction: (UUID) -> Void

    /// 初始化搜索页；流水只读最近一批给常用分类用，搜索结果在任务里按条件读取。
    init(onOpenTransaction: @escaping (UUID) -> Void) {
        self.onOpenTransaction = onOpenTransaction
        _recentTransactions = Query(BookkeepingSearchPresentation.suggestionDescriptor())
        _categories = Query()
    }

    var body: some View {
        let isInitial = BookkeepingSearchPresentation.isInitial(
            query: committedQuery,
            timeFilter: timeFilter,
            entryFilter: entryFilter
        )

        // 筛选条放在搜索栏正下方的内容区：正在输入关键词时导航栏按钮会被收起，这里始终点得到。
        VStack(spacing: 0) {
            SearchFilterBar(
                timeFilter: $timeFilter,
                entryFilter: $entryFilter,
                calendar: environmentCalendar,
                locale: locale,
                onEditRange: { isTimeFilterPresented = true }
            )
            if !isInitial, let results {
                searchContent(results)
            } else {
                // 没有条件，或刚有条件、第一次结果还没算好时，先保持原来的页面
                landingContent
            }
        }
        .navigationTitle(text("bookkeeping.search.title"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $query,
            isPresented: $isSearchPresented,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text(text("bookkeeping.search.prompt"))
        )
        .onSubmit(of: .search) {
            committedQuery = query
            remember(query)
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled(true)
        .sheet(isPresented: $isTimeFilterPresented) {
            NavigationStack {
                BookkeepingSearchTimeFilterView(
                    initialFilter: timeFilter,
                    calendar: environmentCalendar,
                    onCancel: {
                        isTimeFilterPresented = false
                    },
                    onConfirm: { newFilter in
                        timeFilter = newFilter
                        isTimeFilterPresented = false
                    }
                )
            }
            // 只有两行日期，半屏足够，背后的搜索结果仍然看得见。
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .paperPage()
        // 输入停顿一下再搜，连续打字时不逐字重算
        .task(id: query) {
            guard let delay = BookkeepingSearchQueryDebounce.delay(for: query, committed: committedQuery) else {
                committedQuery = query
                return
            }
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            committedQuery = query
        }
        .task(id: resultsKey(isInitial: isInitial)) {
            await refreshResults(for: resultsKey(isInitial: isInitial))
        }
        .task(id: suggestionsKey(isInitial: isInitial)) {
            await refreshExtendedSuggestions(for: suggestionsKey(isInitial: isInitial))
        }
        // 任何 context 保存后结果都可能变了（包括在详情里改、删这一笔）
        .onReceive(
            NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: DispatchQueue.main)
        ) { _ in
            dataVersion += 1
        }
    }

    /// 没有任何条件时的最近搜索和常用分类。
    private var landingContent: some View {
        SearchLandingView(
            suggestions: landingSuggestions,
            recentQueries: BookkeepingSearchHistory.decode(storedHistory),
            locale: locale,
            onSearch: { selected in
                // 点选的词直接生效，不等输入停顿
                query = selected
                committedQuery = selected
            },
            onClearRecents: { storedHistory = "" }
        )
    }

    /// 根据投影状态渲染初始、无结果或日期分组结果。
    @ViewBuilder
    private func searchContent(
        _ presentation: BookkeepingSearchPresentation
    ) -> some View {
        switch presentation.state {
        case .initial:
            landingContent
        case .noResults:
            noResultsContent(presentation)
        case .results:
            VStack(spacing: 0) {
                if let summary = presentation.summary {
                    Text(summary.formatted(locale: locale, currencyCode: currencyCode))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 22)
                        .padding(.top, 12)
                        .padding(.bottom, 4)
                        .accessibilityIdentifier("bookkeeping-search-summary")
                }
                resultList(presentation)
            }
        }
    }

    /// 与首页同一写法的按日流水：日期下压一条重线，行与行之间是账本细线。
    private func resultList(_ presentation: BookkeepingSearchPresentation) -> some View {
        List {
            BookkeepingDayGroupSections(
                dayGroups: presentation.dayGroups,
                query: presentation.normalizedQuery,
                identifierPrefix: "bookkeeping-search",
                onOpen: openDetail(transactionID:)
            )
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(22)
        .contentMargins(.top, 8, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        .accessibilityIdentifier("bookkeeping-search-results")
    }

    /// 无结果时展示实际搜索词；清除筛选只放宽时间和收支方向，保留关键词。
    private func noResultsContent(_ presentation: BookkeepingSearchPresentation) -> some View {
        let hasFilters = !timeFilter.isUnbounded || !entryFilter.isUnbounded
        return ContentUnavailableView {
            // 沿用系统空状态的排版，只把图标换成手绘放大镜。
            Label {
                Text(text("bookkeeping.search.empty.title"))
            } icon: {
                HandDrawnMagnifierIllustration()
            }
        } description: {
            if !presentation.normalizedQuery.isEmpty {
                Text(String(
                    format: text("bookkeeping.search.empty.query.format"),
                    locale: locale,
                    presentation.normalizedQuery
                ))
            }
            Text(text(hasFilters ? "bookkeeping.search.empty.filtered.message" : "bookkeeping.search.empty.message"))
        } actions: {
            if hasFilters {
                Button(text("bookkeeping.search.filters.clear")) {
                    timeFilter = .all
                    entryFilter = .all
                }
                .accessibilityIdentifier("bookkeeping-search-empty-range-clear")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bookkeeping-search-no-results")
    }

    /// 把用过的关键词记入最近搜索。
    private func remember(_ query: String) {
        storedHistory = BookkeepingSearchHistory.encode(
            BookkeepingSearchHistory.adding(query, to: BookkeepingSearchHistory.decode(storedHistory))
        )
    }

    /// 记录目标流水并结束系统搜索界面，使详情直接成为当前导航页。
    private func openDetail(transactionID: UUID) {
        // 点开结果说明这个关键词有用，记入最近搜索。
        remember(query)
        onOpenTransaction(transactionID)
        isSearchPresented = false
    }

    // MARK: - 结果计算

    /// 当前条件对应的结果键；条件、数据版本、语言或日历任一变化都要重算。
    private func resultsKey(isInitial: Bool) -> ResultsKey {
        ResultsKey(
            isInitial: isInitial,
            normalizedQuery: committedQuery.trimmingCharacters(in: .whitespacesAndNewlines),
            timeFilter: timeFilter,
            entryFilter: entryFilter,
            dataVersion: dataVersion,
            locale: locale,
            calendar: environmentCalendar
        )
    }

    /// 按结果键重算结果：必要时重建索引，关键词在后台线程比对，算好后整体替换；被更新的条件取消时直接放弃。
    ///
    /// - Parameter key: 这次要算的条件。
    private func refreshResults(for key: ResultsKey) async {
        guard !key.isInitial else {
            results = nil
            resultsKeyShown = nil
            return
        }
        // 从详情返回时条件和数据都没变，不必重算
        guard key != resultsKeyShown || results == nil else { return }
        guard let index = await loadSearchIndex(for: key), !Task.isCancelled else { return }
        let candidates = BookkeepingSearchPresentation.candidateOffsets(
            in: index,
            timeFilter: key.timeFilter,
            entryFilter: key.entryFilter
        )
        let parsedAmount = BookkeepingSearchPresentation.parsedAmount(from: key.normalizedQuery, locale: key.locale)
        let matchedOffsets: [Int]
        if key.normalizedQuery.isEmpty {
            matchedOffsets = candidates
        } else {
            guard let found = await BookkeepingSearchMatcher.matchingOffsetsInBackground(
                keys: index.matchKeys,
                among: candidates,
                normalizedQuery: key.normalizedQuery,
                parsedAmount: parsedAmount,
                locale: key.locale
            ) else { return }
            matchedOffsets = found
        }
        guard !Task.isCancelled else { return }
        results = BookkeepingSearchPresentation(
            index: index,
            matchedOffsets: matchedOffsets,
            normalizedQuery: key.normalizedQuery,
            timeFilter: key.timeFilter,
            entryFilter: key.entryFilter,
            parsedAmount: parsedAmount,
            calendar: key.calendar,
            locale: key.locale
        )
        resultsKeyShown = key
    }

    /// 取能覆盖这次条件的索引；没有时只读这次范围内的收支重建。
    ///
    /// 用临时 context 读取：读出的几万个流水对象算完就随它释放，不留在界面的 context 里，读到的也一定是已保存的最新数据。
    ///
    /// - Parameter key: 这次要算的条件。
    /// - Returns: 搜索索引；所在任务被取消时为 `nil`。
    private func loadSearchIndex(for key: ResultsKey) async -> BookkeepingSearchIndex? {
        if let cachedIndex, cachedIndex.covers(key) {
            return cachedIndex.index
        }
        let context = ModelContext(modelContext.container)
        context.autosaveEnabled = false
        defer { withExtendedLifetime(context) {} }
        do {
            let transactions = try context.fetch(
                BookkeepingSearchPresentation.descriptor(timeFilter: key.timeFilter, entryFilter: key.entryFilter)
            )
            let accounts = try context.fetch(BookkeepingSearchPresentation.accountDescriptor())
            let categories = try context.fetch(FetchDescriptor<BookkeepingCategory>())
            guard let index = await BookkeepingSearchIndex.building(
                transactions: transactions,
                accounts: accounts,
                calendar: key.calendar,
                locale: key.locale,
                catalog: BookkeepingCategoryCatalog(categories: categories)
            ) else { return nil }
            cachedIndex = SearchIndexCache(
                timeFilter: key.timeFilter,
                entryFilter: key.entryFilter,
                dataVersion: key.dataVersion,
                locale: key.locale,
                calendar: key.calendar,
                index: index
            )
            return index
        } catch {
            // 读不出来时与原来查询失败一样按没有流水处理；不缓存，下次保存或换条件时再读
            return BookkeepingSearchIndex(transactions: [], accounts: [])
        }
    }

    /// 没有搜索条件时展示的常用分类；最近一批收支凑不满时换成从全部收支补算的结果。
    private var landingSuggestions: [BookkeepingSearchSuggestion] {
        let key = suggestionsKey(isInitial: true)
        if key.needsAllTransactions, let extendedSuggestions, extendedSuggestions.key == key {
            return extendedSuggestions.suggestions
        }
        return recentSuggestions
    }

    /// 从最近一批收支里凑出的常用分类。
    private var recentSuggestions: [BookkeepingSearchSuggestion] {
        BookkeepingSearchPresentation.categorySuggestions(
            from: recentTransactions,
            locale: locale,
            catalog: BookkeepingCategoryCatalog(categories: categories)
        )
    }

    /// 是否要从全部收支补算常用分类：正在展示初始页、最近一批已读满却仍凑不满几个不同分类时才需要。
    ///
    /// - Parameter isInitial: 当前是否没有任何搜索条件。
    private func suggestionsKey(isInitial: Bool) -> SuggestionsKey {
        SuggestionsKey(
            needsAllTransactions: isInitial
                && recentTransactions.count >= BookkeepingSearchPresentation.suggestionFetchLimit
                && recentSuggestions.count < BookkeepingSearchPresentation.suggestionLimit,
            dataVersion: dataVersion,
            locale: locale
        )
    }

    /// 需要时从全部收支补算常用分类；只在最近一批凑不满时读整本账。
    ///
    /// - Parameter key: 这次补算的条件。
    private func refreshExtendedSuggestions(for key: SuggestionsKey) async {
        guard key.needsAllTransactions, extendedSuggestions?.key != key else { return }
        let context = ModelContext(modelContext.container)
        context.autosaveEnabled = false
        defer { withExtendedLifetime(context) {} }
        // 只用于展示的常用分类：读不出来时继续用最近一批的结果
        guard let transactions = try? context.fetch(
            AccountTransaction.bookkeepingEntriesDescriptor(from: Int.min, through: Int.max, includesKeptApart: true)
        ),
        let categories = try? context.fetch(FetchDescriptor<BookkeepingCategory>())
        else { return }
        let suggestions = BookkeepingSearchPresentation.categorySuggestions(
            from: transactions,
            locale: key.locale,
            catalog: BookkeepingCategoryCatalog(categories: categories)
        )
        guard !Task.isCancelled else { return }
        extendedSuggestions = ExtendedSuggestions(key: key, suggestions: suggestions)
    }

    /// 决定是否重算结果的全部输入。
    private struct ResultsKey: Equatable {
        /// 是否没有任何搜索条件。
        let isInitial: Bool

        /// 已生效、去掉首尾空白的关键词。
        let normalizedQuery: String

        /// 已提交的时间条件。
        let timeFilter: BookkeepingSearchTimeFilter

        /// 已选中的收支方向条件。
        let entryFilter: BookkeepingSearchEntryFilter

        /// 本地数据版本。
        let dataVersion: Int

        /// 当前语言环境。
        let locale: Locale

        /// 当前日历。
        let calendar: Calendar
    }

    /// 建好的搜索索引，以及它读取时用的范围；范围不小于这次条件时可以直接复用。
    private struct SearchIndexCache {
        /// 读取时的时间条件；不限时间的索引能覆盖任何时间条件。
        let timeFilter: BookkeepingSearchTimeFilter

        /// 读取时的收支方向条件；不限方向的索引能覆盖任何方向。
        let entryFilter: BookkeepingSearchEntryFilter

        /// 建索引时的本地数据版本。
        let dataVersion: Int

        /// 建索引时的语言环境，分类名称随它变化。
        let locale: Locale

        /// 建索引时的日历。
        let calendar: Calendar

        /// 建好的索引。
        let index: BookkeepingSearchIndex

        /// 这份索引能否用于指定条件；条件本身仍由 `candidateOffsets` 在索引上筛选。
        func covers(_ key: ResultsKey) -> Bool {
            dataVersion == key.dataVersion
                && locale == key.locale
                && calendar == key.calendar
                && (timeFilter.isUnbounded || timeFilter == key.timeFilter)
                && (entryFilter.isUnbounded || entryFilter == key.entryFilter)
        }
    }

    /// 决定是否从全部收支补算常用分类的输入。
    private struct SuggestionsKey: Equatable {
        /// 是否需要补算。
        let needsAllTransactions: Bool

        /// 本地数据版本。
        let dataVersion: Int

        /// 当前语言环境。
        let locale: Locale
    }

    /// 从全部收支补算出的常用分类。
    private struct ExtendedSuggestions {
        /// 补算时的输入。
        let key: SuggestionsKey

        /// 补算结果。
        let suggestions: [BookkeepingSearchSuggestion]
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 没有任何搜索条件时的内容：最近搜索、常用分类和一段搜索说明。
///
/// 账本还没有可搜的记账、也没有搜索记录时，改为一幅手绘放大镜的空状态。
private struct SearchLandingView: View {
    /// 来自实际记账的分类快捷入口。
    let suggestions: [BookkeepingSearchSuggestion]

    /// 最近用过的关键词，最新的在前。
    let recentQueries: [String]

    /// 当前语言环境。
    let locale: Locale

    /// 用某个关键词直接开始搜索。
    let onSearch: (String) -> Void

    /// 清空最近搜索。
    let onClearRecents: () -> Void

    var body: some View {
        if suggestions.isEmpty, recentQueries.isEmpty {
            ContentUnavailableView {
                Label {
                    Text(text("bookkeeping.search.initial.title"))
                } icon: {
                    HandDrawnMagnifierIllustration()
                }
            } description: {
                Text(text("bookkeeping.search.initial.message"))
            }
            .accessibilityIdentifier("bookkeeping-search-initial")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if !recentQueries.isEmpty {
                        section("bookkeeping.search.recent.title", seed: 41) {
                            Button(text("bookkeeping.search.recent.clear"), action: onClearRecents)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("bookkeeping-search-recent-clear")
                        } content: {
                            ForEach(recentQueries, id: \.self) { recent in
                                Button {
                                    onSearch(recent)
                                } label: {
                                    SearchChipLabel(
                                        title: recent,
                                        systemImage: "clock.arrow.circlepath",
                                        seed: recent.handDrawnSeed
                                    )
                                }
                                .accessibilityIdentifier("bookkeeping-search-recent-\(recent)")
                            }
                        }
                    }

                    if !suggestions.isEmpty {
                        section("bookkeeping.search.suggestions.title", seed: 42) {
                            EmptyView()
                        } content: {
                            ForEach(suggestions) { suggestion in
                                Button {
                                    onSearch(suggestion.title)
                                } label: {
                                    SearchChipLabel(
                                        title: suggestion.title,
                                        systemImage: suggestion.symbolName,
                                        seed: suggestion.title.handDrawnSeed
                                    )
                                }
                                .accessibilityIdentifier("bookkeeping-search-suggestion-\(suggestion.title)")
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(text("bookkeeping.search.initial.message"))
                        Text(amountSearchHint)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("bookkeeping-search-initial")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 22)
                .padding(.vertical, 20)
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    /// 一段快捷入口：衬线标题压一条重线，下面是自动换行的一组标签。
    private func section<Trailing: View, Content: View>(
        _ titleKey: String,
        seed: UInt64,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(text(titleKey))
                    .font(.system(.callout, design: .serif, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                trailing()
            }
            .ledgerHeadingRule(seed: seed)

            LedgerFlowLayout(spacing: 10) {
                content()
            }
        }
    }

    /// 金额示例使用当前区域的数字格式，避免小数分隔符与输入习惯不一致。
    private var amountSearchHint: String {
        String(
            format: text("bookkeeping.search.initial.amount_hint.format"),
            locale: locale,
            Decimal(30).formatted(.number.locale(locale).precision(.fractionLength(0))),
            Decimal(30).formatted(.number.locale(locale).precision(.fractionLength(2))),
            (Decimal(305) / 10).formatted(.number.locale(locale).precision(.fractionLength(2)))
        )
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 搜索栏下方常驻的筛选条：收支方向和时间范围都是点一下选中、再点一下取消的标签。
private struct SearchFilterBar: View {
    /// 已生效的时间条件。
    @Binding var timeFilter: BookkeepingSearchTimeFilter

    /// 已选中的收支方向条件。
    @Binding var entryFilter: BookkeepingSearchEntryFilter

    /// 业务日使用的公历及时区。
    let calendar: Calendar

    /// 标签和日期摘要使用的语言环境。
    let locale: Locale

    /// 打开自定义日期范围的操作。
    let onEditRange: () -> Void

    var body: some View {
        let today = Date()
        // 当前范围正好等于某个常用范围时点亮对应标签，否则算作自定义范围。
        let activePreset = BookkeepingSearchTimePreset.allCases.first { preset in
            guard let range = preset.range(today: today, calendar: calendar) else { return false }
            return range == timeFilter.dateRange
        }
        let hasCustomRange = timeFilter.dateRange != nil && activePreset == nil

        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                entryChip(.expense, titleKey: "bookkeeping.entry.type.expense", seed: 51)
                    .accessibilityIdentifier("bookkeeping-search-type-expense")
                entryChip(.income, titleKey: "bookkeeping.entry.type.income", seed: 52)
                    .accessibilityIdentifier("bookkeeping-search-type-income")

                // 收支方向和时间是两类条件，中间隔一道短竖线。
                Rectangle()
                    .fill(Color.primary.opacity(0.16))
                    .frame(width: 1, height: 18)
                    .padding(.horizontal, 2)
                    .accessibilityHidden(true)

                ForEach(BookkeepingSearchTimePreset.allCases) { preset in
                    Button {
                        if activePreset == preset {
                            timeFilter = .all
                        } else if let range = preset.range(today: today, calendar: calendar) {
                            timeFilter = .custom(range)
                        }
                    } label: {
                        SearchChipLabel(
                            title: text(preset.titleLocalizationKey),
                            isSelected: activePreset == preset,
                            seed: preset.rawValue.handDrawnSeed
                        )
                    }
                    .accessibilityAddTraits(activePreset == preset ? .isSelected : [])
                    .accessibilityIdentifier("bookkeeping-search-preset-\(preset.rawValue)")
                }

                customRangeChip(isSelected: hasCustomRange)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .frame(minHeight: 52)
        }
        .scrollIndicators(.hidden)
        // 筛选条和下面的内容同在一张纸上，用一条账本细线隔开即可。
        .background(alignment: .bottom) {
            HandDrawnRule(seed: 43)
                .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
                .padding(.horizontal, 20)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bookkeeping-search-filter-bar")
    }

    /// 收支方向标签：点一下只看这个方向，再点一下恢复全部。
    private func entryChip(
        _ filter: BookkeepingSearchEntryFilter,
        titleKey: String,
        seed: UInt64
    ) -> some View {
        Button {
            entryFilter = entryFilter == filter ? .all : filter
        } label: {
            SearchChipLabel(title: text(titleKey), isSelected: entryFilter == filter, seed: seed)
        }
        .accessibilityAddTraits(entryFilter == filter ? .isSelected : [])
    }

    /// 自定义日期标签：未选中时点开日期选择；选中后显示这段日期，左边改日期、右边的叉清除。
    private func customRangeChip(isSelected: Bool) -> some View {
        HStack(spacing: 0) {
            Button(action: onEditRange) {
                HStack(spacing: 6) {
                    Image(systemName: "calendar")
                        .font(.footnote.weight(.medium))
                        .accessibilityHidden(true)
                    Text(isSelected ? rangeSummary : text("bookkeeping.search.filter.custom"))
                        .lineLimit(1)
                }
                .padding(.leading, 13)
                .padding(.trailing, isSelected ? 6 : 13)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(text("bookkeeping.search.filter")))
            .accessibilityValue(Text(rangeSummary))
            .accessibilityIdentifier("bookkeeping-search-filter")

            if isSelected {
                Button {
                    timeFilter = .all
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .frame(minWidth: 36, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(text("bookkeeping.search.range.clear")))
                .accessibilityIdentifier("bookkeeping-search-range-clear")
            }
        }
        .font(.system(.subheadline, design: .serif))
        .modifier(SearchChipStyle(isSelected: isSelected, seed: 53))
    }

    /// 当前时间条件的本地化摘要；没有范围时为"不限时间"。
    private var rangeSummary: String {
        guard let range = timeFilter.dateRange else {
            return text("bookkeeping.search.filter.all")
        }
        let start = TransactionDay.date(from: range.startDay, calendar: calendar, locale: locale)
        let end = TransactionDay.date(from: range.endDay, calendar: calendar, locale: locale)
        guard let start, let end else { return "\(range.startDay)-\(range.endDay)" }
        let dateCalendar = TransactionDay.gregorianCalendar(basedOn: calendar, locale: locale)
        return String(
            format: text("bookkeeping.search.range.format"),
            locale: locale,
            BookkeepingDateFormatting.shortDate(start, locale: locale, calendar: dateCalendar),
            BookkeepingDateFormatting.shortDate(end, locale: locale, calendar: dateCalendar)
        )
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 搜索页标签的外形：未选中是一圈铅笔线，选中后涂成墨色实底。
private struct SearchChipStyle: ViewModifier {
    /// 是否为选中状态。
    let isSelected: Bool

    /// 边框的笔迹种子。
    let seed: UInt64

    func body(content: Content) -> some View {
        content
            .foregroundStyle(isSelected ? Color(.onAccent) : Color.primary)
            .background {
                if isSelected {
                    HandDrawnBox(cornerRadius: 14, seed: seed)
                        .fill(Color.accentColor)
                } else {
                    HandDrawnBox(cornerRadius: 14, seed: seed)
                        .stroke(
                            Color.primary.opacity(0.4),
                            style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
                        )
                }
            }
            .contentShape(Rectangle())
    }
}

/// 搜索页的一枚标签：可选的图标加一行文字。
private struct SearchChipLabel: View {
    /// 已本地化的标签文字。
    let title: String

    /// 文字前的 SF Symbol；不需要图标时为空。
    var systemImage: String?

    /// 是否为选中状态。
    var isSelected = false

    /// 边框的笔迹种子。
    let seed: UInt64

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.footnote.weight(.medium))
                    .accessibilityHidden(true)
            }
            Text(title)
                .lineLimit(1)
        }
        .font(.system(.subheadline, design: .serif))
        .padding(.horizontal, 13)
        .frame(minHeight: 36)
        .modifier(SearchChipStyle(isSelected: isSelected, seed: seed))
    }
}

/// 按业务日分组的收支段落，放在 `List` 里用：日期标题下压一条重线，行与行之间是账本细线，和首页同一写法。
///
/// 记账搜索结果和图表的分类明细共用；点一行做什么（推入详情、记下搜索词等）由调用方决定。
struct BookkeepingDayGroupSections: View {
    @Environment(\.locale) private var locale

    /// 按业务日倒序排好的分组。
    let dayGroups: [BookkeepingSearchDayPresentation]

    /// 要用账本红标出的关键词；不是搜索时传空串。
    var query: String = ""

    /// 行和日期标题的辅助功能标识前缀：行是 `<前缀>-result-<流水 UUID>`，日期是 `<前缀>-day-<业务日>`。
    let identifierPrefix: String

    /// 点了某一笔，参数是流水 UUID。
    let onOpen: (UUID) -> Void

    var body: some View {
        ForEach(dayGroups) { day in
            Section {
                // 逐项交给行视图，列表滚到哪一行才格式化那一行，命中几万笔时也不一次格式化全部
                ForEach(day.items) { item in
                    BookkeepingDayGroupRow(
                        item: item,
                        query: query,
                        identifierPrefix: identifierPrefix,
                        onOpen: onOpen
                    )
                    .ledgerRow(
                        seed: item.id.handDrawnSeed,
                        showsRule: item.id != day.items.last?.id
                    )
                }
            } header: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(day.formattedDate)
                        .font(.system(.callout, design: .serif, weight: .medium))
                        .foregroundStyle(Color.primary)
                    Text(day.formattedWeekday)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
                .ledgerHeadingRule(seed: UInt64(truncatingIfNeeded: day.transactionDay))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("\(identifierPrefix)-day-\(day.transactionDay)")
            }
        }
    }
}

/// 按日分组里的一行：在自己的 `body` 里才把结果项格式化成结果行，只有列表实际显示的行才付出格式化的开销。
private struct BookkeepingDayGroupRow: View {
    @Environment(\.locale) private var locale

    /// 尚未格式化的结果项。
    let item: BookkeepingSearchResultItem

    /// 要用账本红标出的关键词。
    let query: String

    /// 辅助功能标识前缀。
    let identifierPrefix: String

    /// 点了这一笔，参数是流水 UUID。
    let onOpen: (UUID) -> Void

    var body: some View {
        let row = item.row
        Button {
            onOpen(row.id)
        } label: {
            BookkeepingSearchRowView(row: row, query: query, locale: locale)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(row.accessibilityLabel))
        .accessibilityHint(
            Text(
                AccountLocalization.formatted(
                    "bookkeeping.detail.open",
                    value: row.lines.title,
                    locale: locale
                )
            )
        )
        .accessibilityIdentifier("\(identifierPrefix)-result-\(row.id.uuidString)")
    }
}

/// 搜索结果行：与首页流水同一写法，另外写出所属账户，并用账本红标出命中的字。
private struct BookkeepingSearchRowView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 结果行的纯展示数据。
    let row: BookkeepingSearchRowPresentation

    /// 已清理的关键词，用于标出命中的字。
    let query: String

    /// 当前语言环境。
    let locale: Locale

    /// 金额和退款小字的对齐：横排时靠右，辅助功能字号竖排时靠左。
    private var amountAlignment: HorizontalAlignment {
        dynamicTypeSize.isAccessibilitySize ? .leading : .trailing
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: row.symbolName)
                .font(.body.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 38, height: 38)
                // 图标垫在随手涂出的色块上，每条流水的色块形状各不相同。
                .background(Color.accentColor.opacity(0.08), in: HandDrawnBlob(seed: row.id.handDrawnSeed))
                .accessibilityHidden(true)

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    Text(highlighted(row.lines.title))
                        .font(.body.weight(.medium))
                    if let subtitle = row.lines.subtitle {
                        Text(highlighted(subtitle))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Text(accountText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: amountAlignment, spacing: 2) {
                    Text(row.formattedAmount)
                        .font(.system(.body, design: .serif).monospacedDigit())
                        .foregroundStyle(row.matchesAmount ? Color(.ledgerRed) : Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if let refundText = row.refundText {
                        EntryRefundCaption(text: refundText)
                    }
                }
                .layoutPriority(1)
            }
        }
        .frame(minHeight: 44)
    }

    /// 正常账户只写名称；已停用或已不存在的账户补上状态。
    private var accountText: String {
        let status = row.accountState == .active ? nil : row.accountState.localizedTitle(locale: locale)
        return [row.accountName, status].compactMap { $0 }.joined(separator: " · ")
    }

    /// 把文字里命中关键词的部分标成账本红。
    private func highlighted(_ value: String) -> AttributedString {
        var attributed = AttributedString(value)
        if let match = BookkeepingSearchPresentation.matchRange(of: query, in: value, locale: locale),
           let range = Range<AttributedString.Index>(match, in: attributed) {
            attributed[range].foregroundColor = Color(.ledgerRed)
        }
        return attributed
    }
}
