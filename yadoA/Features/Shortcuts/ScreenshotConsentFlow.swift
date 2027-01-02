import Observation
import SwiftUI

/// 截图记账因为没同意「AI 记账说明」打开 App 后的这一步：直接弹出说明小卡，同意了马上把这张截图记上。
///
/// 小卡弹在手动记账表单上面：点「暂不使用」或向下滑关掉，就留在表单里照着截图手动记，和以前一样。
/// 点「同意并继续」后表单盖上「正在记这一笔」；记上了关掉表单，用和平时一样的通知横幅说记了什么；
/// 没记上时说明原因，留在表单里手动记。AI 还没答完时用户也能关掉表单，记完照样提示。
@Observable
final class ScreenshotConsentFlow {
    /// 是否正弹着「AI 记账说明」小卡。
    var isConsentPresented = false

    /// 是否正在让 AI 记这张截图；表单这时盖住，不让用户同时手动记一笔重复的。
    private(set) var isRecording = false

    /// 表单上的轻提示：没记上的原因。
    var toast: AppToast?

    /// 关掉手动记账表单，完全关掉后执行后面的动作；由展示容器在弹出表单时填上。
    @ObservationIgnored var closeForm: ((@escaping @MainActor () -> Void) -> Void)?

    /// 用户是否在小卡上点了「同意并继续」；向下滑关掉等同于「暂不使用」。
    @ObservationIgnored private var didAcceptConsent = false

    /// 表单是否已经关掉；关掉后没记上的原因也改用通知横幅说。
    @ObservationIgnored private var isFormClosed = false

    /// 是否已同意「AI 记账说明」。
    private let isConsented: @MainActor () -> Bool

    /// 让 AI 记这张截图；没有结果时为 nil。
    private let record: @MainActor () async -> ScreenshotAutoBookkeepingOutcome?

    /// 表单关掉后说一声结果：提示文字，和点了要弹小票的流水。
    private let announce: @MainActor (String, UUID?) async -> Void

    /// 创建这一步。
    ///
    /// - Parameters:
    ///   - isConsented: 是否已同意「AI 记账说明」。
    ///   - record: 让 AI 记这张截图的动作。
    ///   - announce: 表单关掉后说一声结果的动作。
    init(
        isConsented: @escaping @MainActor () -> Bool,
        record: @escaping @MainActor () async -> ScreenshotAutoBookkeepingOutcome?,
        announce: @escaping @MainActor (String, UUID?) async -> Void
    ) {
        self.isConsented = isConsented
        self.record = record
        self.announce = announce
    }

    /// 用 App 登记的状态创建：固定走 AI 识别，结果用截图记账的通知横幅说。
    ///
    /// - Parameters:
    ///   - imageData: 快捷指令传来的原始图片。
    ///   - ledger: 记到哪本，开始处理这张截图时就定了。
    convenience init(imageData: Data, ledger: VoiceLedgerTarget) {
        self.init(
            isConsented: { ScreenshotAutoBookkeepingDependencies.shared.aiPoints?.isAIProcessingConsented ?? false },
            record: {
                // 已经在 App 里了，没有快捷指令的弹窗可问：拿不准的按猜的记，没认出付款信息的留在表单里手动记
                let outcome = try? await ScreenshotAutoBookkeeper.record(
                    imageData, mode: .ai, asker: .unavailable, ledger: ledger
                )
                if case .recorded(_, .some, _) = outcome {
                    ReviewPromptStore.shared.recordBackgroundEntry()
                    // 翻开着小账本，截图却记进了日常：回到那本的页面时提醒一次
                    if ledger.id == nil { SmallLedgerShelf.shared.noteEntryInDaily(.screenshot) }
                }
                return outcome
            },
            announce: { await Self.announceResult($0, transactionID: $1) }
        )
    }

    /// 表单完全弹出来后调用：没同意的弹小卡；等着打开 App 时已经在别处同意了的，直接记。
    func start() {
        guard !isConsentPresented, !isRecording else { return }
        if isConsented() {
            startRecording()
        } else {
            didAcceptConsent = false
            isConsentPresented = true
        }
    }

    /// 在小卡上点了「同意并继续」；同意本身由小卡写进 `AIPointsStore`，等小卡关完再开始记。
    func acceptConsent() {
        didAcceptConsent = true
        isConsentPresented = false
    }

    /// 在小卡上点了「暂不使用」：留在表单里手动记。
    func declineConsent() {
        isConsentPresented = false
    }

    /// 小卡完全关掉后调用（弹层的 `onDismiss`）：同意了开始记，没同意就留在表单里。
    func finishConsent() {
        guard didAcceptConsent else { return }
        didAcceptConsent = false
        startRecording()
    }

    /// 表单关掉了：用户自己点了关闭，或手动记好了。
    func formDidClose() {
        isFormClosed = true
    }

    /// 让 AI 记这张截图；任务持有自己，表单先关掉也会记完。
    private func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        Task {
            let outcome = await record()
            isRecording = false
            await finish(outcome)
        }
    }

    /// 记上了（或这张早就记过）关掉表单再说结果；没记上的留在表单里说原因。
    private func finish(_ outcome: ScreenshotAutoBookkeepingOutcome?) async {
        switch outcome {
        case let .recorded(message, transactionID, _), let .duplicate(message, transactionID):
            guard !isFormClosed, let closeForm else {
                await announce(message, transactionID)
                return
            }
            closeForm { [announce] in
                Task { await announce(message, transactionID) }
            }
        case let .replied(message), let .failed(message), let .needsApp(.some(message)):
            await explain(message)
        case .needsApp(nil), .needsConsent, .needsSignIn, .needsMembership, .skipped, nil:
            // 这几种刚检查过，正常不会走到；说明文字是写给快捷指令弹窗的，这里只说改为手动记
            await explain(AccountLocalization.string(
                "shortcut.screenshot.manual_hint", locale: ScreenshotAutoBookkeeper.appLocale()
            ))
        }
    }

    /// 说明为什么没记上：表单还开着就在表单上说，已经关掉的用通知横幅说。
    private func explain(_ message: String) async {
        if isFormClosed {
            await announce(message, nil)
        } else {
            toast = .error(message)
        }
    }

    /// 发一条截图记账的通知横幅，和平时后台记完的一样；弹不出横幅时改用全 App 的轻提示，带「查看」。
    private static func announceResult(_ message: String, transactionID: UUID?) async {
        let locale = ScreenshotAutoBookkeeper.appLocale()
        if await ScreenshotResultNotifier.post(message, transactionID: transactionID, locale: locale) { return }
        AppToastCenter.shared.show(.info(message, action: transactionID.map { id in
            AppToast.Action(
                title: AccountLocalization.string("shortcut.screenshot.auto.view", locale: locale),
                accessibilityIdentifier: "screenshot-consent-view"
            ) {
                WidgetLaunchRouter.shared.receive(.entry(id))
            }
        }))
    }
}

/// 把「AI 记账说明」小卡、「正在记这一笔」和没记上的原因挂到截图的手动记账表单上。
struct ScreenshotConsentModifier: ViewModifier {
    @Environment(\.locale) private var locale

    /// 同意和记账走到哪；不用先同意的截图为 nil，表单照旧。
    let flow: ScreenshotConsentFlow?

    func body(content: Content) -> some View {
        if let flow {
            @Bindable var bindable = flow
            content
                .accessibilityHidden(flow.isRecording)
                .overlay {
                    if flow.isRecording { recordingCover }
                }
                .appToast($bindable.toast)
                .sheet(isPresented: $bindable.isConsentPresented, onDismiss: { flow.finishConsent() }) {
                    AIProcessingConsentSheet(
                        offersImprove: true,
                        onAccept: { flow.acceptConsent() },
                        onDecline: { flow.declineConsent() }
                    )
                }
        } else {
            content
        }
    }

    /// AI 看截图时盖住表单，导航栏上的关闭还能点。
    private var recordingCover: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text(AccountLocalization.string("shortcut.screenshot.consent.recording", locale: locale))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.paperBackground).ignoresSafeArea(edges: .bottom))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("screenshot-consent-recording")
    }
}
