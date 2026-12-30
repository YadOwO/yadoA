import SwiftUI
import UIKit

/// 升级后弹一次的截图记账介绍：老用户升级上来不会再走引导，看不到「敲两下，就记好了」那一页，这里补一次。
///
/// 谁会看到：
/// - 只在 iPhone 上：iPad 没有轻点背面，引导里也没有这一页；
/// - 这次启动时首次引导已经完成的老用户。新装的用户在引导里看过了：启动时引导还没完成，就直接记为看过；
/// - 没看过这个介绍，也没打开过截图记账设置页、没跑过截图记账的快捷指令（这两处都会记为看过）。
///
/// 只弹一次：弹出来就记为看过，点「去设置」「以后再说」或下滑关掉都不再弹。
/// 什么时候弹见 `ScreenshotIntroModifier`：等首页稳下来、界面上没有别的弹层；从小组件、截图记账打开 App 的那次，
/// 或者这次已经弹了「发现新版本」，就留到下次启动。
@MainActor
@Observable
final class ScreenshotIntroNotice {
    /// 应用内唯一的一份。
    static let shared = ScreenshotIntroNotice()

    /// 看过介绍（或已经自己找到截图记账）的本机标记；不同步，换设备或重装后按新用户算，在引导里看。
    static let seenKey = "screenshotIntro.seen"

    /// 是否正在显示介绍。
    var isPresented = false

    /// 本次启动该弹、还没弹出；由 `prepare(isOnboardingCompleted:)` 决定。
    private(set) var isPending = false

    /// 本次启动是否已经判断过。
    private var hasPrepared = false

    /// 保存「看过」标记。
    private let defaults: UserDefaults

    /// 是不是 iPhone。
    private let isPhone: Bool

    /// - Parameters:
    ///   - defaults: 保存标记的本机存储，测试时注入隔离实例。
    ///   - isPhone: 是不是 iPhone，测试时可指定；默认看当前设备。
    init(defaults: UserDefaults = .standard, isPhone: Bool? = nil) {
        self.defaults = defaults
        self.isPhone = isPhone ?? (UIDevice.current.userInterfaceIdiom == .phone)
    }

    /// 看过介绍，或者已经自己找到了截图记账（打开过设置页、跑过快捷指令）：之后不再弹。
    ///
    /// - Parameter defaults: 保存标记的本机存储。
    static func markSeen(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: seenKey)
    }

    /// 是否已经看过。
    var hasSeen: Bool {
        defaults.bool(forKey: Self.seenKey)
    }

    /// 启动时判断一次这次要不要弹；同一次启动只判断一次。
    ///
    /// - Parameter isOnboardingCompleted: 这次启动时首次引导是否已经完成。没完成说明是新用户，会在引导里看到这一页，直接记为看过。
    func prepare(isOnboardingCompleted: Bool) {
        guard !hasPrepared else { return }
        hasPrepared = true
        guard isPhone, !hasSeen else { return }
        guard isOnboardingCompleted else {
            Self.markSeen(in: defaults)
            return
        }
        isPending = true
    }

    /// 弹出：先记为看过，App 中途被关掉也不会再弹。已经看过（比如等的时候用户自己打开了设置页）就不弹了。
    func present() {
        guard isPending else { return }
        isPending = false
        guard !hasSeen else { return }
        Self.markSeen(in: defaults)
        isPresented = true
    }

    /// 这次不弹了（从小组件、截图记账打开的，或刚弹过「发现新版本」），下次启动再判断。
    func postponeToNextLaunch() {
        isPending = false
    }

    /// 「开发」页预览：直接弹出，不改「看过」标记。
    func presentPreview() {
        isPresented = true
    }
}

/// 在应用根视图上挂截图记账介绍，并在合适的时机弹出。
///
/// `canShow` 为 true（首次引导、隐私政策同意卡、登录页都不在屏幕上）后先等几秒，让启动动画走完、「发现新版本」先查完；
/// 要是那时它还在联网查 App Store（网络慢），就每隔几秒看一次，等查询有结论再决定；
/// 之后界面上有别的弹层就每隔几秒看一次，等它们都关掉再弹。UI 自动化里不弹。
struct ScreenshotIntroModifier: ViewModifier {
    /// 弹出前至少等多久：比「发现新版本」的 2 秒长一点，它查到新版本时让它先弹，这次就不弹介绍了；
    /// 到点它还在查（`AppUpdateNotice.isChecking`）时，再接着等到查完。
    private static let initialDelay: Duration = .seconds(4)

    /// 全局状态。
    @State private var notice = ScreenshotIntroNotice.shared

    /// 现在能不能弹：首次引导、隐私政策同意卡和登录页都不在屏幕上。
    let canShow: Bool

    func body(content: Content) -> some View {
        content
            .task(id: canShow) {
                guard !LaunchPopupTiming.isUITesting else { return }
                // 第一次进来就是这次启动的开头：这时引导还没完成就是新用户（同一次启动只判断一次）
                notice.prepare(isOnboardingCompleted: OnboardingStore.isCompleted())
                guard canShow, notice.isPending else { return }
                try? await Task.sleep(for: Self.initialDelay)
                // 中途 canShow 变化会取消这里，变回 true 时重新进来接着等
                while notice.isPending, !Task.isCancelled {
                    let update = AppUpdateNotice.shared
                    // 公告先弹；弹过公告，这次就不弹介绍了
                    if AnnouncementStore.shared.hasPresentedThisVisit {
                        notice.postponeToNextLaunch()
                        break
                    }
                    if update.isSuppressedThisVisit || update.hasPresentedThisLaunch || update.pendingRelease != nil {
                        notice.postponeToNextLaunch()
                        break
                    }
                    // 「发现新版本」还在查 App Store（网络慢时可能超过固定等待）：等它有结论再决定，免得连弹两层
                    if update.isChecking || AnnouncementStore.shared.isDeciding {
                        try? await Task.sleep(for: LaunchPopupTiming.retryInterval)
                        continue
                    }
                    if LaunchPopupTiming.isScreenFree {
                        notice.present()
                        break
                    }
                    try? await Task.sleep(for: LaunchPopupTiming.retryInterval)
                }
            }
            .sheet(isPresented: $notice.isPresented) {
                ScreenshotIntroSheet()
            }
    }
}

/// 截图记账介绍的弹层：引导里「敲两下，就记好了」那一页的标题和演示，加一句说明，顶上一行「新功能」，底部「去设置」「以后再说」。
///
/// 「去设置」在弹层里推到截图记账设置页（和「我的 › 记账设置 › 截图记账」同一页）；非会员能先免费试 10 次，
/// 这里不另做推销，只在标题下贴「会员」「免费试 10 次」和 Beta 说清楚。
struct ScreenshotIntroSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    /// 墨水写字、两下轻敲和通知落下的触感，和引导同一套。
    @State private var haptics = OnboardingHaptics()

    /// 标题写完后出现说明和演示。
    @State private var isDetailVisible = false

    /// 是否推到截图记账设置页。
    @State private var isShowingSetup = false

    var body: some View {
        NavigationStack {
            page
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(isPresented: $isShowingSetup) {
                    ScreenshotShortcutSetupView()
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button(text("common.close"), systemImage: "xmark") {
                                    dismiss()
                                }
                                .accessibilityIdentifier("screenshot-intro-close")
                            }
                        }
                }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(.paperBackground))
        .onAppear { haptics.start() }
        .onDisappear { haptics.stop() }
    }

    /// 「新功能」、标题、会员和 Beta、一句说明、演示；怎么用看演示，怎么设置进设置页再说。按钮一开始就在，随时能关。
    private var page: some View {
        OnboardingPage {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(.ledgerRed))
                    .frame(width: 6, height: 6)
                Text(text("screenshot.intro.eyebrow"))
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.top, 14)
            .accessibilityElement(children: .combine)

            OnboardingInkText(
                text: text("onboarding.screenshot.title"),
                haptics: haptics,
                onWritten: { isDetailVisible = true }
            )
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)

            HStack(spacing: 6) {
                MembershipBadge()
                ScreenshotBetaBadge(title: AccountLocalization.formatted(
                    "shortcut.screenshot.trial.badge",
                    value: ScreenshotFreeTrial.limit.formatted(.number.locale(locale)),
                    locale: locale
                ))
                ScreenshotBetaBadge(title: text("shortcut.screenshot.beta"))
            }
            .padding(.top, 10)
            .onboardingReveal(isDetailVisible)

            Text(text("screenshot.intro.message"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .onboardingReveal(isDetailVisible, delay: 0.05)

            ScreenshotBookkeepingDemo(haptics: haptics, isActive: isDetailVisible)
                .padding(.top, 14)
                .onboardingReveal(isDetailVisible, delay: 0.15)
        } actions: {
            Button(text("screenshot.intro.setup")) {
                isShowingSetup = true
            }
            .buttonStyle(OnboardingPrimaryButtonStyle())
            .accessibilityIdentifier("screenshot-intro-setup")

            // 和引导里登录邀请的「以后再说」同一种写法
            Button(text("screenshot.intro.later")) {
                dismiss()
            }
            .font(.body.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(minHeight: 44)
            .accessibilityIdentifier("screenshot-intro-later")
        }
        .background(Color(.paperBackground).ignoresSafeArea())
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
