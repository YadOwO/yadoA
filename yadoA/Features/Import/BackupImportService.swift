import Foundation
import SwiftData

/// 备份导入边界产生的错误。
///
/// 错误不携带可展示的记录细节；用户界面只呈现按类别区分的通用文案，
/// 避免把财务数据细节泄露到弹窗之外的位置。
/// 不绑定主 actor：读取和解码在后台线程进行，也要能抛出这些错误。
nonisolated enum BackupImportError: Error, Equatable {
    /// 所选文件无法读取（含安全作用域访问失败）。
    case fileUnreadable

    /// 所选文件超过备份的大小上限，不读取内容直接拒绝（多半选错了文件）。
    case fileTooLarge

    /// 文件不是可解码的 yadoA 备份 JSON。
    case invalidFormat

    /// 备份格式版本不在当前 App 支持的范围内；关联值为文件声明的版本。
    case unsupportedVersion(Int)

    /// 备份可以解码，但记录无法通过业务校验（重复标识、悬空账户、非法金额等）。
    case invalidContent

    /// 写入本地存储失败；现有数据保持原样。
    case restoreFailed
}

/// 已通过完整校验、等待用户确认的恢复计划。
///
/// 计划只携带备份值快照；真正写入前会在恢复边界重新校验，
/// 因此持有计划不代表存储已被修改。
nonisolated struct BackupImportPlan: Equatable, Sendable {
    /// 已解码并通过校验的备份信封。
    let backup: BackupFile

    /// 当前设备是否已有账户、流水、周期记账或订阅；为真时恢复会替换这些数据。
    let replacesExistingData: Bool

    /// 生成计划时本机的账本币种；用来判断恢复后账本币种会不会变。
    ///
    /// 只用于确认提示，真正写入以备份内容为准。直接构造计划（例如撤销时还原快照）不需要它，默认取 `CNY`。
    var currentCurrencyCode: String = BookkeepingCurrency.fallbackCode

    /// 备份的账本币种：最早建的账户（按 `createdAt`）的币种；备份里没有账户时为 `nil`。
    ///
    /// 备份里所有账户和流水的币种必须一致（见 `BackupImportService.validatedRecords(from:)`），所以取哪个账户都一样。
    var backupCurrencyCode: String? {
        backup.accounts.min { $0.createdAt < $1.createdAt }?.currencyCode
    }

    /// 恢复后账本币种会不会变：备份有币种，并且和当前账本币种不同。
    var changesCurrency: Bool {
        guard let backupCurrencyCode else { return false }
        return backupCurrencyCode != currentCurrencyCode
    }

    /// 备份的导出时间，用于确认提示。
    var exportedAt: Date { backup.exportedAt }

    /// 备份包含的账户数量（含已停用账户）。
    var accountCount: Int { backup.accounts.count }

    /// 备份包含的流水数量。
    var transactionCount: Int { backup.transactions.count }

    /// 生成计划时 `BackupImportService` 留下的校验结果编号；恢复时凭它直接复用校验结果，不再重新校验。
    ///
    /// 直接构造的计划（例如撤销时还原快照）为 `nil`，恢复时照常完整校验。
    var preparationID: UUID?
}

/// 在主 actor 上完成「读取 → 解码 → 校验 → 整体替换」的本系统备份恢复服务。
///
/// 恢复语义为整体替换：成功后本地业务数据与备份完全一致，备份之外的记录被删除。
/// 完整优先：任何一条记录不可靠时整次恢复失败，不写入部分数据；
/// 全部变更在单一 context 中一次保存，保存失败时回滚，现有数据保持原样。
///
/// 读文件和解码在后台线程进行；校验要生成 SwiftData 模型，只能在主线程，
/// 生成计划时校验一次并留下结果，用户确认后恢复直接复用，不再重复校验。
@MainActor
final class BackupImportService {
    /// 备份文件的默认大小上限（100 MB）。
    ///
    /// 5 万条流水的备份约 25 MB，留足余量；超过的多半不是备份，不读进内存。
    nonisolated static let defaultMaximumFileSize = 100 * 1024 * 1024

    /// 应用或测试持有的完整本地财务容器。
    private let container: ModelContainer

    /// 测试可注入的保存前故障点；生产环境默认为空操作。
    private let beforeSave: () throws -> Void

    /// 恢复成功后写入账本币种的本机存储；测试时可注入隔离实例。
    private let defaults: UserDefaults

    /// 允许读取的备份文件大小上限（字节）；测试可注入很小的值来覆盖拒绝路径。
    private let maximumFileSize: Int

    /// 最近一次生成计划时的校验结果，等用户确认后由恢复取走；取消或重新选择文件时丢弃。
    private var prepared: PreparedRecords?

    /// 生成计划时留下的校验结果及其编号。
    private struct PreparedRecords {
        /// 与 `BackupImportPlan.preparationID` 对应的编号。
        let id: UUID

        /// 由计划里的备份转换出、尚未插入任何 context 的模型。
        let records: ValidatedRecords
    }

    /// 创建备份导入服务。
    ///
    /// - Parameters:
    ///   - container: 应用或测试持有的完整本地财务容器。
    ///   - beforeSave: 内存修改完成后、显式保存前执行的故障注入点。
    ///   - defaults: 读取当前账本币种、恢复后写入备份币种的本机存储。
    ///   - maximumFileSize: 允许读取的备份文件大小上限（字节）。
    init(
        container: ModelContainer,
        beforeSave: @escaping () throws -> Void = {},
        defaults: UserDefaults = .standard,
        maximumFileSize: Int = BackupImportService.defaultMaximumFileSize
    ) {
        self.container = container
        self.beforeSave = beforeSave
        self.defaults = defaults
        self.maximumFileSize = maximumFileSize
    }

    /// 读取用户选择的备份文件并生成恢复计划；不修改本地存储。
    ///
    /// 先看文件大小，超过上限直接拒绝；读取和解码在后台线程进行，校验回到主线程。
    ///
    /// - Parameter url: 文件选择器返回的地址，可能位于应用沙盒之外。
    /// - Returns: 已通过完整校验的恢复计划。
    /// - Throws: 读取、大小、解码、版本或内容校验失败时抛出 `BackupImportError`。
    func prepare(from url: URL) async throws -> BackupImportPlan {
        // 沙盒外文件必须在安全作用域内读取；沙盒内地址返回 false 也可直接读取。
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if isAccessing { url.stopAccessingSecurityScopedResource() }
        }

        let maximumFileSize = maximumFileSize
        let backup = try await Task.detached(priority: .userInitiated) {
            try BackupImportService.readBackup(at: url, maximumFileSize: maximumFileSize)
        }.value
        // 接下来的校验要在主线程生成模型、会占住主线程一会儿，先让出一下把界面更新处理掉
        await DataOperationActivity.letInterfaceUpdate()
        return try makePlan(for: backup)
    }

    /// 解码并校验备份数据，生成恢复计划；不修改本地存储。
    ///
    /// - Parameter data: 备份文件的原始 JSON 数据。
    /// - Returns: 已通过完整校验的恢复计划。
    /// - Throws: 解码、版本或内容校验失败时抛出 `BackupImportError`。
    func prepare(from data: Data) throws -> BackupImportPlan {
        try makePlan(for: Self.decodedBackup(from: data))
    }

    /// 丢弃最近一次生成计划时留下的校验结果；用户取消确认时调用，释放这部分内存。
    func discardPreparedRecords() {
        prepared = nil
    }

    /// 在后台线程读取并解码备份文件；不碰本地存储。
    ///
    /// - Parameters:
    ///   - url: 备份文件地址；调用方负责安全作用域。
    ///   - maximumFileSize: 允许读取的大小上限（字节）。
    /// - Returns: 解码后、格式版本受支持的备份信封。
    /// - Throws: 读不到抛出 `.fileUnreadable`，超过上限抛出 `.fileTooLarge`，
    ///   解码失败抛出 `.invalidFormat`，版本不支持抛出 `.unsupportedVersion`。
    nonisolated static func readBackup(at url: URL, maximumFileSize: Int) throws -> BackupFile {
        let declaredSize: Int?
        do {
            declaredSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        } catch {
            throw BackupImportError.fileUnreadable
        }
        if let declaredSize, declaredSize > maximumFileSize {
            throw BackupImportError.fileTooLarge
        }

        let data: Data
        do {
            // 能映射时不整份拷进内存，解码按需读页
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw BackupImportError.fileUnreadable
        }
        // 文件系统没报大小时以实际读到的为准
        guard data.count <= maximumFileSize else { throw BackupImportError.fileTooLarge }
        return try decodedBackup(from: data)
    }

    /// 解码备份 JSON 并检查格式版本；不做记录校验，也不生成模型，可以在后台线程调用。
    ///
    /// - Parameter data: 备份文件的原始 JSON 数据。
    /// - Returns: 格式版本受支持的备份信封。
    /// - Throws: 解码失败抛出 `.invalidFormat`，版本不支持抛出 `.unsupportedVersion`。
    nonisolated static func decodedBackup(from data: Data) throws -> BackupFile {
        let backup: BackupFile
        do {
            backup = try autoreleasepool { try BackupFileEncoding.decode(data) }
        } catch {
            throw BackupImportError.invalidFormat
        }
        guard supportedFormatVersions.contains(backup.formatVersion) else {
            throw BackupImportError.unsupportedVersion(backup.formatVersion)
        }
        return backup
    }

    /// 校验备份、读取本机现状并生成计划；校验结果留到恢复时复用。
    ///
    /// - Parameter backup: 已解码的备份信封。
    /// - Returns: 带校验结果编号的恢复计划。
    /// - Throws: 内容校验失败抛出对应 `BackupImportError`；读取本机数据失败抛出 `.restoreFailed`。
    private func makePlan(for backup: BackupFile) throws -> BackupImportPlan {
        prepared = nil
        let records = try Self.validatedRecords(from: backup)

        let context = container.makeManualSaveContext()
        let plan: BackupImportPlan
        do {
            let existingCount = try context.fetchCount(FetchDescriptor<Account>())
                + context.fetchCount(FetchDescriptor<AccountTransaction>())
                + context.fetchCount(FetchDescriptor<UserSubscription>())
                + context.fetchCount(FetchDescriptor<RecurringRule>())
                + context.fetchCount(FetchDescriptor<SpendingBudget>())
                + context.fetchCount(FetchDescriptor<SmallLedger>())
            plan = BackupImportPlan(
                backup: backup,
                replacesExistingData: existingCount > 0,
                currentCurrencyCode: try BookkeepingCurrency.current(in: context, defaults: defaults),
                preparationID: UUID()
            )
        } catch {
            throw BackupImportError.restoreFailed
        }
        if let id = plan.preparationID {
            prepared = PreparedRecords(id: id, records: records)
        }
        return plan
    }

    /// 取出计划对应的校验结果；没有留下或编号对不上时按计划里的备份重新完整校验。
    ///
    /// 留下的结果只能用一次：模型插入过 context 后不能再插入另一个 context，
    /// 所以无论恢复成败都不再保留。
    ///
    /// - Parameter plan: 要恢复的计划。
    /// - Returns: 尚未插入任何 context 的模型。
    /// - Throws: 重新校验失败时抛出对应 `BackupImportError`。
    private func takeRecords(for plan: BackupImportPlan) throws -> ValidatedRecords {
        let stored = prepared
        prepared = nil
        if let stored, let id = plan.preparationID, stored.id == id {
            return stored.records
        }
        return try Self.validatedRecords(from: plan.backup)
    }

    /// 用备份整体替换本地业务数据。
    ///
    /// 与备份同 UUID 的现有记录原地覆盖，其余现有记录删除，缺少的记录插入；
    /// 不对同一唯一标识执行「先删后插」，避免唯一约束在同一次保存中冲突。
    ///
    /// 计划由本服务的 `prepare` 生成时直接复用当时的校验结果，否则（例如撤销时还原快照）先完整校验。
    /// 整个写入在一次同步执行里完成，中途不让出主线程，保证不会和别处的保存交错。
    ///
    /// - Parameter plan: 用户已确认的恢复计划。
    /// - Throws: 校验失败抛出对应 `BackupImportError`；保存失败抛出
    ///   `.restoreFailed`，此时本地数据保持恢复前的状态。
    func restore(_ plan: BackupImportPlan) throws {
        let records = try takeRecords(for: plan)
        let context = container.makeManualSaveContext()
        do {
            try replace(
                with: records.accounts,
                in: context,
                id: { $0.id },
                overwrite: { $0.overwrite(with: $1) }
            )
            try replace(
                with: records.transactions,
                in: context,
                id: { $0.id },
                overwrite: {
                    $0.overwrite(with: $1)
                    $0.copySmallLedgerCache(from: $1)
                }
            )
            try replace(
                with: records.categories,
                in: context,
                id: { $0.id },
                overwrite: { $0.overwrite(with: $1) }
            )
            try replace(
                with: records.recurringRules,
                in: context,
                id: { $0.id },
                overwrite: { $0.overwrite(with: $1) }
            )
            try replace(
                with: records.subscriptions,
                in: context,
                id: { $0.id },
                overwrite: { $0.overwrite(with: $1) }
            )
            try replace(
                with: records.budgets,
                in: context,
                id: { $0.id },
                overwrite: { $0.overwrite(with: $1) }
            )
            try replace(
                with: records.smallLedgers,
                in: context,
                id: { $0.id },
                overwrite: { $0.overwrite(with: $1) }
            )
            try replace(
                with: records.smallLedgerLinks,
                in: context,
                id: { $0.id },
                overwrite: { $0.overwrite(with: $1) }
            )

            try restorePreference(plan.backup.bookkeepingPreference, in: context)
            try context.saveOrRollback(beforeSave: beforeSave)
        } catch {
            context.rollback()
            throw BackupImportError.restoreFailed
        }
        // 先保存成功再写本机存的币种：保存失败时账本币种保持原样。账户的币种本身已随备份恢复
        if let backupCurrencyCode = plan.backupCurrencyCode {
            defaults.set(backupCurrencyCode, forKey: BookkeepingCurrency.storageKey)
        }
        // 账本已被替换：对话记录保留，但当前对话段不能再撤销或引用替换前的数据
        NotificationCenter.default.post(name: .aiChatContextInvalidated, object: nil)
    }

    /// 让某一类记录与备份一致：同 UUID 的原地覆盖，备份里新增的插入，备份之外的删除。
    ///
    /// 按块处理，每块包一层 `autoreleasepool`，几万条流水时内存不会一路涨上去。
    ///
    /// - Parameters:
    ///   - incoming: 由备份转换出、尚未插入 context 的模型。
    ///   - context: 本次恢复独占的 context。
    ///   - id: 取模型的稳定 UUID。
    ///   - overwrite: 用备份模型覆盖现有模型（第一个参数）的全部持久化字段。
    /// - Throws: 读取现有记录失败时抛出。
    private func replace<Model: PersistentModel>(
        with incoming: [Model],
        in context: ModelContext,
        id: (Model) -> UUID,
        overwrite: (Model, Model) -> Void
    ) throws {
        var stale: [UUID: Model] = [:]
        try autoreleasepool {
            let existing = try context.fetch(FetchDescriptor<Model>())
            stale.reserveCapacity(existing.count)
            for model in existing where stale[id(model)] == nil {
                stale[id(model)] = model
            }
        }
        BackupBatching.forEachChunk(of: incoming) { chunk in
            for model in chunk {
                if let existing = stale.removeValue(forKey: id(model)) {
                    overwrite(existing, model)
                } else {
                    context.insert(model)
                }
            }
        }
        BackupBatching.forEachChunk(of: Array(stale.values)) { chunk in
            chunk.forEach(context.delete)
        }
    }

    /// 让 canonical 偏好与备份一致，并清理非 canonical 的残留偏好记录。
    ///
    /// 备份没有偏好记录时删除现有记录，保持「缺失」与「明确无默认」可区分；
    /// 失效指针原样写入，由读取端按当前账户重新解析。
    private func restorePreference(
        _ backupPreference: BackupBookkeepingPreference?,
        in context: ModelContext
    ) throws {
        var canonical: BookkeepingPreference?
        for preference in try context.fetch(FetchDescriptor<BookkeepingPreference>()) {
            if preference.id == BookkeepingPreference.singletonID, canonical == nil {
                canonical = preference
            } else {
                context.delete(preference)
            }
        }

        guard let backupPreference else {
            if let canonical { context.delete(canonical) }
            return
        }
        if let canonical {
            canonical.defaultAccountID = backupPreference.defaultAccountID
            canonical.accountTypeOrder = backupPreference.accountTypeOrder
        } else {
            context.insert(
                BookkeepingPreference(
                    defaultAccountID: backupPreference.defaultAccountID,
                    accountTypeOrder: backupPreference.accountTypeOrder
                )
            )
        }
    }
}

// MARK: - 校验

extension BackupImportService {
    /// 当前 App 能够恢复的备份格式版本范围。
    nonisolated static let supportedFormatVersions = 1...BackupFormatVersion.current

    /// 备份转换出的、尚未插入任何 context 的持久化模型。
    struct ValidatedRecords {
        /// 与备份账户一一对应的账户模型。
        let accounts: [Account]

        /// 与备份流水一一对应的流水模型。
        let transactions: [AccountTransaction]

        /// 备份中的分类设置，备份缺少的预置分类以默认值补齐。
        let categories: [BookkeepingCategory]

        /// 备份中的周期记账规则。
        let recurringRules: [RecurringRule]

        /// 备份中的订阅；旧备份没有这一项时为空，恢复后本机的订阅也会被清空。
        let subscriptions: [UserSubscription]

        /// 备份中的每月预算；旧备份没有这一项时为空，恢复后本机的预算也会被清空。
        let budgets: [SpendingBudget]

        /// 备份中的小账本；旧备份没有这一项时为空，恢复后本机的小账本也会被清空。
        let smallLedgers: [SmallLedger]

        /// 备份中流水的归属，只留流水和小账本都在备份里的。
        let smallLedgerLinks: [SmallLedgerLink]
    }

    /// 校验整份备份并转换为持久化模型；任何一条记录不合法都整体失败。
    ///
    /// - Parameter backup: 已解码的备份信封。
    /// - Returns: 尚未插入 context 的账户与流水模型。
    /// - Throws: 版本不支持抛出 `.unsupportedVersion`，记录不合法或账户、流水的币种不一致抛出 `.invalidContent`。
    static func validatedRecords(from backup: BackupFile) throws -> ValidatedRecords {
        guard supportedFormatVersions.contains(backup.formatVersion) else {
            throw BackupImportError.unsupportedVersion(backup.formatVersion)
        }
        // 一个账本一种币：同一份备份里账户和流水的币种必须一致
        let currencyCodes = Set(backup.accounts.map(\.currencyCode) + backup.transactions.map(\.currencyCode))
        guard currencyCodes.count <= 1 else { throw BackupImportError.invalidContent }

        var accountIDs = Set<UUID>()
        let accounts = try backup.accounts.map { account in
            guard accountIDs.insert(account.id).inserted,
                  let balance = decimal(from: account.balance)
            else { throw BackupImportError.invalidContent }
            let openingBalance = try optionalDecimal(from: account.openingBalance)
            return try account.validatedAccount(balance: balance, openingBalance: openingBalance)
        }

        let categories = try validatedCategories(from: backup.categories)
        // 流水只能引用未删除的分类；缺少的预置分类已在上一步补齐，所以这里覆盖全部可用分类。
        let availableKeys = Set(
            categories
                .filter { !$0.isTombstoned }
                .map { "\($0.directionRawValue).\($0.key)" }
        )

        var transactionIDs = Set<UUID>()
        transactionIDs.reserveCapacity(backup.transactions.count)
        // 几万条流水时分块转换，每块释放一次临时对象
        let transactions = try BackupBatching.map(backup.transactions) { transaction in
            guard transactionIDs.insert(transaction.id).inserted,
                  accountIDs.contains(transaction.accountID),
                  transaction.counterpartAccountID.map(accountIDs.contains) ?? true
            else { throw BackupImportError.invalidContent }

            let record: AccountTransaction
            do {
                record = try transaction.validatedTransaction()
            } catch {
                throw BackupImportError.invalidContent
            }
            if let reference = (try? record.validatedPayload())?.categoryReference,
               !availableKeys.contains("\(reference.direction.rawValue).\(reference.key)") {
                throw BackupImportError.invalidContent
            }
            return record
        }
        var recurringRuleIDs = Set<UUID>()
        let recurringRules = try backup.recurringRules.map { rule in
            guard recurringRuleIDs.insert(rule.id).inserted else { throw BackupImportError.invalidContent }
            return try rule.validatedRule()
        }
        var subscriptionIDs = Set<UUID>()
        let subscriptions = try backup.subscriptions.map { subscription in
            guard subscriptionIDs.insert(subscription.id).inserted else { throw BackupImportError.invalidContent }
            return try subscription.validatedSubscription()
        }

        var budgetIDs = Set<UUID>()
        let budgets = try backup.budgets.map { budget in
            guard budgetIDs.insert(budget.id).inserted else { throw BackupImportError.invalidContent }
            return try budget.validatedBudget()
        }

        var smallLedgerIDs = Set<UUID>()
        let smallLedgers = try backup.smallLedgers.map { ledger in
            guard smallLedgerIDs.insert(ledger.id).inserted else { throw BackupImportError.invalidContent }
            return try ledger.validatedLedger()
        }
        var linkedIDs = Set<UUID>()
        let smallLedgerLinks = backup.smallLedgerLinks.compactMap { link -> SmallLedgerLink? in
            // 对不上的关系不值得让整份备份恢复不了，丢掉它，那笔流水留在日常
            guard transactionIDs.contains(link.id), smallLedgerIDs.contains(link.smallLedgerID),
                  linkedIDs.insert(link.id).inserted
            else { return nil }
            return link.makeLink()
        }
        // 流水上的归属缓存不在备份里，照小账本和关系现算
        let ledgersByID = Dictionary(uniqueKeysWithValues: smallLedgers.map { ($0.id, $0) })
        let ledgerIDsByEntry = Dictionary(uniqueKeysWithValues: smallLedgerLinks.map { ($0.id, $0.smallLedgerID) })
        for transaction in transactions where transaction.isBookkeepingEntry {
            transaction.updateSmallLedgerCache(ledgerIDsByEntry[transaction.id].flatMap { ledgersByID[$0] })
        }
        try reconcileBalances(
            of: accounts,
            withOpeningBalanceFrom: backup.accounts,
            transactions: transactions
        )
        return ValidatedRecords(
            accounts: accounts,
            transactions: transactions,
            categories: categories,
            recurringRules: recurringRules,
            subscriptions: subscriptions,
            budgets: budgets,
            smallLedgers: smallLedgers,
            smallLedgerLinks: smallLedgerLinks
        )
    }

    /// 让账户余额与「期初余额 + 流水」一致，不采用文件里的余额缓存。
    ///
    /// 文件带期初余额时据此重算余额；旧文件缺少期初余额时，由文件里的余额减去流水影响倒推。
    /// 账户类型未知时无法判断流水方向，保留文件里的余额和期初余额。
    ///
    /// - Parameters:
    ///   - accounts: 由备份转换出、尚未插入 context 的账户。
    ///   - backupAccounts: 对应的备份账户快照，用来判断文件是否带有期初余额。
    ///   - transactions: 备份中的全部流水。
    /// - Throws: 精确十进制计算溢出或损失精度时抛出 `.invalidContent`。
    private static func reconcileBalances(
        of accounts: [Account],
        withOpeningBalanceFrom backupAccounts: [BackupAccount],
        transactions: [AccountTransaction]
    ) throws {
        var accountTypes: [UUID: AccountType] = [:]
        for account in accounts {
            if let type = account.accountType { accountTypes[account.id] = type }
        }
        let hasOpeningBalance = Set(backupAccounts.filter { $0.openingBalance != nil }.map(\.id))
        do {
            let effects = try AccountBalanceRebuilder.netEffects(
                of: transactions,
                accountTypes: accountTypes,
                accountCurrencies: AccountBalanceRebuilder.foreignCurrencies(of: accounts)
            )
            for account in accounts {
                guard let effect = effects[account.id] else { continue }
                if !hasOpeningBalance.contains(account.id) {
                    account.openingBalance = try AccountBalanceRebuilder.openingBalance(
                        fromBalance: account.balance,
                        effect: effect
                    )
                }
                account.balance = try AccountBalanceRebuilder.balance(
                    openingBalance: account.openingBalance,
                    effect: effect
                )
            }
        } catch {
            throw BackupImportError.invalidContent
        }
    }

    /// 校验备份中的分类设置，并为缺少的预置分类补上默认值。
    ///
    /// 预置分类的名称和图标固定，恢复时统一写回默认图标，不采用备份里的值。
    ///
    /// - Parameter backupCategories: 备份中的分类快照。
    /// - Returns: 尚未插入 context 的分类模型。
    /// - Throws: 标识重复、方向或 key 不合法、预置分类标识不匹配、「其他」被标记删除、
    ///   自定义分类缺少名称时抛出 `.invalidContent`。
    private static func validatedCategories(
        from backupCategories: [BackupCategory]
    ) throws -> [BookkeepingCategory] {
        var ids = Set<UUID>()
        var keys = Set<String>()
        var categories = try backupCategories.map { category in
            guard ids.insert(category.id).inserted else { throw BackupImportError.invalidContent }
            let validated = try category.validatedCategory()
            guard keys.insert("\(validated.directionRawValue).\(validated.key)").inserted else {
                throw BackupImportError.invalidContent
            }
            return validated
        }
        for preset in BookkeepingCategoryKey.allPresets where !ids.contains(preset.id) {
            categories.append(
                BookkeepingCategory(
                    id: preset.id,
                    direction: preset.direction,
                    key: preset.key,
                    symbolName: preset.symbolName,
                    sortIndex: preset.sortIndex
                )
            )
        }
        return categories
    }

    /// 解析可选金额：缺省保持 `nil`，存在但非法时抛错而不是静默丢弃。同步应用远端记录时复用。
    static func optionalDecimal(from text: String?) throws -> Decimal? {
        guard let text else { return nil }
        guard let value = decimal(from: text) else { throw BackupImportError.invalidContent }
        return value
    }

    /// 严格解析备份中的十进制金额字符串（`Decimal.description` 的表达）。
    ///
    /// `Decimal(string:)` 会接受 `"12abc"` 这类前缀合法的输入，因此先做整串格式校验。同步应用远端记录时复用。
    /// 每条流水要调用好几次，所以格式校验手写、语言环境只建一次，不用正则。
    nonisolated static func decimal(from text: String) -> Decimal? {
        guard isPlainDecimalLiteral(text) else { return nil }
        return Decimal(string: text, locale: posixLocale)
    }

    /// 解析金额固定使用的语言环境：小数点是 `.`，不随用户设置变化。
    nonisolated private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// 整串是否为 `-?[0-9]+(\.[0-9]+)?`：可选负号、至少一位整数、可选的「小数点 + 至少一位小数」。
    ///
    /// 只认 ASCII 数字；正号、空白、指数、千分位和只有小数点一侧有数字的写法都不接受。
    ///
    /// - Parameter text: 待检查的金额字符串。
    /// - Returns: 是否符合格式。
    nonisolated static func isPlainDecimalLiteral(_ text: String) -> Bool {
        var integerDigits = 0
        var fractionDigits = 0
        var hasDecimalPoint = false
        for (offset, byte) in text.utf8.enumerated() {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                if hasDecimalPoint {
                    fractionDigits += 1
                } else {
                    integerDigits += 1
                }
            case UInt8(ascii: "-") where offset == 0:
                continue
            case UInt8(ascii: ".") where !hasDecimalPoint && integerDigits > 0:
                hasDecimalPoint = true
            default:
                return false
            }
        }
        return integerDigits > 0 && (!hasDecimalPoint || fractionDigits > 0)
    }
}

// MARK: - 原地覆盖（同步应用远端记录时复用）

extension PersistentModel {
    /// 值和现有值不同时才写入。
    ///
    /// SwiftData 只要赋值就把记录算作已修改，哪怕值没变；整体恢复时几万条没变的流水会因此
    /// 全部进入保存和同步登记。跳过相同的值，只有真正变了的记录才算修改。
    ///
    /// - Parameters:
    ///   - keyPath: 要写入的持久化属性。
    ///   - value: 新值。
    func setIfChanged<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<Self, Value>, to value: Value) {
        if self[keyPath: keyPath] != value {
            self[keyPath: keyPath] = value
        }
    }
}

extension Account {
    /// 用已校验的备份账户覆盖除稳定标识外的全部持久化字段；值相同的字段不写，避免把没变的账户算作修改。
    func overwrite(with other: Account) {
        setIfChanged(\.typeRawValue, to: other.typeRawValue)
        setIfChanged(\.templateID, to: other.templateID)
        setIfChanged(\.name, to: other.name)
        setIfChanged(\.note, to: other.note)
        setIfChanged(\.lastFourDigits, to: other.lastFourDigits)
        setIfChanged(\.balance, to: other.balance)
        setIfChanged(\.openingBalance, to: other.openingBalance)
        setIfChanged(\.currencyCode, to: other.currencyCode)
        setIfChanged(\.createdAt, to: other.createdAt)
        setIfChanged(\.updatedAt, to: other.updatedAt)
        setIfChanged(\.deactivatedAt, to: other.deactivatedAt)
        setIfChanged(\.excludedFromNetWorth, to: other.excludedFromNetWorth)
        setIfChanged(\.foreignCurrencyCode, to: other.foreignCurrencyCode)
    }
}

extension BookkeepingCategory {
    /// 用已校验的备份分类覆盖除稳定标识外的全部持久化字段；值相同的字段不写。
    func overwrite(with other: BookkeepingCategory) {
        setIfChanged(\.directionRawValue, to: other.directionRawValue)
        setIfChanged(\.key, to: other.key)
        setIfChanged(\.customName, to: other.customName)
        setIfChanged(\.symbolName, to: other.symbolName)
        setIfChanged(\.sortIndex, to: other.sortIndex)
        setIfChanged(\.updatedAt, to: other.updatedAt)
        setIfChanged(\.deletedAt, to: other.deletedAt)
        setIfChanged(\.replacementKey, to: other.replacementKey)
    }
}

extension AccountTransaction {
    /// 用已校验的备份流水覆盖除稳定标识外的全部持久化字段；值相同的字段不写，
    /// 整体恢复时没变的流水不会被算作修改、也不会进入同步登记。
    func overwrite(with other: AccountTransaction) {
        setIfChanged(\.accountID, to: other.accountID)
        setIfChanged(\.typeRawValue, to: other.typeRawValue)
        setIfChanged(\.categoryRawValue, to: other.categoryRawValue)
        setIfChanged(\.amount, to: other.amount)
        setIfChanged(\.balanceBefore, to: other.balanceBefore)
        setIfChanged(\.balanceAfter, to: other.balanceAfter)
        setIfChanged(\.balanceDelta, to: other.balanceDelta)
        setIfChanged(\.counterpartAccountID, to: other.counterpartAccountID)
        setIfChanged(\.currencyCode, to: other.currencyCode)
        setIfChanged(\.transactionDay, to: other.transactionDay)
        setIfChanged(\.note, to: other.note)
        setIfChanged(\.savedAt, to: other.savedAt)
        setIfChanged(\.recurringRuleID, to: other.recurringRuleID)
        setIfChanged(\.originalAmount, to: other.originalAmount)
        setIfChanged(\.originalCurrencyCode, to: other.originalCurrencyCode)
        setIfChanged(\.exchangeRate, to: other.exchangeRate)
        setIfChanged(\.counterpartAmount, to: other.counterpartAmount)
        setIfChanged(\.refundedAmount, to: other.refundedAmount)
    }
}

// MARK: - 记录校验（恢复备份和应用同步记录共用）
//
// 每类记录只在这里把 DTO 转成模型，恢复备份与 `SyncRecordApplier` 都走这一份，新增字段时不会漏掉其中一边。
// 批次级约束（标识重复、账户或分类是否存在）由调用方按各自场景判断。

extension BackupAccount {
    /// 校验名称、类型和币种，并转换为尚未插入 context 的账户。
    ///
    /// 余额口径由调用方决定：恢复备份取备份里的当前余额；同步记录不带余额，取期初余额，之后由调用方统一重算。
    /// 未知账户类型原样保留：模型允许未来类型，由展示层安全降级。
    ///
    /// - Parameters:
    ///   - balance: 写入的当前余额。
    ///   - openingBalance: 写入的期初余额；为空时等于 `balance`。
    /// - Returns: 已校验的账户。
    /// - Throws: 名称清理后为空、类型缺失或币种格式不合法时抛出 `BackupImportError.invalidContent`。
    @MainActor
    func validatedAccount(balance: Decimal, openingBalance: Decimal?) throws -> Account {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !type.isEmpty,
              BookkeepingCurrency.isWellFormed(currencyCode)
        else { throw BackupImportError.invalidContent }
        return Account(
            id: id,
            typeRawValue: type,
            templateID: templateID,
            name: name,
            note: note,
            lastFourDigits: lastFourDigits,
            balance: balance,
            openingBalance: openingBalance,
            currencyCode: currencyCode,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deactivatedAt: deactivatedAt,
            excludedFromNetWorth: excludedFromNetWorth,
            // 格式已在解码时校验；和账本币种相同时 `isForeignCurrency` 自然按普通账户算
            foreignCurrencyCode: foreignCurrencyCode
        )
    }
}

extension BackupTransaction {
    /// 按持久化字段规则校验，并转换为尚未插入 context 的流水。
    ///
    /// 只校验流水自身的字段组合；所属账户和分类是否存在由调用方判断。
    ///
    /// - Returns: 已校验的流水，包含所属周期规则。
    /// - Throws: 币种格式不合法或金额格式不合法时抛出 `BackupImportError.invalidContent`；
    ///   字段组合不合法时抛出 `AccountTransactionValidationError`。
    @MainActor
    func validatedTransaction() throws -> AccountTransaction {
        // 记录自己的币种原样写入（其他设备改过币种的流水也要能收下），只校验格式
        guard BookkeepingCurrency.isWellFormed(currencyCode) else { throw BackupImportError.invalidContent }
        let record = try AccountTransaction.validatingPersistedFields(
            id: id,
            accountID: accountID,
            typeRawValue: type,
            categoryRawValue: category,
            amount: try BackupImportService.optionalDecimal(from: amount),
            balanceBefore: try BackupImportService.optionalDecimal(from: balanceBefore),
            balanceAfter: try BackupImportService.optionalDecimal(from: balanceAfter),
            balanceDelta: try BackupImportService.optionalDecimal(from: balanceDelta),
            counterpartAccountID: counterpartAccountID,
            currencyCode: currencyCode,
            transactionDay: transactionDay,
            note: note ?? "",
            savedAt: savedAt,
            // 退款金额不合法时按没有退款收下
            refundedAmount: try? BackupImportService.optionalDecimal(from: refundedAmount)
        )
        record.recurringRuleID = recurringRuleID
        // 原币字段不合法时按普通记录收下，主货币金额照常可用
        record.setForeignAmount(foreign?.validated(allowsZero: record.refund != nil))
        // 转入金额不合法时按同币种转账收下（转入金额等于转出金额）
        if record.transactionType == .transfer,
           let counterpartAmount = try? BackupImportService.optionalDecimal(from: counterpartAmount),
           counterpartAmount > 0, AccountAmountParser.hasCNYPrecision(counterpartAmount) {
            record.counterpartAmount = counterpartAmount
        }
        return record
    }
}

extension BackupCategory {
    /// 校验方向、key、图标和预置分类约束，并转换为尚未插入 context 的分类。
    ///
    /// 预置分类的名称和图标固定，统一写回默认图标，不采用记录里的值。
    ///
    /// - Returns: 已校验的分类。
    /// - Throws: 方向或 key 不合法、图标为空、预置分类标识不匹配、「其他」被标记删除、
    ///   自定义分类缺少名称时抛出 `BackupImportError.invalidContent`。
    @MainActor
    func validatedCategory() throws -> BookkeepingCategory {
        guard let entryDirection = BookkeepingEntryType(rawValue: direction),
              BookkeepingCategoryKey.isValid(key, direction: entryDirection),
              !symbolName.isEmpty
        else { throw BackupImportError.invalidContent }

        let preset = BookkeepingCategoryKey.preset(direction: entryDirection, key: key)
        if let preset {
            // 「其他」是删除迁移的兜底目标，必须始终可用。
            guard id == preset.id,
                  deletedAt == nil || key != BookkeepingCategoryKey.other
            else { throw BackupImportError.invalidContent }
        } else if LocalCategoryRepository.cleanedName(customName ?? "").isEmpty {
            throw BackupImportError.invalidContent
        }
        return BookkeepingCategory(
            id: id,
            direction: entryDirection,
            key: key,
            customName: preset == nil ? customName : nil,
            symbolName: preset?.symbolName ?? symbolName,
            sortIndex: sortIndex,
            updatedAt: updatedAt,
            deletedAt: deletedAt,
            replacementKey: replacementKey
        )
    }
}

extension BackupSubscription {
    /// 校验并转换为尚未插入 context 的订阅；恢复备份和应用同步记录共用。
    ///
    /// 频率、分类、渠道、状态只要求非空：新版本加的值原样保留，旧版本按「其他」或「只展示不计算」处理。
    /// 不要求它管理的周期记账规则存在。开始日、试用结束日无效时当作没填，价格变化只留合法的几条，都不让整条订阅失败。
    ///
    /// - Returns: 已校验的订阅。
    /// - Throws: 名称、金额、日期或提醒天数不合法时抛出 `BackupImportError.invalidContent`。
    @MainActor
    func validatedSubscription() throws -> UserSubscription {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty,
              trimmedName.count <= LocalUserSubscriptionRepository.nameLengthLimit,
              let amount = BackupImportService.decimal(from: amount),
              amount > 0,
              AccountAmountParser.hasCNYPrecision(amount),
              !frequency.isEmpty,
              !category.isEmpty,
              !channel.isEmpty,
              !status.isEmpty,
              TransactionDay.isValid(anchorDay),
              accessEndDay.map(TransactionDay.isValid) ?? true,
              reminderDaysBefore.map(UserSubscriptionReminderOption.validRange.contains) ?? true
        else { throw BackupImportError.invalidContent }
        let subscription = UserSubscription(
            id: id,
            name: trimmedName,
            amount: amount,
            frequencyRawValue: frequency,
            anchorDay: anchorDay,
            categoryRawValue: category,
            channelRawValue: channel,
            statusRawValue: status,
            accessEndDay: accessEndDay,
            reminderDaysBefore: reminderDaysBefore,
            note: note,
            recurringRuleID: recurringRuleID,
            createdAt: createdAt,
            updatedAt: updatedAt,
            startDay: startDay.flatMap { TransactionDay.isValid($0) ? $0 : nil },
            trialEndDay: trialEndDay.flatMap { TransactionDay.isValid($0) ? $0 : nil }
        )
        subscription.setForeignAmount(foreign?.validated)
        subscription.priceHistory = priceHistory
        return subscription
    }
}

extension BackupBudget {
    /// 校验并转换为尚未插入 context 的预算；恢复备份和应用同步记录共用。
    ///
    /// 不要求它管的分类存在：分类删了以后预算页不显示它，分类恢复了还在。
    ///
    /// - Returns: 已校验的预算。
    /// - Throws: 标识和分类对不上、分类格式或金额不合法时抛出 `BackupImportError.invalidContent`。
    @MainActor
    func validatedBudget() throws -> SpendingBudget {
        guard id == SpendingBudget.id(categoryKey: categoryKey),
              categoryKey.map({ BookkeepingCategoryKey.isValid($0, direction: .expense) }) ?? true,
              let amount = BackupImportService.decimal(from: amount),
              SpendingBudget.isValid(amount: amount)
        else { throw BackupImportError.invalidContent }
        return SpendingBudget(categoryKey: categoryKey, amount: amount, createdAt: createdAt, updatedAt: updatedAt)
    }
}

extension BackupSmallLedger {
    /// 校验并转换为尚未插入 context 的小账本；恢复备份和应用同步记录共用。
    ///
    /// 不限制名字长度、不查重名：两台设备离线时可能各建了一本同名的，都收下。
    ///
    /// - Returns: 已校验的小账本。
    /// - Throws: 名字是空的时抛出 `BackupImportError.invalidContent`。
    @MainActor
    func validatedLedger() throws -> SmallLedger {
        guard let name = SmallLedger.sanitizedName(name) else { throw BackupImportError.invalidContent }
        return SmallLedger(id: id, name: name, countsInMonth: countsInMonth, createdAt: createdAt, updatedAt: updatedAt)
    }
}

extension BackupSmallLedgerLink {
    /// 转换为尚未插入 context 的关系；恢复备份和应用同步记录共用。
    @MainActor
    func makeLink() -> SmallLedgerLink {
        SmallLedgerLink(id: id, smallLedgerID: smallLedgerID)
    }
}

extension BackupRecurringRule {
    /// 校验并转换为尚未插入 context 的规则；恢复备份和应用同步记录共用。
    ///
    /// 不要求账户或分类当前可用：账户删除、分类迁移后规则仍可能短暂引用它们，展示层会提示，生成时会跳过。
    ///
    /// - Returns: 已校验的规则。
    /// - Throws: 方向、分类格式、金额或日期不合法时抛出 `BackupImportError.invalidContent`。
    @MainActor
    func validatedRule() throws -> RecurringRule {
        guard let direction = BookkeepingEntryType(rawValue: entryType),
              BookkeepingCategoryKey.isValid(categoryKey, direction: direction),
              let amount = BackupImportService.decimal(from: amount),
              amount > 0,
              AccountAmountParser.hasCNYPrecision(amount),
              !frequency.isEmpty,
              TransactionDay.isValid(anchorDay),
              TransactionDay.isValid(nextDueDay),
              endDay.map(TransactionDay.isValid) ?? true
        else { throw BackupImportError.invalidContent }
        let rule = RecurringRule(
            id: id,
            entryTypeRawValue: entryType,
            accountID: accountID,
            categoryKey: categoryKey,
            amount: amount,
            note: note,
            frequencyRawValue: frequency,
            anchorDay: anchorDay,
            nextDueDay: nextDueDay,
            endDay: endDay,
            pausedAt: pausedAt,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        rule.setForeignAmount(foreign?.validated)
        return rule
    }
}
