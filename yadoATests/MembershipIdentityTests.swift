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

    @Test("会员栏：年付自动续费排三格，点数、方案、下次续费")
    func bandShowsPointsPlanAndRenewal() throws {
        let (locale, calendar) = try environment()
        let expiresAt = try #require(calendar.date(from: DateComponents(year: 2027, month: 12, day: 8)))
        let membership = MembershipStore.Membership(expiresAt: expiresAt, willAutoRenew: true, period: .year, isSandbox: false)

        let columns = MembershipProfileBand.columns(membership: membership, monthlyPoints: 300, locale: locale, calendar: calendar)

        #expect(columns.map(\.titleKey) == ["membership.band.points", "membership.band.plan", "membership.band.renews"])
        #expect(columns[0].value == "300")
        #expect(columns[0].unit != nil)
        #expect(columns[1].value == AccountLocalization.string("membership.plan.year", locale: locale))
        #expect(columns[2].value == BookkeepingDateFormatting.shortDate(expiresAt, locale: locale, calendar: calendar))
    }

    @Test("会员栏：未登录开通的会员，点数一格写「登录后到账」；绑定在别的账号时照旧")
    func bandTellsGuestPointsArriveAfterSignIn() throws {
        let (locale, calendar) = try environment()
        let expiresAt = try #require(calendar.date(from: DateComponents(year: 2027, month: 12, day: 8)))

        let guest = MembershipStore.Membership(
            expiresAt: expiresAt, willAutoRenew: true, period: .year, isSandbox: false, pointsRecipient: .afterSignIn
        )
        let guestColumns = MembershipProfileBand.columns(membership: guest, monthlyPoints: 300, locale: locale, calendar: calendar)
        #expect(guestColumns.map(\.titleKey) == ["membership.band.points.afterSignIn", "membership.band.plan", "membership.band.renews"])
        #expect(guestColumns[0].value == "300")

        let other = MembershipStore.Membership(
            expiresAt: expiresAt, willAutoRenew: true, period: .year, isSandbox: false, pointsRecipient: .otherAccount
        )
        let otherColumns = MembershipProfileBand.columns(membership: other, monthlyPoints: 300, locale: locale, calendar: calendar)
        #expect(otherColumns.first?.titleKey == "membership.band.points")
    }

    @Test("会员栏：关了自动续费写到期日；取不到是否续费时按会续费写")
    func bandSwitchesRenewalTitle() throws {
        let (locale, calendar) = try environment()
        let expiresAt = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 8)))

        let ending = MembershipStore.Membership(expiresAt: expiresAt, willAutoRenew: false, period: .month, isSandbox: false)
        let endingColumns = MembershipProfileBand.columns(membership: ending, monthlyPoints: 300, locale: locale, calendar: calendar)
        #expect(endingColumns.last?.titleKey == "membership.band.ends")
        #expect(endingColumns[1].value == AccountLocalization.string("membership.plan.month", locale: locale))

        let unknown = MembershipStore.Membership(expiresAt: expiresAt, willAutoRenew: nil, period: .month, isSandbox: false)
        let unknownColumns = MembershipProfileBand.columns(membership: unknown, monthlyPoints: 300, locale: locale, calendar: calendar)
        #expect(unknownColumns.last?.titleKey == "membership.band.renews")
    }

    @Test("会员栏：送的会员不带每月点数，不排点数那一格，方案写「获赠」，日期写到期日")
    func bandShowsGiftWithoutPoints() throws {
        let (locale, calendar) = try environment()
        let expiresAt = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 8)))
        let gift = MembershipStore.Membership(expiresAt: expiresAt, willAutoRenew: false, period: nil, isSandbox: false, isGift: true)
        let columns = MembershipProfileBand.columns(membership: gift, monthlyPoints: 300, locale: locale, calendar: calendar)
        let titleKeys: [String] = columns.map(\.titleKey)
        let expectedTitleKeys: [String] = ["membership.band.plan", "membership.band.ends"]
        #expect(titleKeys == expectedTitleKeys)
        #expect(columns.first?.value == AccountLocalization.string("membership.plan.gift", locale: locale))
    }

    @Test("会员栏：方案、到期日取不到的那一格不排；开发页指定成会员、没有会员信息时只剩点数")
    func bandDropsUnknownColumns() throws {
        let (locale, calendar) = try environment()
        let expiresAt = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 8)))

        let noPeriod = MembershipStore.Membership(expiresAt: expiresAt, willAutoRenew: true, period: nil, isSandbox: false)
        #expect(
            MembershipProfileBand.columns(membership: noPeriod, monthlyPoints: 300, locale: locale, calendar: calendar).map(\.titleKey)
                == ["membership.band.points", "membership.band.renews"]
        )

        let noDate = MembershipStore.Membership(expiresAt: nil, willAutoRenew: nil, period: .year, isSandbox: false)
        #expect(
            MembershipProfileBand.columns(membership: noDate, monthlyPoints: 300, locale: locale, calendar: calendar).map(\.titleKey)
                == ["membership.band.points", "membership.band.plan"]
        )

        let columns = MembershipProfileBand.columns(membership: nil, monthlyPoints: 420, locale: locale, calendar: calendar)
        #expect(columns.map(\.titleKey) == ["membership.band.points"])
        #expect(columns.first?.value == "420")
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
