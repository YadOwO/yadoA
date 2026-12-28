import Foundation
import Testing
import UIKit
@testable import yadoA

@Suite("修改资料：头像与昵称经 yado_hub 保存")
@MainActor
struct ProfileUpdateTests {
    // MARK: - 请求构造

    @Test("换头像：PUT /v1/profile/yadoa/avatar，请求体是 JPEG 原始字节")
    func avatarRequestShape() throws {
        let api = ProfileAPI(endpoint: URL(string: "https://hub.example.com")!) { "token" }
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02])
        let request = api.makeURLRequest(.avatar, body: jpeg, token: "abc")

        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString == "https://hub.example.com/v1/profile/yadoa/avatar")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "image/jpeg")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        #expect(request.value(forHTTPHeaderField: AppVersion.headerName) != nil)
        #expect(request.httpBody == jpeg)
        #expect(request.timeoutInterval == ProfileAPI.requestTimeout)
    }

    @Test("改昵称：PUT /v1/profile/yadoa/name，JSON 请求体")
    func nameRequestShape() {
        let api = ProfileAPI(endpoint: URL(string: "https://hub.example.com")!) { "token" }
        let request = api.makeURLRequest(.name, body: Data("{}".utf8), token: "abc")

        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString == "https://hub.example.com/v1/profile/yadoa/name")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }

    @Test("清空昵称时请求体显式写出 null，不省略字段")
    func clearingNameEncodesNull() throws {
        let cleared = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ProfileAPI.NameBody(name: nil)))
        let clearedObject = try #require(cleared as? [String: Any])
        #expect(clearedObject.keys.contains("name"))
        #expect(clearedObject["name"] is NSNull)

        let named = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ProfileAPI.NameBody(name: "芽豆")))
        #expect(named as? [String: String] == ["name": "芽豆"])
    }

    // MARK: - 接口调用

    @Test("换头像返回 200：取出头像地址，只发一个请求")
    func uploadsAvatar() async throws {
        let endpoint = StubURLProtocol.register(
            statusCode: 200,
            body: Data(#"{"avatarUrl":"https://avatar.yado1225.top/prod/yadoa/u1/a.jpg"}"#.utf8)
        )
        let api = ProfileAPI(endpoint: endpoint, session: StubURLProtocol.makeSession()) { "hub-token" }
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])

        let url = try await api.updateAvatar(jpegData: jpeg)

        #expect(url.absoluteString == "https://avatar.yado1225.top/prod/yadoa/u1/a.jpg")
        let requests = StubURLProtocol.recordedRequests(for: endpoint)
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.url?.path() == "/v1/profile/yadoa/avatar")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer hub-token")
        #expect(request.httpBody == jpeg)
    }

    @Test("改昵称返回 200：用 hub 保存后的名字，清空时为 nil")
    func updatesName() async throws {
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Data(#"{"name":"芽豆"}"#.utf8))
        let api = ProfileAPI(endpoint: endpoint, session: StubURLProtocol.makeSession()) { "hub-token" }
        #expect(try await api.updateName(" 芽豆 ") == "芽豆")
        let request = try #require(StubURLProtocol.recordedRequests(for: endpoint).first)
        let sent = try #require(request.httpBody)
        #expect(try JSONSerialization.jsonObject(with: sent) as? [String: String] == ["name": " 芽豆 "])

        let clearedEndpoint = StubURLProtocol.register(statusCode: 200, body: Data(#"{"name":null}"#.utf8))
        let clearedAPI = ProfileAPI(endpoint: clearedEndpoint, session: StubURLProtocol.makeSession()) { "hub-token" }
        #expect(try await clearedAPI.updateName(nil) == nil)
    }

    @Test("审核没通过：422 CONTENT_REJECTED 分别映射成头像、昵称被拒")
    func rejectionIsMapped() async {
        let avatarEndpoint = StubURLProtocol.register(
            statusCode: 422,
            body: Data(#"{"code":"CONTENT_REJECTED","message":"x","details":{"field":"avatar"}}"#.utf8)
        )
        let avatarAPI = ProfileAPI(endpoint: avatarEndpoint, session: StubURLProtocol.makeSession()) { "t" }
        await #expect(throws: ProfileUpdateError.avatarRejected) {
            _ = try await avatarAPI.updateAvatar(jpegData: Data([0xFF, 0xD8, 0xFF]))
        }

        let nameEndpoint = StubURLProtocol.register(
            statusCode: 422,
            body: Data(#"{"code":"CONTENT_REJECTED","message":"x","details":{"field":"name"}}"#.utf8)
        )
        let nameAPI = ProfileAPI(endpoint: nameEndpoint, session: StubURLProtocol.makeSession()) { "t" }
        await #expect(throws: ProfileUpdateError.nameRejected) {
            _ = try await nameAPI.updateName("x")
        }
    }

    @Test("拿不到 hub 凭证：未登录或登录失效都提示重新登录，不发请求")
    func missingTokenDoesNotSend() async {
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Data(#"{"name":"x"}"#.utf8))
        let api = ProfileAPI(endpoint: endpoint, session: StubURLProtocol.makeSession()) {
            throw ServiceAuthError.sessionExpired
        }
        await #expect(throws: ProfileUpdateError.notSignedIn) {
            _ = try await api.updateName("x")
        }
        #expect(StubURLProtocol.recordedRequests(for: endpoint).isEmpty)
    }

    @Test("200 但响应不合契约按保存失败处理")
    func invalidSuccessBodyIsSaveFailed() async {
        let endpoint = StubURLProtocol.register(statusCode: 200, body: Data(#"{"nope":1}"#.utf8))
        let api = ProfileAPI(endpoint: endpoint, session: StubURLProtocol.makeSession()) { "t" }
        await #expect(throws: ProfileUpdateError.saveFailed) {
            _ = try await api.updateAvatar(jpegData: Data([0xFF, 0xD8, 0xFF]))
        }
    }

    // MARK: - 错误映射

    @Test("各状态码和错误码映射成对应错误")
    func errorMapping() {
        /// 拼一个 hub 错误响应体。
        func body(_ code: String) -> Data {
            Data(#"{"code":"\#(code)","message":"x"}"#.utf8)
        }
        let empty = Data()

        #expect(ProfileAPI.error(route: .avatar, statusCode: 400, body: body("BAD_REQUEST")) == .invalidImage)
        #expect(ProfileAPI.error(route: .avatar, statusCode: 413, body: body("PAYLOAD_TOO_LARGE")) == .invalidImage)
        #expect(ProfileAPI.error(route: .name, statusCode: 400, body: body("BAD_REQUEST")) == .saveFailed)
        #expect(ProfileAPI.error(route: .avatar, statusCode: 401, body: empty) == .notSignedIn)
        // 没带 details.field 时按请求的接口判断
        #expect(ProfileAPI.error(route: .avatar, statusCode: 422, body: body("CONTENT_REJECTED")) == .avatarRejected)
        #expect(ProfileAPI.error(route: .name, statusCode: 422, body: body("CONTENT_REJECTED")) == .nameRejected)
        #expect(ProfileAPI.error(route: .name, statusCode: 422, body: body("OTHER")) == .saveFailed)
        #expect(ProfileAPI.error(route: .name, statusCode: 426, body: empty) == .upgradeRequired)
        #expect(ProfileAPI.error(route: .name, statusCode: 429, body: body("TOO_MANY_REQUESTS")) == .rateLimited)
        #expect(
            ProfileAPI.error(route: .avatar, statusCode: 502, body: body("CONTENT_MODERATION_UNAVAILABLE"))
                == .moderationUnavailable
        )
        #expect(ProfileAPI.error(route: .avatar, statusCode: 502, body: body("PROFILE_UPDATE_FAILED")) == .saveFailed)
        #expect(ProfileAPI.error(route: .avatar, statusCode: 503, body: body("SERVICE_NOT_CONFIGURED")) == .avatarUnavailable)
        #expect(ProfileAPI.error(route: .name, statusCode: 503, body: body("SERVICE_NOT_CONFIGURED")) == .saveFailed)
        #expect(ProfileAPI.error(route: .avatar, statusCode: 500, body: empty) == .saveFailed)
    }

    @Test("每种资料保存错误都有中英文文案")
    func errorsAreLocalized() {
        let errors: [ProfileUpdateError] = [
            .invalidImage, .notSignedIn, .avatarRejected, .nameRejected, .rateLimited,
            .moderationUnavailable, .avatarUnavailable, .upgradeRequired, .network, .saveFailed,
        ]
        for error in errors {
            for identifier in ["en", "zh-Hans", "zh-Hant"] {
                #expect(
                    AccountLocalization.string(error.localizationKey, locale: Locale(identifier: identifier))
                        != error.localizationKey
                )
            }
        }
    }

    // MARK: - 图片处理

    @Test("头像图片居中裁成正方形，并限制最大边长和大小")
    func imageProcessorCropsToSquare() throws {
        let wide = makeImage(size: CGSize(width: 1600, height: 900))
        let wideData = try AvatarImageProcessor.process(wide)
        #expect(wideData.count <= ProfileAPI.avatarMaxBytes)
        let wideOutput = try #require(UIImage(data: wideData))
        #expect(wideOutput.size.width == AvatarImageProcessor.outputSide)
        #expect(wideOutput.size.height == AvatarImageProcessor.outputSide)

        // 小图不放大，只裁成正方形
        let small = makeImage(size: CGSize(width: 300, height: 200))
        let smallOutput = try #require(UIImage(data: try AvatarImageProcessor.process(small)))
        #expect(smallOutput.size == CGSize(width: 200, height: 200))
    }

    @Test("裁剪前解码：大图缩到上限以内、比例不变，小图不放大")
    func decodeForCroppingLimitsSize() throws {
        let limit = CGFloat(AvatarImageProcessor.croppingMaxPixelSize)
        let largeData = try #require(makeImage(size: CGSize(width: limit * 2, height: limit)).jpegData(compressionQuality: 0.5))
        let large = try AvatarImageProcessor.decodeForCropping(largeData)
        #expect(large.size == CGSize(width: limit, height: limit / 2))

        let smallData = try #require(makeImage(size: CGSize(width: 300, height: 200)).pngData())
        let small = try AvatarImageProcessor.decodeForCropping(smallData)
        #expect(small.size == CGSize(width: 300, height: 200))
    }

    @Test("裁剪前解码：按方向信息摆正，竖拍的照片不会躺着")
    func decodeForCroppingAppliesOrientation() throws {
        let landscape = try #require(makeImage(size: CGSize(width: 400, height: 200)).cgImage)
        let rotated = UIImage(cgImage: landscape, scale: 1, orientation: .right)
        let data = try #require(rotated.jpegData(compressionQuality: 0.8))
        let decoded = try AvatarImageProcessor.decodeForCropping(data)
        #expect(decoded.imageOrientation == .up)
        #expect(decoded.size == CGSize(width: 200, height: 400))
    }

    @Test("无法解析的数据视为无效图片")
    func invalidImageDataThrows() {
        #expect(throws: ProfileUpdateError.invalidImage) {
            try AvatarImageProcessor.decodeForCropping(Data("not an image".utf8))
        }
    }

    /// 生成指定像素尺寸的纯色测试图片。
    private func makeImage(size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}
