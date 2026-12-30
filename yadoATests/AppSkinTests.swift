import Foundation
import SwiftUI
import Testing
import UIKit
@testable import yadoA

/// 节日皮肤：到哪天收起、不认识的不显示、向后台问一次以后记在本机。
@MainActor
struct AppSkinTests {
    /// 某个时区的一个时刻。
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, timeZone: TimeZone) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
    }

    /// 临时的一份偏好设置。
    private func makeDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "AppSkinTests.\(UUID().uuidString)"))
    }

    @Test("最后一天按手机当地日期算，当天还在，第二天收起")
    func lastDayUsesLocalDate() throws {
        let setting = AppSkinSetting(skin: "new-year-2027", lastDay: "2027-01-31")
        let zones = ["Asia/Shanghai", "America/Los_Angeles"]
        for identifier in zones {
            let zone = try #require(TimeZone(identifier: identifier))
            let lastEvening = try date(2027, 1, 31, 23, timeZone: zone)
            let nextMorning = try date(2027, 2, 1, 0, timeZone: zone)
            #expect(setting.visibleSkin(at: lastEvening, timeZone: zone) == .newYear2027)
            #expect(setting.visibleSkin(at: nextMorning, timeZone: zone) == nil)
        }
    }

    @Test("没写最后一天就一直显示")
    func noLastDayNeverExpires() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let later = try date(2030, 6, 1, 12, timeZone: zone)
        let setting = AppSkinSetting(skin: "christmas", lastDay: nil)
        #expect(setting.visibleSkin(at: later, timeZone: zone) == .christmas)
    }

    @Test("没指定、不认识的皮肤都不显示")
    func unknownSkinIsHidden() {
        #expect(AppSkinSetting(skin: nil, lastDay: nil).visibleSkin(at: .now) == nil)
        #expect(AppSkinSetting(skin: "spring-festival-2099", lastDay: nil).visibleSkin(at: .now) == nil)
    }

    @Test("从没问到过时什么都不显示；问到以后记在本机，重新启动还在")
    func refreshIsRemembered() async throws {
        let defaults = try makeDefaults()
        let store = AppSkinStore(defaults: defaults)
        #expect(store.setting == nil)

        let endpoint = StubURLProtocol.register(statusCode: 200, body: Data(#"{"skin":"new-year-2027","lastDay":"2027-01-31"}"#.utf8))
        await store.refresh(isSignedIn: false, endpoint: endpoint, session: StubURLProtocol.makeSession())

        let expected = AppSkinSetting(skin: "new-year-2027", lastDay: "2027-01-31")
        #expect(store.setting == expected)
        #expect(AppSkinStore(defaults: defaults).setting == expected)
        let request = try #require(StubURLProtocol.recordedRequests(for: endpoint).first)
        #expect(request.url?.path() == "/v1/skins/yadoa")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("后台关掉以后跟着收起")
    func turningOffIsFollowed() async throws {
        let store = AppSkinStore(defaults: try makeDefaults())
        let on = StubURLProtocol.register(statusCode: 200, body: Data(#"{"skin":"christmas","lastDay":null}"#.utf8))
        await store.refresh(isSignedIn: false, endpoint: on, session: StubURLProtocol.makeSession())
        #expect(store.setting?.visibleSkin(at: .now) == .christmas)

        let off = StubURLProtocol.register(statusCode: 200, body: Data(#"{"skin":null,"lastDay":null}"#.utf8))
        await store.refresh(isSignedIn: false, endpoint: off, session: StubURLProtocol.makeSession())
        #expect(store.setting?.visibleSkin(at: .now) == nil)
    }

    @Test("服务器出错、没有这个接口时保留上次的")
    func failureKeepsLastSetting() async throws {
        let store = AppSkinStore(defaults: try makeDefaults())
        let good = StubURLProtocol.register(statusCode: 200, body: Data(#"{"skin":"christmas","lastDay":null}"#.utf8))
        await store.refresh(isSignedIn: false, endpoint: good, session: StubURLProtocol.makeSession())
        for status in [404, 503] {
            let bad = StubURLProtocol.register(statusCode: status, body: Data("{}".utf8))
            await store.refresh(isSignedIn: false, endpoint: bad, session: StubURLProtocol.makeSession())
            #expect(store.setting?.skin == "christmas")
        }
    }

    @Test("装饰只叠在上面：挂不挂皮肤，账户页的汇总卡片都一样大")
    func decorationsDoNotChangeLayout() {
        let sizes = ([AppSkin?.none] + AppSkin.allCases.map(Optional.some)).map { skin in
            UIHostingController(rootView: AccountSummaryCard(
                presentation: AccountSummaryPresentation.summary(for: [], locale: Locale(identifier: "zh-Hans"), currencyCode: "CNY"),
                showsMemberSeal: true,
                skin: skin
            ))
            .sizeThatFits(in: CGSize(width: 353, height: 1000))
        }
        #expect(Set(sizes.map(\.height)).count == 1)
        #expect(Set(sizes.map(\.width)).count == 1)
    }

    @Test("伸出列表一行的装饰整个画得出来，不被裁掉")
    func overflowOfListRowIsDrawn() async throws {
        // 红块 20×20，整个在行的上面；放进真的列表和窗口里画出来数
        let list = List {
            Color.clear
                .frame(height: 60)
                .overlay(alignment: .top) {
                    Color(red: 1, green: 0, blue: 0).frame(width: 20, height: 20).offset(y: -40)
                }
                .showsListRowOverflow()
                .listRowInsets(EdgeInsets(top: 12, leading: 2, bottom: 8, trailing: 2))
                .listRowBackground(Color.clear)
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 80, for: .scrollContent)

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        window.rootViewController = UIHostingController(rootView: list)
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(500))
        window.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { window.layer.render(in: $0.cgContext) }
        #expect(try redPixelCount(in: #require(image.cgImage)) >= 380)
    }

    /// 图里有多少个纯红的像素。
    private func redPixelCount(in image: CGImage) throws -> Int {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return stride(from: 0, to: pixels.count, by: 4).count {
            pixels[$0] > 200 && pixels[$0 + 1] < 60 && pixels[$0 + 2] < 60
        }
    }

    @Test("代号和后台约好了，不能改")
    func rawValuesAreStable() {
        let codes: [String] = AppSkin.allCases.map(\.rawValue)
        let expected: [String] = ["christmas", "new-year-2027"]
        #expect(codes == expected)
    }
}
