import SwiftData
import SwiftUI

/// 在本地数据就绪后创建同步引擎和生命周期服务：启动时同步一次，回到前台时再同步，并把两者注入环境供设置页使用。
///
/// 引擎只在开启了同步、且本机绑定的账号就是当前登录账号时才真正请求服务端，未开启时这里没有任何网络活动。
/// 中国大陆地区同意隐私政策之前引擎照常创建（只动本地数据），但不 `start`，回前台和登录后也不 `syncNow`；同意后立即启动。
/// 这里还负责两个全局提示：登录成功、登录页关闭后询问一次是否开启同步；云端被其他设备清空时让用户选择如何处理。
private struct SyncEngineHostModifier: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale
    @Environment(AuthStore.self) private var authStore
    @Environment(SignInPresentation.self) private var signInPresentation
    @Environment(\.scenePhase) private var scenePhase
    /// 隐私政策同意状态；预览中没有注入时为 nil，按允许联网处理。
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?

    /// App 生命周期内唯一的同步引擎。
    @State private var engine: SyncEngine?

    /// 与引擎共用同步接口和状态的生命周期服务。
    @State private var lifecycle: SyncLifecycle?

    /// 刚登录成功，等登录页关闭后询问是否开启同步。
    @State private var isEnablePromptPending = false

    /// 是否正在询问开启同步。
    @State private var isEnablePromptPresented = false

    /// 是否正在提示云端已被其他设备清空。
    @State private var isEpochMismatchAlertPresented = false

    /// 同步服务地址已核对完、引擎可以启动；核对失败时保持 false，本次启动不同步。
    @State private var isEndpointReady = false

    /// 生命周期操作失败时的文案键。
    @State private var errorKey: String?

    /// 首次引导是否已完成；引导进行中由引导自己询问是否同步，这里不再弹询问。
    @AppStorage(OnboardingStore.completedKey) private var isOnboardingCompleted = false

    func body(content: Content) -> some View {
        content
            .environment(engine)
            .environment(lifecycle)
            .task {
                guard engine == nil else { return }
                let authStore = authStore
                let endpoint = AuthConfig.syncServiceURL
                // 不固定地址：线上的服务器地区登录时才定下，接口每次请求都读当前地址
                let api = SyncAPI { try await authStore.accessTokenForSyncService() }
                let engine = SyncEngine(
                    container: modelContext.container,
                    api: api,
                    currentUserID: { authStore.userID }
                )
                let lifecycle = SyncLifecycle(container: modelContext.container, api: api, engine: engine)
                self.engine = engine
                self.lifecycle = lifecycle
                do {
                    // 同步服务地址变了时，旧绑定和进度对新服务无效，先解除绑定。
                    // 没登录时不核对：登录失效被自动退出时服务器地区已清回默认的美国，同步绑定却按设计保留，
                    // 这时拿默认地址比会把广州账号的绑定误清掉；等重新登录后由 resumeAfterSignIn 按真正的地区核对。
                    // 没登录时绑定的账号不是当前账号，引擎不会发请求，跳过是安全的。
                    if authStore.isAuthenticated {
                        try lifecycle.resetIfEndpointChanged(to: endpoint)
                    }
                } catch {
                    // 台账没清掉时不能按旧进度请求新服务，本次启动不同步
                    errorKey = SyncMessages.localizationKey(forLifecycleError: error)
                    return
                }
                isEndpointReady = true
                startIfAllowed()
            }
            // 同意隐私政策后立即启动引擎
            .onChange(of: privacyAgreement?.allowsNetwork ?? true) { _, allowed in
                if allowed {
                    startIfAllowed()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, isNetworkAllowed {
                    engine?.syncNow()
                }
            }
            .onChange(of: authStore.isAuthenticated) { wasAuthenticated, isAuthenticated in
                if !wasAuthenticated, isAuthenticated {
                    isEnablePromptPending = true
                    presentEnablePromptIfReady()
                    Task { await resumeAfterSignIn() }
                }
            }
            .onChange(of: signInPresentation.isPresented) { _, _ in
                presentEnablePromptIfReady()
            }
            .onChange(of: engine?.status) { _, status in
                if case .epochMismatch = status {
                    isEpochMismatchAlertPresented = true
                }
            }
            .alert(text("sync.enablePrompt.title"), isPresented: $isEnablePromptPresented) {
                Button(text("sync.enablePrompt.enable")) {
                    Task { await enableSync() }
                }
                .accessibilityIdentifier("sync-enable-prompt-enable")

                Button(text("sync.enablePrompt.later"), role: .cancel) {}
            } message: {
                Text(text("sync.enablePrompt.message"))
            }
            .alert(text("sync.epochMismatch.title"), isPresented: $isEpochMismatchAlertPresented) {
                Button(text("sync.epochMismatch.upload")) {
                    Task { await resolveEpochMismatch(.uploadLocalData) }
                }
                Button(text("sync.epochMismatch.stop")) {
                    Task { await resolveEpochMismatch(.stopSyncing) }
                }
                Button(text("sync.epochMismatch.later"), role: .cancel) {}
            } message: {
                Text(text("sync.epochMismatch.message"))
            }
            .alert(
                text("sync.error.title"),
                isPresented: Binding(get: { errorKey != nil }, set: { if !$0 { errorKey = nil } })
            ) {
                Button(text("common.close"), role: .cancel) {}
            } message: {
                Text(text(errorKey ?? ""))
            }
    }

    /// 登录成功后核对同步服务地址，再恢复同步。
    ///
    /// 线上按登录时的 App Store 地区连美国或广州，这次登录的地区可能和上次绑定时不同；两边账号不通，
    /// 旧绑定和进度对新服务无效，先解除绑定（本机数据保留）。地址没变时直接同步：
    /// 之前绑定的就是这个账号（例如登录失效后重新登录）时由此恢复同步。
    private func resumeAfterSignIn() async {
        guard isEndpointReady, let lifecycle else { return }
        do {
            try await lifecycle.resetIfEndpointChangedSuspendingEngine(to: AuthConfig.syncServiceURL)
        } catch {
            // 台账没清掉时不能按旧进度请求新服务，这次不同步
            errorKey = SyncMessages.localizationKey(forLifecycleError: error)
            return
        }
        if isNetworkAllowed {
            engine?.syncNow()
        }
    }

    /// 是否允许联网；没注入同意状态时按允许处理。
    private var isNetworkAllowed: Bool {
        privacyAgreement?.allowsNetwork ?? true
    }

    /// 同步服务地址核对完成且允许联网时启动引擎；两个条件谁后满足都由这里统一把关。
    private func startIfAllowed() {
        guard isEndpointReady, isNetworkAllowed else { return }
        engine?.start()
    }

    /// 登录页关闭后，本机数据还没绑定任何账号时询问一次是否开启同步。
    ///
    /// 已绑定当前账号时同步会自动恢复；已绑定其他账号时开启会被拒绝，到同步设置页再说明原因。
    private func presentEnablePromptIfReady() {
        guard isEnablePromptPending, !signInPresentation.isPresented else { return }
        isEnablePromptPending = false
        // 引导里登录时，同步由引导的“要把账本同步到云端吗”一行询问
        guard isOnboardingCompleted, authStore.isAuthenticated, let lifecycle else { return }
        lifecycle.refreshState()
        if !lifecycle.state.isBound {
            isEnablePromptPresented = true
        }
    }

    /// 用当前账号开启同步。
    private func enableSync() async {
        guard let lifecycle, let userID = authStore.userID else {
            errorKey = SyncMessages.localizationKey(for: .notSignedIn)
            return
        }
        do {
            try await lifecycle.enable(userID: userID)
        } catch {
            errorKey = SyncMessages.localizationKey(forLifecycleError: error)
        }
    }

    /// 处理云端被其他设备清空。
    private func resolveEpochMismatch(_ resolution: SyncEpochMismatchResolution) async {
        guard let lifecycle else { return }
        do {
            try await lifecycle.resolveEpochMismatch(resolution)
        } catch {
            errorKey = SyncMessages.localizationKey(forLifecycleError: error)
        }
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

extension View {
    /// 挂载云端同步引擎；需要放在已注入 `modelContainer`、`AuthStore` 和 `SignInPresentation` 的视图上。
    func syncEngineHost() -> some View {
        modifier(SyncEngineHostModifier())
    }
}
