import Foundation
import Testing
import UIKit
@testable import yadoA

/// 验证公告：解析响应、谁能看到、弹几次、一次打开只弹一条、上报和补报、领礼物。
@Suite("公告")
@MainActor
struct AnnouncementTests {
    // MARK: - 假的服务器

    /// 按设定返回公告、记下收到的事件。
    private final class FakeAPI: AnnouncementFetching {
        var items: [Announcement] = []
        var fetchCount = 0
        var isOnline = true
        var claimError: AnnouncementClaimError?
        var events: [String] = []

        func fetch(language: String, isSignedIn: Bool) async throws -> [Announcement] {
            fetchCount += 1
            guard isOnline else { throw URLError(.notConnectedToInternet) }
            return items
        }

        func report(_ event: AnnouncementEvent, id: UUID, version: String, isSignedIn: Bool) async -> Bool {
            guard isOnline else { return false }
            events.append("\(event.rawValue)-\(isSignedIn ? "user" : "guest")")
            return true
        }

        func claim(id: UUID) async throws -> AnnouncementGiftResult {
            if let claimError { throw claimError }
            return AnnouncementGiftResult(points: 60, membershipDays: 0, membershipExpiresAt: nil)
        }
    }

    /// 现在。
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// 每个用例一份隔离的本机存储。
    private func makeDefaults() throws -> UserDefaults {
        let suiteName = "AnnouncementTests.\(UUID().uuidString)"
        return try #require(UserDefaults(suiteName: suiteName))
    }

    /// 一个不下载视频的公告状态。
    private func makeStore(_ defaults: UserDefaults, version: String = "1.8", isExistingUser: Bool = true) -> AnnouncementStore {
        let store = AnnouncementStore(defaults: defaults, currentVersion: version, loadMedia: { _ in .none })
        store.rememberFirstVersion(isOnboardingCompleted: isExistingUser)
        return store
    }

    /// 看一次；有该弹的就弹出来并记为看过。
    ///
    /// - Returns: 弹出的公告标题；没弹时为 nil。
    private func open(
        _ store: AnnouncementStore,
        _ api: FakeAPI,
        userID: String? = nil,
        isSuppressed: Bool = false,
        at time: Date? = nil
    ) async -> String? {
        let date = time ?? Self.now
        let audience = AnnouncementAudience(userID: userID, api: api)
        await store.check(audience: audience, language: "zh-Hans", isDark: false, isSuppressed: { isSuppressed }, now: date)
        store.presentPending()
        guard let presented = store.presented else { return nil }
        store.markShown(presented, now: date)
        return presented.announcement.title
    }

    /// 关掉弹层，切到后台，这次打开结束。
    private func leave(_ store: AnnouncementStore) {
        store.presented = nil
        store.endVisit()
    }

    private static let notice = Announcement(id: UUID(), kind: .notice, title: "通知", body: "正文")
    private static let gift = Announcement(
        id: UUID(),
        kind: .gift,
        title: "礼物",
        gift: Announcement.Gift(points: 60, pointsValidDays: 30, membershipDays: 0)
    )

    // MARK: - 解析

    @Test("解析响应：不认识的类型按通知，不认识的页面和非 https 网页当作没有按钮，坏掉的一条只跳过它自己")
    func decodesPage() throws {
        let json = """
        {"items":[
          {"id":"3f0e8a52-7f0b-4c55-9f5c-0d6f3c1b2a11","type":"feature","minVersion":"1.8","title":"A","body":null,
           "media":{"light":{"videoUrl":"https://a.example/a.mp4","imageUrl":"https://a.example/a.png"},"dark":null},
           "action":{"kind":"page","page":"budget"},"gift":null},
          {"id":"3f0e8a52-7f0b-4c55-9f5c-0d6f3c1b2a12","type":"party","minVersion":null,"title":"B","body":"b","media":null,
           "action":{"kind":"page","page":"moon"},"gift":null},
          {"id":"3f0e8a52-7f0b-4c55-9f5c-0d6f3c1b2a13","type":"notice","minVersion":null,"title":"C","body":"c","media":null,
           "action":{"kind":"web","url":"http://a.example"},"gift":null},
          {"id":"bad","type":"notice"}
        ]}
        """
        let items = try JSONDecoder().decode(AnnouncementAPI.Page.self, from: Data(json.utf8)).items
        #expect(items.count == 3)
        let first = try #require(items.first)
        #expect(first.kind == .feature)
        #expect(first.action == .page(.budget))
        let media = try #require(first.media)
        // 没有深色时用浅色
        #expect(media.clip(isDark: true) == media.light)
        #expect(items[1].kind == .notice)
        #expect(items[1].action == nil)
        #expect(items[2].action == nil)
    }

    @Test("解析领到的礼物，带到期时刻")
    func decodesGiftResult() throws {
        let json = #"{"points":0,"pointsExpiresAt":null,"membershipDays":7,"membershipExpiresAt":"2027-01-08T00:00:00.000Z","balance":10}"#
        let result = try JSONDecoder().decode(AnnouncementGiftResult.self, from: Data(json.utf8))
        #expect(result.membershipDays == 7)
        #expect(result.membershipExpiresAt == Date(timeIntervalSince1970: 1_799_366_400))

        // 不带毫秒的写法也认
        let wholeSecondJSON = #"{"points":0,"membershipDays":7,"membershipExpiresAt":"2027-01-08T00:00:00Z"}"#
        let wholeSecond = try JSONDecoder().decode(AnnouncementGiftResult.self, from: Data(wholeSecondJSON.utf8))
        #expect(wholeSecond.membershipExpiresAt == Date(timeIntervalSince1970: 1_799_366_400))
    }

    // MARK: - 弹给谁、弹几次

    @Test("普通公告只弹一次，下次打开、重启后都不再弹")
    func plainAnnouncementShowsOnce() async throws {
        let defaults = try makeDefaults()
        let api = FakeAPI()
        api.items = [Self.notice]
        let store = makeStore(defaults)
        #expect(await open(store, api) == "通知")
        leave(store)
        #expect(await open(store, api) == nil)
        #expect(await open(makeStore(defaults), api) == nil)
    }

    @Test("一次打开只弹一条，第二条留到下次打开")
    func showsOnePerVisit() async throws {
        let store = makeStore(try makeDefaults())
        let api = FakeAPI()
        api.items = [Self.notice, Self.gift]
        #expect(await open(store, api) == "通知")
        store.presented = nil
        #expect(store.hasPresentedThisVisit)
        #expect(await open(store, api) == nil)
        leave(store)
        #expect(await open(store, api) == "礼物")
    }

    @Test("新功能只弹给更新上来的老用户；新装的等到下一个版本的介绍才弹")
    func featureIsForUpgradedUsers() async throws {
        let feature = Announcement(id: UUID(), kind: .feature, minVersion: "1.9", title: "新功能")
        let api = FakeAPI()
        api.items = [feature]
        #expect(await open(makeStore(try makeDefaults(), version: "1.9"), api) == "新功能")

        let newUserDefaults = try makeDefaults()
        #expect(await open(makeStore(newUserDefaults, version: "1.9", isExistingUser: false), api) == nil)
        api.items = [Announcement(id: UUID(), kind: .feature, minVersion: "1.10", title: "下一个")]
        // 引导做完以后再启动，不会改成老用户
        #expect(await open(makeStore(newUserDefaults, version: "1.10"), api) == "下一个")
    }

    @Test("礼物只弹一次；没领就关掉的收进小纸条，点纸条能再打开，领到后纸条收起")
    func unclaimedGiftMovesToHint() async throws {
        let defaults = try makeDefaults()
        let store = makeStore(defaults)
        let api = FakeAPI()
        api.items = [Self.notice, Self.gift]
        #expect(await open(store, api, userID: "u1") == "通知")
        leave(store)
        // 还没弹过的礼物不写在纸条上，先弹
        #expect(store.hint == nil)
        #expect(await open(store, api, userID: "u1") == "礼物")
        // 弹着的时候纸条先不出来
        #expect(store.hint == nil)
        leave(store)
        #expect(store.hint?.id == Self.gift.id)

        // 过几天、重启后都不再弹，纸条还在
        let later = Self.now + 86_400 * 5
        let restarted = makeStore(defaults)
        #expect(restarted.hint == nil)
        #expect(await open(restarted, api, userID: "u1", at: later) == nil)
        #expect(restarted.hint?.id == Self.gift.id)

        restarted.reopenHint()
        let presented = try #require(restarted.presented)
        restarted.markShown(presented, now: later)
        #expect(presented.announcement.id == Self.gift.id)
        #expect(restarted.hasPresentedThisVisit)
        // 从纸条打开的，纸条留在原处
        #expect(restarted.hint?.id == Self.gift.id)
        let result = try await restarted.claim(presented)
        #expect(result.points == 60)
        #expect(restarted.hint == nil)
        leave(restarted)
        #expect(await open(restarted, api, userID: "u1", at: later + 86_400) == nil)
        #expect(restarted.hint == nil)
    }

    @Test("服务器不再给的礼物，纸条跟着收起；换了账号各看各的")
    func hintFollowsServerAndAccount() async throws {
        let store = makeStore(try makeDefaults())
        let api = FakeAPI()
        api.items = [Self.gift]
        #expect(await open(store, api, userID: "u1") == "礼物")
        store.presented = nil
        #expect(store.hint?.id == Self.gift.id)

        // 这次已经弹过，换账号不再弹；u2 没看过这份，纸条也不写
        #expect(await open(store, api, userID: "u2") == nil)
        #expect(store.hint == nil)
        #expect(await open(store, api, userID: "u1") == nil)
        #expect(store.hint?.id == Self.gift.id)

        leave(store)
        api.items = []
        #expect(await open(store, api, userID: "u1", at: Self.now + 86_400) == nil)
        #expect(store.hint == nil)
    }

    // MARK: - 刚弹出就划掉的

    /// 弹出来过几秒关掉弹层。
    private func close(_ store: AnnouncementStore, isSwiped: Bool, after seconds: TimeInterval, shownAt: Date? = nil) throws {
        let presented = try #require(store.presented)
        store.presented = nil
        store.markClosed(presented, isSwiped: isSwiped, now: (shownAt ?? Self.now) + seconds)
    }

    @Test("很快就划掉的写在小纸条上，重启后还在；从纸条打开再怎么关都算看过")
    func quickSwipeMovesToHint() async throws {
        let defaults = try makeDefaults()
        let store = makeStore(defaults)
        let api = FakeAPI()
        api.items = [Self.notice]
        #expect(await open(store, api) == "通知")
        #expect(store.hint == nil)
        try close(store, isSwiped: true, after: 1.9)
        #expect(store.hint?.id == Self.notice.id)

        let later = Self.now + 86_400
        let restarted = makeStore(defaults)
        // 不再自己弹
        #expect(await open(restarted, api, at: later) == nil)
        #expect(restarted.hint?.id == Self.notice.id)
        restarted.reopenHint()
        restarted.markShown(try #require(restarted.presented), now: later)
        // 弹着的时候纸条留在原处
        #expect(restarted.hint?.id == Self.notice.id)
        try close(restarted, isSwiped: true, after: 1, shownAt: later)
        #expect(restarted.hint == nil)
        #expect(await open(makeStore(defaults), api, at: later) == nil)
    }

    @Test("过了两秒才划掉的、点了按钮的（再快也算），不写在小纸条上")
    func readAnnouncementLeavesNoHint() async throws {
        for (isSwiped, seconds) in [(true, AnnouncementStore.quickSwipeLimit), (false, 0.3)] {
            let store = makeStore(try makeDefaults())
            let api = FakeAPI()
            api.items = [Self.notice]
            #expect(await open(store, api) == "通知")
            try close(store, isSwiped: isSwiped, after: seconds)
            #expect(store.hint == nil)
        }
    }

    @Test("划掉的公告：点「×」不再写，满三天不再写，停用了跟着收起")
    func swipedHintGoesAway() async throws {
        let api = FakeAPI()
        /// 弹出来、很快划掉，写在纸条上的一份状态。
        func makeSwiped() async throws -> AnnouncementStore {
            api.items = [Self.notice]
            let store = makeStore(try makeDefaults())
            #expect(await open(store, api) == "通知")
            try close(store, isSwiped: true, after: 1)
            store.endVisit()
            #expect(store.hint != nil)
            return store
        }

        let dismissed = try await makeSwiped()
        dismissed.dismissHint()
        #expect(dismissed.hint == nil)
        #expect(await open(dismissed, api, at: Self.now + 86_400) == nil)
        #expect(dismissed.hint == nil)

        let expired = try await makeSwiped()
        #expect(await open(expired, api, at: Self.now + AnnouncementStore.hintLifetime - 60) == nil)
        #expect(expired.hint != nil)
        #expect(await open(expired, api, at: Self.now + AnnouncementStore.hintLifetime + 60) == nil)
        #expect(expired.hint == nil)

        let stopped = try await makeSwiped()
        api.items = []
        #expect(await open(stopped, api, at: Self.now + 86_400) == nil)
        #expect(stopped.hint == nil)
    }

    @Test("没领的礼物排在划掉的公告前面；礼物点「×」还留着")
    func giftHintComesFirst() async throws {
        let store = makeStore(try makeDefaults())
        let api = FakeAPI()
        api.items = [Self.notice, Self.gift]
        #expect(await open(store, api, userID: "u1") == "通知")
        try close(store, isSwiped: true, after: 1)
        store.endVisit()
        #expect(await open(store, api, userID: "u1") == "礼物")
        try close(store, isSwiped: true, after: 1)
        #expect(store.hint?.id == Self.gift.id)
        store.dismissHint()
        #expect(store.hint?.id == Self.gift.id)

        store.reopenHint()
        _ = try await store.claim(try #require(store.presented))
        store.presented = nil
        #expect(store.hint?.id == Self.notice.id)
    }

    @Test("旧版本存的观看记录没有划掉的时刻，照样读得出来")
    func readsOldRecords() throws {
        let json = #"{"shownCount":1,"lastShownAt":0,"isFinished":true}"#
        let record = try JSONDecoder().decode(AnnouncementStore.Record.self, from: Data(json.utf8))
        #expect(record.swipedAt == nil)
        #expect(record.isFinished)
    }

    @Test("没登录时从纸条点「登录后领取」：这个账号以前弹过也再弹一次")
    func reopenedGiftShowsAfterSignIn() async throws {
        let store = makeStore(try makeDefaults())
        let api = FakeAPI()
        api.items = [Self.gift]
        #expect(await open(store, api, userID: "u1") == "礼物")
        leave(store)
        #expect(await open(store, api) == "礼物")
        leave(store)
        #expect(await open(store, api) == nil)
        store.reopenHint()
        #expect(store.presented != nil)
        store.allowPresentingAfterSignIn()
        store.presented = nil
        #expect(await open(store, api, userID: "u1") == "礼物")
    }

    @Test("没登录时看过礼物，点「登录后领取」，登录后马上再弹")
    func giftShowsAgainAfterSignIn() async throws {
        let store = makeStore(try makeDefaults())
        let api = FakeAPI()
        api.items = [Self.gift]
        #expect(await open(store, api) == "礼物")
        store.allowPresentingAfterSignIn()
        store.presented = nil
        #expect(await open(store, api, userID: "u1") == "礼物")
    }

    @Test("点了「登录后领取」却没登录：这次打开不再弹别的；之后真的登录了才再弹")
    func cancelledSignInDoesNotShowAnother() async throws {
        let store = makeStore(try makeDefaults())
        let api = FakeAPI()
        api.items = [Self.gift, Self.notice]
        #expect(await open(store, api) == "礼物")
        store.allowPresentingAfterSignIn()
        store.presented = nil
        #expect(await open(store, api) == nil)
        #expect(store.hasPresentedThisVisit)
        #expect(await open(store, api, userID: "u1") == "礼物")
    }

    @Test("登录领到礼物后退出登录，不再提醒；换个账号照样能领")
    func claimedGiftStaysQuietAfterSignOut() async throws {
        let store = makeStore(try makeDefaults())
        let api = FakeAPI()
        api.items = [Self.gift]
        #expect(await open(store, api) == "礼物")
        store.allowPresentingAfterSignIn()
        store.presented = nil
        #expect(await open(store, api, userID: "u1") == "礼物")
        let presented = try #require(store.presented)
        _ = try await store.claim(presented)
        leave(store)

        let later = Self.now + 86_400 * 2
        #expect(await open(store, api, at: later) == nil)
        #expect(await open(store, api, userID: "u2", at: later) == "礼物")
    }

    @Test("公告还开着就切到后台，回来仍算这次弹过；关掉后再切走才清掉")
    func keepsVisitFlagWhilePresented() async throws {
        let store = makeStore(try makeDefaults())
        let api = FakeAPI()
        api.items = [Self.notice]
        #expect(await open(store, api) == "通知")
        store.endVisit()
        #expect(store.hasPresentedThisVisit)
        store.presented = nil
        store.endVisit()
        #expect(!store.hasPresentedThisVisit)
    }

    @Test("从小组件进来的不弹，也不算看过；断网时不弹，恢复后照常")
    func skipsWhenSuppressedOrOffline() async throws {
        let store = makeStore(try makeDefaults())
        let api = FakeAPI()
        api.items = [Self.notice]
        #expect(await open(store, api, isSuppressed: true) == nil)
        leave(store)
        #expect(await open(store, api) == "通知")

        let offline = makeStore(try makeDefaults())
        api.isOnline = false
        #expect(await open(offline, api) == nil)
        #expect(!offline.isDeciding)
        leave(offline)
        api.isOnline = true
        #expect(await open(offline, api) == "通知")
    }

    @Test("短时间内反复打开不重复向服务器取；换了账号马上重新取")
    func reusesRecentFetch() async throws {
        let store = makeStore(try makeDefaults())
        let api = FakeAPI()
        _ = await open(store, api)
        _ = await open(store, api, at: Self.now + 60)
        #expect(api.fetchCount == 1)
        _ = await open(store, api, userID: "u1", at: Self.now + 60)
        #expect(api.fetchCount == 2)
        _ = await open(store, api, userID: "u1", at: Self.now + 3600)
        #expect(api.fetchCount == 3)
    }

    @Test("礼物的视频和静态图没下到，下次检查时再下")
    func retriesFailedGiftMedia() async throws {
        let url = try #require(URL(string: "https://a.example/gift"))
        let clip = Announcement.Clip(videoUrl: url, imageUrl: url)
        let gift = Announcement(
            id: UUID(),
            kind: .gift,
            title: "礼物",
            media: Announcement.Media(light: clip, dark: nil),
            gift: Announcement.Gift(points: 60, pointsValidDays: 30, membershipDays: 0)
        )
        var loadCount = 0
        let store = AnnouncementStore(defaults: try makeDefaults(), currentVersion: "1.8", loadMedia: { _ -> AnnouncementMedia in
            loadCount += 1
            return loadCount == 1 ? AnnouncementMedia.none : AnnouncementMedia(image: UIImage())
        })
        store.rememberFirstVersion(isOnboardingCompleted: true)
        let api = FakeAPI()
        api.items = [gift]
        #expect(await open(store, api) == "礼物")
        leave(store)
        #expect(await open(store, api) == nil)
        // 预下载不用等，这里让它跑完
        await settle()
        store.reopenHint()
        #expect(store.presented?.media.image != nil)
        #expect(loadCount == 2)
    }

    // MARK: - 领取和上报

    @Test("网络失败可以再领；已经结束的不再弹")
    func claimErrors() async throws {
        let store = makeStore(try makeDefaults())
        let api = FakeAPI()
        api.items = [Self.gift]
        _ = await open(store, api, userID: "u1")
        let presented = try #require(store.presented)
        api.claimError = .retryable
        await #expect(throws: AnnouncementClaimError.retryable) { try await store.claim(presented) }
        api.claimError = .ended
        await #expect(throws: AnnouncementClaimError.ended) { try await store.claim(presented) }
        leave(store)
        // 已经结束的也不留在纸条上
        #expect(store.hint == nil)
        #expect(await open(store, api, userID: "u1", at: Self.now + 86_400 * 2) == nil)
    }

    @Test("事件没报出去的留着，下次打开按先后补报；换了账号的不记到别人头上")
    func queuesEventsUntilOnline() async throws {
        let defaults = try makeDefaults()
        let store = makeStore(defaults)
        let api = FakeAPI()
        api.items = [Self.notice]
        #expect(await open(store, api) == "通知")
        await settle()
        #expect(api.events == ["shown-guest"])

        api.isOnline = false
        let presented = try #require(store.presented)
        store.report(.acknowledge, for: presented)
        await settle()
        leave(store)
        #expect(api.events == ["shown-guest"])
        api.isOnline = true
        _ = await open(store, api, userID: "u1")
        await settle()
        // 没登录时做的事不报成 u1 做的，直接丢掉
        #expect(api.events == ["shown-guest"])

        store.report(.primary, for: presented)
        await settle()
        #expect(api.events == ["shown-guest", "primary-user"])
    }

    @Test("点「知道了」和划掉分开报，名字和 yado_hub 的一致")
    func reportsHowItWasClosed() async throws {
        let store = makeStore(try makeDefaults())
        let api = FakeAPI()
        api.items = [Self.notice]
        #expect(await open(store, api) == "通知")
        let presented = try #require(store.presented)
        store.report(.acknowledge, for: presented)
        store.report(.swipe, for: presented)
        await settle()
        #expect(api.events == ["shown-guest", "acknowledge-guest", "swipe-guest"])
    }

    @Test("开发页预览不记看过、不上报、不真的领")
    func previewLeavesNoTrace() async throws {
        let store = makeStore(try makeDefaults())
        store.presentPreview(.previewGift)
        let presented = try #require(store.presented)
        store.markShown(presented)
        store.report(.primary, for: presented)
        let result = try await store.claim(presented)
        #expect(result.points == 60)
        #expect(store.canShow(presented.announcement, userID: nil))
        #expect(store.hint == nil)

        // 很快就划掉的示例也露出纸条，打开看过就收起
        store.presented = nil
        store.presentPreview(.previewFeature)
        let feature = try #require(store.presented)
        store.markShown(feature, now: Self.now)
        try close(store, isSwiped: true, after: 1)
        #expect(store.hint?.id == feature.id)
        #expect(store.canShow(feature.announcement, userID: nil))
        store.reopenHint()
        try close(store, isSwiped: false, after: 1)
        #expect(store.hint == nil)
    }

    @Test("到账的轻提示：点数只写单独送的；正在订阅的写天数先存着；只送会员时不提点数")
    func doneMessage() {
        let locale = Locale(identifier: "zh-Hans")
        let saved = AnnouncementGiftResult(points: 60, membershipDays: 7, membershipExpiresAt: nil)
        #expect(AnnouncementModifier.message(for: saved, locale: locale) == "60 点已到账\n7 天会员已存好，订阅结束后接上")
        let started = AnnouncementGiftResult(points: 0, membershipDays: 7, membershipExpiresAt: Self.now)
        #expect(AnnouncementModifier.message(for: started, locale: locale).hasPrefix("会员已开通，到 "))
    }

    /// 让排着的上报任务跑完。
    private func settle() async {
        for _ in 0 ..< 20 {
            await Task.yield()
        }
    }
}
