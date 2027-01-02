import SwiftUI

/// 在应用根视图上挂公告弹层，每次打开 App（冷启动、从后台回到前台）和登录后看一次要不要弹。
///
/// 比「发现新版本」和截图记账介绍先决定：它们等 `AnnouncementStore.isDeciding` 变 false；弹过公告，它们这次就不弹。
/// UI 自动化里不弹，免得挡住用例。
struct AnnouncementModifier: ViewModifier {
    /// 启动动画和引导收尾的过渡要多久；等它们走完再弹。
    private static let settleDelay: Duration = .seconds(2)

    /// 等用户记完账、关掉别的弹层时，两次查看的间隔；有人记完就走，不能隔太久。
    private static let pollInterval: Duration = .seconds(1)

    /// 等到空下来以后再停多久才弹：让用户先看清刚记上的那一笔。
    private static let resultDelay: Duration = .milliseconds(1500)

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    /// 登录状态；预览中没有注入时为 nil，按没登录处理。
    @Environment(AuthStore.self) private var authStore: AuthStore?
    /// 领到点数后刷新余额。
    @Environment(AIPointsStore.self) private var points: AIPointsStore?
    /// 领到会员后刷新会员状态。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    @State private var store = AnnouncementStore.shared

    /// App 是否在前台；下拉通知中心这类短暂的 inactive 不算离开。
    @State private var isInForeground = false

    /// 弹层收起来以后要做的事：打开的页面、登录页都在弹层底下，要等它收起来。
    @State private var afterDismiss: AfterDismiss?

    /// 现在能不能弹：允许联网，而且首次引导、同意卡和登录页都不在屏幕上。
    let canCheck: Bool

    /// 打开 App 里的一页。
    let openPage: (AnnouncementPage) -> Void

    /// 打开登录页。
    let signIn: () -> Void

    /// 弹层收起来以后要做的事。
    private enum AfterDismiss {
        case open(Announcement.Action)
        case signIn
        case gift(AnnouncementGiftResult)
    }

    /// 重新看一次的触发条件：任何一项变化都取消上一次、重新来。
    private struct CheckTrigger: Equatable {
        let canCheck: Bool
        let isInForeground: Bool
        let userID: String?
    }

    /// 当前登录账号；没登录时为 nil。
    private var userID: String? {
        authStore?.isAuthenticated == true ? authStore?.userID : nil
    }

    func body(content: Content) -> some View {
        let trigger = CheckTrigger(canCheck: canCheck, isInForeground: isInForeground, userID: userID)
        content
            .onChange(of: scenePhase, initial: true) { _, phase in
                switch phase {
                case .active:
                    isInForeground = true
                case .background:
                    isInForeground = false
                    store.endVisit()
                default:
                    break
                }
            }
            .task(id: trigger) {
                await run(trigger)
            }
            .sheet(item: $store.presented, onDismiss: finishDismiss) { presentation in
                sheet(presentation)
            }
    }

    /// 弹层。
    private func sheet(_ presentation: AnnouncementStore.Presentation) -> some View {
        AnnouncementSheet(
            presentation: presentation,
            isSignedIn: userID != nil || presentation.isPreview,
            isMember: membership?.isMember == true,
            onOpen: { action in
                close(presentation, event: .primary, then: .open(action))
            },
            onSignIn: {
                store.allowPresentingAfterSignIn()
                close(presentation, event: .primary, then: .signIn)
            },
            onClaim: {
                // 没领成也算点过，先报
                reportedID = presentation.id
                store.report(.primary, for: presentation)
                let result = try await store.claim(presentation)
                close(presentation, event: nil, then: .gift(result))
            },
            onClose: {
                close(presentation, event: .acknowledge, then: nil)
            }
        )
        .onAppear { store.markShown(presentation) }
        .onDisappear { finish(presentation) }
    }

    /// 已经报过「点了什么」的那条；没报过就收起来的是下滑关掉的。
    @State private var reportedID: UUID?

    /// 上报点了什么（已经报过的传 nil），关掉弹层，收起来以后接着做 `next`。
    private func close(_ presentation: AnnouncementStore.Presentation, event: AnnouncementEvent?, then next: AfterDismiss?) {
        reportedID = presentation.id
        if let event {
            store.report(event, for: presentation)
        }
        afterDismiss = next
        store.presented = nil
    }

    /// 弹层收完了：没点按钮、直接划掉的和点「知道了」分开报；刚弹出就划掉的收进首页小纸条。
    private func finish(_ presentation: AnnouncementStore.Presentation) {
        let isSwiped = reportedID != presentation.id
        reportedID = nil
        if isSwiped {
            store.report(.swipe, for: presentation)
        }
        store.markClosed(presentation, isSwiped: isSwiped)
    }

    /// 看一次有没有该弹的；有就等界面空下来再弹。
    private func run(_ trigger: CheckTrigger) async {
        guard !LaunchPopupTiming.isUITesting else { return }
        // 第一次进来就是这次启动的开头：这时引导还没完成就是新装的
        store.rememberFirstVersion(isOnboardingCompleted: OnboardingStore.isCompleted())
        guard trigger.canCheck, trigger.isInForeground else { return }
        let authStore = authStore
        let api = AnnouncementAPI(accessToken: {
            guard let authStore else { throw ServiceAuthError.notSignedIn }
            return try await authStore.accessTokenForHubService()
        })
        // 本机记录按「服务器地区:用户 ID」区分：两套服务器的老账号用户 ID 相同
        let accountKey: String? = trigger.userID.map { ServerRegion.current.accountKey(for: $0) }
        await store.check(
            audience: AnnouncementAudience(userID: accountKey, api: api),
            language: BillImportFlowContext.languageTag(for: locale),
            isDark: colorScheme == .dark,
            isSuppressed: { Self.isSuppressed },
            after: Self.settleDelay
        )
        var hasWaited = false
        while store.pending != nil, !Task.isCancelled {
            if Self.isSuppressed {
                store.dropPending()
            } else if isBusy {
                hasWaited = true
                try? await Task.sleep(for: Self.pollInterval)
            } else if hasWaited {
                // 停一下再看一眼，这时又开始说下一句的接着等
                hasWaited = false
                try? await Task.sleep(for: Self.resultDelay)
            } else {
                store.presentPending()
            }
        }
    }

    /// 现在弹会不会打断用户：专门来记一笔的还没记上、正在说话或等结果，或开着别的弹层。
    private var isBusy: Bool {
        AppUpdateNotice.shared.entryVisit == .recording || store.isVoiceInUse() || !LaunchPopupTiming.isScreenFree
    }

    /// 这次打开不弹：从小组件、截图记账、外部链接来看东西的，或正弹着「需要更新」。专门来记一笔的不算，等记上以后再弹。
    private static var isSuppressed: Bool {
        let update = AppUpdateNotice.shared
        return AppUpdatePrompt.shared.isPresented || (update.isSuppressedThisVisit && update.entryVisit == .other)
    }

    /// 弹层收起来了：打开页面、登录，或弹一条「到账了」。
    private func finishDismiss() {
        guard let next = afterDismiss else { return }
        afterDismiss = nil
        switch next {
        case let .open(.page(page)):
            openPage(page)
        case let .open(.web(url)):
            openURL(url)
        case .signIn:
            signIn()
        case let .gift(result):
            AppToastCenter.shared.show(.success(Self.message(for: result, locale: locale)))
            Task {
                await points?.refresh()
                await membership?.refresh()
            }
        }
    }

    /// 领到以后的轻提示。
    ///
    /// - Parameters:
    ///   - result: 领到了什么。
    ///   - locale: 界面语言。
    static func message(for result: AnnouncementGiftResult, locale: Locale) -> String {
        var parts: [String] = []
        if result.points > 0 {
            let format = AccountLocalization.string("announcement.gift.done.points", locale: locale)
            parts.append(String(format: format, locale: locale, result.points))
        }
        if result.membershipDays > 0 {
            if let expiresAt = result.membershipExpiresAt {
                let format = AccountLocalization.string("announcement.gift.done.membership", locale: locale)
                let date = expiresAt.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
                parts.append(String(format: format, locale: locale, date))
            } else {
                // 正在订阅，天数先存着
                let format = AccountLocalization.string("announcement.gift.done.membershipSaved", locale: locale)
                parts.append(String(format: format, locale: locale, result.membershipDays))
            }
        }
        return parts.joined(separator: "\n")
    }
}
