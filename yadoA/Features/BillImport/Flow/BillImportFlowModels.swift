import Foundation

/// 导入流程现在停在哪一页。
enum BillImportPhase: Equatable {
    /// 选文件页。
    case choosingFile

    /// 认文件页：读文件、认格式、转换、核对一步步往下走。
    case recognizing

    /// 不认识的格式要 AI 认，但没登录或登录过期；`isExpired` 为真时是登录过期。
    case needsSignIn(isExpired: Bool)

    /// 没走下去，停在说明页，可以重新选文件。
    case failed(BillImportFlowError)

    /// 预览页：看总数、改分类、决定导入。
    case preview

    /// 正在写进账本。
    case importing

    /// 导入好了。
    case done(BillImportUndoInfo)
}

/// 流程没走下去的原因，说明页按它写哪一步没成、下一步做什么。
enum BillImportFlowError: Error, Equatable {
    /// 文件打不开或读不出文字。
    case unreadable

    /// 不是 CSV、Excel 或装着它们的压缩包。
    case unsupportedType

    /// 超过文件大小或行数上限。
    case tooLarge

    /// 文件里没有内容。
    case empty

    /// AI 看了说这不像账单。
    case notABill

    /// 不认识的格式，今天用 AI 认账单的次数用完了。
    case aiDailyLimit

    /// 不认识的格式，AI 暂时用不了。
    case aiUnavailable

    /// 不认识的格式，用户没同意「AI 记账说明」。
    case consentDeclined

    /// 读账本里已有的收支失败，没法查重。
    case ledgerUnavailable

    /// 读文件失败的原因换成流程的原因；要密码的两种由流程单独处理，不会走到这里。
    ///
    /// - Parameter error: 读文件抛出的错误。
    init(readError error: BillImportReadError) {
        switch error {
        case .unsupportedType: self = .unsupportedType
        case .tooLarge: self = .tooLarge
        case .empty: self = .empty
        case .unreadable, .needsPassword, .wrongPassword: self = .unreadable
        }
    }
}

/// 认文件页上一步的状态。
enum BillImportStepState: Equatable {
    /// 还没轮到。
    case waiting

    /// 正在做。
    case running

    /// 做完了。
    case done
}

/// 对照表是哪来的。
enum BillImportRecipeSource: Equatable {
    /// 内置的微信、支付宝对照表。
    case builtIn(BillImportBuiltInFormat)

    /// AI 看了文件开头写的。
    case ai
}

/// 认文件页要显示的全部进度。
struct BillImportProgress: Equatable {
    /// 文件名。
    var fileName: String

    /// 读出来几行；还没读出来为 nil。
    var rowCount: Int?

    /// 最宽一行几格；还没读出来为 nil。
    var columnCount: Int?

    /// 读出文件。
    var read: BillImportStepState = .running

    /// 认格式（内置或 AI 写对照表）。
    var recognize: BillImportStepState = .waiting

    /// 照对照表转换。
    var convert: BillImportStepState = .waiting

    /// 核对行数、合计和账本里已有的。
    var check: BillImportStepState = .waiting

    /// 对照表的来源；还没认出来为 nil。
    var source: BillImportRecipeSource?

    /// 对照表的白话说明；AI 写的才显示。
    var recipeLines: [BillImportRecipeLine] = []

    /// 新开一份进度：只知道文件名，正在读。
    ///
    /// - Parameter fileName: 文件名。
    init(fileName: String) {
        self.fileName = fileName
    }
}

/// 要输解压密码时的提示。
struct BillImportPasswordPrompt: Equatable {
    /// 上一次输的密码不对。
    var isRetry: Bool
}

/// 要先同意「AI 记账说明」才能接着做的那一步。
enum BillImportConsentPurpose: Equatable {
    /// 不认识的格式要 AI 写对照表。
    case recipe

    /// 要 AI 按商家或对方分类定分类。
    case categorize

    /// 用户点了「让 AI 再看看这几行」。
    case revision
}

/// 预览页上的一句说明：这次没用上 AI，对不上的分类放进了「其他」，或自动补救没成。
enum BillImportNotice: Equatable {
    /// 没登录，分类先放「其他」；登录后再导入可以按商家自动分类。
    case signInForCategories

    /// 没同意「AI 记账说明」，分类先放「其他」。
    case consentDeclined

    /// 今天用 AI 认账单的次数用完了。
    case aiDailyLimit

    /// AI 暂时用不了。
    case aiUnavailable
}

/// 点「让 AI 再看看这几行」之后的结果，没认出页上显示一行。
enum BillImportRevisionOutcome: Equatable {
    /// AI 改了对照表，又多认出了这么多笔。
    case improved(recovered: Int)

    /// AI 改过以后没有更好，保留原来的对照表。
    case unchanged

    /// 要登录才能让 AI 看。
    case needsSignIn

    /// 今天用 AI 认账单的次数用完了。
    case dailyLimit

    /// AI 暂时用不了。
    case unavailable
}

/// 流程运行时读的外部情况：账本币种、语言、日历、登录和同意状态。
struct BillImportFlowContext {
    /// 账本币种。
    var ledgerCurrency: String

    /// 界面语言，用来写分类名和告诉 AI 用哪种语言。
    var locale: Locale

    /// 算今天、开始记账日用的日历（用户的时区）。
    var calendar: Calendar

    /// 当前时间。
    var now: () -> Date = { .now }

    /// 是否已登录芽豆账号。
    var isSignedIn: () -> Bool

    /// 当前账号是否已同意「AI 记账说明」。
    var isAIConsented: () -> Bool

    /// 认文件页做完后停一下再翻到预览，让人看到每一步都打了勾；测试传 0。
    var revealPause: Duration = .milliseconds(450)

    /// 发给 AI 的语言代码：`zh-Hans`、`zh-Hant` 或 `en`。
    var languageTag: String {
        Self.languageTag(for: locale)
    }

    /// 由语言环境得出发给 AI 的语言代码；中文按简繁区分，其他语言一律英文。
    ///
    /// - Parameter locale: 界面语言。
    /// - Returns: `zh-Hans`、`zh-Hant` 或 `en`。
    static func languageTag(for locale: Locale) -> String {
        guard locale.language.languageCode == .chinese else { return "en" }
        return locale.isTraditionalChinese ? "zh-Hant" : "zh-Hans"
    }
}
