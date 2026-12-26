import SwiftUI

/// 入场动画的场地：整页多大、DeepSeek 卡片在哪、卡片里的水面和鲸鱼停在哪。
nonisolated struct DeepSeekEntranceStage: Equatable {
    /// 整页大小，包括导航栏和底部安全区。
    let size: CGSize

    /// 卡片在整页里的位置。
    let card: CGRect

    /// 卡片里的水面和鲸鱼。
    let sea: InkSeaLayout

    /// 平时水面在整页里的高度。
    var restLevel: CGFloat { card.minY + sea.restLevel }

    /// 鲸鱼的原位（画板中心）。
    var home: CGPoint { CGPoint(x: card.minX + sea.whale.midX, y: card.minY + sea.whale.midY) }
}

/// 入场动画某一刻的样子。只有数据，画法见 `DeepSeekEntranceOverlay`。
nonisolated struct DeepSeekEntranceFrame: Equatable {
    /// 时刻（秒），也是浪走到哪了。
    var time: Double

    /// 水面在整页里的高度。
    var level: CGFloat

    /// 浪高的倍数。
    var amplitude: CGFloat

    /// 海收进卡片多少：0 是铺满整页，1 是正好装进卡片。
    var gather: CGFloat

    /// 鲸鱼的姿势。
    var whale: InkWhalePose

    /// 鲸鱼从深处浮现了多少：0 是还看不见。
    var whaleOpacity: Double

    /// 空中的水滴，整页坐标。
    var drops: [InkSeaFrame.Drop]
}

/// 入场动画的剧本：给一个时刻，得到一帧。
///
/// 整页先是一片墨海，鲸鱼从深处冲上来，越来越大；海水往下退，露出一行行字，鲸鱼破水腾空，翻一道弧扎回水里；
/// 整片海跟着收进 DeepSeek 卡片，鲸鱼再从卡片里浮上来，最后「会员专属」像盖章一样落下。
/// 时刻和数值都照样稿 `docs/prototypes/2026-12-23-deepseek-entrance.html` 的方案 A。
nonisolated enum DeepSeekEntranceScript {
    /// 各个动作的时刻（秒）。0 是页面基本推到位的时候。
    nonisolated enum Timeline {
        /// 页面刚开始推进来。
        static let start: Double = -0.35

        /// 鲸鱼扎回水里，溅起水花。
        static let splash: Double = 1.5

        /// 鲸鱼整条沉到卡片底边以下，换到左下角准备浮上来。
        static let submerged: Double = 1.9

        /// 盖下「会员专属」。
        static let sealed: Double = 2.42

        /// 演完，交给卡片自己的动画。
        static let end: Double = 2.95
    }

    /// 海水往下退的快慢。
    private static let drainCurve = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.5, y: 0), endControlPoint: UnitPoint(x: 0.2, y: 1)
    )

    /// 海收进卡片的快慢。
    private static let gatherCurve = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.62, y: 0), endControlPoint: UnitPoint(x: 0.16, y: 1)
    )

    /// 算出某一刻的样子。
    ///
    /// - Parameters:
    ///   - time: 时刻（秒）。
    ///   - stage: 场地。
    static func frame(at time: Double, on stage: DeepSeekEntranceStage) -> DeepSeekEntranceFrame {
        let amplitude = Self.amplitude(at: time)
        return DeepSeekEntranceFrame(
            time: time,
            level: Self.level(at: time, on: stage),
            amplitude: amplitude,
            gather: progress(time, from: 1.3, duration: 0.82, curve: gatherCurve),
            whale: time < Timeline.submerged
                ? leaping(at: time, on: stage)
                : returning(at: time, amplitude: amplitude, on: stage),
            whaleOpacity: smooth((time + 0.3) / 0.75),
            drops: drops(at: time, on: stage)
        )
    }

    /// 演完那一刻，鲸鱼离原位还差多少；交给卡片时从这里接着走。
    ///
    /// - Parameter sea: 卡片里的水面和鲸鱼。
    static func remainder(in sea: InkSeaLayout) -> (offset: CGSize, degrees: Double) {
        let elapsed = Timeline.end - Timeline.submerged
        let swim = left(of: InkSeaReturn.swim, after: elapsed)
        return (
            CGSize(width: InkSeaReturn.offsetX * CGFloat(swim), height: sea.hiddenDepth * CGFloat(swim)),
            InkSeaReturn.degrees * left(of: InkSeaReturn.turn, after: elapsed)
        )
    }

    // MARK: - 水

    /// 水面高度：从屏幕顶上退到卡片里的水面。
    private static func level(at time: Double, on stage: DeepSeekEntranceStage) -> CGFloat {
        let drained = progress(time, from: 0.58, duration: 1.34, curve: drainCurve)
        return -70 + (stage.restLevel + 70) * drained
    }

    /// 浪高：水退得快时浪大，鲸鱼扎下去时再掀一下，然后慢慢平。
    static func amplitude(at time: Double) -> CGFloat {
        let growing = smooth((time - 0.6) / 0.4)
        let calming = 1 - smooth((time - 1.2) / 0.6)
        let draining: Double = 2.4 * growing * calming
        let sinceSplash = max(0, time - Timeline.splash)
        let splashing: Double = 3.4 * min(1, sinceSplash / 0.14) * exp(-sinceSplash * 2.1)
        return CGFloat(1 + draining + splashing)
    }

    // MARK: - 鲸鱼

    /// 前半段：从右下方的深处冲上来，腾空，翻一道弧，头朝下扎回水里。
    private static func leaping(at time: Double, on stage: DeepSeekEntranceStage) -> InkWhalePose {
        let card = stage.card
        let rest = Double(stage.restLevel)
        let bottom = Double(card.maxY)
        // 字号很大时卡片会排到屏幕外面，腾空的高度仍留在屏幕里
        let sky = min(rest, Double(stage.size.height) * 0.75)
        // 腾空时差不多占满屏宽；宽屏上不跟着一直变大
        let homeWidth = stage.sea.whale.width
        let growth = (min(stage.size.width * 0.84, 440) / homeWidth - 1) / 2

        let x = track(time, [(-0.3, 1.105), (0.1, 0.963), (0.6, 0.725), (1.1, 0.521), (1.45, 0.357), (1.86, 0.215)])
        let y = track(time, [
            (-0.3, rest + 310), (0.1, rest + 140), (0.6, sky * 0.84), (0.98, sky * 0.629),
            (1.2, sky * 0.611), (1.52, rest - 60), (1.86, bottom + 90),
        ])
        let size = track(time, [(-0.3, 1.1), (0.1, 1.7), (0.6, 2.6), (1.1, 3), (1.42, 2.35), (1.86, 0.95)])
        let degrees = track(time, [(-0.3, 66), (0.1, 60), (0.6, 42), (1.1, 8), (1.42, -28), (1.86, -60)])
        // 冲上来时使劲摆尾，腾空以后放缓
        let vigor = 1 - 0.5 * smooth((time - 1) / 0.4)
        return InkWhalePose(
            center: CGPoint(x: card.minX + card.width * CGFloat(x), y: CGFloat(y)),
            width: homeWidth * (1 + CGFloat(size - 1) * growth),
            degrees: degrees,
            flap: 13 * vigor * sin(time * 8.2 + 0.6)
        )
    }

    /// 后半段：从卡片底边以下浮回原位，和选中动画的后半段是同一套弹簧。
    private static func returning(
        at time: Double, amplitude: CGFloat, on stage: DeepSeekEntranceStage
    ) -> InkWhalePose {
        let elapsed = time - Timeline.submerged
        let swim = CGFloat(left(of: InkSeaReturn.swim, after: elapsed))
        let turn = left(of: InkSeaReturn.turn, after: elapsed)
        let swell = InkSeaFrame.swell(at: stage.sea.whale.midX, time: time, amplitude: amplitude)
        // 摆尾在收尾之前停住，交给卡片时正好是原来的样子
        let vigor = exp(-elapsed * 2.2) * (1 - smooth((elapsed - 0.55) / 0.4))
        return InkWhalePose(
            center: CGPoint(
                x: stage.home.x + InkSeaReturn.offsetX * swim,
                y: stage.home.y + stage.sea.hiddenDepth * swim + swell
            ),
            width: stage.sea.whale.width,
            degrees: InkSeaReturn.degrees * turn + InkSeaFrame.sway(at: time),
            flap: 7 * vigor * sin(elapsed * 7)
        )
    }

    /// 弹簧从 1 走向 0，过了一会儿还剩多少。
    private static func left(of spring: Spring, after elapsed: Double) -> Double {
        1 - spring.value(target: 1.0, initialVelocity: 0.0, time: max(0, elapsed))
    }

    // MARK: - 水滴

    /// 一滴水怎么飞，起飞前就定好；都是 0 到 1。
    private nonisolated struct Spray {
        /// 在扎下去的那一小段时间里，什么时候起飞。
        let start: Double

        /// 往哪边飞：-1 或 1。
        let side: Double

        /// 往外飞多快。
        let outward: Double

        /// 往上飞多快。
        let upward: Double

        /// 半径（点）。
        let radius: Double
    }

    /// 十几滴水，每次都一样：大的少，小的多。
    private static let spray: [Spray] = {
        var seed = 11
        func next() -> Double {
            seed = seed * 16_807 % 2_147_483_647
            return Double(seed) / 2_147_483_647
        }
        return (0 ..< 16).map { index in
            Spray(
                start: next(), side: index.isMultiple(of: 2) ? -1 : 1,
                outward: next(), upward: next(), radius: 1.3 + pow(next(), 2) * 4.4
            )
        }
    }()

    /// 鲸鱼扎下去时陆续溅起来的水，按抛物线飞，落回水面就没了。
    private static func drops(at time: Double, on stage: DeepSeekEntranceStage) -> [InkSeaFrame.Drop] {
        let gravity = 1500.0
        let level = Self.level(at: time, on: stage)
        return spray.compactMap { drop in
            let takeoff = 1.4 + 0.26 * drop.start
            let elapsed = time - takeoff
            guard elapsed >= 0 else { return nil }
            let speedX = drop.side * (14 + drop.outward * 120)
            let speedY = -(170 + drop.upward * 290)
            let entry = Double(stage.card.minX + stage.card.width * 0.3) - 60 * (takeoff - 1.4)
            let x = entry + drop.side * (10 + drop.outward * 26) + speedX * elapsed
            let y = Double(Self.level(at: takeoff, on: stage)) + speedY * elapsed + gravity * elapsed * elapsed / 2
            guard y <= Double(level) + 4 else { return nil }
            return InkSeaFrame.Drop(
                position: CGPoint(x: x, y: y),
                velocity: CGVector(dx: speedX, dy: speedY + gravity * elapsed),
                radius: CGFloat(drop.radius)
            )
        }
    }

    // MARK: - 算数

    /// 从某一刻开始、按给定快慢走一段，走了多少。
    private static func progress(_ time: Double, from start: Double, duration: Double, curve: UnitCurve) -> CGFloat {
        let linear = min(1, max(0, (time - start) / duration))
        guard linear > 0, linear < 1 else { return CGFloat(linear) }
        return CGFloat(curve.value(at: linear))
    }

    /// 0 到 1 之间平滑过渡，两头放慢。
    static func smooth(_ value: Double) -> Double {
        let value = min(1, max(0, value))
        return value * value * (3 - 2 * value)
    }

    /// 几个时刻之间走一条平滑的曲线，经过每个点时不停顿。
    ///
    /// - Parameters:
    ///   - time: 现在的时刻。
    ///   - keys: 时刻和对应的值，按时间排好，至少两个。
    private static func track(_ time: Double, _ keys: [(time: Double, value: Double)]) -> Double {
        guard let first = keys.first, let last = keys.last else { return 0 }
        guard time > first.time else { return first.value }
        guard time < last.time else { return last.value }
        /// 经过某个点时的速度，按前后两个点估。
        func velocity(_ index: Int) -> Double {
            let from = keys[max(0, index - 1)]
            let to = keys[min(keys.count - 1, index + 1)]
            return (to.value - from.value) / (to.time - from.time)
        }
        for index in keys.indices.dropFirst() where time <= keys[index].time {
            let from = keys[index - 1]
            let to = keys[index]
            let span = to.time - from.time
            let u = (time - from.time) / span
            let u2 = u * u
            let u3 = u2 * u
            // 三次 Hermite 曲线：两头的位置和速度都对得上
            let toWeight: Double = 3 * u2 - 2 * u3
            let fromPush: Double = u3 - 2 * u2 + u
            let toPush: Double = u3 - u2
            let position = from.value + (to.value - from.value) * toWeight
            let push = fromPush * velocity(index - 1) + toPush * velocity(index)
            return position + push * span
        }
        return last.value
    }
}

/// 模型选择页的入场：决定这次放完整版还是短版，并推着完整版往前走。
///
/// 前 3 次打开放完整版（`DeepSeekEntranceScript`）；之后每次、已经在用 DeepSeek、或档位还没取到时，
/// 只看卡片里的鲸鱼从水里探出来，不到一秒。开了「减弱动态效果」的都不放。
/// 完整版不挡操作：点一下或开始滚动就快进到底，点卡片照样选得上。
@Observable
final class DeepSeekEntrance {
    /// 量卡片和文字位置用的坐标系，挂在模型选择页上。
    nonisolated static let pageSpace = "ai-tier-page"

    /// 完整版放过几次，存在本机。
    nonisolated static let storageKey = "ai.deepSeekEntranceCount"

    /// 完整版一共放几次。
    nonisolated static let fullShowLimit = 3

    /// 点一下以后快进多少倍。
    private static let hurriedRate: Double = 4

    /// 一帧最多走多久：页面推进来时偶尔掉帧，也不会跳过一段。
    private static let maximumStep: Double = 0.05

    /// 完整版是否正在放；放的时候卡片里没有水和鲸鱼，由整页的那一层画。
    private(set) var isRunning = false

    /// 导航栏的标题是否还淹在水里，要用纸色写。
    private(set) var isTitleUnderwater = false

    /// 「会员专属」是否已经盖上。
    private(set) var showsSeal = true

    /// 卡片自己的动画。完整版放完后从最后一帧接过去。
    @ObservationIgnored let cardMotion = InkSeaMotion(risesOnAppear: true)

    /// 放到哪了（秒）。
    @ObservationIgnored private(set) var time = DeepSeekEntranceScript.Timeline.start

    /// 卡片的位置；页面还没排好时为 nil。
    @ObservationIgnored private var placement: Placement?

    @ObservationIgnored private var hasBegun = false
    @ObservationIgnored private var lastDate: Date?
    @ObservationIgnored private var rate: Double = 1

    /// 等页面排好等了多久。
    @ObservationIgnored private var waited: Double = 0

    /// 页面内容现在的上沿，和开始放时的上沿；差得多就是用户在滚动。
    @ObservationIgnored private var contentTop: CGFloat = 0
    @ObservationIgnored private var restingTop: CGFloat?

    @ObservationIgnored private let defaults: UserDefaults

    /// 「开发」页里指定放哪一版：不看次数、也不占次数。
    nonisolated enum Rehearsal {
        /// 完整版；正用着 DeepSeek 时也放。
        case full

        /// 短版。
        case brief
    }

    /// 卡片在模型选择页里的位置，和里面的水面、鲸鱼。
    nonisolated struct Placement: Equatable {
        /// 卡片左上角，`pageSpace` 坐标。
        let origin: CGPoint

        /// 卡片里的水面和鲸鱼。
        let sea: InkSeaLayout
    }

    /// - Parameter defaults: 记放过几次的本机存储；测试传入独立的存储。
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 页面出现时调用一次，决定放不放完整版。
    ///
    /// - Parameters:
    ///   - canPlayFull: 页面上有 DeepSeek 卡片，也没开「减弱动态效果」。
    ///   - isUsingDeepSeek: 是否正用着 DeepSeek；用上了就不必再放完整版。
    ///   - rehearsal: 「开发」页指定放哪一版；平时为 nil。
    func begin(canPlayFull: Bool, isUsingDeepSeek: Bool = false, rehearsal: Rehearsal? = nil) {
        guard !hasBegun else { return }
        hasBegun = true
        guard canPlayFull else { return }
        switch rehearsal {
        case .full:
            break
        case .brief:
            return
        case nil:
            let count = defaults.integer(forKey: Self.storageKey)
            guard !isUsingDeepSeek, count < Self.fullShowLimit else { return }
            defaults.set(count + 1, forKey: Self.storageKey)
        }
        isRunning = true
        isTitleUnderwater = true
        showsSeal = false
    }

    /// 卡片排好了，或挪了位置。
    func place(_ placement: Placement) {
        self.placement = placement
    }

    /// 页面内容的上沿变了。开始放以后还在变，说明用户在滚动，快进到底。
    func contentMoved(to top: CGFloat) {
        contentTop = top
        guard isRunning, let restingTop, abs(top - restingTop) > 8 else { return }
        hurry()
    }

    /// 用户等不及了：快进到底，不直接跳到最后一帧。
    func hurry() {
        guard isRunning else { return }
        rate = Self.hurriedRate
    }

    /// 不等了，直接交给卡片：放完了，或用户离开了这一页。
    func finish() {
        guard isRunning else { return }
        if let placement {
            let end = DeepSeekEntranceScript.Timeline.end
            let rest = DeepSeekEntranceScript.remainder(in: placement.sea)
            cardMotion.takeOver(
                time: end, amplitude: DeepSeekEntranceScript.amplitude(at: end),
                whaleOffset: rest.offset, whaleDegrees: rest.degrees
            )
        }
        isRunning = false
        isTitleUnderwater = false
        showsSeal = true
    }

    /// 现在的场地；页面还没排好时为 nil。
    ///
    /// - Parameters:
    ///   - size: 整页大小。
    ///   - origin: 整页左上角，`pageSpace` 坐标；这个坐标系从导航栏下面开始，所以 y 是负的。
    func stage(size: CGSize, origin: CGPoint) -> DeepSeekEntranceStage? {
        placement.map { placement in
            DeepSeekEntranceStage(
                size: size,
                card: CGRect(
                    x: placement.origin.x - origin.x, y: placement.origin.y - origin.y,
                    width: placement.sea.size.width, height: placement.sea.size.height
                ),
                sea: placement.sea
            )
        }
    }

    /// 走到某个时刻。
    ///
    /// - Parameters:
    ///   - date: 时刻。
    ///   - size: 整页大小。
    ///   - origin: 整页左上角，`pageSpace` 坐标。
    func advance(to date: Date, size: CGSize, origin: CGPoint) {
        guard isRunning else { return }
        let step = min(max(lastDate.map { date.timeIntervalSince($0) } ?? 0, 0), Self.maximumStep)
        lastDate = date
        guard let stage = self.stage(size: size, origin: origin) else {
            // 一直排不出卡片（档位列表刚好变了）就不放了，免得整页一直是黑的
            waited += step
            if waited > 0.6 { finish() }
            return
        }

        let previous = time
        time += step * rate
        if restingTop == nil, time >= 0 {
            restingTop = contentTop
        }

        typealias Timeline = DeepSeekEntranceScript.Timeline
        /// 这一步有没有走过某个时刻。
        func passed(_ moment: Double) -> Bool { previous < moment && time >= moment }

        let level = DeepSeekEntranceScript.frame(at: time, on: stage).level
        // 标题写在导航栏正中，离内容上沿 22pt
        if isTitleUnderwater, level > -origin.y - 22 {
            isTitleUnderwater = false
        }
        if passed(Timeline.splash), rate == 1 {
            AppHaptics.play(.landing)
        }
        if passed(Timeline.sealed) {
            showsSeal = true
            if rate == 1 { AppHaptics.play(.tap) }
        }
        if time >= Timeline.end {
            finish()
        }
    }
}
