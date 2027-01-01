import Foundation
import SwiftData

/// 清除本地业务数据边界产生的错误。
enum LocalDataResetError: Error, Equatable {
    /// 读取或保存失败；现有数据保持原样。
    case resetFailed
}

/// 在主 actor 上一次性清除全部本地业务数据的服务。
///
/// 清除范围为账户、账户流水、默认记账账户偏好、分类设置、周期记账规则和同步台账，结果等同于全新安装后的空账本；
/// 分类设置清除后立即补回预置分类的默认值；
/// 备份提醒的两个本机记录（上次备份时间、提醒暂缓截止时间）随账本一起清掉，保存成功后才清；
/// 语言、外观、金额显隐等显示偏好不属于业务数据，不在清除范围内。
/// 全部删除在单一 context 中一次保存，保存失败时回滚，不会留下只删一半的状态。
/// 不直接删除存储文件，避免正在使用的容器失去底层存储。
@MainActor
final class LocalDataResetService {
    /// 应用或测试持有的完整本地财务容器。
    private let container: ModelContainer

    /// 测试可注入的保存前故障点；生产环境默认为空操作。
    private let beforeSave: () throws -> Void

    /// 保存备份提醒记录的 UserDefaults；测试可注入独立套件。
    private let defaults: UserDefaults

    /// 创建本地数据清除服务。
    ///
    /// - Parameters:
    ///   - container: 应用或测试持有的完整本地财务容器。
    ///   - beforeSave: 内存删除完成后、显式保存前执行的故障注入点。
    ///   - defaults: 保存备份提醒记录的 `UserDefaults`，清除成功后从中删掉这些记录。
    init(
        container: ModelContainer,
        beforeSave: @escaping () throws -> Void = {},
        defaults: UserDefaults = .standard
    ) {
        self.container = container
        self.beforeSave = beforeSave
        self.defaults = defaults
    }

    /// 账本里是否还有可清除的内容（账户、流水、周期记账、订阅、预算或小账本）。
    ///
    /// 只剩默认记账账户偏好时视为没有数据：偏好指向的账户已不存在，对用户不可见。
    ///
    /// - Throws: 读取失败时抛出 `LocalDataResetError.resetFailed`。
    func hasData() throws -> Bool {
        let context = container.makeManualSaveContext()
        do {
            return try context.fetchCount(FetchDescriptor<Account>()) > 0
                || context.fetchCount(FetchDescriptor<AccountTransaction>()) > 0
                || context.fetchCount(FetchDescriptor<UserSubscription>()) > 0
                || context.fetchCount(FetchDescriptor<RecurringRule>()) > 0
                || context.fetchCount(FetchDescriptor<SpendingBudget>()) > 0
                || context.fetchCount(FetchDescriptor<SmallLedger>()) > 0
        } catch {
            throw LocalDataResetError.resetFailed
        }
    }

    /// 删除全部账户、流水、记账偏好、分类设置、周期记账规则、订阅、预算、小账本和同步台账，并补回预置分类默认值。
    ///
    /// 台账一并清空、本次删除不登记墓碑：清空是本机行为，是否同时删除云端数据由调用方另行处理。
    /// 保存成功后同时清掉备份提醒的两个本机记录；保存失败时它们保持不动。
    ///
    /// - Throws: 读取或保存失败时抛出 `LocalDataResetError.resetFailed`，
    ///   此时本地数据保持清除前的状态。
    func eraseAll() throws {
        let context = container.makeManualSaveContext()
        do {
            // 新增 @Model 时这里也要补上（和备份、导入、同步、判空一起）
            try deleteAll(AccountTransaction.self, in: context)
            try deleteAll(Account.self, in: context)
            try deleteAll(BookkeepingPreference.self, in: context)
            try deleteAll(BookkeepingCategory.self, in: context)
            try deleteAll(RecurringRule.self, in: context)
            try deleteAll(UserSubscription.self, in: context)
            try deleteAll(SpendingBudget.self, in: context)
            try deleteAll(SmallLedger.self, in: context)
            try deleteAll(SmallLedgerLink.self, in: context)
            try deleteAll(SyncLedgerEntry.self, in: context)
            try deleteAll(AIChatTurnRecord.self, in: context)
            try context.saveOrRollback(tracksSyncChanges: false, beforeSave: beforeSave)
        } catch {
            context.rollback()
            throw LocalDataResetError.resetFailed
        }
        // 账本已清空，上次备份时间和提醒暂缓都不再有意义；保存失败时上面已抛错，走不到这里。
        BackupReminderStore.clear(in: defaults)
        // 订阅都删了，本机记下的订阅名和图标查询结果也一起清掉
        SubscriptionIconStore.clear(in: defaults)
        SubscriptionIconCatalog.clearDismissedRenames(in: defaults)
        // 预置行与被删的行标识相同，放在独立保存里补回，避免同一次保存里先删后插同一唯一标识。
        try? LocalCategoryRepository(container: container).ensurePresets()
        // 对话记录跟随账本一起清空，当前对话段不能再引用已清空的数据
        AIChatImageStore.production.removeAll()
        NotificationCenter.default.post(name: .aiChatContextInvalidated, object: nil)
    }

    /// 清掉账本数据库之外保存的用户内容：上次导入的撤销记录、最近搜索词、记住的习惯、「AI 过程」记录和翻开着、默认记到的小账本，
    /// 里面有人名、商家、卡尾号和用户起的账本名。
    ///
    /// 清空数据、退出登录并清除、注销并清除三处共用；偏好设置里新增的用户内容都要在这里一起清。
    /// 不动数据撤销快照：清空数据要靠它撤销。只在账本清除成功后调用。
    func eraseContentOutsideLedger() {
        BillImportUndoService(container: container).discard()
        defaults.removeObject(forKey: BookkeepingSearchHistory.storageKey)
        Self.removeRetiredContent(from: defaults)
        BookkeepingHabitStore.shared.erase()
        VoiceTraceStore.shared.clear()
        SmallLedgerShelf.shared.erase()
    }

    /// 已经去掉的功能留在偏好设置里的内容，不再读：截图记账「给 AI 的补充」（用户自己写的话），和给它看的默认说明。
    private static let retiredKeys = ["screenshotBookkeeping.aiNote", "screenshotBookkeeping.defaultPrompts"]

    /// 删掉已经去掉的功能留下的内容；App 启动和清除本机数据时都删一次。
    static func removeRetiredContent(from defaults: UserDefaults = .standard) {
        for key in retiredKeys { defaults.removeObject(forKey: key) }
    }

    /// 在 context 里把某类模型的全部记录标记为删除，随本次保存一起提交或回滚。
    ///
    /// 先取出模型再逐条删除，保存失败后回滚仍是安全的。
    /// 不用 `delete(model:where:)` 批量删除：它和这次保存能否一起回滚、删除后界面会不会刷新都没有明确保证，
    /// 清除被打断时不能留下半套数据；逐条删除仍是一次保存里整体提交。
    ///
    /// - Parameters:
    ///   - type: 要清空的模型类型。
    ///   - context: 本次清除独占的 context。
    /// - Throws: 读取记录失败时抛出。
    private func deleteAll<Model: PersistentModel>(_ type: Model.Type, in context: ModelContext) throws {
        try context.fetch(FetchDescriptor<Model>()).forEach(context.delete)
    }
}
