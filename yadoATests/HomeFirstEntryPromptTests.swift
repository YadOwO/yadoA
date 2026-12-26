import Foundation
import Testing
@testable import yadoA

/// 账本还空着时首页问的那一句：按几点选，例子能照着念，问着的时候语音入口不再重复提示。
@Suite("首页问第一笔", .serialized)
@MainActor
struct HomeFirstEntryPromptTests {
    /// 几点该问哪一句；每个时段的头尾都有。
    private nonisolated static let promptByHour: [(Int, HomeFirstEntryPrompt)] = [
        (0, .night), (4, .night),
        (5, .morning), (9, .morning),
        (10, .noon), (15, .noon),
        (16, .evening), (21, .evening),
        (22, .night), (23, .night),
    ]

    @Test("按几点选问话：早上 5 点、上午 10 点、下午 4 点、晚上 10 点换", arguments: promptByHour)
    func picksPromptByHour(hour: Int, expected: HomeFirstEntryPrompt) {
        #expect(HomeFirstEntryPrompt(hour: hour) == expected)
    }

    @Test("每个时段三种语言都有问话和例子，例子带金额", arguments: ["en", "zh-Hans", "zh-Hant"])
    func everyPromptIsLocalized(language: String) {
        let locale = Locale(identifier: language)
        for prompt in HomeFirstEntryPrompt.allCases {
            let question = AccountLocalization.string(prompt.questionKey, locale: locale)
            let example = AccountLocalization.string(prompt.exampleKey, locale: locale)
            #expect(question != prompt.questionKey)
            #expect(example != prompt.exampleKey)
            let hasAmount = example.contains { $0.isNumber }
            #expect(hasAmount)

            let guide = AccountLocalization.formatted("home.first.guide", value: example, locale: locale)
            #expect(guide.contains(example))
        }
    }

    @Test("首页正问着第一笔时，语音入口旁边不再浮提示；不问了照常浮出来")
    func beaconStaysQuietWhileAsking() {
        let beacon = VoiceEntryBeacon.shared
        let wasAsking = beacon.isAskingFirstEntry
        defer {
            beacon.hideHint()
            beacon.isAskingFirstEntry = wasAsking
        }
        beacon.hideHint()

        beacon.isAskingFirstEntry = true
        beacon.showHint()
        #expect(!beacon.isHintVisible)

        beacon.isAskingFirstEntry = false
        beacon.showHint()
        #expect(beacon.isHintVisible)
    }
}
