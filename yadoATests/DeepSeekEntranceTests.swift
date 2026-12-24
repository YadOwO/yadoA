import Foundation
import SwiftUI
import Testing
@testable import yadoA

/// 验证模型选择页的入场动画：剧本从墨海演到卡片、最后一帧和卡片自己的动画接得上；放几次、快进和提前离开都收得住。
@Suite("DeepSeek 入场动画")
@MainActor
struct DeepSeekEntranceTests {
    typealias Script = DeepSeekEntranceScript

    /// 卡片里的水面和鲸鱼，和模型选择页一样大。
    private static let sea = InkSeaLayout(
        size: CGSize(width: 353, height: 236),
        restLevel: 106,
        whale: CGRect(x: 199, y: 43, width: 110, height: 83)
    )

    /// 和样稿一样的手机：卡片上沿在 444。
    private static let stage = DeepSeekEntranceStage(
        size: CGSize(width: 393, height: 852),
        card: CGRect(x: 20, y: 444, width: 353, height: 236),
        sea: sea
    )

    /// 整页左上角：坐标系从导航栏下面开始。
    private static let origin = CGPoint(x: 0, y: -103)

    /// 卡片排在同一个地方。
    private static let placement = DeepSeekEntrance.Placement(origin: CGPoint(x: 20, y: 341), sea: sea)

    /// 一份空的本机存储。
    private func makeDefaults() throws -> UserDefaults {
        let name = "DeepSeekEntranceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// 按每秒 60 帧往前走，直到放完或走满 `limit` 秒；返回走了几帧。
    @discardableResult
    private func play(_ entrance: DeepSeekEntrance, limit: Double = 6) -> Int {
        var step = 0
        while entrance.isRunning, Double(step) / 60 < limit {
            entrance.advance(
                to: Date(timeIntervalSinceReferenceDate: Double(step) / 60),
                size: Self.stage.size, origin: Self.origin
            )
            step += 1
        }
        return step
    }

    // MARK: - 剧本

    @Test("开场：整页都在水下，鲸鱼还在深处看不见")
    func opensUnderwater() {
        let frame = Script.frame(at: Script.Timeline.start, on: Self.stage)
        #expect(frame.level < -40)
        #expect(frame.gather == 0)
        #expect(frame.whaleOpacity == 0)
        #expect(frame.drops.isEmpty)
    }

    @Test("腾空：鲸鱼差不多占满屏宽、整条在屏幕里，水线正好从它身上穿过")
    func leapsAcrossTheWaterline() {
        let frame = Script.frame(at: 1.2, on: Self.stage)
        let bounds = InkWhale.figure(frame.whale).bounds
        #expect(frame.whale.width > 300)
        #expect(bounds.minX > 0)
        #expect(bounds.maxX < Self.stage.size.width)
        #expect(bounds.minY < frame.level)
        #expect(bounds.maxY > frame.level)
    }

    @Test("水只往下退，不回涨；海只往卡片里收，不再摊开")
    func drainsMonotonically() {
        var previous = Script.frame(at: Script.Timeline.start, on: Self.stage)
        for step in -20 ... 177 {
            let frame = Script.frame(at: Double(step) / 60, on: Self.stage)
            #expect(frame.level >= previous.level - 0.01)
            #expect(frame.gather >= previous.gather - 0.0001)
            previous = frame
        }
    }

    @Test("鲸鱼换到左下角的那一刻，前后都整条在卡片底边以下")
    func swapsOutOfSight() {
        for time in [Script.Timeline.submerged - 0.01, Script.Timeline.submerged] {
            let frame = Script.frame(at: time, on: Self.stage)
            #expect(InkWhale.figure(frame.whale).bounds.minY > Self.stage.card.maxY)
        }
    }

    @Test("溅水：扎下去时有水滴，演完时都落回水里")
    func splashesAndSettles() {
        #expect(!Script.frame(at: 1.66, on: Self.stage).drops.isEmpty)
        #expect(Script.frame(at: Script.Timeline.end, on: Self.stage).drops.isEmpty)
    }

    @Test("最后一帧：海正好装进卡片，交给卡片自己的动画时鲸鱼和浪都不跳")
    func handsOverSeamlessly() {
        let end = Script.frame(at: Script.Timeline.end, on: Self.stage)
        #expect(end.gather == 1)
        #expect(abs(end.level - Self.stage.restLevel) < 0.01)
        #expect(end.whale.flap == 0)

        let motion = InkSeaMotion()
        let rest = Script.remainder(in: Self.sea)
        motion.takeOver(
            time: end.time, amplitude: end.amplitude, whaleOffset: rest.offset, whaleDegrees: rest.degrees
        )
        let first = motion.frame(
            at: Date(timeIntervalSinceReferenceDate: 0), isSelected: false, layout: Self.sea, isStatic: false
        )
        let whale = first.whaleRect(layout: Self.sea)
        #expect(abs(whale.midX + Self.stage.card.minX - end.whale.center.x) < 0.1)
        #expect(abs(whale.midY + Self.stage.card.minY - end.whale.center.y) < 0.1)
        #expect(abs(first.whaleAngle.degrees - end.whale.degrees) < 0.1)
        #expect(first.amplitude == end.amplitude)
        #expect(first.time == end.time)
    }

    @Test("字号很大、卡片排到屏幕外面时，腾空的鲸鱼仍在屏幕里")
    func staysOnScreenWithLargeText() {
        let stage = DeepSeekEntranceStage(
            size: Self.stage.size, card: Self.stage.card.offsetBy(dx: 0, dy: 700), sea: Self.sea
        )
        let bounds = InkWhale.figure(Script.frame(at: 1.1, on: stage).whale).bounds
        #expect(bounds.minY > 0)
        #expect(bounds.maxY < stage.size.height)
    }

    // MARK: - 放几次

    @Test("完整版只放前 3 次，之后只看卡片里的短版")
    func playsFullShowThreeTimes() throws {
        let defaults = try makeDefaults()
        for _ in 0 ..< DeepSeekEntrance.fullShowLimit {
            let entrance = DeepSeekEntrance(defaults: defaults)
            entrance.begin(canPlayFull: true)
            #expect(entrance.isRunning)
            #expect(!entrance.showsSeal)
            // 同一次打开只算一次
            entrance.begin(canPlayFull: true)
        }
        #expect(defaults.integer(forKey: DeepSeekEntrance.storageKey) == DeepSeekEntrance.fullShowLimit)

        let later = DeepSeekEntrance(defaults: defaults)
        later.begin(canPlayFull: true)
        #expect(!later.isRunning)
        #expect(later.showsSeal)
    }

    @Test("正用着 DeepSeek、页面上没有它或开了减弱动态效果：不放，也不占次数")
    func skippedShowsDoNotCount() throws {
        let defaults = try makeDefaults()
        let missing = DeepSeekEntrance(defaults: defaults)
        missing.begin(canPlayFull: false)
        #expect(!missing.isRunning)
        let inUse = DeepSeekEntrance(defaults: defaults)
        inUse.begin(canPlayFull: true, isUsingDeepSeek: true)
        #expect(!inUse.isRunning)
        #expect(defaults.integer(forKey: DeepSeekEntrance.storageKey) == 0)
    }

    @Test("开发页重播：次数用完、正用着 DeepSeek 也放完整版，指定短版就不放；都不占次数")
    func rehearsalsIgnoreTheCount() throws {
        let defaults = try makeDefaults()
        for count in [0, DeepSeekEntrance.fullShowLimit] {
            defaults.set(count, forKey: DeepSeekEntrance.storageKey)
            let full = DeepSeekEntrance(defaults: defaults)
            full.begin(canPlayFull: true, isUsingDeepSeek: true, rehearsal: .full)
            #expect(full.isRunning)
            let brief = DeepSeekEntrance(defaults: defaults)
            brief.begin(canPlayFull: true, rehearsal: .brief)
            #expect(!brief.isRunning)
            #expect(defaults.integer(forKey: DeepSeekEntrance.storageKey) == count)
        }
    }

    // MARK: - 播放

    @Test("一路放完：标题先脱离水面，再盖上会员印，最后交给卡片")
    func playsToTheEnd() throws {
        let entrance = try DeepSeekEntrance(defaults: makeDefaults())
        entrance.begin(canPlayFull: true)
        entrance.place(Self.placement)
        #expect(entrance.isTitleUnderwater)
        play(entrance, limit: 2)
        #expect(entrance.isRunning)
        #expect(!entrance.isTitleUnderwater)
        #expect(!entrance.showsSeal)
        play(entrance)
        #expect(!entrance.isRunning)
        #expect(entrance.showsSeal)
    }

    @Test("点一下或开始滚动就快进到底，比放完快得多")
    func hurriesWhenTouched() throws {
        func frames(_ interrupt: (DeepSeekEntrance) -> Void) throws -> Int {
            let entrance = try DeepSeekEntrance(defaults: makeDefaults())
            entrance.begin(canPlayFull: true)
            entrance.place(Self.placement)
            play(entrance, limit: 0.5)
            interrupt(entrance)
            return play(entrance)
        }
        let full = try frames { _ in }
        let tapped = try frames { $0.hurry() }
        let scrolled = try frames { $0.contentMoved(to: -40) }
        // 排版时一两个点的变化不算滚动
        let nudged = try frames { $0.contentMoved(to: 2) }
        #expect(tapped < full / 3)
        #expect(scrolled < full / 3)
        #expect(nudged == full)
    }

    @Test("一直排不出卡片就不放了，不会让整页一直黑着")
    func givesUpWithoutACard() throws {
        let entrance = try DeepSeekEntrance(defaults: makeDefaults())
        entrance.begin(canPlayFull: true)
        play(entrance, limit: 1)
        #expect(!entrance.isRunning)
        #expect(entrance.showsSeal)
    }
}
