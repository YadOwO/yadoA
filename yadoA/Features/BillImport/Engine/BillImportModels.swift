import Foundation

// 导入其他 App 账单的共用类型。方案见 docs/plans/2026-12-17-001-feat-bill-import-plan.md。
// 和 yado_ai `/v1/yadoa/bill-import/*` 的 JSON 契约一一对应：Codable 的键名就是 JSON 键名，改了两边一起改。

// MARK: - 读出来的表

/// 从账单文件读出来的一张表：每行若干格文字，去掉首尾空白，不做类型转换。
///
/// xlsx 里带日期格式的数字格读成 `yyyy-MM-dd HH:mm:ss` 文字；其他数字按表里显示的样子读成文字。
nonisolated struct BillImportTable: Equatable, Sendable {
    /// 用户选的文件名（压缩包里取表格文件自己的名字），给 AI 和页面看。
    var fileName: String

    /// 全部行，含开头的说明行、表头和结尾的说明行。
    ///
    /// 工作簿里有好几张表头相同的表时，合成一张：第 0 列是工作表名（表头行写「工作表」），原来的列往后挪一列。
    var rows: [[String]]

    /// 有内容、但表头和第一张表不一样、没合进来的工作表名（如「转账」「汇总」），预览里告诉用户没导。
    var ignoredSheets: [String] = []

    /// 最宽一行的格数。
    var columnCount: Int { rows.map(\.count).max() ?? 0 }

    /// 取一格；行号或列号超出范围时返回空字符串。
    ///
    /// - Parameters:
    ///   - row: 行号（0 起）。
    ///   - column: 列号（0 起）。
    func cell(_ row: Int, _ column: Int) -> String {
        guard rows.indices.contains(row), rows[row].indices.contains(column) else { return "" }
        return rows[row][column]
    }
}

/// 读文件失败的原因，页面按它给提示。
nonisolated enum BillImportReadError: Error, Equatable, Sendable {
    /// 打不开或读不出文字。
    case unreadable
    /// 不是 CSV、Excel 或装着它们的压缩包。
    case unsupportedType
    /// 带密码的压缩包，要用户输密码。
    case needsPassword
    /// 压缩包密码不对。
    case wrongPassword
    /// 超过文件大小或行数上限。
    case tooLarge
    /// 读出来没有任何内容。
    case empty
}

// MARK: - 对照表

/// 一笔账是支出还是收入。
nonisolated enum BillImportKind: String, Codable, Equatable, Hashable, Sendable {
    case expense
    case income
}

/// 对照表：怎么把表里的一行变成一笔账。AI 写或内置；手机照着转换，金额从原文件照抄。
///
/// 就是 `POST /v1/yadoa/bill-import/recipe` 的响应。
nonisolated struct BillImportRecipe: Codable, Equatable, Sendable {
    /// 表头所在行（0 起）；没有表头为 nil。
    var headerRow: Int?

    /// 第一行数据（0 起）。之后日期和金额都读不出来的行算说明行，不计数（例如支付宝结尾的说明）。
    var firstDataRow: Int

    /// 日期在哪列、怎么读。
    var date: DateRule

    /// 金额在哪列、正负怎么判断。
    var amount: AmountRule

    /// `amount.mode == .direction` 时按哪列判断收支；也可以只用来跳过「不计收支」。
    var direction: DirectionRule?

    /// 对方分类所在列。
    var categoryColumn: Int?

    /// 商家、交易对方所在列（没有分类列时按它问 AI 定分类，也拼进备注）。
    var merchantColumn: Int?

    /// 拼成备注的列，按顺序用「 · 」连起来。
    var noteColumns: [Int]

    /// 币种所在列；为 nil 时整份按账本币种。
    var currencyColumn: Int?

    /// 交易单号所在列（只用来在文件内辨认，不存进账本）。
    var externalIdColumn: Int?

    /// 满足条件就跳过的行。
    var skipRules: [SkipRule]

    /// 对方的分类对应我们的分类；对不上的不在里面（放「其他」）。
    var categoryMap: [CategoryMapping]

    /// 看不看得出这是账单；false 时其他字段不可信。
    var recognized: Bool

    /// 按「交易类型」这类列补分类和备注，只有内置的微信对照表用；AI 写的对照表没有。
    var typeRules: TypeRules?

    /// 日期列。
    nonisolated struct DateRule: Codable, Equatable, Sendable {
        /// 日期所在列；日期和时间在同一格也用这列。
        var column: Int
        /// 年月日的顺序或数字日期的种类。
        var order: DateOrder
        /// 时间单独一列时的列号。
        var timeColumn: Int?
        /// 同一天只在第一笔写日期、后面几笔日期格空着时为 true：空着的沿用上面最近一行的日期。
        var fillDown: Bool?
    }

    /// 日期怎么读。分隔符、年月日字样、时间部分由手机宽松解析，这里只定顺序。
    nonisolated enum DateOrder: String, Codable, Equatable, Sendable {
        case ymd
        case mdy
        case dmy
        /// Excel 序列号（1900 起算的天数，可带小数表示时间）。
        case excelSerial
        case unixSeconds
        case unixMillis
    }

    /// 金额列。
    nonisolated struct AmountRule: Codable, Equatable, Sendable {
        /// 正负怎么判断。
        var mode: AmountMode
        /// `signed`、`direction` 时金额所在列。
        var column: Int?
        /// `split` 时支出金额所在列。
        var expenseColumn: Int?
        /// `split` 时收入金额所在列。
        var incomeColumn: Int?
        /// `signed` 时负数代表什么；nil 当作支出。
        var negativeIs: BillImportKind?
    }

    /// 金额正负的判断方式。
    nonisolated enum AmountMode: String, Codable, Equatable, Sendable {
        /// 一列带正负。
        case signed
        /// 一列金额，另一列（`direction`）写收支。
        case direction
        /// 支出、收入各一列。
        case split
    }

    /// 写收支的那一列：整格去空白后精确匹配。
    nonisolated struct DirectionRule: Codable, Equatable, Sendable {
        var column: Int
        var expense: [String]
        var income: [String]
        /// 不算收支的取值（例如「不计收支」「/」），这些行跳过。
        var skip: [String]
    }

    /// 某列包含某段文字就跳过。
    nonisolated struct SkipRule: Codable, Equatable, Sendable {
        var column: Int
        var contains: String
        var reason: BillImportSkipReason
    }

    /// 没有分类列的账单（如微信）里，类型列含某段文字的行：类型原文写进备注；给了组名的还按组名查 `categoryMap`，
    /// 不再按商家分组问 AI（例如「微信红包（单发）」归「红包」、「转账-退款」归「退款」）。都不含的照旧按商家分。
    nonisolated struct TypeRules: Codable, Equatable, Sendable {
        /// 类型所在列。
        var column: Int
        /// 按顺序找第一条对上的。
        var rules: [TypeRule]
    }

    /// 类型列含 `contains` 的行归到 `group`；`group` 为 nil 时只把类型写进备注。
    nonisolated struct TypeRule: Codable, Equatable, Sendable {
        var contains: String
        var group: String?
    }

    /// 对方的一个分类对应我们的一个分类。
    nonisolated struct CategoryMapping: Codable, Equatable, Sendable {
        /// 对方的分类名，和表里那格去空白后一致。
        var source: String
        /// 这个分类出现在支出还是收入里。
        var kind: BillImportKind
        /// 我们的分类 key（预置 rawValue 或 `custom.<uuid>`）。
        var target: String
        /// AI 拿不准，页面标「待确认」。
        var uncertain: Bool
    }
}

/// 跳过一行的原因。
nonisolated enum BillImportSkipReason: String, Codable, Equatable, Hashable, Sendable {
    /// 不计收支：转账、理财、还款、充值提现。
    case notIncomeOrExpense
    /// 交易关闭、失败。
    case closed
    /// 账本里已经有同一笔（查重时加，AI 不会给）。
    case duplicate
    /// 金额是 0。
    case zeroAmount
    /// 其他原因。
    case other
}

// MARK: - 转换结果

/// 照对照表转出来的一笔账，还没定分类、没写进账本。
nonisolated struct BillImportCandidate: Equatable, Sendable {
    /// 文件里的行号（0 起）。
    var sourceRow: Int
    /// 业务日 `YYYYMMDD`（见 `TransactionDay`）。
    var day: Int
    /// 一天里的第几分钟，读不出时间为 nil；只用来排顺序。
    var minuteOfDay: Int?
    var kind: BillImportKind
    /// 金额，正数，按原文件照抄的精确十进制。
    var amount: Decimal
    /// 对方的分类名（去空白）；没有分类列时是类型规则给的组名（如「红包」），都没有为 nil。
    var sourceCategory: String?
    /// 商家、交易对方（去空白）。
    var merchant: String?
    /// 拼好的备注，最长 `BillImportLimits.maxNoteLength` 字。
    var note: String
    /// 交易单号。
    var externalID: String?
}

/// 被跳过的一行。
nonisolated struct BillImportSkip: Equatable, Sendable {
    var sourceRow: Int
    var reason: BillImportSkipReason
}

/// 没认出来的原因。
nonisolated enum BillImportFailureReason: Equatable, Sendable {
    /// 日期读不出来。
    case badDate
    /// 日期在今天之后。
    case futureDate
    /// 日期早于 1990 年。
    case tooOldDate
    /// 金额读不出来。
    case badAmount
    /// 看不出是收入还是支出。
    case unknownDirection
    /// 币种和账本不一样（带币种代码或原文）。
    case foreignCurrency(String)
}

/// 没认出来的一行，原样保留给页面看、给 AI 补救。
nonisolated struct BillImportFailure: Equatable, Sendable {
    var sourceRow: Int
    var cells: [String]
    var reason: BillImportFailureReason
}

/// 文件自己写的合计（支付宝开头的「共 X 笔，支出 Y 元」）；写了哪项就核对哪项。
nonisolated struct BillImportDeclaredTotals: Equatable, Sendable {
    var expenseCount: Int?
    var expenseAmount: Decimal?
    var incomeCount: Int?
    var incomeAmount: Decimal?
}

/// 一整份文件的转换结果。`dataRowCount == candidates.count + skipped.count + failures.count`。
nonisolated struct BillImportConversion: Equatable, Sendable {
    var candidates: [BillImportCandidate]
    var skipped: [BillImportSkip]
    var failures: [BillImportFailure]
    /// 从 `firstDataRow` 起算的数据行数（不含结尾说明行）。
    var dataRowCount: Int
}

// MARK: - 内置格式

/// 认得出的内置格式。
nonisolated enum BillImportBuiltInFormat: String, Equatable, Sendable {
    case alipay
    case wechat
}

/// 内置格式认出来的结果。
nonisolated struct BillImportBuiltInMatch: Equatable, Sendable {
    var format: BillImportBuiltInFormat
    /// 内置对照表（支付宝含内置的分类对应）。
    var recipe: BillImportRecipe
    /// 文件开头写的合计，读不到为 nil。
    var declaredTotals: BillImportDeclaredTotals?
    /// 没有分类列、要按商家问 AI 定分类（微信）。
    var needsMerchantCategories: Bool
}

// MARK: - 和服务端的请求

/// 账本里的一个分类，发给 AI 做对应。
nonisolated struct BillImportCategoryOption: Codable, Equatable, Hashable, Sendable {
    /// 流水引用的分类 key。
    var key: String
    /// 当前语言下的显示名。
    var name: String
    var kind: BillImportKind
}

/// 某一列的全部不重复取值。
nonisolated struct BillImportColumnValues: Codable, Equatable, Sendable {
    var column: Int
    var values: [String]
}

/// 补救时带上的一行失败的行。
nonisolated struct BillImportFailedRowSample: Codable, Equatable, Sendable {
    var row: Int
    var cells: [String]
    /// 失败原因的英文代号（`badDate`、`badAmount`…），给 AI 看。
    var reason: String
}

/// 补救时带上的上一次对照表和失败的行。
nonisolated struct BillImportRecipeRevision: Codable, Equatable, Sendable {
    var recipe: BillImportRecipe
    var failedRows: [BillImportFailedRowSample]
}

/// `POST /v1/yadoa/bill-import/recipe` 的请求体。
nonisolated struct BillImportRecipeRequest: Codable, Equatable, Sendable {
    var fileName: String
    /// 文件最前面最多 30 行，每行最多 40 格，每格最多 80 字。
    var rows: [[String]]
    /// 像分类的列的全部不重复取值，最多 12 列，每列 2–60 个值。
    var columnValues: [BillImportColumnValues]
    var categories: [BillImportCategoryOption]
    var ledgerCurrency: String
    var locale: String
    var previous: BillImportRecipeRevision?
}

/// 要 AI 定分类的一个名字。
nonisolated struct BillImportCategorizeItem: Codable, Equatable, Hashable, Sendable {
    /// 商家名或对方分类名，最多 40 字。
    var name: String
    /// 第一次出现时的商品说明，最多 60 字。
    var hint: String?
    var kind: BillImportKind
}

/// `POST /v1/yadoa/bill-import/categorize` 的请求体。
nonisolated struct BillImportCategorizeRequest: Codable, Equatable, Sendable {
    /// 最多 300 个。
    var items: [BillImportCategorizeItem]
    var categories: [BillImportCategoryOption]
    var locale: String
}

/// `POST /v1/yadoa/bill-import/categorize` 的一条结果。
nonisolated struct BillImportCategorizeResult: Codable, Equatable, Sendable {
    var name: String
    var kind: BillImportKind
    var target: String
    var uncertain: Bool
}

/// `POST /v1/yadoa/bill-import/categorize` 的响应体。
nonisolated struct BillImportCategorizeResponse: Codable, Equatable, Sendable {
    var results: [BillImportCategorizeResult]
}

// MARK: - 查重和开始记账日

/// 账本里已有的一笔收支，只带查重要用的字段。
nonisolated struct BillImportExistingEntry: Equatable, Sendable {
    var day: Int
    var kind: BillImportKind
    var amount: Decimal
    var note: String
    /// 保存时间，用来判断是不是在芽豆里现场记的。
    var savedAt: Date
}

/// 和账本对过以后的结果。
nonisolated struct BillImportReconciliation: Equatable, Sendable {
    /// 可以导入的。
    var importable: [BillImportCandidate]
    /// 账本里已经有的。
    var duplicates: [BillImportCandidate]
    /// 业务日在开始记账日当天或之后、默认不导入的（不含已记过的）。
    var afterStart: [BillImportCandidate]
    /// 开始记账日；没有现场记的账为 nil。
    var startDay: Int?
}

// MARK: - 预览

/// 定好分类、可以写进账本的一笔。
nonisolated struct BillImportEntry: Equatable, Sendable {
    var candidate: BillImportCandidate
    /// 我们的分类 key；对不上时是「其他」。要新建分类的这笔也是「其他」，真正的分类以 `newCategoryName` 为准。
    var categoryKey: String
    /// 要新建（或已有同名就直接用）的分类名；不为 nil 时写入账本按它找或建分类，`categoryKey` 不再用。
    var newCategoryName: String? = nil
}

/// 这次导入要新建的一个分类。
nonisolated struct BillImportNewCategory: Equatable, Sendable {
    /// 分类名（已去掉首尾空白，不超过 `BillImportLimits.newCategoryNameLength` 个字）。
    var name: String
    var kind: BillImportKind
    /// 会放进这个分类的笔数。
    var count: Int
}

/// 分类对应页的一行：对方的一个分类（或一个商家）对应我们的哪个分类。
nonisolated struct BillImportCategoryGroup: Equatable, Sendable, Identifiable {
    /// `kind:来源名`，改分类时按它记。
    var id: String { "\(kind.rawValue):\(source)" }
    /// 对方的分类名或商家名；两样都没有时为空字符串。
    var source: String
    var kind: BillImportKind
    /// 这一组有几笔（只算可以导入的）。
    var count: Int
    /// 对应到的分类 key（用户改过的以用户为准）。
    var target: String
    /// AI 拿不准，标「待确认」；用户改过就不再标。
    var isUncertain: Bool
    /// 对不上、放进了「其他」。
    var isFallback: Bool
    /// 对不上时可以按对方的名字新建的分类名；只有文件自带分类列、名字合格、账本里没有同名分类、没被 30 个的上限挡掉时才有。
    /// 用户改成已有分类后仍保留，页面据此给「新建『X』」的选项。
    var newCategoryName: String? = nil
    /// 这一组现在会新建分类（`newCategoryName` 不为 nil，且用户没改成别的分类）。
    var createsNew = false
}

/// 预览最上面那行核对结果。
nonisolated enum BillImportCheck: Equatable, Sendable {
    /// 行数一行不少（文件没写合计时只能核对这个）。
    case rowsBalanced(dataRows: Int)
    /// 行数对上，文件写的合计也对上。
    case totalsMatch(dataRows: Int)
    /// 行数对上，但合计和文件写的不一样；不拦着导入，页面写出差多少。
    case totalsMismatch(kind: BillImportKind, declared: Decimal, converted: Decimal)
}

/// 导入前预览要用的全部数字。
nonisolated struct BillImportPreview: Equatable, Sendable {
    /// 按日期从新到旧排好的、会写进账本的账。
    var entries: [BillImportEntry]
    var expenseTotal: Decimal
    var incomeTotal: Decimal
    /// 最早、最晚的业务日；没有可导入的为 nil。
    var firstDay: Int?
    var lastDay: Int?
    /// 分类对应，待确认的排前面，其余按笔数从多到少。
    var categoryGroups: [BillImportCategoryGroup]
    /// 各种跳过原因的笔数，含已记过的（`duplicate`）。
    var skippedCounts: [BillImportSkipReason: Int]
    /// 没认出来的行。
    var failures: [BillImportFailure]
    /// 开始记账日；没有为 nil。
    var startDay: Int?
    /// 开始记账日当天及以后的笔数（不含已记过的）。
    var afterStartCount: Int
    /// 用户是否选了把开始记账日之后的也导入。
    var includesAfterStart: Bool
    /// 数据行数。
    var dataRowCount: Int
    var check: BillImportCheck
    /// 导入时会新建的分类，笔数多的在前。
    var newCategories: [BillImportNewCategory] = []
}

// MARK: - 对照表的白话说明

/// 表里的一列：有表头时带表头文字，页面显示「『交易时间』列」，没有时显示「第 N 列」。
nonisolated struct BillImportColumnRef: Equatable, Sendable {
    /// 列号（0 起）。
    var index: Int
    /// 表头文字；没有表头或那格是空的为 nil。
    var header: String?
}

/// 认文件那页「对照表」框里的一行白话，页面负责翻成文案。
nonisolated enum BillImportRecipeLine: Equatable, Sendable {
    /// 日期在哪列，带一个文件里的原样例子（如「2024/03/05 12:01」）。
    case date(BillImportColumnRef, example: String)
    /// 金额在一列，带正负。
    case signedAmount(BillImportColumnRef)
    /// 金额在一列，另一列写收支（如「收/支」列写「支出」的记成支出）。
    case directedAmount(amount: BillImportColumnRef, direction: BillImportColumnRef, expenseValue: String)
    /// 支出、收入各一列。
    case splitAmount(expense: BillImportColumnRef, income: BillImportColumnRef)
    /// 分类在哪列、有几个不重复的分类。
    case category(BillImportColumnRef, count: Int)
    /// 没有分类列，按商家定分类。
    case merchantCategory(BillImportColumnRef)
    /// 备注用哪几列。
    case note([BillImportColumnRef])
    /// 开头几行是说明，跳过。
    case leadingRows(count: Int)
    /// 某列写这些的不算收支，跳过（如「不计收支」）。
    case skipValues(BillImportColumnRef, values: [String])
}

// MARK: - 上限

/// 导入的各项上限。
nonisolated enum BillImportLimits {
    /// 文件最大字节数。
    static let maxFileBytes = 30 * 1024 * 1024
    /// 最多多少行。
    static let maxRows = 100_000
    /// 发给 AI 的最前面几行。
    static let sampleRows = 30
    /// 发给 AI 时每行最多几格。
    static let sampleColumns = 40
    /// 发给 AI 时每格最多几个字。
    static let sampleCellLength = 80
    /// 像分类的列最多发几列。
    static let maxValueColumns = 12
    /// 一列不重复取值在这个范围内才算像分类。
    static let valueColumnRange = 2...60
    /// 发给 AI 的取值每个最多几个字。
    static let valueLength = 40
    /// 每次定分类最多几个名字。
    static let categorizeBatch = 300
    /// 一次导入最多问几批分类。
    static let categorizeBatches = 3
    /// 补救最多几次。
    static let maxRevisions = 2
    /// 补救时最多带几行失败的行。
    static let revisionRows = 20
    /// 没认出的比例超过多少自动补救一次。
    static let autoRevisionFailureRatio = 0.1
    /// 备注最长几个字。
    static let maxNoteLength = 60
    /// 保存时间比业务日晚不超过几天算现场记的。
    static let liveEntryMaxLagDays = 2
    /// 撤销保留几天。
    static let undoRetentionDays = 7
    /// 一次导入最多新建几个分类，超过的按笔数留多的，其余放「其他」。
    static let maxNewCategories = 30
    /// 新建分类的名字最长几个字；和 `LocalCategoryRepository.nameLengthLimit` 一致（引擎不能碰主线程的仓库，测试里核对两边相等）。
    static let newCategoryNameLength = 10
}
