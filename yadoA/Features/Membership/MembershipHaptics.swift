import CoreHaptics
import SwiftUI

/// 会员页和开通仪式的触感，用 Core Haptics 编排，每一下都跟着画面里实际发生的事：
///
/// - 会员页进场：写 A 时一段很淡的笔触，红勾落定时清脆一下；
/// - 开通仪式：会员证升起时一阵轻涌，写名字时笔触，印悬在半空时渐强地蓄力，盖下去沉沉压实再轻轻一回弹，
///   点数往上数时细碎地一格格轻点、越数越慢，解锁的几项依次打勾；
/// - 轻点（切档位、轮播换一项）和按下「收下」各一下。
///
/// 设备不支持 Core Haptics 时，单下的退回系统触感，连续的（笔触、轻涌、蓄力、数数）直接不震。
/// 受设置里的触感开关控制（见 `AppHaptics`）。
final class MembershipHaptics {
    /// 设备是否支持 Core Haptics。
    private let supportsCoreHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    /// 触感引擎，会员页出现时创建，消失时停止。
    private var engine: CHHapticEngine?

    /// 创建并启动引擎；设置里关了触感或设备不支持时不创建。
    func start() {
        guard supportsCoreHaptics, engine == nil, AppHaptics.isEnabled() else { return }
        do {
            let engine = try CHHapticEngine()
            engine.isAutoShutdownEnabled = true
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

    // MARK: - 会员页

    /// 轻点：切换档位、轮播换一项。
    func light() {
        guard engine != nil else {
            AppHaptics.play(.selection)
            return
        }
        play([Self.transient(intensity: 0.32, sharpness: 0.5)])
    }

    /// 写字的笔触：一段很淡的连续震动，起笔稍重、收笔变轻，像笔尖擦过纸面。
    ///
    /// - Parameter duration: 这一笔写多久（秒）。
    func pen(duration: TimeInterval) {
        play(
            [Self.continuous(intensity: 0.16, sharpness: 0.32, duration: duration)],
            curves: [Self.intensityCurve([(0, 0.4), (duration * 0.2, 1), (duration * 0.75, 0.7), (duration, 0)])]
        )
    }

    /// A 写完、红勾落定：清脆的一下，不重，只是「写好了」。
    func settle() {
        guard engine != nil else {
            AppHaptics.play(.commit)
            return
        }
        play([Self.transient(intensity: 0.55, sharpness: 0.62)])
    }

    // MARK: - 开通仪式

    /// 会员证升起：由弱到强再散去的一阵轻涌，像一张纸被托上来。
    ///
    /// - Parameter duration: 升起用多久（秒）。
    func swell(duration: TimeInterval) {
        guard engine != nil else {
            AppHaptics.play(.press)
            return
        }
        play(
            [Self.continuous(intensity: 0.3, sharpness: 0.12, duration: duration)],
            curves: [Self.intensityCurve([(0, 0), (duration * 0.4, 1), (duration, 0)])]
        )
    }

    /// 印悬在纸上方蓄力：一段低沉的震动慢慢变强，在落下前一刻停住。
    ///
    /// - Parameter duration: 悬停多久（秒）。
    func charge(duration: TimeInterval) {
        play(
            [Self.continuous(intensity: 0.24, sharpness: 0.06, duration: duration)],
            curves: [Self.intensityCurve([(0, 0.1), (duration * 0.85, 1), (duration, 0.6)])]
        )
    }

    /// 盖印：沉沉压实的一下，带一小段印泥吃进纸里的余震，再轻轻一回弹。整场仪式里最重的一下。
    func stamp() {
        guard engine != nil else {
            AppHaptics.play(.landing)
            return
        }
        play(
            [
                Self.transient(intensity: 1, sharpness: 0.3),
                Self.continuous(intensity: 0.5, sharpness: 0.08, duration: 0.16),
                Self.transient(intensity: 0.3, sharpness: 0.2, at: 0.1),
            ],
            curves: [Self.intensityCurve([(0, 1), (0.16, 0)])]
        )
    }

    /// 点数往上数：一格格细碎的轻点，时间点跟着数字的缓动（ease-out cubic）走，越数越慢、越来越实。
    ///
    /// - Parameters:
    ///   - duration: 数完用多久（秒），要和数字动画一致。
    ///   - steps: 一共点几下。
    func count(duration: TimeInterval, steps: Int) {
        guard steps > 0 else { return }
        let events = (1 ... steps).map { step in
            let progress = Double(step) / Double(steps)
            // 缓动 1 - (1 - t)³ 走到第 step 格的时刻
            let time = duration * (1 - pow(1 - progress, 1.0 / 3.0))
            return Self.transient(intensity: Float(0.14 + 0.16 * progress), sharpness: 0.7, at: time)
        }
        play(events)
    }

    /// 解锁的一项打勾：比轻点再轻一点，几项连着打下来不吵。
    func tick() {
        guard engine != nil else {
            AppHaptics.play(.selection)
            return
        }
        play([Self.transient(intensity: 0.26, sharpness: 0.55)])
    }

    /// 按下「收下」：柔和的一下。
    func press() {
        guard engine != nil else {
            AppHaptics.play(.press)
            return
        }
        play([Self.transient(intensity: 0.42, sharpness: 0.2)])
    }

    // MARK: - 私有

    /// 立即播放一组事件；引擎不可用或播放失败时静默跳过（触感只是点缀）。
    ///
    /// - Parameters:
    ///   - events: 事件。
    ///   - curves: 参数曲线。
    private func play(_ events: [CHHapticEvent], curves: [CHHapticParameterCurve] = []) {
        guard let engine else { return }
        do {
            let pattern = try CHHapticPattern(events: events, parameterCurves: curves)
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            // 触感只是点缀
        }
    }

    /// 单下的瞬时震动。
    private static func transient(intensity: Float, sharpness: Float, at time: TimeInterval = 0) -> CHHapticEvent {
        CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
            ],
            relativeTime: time
        )
    }

    /// 一段连续震动。
    private static func continuous(intensity: Float, sharpness: Float, duration: TimeInterval) -> CHHapticEvent {
        CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
            ],
            relativeTime: 0,
            duration: duration
        )
    }

    /// 强度随时间变化的曲线（乘在事件强度上）。
    ///
    /// - Parameter points: （时刻，倍数）。
    private static func intensityCurve(_ points: [(TimeInterval, Float)]) -> CHHapticParameterCurve {
        CHHapticParameterCurve(
            parameterID: .hapticIntensityControl,
            controlPoints: points.map { CHHapticParameterCurve.ControlPoint(relativeTime: $0.0, value: $0.1) },
            relativeTime: 0
        )
    }
}
