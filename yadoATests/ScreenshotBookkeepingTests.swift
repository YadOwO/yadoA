import AppIntents
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import yadoA

@Suite("截图快捷指令交接")
@MainActor
struct ScreenshotBookkeepingTests {
    @Test("无效和过大文件不生成录入请求")
    func invalidInputDoesNotOpenEntry() {
        let router = ScreenshotBookkeepingRouter()
        #expect(throws: ScreenshotBookkeepingError.invalidImage) {
            try router.receive(Data("not an image".utf8))
        }
        #expect(throws: ScreenshotBookkeepingError.invalidImage) {
            try router.receive(Data())
        }
        #expect(throws: ScreenshotBookkeepingError.imageTooLarge) {
            try router.receive(Data(count: 20 * 1_024 * 1_024 + 1))
        }
        #expect(router.request == nil)
    }

    @Test("重复触发不能覆盖未完成录入，关闭后允许下一张截图")
    func repeatedInvocationPreservesCurrentEntry() throws {
        let router = ScreenshotBookkeepingRouter()
        try router.receive(imageData())
        let firstID = try #require(router.request?.id)
        #expect(throws: ScreenshotBookkeepingError.alreadyEditing) {
            try router.receive(imageData())
        }
        #expect(router.request?.id == firstID)

        router.request = nil
        try router.receive(imageData())
        #expect(router.request?.id != firstID)
    }

    @Test("没登记 App 状态时后台不记账、不碰账本，改为打开 App 手动记")
    func autoBookkeepingWithoutDependenciesNeedsApp() async {
        var didOpenContainer = false
        let outcome = await ScreenshotAutoBookkeeper.record(
            imageData(),
            dependencies: ScreenshotAutoBookkeepingDependencies()
        ) {
            didOpenContainer = true
            return try AccountDataContainer.inMemory()
        }
        #expect(outcome == .needsApp(nil))
        #expect(!didOpenContainer)
    }

    @Test("没有写入时：AI 回复只提示，追问和要建账户改为打开 App，登录过期去登录，失败带原因")
    func autoBookkeepingOutcomeWithoutChanges() {
        let locale = Locale(identifier: "zh-Hans")
        func turn(_ outcome: VoiceSession.Turn.Outcome) -> VoiceSession.Turn {
            var turn = VoiceSession.Turn(userText: "截图", eventStartIndex: 0)
            turn.outcome = outcome
            return turn
        }

        #expect(ScreenshotAutoBookkeeper.outcome(of: turn(.reply("截图里没有付款记录")), locale: locale)
            == .replied("截图里没有付款记录"))

        let askOutcome = ScreenshotAutoBookkeeper.outcome(
            of: turn(.ask(question: "这笔是支出还是收入？", options: [])), locale: locale
        )
        guard case let .needsApp(askReason) = askOutcome else {
            Issue.record("追问应改为打开 App，实际为 \(askOutcome)")
            return
        }
        #expect(askReason?.contains("这笔是支出还是收入？") == true)

        #expect(ScreenshotAutoBookkeeper.outcome(of: turn(.accountRequired("先建一个账户")), locale: locale)
            == .needsApp("先建一个账户"))

        let failedOutcome = ScreenshotAutoBookkeeper.outcome(of: turn(.failed(.insufficientPoints)), locale: locale)
        guard case let .failed(failedReason) = failedOutcome else {
            Issue.record("失败应只提示，实际为 \(failedOutcome)")
            return
        }
        #expect(failedReason.contains(VoiceSessionFailure.insufficientPoints.message(locale: locale)))

        let expiredOutcome = ScreenshotAutoBookkeeper.outcome(of: turn(.failed(.sessionExpired)), locale: locale)
        guard case .needsSignIn = expiredOutcome else {
            Issue.record("登录过期应改为打开登录页，实际为 \(expiredOutcome)")
            return
        }
    }

    @Test("记上后「查看」打开最后一笔新增或修改的流水，只删了流水时不指定流水")
    func recordedOutcomeCarriesViewedTransaction() {
        func change(_ kind: VoiceEntryChange.Kind, _ id: UUID) -> VoiceChange {
            .entry(VoiceEntryChange(
                kind: kind, transactionID: id, transactionDay: 20261220, row: nil, accountName: "微信", label: "咖啡",
                formattedAmount: "¥18.00", inferredFields: [], inverse: .delete(id), highlight: nil
            ))
        }
        let first = UUID()
        let second = UUID()
        let removed = UUID()
        #expect(ScreenshotAutoBookkeeper.viewedTransactionID(
            in: [change(.created, first), change(.updated, second), change(.deleted, removed)]
        ) == second)
        #expect(ScreenshotAutoBookkeeper.viewedTransactionID(in: [change(.deleted, removed)]) == nil)
        #expect(ScreenshotAutoBookkeeper.viewedTransactionID(in: []) == nil)

        var turn = VoiceSession.Turn(userText: "截图", eventStartIndex: 0)
        turn.changes = [change(.created, first)]
        turn.outcome = .reply("记好了")
        guard case let .recorded(_, transactionID) = ScreenshotAutoBookkeeper.outcome(
            of: turn, locale: Locale(identifier: "zh-Hans")
        ) else {
            Issue.record("写入了流水应算记上")
            return
        }
        #expect(transactionID == first)
    }

    @Test("大分辨率图片按比例缩小到预览上限")
    func imageIsDownsampled() throws {
        let request = try ScreenshotBookkeepingRequest(data: imageData(size: CGSize(width: 1_500, height: 3_000)))
        #expect(request.image.size.width == 1_024)
        #expect(request.image.size.height == 2_048)
    }

    /// 生成无账单信息的测试图，验证实际解码和参数传递。
    private func imageData(size: CGSize = CGSize(width: 40, height: 80)) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}
