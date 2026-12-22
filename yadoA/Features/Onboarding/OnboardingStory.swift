import Observation
import QuartzCore
import SwiftUI

/// 引导的舞台尺寸：每一幕都按这块画布摆放，屏幕放不下时整体等比缩小，宽屏上略放大、居中。
nonisolated enum OnboardingStageMetrics {
    /// 画布大小；上沿紧贴标题下方。
    static let size = CGSize(width: 393, height: 620)

    /// 画布的坐标空间名，视图用它报告自己在画布里的位置。
    static let coordinateSpace = "onboarding-stage"

    /// 画布在给定区域里的缩放比例；宽屏上最多放大到 1.25 倍，免得字和线显得粗笨。
    static func scale(in available: CGSize) -> CGFloat {
        min(available.width / size.width, available.height / size.height, 1.25)
    }
}

// MARK: - 墨线

/// 墨线上的一个点：位置和这里的笔画粗细。
nonisolated struct OnboardingInkPoint: Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double

    /// 两点之间按比例取中间值。
    static func mix(_ from: Self, _ to: Self, _ amount: Double) -> Self {
        Self(
            x: from.x + (to.x - from.x) * amount,
            y: from.y + (to.y - from.y) * amount,
            width: from.width + (to.width - from.width) * amount
        )
    }
}

/// 把手绘图形变成墨线的点：所有形状取一样多的点，逐点对应，才能从一种形状变成另一种。
nonisolated enum OnboardingInkGeometry {
    /// 分成多少段；是 11 的倍数，一年 12 个月的折点正好落在点上。
    static let segments = 165

    /// 沿路径等距取点。
    ///
    /// - Parameters:
    ///   - path: `HandDrawnBox`、`HandDrawnRule` 等在画布坐标里的路径，只取第一笔。
    ///   - width: 笔画粗细。
    static func points(along path: Path, width: Double) -> [OnboardingInkPoint] {
        let vertices = flatten(path)
        guard let first = vertices.first else { return [] }
        var lengths: [Double] = [0]
        for index in vertices.indices.dropFirst() {
            let previous = vertices[index - 1]
            lengths.append(lengths[index - 1] + hypot(vertices[index].x - previous.x, vertices[index].y - previous.y))
        }
        let total = lengths.last ?? 0
        guard total > 0 else {
            return (0...segments).map { _ in OnboardingInkPoint(x: first.x, y: first.y, width: width) }
        }
        var cursor = 1
        return (0...segments).map { index in
            let distance = total * Double(index) / Double(segments)
            while cursor < vertices.count - 1, lengths[cursor] < distance { cursor += 1 }
            let start = vertices[cursor - 1], end = vertices[cursor]
            let span = lengths[cursor] - lengths[cursor - 1]
            let part = span > 0 ? min(max((distance - lengths[cursor - 1]) / span, 0), 1) : 0
            return OnboardingInkPoint(
                x: start.x + (end.x - start.x) * part,
                y: start.y + (end.y - start.y) * part,
                width: width * pressure(at: index)
            )
        }
    }

    /// 笔压：沿线粗细略有变化，看起来是手写的。
    static func pressure(at index: Int) -> Double {
        let position = Double(index)
        return 0.95 + 0.1 * sin(position * 0.093 + 1.7) + 0.06 * sin(position * 0.212 + 4.1)
    }

    /// 把曲线拆成短直线。
    private static func flatten(_ path: Path) -> [CGPoint] {
        var result: [CGPoint] = []
        var isFinished = false
        path.forEach { element in
            guard !isFinished else { return }
            switch element {
            case let .move(point):
                // 只要第一笔
                if result.isEmpty { result.append(point) } else { isFinished = true }
            case let .line(point):
                result.append(point)
            case let .quadCurve(end, control):
                guard let start = result.last else { return }
                for step in 1...12 {
                    let t = CGFloat(step) / 12, u = 1 - t
                    result.append(CGPoint(
                        x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
                        y: u * u * start.y + 2 * u * t * control.y + t * t * end.y
                    ))
                }
            case let .curve(end, control1, control2):
                guard let start = result.last else { return }
                for step in 1...16 {
                    let t = CGFloat(step) / 16, u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                    result.append(CGPoint(
                        x: a * start.x + b * control1.x + c * control2.x + d * end.x,
                        y: a * start.y + b * control1.y + c * control2.y + d * end.y
                    ))
                }
            case .closeSubpath:
                // 手绘框的最后一角靠合拢画出来
                if let first = result.first { result.append(first) }
                isFinished = true
            }
        }
        return result
    }
}

/// 某一时刻要画的墨线、豆子和折点，都在画布坐标里。
nonisolated struct OnboardingInkFrame: Sendable {
    var line: [OnboardingInkPoint] = []
    var lineOpacity: Double = 1
    /// 折线上已经走过的月份。
    var dots: [CGPoint] = []
    var bean = CGPoint(x: 0, y: -400)
    var beanRadius: Double = 0
    /// 豆子落定时压扁的程度，正数压扁、负数拉长。
    var beanSquash: Double = 0
}

// MARK: - 时间轴

/// 引导的时间轴：墨线和豆子此刻在哪、放到第几秒、有没有按住暂停。
///
/// 墨线和豆子都写成「故事时间」的函数，每一帧现算；按住屏幕或 App 退到后台时故事时间停住，画面和流程一起停。
/// 开启「减弱动态效果」时所有变化直接到位，由用户点「继续」往下走。
@MainActor
@Observable
final class OnboardingStory {
    /// 是否直接到位、不播动画。
    @ObservationIgnored var isStill = false

    /// 画面是否还在动；最后一幕画完后停下来，不再逐帧重画。
    private(set) var isMoving = true

    /// 豆子按住麦克风时叠在豆子上的声波图标位置；没按住时为 nil。
    var pressedMic: CGPoint?

    /// 一年那一幕折线区域在画布里的位置，和卡片上的横格对齐。
    @ObservationIgnored var plotFrame: CGRect = .zero

    /// 一年那一幕选中的月份，0 是一月。
    private(set) var month = 0

    /// 折线是否已经画完，可以拖豆子看每个月。
    private(set) var canScrub = false

    /// 最早什么时候可以换到下一幕；拖完豆子重新计时。
    @ObservationIgnored private var holdUntil: Double = 0

    /// 手指是否正拖着豆子；拖着时不换幕。
    @ObservationIgnored private var isScrubbing = false

    @ObservationIgnored private var elapsed: Double = 0
    @ObservationIgnored private var resumedAt: Double? = CACurrentMediaTime()

    @ObservationIgnored private var lineAt: (Double) -> [OnboardingInkPoint] = { _ in [] }
    @ObservationIgnored private var opacityAt: (Double) -> Double = { _ in 1 }
    @ObservationIgnored private var beanAt: (Double) -> (center: CGPoint, radius: Double) = { _ in (CGPoint(x: 0, y: -400), 0) }
    @ObservationIgnored private var squash: (start: Double, amount: Double)?
    @ObservationIgnored private var ripples: [(start: Double, x: Double, amount: Double)] = []
    @ObservationIgnored private var dotsAt: (Double) -> [CGPoint] = { _ in [] }

    // MARK: 时间

    /// 故事走到第几秒；暂停时不走。
    var now: Double {
        elapsed + (resumedAt.map { CACurrentMediaTime() - $0 } ?? 0)
    }

    /// 暂停或继续。
    func setPaused(_ isPaused: Bool) {
        if isPaused, let start = resumedAt {
            elapsed += CACurrentMediaTime() - start
            resumedAt = nil
        } else if !isPaused, resumedAt == nil {
            resumedAt = CACurrentMediaTime()
        }
    }

    /// 等故事往前走一段时间，暂停期间不算；换幕时抛出取消。
    ///
    /// - Parameter seconds: 等多久；减弱动态效果时不等。
    func wait(_ seconds: Double) async throws {
        try Task.checkCancellation()
        guard !isStill else { return }
        try await wait(until: now + seconds)
    }

    private func wait(until target: Double) async throws {
        while true {
            let remaining = target - now
            guard remaining > 0 else { return }
            // 暂停时时间不走，隔一小会儿再看一次
            let step = resumedAt == nil ? 0.05 : min(remaining, 0.1)
            try await Task.sleep(for: .seconds(step), tolerance: .milliseconds(1))
        }
    }

    /// 停一会儿让人看清，再换到下一幕；期间拖过豆子就重新计时。
    func hold(_ seconds: Double) async throws {
        holdUntil = now + seconds
        isScrubbing = false
        while isScrubbing || now < holdUntil {
            try await wait(until: now + 0.05)
        }
    }

    // MARK: 墨线

    /// 把线直接摆成某个形状。
    func setLine(_ points: [OnboardingInkPoint]) {
        isMoving = true
        lineAt = { _ in points }
    }

    /// 从现在的样子变成另一个形状；`stagger` 越大，越像从起笔处一路带过去。
    ///
    /// - Returns: 变化用时，单位为秒。
    @discardableResult
    func morph(to target: [OnboardingInkPoint], duration: Double, stagger: Double = 0.25) -> Double {
        isMoving = true
        guard !isStill else {
            lineAt = { _ in target }
            return 0
        }
        let start = now
        let origin = lineAt(start)
        guard origin.count == target.count else {
            lineAt = { _ in target }
            return 0
        }
        lineAt = { time in
            let progress = min(max((time - start) / duration, 0), 1)
            guard progress < 1 else { return target }
            return target.indices.map { index in
                let delay = stagger * Double(index) / Double(target.count - 1)
                let local = min(max(progress * (1 + stagger) - delay, 0), 1)
                return .mix(origin[index], target[index], Self.easeInOut(local))
            }
        }
        return duration
    }

    /// 线的显隐；手机轮廓交给截图记账演示自己画时把线藏起来，免得描两遍。
    func fadeLine(to opacity: Double, duration: Double) {
        let start = now
        let origin = opacityAt(start)
        guard !isStill else {
            opacityAt = { _ in opacity }
            return
        }
        opacityAt = { time in
            origin + (opacity - origin) * min(max((time - start) / duration, 0), 1)
        }
    }

    /// 说话时线变成声波：中间高、两头平，随着说话起伏，说完收平。
    func speak(duration: Double) {
        guard !isStill else { return }
        isMoving = true
        let start = now
        let base = lineAt(start)
        lineAt = { time in
            let elapsed = time - start
            guard elapsed < duration else { return base }
            let level = pow(sin(.pi * elapsed / duration), 0.5)
                * (38 + 18 * sin(elapsed * 11) + 10 * sin(elapsed * 23))
            return base.indices.map { index in
                var point = base[index]
                let position = Double(index)
                let envelope = pow(sin(.pi * position / Double(base.count - 1)), 1.6)
                point.y += level * envelope * sin(position * 0.42 + elapsed * 12)
                    * (0.65 + 0.35 * sin(position * 0.11 - elapsed * 5))
                return point
            }
        }
    }

    // MARK: 豆子

    /// 把豆子直接摆在某处，不播动画；中途退出后回来时从地面上接着走。
    func placeBean(at center: CGPoint, radius: Double) {
        beanAt = { _ in (center, radius) }
    }

    /// 豆子跳到另一处，大小跟着变，到位时压扁一下；停在半空时把 `squash` 调小，免得像撞在什么东西上。
    ///
    /// - Returns: 用时，单位为秒。
    @discardableResult
    func hop(
        to center: CGPoint, radius: Double, height: Double, duration: Double, squash: Double = 1, ripple: Double = 0
    ) -> Double {
        isMoving = true
        guard !isStill else {
            beanAt = { _ in (center, radius) }
            return 0
        }
        let start = now
        let origin = beanAt(start)
        beanAt = { time in
            let progress = min(max((time - start) / duration, 0), 1)
            let eased = progress < 0.5 ? 2 * progress * progress : 1 - pow(-2 * progress + 2, 2) / 2
            return (
                CGPoint(
                    x: origin.center.x + (center.x - origin.center.x) * eased,
                    y: origin.center.y + (center.y - origin.center.y) * progress - 4 * height * progress * (1 - progress)
                ),
                origin.radius + (radius - origin.radius) * eased
            )
        }
        land(at: start + duration, x: center.x, squash: squash, ripple: ripple)
        return duration
    }

    /// 豆子从屏幕上方落到地面上，弹两下停住；每次着地线都像弦一样颤一下。
    ///
    /// - Returns: 每次着地距开始落下多久，单位为秒。
    func drop(to center: CGPoint, radius: Double, from top: Double) -> [Double] {
        isMoving = true
        guard !isStill else {
            beanAt = { _ in (center, radius) }
            return []
        }
        let start = now
        let fall = 0.56, bounces: [(height: Double, duration: Double)] = [(80, 0.42), (20, 0.22)]
        beanAt = { time in
            var elapsed = time - start
            if elapsed < fall {
                let progress = max(elapsed, 0) / fall
                return (CGPoint(x: center.x, y: top + (center.y - top) * progress * progress), radius)
            }
            elapsed -= fall
            for bounce in bounces {
                if elapsed < bounce.duration {
                    let progress = elapsed / bounce.duration
                    return (CGPoint(x: center.x, y: center.y - 4 * bounce.height * progress * (1 - progress)), radius)
                }
                elapsed -= bounce.duration
            }
            return (center, radius)
        }
        let landings = [fall, fall + bounces[0].duration, fall + bounces[0].duration + bounces[1].duration]
        for (landing, amount) in zip(landings, [13.0, 6, 2.5]) {
            ripples.append((start + landing, center.x, amount))
        }
        squash = (start + fall, 1.2)
        return landings
    }

    private func land(at time: Double, x: Double, squash amount: Double, ripple: Double) {
        squash = (time, amount)
        if ripple > 0 {
            ripples.append((time, x, ripple))
        }
    }

    // MARK: 一年

    /// 折线沿着月份往前长，豆子走在最前面。
    ///
    /// - Parameters:
    ///   - values: 每个月的数值，换算成 0...1 的高度。
    ///   - duration: 从一月走到十二月用多久。
    func growYear(values: [Double], duration: Double) {
        isMoving = true
        month = 0
        canScrub = false
        let frame = plotFrame
        let start = now
        let isStill = isStill
        let progressAt: (Double) -> Double = { time in
            isStill ? 1 : min(max((time - start) / duration, 0), 1)
        }
        lineAt = { time in
            let progress = progressAt(time)
            return (0...OnboardingInkGeometry.segments).map { index in
                let point = Self.yearPoint(
                    at: min(Double(index) / Double(OnboardingInkGeometry.segments), progress), values: values, in: frame
                )
                return OnboardingInkPoint(x: point.x, y: point.y, width: 2)
            }
        }
        dotsAt = { time in
            let progress = progressAt(time)
            return values.indices.compactMap { index in
                let position = Double(index) / Double(values.count - 1)
                return position <= progress + 0.001 ? Self.yearPoint(at: position, values: values, in: frame) : nil
            }
        }
        beanAt = { time in (Self.yearPoint(at: progressAt(time), values: values, in: frame), 6) }
    }

    /// 走到某个月，卡片上的数字跟着换。
    func reach(month: Int) {
        self.month = month
    }

    /// 折线画完，可以拖了。
    func finishYear() {
        canScrub = true
    }

    /// 拖到画布上的某个横坐标：豆子移到最近的月份。
    ///
    /// - Returns: 月份是否变了。
    func scrub(toX x: CGFloat, values: [Double]) -> Bool {
        guard canScrub, plotFrame.width > 0 else { return false }
        isScrubbing = true
        let last = Double(values.count - 1)
        let next = Int((min(max(Double((x - plotFrame.minX) / plotFrame.width), 0), 1) * last).rounded())
        guard next != month else { return false }
        let from = Double(month) / last, to = Double(next) / last
        let start = now, frame = plotFrame, duration = isStill ? 0.001 : 0.16
        month = next
        beanAt = { time in
            let progress = Self.easeInOut(min(max((time - start) / duration, 0), 1))
            return (Self.yearPoint(at: from + (to - from) * progress, values: values, in: frame), 6)
        }
        return true
    }

    /// 松手：停 2.6 秒让人看清这个月，再往下放。
    func endScrub() {
        guard isScrubbing else { return }
        isScrubbing = false
        holdUntil = now + 2.6
    }

    /// 离开这一幕：折点收起来，折线留给下一幕接着变。
    func leaveYear() {
        let points = lineAt(now)
        lineAt = { _ in points }
        dotsAt = { _ in [] }
        canScrub = false
    }

    /// 折线上某处的坐标；月份之间是直线，和图表页一样。
    private nonisolated static func yearPoint(at progress: Double, values: [Double], in frame: CGRect) -> CGPoint {
        let position = min(max(progress, 0), 1) * Double(values.count - 1)
        let index = min(Int(position), values.count - 2)
        let value = values[index] + (values[index + 1] - values[index]) * (position - Double(index))
        return CGPoint(x: frame.minX + frame.width * progress, y: frame.maxY - frame.height * value)
    }

    // MARK: 取一帧

    /// 画完了，停止逐帧重画。
    func settle() {
        isMoving = false
    }

    /// 此刻要画的样子。
    func frame() -> OnboardingInkFrame {
        let time = now
        ripples.removeAll { time - $0.start > 1.8 }
        var line = lineAt(time)
        for ripple in ripples where time >= ripple.start {
            let elapsed = time - ripple.start
            for index in line.indices {
                let distance = line[index].x - ripple.x
                line[index].y += ripple.amount * exp(-3.6 * elapsed)
                    * cos(elapsed * 26 - abs(distance) * 0.03)
                    * exp(-pow(distance / (70 + 320 * elapsed), 2))
            }
        }
        let bean = beanAt(time)
        var beanSquash = 0.0
        if let squash, time >= squash.start, time - squash.start < 0.52 {
            let progress = (time - squash.start) / 0.52
            beanSquash = squash.amount * exp(-5 * progress) * cos(progress * 15) * 0.32
        }
        return OnboardingInkFrame(
            line: line, lineOpacity: opacityAt(time), dots: dotsAt(time),
            bean: bean.center, beanRadius: bean.radius, beanSquash: isStill ? 0 : beanSquash
        )
    }

    private nonisolated static func easeInOut(_ value: Double) -> Double {
        value < 0.5 ? 4 * value * value * value : 1 - pow(-2 * value + 2, 3) / 2
    }
}

// MARK: - 画布

/// 画墨线、折点和豆子的一层，铺满整张纸：线可以画出舞台，宽屏上地面照样从左到右。
struct OnboardingInkCanvas: View {
    /// 时间轴。
    let story: OnboardingStory

    /// 舞台左上角在这一层里的位置。
    let origin: CGPoint

    /// 舞台的缩放比例。
    let scale: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !story.isMoving)) { timeline in
            // 先在主线程算好这一帧，画布闭包里只画
            let frame = story.frame(), beanColor = Color(.ledgerRed)
            Canvas { context, _ in
                _ = timeline.date
                Self.draw(frame, in: &context, origin: origin, scale: scale, beanColor: beanColor)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private nonisolated static func draw(
        _ frame: OnboardingInkFrame, in context: inout GraphicsContext, origin: CGPoint, scale: CGFloat, beanColor: Color
    ) {
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: scale, y: scale)

        if frame.lineOpacity > 0 {
            var ink = context
            ink.opacity = frame.lineOpacity
            ink.fill(outline(of: frame.line), with: .color(.primary))
            for dot in frame.dots {
                ink.fill(Path(ellipseIn: CGRect(x: dot.x - 2.3, y: dot.y - 2.3, width: 4.6, height: 4.6)), with: .color(.primary))
            }
        }
        if frame.beanRadius > 0 {
            let halfWidth = frame.beanRadius * (1 + frame.beanSquash)
            let halfHeight = frame.beanRadius * (1 - frame.beanSquash)
            // 压扁时底边不动
            let bottom = frame.bean.y + frame.beanRadius
            context.fill(
                Path(ellipseIn: CGRect(
                    x: frame.bean.x - halfWidth, y: bottom - halfHeight * 2, width: halfWidth * 2, height: halfHeight * 2
                )),
                with: .color(beanColor)
            )
        }
    }

    /// 把一串有粗细的点连成一笔：沿法线往两边各让出半个线宽。
    private nonisolated static func outline(of points: [OnboardingInkPoint]) -> Path {
        var left: [CGPoint] = [], right: [CGPoint] = []
        for index in points.indices {
            let before = points[max(index - 1, 0)], after = points[min(index + 1, points.count - 1)]
            let dx = after.x - before.x, dy = after.y - before.y
            let length = hypot(dx, dy)
            // 还没长出来的部分都挤在同一处，跳过
            guard length > 0.001 else { continue }
            let half = points[index].width / 2
            left.append(CGPoint(x: points[index].x - dy / length * half, y: points[index].y + dx / length * half))
            right.append(CGPoint(x: points[index].x + dy / length * half, y: points[index].y - dx / length * half))
        }
        var path = Path()
        guard left.count > 1 else { return path }
        path.addLines(left + right.reversed())
        path.closeSubpath()
        return path
    }
}
