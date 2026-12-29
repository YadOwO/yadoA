#if DEBUG
import SwiftUI

/// 「开发 › 同步和本机数据」：云端同步状态、用户 ID，以及让下一次冷启动模拟账本打不开
/// （见 `LocalDataFailureSimulation`，用来看阻断页的错误编号、发邮件和导出）。
struct DeveloperDataView: View {
    @Environment(\.locale) private var locale
    @Environment(AuthStore.self) private var authStore

    /// 同步引擎；预览中没有注入时为 nil。
    @Environment(SyncEngine.self) private var syncEngine: SyncEngine?

    /// 同步生命周期，提供本机同步状态快照；预览中没有注入时为 nil。
    @Environment(SyncLifecycle.self) private var syncLifecycle: SyncLifecycle?

    /// 下次冷启动时是否模拟账本打不开；启动时读一次就清掉，见 `LocalDataFailureSimulation`。
    @AppStorage(LocalDataFailureSimulation.storageKey) private var simulatesLocalDataFailure = false

    var body: some View {
        Form {
            Section(text("developer.section.sync")) {
                DeveloperInfoRow(titleKey: "developer.sync.endpoint", value: AuthConfig.syncServiceURL.absoluteString)
                DeveloperInfoRow(titleKey: "developer.sync.status", value: syncStatusDescription)
                if let state = syncLifecycle?.state {
                    DeveloperInfoRow(titleKey: "developer.sync.enabled", value: state.isEnabled ? "true" : "false")
                    DeveloperInfoRow(titleKey: "developer.sync.boundUser", value: state.boundUserID ?? "—")
                    DeveloperInfoRow(titleKey: "developer.sync.epoch", value: String(state.epoch))
                    DeveloperInfoRow(titleKey: "developer.sync.since", value: String(state.since))
                    DeveloperInfoRow(titleKey: "developer.sync.deviceID", value: state.deviceID.uuidString.lowercased())
                    DeveloperInfoRow(titleKey: "developer.sync.lastSynced", value: state.lastSyncedAt.map(formatted) ?? "—")
                }
                DeveloperInfoRow(titleKey: "developer.sync.oversized", value: String(syncEngine?.oversizedRecordCount ?? 0))
            }

            Section(text("developer.section.account")) {
                DeveloperInfoRow(titleKey: "developer.account.userID", value: authStore.userID ?? "—")
            }

            localDataSection
        }
        .developerPage("developer.page.data")
        .onAppear { syncLifecycle?.refreshState() }
    }

    /// 本地数据：打开后只有下一次冷启动模拟账本打不开（错误编号 `NSCocoa-134110/NSCocoa-640`），原账本文件不动。
    ///
    /// dev 包和 DebugProd 包都显示；那次启动内重试也一直失败，再下一次启动自动恢复正常。
    private var localDataSection: some View {
        Section {
            Toggle(isOn: $simulatesLocalDataFailure) {
                Text(text("developer.localData.simulateFailure"))
            }
            .accessibilityIdentifier("developer-simulate-local-data-failure")
        } header: {
            Text(text("developer.section.localData"))
        } footer: {
            Text(text("developer.localData.footer"))
        }
    }

    /// 同步引擎当前状态的原始描述，失败时带上具体原因，便于排查。
    private var syncStatusDescription: String {
        guard let syncEngine else { return "—" }
        switch syncEngine.status {
        case .idle: return "idle"
        case .syncing: return "syncing"
        case let .failed(failure): return "failed: \(String(describing: failure))"
        case let .epochMismatch(currentEpoch): return "epochMismatch: \(currentEpoch)"
        }
    }

    /// 按应用当前语言格式化日期时间（精确到秒）。
    private func formatted(_ date: Date) -> String {
        DeveloperInfoRow.formatted(date, locale: locale)
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
#endif
