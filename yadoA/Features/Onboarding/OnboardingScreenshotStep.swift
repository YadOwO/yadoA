import SwiftUI

/// 演示：截图记账。付完款敲两下手机背面，几秒后通知告诉你记了哪一笔，不用打开 App。
///
/// 演示本身是 `ScreenshotBookkeepingDemo`（升级后弹一次的截图记账介绍也用它）：标题写完后放一遍，点手机再看一遍。
///
/// 只演示，不在引导里设置：设置要跳去快捷指令和系统设置，新用户容易走丢；页尾一句告诉他之后去哪里打开。
/// 截图记账是会员功能，标题下贴「会员」和 Beta。iPad 没有轻点背面，不出现这一页，见 `OnboardingStore.sequence(isSignedIn:)`。
struct OnboardingScreenshotStep: View {
    @Environment(\.locale) private var locale

    /// 触感。
    let haptics: OnboardingHaptics

    /// 进入下一行。
    let onContinue: () -> Void

    /// 标题写完后出现演示和按钮。
    @State private var isDetailVisible = false

    var body: some View {
        OnboardingPage {
            OnboardingInkText(
                text: text("onboarding.screenshot.title"),
                haptics: haptics,
                onWritten: { isDetailVisible = true }
            )
            .accessibilityAddTraits(.isHeader)

            HStack(spacing: 6) {
                MembershipBadge()
                ScreenshotBetaBadge(title: text("shortcut.screenshot.beta"))
            }
            .padding(.top, 10)
            .onboardingReveal(isDetailVisible)

            Text(text("onboarding.screenshot.message"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .onboardingReveal(isDetailVisible, delay: 0.05)

            ScreenshotBookkeepingDemo(haptics: haptics, isActive: isDetailVisible)
                .padding(.top, 14)
                .onboardingReveal(isDetailVisible, delay: 0.15)

            Text(text("onboarding.screenshot.footnote"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 16)
                .onboardingReveal(isDetailVisible, delay: 0.3)
        } actions: {
            Button(text("onboarding.continue"), action: onContinue)
                .buttonStyle(OnboardingPrimaryButtonStyle())
                .onboardingReveal(isDetailVisible, delay: 0.3)
                .disabled(!isDetailVisible)
        }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
