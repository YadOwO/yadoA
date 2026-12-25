import Foundation
import Testing
@testable import yadoA

/// 没同意「AI 记账说明」时从快捷指令点「继续」打开 App：弹说明、同意后接着记这张、不同意留在手动表单。
@Suite("截图记账里同意 AI 记账说明")
@MainActor
struct ScreenshotConsentFlowTests {
    @Test("没同意的先弹说明，说明完全关掉后才开始记；记上了关掉表单再说结果")
    func recordsAfterConsentSheetCloses() async {
        let id = UUID()
        let probe = Probe(outcome: .recorded("已记 1 笔：瑞幸 ¥18.00", transactionID: id, isSingleEntry: true))
        let flow = probe.makeFlow(isConsented: false)

        flow.start()
        #expect(flow.isConsentPresented)
        #expect(probe.recordCount == 0)

        flow.acceptConsent()
        #expect(!flow.isConsentPresented)
        #expect(probe.recordCount == 0)

        flow.finishConsent()
        #expect(flow.isRecording)
        await probe.waitForAnnouncement()
        #expect(probe.recordCount == 1)
        #expect(!flow.isRecording)
        let expectedEvents: [String] = ["close", "announce"]
        #expect(probe.events == expectedEvents)
        #expect(probe.announcedMessage == "已记 1 笔：瑞幸 ¥18.00")
        #expect(probe.announcedTransactionID == id)
        #expect(flow.toast == nil)
    }

    @Test("点暂不使用或向下滑关掉说明：不发给 AI，表单留着", arguments: [true, false])
    func declineKeepsManualForm(tapsDecline: Bool) async {
        let probe = Probe(outcome: .failed("不应该记"))
        let flow = probe.makeFlow(isConsented: false)

        flow.start()
        if tapsDecline {
            flow.declineConsent()
        } else {
            // 向下滑时系统自己把绑定改成 false
            flow.isConsentPresented = false
        }
        flow.finishConsent()
        await Task.yield()
        #expect(!flow.isRecording)
        #expect(probe.recordCount == 0)
        #expect(probe.events.isEmpty)
    }

    @Test("打开 App 之前已经在别处同意了：不再弹说明，直接记")
    func skipsSheetWhenAlreadyConsented() async {
        let probe = Probe(outcome: .duplicate("这张截图记过了", transactionID: nil))
        let flow = probe.makeFlow(isConsented: true)

        flow.start()
        #expect(!flow.isConsentPresented)
        await probe.waitForAnnouncement()
        #expect(probe.recordCount == 1)
        let expectedEvents: [String] = ["close", "announce"]
        #expect(probe.events == expectedEvents)
    }

    @Test("没记上时表单不关，在表单上说明原因；没有原因的提示照着截图手动记")
    func failureStaysOnForm() async {
        let failed = Probe(outcome: .failed("没有记上。点数不够了。"))
        let failedFlow = failed.makeFlow(isConsented: true)
        failedFlow.start()
        await waitForToast(failedFlow)
        #expect(failedFlow.toast?.message == "没有记上。点数不够了。")
        #expect(!failedFlow.isRecording)
        #expect(failed.events.isEmpty)

        let unknown = Probe(outcome: nil)
        let unknownFlow = unknown.makeFlow(isConsented: true)
        unknownFlow.start()
        await waitForToast(unknownFlow)
        let hint = AccountLocalization.string(
            "shortcut.screenshot.manual_hint", locale: ScreenshotAutoBookkeeper.appLocale()
        )
        #expect(unknownFlow.toast?.message == hint)
        #expect(unknown.events.isEmpty)
    }

    @Test("AI 还没答完用户就关了表单：照样记完，用通知说结果，不再去关表单", arguments: [true, false])
    func announcesAfterFormClosed(isRecorded: Bool) async {
        let probe = Probe(
            outcome: isRecorded
                ? .recorded("已记 1 笔：瑞幸 ¥18.00", transactionID: UUID(), isSingleEntry: true)
                : .failed("没有记上。网络不通。")
        )
        let flow = probe.makeFlow(isConsented: true)
        flow.start()
        #expect(flow.isRecording)
        flow.formDidClose()
        await probe.waitForAnnouncement()
        #expect(probe.events == ["announce"])
        #expect((probe.announcedTransactionID != nil) == isRecorded)
        #expect(flow.toast == nil)
    }

    @Test("设置页点「立即添加」：登录了、用 AI 识别、还没同意的才先弹说明")
    func setupAsksOnlyWhenNeeded() {
        func asks(_ mode: ScreenshotRecognitionMode, isSignedIn: Bool, isConsented: Bool) -> Bool {
            ScreenshotShortcutSetupView.asksConsentBeforeAdding(
                mode: mode, isSignedIn: isSignedIn, isConsented: isConsented
            )
        }
        #expect(asks(.ai, isSignedIn: true, isConsented: false))
        #expect(!asks(.ai, isSignedIn: true, isConsented: true))
        #expect(!asks(.ai, isSignedIn: false, isConsented: false))
        #expect(!asks(.onDevice, isSignedIn: true, isConsented: false))
    }

    @Test("没有地方弹窗时一问就当作没弹出来")
    func unavailableAskerNeverShows() async {
        await #expect(throws: ScreenshotAskerError.notShown) {
            _ = try await ScreenshotAsker.unavailable.choose("怎么记？", ["不记了"])
        }
        await #expect(throws: ScreenshotAskerError.notShown) {
            _ = try await ScreenshotAsker.unavailable.enterAmount("多少钱？")
        }
    }

    /// 等记账任务跑完、表单上出现原因。
    private func waitForToast(_ flow: ScreenshotConsentFlow) async {
        for _ in 0..<100 where flow.toast == nil {
            await Task.yield()
        }
    }

    /// 代替 AI 记账、关表单和通知横幅，记下先后顺序。
    @MainActor
    private final class Probe {
        private let outcome: ScreenshotAutoBookkeepingOutcome?
        private(set) var recordCount = 0
        private(set) var events: [String] = []
        private(set) var announcedMessage: String?
        private(set) var announcedTransactionID: UUID?

        init(outcome: ScreenshotAutoBookkeepingOutcome?) {
            self.outcome = outcome
        }

        func makeFlow(isConsented: Bool) -> ScreenshotConsentFlow {
            let flow = ScreenshotConsentFlow(
                isConsented: { isConsented },
                record: {
                    self.recordCount += 1
                    await Task.yield()
                    return self.outcome
                },
                announce: { message, transactionID in
                    self.events.append("announce")
                    self.announcedMessage = message
                    self.announcedTransactionID = transactionID
                }
            )
            flow.closeForm = { completion in
                self.events.append("close")
                completion()
            }
            return flow
        }

        func waitForAnnouncement() async {
            for _ in 0..<100 where announcedMessage == nil {
                await Task.yield()
            }
        }
    }
}
