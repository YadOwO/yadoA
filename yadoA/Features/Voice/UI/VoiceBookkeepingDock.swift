import Combine
import SwiftData
import SwiftUI
import UIKit

/// 一级页面底部的语音记账区域：唯一的会话卡片、悬浮麦克风和一次性提示。
///
/// 这里只负责按住说话；打字和发图片走麦克风右侧的键盘入口 `AIChatEntryButton`，进聊天页（见 `AIChatView`）。四个一级页面各挂一份，共用根导航持有的同一个会话，切换 Tab 时卡片跟过去；
/// 记账顺利完成、没有要用户确认的内容时卡片立即收起，原处浮出一条轻提示；其他情况下卡片在当前页面往下进入二级页面、点关闭或闲置一会儿后收起（结果不用再操作时约 10 秒，还在等用户时约 2 分钟），对话段继续；切到停在二级页面的 Tab 时卡片随页面收起，回来还在。创建会话、计时、播报和弹层只需要一份，由 `voiceBookkeepingHost(_:)` 挂在根导航上。
/// 麦克风放进 Tab Bar 附属栏时（见 `VoiceMicPlacement`），这里只显示卡片和提示，麦克风由 `VoiceMicAccessory` 显示。
/// iPad 上整个区域靠右下角排（`VoiceMicPlacement.usesCornerDock`）：麦克风在最右边，打字入口在它左边，卡片限宽。
struct VoiceBookkeepingDock: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(SignInPresentation.self) private var signInPresentation
    @Environment(AuthStore.self) private var authStore
    @Environment(VoiceBookkeepingState.self) private var voice
    @Environment(\.locale) private var locale
    /// 隐私政策同意状态；离线模式下整个语音区域不显示。预览中没有注入时为 nil，按允许联网处理。
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?

    /// 麦克风按钮（含上下留白）占用的高度变化时回调，页面据此给列表末尾留白；麦克风在附属栏里时为 0。
    let onButtonHeightChange: (CGFloat) -> Void

    /// 语音区域（铺满页面内容区）底边在窗口中的位置，用来算它与附属栏的重叠。
    @State private var dockMaxY: CGFloat?

    /// 麦克风是否放在 Tab Bar 附属栏里，而不是悬浮在这里。
    private let isMicInAccessory = VoiceMicPlacement.usesTabBarAccessory

    /// 是否靠右下角排（iPad），而不是在底部居中。
    private let isCornerDock = VoiceMicPlacement.usesCornerDock

    /// 语音区域内各列的水平对齐：iPad 右下角排时靠右，否则居中。
    private var stackAlignment: HorizontalAlignment { isCornerDock ? .trailing : .center }

    /// 会话卡片的最大宽度：iPad 上保持手机上的宽度，其他情况不限宽。
    private var cardMaxWidth: CGFloat? { isCornerDock ? Self.cornerCardMaxWidth : nil }

    /// 语音区域左右的留白：iPad 右下角排时用专门的边距，否则为 16。
    private var horizontalInset: CGFloat { isCornerDock ? Self.cornerHorizontalInset : 16 }

    /// 语音区域在铺满的内容区里的对齐：iPad 贴右下角，否则贴底居中。
    private var dockFrameAlignment: Alignment { isCornerDock ? .bottomTrailing : .bottom }

    private var session: VoiceSession? { voice.session }
    private var input: VoiceInputController { voice.input }

    /// 是否允许联网；没注入同意状态时按允许处理。
    private var isNetworkAllowed: Bool {
        privacyAgreement?.allowsNetwork ?? true
    }

    /// 离线模式（没同意隐私政策）下不显示卡片、悬浮麦克风和打字入口，并把底部留白归零；同意后立即恢复。
    var body: some View {
        Group {
            if isNetworkAllowed {
                dock
            }
        }
        .task(id: isNetworkAllowed) {
            if !isNetworkAllowed {
                onButtonHeightChange(0)
            }
        }
    }

    /// 语音区域本体：一次性提示、会话卡片、悬浮麦克风和打字入口。
    private var dock: some View {
        VStack(alignment: stackAlignment, spacing: 10) {
            // 提示参与布局；短按时没有卡片和悬浮按钮，也要保留完整高度，避免空栈上的 overlay 落入附属栏。
            transientHint

            completionToast

            guestTrialCounter

            if isCardVisible {
                VoiceSessionCard(
                    session: session,
                    input: input,
                    onOpenTransaction: {
                        voice.presentedTransaction = VoicePresentedTransaction(id: $0.transactionID, locateChange: $0)
                    },
                    onOpenAccount: { voice.presentedAccount = VoicePresentedAccount(id: $0) },
                    onManualEntry: { voice.manualEntryNote = VoiceManualEntryNote(text: $0) },
                    onSignIn: { signInPresentation.present(reason: .voiceBookkeeping) },
                    onSwitchModelTier: { voice.isModelTierPresented = true },
                    onSelectOption: { voice.send($0.label, option: $0) },
                    onEnd: { voice.closeCard() },
                    onOpenChat: { voice.openChat(isSignedIn: authStore.isAuthenticated) },
                    onCreateAccount: { voice.accountCreationTurn = $0 },
                    onOpenRecurringRules: { voice.isRecurringRulesPresented = true },
                    onOpenSubscription: { voice.openSubscription($0) },
                    onOpenMembership: { voice.isMembershipPresented = true },
                    onCheckIn: { voice.isCheckInPresented = true },
                    onTouchingChange: { voice.isTouchingCard = $0 },
                    isShowingDetail: voice.presentedTransaction != nil || voice.presentedAccount != nil
                        || voice.isRecurringRulesPresented || voice.isSubscriptionsPresented
                )
                // iPad 上卡片保持手机上的宽度，不横跨整块内容区
                .frame(maxWidth: cardMaxWidth)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if !isMicInAccessory {
                VStack(alignment: stackAlignment, spacing: 8) {
                    // 麦克风上方轮换示例说法；卡片或一次性提示出现时只隐藏不移除，列表底部留白不跟着跳
                    floatingSpeakingPrompt
                    HStack(spacing: AIChatEntryButton.floatingSpacing) {
                        if isCornerDock {
                            // 右下角：麦克风贴着右边，右手拇指按得到；打字入口在它左边
                            AIChatEntryButton(voice: voice, style: .floating)
                            micButton
                        } else {
                            // 与右侧打字入口的可点宽度等宽的占位，让麦克风保持居中；不接收触摸，点到这里仍是下面的列表
                            Color.clear
                                .frame(width: AIChatEntryButton.floatingHitWidth, height: AIChatEntryButton.floatingSize)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                            micButton
                            AIChatEntryButton(voice: voice, style: .floating)
                        }
                    }
                }
                .padding(.vertical, 12)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    onButtonHeightChange(height)
                }
            }
        }
        // 附属栏不在内容区的安全区里，按实际重叠量抬到附属栏上方
        .padding(.bottom, isMicInAccessory ? Self.accessorySpacing + accessoryOverlap : 0)
        .padding(.horizontal, horizontalInset)
        // 铺满页面内容区，卡片外的空白处才能接住点击；空白处本身不参与命中，卡片不显示时不影响列表
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: dockFrameAlignment)
        // 量的是铺满后的外框，不受上面抬高的影响，不会来回触发
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .global).maxY
        } action: { maxY in
            dockMaxY = maxY
        }
        .animation(.easeOut(duration: 0.2), value: accessoryOverlap)
        .background {
            if isOutsideTapDismissEnabled {
                // 卡片外的任何触摸只用来关闭卡片：松手即关，列表不会被点开或滚动
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { _ in voice.closeCard() })
                    .accessibilityHidden(true)
                    .accessibilityIdentifier("voice-card-dismiss-area")
            }
        }
        .animation(.easeOut(duration: 0.2), value: isCardVisible)
        .animation(.easeOut(duration: 0.2), value: input.isRecording)
        .animation(.easeOut(duration: 0.2), value: input.transientHint)
        .animation(.easeOut(duration: 0.2), value: voice.completionToast?.id)
        .task {
            if isMicInAccessory {
                // 附属栏计入列表的底部安全区，列表不用再额外留白
                onButtonHeightChange(0)
            }
            // 账户、分类、订阅和常写的备注可能在别的页面改过，每次回到一级页面重新读一次
            voice.contextualStrings = VoiceSessionContext.recognitionPhrases(
                container: modelContext.container,
                locale: locale
            )
            input.prepareRecognizer(locale: locale, contextualStrings: voice.contextualStrings)
        }
        // 未登录时查一次剩余的免费试用次数（离上次不久就不查）；刚退出登录时立即查
        .task(id: authStore.isAuthenticated) {
            guard !authStore.isAuthenticated else { return }
            await voice.guestTrial.refresh()
        }
    }

    /// 未登录时的免费试用次数，例如「免费试用还剩 3 次」：排在麦克风（或附属栏）正上方，和一次性提示同样的淡墨小字。
    ///
    /// 只在什么都没显示时出现：卡片、一次性提示、记账完成的轻提示出现或手指按着麦克风时让位；还没查到次数时不显示。
    @ViewBuilder
    private var guestTrialCounter: some View {
        let isShown = !authStore.isAuthenticated && !isCardVisible && input.transientHint == nil
            && voice.completionToast == nil && !input.isPressing
        if isShown, let counter = voice.guestTrial.counterText(locale: locale) {
            Text(counter)
                .voiceHintCapsuleStyle()
                .accessibilityIdentifier("voice-guest-trial-counter")
        }
    }

    /// 麦克风在附属栏里时，卡片和提示与附属栏顶边的间距。
    private static let accessorySpacing: CGFloat = 10

    /// 靠右下角排时离右边的距离；比手机上宽一些，避开窗口右下角调整大小的把手。
    private static let cornerHorizontalInset: CGFloat = 24

    /// 靠右下角排时会话卡片的最大宽度，与大屏 iPhone 上的卡片差不多宽。
    private static let cornerCardMaxWidth: CGFloat = 400

    /// 按住说话的麦克风按钮。
    private var micButton: some View {
        VoiceMicButton(
            controller: input,
            isProcessing: voice.isProcessing,
            ledgerName: voice.shownLedgerName(locale: locale),
            onPressBegan: { voice.beginPress(isSignedIn: authStore.isAuthenticated, locale: locale) },
            onText: { voice.send($0) },
            onAccessibilityToggle: {
                voice.toggleRecording(isSignedIn: authStore.isAuthenticated, locale: locale)
            }
        )
    }

    /// 短按或刚授权时的一次性提示：作为语音区域首项，完整排在卡片或麦克风上方。
    @ViewBuilder
    private var transientHint: some View {
        if let hint = input.transientHint {
            Text(hint)
                .voiceHintCapsuleStyle()
                .accessibilityHidden(true)
        }
    }

    /// 记账顺利完成、卡片收起后的轻提示（`VoiceBookkeepingState.completionToast`），排在卡片原来的位置；点一下提前收起。
    ///
    /// 又开始说话、卡片重新出现时让位给卡片。计时和读屏播报不在这里：每个一级页面各挂一份语音区域，由根导航统一计时。
    @ViewBuilder
    private var completionToast: some View {
        if let toast = voice.completionToast, !isCardVisible {
            AppToastView(toast: toast)
                .onTapGesture { voice.completionToast = nil }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    /// 语音区域底边伸到附属栏后面的距离。
    ///
    /// 页面内容区的底部安全区只算 Tab Bar、不算附属栏，按安全区排版的卡片和提示会压在附属栏后面，
    /// 这里用两者在窗口中的实际位置算出重叠部分，整体抬上去；Tab Bar 收起、附属栏下移时随之变化。
    private var accessoryOverlap: CGFloat {
        guard isMicInAccessory, let accessoryMinY = voice.accessoryMinY, let dockMaxY else { return 0 }
        return max(0, dockMaxY - accessoryMinY)
    }

    /// 悬浮麦克风上方的示例说法，告诉用户按住后可以怎么说，用着小账本时写会记到哪本；会话卡片、一次性提示或记账完成的轻提示出现时隐藏。
    private var floatingSpeakingPrompt: some View {
        let isShown = !isCardVisible && input.transientHint == nil && voice.completionToast == nil
        let ledgerName = voice.shownLedgerName(locale: locale)
        return VoiceRotatingHoldPrompt(
            isRotating: isShown && !input.isPressing && ledgerName == nil, ledgerName: ledgerName
        )
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .floatingGlassSurface(in: Capsule())
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(false)
            // 麦克风自身的无障碍提示已说明操作方式，示例只做视觉引导
            .accessibilityHidden(true)
    }

    /// 是否显示会话卡片：正在说，或本次会话已经有内容。
    private var isCardVisible: Bool {
        input.isRecording || input.isFinishing || session?.isActive == true
    }

    /// 点卡片外是否关闭卡片：卡片显示且手指没按着麦克风时生效，避免按住说话时另一根手指误触关掉会话。
    private var isOutsideTapDismissEnabled: Bool {
        isCardVisible && !input.isPressing
    }
}

fileprivate extension View {
    /// 语音区域上方的提示小胶囊：淡墨小字、玻璃底、不接点击，淡入淡出。试用次数和一次性提示共用这一套样式。
    func voiceHintCapsuleStyle() -> some View {
        self
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .floatingGlassSurface(in: Capsule())
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}

/// 给没有自己留白逻辑的一级页面挂上语音区域：悬浮麦克风的高度计入底部安全区，滚动内容末尾能滚到麦克风上方。
///
/// iPad 上语音区域改挂在整个 Tab 上（`VoiceCornerDockModifier`），这里原样返回。
private struct VoiceBookkeepingDockModifier: ViewModifier {
    /// 悬浮麦克风（含上下留白）的高度；麦克风在附属栏里时为 0。
    @State private var micClearance: CGFloat = 0

    func body(content: Content) -> some View {
        if VoiceMicPlacement.usesCornerDock {
            content
        } else {
            content
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.clear.frame(height: micClearance)
                }
                // 挂在留白外面：卡片和麦克风按原本的安全区贴着 Tab Bar 摆放
                .overlay(alignment: .bottom) {
                    VoiceBookkeepingDock { height in
                        micClearance = height
                    }
                }
        }
    }
}

/// iPad 上给一个 Tab 的整块内容挂上右下角的语音区域（见 `VoiceMicPlacement.usesCornerDock`）。
///
/// 两栏时横跨左右两栏，麦克风落在右下角，不压左栏的列表；麦克风的高度计入两栏的底部安全区，
/// 列表和二级页面滚到底时都能露出最后一行。键盘弹出时语音区域留在原处、被键盘盖住，不跟着抬到键盘上方。
private struct VoiceCornerDockModifier: ViewModifier {
    /// 是否显示；只在一级页面露在外面时显示，规则同 Tab Bar 附属栏。
    let isShown: Bool

    /// 麦克风（含上下留白）的高度。
    @State private var micClearance: CGFloat = 0

    /// 底部安全区要留出的高度：显示语音区域时为麦克风高度，否则为 0。
    private var insetHeight: CGFloat { isShown ? micClearance : 0 }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: insetHeight)
            }
            // 挂在留白外面：语音区域按原本的安全区贴着底边摆放
            .overlay {
                if isShown {
                    VoiceBookkeepingDock { height in
                        micClearance = height
                    }
                    .ignoresSafeArea(.keyboard)
                }
            }
    }
}

extension View {
    /// 在一级页面底部挂上语音记账区域，并给悬浮麦克风留出底部空间。
    ///
    /// 记账页的明细有自己的底部留白，直接使用 `VoiceBookkeepingDock`；其他一级页面用这个修饰符。
    func voiceBookkeepingDock() -> some View {
        modifier(VoiceBookkeepingDockModifier())
    }

    /// iPad 上给一个 Tab 的整块内容挂上右下角的语音区域；其他设备原样返回，语音区域仍由各一级页面自己挂。
    ///
    /// - Parameter isShown: 是否显示；当前 Tab 的一级页面露在外面时为 true。
    @ViewBuilder
    func voiceCornerDock(isShown: Bool) -> some View {
        if VoiceMicPlacement.usesCornerDock {
            modifier(VoiceCornerDockModifier(isShown: isShown))
        } else {
            self
        }
    }

    /// 在根导航上挂上语音记账只需要一份的部分，并把语音状态放进环境。
    ///
    /// - Parameter voice: 根导航持有的语音状态。
    func voiceBookkeepingHost(_ voice: VoiceBookkeepingState) -> some View {
        modifier(VoiceBookkeepingHost(voice: voice))
    }
}

/// 语音记账在根导航上只需要一份的部分：创建会话，闲置与提示计时、结果播报与触感，以及卡片打开的弹层和各类提示。
///
/// 会话卡片在每个一级页面各挂一份，这些副作用若跟着卡片走，没显示的 Tab 里也会重复执行，因此统一挂在根导航上。
/// 详情、手动记账和模型选择以弹层盖在当前页面上，不离开一级页面，关掉后会话卡片还在，可以接着说。
private struct VoiceBookkeepingHost: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(AuthStore.self) private var authStore
    @Environment(SignInPresentation.self) private var signInPresentation
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    /// 是否开着读屏；开着时卡片闲置更久才收起。
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled
    /// 当前账号的 AI 点数；每句话结算后用服务端带回的余额就地更新，每句开始时从这里取模型档位。预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var aiPoints: AIPointsStore?
    /// 赞踩和「帮忙改进 AI」：每句处理完记下来，隔一会儿对照账本。预览中没有注入时为 nil。
    @Environment(AIFeedbackStore.self) private var aiFeedback: AIFeedbackStore?
    /// App 前后台状态；回到前台、退到后台时看用户有没有改掉 AI 刚记的。
    @Environment(\.scenePhase) private var scenePhase
    /// 当前账号的会员状态；AI 新建订阅、周期记账时据此判断免费版上限。预览中没有注入时为 nil，按会员处理、不拦。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 根导航持有的语音状态。
    @Bindable var voice: VoiceBookkeepingState

    private var session: VoiceSession? { voice.session }

    func body(content: Content) -> some View {
        content
            .task {
                // 同意状态在 AI 点数里；放在创建会话之前，重复进入时也保证注入
                voice.isAIProcessingConsented = { [aiPoints] in aiPoints?.isAIProcessingConsented ?? false }
                voice.isSignedIn = { [authStore] in authStore.isAuthenticated }
                // 未登录时“AI 记账说明”的同意按未登录试用所在的地区记
                aiPoints?.guestServerRegion = { [guestTrial = voice.guestTrial] in guestTrial.region }
                guard voice.session == nil else { return }
                // 启动时清理一次；放在创建会话之前，这时还没有新一轮的图片，不会误删
                let history = AIChatHistoryStore(container: modelContext.container)
                history.prune()
                var api: VoiceSessionTurnSending = VoiceSessionAPI(
                    pointsReporter: { [aiPoints] in aiPoints?.balanceReporter() ?? { _ in } },
                    // 未登录时用免费试用的身份发请求
                    guestTrial: voice.guestTrial
                ) { [authStore] in
                    try await authStore.accessTokenForAIService()
                }
                #if DEBUG
                // 截 App Store 宣传图时由本地脚本回复，不联网
                if AppStoreScreenshotFixture.isEnabled {
                    api = AppStoreScreenshotFixture.makeAPI()
                }
                #endif
                voice.session = VoiceSession(
                    container: modelContext.container,
                    api: api,
                    modelTier: { [aiPoints] scope in aiPoints?.requestTier(for: scope) },
                    isMember: { [membership] in membership?.isMember ?? true },
                    locale: locale,
                    calendar: calendar,
                    history: history,
                    habits: .shared
                )
                // AI 记账顺利记上流水后给评分弹窗算一天；到时机时由 `ReviewPromptModifier` 稍后弹出
                voice.session?.onTurnFinished = { turn in
                    #if DEBUG
                    // 截宣传图时由本地脚本回复，不算用户真的记了账
                    if AppStoreScreenshotFixture.isEnabled { return }
                    #endif
                    ReviewPromptStore.shared.recordSuccessfulEntries(turn.successfulCreatedEntryCount)
                    if turn.successfulCreatedEntryCount > 0 {
                        AppUpdateNotice.shared.noteEntrySaved()
                    }
                }
                voice.session?.observeFeedback(with: aiFeedback, container: modelContext.container)
                #if DEBUG
                // UI 自动化没有真实账号，从入口打不开聊天页；夹具启用时直接盖上
                if AIChatUITestFixture.isEnabled {
                    voice.isChatPresented = true
                }
                // UI 自动化没有真实账号，从入口走不到说明弹层；夹具启用时直接弹出，不发请求
                if AIProcessingConsentUITestFixture.isEnabled {
                    voice.isAIConsentPresented = true
                }
                // 截 App Store 宣传图：替用户说那句话或发小票
                if AppStoreScreenshotFixture.isEnabled {
                    await AppStoreScreenshotFixture.play(on: voice)
                }
                #endif
            }
            // 账本被替换、记录被清空时，当前对话段不能再引用之前的内容；聊天页重新读取记录
            .onReceive(
                NotificationCenter.default.publisher(for: .aiChatContextInvalidated).receive(on: DispatchQueue.main)
            ) { _ in
                voice.endSession()
                voice.session?.history?.loadLatest()
                aiFeedback?.forgetRecords()
            }
            // 用户自己改掉、撤销了 AI 刚记的，在这时看出来；没交成的反馈也在这时再交
            .onChange(of: scenePhase, initial: true) { oldPhase, phase in
                // 从后台回来（例如点小组件进来）：之前预热的识别可能已经失效，丢掉重新预热
                if oldPhase == .background { voice.input.discardPreparedRecognizer() }
                if phase == .active { prepareRecognizer() }
                guard phase != .inactive, let aiFeedback else { return }
                let container = modelContext.container
                Task { await aiFeedback.reconcile(container: container) }
            }
            // 换账号或退出登录时结束对话段，不把上一个账号的内容带进下一轮
            .onChange(of: authStore.userID) { _, _ in
                voice.endSession()
                voice.isChatPresented = false
                // 换账号要重新同意：弹层还开着就关掉，不接着执行
                voice.declineAIConsent()
            }
            .onChange(of: locale) { _, newValue in
                voice.session?.locale = newValue
                voice.input.prepareRecognizer(locale: newValue, contextualStrings: voice.contextualStrings)
            }
            .onChange(of: calendar) { _, newValue in voice.session?.calendar = newValue }
            // 一次性提示展示一会儿后自动消失；换了新提示时重新计时
            .task(id: voice.input.transientHint) {
                guard let hint = voice.input.transientHint else { return }
                UIAccessibility.post(notification: .announcement, argument: hint)
                do {
                    try await Task.sleep(for: .seconds(Self.hintDuration))
                } catch {
                    return
                }
                voice.input.transientHint = nil
            }
            // 卡片闲置一会儿就收起：结果不用再操作时约 10 秒，还在等用户或开着读屏时约 2 分钟。
            // 每轮结束、暂停结束（松开卡片、关掉弹层、松开麦克风）和时长变化都从头计时
            .task(id: cardIdleKey) {
                guard let key = cardIdleKey, !key.isPaused else { return }
                guard (try? await Task.sleep(for: .seconds(key.timeout))) != nil else { return }
                session?.hideCardIfIdle(isVoiceOverRunning: isVoiceOverEnabled)
            }
            // 约 30 分钟没有新的一轮就结束对话段；和卡片分开计时，卡片暂停不推迟这里
            .task(id: session?.lastActivityAt) {
                guard session?.lastActivityAt != nil else { return }
                guard (try? await Task.sleep(for: .seconds(VoiceSession.contextIdleTimeout))) != nil else { return }
                session?.endIfIdle()
            }
            // 记过几天账、到了有成就感的时候，稍等片刻、不打断用户时弹一次系统评分
            .modifier(ReviewPromptModifier(voice: voice))
            // 公告弹在根视图上，看不到语音状态，由这里告诉它
            .onAppear {
                AnnouncementStore.shared.isVoiceInUse = { [weak voice] in voice?.isInUse == true }
            }
            // 每轮结束后用触感和 VoiceOver 播报结果；记账顺利完成时立即收起卡片、换成轻提示
            .onChange(of: session?.latestTurn?.outcome) { _, outcome in
                announce(outcome)
                noteEntryInDaily(after: outcome)
                closeCardIfQuietlyCompleted()
                presentGuestTrialUsedUpIfNeeded(after: outcome)
                leaveMembersOnlyTierIfRefused(after: outcome)
            }
            // 记账完成的轻提示停留一会儿后收起；换了新提示时重新计时
            .task(id: voice.completionToast?.id) {
                guard let toast = voice.completionToast else { return }
                guard (try? await Task.sleep(for: toast.duration)) != nil else { return }
                if voice.completionToast?.id == toast.id {
                    voice.completionToast = nil
                }
            }
            .appHaptic(trigger: session?.latestTurn?.outcome) { _, outcome -> AppHaptic? in
                switch outcome {
                case .reply?, .ask?: .success
                case .accountRequired?: .warning
                case .failed?: .error
                case .processing?, nil: nil
                }
            }
            .sheet(item: $voice.presentedTransaction) { item in
                NavigationStack {
                    BookkeepingTransactionDetailView(transactionID: item.id)
                        .toolbar {
                            // 关闭按钮排在最左；卡片上点一行先看详情，想在记账页列表里看到这一笔，从右边的定位去：关掉详情，切到记账页定位并标出来
                            ToolbarItem(placement: .cancellationAction) {
                                Button(text("common.close"), systemImage: "xmark") { voice.presentedTransaction = nil }
                            }
                            if let change = item.locateChange {
                                ToolbarItem(placement: .topBarLeading) {
                                    Button(text("voice.change.locate.action"), systemImage: "scope") {
                                        voice.presentedTransaction = nil
                                        voice.pendingLocate = change
                                    }
                                    .accessibilityHint(Text(text("voice.change.locate.hint")))
                                    .accessibilityIdentifier("voice-transaction-locate")
                                }
                            }
                        }
                }
            }
            .sheet(item: $voice.presentedAccount) { item in
                // 账户详情右侧已有编辑和更多菜单，关闭放在左侧
                closableSheet(close: { voice.presentedAccount = nil }) {
                    AccountDetailView(accountID: item.id)
                }
            }
            .sheet(isPresented: $voice.isRecurringRulesPresented) {
                // 列表右侧已有新建按钮，关闭放在左侧
                closableSheet(close: { voice.isRecurringRulesPresented = false }) {
                    RecurringRuleListView()
                }
            }
            .sheet(isPresented: $voice.isSubscriptionsPresented, onDismiss: {
                voice.subscriptionSheetDetailID = nil
                // 在订阅列表里点了「截图导入」：弹层关好后再盖上聊天页，把截图发出去
                voice.sendPendingChatDraft()
            }) {
                // 根页面是订阅列表，点开的那条推在上面；返回就是全部订阅
                UserSubscriptionSheetStack(initialDetailID: voice.subscriptionSheetDetailID) {
                    voice.isSubscriptionsPresented = false
                }
            }
            .sheet(item: $voice.manualEntryNote) { item in
                VoiceManualEntrySheet(note: item.text, ledgerID: voice.ledgerTarget.id) { voice.manualEntryNote = nil }
            }
            .sheet(item: $voice.accountCreationTurn) { turn in
                VoiceAccountCreationSheet(turn: turn, voice: voice)
            }
            .fullScreenCover(isPresented: $voice.isChatPresented, onDismiss: {
                // 这些轮次已经在聊天页看过了，回到一级页面不再弹出卡片
                voice.session?.hideFinishedCardTurns()
                // 聊天页开着时点了「查看」的小票：聊天页关完了才交给记账页弹出
                if let id = voice.quickEditAfterChatDismiss {
                    voice.quickEditAfterChatDismiss = nil
                    WidgetLaunchRouter.shared.pendingQuickEdit = id
                }
            }) {
                AIChatView()
            }
            .sheet(isPresented: $voice.isModelTierPresented) {
                closableSheet(close: { voice.isModelTierPresented = false }) {
                    AIModelTierView(scope: .quickVoice)
                }
            }
            // 卡片上新建被免费版上限拦下时打开；聊天页盖在上面时由聊天页自己弹
            .membershipSheet(isPresented: $voice.isMembershipPresented)
            // 点数不足时卡片上的「签到领点数」：不切到「我的」，就地弹出签到页，签完关掉还在原来的页面
            .sheet(isPresented: $voice.isCheckInPresented) {
                closableSheet(close: { voice.isCheckInPresented = false }) {
                    CheckInView()
                }
            }
            // 聊天页盖在上面时，这些提示由聊天页自己弹，这里弹不出来
            .voiceInputAlerts(
                voice.input,
                isEnabled: !voice.isChatPresented,
                guestTrialLimit: voice.guestTrial.limit,
                onManualEntry: { voice.manualEntryNote = VoiceManualEntryNote(text: "") }
            ) {
                signInPresentation.present(reason: .voiceBookkeeping)
            }
            // 同上：聊天页盖在上面时由聊天页弹说明
            .aiProcessingConsentSheet(voice, isEnabled: !voice.isChatPresented)
            .alert(text("voice.undo.failed"), isPresented: undoFailureBinding) {
                Button(text("common.close"), role: .cancel) {}
            }
            // 放在最外层：弹层只继承挂载点外面的环境，放在弹层修饰符里面时聊天页读不到，会直接崩溃
            .environment(voice)
    }

    /// 一次性提示的展示时长（秒）。
    private static let hintDuration: Double = 1.5

    /// 刚在系统授权框里允许了麦克风和语音识别（首次引导里、第一次按麦克风时），或从系统设置开了权限回来：
    /// 马上预热识别，第一句不用等模型加载。没授权或条件没变时什么都不做；专有名词还没读出来时等语音区域自己预热。
    private func prepareRecognizer() {
        guard !voice.contextualStrings.isEmpty else { return }
        voice.input.prepareRecognizer(locale: locale, contextualStrings: voice.contextualStrings)
    }

    /// 卡片闲置计时的依据；任一项变化都从头计时。
    private struct CardIdleKey: Equatable {
        /// 最近一轮结束、撤销或确认账户的时刻。
        let lastActivityAt: Date

        /// 这次闲置多久后收起，按卡片上的内容和读屏决定。
        let timeout: TimeInterval

        /// 是否暂停计时：用户在碰卡片、在用麦克风，或卡片上盖着弹层、提示、登录页。
        let isPaused: Bool
    }

    /// 当前的卡片闲置计时依据；卡片没有内容或会话还没有活动时为 nil，不计时。
    private var cardIdleKey: CardIdleKey? {
        guard let session, session.isActive, let lastActivityAt = session.lastActivityAt else { return nil }
        return CardIdleKey(
            lastActivityAt: lastActivityAt,
            timeout: session.currentCardIdleTimeout(isVoiceOverRunning: isVoiceOverEnabled),
            isPaused: voice.isCardIdlePaused || signInPresentation.isPresented
                || signInPresentation.pendingPromptReason != nil
        )
    }

    /// 刚结束的一轮记账不用用户再看（`VoiceSession.quietlyCompletedCardTurn`）时立即收起首页卡片，在原处浮出轻提示。
    ///
    /// 有要用户确认或回应的内容时什么都不做，卡片照常留着。下面几种情况也不收，照常按闲置计时：
    /// 聊天页盖在上面（这一轮显示在聊天页里）；开着读屏（读屏用户要在卡片上找撤销，收起后结果已由 `announce(_:)` 念过）；
    /// 用户正碰着卡片、按着麦克风或卡片上开着弹层（`isCardIdlePaused`）。
    private func closeCardIfQuietlyCompleted() {
        #if DEBUG
        // 截 App Store 宣传图时卡片要停住
        if AppStoreScreenshotFixture.holdsHighlights { return }
        #endif
        guard let session, !voice.isChatPresented, !isVoiceOverEnabled, !voice.isCardIdlePaused,
              !signInPresentation.isPresented,
              let turn = session.quietlyCompletedCardTurn
        else { return }
        session.hideFinishedCardTurns()
        voice.completionToast = .success(
            turn.completionToastText(locale: locale, includesTiming: VoiceTimingFeature.isSummaryVisible),
            accessibilityIdentifier: "voice-completion-toast"
        )
    }

    /// 未登录的一轮结束后，试用用完了就弹「试用已用完」：服务端回了“已用完”，或者这一句用掉了最后一次。
    ///
    /// 用掉最后一次的那句照常记账，等结果出来后再弹，不打断这一句；同一次用完只弹一次。
    ///
    /// - Parameter outcome: 最近一轮的结果。
    private func presentGuestTrialUsedUpIfNeeded(after outcome: VoiceSession.Turn.Outcome?) {
        guard let outcome, outcome != .processing, !authStore.isAuthenticated else { return }
        let hasNotice = voice.guestTrial.takeUsedUpNotice()
        guard outcome == .failed(.guestTrialExhausted) || hasNotice else { return }
        voice.input.alert = .guestTrialExhausted
    }

    /// 服务端说当前账号不是会员、用不了会员专属的模型：下一句先换回别的模型，再查一次会员状态。
    ///
    /// 平常发出去之前本机就拦住了；走到这里多半是会员刚到期、退款，或本机的状态还没更新。
    ///
    /// - Parameter outcome: 最近一轮的结果。
    private func leaveMembersOnlyTierIfRefused(after outcome: VoiceSession.Turn.Outcome?) {
        guard outcome == .failed(.membershipRequired) else { return }
        aiPoints?.noteMembersOnlyRefused()
        Task { await membership?.refresh() }
    }

    /// 翻开着小账本、这一轮却记进了日常：那本的页面上提醒一次「默认记到这本」。
    ///
    /// - Parameter outcome: 最近一轮的结果。
    private func noteEntryInDaily(after outcome: VoiceSession.Turn.Outcome?) {
        guard case .reply = outcome, let turn = session?.latestTurn, turn.ledger.id == nil,
              turn.changes.contains(where: { $0.entryChange?.kind == .created })
        else { return }
        SmallLedgerShelf.shared.noteEntryInDaily(.voice)
    }

    /// VoiceOver 播报本轮结果。
    private func announce(_ outcome: VoiceSession.Turn.Outcome?) {
        guard let turn = session?.latestTurn, outcome != .processing, let text = turn.resultText(locale: locale)
        else { return }
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private var undoFailureBinding: Binding<Bool> {
        Binding(
            get: { !voice.isChatPresented && session?.hasUndoFailure == true },
            set: { if !$0 { voice.session?.hasUndoFailure = false } }
        )
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }

    /// 以弹层打开的二级页面：包一层导航栈，左上角放关闭按钮（`.cancellationAction`、`xmark`），点了调用 `close`。
    ///
    /// - Parameters:
    ///   - close: 关闭弹层的动作。
    ///   - content: 弹层里的页面。
    private func closableSheet<Page: View>(close: @escaping () -> Void, @ViewBuilder content: () -> Page) -> some View {
        NavigationStack {
            content()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(text("common.close"), systemImage: "xmark", action: close)
                    }
                }
        }
    }
}

/// 按住说话时的提示：未登录的免费试用用完时询问去登录还是手动记账，以及权限、识别不可用。
private struct VoiceInputAlertModifier: ViewModifier {
    @Environment(\.locale) private var locale

    /// 按住说话的交互逻辑，提示来自它的 `alert`。
    let input: VoiceInputController

    /// 是否由这一层弹出提示；同一份提示同时挂在根导航和聊天页，只有最上面的一层能弹。
    let isEnabled: Bool

    /// 未登录的免费试用上限，写进「N 次免费试用已用完」。
    let guestTrialLimit: Int

    /// 用户在试用用完的弹窗里选择手动记账。
    let onManualEntry: () -> Void

    /// 用户在试用用完的弹窗里选择去登录。
    let onSignIn: () -> Void

    func body(content: Content) -> some View {
        content
            .alert(
                input.alert.map { alertTitle(for: $0) } ?? "",
                isPresented: inputAlertBinding,
                presenting: input.alert
            ) { alert in
                alertActions(for: alert)
            } message: { alert in
                if let message = alertMessage(for: alert) {
                    Text(message)
                }
            }
    }

    private var inputAlertBinding: Binding<Bool> {
        Binding(
            get: { isEnabled && input.alert != nil },
            set: { if !$0 { input.alert = nil } }
        )
    }

    private func alertTitle(for alert: VoiceInputAlert) -> String {
        switch alert {
        case .guestTrialExhausted:
            String(format: text("voice.guestTrial.exhausted.title"), locale: locale, guestTrialLimit)
        case .permissionDenied: text("voice.permission.title")
        case .unsupported: text("voice.error.unsupported")
        case .microphoneUnavailable: text("voice.error.microphoneUnavailable")
        case .recognitionFailed: text("voice.error.recognitionFailed.title")
        }
    }

    private func alertMessage(for alert: VoiceInputAlert) -> String? {
        switch alert {
        case .guestTrialExhausted: text("voice.guestTrial.exhausted.message")
        case .permissionDenied: text("voice.permission.message")
        case .recognitionFailed: text("voice.error.recognitionFailed.message")
        case .unsupported, .microphoneUnavailable: nil
        }
    }

    @ViewBuilder
    private func alertActions(for alert: VoiceInputAlert) -> some View {
        switch alert {
        case .guestTrialExhausted:
            Button(text("voice.guestTrial.exhausted.signIn"), action: onSignIn)
            Button(text("voice.guestTrial.exhausted.manualEntry"), action: onManualEntry)
            Button(text("common.cancel"), role: .cancel) {}
        case .permissionDenied:
            Button(text("voice.permission.settings")) {
                SystemPermission.openAppSettings()
            }
            Button(text("common.cancel"), role: .cancel) {}
        case .recognitionFailed:
            // 听写开关在系统的键盘设置里，App 只能打开自己的权限页，那里没有这个开关，所以不给「去设置」
            Button(text("voice.error.recognitionFailed.dismiss"), role: .cancel) {}
        case .unsupported, .microphoneUnavailable:
            Button(text("common.close"), role: .cancel) {}
        }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

extension View {
    /// 挂上按住说话的提示。
    ///
    /// - Parameters:
    ///   - input: 按住说话的交互逻辑。
    ///   - isEnabled: 是否由这一层弹出提示。
    ///   - guestTrialLimit: 未登录的免费试用上限，写进试用用完的弹窗标题。
    ///   - onManualEntry: 用户在试用用完的弹窗里选择手动记账。
    ///   - onSignIn: 用户在试用用完的弹窗里选择去登录。
    func voiceInputAlerts(
        _ input: VoiceInputController,
        isEnabled: Bool = true,
        guestTrialLimit: Int,
        onManualEntry: @escaping () -> Void,
        onSignIn: @escaping () -> Void
    ) -> some View {
        modifier(
            VoiceInputAlertModifier(
                input: input,
                isEnabled: isEnabled,
                guestTrialLimit: guestTrialLimit,
                onManualEntry: onManualEntry,
                onSignIn: onSignIn
            )
        )
    }
}

/// 从会话卡片打开详情的流水。
struct VoicePresentedTransaction: Identifiable {
    /// 流水 UUID。
    let id: UUID

    /// 卡片上被点的这次改动；有值时详情左上角可以去记账页定位这一笔。
    var locateChange: VoiceEntryChange?
}

/// 从会话卡片打开详情的账户。
struct VoicePresentedAccount: Identifiable {
    /// 账户 UUID。
    let id: UUID
}

/// 带着这句话去手动记账时预填的备注。
struct VoiceManualEntryNote: Identifiable {
    /// 稳定标识。
    let id = UUID()

    /// 预填的备注文字。
    let text: String
}
