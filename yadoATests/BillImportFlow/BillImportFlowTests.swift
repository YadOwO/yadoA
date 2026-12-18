import Foundation
import Testing
@testable import yadoA

/// 验证导入账单的流程状态机：内置格式不调 AI、不认识的格式调一次、失败多时自动补救且总共最多两次、
/// 没登录和没同意时不调 AI、429 和 AI 暂停时的降级、解压密码、导入成败。引擎、AI、账本都是假的。
@Suite("导入账单流程")
@MainActor
struct BillImportFlowTests {
    private let fileURL = URL(fileURLWithPath: "/tmp/yadoA-bill-import-test.csv")

    // MARK: - 用例

    @Test("支付宝账单按内置格式认，不调 AI，直接出预览；点导入写进账本")
    func builtInFormatSkipsAI() async {
        let engine = FakeBillImportEngine()
        engine.match = Self.match(.alipay, needsMerchantCategories: false)
        engine.conversionFor = { _ in Self.conversion(candidates: 3, failures: 0) }
        let ai = FakeBillImportAI()
        let ledger = FakeBillImportLedger()
        let flow = makeFlow(engine: engine, ai: ai, ledger: ledger)

        await flow.selectFile(fileURL)?.value

        #expect(flow.phase == .preview)
        #expect(flow.progress?.source == .builtIn(.alipay))
        #expect(ai.recipeRequests.isEmpty)
        #expect(ai.categorizeRequests.isEmpty)
        #expect(flow.preview?.entries.count == 3)
        #expect(flow.notice == nil)

        await flow.confirmImport()?.value
        #expect(flow.phase == .done(BillImportUndoInfo(importedAt: FakeBillImportLedger.importedAt, count: 3)))
        #expect(ledger.written.count == 1)
        #expect(ledger.written.first?.count == 3)
    }

    @Test("不认识的格式让 AI 写一次对照表，不带补救内容")
    func unknownFormatCallsRecipeOnce() async {
        let engine = FakeBillImportEngine()
        engine.conversionFor = { _ in Self.conversion(candidates: 5, failures: 0) }
        let ai = FakeBillImportAI()
        ai.recipeResults = [.success(Self.recipe(firstDataRow: 1))]
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value

        #expect(flow.phase == .preview)
        #expect(flow.progress?.source == .ai)
        #expect(ai.recipeRequests.count == 1)
        #expect(ai.recipeRequests.first?.previous == nil)
        #expect(ai.recipeRequests.first?.locale == "zh-Hans")
        #expect(flow.revisionsUsed == 0)
    }

    @Test("没认出的超过一成时自动补救一次，再手动补救一次，之后不能再补救")
    func revisesAutomaticallyOnceAndAtMostTwice() async {
        let engine = FakeBillImportEngine()
        engine.conversionFor = { recipe in
            switch recipe.firstDataRow {
            case 1: Self.conversion(candidates: 6, failures: 4)
            case 2: Self.conversion(candidates: 8, failures: 2)
            default: Self.conversion(candidates: 9, failures: 1)
            }
        }
        let ai = FakeBillImportAI()
        ai.recipeResults = [
            .success(Self.recipe(firstDataRow: 1)),
            .success(Self.recipe(firstDataRow: 2)),
            .success(Self.recipe(firstDataRow: 3)),
        ]
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value

        // 第一次认格式 + 自动补救一次，补救带上旧对照表和失败的行
        #expect(ai.recipeRequests.count == 2)
        let automatic = ai.recipeRequests.last?.previous
        #expect(automatic?.recipe.firstDataRow == 1)
        #expect(automatic?.failedRows.count == 4)
        #expect(automatic?.failedRows.first?.reason == "badAmount")
        #expect(flow.revisionsUsed == 1)
        #expect(flow.preview?.failures.count == 2)
        #expect(flow.canRevise)

        await flow.reviseFailures()?.value

        #expect(ai.recipeRequests.count == 3)
        #expect(flow.revisionOutcome == .improved(recovered: 1))
        #expect(flow.preview?.failures.count == 1)
        #expect(flow.revisionsLeft == 0)
        #expect(!flow.canRevise)
        #expect(flow.reviseFailures() == nil)
        #expect(ai.recipeRequests.count == 3)
    }

    @Test("补救后没认出的没有变少，保留原来的对照表")
    func keepsOriginalRecipeWhenRevisionDoesNotHelp() async {
        let engine = FakeBillImportEngine()
        engine.conversionFor = { _ in Self.conversion(candidates: 8, failures: 2) }
        let ai = FakeBillImportAI()
        ai.recipeResults = [.success(Self.recipe(firstDataRow: 1)), .success(Self.recipe(firstDataRow: 2))]
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value
        // 2/10 超过一成：自动补救了一次，但没有更好
        #expect(ai.recipeRequests.count == 2)
        #expect(flow.preview?.failures.count == 2)
        #expect(engine.lastPreviewInput?.recipe.firstDataRow == 1)
    }

    @Test("内置格式的失败行不自动补救")
    func builtInFormatDoesNotReviseAutomatically() async {
        let engine = FakeBillImportEngine()
        engine.match = Self.match(.alipay, needsMerchantCategories: false)
        engine.conversionFor = { _ in Self.conversion(candidates: 5, failures: 5) }
        let ai = FakeBillImportAI()
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value

        #expect(flow.phase == .preview)
        #expect(ai.recipeRequests.isEmpty)
        #expect(flow.revisionsUsed == 0)
    }

    @Test("没登录：不认识的格式停在要登录，不调 AI")
    func unknownFormatNeedsSignIn() async {
        let engine = FakeBillImportEngine()
        let ai = FakeBillImportAI()
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger(), isSignedIn: false)

        await flow.selectFile(fileURL)?.value

        #expect(flow.phase == .needsSignIn(isExpired: false))
        #expect(ai.recipeRequests.isEmpty)
    }

    @Test("没登录：微信账单照样出预览，分类不问 AI，提示登录后可以自动分类")
    func wechatWithoutSignInFallsBack() async {
        let engine = FakeBillImportEngine()
        engine.match = Self.match(.wechat, needsMerchantCategories: true)
        engine.items = Self.items(count: 4)
        engine.conversionFor = { _ in Self.conversion(candidates: 4, failures: 0) }
        let ai = FakeBillImportAI()
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger(), isSignedIn: false)

        await flow.selectFile(fileURL)?.value

        #expect(flow.phase == .preview)
        #expect(flow.notice == .signInForCategories)
        #expect(ai.categorizeRequests.isEmpty)
        #expect(ai.recipeRequests.isEmpty)
    }

    @Test("微信账单按商家定分类：每批 300 个，一次导入最多 3 批，结果交给预览")
    func categorizesInBatches() async {
        let engine = FakeBillImportEngine()
        engine.match = Self.match(.wechat, needsMerchantCategories: true)
        engine.items = Self.items(count: 950)
        engine.conversionFor = { _ in Self.conversion(candidates: 4, failures: 0) }
        let ai = FakeBillImportAI()
        ai.categorizeResult = .success([
            BillImportCategorizeResult(name: "商家0", kind: .expense, target: "dining", uncertain: false),
        ])
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value

        #expect(flow.phase == .preview)
        let batchSizes: [Int] = ai.categorizeRequests.map { $0.items.count }
        let expected: [Int] = [300, 300, 300]
        #expect(batchSizes == expected)
        #expect(ai.recipeRequests.isEmpty)
        #expect(engine.lastPreviewInput?.categorized.count == 3)
        #expect(flow.notice == nil)
    }

    @Test("认格式遇到 429：停下说今天的次数用完了")
    func recipeDailyLimitStops() async {
        let engine = FakeBillImportEngine()
        let ai = FakeBillImportAI()
        ai.recipeResults = [.failure(.dailyLimit)]
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value

        #expect(flow.phase == .failed(.aiDailyLimit))
        #expect(ai.recipeRequests.count == 1)
    }

    @Test("认格式遇到 401：停在要重新登录")
    func recipeUnauthorizedNeedsSignIn() async {
        let ai = FakeBillImportAI()
        ai.recipeResults = [.failure(.sessionExpired)]
        let flow = makeFlow(engine: FakeBillImportEngine(), ai: ai, ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value

        #expect(flow.phase == .needsSignIn(isExpired: true))
    }

    @Test("AI 暂停时微信账单照样出预览，分类放「其他」并说明 AI 暂时用不了")
    func categorizeUnavailableFallsBack() async {
        let engine = FakeBillImportEngine()
        engine.match = Self.match(.wechat, needsMerchantCategories: true)
        engine.items = Self.items(count: 10)
        engine.conversionFor = { _ in Self.conversion(candidates: 4, failures: 0) }
        let ai = FakeBillImportAI()
        ai.categorizeResult = .failure(.unavailable)
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value

        #expect(flow.phase == .preview)
        #expect(flow.notice == .aiUnavailable)
        #expect(ai.categorizeRequests.count == 1)
        #expect(engine.lastPreviewInput?.categorized.isEmpty == true)
    }

    @Test("AI 说看不出是账单：停下提示")
    func notABillStops() async {
        let ai = FakeBillImportAI()
        ai.recipeResults = [.success(Self.recipe(firstDataRow: 1, recognized: false))]
        let flow = makeFlow(engine: FakeBillImportEngine(), ai: ai, ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value

        #expect(flow.phase == .failed(.notABill))
    }

    @Test("没同意「AI 记账说明」时不调 AI；不同意时不认识的格式停下")
    func consentRequiredBeforeRecipe() async {
        let ai = FakeBillImportAI()
        ai.recipeResults = [.success(Self.recipe(firstDataRow: 1))]
        let flow = makeFlow(engine: FakeBillImportEngine(), ai: ai, ledger: FakeBillImportLedger(), isAIConsented: false)

        await flow.selectFile(fileURL)?.value

        #expect(flow.consentRequest == .recipe)
        #expect(flow.phase == .recognizing)
        #expect(ai.recipeRequests.isEmpty)

        #expect(flow.declineConsent() == nil)
        #expect(flow.consentRequest == nil)
        #expect(flow.phase == .failed(.consentDeclined))
        #expect(ai.recipeRequests.isEmpty)
    }

    @Test("同意「AI 记账说明」后接着让 AI 写对照表")
    func acceptingConsentContinues() async {
        let engine = FakeBillImportEngine()
        engine.conversionFor = { _ in Self.conversion(candidates: 2, failures: 0) }
        let ai = FakeBillImportAI()
        ai.recipeResults = [.success(Self.recipe(firstDataRow: 1))]
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger(), isAIConsented: false)

        await flow.selectFile(fileURL)?.value
        #expect(flow.consentRequest == .recipe)

        await flow.acceptConsent()?.value

        #expect(ai.recipeRequests.count == 1)
        #expect(flow.phase == .preview)
    }

    @Test("微信账单没同意时不问分类；不同意照样出预览，分类放「其他」")
    func consentDeclinedForCategoriesStillPreviews() async {
        let engine = FakeBillImportEngine()
        engine.match = Self.match(.wechat, needsMerchantCategories: true)
        engine.items = Self.items(count: 3)
        engine.conversionFor = { _ in Self.conversion(candidates: 3, failures: 0) }
        let ai = FakeBillImportAI()
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger(), isAIConsented: false)

        await flow.selectFile(fileURL)?.value
        #expect(flow.consentRequest == .categorize)
        #expect(ai.categorizeRequests.isEmpty)

        await flow.declineConsent()?.value

        #expect(flow.phase == .preview)
        #expect(flow.notice == .consentDeclined)
        #expect(ai.categorizeRequests.isEmpty)
    }

    @Test("先不同意、再手动补救并同意：补救后分类问了 AI，预览上不再留着「没同意」的说明")
    func manualRevisionClearsStaleConsentNotice() async {
        let engine = FakeBillImportEngine()
        engine.match = Self.match(.wechat, needsMerchantCategories: true)
        engine.items = Self.items(count: 3)
        engine.conversionFor = { recipe in
            recipe.firstDataRow == 1
                ? Self.conversion(candidates: 3, failures: 2)
                : Self.conversion(candidates: 5, failures: 0)
        }
        let ai = FakeBillImportAI()
        ai.recipeResults = [.success(Self.recipe(firstDataRow: 2))]
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger(), isAIConsented: false)

        await flow.selectFile(fileURL)?.value
        await flow.declineConsent()?.value
        #expect(flow.phase == .preview)
        #expect(flow.notice == .consentDeclined)

        // 补救要先同意说明；同意后补救成功，补问分类
        #expect(flow.reviseFailures() == nil)
        #expect(flow.consentRequest == .revision)
        await flow.acceptConsent()?.value

        #expect(flow.revisionOutcome == .improved(recovered: 2))
        #expect(ai.categorizeRequests.count == 1)
        #expect(flow.notice == nil)
    }

    @Test("自动补救失败留下「AI 暂时用不了」，手动补救成功且没有要补问的名字：预览上的说明清掉")
    func manualRevisionClearsStaleUnavailableNoticeWithoutNewItems() async {
        let engine = FakeBillImportEngine()
        engine.items = Self.items(count: 3)
        engine.conversionFor = { recipe in
            recipe.firstDataRow == 1
                ? Self.conversion(candidates: 6, failures: 4)
                : Self.conversion(candidates: 8, failures: 2)
        }
        let ai = FakeBillImportAI()
        // 第一次认格式成功，自动补救失败，手动补救改好
        ai.recipeResults = [
            .success(Self.recipe(firstDataRow: 1)),
            .failure(.unavailable),
            .success(Self.recipe(firstDataRow: 2)),
        ]
        let flow = makeFlow(engine: engine, ai: ai, ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value
        #expect(flow.phase == .preview)
        #expect(flow.notice == .aiUnavailable)
        // 初次分类已经把名字都问完
        #expect(ai.categorizeRequests.count == 1)

        await flow.reviseFailures()?.value

        #expect(flow.revisionOutcome == .improved(recovered: 2))
        #expect(ai.categorizeRequests.count == 1)
        #expect(flow.notice == nil)
    }

    @Test("带密码的压缩包：先要密码，输错再要一次，输对后接着认")
    func asksForPasswordUntilCorrect() async {
        let engine = FakeBillImportEngine()
        engine.readErrors = [.needsPassword, .wrongPassword]
        engine.match = Self.match(.alipay, needsMerchantCategories: false)
        engine.conversionFor = { _ in Self.conversion(candidates: 1, failures: 0) }
        let flow = makeFlow(engine: engine, ai: FakeBillImportAI(), ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value
        #expect(flow.passwordPrompt == BillImportPasswordPrompt(isRetry: false))

        await flow.submitPassword("111111")?.value
        #expect(flow.passwordPrompt == BillImportPasswordPrompt(isRetry: true))

        await flow.submitPassword("222222")?.value
        #expect(flow.passwordPrompt == nil)
        #expect(flow.phase == .preview)
        let passwords: [String?] = engine.readPasswords
        let expected: [String?] = [nil, "111111", "222222"]
        #expect(passwords == expected)
    }

    @Test("不输密码：回到选文件页")
    func cancellingPasswordReturnsToPicker() async {
        let engine = FakeBillImportEngine()
        engine.readErrors = [.needsPassword]
        let flow = makeFlow(engine: engine, ai: FakeBillImportAI(), ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value
        flow.cancelPassword()

        #expect(flow.phase == .choosingFile)
        #expect(flow.passwordPrompt == nil)
        #expect(flow.progress == nil)
    }

    @Test("文件太大：停在说明页")
    func tooLargeFileFails() async {
        let engine = FakeBillImportEngine()
        engine.readErrors = [.tooLarge]
        let flow = makeFlow(engine: engine, ai: FakeBillImportAI(), ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value

        #expect(flow.phase == .failed(.tooLarge))
    }

    @Test("改分类、切开始记账日开关后按用户的选择重新汇总")
    func overridesAndToggleRebuildPreview() async {
        let engine = FakeBillImportEngine()
        engine.match = Self.match(.alipay, needsMerchantCategories: false)
        engine.conversionFor = { _ in Self.conversion(candidates: 2, failures: 0) }
        let flow = makeFlow(engine: engine, ai: FakeBillImportAI(), ledger: FakeBillImportLedger())
        await flow.selectFile(fileURL)?.value

        await flow.setCategory("dining", for: "expense:美团")?.value
        #expect(engine.lastPreviewInput?.overrides["expense:美团"] == "dining")

        await flow.setIncludesAfterStart(true)?.value
        #expect(engine.lastPreviewInput?.includesAfterStart == true)
        #expect(flow.preview?.includesAfterStart == true)
        #expect(engine.lastPreviewInput?.fallbackKeys[.expense] == BookkeepingCategoryKey.other)
    }

    @Test("改回新建：去掉用户改的那一项再重新汇总；没改过的不动")
    func resetCategoryRemovesOverride() async {
        let engine = FakeBillImportEngine()
        engine.match = Self.match(.alipay, needsMerchantCategories: false)
        engine.conversionFor = { _ in Self.conversion(candidates: 2, failures: 0) }
        let flow = makeFlow(engine: engine, ai: FakeBillImportAI(), ledger: FakeBillImportLedger())
        await flow.selectFile(fileURL)?.value

        #expect(flow.resetCategory(for: "expense:学车") == nil)

        await flow.setCategory("dining", for: "expense:学车")?.value
        #expect(engine.lastPreviewInput?.overrides["expense:学车"] == "dining")

        await flow.resetCategory(for: "expense:学车")?.value
        #expect(engine.lastPreviewInput?.overrides.isEmpty == true)
    }

    @Test("汇总时带上账本的全部分类和界面语言，用来判断新建的分类是不是已有同名的")
    func previewInputCarriesExistingCategories() async {
        let engine = FakeBillImportEngine()
        engine.match = Self.match(.alipay, needsMerchantCategories: false)
        engine.conversionFor = { _ in Self.conversion(candidates: 2, failures: 0) }
        let flow = makeFlow(engine: engine, ai: FakeBillImportAI(), ledger: FakeBillImportLedger())

        await flow.selectFile(fileURL)?.value

        #expect(engine.lastPreviewInput?.existingCategories.contains { $0.key == "dining" } == true)
        #expect(engine.lastPreviewInput?.locale == Locale(identifier: "zh-Hans"))
    }

    @Test("文件里没导的工作表名传到流程里，换文件后清掉")
    func ignoredSheetsReachFlow() async {
        let engine = FakeBillImportEngine()
        engine.match = Self.match(.alipay, needsMerchantCategories: false)
        engine.conversionFor = { _ in Self.conversion(candidates: 2, failures: 0) }
        engine.table.ignoredSheets = ["转账", "汇总"]
        let flow = makeFlow(engine: engine, ai: FakeBillImportAI(), ledger: FakeBillImportLedger())
        #expect(flow.ignoredSheets.isEmpty)

        await flow.selectFile(fileURL)?.value

        #expect(flow.phase == .preview)
        #expect(flow.ignoredSheets == ["转账", "汇总"])

        flow.chooseAnotherFile()
        #expect(flow.ignoredSheets.isEmpty)
    }

    @Test("写进账本失败：回到预览并给出失败原因，没有写入")
    func importFailureReturnsToPreview() async {
        let engine = FakeBillImportEngine()
        engine.match = Self.match(.alipay, needsMerchantCategories: false)
        engine.conversionFor = { _ in Self.conversion(candidates: 2, failures: 0) }
        let ledger = FakeBillImportLedger()
        ledger.writeError = .saveFailed
        let flow = makeFlow(engine: engine, ai: FakeBillImportAI(), ledger: ledger)
        await flow.selectFile(fileURL)?.value

        await flow.confirmImport()?.value

        #expect(flow.phase == .preview)
        #expect(flow.importFailure == .saveFailed)
        #expect(ledger.written.isEmpty)
    }

    @Test("补救的失败行按服务端上限截短：每行 40 格、每格 80 字，最多 20 行")
    func failedRowSamplesAreTruncated() {
        let longCell = String(repeating: "账", count: 120)
        let cells = Array(repeating: longCell, count: 50)
        let failures = (0 ..< 30).map { BillImportFailure(sourceRow: $0, cells: cells, reason: .foreignCurrency("USD")) }

        let samples = BillImportFlow.failedRowSamples(failures)

        #expect(samples.count == BillImportLimits.revisionRows)
        #expect(samples.first?.cells.count == BillImportLimits.sampleColumns)
        #expect(samples.first?.cells.first?.count == BillImportLimits.sampleCellLength)
        #expect(samples.first?.reason == "foreignCurrency")
    }

    // MARK: - 夹具

    /// 用假的引擎、AI 和账本建一个流程；认文件页不停顿。
    private func makeFlow(
        engine: FakeBillImportEngine,
        ai: FakeBillImportAI,
        ledger: FakeBillImportLedger,
        isSignedIn: Bool = true,
        isAIConsented: Bool = true
    ) -> BillImportFlow {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .gmt
        return BillImportFlow(
            engine: engine,
            ai: ai,
            ledger: ledger,
            context: BillImportFlowContext(
                ledgerCurrency: "CNY",
                locale: Locale(identifier: "zh-Hans"),
                calendar: calendar,
                now: { Date(timeIntervalSince1970: 1_734_400_000) },
                isSignedIn: { isSignedIn },
                isAIConsented: { isAIConsented },
                revealPause: .zero
            )
        )
    }

    /// 一份简单的对照表；用 `firstDataRow` 区分是第几次写的。
    static func recipe(firstDataRow: Int, recognized: Bool = true) -> BillImportRecipe {
        BillImportRecipe(
            headerRow: 0,
            firstDataRow: firstDataRow,
            date: BillImportRecipe.DateRule(column: 0, order: .ymd, timeColumn: nil),
            amount: BillImportRecipe.AmountRule(mode: .signed, column: 1, expenseColumn: nil, incomeColumn: nil, negativeIs: .expense),
            direction: nil,
            categoryColumn: nil,
            merchantColumn: nil,
            noteColumns: [],
            currencyColumn: nil,
            externalIdColumn: nil,
            skipRules: [],
            categoryMap: [],
            recognized: recognized
        )
    }

    /// 认出来的内置格式。
    static func match(_ format: BillImportBuiltInFormat, needsMerchantCategories: Bool) -> BillImportBuiltInMatch {
        BillImportBuiltInMatch(
            format: format,
            recipe: recipe(firstDataRow: 1),
            declaredTotals: nil,
            needsMerchantCategories: needsMerchantCategories
        )
    }

    /// 转出来几笔、几行没认出。
    static func conversion(candidates: Int, failures: Int) -> BillImportConversion {
        let converted = (0 ..< candidates).map { index in
            BillImportCandidate(
                sourceRow: index + 1,
                day: 20_241_201,
                minuteOfDay: nil,
                kind: .expense,
                amount: 10,
                sourceCategory: nil,
                merchant: "美团",
                note: "午饭",
                externalID: nil
            )
        }
        let failed = (0 ..< failures).map { index in
            BillImportFailure(sourceRow: candidates + index + 1, cells: ["2024/12/01", "--"], reason: .badAmount)
        }
        return BillImportConversion(
            candidates: converted,
            skipped: [],
            failures: failed,
            dataRowCount: candidates + failures
        )
    }

    /// 要问 AI 的几个商家名。
    static func items(count: Int) -> [BillImportCategorizeItem] {
        (0 ..< count).map { BillImportCategorizeItem(name: "商家\($0)", hint: nil, kind: .expense) }
    }
}

// MARK: - 假实现

/// 假的引擎：表、内置格式、转换结果、要问的名字都由用例指定；对账把转出来的全部当作可以导入。
@MainActor
final class FakeBillImportEngine: BillImportEngine {
    /// 读出来的表。
    var table = BillImportTable(fileName: "bill.csv", rows: [["日期", "金额"], ["2024/12/01", "-10"]])

    /// 依次抛出的读文件错误，抛完后读成功。
    var readErrors: [BillImportReadError] = []

    /// 认出来的内置格式；nil 表示不认识。
    var match: BillImportBuiltInMatch?

    /// 照对照表转出来的结果。
    var conversionFor: (BillImportRecipe) -> BillImportConversion = { _ in
        BillImportConversion(candidates: [], skipped: [], failures: [], dataRowCount: 0)
    }

    /// 要问 AI 的名字。
    var items: [BillImportCategorizeItem] = []

    /// 每次读文件带的密码。
    private(set) var readPasswords: [String?] = []

    /// 最近一次汇总的输入。
    private(set) var lastPreviewInput: BillImportPreviewInput?

    func read(_ url: URL, password: String?) async throws -> BillImportTable {
        readPasswords.append(password)
        if !readErrors.isEmpty {
            throw readErrors.removeFirst()
        }
        return table
    }

    func detect(_ table: BillImportTable) async -> BillImportBuiltInMatch? {
        match
    }

    func recipeRequest(
        for table: BillImportTable,
        categories: [BillImportCategoryOption],
        ledgerCurrency: String,
        locale: String
    ) async -> BillImportRecipeRequest {
        BillImportRecipeRequest(
            fileName: table.fileName,
            rows: Array(table.rows.prefix(BillImportLimits.sampleRows)),
            columnValues: [],
            categories: categories,
            ledgerCurrency: ledgerCurrency,
            locale: locale,
            previous: nil
        )
    }

    func convert(
        _ table: BillImportTable,
        recipe: BillImportRecipe,
        ledgerCurrency: String,
        today: Int
    ) async -> BillImportConversion {
        conversionFor(recipe)
    }

    func categorizeItems(for conversion: BillImportConversion, recipe: BillImportRecipe) async -> [BillImportCategorizeItem] {
        items
    }

    func reconcile(
        _ conversion: BillImportConversion,
        existing: [BillImportExistingEntry],
        calendar: Calendar
    ) async -> BillImportReconciliation {
        BillImportReconciliation(importable: conversion.candidates, duplicates: [], afterStart: [], startDay: nil)
    }

    func preview(_ input: BillImportPreviewInput) async -> BillImportPreview {
        lastPreviewInput = input
        let entries = input.reconciliation.importable.map {
            BillImportEntry(candidate: $0, categoryKey: BookkeepingCategoryKey.other)
        }
        return BillImportPreview(
            entries: entries,
            expenseTotal: 0,
            incomeTotal: 0,
            firstDay: entries.first?.candidate.day,
            lastDay: entries.last?.candidate.day,
            categoryGroups: [],
            skippedCounts: [:],
            failures: input.conversion.failures,
            startDay: nil,
            afterStartCount: 0,
            includesAfterStart: input.includesAfterStart,
            dataRowCount: input.conversion.dataRowCount,
            check: .rowsBalanced(dataRows: input.conversion.dataRowCount)
        )
    }

    func describe(_ recipe: BillImportRecipe, table: BillImportTable) -> [BillImportRecipeLine] {
        []
    }
}

/// 假的 AI：按顺序回对照表，定分类回同一个结果；记下每次请求。
@MainActor
final class FakeBillImportAI: BillImportAIClient {
    /// 依次回的对照表或错误；用完后按暂时用不了。
    var recipeResults: [Result<BillImportRecipe, BillImportAIError>] = []

    /// 每次定分类回的结果。
    var categorizeResult: Result<[BillImportCategorizeResult], BillImportAIError> = .success([])

    /// 收到的认格式请求。
    private(set) var recipeRequests: [BillImportRecipeRequest] = []

    /// 收到的定分类请求。
    private(set) var categorizeRequests: [BillImportCategorizeRequest] = []

    func recipe(_ request: BillImportRecipeRequest) async throws -> BillImportRecipe {
        recipeRequests.append(request)
        guard !recipeResults.isEmpty else { throw BillImportAIError.unavailable }
        return try recipeResults.removeFirst().get()
    }

    func categorize(_ request: BillImportCategorizeRequest) async throws -> [BillImportCategorizeResult] {
        categorizeRequests.append(request)
        return try categorizeResult.get()
    }
}

/// 假的账本：已有的收支由用例指定，写入只记下来。
@MainActor
final class FakeBillImportLedger: BillImportLedgerAccess {
    /// 写入时返回的导入时间。
    static let importedAt = Date(timeIntervalSince1970: 1_734_400_000)

    /// 账本里已有的收支。
    var existing: [BillImportExistingEntry] = []

    /// 设了时写入抛出它。
    var writeError: BillImportWriteError?

    /// 每次写入的账。
    private(set) var written: [[BillImportEntry]] = []

    func categoryOptions(locale: Locale) throws -> [BillImportCategoryOption] {
        [
            BillImportCategoryOption(key: "dining", name: "餐饮", kind: .expense),
            BillImportCategoryOption(key: BookkeepingCategoryKey.other, name: "其他", kind: .expense),
            BillImportCategoryOption(key: BookkeepingCategoryKey.other, name: "其他", kind: .income),
        ]
    }

    func existingEntries() async throws -> [BillImportExistingEntry] {
        existing
    }

    func write(_ entries: [BillImportEntry]) async throws -> BillImportUndoInfo {
        if let writeError { throw writeError }
        written.append(entries)
        return BillImportUndoInfo(importedAt: Self.importedAt, count: entries.count)
    }
}
