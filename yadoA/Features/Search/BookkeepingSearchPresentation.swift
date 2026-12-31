import Foundation
import SwiftData

/// 搜索页使用的闭区间业务日筛选。
struct BookkeepingSearchDateRange: Equatable, Sendable {
    /// 包含在范围内的起始 `YYYYMMDD`。
    let startDay: Int

    /// 包含在范围内的结束 `YYYYMMDD`。
    let endDay: Int

    /// 创建只接受有效公历业务日且起止有序的日期范围。
    init?(startDay: Int, endDay: Int) {
        guard TransactionDay.isValid(startDay),
              TransactionDay.isValid(endDay),
              startDay <= endDay
        else {
            return nil
        }
        self.startDay = startDay
        self.endDay = endDay
    }

    /// 判断一个业务日是否落在包含起止日的范围内。
    func contains(_ transactionDay: Int) -> Bool {
        (startDay...endDay).contains(transactionDay)
    }
}

/// 搜索页已提交的时间条件；日期草稿不应直接进入该值。
enum BookkeepingSearchTimeFilter: Equatable, Sendable {
    /// 不限制业务日。
    case all

    /// 使用包含起止当天的业务日闭区间。
    case custom(BookkeepingSearchDateRange)

    /// 当前条件是否不限制时间。
    var isUnbounded: Bool {
        if case .all = self { return true }
        return false
    }

    /// 当前条件的业务日范围；不限时间时为空。
    var dateRange: BookkeepingSearchDateRange? {
        if case let .custom(range) = self { return range }
        return nil
    }
}

/// 搜索页一点即用的常用时间范围。
enum BookkeepingSearchTimePreset: String, CaseIterable, Identifiable, Sendable {
    /// 今天所在的自然月。
    case thisMonth

    /// 今天所在自然月的上一个月。
    case lastMonth

    /// 今天所在的自然年。
    case thisYear

    /// 使用稳定原始值作为标识。
    var id: String { rawValue }

    /// 筛选条上显示的本地化键。
    var titleLocalizationKey: String {
        switch self {
        case .thisMonth: "bookkeeping.search.preset.this_month"
        case .lastMonth: "bookkeeping.search.preset.last_month"
        case .thisYear: "bookkeeping.search.preset.this_year"
        }
    }

    /// 以 `today` 为基准算出这段时间的完整业务日闭区间。
    ///
    /// 范围覆盖整个月或整年而不是截到今天，提前记下的未来日期流水也能搜到。
    ///
    /// - Parameters:
    ///   - today: 当前时间。
    ///   - calendar: 提供时区的日历，内部统一按公历计算。
    /// - Returns: 对应的日期范围；日历无法推算时为 `nil`。
    func range(today: Date, calendar source: Calendar) -> BookkeepingSearchDateRange? {
        let calendar = TransactionDay.gregorianCalendar(basedOn: source)
        let component: Calendar.Component = self == .thisYear ? .year : .month
        let anchor = self == .lastMonth
            ? calendar.date(byAdding: .month, value: -1, to: today)
            : today
        guard let anchor,
              let interval = calendar.dateInterval(of: component, for: anchor),
              let lastDay = calendar.date(byAdding: .day, value: -1, to: interval.end)
        else {
            return nil
        }
        return BookkeepingSearchDateRange(
            startDay: TransactionDay.encode(interval.start, calendar: calendar),
            endDay: TransactionDay.encode(lastDay, calendar: calendar)
        )
    }
}

/// 搜索页已选中的收支方向条件。
enum BookkeepingSearchEntryFilter: Equatable, Sendable {
    /// 收入和支出都搜。
    case all

    /// 只搜支出。
    case expense

    /// 只搜收入。
    case income

    /// 当前条件是否不限制收支方向。
    var isUnbounded: Bool { self == .all }

    /// 查询时限定的收支方向；不限时为 `nil`。
    var entryType: BookkeepingEntryType? {
        switch self {
        case .all: nil
        case .expense: .expense
        case .income: .income
        }
    }

    /// 判断一笔流水的收支方向是否符合当前条件。
    func matches(_ entryType: BookkeepingEntryType) -> Bool {
        switch self {
        case .all: true
        case .expense: entryType == .expense
        case .income: entryType == .income
        }
    }
}

/// 搜索前展示的分类快捷入口。
struct BookkeepingSearchSuggestion: Identifiable, Equatable, Sendable {
    /// 当前语言环境下的分类名称，点击后直接作为关键词。
    let title: String

    /// 分类使用的 SF Symbol 名称。
    let symbolName: String

    /// 分类名称在建议列表中已去重，可直接作为标识。
    var id: String { title }
}

/// 当前搜索结果的笔数与收支合计。
struct BookkeepingSearchSummary: Equatable, Sendable {
    /// 匹配的流水笔数。
    let count: Int

    /// 匹配流水中的收入合计。
    let incomeTotal: Decimal

    /// 匹配流水中的支出合计（正数）。
    let expenseTotal: Decimal

    /// 列表上方的一行小结：共几笔，支出和收入各多少；为零的一项不写。搜索结果和分类明细共用。
    ///
    /// - Parameters:
    ///   - locale: 文案和金额使用的语言环境。
    ///   - currencyCode: 金额使用的账本币种。
    /// - Returns: 例如「共 3 笔 · 支出 ¥128.00」。
    func formatted(locale: Locale, currencyCode: String) -> String {
        var parts = [
            String(
                format: AccountLocalization.string("bookkeeping.search.summary.count", locale: locale),
                locale: locale,
                count
            )
        ]
        if expenseTotal > 0 {
            parts.append(String(
                format: AccountLocalization.string("bookkeeping.search.summary.expense", locale: locale),
                locale: locale,
                expenseTotal.formattedCurrency(locale: locale, currencyCode: currencyCode)
            ))
        }
        if incomeTotal > 0 {
            parts.append(String(
                format: AccountLocalization.string("bookkeeping.search.summary.income", locale: locale),
                locale: locale,
                incomeTotal.formattedCurrency(locale: locale, currencyCode: currencyCode)
            ))
        }
        return parts.joined(separator: " · ")
    }
}

/// 最近搜索词的保存规则：最新的排最前，忽略大小写去重，只留最近几条。
enum BookkeepingSearchHistory {
    /// 最近搜索词在 `UserDefaults` 中的键。
    static let storageKey = "bookkeeping.search.recentQueries"

    /// 最多保留的搜索词数量。
    static let limit = 8

    /// 把存储的文本拆回搜索词列表；搜索栏是单行输入，按换行分隔不会拆坏关键词。
    static func decode(_ stored: String) -> [String] {
        stored.split(separator: "\n").map(String.init)
    }

    /// 把搜索词列表拼成可存储的文本。
    static func encode(_ queries: [String]) -> String {
        queries.joined(separator: "\n")
    }

    /// 记下一次搜索。
    ///
    /// - Parameters:
    ///   - query: 用户刚用过的关键词，首尾空白会被去掉；为空时列表不变。
    ///   - queries: 现有的最近搜索词，最新的在前。
    /// - Returns: 更新后的列表。
    static func adding(_ query: String, to queries: [String]) -> [String] {
        let cleaned = query
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return queries }
        let others = queries.filter { $0.caseInsensitiveCompare(cleaned) != .orderedSame }
        return Array(([cleaned] + others).prefix(limit))
    }
}

/// 搜索栏输入的停顿规则：连续打字时不逐字重算，停下来一会儿才搜。
enum BookkeepingSearchQueryDebounce {
    /// 最后一次输入后等这么久才让关键词生效。
    static let pause: Duration = .milliseconds(250)

    /// 实时输入要等多久才生效。
    ///
    /// - Parameters:
    ///   - query: 搜索栏里的实时输入。
    ///   - committed: 当前已生效的关键词。
    /// - Returns: 需要等待的时长；清空输入、或与已生效的关键词只差首尾空白时为 `nil`，表示立即生效。
    static func delay(for query: String, committed: String) -> Duration? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed != committed.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return nil }
        return pause
    }
}

/// 搜索结果关联账户的只读生命周期状态。
enum BookkeepingTransactionAccountState: Equatable, Sendable {
    /// 账户存在且仍可用，详情允许显示未来编辑入口。
    case active

    /// 账户存在但已停用，只能查看历史流水。
    case deactivated

    /// 流水保存时的账户已不存在，只能以降级状态查看。
    case unavailable

    /// 根据流水关联账户的当前快照推导生命周期状态；账户缺失时为不可用。
    init(account: Account?) {
        self = switch account?.isActive {
        case true: .active
        case false: .deactivated
        case nil: .unavailable
        }
    }

    /// 输出当前语言环境下的账户生命周期状态标题。
    func localizedTitle(locale: Locale) -> String {
        switch self {
        case .active:
            AccountLocalization.string("bookkeeping.search.account.active", locale: locale)
        case .deactivated:
            AccountLocalization.string("bookkeeping.search.account.deactivated", locale: locale)
        case .unavailable:
            AccountLocalization.string("bookkeeping.search.account.unavailable", locale: locale)
        }
    }
}

/// 记账搜索结果的单行本地化展示数据。
struct BookkeepingSearchRowPresentation: Identifiable, Equatable {
    /// 流水稳定标识。
    let id: UUID

    /// 当前语言环境下的真实分类名称。
    let categoryTitle: String

    /// 分类使用的 SF Symbol 名称。
    let symbolName: String

    /// 使用负向金额表示支出的本地化金额。
    let formattedAmount: String

    /// 这一行是否因为金额与关键词相等而被搜到，用于标出金额。
    let matchesAmount: Bool

    /// 该行对应的 `YYYYMMDD` 业务日。
    let transactionDay: Int

    /// 当前语言环境下的业务日期。
    let formattedDate: String

    /// 关联账户名称；账户不可用时为空。
    let accountName: String?

    /// 关联账户的当前生命周期状态。
    let accountState: BookkeepingTransactionAccountState

    /// 已清理的可选备注。
    let note: String?

    /// 包含主行、副行、金额、日期和账户状态的播报文本。
    let accessibilityLabel: String

    /// 外币记录的原币金额文字，例如「€20.00」；普通记录为 `nil`。
    var originalAmountText: String? = nil

    /// 金额下面的退款小字，例如「已退 ¥30.00」；没有退款时为 `nil`。
    var refundText: String? = nil

    /// 与首页一致的两行文字：主行是备注或分类名，副行在写了备注时是分类名，外币记录再接上原币金额。
    var lines: BookkeepingEntryLines {
        BookkeepingEntryLines(note: note, categoryTitle: categoryTitle, originalAmountText: originalAmountText)
    }
}

/// 记账搜索结果按业务日分组后的展示数据。
struct BookkeepingSearchDayPresentation: Identifiable, Equatable {
    /// 分组使用的 `YYYYMMDD` 业务日。
    let transactionDay: Int

    /// 当前语言环境下的业务日期。
    let formattedDate: String

    /// 当前语言环境下的星期标题。
    let formattedWeekday: String

    /// 同日内按保存时间和 UUID 排序、尚未格式化的结果项。
    ///
    /// 搜索可能一次命中几万笔，结果项只带原始值，列表滚到哪一行才格式化那一行（见 `BookkeepingSearchResultItem.row`）。
    let items: [BookkeepingSearchResultItem]

    /// 同日内按保存时间和 UUID 排序的结果行；每次读取都会格式化当天全部结果，列表里请逐项读 `items`。
    var rows: [BookkeepingSearchRowPresentation] { items.map(\.row) }

    /// 使用业务日作为稳定分组标识。
    var id: Int { transactionDay }
}

/// 一条命中的搜索结果：只保存格式化所需的原始值，读 `row` 时才生成本地化的结果行。
struct BookkeepingSearchResultItem: Identifiable, Equatable {
    /// 索引里的这笔收支。
    let entry: BookkeepingSearchIndexEntry

    /// 关联账户名称；账户不可用或「不关联账户」时为空。
    let accountName: String?

    /// 关联账户的当前生命周期状态。
    let accountState: BookkeepingTransactionAccountState

    /// 这一行是否因为金额与关键词相等而被搜到。
    let matchesAmount: Bool

    /// 当前语言环境下的业务日期，同一天的结果共用。
    let formattedDate: String

    /// 金额、原币和账户状态使用的语言环境。
    let locale: Locale

    /// 流水稳定标识。
    var id: UUID { entry.id }

    /// 本地化的结果行；与改动前逐行预先格式化的结果完全一致。
    var row: BookkeepingSearchRowPresentation {
        let displayAmount = entry.entryType == .income ? entry.amount : -entry.amount
        let formattedAmount = displayAmount.formattedCurrency(locale: locale, currencyCode: entry.currencyCode)
        let originalAmountText = entry.foreignAmount.map {
            ExchangeRateFormatting.originalAmountText($0, locale: locale)
        }
        let lines = BookkeepingEntryLines(
            note: entry.note,
            categoryTitle: entry.categoryTitle,
            originalAmountText: originalAmountText
        )
        let refundText = entry.refund?.summaryText(locale: locale)
        let spokenParts = [
            lines.title,
            lines.subtitle,
            formattedAmount,
            refundText,
            formattedDate,
            accountName,
            accountState.localizedTitle(locale: locale)
        ].compactMap { $0 }

        return BookkeepingSearchRowPresentation(
            id: entry.id,
            categoryTitle: entry.categoryTitle,
            symbolName: entry.symbolName,
            formattedAmount: formattedAmount,
            matchesAmount: matchesAmount,
            transactionDay: entry.transactionDay,
            formattedDate: formattedDate,
            accountName: accountName,
            accountState: accountState,
            note: entry.note,
            accessibilityLabel: spokenParts.joined(separator: ", "),
            originalAmountText: originalAmountText,
            refundText: refundText
        )
    }
}

/// 搜索索引里一笔已校验的收支：数据变化时从流水里取一次，之后每次输入关键词只在这些值上筛选。
struct BookkeepingSearchIndexEntry: Equatable {
    /// 流水稳定标识。
    let id: UUID

    /// 流水绑定的账户 UUID。
    let accountID: UUID

    /// `YYYYMMDD` 业务日。
    let transactionDay: Int

    /// 业务日在索引日历下的日期。
    let date: Date

    /// 已校验的正数金额。
    let amount: Decimal

    /// 金额的币种。
    let currencyCode: String

    /// 收支方向。
    let entryType: BookkeepingEntryType

    /// 含收支方向前缀的分类标识，例如 `expense.dining`。
    let categoryID: String

    /// 当前语言环境下的分类名称。
    let categoryTitle: String

    /// 分类图标；解析不到时为通用图标。
    let symbolName: String

    /// 去掉首尾空白的备注；为空时为 `nil`。
    let note: String?

    /// 外币记录的原币信息；普通记录为 `nil`。
    let foreignAmount: ForeignAmount?

    /// 这笔支出上的退款；没有退款时为 `nil`。
    let refund: EntryRefund?
}

/// 关键词匹配只需要的三个值，可以交给后台线程逐笔比对。
nonisolated struct BookkeepingSearchMatchKey: Sendable {
    /// 当前语言环境下的分类名称。
    let categoryTitle: String

    /// 去掉首尾空白的备注；为空时为 `nil`。
    let note: String?

    /// 已校验的正数金额，和关键词解析出的金额比较。
    let amount: Decimal
}

/// 关键词匹配规则：分类名称或备注包含关键词（忽略大小写、变音符和全半角），或金额与关键词完全相等。
///
/// 没有改成预先折叠文字再做普通包含：`String.folding` 加 `contains` 与带语言环境的 `range(of:options:locale:)`
/// 并不保证结果相同（例如德语 ß 与 ss、土耳其语的 i），既不能替代，也不能保证当预筛不漏结果。
/// 这里保留原来的匹配方式，只把它挪到后台线程，并把每个分类名称的匹配结果在一次搜索里缓存起来。
nonisolated enum BookkeepingSearchMatcher {
    /// 结果行标出命中位置和搜索判断命中共用的选项。
    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    /// 关键词在一段文字里首个命中的范围；关键词为空或没有命中时为 `nil`。
    ///
    /// - Parameters:
    ///   - query: 用户输入的关键词，首尾空白会被去掉。
    ///   - value: 结果行上显示的分类或备注。
    ///   - locale: 匹配使用的语言环境。
    static func matchRange(of query: String, in value: String, locale: Locale) -> Range<String.Index>? {
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return value.range(of: cleaned, options: options, locale: locale)
    }

    /// 从候选位置里挑出与关键词匹配的结果，保持候选的原有顺序。
    ///
    /// - Parameters:
    ///   - keys: 索引里每笔收支的匹配值。
    ///   - offsets: 要检查的位置，已按展示顺序排好。
    ///   - normalizedQuery: 已去掉首尾空白、非空的关键词。
    ///   - parsedAmount: 关键词按当前语言环境解析出的金额；不是金额时为 `nil`。
    ///   - locale: 匹配使用的语言环境。
    /// - Returns: 命中的位置；所在任务被取消时返回 `nil`。
    static func matchingOffsets(
        keys: [BookkeepingSearchMatchKey],
        among offsets: [Int],
        normalizedQuery: String,
        parsedAmount: Decimal?,
        locale: Locale
    ) -> [Int]? {
        // 分类只有几十个，每个分类名称在一次搜索里只比对一次。
        var titleCache: [String: Bool] = [:]
        var result: [Int] = []
        for (position, offset) in offsets.enumerated() {
            if position % 2_048 == 2_047, Task.isCancelled { return nil }
            let key = keys[offset]
            if let parsedAmount, parsedAmount == key.amount {
                result.append(offset)
                continue
            }
            let isTitleMatched: Bool
            if let cached = titleCache[key.categoryTitle] {
                isTitleMatched = cached
            } else {
                isTitleMatched = key.categoryTitle.range(of: normalizedQuery, options: options, locale: locale) != nil
                titleCache[key.categoryTitle] = isTitleMatched
            }
            if isTitleMatched {
                result.append(offset)
            } else if let note = key.note,
                      note.range(of: normalizedQuery, options: options, locale: locale) != nil {
                result.append(offset)
            }
        }
        return result
    }

    /// 在后台线程执行 `matchingOffsets`，输入关键词时不占用主线程。
    ///
    /// - Returns: 命中的位置；所在任务被取消时返回 `nil`。
    @concurrent
    static func matchingOffsetsInBackground(
        keys: [BookkeepingSearchMatchKey],
        among offsets: [Int],
        normalizedQuery: String,
        parsedAmount: Decimal?,
        locale: Locale
    ) async -> [Int]? {
        matchingOffsets(
            keys: keys,
            among: offsets,
            normalizedQuery: normalizedQuery,
            parsedAmount: parsedAmount,
            locale: locale
        )
    }
}

/// 一批收支的搜索索引：每笔只校验、取分类名称一次，按展示顺序（最新在前）排好。
///
/// 输入关键词、切换筛选时都在索引上筛选，不再逐笔校验流水；数据保存后由页面重建。
struct BookkeepingSearchIndex {
    /// 按展示顺序排好的有效收支。
    let entries: [BookkeepingSearchIndexEntry]

    /// 与 `entries` 一一对应的关键词匹配值。
    let matchKeys: [BookkeepingSearchMatchKey]

    /// 各账户的展示名称与状态；不在其中的账户按「已不存在」处理。
    private let accountsByID: [UUID: AccountInfo]

    /// 结果行展示的账户信息。
    private struct AccountInfo {
        /// 展示名称；「不关联账户」为空。
        let name: String?

        /// 当前生命周期状态。
        let state: BookkeepingTransactionAccountState
    }

    /// 逐笔校验流水，生成索引；余额调整、未知类型、损坏载荷和无效业务日都不进索引。
    ///
    /// - Parameters:
    ///   - transactions: 要建索引的流水，顺序不限。
    ///   - accounts: 启用与停用的账户快照。
    ///   - calendar: 提供业务日时区的日历。
    ///   - locale: 分类名称、账户名称使用的语言环境。
    ///   - catalog: 解析分类名称与图标使用的分类目录。
    init(
        transactions: [AccountTransaction],
        accounts: [Account],
        calendar sourceCalendar: Calendar = .current,
        locale: Locale = .current,
        catalog: BookkeepingCategoryCatalog = .presets
    ) {
        var builder = Builder(accounts: accounts, calendar: sourceCalendar, locale: locale, catalog: catalog)
        for transaction in AccountTransactionOrdering.sorted(transactions, by: { $0 }) {
            builder.add(transaction)
        }
        self = builder.index
    }

    /// 与同步初始化相同，但每处理一批流水让出一次主线程；所在任务被取消时返回 `nil`。
    ///
    /// 参数含义同 `init(transactions:accounts:calendar:locale:catalog:)`。
    static func building(
        transactions: [AccountTransaction],
        accounts: [Account],
        calendar: Calendar,
        locale: Locale,
        catalog: BookkeepingCategoryCatalog
    ) async -> BookkeepingSearchIndex? {
        var builder = Builder(accounts: accounts, calendar: calendar, locale: locale, catalog: catalog)
        for (index, transaction) in AccountTransactionOrdering.sorted(transactions, by: { $0 }).enumerated() {
            builder.add(transaction)
            if index % 2_000 == 1_999 {
                // 让出主线程，界面照常响应；数据或条件又变了就放弃这一次
                await Task.yield()
                if Task.isCancelled { return nil }
            }
        }
        return Task.isCancelled ? nil : builder.index
    }

    /// 直接用已建好的数组创建索引。
    private init(
        entries: [BookkeepingSearchIndexEntry],
        matchKeys: [BookkeepingSearchMatchKey],
        accountsByID: [UUID: AccountInfo]
    ) {
        self.entries = entries
        self.matchKeys = matchKeys
        self.accountsByID = accountsByID
    }

    /// 结果行使用的账户名称与状态。
    ///
    /// - Parameter accountID: 流水绑定的账户 UUID。
    func account(for accountID: UUID) -> (name: String?, state: BookkeepingTransactionAccountState) {
        guard let info = accountsByID[accountID] else { return (nil, .unavailable) }
        return (info.name, info.state)
    }

    /// 逐笔追加流水的索引构建器，同步和分批两种构建方式共用。
    private struct Builder {
        /// 分类名称使用的语言环境。
        private let locale: Locale

        /// 分类目录。
        private let catalog: BookkeepingCategoryCatalog

        /// 业务日解析缓存。
        private var dayCache: TransactionDay.DateCache

        /// 按分类标识缓存的分类名称与图标。
        private var categories: [String: (title: String, symbolName: String)?] = [:]

        /// 已追加的收支。
        private var entries: [BookkeepingSearchIndexEntry] = []

        /// 已追加的匹配值。
        private var matchKeys: [BookkeepingSearchMatchKey] = []

        /// 各账户的展示信息。
        private let accountsByID: [UUID: AccountInfo]

        /// 准备构建，账户名称在这里一次算好。
        init(accounts: [Account], calendar sourceCalendar: Calendar, locale: Locale, catalog: BookkeepingCategoryCatalog) {
            let calendar = TransactionDay.gregorianCalendar(basedOn: sourceCalendar, locale: locale)
            self.locale = locale
            self.catalog = catalog
            self.dayCache = TransactionDay.DateCache(calendar: calendar, locale: locale)
            // 同一家银行的几张卡名称带卡种，同名的再带尾号，与记账详情一致
            let accountNames = Account.displayNames(for: accounts, locale: locale)
            var accountsByID: [UUID: AccountInfo] = [:]
            accountsByID.reserveCapacity(accounts.count)
            for account in accounts where accountsByID[account.id] == nil {
                accountsByID[account.id] = AccountInfo(
                    // 「不关联账户」对用户只是「这笔不动余额」，列表里不写账户名
                    name: account.isUnlinked ? nil : accountNames[account.id],
                    state: BookkeepingTransactionAccountState(account: account)
                )
            }
            self.accountsByID = accountsByID
        }

        /// 校验并追加一笔流水；不能搜索的流水直接跳过。
        mutating func add(_ transaction: AccountTransaction) {
            guard let payload = try? transaction.validatedPayload(),
                  let entry = payload.bookkeepingAmount,
                  let categoryID = payload.categoryID,
                  let resolvedCategory = category(for: categoryID, payload: payload),
                  let date = dayCache.date(for: transaction.transactionDay)
            else { return }
            let note = BookkeepingSearchPresentation.sanitizedOptionalText(transaction.note)
            entries.append(BookkeepingSearchIndexEntry(
                id: transaction.id,
                accountID: transaction.accountID,
                transactionDay: transaction.transactionDay,
                date: date,
                amount: entry.amount,
                currencyCode: transaction.currencyCode,
                entryType: entry.entryType,
                categoryID: categoryID,
                categoryTitle: resolvedCategory.title,
                symbolName: resolvedCategory.symbolName,
                note: note,
                foreignAmount: transaction.foreignAmount,
                refund: transaction.refund
            ))
            matchKeys.append(BookkeepingSearchMatchKey(
                categoryTitle: resolvedCategory.title,
                note: note,
                amount: entry.amount
            ))
        }

        /// 分类名称与图标，每个分类只解析一次；名称解析不到时这一类不进索引。
        private mutating func category(
            for categoryID: String,
            payload: AccountTransactionPayload
        ) -> (title: String, symbolName: String)? {
            if let cached = categories[categoryID] { return cached }
            let resolved = payload.categoryTitle(locale: locale, catalog: catalog).map { title in
                (title: title, symbolName: payload.categorySymbolName(in: catalog) ?? BookkeepingSearchPresentation.fallbackSymbolName)
            }
            categories[categoryID] = .some(resolved)
            return resolved
        }

        /// 构建完成的索引。
        var index: BookkeepingSearchIndex {
            BookkeepingSearchIndex(entries: entries, matchKeys: matchKeys, accountsByID: accountsByID)
        }
    }
}

/// 搜索页由已提交条件派生出的三种页面状态。
enum BookkeepingSearchState: Equatable, Sendable {
    /// 没有关键词，也没有时间和收支方向条件，等待用户开始搜索。
    case initial

    /// 已执行条件但没有匹配流水。
    case noResults

    /// 至少有一条匹配流水。
    case results
}

/// 记账搜索与只读详情共用的纯展示投影。
struct BookkeepingSearchPresentation {
    /// 已清理的用户关键词。
    let normalizedQuery: String

    /// 已提交的时间条件。
    let timeFilter: BookkeepingSearchTimeFilter

    /// 已选中的收支方向条件。
    let entryFilter: BookkeepingSearchEntryFilter

    /// 当前条件派生出的页面状态。
    let state: BookkeepingSearchState

    /// 按业务日倒序排列的结果分组。
    let dayGroups: [BookkeepingSearchDayPresentation]

    /// 结果的笔数与收支合计；没有结果时为空。
    let summary: BookkeepingSearchSummary?

    /// 初始页中最近有效记账的类别建议，按本地化名称去重且最多展示五项。
    let suggestions: [BookkeepingSearchSuggestion]

    /// 类别建议的名称列表。
    var suggestedCategories: [String] { suggestions.map(\.title) }

    /// 初始页最多展示的类别建议数量。
    static let suggestionLimit = 5

    /// 跨账户读取全部流水、按首页同一稳定顺序排列的描述符；分类明细等旧调用方仍在使用。
    static func descriptor() -> FetchDescriptor<AccountTransaction> {
        FetchDescriptor(sortBy: AccountTransactionOrdering.sortDescriptors)
    }

    /// 搜索页建索引时读取的流水：只要收支，选了时间范围就只读这段业务日，选了收支方向就只读这一种。
    ///
    /// - Parameters:
    ///   - timeFilter: 已提交的时间条件。
    ///   - entryFilter: 已选中的收支方向条件。
    /// - Returns: 按首页同一稳定顺序排列的描述符。
    static func descriptor(
        timeFilter: BookkeepingSearchTimeFilter,
        entryFilter: BookkeepingSearchEntryFilter
    ) -> FetchDescriptor<AccountTransaction> {
        AccountTransaction.bookkeepingEntriesDescriptor(
            from: timeFilter.dateRange?.startDay ?? Int.min,
            through: timeFilter.dateRange?.endDay ?? Int.max,
            entryType: entryFilter.entryType,
            // 搜索不分账本，单独算的小账本里的也要找得到
            includesKeptApart: true
        )
    }

    /// 没有搜索条件时，为常用分类读取的最近收支条数；够凑出几个不同分类，又不必读整个账本。
    static let suggestionFetchLimit = 300

    /// 常用分类读取的最近收支：只要收支、最新在前、最多 `suggestionFetchLimit` 条。
    static func suggestionDescriptor() -> FetchDescriptor<AccountTransaction> {
        var descriptor = AccountTransaction.bookkeepingEntriesDescriptor(from: Int.min, through: Int.max, includesKeptApart: true)
        descriptor.fetchLimit = suggestionFetchLimit
        return descriptor
    }

    /// 创建按稳定 UUID 定向读取单笔流水的描述符。
    static func descriptor(transactionID: UUID) -> FetchDescriptor<AccountTransaction> {
        let targetTransactionID = transactionID
        return FetchDescriptor(
            predicate: #Predicate<AccountTransaction> { transaction in
                transaction.id == targetTransactionID
            },
            sortBy: AccountTransactionOrdering.sortDescriptors
        )
    }

    /// 查询全部账户快照，包含停用账户以保留历史记账的可见性。
    static func accountDescriptor() -> FetchDescriptor<Account> {
        FetchDescriptor(
            sortBy: [
                SortDescriptor(\Account.name, order: .forward),
                SortDescriptor(\Account.id, order: .forward)
            ]
        )
    }

    /// 是否没有任何搜索条件；此时页面展示最近搜索和常用分类，不列出流水。
    ///
    /// - Parameters:
    ///   - query: 关键词原文，首尾空白不算条件。
    ///   - timeFilter: 已提交的时间条件。
    ///   - entryFilter: 已选中的收支方向条件。
    ///   - categoryID: 限定的分类；为 `nil` 时不限。
    static func isInitial(
        query: String,
        timeFilter: BookkeepingSearchTimeFilter,
        entryFilter: BookkeepingSearchEntryFilter,
        categoryID: String? = nil
    ) -> Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && timeFilter.isUnbounded
            && entryFilter.isUnbounded
            && categoryID == nil
    }

    /// 将流水与账户快照转换为可搜索的本地化结果。
    ///
    /// 该投影先校验业务日和支出载荷，再执行关键词与时间条件，最后才创建
    /// 结果项；余额调整、未知类型、损坏载荷和标题均不会进入搜索语义。
    /// 一次性的调用（分类明细、测试）用它；搜索页改为先建 `BookkeepingSearchIndex`，再用 `init(index:...)`。
    ///
    /// - Parameters:
    ///   - transactions: SwiftData 提供的跨账户流水快照。
    ///   - accounts: SwiftData 提供的启用与停用账户快照。
    ///   - query: 用户当前输入的原始关键词。
    ///   - timeFilter: 已提交的业务日条件。
    ///   - entryFilter: 已选中的收支方向条件。
    ///   - categoryID: 只要这个分类的流水（含收支方向前缀，例如 `expense.dining`，与图表分类排行的标识相同）；
    ///     为 `nil` 时不限分类。分类明细页用它列出排行榜上某个分类的每一笔。
    ///   - calendar: 提供业务日时区的日历。
    ///   - locale: 提供分类、金额和日期本地化的语言环境。
    ///   - catalog: 解析分类名称与图标使用的分类目录，含自定义分类。
    init(
        transactions: [AccountTransaction],
        accounts: [Account],
        query: String,
        timeFilter: BookkeepingSearchTimeFilter = .all,
        entryFilter: BookkeepingSearchEntryFilter = .all,
        categoryID: String? = nil,
        calendar sourceCalendar: Calendar = .current,
        locale: Locale = .current,
        catalog: BookkeepingCategoryCatalog = .presets
    ) {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Self.isInitial(
            query: normalizedQuery,
            timeFilter: timeFilter,
            entryFilter: entryFilter,
            categoryID: categoryID
        ) else {
            self.init(
                normalizedQuery: normalizedQuery,
                timeFilter: timeFilter,
                entryFilter: entryFilter,
                dayGroups: [],
                summary: nil,
                suggestions: Self.categorySuggestions(from: transactions, locale: locale, catalog: catalog),
                isInitial: true
            )
            return
        }

        // 先用整数业务日排除范围外的流水，避免为其校验载荷。
        let candidates = timeFilter.dateRange.map { range in
            transactions.filter { range.contains($0.transactionDay) }
        } ?? transactions
        let index = BookkeepingSearchIndex(
            transactions: candidates,
            accounts: accounts,
            calendar: sourceCalendar,
            locale: locale,
            catalog: catalog
        )
        let parsedAmount = Self.parsedAmount(from: normalizedQuery, locale: locale)
        let offsets = Self.candidateOffsets(
            in: index,
            timeFilter: timeFilter,
            entryFilter: entryFilter,
            categoryID: categoryID
        )
        let matchedOffsets = normalizedQuery.isEmpty
            ? offsets
            : BookkeepingSearchMatcher.matchingOffsets(
                keys: index.matchKeys,
                among: offsets,
                normalizedQuery: normalizedQuery,
                parsedAmount: parsedAmount,
                locale: locale
            ) ?? []
        self.init(
            index: index,
            matchedOffsets: matchedOffsets,
            normalizedQuery: normalizedQuery,
            timeFilter: timeFilter,
            entryFilter: entryFilter,
            parsedAmount: parsedAmount,
            calendar: sourceCalendar,
            locale: locale
        )
    }

    /// 用已建好的索引和已命中的位置生成结果；搜索页在后台算完关键词匹配后调用。
    ///
    /// 只按业务日分组、合计金额并格式化每天的日期，结果行等列表滚到时才格式化。
    ///
    /// - Parameters:
    ///   - index: 搜索索引。
    ///   - matchedOffsets: 通过全部条件的索引位置，按展示顺序升序排列。
    ///   - normalizedQuery: 已去掉首尾空白的关键词。
    ///   - timeFilter: 已提交的时间条件。
    ///   - entryFilter: 已选中的收支方向条件。
    ///   - parsedAmount: 关键词解析出的金额，用于标出因金额命中的行；不是金额时为 `nil`。
    ///   - calendar: 提供业务日时区的日历，须与建索引时相同。
    ///   - locale: 日期、金额和账户状态使用的语言环境。
    init(
        index: BookkeepingSearchIndex,
        matchedOffsets: [Int],
        normalizedQuery: String,
        timeFilter: BookkeepingSearchTimeFilter,
        entryFilter: BookkeepingSearchEntryFilter,
        parsedAmount: Decimal?,
        calendar sourceCalendar: Calendar = .current,
        locale: Locale = .current
    ) {
        let calendar = TransactionDay.gregorianCalendar(basedOn: sourceCalendar, locale: locale)
        let weekdayFormatter = BookkeepingDateFormatting.formatter(
            template: "EEEE",
            locale: locale,
            calendar: calendar
        )
        var dayGroups: [BookkeepingSearchDayPresentation] = []
        var incomeTotal = Decimal.zero
        var expenseTotal = Decimal.zero
        // 索引已按业务日倒序排好，命中的位置保持这个顺序，同一天的结果总是连在一起。
        var position = matchedOffsets.startIndex
        while position < matchedOffsets.endIndex {
            let first = index.entries[matchedOffsets[position]]
            let formattedDate = BookkeepingDateFormatting.shortDate(first.date, locale: locale, calendar: calendar)
            var items: [BookkeepingSearchResultItem] = []
            while position < matchedOffsets.endIndex,
                  index.entries[matchedOffsets[position]].transactionDay == first.transactionDay {
                let entry = index.entries[matchedOffsets[position]]
                switch entry.entryType {
                case .income: incomeTotal += entry.amount
                case .expense: expenseTotal += entry.amount
                }
                let account = index.account(for: entry.accountID)
                items.append(BookkeepingSearchResultItem(
                    entry: entry,
                    accountName: account.name,
                    accountState: account.state,
                    matchesAmount: parsedAmount == entry.amount,
                    formattedDate: formattedDate,
                    locale: locale
                ))
                position += 1
            }
            dayGroups.append(BookkeepingSearchDayPresentation(
                transactionDay: first.transactionDay,
                formattedDate: formattedDate,
                formattedWeekday: weekdayFormatter.string(from: first.date),
                items: items
            ))
        }
        self.init(
            normalizedQuery: normalizedQuery,
            timeFilter: timeFilter,
            entryFilter: entryFilter,
            dayGroups: dayGroups,
            summary: dayGroups.isEmpty
                ? nil
                : BookkeepingSearchSummary(
                    count: matchedOffsets.count,
                    incomeTotal: incomeTotal,
                    expenseTotal: expenseTotal
                ),
            suggestions: [],
            isInitial: false
        )
    }

    /// 直接保存各项结果；其他初始化方法最后都走这里。
    private init(
        normalizedQuery: String,
        timeFilter: BookkeepingSearchTimeFilter,
        entryFilter: BookkeepingSearchEntryFilter,
        dayGroups: [BookkeepingSearchDayPresentation],
        summary: BookkeepingSearchSummary?,
        suggestions: [BookkeepingSearchSuggestion],
        isInitial: Bool
    ) {
        self.normalizedQuery = normalizedQuery
        self.timeFilter = timeFilter
        self.entryFilter = entryFilter
        self.state = isInitial ? .initial : (dayGroups.isEmpty ? .noResults : .results)
        self.dayGroups = dayGroups
        self.summary = summary
        self.suggestions = suggestions
    }

    /// 索引里通过时间、收支方向和分类条件的位置，按展示顺序排列；关键词另由 `BookkeepingSearchMatcher` 判断。
    ///
    /// - Parameters:
    ///   - index: 搜索索引。
    ///   - timeFilter: 已提交的时间条件。
    ///   - entryFilter: 已选中的收支方向条件。
    ///   - categoryID: 限定的分类；为 `nil` 时不限。
    static func candidateOffsets(
        in index: BookkeepingSearchIndex,
        timeFilter: BookkeepingSearchTimeFilter,
        entryFilter: BookkeepingSearchEntryFilter,
        categoryID: String? = nil
    ) -> [Int] {
        let range = timeFilter.dateRange
        return index.entries.indices.filter { offset in
            let entry = index.entries[offset]
            return (range?.contains(entry.transactionDay) ?? true)
                && entryFilter.matches(entry.entryType)
                && (categoryID == nil || entry.categoryID == categoryID)
        }
    }

    /// 关键词按当前语言环境解析出的金额；关键词为空或不是金额时为 `nil`。
    static func parsedAmount(from normalizedQuery: String, locale: Locale) -> Decimal? {
        normalizedQuery.isEmpty ? nil : AccountAmountParser.amount(from: normalizedQuery, locale: locale)
    }

    /// 分类图标缺失时使用的通用图标。
    static let fallbackSymbolName = "tag"

    /// 关键词在一段文字里命中的位置，供结果行标出命中的字。
    ///
    /// 使用与搜索相同的匹配规则，保证标出来的正是被搜到的部分。
    ///
    /// - Parameters:
    ///   - query: 用户输入的关键词，首尾空白会被去掉。
    ///   - value: 结果行上显示的分类或备注。
    ///   - locale: 匹配使用的语言环境。
    /// - Returns: 首个命中的范围；关键词为空或没有命中时为 `nil`。
    static func matchRange(of query: String, in value: String, locale: Locale) -> Range<String.Index>? {
        BookkeepingSearchMatcher.matchRange(of: query, in: value, locale: locale)
    }

    /// 按稳定流水 UUID 定向解析详情，不会缺失时降级到其他流水。
    static func detail(
        transactionID: UUID,
        transactions: [AccountTransaction],
        accounts: [Account],
        ledgerCurrencyCode: String,
        calendar sourceCalendar: Calendar = .current,
        locale: Locale = .current,
        catalog: BookkeepingCategoryCatalog = .presets
    ) -> BookkeepingTransactionDetailPresentation? {
        guard let transaction = transactions.first(where: { $0.id == transactionID }) else {
            return nil
        }
        let account = accounts.first(where: { $0.id == transaction.accountID })
        return detail(
            for: transaction,
            account: account,
            accountName: account.flatMap { Account.displayNames(for: accounts, locale: locale)[$0.id] },
            ledgerCurrencyCode: ledgerCurrencyCode,
            calendar: sourceCalendar,
            locale: locale,
            catalog: catalog
        )
    }

    /// 将一笔合法收支流水和当前账户快照转换为只读详情。
    ///
    /// 流水或账户的币种和账本币种不同时只能查看，不能编辑。
    /// - Parameters:
    ///   - accountName: 账户的展示名称，由调用方按全部账户算好（同名账户带尾号，见 `Account.displayNames`）；
    ///     不传时取 `account.localizedName(locale:)`。
    static func detail(
        for transaction: AccountTransaction,
        account: Account?,
        accountName: String? = nil,
        ledgerCurrencyCode: String,
        calendar sourceCalendar: Calendar = .current,
        locale: Locale = .current,
        catalog: BookkeepingCategoryCatalog = .presets
    ) -> BookkeepingTransactionDetailPresentation? {
        let calendar = TransactionDay.gregorianCalendar(
            basedOn: sourceCalendar,
            locale: locale
        )
        guard let date = TransactionDay.date(
            from: transaction.transactionDay,
            calendar: calendar,
            locale: locale
        ),
        let payload = try? transaction.validatedPayload()
        else {
            return nil
        }

        var categoryTitles: [String: String] = [:]
        // 图标只在打开详情时解析，不增加批量搜索的展示计算。
        guard let searchablePayload = searchablePayload(
            from: payload,
            locale: locale,
            catalog: catalog,
            categoryTitles: &categoryTitles
        ),
        let categorySymbolName = payload.categorySymbolName(in: catalog)
        else {
            return nil
        }
        let amount = searchablePayload.amount
        let categoryTitle = searchablePayload.categoryTitle

        let accountState = BookkeepingTransactionAccountState(account: account)
        let resolvedAccountName = accountName ?? account?.localizedName(locale: locale)
        let displayAmount = searchablePayload.entryType == .income ? amount : -amount
        let formattedAmount = displayAmount.formattedCurrency(locale: locale, currencyCode: transaction.currencyCode)
        let formattedDate = BookkeepingDateFormatting.shortDate(date, locale: locale, calendar: calendar)
        let note = sanitizedOptionalText(transaction.note)
        let accountStatus = accountState.localizedTitle(locale: locale)
        let lines = BookkeepingEntryLines(note: note, categoryTitle: categoryTitle)
        let refund = transaction.refund
        let spokenParts = [
            lines.title,
            lines.subtitle,
            formattedAmount,
            refund?.summaryText(locale: locale),
            formattedDate,
            resolvedAccountName,
            accountStatus
        ].compactMap { $0 }

        return BookkeepingTransactionDetailPresentation(
            id: transaction.id,
            title: lines.title,
            entryType: searchablePayload.entryType,
            categoryTitle: categoryTitle,
            categorySymbolName: categorySymbolName,
            formattedAmount: formattedAmount,
            transactionDay: transaction.transactionDay,
            formattedDate: formattedDate,
            accountName: resolvedAccountName,
            accountIcon: account.map { AccountListPresentation.row(for: $0, locale: locale).icon },
            accountState: accountState,
            note: note,
            accessibilityLabel: spokenParts.joined(separator: ", "),
            isRecurring: transaction.recurringRuleID != nil,
            canEdit: accountState == .active
                && account?.acceptsBookkeepingEntries(ledgerCurrencyCode: ledgerCurrencyCode) == true
                && transaction.currencyCode == ledgerCurrencyCode,
            originalAmountText: transaction.foreignAmount.map {
                ExchangeRateFormatting.originalAmountText($0, locale: locale)
            },
            exchangeRateText: transaction.foreignAmount.map {
                ExchangeRateFormatting.rateText(
                    from: $0.currencyCode, to: transaction.currencyCode, rate: $0.rate, locale: locale
                )
            },
            paidAmountText: refund?.paidText(locale: locale),
            refundedAmountText: refund?.refundedText(locale: locale)
        )
    }

    /// 搜索列表与详情共用的收支载荷投影。
    private struct SearchablePayload {
        /// 已校验的正数金额。
        let amount: Decimal

        /// 当前语言环境下的分类名称。
        let categoryTitle: String

        /// 流水的收支方向。
        let entryType: BookkeepingEntryType
    }

    /// 从最近的有效收支记录提取类别，保证每个建议都能通过现有关键词搜索找到结果。
    ///
    /// 按最新在前逐笔查看，凑满 `suggestionLimit` 个不同分类就停；搜索页只交给它最近的一批收支。
    ///
    /// - Parameters:
    ///   - transactions: 要查看的流水，顺序不限。
    ///   - locale: 分类名称使用的语言环境。
    ///   - catalog: 解析分类名称与图标使用的分类目录。
    static func categorySuggestions(
        from transactions: [AccountTransaction],
        locale: Locale,
        catalog: BookkeepingCategoryCatalog
    ) -> [BookkeepingSearchSuggestion] {
        var suggestions: [BookkeepingSearchSuggestion] = []
        var seenTitles: Set<String> = []
        var categoryTitles: [String: String] = [:]
        let orderedTransactions = AccountTransactionOrdering.sorted(transactions) { $0 }
        for transaction in orderedTransactions {
            guard TransactionDay.isValid(transaction.transactionDay),
                  let payload = try? transaction.validatedPayload(),
                  let searchable = searchablePayload(
                      from: payload,
                      locale: locale,
                      catalog: catalog,
                      categoryTitles: &categoryTitles
                  ),
                  seenTitles.insert(searchable.categoryTitle).inserted
            else { continue }
            suggestions.append(
                BookkeepingSearchSuggestion(
                    title: searchable.categoryTitle,
                    symbolName: payload.categorySymbolName(in: catalog) ?? fallbackSymbolName
                )
            )
            if suggestions.count == suggestionLimit { break }
        }
        return suggestions
    }

    /// 将有效收支载荷转换为搜索语义，排除余额调整。
    ///
    /// - Parameters:
    ///   - payload: 已校验的流水载荷。
    ///   - locale: 分类名称使用的语言环境。
    ///   - catalog: 解析分类名称使用的分类目录。
    ///   - categoryTitles: 按分类标识缓存的本地化名称，批量搜索时每个分类只解析一次。
    private static func searchablePayload(
        from payload: AccountTransactionPayload,
        locale: Locale,
        catalog: BookkeepingCategoryCatalog,
        categoryTitles: inout [String: String]
    ) -> SearchablePayload? {
        guard let entry = payload.bookkeepingAmount,
              let categoryID = payload.categoryID
        else {
            return nil
        }
        let categoryTitle: String
        if let cachedTitle = categoryTitles[categoryID] {
            categoryTitle = cachedTitle
        } else if let title = payload.categoryTitle(locale: locale, catalog: catalog) {
            categoryTitles[categoryID] = title
            categoryTitle = title
        } else {
            return nil
        }
        return SearchablePayload(
            amount: entry.amount,
            categoryTitle: categoryTitle,
            entryType: entry.entryType
        )
    }

    /// 将空白可选文本归一为 `nil`，避免脏数据影响匹配和展示。
    static func sanitizedOptionalText(_ value: String?) -> String? {
        guard let value else { return nil }
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}

/// 搜索结果进入详情页后的只读本地化展示数据。
struct BookkeepingTransactionDetailPresentation: Equatable {
    /// 流水稳定标识。
    let id: UUID

    /// 详情主标题：备注，没写备注时为分类名。
    let title: String

    /// 收入与支出方向，供详情明确展示。
    let entryType: BookkeepingEntryType

    /// 当前语言环境下的真实分类名称。
    let categoryTitle: String

    /// 从合法收支载荷解析的分类图标，不通过本地化名称反推类别。
    let categorySymbolName: String

    /// 使用负向金额表示支出的本地化金额。
    let formattedAmount: String

    /// 该流水的 `YYYYMMDD` 业务日。
    let transactionDay: Int

    /// 当前语言环境下的业务日期。
    let formattedDate: String

    /// 账户名称；账户不可用时为空。
    let accountName: String?

    /// 账户名前的小图标，与账户列表同一套规则（品牌图优先，否则用类型图标）；账户已删除时为空。
    let accountIcon: AccountIconPresentation?

    /// 账户当前生命周期状态。
    let accountState: BookkeepingTransactionAccountState

    /// 已清理的可选备注；有值时就是主标题，详情不再单独列一行。
    let note: String?

    /// 包含详情字段和账户状态的播报文本。
    let accessibilityLabel: String

    /// 是否由周期记账自动记入。
    let isRecurring: Bool

    /// 当前账户是否允许编辑与删除流水。
    let canEdit: Bool

    /// 外币记录的原币金额，例如「€20.00」；普通记录为 `nil`。
    var originalAmountText: String? = nil

    /// 外币记录记账时锁定的汇率，例如「1 EUR = 1.0815 USD」；普通记录为 `nil`。
    var exchangeRateText: String? = nil

    /// 有退款时退款之前付的钱，例如「¥100.00」；没有退款时为 `nil`。
    var paidAmountText: String? = nil

    /// 退回来的钱，例如「¥30.00」；没有退款时为 `nil`。
    var refundedAmountText: String? = nil
}
