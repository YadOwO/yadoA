import Testing
@testable import yadoA

/// 「说一句」放完后问权限的这一步：什么时候要问、问的顺序、不同意时怎么走。
@Suite("引导里问语音权限", .serialized)
@MainActor
struct OnboardingVoiceAskTests {
    @Test("首次引导、能联网、还有没问过的才停下来问")
    func asksOnlyWhenSomethingIsLeft() {
        let fresh = OnboardingVoiceAsk(permission: { .notDetermined })
        #expect(fresh.isNeeded(mode: .firstLaunch, isOffline: false, isConsented: false))
        #expect(fresh.isNeeded(mode: .firstLaunch, isOffline: false, isConsented: true))
        // 重看引导不写数据，离线模式没有语音入口
        #expect(!fresh.isNeeded(mode: .replay, isOffline: false, isConsented: false))
        #expect(!fresh.isNeeded(mode: .firstLaunch, isOffline: true, isConsented: false))

        let granted = OnboardingVoiceAsk(permission: { .granted })
        #expect(granted.isNeeded(mode: .firstLaunch, isOffline: false, isConsented: false))
        #expect(!granted.isNeeded(mode: .firstLaunch, isOffline: false, isConsented: true))

        // 拒绝过的系统不会再弹窗，引导里不打扰
        let denied = OnboardingVoiceAsk(permission: { .denied })
        #expect(!denied.isNeeded(mode: .firstLaunch, isOffline: false, isConsented: false))
    }

    @Test("同意小卡完全关掉后才弹系统授权框，都允许了就是可以说话")
    func asksSystemAfterConsentSheetCloses() async {
        let request = FakePermissionRequest(answer: .granted)
        let ask = makeAsk(request)

        ask.start()
        #expect(ask.phase == .waiting)
        ask.proceed(isConsented: false)
        #expect(ask.isConsentPresented)
        #expect(request.count == 0)

        ask.acceptConsent()
        #expect(!ask.isConsentPresented)
        #expect(request.count == 0)

        ask.finishConsent()
        await waitForAnswer(ask)
        #expect(request.count == 1)
        #expect(ask.phase == .granted)
        #expect(!ask.isAsking)
    }

    @Test("点暂不使用或向下滑关掉小卡：不弹系统授权框，直接往下放", arguments: [true, false])
    func declineSkipsSystemPrompt(tapsDecline: Bool) async {
        let request = FakePermissionRequest(answer: .granted)
        let ask = makeAsk(request)

        ask.start()
        ask.proceed(isConsented: false)
        if tapsDecline {
            ask.declineConsent()
        } else {
            // 向下滑时系统自己把绑定改成 false
            ask.isConsentPresented = false
        }
        ask.finishConsent()
        await Task.yield()

        #expect(ask.phase == .declined)
        #expect(request.count == 0)
    }

    @Test("系统授权框里点了不允许：不多说，往下放")
    func refusedPermissionMovesOn() async {
        let request = FakePermissionRequest(answer: .denied)
        let ask = makeAsk(request)

        ask.start()
        ask.proceed(isConsented: false)
        ask.acceptConsent()
        ask.finishConsent()
        await waitForAnswer(ask)

        #expect(ask.phase == .declined)
    }

    @Test("已经同意过 AI 记账说明：不弹小卡，直接问系统权限")
    func skipsConsentSheetWhenConsented() async {
        let request = FakePermissionRequest(answer: .granted)
        let ask = makeAsk(request)

        ask.start()
        ask.proceed(isConsented: true)
        #expect(!ask.isConsentPresented)
        await waitForAnswer(ask)

        #expect(request.count == 1)
        #expect(ask.phase == .granted)
    }

    @Test("连点两下「继续」只问一次")
    func repeatedTapsAskOnce() async {
        let request = FakePermissionRequest(answer: .granted)
        let ask = makeAsk(request)

        ask.start()
        ask.proceed(isConsented: true)
        ask.proceed(isConsented: true)
        await waitForAnswer(ask)
        ask.proceed(isConsented: true)
        await Task.yield()

        #expect(request.count == 1)
    }

    /// 还没问过权限的一次流程，系统授权框由 `request` 代答。
    private func makeAsk(_ request: FakePermissionRequest) -> OnboardingVoiceAsk {
        OnboardingVoiceAsk(permission: { .notDetermined }, requestPermission: { request.ask() })
    }

    /// 等问完：让出主线程，直到不再等用户。
    private func waitForAnswer(_ ask: OnboardingVoiceAsk) async {
        for _ in 0..<100 where ask.phase == .waiting {
            await Task.yield()
        }
    }
}
