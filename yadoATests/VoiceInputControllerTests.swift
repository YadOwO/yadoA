import Foundation
import Testing
@testable import yadoA

/// 麦克风按钮交互的时序：按满时长才收音，取消后不能再收音或发送，上一句收尾期间不接受新的按下。
@Suite("按住说话交互", .serialized)
@MainActor
struct VoiceInputControllerTests {
    @Test("按下后立即取消、启动任务尚未执行时，不会开始收音")
    func cancelBeforeStartTaskRuns() async {
        let fixture = Fixture()

        fixture.press()
        fixture.controller.cancel()
        await settle()

        #expect(fixture.recognizer.startCount == 0)
        #expect(fixture.recognizer.state == .idle)
        #expect(!fixture.controller.isRecording)
    }

    @Test("松手后正常收尾，把识别出的文字交给会话")
    func sendsRecognizedText() async {
        let fixture = Fixture()
        var received: [String] = []

        await fixture.pressAndRelease { received.append($0) }
        fixture.recognizer.finishStop(with: "午饭 28")
        await settle()

        #expect(received == ["午饭 28"])
        #expect(!fixture.controller.isFinishing)
    }

    @Test("等待最终文字期间取消，识别结果迟到也不发送")
    func cancelWhileFinishingDropsText() async {
        let fixture = Fixture()
        var received: [String] = []

        await fixture.pressAndRelease { received.append($0) }
        fixture.controller.cancel()
        fixture.recognizer.finishStop(with: "午饭 28")
        await settle()

        #expect(received.isEmpty)
    }

    @Test("上一句还在收尾时不接受新的按下，收尾结束后恢复")
    func ignoresPressWhileFinishing() async {
        let fixture = Fixture()

        await fixture.pressAndRelease { _ in }
        #expect(fixture.controller.isFinishing)

        fixture.press()
        #expect(!fixture.controller.isPressing)
        #expect(!fixture.controller.isRecording)

        fixture.recognizer.finishStop(with: "")
        await settle()
        #expect(!fixture.controller.isFinishing)

        fixture.press()
        await waitUntil { fixture.recognizer.startCount == 2 }
        #expect(fixture.controller.isRecording)
    }

    @Test("按下时带着拦截提示（免费试用已用完）：不收音，松手后弹出这条提示")
    func releaseWithBlockingAlertShowsIt() async {
        let fixture = Fixture()

        fixture.controller.pressBegan(
            blockingAlert: .guestTrialExhausted,
            locale: Fixture.locale,
            contextualStrings: { [] }
        )
        await settle()
        #expect(fixture.controller.alert == nil)
        fixture.controller.pressEnded(onText: { _ in })

        #expect(fixture.controller.alert == .guestTrialExhausted)
        #expect(fixture.recognizer.startCount == 0)
    }

    @Test("带着拦截提示时 VoiceOver 切换收音：不收音，直接弹出这条提示")
    func accessibilityToggleWithBlockingAlertShowsIt() async {
        let fixture = Fixture()

        fixture.controller.toggleRecording(
            blockingAlert: .guestTrialExhausted,
            locale: Fixture.locale,
            contextualStrings: { [] },
            onText: { _ in }
        )
        await settle()

        #expect(fixture.controller.alert == .guestTrialExhausted)
        #expect(!fixture.controller.isPressing)
        #expect(fixture.recognizer.startCount == 0)
    }

    @Test("没按满时长就松手：不打开麦克风、不发送，只提示要按住说话")
    func releaseBeforeHoldDelayShowsHint() async {
        let fixture = Fixture(holdDelay: .seconds(60))
        var received: [String] = []

        fixture.press()
        await settle()
        #expect(!fixture.controller.isRecording)
        fixture.controller.pressEnded(onText: { received.append($0) })
        await settle()

        #expect(fixture.recognizer.startCount == 0)
        #expect(received.isEmpty)
        #expect(fixture.controller.transientHint == AccountLocalization.string("voice.mic.holdHint", locale: Fixture.locale))
    }

    @Test("按下时指定了提示文案键：没按满时长就松手提示这条（一级页面顺带提可以打字）")
    func releaseBeforeHoldDelayUsesGivenHintKey() async {
        let fixture = Fixture(holdDelay: .seconds(60))

        fixture.controller.pressBegan(
            locale: Fixture.locale,
            contextualStrings: { [] },
            shortPressHintKey: "voice.mic.holdHint.orType"
        )
        await settle()
        fixture.controller.pressEnded(onText: { _ in })
        await settle()

        #expect(fixture.controller.transientHint == AccountLocalization.string("voice.mic.holdHint.orType", locale: Fixture.locale))
    }

    @Test("手指按下后不移动，按满时长也会开始收音")
    func startsWithoutMovementAfterHoldDelay() async {
        let fixture = Fixture(holdDelay: .milliseconds(50))

        fixture.press()
        #expect(!fixture.controller.isRecording)
        try? await Task.sleep(for: .milliseconds(200))
        await waitUntil { fixture.recognizer.startCount == 1 }

        #expect(fixture.controller.isRecording)
    }

    @Test("上滑超过取消距离后松手，取消识别且不发送")
    func releaseAfterSlidingUpCancels() async {
        let fixture = Fixture()
        var received: [String] = []

        fixture.press()
        await waitUntil { fixture.recognizer.startCount == 1 }
        fixture.controller.pressMoved(verticalTranslation: -VoiceInputController.cancelDistance - 1)
        #expect(fixture.controller.isCancelArmed)

        fixture.controller.pressEnded(onText: { received.append($0) })
        await settle()

        #expect(fixture.recognizer.cancelCount == 1)
        #expect(!fixture.recognizer.hasPendingStop)
        #expect(received.isEmpty)
        #expect(!fixture.controller.isRecording)
        #expect(!fixture.controller.isFinishing)
    }

    @Test("上滑后移回取消距离以内，松手仍正常发送")
    func movingBackFromCancelAreaRestoresSending() async {
        let fixture = Fixture()
        var received: [String] = []

        fixture.press()
        await waitUntil { fixture.recognizer.startCount == 1 }
        fixture.controller.pressMoved(verticalTranslation: -VoiceInputController.cancelDistance - 1)
        fixture.controller.pressMoved(verticalTranslation: 0)
        #expect(!fixture.controller.isCancelArmed)

        fixture.controller.pressEnded(onText: { received.append($0) })
        await waitUntil { fixture.recognizer.hasPendingStop }
        fixture.recognizer.finishStop(with: "午饭 28")
        await settle()

        #expect(received == ["午饭 28"])
        #expect(fixture.recognizer.cancelCount == 0)
    }

    @Test("触摸在收音期间被系统取消，之后松手也不发送")
    func cancelledTouchDoesNotSendOnLaterRelease() async {
        let fixture = Fixture()
        var received: [String] = []

        fixture.press()
        await waitUntil { fixture.recognizer.startCount == 1 }
        fixture.controller.cancel()
        fixture.controller.pressEnded(onText: { received.append($0) })
        await settle()

        #expect(fixture.recognizer.cancelCount == 1)
        #expect(!fixture.recognizer.hasPendingStop)
        #expect(received.isEmpty)
        #expect(!fixture.controller.isPressing)
        #expect(!fixture.controller.isFinishing)
    }

    @Test("识别器启动还没完成时松手：立即停止采集，启动完成后照常发送")
    func releaseWhileStartingStopsCaptureImmediately() async {
        let fixture = Fixture()
        fixture.recognizer.holdsStart = true
        var received: [String] = []

        fixture.press()
        await waitUntil { fixture.recognizer.state == .starting }
        fixture.controller.pressEnded(onText: { received.append($0) })

        #expect(!fixture.recognizer.isCapturing)
        #expect(fixture.controller.isFinishing)
        #expect(!fixture.recognizer.hasPendingStop)

        fixture.recognizer.finishStart()
        await waitUntil { fixture.recognizer.hasPendingStop }
        fixture.recognizer.finishStop(with: "午饭 28")
        await settle()

        #expect(received == ["午饭 28"])
    }

    @Test("识别器启动还没完成时上滑取消：立即作废，启动迟到也不提示、不发送")
    func cancelWhileStartingDropsImmediately() async {
        let fixture = Fixture()
        fixture.recognizer.holdsStart = true
        var received: [String] = []

        fixture.press()
        await waitUntil { fixture.recognizer.state == .starting }
        fixture.controller.pressMoved(verticalTranslation: -VoiceInputController.cancelDistance - 1)
        fixture.controller.pressEnded(onText: { received.append($0) })

        #expect(fixture.recognizer.cancelCount == 1)
        #expect(!fixture.recognizer.isCapturing)
        #expect(!fixture.controller.isFinishing)

        fixture.recognizer.finishStart()
        await settle()

        #expect(!fixture.recognizer.hasPendingStop)
        #expect(received.isEmpty)
        #expect(fixture.controller.alert == nil)
    }

    @Test("按住说了话但没识别到文字：不发送，提示再说一次")
    func emptyTextShowsNotHeardHint() async {
        let fixture = Fixture()
        var received: [String] = []

        await fixture.pressAndRelease { received.append($0) }
        fixture.recognizer.finishStop(with: "")
        await settle()

        #expect(received.isEmpty)
        #expect(fixture.controller.transientHint == AccountLocalization.string("voice.mic.notHeard", locale: Fixture.locale))
        #expect(!fixture.controller.isFinishing)
    }

    @Test("收尾卡住超过上限：作废这次识别、提示再说一次，之后可以重新按下")
    func stuckFinishTimesOutAndRecovers() async {
        let fixture = Fixture(finishTimeout: .milliseconds(50))
        var received: [String] = []

        await fixture.pressAndRelease { received.append($0) }
        #expect(fixture.controller.isFinishing)
        await waitForTimeout { fixture.recognizer.cancelCount == 1 }

        #expect(received.isEmpty)
        #expect(!fixture.controller.isFinishing)
        #expect(fixture.controller.transientHint == AccountLocalization.string("voice.mic.notHeard", locale: Fixture.locale))

        // 迟到的结果不再发送
        fixture.recognizer.finishStop(with: "午饭 28")
        await settle()
        #expect(received.isEmpty)

        fixture.press()
        await waitUntil { fixture.recognizer.startCount == 2 }
        #expect(fixture.controller.isRecording)
    }

    @Test("收尾卡住但已经识别出文字：把已有的文字交给会话")
    func stuckFinishDeliversTranscript() async {
        let fixture = Fixture(finishTimeout: .milliseconds(50))
        var received: [String] = []

        await fixture.pressAndRelease { received.append($0) }
        fixture.recognizer.transcript = "午饭 28 "
        await waitForTimeout { !received.isEmpty }

        #expect(received == ["午饭 28"])
        #expect(fixture.controller.transientHint == nil)
        #expect(!fixture.controller.isFinishing)
        fixture.recognizer.finishStop(with: "")
    }

    @Test("识别启动卡住时松手，超过上限同样恢复可用")
    func stuckStartTimesOut() async {
        let fixture = Fixture(finishTimeout: .milliseconds(50))
        fixture.recognizer.holdsStart = true

        fixture.press()
        await waitUntil { fixture.recognizer.state == .starting }
        fixture.controller.pressEnded(onText: { _ in })
        #expect(fixture.controller.isFinishing)
        await waitForTimeout { fixture.recognizer.cancelCount == 1 }

        #expect(!fixture.controller.isFinishing)
        fixture.recognizer.finishStart()
        await settle()
        #expect(fixture.controller.alert == nil)
    }

    @Test("从后台回来时丢掉旧的预热")
    func discardsPreparedRecognizer() {
        let fixture = Fixture()

        fixture.controller.discardPreparedRecognizer()

        #expect(fixture.recognizer.discardCount == 1)
    }

    @Test("已授权时进入记账页就预热识别模型")
    func preparesRecognizerWhenGranted() {
        let fixture = Fixture()

        fixture.controller.prepareRecognizer(locale: Fixture.locale, contextualStrings: ["招行"])

        #expect(fixture.recognizer.preparedStrings == [["招行"]])
        #expect(fixture.recognizer.startCount == 0)
    }

    @Test("还没授权或已拒绝时不预热识别模型", arguments: [VoiceSpeechPermission.notDetermined, .denied])
    func skipsPreparationWithoutPermission(permission: VoiceSpeechPermission) {
        let fixture = Fixture(permission: permission)

        fixture.controller.prepareRecognizer(locale: Fixture.locale, contextualStrings: ["招行"])

        #expect(fixture.recognizer.preparedStrings.isEmpty)
    }

    @Test("按住等待期间权限失效时，不开始收音，松手弹出权限提示")
    func permissionRevokedDuringHoldDelayShowsPermissionAlert() async {
        let currentPermission = PermissionSwitch(.granted)
        let recognizer = FakeSpeechRecognizer()
        let controller = VoiceInputController(
            recognizer: recognizer,
            permission: { currentPermission.value },
            holdDelay: .milliseconds(50)
        )

        controller.pressBegan(locale: Fixture.locale, contextualStrings: { [] })
        currentPermission.value = .denied
        try? await Task.sleep(for: .milliseconds(120))
        await settle()

        #expect(recognizer.startCount == 0)
        #expect(!controller.isRecording)

        controller.pressEnded(onText: { _ in })
        await settle()

        #expect(controller.alert == .permissionDenied)
        #expect(controller.transientHint == nil)
    }

    @Test("启动收音时识别器抛出权限错误，松手弹出权限提示")
    func startPermissionErrorShowsPermissionAlert() async {
        let fixture = Fixture()
        fixture.recognizer.startError = VoiceSpeechError.speechRecognitionDenied

        fixture.press()
        await waitUntil { fixture.recognizer.startCount == 1 }
        fixture.controller.pressEnded(onText: { _ in })
        await settle()

        #expect(fixture.controller.alert == .permissionDenied)
        #expect(!fixture.controller.isFinishing)
    }

    @Test("收尾时识别器抛出权限错误，不再静默结束而是弹出权限提示")
    func stopPermissionErrorShowsPermissionAlert() async {
        let fixture = Fixture()
        var received: [String] = []

        await fixture.pressAndRelease { received.append($0) }
        fixture.recognizer.finishStop(throwing: VoiceSpeechError.microphoneDenied)
        await settle()

        #expect(received.isEmpty)
        #expect(fixture.controller.alert == .permissionDenied)
        #expect(!fixture.controller.isFinishing)
    }

    @Test("收尾时识别服务运行期失败，不再静默结束而是弹出识别不可用提示")
    func stopRecognitionFailureShowsRecognitionFailedAlert() async {
        let fixture = Fixture()
        var received: [String] = []

        await fixture.pressAndRelease { received.append($0) }
        fixture.recognizer.finishStop(throwing: VoiceSpeechError.recognitionFailed)
        await settle()

        #expect(received.isEmpty)
        #expect(fixture.controller.alert == .recognitionFailed)
        #expect(!fixture.controller.isFinishing)
    }

    // MARK: - 请求权限

    @Test("第一次按麦克风松手后请求权限，都允许了提示可以按住说话，不收音")
    func releaseAsksPermissionAndShowsReadyHint() async {
        let recognizer = FakeSpeechRecognizer()
        let controller = VoiceInputController(
            recognizer: recognizer,
            permission: { .notDetermined },
            requestPermission: { .granted }
        )

        controller.pressBegan(locale: Fixture.locale, contextualStrings: { [] })
        controller.pressEnded(onText: { _ in })
        await waitUntil { controller.transientHint != nil }

        #expect(controller.transientHint == AccountLocalization.string("voice.permission.granted", locale: Fixture.locale))
        #expect(controller.alert == nil)
        #expect(recognizer.startCount == 0)
    }

    @Test("系统授权框里点了不允许：说明原因、给去设置，不提示可以说话")
    func refusedPermissionShowsAlert() async {
        let controller = VoiceInputController(
            recognizer: FakeSpeechRecognizer(),
            permission: { .notDetermined },
            requestPermission: { .denied }
        )

        controller.askPermission(locale: Fixture.locale)
        await waitUntil { controller.alert != nil }

        #expect(controller.alert == .permissionDenied)
        #expect(controller.transientHint == nil)
    }

    @Test("刚同意 AI 记账说明时权限已经有了：不再弹授权框，直接提示可以按住说话")
    func askPermissionSkipsRequestWhenGranted() async {
        let request = FakePermissionRequest(answer: .granted)
        let controller = VoiceInputController(
            recognizer: FakeSpeechRecognizer(),
            permission: { .granted },
            requestPermission: { request.ask() }
        )

        controller.askPermission(locale: Fixture.locale)
        await settle()

        #expect(request.count == 0)
        #expect(controller.transientHint == AccountLocalization.string("voice.permission.granted", locale: Fixture.locale))
    }

    @Test("以前拒绝过权限：系统不会再弹，直接说明原因")
    func askPermissionExplainsWhenAlreadyDenied() {
        let controller = VoiceInputController(
            recognizer: FakeSpeechRecognizer(),
            permission: { .denied },
            requestPermission: { .denied }
        )

        controller.askPermission(locale: Fixture.locale)

        #expect(controller.alert == .permissionDenied)
        #expect(controller.transientHint == nil)
    }

    // MARK: - 辅助

    /// 一次测试使用的假识别器与交互逻辑；权限默认视为已授权，默认不等按住时长。
    @MainActor
    private final class Fixture {
        let recognizer: FakeSpeechRecognizer
        let controller: VoiceInputController

        init(
            holdDelay: Duration = .zero,
            finishTimeout: Duration? = nil,
            permission: VoiceSpeechPermission = .granted
        ) {
            let recognizer = FakeSpeechRecognizer()
            self.recognizer = recognizer
            controller = VoiceInputController(
                recognizer: recognizer,
                permission: { permission },
                holdDelay: holdDelay,
                finishTimeout: finishTimeout
            )
        }

        /// 识别与提示使用的语言。
        static let locale = Locale(identifier: "zh-Hans")

        /// 可以收音时按下麦克风。
        func press() {
            controller.pressBegan(locale: Self.locale, contextualStrings: { [] })
        }

        /// 按下、等收音开始后松手，停在等待最终文字的状态。
        func pressAndRelease(onText: @escaping (String) -> Void) async {
            press()
            await waitUntil { recognizer.startCount == 1 }
            controller.pressEnded(onText: onText)
            await waitUntil { recognizer.hasPendingStop }
        }
    }
}

/// 让主线程上排队的任务跑完。
@MainActor
private func settle() async {
    for _ in 0..<20 {
        await Task.yield()
    }
}

/// 让出主线程，直到条件成立或达到次数上限。
@MainActor
private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<100 {
        if condition() { return }
        await Task.yield()
    }
}

/// 按真实时间等待，直到条件成立或满 2 秒；用于等超时触发。
@MainActor
private func waitForTimeout(_ condition: () -> Bool) async {
    for _ in 0..<200 {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
}

/// 不接触麦克风的假识别器：默认启动立即进入收音，也可挂在启动中；松手后挂起，直到测试交出最终文字。
@MainActor
private final class FakeSpeechRecognizer: VoiceSpeechRecognizing {
    private(set) var state = VoiceSpeechRecognizer.State.idle

    /// 截至目前的转写文字，测试可直接设置。
    var transcript = ""

    /// 丢掉预热的次数。
    private(set) var discardCount = 0

    /// 真正开始收音的次数。
    private(set) var startCount = 0

    /// 丢弃识别的次数，用于区分上滑取消和正常松手收尾。
    private(set) var cancelCount = 0

    /// 是否让启动挂起，直到测试调用 `finishStart()`，用于模拟模型加载较慢。
    var holdsStart = false

    /// 启动时模拟抛出的错误；为 nil 时正常进入收音。
    var startError: Error?

    /// 麦克风是否还在采集。
    private(set) var isCapturing = false

    private var startContinuation: CheckedContinuation<Void, Never>?
    private var stopContinuation: CheckedContinuation<String, Error>?

    /// 是否有松手后还在等待最终文字的收尾。
    var hasPendingStop: Bool { stopContinuation != nil }

    /// 每次预热收到的专有名词，用于确认预热是否被调用。
    private(set) var preparedStrings: [[String]] = []

    func prepare(locale: Locale, contextualStrings: [String]) {
        preparedStrings.append(contextualStrings)
    }

    func discardPreparation() {
        discardCount += 1
    }

    func start(locale: Locale, contextualStrings: [String]) async throws {
        guard state == .idle else { return }
        startCount += 1
        if let startError {
            throw startError
        }
        state = .starting
        isCapturing = true
        if holdsStart {
            await withCheckedContinuation { continuation in
                startContinuation = continuation
            }
            // 与真实识别器一致：启动期间被取消时抛错
            guard state == .starting else { throw CancellationError() }
        }
        state = .recording
    }

    func stopCapture() {
        isCapturing = false
    }

    func stop() async throws -> String {
        guard state == .recording else { return "" }
        state = .finishing
        return try await withCheckedThrowingContinuation { continuation in
            stopContinuation = continuation
        }
    }

    func cancel() {
        cancelCount += 1
        isCapturing = false
        state = .idle
    }

    /// 结束挂起的启动。
    func finishStart() {
        startContinuation?.resume()
        startContinuation = nil
    }

    /// 交出最终文字，结束挂起的收尾。
    func finishStop(with text: String) {
        state = .idle
        stopContinuation?.resume(returning: text)
        stopContinuation = nil
    }

    /// 以错误结束挂起的收尾，模拟识别运行期失败或权限失效。
    func finishStop(throwing error: Error) {
        state = .idle
        stopContinuation?.resume(throwing: error)
        stopContinuation = nil
    }
}

/// 用例中途改权限用的开关：权限闭包读它，用例里改它。
@MainActor
private final class PermissionSwitch {
    /// 当前权限。
    var value: VoiceSpeechPermission

    init(_ value: VoiceSpeechPermission) {
        self.value = value
    }
}
