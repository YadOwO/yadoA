import CoreHaptics
import QuartzCore

/// 成新刻度的触感，用 Core Haptics 做得细一些：
/// - 进场：竖条抬起时一下很轻的轻点；刻度依次出现时一小段由弱到强再收的细密纹理；条落定时一下柔和的「落定」。
/// - 拖动：按住时轻轻一下「抓住」；每拖过一格一下，半成最轻、整成稍重、整五成（0、5、10 成）最清脆；
///   拖得快时连着几格会自动减弱，不会变成一串嗡嗡声；拉过两端时一下低沉的「顶到头」；松手时一下很轻的回落。
/// - 用 −/+ 改成新时，按新的那一格给一下。
///
/// 设备不支持 Core Haptics 时退回系统的选择触感，只在过格时震。受设置里的触感开关控制（见 `AppHaptics`）。
final class ValuationGaugeHaptics {
    /// 设备是否支持 Core Haptics。
    private let supportsCoreHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    /// 触感引擎，刻度出现时创建，消失时停止。
    private var engine: CHHapticEngine?

    /// 上一次过格触感的时刻，用来判断拖得多快。
    private var lastDetentTime: CFTimeInterval = 0

    // MARK: - 生命周期

    /// 创建并启动引擎；设置里关了触感或设备不支持时不创建。
    func start() {
        guard supportsCoreHaptics, engine == nil, AppHaptics.isEnabled() else { return }
        do {
            let engine = try CHHapticEngine()
            engine.isAutoShutdownEnabled = true
            // 系统重置引擎（如音频服务重启）后重新启动，之后拖动仍有触感
            engine.resetHandler = { @Sendable [weak self] in
                Task { @MainActor [weak self] in
                    try? self?.engine?.start()
                }
            }
            try engine.start()
            self.engine = engine
        } catch {
            engine = nil
        }
    }

    /// 停止引擎并释放。
    func stop() {
        engine?.stop()
        engine = nil
    }

    // MARK: - 进场

    /// 进场触感，与进场弹簧（response 0.9、阻尼 0.86）在同一刻开始。
    ///
    /// 这条弹簧约 0.25 秒时刻度开始出现，约 0.55 秒刻度出齐、条基本躺平，0.73 秒停稳。
    func playIntro() {
        let rippleStart = 0.25, rippleDuration = 0.32
        play(
            [
                transient(at: 0, intensity: 0.14, sharpness: 0.2),
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.16),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.6),
                    ],
                    relativeTime: rippleStart,
                    duration: rippleDuration
                ),
                transient(at: 0.53, intensity: 0.4, sharpness: 0.25),
            ],
            curves: [
                // 刻度从左往右冒出来：纹理先起后收，像指尖划过一排细齿
                CHHapticParameterCurve(
                    parameterID: .hapticIntensityControl,
                    controlPoints: [
                        .init(relativeTime: 0, value: 0.2),
                        .init(relativeTime: rippleDuration * 0.35, value: 1),
                        .init(relativeTime: rippleDuration, value: 0.25),
                    ],
                    relativeTime: rippleStart
                ),
            ]
        )
    }

    // MARK: - 拖动

    /// 手指按上刻度。
    func grab() {
        play([transient(at: 0, intensity: 0.22, sharpness: 0.35)])
    }

    /// 经过一格。
    ///
    /// 两次过格间隔小于 50 毫秒时按速度减弱，最快时只剩一半多一点，快速划过时也是一颗一颗的细点。
    ///
    /// - Parameter detent: 这一格的轻重。
    func detent(_ detent: ValuationGaugeLayout.Detent) {
        let now = CACurrentMediaTime()
        let interval = now - lastDetentTime
        lastDetentTime = now
        let speedScale = Float(interval >= 0.05 ? 1 : 0.55 + 0.45 * max(interval, 0) / 0.05)

        guard engine != nil else {
            if !supportsCoreHaptics, AppHaptics.isEnabled() { AppHaptics.play(.selection) }
            return
        }
        let (intensity, sharpness): (Float, Float) = switch detent {
        case .half: (0.2, 0.4)
        case .whole: (0.34, 0.55)
        case .major: (0.5, 0.72)
        }
        play([transient(at: 0, intensity: intensity * speedScale, sharpness: sharpness)])
    }

    /// 拉过两端：一下低沉的「顶到头」，带一点很短的余量。
    func edge() {
        play([
            transient(at: 0, intensity: 0.55, sharpness: 0.15),
            CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.25),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.05),
                    CHHapticEventParameter(parameterID: .attackTime, value: 0),
                    CHHapticEventParameter(parameterID: .decayTime, value: 0.05),
                    CHHapticEventParameter(parameterID: .sustained, value: 0),
                ],
                relativeTime: 0,
                duration: 0.06
            ),
        ])
    }

    /// 松手：指针弹回最近一格时一下很轻的回落。
    func release() {
        play([transient(at: 0.04, intensity: 0.16, sharpness: 0.25)])
    }

    // MARK: - 工具

    /// 生成一个瞬时触感事件。
    ///
    /// - Parameters:
    ///   - time: 相对这段触感开始的时刻，单位为秒。
    ///   - intensity: 强度，0...1。
    ///   - sharpness: 锐度，0...1，越高越清脆。
    private func transient(at time: Double, intensity: Float, sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
            ],
            relativeTime: time
        )
    }

    /// 立即播放一段触感；引擎不可用或播放失败时静默跳过，触感不影响操作。
    private func play(_ events: [CHHapticEvent], curves: [CHHapticParameterCurve] = []) {
        guard let engine else { return }
        do {
            let pattern = try CHHapticPattern(events: events, parameterCurves: curves)
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            // 触感只是点缀，失败时不打断拖动
        }
    }
}
