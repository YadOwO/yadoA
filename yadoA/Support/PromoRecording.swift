import ObjectiveC
import SwiftUI
import UIKit

/// 录宣传视频用的录屏模式：把触感和触摸写进事件日志，后期据此配音效、画震动纹和手指位置。
///
/// 启动参数为 `--ui-testing-in-memory --promo-record`，通常再加 `--appstore-scene <场景>` 用演示账本和脚本回复。开启后：
/// - 每次触感（`AppHaptics`、`appHaptic` 修饰符、签到和引导的 Core Haptics 编排、按住说话开始收音的一下）和每个触摸点都记一条；
/// - 启动后约 1.5 秒全屏闪一下品红，同时记一条 `sync`，后期据此把日志对到录屏的时间上；
/// - 按住说话改用脚本识别（`PromoSpeechRecognizer`），不开麦克风；
/// - 首页的新增、修改、删除提示照常收起，不像截图时那样停住。
///
/// 日志在 App 容器的 `Library/Caches/promo-events.jsonl`，每行一个 JSON，`t` 是 Unix 秒，每次启动清空。
/// 录制流程见 `docs/promo/record.sh`。Release 构建里这些方法都是空的，不记录也不改任何行为。
enum PromoRecording {
    /// 是否在录宣传视频。Release 构建恒为 false。
    static let isEnabled: Bool = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("--ui-testing-in-memory") && arguments.contains("--promo-record")
        #else
        return false
        #endif
    }()

    /// 记一次 `AppHaptic` 触感。
    ///
    /// - Parameter haptic: 刚播放的语义触感。
    static func haptic(_ haptic: AppHaptic) {
        #if DEBUG
        PromoEventLog.write("haptic", ["name": "\(haptic)"])
        #endif
    }

    /// 记一段 Core Haptics 编排；模拟器没有触感引擎，这些编排不会真的播放，只靠这条记录让后期知道这里该有什么。
    ///
    /// - Parameters:
    ///   - name: 「类.方法」形式的名字，例如 `checkin.roll`。
    ///   - fields: 编排的参数，例如滚动步数和时长。
    static func core(_ name: String, _ fields: [String: Any] = [:]) {
        #if DEBUG
        var fields = fields
        fields["name"] = name
        PromoEventLog.write("core", fields)
        #endif
    }

    /// App 启动时调用：清空日志、开始记录触摸，并安排同步闪屏。没有开启录屏模式时什么也不做。
    static func start() {
        #if DEBUG
        guard isEnabled else { return }
        PromoEventLog.open()
        UIWindow.installPromoTouchRecording()
        PromoSyncFlash.schedule()
        #endif
    }
}

#if DEBUG

// MARK: - 事件日志

/// 录屏模式的事件日志文件，只在主线程写。
private enum PromoEventLog {
    /// 日志文件位置：App 容器的 `Library/Caches/promo-events.jsonl`，`docs/promo/record.sh` 从这里拷出来。
    static let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("promo-events.jsonl")

    /// 打开的日志文件；没有开启录屏模式时为 nil，写入直接跳过。
    private static var handle: FileHandle?

    /// 清空并打开日志文件。
    static func open() {
        guard handle == nil else { return }
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
    }

    /// 追加一行事件，时间取调用这一刻。
    ///
    /// - Parameters:
    ///   - type: 事件类型：`meta`、`sync`、`haptic`、`core`、`touch`。
    ///   - fields: 事件的其他字段。
    static func write(_ type: String, _ fields: [String: Any] = [:]) {
        guard let handle else { return }
        var object = fields
        object["t"] = Date().timeIntervalSince1970
        object["type"] = type
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        try? handle.write(contentsOf: data + Data("\n".utf8))
    }
}

// MARK: - 触摸

extension UIWindow {
    /// 是否已经换上记录触摸的 `sendEvent`，保证只交换一次。
    private static var isPromoTouchRecordingInstalled = false

    /// 把 `sendEvent(_:)` 换成先记录触摸、再照常分发的版本；App 里所有窗口（含弹窗、弹层）的触摸都会经过这里。
    fileprivate static func installPromoTouchRecording() {
        guard !isPromoTouchRecordingInstalled,
              let original = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.sendEvent(_:))),
              let recording = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.promoRecordingSendEvent(_:)))
        else { return }
        method_exchangeImplementations(original, recording)
        isPromoTouchRecordingInstalled = true
    }

    /// 交换后的 `sendEvent`：记下这个窗口上的触摸，再调原来的实现（方法已交换，这里调自己就是调原实现）。
    @objc fileprivate func promoRecordingSendEvent(_ event: UIEvent) {
        PromoTouchLog.record(event, in: self)
        promoRecordingSendEvent(event)
    }
}

/// 把触摸写成事件：按下、移动、抬起，坐标是屏幕上的点（pt）。
private enum PromoTouchLog {
    /// 每个还没抬起的触摸对应的编号，后期据此把同一根手指的点连成轨迹。
    private static var ids: [ObjectIdentifier: Int] = [:]

    /// 上一个分出去的编号。
    private static var lastID = 0

    /// 记下一次事件里属于这个窗口的触摸；静止不动的触摸不记。
    ///
    /// - Parameters:
    ///   - event: 窗口收到的事件。
    ///   - window: 收到事件的窗口。
    static func record(_ event: UIEvent, in window: UIWindow) {
        guard event.type == .touches, let touches = event.allTouches else { return }
        for touch in touches where touch.window === window {
            let phase: String
            switch touch.phase {
            case .began: phase = "began"
            case .moved: phase = "moved"
            case .ended, .cancelled: phase = "ended"
            default: continue
            }
            let key = ObjectIdentifier(touch)
            let id: Int
            if let existing = ids[key] {
                id = existing
            } else {
                lastID += 1
                id = lastID
                ids[key] = id
            }
            let point = window.convert(touch.location(in: window), to: window.screen.coordinateSpace)
            PromoEventLog.write("touch", [
                "phase": phase,
                "id": id,
                "x": (point.x * 10).rounded() / 10,
                "y": (point.y * 10).rounded() / 10
            ])
            if phase == "ended" { ids[key] = nil }
        }
    }
}

// MARK: - 同步闪屏

/// 启动后在所有窗口之上全屏闪一下品红，同时记一条 `sync` 和屏幕尺寸，后期在录屏里找到这一帧就能对齐日志。
///
/// 默认在 App 窗口出来 1.5 秒后闪；一启动就有动画的场景（首次引导）用启动参数 `-promoSyncDelay 0` 改成窗口一出来就闪，
/// 免得闪屏盖住开头的动画。
private enum PromoSyncFlash {
    /// 闪屏用的窗口；闪完就收起。
    private static var window: UIWindow?

    /// 等 App 的窗口出来以后闪一下。
    static func schedule() {
        // 启动参数 `-promoSyncDelay 0` 进到 UserDefaults 里是字符串
        let delay = UserDefaults.standard.string(forKey: "promoSyncDelay").flatMap(Double.init) ?? 1.5
        Task { @MainActor in
            // 等场景连上并有窗口，最多等 10 秒
            var scene: UIWindowScene?
            for _ in 0..<200 {
                scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .first { !$0.windows.isEmpty }
                if scene != nil { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard let scene else { return }
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            let flash = UIWindow(windowScene: scene)
            flash.windowLevel = .alert + 10
            flash.isUserInteractionEnabled = false
            let controller = UIViewController()
            controller.view.backgroundColor = UIColor(red: 1, green: 0, blue: 1, alpha: 1)
            flash.rootViewController = controller
            flash.isHidden = false
            window = flash
            // 立刻提交这一帧，让日志时间尽量贴近画面出现的时刻
            CATransaction.flush()
            let screen = scene.screen
            PromoEventLog.write("meta", [
                "width": screen.bounds.width,
                "height": screen.bounds.height,
                "scale": screen.scale
            ])
            PromoEventLog.write("sync")
            try? await Task.sleep(for: .milliseconds(250))
            flash.isHidden = true
            window = nil
        }
    }
}

// MARK: - 脚本识别

/// 录屏时代替系统语音识别：按住后像真人说话一样一段段出字，松手返回整句；不开麦克风，不需要权限。
///
/// 那句话由 `AppStoreScreenshotFixture.voiceSentence` 按演示数据的语言给出，脚本回复（`makeAPI()`）照着它记账。
@MainActor
@Observable
final class PromoSpeechRecognizer: VoiceSpeechRecognizing {
    private(set) var state = VoiceSpeechRecognizer.State.idle
    private(set) var transcript = ""
    private(set) var audioLevel: Float = 0

    /// 正在出字的任务；松手或取消时停掉。
    @ObservationIgnored private var streaming: Task<Void, Never>?

    /// 识别结果，也就是演示要说的那句话。
    private var sentence: String { AppStoreScreenshotFixture.voiceSentence }

    func prepare(locale: Locale, contextualStrings: [String]) {}

    func start(locale: Locale, contextualStrings: [String]) async throws {
        guard state == .idle else { return }
        state = .recording
        transcript = ""
        let pieces = Self.pieces(of: sentence)
        streaming = Task { [weak self] in
            // 开口前停一下
            try? await Task.sleep(for: .milliseconds(300))
            var shown = ""
            for piece in pieces {
                guard !Task.isCancelled, let self else { return }
                shown += piece
                self.transcript = shown
                // 音量随每个词起伏，波形才像在说话
                self.audioLevel = Float.random(in: 0.45...0.9)
                try? await Task.sleep(for: .milliseconds(Self.isPause(piece) ? 260 : 130))
                self.audioLevel = Float.random(in: 0.15...0.35)
            }
            self?.audioLevel = 0
        }
    }

    func stopCapture() {
        audioLevel = 0
    }

    func stop() async throws -> String {
        streaming?.cancel()
        streaming = nil
        state = .finishing
        transcript = sentence
        audioLevel = 0
        try? await Task.sleep(for: .milliseconds(150))
        state = .idle
        return sentence
    }

    func cancel() {
        streaming?.cancel()
        streaming = nil
        state = .idle
        transcript = ""
        audioLevel = 0
    }

    /// 把一句话切成识别时一段段冒出来的样子：有空格的按词，汉字两个一段，标点跟着前一段。
    ///
    /// - Parameter sentence: 整句话。
    /// - Returns: 依次出现的片段，拼起来就是整句。
    private static func pieces(of sentence: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        for character in sentence {
            current.append(character)
            // 单独一个空格不成段，并到下一段开头；撇号是单词的一部分
            let isBreak = (character == " " && current.count > 1)
                || (character.isPunctuation && character != "'" && character != "’")
            let isWideRun = current.count >= 2 && !current.contains(where: { $0.isASCII })
            if isBreak || isWideRun {
                pieces.append(current)
                current = ""
            }
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }

    /// 片段以标点结尾时多停一会儿，像说话换气。
    private static func isPause(_ piece: String) -> Bool {
        piece.last.map { $0.isPunctuation } ?? false
    }
}

#endif
