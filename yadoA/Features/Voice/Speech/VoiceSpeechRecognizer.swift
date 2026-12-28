import AVFoundation
import Foundation
import Observation
import OSLog
import Speech

/// 语音识别所需权限的状态。
nonisolated enum VoiceSpeechPermission: Equatable, Sendable {
    /// 麦克风和语音识别都已授权。
    case granted

    /// 至少一项还没有询问过用户。
    case notDetermined

    /// 用户拒绝了麦克风或语音识别权限，需要去系统设置开启。
    case denied
}

/// 按住说话的交互依赖的语音识别能力，便于测试时替换。
@MainActor
protocol VoiceSpeechRecognizing: AnyObject {
    /// 识别状态。
    var state: VoiceSpeechRecognizer.State { get }

    /// 截至目前的转写文字。
    var transcript: String { get }

    /// 当前音量，0～1；没有收音时为 0。
    var audioLevel: Float { get }

    /// 提前准备下一次识别要用的模型，按下后不用再等加载；不会打开麦克风。
    func prepare(locale: Locale, contextualStrings: [String])

    /// 丢掉还没用上的预热，下次 `prepare` 或按下时重新创建；不影响正在进行的识别。
    func discardPreparation()

    /// 开始收音并识别；只在空闲时生效。
    func start(locale: Locale, contextualStrings: [String]) async throws

    /// 松手时立即停止采集：之后的声音不再进入识别，已采集的音频照常识别；启动还没完成时也生效。
    func stopCapture()

    /// 停止收音并等待最终文字。
    ///
    /// - Returns: 去掉首尾空白的转写文字；没识别到或被取消时为空字符串。
    /// - Throws: 识别期间权限失效或识别服务失败且没有识别出文字时抛出错误。
    func stop() async throws -> String

    /// 丢弃本次识别。
    func cancel()
}

extension VoiceSpeechRecognizing {
    /// 默认没有音量；只有真实收音的实现才提供。
    var audioLevel: Float { 0 }

    /// 默认没有预热可丢；只有真实预热的实现才提供。
    func discardPreparation() {}
}

/// 按住说话期间的端上语音识别：管理权限、音频采集与识别实现，向界面提供实时转写文字。
///
/// iOS 26 起优先使用 `SpeechAnalyzer`；该语言的模型尚未安装时，本次先用 `SFSpeechRecognizer`，
/// 同时在后台下载模型，下次即可使用新识别。音频只在本机处理，不上传到 yado_ai。
@MainActor
@Observable
final class VoiceSpeechRecognizer: VoiceSpeechRecognizing {
    /// 识别状态。
    enum State: Equatable {
        /// 空闲。
        case idle

        /// 正在启动音频与识别。
        case starting

        /// 正在收音。
        case recording

        /// 已松手，正在等待最终文字。
        case finishing
    }

    /// 当前状态。
    private(set) var state = State.idle

    /// 截至目前的转写文字。
    private(set) var transcript = ""

    /// 当前音量，0～1；上升跟手，下降放缓，声波不会一跳一跳。
    private(set) var audioLevel: Float = 0

    private var backend: VoiceSpeechBackend?
    private var capture: VoiceAudioCapture?

    /// 本次识别的耗时打点，排查「按住期间不出字」时看各阶段卡在哪里。
    private var timing: VoiceSpeechTiming?

    /// 后台下载识别模型的任务；同一时间只下载一次。
    private var assetInstallTask: Task<Void, Never>?

    /// 预热时用的语言和专有名词；按下时两者一致才能直接用预热好的识别实现。
    private struct PreparationKey: Equatable {
        let locale: Locale
        let contextualStrings: [String]
    }

    /// 正在预热或已预热好的识别实现，结果为空表示当前语言用不了 `SpeechAnalyzer`；按下时取走，用一次就作废。
    private var preparation: (key: PreparationKey, task: Task<VoiceSpeechBackend?, Never>)?

    /// 最近一次预热的条件，说完一句后据此为下一句重新预热。
    private var lastPreparationKey: PreparationKey?

    /// 每次开始识别或取消时递增：丢弃上一次识别迟到的转写回调，
    /// 也让被取消的启动、收尾在异步返回后不再改动状态。
    private var generation = 0

    /// 当前权限状态，不会弹出系统授权框；只有麦克风与语音识别两项均明确授权时才为 `.granted`。
    static var permission: VoiceSpeechPermission {
        permissionStatus(
            microphone: AVAudioApplication.shared.recordPermission,
            speech: SFSpeechRecognizer.authorizationStatus()
        )
    }

    /// 根据麦克风与语音识别两项系统状态汇总权限结果；两项都明确授权才返回 `.granted`。
    ///
    /// - Parameters:
    ///   - microphone: 麦克风录音权限状态。
    ///   - speech: 语音识别授权状态。
    /// - Returns: 汇总后的权限状态。
    nonisolated static func permissionStatus(
        microphone: AVAudioApplication.recordPermission,
        speech: SFSpeechRecognizerAuthorizationStatus
    ) -> VoiceSpeechPermission {
        if microphone == .granted && speech == .authorized {
            return .granted
        }
        if microphone == .denied || speech == .denied || speech == .restricted {
            return .denied
        }
        if microphone == .undetermined || speech == .notDetermined {
            return .notDetermined
        }
        return .denied
    }

    /// 每次使用麦克风与语音识别前强制校验权限，未明确授权时直接抛出对应错误。
    ///
    /// - Parameters:
    ///   - microphone: 麦克风录音权限状态，默认实时读取系统状态。
    ///   - speech: 语音识别授权状态，默认实时读取系统状态。
    /// - Throws: 未获得麦克风权限时抛出 `VoiceSpeechError.microphoneDenied`，
    ///   未获得语音识别权限时抛出 `VoiceSpeechError.speechRecognitionDenied`。
    nonisolated static func validatePermission(
        microphone: AVAudioApplication.recordPermission = AVAudioApplication.shared.recordPermission,
        speech: SFSpeechRecognizerAuthorizationStatus = SFSpeechRecognizer.authorizationStatus()
    ) throws {
        guard microphone == .granted else {
            throw VoiceSpeechError.microphoneDenied
        }
        guard speech == .authorized else {
            throw VoiceSpeechError.speechRecognitionDenied
        }
    }

    /// 依次请求麦克风与语音识别权限。
    ///
    /// - Returns: 请求后的权限状态。
    static func requestPermission() async -> VoiceSpeechPermission {
        guard await AVAudioApplication.requestRecordPermission() else { return .denied }
        let status = await VoiceSpeechAuthorization.request()
        return status == .authorized ? .granted : .denied
    }

    /// 提前创建识别实现并加载模型，按下后直接使用，第一段文字不用等模型加载。
    ///
    /// 只有 iOS 26 且该语言模型已安装时才有效果；模型未安装时顺便在后台下载。条件没变时重复调用不会重复加载。
    ///
    /// - Parameters:
    ///   - locale: 识别语言。
    ///   - contextualStrings: 需要优先识别的专有名词。
    func prepare(locale: Locale, contextualStrings: [String]) {
        guard #available(iOS 26, *), Self.permission == .granted else { return }
        let key = PreparationKey(locale: locale, contextualStrings: contextualStrings)
        lastPreparationKey = key
        guard preparation?.key != key else { return }
        // 条件变了，旧的那份没有开始识别，直接丢掉即可
        preparation?.task.cancel()
        let task = Task { [weak self] () -> VoiceSpeechBackend? in
            let recognitionLocale = await VoiceSpeechLocale.recognitionLocale(for: locale)
            switch await AnalyzerSpeechBackend.availability(
                locale: recognitionLocale,
                contextualStrings: contextualStrings
            ) {
            case let .ready(backend):
                await backend.prepare()
                return backend
            case let .needsAssets(supportedLocale):
                self?.installAssetsInBackground(locale: supportedLocale)
                return nil
            case .unsupported:
                return nil
            }
        }
        preparation = (key, task)
    }

    /// 丢掉预热好的识别实现。
    ///
    /// 预热条件没变时 `prepare` 会一直沿用旧的那份，App 从后台回来时要先调用这里，才会重新创建。
    func discardPreparation() {
        preparation?.task.cancel()
        preparation = nil
    }

    /// 开始收音并识别。
    ///
    /// 按下后打开麦克风和准备识别同时进行；识别就绪前的音频由 `VoiceAudioRelay` 暂存，
    /// 就绪后补送，之后实时识别、边说边出字。
    /// 启动期间被 `cancel()` 取消时，在下一个异步返回点停下，关闭麦克风并释放已创建的识别。
    ///
    /// - Parameters:
    ///   - locale: 识别语言，跟随 App 界面语言。
    ///   - contextualStrings: 需要优先识别的专有名词。
    /// - Throws: `VoiceSpeechError`、音频会话错误，或启动期间被取消时的 `CancellationError`；失败时状态回到空闲。
    func start(locale: Locale, contextualStrings: [String]) async throws {
        guard state == .idle else { return }
        // 每次启动收音前都实时校验麦克风与语音识别权限，避免任何入口绕过或权限失效时静默空录
        try Self.validatePermission()
        state = .starting
        transcript = ""
        generation += 1
        let startGeneration = generation
        let capture = VoiceAudioCapture()
        let relay = VoiceAudioRelay { [weak self] level in
            Task { @MainActor [weak self] in
                guard let self, self.generation == startGeneration, self.state != .idle else { return }
                self.audioLevel = max(level, self.audioLevel * 0.7)
            }
        }
        var startedBackend: VoiceSpeechBackend?
        let timing = VoiceSpeechTiming()
        self.timing = timing
        do {
            // 先记下，启动期间 cancel() 才能关掉麦克风；关闭排在打开之后，再释放音频会话
            self.capture = capture
            // 在后台队列打开麦克风，与下面准备识别同时进行，谁先好都不等对方；先到的音频由中转暂存。
            // 打开可能晚于松手或取消才排进队列，由采集器记住已关闭、不再打开，见 `VoiceAudioCapture.open`
            async let micOpened: Void = {
                let isOpened = try await capture.open(feeding: relay)
                timing.log(isOpened ? "mic opened" : "mic skipped, released before opening")
            }()
            let backend = try await makeBackend(locale: locale, contextualStrings: contextualStrings)
            try ensureCurrent(startGeneration)
            startedBackend = backend
            try await backend.start { [weak self] text in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == startGeneration, self.state != .idle else { return }
                    if self.transcript.isEmpty, !text.isEmpty {
                        timing.log("first partial")
                    }
                    self.transcript = text
                }
            }
            try ensureCurrent(startGeneration)
            // 麦克风还没打开也可以先接上，打开后音频直接实时送入识别
            relay.connect(to: backend)
            timing.log("recognizer ready (\(type(of: backend)))")
            try await micOpened
            try ensureCurrent(startGeneration)
            self.backend = backend
            state = .recording
        } catch {
            capture.closeInBackground()
            startedBackend?.cancel()
            // 被取消时 cancel() 已经复位，之后可能已开始新的一次识别，不能再改动共享状态
            if generation == startGeneration {
                self.capture = nil
                self.timing = nil
                VoiceAudioCapture.deactivateSession()
                state = .idle
            }
            throw error
        }
    }

    /// 松手时立即关闭麦克风，不等启动完成；启动期间已采集的音频仍在中转里，启动完成后照常补送识别。
    func stopCapture() {
        guard state == .starting || state == .recording else { return }
        timing?.log("released, started: \(state == .recording), has partial: \(!transcript.isEmpty)")
        // 关闭排在打开之后，打开还没完成时也会在打开后立即关掉
        capture?.closeInBackground()
    }

    /// 松手：停止收音并等待最终文字。
    ///
    /// - Returns: 去掉首尾空白的转写文字；没识别到且没有出错、或收尾期间被取消时为空。
    /// - Throws: 识别期间权限失效或识别服务失败且没有识别出任何文字时抛出错误。
    func stop() async throws -> String {
        guard state == .recording, let backend else { return "" }
        state = .finishing
        let stopGeneration = generation
        await capture?.close()
        do {
            let text = try await backend.finish()
            // 收尾期间被取消：cancel() 已经复位，丢弃结果
            guard generation == stopGeneration else { return "" }
            timing?.log("final result")
            let result = text.isEmpty ? transcript : text
            reset()
            return result.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            guard generation == stopGeneration else { return "" }
            if !transcript.isEmpty {
                let result = transcript
                reset()
                return result.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            reset()
            throw error
        }
    }

    /// 上滑取消或离开页面：丢弃本次识别，启动中、收尾中也立即失效。
    func cancel() {
        guard state != .idle else { return }
        generation += 1
        capture?.closeInBackground()
        backend?.cancel()
        reset()
    }

    /// 启动期间被取消时抛出 `CancellationError`。
    private func ensureCurrent(_ startGeneration: Int) throws {
        guard generation == startGeneration else { throw CancellationError() }
    }

    private func reset() {
        capture = nil
        backend = nil
        timing = nil
        state = .idle
        transcript = ""
        audioLevel = 0
        VoiceAudioCapture.deactivateSession()
        // 每个识别实现只能用一次，说完一句就为下一句预热
        if let lastPreparationKey {
            prepare(locale: lastPreparationKey.locale, contextualStrings: lastPreparationKey.contextualStrings)
        }
    }

    /// 选择识别实现：优先用预热好的；否则 iOS 26 模型已安装时用 `SpeechAnalyzer`，再否则用 `SFSpeechRecognizer`。
    ///
    /// 预热的匹配按界面语言比较；真正识别用的语言由 `VoiceSpeechLocale` 换算，例如繁体中文换成 zh-TW 或 zh-HK。
    private func makeBackend(locale: Locale, contextualStrings: [String]) async throws -> VoiceSpeechBackend {
        if let preparation, preparation.key == PreparationKey(locale: locale, contextualStrings: contextualStrings) {
            // 取走后立即作废，下一句不会拿到已经用过的识别实现
            self.preparation = nil
            // 还在加载时等它加载完，比从头再加载一份快
            if let backend = await preparation.task.value {
                return backend
            }
        }
        let recognitionLocale = await VoiceSpeechLocale.recognitionLocale(for: locale)
        if #available(iOS 26, *) {
            switch await AnalyzerSpeechBackend.availability(
                locale: recognitionLocale,
                contextualStrings: contextualStrings
            ) {
            case let .ready(backend):
                return backend
            case let .needsAssets(supportedLocale):
                installAssetsInBackground(locale: supportedLocale)
            case .unsupported:
                break
            }
        }
        guard let backend = await Self.makeLegacyBackend(
            locale: recognitionLocale,
            contextualStrings: contextualStrings
        ) else {
            throw VoiceSpeechError.unsupported
        }
        return backend
    }

    /// 在后台创建 `SFSpeechRecognizer` 识别实现，不占主线程。
    @concurrent
    private nonisolated static func makeLegacyBackend(locale: Locale, contextualStrings: [String]) async -> LegacySpeechBackend? {
        LegacySpeechBackend(locale: locale, contextualStrings: contextualStrings)
    }

    /// 在后台下载识别模型；失败时下次使用再试，本次不打扰用户。
    @available(iOS 26, *)
    private func installAssetsInBackground(locale: Locale) {
        guard assetInstallTask == nil else { return }
        assetInstallTask = Task { [weak self] in
            try? await AnalyzerSpeechBackend.installAssets(locale: locale)
            self?.assetInstallTask = nil
        }
    }
}

/// 语音识别授权请求；系统回调在后台线程，放在非隔离上下文里桥接成 async。
nonisolated enum VoiceSpeechAuthorization {
    /// 请求语音识别授权。
    ///
    /// - Returns: 用户选择后的授权状态。
    static func request() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }
}

/// 语音识别实际用的语言：一般就是界面语言；繁体中文要按设备地区换成对应口音的识别语言。
nonisolated enum VoiceSpeechLocale {
    /// 繁体中文用粤语识别的地区：香港、澳门。
    private static let cantoneseRegionIdentifiers: Set<String> = ["HK", "MO"]

    /// 按界面语言和设备地区优先尝试的识别语言，排在前面的先试；不需要换算时为空，直接用界面语言。
    ///
    /// 繁体中文在香港、澳门先试 zh-HK（粤语），再试 zh-TW（国语）；其他地区用 zh-TW。
    ///
    /// - Parameters:
    ///   - locale: App 界面语言。
    ///   - deviceRegion: 设备地区；为空时用界面语言自带的地区。
    /// - Returns: 依次尝试的识别语言。
    static func preferredLocales(for locale: Locale, deviceRegion: Locale.Region?) -> [Locale] {
        guard locale.isTraditionalChinese else { return [] }
        let taiwanMandarin = Locale(identifier: "zh-TW")
        if let region = (deviceRegion ?? locale.region)?.identifier, cantoneseRegionIdentifiers.contains(region) {
            return [Locale(identifier: "zh-HK"), taiwanMandarin]
        }
        return [taiwanMandarin]
    }

    /// 交给识别实现的语言：`preferredLocales` 里第一个系统支持的；都不支持或不需要换算时用界面语言，和以前的做法一致，
    /// 语音功能不会因为换算而变得不可用。
    ///
    /// - Parameters:
    ///   - locale: App 界面语言。
    ///   - deviceRegion: 设备地区，默认取 `AppRegion.locale.region`（系统设置，开发包可模拟别的地区）。
    /// - Returns: 实际识别用的语言。
    @concurrent static func recognitionLocale(
        for locale: Locale,
        deviceRegion: Locale.Region? = AppRegion.locale.region
    ) async -> Locale {
        for candidate in preferredLocales(for: locale, deviceRegion: deviceRegion) {
            if await isSupported(candidate) {
                return candidate
            }
        }
        return locale
    }

    /// 系统能否识别这种语言：iOS 26 的 `SpeechTranscriber` 或 `SFSpeechRecognizer` 有一个支持即可。
    @concurrent private static func isSupported(_ locale: Locale) async -> Bool {
        if #available(iOS 26, *) {
            if SpeechTranscriber.isAvailable, await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil {
                return true
            }
        }
        let identifier = locale.identifier(.bcp47)
        return SFSpeechRecognizer.supportedLocales().contains { $0.identifier(.bcp47) == identifier }
    }
}

/// 一次识别各阶段距按下开始的耗时，写入系统日志（分类 `VoiceSpeech`），只记阶段和毫秒数，不记识别文字。
nonisolated final class VoiceSpeechTiming: Sendable {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "yadoA", category: "VoiceSpeech")

    /// 开始识别的时刻。
    private let startedAt = ContinuousClock.now

    /// 记录一个阶段。
    ///
    /// - Parameter stage: 阶段名称。
    func log(_ stage: String) {
        let elapsed = ContinuousClock.now - startedAt
        let milliseconds = elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000
        Self.logger.debug("\(stage, privacy: .public): \(milliseconds, privacy: .public) ms")
    }
}
