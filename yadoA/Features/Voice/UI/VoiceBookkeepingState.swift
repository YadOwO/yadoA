import SwiftUI
import UIKit

/// 语音记账在麦克风、会话卡片和根导航之间共享的状态：同一个会话、同一个按住说话控制器。
///
/// 麦克风和会话卡片出现在每个一级页面上，切换 Tab 时会话不中断；iPhone 上 iOS 26.1 起麦克风挂在 Tab Bar 附属栏里，
/// 和页面里的会话卡片不在同一棵视图下，因此由根导航持有，通过环境交给附属栏和各一级页面。
@MainActor
@Observable
final class VoiceBookkeepingState {
    /// 当前语音会话；根导航第一次出现时创建。
    var session: VoiceSession?

    /// 按住说话的交互逻辑。
    let input: VoiceInputController

    /// 未登录时 AI 免费试用的次数和地区；未登录时语音区域、聊天页显示剩余次数，用完后按下麦克风改为询问去登录。
    let guestTrial: GuestAITrialStore

    /// 当前是否已登录；由根导航注入，默认按已登录处理（不拦）。发出一句话前据此判断免费试用是否已用完。
    var isSignedIn: () -> Bool = { true }

    /// 识别时优先识别的账户名、分类名；进入一级页面时读一次，按下时不再查库，避免卡住按下后的第一帧。
    var contextualStrings: [String] = []

    /// Tab Bar 附属栏里麦克风顶边在窗口中的位置；附属栏不显示时为 nil。
    ///
    /// 页面内容区的底部安全区不包含附属栏，会话卡片和提示据此抬到附属栏上方。
    var accessoryMinY: CGFloat?

    /// 卡片上点选、等待记账页定位的一笔流水；根导航据此切回记账页，记账页可见时取走并清空。
    var pendingLocate: VoiceEntryChange?

    /// 从卡片打开详情的流水；由根导航以弹层展示，不离开当前页面，会话卡片保留在下面。
    var presentedTransaction: VoicePresentedTransaction?

    /// 从卡片打开详情的账户；由根导航以弹层展示，不离开当前页面，会话卡片保留在下面。
    var presentedAccount: VoicePresentedAccount?

    /// 是否从卡片打开了周期记账列表；由根导航以弹层展示，不离开当前页面，会话卡片保留在下面。
    var isRecurringRulesPresented = false

    /// 是否从卡片打开了订阅列表；由根导航以弹层展示，不离开当前页面，会话卡片保留在下面。
    var isSubscriptionsPresented = false

    /// 从卡片点开的那条订阅：订阅弹层打开时直接推入它的详情；关掉弹层后清空。
    var subscriptionSheetDetailID: UUID?

    /// 带着这句话去手动记账时预填的备注；由根导航以弹层展示。
    var manualEntryNote: VoiceManualEntryNote?

    /// 因为没有账户没能记上、正在为它新建账户的一轮；由根导航以弹层展示，建好后接着处理这句话。
    var accountCreationTurn: VoiceSession.Turn?

    /// 是否打开模型选择：点数不够所用档位但够更便宜的档位时，从卡片上打开；由根导航以弹层展示，切换后关掉可以接着说。
    var isModelTierPresented = false

    /// 是否打开会员页：新建订阅或周期记账被免费版上限拦下时，从卡片上打开；由根导航以弹层展示，关掉后会话卡片还在。
    var isMembershipPresented = false

    /// 是否打开每日签到：点数不足、今天还没签到时，从卡片上打开；由根导航以弹层展示，签完关掉可以接着说。
    var isCheckInPresented = false

    /// 是否打开聊天页；由根导航全屏展示，关闭后回到原来的一级页面。
    var isChatPresented = false

    /// 聊天页开着时从小组件或截图记账「查看」要弹小票的流水：等聊天页完全关掉（全屏页的 onDismiss）再交给记账页，关全屏页的同时弹小票会失败。
    var quickEditAfterChatDismiss: UUID?

    /// 等卡片上打开的订阅列表关掉后再发进聊天页的一句话：在那里点了「截图导入」时，要先关掉弹层才能盖上聊天页。
    private(set) var pendingChatDraft: VoiceChatDraft?

    /// 请聊天页退回对话：在聊天页里点开的订阅列表发出「截图导入」后，回到对话看结果。每次请求加一。
    private(set) var chatReturnRequest = 0

    /// 记账顺利完成、卡片立即收起后，在语音区域卡片原来的位置浮出的轻提示，例如「已记账：午饭 ¥28.00」。
    ///
    /// 由根导航设置并计时收起（见 `VoiceBookkeepingHost`），一级页面的语音区域负责显示；点一下提前收起。
    var completionToast: AppToast?

    /// 当前账号是否已同意“AI 记账说明”；由根导航注入真实判断，默认按未同意处理，保守拦截。
    var isAIProcessingConsented: () -> Bool = { false }

    /// 是否正在弹出“AI 记账说明”；由根导航和聊天页的弹层修饰符展示。
    var isAIConsentPresented = false

    /// 用户同意后要接着做的事；弹层完全关掉后才执行。
    private var aiConsentContinuation: VoiceAIConsentContinuation?

    /// 用户是否点了“同意并继续”；向下滑关掉弹层等同于“暂不使用”，此时为 false。
    private var didAcceptAIConsent = false

    /// 底部导航现在是不是停在记账页；由根导航更新。
    var isHomeSelected = false

    /// 现在发出的话记到哪本：看着哪本就记到哪本。首页翻开着小账本时记到那本（包括从首页打开的聊天页），
    /// 在图表、账户、我的这三页说的记到日常，「默认记到这本」开着的那几天记到那一本；用着小账本时提示里写明。
    var ledgerTarget: VoiceLedgerTarget {
        let shelf = SmallLedgerShelf.shared
        guard !isHomeSelected else { return shelf.recordingTarget }
        var target = shelf.elsewhereTarget
        target.isMentioned = target.isMentioned || shelf.openLedger != nil
        return target
    }

    /// 话筒和聊天输入框上「记到 X」写的那本；不用写时为 `nil`，照常轮换示例说法。
    ///
    /// 平时只有记到小账本才写；别的入口正默认记到小账本、眼前却是日常时也写上，免得以为在这里说的也进那本。
    ///
    /// - Parameter locale: 文案使用的语言环境。
    func shownLedgerName(locale: Locale) -> String? {
        ledgerTarget.name ?? SmallLedgerShelf.shared.activeDefault.map { _ in
            AccountLocalization.string("smallLedger.daily", locale: locale)
        }
    }

    /// 现在发出的话算哪个入口：聊天页全屏盖住了一级页面，打开时发出的每一句（说话、打字、点选、重发、
    /// 建好账户后接着处理）都用 AI 对话的模型，否则用快捷语音的模型。
    var modelScope: AIModelScope {
        isChatPresented ? .chat : .quickVoice
    }

    /// 用户是否正在碰会话卡片：手指按着（点、拖动、长按选字），或内容还在惯性滚动；由当前页面上的卡片报告。
    var isTouchingCard = false

    /// 创建语音状态。
    ///
    /// - Parameters:
    ///   - guestTrial: 未登录时的免费试用；为空时读本机的 UserDefaults 和钥匙串，测试传入隔离的存储。
    ///   - input: 按住说话的交互逻辑；为空时用系统识别和系统权限，测试传入不弹系统授权框的一份。
    init(guestTrial: GuestAITrialStore? = nil, input: VoiceInputController? = nil) {
        // 默认参数在非隔离上下文中求值，碰不到主线程隔离的类型，所以在初始化体内创建默认值
        self.guestTrial = guestTrial ?? GuestAITrialStore()
        self.input = input ?? Self.makeInput()
    }

    /// 平时的按住说话交互逻辑；录宣传视频时（`PromoRecording`）改用脚本识别，不开麦克风。
    private static func makeInput() -> VoiceInputController {
        #if DEBUG
        if PromoRecording.isEnabled {
            return VoiceInputController(recognizer: PromoSpeechRecognizer(), permission: { .granted })
        }
        #endif
        return VoiceInputController()
    }

    /// 会话是否正在处理上一句。
    var isProcessing: Bool {
        session?.isProcessing == true
    }

    /// 用户是不是正在说话、等结果或碰着卡片；自己弹出来的东西（评分、公告）要避开这些时候。
    var isInUse: Bool {
        isProcessing || isTouchingCard || input.isPressing || input.isRecording || input.isFinishing
    }

    /// 未登录且已知免费试用用完：这时不收音、不发请求，改为弹出「试用已用完」询问去登录还是手动记账。
    ///
    /// - Parameter isSignedIn: 当前是否已登录。
    func isGuestTrialUsedUp(isSignedIn: Bool) -> Bool {
        !isSignedIn && guestTrial.isUsedUp
    }

    /// 未登录且免费试用已用完时弹出「试用已用完」，所有发往 AI 的入口共用这一道检查。
    ///
    /// - Parameter isSignedIn: 当前是否已登录；为空时读根导航注入的 `isSignedIn`。
    /// - Returns: 弹出了提示时为 true，调用方应当直接返回。
    @discardableResult
    func presentGuestTrialUsedUpIfNeeded(isSignedIn: Bool? = nil) -> Bool {
        guard isGuestTrialUsedUp(isSignedIn: isSignedIn ?? self.isSignedIn()) else { return false }
        input.transientHint = nil
        // 这次用完已经提示了，之后不再补一遍
        _ = guestTrial.takeUsedUpNotice()
        input.alert = .guestTrialExhausted
        return true
    }

    /// 卡片的闲置计时是否暂停：用户在碰卡片、在用麦克风，或卡片上盖着弹层和提示；恢复后重新计时。
    ///
    /// 免得看完详情回来卡片已经没了，或者话说到一半，上面几轮从卡片上消失。登录页由根视图另外判断。
    var isCardIdlePaused: Bool {
        isTouchingCard || input.isPressing || input.isRecording || input.isFinishing || isPresentingOverCard
    }

    /// 卡片上点开的弹层或提示是否还开着：详情、周期记账、订阅、手动记账、新建账户、模型选择、会员页、签到、聊天页、AI 记账说明，
    /// 以及按住说话和撤销失败的提示。
    private var isPresentingOverCard: Bool {
        presentedTransaction != nil || presentedAccount != nil || isRecurringRulesPresented || isSubscriptionsPresented
            || manualEntryNote != nil
            || accountCreationTurn != nil || isModelTierPresented || isMembershipPresented || isCheckInPresented
            || isChatPresented
            || isAIConsentPresented
            || input.alert != nil || session?.hasUndoFailure == true
    }

    /// 没同意“AI 记账说明”时先弹出说明，所有发往 AI 的入口共用这一道检查。
    ///
    /// - Parameter continuation: 用户同意后，弹层完全关掉再接着做的事；没有要接着做的事时为 nil。
    /// - Returns: 已同意时为 false，调用方照常继续；没同意时弹出说明并返回 true，调用方应当直接返回。
    @discardableResult
    func presentAIConsentIfNeeded(then continuation: VoiceAIConsentContinuation? = nil) -> Bool {
        guard !isAIProcessingConsented() else { return false }
        input.transientHint = nil
        aiConsentContinuation = continuation
        didAcceptAIConsent = false
        isAIConsentPresented = true
        return true
    }

    /// 用户点了“同意并继续”：记下同意并关掉弹层，接着做的事等弹层完全关掉后在 `finishAIConsent()` 里执行。
    ///
    /// 同意状态本身由弹层写入 `AIPointsStore`。
    func acceptAIConsent() {
        didAcceptAIConsent = true
        isAIConsentPresented = false
    }

    /// 用户点了“暂不使用”，或向下滑关掉了弹层：只关掉弹层，不发请求，也不接着做任何事。
    func declineAIConsent() {
        isAIConsentPresented = false
    }

    /// 弹层完全关掉后调用（弹层的 `onDismiss`）：同意过才执行接着要做的事，然后清空记录。
    ///
    /// 不在点按钮时直接打开聊天页，因为关弹层的同时盖上全屏页会失败。
    func finishAIConsent() {
        if didAcceptAIConsent, let continuation = aiConsentContinuation {
            switch continuation {
            case .openChat:
                isChatPresented = true
            case .openChatAndSend(let draft):
                isChatPresented = true
                send(draft.text, images: draft.images)
            case .send(let draft):
                send(draft.text, images: draft.images)
            case .askVoicePermission(let locale):
                input.askPermission(locale: locale)
            }
        }
        aiConsentContinuation = nil
        didAcceptAIConsent = false
    }

    /// 按下麦克风：未登录且免费试用已用完时不收音，松手后询问去登录还是手动记账；没同意“AI 记账说明”时弹出说明，
    /// 也不收音，同意后接着问麦克风和语音识别权限，一次问完；其他情况开始收音。未登录还有试用次数时和已登录一样。
    ///
    /// - Parameters:
    ///   - isSignedIn: 当前是否已登录。
    ///   - locale: 识别使用的语言。
    func beginPress(isSignedIn: Bool, locale: Locale) {
        let isTrialUsedUp = isGuestTrialUsedUp(isSignedIn: isSignedIn)
        if !isTrialUsedUp, presentAIConsentIfNeeded(then: .askVoicePermission(locale)) {
            return
        }
        input.pressBegan(
            blockingAlert: isTrialUsedUp ? .guestTrialExhausted : nil,
            locale: locale,
            contextualStrings: { [weak self] in self?.contextualStrings ?? [] },
            // 一级页面上轻点麦克风的人可能是想打字：顺带指一下右边的键盘入口；聊天页本身有输入框，只说按住说话
            shortPressHintKey: isChatPresented ? VoiceInputController.defaultShortPressHintKey : "voice.mic.holdHint.orType"
        )
    }

    /// 无障碍模式下切换收音。
    ///
    /// - Parameters:
    ///   - isSignedIn: 当前是否已登录。
    ///   - locale: 识别使用的语言。
    func toggleRecording(isSignedIn: Bool, locale: Locale) {
        let isTrialUsedUp = isGuestTrialUsedUp(isSignedIn: isSignedIn)
        if !isTrialUsedUp, presentAIConsentIfNeeded(then: .askVoicePermission(locale)) {
            return
        }
        input.toggleRecording(
            blockingAlert: isTrialUsedUp ? .guestTrialExhausted : nil,
            locale: locale,
            contextualStrings: { [weak self] in self?.contextualStrings ?? [] },
            onText: { [weak self] in self?.send($0) }
        )
    }

    /// 打开聊天页：未登录且免费试用已用完时和按住说话一样询问去登录还是手动记账；正在说话时不响应。
    /// 上一句还在处理时可以打开，结果会出现在聊天页里。
    ///
    /// - Parameter isSignedIn: 当前是否已登录。
    func openChat(isSignedIn: Bool) {
        guard !input.isPressing, !input.isFinishing else { return }
        guard !presentGuestTrialUsedUpIfNeeded(isSignedIn: isSignedIn) else { return }
        guard !presentAIConsentIfNeeded(then: .openChat) else { return }
        input.transientHint = nil
        isChatPresented = true
    }

    /// 把别的页面准备好的一句话发进聊天页，例如订阅页「截图导入」选好的截图。
    ///
    /// 和打开聊天页一样先看免费试用和“AI 记账说明”。聊天页已经开着（订阅列表是在聊天页里点开的）时退回对话再发；
    /// 订阅列表是从卡片上以弹层打开的，先关掉弹层，关好后由 `sendPendingChatDraft()` 接着打开聊天页。
    /// - Parameter draft: 要发的文字和已存到本机的图片。
    func sendToChat(_ draft: VoiceChatDraft) {
        guard !input.isPressing, !input.isFinishing else { return }
        if isChatPresented {
            chatReturnRequest += 1
            guard !presentGuestTrialUsedUpIfNeeded() else { return }
            guard !presentAIConsentIfNeeded(then: .send(draft)) else { return }
            send(draft.text, images: draft.images)
        } else if isSubscriptionsPresented {
            pendingChatDraft = draft
            isSubscriptionsPresented = false
        } else {
            openChat(sending: draft)
        }
    }

    /// 卡片上点了一条订阅：打开订阅弹层，并直接推入它的详情。
    ///
    /// - Parameter subscriptionID: 订阅 UUID。
    func openSubscription(_ subscriptionID: UUID) {
        subscriptionSheetDetailID = subscriptionID
        isSubscriptionsPresented = true
    }

    /// 卡片上打开的订阅列表关掉后调用（弹层的 `onDismiss`）：有等着发的话，打开聊天页发出去。
    func sendPendingChatDraft() {
        guard let draft = pendingChatDraft else { return }
        pendingChatDraft = nil
        openChat(sending: draft)
    }

    /// 打开聊天页并发出一句话；没同意“AI 记账说明”时先弹说明，同意后再打开、再发。
    private func openChat(sending draft: VoiceChatDraft) {
        guard !presentGuestTrialUsedUpIfNeeded() else { return }
        guard !presentAIConsentIfNeeded(then: .openChatAndSend(draft)) else { return }
        input.transientHint = nil
        isChatPresented = true
        send(draft.text, images: draft.images)
    }

    /// 发送一句话或点选的候选项；入口在调用时就定下，之后关掉聊天页也不变。
    ///
    /// - Parameters:
    ///   - text: 识别出或打出来的文字，或候选项文案。
    ///   - option: 点选的候选项；直接说话或打字时为空。
    ///   - images: 随这句话发送的图片。
    func send(_ text: String, option: VoiceAskOption? = nil, images: [VoiceImageUpload] = []) {
        guard let session else { return }
        guard !presentGuestTrialUsedUpIfNeeded() else { return }
        guard !presentAIConsentIfNeeded() else { return }
        // 说话发出的一句带上识别收尾耗时；点选候选项没有识别
        let speechFinalizeDuration = option == nil ? input.takeSpeechFinalizeDuration() : nil
        let scope = modelScope
        let ledger = ledgerTarget
        Task {
            await session.send(
                text,
                selectedOption: option,
                speechFinalizeDuration: speechFinalizeDuration,
                images: images,
                scope: scope,
                ledger: ledger
            )
        }
    }

    /// 重新发送没能完成的一轮：文字和图片都和原来一样，图片从本机文件读回。
    ///
    /// - Parameters:
    ///   - turn: 没能完成的一轮。
    ///   - images: 图片文件存储。
    func resend(_ turn: VoiceSession.Turn, images: AIChatImageStore = .production) {
        let uploads = turn.imageFileNames.compactMap { fileName in
            images.data(for: fileName).map { VoiceImageUpload(fileName: fileName, data: $0) }
        }
        guard !turn.userText.isEmpty || !uploads.isEmpty else { return }
        send(turn.userText, images: uploads)
    }

    /// 关闭会话卡片，同时作废还在收尾的语音输入，避免它在卡片收起后识别完成、又弹出新的一轮。
    func closeCard() {
        input.cancel()
        session?.closeCard()
        // 卡片收起时可能来不及报告松手，这里清掉，免得下一张卡片一直不计时
        isTouchingCard = false
    }

    /// 结束当前对话段；用于账本被替换、记录被清空或换账号，之后不能再引用之前的内容。
    func endSession() {
        input.cancel()
        session?.end()
        isTouchingCard = false
    }
}

/// 用户同意“AI 记账说明”后要接着做的事。
enum VoiceAIConsentContinuation: Equatable {
    /// 接着打开聊天页。
    case openChat

    /// 接着打开聊天页，并发出这句话（订阅页「截图导入」）。
    case openChatAndSend(VoiceChatDraft)

    /// 聊天页已经开着，接着发出这句话。
    case send(VoiceChatDraft)

    /// 接着问麦克风和语音识别权限，都有了提示“好了，按住说话”；带提示使用的语言。
    case askVoicePermission(Locale)
}

/// 麦克风放在哪里。
@MainActor
enum VoiceMicPlacement {
    /// 是否把麦克风放进 Tab Bar 附属栏，跟随 Tab Bar 滚动收起。
    ///
    /// 只在 iPhone 的 iOS 26.1 及以上启用：需要 `tabViewBottomAccessory(isEnabled:)` 才能只在一级页面显示；
    /// iPad 的 Tab Bar 在顶部，仍用悬浮按钮。按设备而不是尺寸类别判断，避免旋转或调整窗口大小时麦克风换位置打断按住。
    static var usesTabBarAccessory: Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return false }
        if #available(iOS 26.1, *) {
            return true
        }
        return false
    }

    /// 是否把整个语音区域（麦克风、打字入口、会话卡片和提示）放在内容区右下角。
    ///
    /// 只在 iPad 上启用：Tab Bar 在顶部，底部空着，双手拿着 iPad 时右手拇指正好按到右下角。
    /// 这时各一级页面不再各挂一份语音区域，改由 `AppTabView` 给每个 Tab 的整块内容挂一份（`voiceCornerDock(isShown:)`），
    /// 两栏时也不会压在左栏的列表上。和上面一样按设备而不是尺寸类别判断，旋转或调整窗口大小时位置不变。
    static var usesCornerDock: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }
}

/// 别的页面准备好、要发进聊天页的一句话：文字和已存到本机的图片，例如订阅页「截图导入」。
struct VoiceChatDraft: Equatable {
    /// 随图片发出的文字。
    let text: String

    /// 已压缩并存到本机的图片。
    let images: [VoiceImageUpload]
}
