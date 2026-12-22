import Foundation
import Observation
import StoreKit
import SwiftUI
import UIKit

/// 系统评分弹窗的判定规则：只看本机记下的状态，不碰界面，方便测试。
///
/// - 只在成功记上流水后才考虑弹（语音和 AI 对话、手动记账、截图记账都算）：累计笔数达到 `entryThreshold` 才弹第一次；
/// - 弹过之后，同一个营销版本不再弹，而且距上次弹出至少隔 `minimumInterval`；
/// - 系统自己还会限流（一年最多 3 次，用户在系统设置里关掉就不弹），这里只是让 App 不去频繁请求。
nonisolated struct ReviewPromptPolicy: Equatable, Sendable {
    /// 第一次弹之前，累计成功记上的笔数要达到多少。
    static let entryThreshold = 5

    /// 两次弹出之间至少隔多久：120 天。
    static let minimumInterval: TimeInterval = 120 * 24 * 60 * 60

    /// 累计成功记上的笔数（语音、AI 对话、手动和截图记账合计，只算新记的收支）。
    var successfulEntryCount = 0

    /// 上次请求系统弹窗的时间；还没弹过时为 nil。
    var lastPromptedAt: Date?

    /// 上次请求系统弹窗时的营销版本号；还没弹过时为 nil。
    var lastPromptedVersion: String?

    /// 现在是否可以请求系统评分弹窗。
    ///
    /// - Parameters:
    ///   - currentVersion: 本机营销版本号；为空时不弹（读不到版本号就没法判断「同一版本只弹一次」）。
    ///   - now: 当前时间。
    /// - Returns: 笔数达到门槛、这个版本没弹过、距上次弹出已满 `minimumInterval` 时为 true。
    func shouldPrompt(currentVersion: String, now: Date) -> Bool {
        guard !currentVersion.isEmpty, successfulEntryCount >= Self.entryThreshold else { return false }
        guard lastPromptedVersion != currentVersion else { return false }
        if let lastPromptedAt, now.timeIntervalSince(lastPromptedAt) < Self.minimumInterval {
            return false
        }
        return true
    }
}

/// 系统评分弹窗的全局状态：记下成功记账的笔数，到时机时标记「待弹」，由语音记账的根导航挑合适的时候真正弹出。
///
/// - 由成功记上的流水触发：AI 记账顺利结束的一轮（`VoiceSession.onTurnFinished`）、手动记账保存成功（`DiningExpenseEntryView`）
///   和后台截图记账（`ScreenshotBookkeepingIntent`）；导入账单、周期记账自动入账、出错、充值购买、注销等场景都不会触发。
/// - 后台截图记账时用户在别的 App 里，只计数并留个记号，等打开 App 再判断（`evaluateBackgroundEntries`）。
/// - 状态存在 UserDefaults 里，换账号、清数据都不清，跟着这台设备上的 App 走。
/// - 真正弹出后才记下弹出时间和版本（`markPrompted`）；等不到合适的时机、放弃这次时不记，下次记账成功再判断。
/// - UI 自动化（`--ui-testing-in-memory`）下不计数也不弹，免得系统弹窗挡住用例。
@MainActor
@Observable
final class ReviewPromptStore {
    /// 应用内唯一的评分状态。
    static let shared = ReviewPromptStore()

    /// 累计成功笔数的存储键。
    nonisolated static let entryCountKey = "reviewPrompt.successfulEntryCount"

    /// 上次弹出时间的存储键。
    nonisolated static let lastPromptedAtKey = "reviewPrompt.lastPromptedAt"

    /// 上次弹出时营销版本号的存储键。
    nonisolated static let lastPromptedVersionKey = "reviewPrompt.lastPromptedVersion"

    /// 「后台记过账、还没在打开 App 时判断过」的存储键。
    nonisolated static let hasBackgroundEntriesKey = "reviewPrompt.hasBackgroundEntries"

    /// 是否有一次待弹的评分请求；根导航看到后稍等片刻、确认没有打断用户再弹。
    private(set) var isRequestPending = false

    /// 保存计数和弹出记录。
    private let defaults: UserDefaults

    /// 本机营销版本号。
    private let currentVersion: String

    /// 是否计数、弹出；UI 自动化下为 false。
    private let isEnabled: Bool

    /// 创建评分状态。
    ///
    /// - Parameters:
    ///   - defaults: 保存状态的存储，测试传入隔离实例。
    ///   - currentVersion: 本机营销版本号。
    ///   - isEnabled: 是否计数、弹出；nil 时按启动参数判断，UI 自动化下不启用。
    init(
        defaults: UserDefaults = .standard,
        currentVersion: String = AppVersion.marketingVersion,
        isEnabled: Bool? = nil
    ) {
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.isEnabled = isEnabled ?? !ProcessInfo.processInfo.arguments.contains("--ui-testing-in-memory")
    }

    /// 当前存下的判定状态。
    var policy: ReviewPromptPolicy {
        ReviewPromptPolicy(
            successfulEntryCount: defaults.integer(forKey: Self.entryCountKey),
            lastPromptedAt: defaults.object(forKey: Self.lastPromptedAtKey) as? Date,
            lastPromptedVersion: defaults.string(forKey: Self.lastPromptedVersionKey)
        )
    }

    /// 在 App 里记账成功后调用（AI 记账顺利结束一轮、手动记账保存成功）：累加新记的笔数，到时机时标记待弹。
    ///
    /// - Parameters:
    ///   - count: 这次成功新记的收支笔数；为 0（只查询、只改账户、出错等）时什么也不做。
    ///   - now: 当前时间，测试可以指定。
    func recordSuccessfulEntries(_ count: Int, now: Date = .now) {
        guard isEnabled, count > 0 else { return }
        defaults.set(policy.successfulEntryCount + count, forKey: Self.entryCountKey)
        if policy.shouldPrompt(currentVersion: currentVersion, now: now) {
            isRequestPending = true
        }
    }

    /// 后台截图记账成功后调用：只累加一笔并留个记号，不标记待弹——这时用户在付款的 App 里，弹了也看不到。
    func recordBackgroundEntry() {
        guard isEnabled else { return }
        defaults.set(policy.successfulEntryCount + 1, forKey: Self.entryCountKey)
        defaults.set(true, forKey: Self.hasBackgroundEntriesKey)
    }

    /// 打开 App 或回到前台时调用：上次判断之后在后台记过账，且到了时机，就标记待弹。
    ///
    /// 没在后台记过账时什么也不做，单纯打开 App 不会弹。
    ///
    /// - Parameter now: 当前时间，测试可以指定。
    func evaluateBackgroundEntries(now: Date = .now) {
        guard isEnabled, defaults.bool(forKey: Self.hasBackgroundEntriesKey) else { return }
        defaults.removeObject(forKey: Self.hasBackgroundEntriesKey)
        if policy.shouldPrompt(currentVersion: currentVersion, now: now) {
            isRequestPending = true
        }
    }

    /// 系统评分弹窗已经请求过：记下时间和版本，清掉待弹。
    ///
    /// - Parameter now: 当前时间，测试可以指定。
    func markPrompted(now: Date = .now) {
        defaults.set(now, forKey: Self.lastPromptedAtKey)
        defaults.set(currentVersion, forKey: Self.lastPromptedVersionKey)
        isRequestPending = false
    }

    /// 一直等不到合适的时机，或用户又开始手动记下一笔，放弃这次：只清掉待弹，不记弹出，下次记账成功再判断。
    func cancelPending() {
        isRequestPending = false
    }
}

/// 在语音记账的根导航上挂系统评分弹窗：有待弹的请求时，等入账动画和结果卡片（或轻提示）先出来，再挑不打断用户的时候弹。
///
/// 弹窗是系统的 `requestReview`（iOS 16 起可用，最低 iOS 18 不用做版本判断），外观、浅色深色都由系统处理；
/// 系统也可能这次不显示，App 无从得知，照样记为弹过。
struct ReviewPromptModifier: ViewModifier {
    /// 记账成功后等多久再弹：让入账动画、结果卡片或轻提示先显示出来。
    static let initialDelay: Duration = .milliseconds(1500)

    /// 时机不合适时，两次查看的间隔。
    static let retryInterval: Duration = .seconds(2)

    /// 最多查看几次；一直不合适（约半分钟）就放弃这次，下次记账成功再说。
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
