import Foundation
import Testing
@testable import yadoA

/// 验证导入账单调 yado_ai 的客户端：请求地址、方法和凭证，错误码到流程错误的对应。
@Suite("导入账单 AI 接口")
@MainActor
struct BillImportAPITests {
    @Test("请求带凭证、JSON 正文，地址是 bill-import 接口")
    func buildsRequest() throws {
        let api = BillImportAPI(endpoint: URL(string: "https://example.com"), accessToken: { "token" })
        let body = BillImportCategorizeRequest(
            items: [BillImportCategorizeItem(name: "美团", hint: nil, kind: .expense)],
            categories: [BillImportCategoryOption(key: "dining", name: "餐饮", kind: .expense)],
            locale: "zh-Hans"
        )

        let request = try api.makeRequest(path: BillImportAPI.categorizePath, body: body, token: "token")

        #expect(request.url?.absoluteString == "https://example.com/v1/yadoa/bill-import/categorize")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let data = try #require(request.httpBody)
        let decoded = try JSONDecoder().decode(BillImportCategorizeRequest.self, from: data)
        #expect(decoded == body)
    }

    @Test("401 要重新登录；429 每日上限用完；按分钟限流、AI 暂停、模型失败、旧服务端没有接口都按暂时用不了")
    func mapsErrors() {
        let dailyLimit = Data(#"{"code":"BILL_IMPORT_DAILY_LIMIT","message":"limit"}"#.utf8)
        let perMinute = Data(#"{"code":"RATE_LIMITED","message":"slow down","details":{"rule":"per_minute"}}"#.utf8)
        let perDay = Data(#"{"code":"RATE_LIMITED","message":"limit","details":{"rule":"per_day"}}"#.utf8)
        let paused = Data(#"{"code":"AI_PAUSED","message":"paused"}"#.utf8)
        let upstream = Data(#"{"code":"AI_UPSTREAM_ERROR","message":"failed"}"#.utf8)

        #expect(BillImportAPI.error(statusCode: 401, body: Data()) == .sessionExpired)
        #expect(BillImportAPI.error(statusCode: 429, body: dailyLimit) == .dailyLimit)
        #expect(BillImportAPI.error(statusCode: 429, body: perDay) == .dailyLimit)
        #expect(BillImportAPI.error(statusCode: 429, body: perMinute) == .unavailable)
        #expect(BillImportAPI.error(statusCode: 503, body: paused) == .unavailable)
        #expect(BillImportAPI.error(statusCode: 502, body: upstream) == .unavailable)
        #expect(BillImportAPI.error(statusCode: 404, body: Data()) == .unavailable)
    }

    @Test("没登录时不发请求，直接报没登录")
    func notSignedInFailsBeforeSending() async {
        let api = BillImportAPI(endpoint: URL(string: "https://example.invalid"), accessToken: {
            throw ServiceAuthError.notSignedIn
        })
        let request = BillImportCategorizeRequest(items: [], categories: [], locale: "en")

        await #expect(throws: BillImportAIError.notSignedIn) {
            _ = try await api.categorize(request)
        }
    }
}
