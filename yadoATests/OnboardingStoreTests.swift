import Foundation
import SwiftUI
import Testing
@testable import yadoA

@Suite("首次引导", .serialized)
@MainActor
struct OnboardingStoreTests {
    /// 每个用例一份隔离的本机存储。
    private func makeDefaults(_ name: String) throws -> UserDefaults {
        let suiteName = "OnboardingStoreTests.\(name)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    // MARK: - 顺序

    @Test("五幕依次放；已登录时最后多一幕问同步")
    func sequenceAsksSyncOnlyWhenSignedIn() throws {
        let store = OnboardingStore(defaults: try makeDefaults("sequence"), showsScreenshotDemo: true)

        let signedOut: [OnboardingStep] = [.opening, .voiceDemo, .screenshot, .year, .device]
        #expect(store.sequence(isSignedIn: false) == signedOut)
        #expect(store.sequence(isSignedIn: true) == signedOut + [.account])
    }

    @Test("重看和离线模式都不问同步，不管是否登录")
    func replayAndOfflineSkipAccount() throws {
        let expected: [OnboardingStep] = [.opening, .voiceDemo, .screenshot, .year, .device]

        let replay = OnboardingStore(mode: .replay, defaults: try makeDefaults("replay"), showsScreenshotDemo: true)
        #expect(replay.sequence(isSignedIn: true) == expected)

        let offline = OnboardingStore(defaults: try makeDefaults("offline"), showsScreenshotDemo: true)
        offline.setOffline(true)
        #expect(offline.sequence(isSignedIn: true) == expected)
    }

    @Test("iPad 没有轻点背面：不出现敲两下那一幕，其余不变")
    func screenshotDemoOnlyOnPhone() throws {
        let store = OnboardingStore(defaults: try makeDefaults("ipad"), showsScreenshotDemo: false)

        let expected: [OnboardingStep] = [.opening, .voiceDemo, .year, .device]
        #expect(store.sequence(isSignedIn: false) == expected)
    }

    @Test("前几幕自己往下放，最后两幕等用户点按钮")
    func onlyLastStepsWaitForUser() {
        let waiting = OnboardingStep.allCases.filter { !$0.playsAutomatically }
        #expect(waiting == [.device, .account])
    }

    @Test("一路放到最后一幕，再往下就是结束")
    func advancesToEnd() throws {
        let store = OnboardingStore(defaults: try makeDefaults("advance"), showsScreenshotDemo: true)
        var steps = [store.step]
        while store.advance(isSignedIn: false) {
            steps.append(store.step)
        }

        #expect(steps == [.opening, .voiceDemo, .screenshot, .year, .device])
    }

    @Test("在最后一幕登录后往下问同步，答完就结束")
    func signInOnLastStepAsksSync() throws {
        let store = OnboardingStore(defaults: try makeDefaults("signIn"), showsScreenshotDemo: true)
        while store.advance(isSignedIn: false) {}
        #expect(store.step == .device)

        store.draft.accountOutcome = .signedIn
        #expect(store.advance(isSignedIn: true))
        #expect(store.step == .account)
        #expect(!store.advance(isSignedIn: true))
    }

    @Test("停在问同步那一幕时切到离线模式，退回前一幕")
    func offlineMovesAwayFromAccount() throws {
        let store = OnboardingStore(defaults: try makeDefaults("offline-account"), showsScreenshotDemo: true)
        while store.advance(isSignedIn: true) {}
        #expect(store.step == .account)

        store.setOffline(true)

        #expect(store.step == .device)
    }

    // MARK: - 进度

    @Test("中途退出后从保存的那一幕继续，草稿保留")
    func resumesFromSavedProgress() throws {
        let defaults = try makeDefaults("resume")
        let store = OnboardingStore(defaults: defaults, showsScreenshotDemo: true)
        store.advance(isSignedIn: false)
        store.advance(isSignedIn: false)
        store.draft.accountOutcome = .signedIn

        let resumed = OnboardingStore(defaults: defaults, showsScreenshotDemo: true)
        #expect(resumed.step == .screenshot)
        #expect(resumed.draft == store.draft)

        // 换到没有轻点背面的设备上，接着往后放
        #expect(OnboardingStore(defaults: defaults, showsScreenshotDemo: false).step == .year)
    }

    @Test("旧版本存的进度里有已经去掉的行时，从开场重来")
    func progressWithRemovedStepRestartsFromOpening() throws {
        let defaults = try makeDefaults("removedStep")
        let json = #"{"step":"privacy","draft":{"accounts":[],"balances":{},"hasAnsweredAccounts":false,"hasCloudAccounts":false},"answered":["opening"]}"#
        defaults.set(Data(json.utf8), forKey: OnboardingStore.progressKey)

        #expect(OnboardingStore(defaults: defaults).step == .opening)
    }

    @Test("旧版本停在还保留着的那一行时，进度照样读得出来")
    func progressFromOldVersionStillDecodes() throws {
        let defaults = try makeDefaults("oldProgress")
        let json = #"{"step":"voiceDemo","draft":{"accounts":["cash"],"balances":{},"hasAnsweredAccounts":false,"hasCloudAccounts":false},"answered":["opening","privacy"]}"#
        defaults.set(Data(json.utf8), forKey: OnboardingStore.progressKey)

        #expect(OnboardingStore(defaults: defaults).step == .voiceDemo)
    }

    @Test("走完或跳过：标记完成、清掉进度，不动启动页面和账本币种")
    func completeOnlyMarksCompleted() throws {
        let defaults = try makeDefaults("complete")
        let store = OnboardingStore(defaults: defaults)
        store.advance(isSignedIn: false)
        #expect(defaults.data(forKey: OnboardingStore.progressKey) != nil)

        store.complete()

        #expect(OnboardingStore.isCompleted(in: defaults))
        #expect(defaults.data(forKey: OnboardingStore.progressKey) == nil)
        #expect(defaults.string(forKey: AppStartPage.storageKey) == nil)
        #expect(defaults.string(forKey: BookkeepingCurrency.storageKey) == nil)
    }

    @Test("重看引导不存进度，也不改完成标记")
    func replayWritesNothing() throws {
        let defaults = try makeDefaults("replayWrites")
        let store = OnboardingStore(mode: .replay, defaults: defaults)
        store.advance(isSignedIn: false)
        store.complete()

        #expect(defaults.data(forKey: OnboardingStore.progressKey) == nil)
        #expect(!OnboardingStore.isCompleted(in: defaults))
    }

    // MARK: - 画面

    @Test("最后一幕按用户手里的设备画：普通 iPhone、合上和展开的 iPhone Duo、iPad")
    func detectsDeviceShape() {
        func shape(_ width: CGFloat, _ height: CGFloat) -> OnboardingDeviceShape {
            .detect(idiom: .phone, screen: CGSize(width: width, height: height))
        }
        #expect(shape(393, 852) == .phone)
        #expect(shape(440, 956) == .phone)
        #expect(shape(375, 667) == .phone)
        #expect(shape(466, 678) == .foldClosed)
        #expect(shape(951, 669) == .foldOpen(isWide: true))
        #expect(shape(669, 951) == .foldOpen(isWide: false))
        #expect(OnboardingDeviceShape.detect(idiom: .pad, screen: CGSize(width: 834, height: 1194)) == .pad(isWide: false))
        #expect(OnboardingDeviceShape.detect(idiom: .pad, screen: CGSize(width: 1194, height: 834)) == .pad(isWide: true))
    }

    @Test("屏幕上量到的「继续」按钮换算到画布里，豆子才落得准")
    func convertsFrameToCanvas() {
        let layout = OnboardingStageLayout(origin: CGPoint(x: 10, y: 132), scale: 0.5)

        let frame = layout.canvasFrame(for: CGRect(x: 30, y: 632, width: 300, height: 52))

        #expect(frame == CGRect(x: 40, y: 1000, width: 600, height: 104))
    }

    @Test("各种形状都取一样多的点，墨线才能从一种变成另一种；十二个月正好落在点上")
    func inkShapesShareTheSamePoints() {
        let frame = CGRect(x: 20, y: 20, width: 200, height: 300)
        let rule = OnboardingInkGeometry.points(along: HandDrawnRule(seed: 3).path(in: frame), width: 2)
        let box = OnboardingInkGeometry.points(along: HandDrawnBox(cornerRadius: 28, seed: 9).path(in: frame), width: 2)
        let phone = OnboardingInkGeometry.points(along: ScreenshotBookkeepingDemo.phoneOutline(width: 393, scale: 1.3), width: 2)

        let count = OnboardingInkGeometry.segments + 1
        #expect(rule.count == count)
        #expect(box.count == count)
        #expect(phone.count == count)
        #expect(OnboardingInkGeometry.segments % (OnboardingYearSamples.amounts.count - 1) == 0)
        // 手绘的偏移只有一两点，不会画出框外
        #expect(box.allSatisfy { frame.insetBy(dx: -4, dy: -4).contains(CGPoint(x: $0.x, y: $0.y)) })
    }

    @Test("一年的示例：十二个月都有金额和笔数，都在刻度以内；十二月以外用去年")
    func yearSamplesAreConsistent() throws {
        #expect(OnboardingYearSamples.amounts.count == 12)
        #expect(OnboardingYearSamples.counts.count == 12)
        #expect(OnboardingYearSamples.heights.allSatisfy { (0...1).contains($0) })

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let december = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 21)))
        let january = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 5)))
        #expect(OnboardingYearSamples.year(now: december, calendar: calendar) == 2026)
        #expect(OnboardingYearSamples.year(now: january, calendar: calendar) == 2026)
    }

    @Test("拖着豆子时不换幕，松手后再停 2.6 秒")
    func scrubbingPostponesNextStep() async throws {
        let story = OnboardingStory()
        let plot = OnboardingYearSamples.plotFrame
        let values = OnboardingYearSamples.heights
        story.plotFrame = plot
        story.growYear(values: values, duration: 0.01)
        story.reach(month: values.count - 1)

        // 折线没画完时拖不动
        let movedTooEarly = story.scrub(toX: plot.minX, values: values)
        #expect(!movedTooEarly)
        #expect(story.month == values.count - 1)

        story.finishYear()
        let holding = Task { () async throws -> Double in
            try await story.hold(1)
            return story.now
        }
        // 让 hold 先开始计时，再拖到一月
        try await Task.sleep(for: .milliseconds(100))
        let moved = story.scrub(toX: plot.minX, values: values)
        #expect(moved)
        #expect(story.month == 0)

        // 拖着的时间超过原本的 1 秒，也不能结束
        try await Task.sleep(for: .milliseconds(1200))
        let releasedAt = story.now
        story.endScrub()
        let finishedAt = try await holding.value
        #expect(finishedAt >= releasedAt + 2.6)
    }

    @Test("截图记账演示的通知和真正截图记账发的同一句：已记 1 笔，后面带账户")
    func screenshotDemoBannerMatchesNotification() {
        let locale = Locale(identifier: "zh-Hans")
        let text = VoiceSessionSummary.text(
            forItems: [OnboardingScreenshotSamples.summaryItem(locale: locale, currencyCode: "CNY")],
            locale: locale
        )

        #expect(text.hasPrefix("已记 1 笔：城市便利店 "))
        #expect(text.hasSuffix("（储蓄卡）"))
    }

    @Test("演示的结果提示与语音记账同一套文案，只记两笔、不删")
    func voiceDemoSummaryMatchesVoiceBookkeeping() {
        let locale = Locale(identifier: "zh-Hans")
        let text = VoiceSessionSummary.text(forItems: OnboardingSamples.summaryItems(locale: locale, currencyCode: "CNY"), locale: locale)

        #expect(text.contains("已记 2 笔"))
        #expect(!text.contains("已删除"))
    }
}
