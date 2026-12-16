import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// 从 yadoA 备份文件恢复数据的入口及其选择、确认、失败和完成反馈。
struct DataImportEntryView: View {
    @Environment(\.locale) private var locale
    @StateObject private var flow: DataImportFlow
    @State private var isPresentingPicker = false

    /// 正在进行的整体数据操作；恢复期间和清除、撤销入口互斥。
    private var activity: DataOperationActivity { .shared }

    /// 使用当前应用容器创建恢复流程。
    init(container: ModelContainer) {
        let service = BackupImportService(container: container)
        let undoService = DataUndoService(container: container)
        _flow = StateObject(
            wrappedValue: DataImportFlow(
                prepareAction: { try await service.prepare(from: $0) },
                // 替换前先存一份撤销快照；快照存不下来就不恢复，现有数据保持原样。
                restoreAction: { plan in
                    // 不管成功还是失败，结束后都丢掉预先校验好的记录，不让几万个未插入的模型留在内存里
                    defer { service.discardPreparedRecords() }
                    let didRun = try await DataOperationActivity.shared.run {
                        try await undoService.performResponsively(.restore) { try service.restore(plan) }
                    }
                    // 清除或撤销正在进行（入口已禁用，正常走不到）：不恢复，按失败提示
                    if !didRun { throw BackupImportError.restoreFailed }
                },
                discardAction: { service.discardPreparedRecords() }
            )
        )
    }

    var body: some View {
        // 触感单独挂在外层，避免和下面一长串弹窗修饰符放在同一个表达式里拖慢类型检查
        entry
            // 只在提示刚出现时震一次，关闭提示回到空闲不震
            .appHaptic(.success, trigger: flow.completedPlan != nil) { _, isShown in isShown }
            .appHaptic(.error, trigger: flow.failure != nil) { _, isShown in isShown }
    }

    /// 导入按钮及其文件选择、确认、失败和完成弹窗。
    private var entry: some View {
        Button {
            #if DEBUG
            // UI 自动化无法稳定驱动系统文件选择器，改为直接载入隔离夹具备份。
            if let fixtureURL = BackupImportUITestFixture.backupFileURL() {
                flow.loadBackup(from: fixtureURL)
                return
            }
            #endif
            isPresentingPicker = true
        } label: {
            Label {
                Text(text("account.management.import.title"))
            } icon: {
                // 读取校验和恢复进行中在图标位置转圈
                if flow.isWorking {
                    ProgressView()
                } else {
                    Image(systemName: "square.and.arrow.down")
                }
            }
        }
        .disabled(flow.isWorking || activity.isRunning)
        .accessibilityIdentifier("account-management-import-data")
        .fileImporter(
            isPresented: $isPresentingPicker,
            // 经聊天工具转发的备份可能丢失自定义类型，同时允许普通 JSON。
            allowedContentTypes: [BackupFileType.yadoABackup, .json]
        ) { result in
            switch result {
            case let .success(url):
                flow.loadBackup(from: url)
            case .failure:
                flow.failSelection()
            }
        }
        .alert(
            text("account.management.import.confirm.title"),
            isPresented: isPresented(flow.pendingPlan),
            presenting: flow.pendingPlan
        ) { plan in
            Button(
                text("account.management.import.confirm.action"),
                role: plan.replacesExistingData ? .destructive : nil
            ) {
                flow.confirmRestore()
            }
            .accessibilityIdentifier("account-management-import-confirm")

            Button(text("common.cancel"), role: .cancel) {
                flow.dismiss()
            }
            .accessibilityIdentifier("account-management-import-cancel")
        } message: { plan in
            Text(confirmationMessage(for: plan))
        }
        .alert(
            text("account.management.import.error.title"),
            isPresented: isPresented(flow.failure),
            presenting: flow.failure
        ) { _ in
            Button(text("common.close"), role: .cancel) {
                flow.dismiss()
            }
        } message: { error in
            Text(text(Self.messageKey(for: error)))
        }
        .alert(
            text("account.management.import.success.title"),
            isPresented: isPresented(flow.completedPlan),
            presenting: flow.completedPlan
        ) { _ in
            Button(text("common.done")) {
                flow.dismiss()
            }
            .accessibilityIdentifier("account-management-import-done")
        } message: { plan in
            Text(summary(for: plan) + "\n\n" + undoHint)
        }
    }

    /// 将状态机中的可选值转换为系统 Alert 的布尔绑定；关闭提示即回到空闲。
    ///
    /// 只有当前仍处于该提示对应的状态时才复位，避免确认按钮推进状态后
    /// 被系统随后的关闭回调覆盖。
    private func isPresented<Value: Equatable>(_ value: @autoclosure @escaping () -> Value?) -> Binding<Bool> {
        Binding(
            get: { value() != nil },
            set: { isPresented in
                if !isPresented, value() != nil {
                    flow.dismiss()
                }
            }
        )
    }

    /// 确认提示正文：备份摘要；备份币种和当前账本币种不同时说明币种会跟着变；本地已有数据时追加整体替换说明，最后说明可以撤销。
    private func confirmationMessage(for plan: BackupImportPlan) -> String {
        var parts = [summary(for: plan)]
        if plan.changesCurrency, let backupCurrencyCode = plan.backupCurrencyCode {
            parts.append(currencyChangeNote(from: plan.currentCurrencyCode, to: backupCurrencyCode))
        }
        if plan.replacesExistingData {
            parts.append(text("account.management.import.confirm.replace_warning"))
            parts.append(text("account.management.import.confirm.chat_note"))
        }
        parts.append(undoHint)
        return parts.joined(separator: "\n\n")
    }

    /// 恢复后账本币种会改成备份币种的说明：只换符号，金额不换算。
    ///
    /// - Parameters:
    ///   - current: 当前账本币种。
    ///   - backup: 备份的账本币种。
    private func currencyChangeNote(from current: String, to backup: String) -> String {
        String(
            format: text("account.management.import.confirm.currency"),
            locale: locale,
            currencyLabel(backup),
            currencyLabel(current)
        )
    }

    /// 币种的「名称（代码）」写法，例如「美元（USD）」。
    private func currencyLabel(_ code: String) -> String {
        "\(BookkeepingCurrency.displayName(for: code, locale: locale)) (\(code))"
    }

    /// 恢复后多少天内、在哪里可以撤销的说明。
    private var undoHint: String {
        String(
            format: text("account.management.import.undo_hint"),
            locale: locale,
            DataUndoPolicy.retentionDays
        )
    }

    /// 备份导出时间与记录数量的本地化摘要。
    private func summary(for plan: BackupImportPlan) -> String {
        String(
            format: text("account.management.import.summary"),
            locale: locale,
            plan.exportedAt.formatted(
                Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale)
            ),
            plan.accountCount,
            plan.transactionCount
        )
    }

    /// 不同失败类别对应的本地化正文键。
    private static func messageKey(for error: BackupImportError) -> String {
        switch error {
        case .fileUnreadable:
            "account.management.import.error.unreadable"
        case .fileTooLarge:
            "account.management.import.error.too_large"
        case .invalidFormat, .invalidContent:
            "account.management.import.error.invalid"
        case .unsupportedVersion:
            "account.management.import.error.unsupported_version"
        case .restoreFailed:
            "account.management.import.error.failed"
        }
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
