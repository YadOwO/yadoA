import Foundation
import Testing
@testable import yadoA

/// 验证会员：会员页契约解码、会员状态的判断（StoreKit 有效订阅、服务端缓存、未登录、属于别的账号）、免费版上限，以及开通流程（含未登录开通）。
@Suite("会员")
@MainActor
struct MembershipStoreTests {
    /// 当前账号的 appAccountToken。
    nonisolated static let token = UUID(uuidString: "7F1C2A8E-5B6D-4C3F-9A2B-1E4D5C6B7A89")!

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

    @Test("未登录时的会员页解码：没有 appAccountToken、会员状态和余额字段也能解")
    func decodesGuestPage() throws {
        let json = """
        {"enabled":true,
         "plans":[{"productId":"\(Self.yearlyID)","period":"year"},{"productId":"\(Self.monthlyID)","period":"month"}],
         "monthlyPoints":300,"pointsValidDays":31}
        """
        let page = try JSONDecoder().decode(AIMembershipPage.self, from: Data(json.utf8))
        #expect(page.isEnabled)
        #expect(page.appAccountToken == nil)
        #expect(page.membership == nil)
        #expect(page.balance == nil)
        #expect(page.plans.map(\.productID) == [Self.yearlyID, Self.monthlyID])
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

    @Test("未登录查会员页：不带鉴权头，连指定地区的服务器")
    func guestRequestHasNoAuthorization() {
        let endpoint = URL(string: "https://ai.example.com")!
        let api = AIBillingAPI(endpoint: endpoint) { "unused" }
        let guest = api.makeURLRequest(.membership, token: nil)
        #expect(guest.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(guest.url?.path == "/v1/store/membership")
        let signedIn = api.makeURLRequest(.membership, token: "abc")
        #expect(signedIn.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        let other = api.makeURLRequest(.membership, token: nil, endpoint: URL(string: "https://cn-ai.example.com")!)
        #expect(other.url?.host == "cn-ai.example.com")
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
    private func entitlement(token: UUID?, id: UInt64 = 1, expiresIn: TimeInterval = 86_400 * 30) -> AIStoreSubscriptionEntitlement {
        AIStoreSubscriptionEntitlement(
            transactionID: id,
            productID: Self.yearlyID,
            signedTransaction: "jws-\(id)",
            appAccountToken: token,
            expiresAt: Self.now.addingTimeInterval(expiresIn),
            willAutoRenew: true
        )
    }

    /// 会员状态里的会员信息；不是会员时为 nil。
    private func membership(_ state: MembershipStore.State) -> MembershipStore.Membership? {
        if case let .member(membership) = state { return membership }
        return nil
    }

    @Test("未登录：StoreKit 里有有效会员就解锁，不论带的是哪个账号的 token 或没带，点数登录后才发")
    func signedOutEntitlementUnlocks() {
        for token in [Self.otherToken, Self.token, nil] as [UUID?] {
            let state = MembershipStore.state(
                isSignedIn: false,
                cache: nil,
                entitlements: [entitlement(token: token)],
                foreignTransactionIDs: [],
                now: Self.now
            )
            let info = membership(state)
            #expect(info?.pointsRecipient == .afterSignIn)
            #expect(info?.period == .year)
            #expect(info?.expiresAt == Self.now.addingTimeInterval(86_400 * 30))
        }
    }

    @Test("未登录、StoreKit 里没有有效会员：不是会员，缓存里的会员状态不算")
    func signedOutWithoutEntitlementIsLocked() {
        let state = MembershipStore.state(
            isSignedIn: false,
            cache: cache(expiresAt: Self.now.addingTimeInterval(3600)),
            entitlements: [],
            foreignTransactionIDs: [],
            now: Self.now
        )
        #expect(state == .notMember)
    }

    @Test("服务端缓存没到期：断网、StoreKit 里没有也是会员，点数发到当前账号")
    func cachedMembershipCounts() {
        let state = MembershipStore.state(
            isSignedIn: true,
            cache: cache(expiresAt: Self.now.addingTimeInterval(3600)),
            entitlements: [],
            foreignTransactionIDs: [],
            now: Self.now
        )
        let info = membership(state)
        #expect(info?.period == .year)
        #expect(info?.pointsRecipient == .currentAccount)
    }

    @Test("缓存已到期：StoreKit 里当前账号的有效订阅照样算会员（例如刚续费、还没刷新）")
    func entitlementOfThisAccountCounts() {
        let state = MembershipStore.state(
            isSignedIn: true,
            cache: cache(expiresAt: Self.now.addingTimeInterval(-60)),
            entitlements: [entitlement(token: Self.token)],
            foreignTransactionIDs: [],
            now: Self.now
        )
        #expect(membership(state)?.pointsRecipient == .currentAccount)
    }

    @Test("StoreKit 里的会员带着另一个账号的 token：本机功能照样解锁，点数发到那个账号")
    func entitlementOfOtherAccountUnlocks() {
        let state = MembershipStore.state(
            isSignedIn: true,
            cache: cache(expiresAt: nil),
            entitlements: [entitlement(token: Self.otherToken)],
            foreignTransactionIDs: [],
            now: Self.now
        )
        #expect(membership(state)?.pointsRecipient == .otherAccount)
    }

    @Test("还不知道当前账号的 token、或交易没带 token（未登录开通的）：先当作当前账号的，交给服务端判断")
    func unknownTokenIsAccepted() {
        let noCacheToken = MembershipStore.state(
            isSignedIn: true,
            cache: nil,
            entitlements: [entitlement(token: Self.otherToken)],
            foreignTransactionIDs: [],
            now: Self.now
        )
        #expect(membership(noCacheToken)?.pointsRecipient == .currentAccount)
        let noTransactionToken = MembershipStore.state(
            isSignedIn: true,
            cache: cache(expiresAt: nil),
            entitlements: [entitlement(token: nil)],
            foreignTransactionIDs: [],
            now: Self.now
        )
        #expect(membership(noTransactionToken)?.pointsRecipient == .currentAccount)
    }

    @Test("服务端说属于另一个账号的订阅：本机功能照样解锁，点数发到那个账号")
    func foreignEntitlementUnlocks() {
        let state = MembershipStore.state(
            isSignedIn: true,
            cache: cache(expiresAt: nil),
            entitlements: [entitlement(token: nil, id: 7)],
            foreignTransactionIDs: [7],
            now: Self.now
        )
        #expect(membership(state)?.pointsRecipient == .otherAccount)
    }

    @Test("服务端不是会员、StoreKit 里也没有：不是会员")
    func neitherIsLocked() {
        let state = MembershipStore.state(
            isSignedIn: true,
            cache: cache(expiresAt: Self.now.addingTimeInterval(-60)),
            entitlements: [],
            foreignTransactionIDs: [],
            now: Self.now
        )
        #expect(state == .notMember)
    }

    @Test("StoreKit 里的订阅已经到期：登录与否都不算会员")
    func expiredEntitlementIsLocked() {
        for isSignedIn in [true, false] {
            let state = MembershipStore.state(
                isSignedIn: isSignedIn,
                cache: cache(expiresAt: nil),
                entitlements: [entitlement(token: nil, expiresIn: -60)],
                foreignTransactionIDs: [],
                now: Self.now
            )
            #expect(state == .notMember)
        }
    }

    @Test("有效订阅的判断：退款（撤销）或到期都不算，没有到期时刻的算有效")
    func entitlementActivity() {
        let later = Self.now.addingTimeInterval(3600)
        let earlier = Self.now.addingTimeInterval(-3600)
        #expect(AIStoreSubscriptionEntitlement.isActive(revocationDate: nil, expirationDate: later, now: Self.now))
        #expect(AIStoreSubscriptionEntitlement.isActive(revocationDate: nil, expirationDate: nil, now: Self.now))
        #expect(!AIStoreSubscriptionEntitlement.isActive(revocationDate: earlier, expirationDate: later, now: Self.now))
        #expect(!AIStoreSubscriptionEntitlement.isActive(revocationDate: nil, expirationDate: earlier, now: Self.now))
        #expect(!AIStoreSubscriptionEntitlement.isActive(revocationDate: nil, expirationDate: Self.now, now: Self.now))
    }

    @Test("按商品 ID 认计费周期")
    func periodFromProductID() {
        #expect(MembershipStore.period(forProductID: Self.yearlyID) == .year)
        #expect(MembershipStore.period(forProductID: Self.monthlyID) == .month)
        #expect(MembershipStore.period(forProductID: "top.yado1225.yadoA.p300") == nil)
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
        userID: String? = "user-1",
        defaults: UserDefaults? = nil,
        deliver: @escaping (AIStoreTransaction) async -> AIPointsShop.DeliveryResult
    ) -> MembershipStore {
        MembershipStore(
            api: api,
            storeKit: storeKit,
            deliver: deliver,
            currentUserID: { userID },
            currentServerRegion: { .global },
            guestServerRegion: { .mainland },
            defaults: defaults ?? UserDefaults(suiteName: "membership-tests-\(UUID().uuidString)")!,
            now: { Self.now }
        )
    }

    /// 服务端的会员页。
    private func page(membership: AIMembershipStatus?, token: UUID? = MembershipStoreTests.token) -> AIMembershipPage {
        AIMembershipPage(
            isEnabled: true,
            appAccountToken: token,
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
        #expect(api.guestRegions.isEmpty)
    }

    // MARK: - 回归优惠

    @Test("回归优惠：Apple 说能用的那一档带上它，并且压过新人首期优惠；没资格的一档不受影响")
    func refreshPrefersWinBack() async {
        let api = FakeMembershipAPI(page: page(membership: nil))
        let storeKit = FakeMembershipStoreKit()
        storeKit.eligibleIDs = [Self.yearlyID, Self.monthlyID]
        storeKit.eligibleWinBackIDs = ["winback_month_3m"]
        let store = makeStore(api: api, storeKit: storeKit) { _ in .deferred(nil) }
        await store.refresh()
        let yearly = store.offers.first { $0.id == Self.yearlyID }
        let monthly = store.offers.first { $0.id == Self.monthlyID }
        #expect(monthly?.winBackOffer?.id == "winback_month_3m")
        #expect(monthly?.activeIntroOffer == nil)
        #expect(yearly?.winBackOffer == nil)
        #expect(yearly?.activeIntroOffer?.displayPrice == "¥88.00")
    }

    @Test("回归优惠：开通时把优惠 ID 传给 StoreKit")
    func purchasePassesWinBack() async {
        let api = FakeMembershipAPI(page: page(membership: nil))
        let storeKit = FakeMembershipStoreKit()
        storeKit.eligibleWinBackIDs = ["winback_year_1y", "winback_month_3m"]
        let store = makeStore(api: api, storeKit: storeKit) { _ in .deferred(nil) }
        await store.refresh()
        guard let monthly = store.offers.first(where: { $0.id == Self.monthlyID }) else {
            Issue.record("应当有月付档")
            return
        }
        await store.purchase(monthly)
        let expected: [String?] = ["winback_month_3m"]
        #expect(storeKit.purchasedWinBackOfferIDs == expected)
    }

    @Test("没有回归优惠：档位照旧按新人首期优惠显示，开通不带优惠 ID")
    func noWinBackKeepsIntro() async {
        let api = FakeMembershipAPI(page: page(membership: nil))
        let storeKit = FakeMembershipStoreKit()
        storeKit.eligibleIDs = [Self.yearlyID]
        let store = makeStore(api: api, storeKit: storeKit) { _ in .deferred(nil) }
        await store.refresh()
        #expect(store.offers.allSatisfy { $0.winBackOffer == nil })
        #expect(store.offers.first?.activeIntroOffer?.displayPrice == "¥88.00")
        guard let yearly = store.offers.first else {
            Issue.record("应当有年付档")
            return
        }
        await store.purchase(yearly)
        let expected: [String?] = [nil]
        #expect(storeKit.purchasedWinBackOfferIDs == expected)
    }

    @Test("回归优惠的选法：按 Apple 给的顺序取属于这个商品的第一个，别的商品的不算")
    func winBackOfferMatching() {
        let monthly = AIStoreWinBackOffer(id: "a", displayPrice: "¥18.00", unit: .month, value: 3, periodCount: 1, paymentMode: .payUpFront)
        let other = AIStoreWinBackOffer(id: "b", displayPrice: "¥12.00", unit: .month, value: 1, periodCount: 1, paymentMode: .payUpFront)
        let product = AIStoreProduct(
            id: Self.monthlyID,
            displayName: "Monthly",
            displayPrice: "¥25.00",
            price: 25,
            currencyCode: "CNY",
            priceLocale: Locale(identifier: "zh_CN"),
            subscriptionPeriod: (unit: .month, value: 1),
            winBackOffers: [other, monthly]
        )
        #expect(MembershipStore.winBackOffer(for: product, eligibleIDs: ["x", "a", "b"])?.id == "a")
        #expect(MembershipStore.winBackOffer(for: product, eligibleIDs: ["x"]) == nil)
        #expect(MembershipStore.winBackOffer(for: product, eligibleIDs: []) == nil)
    }

    @Test("回归优惠的时长：先付 3 个月算 3 个月，按期付按期数乘，周折成天")
    func winBackSpan() {
        let upFront = MembershipSheet.span(of: AIStoreWinBackOffer(id: "a", displayPrice: "¥18.00", unit: .month, value: 3, periodCount: 1, paymentMode: .payUpFront))
        #expect(upFront.unit == .month)
        #expect(upFront.count == 3)
        let payAsYouGo = MembershipSheet.span(of: AIStoreWinBackOffer(id: "b", displayPrice: "¥6.00", unit: .month, value: 1, periodCount: 2, paymentMode: .payAsYouGo))
        #expect(payAsYouGo.unit == .month)
        #expect(payAsYouGo.count == 2)
        let weeks = MembershipSheet.span(of: AIStoreWinBackOffer(id: "c", displayPrice: "¥1.00", unit: .week, value: 2, periodCount: 1, paymentMode: .payUpFront))
        #expect(weeks.unit == .day)
        #expect(weeks.count == 14)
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
        #expect(store.welcome?.pointsRecipient == .currentAccount)
    }

    @Test("开通后服务端说属于另一个账号：本机功能照样解锁，不弹错误，欢迎页写明点数发到那个账号")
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
        #expect(store.isMember)
        #expect(store.membership?.pointsRecipient == .otherAccount)
        #expect(store.notice == nil)
        #expect(store.welcome?.pointsRecipient == .otherAccount)
    }

    @Test("未登录刷新：不带凭证查会员页（按 App Store 地区连服务器），照样列出档位和价格")
    func guestRefreshBuildsOffers() async {
        let api = FakeMembershipAPI(page: page(membership: nil), guestPage: page(membership: nil, token: nil))
        let storeKit = FakeMembershipStoreKit()
        let store = makeStore(api: api, storeKit: storeKit, userID: nil) { _ in .deferred(nil) }
        await store.refresh()
        #expect(api.guestRegions == [.mainland])
        #expect(api.signedInFetchCount == 0)
        #expect(store.offers.map(\.id) == [Self.yearlyID, Self.monthlyID])
        #expect(store.isPurchaseEnabled)
        #expect(!store.isMember)
    }

    @Test("未登录开通：购买不带 appAccountToken、不上传，本机功能马上解锁，欢迎页写明登录后发点数")
    func guestPurchaseUnlocks() async {
        let api = FakeMembershipAPI(page: page(membership: nil), guestPage: page(membership: nil, token: nil))
        let storeKit = FakeMembershipStoreKit()
        var deliveredIDs: [UInt64] = []
        let store = makeStore(api: api, storeKit: storeKit, userID: nil) { transaction in
            deliveredIDs.append(transaction.id)
            return .deferred(nil)
        }
        await store.refresh()
        guard let yearly = store.offers.first else {
            Issue.record("应当有年付档")
            return
        }
        await store.purchase(yearly)
        #expect(storeKit.purchasedTokens == [nil])
        #expect(deliveredIDs.isEmpty)
        #expect(store.isMember)
        #expect(store.membership?.pointsRecipient == .afterSignIn)
        #expect(store.welcome?.pointsRecipient == .afterSignIn)
        #expect(store.notice == nil)
    }

    @Test("未登录、服务端查不到：用上次缓存的档位向 StoreKit 查价格，照样能开通")
    func guestOfflineUsesCachedPlans() async throws {
        let defaults = try #require(UserDefaults(suiteName: "membership-tests-\(UUID().uuidString)"))
        let api = FakeMembershipAPI(page: page(membership: nil), guestPage: page(membership: nil, token: nil))
        let storeKit = FakeMembershipStoreKit()
        await makeStore(api: api, storeKit: storeKit, userID: nil, defaults: defaults) { _ in .deferred(nil) }.refresh()

        api.error = AIBillingAPIError.network
        let restarted = makeStore(api: api, storeKit: storeKit, userID: nil, defaults: defaults) { _ in .deferred(nil) }
        await restarted.refresh()
        #expect(restarted.offers.map(\.id) == [Self.yearlyID, Self.monthlyID])
        #expect(restarted.isPurchaseEnabled)
    }

    @Test("未登录恢复购买：App Store 同步出有效会员后解锁")
    func guestRestoreUnlocks() async {
        let api = FakeMembershipAPI(page: page(membership: nil), guestPage: page(membership: nil, token: nil))
        let storeKit = FakeMembershipStoreKit()
        storeKit.entitlementsAfterSync = [entitlement(token: Self.otherToken)]
        let store = makeStore(api: api, storeKit: storeKit, userID: nil) { _ in .deferred(nil) }
        await store.refresh()
        #expect(!store.isMember)
        await store.restore()
        #expect(store.isMember)
        #expect(store.notice == .restored)
    }

    @Test("登录后：未登录时开通的会员（不带 token）上传给服务端，服务端说属于另一个账号时功能照样解锁")
    func signInUploadsGuestEntitlement() async {
        let api = FakeMembershipAPI(page: page(membership: nil))
        let storeKit = FakeMembershipStoreKit()
        storeKit.entitlements = [entitlement(token: nil, id: 5)]
        var uploadedIDs: [UInt64] = []
        let store = makeStore(api: api, storeKit: storeKit) { transaction in
            uploadedIDs.append(transaction.id)
            return .deferred(.otherAccount)
        }
        await store.refresh()
        #expect(uploadedIDs == [5])
        #expect(store.isMember)
        #expect(store.membership?.pointsRecipient == .otherAccount)
        #expect(store.notice == nil)
    }
}

/// 假的会员页接口。
@MainActor
final class FakeMembershipAPI: AIMembershipFetching {
    /// 登录时返回的会员页。
    var page: AIMembershipPage

    /// 未登录时返回的会员页；没给时用 `page`。
    var guestPage: AIMembershipPage?

    /// 设了时两个接口都抛出它（模拟断网）。
    var error: Error?

    /// 登录时查了几次。
    private(set) var signedInFetchCount = 0

    /// 未登录时每次查询连的服务器地区。
    private(set) var guestRegions: [ServerRegion] = []

    init(page: AIMembershipPage, guestPage: AIMembershipPage? = nil) {
        self.page = page
        self.guestPage = guestPage
    }

    func fetchMembershipPage() async throws -> AIMembershipPage {
        signedInFetchCount += 1
        if let error { throw error }
        return page
    }

    func fetchGuestMembershipPage(region: ServerRegion) async throws -> AIMembershipPage {
        guestRegions.append(region)
        if let error { throw error }
        return guestPage ?? page
    }
}

/// 假的 StoreKit：两档会员商品都查得到，年付有「首年 ¥88」、月付有「首月 ¥6」；
/// 和 App Store Connect 一样各设了一个回归优惠：月付「¥18 开通 3 个月」（`winback_month_3m`）、年付「首年 ¥68」（`winback_year_1y`）。
@MainActor
final class FakeMembershipStoreKit: AIStoreKitProviding {
    /// 有首期优惠资格的商品。
    var eligibleIDs: Set<String> = []

    /// Apple 说能用的回归优惠 ID，按 Apple 给的顺序。
    var eligibleWinBackIDs: [String] = []

    /// 当前有效的订阅；购买成功后加上一笔。
    var entitlements: [AIStoreSubscriptionEntitlement] = []

    /// 恢复购买（App Store 同步）后换成的有效订阅；为 nil 时同步不改变什么。
    var entitlementsAfterSync: [AIStoreSubscriptionEntitlement]?

    /// 购买时带的 appAccountToken；未登录购买时为 nil。
    private(set) var purchasedTokens: [UUID?] = []

    /// 购买时带的回归优惠 ID；不带时为 nil。
    private(set) var purchasedWinBackOfferIDs: [String?] = []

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
                ),
                winBackOffers: [
                    AIStoreWinBackOffer(
                        id: isYearly ? "winback_year_1y" : "winback_month_3m",
                        displayPrice: isYearly ? "¥68.00" : "¥18.00",
                        unit: isYearly ? AIStoreProduct.PeriodUnit.year : .month,
                        value: isYearly ? 1 : 3,
                        periodCount: 1,
                        paymentMode: .payUpFront
                    )
                ]
            )
        }
    }

    func purchase(productID: String, appAccountToken: UUID?, winBackOfferID: String?) async throws -> AIStoreKitPurchaseOutcome {
        purchasedTokens.append(appAccountToken)
        purchasedWinBackOfferIDs.append(winBackOfferID)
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

    func eligibleWinBackOfferIDs(productIDs: [String]) async -> [String] {
        eligibleWinBackIDs
    }

    func subscriptionEntitlements(productIDs: Set<String>) async -> [AIStoreSubscriptionEntitlement] {
        entitlements.filter { productIDs.contains($0.productID) }
    }

    func syncPurchases() async throws {
        if let entitlementsAfterSync {
            entitlements = entitlementsAfterSync
        }
    }
}
