import SwiftData
import SwiftUI

/// 周期记账列表里一条规则的状态。
enum RecurringRuleStatus: Equatable {
    /// 正常，到期自动记入。
    case active

    /// 账户或分类不可用，暂时不会记入。
    case unavailable

    /// 用户暂停了。
    case paused

    /// 已过结束日期。
    case finished
}

/// 周期记账列表里一行的展示数据。
struct RecurringRuleRowPresentation: Identifiable, Equatable {
    /// 规则 UUID。
    let id: UUID

    /// 主行文字：备注，没写备注时为分类名称。
    let title: String

    /// 分类图标。
    let symbolName: String

    /// 带方向的本地化金额，支出为负。
    let formattedAmount: String

    /// 副行文字：频率、下一期和账户，或不会记入的原因。
    let subtitle: String

    /// 规则状态。
    let status: RecurringRuleStatus

    /// 管理这条规则的订阅；为空表示是用户自己建的规则。
    var subscriptionID: UUID?
}

/// 把周期记账规则转换为列表展示数据。
enum RecurringRuleListPresentation {
    /// 生成列表行：正常的按下一期从近到远排在前面，其次是暂停的，已结束的放最后。
    ///
    /// - Parameters:
    ///   - rules: 全部规则。
    ///   - accounts: 当前账户快照。
    ///   - ledgerCurrencyCode: 当前账本币种；账户币种和它不同的规则不可用，金额也按它展示。
    ///   - catalog: 分类目录。
    ///   - subscriptionOwners: 订阅自动记账建的规则，规则 UUID 对应订阅 UUID；这些行的副行以「来自订阅」开头。
    ///   - locale: 语言环境。
    ///   - calendar: 日历。
    /// - Returns: 排好序的列表行；方向未知的损坏规则跳过。
    static func rows(
        rules: [RecurringRule],
        accounts: [Account],
        ledgerCurrencyCode: String,
        catalog: BookkeepingCategoryCatalog,
        subscriptionOwners: [UUID: UUID] = [:],
        locale: Locale,
        calendar: Calendar
    ) -> [RecurringRuleRowPresentation] {
        sorted(rules, accounts: accounts, ledgerCurrencyCode: ledgerCurrencyCode, catalog: catalog)
            .compactMap { rule in
                row(
                    for: rule,
                    accounts: accounts,
                    ledgerCurrencyCode: ledgerCurrencyCode,
                    catalog: catalog,
                    subscriptionID: subscriptionOwners[rule.id],
                    locale: locale,
                    calendar: calendar
                )
            }
    }

    /// 按列表顺序排列规则：正常和不可用的按下一期从近到远，其次是暂停的，已结束的放最后；语音查询也按这个顺序返回。
    ///
    /// - Parameters:
    ///   - rules: 要排序的规则。
    ///   - accounts: 当前账户快照。
    ///   - ledgerCurrencyCode: 当前账本币种。
    ///   - catalog: 分类目录。
    /// - Returns: 排好序的规则。
    static func sorted(
        _ rules: [RecurringRule],
        accounts: [Account],
        ledgerCurrencyCode: String,
        catalog: BookkeepingCategoryCatalog
    ) -> [RecurringRule] {
        rules.sorted { lhs, rhs in
            let lhsRank = rank(status(of: lhs, accounts: accounts, ledgerCurrencyCode: ledgerCurrencyCode, catalog: catalog))
            let rhsRank = rank(status(of: rhs, accounts: accounts, ledgerCurrencyCode: ledgerCurrencyCode, catalog: catalog))
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            if lhs.nextDueDay != rhs.nextDueDay { return lhs.nextDueDay < rhs.nextDueDay }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    /// 判断规则当前的状态；暂停和结束优先于不可用，因为这时本来就不会记入。
    static func status(
        of rule: RecurringRule,
        accounts: [Account],
        ledgerCurrencyCode: String,
        catalog: BookkeepingCategoryCatalog
    ) -> RecurringRuleStatus {
        if rule.isFinished { return .finished }
        if rule.pausedAt != nil { return .paused }
        let hasAccount = accounts.contains {
            $0.id == rule.accountID && $0.acceptsBookkeepingEntries(ledgerCurrencyCode: ledgerCurrencyCode)
        }
        let hasCategory = rule.entryType.map { direction in
            catalog.items(for: direction).contains { $0.key == rule.categoryKey }
        } ?? false
        return hasAccount && hasCategory && rule.frequency != nil ? .active : .unavailable
    }

    /// 状态的排序名次。
    private static func rank(_ status: RecurringRuleStatus) -> Int {
        switch status {
        case .active, .unavailable: 0
        case .paused: 1
        case .finished: 2
        }
    }

    /// 生成一行。
    private static func row(
        for rule: RecurringRule,
        accounts: [Account],
        ledgerCurrencyCode: String,
        catalog: BookkeepingCategoryCatalog,
        subscriptionID: UUID?,
        locale: Locale,
        calendar: Calendar
    ) -> RecurringRuleRowPresentation? {
        guard let entryType = rule.entryType else { return nil }
        let item = catalog.resolvedItem(direction: entryType, key: rule.categoryKey)
        let ruleStatus = status(of: rule, accounts: accounts, ledgerCurrencyCode: ledgerCurrencyCode, catalog: catalog)
        // 外币规则显示每期的原币金额（例如 -$20.00），记进账本时再按当时的汇率折算
        let foreign = rule.foreignAmount.flatMap { $0.currencyCode == ledgerCurrencyCode ? nil : $0 }
        let amount = foreign?.amount ?? rule.amount
        let signedAmount = entryType == .expense ? -amount : amount
        return RecurringRuleRowPresentation(
            id: rule.id,
            title: rule.note ?? item.title(locale: locale),
            symbolName: item.symbolName,
            formattedAmount: signedAmount.formattedCurrency(
                locale: locale,
                currencyCode: foreign?.currencyCode ?? ledgerCurrencyCode
            ),
            subtitle: subtitle(
                for: rule,
                status: ruleStatus,
                accountName: Account.displayNames(for: accounts, locale: locale)[rule.accountID],
                isFromSubscription: subscriptionID != nil,
                locale: locale,
                calendar: calendar
            ),
            status: ruleStatus,
            subscriptionID: subscriptionID
        )
    }

    /// 副行文字。
    private static func subtitle(
        for rule: RecurringRule,
        status: RecurringRuleStatus,
        accountName: String?,
        isFromSubscription: Bool,
        locale: Locale,
        calendar: Calendar
    ) -> String {
        func text(_ key: String) -> String {
            AccountLocalization.string(key, locale: locale)
        }
        let frequency = rule.frequency.map { text($0.titleKey) }
        var parts: [String]
        switch status {
        case .finished:
            parts = [text("recurring.status.finished")]
        case .paused:
            parts = [text("recurring.status.paused"), frequency].compactMap { $0 }
        case .unavailable:
            parts = [text("recurring.status.unavailable")]
        case .active:
            parts = [frequency].compactMap { $0 }
            if let date = TransactionDay.date(from: rule.nextDueDay, calendar: calendar, locale: locale) {
                parts.append(AccountLocalization.formatted(
                    "recurring.row.next",
                    value: BookkeepingDateFormatting.shortDate(date, locale: locale, calendar: calendar),
                    locale: locale
                ))
            }
            if let accountName { parts.append(accountName) }
        }
        if isFromSubscription {
            parts.insert(text("recurring.row.from_subscription"), at: 0)
        }
        return parts.joined(separator: " · ")
    }
}

/// “我的 › 周期记账”：查看、新建、修改、暂停和删除周期记账规则。
///
/// 今天自动记的、上次看过之后自动记的排在最上面一组。上次之后才记的那几行，进来时依次写红勾、标红，再褪回墨色，
/// 和首页新记一笔一样，指出刚才是哪几条规则记了账；「我的」页图标上的红勾随后收起（见 `RecurringEntryNews`）。
struct RecurringRuleListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.calendar) private var calendar
    @Query private var rules: [RecurringRule]
    @Query private var accounts: [Account]
    @Query private var categories: [BookkeepingCategory]
    @Query private var subscriptions: [UserSubscription]
    /// 最近一周自动记的账。
    @Query private var automaticEntries: [AccountTransaction]

    /// 上次看这一页的时刻。
    @AppStorage(RecurringEntryNews.recurringSeenKey) private var seenAt = 0.0

    /// 进来时还没看过的几笔；留到离开这一页，看着的时候那一组不会忽然散掉。
    @State private var unseenEntryIDs: Set<UUID> = []

    /// 正要写红勾的规则，按写的先后排。
    @State private var markedRuleIDs: [UUID] = []

    /// 正在打开的新建或编辑页。
    @State private var editSeed: RecurringRuleEditSeed?

    /// 会员：免费版最多 3 条周期记账（订阅带出来的、已结束的不算），到上限时点「新增」先打开会员功能演示。没注入时不限。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 是否打开周期记账不限条数的会员功能演示（免费版建满后点「+」时）。
    @State private var isPresentingFeaturePreview = false

    /// 点「来自订阅」的规则打开订阅详情：外层（「我的」、AI 对话）给的动作，往它们的导航路径里加一页。
    @Environment(\.subscriptionDetailOpen) private var openSubscriptionDetail

    /// 外层没给打开动作时（例如卡片上的周期记账弹层）在当前导航栈里推入的订阅详情。
    @State private var pushedSubscriptionID: UUID?

    /// 等待确认删除的规则。
    @State private var deletionCandidate: RecurringRuleRowPresentation?

    /// 是否显示删除确认。
    @State private var isDeleteConfirmationPresented = false

    /// 最近一次操作是否失败。
    @State private var isOperationFailed = false

    init() {
        _automaticEntries = Query(RecurringEntryNews.descriptor(now: .now, calendar: .current))
    }

    /// 存储中的分类设置与预置默认值合并后的目录。
    private var catalog: BookkeepingCategoryCatalog {
        BookkeepingCategoryCatalog(categories: categories)
    }

    var body: some View {
        let rows = RecurringRuleListPresentation.rows(
            rules: rules,
            accounts: accounts,
            ledgerCurrencyCode: currencyCode,
            catalog: catalog,
            subscriptionOwners: subscriptionOwners,
            locale: locale,
            calendar: calendar
        )
        Group {
            if rows.isEmpty {
                emptyState
            } else {
                list(rows)
            }
        }
        .onAppear(perform: noteUnseenEntries)
        // 全部写完褪色以后才算看过。宽屏两栏时「我的」一直在左边，图标上的红勾这时才淡掉；
        // 顺便清空：行滑出屏幕再滑回来时会重新出现，不能再写一遍
        .task(id: markedRuleIDs) {
            guard !markedRuleIDs.isEmpty else { return }
            let duration = RecurringRuleRow.Mark.totalDuration(count: markedRuleIDs.count)
            guard (try? await Task.sleep(for: .seconds(duration))) != nil else { return }
            markedRuleIDs = []
            seenAt = Date.now.timeIntervalSince1970
        }
        // 离开时也算看过，回到「我的」正好看见图标上的红勾淡掉；
        // 在这一页新建的规则当天就记了一笔、看着的时候又补记了，也都算
        .onDisappear { seenAt = Date.now.timeIntervalSince1970 }
        .paperPage()
        .navigationTitle(text("recurring.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if isAtFreeLimit {
                        isPresentingFeaturePreview = true
                    } else {
                        editSeed = RecurringRuleEditSeed.new()
                    }
                } label: {
                    Label(text("recurring.add"), systemImage: "plus")
                }
                .accessibilityIdentifier("recurring-add")
            }
        }
        .membershipFeaturePreview(.recurringRules, isPresented: $isPresentingFeaturePreview)
        .sheet(item: $editSeed) { seed in
            NavigationStack {
                RecurringRuleEditView(seed: seed, container: modelContext.container, calendar: calendar)
            }
        }
        .subscriptionDetailFallbackDestination($pushedSubscriptionID)
        .alert(
            text("recurring.delete.title"),
            isPresented: $isDeleteConfirmationPresented,
            presenting: deletionCandidate
        ) { row in
            Button(text("recurring.action.delete"), role: .destructive) {
                perform { try $0.delete(id: row.id) }
            }
            Button(text("common.cancel"), role: .cancel) {}
        } message: { row in
            Text(text(row.subscriptionID == nil ? "recurring.delete.message" : "recurring.delete.message.subscription"))
        }
        .alert(text("recurring.operation_failed"), isPresented: $isOperationFailed) {
            Button(text("common.close"), role: .cancel) {}
        }
    }

    /// 免费版是否已经建满：不是会员、并且算进上限的周期记账已有 3 条。已有的照常自动记账，只是不能再新增。
    private var isAtFreeLimit: Bool {
        guard let membership else { return false }
        return !MembershipLimits.canAddRecurringRule(
            existingCount: MembershipLimits.countedRecurringRules(rules, subscriptions: subscriptions),
            isMember: membership.isMember
        )
    }

    /// 进来时记下哪几笔还没看过，让它们写红勾；从下一页返回时已经算看过，没有新的，不会重放。
    private func noteUnseenEntries() {
        let now = Date.now
        let entries = RecurringEntryNews.entries(from: automaticEntries)
        let unseen = Set(
            RecurringEntryNews.unseen(entries, seenAt: seenAt, now: now, calendar: calendar).map(\.id)
        )
        unseenEntryIDs.formUnion(unseen)
        // 没有新的就清空：从下一页返回时各行会重新出现，不能再写一遍
        markedRuleIDs = RecurringNewsGroup(
            entries: entries.filter { unseen.contains($0.id) },
            unseenIDs: unseen,
            ruleIDs: Set(rules.map(\.id)),
            now: now,
            calendar: calendar
        ).ruleIDs
    }

    /// 规则列表：刚自动记过的单独排在最上面，其余照旧。
    private func list(_ rows: [RecurringRuleRowPresentation]) -> some View {
        let news = RecurringNewsGroup(
            entries: RecurringEntryNews.entries(from: automaticEntries),
            unseenIDs: unseenEntryIDs,
            ruleIDs: Set(rows.map(\.id)),
            now: .now,
            calendar: calendar
        )
        let newsRows = news.ruleIDs.compactMap { id in rows.first { $0.id == id } }
        let otherRows = rows.filter { news.counts[$0.id] == nil }
        return List {
            if isAtFreeLimit {
                Section {
                    MembershipLimitCard(kind: .recurringRules)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2))
                }
            }
            if !newsRows.isEmpty {
                Section {
                    ForEach(Array(newsRows.enumerated()), id: \.element.id) { index, row in
                        rowView(row, recordedCount: news.counts[row.id] ?? 1)
                            .ledgerRow(seed: 440 + UInt64(index), showsRule: index != newsRows.count - 1)
                    }
                } header: {
                    groupHeader(AccountLocalization.formatted(
                        news.isAllToday ? "recurring.news.today" : "recurring.news.recent",
                        value: news.total.formatted(.number.locale(locale)),
                        locale: locale
                    ))
                    .accessibilityIdentifier("recurring-news-header")
                }
            }
            Section {
                ForEach(Array(otherRows.enumerated()), id: \.element.id) { index, row in
                    rowView(row)
                        .ledgerRow(seed: 400 + UInt64(index), showsRule: index != otherRows.count - 1)
                }
            } header: {
                if !newsRows.isEmpty, !otherRows.isEmpty {
                    groupHeader(text("recurring.news.rest"))
                }
            } footer: {
                Text(text("recurring.list.footer"))
            }
        }
        .contentMargins(.top, 4, for: .scrollContent)
        // 宽屏（iPad、iPhone Duo 两栏的右栏）收窄成阅读宽度居中，不铺满整栏
        .readableListWidth()
    }

    /// 一组的小标题，和其他纸面页面的分组标题一样用衬线小字。
    private func groupHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(.subheadline, design: .serif, weight: .medium))
            .foregroundStyle(.secondary)
            .textCase(nil)
    }

    /// 订阅自动记账建的规则：规则 UUID 对应订阅 UUID。
    private var subscriptionOwners: [UUID: UUID] {
        Dictionary(
            subscriptions.compactMap { subscription in subscription.recurringRuleID.map { ($0, subscription.id) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// 一条规则：点开编辑，左滑暂停或删除，长按有同样的操作；订阅建的规则点开的是那条订阅的详情。
    ///
    /// - Parameters:
    ///   - row: 展示数据。
    ///   - recordedCount: 刚自动记了几笔；不止一笔时写在副行最前面。
    private func rowView(_ row: RecurringRuleRowPresentation, recordedCount: Int = 0) -> some View {
        let mark = markedRuleIDs.firstIndex(of: row.id).map {
            RecurringRuleRow.Mark(order: $0, count: markedRuleIDs.count)
        }
        return Button {
            if let subscriptionID = row.subscriptionID {
                if let openSubscriptionDetail {
                    openSubscriptionDetail(subscriptionID)
                } else {
                    pushedSubscriptionID = subscriptionID
                }
                return
            }
            guard let rule = rules.first(where: { $0.id == row.id }) else { return }
            editSeed = RecurringRuleEditSeed.edit(rule, catalog: catalog)
        } label: {
            RecurringRuleRow(row: row, mark: mark, recordedCount: recordedCount)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // 不用 destructive 角色：它会让行先消失，而这里还要等确认，取消后行又会闪回来
            deleteButton(row)
                .tint(Color(.ledgerRed))
            pauseButton(row)
        }
        .contextMenu {
            pauseButton(row)
            deleteButton(row)
        }
        .accessibilityIdentifier("recurring-row-\(row.id.uuidString)")
    }

    /// 暂停或恢复按钮；已结束的规则不需要，订阅建的规则跟着订阅的状态走，也不单独暂停。
    @ViewBuilder
    private func pauseButton(_ row: RecurringRuleRowPresentation) -> some View {
        if row.status != .finished, row.subscriptionID == nil {
            let isPaused = row.status == .paused
            Button {
                let today = TransactionDay.encode(.now, calendar: calendar)
                perform { try $0.setPaused(!isPaused, id: row.id, today: today) }
            } label: {
                Label(
                    text(isPaused ? "recurring.action.resume" : "recurring.action.pause"),
                    systemImage: isPaused ? "play" : "pause"
                )
            }
        }
    }

    /// 删除按钮，确认由页面负责。
    private func deleteButton(_ row: RecurringRuleRowPresentation) -> some View {
        Button {
            deletionCandidate = row
            isDeleteConfirmationPresented = true
        } label: {
            Label(text("recurring.action.delete"), systemImage: "trash")
        }
    }

    /// 还没有规则时的说明和入口。
    private var emptyState: some View {
        ContentUnavailableView {
            Label(text("recurring.empty.title"), systemImage: "repeat")
        } description: {
            Text(text("recurring.empty.message"))
        } actions: {
            Button {
                editSeed = RecurringRuleEditSeed.new()
            } label: {
                Text(text("recurring.add"))
                    .onAccentForeground()
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("recurring-empty-add")
        }
    }

    /// 执行一次写操作并处理结果。
    private func perform(_ operation: (LocalRecurringRuleRepository) throws -> Void) {
        do {
            try operation(LocalRecurringRuleRepository(container: modelContext.container))
            AppHaptics.play(.selection)
        } catch {
            AppHaptics.play(.error)
            isOperationFailed = true
        }
    }

    /// 按当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 一条规则的纸面样式：与流水行一致，暂停和已结束的变淡，不可用的提示用账本红。会员功能演示也用它画示例规则。
///
/// 刚自动记过、用户还没看过的（`mark`）和首页新记一笔一样：图标位置写出一笔对勾，整行标红，停一会儿再褪回墨色。
struct RecurringRuleRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 这一行在依次落勾的几行里排第几。
    struct Mark: Equatable {
        /// 第几个落笔，从 0 数起。
        let order: Int

        /// 一共几行要落勾；全部写完以后一起褪色。
        let count: Int

        /// 前一行开始写以后，隔多久写下一行。
        private static let stride = 0.21

        /// 最多错开几行；一次补记了很多条时，后面的一起写，不让人干等。
        private static let maxSteps = 6

        /// 进页面后多久落笔：等推入的转场走完。
        var writeDelay: Double { 0.52 + Double(min(order, Self.maxSteps)) * Self.stride }

        /// 写完以后多久褪色：等最后一行写完，再停一会儿。
        var settleDelay: Double {
            let last = Double(min(count - 1, Self.maxSteps)) * Self.stride
            let own = Double(min(order, Self.maxSteps)) * Self.stride
            return last - own + 1.3
        }

        /// 从进页面到全部褪完一共多久。
        static func totalDuration(count: Int) -> Double {
            let last = Mark(order: count - 1, count: count)
            return last.writeDelay + 0.3 + last.settleDelay + 1.2
        }

        /// 落笔时震不震：只震错开写的那几行。
        var playsHaptic: Bool { order < Self.maxSteps }
    }

    /// 展示数据。
    let row: RecurringRuleRowPresentation

    /// 要不要写红勾；为空时保持默认样式。
    var mark: Mark?

    /// 刚自动记了几笔；不止一笔时写在副行最前面。
    var recordedCount = 0

    /// 图标位置那笔对勾的书写进度。
    @State private var tickProgress: CGFloat = 0

    /// 是否正标着红。
    @State private var isMarked = false

    /// 副行：每天记的规则隔几天没开 App 会一次补好几笔，先写记了几笔。
    private var subtitle: String {
        guard recordedCount > 1 else { return row.subtitle }
        let recorded = AccountLocalization.formatted(
            "recurring.row.recorded_count", value: recordedCount.formatted(.number.locale(locale)), locale: locale
        )
        return "\(recorded) · \(row.subtitle)"
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Image(systemName: row.symbolName)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .opacity(isMarked ? 0 : 1)
                HandDrawnTick(progress: tickProgress)
                    .frame(width: 24)
                    .opacity(isMarked ? 1 : 0)
            }
            .frame(width: 38, height: 38)
            .background(
                isMarked ? Color(.ledgerRed).opacity(0.12) : Color.accentColor.opacity(0.08),
                in: HandDrawnBlob(seed: row.id.handDrawnSeed)
            )
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isMarked ? Color(.ledgerRed) : Color.primary)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(row.status == .unavailable ? Color(.ledgerRed) : Color.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.formattedAmount)
                .font(.system(.body, design: .serif).monospacedDigit())
                .foregroundStyle(isMarked ? Color(.ledgerRed) : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .layoutPriority(1)
        }
        // 正标红时不变淡：记完最后一期就结束的规则，也要看得清是它
        .opacity(!isMarked && (row.status == .paused || row.status == .finished) ? 0.55 : 1)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .task(id: mark) { await playMark() }
    }

    /// 等转场走完、轮到自己时落笔，整行标红；全部写完后停一会儿，一起褪回墨色。
    ///
    /// 减弱动态效果时对勾直接写完；颜色渐变不涉及位移，照样保留。
    private func playMark() async {
        guard let mark else { return }
        // 中途滑走、离开这一页时直接回到墨色，不留半截
        defer {
            if isMarked { isMarked = false }
        }
        tickProgress = 0
        guard await pause(mark.writeDelay) else { return }
        withAnimation(.easeOut(duration: 0.18)) { isMarked = true }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.4)) { tickProgress = 1 }
        guard await pause(0.3) else { return }
        if mark.playsHaptic { AppHaptics.play(.tap) }
        guard await pause(mark.settleDelay) else { return }
        withAnimation(.easeInOut(duration: reduceMotion ? 0.6 : 1.1)) { isMarked = false }
    }

    /// 等一会儿；行被回收或离开这一页时返回 `false`。
    private func pause(_ seconds: Double) async -> Bool {
        (try? await Task.sleep(for: .seconds(seconds))) != nil
    }
}
