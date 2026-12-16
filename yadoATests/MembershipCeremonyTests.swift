import Foundation
import Testing
@testable import yadoA

/// 验证开通仪式和墨色会员页里不靠画面的部分：轮播各项的位置、哪些情况点数能从 0 数上来、解锁的功能列哪几项、
/// 点画面跳到最后的状态，以及会员页开着时按住会员印的计数。
@Suite("开通仪式")
@MainActor
struct MembershipCeremonyTests {
    @Test("权益轮播：正中为 0，右边依次 1、2，左边 -1、-2，最远的一项在 -3（看不见）")
    func carouselOffsets() {
        let fromFirst = (0 ..< 6).map { MembershipPerkCarousel.offset(of: $0, current: 0, count: 6) }
        let expectedFromFirst: [Int] = [0, 1, 2, -3, -2, -1]
        #expect(fromFirst == expectedFromFirst)

        let fromLast = (0 ..< 6).map { MembershipPerkCarousel.offset(of: $0, current: 5, count: 6) }
        let expectedFromLast: [Int] = [1, 2, -3, -2, -1, 0]
        #expect(fromLast == expectedFromLast)

        #expect(MembershipPerkCarousel.offset(of: 0, current: 0, count: 0) == 0)
    }

    @Test("点数从 0 数上来：只有正式购买、发到当前账号、已经到账时才数；其余情况写一句说明")
    func countablePoints() {
        let credited = MembershipStore.Welcome(expiresAt: nil, creditedPoints: 300, withheldReason: nil)
        #expect(MembershipCeremonyView.countablePoints(credited) == 300)

        let withheld = MembershipStore.Welcome(expiresAt: nil, creditedPoints: 300, withheldReason: .notAllowlisted)
        #expect(MembershipCeremonyView.countablePoints(withheld) == nil)

        let guest = MembershipStore.Welcome(expiresAt: nil, creditedPoints: 300, withheldReason: nil, pointsRecipient: .afterSignIn)
        #expect(MembershipCeremonyView.countablePoints(guest) == nil)

        let otherAccount = MembershipStore.Welcome(expiresAt: nil, creditedPoints: 300, withheldReason: nil, pointsRecipient: .otherAccount)
        #expect(MembershipCeremonyView.countablePoints(otherAccount) == nil)

        let later = MembershipStore.Welcome(expiresAt: nil, creditedPoints: nil, withheldReason: nil)
        #expect(MembershipCeremonyView.countablePoints(later) == nil)

        let zero = MembershipStore.Welcome(expiresAt: nil, creditedPoints: 0, withheldReason: nil)
        #expect(MembershipCeremonyView.countablePoints(zero) == nil)
    }

    @Test("解锁的功能：会员页权益里除了每月点数的几项，顺序和会员页一致")
    func unlockedPerksSkipPoints() {
        let ids = MembershipCeremonyView.unlockedPerks(monthlyPoints: 300).map(\.id)
        let expected: [String] = ["breakdown", "analysis", "subscriptions", "recurring", "foreignCurrency"]
        #expect(ids == expected)
    }

    @Test("点画面跳到最后：会员证托起、名字写好、印盖实（只晕开一次）、点数数完、解锁项全部打勾、「收下」出现")
    func skipFinishesEverything() {
        var state = MembershipCeremonyState()
        state.finish(unlockedCount: 5, points: 300)

        #expect(state.isCertificateIn)
        #expect(state.nameProgress == 1)
        #expect(state.underlineProgress == 1)
        #expect(state.seal == .settled)
        #expect(state.stampCount == 1)
        #expect(state.showsSummary)
        #expect(state.points == 300)
        #expect(state.unlockedShown == 5)
        #expect(state.unlockedTicked == 5)
        #expect(state.showsAccept)
        #expect(state.isFinished)

        // 已经盖好时再跳，不会再晕开一次
        state.finish(unlockedCount: 5, points: 300)
        #expect(state.stampCount == 1)

        // 点数不能数时不动数字
        var noPoints = MembershipCeremonyState()
        noPoints.finish(unlockedCount: 5, points: nil)
        #expect(noPoints.points == 0)

        // 减弱动态效果或读屏：直接盖好，不加盖印次数（不触发纸面微沉、印泥晕开）
        var still = MembershipCeremonyState()
        still.finish(unlockedCount: 5, points: 300, animatesStamp: false)
        #expect(still.seal == .settled)
        #expect(still.stampCount == 0)
        #expect(still.isFinished)
        #expect(still.showsAccept)
        #expect(still.unlockedTicked == 5)
    }

    @Test("按住会员印：会员页开几层按几次，全部放开才松；多放一次不会变成负数")
    func stampHoldCounts() {
        let hold = MembershipStampHold()
        #expect(hold.isHolding == false)

        hold.hold()
        hold.hold()
        #expect(hold.isHolding)

        hold.release()
        #expect(hold.isHolding)

        hold.release()
        #expect(hold.isHolding == false)

        hold.release()
        #expect(hold.isHolding == false)
        hold.hold()
        #expect(hold.isHolding)
    }
}
