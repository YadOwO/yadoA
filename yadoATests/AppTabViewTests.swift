import Foundation
import Testing
@testable import yadoA

@Suite("应用一级导航")
struct AppTabViewTests {
    @Test("当前提供记账、图表、账户和我的四个入口")
    func exposesFourTabsAndStartsOnHome() {
        #expect(AppTab.allCases == [.home, .charts, .accounts, .profile])
        #expect(AppTab.home.symbolName == "book")
        #expect(AppTab.charts.symbolName == "chart.bar.xaxis")
        #expect(AppTab.accounts.symbolName == "creditcard")
        #expect(AppTab.profile.symbolName == "person.crop.circle")
    }

    @Test("Tab 与记账页占位文案支持中英文")
    func navigationLocalizationHonorsExplicitLocale() {
        let english = Locale(identifier: "en")
        let simplifiedChinese = Locale(identifier: "zh-Hans")

        #expect(AppTab.home.title(locale: english) == "Ledger")
        #expect(AppTab.home.title(locale: simplifiedChinese) == "记账")
        #expect(AppTab.charts.title(locale: english) == "Charts")
        #expect(AppTab.charts.title(locale: simplifiedChinese) == "图表")
        #expect(AppTab.accounts.title(locale: english) == "Accounts")
        #expect(AppTab.accounts.title(locale: simplifiedChinese) == "账户")
        #expect(AppTab.profile.title(locale: english) == "Profile")
        #expect(AppTab.profile.title(locale: simplifiedChinese) == "我的")
        #expect(AccountLocalization.string("bookkeeping.search.title", locale: english) == "Search")
        #expect(
            AccountLocalization.string("bookkeeping.search.title", locale: simplifiedChinese) == "搜索记账"
        )
        #expect(
            AccountLocalization.string("home.overview.title", locale: english)
                == "Financial Overview"
        )
        #expect(
            AccountLocalization.string("home.overview.title", locale: simplifiedChinese)
                == "财务总览"
        )
    }

    @Test("启动页面可选记账或账户，未设置或值无效时回退记账页")
    func startPageResolvesStoredPreference() throws {
        let suiteName = "AppTabViewTests.startPage"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(AppStartPage.allCases == [.home, .accounts])
        #expect(AppStartPage.stored(in: defaults) == .home)

        defaults.set(AppStartPage.accounts.rawValue, forKey: AppStartPage.storageKey)
        #expect(AppStartPage.stored(in: defaults) == .accounts)
        #expect(AppStartPage.stored(in: defaults).tab == .accounts)

        defaults.set("charts", forKey: AppStartPage.storageKey)
        #expect(AppStartPage.stored(in: defaults) == .home)
    }

    @Test("启动页面对应的 Tab 排在第一位，其余顺序不变且我的在最右")
    func tabOrderPutsStartPageFirst() {
        #expect(AppTab.ordered(startingWith: .home) == [.home, .charts, .accounts, .profile])
        #expect(AppTab.ordered(startingWith: .accounts) == [.accounts, .home, .charts, .profile])
        #expect(AppTab.ordered(startingWith: .profile) == AppTab.allCases)
    }

    @Test("启动页面设置文案支持中英文")
    func startPageLocalizationHonorsExplicitLocale() {
        let english = Locale(identifier: "en")
        let simplifiedChinese = Locale(identifier: "zh-Hans")

        #expect(AccountLocalization.string("profile.start_page.title", locale: english) == "Open on Launch")
        #expect(AccountLocalization.string("profile.start_page.title", locale: simplifiedChinese) == "启动页面")
        #expect(
            AccountLocalization.string(AppStartPage.accounts.titleLocalizationKey, locale: simplifiedChinese)
                == "账户"
        )
    }

    @MainActor
    @Test("「我的」角标：未读条数优先，今天没签到且今天没去过「我的」时显示圆点")
    func profileTabBadgePrefersUnreadThenCheckInDot() {
        let notCheckedIn = AICheckInStatus(date: "2026-12-16", checkedIn: false, checkIn: nil, minPoints: 1, maxPoints: 20)
        let checkedIn = AICheckInStatus(date: "2026-12-16", checkedIn: true, checkIn: nil, minPoints: 1, maxPoints: 20)

        // 未读回复比签到要紧
        #expect(
            ProfileTabBadge.resolve(unreadFeedbackCount: 2, checkInStatus: notCheckedIn, checkInSeenDate: "")
                == .count(2)
        )
        // 今天没签、没看过：圆点；看过的是前一天也照样显示
        #expect(
            ProfileTabBadge.resolve(unreadFeedbackCount: 0, checkInStatus: notCheckedIn, checkInSeenDate: "")
                == .checkInDot
        )
        #expect(
            ProfileTabBadge.resolve(unreadFeedbackCount: 0, checkInStatus: notCheckedIn, checkInSeenDate: "2026-12-15")
                == .checkInDot
        )
        // 今天已经去过「我的」页、已经签过、或者没拿到签到状态（未登录、离线）：不显示
        #expect(
            ProfileTabBadge.resolve(unreadFeedbackCount: 0, checkInStatus: notCheckedIn, checkInSeenDate: "2026-12-16")
                == ProfileTabBadge.none
        )
        #expect(
            ProfileTabBadge.resolve(unreadFeedbackCount: 0, checkInStatus: checkedIn, checkInSeenDate: "")
                == ProfileTabBadge.none
        )
        #expect(
            ProfileTabBadge.resolve(unreadFeedbackCount: 0, checkInStatus: nil, checkInSeenDate: "")
                == ProfileTabBadge.none
        )
        #expect(ProfileTabBadge.none.label == nil)
        #expect(ProfileTabBadge.checkInDot.label != nil)
    }

    @MainActor
    @Test("签到圆点看过日期按账号分别记：换账号同一天仍会提醒，换回来的账号不受影响")
    func checkInSeenDateIsStoredPerUser() throws {
        let suiteName = "AppTabViewTests.checkInSeen.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let notCheckedIn = AICheckInStatus(date: "2026-12-16", checkedIn: false, checkIn: nil, minPoints: 1, maxPoints: 20)
        let aliceKey = ProfileTabBadge.checkInSeenDateKey(for: "alice")
        let bobKey = ProfileTabBadge.checkInSeenDateKey(for: "bob")
        #expect(aliceKey != bobKey)
        #expect(ProfileTabBadge.checkInSeenDate(for: "alice", defaults: defaults) == "")

        // alice 今天在「我的」页看过签到气泡
        ProfileTabBadge.markCheckInSeen("2026-12-16", for: "alice", defaults: defaults)
        let aliceSeen = ProfileTabBadge.checkInSeenDate(for: "alice", defaults: defaults)
        #expect(aliceSeen == "2026-12-16")
        #expect(ProfileTabBadge.resolve(unreadFeedbackCount: 0, checkInStatus: notCheckedIn, checkInSeenDate: aliceSeen) == ProfileTabBadge.none)

        // 换成 bob：bob 没看过，同一天仍显示圆点
        let bobSeen = ProfileTabBadge.checkInSeenDate(for: "bob", defaults: defaults)
        #expect(bobSeen == "")
        #expect(ProfileTabBadge.resolve(unreadFeedbackCount: 0, checkInStatus: notCheckedIn, checkInSeenDate: bobSeen) == .checkInDot)

        // bob 自己也看过了，alice 的记录还在
        ProfileTabBadge.markCheckInSeen("2026-12-16", for: "bob", defaults: defaults)
        let bobSeenAfter = ProfileTabBadge.checkInSeenDate(for: "bob", defaults: defaults)
        let aliceSeenAfter = ProfileTabBadge.checkInSeenDate(for: "alice", defaults: defaults)
        #expect(bobSeenAfter == "2026-12-16")
        #expect(aliceSeenAfter == "2026-12-16")

        // 两套服务器上的老账号用户 ID 相同：按“地区:用户 ID”分开记，一边看过不影响另一边
        let mainlandAccount = ServerRegion.mainland.accountKey(for: "alice")
        let globalAccount = ServerRegion.global.accountKey(for: "alice")
        let mainlandKey = ProfileTabBadge.checkInSeenDateKey(for: mainlandAccount)
        let globalKey = ProfileTabBadge.checkInSeenDateKey(for: globalAccount)
        #expect(mainlandKey != globalKey)
        ProfileTabBadge.markCheckInSeen("2026-12-16", for: mainlandAccount, defaults: defaults)
        let mainlandSeen = ProfileTabBadge.checkInSeenDate(for: mainlandAccount, defaults: defaults)
        let globalSeen = ProfileTabBadge.checkInSeenDate(for: globalAccount, defaults: defaults)
        #expect(mainlandSeen == "2026-12-16")
        #expect(globalSeen == "")
    }

    @Test("签到领点数按钮的文案三种语言齐全")
    func checkInButtonLocalization() {
        #expect(AccountLocalization.string("voice.turn.checkIn", locale: Locale(identifier: "en")) == "Check In")
        #expect(AccountLocalization.string("voice.turn.checkIn", locale: Locale(identifier: "zh-Hans")) == "签到领点数")
        #expect(AccountLocalization.string("voice.turn.checkIn", locale: Locale(identifier: "zh-Hant")) == "簽到領點數")
    }
}
