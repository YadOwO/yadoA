import Foundation
import Testing
@testable import yadoA

/// 验证升级后弹一次的截图记账介绍：谁会看到、只弹一次、自己找到了就不弹、这次不弹留到下次启动。
@Suite("截图记账介绍")
@MainActor
struct ScreenshotIntroNoticeTests {
    /// 每个用例一份隔离的本机存储。
    private func makeDefaults(_ name: String) throws -> UserDefaults {
        let suiteName = "ScreenshotIntroNoticeTests.\(name)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @Test("升级上来的 iPhone 老用户：这次要弹，弹出后记为看过，下次启动不再弹")
    func upgradedPhoneUserSeesItOnce() throws {
        let defaults = try makeDefaults("upgraded")
        let notice = ScreenshotIntroNotice(defaults: defaults, isPhone: true)
        notice.prepare(isOnboardingCompleted: true)
        #expect(notice.isPending)
        #expect(!notice.hasSeen)

        notice.present()
        #expect(notice.isPresented)
        #expect(!notice.isPending)
        #expect(notice.hasSeen)

        let nextLaunch = ScreenshotIntroNotice(defaults: defaults, isPhone: true)
        nextLaunch.prepare(isOnboardingCompleted: true)
        #expect(!nextLaunch.isPending)
    }

    @Test("新用户启动时引导还没完成：直接记为看过，引导里会看到这一页")
    func newUserIsMarkedSeen() throws {
        let defaults = try makeDefaults("newUser")
        let notice = ScreenshotIntroNotice(defaults: defaults, isPhone: true)
        notice.prepare(isOnboardingCompleted: false)
        #expect(!notice.isPending)
        #expect(notice.hasSeen)

        // 引导做完后的下一次启动也不弹
        let nextLaunch = ScreenshotIntroNotice(defaults: defaults, isPhone: true)
        nextLaunch.prepare(isOnboardingCompleted: true)
        #expect(!nextLaunch.isPending)
    }

    @Test("iPad 不弹，也不记为看过")
    func iPadNeverSeesIt() throws {
        let defaults = try makeDefaults("iPad")
        let notice = ScreenshotIntroNotice(defaults: defaults, isPhone: false)
        notice.prepare(isOnboardingCompleted: true)
        #expect(!notice.isPending)
        notice.present()
        #expect(!notice.isPresented)
        #expect(!notice.hasSeen)
    }

    @Test("打开过截图记账设置页或跑过快捷指令（记为看过）的老用户不弹")
    func userWhoFoundItIsSkipped() throws {
        let defaults = try makeDefaults("found")
        ScreenshotIntroNotice.markSeen(in: defaults)
        let notice = ScreenshotIntroNotice(defaults: defaults, isPhone: true)
        notice.prepare(isOnboardingCompleted: true)
        #expect(!notice.isPending)
    }

    @Test("等待弹出的时候用户自己打开了设置页：不再弹")
    func seenWhileWaitingIsNotPresented() throws {
        let defaults = try makeDefaults("seenWhileWaiting")
        let notice = ScreenshotIntroNotice(defaults: defaults, isPhone: true)
        notice.prepare(isOnboardingCompleted: true)
        #expect(notice.isPending)

        ScreenshotIntroNotice.markSeen(in: defaults)
        notice.present()
        #expect(!notice.isPresented)
        #expect(!notice.isPending)
    }

    @Test("这次不弹（从小组件打开、刚弹过新版本提示）：不记为看过，下次启动照常弹")
    func postponedUntilNextLaunch() throws {
        let defaults = try makeDefaults("postponed")
        let notice = ScreenshotIntroNotice(defaults: defaults, isPhone: true)
        notice.prepare(isOnboardingCompleted: true)
        notice.postponeToNextLaunch()
        #expect(!notice.isPending)
        notice.present()
        #expect(!notice.isPresented)
        #expect(!notice.hasSeen)

        let nextLaunch = ScreenshotIntroNotice(defaults: defaults, isPhone: true)
        nextLaunch.prepare(isOnboardingCompleted: true)
        #expect(nextLaunch.isPending)
    }

    @Test("同一次启动只判断一次")
    func preparesOncePerLaunch() throws {
        let defaults = try makeDefaults("once")
        let notice = ScreenshotIntroNotice(defaults: defaults, isPhone: true)
        notice.prepare(isOnboardingCompleted: true)
        notice.postponeToNextLaunch()
        notice.prepare(isOnboardingCompleted: true)
        #expect(!notice.isPending)
    }

    @Test("开发页预览直接弹出，不改「看过」标记")
    func previewDoesNotMarkSeen() throws {
        let defaults = try makeDefaults("preview")
        let notice = ScreenshotIntroNotice(defaults: defaults, isPhone: true)
        notice.presentPreview()
        #expect(notice.isPresented)
        #expect(!notice.hasSeen)
    }
}
