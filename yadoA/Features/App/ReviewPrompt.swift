import Foundation
import Observation
import StoreKit
import SwiftUI
import UIKit

/// 系统评分弹窗的判定规则：只看本机记下的状态，不碰界面，方便测试。
///
/// - **一共只弹一次**：弹过就不再弹，换版本、过多久都一样；想再评的人从设置里进；
/// - 主要在收下记账礼包时弹（一个月记满 7 天才有，见 `LedgerGift`）。礼包是记账送的，评不评分都给，礼包页面上不能提评分；
/// - 也在别的有成就感的时候弹：记过 `achievementDayThreshold` 天账以后，看完盖好的一罐豆子，或把一个月的图分享出去；
/// - 都没碰上的（例如没登录、领不了礼包），记过 `entryDayThreshold` 天账后记完一笔时弹。
///
/// 天数按「记过账的天数」算，同一天记多少笔都只算一天。
nonisolated struct ReviewPromptPolicy: Equatable, Sendable {
    /// 在什么时候考虑弹。
    enum Moment: Sendable {
        /// 刚收下记账礼包的点数；拿到礼包本身就说明记满了天数，不再另设门槛。
        case ledgerGift
        /// 看完盖好的一罐，或分享了一个月的图。
        case achievement
        /// 刚记完一笔。
        case entry
    }

    /// 看完罐子、分享之后弹，要先记过几天账。
    static let achievementDayThreshold = 7

    /// 记完一笔时弹，要先记过几天账。
    static let entryDayThreshold = 14

    /// 记过账的天数（语音、AI 对话、手动和截图记账都算，看的是动手记的那天，不是账上写的日期）。
    var recordedDayCount = 0

    /// 请求过系统弹窗的时间；还没弹过时为 nil。
    var promptedAt: Date?

    /// 现在是否可以请求系统评分弹窗。
    ///
    /// - Parameter moment: 现在是什么时候，决定要先记过几天账。
    /// - Returns: 从没弹过、天数达到这个时候的门槛时为 true。
    func shouldPrompt(at moment: Moment) -> Bool {
        guard promptedAt == nil else { return false }
        return switch moment {
        case .ledgerGift: true
        case .achievement: recordedDayCount >= Self.achievementDayThreshold
        case .entry: recordedDayCount >= Self.entryDayThreshold
        }
    }
}

/// 系统评分弹窗的全局状态：记下记过账的天数，到时机时标记「待弹」，由语音记账的根导航挑合适的时候真正弹出。
///
/// - 收下记账礼包、关掉礼包页之后（`recordLedgerGiftCollected`，由 `CheckInGiftOpeningView` 调用）；
/// - 有成就感的时候：看完盖好的一罐后离开（`finishJarViewing`，由 `BeanJarPage` 调用），或月度分享图真正存好、发出（`recordShare`，由 `BillShareView` 调用）；
/// - 成功记上的流水：AI 记账顺利结束的一轮（`VoiceSession.onTurnFinished`）、手动记账保存成功（`DiningExpenseEntryView`）
///   和后台截图记账（`ScreenshotBookkeepingIntent`）；导入账单、周期记账自动入账、出错、充值购买、注销等场景都不会触发。
/// - 后台截图记账时用户在别的 App 里，只记天数并留个记号，等打开 App 再判断（`evaluateBackgroundEntries`）。
/// - 状态存在 UserDefaults 里，换账号、清数据都不清，跟着这台设备上的 App 走。
/// - 真正弹出后才记下弹出时间（`markPrompted`），以后不再弹；等不到合适的时机、放弃这次时不记，下次再判断。
/// - UI 自动化（`--ui-testing-in-memory`）下不记天数也不弹，免得系统弹窗挡住用例。
@MainActor
@Observable
final class ReviewPromptStore {
    /// 应用内唯一的评分状态。
    static let shared = ReviewPromptStore()

    /// 记过账的天数的存储键。
    nonisolated static let recordedDayCountKey = "reviewPrompt.recordedDayCount"

    /// 最近一次算进天数的是哪天（`YYYYMMDD`）的存储键。
    nonisolated static let lastRecordedDayKey = "reviewPrompt.lastRecordedDay"

    /// 弹出时间的存储键；沿用旧版本的键，以前弹过的人也不再弹。
    nonisolated static let promptedAtKey = "reviewPrompt.lastPromptedAt"

    /// 「后台记过账、还没在打开 App 时判断过」的存储键。
    nonisolated static let hasBackgroundEntriesKey = "reviewPrompt.hasBackgroundEntries"

    /// 是否有一次待弹的评分请求；根导航看到后稍等片刻、确认没有打断用户再弹。
    private(set) var isRequestPending = false

    /// 这次打开罐子页，有没有好好看过一罐盖好的；离开那一页时才用来判断，看的时候不打扰。
    @ObservationIgnored private var hasSeenFinishedJar = false

    /// 保存计数和弹出记录。
    private let defaults: UserDefaults

    /// 是否记天数、弹出；UI 自动化下为 false。
    private let isEnabled: Bool

    /// 创建评分状态。
    ///
    /// - Parameters:
    ///   - defaults: 保存状态的存储，测试传入隔离实例。
    ///   - isEnabled: 是否记天数、弹出；nil 时按启动参数判断，UI 自动化下不启用。
    init(
        defaults: UserDefaults = .standard,
        isEnabled: Bool? = nil
    ) {
        self.defaults = defaults
        self.isEnabled = isEnabled ?? !ProcessInfo.processInfo.arguments.contains("--ui-testing-in-memory")
    }

    /// 当前存下的判定状态。
    var policy: ReviewPromptPolicy {
        ReviewPromptPolicy(
            recordedDayCount: defaults.integer(forKey: Self.recordedDayCountKey),
            promptedAt: defaults.object(forKey: Self.promptedAtKey) as? Date
        )
    }

    /// 在 App 里记账成功后调用（AI 记账顺利结束一轮、手动记账保存成功）：把今天算进记过账的天数，到时机时标记待弹。
    ///
    /// - Parameters:
    ///   - count: 这次成功新记的收支笔数；为 0（只查询、只改账户、出错等）时什么也不做。
    ///   - now: 当前时间，测试可以指定。
    func recordSuccessfulEntries(_ count: Int, now: Date = .now) {
        guard isEnabled, count > 0 else { return }
        countRecordedDay(now)
        requestIfNeeded(at: .entry)
    }

    /// 后台截图记账成功后调用：只记天数并留个记号，不标记待弹——这时用户在付款的 App 里，弹了也看不到。
    ///
    /// - Parameter now: 当前时间，测试可以指定。
    func recordBackgroundEntry(now: Date = .now) {
        guard isEnabled else { return }
        countRecordedDay(now)
        defaults.set(true, forKey: Self.hasBackgroundEntriesKey)
    }

    /// 打开 App 或回到前台时调用：上次判断之后在后台记过账，且到了时机，就标记待弹。
    ///
    /// 没在后台记过账时什么也不做，单纯打开 App 不会弹。
    func evaluateBackgroundEntries() {
        guard isEnabled, defaults.bool(forKey: Self.hasBackgroundEntriesKey) else { return }
        defaults.removeObject(forKey: Self.hasBackgroundEntriesKey)
        requestIfNeeded(at: .entry)
    }

    /// 打开了记账礼包、点数已经到账，正要关掉礼包页时调用：没弹过就标记待弹，等礼包页关掉再弹。
    func recordLedgerGiftCollected() {
        requestIfNeeded(at: .ledgerGift)
    }

    /// 好好看过一罐盖好的（或封好的特别版）时调用：先留个记号，等离开那一页再判断。
    func markFinishedJarSeen() {
        hasSeenFinishedJar = true
    }

    /// 从罐子页接着去看报告、去记一笔时调用：用户还有事要做，这次不弹。
    func discardSeenJar() {
        hasSeenFinishedJar = false
    }

    /// 离开罐子页时调用：刚才好好看过一罐盖好的，且到了时机，就标记待弹。
    func finishJarViewing() {
        guard hasSeenFinishedJar else { return }
        hasSeenFinishedJar = false
        requestIfNeeded(at: .achievement)
    }

    /// 月度分享图真正存好或发出后调用：到了时机就标记待弹，等分享页关掉再弹。
    func recordShare() {
        requestIfNeeded(at: .achievement)
    }

    /// 系统评分弹窗已经请求过：记下时间，清掉待弹，以后不再弹。
    ///
    /// - Parameter now: 当前时间，测试可以指定。
    func markPrompted(now: Date = .now) {
        defaults.set(now, forKey: Self.promptedAtKey)
        isRequestPending = false
    }

    /// 一直等不到合适的时机，或用户又开始手动记下一笔，放弃这次：只清掉待弹，不记弹出，下次再判断。
    func cancelPending() {
        isRequestPending = false
    }

    #if DEBUG
    /// 忘掉弹过没有，并把记过账的天数设成指定值；「开发」页测试用。
    ///
    /// - Parameter recordedDayCount: 记过账的天数；今天还没算进去，再记一笔就加一天。
    func resetForTesting(recordedDayCount: Int = 0) {
        defaults.removeObject(forKey: Self.promptedAtKey)
        defaults.removeObject(forKey: Self.lastRecordedDayKey)
        defaults.removeObject(forKey: Self.hasBackgroundEntriesKey)
        defaults.set(recordedDayCount, forKey: Self.recordedDayCountKey)
        hasSeenFinishedJar = false
        isRequestPending = false
    }
    #endif

    /// 到了时机就标记待弹。
    private func requestIfNeeded(at moment: ReviewPromptPolicy.Moment) {
        guard isEnabled, policy.shouldPrompt(at: moment) else { return }
        isRequestPending = true
    }

    /// 把今天算进记过账的天数；同一天只算一次。
    private func countRecordedDay(_ now: Date) {
        let today = TransactionDay.encode(now, calendar: TransactionDay.gregorianCalendar(basedOn: .current))
        guard defaults.integer(forKey: Self.lastRecordedDayKey) != today else { return }
        defaults.set(today, forKey: Self.lastRecordedDayKey)
        defaults.set(policy.recordedDayCount + 1, forKey: Self.recordedDayCountKey)
    }
}

/// 在语音记账的根导航上挂系统评分弹窗：有待弹的请求时，等入账动画和结果卡片（或轻提示）先出来，再挑不打断用户的时候弹。
///
/// 弹窗是系统的 `requestReview`（iOS 16 起可用，最低 iOS 18 不用做版本判断），外观、浅色深色都由系统处理；
/// 系统也可能这次不显示，App 无从得知，照样记为弹过。
struct ReviewPromptModifier: ViewModifier {
    /// 到时机后等多久再弹：让入账动画、结果卡片或轻提示先显示出来，礼包页关掉、离开罐子页时等动画停下。
    static let initialDelay: Duration = .milliseconds(1500)

    /// 时机不合适时，两次查看的间隔。
    static let retryInterval: Duration = .seconds(2)

    /// 最多查看几次；一直不合适（约半分钟）就放弃这次，下次再说。
    static let maxAttempts = 15

    /// 请求系统评分弹窗。
    @Environment(\.requestReview) private var requestReview

    /// App 是否在前台；回到前台时看看后台有没有用截图记过账。
    @Environment(\.scenePhase) private var scenePhase

    /// 应用锁；锁着时不弹。预览中没有注入时为 nil。
    @Environment(AppLockController.self) private var appLock: AppLockController?

    /// 整屏登录页和去登录的询问框；开着时不弹。
    @Environment(SignInPresentation.self) private var signInPresentation

    /// 全局评分状态。
    @State private var store = ReviewPromptStore.shared

    /// 根导航持有的语音状态，用来判断用户是不是正在说话、处理下一句或碰卡片。
    let voice: VoiceBookkeepingState

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase, initial: true) { _, phase in
                guard phase == .active else { return }
                store.evaluateBackgroundEntries()
            }
            .task(id: store.isRequestPending) {
                guard store.isRequestPending else { return }
                guard (try? await Task.sleep(for: Self.initialDelay)) != nil else { return }
                for attempt in 1...Self.maxAttempts {
                    if isGoodMoment {
                        requestReview()
                        store.markPrompted()
                        return
                    }
                    guard attempt < Self.maxAttempts,
                          (try? await Task.sleep(for: Self.retryInterval)) != nil
                    else { break }
                }
                // 被取消（页面消失）时不放弃，回来后接着等；等满次数才放弃这次
                if !Task.isCancelled {
                    store.cancelPending()
                }
            }
    }

    /// 现在弹会不会打断用户：没在按麦克风、收音、收尾识别或处理下一句，没碰卡片，没锁屏，
    /// 登录页或去登录的询问框没开着，界面上除了聊天页没有别的弹层。
    private var isGoodMoment: Bool {
        guard !voice.isProcessing, !voice.isTouchingCard,
              !voice.input.isPressing, !voice.input.isRecording, !voice.input.isFinishing,
              appLock?.isLocked != true,
              !signInPresentation.isPresented,
              signInPresentation.pendingPromptReason == nil
        else { return false }
        return Self.hasNoOtherPresentation(allowingChat: voice.isChatPresented)
    }

    /// 前台场景里各窗口是否没有别的弹层（sheet、全屏页、系统 alert、确认框）。
    ///
    /// SwiftUI 不提供「当前有没有弹层」的全局状态，这里直接看 UIKit 的 `presentedViewController` 链。
    /// 聊天页是根导航上的全屏页，在聊天页里记账成功时允许多这一层；聊天页上再开了弹层（例如点数购买）就不弹。
    ///
    /// - Parameter allowingChat: 聊天页是否正开着。
    private static func hasNoOtherPresentation(allowingChat: Bool) -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) else { return false }
        let allowedDepth = allowingChat ? 1 : 0
        return scene.windows.allSatisfy { window in
            var depth = 0
            var presented = window.rootViewController?.presentedViewController
            while let controller = presented {
                depth += 1
                presented = controller.presentedViewController
            }
            return depth <= allowedDepth
        }
    }
}
