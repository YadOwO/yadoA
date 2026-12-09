import Foundation
import Testing
@testable import yadoA

/// 验证会员：会员页契约解码、会员状态的判断（服务端缓存、StoreKit 有效订阅、属于别的账号）、免费版上限，以及开通流程。
@Suite("会员")
@MainActor
struct MembershipStoreTests {
    /// 当前账号的 appAccountToken。
    static let token = UUID(uuidString: "7F1C2A8E-5B6D-4C3F-9A2B-1E4D5C6B7A89")!

    /// 另一个芽豆账号的 appAccountToken。
    static let otherToken = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    /// 年付商品 ID。
    static let yearlyID = "top.yado1225.yadoA.member_yearly"

    /// 月付商品 ID。
    static let monthlyID = "top.yado1225.yadoA.member_monthly"

    /// 固定的当前时间。
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - 契约

    @Test("会员页解码：不认识的周期只丢掉那一档，会员状态带上测试购买和当月点数")
    func decodesPage() throws {
        let json = """
        {"enabled":true,"appAccountToken":"7f1c2a8e-5b6d-4c3f-9a2b-1e4d5c6b7a89",
         "plans":[{"productId":"\(Self.yearlyID)","period":"year","badge":"limited"},
                  {"productId":"top.yado1225.yadoA.member_weekly","period":"week","badge":null},
                  {"productId":"\(Self.monthlyID)","period":"month","badge":"shiny"}],
         "monthlyPoints":300,"pointsValidDays":31,
         "membership":{"productId":"\(Self.yearlyID)","period":"year","expiresAt":"2027-12-08T03:00:00.000Z","environment":"Sandbox",
                       "monthGrant":{"points":300,"dueAt":"2026-12-08T03:00:00.000Z","expiresAt":"2027-01-08T03:00:00.000Z","withheldReason":"not_allowlisted"}},
         "balance":398}
        """
        let page = try JSONDecoder().decode(AIMembershipPage.self, from: Data(json.utf8))
        #expect(page.isEnabled)
        #expect(page.appAccountToken == Self.token)
        #expect(page.plans.map(\.productID) == [Self.yearlyID, Self.monthlyID])
        #expect(page.plans.map(\.badge) == [.limited, nil])
        #expect(page.monthlyPoints == 300)
        #expect(page.membership?.period == .year)
        #expect(page.membership?.isSandbox == true)
        #expect(page.membership?.monthGrant?.withheldReason == .notAllowlisted)
        #expect(page.balance == 398)

        let empty = try JSONDecoder().decode(
            AIMembershipPage.self,
            from: Data(#"{"enabled":false,"appAccountToken":null,"plans":[],"monthlyPoints":0,"pointsValidDays":0,"membership":null,"balance":0}"#.utf8)
        )
        #expect(!empty.isEnabled)
        #expect(empty.membership == nil)
    }

    @Test("上传结果解码：会员交易带上会员状态，点数包和旧服务端没有")
    func decodesPurchaseResultMembership() throws {
        let json = """
        {"status":"credited","points":300,"withheldReason":null,"balance":300,
         "membership":{"productId":"\(Self.monthlyID)","period":"month","expiresAt":"2027-01-08T03:00:00Z","environment":"Production","monthGrant":null}}
        """
        let result = try JSONDecoder().decode(AIStorePurchaseResult.self, from: Data(json.utf8))
        #expect(result.membership?.productID == Self.monthlyID)
        #expect(result.membership?.isSandbox == false)

        let old = try JSONDecoder().decode(
            AIStorePurchaseResult.self,
            from: Data(#"{"status":"credited","points":60,"balance":60}"#.utf8)
        )
        #expect(old.membership == nil)
    }

    // MARK: - 会员状态

    /// 造一个缓存。
    private func cache(expiresAt: Date?, token: UUID? = MembershipStoreTests.token) -> MembershipStore.Cache {
        MembershipStore.Cache(
            expiresAt: expiresAt,
            period: "year",
            isSandbox: false,
            appAccountToken: token,
            productIDs: [Self.yearlyID, Self.monthlyID],
            monthlyPoints: 300,
            isEnabled: true
        )
    }

    /// 造一个 StoreKit 有效订阅。
    private func entitlement(token: UUID?, id: UInt64 = 1) -> AIStoreSubscriptionEntitlement {
        AIStoreSubscriptionEntitlement(
            transactionID: id,
            productID: Self.yearlyID,
            signedTransaction: "jws-\(id)",
            appAccountToken: token,
            expiresAt: Self.now.addingTimeInterval(86_400 * 30),
            willAutoRenew: true
        )
    }

    @Test("未登录一律不是会员")
    func signedOutIsNotMember() {
        let state = MembershipStore.state(
            isSignedIn: false,
            cache: cache(expiresAt: Self.now.addingTimeInterval(3600)),
            entitlements: [entitlement(token: Self.token)],
            hasForeignEntitlement: false,
            now: Self.now
        )
        #expect(state == .notMember)
    }

    @Test("服务端缓存没到期：断网也是会员")
    func cachedMembershipCounts() {
        let state = MembershipStore.state(
            isSignedIn: true,
            cache: cache(expiresAt: Self.now.addingTimeInterval(3600)),
            entitlements: [],
            hasForeignEntitlement: false,
            now: Self.now
        )
        guard case let .member(membership) = state else {
            Issue.record("应当是会员")
            return
        }
        #expect(membership.period == .year)
    }

    @Test("缓存已到期：StoreKit 里当前账号的有效订阅照样算会员（例如刚续费、还没刷新）")
    func entitlementOfThisAccountCounts() {
        let state = MembershipStore.state(
            isSignedIn: true,
            cache: cache(expiresAt: Self.now.addingTimeInterval(-60)),
            entitlements: [entitlement(token: Self.token)],
            hasForeignEntitlement: false,
            now: Self.now
        )
        #expect(state != .notMember)
        #expect(state != .ownedByOtherAccount)
    }

    @Test("StoreKit 里的会员带着另一个账号的 token：不算，提示属于另一个账号")
    func entitlementOfOtherAccount() {
        let state = MembershipStore.state(
            isSignedIn: true,
            cache: cache(expiresAt: nil),
            entitlements: [entitlement(token: Self.otherToken)],
            hasForeignEntitlement: false,
            now: Self.now
        )
        #expect(state == .ownedByOtherAccount)
    }

    @Test("还不知道当前账号的 token、或交易没带 token：先认，交给服务端判断")
    func unknownTokenIsAccepted() {
        let noCacheToken = MembershipStore.state(
            isSignedIn: true,
            cache: nil,
            entitlements: [entitlement(token: Self.otherToken)],
            hasForeignEntitlement: false,
            now: Self.now
        )
        #expect(noCacheToken != .notMember && noCacheToken != .ownedByOtherAccount)
        let noTransactionToken = MembershipStore.state(
            isSignedIn: true,
            cache: cache(expiresAt: nil),
            entitlements: [entitlement(token: nil)],
            hasForeignEntitlement: false,
            now: Self.now
        )
        #expect(noTransactionToken != .notMember && noTransactionToken != .ownedByOtherAccount)
    }

    @Test("服务端说属于别的账号的订阅已经被去掉：提示属于另一个账号")
    func foreignEntitlement() {
        let state = MembershipStore.state(
            isSignedIn: true,
            cache: cache(expiresAt: nil),
            entitlements: [],
            hasForeignEntitlement: true,
            now: Self.now
        )
        #expect(state == .ownedByOtherAccount)
    }

    // MARK: - 免费版上限

    @Test("免费版订阅、周期记账各 3 个；会员不限")
    func limits() {
        #expect(MembershipLimits.canAddSubscription(existingCount: 2, isMember: false))
        #expect(!MembershipLimits.canAddSubscription(existingCount: 3, isMember: false))
        #expect(MembershipLimits.canAddSubscription(existingCount: 30, isMember: true))
        #expect(MembershipLimits.canAddRecurringRule(existingCount: 2, isMember: false))
        #expect(!MembershipLimits.canAddRecurringRule(existingCount: 4, isMember: false))
        #expect(MembershipLimits.canAddRecurringRule(existingCount: 4, isMember: true))
    }

    // MARK: - 流程

    /// 造一个会员状态，存储用独立的 UserDefaults。
    private func makeStore(
        api: FakeMembershipAPI,
        storeKit: FakeMembershipStoreKit,
        deliver: @escaping (AIStoreTransaction) async -> AIPointsShop.DeliveryResult
    ) -> MembershipStore {
        let defaults = UserDefaults(suiteName: "membership-tests-\(UUID().uuidString)")!
        return MembershipStore(
            api: api,
            storeKit: storeKit,
            deliver: deliver,
            currentUserID: { "user-1" },
            currentServerRegion: { .global },
            defaults: defaults,
            now: { Self.now }
        )
    }

    /// 服务端的会员页。
    private func page(membership: AIMembershipStatus?) -> AIMembershipPage {
        AIMembershipPage(
            isEnabled: true,
            appAccountToken: Self.token,
            plans: [
                AIMembershipPlan(productID: Self.yearlyID, period: .year),
                AIMembershipPlan(productID: Self.monthlyID, period: .month),
            ],
            monthlyPoints: 300,
            membership: membership
        )
    }

    @Test("刷新：按服务端顺序列出 StoreKit 查得到的档位，带上首期优惠资格")
    func refreshBuildsOffers() async {
        let api = FakeMembershipAPI(page: page(membership: nil))
        let storeKit = FakeMembershipStoreKit()
        storeKit.eligibleIDs = [Self.yearlyID]
        let store = makeStore(api: api, storeKit: storeKit) { _ in .deferred(nil) }
        await store.refresh()
        #expect(store.offers.map(\.id) == [Self.yearlyID, Self.monthlyID])
        #expect(store.offers.first?.activeIntroOffer?.displayPrice == "¥88.00")
        #expect(store.offers.last?.activeIntroOffer == nil)
        #expect(!store.isMember)
        #expect(store.isPurchaseEnabled)
    }

    @Test("开通：付款成功、服务端确认后是会员，欢迎页带上本月到账的点数")
    func purchaseShowsWelcome() async {
        let api = FakeMembershipAPI(page: page(membership: nil))
        let storeKit = FakeMembershipStoreKit()
        let expiresAt = Self.now.addingTimeInterval(86_400 * 365)
        let store = makeStore(api: api, storeKit: storeKit) { _ in
            .delivered(
                AIStorePurchaseResult(
                    status: .credited,
                    points: 300,
                    balance: 300,
                    membership: AIMembershipStatus(productID: Self.yearlyID, period: .year, expiresAt: expiresAt)
                )
            )
        }
        await store.refresh()
        guard let yearly = store.offers.first else {
            Issue.record("应当有年付档")
            return
        }
        await store.purchase(yearly)
        #expect(storeKit.purchasedTokens == [Self.token])
        #expect(store.isMember)
        #expect(store.welcome?.creditedPoints == 300)
        #expect(store.welcome?.expiresAt == expiresAt)
    }

    @Test("开通后服务端说属于另一个账号：不算会员，提示另一个账号")
    func purchaseOtherAccount() async {
        let api = FakeMembershipAPI(page: page(membership: nil))
        let storeKit = FakeMembershipStoreKit()
        let store = makeStore(api: api, storeKit: storeKit) { _ in .deferred(.otherAccount) }
        await store.refresh()
        guard let yearly = store.offers.first else {
            Issue.record("应当有年付档")
            return
        }
        await store.purchase(yearly)
        #expect(!store.isMember)
        #expect(store.notice == .otherAccount)
        #expect(store.welcome == nil)
    }
}

/// 假的会员页接口。
@MainActor
final class FakeMembershipAPI: AIMembershipFetching {
    /// 返回的会员页。
    var page: AIMembershipPage

    init(page: AIMembershipPage) {
        self.page = page
    }

    func fetchMembershipPage() async throws -> AIMembershipPage {
        page
    }
}

/// 假的 StoreKit：两档会员商品都查得到，年付有「首年 ¥88」、月付有「首月 ¥6」。
@MainActor
final class FakeMembershipStoreKit: AIStoreKitProviding {
    /// 有首期优惠资格的商品。
    var eligibleIDs: Set<String> = []

    /// 当前有效的订阅；购买成功后加上一笔。
    var entitlements: [AIStoreSubscriptionEntitlement] = []

    /// 购买时带的 appAccountToken。
    private(set) var purchasedTokens: [UUID] = []

    func products(for ids: [String]) async throws -> [AIStoreProduct] {
        ids.map { id in
            let isYearly = id.hasSuffix("yearly")
            return AIStoreProduct(
                id: id,
                displayName: isYearly ? "Yearly" : "Monthly",
                displayPrice: isYearly ? "¥128.00" : "¥18.00",
                price: isYearly ? 128 : 18,
                currencyCode: "CNY",
                priceLocale: Locale(identifier: "zh_CN"),
                subscriptionPeriod: (unit: isYearly ? AIStoreProduct.PeriodUnit.year : .month, value: 1),
                introOffer: AIStoreIntroOffer(
                    displayPrice: isYearly ? "¥88.00" : "¥6.00",
                    unit: isYearly ? AIStoreProduct.PeriodUnit.year : .month,
                    value: 1,
                    periodCount: 1,
                    paymentMode: .payUpFront
                )
            )
        }
    }

    func purchase(productID: String, appAccountToken: UUID) async throws -> AIStoreKitPurchaseOutcome {
        purchasedTokens.append(appAccountToken)
        entitlements.append(
            AIStoreSubscriptionEntitlement(
                transactionID: 99,
                productID: productID,
                signedTransaction: "jws-99",
                appAccountToken: appAccountToken,
                expiresAt: Date(timeIntervalSince1970: 1_800_000_000 + 86_400 * 365),
                willAutoRenew: true
            )
        )
        return .success(
            AIStoreTransaction(id: 99, productID: productID, signedTransaction: "jws-99", appAccountToken: appAccountToken, finish: {})
        )
    }

    func unfinishedTransactions() async -> [AIStoreTransaction] {
        []
    }

    func observeTransactionUpdates(_ handler: @escaping @MainActor (AIStoreTransaction) async -> Void) -> Task<Void, Never> {
        Task {}
    }

    func storefrontCountryCode() async -> String? {
        "CHN"
    }

    func isEligibleForIntroOffer(productID: String) async -> Bool {
        eligibleIDs.contains(productID)
    }

    func subscriptionEntitlements(productIDs: Set<String>) async -> [AIStoreSubscriptionEntitlement] {
        entitlements.filter { productIDs.contains($0.productID) }
    }
}
