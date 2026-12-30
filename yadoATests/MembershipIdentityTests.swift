import Foundation
import Testing
@testable import yadoA

/// 验证会员身份：页头和首页的会员印只给真会员和开发页指定的会员，「我的」页会员栏按会员信息排出几格。
@Suite("会员身份")
@MainActor
struct MembershipIdentityTests {
    @Test("会员印：不是会员不盖；开发页指定成会员盖；UI 自动化和宣传图的「一律当作会员」只解锁功能、不盖")
    func sealFollowsRealMembership() throws {
        let suite = "membership.identity.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = makeStore(defaults: defaults)
        #expect(store.showsMemberMark == false)

        store.setDebugOverride(.member)
        #expect(store.showsMemberMark)

        store.setDebugOverride(.notMember)
        #expect(store.showsMemberMark == false)
        store.setDebugOverride(nil)

        let unlocked = makeStore(defaults: defaults)
        unlocked.unlocksForTesting()
        #expect(unlocked.isMember)
        #expect(unlocked.showsMemberMark == false)
    }

    @Test("会员一行：会自动续费的写续费日，取不到是否续费时也按会续费写")
    func lineShowsRenewalDate() throws {
        let (locale, calendar) = try environment()
        let expiresAt = try #require(calendar.date(from: DateComponents(year: 2027, month: 12, day: 8)))
        let date = BookkeepingDateFormatting.shortDate(expiresAt, locale: locale, calendar: calendar)
        let name = AccountLocalization.string("membership.name", locale: locale)

        for willAutoRenew in [true, nil] as [Bool?] {
            let membership = MembershipStore.Membership(
                expiresAt: expiresAt, willAutoRenew: willAutoRenew, period: .year, isSandbox: false
            )
            let line = MembershipProfileLine.text(membership: membership, locale: locale, calendar: calendar)
            #expect(line == "\(name) · \(date) 续费")
        }
    }

    @Test("会员一行：关了自动续费写到期日")
    func lineShowsEndDate() throws {
        let (locale, calendar) = try environment()
        let expiresAt = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 8)))
        let ending = MembershipStore.Membership(expiresAt: expiresAt, willAutoRenew: false, period: .month, isSandbox: false)
        let line = MembershipProfileLine.text(membership: ending, locale: locale, calendar: calendar)
        #expect(line.hasSuffix("\(BookkeepingDateFormatting.shortDate(expiresAt, locale: locale, calendar: calendar)) 到期"))
    }

    @Test("会员一行：未登录开通的先说点数登录后到账，不写日期；绑定在别的账号时照旧写日期")
    func lineTellsGuestPointsArriveAfterSignIn() throws {
        let (locale, calendar) = try environment()
        let expiresAt = try #require(calendar.date(from: DateComponents(year: 2027, month: 12, day: 8)))

        let guest = MembershipStore.Membership(
            expiresAt: expiresAt, willAutoRenew: true, period: .year, isSandbox: false, pointsRecipient: .afterSignIn
        )
        let guestLine = MembershipProfileLine.text(membership: guest, locale: locale, calendar: calendar)
        #expect(guestLine.hasSuffix(AccountLocalization.string("membership.line.afterSignIn", locale: locale)))
        #expect(!guestLine.contains("2027"))

        let other = MembershipStore.Membership(
            expiresAt: expiresAt, willAutoRenew: true, period: .year, isSandbox: false, pointsRecipient: .otherAccount
        )
        #expect(MembershipProfileLine.text(membership: other, locale: locale, calendar: calendar).hasSuffix("续费"))
    }

    @Test("会员一行：送的会员写「获赠」和到期日，取不到是否续费也不写续费")
    func lineShowsGift() throws {
        let (locale, calendar) = try environment()
        let expiresAt = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 8)))
        let gift = MembershipStore.Membership(expiresAt: expiresAt, willAutoRenew: nil, period: nil, isSandbox: false, isGift: true)
        let line = MembershipProfileLine.text(membership: gift, locale: locale, calendar: calendar)
        #expect(line.contains(AccountLocalization.string("membership.plan.gift", locale: locale)))
        #expect(line.hasSuffix("到期"))
    }

    @Test("会员一行：取不到日期、开发页指定成会员时只写名称")
    func lineFallsBackToName() throws {
        let (locale, calendar) = try environment()
        let name = AccountLocalization.string("membership.name", locale: locale)
        let noDate = MembershipStore.Membership(expiresAt: nil, willAutoRenew: nil, period: .year, isSandbox: false)
        #expect(MembershipProfileLine.text(membership: noDate, locale: locale, calendar: calendar) == name)
        #expect(MembershipProfileLine.text(membership: nil, locale: locale, calendar: calendar) == name)
    }

    /// 简体中文和上海时区的公历。
    private func environment() throws -> (Locale, Calendar) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        return (Locale(identifier: "zh-Hans"), calendar)
    }

    /// 一个没登录、不联网的会员状态。
    private func makeStore(defaults: UserDefaults) -> MembershipStore {
        MembershipStore(
            api: FakeMembershipAPI(page: AIMembershipPage(isEnabled: false, appAccountToken: nil, plans: [], monthlyPoints: 300, membership: nil)),
            storeKit: FakeMembershipStoreKit(),
            deliver: { _ in .deferred(nil) },
            currentUserID: { nil },
            isNetworkAllowed: { false },
            defaults: defaults
        )
    }
}
