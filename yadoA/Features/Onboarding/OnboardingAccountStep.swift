import SwiftData
import SwiftUI

/// 芽豆账号：只在已登录时出现，排在最后；答完直接进首页。引导开始时就登录着的认出来说欢迎回来；在引导里刚登录的直接问账本要不要同步到云端。
///
/// 同步失败或没有网络都不阻塞：写一行小字，按“先在本机用”继续。
struct OnboardingAccountStep: View {
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    @Environment(AuthStore.self) private var authStore
    @Environment(SyncEngine.self) private var syncEngine: SyncEngine?
    @Environment(SyncLifecycle.self) private var syncLifecycle: SyncLifecycle?

    /// 引导状态。
    let store: OnboardingStore

    /// 触感。
    let haptics: OnboardingHaptics

    /// 进入下一行。
    let onContinue: () -> Void

    /// 这一行当前写到哪里。
    private enum Phase: Equatable {
        /// 认出已登录的芽豆账号。
        case welcome
        /// 问账本要不要同步到云端。
        case sync
        /// 正在开启同步、拉取云端数据。
        case syncing
        /// 同步已开启；附带从云端拉下来的账户名称。
        case synced(accountNames: [String])
        /// 同步没开成，账本先存在本机。
        case syncFailed
    }

    @State private var phase: Phase?

    /// 标题写完后出现说明和按钮。
    @State private var isDetailVisible = false

    var body: some View {
        OnboardingPage {
            if let phase {
                OnboardingInkText(
                    text: title(for: phase),
                    haptics: haptics,
                    onWritten: { isDetailVisible = true }
                )
                .accessibilityAddTraits(.isHeader)

                if let message = message(for: phase) {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(phase == .syncFailed ? Color(.ledgerRed) : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 14)
                        .onboardingReveal(isDetailVisible)
                }

                if phase == .syncing {
                    ProgressView()
                        .padding(.top, 24)
                        .frame(maxWidth: .infinity)
                }
            }
        } actions: {
            if let phase {
                actions(for: phase)
                    .onboardingReveal(isDetailVisible, delay: 0.2)
                    .disabled(!isDetailVisible)
            }
        }
        .onAppear {
            guard phase == nil else { return }
            phase = initialPhase
        }
        .onChange(of: phase) { oldPhase, newPhase in
            // 标题换了才重新写，写完再出现说明和按钮；标题不变时只换说明
            if let oldPhase, let newPhase, title(for: oldPhase) != title(for: newPhase) {
                isDetailVisible = false
            }
        }
    }

    /// 进入这一行时的状态：引导开始时就登录着的先说欢迎回来；在引导里刚登录的、或答过又回来改的直接问同步。
    private var initialPhase: Phase {
        // 登录凭证在引导途中失效时（很少见）这一行只能先在本机用
        guard authStore.isAuthenticated else { return .syncFailed }
        return store.draft.accountOutcome == .signedIn ? .sync : .welcome
    }

    /// 各状态的标题。
    private func title(for phase: Phase) -> String {
        switch phase {
        case .welcome:
            authStore.displayName.map {
                AccountLocalization.formatted("onboarding.account.welcome.title", value: $0, locale: locale)
            } ?? text("onboarding.account.welcome.title.noname")
        case .sync, .syncing:
            text("onboarding.sync.title")
        case .synced:
            text("onboarding.sync.synced.title")
        case .syncFailed:
            text("onboarding.sync.failed.title")
        }
    }

    /// 各状态标题下的说明。
    private func message(for phase: Phase) -> String? {
        switch phase {
        case .welcome:
            text("onboarding.account.welcome.message")
        case .sync:
            text("onboarding.sync.message")
        case .syncing:
            text("onboarding.sync.syncing")
        case let .synced(names):
            names.isEmpty
                ? text("onboarding.sync.synced.empty")
                : AccountLocalization.formatted("onboarding.sync.synced.accounts", value: list(names), locale: locale)
        case .syncFailed:
            text("onboarding.sync.failed.message")
        }
    }

    /// 各状态的按钮。
    @ViewBuilder
    private func actions(for phase: Phase) -> some View {
        switch phase {
        case .syncFailed:
            Button(text("onboarding.account.localContinue"), action: onContinue)
                .buttonStyle(OnboardingPrimaryButtonStyle())
        case .welcome:
            Button(text("onboarding.continue")) {
                store.draft.accountOutcome = .signedIn
                syncLifecycle?.refreshState()
                // 这个账号之前就开着同步时不再问
                if let state = syncLifecycle?.state, state.isEnabled, !(syncLifecycle?.isBoundToAnotherAccount(than: authStore.userID) ?? true) {
                    store.draft.syncChoice = .cloud
                    onContinue()
                } else {
                    show(.sync)
                }
            }
            .buttonStyle(OnboardingPrimaryButtonStyle())
        case .sync:
            VStack(spacing: 10) {
                // 两个选项同样醒目，也不预先选中任何一个
                HStack(spacing: 12) {
                    Button(text("onboarding.sync.enable")) {
                        haptics.selection()
                        Task { await enableSync() }
                    }
                    .buttonStyle(OnboardingChoiceButtonStyle(isSelected: store.draft.syncChoice == .cloud, seed: 13))
                    .accessibilityIdentifier("onboarding-sync-enable")

                    Button(text("onboarding.sync.localOnly")) {
                        haptics.selection()
                        Task { await keepLocal() }
                    }
                    .buttonStyle(OnboardingChoiceButtonStyle(isSelected: store.draft.syncChoice == .localOnly, seed: 14))
                    .accessibilityIdentifier("onboarding-sync-local")
                }
                Text(text("onboarding.sync.footnote"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        case .syncing:
            EmptyView()
        case .synced:
            Button(text("onboarding.continue"), action: onContinue)
                .buttonStyle(OnboardingPrimaryButtonStyle())
        }
    }

    /// 换到另一个状态，标题重新写。
    private func show(_ next: Phase) {
        withAnimation(.spring(duration: 0.45, bounce: 0.15)) {
            phase = next
        }
    }

    /// 用当前账号开启同步，等第一轮同步结束。
    private func enableSync() async {
        guard let syncLifecycle, let userID = authStore.userID else {
            store.draft.syncChoice = .localOnly
            show(.syncFailed)
            return
        }
        show(.syncing)
        let existingIDs = activeAccountIDs()
        do {
            try await syncLifecycle.enable(userID: userID)
            store.draft.syncChoice = .cloud
            await waitForFirstSync()
            let pulled = activeAccounts().filter { !existingIDs.contains($0.id) }
            haptics.success()
            show(.synced(accountNames: pulled.map { AccountListPresentation.row(for: $0, locale: locale).name }))
        } catch {
            // 同步没开成不阻塞，先在本机用
            store.draft.syncChoice = .localOnly
            show(.syncFailed)
        }
    }

    /// 只存在本机；之前在这一行开过同步、回来改主意时关掉同步。
    private func keepLocal() async {
        store.draft.syncChoice = .localOnly
        if syncLifecycle?.state.isEnabled == true {
            await syncLifecycle?.disable()
        }
        onContinue()
    }

    /// 等第一轮同步结束，最多等 10 秒；拉取失败或超时都按“云端没有数据”继续，之后由同步按现有规则重试。
    private func waitForFirstSync() async {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        // 引擎恢复后才开始这一轮，先等它进入同步中
        try? await Task.sleep(for: .milliseconds(300))
        while clock.now < deadline, syncEngine?.status == .syncing {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// 本机所有启用中的账户；「不关联账户」不是用户的账户，不算在内。
    private func activeAccounts() -> [Account] {
        ((try? modelContext.fetch(FetchDescriptor<Account>())) ?? []).filter { $0.isActive && !$0.isUnlinked }
    }

    /// 本机所有启用中账户的标识。
    private func activeAccountIDs() -> Set<UUID> {
        Set(activeAccounts().map(\.id))
    }

    /// 按当前语言把名称连成一串。
    private func list(_ names: [String]) -> String {
        let formatter = ListFormatter()
        formatter.locale = locale
        return formatter.string(from: names) ?? names.joined(separator: ", ")
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
