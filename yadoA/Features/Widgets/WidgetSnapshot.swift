import Foundation

// 本文件同时编进主 App 和小组件扩展（yadoAWidgets），只能依赖 Foundation 和同样编进两边的 `BudgetToday`，不能引用 App 里的其他类型。

/// 主 App 和小组件扩展共用的 App Group。
///
/// dev 包和线上包是两个 App，各用一个 App Group：取值来自构建设置 `YADO_APP_GROUP`，
/// 由两边 Info.plist 的 `YadoAppGroup` 读出，不在代码里按环境分支。
nonisolated enum WidgetAppGroup {
    /// 当前包的 App Group 标识；Info.plist 没有填时为 nil（例如单元测试宿主以外的环境）。
    static var identifier: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "YadoAppGroup") as? String,
              !value.isEmpty, !value.hasPrefix("$(")
        else { return nil }
        return value
    }

    /// App Group 的共享目录；没有权限或没有配置时为 nil。
    static var containerURL: URL? {
        identifier.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
    }
}

/// App 写给小组件的一份账本摘要：小组件不读账本数据库，只读这份摘要。
///
/// App 在数据变化、设置变化、回到后台时重新生成，内容没变就不写、不刷新小组件。
/// 金额存原始数值，由小组件按 `localeIdentifier` 和 `currencyCode` 格式化；文字（分类名、备注）由 App 按自己的界面语言写好。
nonisolated struct WidgetSnapshot: Codable, Equatable, Sendable {
    /// 当前格式版本；字段不兼容地改动时加一，小组件读到旧版本时当作没有摘要。
    static let currentVersion = 1

    /// 格式版本。
    var version: Int = Self.currentVersion

    /// App 当前的界面语言，小组件的文字和金额格式跟着它走，而不是跟系统语言。
    var localeIdentifier: String

    /// 账本主货币。
    var currencyCode: String

    /// 小组件这一刻是否把金额写成「••••」：手机锁着（系统要求遮住隐私内容）时为真，用面容 ID 解锁后才显示数字。
    ///
    /// 只在小组件渲染时按 `redactionReasons` 设置，不写进摘要文件；App 的应用锁和首页汇总框的眼睛都不影响它。
    var hidesAmounts = false

    /// 账本里有没有记过收支；没有时小组件显示「还没记账」。
    var hasEntries: Bool

    /// 能不能用语音记账；没同意隐私政策（离线模式）时 App 里没有麦克风，小组件改成「记一笔」。
    var isVoiceAvailable: Bool

    /// 生成摘要那天的 `YYYYMMDD`；「今天」的数字只在这一天有效。
    var day: Int

    /// 那一天的支出合计。
    var todayExpense: Decimal

    /// 那一天记了几笔收支。
    var todayCount: Int

    /// 那个月的支出合计。
    var monthExpense: Decimal

    /// 那个月的收入合计。
    var monthIncome: Decimal

    /// 每月总预算；没设时为 nil。旧版本 App 写的摘要里没有这一项，也当作没设。
    var monthlyBudget: Decimal?

    /// `day` 之后、直到下个月底预记流水的按日合计；旧版本 App 写的摘要里为 nil，当作没有。
    var upcoming: [UpcomingDay]?

    /// 最近几笔收支，顺序和首页列表一致。
    var recent: [Entry]

    /// 快捷记一笔用的支出分类：最近用得多的排前面。
    var categories: [Category]

    /// 写进摘要文件的字段；`hidesAmounts` 是小组件渲染时才定的，不存。
    private enum CodingKeys: String, CodingKey {
        case version, localeIdentifier, currencyCode, hasEntries, isVoiceAvailable
        case day, todayExpense, todayCount, monthExpense, monthIncome, monthlyBudget, upcoming, recent, categories
    }

    /// 生成摘要那天所在的 `YYYYMM`。
    var month: Int { day / 100 }

    /// 预记在之后某一天的收支合计。
    nonisolated struct UpcomingDay: Codable, Equatable, Sendable {
        /// 记账日 `YYYYMMDD`。
        let day: Int

        /// 那一天的支出合计。
        let expense: Decimal

        /// 那一天的收入合计。
        let income: Decimal

        /// 那一天记了几笔收支。
        let count: Int
    }

    /// 一笔收支在小组件上的样子。
    nonisolated struct Entry: Codable, Equatable, Sendable, Identifiable {
        /// 流水 UUID，点了打开这一笔的小票。
        let id: UUID

        /// 主行文字：备注，没写备注时为分类名称。
        let title: String

        /// 分类的 SF Symbol 名称。
        let symbolName: String

        /// 带方向的金额：支出为负，收入为正。
        let amount: Decimal

        /// 这一笔的币种。
        let currencyCode: String
    }

    /// 一个可以直接点了记账的支出分类。
    nonisolated struct Category: Codable, Equatable, Sendable, Identifiable {
        /// 分类 key，例如 `dining`。
        let key: String

        /// 分类名称。
        let title: String

        /// 分类的 SF Symbol 名称。
        let symbolName: String

        var id: String { key }
    }

    /// 某一刻该显示的「今天」「本月」数字：摘要之后跨了天或跨了月，改用 `upcoming` 里预记到那一天、那个月的合计，没有则为零。
    ///
    /// 小组件的时间线在零点换一条，App 没有打开过也能按新的一天显示。
    /// - Parameters:
    ///   - date: 要显示的时刻。
    ///   - calendar: 决定时区的日历；内部换成公历。
    /// - Returns: 那一刻的今天和本月数字。
    func figures(at date: Date, calendar: Calendar = .current) -> Figures {
        let displayDay = Self.dayValue(of: date, calendar: calendar)
        let isSameDay = displayDay == day
        let isSameMonth = displayDay / 100 == month
        let upcomingDays = upcoming ?? []
        let upcomingToday = upcomingDays.first { $0.day == displayDay }
        // 同一个月的合计本来就含这个月里预记的流水，只有跨月时才从 upcoming 里加
        let upcomingThisMonth = upcomingDays.filter { $0.day / 100 == displayDay / 100 }
        return Figures(
            day: displayDay,
            todayExpense: isSameDay ? todayExpense : upcomingToday?.expense ?? 0,
            todayCount: isSameDay ? todayCount : upcomingToday?.count ?? 0,
            monthExpense: isSameMonth ? monthExpense : upcomingThisMonth.reduce(Decimal.zero) { $0 + $1.expense },
            monthIncome: isSameMonth ? monthIncome : upcomingThisMonth.reduce(Decimal.zero) { $0 + $1.income }
        )
    }

    /// 某一刻的预算：过了零点今天的额度按剩下的钱重新平分，到了下个月整个从头算，都不用打开 App。
    ///
    /// - Parameter figures: 那一刻的今天和本月数字。
    /// - Returns: 没设每月总预算时为 nil。
    func budget(at figures: Figures) -> BudgetToday? {
        guard let monthlyBudget, monthlyBudget > 0 else { return nil }
        return BudgetToday(
            budget: monthlyBudget,
            spent: figures.monthExpense,
            todaySpent: figures.todayExpense,
            today: figures.day % 100,
            dayCount: BudgetToday.dayCount(ofMonthContaining: figures.day)
        )
    }

    /// 某一刻该显示的数字。
    nonisolated struct Figures: Equatable, Sendable {
        /// 这一刻所在的 `YYYYMMDD`。
        let day: Int

        /// 今天的支出合计。
        let todayExpense: Decimal

        /// 今天记了几笔。
        let todayCount: Int

        /// 本月支出合计。
        let monthExpense: Decimal

        /// 本月收入合计。
        let monthIncome: Decimal

        /// 这一刻的月份（1...12）。
        var monthNumber: Int { day / 100 % 100 }
    }

    /// 按公历把日期编码为 `YYYYMMDD`，与 App 的 `TransactionDay.encode` 一致。
    ///
    /// - Parameters:
    ///   - date: 日期。
    ///   - calendar: 决定时区的日历。
    static func dayValue(of date: Date, calendar: Calendar = .current) -> Int {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let components = gregorian.dateComponents([.year, .month, .day], from: date)
        return (components.year ?? 1970) * 10_000 + (components.month ?? 1) * 100 + (components.day ?? 1)
    }
}

/// 摘要文件的读写：放在 App Group 目录里的一个 JSON 文件。
///
/// 用文件而不是共享的 UserDefaults，小组件不用为 UserDefaults 再声明一项隐私清单理由。
nonisolated enum WidgetSnapshotStore {
    /// 摘要文件名。
    static let fileName = "widget-snapshot.json"

    /// 摘要文件位置；没有 App Group 时为 nil。
    static var fileURL: URL? {
        WidgetAppGroup.containerURL?.appendingPathComponent(fileName)
    }

    /// 读出摘要；没有文件、读不出或版本不对时为 nil。
    ///
    /// - Parameter url: 文件位置，测试时传入临时目录。
    static func read(from url: URL? = fileURL) -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data),
              snapshot.version == WidgetSnapshot.currentVersion
        else { return nil }
        return snapshot
    }

    /// 写入摘要；和文件里已有的一样时不写。
    ///
    /// - Parameters:
    ///   - snapshot: 新的摘要。
    ///   - url: 文件位置，测试时传入临时目录。
    /// - Returns: 真的写了新内容时为 true，调用方据此决定要不要刷新小组件。
    @discardableResult
    static func write(_ snapshot: WidgetSnapshot, to url: URL? = fileURL) throws -> Bool {
        guard let url else { return false }
        if read(from: url) == snapshot { return false }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // 锁屏后小组件仍要能读，保护级别用「首次解锁后」
        try encoder.encode(snapshot).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return true
    }
}

/// 从小组件、控制中心按钮打开 App 后要去的地方。
///
/// 小组件用 `widgetURL` / `Link` 带上 URL，App 在 `onOpenURL` 里解析；URL 只在 App 自己和它的小组件之间传，
/// 没有注册成对外的 URL scheme。
nonisolated enum WidgetLink: Equatable, Hashable, Sendable {
    /// 记账页。
    case home

    /// 回到记账页，指一下麦克风：按住说话。
    case voice

    /// 打开记一笔；带分类 key 时分类已选好、直接输金额。
    case newEntry(categoryKey: String?)

    /// 打开这一笔的小票。
    case entry(UUID)

    /// 打开预算页；没设过预算时进去就是定预算。
    case budget

    /// URL 的 scheme。
    static let scheme = "yadoa-widget"

    /// 带到小组件上的 URL。
    var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .home:
            components.host = "home"
        case .voice:
            components.host = "voice"
        case let .newEntry(categoryKey):
            components.host = "new"
            if let categoryKey {
                components.queryItems = [URLQueryItem(name: "category", value: categoryKey)]
            }
        case let .entry(id):
            components.host = "entry"
            components.path = "/" + id.uuidString
        case .budget:
            components.host = "budget"
        }
        // 上面每种情况都只拼出合法的 URL；万一失败退回记账页
        return components.url ?? URL(string: "\(Self.scheme)://home")!
    }

    /// 解析小组件带来的 URL；不是小组件的 URL 时为 nil。
    ///
    /// - Parameter url: 打开 App 时收到的 URL。
    init?(url: URL) {
        guard url.scheme == Self.scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        switch components.host {
        case "home":
            self = .home
        case "voice":
            self = .voice
        case "new":
            let key = components.queryItems?.first { $0.name == "category" }?.value
            self = .newEntry(categoryKey: key.flatMap { $0.isEmpty ? nil : $0 })
        case "entry":
            let idText = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let id = UUID(uuidString: idText) else { return nil }
            self = .entry(id)
        case "budget":
            self = .budget
        default:
            return nil
        }
    }
}

/// 控制中心按钮的动作万一在小组件进程里执行（而不是在 App 里）时，先把要去的地方记在 App Group 里，
/// App 回到前台时取走。
nonisolated enum WidgetPendingLink {
    /// 文件名。
    static let fileName = "widget-pending-link.json"

    /// 超过这么久没被取走就作废，免得很久以后打开 App 突然跳走。
    static let lifetime: TimeInterval = 60

    /// 文件里存的内容。
    private nonisolated struct Record: Codable {
        let url: URL
        let createdAt: Date
    }

    /// 文件位置；没有 App Group 时为 nil。
    static var fileURL: URL? {
        WidgetAppGroup.containerURL?.appendingPathComponent(fileName)
    }

    /// 记下要去的地方。
    ///
    /// - Parameters:
    ///   - link: 要去的地方。
    ///   - now: 当前时间。
    ///   - url: 文件位置，测试时传入临时目录。
    static func save(_ link: WidgetLink, now: Date = .now, to url: URL? = fileURL) {
        guard let url, let data = try? JSONEncoder().encode(Record(url: link.url, createdAt: now)) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// 取走记下的地方，取完删掉文件；没有或已过期时为 nil。
    ///
    /// - Parameters:
    ///   - now: 当前时间。
    ///   - url: 文件位置，测试时传入临时目录。
    static func take(now: Date = .now, from url: URL? = fileURL) -> WidgetLink? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.removeItem(at: url)
        guard let record = try? JSONDecoder().decode(Record.self, from: data),
              now.timeIntervalSince(record.createdAt) <= lifetime,
              now >= record.createdAt.addingTimeInterval(-5)
        else { return nil }
        return WidgetLink(url: record.url)
    }
}
