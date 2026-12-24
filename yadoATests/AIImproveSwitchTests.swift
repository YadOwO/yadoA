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
        #expect(on.collectedPoints(of: 60) == 60)
    }

    @Test("打开：先染红再长，小豆一颗颗凑，最后正好是送的点数")
    func collectsPointsWhileOpening() {
        let motion = AIImproveSwitchMotion(isOn: false).turning(isOn: true, at: start)
        let early = motion.frame(at: start + 0.2)
        #expect(early.fill == 1)
        #expect(early.growth == 0)
        #expect(early.numberOpacity == 0)

        let collected: [Int] = [1.33, 1.39, 1.45, 1.51, 1.57, 1.63].map {
            motion.frame(at: start + $0).collectedPoints(of: 60)
        }
        let expected: [Int] = [10, 20, 30, 40, 50, 60]
        #expect(collected == expected)
        #expect(motion.frame(at: start + 3).growth == 1)
    }

    @Test("中途反悔：从当前位置收回去，数字按当时的淡出，不突然跳到 60")
    func turnsBackFromCurrentFrame() {
        let opening = AIImproveSwitchMotion(isOn: false).turning(isOn: true, at: start)
        let middle = start + 1.4
        let closing = opening.turning(isOn: false, at: middle)
        #expect(closing.frame(at: middle).growth == opening.frame(at: middle).growth)
        #expect(closing.frame(at: middle).collectedPoints(of: 60) == 20)
        #expect(closing.frame(at: middle + 3).growth == 0)
        #expect(closing.frame(at: middle + 3).fill == 0)

        // 半路又点开的不再从头跳一下
        #expect(!closing.turning(isOn: true, at: middle + 0.1).frame(at: middle + 0.2).startsFromClosed)
    }

    @Test("送的点数不是 6 的倍数时，最后也正好到数")
    func endsAtExactPoints() {
        #expect(AIImproveSwitchMotion(isOn: true).frame(at: start).collectedPoints(of: 50) == 50)
    }
}
