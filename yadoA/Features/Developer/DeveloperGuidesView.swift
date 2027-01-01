#if DEBUG
import SwiftUI

/// 「开发 › 引导和弹窗」：平时只出现一次的引导重新走一遍，启动后自己弹的说明直接预览。
struct DeveloperGuidesView: View {
    @Environment(\.locale) private var locale
    @Environment(AuthStore.self) private var authStore

    /// 首页小纸条上固定写哪一种登错账号的提醒；没指定时按真实状态。
    @AppStorage(AccountMismatchDebug.storageKey) private var accountMismatch: String?

    /// 正在重看的首次引导，每次打开时新建、从开场重新走；不写入数据，也不触发登录和同步。
    @State private var onboardingReplay: OnboardingStore?

    var body: some View {
        Form {
            Section(text("developer.section.guides")) {
                Button(text("settings.onboarding.replay")) {
                    onboardingReplay = OnboardingStore(mode: .replay)
                }
                .accessibilityIdentifier("developer-onboarding-replay")

                // 首页顶部月份上弹一次的日历引导；这个月记满 3 天才弹
                Button(text("developer.app.resetCalendarGuide")) {
                    UserDefaults.standard.removeObject(forKey: HomeCalendarGuideCard.seenKey)
                    AppToastCenter.shared.show(.success(text("developer.budget.done")))
                }
                .accessibilityIdentifier("developer-reset-calendar-guide")

                // 首页小纸条点过「×」、看过的重新写出来
                Button(text("developer.app.resetHints")) {
                    HomeHintDismissals.shared.resetForTesting()
                    AppToastCenter.shared.show(.success(text("developer.budget.done")))
                }
                .accessibilityIdentifier("developer-reset-hints")

                // 真的登错账号不好造，选一种看纸条和说明；点过「×」要先用上面那一行放出来
                Picker(text("developer.app.accountMismatch"), selection: $accountMismatch) {
                    Text(text("developer.app.accountMismatch.off")).tag(String?.none)
                    ForEach(AccountMismatch.allCases) { mismatch in
                        Text(text(mismatch.titleKey)).tag(String?.some(mismatch.rawValue))
                    }
                }
                .accessibilityIdentifier("developer-account-mismatch")

                Button(text("developer.budget.resetTips")) {
                    HomeBudgetFrameStore.resetTipsForTesting()
                    AppToastCenter.shared.show(.success(text("developer.budget.done")))
                }
                .accessibilityIdentifier("developer-budget-reset-tips")

                Button(text("developer.budget.moveBean")) {
                    HomeBudgetFrameStore.moveBeanBackForTesting()
                    AppToastCenter.shared.show(.success(text("developer.budget.done")))
                }
                .accessibilityIdentifier("developer-budget-move-bean")

                // 「我的」页四个图标当作上个月看过，最近一周自动记的账当作没看过；回到「我的」、点进两页各重放一遍
                Button(text("developer.profile.replayIcons")) {
                    ProfileToolsLook.resetForTesting()
                    RecurringEntryNews.resetForTesting()
                    AppToastCenter.shared.show(.success(text("developer.budget.done")))
                }
                .accessibilityIdentifier("developer-profile-replay-icons")

                // 当作账户页上次画的还是点；回到账户页，最近 7 个记账日重新连成线（记账没满 7 天时没有）
                Button(text("developer.account.replayTrend")) {
                    UserDefaults.standard.set(true, forKey: BalanceTrendDots.awaitsConnectionKey)
                    AppToastCenter.shared.show(.success(text("developer.budget.done")))
                }
                .accessibilityIdentifier("developer-account-replay-trend")
            }

            Section(text("developer.section.popups")) {
                // dev 包的 Bundle ID 没上架，查不到新版本；用示例版本看弹层和「我的」页底部那一行的样子
                Button(text("developer.app.previewUpdateNotice")) {
                    AppUpdateNotice.shared.presentPreview()
                }
                .accessibilityIdentifier("developer-preview-update-notice")

                // 升级后弹一次的截图记账介绍；预览不改「看过」标记
                Button(text("developer.app.previewScreenshotIntro")) {
                    ScreenshotIntroNotice.shared.presentPreview()
                }
                .accessibilityIdentifier("developer-preview-screenshot-intro")

                // 管理后台发的公告；示例写死在 App 里，不联网、不上报、不真的发礼物
                Button(text("developer.app.previewAnnouncement.feature")) {
                    AnnouncementStore.shared.presentPreview(.previewFeature)
                }
                .accessibilityIdentifier("developer-preview-announcement-feature")

                Button(text("developer.app.previewAnnouncement.gift")) {
                    AnnouncementStore.shared.presentPreview(.previewGift)
                }
                .accessibilityIdentifier("developer-preview-announcement-gift")
            }
        }
        .developerPage("developer.page.guides")
        // 用 item 呈现：同一次点击里先建状态再置 isPresented 时，封面内容会读到旧的空值而白屏
        .fullScreenCover(item: $onboardingReplay) { replay in
            OnboardingView(store: replay) {
                // 纸已经撕走或淡出，底下就是开发页，直接收起封面，不再播一遍下滑
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    onboardingReplay = nil
                }
            }
            .environment(authStore)
            // 封面透明，撕下最后一页时露出底下的开发页
            .presentationBackground(.clear)
        }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
#endif
