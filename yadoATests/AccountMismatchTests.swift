import Foundation
import Testing
@testable import yadoA

/// 首页小纸条上登错账号的提醒：该写哪一种、收起几次后不再写。
@MainActor
struct AccountMismatchTests {
    /// 会员商品 ID。
    private static let memberID = "top.yado1225.yadoA.\(MembershipStore.sku(for: .year))"

    /// 点数包商品 ID。
    private static let pointsID = "top.yado1225.yadoA.points_s"

    @Test("同时有几种时按会员、点数、账本的顺序只写一种；没登录、没有异常时不写")
    func picksMostImportant() {
        func make(
            isSignedIn: Bool = true,
            membership: Bool = false,
            purchases: [UInt64: String] = [:],
            ledger: Bool = false
        ) -> AccountMismatch? {
            AccountMismatch.make(
                isSignedIn: isSignedIn,
                hasMembershipElsewhere: membership,
                purchasesElsewhere: purchases,
                isLedgerSyncedElsewhere: ledger
            )
        }
        #expect(make() == nil)
        #expect(make(membership: true, purchases: [1: Self.pointsID], ledger: true) == .membership)
        #expect(make(purchases: [1: Self.pointsID], ledger: true) == .points)
        #expect(make(ledger: true) == .ledger)
        #expect(make(isSignedIn: false, membership: true, purchases: [1: Self.pointsID], ledger: true) == nil)
        // 到期的、家人共享来的会员交易不说成「有点数没到账」
        #expect(make(purchases: [1: Self.memberID]) == nil)
    }

    @Test("退出时会问本机数据留不留的，步骤里写明选「保留在本机」；账本绑在别的账号时不会问")
    func stepsFollowSignOutChoice() {
        let locale = Locale(identifier: "zh-Hans")
        let keep = AccountLocalization.string("auth.sign_out.choice.keep", locale: locale)
        for mismatch in [AccountMismatch.membership, .points] {
            let asked = AccountLocalization.string(mismatch.stepsKey(asksAboutLocalData: true), locale: locale)
            let notAsked = AccountLocalization.string(mismatch.stepsKey(asksAboutLocalData: false), locale: locale)
            #expect(asked.contains(keep))
            #expect(!notAsked.contains(keep))
        }
        #expect(AccountMismatch.ledger.stepsKey(asksAboutLocalData: true) == AccountMismatch.ledger.stepsKey(asksAboutLocalData: false))
    }

    @Test("收起：当天安静，同一种满 3 次不再写，重开 App 还记得；退出再登同一个账号不重新数，换了账号重新数")
    func mutesAfterLimit() throws {
        let suiteName = "AccountMismatchTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let dismissals = HomeHintDismissals(defaults: defaults)

        dismissals.dismiss(.membership, userID: "user-1", today: 20270101)
        #expect(dismissals.isQuiet(on: 20270101))
        #expect(!dismissals.isQuiet(on: 20270102))
        dismissals.dismiss(.membership, userID: "user-1", today: 20270102)
        #expect(!dismissals.isMuted(.membership))
        dismissals.dismiss(.membership, userID: "user-1", today: 20270103)
        #expect(dismissals.isMuted(.membership))
        #expect(!dismissals.isMuted(.points))

        let reopened = HomeHintDismissals(defaults: defaults)
        #expect(reopened.isMuted(.membership))
        reopened.noteSignedIn(userID: nil)
        reopened.noteSignedIn(userID: "user-1")
        #expect(reopened.isMuted(.membership))
        reopened.noteSignedIn(userID: "user-2")
        #expect(!reopened.isMuted(.membership))
        #expect(!HomeHintDismissals(defaults: defaults).isMuted(.membership))
    }
}
