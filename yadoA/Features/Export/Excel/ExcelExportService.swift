import Foundation
import SwiftData

/// 导出为 Excel 的时间范围。
enum ExcelExportRange: Equatable, Sendable {
    /// 全部记录。
    case all

    /// 业务日落在这段闭区间里的记录（含起止当天）。
    case days(BookkeepingSearchDateRange)
}

/// 导出弹层上「全部 / 今年 / 自定义」三个选项。
enum ExcelExportRangeOption: String, CaseIterable, Identifiable, Sendable {
    /// 全部记录，默认选这个。
    case all

    /// 今天所在的自然年（1 月 1 日到 12 月 31 日）。
    case thisYear

    /// 自己选起止日期。
    case custom

    /// 使用稳定原始值作为标识。
    var id: String { rawValue }

    /// 选项文字的本地化键。
    var titleKey: String {
        switch self {
        case .all: "excel_export.range.all"
        case .thisYear: "excel_export.range.this_year"
        case .custom: "excel_export.range.custom"
        }
    }

    /// 这个选项对应的时间范围。
    ///
    /// 今年按整年算，提前记下的年内未来日期也算进去，和搜索页的「今年」一致。
    ///
    /// - Parameters:
    ///   - today: 现在。
    ///   - calendar: 提供时区的日历，内部统一按公历。
    ///   - customStart: 自定义的开始日期。
    ///   - customEnd: 自定义的结束日期。
    /// - Returns: 时间范围；日历推算失败或自定义的开始晚于结束时为 nil。
    func range(today: Date, calendar: Calendar, customStart: Date, customEnd: Date) -> ExcelExportRange? {
        switch self {
        case .all:
            return .all
        case .thisYear:
            return BookkeepingSearchTimePreset.thisYear.range(today: today, calendar: calendar).map(ExcelExportRange.days)
        case .custom:
            return BookkeepingSearchDateRange(
                startDay: TransactionDay.encode(customStart, calendar: calendar),
                endDay: TransactionDay.encode(customEnd, calendar: calendar)
            ).map(ExcelExportRange.days)
        }
    }
}

/// 导出哪本账。
enum ExcelExportLedger: Hashable, Sendable {
    /// 所有账本放在一张明细表里；建过小账本时多一列写明每笔在哪本。转账、余额调整也在里面，另附账户表。
    case all

    /// 日常：不在任何小账本里的收支。
    case daily

    /// 一本小账本里的收支。
    case small(UUID)
}

/// 一次导出要的东西：时间范围和表格用的语言、日历。点「导出」那一刻定下来，重试时原样再用。
struct ExcelExportRequest: Equatable {
    /// 时间范围。
    var range: ExcelExportRange

    /// 导出哪本。
    var ledger: ExcelExportLedger = .all

    /// 表头、类型名、账户和分类名称用的语言。
    var locale: Locale

    /// 文件名里的日期、压缩包里的修改时间用的日历。
    var calendar: Calendar
}

/// 导出为 Excel 时的错误；界面只显示一句通用的失败提示。
nonisolated enum ExcelExportError: Error, Equatable {
    /// 读本地数据失败。
    case readFailed

    /// 生成表格失败。
    case encodingFailed

    /// 写临时文件失败。
    case writeFailed
}

/// 把流水和账户读成表格行：账户名称、分类名称按当前语言，「不关联账户」留空。在主线程上访问 SwiftData 模型。
enum ExcelExportRows {
    /// 读流水时要用到的一个账户的信息。
    struct AccountInfo: Equatable {
        /// 表格里写的账户名称；「不关联账户」为 nil。
        let name: String?

        /// 账户余额的币种：外币账户是它自己的币种。转账、余额调整的金额按它记。
        let currencyCode: String
    }

    /// 全部账户（含停用、含「不关联账户」）的名称和币种。
    ///
    /// 名称用 `Account.displayNames(for:locale:)`，同名的银行卡带上尾号，和 App 里各处一致。
    ///
    /// - Parameters:
    ///   - accounts: 本机的全部账户。
    ///   - locale: 名称用的语言。
    /// - Returns: 账户 ID 到信息。
    static func accountInfo(for accounts: [Account], locale: Locale) -> [UUID: AccountInfo] {
        let names = Account.displayNames(for: accounts, locale: locale)
        var result: [UUID: AccountInfo] = [:]
        for account in accounts where result[account.id] == nil {
            result[account.id] = AccountInfo(
                name: account.isUnlinked ? nil : names[account.id],
                currencyCode: account.balanceCurrencyCode
            )
        }
        return result
    }

    /// 一笔流水换成明细表的一行；字段组合损坏的流水返回 nil，不写进表格（和列表里跳过坏行一致）。
    ///
    /// - Parameters:
    ///   - transaction: 流水。
    ///   - accounts: `accountInfo(for:locale:)` 的结果。
    ///   - catalog: 解析分类名称用的分类目录。
    ///   - ledgerNames: 小账本的名字；没建过小账本时是空的，「账本」列不写。
    ///   - locale: 分类名称、「未知账户」、「日常」用的语言。
    /// - Returns: 明细表的一行。
    static func entry(
        for transaction: AccountTransaction,
        accounts: [UUID: AccountInfo],
        catalog: BookkeepingCategoryCatalog,
        ledgerNames: [UUID: String] = [:],
        locale: Locale
    ) -> ExcelExportEntryRow? {
        guard let payload = try? transaction.validatedPayload() else { return nil }
        let account = accounts[transaction.accountID]
        var row = ExcelExportEntryRow(
            transactionDay: transaction.transactionDay,
            kind: .expense,
            amount: 0,
            currencyCode: transaction.currencyCode,
            categoryTitle: nil,
            accountName: accountName(transaction.accountID, in: accounts, locale: locale),
            counterpartAccountName: nil,
            counterpartAmount: nil,
            counterpartCurrencyCode: nil,
            note: transaction.note,
            originalAmount: nil,
            originalCurrencyCode: nil
        )

        switch payload {
        case .expense, .income:
            guard let entry = payload.bookkeepingAmount else { return nil }
            row.kind = entry.entryType == .income ? .income : .expense
            row.amount = entry.amount
            row.categoryTitle = payload.categoryTitle(locale: locale, catalog: catalog)
            row.refundedAmount = transaction.refund?.amount
            if !ledgerNames.isEmpty {
                row.ledgerName = transaction.smallLedgerID.flatMap { ledgerNames[$0] }
                    ?? AccountLocalization.string("smallLedger.daily", locale: locale)
            }
            if let foreign = transaction.foreignAmount {
                row.originalAmount = foreign.amount
                row.originalCurrencyCode = foreign.currencyCode
            }

        case let .transfer(toAccountID, amount):
            row.kind = .transfer
            row.amount = amount
            row.currencyCode = account?.currencyCode ?? transaction.currencyCode
            row.counterpartAccountName = accountName(toAccountID, in: accounts, locale: locale)
            row.counterpartAmount = transaction.transferInAmount(amount)
            row.counterpartCurrencyCode = accounts[toAccountID]?.currencyCode ?? transaction.currencyCode

        case let .balanceAdjustment(_, _, delta):
            row.kind = .balanceAdjustment
            row.amount = delta
            row.currencyCode = account?.currencyCode ?? transaction.currencyCode
        }
        return row
    }

    /// 一个账户换成账户表的一行。
    ///
    /// - Parameters:
    ///   - account: 账户（调用方已排除「不关联账户」）。
    ///   - name: 账户名称，和明细表里的写法一致。
    ///   - locale: 类型名称用的语言。
    static func account(_ account: Account, name: String, locale: Locale) -> ExcelExportAccountRow {
        ExcelExportAccountRow(
            name: name,
            typeTitle: account.accountType?.title(locale: locale) ?? "",
            currencyCode: account.balanceCurrencyCode,
            balance: account.balance,
            countsTowardNetWorth: account.countsTowardNetWorth,
            isActive: account.isActive,
            note: account.note
        )
    }

    /// 表格里写的账户名称：「不关联账户」为 nil（留空），找不到的账户写「未知账户」。
    private static func accountName(_ id: UUID, in accounts: [UUID: AccountInfo], locale: Locale) -> String? {
        if id == Account.unlinkedID { return nil }
        guard let info = accounts[id] else {
            return AccountLocalization.string("account.transfer.unknown_account", locale: locale)
        }
        return info.name
    }
}

/// 串行完成「清扫 → 读取 → 生成表格 → 写临时文件」的 Excel 导出服务。
///
/// 读取要访问 SwiftData 模型，在主线程上用一个新 context 一次读完（单一时间点的数据）；
/// 拼表格、压缩和写盘放到后台线程，几万条记录时界面不卡。导出文件放在 `tmp/excel-exports/`，
/// 和备份导出的目录分开，免得备份那边清扫时删掉正在分享的表格。
@MainActor
final class ExcelExportService {
    /// 应用或测试持有的完整本地财务容器。
    private let container: ModelContainer

    /// 导出文件的输出目录；测试注入隔离目录。
    private let exportDirectory: URL

    /// 导出时间源；测试注入固定时间以得到确定的文件名。
    private let now: () -> Date

    /// 文件系统操作边界。
    private let fileManager: FileManager

    /// 创建导出服务。
    ///
    /// - Parameters:
    ///   - container: 应用或测试持有的完整本地财务容器。
    ///   - exportDirectory: 输出目录；默认 `tmp/excel-exports/`。
    ///   - now: 导出时间源。
    ///   - fileManager: 文件系统操作边界。
    init(
        container: ModelContainer,
        exportDirectory: URL? = nil,
        now: @escaping () -> Date = { .now },
        fileManager: FileManager = .default
    ) {
        self.container = container
        self.exportDirectory = exportDirectory
            ?? FileManager.default.temporaryDirectory
                .appending(path: "excel-exports", directoryHint: .isDirectory)
        self.now = now
        self.fileManager = fileManager
    }

    /// 范围里有几笔记录（收支、转账、余额调整都算）；弹层上的提示和「导出」按钮用它。读不出来时按 0。
    ///
    /// - Parameters:
    ///   - range: 时间范围。
    ///   - ledger: 导出哪本；只选一本时只数收支。
    func recordCount(in range: ExcelExportRange, ledger: ExcelExportLedger = .all) -> Int {
        let context = container.makeManualSaveContext()
        return (try? context.fetchCount(Self.descriptor(for: range, ledger: ledger))) ?? 0
    }

    /// 读出范围里的明细和全部账户；只选一本时不读账户，里面有余额，方便把这本的账发给别人。
    ///
    /// - Parameters:
    ///   - range: 时间范围。
    ///   - ledger: 导出哪本。
    ///   - locale: 名称用的语言。
    /// - Returns: 明细按业务日、保存时间从早到晚；账户按账户页的顺序，不含「不关联账户」。
    /// - Throws: SwiftData 读取失败时原样抛出。
    func makeSnapshot(range: ExcelExportRange, ledger: ExcelExportLedger = .all, locale: Locale) throws -> ExcelExportSnapshot {
        let context = container.makeManualSaveContext()
        let accounts = try context.fetch(FetchDescriptor<Account>())
        let accountInfo = ExcelExportRows.accountInfo(for: accounts, locale: locale)
        let catalog = BookkeepingCategoryCatalog(categories: try context.fetch(FetchDescriptor<BookkeepingCategory>()))

        // 只选一本时每笔都在同一本里，不用写
        let ledgerNames: [UUID: String] = ledger == .all
            ? Dictionary(try context.fetch(FetchDescriptor<SmallLedger>()).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            : [:]

        let transactions = try context.fetch(Self.descriptor(for: range, ledger: ledger))
        var entries: [ExcelExportEntryRow] = []
        entries.reserveCapacity(transactions.count)
        BackupBatching.forEachChunk(of: transactions) { chunk in
            for transaction in chunk {
                if let row = ExcelExportRows.entry(
                    for: transaction, accounts: accountInfo, catalog: catalog, ledgerNames: ledgerNames, locale: locale
                ) {
                    entries.append(row)
                }
            }
        }

        guard ledger == .all else { return ExcelExportSnapshot(entries: entries, accounts: [], includesAccounts: false) }

        let order = AccountDisplayOrder(preference: try context.canonicalBookkeepingPreference())
        let accountRows = order.sorted(accounts.filter { !$0.isUnlinked }).map { account in
            ExcelExportRows.account(
                account,
                name: accountInfo[account.id]?.name ?? account.localizedName(locale: locale),
                locale: locale
            )
        }
        return ExcelExportSnapshot(entries: entries, accounts: accountRows, showsLedgers: !ledgerNames.isEmpty)
    }

    /// 执行一次导出，返回写好的 xlsx 临时文件。
    ///
    /// 开始前先让出一小段时间，让「导出中」的转圈画出来；读取在主线程一次做完，生成和写盘在后台线程。
    ///
    /// - Parameter request: 时间范围、语言和日历。
    /// - Returns: 写好的文件地址。
    /// - Throws: `ExcelExportError`；失败时不留下文件。
    func export(_ request: ExcelExportRequest) async throws -> URL {
        await DataOperationActivity.letInterfaceUpdate()
        sweepStaleExports()
        let exportedAt = now()

        let snapshot: ExcelExportSnapshot
        let ledgerName: String?
        do {
            snapshot = try makeSnapshot(range: request.range, ledger: request.ledger, locale: request.locale)
            ledgerName = try self.ledgerName(of: request.ledger, locale: request.locale)
        } catch {
            throw ExcelExportError.readFailed
        }
        let text = ExcelExportText(locale: request.locale)
        let calendar = request.calendar
        let data: Data
        do {
            data = try await Task.detached(priority: .userInitiated) {
                try ExcelExportWorkbook.data(snapshot: snapshot, text: text, modifiedAt: exportedAt, calendar: calendar)
            }.value
        } catch {
            throw ExcelExportError.encodingFailed
        }

        let fileURL = exportDirectory.appending(
            path: Self.fileName(
                exportedAt: exportedAt, ledgerName: ledgerName, locale: request.locale, calendar: request.calendar
            )
        )
        let directory = exportDirectory
        nonisolated(unsafe) let fileManager = fileManager
        do {
            try await Task.detached(priority: .userInitiated) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: fileURL, options: .atomic)
            }.value
        } catch {
            // 原子写入失败时也清扫可能留下的临时文件
            sweepStaleExports()
            throw ExcelExportError.writeFailed
        }
        return fileURL
    }

    /// 写在文件名里的账本名；导出全部、或那本刚被删掉时为 nil。
    private func ledgerName(of ledger: ExcelExportLedger, locale: Locale) throws -> String? {
        switch ledger {
        case .all: nil
        case .daily: AccountLocalization.string("smallLedger.daily", locale: locale)
        case let .small(id): try container.makeManualSaveContext().smallLedger(id: id)?.name
        }
    }

    /// 删除分享面板关闭后的导出文件；尽力而为，失败不向调用方抛错。
    func removeExportedFile(at url: URL) {
        try? fileManager.removeItem(at: url)
    }

    /// 清扫输出目录里的全部残留文件：分享面板开着时进程被杀，关闭回调没执行，文件会留下来。
    func sweepStaleExports() {
        BackupExportService.removeFiles(in: exportDirectory, fileManager: fileManager)
    }

    /// 范围内流水的查询：业务日、保存时间从早到晚，最后按 UUID，顺序确定。
    ///
    /// - Parameters:
    ///   - range: 时间范围。
    ///   - ledger: 导出哪本；只选一本时只有收支，转账和余额调整不属于哪一本。
    static func descriptor(
        for range: ExcelExportRange,
        ledger: ExcelExportLedger = .all
    ) -> FetchDescriptor<AccountTransaction> {
        let sortBy = [
            SortDescriptor(\AccountTransaction.transactionDay, order: .forward),
            SortDescriptor(\AccountTransaction.savedAt, order: .forward),
            SortDescriptor(\AccountTransaction.id, order: .forward),
        ]
        let (lowerDay, upperDay) = switch range {
        case .all: (Int.min, Int.max)
        case let .days(days): (days.startDay, days.endDay)
        }
        let ledgerID: UUID?
        switch ledger {
        case .all:
            return FetchDescriptor(
                predicate: #Predicate<AccountTransaction> { transaction in
                    transaction.transactionDay >= lowerDay && transaction.transactionDay <= upperDay
                },
                sortBy: sortBy
            )
        case .daily: ledgerID = nil
        case let .small(id): ledgerID = id
        }
        let expenseType = AccountTransactionType.expense.rawValue
        let incomeType = AccountTransactionType.income.rawValue
        return FetchDescriptor(
            predicate: #Predicate<AccountTransaction> { transaction in
                transaction.smallLedgerID == ledgerID
                    && (transaction.typeRawValue == expenseType || transaction.typeRawValue == incomeType)
                    && transaction.transactionDay >= lowerDay && transaction.transactionDay <= upperDay
            },
            sortBy: sortBy
        )
    }

    /// 导出文件名：「{app} 账单 2026-12-20.xlsx」，只导一本时是「{app} 账单 日本旅行 2026-12-20.xlsx」；
    /// 日期按用户时区的公历，数字固定 `yyyy-MM-dd`。
    ///
    /// - Parameters:
    ///   - exportedAt: 导出时间。
    ///   - ledgerName: 只导一本时那本的名字。
    ///   - locale: 文件名文字用的语言。
    ///   - calendar: 取时区用的日历。
    /// - Returns: 带 `.xlsx` 扩展名、不含路径分隔符的文件名。
    static func fileName(exportedAt: Date, ledgerName: String? = nil, locale: Locale, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = TransactionDay.gregorianCalendar(basedOn: calendar)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let base = AccountLocalization.formatted(
            "excel_export.file_name",
            value: [ledgerName, formatter.string(from: exportedAt)].compactMap { $0 }.joined(separator: " "),
            locale: locale
        )
        // 文件名里不能有路径分隔符；冒号在「文件」App 里也显示成斜杠
        let cleaned = base
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(cleaned).xlsx"
    }
}
