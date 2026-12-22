import Combine
import Foundation

/// 账户处置流程的提交状态。
enum AccountLifecycleSubmissionState: Equatable {
    /// 尚未提交或上一次提交失败后可重试。
    case editing

    /// 正在执行最终的生命周期命令。
    case saving

    /// 最终状态已漂移，需要重新预检和确认。
    case needsRefresh
}

/// 账户生命周期页面注入的同步保存动作。
typealias AccountLifecycleSaveAction = @MainActor (AccountDisposalExpectation) throws -> Void

/// 账户处置流程可向界面展示的错误类型。
enum AccountLifecycleFlowError: Equatable {
    /// 仓库返回的可分类领域错误。
    case repository(AccountRepositoryError)

    /// 非仓库错误，例如 SwiftData I/O 或注入的保存故障。
    case unexpected

    /// 是否需要关闭旧确认并重新读取处置计划。
    var isStateChanged: Bool {
        self == .repository(.expectedStateChanged)
    }
}

/// 管理账户删除/停用确认内容并防止重复提交。
@MainActor
final class AccountLifecycleFlow: ObservableObject {
    /// 用户当前选择的处置预期。
    @Published private(set) var expectation: AccountDisposalExpectation

    /// 当前提交状态。
    @Published private(set) var submissionState: AccountLifecycleSubmissionState = .editing

    /// 最近一次提交错误；失败时保留确认内容供重试。
    @Published private(set) var lastError: AccountLifecycleFlowError?

    /// 注入的账户生命周期保存动作。
    private let saveAction: AccountLifecycleSaveAction

    /// 创建一条账户生命周期流程。
    init(
        expectation: AccountDisposalExpectation,
        saveAction: @escaping AccountLifecycleSaveAction
    ) {
        self.expectation = expectation
        self.saveAction = saveAction
    }

    /// 保存进行中时阻止重复提交。
    var isSaving: Bool { submissionState == .saving }

    /// 更新接替者、无默认确认，以及彻底删除时流水的处理方式；不会把删除变成停用，反过来也不会。
    ///
    /// - Parameters:
    ///   - replacementAccountID: 接替默认账户的账户；不需要或没选时为空。
    ///   - allowsNoDefault: 用户是否确认继续且不设置默认账户。
    ///   - transactions: 流水保留还是一并删除；为 `nil` 或当前动作不是彻底删除时保持不变。
    func update(
        replacementAccountID: UUID?,
        allowsNoDefault: Bool,
        transactions: AccountTransactionDisposition? = nil
    ) {
        guard !isSaving else { return }
        var action = expectation.action
        if let transactions, case .deletePermanently = action {
            action = .deletePermanently(transactions: transactions)
        }
        expectation = AccountDisposalExpectation(
            accountID: expectation.accountID,
            action: action,
            expectedDefaultAccountID: expectation.expectedDefaultAccountID,
            replacementAccountID: replacementAccountID,
            allowsNoDefault: allowsNoDefault,
            expectedTransactionCount: expectation.expectedTransactionCount
        )
    }

    /// 提交账户处置；状态漂移单独标记，要求用户重新确认。
    func submit(
        onSaved: @MainActor () -> Void = {},
        onNeedsRefresh: @MainActor () -> Void = {}
    ) {
        guard !isSaving else { return }
        submissionState = .saving
        lastError = nil

        do {
            try saveAction(expectation)
            submissionState = .editing
            onSaved()
        } catch let error as AccountRepositoryError {
            lastError = .repository(error)
            submissionState = error == .expectedStateChanged ? .needsRefresh : .editing
            if error == .expectedStateChanged {
                onNeedsRefresh()
            }
        } catch {
            lastError = .unexpected
            submissionState = .editing
        }
    }
}
