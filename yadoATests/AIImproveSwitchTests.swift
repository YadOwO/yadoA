import Foundation
import Testing
@testable import yadoA

/// 「帮忙改进 AI」开关动画的时间轴：开、关、中途反悔。
@Suite("帮忙改进 AI 的开关动画")
struct AIImproveSwitchTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)

    @Test("没点过时停在该在的样子")
    func restsInPlace() {
        #expect(AIImproveSwitchMotion(isOn: false).frame(at: start).growth == 0)
        let on = AIImproveSwitchMotion(isOn: true).frame(at: start)
        #expect(on.growth == 1)
        #expect(on.knob == 1)
        #expect(on.tagFill == 1)
    }

    @Test("打开：开关先滑过去，豆子染红再长，小豆飞到一颗、红签染红一点，最后全红")
    func fillsTagWhileOpening() {
        let motion = AIImproveSwitchMotion(isOn: false).turning(isOn: true, at: start)
        let early = motion.frame(at: start + 0.2)
        #expect(early.fill == 1)
        #expect(early.growth == 0)
        #expect(early.tagFill == 0)
        #expect(motion.frame(at: start + 0.3).knob == 1)
        #expect(motion.frame(at: start + 0.3).trackFill == 1)

        let arrived: [Int] = [1.33, 1.39, 1.45, 1.51, 1.57, 1.63].map {
            motion.frame(at: start + $0).arrivedBeans
        }
        let expected: [Int] = [1, 2, 3, 4, 5, 6]
        #expect(arrived == expected)
        #expect(motion.frame(at: start + 1.63).tagFill == 1)
        #expect(motion.frame(at: start + 3).growth == 1)
    }

    @Test("中途反悔：从当前位置收回去，开关和红签也从当时的样子往回走")
    func turnsBackFromCurrentFrame() {
        let opening = AIImproveSwitchMotion(isOn: false).turning(isOn: true, at: start)
        let middle = start + 1.4
        let closing = opening.turning(isOn: false, at: middle)
        #expect(closing.frame(at: middle).growth == opening.frame(at: middle).growth)
        #expect(closing.frame(at: middle).tagFill == opening.frame(at: middle).tagFill)
        #expect(closing.frame(at: middle).knob == 1)
        #expect(closing.frame(at: middle + 3).knob == 0)
        #expect(closing.frame(at: middle + 3).tagFill == 0)
        #expect(closing.frame(at: middle + 3).growth == 0)
        #expect(closing.frame(at: middle + 3).fill == 0)

        // 半路又点开的不再从头跳一下
        #expect(!closing.turning(isOn: true, at: middle + 0.1).frame(at: middle + 0.2).startsFromClosed)
    }

    @Test("提示一次：圆钮探一下就回来，不会打开；提示到一半点开，从当前位置接着走")
    func hintsOnceWithoutTurningOn() {
        let hint = AIImproveSwitchMotion(isOn: false).hinting(at: start)
        let peak = hint.frame(at: start + 0.21)
        #expect(!peak.isOn)
        #expect(peak.isHinting)
        #expect(peak.knob > 0.2 && peak.knob < 0.5)
        #expect(peak.trackFill == 0)
        #expect(peak.growth == 0)

        let rested = hint.frame(at: start + AIImproveSwitchMotion.hintDuration + 0.1)
        #expect(rested.knob == 0)
        #expect(!rested.isHinting)

        let opening = hint.turning(isOn: true, at: start + 0.21)
        #expect(opening.frame(at: start + 0.21).knob == peak.knob)
        #expect(opening.frame(at: start + 3).knob == 1)
    }

    @Test("已经打开的不提示")
    func skipsHintWhenOn() {
        let motion = AIImproveSwitchMotion(isOn: true)
        #expect(motion.hinting(at: start) == motion)
    }
}
