import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 导出为 Excel：流水换成表格行（转账、外币、不关联账户留空）、时间范围、导出服务写出的文件、导出流程的重试和清理。
@Suite("导出为 Excel", .serialized)
@MainActor
struct ExcelExportTests {
    private let locale = Locale(identifier: "zh-Hans")
    private let cashID = UUID()
    private let usdID = UUID()

    /// 东八区公历。
    private func shanghaiCalendar() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        return calendar
    }

    /// 每个用例独享的输出目录。
    private func makeExportDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "excel-export-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    /// 夹具：现金（人民币）、停用且不计入净资产的美元账户、不关联账户；
    /// 12 月 1 日到 5 日各一笔：支出、记到不关联账户的收入、外币支出、换汇转账、余额调整，插入顺序故意打乱。
    private func makeSeededContainer() throws -> AccountDataContainer {
        let container = try AccountDataContainer.inMemory()
        let context = container.modelContainer.mainContext
        let created = Date(timeIntervalSince1970: 10)

        context.insert(Account(
            id: cashID,
            typeRawValue: AccountType.cash.rawValue,
            templateID: nil,
            name: "现金",
            note: nil,
            lastFourDigits: nil,
            balance: 60,
            currencyCode: "CNY",
            createdAt: created,
            updatedAt: created
        ))
        context.insert(Account(
            id: usdID,
            typeRawValue: AccountType.investment.rawValue,
            templateID: nil,
            name: "USD Wallet",
            note: "旅行用",
            lastFourDigits: nil,
            balance: 100,
            currencyCode: "CNY",
            createdAt: created.addingTimeInterval(1),
            updatedAt: created,
            deactivatedAt: created.addingTimeInterval(2),
            excludedFromNetWorth: true,
            foreignCurrencyCode: "USD"
        ))
        context.insert(Account.makeUnlinked(currencyCode: "CNY", locale: locale, now: created))

        let lunch = try #require(Decimal(string: "38.5"))
        let rate = try #require(Decimal(string: "7.2"))
        let adjustment = try AccountTransaction.validatingBalanceAdjustment(
            id: UUID(), accountID: cashID, balanceBefore: 10, balanceAfter: 60,
            currencyCode: "CNY", transactionDay: 20_261_205, savedAt: Date(timeIntervalSince1970: 500)
        )
        let expense = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: cashID, category: .dining, amount: lunch,
            currencyCode: "CNY", transactionDay: 20_261_201, note: "午饭", savedAt: Date(timeIntervalSince1970: 100)
        )
        let transfer = try AccountTransaction.validatingTransfer(
            id: UUID(), fromAccountID: cashID, toAccountID: usdID, amount: 720, counterpartAmount: 100,
            currencyCode: "CNY", transactionDay: 20_261_204, savedAt: Date(timeIntervalSince1970: 400)
        )
        let income = try AccountTransaction.validatingIncome(
            id: UUID(), accountID: Account.unlinkedID, category: .salary, amount: 100,
            currencyCode: "CNY", transactionDay: 20_261_202, note: "年终奖", savedAt: Date(timeIntervalSince1970: 200)
        )
        let foreign = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: cashID, category: .shopping, amount: 72,
            currencyCode: "CNY", transactionDay: 20_261_203, savedAt: Date(timeIntervalSince1970: 300)
        )
        foreign.setForeignAmount(ForeignAmount(amount: 10, currencyCode: "USD", rate: rate))
        for transaction in [adjustment, expense, transfer, income, foreign] {
            context.insert(transaction)
        }
        try context.save()
        return container
    }

    // MARK: - 表格行

    @Test("明细按日期从早到晚；支出、收入、外币、转账、余额调整各按口径写")
    func mapsEveryKind() throws {
        let container = try makeSeededContainer()
        let service = ExcelExportService(container: container.modelContainer)
        let snapshot = try service.makeSnapshot(range: .all, locale: locale)

        let days = snapshot.entries.map(\.transactionDay)
        let expectedDays: [Int] = [20_261_201, 20_261_202, 20_261_203, 20_261_204, 20_261_205]
        #expect(days == expectedDays)
        let kinds = snapshot.entries.map(\.kind)
        let expectedKinds: [ExcelExportEntryKind] = [.expense, .income, .expense, .transfer, .balanceAdjustment]
        #expect(kinds == expectedKinds)

        let lunch = snapshot.entries[0]
        #expect(lunch.amount == Decimal(string: "38.5"))
        #expect(lunch.currencyCode == "CNY")
        #expect(lunch.accountName == "现金")
        #expect(lunch.categoryTitle == AccountLocalization.string("expense.category.dining", locale: locale))
        #expect(lunch.note == "午饭")
        #expect(lunch.originalAmount == nil)
        #expect(lunch.counterpartAccountName == nil)

        let foreign = snapshot.entries[2]
        #expect(foreign.amount == 72)
        #expect(foreign.currencyCode == "CNY")
        #expect(foreign.originalAmount == 10)
        #expect(foreign.originalCurrencyCode == "USD")

        let transfer = snapshot.entries[3]
        #expect(transfer.amount == 720)
        #expect(transfer.currencyCode == "CNY")
        #expect(transfer.accountName == "现金")
        #expect(transfer.counterpartAccountName == "USD Wallet")
        #expect(transfer.counterpartAmount == 100)
        #expect(transfer.counterpartCurrencyCode == "USD")
        #expect(transfer.categoryTitle == nil)
        #expect(transfer.originalAmount == nil)

        let adjustment = snapshot.entries[4]
        #expect(adjustment.amount == 50)
        #expect(adjustment.currencyCode == "CNY")
        #expect(adjustment.categoryTitle == nil)
    }

    @Test("记到不关联账户的收支，账户格留空，不写它的内部名称；账户表里也没有它")
    func unlinkedAccountIsBlank() throws {
        let container = try makeSeededContainer()
        let service = ExcelExportService(container: container.modelContainer)
        let snapshot = try service.makeSnapshot(range: .all, locale: locale)

        let income = snapshot.entries[1]
        #expect(income.kind == .income)
        #expect(income.accountName == nil)
        #expect(income.categoryTitle == AccountLocalization.string("income.category.salary", locale: locale))
        let cells = ExcelExportWorkbook.cells(for: income, text: ExcelExportText(locale: locale))
        #expect(cells[5] == .empty)

        let unlinkedName = AccountLocalization.string("account.unlinked.name", locale: locale)
        #expect(!snapshot.accounts.contains { $0.name == unlinkedName })
        #expect(!snapshot.entries.contains { $0.accountName == unlinkedName || $0.counterpartAccountName == unlinkedName })
    }

    @Test("账户表按账户页顺序，外币账户写自己的币种，停用和不计入净资产照实写")
    func mapsAccounts() throws {
        let container = try makeSeededContainer()
        let service = ExcelExportService(container: container.modelContainer)
        let snapshot = try service.makeSnapshot(range: .all, locale: locale)

        let names = snapshot.accounts.map(\.name)
        let expectedNames: [String] = ["现金", "USD Wallet"]
        #expect(names == expectedNames)

        let cash = snapshot.accounts[0]
        #expect(cash.typeTitle == AccountType.cash.title(locale: locale))
        #expect(cash.currencyCode == "CNY")
        #expect(cash.balance == 60)
        #expect(cash.countsTowardNetWorth)
        #expect(cash.isActive)

        let usd = snapshot.accounts[1]
        #expect(usd.currencyCode == "USD")
        #expect(usd.balance == 100)
        #expect(!usd.countsTowardNetWorth)
        #expect(!usd.isActive)
        #expect(usd.note == "旅行用")

        let text = ExcelExportText(locale: locale)
        let cells = ExcelExportWorkbook.cells(for: usd, text: text)
        let expectedCells: [XLSXCell] = [
            .text("USD Wallet"),
            .text(AccountType.investment.title(locale: locale)),
            .text("USD"),
            .number(100),
            .text(text.no),
            .text(text.inactive),
            .text("旅行用"),
        ]
        #expect(cells == expectedCells)
    }

    @Test("已停用但没关掉「计入净资产」的账户，账户表也写不计入，和账户页汇总口径一致")
    func deactivatedAccountDoesNotCountTowardNetWorth() {
        let created = Date(timeIntervalSince1970: 10)
        let deactivated = Account(
            id: UUID(),
            typeRawValue: AccountType.cash.rawValue,
            templateID: nil,
            name: "旧钱包",
            note: nil,
            lastFourDigits: nil,
            balance: 20,
            currencyCode: "CNY",
            createdAt: created,
            updatedAt: created,
            deactivatedAt: created.addingTimeInterval(1),
            excludedFromNetWorth: false
        )
        let row = ExcelExportRows.account(deactivated, name: "旧钱包", locale: locale)
        #expect(!row.countsTowardNetWorth)
        #expect(!row.isActive)

        let active = Account(
            id: UUID(),
            typeRawValue: AccountType.cash.rawValue,
            templateID: nil,
            name: "钱包",
            note: nil,
            lastFourDigits: nil,
            balance: 20,
            currencyCode: "CNY",
            createdAt: created,
            updatedAt: created
        )
        let activeRow = ExcelExportRows.account(active, name: "钱包", locale: locale)
        #expect(activeRow.countsTowardNetWorth)
        #expect(activeRow.isActive)
    }

    @Test("找不到的账户写「未知账户」，字段组合损坏的流水不写进表格")
    func unknownAccountAndBrokenRows() throws {
        let orphan = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: UUID(), category: .dining, amount: 5,
            currencyCode: "CNY", transactionDay: 20_261_201
        )
        let row = ExcelExportRows.entry(for: orphan, accounts: [:], catalog: .presets, locale: locale)
        #expect(row?.accountName == AccountLocalization.string("account.transfer.unknown_account", locale: locale))

        let broken = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: cashID, category: .dining, amount: 5,
            currencyCode: "CNY", transactionDay: 20_261_201
        )
        broken.typeRawValue = "somethingNew"
        #expect(ExcelExportRows.entry(for: broken, accounts: [:], catalog: .presets, locale: locale) == nil)
    }

    @Test("明细表一行的各格顺序和表头一致，金额是数字、日期是日期")
    func entryCellsFollowHeaders() throws {
        let text = ExcelExportText(locale: locale)
        #expect(text.entryHeaders.count == ExcelExportWorkbook.entryColumnWidths.count)
        #expect(text.accountHeaders.count == ExcelExportWorkbook.accountColumnWidths.count)

        let row = ExcelExportEntryRow(
            transactionDay: 20_261_204,
            kind: .transfer,
            amount: 720,
            currencyCode: "CNY",
            categoryTitle: nil,
            accountName: "现金",
            counterpartAccountName: "USD Wallet",
            counterpartAmount: 100,
            counterpartCurrencyCode: "USD",
            note: "换汇",
            originalAmount: nil,
            originalCurrencyCode: nil
        )
        let cells = ExcelExportWorkbook.cells(for: row, text: text)
        let expected: [XLSXCell] = [
            .date(20_261_204),
            .text(AccountLocalization.string("excel_export.type.transfer", locale: locale)),
            .number(720),
            .text("CNY"),
            .empty,
            .text("现金"),
            .text("USD Wallet"),
            .text("换汇"),
            .empty,
            .empty,
            .number(100),
            .text("USD"),
            .empty,
        ]
        #expect(cells == expected)
        #expect(cells.count == text.entryHeaders.count)
    }

    // MARK: - 时间范围

    @Test("按范围筛选：只要起止当天之间的记录，数出来的笔数也一样")
    func filtersByRange() throws {
        let container = try makeSeededContainer()
        let service = ExcelExportService(container: container.modelContainer)
        let range = try #require(BookkeepingSearchDateRange(startDay: 20_261_202, endDay: 20_261_204))

        let snapshot = try service.makeSnapshot(range: .days(range), locale: locale)
        let days = snapshot.entries.map(\.transactionDay)
        let expectedDays: [Int] = [20_261_202, 20_261_203, 20_261_204]
        #expect(days == expectedDays)
        // 账户表不跟着范围变
        #expect(snapshot.accounts.count == 2)

        #expect(service.recordCount(in: .days(range)) == 3)
        #expect(service.recordCount(in: .all) == 5)
        let empty = try #require(BookkeepingSearchDateRange(startDay: 20_250_101, endDay: 20_251_231))
        #expect(service.recordCount(in: .days(empty)) == 0)
    }

    @Test("全部 / 今年 / 自定义三个选项换成时间范围；自定义起止颠倒时没有范围")
    func rangeOptions() throws {
        let calendar = try shanghaiCalendar()
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 15, hour: 10)))
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 23)))
        let end = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 1)))

        let all = ExcelExportRangeOption.all.range(today: today, calendar: calendar, customStart: start, customEnd: end)
        #expect(all == ExcelExportRange.all)

        let thisYear = ExcelExportRangeOption.thisYear.range(today: today, calendar: calendar, customStart: start, customEnd: end)
        let wholeYear = try #require(BookkeepingSearchDateRange(startDay: 20_260_101, endDay: 20_261_231))
        #expect(thisYear == ExcelExportRange.days(wholeYear))

        let custom = ExcelExportRangeOption.custom.range(today: today, calendar: calendar, customStart: start, customEnd: end)
        let march = try #require(BookkeepingSearchDateRange(startDay: 20_260_301, endDay: 20_260_331))
        #expect(custom == ExcelExportRange.days(march))

        let reversed = ExcelExportRangeOption.custom.range(today: today, calendar: calendar, customStart: end, customEnd: start)
        #expect(reversed == nil)
    }

    // MARK: - 多账本

    @Test("导出全部账本：多一列写明在哪本，日常的写日常，转账和余额调整留空；没建过小账本时没有这一列")
    func ledgerColumn() throws {
        let container = try makeSeededContainer()
        let service = ExcelExportService(container: container.modelContainer)
        let text = ExcelExportText(locale: locale)
        let plain = try service.makeSnapshot(range: .all, locale: locale)
        #expect(!plain.showsLedgers)
        #expect(!ExcelExportWorkbook.sheets(snapshot: plain, text: text)[0].columns.contains { $0.header == text.ledgerHeader })

        _ = try moveLunchToTrip(in: container)
        let snapshot = try service.makeSnapshot(range: .all, locale: locale)
        let daily = AccountLocalization.string("smallLedger.daily", locale: locale)
        let names = snapshot.entries.map(\.ledgerName)
        let expectedNames: [String?] = ["日本旅行", daily, daily, nil, nil]
        #expect(names == expectedNames)
        #expect(snapshot.accounts.count == 2)

        let sheets = ExcelExportWorkbook.sheets(snapshot: snapshot, text: text)
        #expect(sheets.count == 2)
        let headers = sheets[0].columns.map(\.header)
        #expect(headers.count == text.entryHeaders.count + 1)
        #expect(headers[ExcelExportWorkbook.ledgerColumnIndex] == text.ledgerHeader)
        #expect(sheets[0].rows.allSatisfy { $0.count == headers.count })
        let ledgerCells = sheets[0].rows.map { $0[ExcelExportWorkbook.ledgerColumnIndex] }
        let expectedCells: [XLSXCell] = [.text("日本旅行"), .text(daily), .text(daily), .empty, .empty]
        #expect(ledgerCells == expectedCells)
    }

    @Test("只导一本：只有这本的收支，没有转账、余额调整和账户表，文件名带账本名；时间范围照样管用")
    func singleLedger() async throws {
        let container = try makeSeededContainer()
        let tripID = try moveLunchToTrip(in: container)
        let calendar = try shanghaiCalendar()
        let exportedAt = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9)))
        let service = ExcelExportService(
            container: container.modelContainer, exportDirectory: makeExportDirectory(), now: { exportedAt }
        )
        #expect(service.recordCount(in: .all, ledger: .small(tripID)) == 1)
        #expect(service.recordCount(in: .all, ledger: .daily) == 2)
        #expect(service.recordCount(in: .all, ledger: .small(UUID())) == 0)
        let later = try #require(BookkeepingSearchDateRange(startDay: 20_261_202, endDay: 20_261_231))
        #expect(service.recordCount(in: .days(later), ledger: .small(tripID)) == 0)

        let daily = try service.makeSnapshot(range: .all, ledger: .daily, locale: locale)
        let kinds = daily.entries.map(\.kind)
        let expectedKinds: [ExcelExportEntryKind] = [.income, .expense]
        #expect(kinds == expectedKinds)

        let url = try await service.export(ExcelExportRequest(
            range: .all, ledger: .small(tripID), locale: locale, calendar: calendar
        ))
        #expect(url.lastPathComponent.hasSuffix(" 账单 日本旅行 2026-12-20.xlsx"))
        let archive = try BillImportZipArchive(bytes: Array(try Data(contentsOf: url)))
        let sheets = try BillImportXLSXReader.read(archive, password: nil)
        #expect(sheets.count == 1)
        let rows = try #require(sheets.first?.rows)
        #expect(rows.count == 2)
        #expect(rows.first == ExcelExportText(locale: locale).entryHeaders)
        service.removeExportedFile(at: url)
    }

    /// 建一本「日本旅行」，把 12 月 1 日的午饭放进去。
    private func moveLunchToTrip(in container: AccountDataContainer) throws -> UUID {
        let repository = LocalSmallLedgerRepository(container: container.modelContainer)
        let tripID = try repository.create(name: "日本旅行", countsInMonth: false)
        let transactions = try ModelContext(container.modelContainer).fetch(FetchDescriptor<AccountTransaction>())
        let lunch = try #require(transactions.first { $0.transactionDay == 20_261_201 })
        #expect(try repository.move([lunch.id], to: tripID) == 1)
        return tripID
    }

    // MARK: - 导出服务

    @Test("导出写出 xlsx：文件名带 App 名和日期，两张表读回来行数、表头、不关联账户留空都对")
    func exportWritesWorkbook() async throws {
        let container = try makeSeededContainer()
        let calendar = try shanghaiCalendar()
        let exportedAt = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9)))
        let directory = makeExportDirectory()
        let service = ExcelExportService(container: container.modelContainer, exportDirectory: directory, now: { exportedAt })

        let url = try await service.export(ExcelExportRequest(range: .all, locale: locale, calendar: calendar))
        let appName = AccountLocalization.string("app.name", locale: locale)
        #expect(url.lastPathComponent == "\(appName) 账单 2026-12-20.xlsx")
        #expect(url.deletingLastPathComponent().path == directory.path)

        let archive = try BillImportZipArchive(bytes: Array(try Data(contentsOf: url)))
        let sheets = try BillImportXLSXReader.read(archive, password: nil)
        let text = ExcelExportText(locale: locale)
        let sheetNames = sheets.map { sheet in sheet.name }
        let expectedSheetNames: [String] = [text.entriesSheetName, text.accountsSheetName]
        #expect(sheetNames == expectedSheetNames)

        let entryRows = try #require(sheets.first?.rows)
        #expect(entryRows.count == 6)
        #expect(entryRows.first == text.entryHeaders)
        let firstEntry: [String] = [
            "2026-12-01",
            text.kindTitles[.expense] ?? "",
            "38.5",
            "CNY",
            AccountLocalization.string("expense.category.dining", locale: locale),
            "现金",
            "",
            "午饭",
        ]
        #expect(entryRows[1] == firstEntry)
        // 不关联账户的收入：账户那一格（第 6 列）是空的，备注照写
        let income: [String] = [
            "2026-12-02",
            text.kindTitles[.income] ?? "",
            "100",
            "CNY",
            AccountLocalization.string("income.category.salary", locale: locale),
            "",
            "",
            "年终奖",
        ]
        #expect(entryRows[2] == income)

        let accountRows = try #require(sheets.last?.rows)
        #expect(accountRows.count == 3)
        #expect(accountRows.first == text.accountHeaders)

        service.removeExportedFile(at: url)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("文件名不带路径分隔符，{app} 换成 App 名")
    func fileNameIsLocalized() throws {
        let calendar = try shanghaiCalendar()
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 23)))
        for identifier in ["zh-Hans", "zh-Hant", "en"] {
            let name = ExcelExportService.fileName(exportedAt: date, locale: Locale(identifier: identifier), calendar: calendar)
            #expect(name.hasSuffix(" 2026-01-05.xlsx"), "\(name)")
            #expect(!name.contains("{app}"), "\(name)")
            #expect(!name.contains("/"), "\(name)")
        }
    }

    @Test("开始导出前清扫上次留下的文件")
    func sweepsStaleExports() async throws {
        let container = try makeSeededContainer()
        let directory = makeExportDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stale = directory.appending(path: "stale.xlsx")
        try Data([1, 2, 3]).write(to: stale)

        let service = ExcelExportService(container: container.modelContainer, exportDirectory: directory)
        let url = try await service.export(ExcelExportRequest(range: .all, locale: locale, calendar: try shanghaiCalendar()))
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(FileManager.default.fileExists(atPath: url.path))
        service.removeExportedFile(at: url)
    }

    // MARK: - 导出流程

    @Test("失败后重试用同一次的请求；分享中不能再开始；分享关闭后删掉临时文件")
    func flowRetriesAndCleansUp() async throws {
        let fileURL = URL(fileURLWithPath: "/tmp/excel-export-flow-test.xlsx")
        var requests: [ExcelExportRequest] = []
        var shouldFail = true
        var removedURL: URL?
        let flow = ExcelExportFlow(
            exportAction: { request in
                requests.append(request)
                if shouldFail {
                    shouldFail = false
                    throw ExcelExportError.writeFailed
                }
                return fileURL
            },
            countAction: { _, _ in 3 },
            removeExportedFile: { removedURL = $0 }
        )
        let range = try #require(BookkeepingSearchDateRange(startDay: 20_260_101, endDay: 20_261_231))
        let request = ExcelExportRequest(range: .days(range), locale: locale, calendar: try shanghaiCalendar())

        #expect(flow.recordCount(in: .all) == 3)
        await flow.startExport(request)?.value
        #expect(flow.state == .failed)
        #expect(flow.isFailed)

        await flow.retry()?.value
        #expect(flow.state == .sharing(fileURL))
        #expect(flow.shareItem?.url == fileURL)
        #expect(requests.count == 2)
        #expect(requests.last == request)
        #expect(flow.startExport(request) == nil)

        flow.finishSharing()
        #expect(flow.state == .idle)
        #expect(removedURL == fileURL)
        #expect(flow.retry() == nil)
    }

    @Test("关闭失败提示回到空闲，不再导出")
    func dismissingFailureReturnsToIdle() async throws {
        var calls = 0
        let flow = ExcelExportFlow(
            exportAction: { _ in
                calls += 1
                throw ExcelExportError.readFailed
            },
            countAction: { _, _ in 0 },
            removeExportedFile: { _ in }
        )
        await flow.startExport(ExcelExportRequest(range: .all, locale: locale, calendar: try shanghaiCalendar()))?.value
        #expect(flow.isFailed)
        flow.dismissFailure()
        #expect(flow.state == .idle)
        #expect(calls == 1)
    }
}
