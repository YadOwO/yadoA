import Foundation
import Testing
@testable import yadoA

/// 截图记账「给 AI 的补充」：存取、字数上限、点例子，以及从服务端取默认说明。
@Suite("截图记账给 AI 的补充")
@MainActor
struct ScreenshotAINoteTests {
    /// 每个测试单独一份偏好设置，互不影响。
    private static func makeDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "screenshot-ai-note-\(UUID().uuidString)"))
    }

    // MARK: - 补充

    @Test("存的时候去掉首尾空白；存空的就是恢复默认")
    func savesAndRestores() throws {
        let defaults = try Self.makeDefaults()
        #expect(ScreenshotAINote.current(defaults: defaults) == "")

        ScreenshotAINote.save("  便利店都算餐饮\n", defaults: defaults)
        #expect(ScreenshotAINote.current(defaults: defaults) == "便利店都算餐饮")

        ScreenshotAINote.save(" \n ", defaults: defaults)
        #expect(ScreenshotAINote.current(defaults: defaults) == "")
        #expect(defaults.object(forKey: ScreenshotAINote.storageKey) == nil)
    }

    @Test("字数按 UTF-16 数，和服务端一样；去掉结尾时不把一个表情切成两半")
    func clampsToServerLimit() {
        let limit = ScreenshotAINote.maxLength
        #expect(ScreenshotAINote.clamped(String(repeating: "记", count: limit + 50)).count == limit)

        // 一个表情占 2，前面 199 个字以后放不下
        let text = String(repeating: "记", count: limit - 1)
        #expect(ScreenshotAINote.clamped(text + "🍜") == text)
        #expect(ScreenshotAINote.clamped(String(repeating: "🍜", count: limit)).utf16.count == limit)
    }

    @Test("点例子加到最后一行；写过的不重复加，加不下的不加")
    func appendsExamples() {
        #expect(ScreenshotAINote.appending("便利店都算餐饮", to: "") == "便利店都算餐饮")
        #expect(ScreenshotAINote.appending("转给妈妈的归到人情", to: "便利店都算餐饮\n") == "便利店都算餐饮\n转给妈妈的归到人情")
        #expect(ScreenshotAINote.appending("便利店都算餐饮", to: "一卡通算交通\n便利店都算餐饮 ") == nil)
        let full = String(repeating: "记", count: ScreenshotAINote.maxLength - 3)
        #expect(ScreenshotAINote.appending("便利店都算餐饮", to: full) == nil)
    }

    @Test("设置页那一行把换行并成分号")
    func summarizesInOneLine() {
        let note = "便利店都算餐饮\n\n转给妈妈的归到人情\n"
        #expect(ScreenshotAINote.summary(note, locale: Locale(identifier: "zh-Hans")) == "便利店都算餐饮；转给妈妈的归到人情")
        #expect(ScreenshotAINote.summary("a\nb", locale: Locale(identifier: "en")) == "a; b")
        #expect(ScreenshotAINote.summary(" \n", locale: Locale(identifier: "en")) == "")
    }

    // MARK: - 默认说明

    @Test("从服务端取到后存下来，按界面语言显示；没给的语言仍用随 App 带的")
    func storesPromptsFromServer() async throws {
        let defaults = try Self.makeDefaults()
        let simplified = Locale(identifier: "zh-Hans")
        let english = Locale(identifier: "en")
        let bundled = AccountLocalization.string("shortcut.screenshot.auto.prompt", locale: simplified)
        #expect(ScreenshotDefaultPrompts.text(for: simplified, defaults: defaults) == bundled)

        let endpoint = StubURLProtocol.register(
            statusCode: 200,
            body: Data(#"{"prompts":{"zh-Hans":"新的说明","zh-Hant":"新的說明","en":""}}"#.utf8)
        )
        await ScreenshotDefaultPrompts.refresh(
            isSignedIn: false, endpoint: endpoint, session: StubURLProtocol.makeSession(), defaults: defaults
        )

        #expect(ScreenshotDefaultPrompts.text(for: simplified, defaults: defaults) == "新的说明")
        #expect(ScreenshotDefaultPrompts.text(for: Locale(identifier: "zh-Hant"), defaults: defaults) == "新的說明")
        let bundledEnglish = AccountLocalization.string("shortcut.screenshot.auto.prompt", locale: english)
        #expect(ScreenshotDefaultPrompts.text(for: english, defaults: defaults) == bundledEnglish)
        let request = try #require(StubURLProtocol.recordedRequests(for: endpoint).first)
        #expect(request.url?.path() == "/v1/yadoa/voice-session/screenshot-prompt")
        // 公开内容，不带账号
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("取不到时保留上次存的：旧服务端没有这个接口、响应不对")
    func keepsStoredPromptsOnFailure() async throws {
        let defaults = try Self.makeDefaults()
        let locale = Locale(identifier: "zh-Hans")
        defaults.set(["zh-Hans": "上次的说明"], forKey: ScreenshotDefaultPrompts.storageKey)
        let failures = [
            StubURLProtocol.register(statusCode: 404, body: Data(#"{"code":"NOT_FOUND"}"#.utf8)),
            StubURLProtocol.register(statusCode: 200, body: Data("<html>".utf8)),
            StubURLProtocol.register(statusCode: 200, body: Data(#"{"prompts":{}}"#.utf8))
        ]
        for endpoint in failures {
            await ScreenshotDefaultPrompts.refresh(
                isSignedIn: false, endpoint: endpoint, session: StubURLProtocol.makeSession(), defaults: defaults
            )
            #expect(ScreenshotDefaultPrompts.text(for: locale, defaults: defaults) == "上次的说明")
        }
    }
}
