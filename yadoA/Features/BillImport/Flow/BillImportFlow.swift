import Foundation
import Observation

/// 导入其他 App 账单的流程状态机：选文件 → 读文件（可能要密码）→ 认格式（内置或 AI）→ 转换（失败多时自动补救一次）
/// → 定分类（要时问 AI）→ 和账本对一遍 → 预览 → 写进账本。
///
/// 只在主线程上编排，读文件、转换、查重、汇总由引擎放到后台。AI 只在三处调用：不认识的格式写对照表、
/// 没有对应的名字定分类、补救（自动一次，加上用户点的，总共最多两次）；每次调用前先看登录和「AI 记账说明」同意。
/// 任何一步都能关掉：关掉后进行中的步骤结果作废，写进账本只发生在用户点「导入」以后。
@MainActor
@Observable
final class BillImportFlow: Identifiable {
    /// 每次打开导入弹层一个新流程，弹层按它呈现。
    let id = UUID()

    /// 现在停在哪一页。
    private(set) var phase: BillImportPhase = .choosingFile

    /// 认文件页的进度；还没选文件时为 nil。
    private(set) var progress: BillImportProgress?

    /// 要输解压密码时非 nil，页面弹出输入框。
    private(set) var passwordPrompt: BillImportPasswordPrompt?

    /// 要先同意「AI 记账说明」时非 nil，页面弹出说明；流程停在这里等用户选。
    private(set) var consentRequest: BillImportConsentPurpose?

    /// 预览要用的全部数字；还没算出来时为 nil。
    private(set) var preview: BillImportPreview?

    /// 文件里有内容、但表头和第一张表不一样没导的工作表名；预览页写一句告诉用户。
    private(set) var ignoredSheets: [String] = []

    /// 预览页上的一句说明（没用上 AI 的原因）。
    private(set) var notice: BillImportNotice?

    /// 正在让 AI 再看没认出的行。
    private(set) var isRevising = false

    /// 改分类、切开关后正在重新汇总；这期间不能点导入。
    private(set) var isRebuildingPreview = false

    /// 已经补救了几次（自动的也算）。
    private(set) var revisionsUsed = 0

    /// 用户点「让 AI 再看看这几行」之后的结果。
    private(set) var revisionOutcome: BillImportRevisionOutcome?

    /// 写进账本失败的原因；非 nil 时页面弹失败提示。
    private(set) var importFailure: BillImportWriteError?

    // MARK: 依赖

    /// 读文件、转换、查重、汇总。
    private let engine: any BillImportEngine

    /// 调 AI 的两个接口。
    private let ai: any BillImportAIClient

    /// 读写账本。
    private let ledger: any BillImportLedgerAccess

    /// 账本币种、语言、日历、登录和同意状态。
    private let context: BillImportFlowContext

    // MARK: 中间结果

    /// 用户选的文件。
    @ObservationIgnored private var fileURL: URL?

    /// 用户输的解压密码。
    @ObservationIgnored private var password: String?

    /// 读出来的表。
    @ObservationIgnored private var table: BillImportTable?

    /// 认出来的内置格式；AI 认的为 nil。
    @ObservationIgnored private var builtIn: BillImportBuiltInMatch?

    /// 现在用的对照表。
    @ObservationIgnored private var recipe: BillImportRecipe?

    /// 照现在的对照表转出来的结果。
    @ObservationIgnored private var conversion: BillImportConversion?

    /// 和账本对过的结果。
    @ObservationIgnored private var reconciliation: BillImportReconciliation?

    /// AI 定好的分类，几批合在一起。
    @ObservationIgnored private var categorized: [BillImportCategorizeResult] = []

    /// 已经问过 AI 的名字（`收支:名字`），补救后再问时跳过。
    @ObservationIgnored private var askedCategoryNames: Set<String> = []

    /// 这次导入已经问了几批分类。
    @ObservationIgnored private var categorizeBatchesUsed = 0

    /// 账本的分类，发给 AI；第一次用到时读。
    @ObservationIgnored private var categoryOptions: [BillImportCategoryOption]?

    /// 账本的全部分类（不限个数），判断新建的分类是不是已有同名的；第一次汇总时读。
    @ObservationIgnored private var allCategoryOptions: [BillImportCategoryOption]?

    /// 用户在分类页改的，键是 `BillImportCategoryGroup.id`。
    @ObservationIgnored private var overrides: [String: String] = [:]

    /// 用户选了把开始记账日之后的也导入。
    @ObservationIgnored private var includesAfterStart = false

    /// 在这个流程里点过「同意并继续」：即使同意没能记进本机，这次导入也不再问。
    @ObservationIgnored private var didConsentInFlow = false

    /// 每次重新汇总加一，只采用最新一次的结果。
    @ObservationIgnored private var previewGeneration = 0

    /// 正在跑的主流程任务。
    @ObservationIgnored private var task: Task<Void, Never>?

    /// 正在跑的重新汇总任务。
    @ObservationIgnored private var previewTask: Task<Void, Never>?

    /// 创建流程。
    ///
    /// - Parameters:
    ///   - engine: 读文件、转换、查重、汇总；生产用 `BillImportLiveEngine`。
    ///   - ai: 调 AI 的接口；生产用 `BillImportAPI`。
    ///   - ledger: 读写账本；生产用 `BillImportLedgerStore`。
    ///   - context: 账本币种、语言、日历、登录和同意状态。
    init(
        engine: any BillImportEngine,
        ai: any BillImportAIClient,
        ledger: any BillImportLedgerAccess,
        context: BillImportFlowContext
    ) {
        self.engine = engine
        self.ai = ai
        self.ledger = ledger
        self.context = context
    }

    // MARK: - 给页面读的

    /// 用户选的文件名。
    var fileName: String? { progress?.fileName }

    /// 还能补救几次。
    var revisionsLeft: Int { max(0, BillImportLimits.maxRevisions - revisionsUsed) }

    /// 现在能不能点「让 AI 再看看这几行」。
    var canRevise: Bool {
        phase == .preview && !isRevising && revisionsLeft > 0 && table != nil && !(preview?.failures.isEmpty ?? true)
    }

    /// 现在能不能点「导入」。
    var canImport: Bool {
        phase == .preview && !isRevising && !isRebuildingPreview && !(preview?.entries.isEmpty ?? true)
    }

    /// 关掉弹层前要不要先问「放弃这次导入？」：已经算出预览、还没导入时问。
    var asksBeforeClosing: Bool {
        phase == .preview
    }

    /// 正在写进账本：不能关掉。
    var isImporting: Bool {
        phase == .importing
    }

    // MARK: - 选文件和密码

    /// 用户选了文件：开始读。选文件页、失败页、要登录页上都可以重新选。
    ///
    /// - Parameter url: 文件选择器给的地址。
    /// - Returns: 跑流程的任务，测试可以等它；不在能选文件的页面时为 nil。
    @discardableResult
    func selectFile(_ url: URL) -> Task<Void, Never>? {
        guard canChooseFile else { return nil }
        resetWork()
        fileURL = url
        progress = BillImportProgress(fileName: url.lastPathComponent)
        phase = .recognizing
        return start { await self.readFile() }
    }

    /// 文件选择器自己报错：按打不开处理。
    func failSelection() {
        guard canChooseFile else { return }
        resetWork()
        fail(.unreadable)
    }

    /// 回到选文件页，重新选一个。
    func chooseAnotherFile() {
        resetWork()
        phase = .choosingFile
    }

    /// 输了解压密码：带着密码再读一次。
    ///
    /// - Parameter value: 用户输的密码。
    /// - Returns: 跑流程的任务；没在要密码时为 nil。
    @discardableResult
    func submitPassword(_ value: String) -> Task<Void, Never>? {
        guard passwordPrompt != nil else { return nil }
        passwordPrompt = nil
        password = value
        return start { await self.readFile() }
    }

    /// 不输密码了：回到选文件页。
    func cancelPassword() {
        guard passwordPrompt != nil else { return }
        chooseAnotherFile()
    }

    // MARK: - 同意「AI 记账说明」

    /// 用户同意了「AI 记账说明」（同意已由说明弹层记进本机）：接着做停下的那一步。
    ///
    /// - Returns: 跑流程的任务；没在等同意时为 nil。
    @discardableResult
    func acceptConsent() -> Task<Void, Never>? {
        guard let purpose = consentRequest else { return nil }
        consentRequest = nil
        didConsentInFlow = true
        switch purpose {
        case .recipe:
            return start { await self.requestRecipe() }
        case .categorize:
            return start { await self.categorizeThenPreview() }
        case .revision:
            return startRevision()
        }
    }

    /// 用户没同意：不认识的格式停在说明页；内置格式照样往下走，对不上的分类放「其他」；补救就不做了。
    ///
    /// - Returns: 接着往下走的任务；不用往下走或没在等同意时为 nil。
    @discardableResult
    func declineConsent() -> Task<Void, Never>? {
        guard let purpose = consentRequest else { return nil }
        consentRequest = nil
        switch purpose {
        case .recipe:
            fail(.consentDeclined)
            return nil
        case .categorize:
            notice = .consentDeclined
            return start { await self.reconcileAndShowPreview() }
        case .revision:
            return nil
        }
    }

    // MARK: - 预览里的操作

    /// 把一组对方分类（或商家）改成我们的某个分类，然后重新汇总。
    ///
    /// - Parameters:
    ///   - key: 我们的分类 key。
    ///   - groupID: `BillImportCategoryGroup.id`。
    /// - Returns: 重新汇总的任务；不在预览页时为 nil。
    @discardableResult
    func setCategory(_ key: String, for groupID: String) -> Task<Void, Never>? {
        guard phase == .preview else { return nil }
        overrides[groupID] = key
        return startPreviewRebuild()
    }

    /// 把一组改回自动：去掉用户改的，能新建分类的组回到「新建『X』」，其余回到 AI 或对照表定的分类，然后重新汇总。
    ///
    /// - Parameter groupID: `BillImportCategoryGroup.id`。
    /// - Returns: 重新汇总的任务；不在预览页或这一组本来就没改过时为 nil。
    @discardableResult
    func resetCategory(for groupID: String) -> Task<Void, Never>? {
        guard phase == .preview, overrides.removeValue(forKey: groupID) != nil else { return nil }
        return startPreviewRebuild()
    }

    /// 切换「开始记账日之后的也导入」，然后重新汇总。
    ///
    /// - Parameter value: 是否也导入。
    /// - Returns: 重新汇总的任务；不在预览页或没变时为 nil。
    @discardableResult
    func setIncludesAfterStart(_ value: Bool) -> Task<Void, Never>? {
        guard phase == .preview, value != includesAfterStart else { return nil }
        includesAfterStart = value
        return startPreviewRebuild()
    }

    /// 用户点了「让 AI 再看看这几行」：带上旧对照表和失败的行让 AI 改一次，整份重转。
    ///
    /// 没登录时只给出「要登录」的结果；没同意「AI 记账说明」时先弹说明。
    ///
    /// - Returns: 补救的任务；不能补救、要登录或要先同意时为 nil。
    @discardableResult
    func reviseFailures() -> Task<Void, Never>? {
        guard canRevise else { return nil }
        guard context.isSignedIn() else {
            revisionOutcome = .needsSignIn
            return nil
        }
        guard isAIConsented else {
            consentRequest = .revision
            return nil
        }
        return startRevision()
    }

    /// 用户点了「导入 N 笔」：写进账本。失败时回到预览，弹失败提示。
    ///
    /// - Returns: 写入的任务；现在不能导入时为 nil。
    @discardableResult
    func confirmImport() -> Task<Void, Never>? {
        guard canImport, let entries = preview?.entries else { return nil }
        phase = .importing
        let ledger = ledger
        return start {
            do {
                let info = try await ledger.write(entries)
                self.phase = .done(info)
            } catch {
                self.phase = .preview
                self.importFailure = error as? BillImportWriteError ?? .saveFailed
            }
        }
    }

    /// 关掉导入失败的提示。
    func dismissImportFailure() {
        importFailure = nil
    }

    /// 关掉弹层：进行中的步骤结果作废。正在写进账本时不响应（写入是一次保存，做完为止）。
    func cancel() {
        guard phase != .importing else { return }
        task?.cancel()
        previewTask?.cancel()
        task = nil
        previewTask = nil
        passwordPrompt = nil
        consentRequest = nil
    }

    // MARK: - 流程

    /// 选文件页、失败页、要登录页上可以（重新）选文件。
    private var canChooseFile: Bool {
        switch phase {
        case .choosingFile, .failed, .needsSignIn: true
        case .recognizing, .preview, .importing, .done: false
        }
    }

    /// 本机记着同意，或这次流程里点过同意。
    private var isAIConsented: Bool {
        didConsentInFlow || context.isAIConsented()
    }

    /// 今天的业务日。
    private var today: Int {
        TransactionDay.encode(context.now(), calendar: context.calendar)
    }

    /// 停掉进行中的任务，清空这份文件的全部中间结果。
    private func resetWork() {
        task?.cancel()
        previewTask?.cancel()
        task = nil
        previewTask = nil
        fileURL = nil
        password = nil
        table = nil
        ignoredSheets = []
        builtIn = nil
        recipe = nil
        conversion = nil
        reconciliation = nil
        categorized = []
        allCategoryOptions = nil
        askedCategoryNames = []
        categorizeBatchesUsed = 0
        overrides = [:]
        includesAfterStart = false
        previewGeneration += 1
        progress = nil
        passwordPrompt = nil
        consentRequest = nil
        preview = nil
        notice = nil
        isRevising = false
        isRebuildingPreview = false
        revisionsUsed = 0
        revisionOutcome = nil
        importFailure = nil
    }

    /// 在主线程上开一个任务跑流程的下一段，记下来以便关掉时停掉。
    private func start(_ body: @escaping () async -> Void) -> Task<Void, Never> {
        let task = Task { await body() }
        self.task = task
        return task
    }

    /// 停在失败页。
    private func fail(_ error: BillImportFlowError) {
        progress = nil
        phase = .failed(error)
    }

    /// 读文件；要密码时停下等输入，读出来接着认格式。
    private func readFile() async {
        guard let fileURL else { return }
        progress?.read = .running
        do {
            let table = try await engine.read(fileURL, password: password)
            guard !Task.isCancelled else { return }
            self.table = table
            ignoredSheets = table.ignoredSheets
            progress?.rowCount = table.rows.count
            progress?.columnCount = table.columnCount
            progress?.read = .done
            await recognize(table)
        } catch let error as BillImportReadError {
            guard !Task.isCancelled else { return }
            switch error {
            case .needsPassword:
                passwordPrompt = BillImportPasswordPrompt(isRetry: false)
            case .wrongPassword:
                passwordPrompt = BillImportPasswordPrompt(isRetry: true)
            case .unreadable, .unsupportedType, .tooLarge, .empty:
                fail(BillImportFlowError(readError: error))
            }
        } catch {
            guard !Task.isCancelled else { return }
            fail(.unreadable)
        }
    }

    /// 认格式：内置格式直接用内置对照表，不认识的交给 AI。
    private func recognize(_ table: BillImportTable) async {
        progress?.recognize = .running
        let match = await engine.detect(table)
        guard !Task.isCancelled else { return }
        if let match {
            builtIn = match
            progress?.source = .builtIn(match.format)
            progress?.recognize = .done
            await convertAndContinue(table: table, recipe: match.recipe)
            return
        }
        progress?.source = .ai
        await requestRecipe()
    }

    /// 不认识的格式：要登录、要同意，然后让 AI 写对照表（只调一次）。AI 出错时停在说明页。
    private func requestRecipe() async {
        guard let table else { return }
        guard context.isSignedIn() else {
            phase = .needsSignIn(isExpired: false)
            return
        }
        guard isAIConsented else {
            consentRequest = .recipe
            return
        }
        progress?.recognize = .running
        let request = await engine.recipeRequest(
            for: table,
            categories: loadedCategoryOptions(),
            ledgerCurrency: context.ledgerCurrency,
            locale: context.languageTag
        )
        guard !Task.isCancelled else { return }
        do {
            let recipe = try await ai.recipe(request)
            guard !Task.isCancelled else { return }
            guard recipe.recognized else {
                fail(.notABill)
                return
            }
            progress?.recipeLines = engine.describe(recipe, table: table)
            progress?.recognize = .done
            await convertAndContinue(table: table, recipe: recipe)
        } catch {
            guard !Task.isCancelled else { return }
            switch Self.aiError(error) {
            case .notSignedIn:
                phase = .needsSignIn(isExpired: false)
            case .sessionExpired:
                phase = .needsSignIn(isExpired: true)
            case .dailyLimit:
                fail(.aiDailyLimit)
            case .unavailable:
                fail(.aiUnavailable)
            }
        }
    }

    /// 照对照表转换整份文件；AI 写的对照表没认出的超过一成时自动补救一次，然后定分类、出预览。
    private func convertAndContinue(table: BillImportTable, recipe: BillImportRecipe) async {
        progress?.convert = .running
        var recipe = recipe
        var conversion = await engine.convert(table, recipe: recipe, ledgerCurrency: context.ledgerCurrency, today: today)
        guard !Task.isCancelled else { return }

        // 内置对照表是写好测过的，不自动补救；用户仍可以在没认出页手动让 AI 看
        if builtIn == nil, revisionsUsed == 0, Self.needsAutoRevision(conversion) {
            switch await requestRevision(table: table, recipe: recipe, conversion: conversion) {
            case let .improved(revisedRecipe, revisedConversion, _):
                recipe = revisedRecipe
                conversion = revisedConversion
                progress?.recipeLines = engine.describe(revisedRecipe, table: table)
            case .unchanged:
                break
            case let .failed(error):
                // 自动补救没成不拦着：能认的照样往下走
                notice = Self.notice(for: error)
            }
            guard !Task.isCancelled else { return }
        }

        self.recipe = recipe
        self.conversion = conversion
        progress?.convert = .done
        await categorizeThenPreview()
    }

    /// 有要问 AI 的名字时定分类（没登录、没同意时放「其他」并说明），然后对账、出预览。
    private func categorizeThenPreview() async {
        guard let conversion, let recipe else { return }
        let items = await pendingCategorizeItems(conversion: conversion, recipe: recipe)
        guard !Task.isCancelled else { return }
        if !items.isEmpty {
            if !context.isSignedIn() {
                notice = .signInForCategories
            } else if !isAIConsented {
                // 停在这里等用户选；同意后从这里接着走，不同意就直接出预览
                consentRequest = .categorize
                return
            } else {
                await categorize(items)
                guard !Task.isCancelled else { return }
            }
        }
        await reconcileAndShowPreview()
    }

    /// 要问 AI 的名字里还没问过的。
    private func pendingCategorizeItems(
        conversion: BillImportConversion,
        recipe: BillImportRecipe
    ) async -> [BillImportCategorizeItem] {
        let items = await engine.categorizeItems(for: conversion, recipe: recipe)
        return items.filter { !askedCategoryNames.contains(Self.categoryNameKey($0)) }
    }

    /// 按批问 AI 定分类：每批 300 个，一次导入最多 3 批。出错就停，剩下的放「其他」并说明原因。
    private func categorize(_ items: [BillImportCategorizeItem]) async {
        var remaining = items[...]
        while !remaining.isEmpty, categorizeBatchesUsed < BillImportLimits.categorizeBatches {
            let batch = Array(remaining.prefix(BillImportLimits.categorizeBatch))
            remaining = remaining.dropFirst(batch.count)
            categorizeBatchesUsed += 1
            let request = BillImportCategorizeRequest(
                items: batch,
                categories: loadedCategoryOptions(),
                locale: context.languageTag
            )
            do {
                let results = try await ai.categorize(request)
                guard !Task.isCancelled else { return }
                categorized.append(contentsOf: results)
                for item in batch {
                    askedCategoryNames.insert(Self.categoryNameKey(item))
                }
            } catch {
                guard !Task.isCancelled else { return }
                notice = Self.notice(for: Self.aiError(error))
                return
            }
        }
    }

    /// 读账本已有的收支，查重、找开始记账日，再汇总出预览；第一次出预览前在认文件页停一下。
    private func reconcileAndShowPreview() async {
        guard let conversion else { return }
        progress?.check = .running
        let existing: [BillImportExistingEntry]
        do {
            existing = try await ledger.existingEntries()
        } catch {
            guard !Task.isCancelled else { return }
            fail(.ledgerUnavailable)
            return
        }
        guard !Task.isCancelled else { return }
        reconciliation = await engine.reconcile(conversion, existing: existing, calendar: context.calendar)
        guard !Task.isCancelled else { return }
        await rebuildPreview()
        guard !Task.isCancelled else { return }
        progress?.check = .done
        guard phase == .recognizing else { return }
        if context.revealPause > .zero {
            try? await Task.sleep(for: context.revealPause)
            guard !Task.isCancelled else { return }
        }
        phase = .preview
    }

    /// 用户改了分类或开关：另开一个任务重新汇总，不打断正在进行的补救。
    private func startPreviewRebuild() -> Task<Void, Never> {
        let task = Task { await self.rebuildPreview() }
        previewTask = task
        return task
    }

    /// 按现在的对照表、分类结果、用户改的和开关重新汇总；连着改几次时只采用最后一次的结果。
    private func rebuildPreview() async {
        guard let conversion, let reconciliation, let recipe else { return }
        previewGeneration += 1
        let generation = previewGeneration
        isRebuildingPreview = true
        let existingCategories = loadedAllCategoryOptions()
        let input = BillImportPreviewInput(
            conversion: conversion,
            reconciliation: reconciliation,
            recipe: recipe,
            categorized: categorized,
            overrides: overrides,
            includesAfterStart: includesAfterStart,
            declaredTotals: builtIn?.declaredTotals,
            fallbackKeys: Self.fallbackKeys,
            existingCategories: existingCategories,
            locale: context.locale
        )
        let built = await engine.preview(input)
        guard generation == previewGeneration else { return }
        isRebuildingPreview = false
        guard !Task.isCancelled else { return }
        preview = built
    }

    // MARK: - 补救

    /// 一次补救的结果。
    private enum RevisionResult {
        /// AI 改了对照表，整份重转后没认出的少了。
        case improved(BillImportRecipe, BillImportConversion, recovered: Int)

        /// AI 说看不出、或改了也没更好：保留原来的。
        case unchanged

        /// 调 AI 出错。
        case failed(BillImportAIError)
    }

    /// 开始用户点的那次补救。
    private func startRevision() -> Task<Void, Never> {
        isRevising = true
        revisionOutcome = nil
        return start { await self.performManualRevision() }
    }

    /// 用户点的补救：改好了就换上新对照表，补问新冒出来的名字，重新对账和汇总。
    private func performManualRevision() async {
        defer { isRevising = false }
        guard let table, let recipe, let conversion else { return }
        let result = await requestRevision(table: table, recipe: recipe, conversion: conversion)
        guard !Task.isCancelled else { return }
        switch result {
        case let .improved(revisedRecipe, revisedConversion, recovered):
            self.recipe = revisedRecipe
            self.conversion = revisedConversion
            revisionOutcome = .improved(recovered: recovered)
            let items = await pendingCategorizeItems(conversion: revisedConversion, recipe: revisedRecipe)
            guard !Task.isCancelled else { return }
            if items.isEmpty {
                // 待分类的名字为空，说明名字都已经问成功过（askedCategoryNames 只在成功时才记），
                // 此时还留着的提示（例如自动补救失败留下的 .aiUnavailable）已经过时
                notice = nil
            } else if context.isSignedIn(), isAIConsented {
                // 之前「暂不使用」或自动补救失败留下的提示已经过时；这次分类再失败会重新设上
                notice = nil
                await categorize(items)
                guard !Task.isCancelled else { return }
            }
            await reconcileAndShowPreview()
        case .unchanged:
            revisionOutcome = .unchanged
        case let .failed(error):
            revisionOutcome = Self.revisionOutcome(for: error)
        }
    }

    /// 带上旧对照表和最多 20 行失败的行让 AI 改一次，照新对照表整份重转；没认出的少了才算改好。
    ///
    /// 发出去就算用掉一次补救。
    private func requestRevision(
        table: BillImportTable,
        recipe: BillImportRecipe,
        conversion: BillImportConversion
    ) async -> RevisionResult {
        revisionsUsed += 1
        var request = await engine.recipeRequest(
            for: table,
            categories: loadedCategoryOptions(),
            ledgerCurrency: context.ledgerCurrency,
            locale: context.languageTag
        )
        request.previous = BillImportRecipeRevision(
            recipe: recipe,
            failedRows: Self.failedRowSamples(conversion.failures)
        )
        let revised: BillImportRecipe
        do {
            revised = try await ai.recipe(request)
        } catch {
            return .failed(Self.aiError(error))
        }
        guard revised.recognized else { return .unchanged }
        let revisedConversion = await engine.convert(
            table,
            recipe: revised,
            ledgerCurrency: context.ledgerCurrency,
            today: today
        )
        let recovered = conversion.failures.count - revisedConversion.failures.count
        guard recovered > 0 else { return .unchanged }
        return .improved(revised, revisedConversion, recovered: recovered)
    }

    // MARK: - 小工具

    /// 账本的分类；第一次用时读，读不出来时发空的（AI 就只写格式、不对分类）。
    private func loadedCategoryOptions() -> [BillImportCategoryOption] {
        if let categoryOptions { return categoryOptions }
        let options = (try? ledger.categoryOptions(locale: context.locale)) ?? []
        categoryOptions = options
        return options
    }

    /// 账本的全部分类；第一次用时读，读不出来时当作没有（预览里同名的会显示成新建，写入时仍按同名找到已有的）。
    private func loadedAllCategoryOptions() -> [BillImportCategoryOption] {
        if let allCategoryOptions { return allCategoryOptions }
        let options = (try? ledger.allCategoryOptions(locale: context.locale)) ?? []
        allCategoryOptions = options
        return options
    }

    /// 两个方向「其他」的 key：对不上又不能新建分类的都放这里。
    static let fallbackKeys: [BillImportKind: String] = [
        .expense: BookkeepingCategoryKey.other,
        .income: BookkeepingCategoryKey.other,
    ]

    /// 没认出的行超过一成时要自动补救。
    ///
    /// - Parameter conversion: 转换结果。
    static func needsAutoRevision(_ conversion: BillImportConversion) -> Bool {
        guard conversion.dataRowCount > 0, !conversion.failures.isEmpty else { return false }
        let ratio = Double(conversion.failures.count) / Double(conversion.dataRowCount)
        return ratio > BillImportLimits.autoRevisionFailureRatio
    }

    /// 补救时带给 AI 的失败行：最多 20 行，每行、每格按样本的上限截短，原因写英文代号。
    ///
    /// - Parameter failures: 没认出的行。
    static func failedRowSamples(_ failures: [BillImportFailure]) -> [BillImportFailedRowSample] {
        failures.prefix(BillImportLimits.revisionRows).map { failure in
            BillImportFailedRowSample(
                row: failure.sourceRow,
                cells: failure.cells.prefix(BillImportLimits.sampleColumns).map {
                    String($0.prefix(BillImportLimits.sampleCellLength))
                },
                reason: reasonCode(failure.reason)
            )
        }
    }

    /// 失败原因的英文代号，给 AI 看。
    static func reasonCode(_ reason: BillImportFailureReason) -> String {
        switch reason {
        case .badDate: "badDate"
        case .futureDate: "futureDate"
        case .tooOldDate: "tooOldDate"
        case .badAmount: "badAmount"
        case .unknownDirection: "unknownDirection"
        case .foreignCurrency: "foreignCurrency"
        }
    }

    /// 问过 AI 的名字按「收支:名字」记。
    private static func categoryNameKey(_ item: BillImportCategorizeItem) -> String {
        "\(item.kind.rawValue):\(item.name)"
    }

    /// 任意错误换成 AI 错误；不是 `BillImportAIError` 的按暂时用不了处理。
    private static func aiError(_ error: Error) -> BillImportAIError {
        error as? BillImportAIError ?? .unavailable
    }

    /// 定分类、自动补救没用上 AI 时预览页上的说明。
    private static func notice(for error: BillImportAIError) -> BillImportNotice {
        switch error {
        case .notSignedIn, .sessionExpired: .signInForCategories
        case .dailyLimit: .aiDailyLimit
        case .unavailable: .aiUnavailable
        }
    }

    /// 用户点的补救出错时，没认出页上写的结果。
    private static func revisionOutcome(for error: BillImportAIError) -> BillImportRevisionOutcome {
        switch error {
        case .notSignedIn, .sessionExpired: .needsSignIn
        case .dailyLimit: .dailyLimit
        case .unavailable: .unavailable
        }
    }
}
