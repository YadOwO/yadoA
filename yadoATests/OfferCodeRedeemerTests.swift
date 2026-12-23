import Foundation
import Testing
@testable import yadoA

/// 验证兑换码：兑换来的交易认成会员还是点数、什么时候报结果（等兑换框关掉）、两条路同时来时只报一次，以及哪些交易不算这次兑换的。
@Suite("兑换码")
@MainActor
struct OfferCodeRedeemerTests {
    /// 月付会员的商品 ID。
    private static let monthlyID = "top.yado1225.yadoA.member_monthly"

    /// 60 点点数包的商品 ID。
    private static let pointsID = "top.yado1225.yadoA.points_s"

    /// 点数包入账成功的上传结果。
    private static let credited = AIPointsShop.DeliveryResult.delivered(
        AIStorePurchaseResult(status: .credited, points: 60, balance: 160)
    )

    /// 记下兑换码那边调了什么，并能拨时间。
    @MainActor
    private final class Probe {
        /// 现在是不是会员。
        var isMember = false

        /// 当前时间。
        var now = Date(timeIntervalSince1970: 1_800_000_000)

        /// 上传交易返回的结果。
        var deliveryResult: AIPointsShop.DeliveryResult = .deferred(nil)

        /// 上传过的交易 ID。
        var deliveredIDs: [UInt64] = []

        /// 准备过开通仪式的交易 ID。
        var welcomedIDs: [UInt64] = []

        /// 重新判断会员的次数。
        var refreshCount = 0
    }

    /// 造一个兑换码状态，动作都记到 `probe` 里。
    private func makeRedeemer(_ probe: Probe) -> OfferCodeRedeemer {
        OfferCodeRedeemer(
            isMember: { probe.isMember },
            deliver: { transaction in
                probe.deliveredIDs.append(transaction.id)
                return probe.deliveryResult
            },
            refreshMembership: { probe.refreshCount += 1 },
            prepareWelcome: { transaction, _ in probe.welcomedIDs.append(transaction.id) },
            now: { probe.now }
        )
    }

    /// 造一笔没带 appAccountToken 的交易（兑换码换来的都不带）。
    private func transaction(_ id: UInt64, productID: String, isOfferCode: Bool = true) -> AIStoreTransaction {
        AIStoreTransaction(
            id: id,
            productID: productID,
            signedTransaction: "jws-\(id)",
            isOfferCode: isOfferCode,
            finish: {}
        )
    }

    @Test("兑换框还开着时交易就到了：先不报，关掉后才报到账的点数")
    func waitsForSheetToClose() async {
        let probe = Probe()
        let redeemer = makeRedeemer(probe)
        let sessionID = redeemer.open(startsCeremony: false)
        await redeemer.receive(transaction(1, productID: Self.pointsID), result: Self.credited)
        #expect(redeemer.redemption == nil)

        await redeemer.close()
        #expect(redeemer.redemption?.sessionID == sessionID)
        #expect(redeemer.redemption?.outcome == .points(.credited(points: 60)))
        redeemer.clearRedemption()
        #expect(redeemer.redemption == nil)
    }

    @Test("交易在兑换框关掉后才到：到了就报；关掉时先重新判断一次会员")
    func reportsLateArrival() async {
        let probe = Probe()
        let redeemer = makeRedeemer(probe)
        _ = redeemer.open(startsCeremony: false)
        await redeemer.close()
        await redeemer.close()
        #expect(probe.refreshCount == 1)
        #expect(redeemer.redemption == nil)

        probe.now += 5
        await redeemer.receive(transaction(1, productID: Self.pointsID), result: Self.credited)
        #expect(redeemer.redemption?.outcome == .points(.credited(points: 60)))
    }

    @Test("没在兑换，或关掉兑换框超过一分钟才到的交易（例如续订）：不报")
    func ignoresUnrelatedTransactions() async {
        let probe = Probe()
        let redeemer = makeRedeemer(probe)
        await redeemer.receive(transaction(1, productID: Self.monthlyID), result: .deferred(.otherAccount))
        #expect(redeemer.redemption == nil)

        _ = redeemer.open(startsCeremony: true)
        await redeemer.close()
        probe.now += OfferCodeRedeemer.arrivalWindow + 1
        await redeemer.receive(transaction(2, productID: Self.monthlyID), result: .deferred(.otherAccount))
        #expect(redeemer.redemption == nil)
        #expect(probe.welcomedIDs.isEmpty)
    }

    @Test("兑换框开着时到的续订等会员交易（不是兑换码换来的）：不算这次兑换的，之后兑换码的交易照常认")
    func ignoresNonCodeMembership() async {
        let probe = Probe()
        let redeemer = makeRedeemer(probe)
        _ = redeemer.open(startsCeremony: true)
        let renewal = transaction(1, productID: Self.monthlyID, isOfferCode: false)
        await redeemer.receive(renewal, result: .deferred(.otherAccount))
        await redeemer.close()
        #expect(redeemer.redemption == nil)
        #expect(probe.welcomedIDs.isEmpty)

        probe.now += 5
        await redeemer.receive(transaction(2, productID: Self.monthlyID), result: .deferred(.otherAccount))
        #expect(redeemer.redemption?.outcome == .membership(isNew: true))
        #expect(probe.welcomedIDs == [2])
    }

    @Test("兑换框直接给出的会员交易：不按是不是兑换码过滤")
    func directMembershipIsNotFiltered() async {
        let probe = Probe()
        probe.deliveryResult = .deferred(.otherAccount)
        let redeemer = makeRedeemer(probe)
        _ = redeemer.open(startsCeremony: false)
        await redeemer.redeemed(transaction(1, productID: Self.monthlyID, isOfferCode: false))
        await redeemer.close()
        #expect(redeemer.redemption?.outcome == .membership(isNew: true))
    }

    @Test("打开兑换框的页面离开后交易才到：不准备开通仪式；旧的那次取消不影响新开的兑换")
    func cancelledCeremony() async {
        let probe = Probe()
        let redeemer = makeRedeemer(probe)
        let leftID = redeemer.open(startsCeremony: true)
        await redeemer.close()
        redeemer.cancelCeremony(for: leftID)
        probe.now += 5
        await redeemer.receive(transaction(1, productID: Self.monthlyID), result: .deferred(.otherAccount))
        #expect(probe.welcomedIDs.isEmpty)

        let oldID = redeemer.open(startsCeremony: true)
        _ = redeemer.open(startsCeremony: true)
        redeemer.cancelCeremony(for: oldID)
        await redeemer.receive(transaction(2, productID: Self.monthlyID), result: .deferred(.otherAccount))
        await redeemer.close()
        #expect(probe.welcomedIDs == [2])
    }

    @Test("在会员页兑换会员：原来不是会员时准备开通仪式，刷新把会员状态先改了也认得出是新开通")
    func newMemberGetsCeremony() async {
        let probe = Probe()
        let redeemer = makeRedeemer(probe)
        _ = redeemer.open(startsCeremony: true)
        probe.isMember = true
        await redeemer.receive(transaction(7, productID: Self.monthlyID), result: .deferred(.billing(.notSignedIn)))
        #expect(probe.welcomedIDs.isEmpty)
        await redeemer.close()
        #expect(probe.welcomedIDs == [7])
        #expect(redeemer.redemption?.outcome == .membership(isNew: true))
    }

    @Test("现有会员兑换、在点数页兑换会员：都不准备开通仪式")
    func noCeremonyElsewhere() async {
        let probe = Probe()
        probe.isMember = true
        let redeemer = makeRedeemer(probe)
        _ = redeemer.open(startsCeremony: true)
        await redeemer.receive(transaction(1, productID: Self.monthlyID), result: .deferred(.otherAccount))
        await redeemer.close()
        #expect(redeemer.redemption?.outcome == .membership(isNew: false))

        probe.isMember = false
        _ = redeemer.open(startsCeremony: false)
        #expect(redeemer.redemption == nil)
        await redeemer.receive(transaction(2, productID: Self.monthlyID), result: .deferred(.otherAccount))
        await redeemer.close()
        #expect(redeemer.redemption?.outcome == .membership(isNew: true))
        #expect(probe.welcomedIDs.isEmpty)
    }

    @Test("iOS 27 兑换框直接给出交易：由这里上传；同一笔正从交易更新上传时等那边报，只报一次")
    func directTransactionReportsOnce() async {
        let probe = Probe()
        let redeemer = makeRedeemer(probe)
        _ = redeemer.open(startsCeremony: false)
        // 交易更新那边正在传同一笔，这边拿不到结果
        await redeemer.redeemed(transaction(1, productID: Self.pointsID))
        await redeemer.close()
        #expect(probe.deliveredIDs == [1])
        #expect(redeemer.redemption == nil)
        await redeemer.receive(transaction(1, productID: Self.pointsID), result: Self.credited)
        #expect(redeemer.redemption?.outcome == .points(.credited(points: 60)))

        // 已经报过，同一笔再来不重复报
        redeemer.clearRedemption()
        probe.deliveryResult = Self.credited
        await redeemer.redeemed(transaction(1, productID: Self.pointsID))
        #expect(redeemer.redemption == nil)
    }

    @Test("点数的结果：没登录时说登录后到账，断网时说稍后到账，已退款的不报")
    func pointsOutcomes() {
        let signedOut = OfferCodeRedeemer.outcome(
            productID: Self.pointsID,
            result: .deferred(.billing(.notSignedIn)),
            wasMember: false
        )
        #expect(signedOut == .pointsAfterSignIn)
        let offline = OfferCodeRedeemer.outcome(productID: Self.pointsID, result: .deferred(.billing(.network)), wasMember: false)
        #expect(offline == .points(.creditDelayed))
        let revoked = OfferCodeRedeemer.outcome(
            productID: Self.pointsID,
            result: .delivered(AIStorePurchaseResult(status: .revoked, points: 0, balance: 100)),
            wasMember: false
        )
        #expect(revoked == nil)
    }

    @Test("提示文案：点数写明到账多少，没完成的用失败样式")
    func toasts() {
        let locale = Locale(identifier: "zh-Hans")
        let points = OfferCodeRedeemer.Outcome.points(.credited(points: 60)).toast(locale: locale)
        #expect(points.message == "兑换成功，60 点已到账")
        #expect(points.style == .success)
        let failed = OfferCodeRedeemer.Outcome.points(.failed).toast(locale: locale)
        #expect(failed.style == .error)
    }
}
