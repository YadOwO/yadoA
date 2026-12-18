import Foundation

/// 导入账单各页面共用的文案和格式：金额、日期、列名、对照表白话、失败原因、跳过原因、核对结果。
struct BillImportText {
    /// 界面语言。
    let locale: Locale

    /// 把业务日换成日期用的日历。
    let calendar: Calendar

    /// 账本币种。
    let currencyCode: String

    /// 取一条文案。
    func string(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }

    /// 取一条带占位符的文案并填进参数；数字请先用 `count(_:)` 排好再传。
    func format(_ key: String, _ arguments: String...) -> String {
        String(format: string(key), locale: locale, arguments: arguments)
    }

    /// 带千分位的数字。
    func count(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// 账本币种的金额。
    func money(_ amount: Decimal) -> String {
        amount.formattedCurrency(locale: locale, currencyCode: currencyCode)
    }

    /// 一笔账的金额：支出前面写「−」，收入写「+」。
    func signedMoney(_ amount: Decimal, kind: BillImportKind) -> String {
        (kind == .expense ? "−" : "+") + money(amount)
    }

    /// 业务日写成日期，例如「12月31日」；读不出时原样写数字。
    ///
    /// - Parameters:
    ///   - day: `YYYYMMDD`。
    ///   - template: 日期模板，默认月日；带年份用 `yMMMd`。
    func day(_ day: Int, template: String = "MMMd") -> String {
        guard let date = TransactionDay.date(from: day, calendar: calendar) else { return String(day) }
        return BookkeepingDateFormatting.formatter(template: template, locale: locale, calendar: calendar).string(from: date)
    }

    /// 几样东西排成一串：中文用顿号，英文用逗号。
    func list(_ items: [String]) -> String {
        items.joined(separator: string("bill_import.list.separator"))
    }

    /// 几个名字排成一串，最多列 3 个，再多的在后面写「等」。
    func nameList(_ names: [String]) -> String {
        let shown = list(Array(names.prefix(3)))
        return names.count > 3 ? format("bill_import.list.etc", shown) : shown
    }

    // MARK: - 文件和格式

    /// 内置格式的名字，例如「支付宝账单」。
    func formatName(_ format: BillImportBuiltInFormat) -> String {
        switch format {
        case .alipay: string("bill_import.format.alipay")
        case .wechat: string("bill_import.format.wechat")
        }
    }

    /// 表里的一列：有表头写「『交易时间』列」，没有写「第 3 列」。
    func column(_ ref: BillImportColumnRef) -> String {
        if let header = ref.header, !header.isEmpty {
            return format("bill_import.column.named", header)
        }
        return format("bill_import.column.numbered", count(ref.index + 1))
    }

    /// 对照表的一行白话。
    func recipeLine(_ line: BillImportRecipeLine) -> String {
        switch line {
        case let .date(ref, example):
            format("bill_import.recipe.date", column(ref), example)
        case let .signedAmount(ref):
            format("bill_import.recipe.signed", column(ref))
        case let .directedAmount(amount, direction, expenseValue):
            format("bill_import.recipe.directed", column(amount), column(direction), expenseValue)
        case let .splitAmount(expense, income):
            format("bill_import.recipe.split", column(expense), column(income))
        case let .category(ref, categoryCount):
            format("bill_import.recipe.category", column(ref), count(categoryCount))
        case let .merchantCategory(ref):
            format("bill_import.recipe.merchant", column(ref))
        case let .note(refs):
            format("bill_import.recipe.note", list(refs.map { column($0) }))
        case let .leadingRows(rowCount):
            format("bill_import.recipe.leading", count(rowCount))
        case let .skipValues(ref, values):
            format("bill_import.recipe.skip", column(ref), list(values))
        }
    }

    // MARK: - 预览

    /// 核对结果那一行。
    func check(_ check: BillImportCheck) -> String {
        switch check {
        case let .rowsBalanced(dataRows):
            return format("bill_import.check.rows", count(dataRows))
        case let .totalsMatch(dataRows):
            return format("bill_import.check.totals", count(dataRows))
        case let .totalsMismatch(kind, declared, converted):
            let difference = declared > converted ? declared - converted : converted - declared
            let key = kind == .expense ? "bill_import.check.mismatch.expense" : "bill_import.check.mismatch.income"
            return format(key, money(difference), money(declared), money(converted))
        }
    }

    /// 预览里「会新建 N 个分类：宠物、学车、彩票」那一行。
    func newCategoriesLine(_ categories: [BillImportNewCategory]) -> String {
        format("bill_import.preview.newCategories", count(categories.count), nameList(categories.map(\.name)))
    }

    /// 预览里「文件里还有 N 张表没导：转账、汇总」那一行。
    func ignoredSheetsLine(_ names: [String]) -> String {
        format("bill_import.preview.ignoredSheets", count(names.count), nameList(names))
    }

    /// 没认出的原因。
    func failureReason(_ reason: BillImportFailureReason) -> String {
        switch reason {
        case .badDate: string("bill_import.failure.badDate")
        case .futureDate: string("bill_import.failure.futureDate")
        case .tooOldDate: string("bill_import.failure.tooOldDate")
        case .badAmount: string("bill_import.failure.badAmount")
        case .unknownDirection: string("bill_import.failure.unknownDirection")
        case let .foreignCurrency(code): format("bill_import.failure.foreignCurrency", code)
        }
    }

    /// 跳过的原因。
    func skipReason(_ reason: BillImportSkipReason) -> String {
        switch reason {
        case .notIncomeOrExpense: string("bill_import.skip.notIncomeOrExpense")
        case .closed: string("bill_import.skip.closed")
        case .duplicate: string("bill_import.skip.duplicate")
        case .zeroAmount: string("bill_import.skip.zeroAmount")
        case .other: string("bill_import.skip.other")
        }
    }

    /// 预览页上没用上 AI 的说明。
    func notice(_ notice: BillImportNotice) -> String {
        switch notice {
        case .signInForCategories: string("bill_import.notice.signIn")
        case .consentDeclined: string("bill_import.notice.consent")
        case .aiDailyLimit: string("bill_import.notice.dailyLimit")
        case .aiUnavailable: string("bill_import.notice.unavailable")
        }
    }

    /// 用户点了补救之后的结果。
    func revisionOutcome(_ outcome: BillImportRevisionOutcome) -> String {
        switch outcome {
        case let .improved(recovered): format("bill_import.revision.improved", count(recovered))
        case .unchanged: string("bill_import.revision.unchanged")
        case .needsSignIn: string("bill_import.revision.signIn")
        case .dailyLimit: string("bill_import.revision.dailyLimit")
        case .unavailable: string("bill_import.revision.unavailable")
        }
    }

    // MARK: - 失败页

    /// 失败页的标题。
    func errorTitle(_ error: BillImportFlowError) -> String {
        string("bill_import.error.\(Self.errorKey(error)).title")
    }

    /// 失败页的说明：哪一步没成、账本没有变化、下一步做什么。
    func errorMessage(_ error: BillImportFlowError) -> String {
        if error == .tooLarge {
            return format(
                "bill_import.error.tooLarge.message",
                count(BillImportLimits.maxFileBytes / 1024 / 1024),
                count(BillImportLimits.maxRows)
            )
        }
        return string("bill_import.error.\(Self.errorKey(error)).message")
    }

    /// 失败原因对应的文案键中段。
    private static func errorKey(_ error: BillImportFlowError) -> String {
        switch error {
        case .unreadable: "unreadable"
        case .unsupportedType: "unsupportedType"
        case .tooLarge: "tooLarge"
        case .empty: "empty"
        case .notABill: "notABill"
        case .aiDailyLimit: "aiDailyLimit"
        case .aiUnavailable: "aiUnavailable"
        case .consentDeclined: "consentDeclined"
        case .ledgerUnavailable: "ledgerUnavailable"
        }
    }
}
