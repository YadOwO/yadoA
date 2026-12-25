import Observation

/// 「说一句」放完后问权限的这一步：同意「AI 记账说明」→ 麦克风 → 语音识别，一次问完，进首页按住就能说。
///
/// 停下来的画面只有一个「继续」：苹果要求弹系统权限之前的那一页只放一个中性按钮，不给「以后再说」；
/// 不想用的人在同意小卡上点「暂不使用」。有一步不同意就不再往下问，引导照常往下放，以后第一次按麦克风时再问。
/// 权限和同意都现查，这里只记这一步走到哪。
@MainActor
@Observable
final class OnboardingVoiceAsk {
    /// 这一步走到哪。
    enum Phase: Equatable {
        /// 演示还在放，或者不用问。
        case idle
        /// 停下来，等用户点「继续」并答完。
        case waiting
        /// 都同意了：按钮写「可以说话记账了」，停一下再往下放。
        case granted
        /// 有一步没同意：不多说，直接往下放。
        case declined
    }

    /// 当前走到哪。
    private(set) var phase = Phase.idle

    /// 是否正弹着「AI 记账说明」小卡。
    var isConsentPresented = false

    /// 小卡或系统弹窗是否开着；开着时再点「继续」不响应。
    private(set) var isAsking = false

    /// 用户是否在小卡上点了「同意并继续」；向下滑关掉等同于「暂不使用」。
    private var didAcceptConsent = false

    /// 读取当前权限状态，不弹系统窗。
    private let permission: @MainActor () -> VoiceSpeechPermission

    /// 依次请求麦克风和语音识别权限。
    private let requestPermission: @MainActor () async -> VoiceSpeechPermission

    /// 创建这一步。
    ///
    /// - Parameters:
    ///   - permission: 读取权限状态的动作，测试时可替换；为空时读系统权限。
    ///   - requestPermission: 请求权限的动作，测试时可替换；为空时弹系统窗。
    init(
        permission: (@MainActor () -> VoiceSpeechPermission)? = nil,
        requestPermission: (@MainActor () async -> VoiceSpeechPermission)? = nil
    ) {
        // 默认参数在非隔离上下文中求值，碰不到主线程隔离的识别器，所以在初始化体内创建默认值
        self.permission = permission ?? { VoiceSpeechRecognizer.permission }
        self.requestPermission = requestPermission ?? { await VoiceSpeechRecognizer.requestPermission() }
    }

    /// 要不要停下来问。
    ///
    /// 重看引导不写数据，离线模式没有语音入口，都不问；系统权限已经拒绝过的不会再弹窗，也不在这里打扰。
    /// 权限和「AI 记账说明」都同意过的不用问。
    ///
    /// - Parameters:
    ///   - mode: 引导用途。
    ///   - isOffline: 是否处于离线模式。
    ///   - isConsented: 是否已同意「AI 记账说明」。
    func isNeeded(mode: OnboardingStore.Mode, isOffline: Bool, isConsented: Bool) -> Bool {
        guard mode == .firstLaunch, !isOffline else { return false }
        switch permission() {
        case .denied: return false
        case .notDetermined: return true
        case .granted: return !isConsented
        }
    }

    /// 演示放完或被快进：停下来，「按住说话」变成「继续」。
    func start() {
        guard phase == .idle else { return }
        phase = .waiting
    }

    /// 点了「继续」：还没同意「AI 记账说明」的先弹小卡，同意过的直接问系统权限。
    ///
    /// - Parameter isConsented: 是否已同意「AI 记账说明」。
    func proceed(isConsented: Bool) {
        guard phase == .waiting, !isAsking else { return }
        isAsking = true
        if isConsented {
            askSystem()
        } else {
            didAcceptConsent = false
            isConsentPresented = true
        }
    }

    /// 在小卡上点了「同意并继续」；同意本身由小卡写进 `AIPointsStore`，系统弹窗等小卡关完再弹。
    func acceptConsent() {
        didAcceptConsent = true
        isConsentPresented = false
    }

    /// 在小卡上点了「暂不使用」。
    func declineConsent() {
        isConsentPresented = false
    }

    /// 小卡完全关掉后调用（弹层的 `onDismiss`）：同意了接着问系统权限，没同意就往下放。
    func finishConsent() {
        guard phase == .waiting, isAsking else { return }
        if didAcceptConsent {
            askSystem()
        } else {
            finish(.declined)
        }
    }

    /// 依次问麦克风和语音识别；都问过的系统不再弹窗，直接返回结果。
    private func askSystem() {
        Task {
            finish(await requestPermission() == .granted ? .granted : .declined)
        }
    }

    /// 问完了。
    private func finish(_ result: Phase) {
        isAsking = false
        phase = result
    }
}
