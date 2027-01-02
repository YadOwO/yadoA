import Foundation

/// 明细表里一笔记录的类型。
nonisolated enum ExcelExportEntryKind: String, Equatable, Sendable {
    /// 支出。
    case expense

    /// 收入。
    case income

    /// 账户之间的转账。
    case transfer

    /// 直接改账户余额产生的余额调整。
    case balanceAdjustment
}

/// 明细表的一行：从一笔流水读出来、名称已经换成当前语言的值，可以交给后台线程写表格。
///
/// 金额的口径：收支是账本币种的正数金额，类型列说明是支出还是收入；转账是从「账户」转出的正数金额，
/// 按转出账户的币种；余额调整是带正负号的差额（正数是余额变多），按账户的币种。
nonisolated struct ExcelExportEntryRow: Equatable, Sendable {
    /// 业务日 `YYYYMMDD`。
    var transactionDay: Int

    /// 类型。
    var kind: ExcelExportEntryKind

    /// 金额，见类型说明里的口径。
    var amount: Decimal

    /// `amount` 的币种（ISO 4217）。
    var currencyCode: String

    /// 分类名称；转账、余额调整为 nil。
    var categoryTitle: String?

    /// 账户名称；「不关联账户」为 nil，表格里留空。
    var accountName: String?

    /// 转账的转入账户名称；其他类型为 nil。
    var counterpartAccountName: String?

    /// 转账时转入账户收到的金额（换汇时和转出金额不同）；其他类型为 nil。
    var counterpartAmount: Decimal?

    /// `counterpartAmount` 的币种，即转入账户的币种；其他类型为 nil。
    var counterpartCurrencyCode: String?

    /// 备注；没写时为 nil。
    var note: String?

    /// 外币记账的原币金额；普通记录为 nil。
    var originalAmount: Decimal?

    /// 外币记账的原币币种；普通记录为 nil。
    var originalCurrencyCode: String?

    /// 这笔支出退回来的金额，币种和用户填的一致（外币记录是原币）；`amount`、`originalAmount` 已经是退款之后的。没有退款为 nil。
    var refundedAmount: Decimal? = nil

    /// 在哪本账里：小账本的名字或「日常」；没建过小账本、转账和余额调整为 nil。
    var ledgerName: String? = nil
}

/// 账户表的一行。「不关联账户」不出现在账户表里。
nonisolated struct ExcelExportAccountRow: Equatable, Sendable {
    /// 账户展示名称，和明细表里的写法一致。
    var name: String

    /// 账户类型名称；未知类型为空。
    var typeTitle: String

    /// 余额的币种：外币账户是它自己的币种。
    var currencyCode: String

    /// 当前余额；信用卡、负债这类账户是欠款，和账户页显示的数一样。
    var balance: Decimal

    /// 是否计入净资产：和 `Account.countsTowardNetWorth` 同一口径，已停用的账户不计入。
    var countsTowardNetWorth: Bool

    /// 是否还在使用（没有停用）。
    var isActive: Bool

    /// 账户备注；没写时为 nil。
    var note: String?
}

/// 一次导出读出来的全部内容：明细按日期从早到晚，账户按账户页的顺序。
nonisolated struct ExcelExportSnapshot: Equatable, Sendable {
    /// 明细表的行。
    var entries: [ExcelExportEntryRow]

    /// 账户表的行。
    var accounts: [ExcelExportAccountRow]

    /// 明细表要不要「账本」列：建过小账本、又导出全部账本时才有。
    var showsLedgers = false

    /// 要不要附账户表；只导一本时不附。
    var includesAccounts = true
}

/// 表格里要用的全部文字（表名、表头、类型名、是否、状态），按导出时的界面语言取好，可以带到后台线程。
nonisolated struct ExcelExportText: Equatable, Sendable {
    /// 明细表的表名。
    var entriesSheetName: String

    /// 账户表的表名。
    var accountsSheetName: String

    /// 明细表从左到右的表头，和 `ExcelExportWorkbook.entryColumnWidths` 一一对应。
    var entryHeaders: [String]

    /// 「账本」列的表头，写在分类后面。
    var ledgerHeader: String

    /// 账户表从左到右的表头，和 `ExcelExportWorkbook.accountColumnWidths` 一一对应。
    var accountHeaders: [String]

    /// 各类型在「类型」列里的写法。
    var kindTitles: [ExcelExportEntryKind: String]

    /// 「计入净资产」列的「是」。
    var yes: String

    /// 「计入净资产」列的「否」。
    var no: String

    /// 「状态」列的「使用中」。
    var active: String

    /// 「状态」列的「已停用」。
    var inactive: String

    /// 按界面语言取文字。
    ///
    /// - Parameter locale: 应用当前语言。
    init(locale: Locale) {
        func text(_ key: String) -> String {
            AccountLocalization.string(key, locale: locale)
        }
        entriesSheetName = text("excel_export.sheet.entries")
        accountsSheetName = text("excel_export.sheet.accounts")
        entryHeaders = [
            "excel_export.column.date",
            "excel_export.column.type",
            "excel_export.column.amount",
            "excel_export.column.currency",
            "excel_export.column.category",
            "excel_export.column.account",
            "excel_export.column.to_account",
            "excel_export.column.note",
            "excel_export.column.original_amount",
            "excel_export.column.original_currency",
            "excel_export.column.to_amount",
            "excel_export.column.to_currency",
            "excel_export.column.refunded",
        ].map(text)
        ledgerHeader = text("smallLedger.form.title")
        accountHeaders = [
            "excel_export.account_column.name",
            "excel_export.account_column.type",
            "excel_export.account_column.currency",
            "excel_export.account_column.balance",
            "excel_export.account_column.net_worth",
            "excel_export.account_column.status",
            "excel_export.account_column.note",
        ].map(text)
        kindTitles = [
            .expense: text("excel_export.type.expense"),
            .income: text("excel_export.type.income"),
            .transfer: text("excel_export.type.transfer"),
            .balanceAdjustment: text("excel_export.type.balance_adjustment"),
        ]
        yes = text("excel_export.value.yes")
        no = text("excel_export.value.no")
        active = text("excel_export.status.active")
        inactive = text("excel_export.status.inactive")
    }
}

/// 把读出来的明细和账户排成工作表：「明细」和「账户」，只导一本时只有「明细」。纯值计算，在后台线程调用。
nonisolated enum ExcelExportWorkbook {
    /// 明细表各列的宽度：日期、类型、金额、币种、分类、账户、转入账户、备注、原币金额、原币币种、转入金额、转入币种、已退款。
    static let entryColumnWidths: [Double] = [12, 12, 14, 8, 12, 20, 20, 32, 14, 12, 14, 12, 14]

    /// 「账本」列插在明细表的第几列：分类后面。
    static let ledgerColumnIndex = 5

    /// 「账本」列的宽度。
    static let ledgerColumnWidth: Double = 14

    /// 账户表各列的宽度：名称、类型、币种、余额 / 欠款、计入净资产、状态、备注。
    static let accountColumnWidths: [Double] = [24, 12, 8, 16, 12, 10, 32]

    /// 生成整份 xlsx。
    ///
    /// - Parameters:
    ///   - snapshot: 读出来的明细和账户。
    ///   - text: 表格里的文字。
    ///   - modifiedAt: 文件的修改时间。
    ///   - calendar: 换算修改时间用的日历。
    /// - Returns: xlsx 文件的字节。
    /// - Throws: `XLSXWriterError`。
    static func data(
        snapshot: ExcelExportSnapshot,
        text: ExcelExportText,
        modifiedAt: Date,
        calendar: Calendar
    ) throws -> Data {
        try XLSXWriter.workbook(sheets: sheets(snapshot: snapshot, text: text), modifiedAt: modifiedAt, calendar: calendar)
    }

    /// 明细在前（打开时看到的那张），账户在后；只导一本时没有账户。
    static func sheets(snapshot: ExcelExportSnapshot, text: ExcelExportText) -> [XLSXSheet] {
        var entryRows: [[XLSXCell]] = []
        entryRows.reserveCapacity(snapshot.entries.count)
        BackupBatching.forEachChunk(of: snapshot.entries) { chunk in
            for entry in chunk {
                var row = cells(for: entry, text: text)
                if snapshot.showsLedgers { row.insert(textCell(entry.ledgerName), at: ledgerColumnIndex) }
                entryRows.append(row)
            }
        }
        var entryColumns = columns(headers: text.entryHeaders, widths: entryColumnWidths)
        if snapshot.showsLedgers {
            entryColumns.insert(XLSXColumn(header: text.ledgerHeader, width: ledgerColumnWidth), at: ledgerColumnIndex)
        }
        let entriesSheet = XLSXSheet(name: text.entriesSheetName, columns: entryColumns, rows: entryRows)
        guard snapshot.includesAccounts else { return [entriesSheet] }
        return [
            entriesSheet,
            XLSXSheet(
                name: text.accountsSheetName,
                columns: columns(headers: text.accountHeaders, widths: accountColumnWidths),
                rows: snapshot.accounts.map { cells(for: $0, text: text) }
            ),
        ]
    }

    /// 明细表一行的各格，顺序和 `ExcelExportText.entryHeaders` 一致；「账本」列由 `sheets` 另外插进去。
    static func cells(for entry: ExcelExportEntryRow, text: ExcelExportText) -> [XLSXCell] {
        [
            .date(entry.transactionDay),
            .text(text.kindTitles[entry.kind] ?? ""),
            .number(entry.amount),
            .text(entry.currencyCode),
            textCell(entry.categoryTitle),
            textCell(entry.accountName),
            textCell(entry.counterpartAccountName),
            textCell(entry.note),
            numberCell(entry.originalAmount),
            textCell(entry.originalCurrencyCode),
            numberCell(entry.counterpartAmount),
            textCell(entry.counterpartCurrencyCode),
            numberCell(entry.refundedAmount),
        ]
    }

    /// 账户表一行的各格，顺序和 `ExcelExportText.accountHeaders` 一致。
    static func cells(for account: ExcelExportAccountRow, text: ExcelExportText) -> [XLSXCell] {
        [
            .text(account.name),
            textCell(account.typeTitle),
            .text(account.currencyCode),
            .number(account.balance),
            .text(account.countsTowardNetWorth ? text.yes : text.no),
            .text(account.isActive ? text.active : text.inactive),
            textCell(account.note),
        ]
    }

    /// 表头和列宽拼成列；两边个数不同时按少的那边。
    private static func columns(headers: [String], widths: [Double]) -> [XLSXColumn] {
        zip(headers, widths).map { XLSXColumn(header: $0, width: $1) }
    }

    /// 可选文字：nil 或空串是空格。
    private static func textCell(_ value: String?) -> XLSXCell {
        guard let value, !value.isEmpty else { return .empty }
        return .text(value)
    }

    /// 可选金额：nil 是空格。
    private static func numberCell(_ value: Decimal?) -> XLSXCell {
        value.map(XLSXCell.number) ?? .empty
    }
}
