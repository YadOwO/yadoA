import SwiftData
import SwiftUI

/// 「设置 › 数据」里的「从其他 App 导入」：会员打开导入弹层，非会员先看会员功能演示。
///
/// 和「从备份恢复」分开：恢复是整份替换，导入是往现有账本里加。和恢复、清除、撤销互斥，
/// 有整体数据操作在进行时这一行不能点。
struct BillImportEntryView: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    /// 会员：导入是会员功能，没注入时不锁（预览）。
    @Environment(MembershipStore.self) private var membership: MembershipStore?
    /// 登录状态和 AI 服务的凭证；没注入时按没登录处理。
    @Environment(AuthStore.self) private var authStore: AuthStore?
    /// 「AI 记账说明」的同意状态，和语音记账、AI 对话共用。
    @Environment(AIPointsStore.self) private var points: AIPointsStore?
    /// 盖上登录页；预览里没有注入时为 nil。
    @Environment(SignInPresentation.self) private var signInPresentation: SignInPresentation?

    /// 当前应用容器。
    private let container: ModelContainer

    /// 正在进行的导入；非 nil 时弹出导入弹层。
    @State private var flow: BillImportFlow?

    /// 是否打开会员功能演示（非会员点入口时）。
    @State private var isPresentingFeaturePreview = false

    /// 使用当前应用容器创建入口。
    init(container: ModelContainer) {
        self.container = container
    }

    /// 导入对当前用户是否锁着。
    private var isLocked: Bool {
        !(membership?.isMember ?? true)
    }

    var body: some View {
        Button {
            open()
        } label: {
            Label {
                HStack(spacing: 8) {
                    Text(text("bill_import.entry.title"))
                    if isLocked {
                        MembershipBadge()
                    }
                }
            } icon: {
                Image(systemName: "tray.and.arrow.down")
            }
        }
        .disabled(DataOperationActivity.shared.isRunning)
        .accessibilityIdentifier("settings-bill-import")
        .sheet(item: $flow) { flow in
            BillImportSheet(flow: flow, onRequestSignIn: requestSignIn)
        }
        .membershipFeaturePreview(.billImport, isPresented: $isPresentingFeaturePreview)
    }

    /// 点了入口：会员新开一个导入流程，非会员打开功能演示。
    private func open() {
        guard !isLocked else {
            isPresentingFeaturePreview = true
            return
        }
        flow = makeFlow()
    }

    /// 用当前的账本、登录和同意状态建一个导入流程。
    private func makeFlow() -> BillImportFlow {
        let authStore = authStore
        let points = points
        let api = BillImportAPI(accessToken: {
            guard let authStore else { throw ServiceAuthError.notSignedIn }
            return try await authStore.accessTokenForAIService()
        })
        return BillImportFlow(
            engine: BillImportLiveEngine(),
            ai: api,
            ledger: BillImportLedgerStore(container: container, locale: locale),
            context: BillImportFlowContext(
                ledgerCurrency: ledgerCurrencyCode,
                locale: locale,
                calendar: calendar,
                isSignedIn: { authStore?.isAuthenticated ?? false },
                isAIConsented: { points?.isAIProcessingConsented ?? false }
            )
        )
    }

    /// 导入里要去登录：登录页盖在根视图上，先关掉弹层才看得到。
    private func requestSignIn() {
        flow?.cancel()
        flow = nil
        signInPresentation?.present(reason: .billImport)
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 「撤销上次导入」：7 天内、有上一次导入的记录时才出现；确认后删掉那次导入的、现在还在的流水。
///
/// 和 `DataUndoEntryView` 一个样子：标题下面写最晚撤销到哪天和笔数，没有可撤销的导入时整行（含分隔线）不占位。
struct BillImportUndoEntryView<Divider: View>: View {
    @Environment(\.locale) private var locale

    /// 当前应用容器对应的撤销记录。
    private let service: BillImportUndoService

    /// 显示在本行上方的分隔线，随本行一起显隐。
    private let divider: Divider

    /// 上一次导入的摘要；为 nil 时入口隐藏。
    @State private var info: BillImportUndoInfo?

    /// 等用户确认的那次导入。
    @State private var pendingInfo: BillImportUndoInfo?

    /// 正在撤销，在图标位置转圈。
    @State private var isUndoing = false

    /// 刚撤销完的结果（删掉几笔、跳过几笔），用于完成提示。
    @State private var undoResult: BillImportUndoResult?

    /// 撤销失败的原因。
    @State private var failure: BillImportUndoError?

    /// 使用当前应用容器创建入口。
    ///
    /// - Parameters:
    ///   - container: 当前应用容器。
    ///   - divider: 显示在本行上方的分隔线。
    init(container: ModelContainer, @ViewBuilder divider: () -> Divider) {
        service = BillImportUndoService(container: container)
        self.divider = divider()
    }

    var body: some View {
        // 用真实容器而不是 Group：内容为空时 Group 上的 task 不会触发，重新进入页面就读不到记录
        VStack(spacing: 0) {
            if let info {
                divider

                Button {
                    pendingInfo = info
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(text("bill_import.undo.title"))
                            Text(deadline(for: info))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        if isUndoing {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.uturn.backward")
                        }
                    }
                }
                .disabled(isUndoing || DataOperationActivity.shared.isRunning)
                .accessibilityIdentifier("settings-bill-import-undo")
            }
        }
        .task { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .billImportUndoDidChange)) { _ in
            reload()
        }
        .alert(
            text("bill_import.undo.confirm.title"),
            isPresented: isPresented($pendingInfo),
            presenting: pendingInfo
        ) { _ in
            Button(text("bill_import.undo.confirm.action"), role: .destructive) {
                Task { await undo() }
            }
            .accessibilityIdentifier("settings-bill-import-undo-confirm")

            Button(text("common.cancel"), role: .cancel) {}
        } message: { info in
            Text(confirmationMessage(for: info))
        }
        .alert(
            text("profile.undo.success.title"),
            isPresented: isPresented($undoResult),
            presenting: undoResult
        ) { _ in
            Button(text("common.done")) {}
        } message: { result in
            Text(successMessage(for: result))
        }
        .alert(
            text("profile.undo.error.title"),
            isPresented: isPresented($failure),
            presenting: failure
        ) { _ in
            Button(text("common.close"), role: .cancel) {}
        } message: { error in
            Text(failureMessage(for: error))
        }
    }

    /// 重新读上一次导入的摘要；过期的在读取时顺手删掉，入口随之隐藏。
    private func reload() {
        info = service.availableInfo()
    }

    /// 用户确认后撤销，按结果弹完成或失败提示。
    private func undo() async {
        isUndoing = true
        defer { isUndoing = false }
        var result = BillImportUndoResult(removed: 0, skipped: 0)
        do {
            let didRun = try await DataOperationActivity.shared.run {
                result = try await service.undo()
            }
            // 恢复、清除或其他撤销正在进行（入口已禁用，正常走不到）：什么都不做
            guard didRun else { return }
            AppHaptics.play(.restore)
            undoResult = result
        } catch {
            AppHaptics.play(.error)
            failure = error as? BillImportUndoError ?? .undoFailed
        }
        reload()
    }

    /// 把可选状态换成系统 Alert 的布尔绑定；关掉提示即清空。
    private func isPresented<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(
            get: { value.wrappedValue != nil },
            set: { if !$0 { value.wrappedValue = nil } }
        )
    }

    /// 入口副标题：最晚撤销到哪天、这次导入了几笔。
    private func deadline(for info: BillImportUndoInfo) -> String {
        String(
            format: text("bill_import.undo.deadline"),
            locale: locale,
            shortDate(info.expiresAt),
            info.count.formatted(.number.locale(locale))
        )
    }

    /// 确认提示正文：哪天导入的几笔会被删掉，之后自己记的不受影响。
    private func confirmationMessage(for info: BillImportUndoInfo) -> String {
        let message = String(
            format: text("bill_import.undo.confirm.message"),
            locale: locale,
            shortDate(info.importedAt),
            info.count.formatted(.number.locale(locale))
        )
        // 这次导入新建过分类：多说一句没人用的会一起删
        guard let categoryCount = info.categoryCount, categoryCount > 0 else { return message }
        return message + "\n" + text("bill_import.undo.confirm.categories")
    }

    /// 完成提示正文：删掉了几笔；有删不了的另说还剩几笔要手动删；这批账都已经不在时另说一句。
    private func successMessage(for result: BillImportUndoResult) -> String {
        if result.skipped > 0 {
            return String(
                format: text("bill_import.undo.success.partial"),
                locale: locale,
                result.removed.formatted(.number.locale(locale)),
                result.skipped.formatted(.number.locale(locale))
            )
        }
        guard result.removed > 0 else { return text("bill_import.undo.success.gone") }
        return String(
            format: text("bill_import.undo.success.message"),
            locale: locale,
            result.removed.formatted(.number.locale(locale))
        )
    }

    /// 失败提示正文：过期与删除失败分开说明。
    private func failureMessage(for error: BillImportUndoError) -> String {
        switch error {
        case .nothingToUndo:
            String(format: text("profile.undo.error.expired"), locale: locale, BillImportLimits.undoRetentionDays)
        case .undoFailed:
            text("bill_import.undo.error.failed")
        }
    }

    /// 月日短日期，例如「12月24日」。
    private func shortDate(_ date: Date) -> String {
        date.formatted(Date.FormatStyle().month(.abbreviated).day().locale(locale))
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
