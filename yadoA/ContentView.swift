//
//  ContentView.swift
//  yadoA
//
//  Created by webull_yado on 2026/8/12.
//

import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var screenshotRouter = ScreenshotBookkeepingRouter.shared
    /// 整屏登录页的展示状态，任何页面需要登录时都通过它打开。
    @State private var signInPresentation = SignInPresentation()
    /// 首次引导；已完成或跳过过时为 nil。引导盖在首页上，撕下最后一页时露出底下的首页。
    ///
    /// 引导写入时首页不能整棵重建，否则盖在上面的引导会跟着重建、从头再放一遍；启动页面的落点和 Tab 顺序由首页自己跟上。
    @State private var onboarding: OnboardingStore? = OnboardingStore.isCompleted() ? nil : OnboardingStore()
    /// 截图记账因为不是会员打开了 App 时，在根视图上打开会员页。
    @State private var isPresentingMembership = false
    /// 登录状态；预览中没有注入时为 nil，按没登录处理。
    @Environment(AuthStore.self) private var authStore: AuthStore?
    /// 隐私政策同意状态；预览中没有注入时为 nil，按允许联网处理。
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?

    var body: some View {
        AppTabView()
            // 引导或同意卡盖着时，底下的首页不响应 VoiceOver
            .accessibilityHidden(onboarding != nil || privacyAgreement?.isCardPresented == true)
            // 引导结束时在语音入口旁边浮出一句提示；离线模式没有语音入口，不提示
            .overlay {
                if privacyAgreement?.allowsNetwork ?? true {
                    VoiceEntryHint()
                }
            }
            // 做完隐私政策的选择之前不显示引导，免得开场动画在同意卡底下先播
            .overlay {
                if let onboarding, privacyAgreement?.needsDecision != true {
                    OnboardingView(store: onboarding) {
                        self.onboarding = nil
                    }
                    .transition(.identity)
                }
            }
            // 同意卡盖在最上层；老用户引导已完成，也会先看到它
            .overlay {
                if let privacyAgreement, privacyAgreement.isCardPresented {
                    PrivacyAgreementView(store: privacyAgreement)
                        .transition(.opacity)
                }
            }
            // 离线模式（没同意隐私政策）时引导跳过账号和登录邀请；引导被重新赋值时也同步一次
            .onChange(
                of: OnboardingOfflineSync(
                    hasOnboarding: onboarding != nil,
                    isOffline: privacyAgreement?.isOfflineMode ?? false
                ),
                initial: true
            ) { _, state in
                onboarding?.setOffline(state.isOffline)
            }
            .background {
                ScreenshotBookkeepingPresenter(
                    request: screenshotRouter.request,
                    container: modelContext.container,
                    onFinish: { screenshotRouter.request = nil }
                )
                .frame(width: 0, height: 0)
            }
            // 截图记账因为没登录打开了 App 时，直接打开登录页；冷启动时根视图出现后再打开
            .onChange(of: screenshotRouter.isSignInRequested, initial: true) { _, isRequested in
                guard isRequested else { return }
                screenshotRouter.isSignInRequested = false
                signInPresentation.present(reason: .screenshotBookkeeping)
            }
            // 截图记账因为不是会员打开了 App 时，直接打开会员页；开通后再截一次就会自动记
            .onChange(of: screenshotRouter.isMembershipRequested, initial: true) { _, isRequested in
                guard isRequested else { return }
                screenshotRouter.isMembershipRequested = false
                isPresentingMembership = true
            }
            .membershipSheet(isPresented: $isPresentingMembership)
            // 放在 syncEngineHost 里面，才能读到它注入的同步引擎
            .bookkeepingLifecycleHost()
            .signInPageHost()
            .syncEngineHost()
            .environment(signInPresentation)
            // 联网接口返回 426 时弹出升级提示
            .modifier(AppUpdatePromptModifier())
            // 管理后台发的公告：比下面两个先决定，弹过公告这次就不弹它们
            .modifier(AnnouncementModifier(
                canCheck: canCheckForUpdate,
                openPage: openAnnouncementPage,
                signIn: { signInPresentation.present() }
            ))
            // App Store 有新版本时弹出说明（每次回到前台都看一次，弹过后 3 天内不再弹，可跳过这个版本）；等允许联网、引导、同意卡和登录页都结束后再查
            .modifier(AppUpdateNoticeModifier(canCheck: canCheckForUpdate))
            // 升级上来的老用户弹一次截图记账介绍（只在 iPhone 上）；同样等引导、同意卡和登录页都结束，不需要联网
            .modifier(ScreenshotIntroModifier(canShow: canShowScreenshotIntro))
            // 账本或设置变化时更新小组件摘要；放在账本币种里面才读得到币种
            .widgetSnapshotPublishing()
            // 最外层注入账本币种，引导浮层、截图记账、所有 Tab 和它们的弹层都读得到
            .modifier(LedgerCurrencyModifier())
    }

    /// 打开公告里「去看看」的页面：会员页从根视图弹出，签到要先登录，其余交给根导航。
    ///
    /// - Parameter page: 要打开的页面。
    private func openAnnouncementPage(_ page: AnnouncementPage) {
        switch page {
        case .membership:
            isPresentingMembership = true
        case .checkIn where authStore?.isAuthenticated != true:
            signInPresentation.requestSignIn(reason: .checkIn)
        default:
            AppLinkRouter.shared.pending = .announcementPage(page)
        }
    }

    /// 能不能弹截图记账介绍：首次引导、隐私政策同意卡和登录页都不在屏幕上，隐私政策也已经选过。
    private var canShowScreenshotIntro: Bool {
        onboarding == nil
            && privacyAgreement?.isCardPresented != true
            && privacyAgreement?.needsDecision != true
            && !signInPresentation.isPresented
    }

    /// 能不能查 App Store 新版本：允许联网，而且首次引导、隐私政策同意卡和登录页都不在屏幕上，免得弹层盖在它们上面。
    private var canCheckForUpdate: Bool {
        onboarding == nil
            && privacyAgreement?.isCardPresented != true
            && privacyAgreement?.allowsNetwork ?? true
            && !signInPresentation.isPresented
    }
}

/// 引导的离线状态同步条件：引导出现（或被重新赋值）、或离线状态变化时重新同步一次。
private struct OnboardingOfflineSync: Equatable {
    /// 当前是否有引导。
    let hasOnboarding: Bool

    /// 是否处于离线模式（没同意隐私政策）。
    let isOffline: Bool
}
