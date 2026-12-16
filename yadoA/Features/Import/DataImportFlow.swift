import Combine
import Foundation

/// 数据恢复流程的可观察状态。
enum DataImportState: Equatable {
    /// 尚未选择备份，或上一次流程已结束。
    case idle

    /// 正在读取和校验所选备份。
    case loading

    /// 备份已通过校验，等待用户确认替换本地数据。
    case confirming(BackupImportPlan)

    /// 用户已确认，正在保存撤销快照并替换本地数据。
    case restoring(BackupImportPlan)

    /// 读取、校验或写入失败，用户关闭提示后可重新选择文件。
    case failed(BackupImportError)

    /// 恢复已完成，等待用户关闭结果提示。
    case succeeded(BackupImportPlan)
}

/// 在主 actor 上协调「选择文件 → 校验 → 确认 → 恢复」的状态机。
///
/// 只有用户在确认提示中明确同意后才会写入存储；
/// 校验失败和取消都不会触碰现有数据。
/// 读取校验和恢复都是异步的：进入 `.loading` / `.restoring` 的状态在调用当下就同步切换，
/// 入口可以立刻转圈，提示框关闭时的回调也不会把正在进行的流程复位。
@MainActor
final class DataImportFlow: ObservableObject {
    /// 当前恢复状态；视图据此控制确认、失败和完成提示。
    @Published private(set) var state: DataImportState = .idle

    /// 读取并校验备份文件的动作；生产环境由 `BackupImportService` 提供。
    private let prepareAction: (URL) async throws -> BackupImportPlan

    /// 用户确认后执行的整体替换动作。
    private let restoreAction: (BackupImportPlan) async throws -> Void

    /// 用户取消确认时丢弃校验结果的动作；生产环境释放 `BackupImportService` 留下的模型。
    private let discardAction: () -> Void

    /// 使用生产导入服务创建流程。
    ///
    /// - Parameter service: 当前本地财务容器对应的导入服务。
    convenience init(service: BackupImportService) {
        self.init(
            prepareAction: { try await service.prepare(from: $0) },
            restoreAction: { try service.restore($0) },
            discardAction: { service.discardPreparedRecords() }
        )
    }

    /// 创建可注入的恢复流程，供状态机测试覆盖失败与取消路径。
    ///
    /// - Parameters:
    ///   - prepareAction: 读取并校验所选文件的动作。
    ///   - restoreAction: 确认后执行的整体替换动作。
    ///   - discardAction: 用户取消确认时丢弃校验结果的动作；默认不做任何事。
    init(
        prepareAction: @escaping (URL) async throws -> BackupImportPlan,
        restoreAction: @escaping (BackupImportPlan) async throws -> Void,
        discardAction: @escaping () -> Void = {}
    ) {
        self.prepareAction = prepareAction
        self.restoreAction = restoreAction
        self.discardAction = discardAction
    }

    /// 是否正在读取校验或恢复；入口据此转圈并禁止再次触发。
    var isWorking: Bool {
        switch state {
        case .loading, .restoring: true
        case .idle, .confirming, .failed, .succeeded: false
        }
    }

    /// 等待确认的恢复计划；非确认状态返回 `nil`。
    var pendingPlan: BackupImportPlan? {
        guard case let .confirming(plan) = state else { return nil }
        return plan
    }

    /// 当前失败错误；非失败状态返回 `nil`。
    var failure: BackupImportError? {
        guard case let .failed(error) = state else { return nil }
        return error
    }

    /// 已完成恢复的计划；非完成状态返回 `nil`。
    var completedPlan: BackupImportPlan? {
        guard case let .succeeded(plan) = state else { return nil }
        return plan
    }

    /// 读取并校验用户选择的备份文件，成功后进入确认状态。
    ///
    /// 确认提示仍在展示或流程正在进行时拒绝重入，避免计划被悄悄替换。
    ///
    /// - Parameter url: 所选备份文件。
    /// - Returns: 执行读取校验的任务，测试可等待它完成；拒绝重入时为 `nil`。
    @discardableResult
    func loadBackup(from url: URL) -> Task<Void, Never>? {
        guard pendingPlan == nil, !isWorking else { return nil }
        state = .loading
        return Task {
            do {
                state = .confirming(try await prepareAction(url))
            } catch {
                state = .failed(Self.importError(from: error))
            }
        }
    }

    /// 文件选择器自身报错时进入失败状态。
    func failSelection() {
        guard pendingPlan == nil, !isWorking else { return }
        state = .failed(.fileUnreadable)
    }

    /// 用户确认后执行整体替换。
    ///
    /// - Returns: 执行恢复的任务，测试可等待它完成；不在确认状态时为 `nil`。
    @discardableResult
    func confirmRestore() -> Task<Void, Never>? {
        guard let plan = pendingPlan else { return nil }
        state = .restoring(plan)
        return Task {
            do {
                try await restoreAction(plan)
                state = .succeeded(plan)
            } catch {
                state = .failed(Self.importError(from: error))
            }
        }
    }

    /// 关闭确认、失败或完成提示并回到空闲状态；不写入存储。
    ///
    /// 读取校验或恢复进行中时不响应，流程结束后自己切换状态。
    func dismiss() {
        guard !isWorking else { return }
        if pendingPlan != nil {
            discardAction()
        }
        state = .idle
    }

    /// 注入动作不应绕过统一的本地化错误反馈。
    private static func importError(from error: Error) -> BackupImportError {
        error as? BackupImportError ?? .restoreFailed
    }
}
