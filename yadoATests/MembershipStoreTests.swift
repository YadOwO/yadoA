import Foundation
import Testing
@testable import yadoA

/// 验证会员：会员页契约解码、会员状态的判断（StoreKit 有效订阅、服务端缓存、未登录、属于别的账号）、免费版上限，开通流程（含未登录开通），以及挽留优惠（谁能看到、首页小卡、签名和购买）。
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

    @Test("公告里送的会员：算会员，但不写会续费；同时有自己的订阅时按订阅算")
    func giftedMembershipDoesNotRenew() {
        var gifted = cache(expiresAt: Self.now.addingTimeInterval(3600))
        gifted.period = nil
        gifted.isGift = true
        gifted.savedGiftDays = 7
        let giftOnly = membership(MembershipStore.state(
            isSignedIn: true,
            cache: gifted,
            entitlements: [],
            foreignTransactionIDs: [],
            now: Self.now
        ))
        #expect(giftOnly?.isGift == true)
        #expect(giftOnly?.willAutoRenew == false)

        let withSubscription = membership(MembershipStore.state(
            isSignedIn: true,
            cache: gifted,
            entitlements: [entitlement(token: Self.token)],
            foreignTransactionIDs: [],
            now: Self.now
        ))
        #expect(withSubscription?.isGift == false)
        #expect(withSubscription?.willAutoRenew == true)
        #expect(withSubscription?.savedGiftDays == 7)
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

    @Test("会员专属的模型：当前账号是会员才能用；会员在别的芽豆账号上、或还没登录时要换账号")
    func membersOnlyAccessFollowsAccount() async {
        let notMember = makeStore(api: FakeMembershipAPI(page: page(membership: nil)), storeKit: FakeMembershipStoreKit()) { _ in
            .deferred(nil)
        }
        await notMember.refresh()
        #expect(notMember.membersOnlyAccess == .notMember)

        let mineKit = FakeMembershipStoreKit()
        mineKit.entitlements = [entitlement(token: Self.token)]
        let mine = makeStore(api: FakeMembershipAPI(page: page(membership: nil)), storeKit: mineKit) { _ in .deferred(nil) }
        await mine.refresh()
        #expect(mine.membersOnlyAccess == .member)

        let foreignKit = FakeMembershipStoreKit()
        foreignKit.entitlements = [entitlement(token: Self.otherToken)]
        let foreign = makeStore(api: FakeMembershipAPI(page: page(membership: nil)), storeKit: foreignKit) { _ in
            .deferred(.otherAccount)
        }
        await foreign.refresh()
        #expect(foreign.isMember)
        #expect(foreign.membersOnlyAccess == .otherAccount)

        let signedOutKit = FakeMembershipStoreKit()
        signedOutKit.entitlements = [entitlement(token: Self.token)]
        let signedOut = makeStore(
            api: FakeMembershipAPI(page: page(membership: nil)), storeKit: signedOutKit, userID: nil
        ) { _ in .deferred(nil) }
        await signedOut.refresh()
        #expect(signedOut.isMember)
        #expect(signedOut.membersOnlyAccess == .otherAccount)
    }

    @Test("会员绑在另一个账号：要服务端明确说过；家人共享的、到期的、没登录、自己也有正式会员时不算，只有获赠会员时照样算")
    func detectsMembershipElsewhere() async {
        func elsewhere(
            _ entitlement: AIStoreSubscriptionEntitlement,
            membership: AIMembershipStatus? = nil,
            userID: String? = "user-1"
        ) async -> Bool {
            let storeKit = FakeMembershipStoreKit()
            storeKit.entitlements = [entitlement]
            let store = makeStore(
                api: FakeMembershipAPI(page: page(membership: membership)), storeKit: storeKit, userID: userID
            ) { _ in .deferred(.otherAccount) }
            await store.refresh()
            #expect(!store.hasMembershipElsewhere(transactionIDs: []))
            return store.hasMembershipElsewhere(transactionIDs: [1])
        }
        let foreign = entitlement(token: Self.otherToken)
        var shared = foreign
        shared.isFamilyShared = true
        let future = Self.now.addingTimeInterval(86_400 * 10)
        let own = AIMembershipStatus(productID: Self.yearlyID, period: .year, expiresAt: future, isSandbox: false)
        let gift = AIMembershipStatus(productID: MembershipStore.giftProductID, period: nil, expiresAt: future, isSandbox: false)

        #expect(await elsewhere(foreign))
        #expect(await elsewhere(foreign, membership: gift))
        #expect(await !elsewhere(foreign, membership: own))
        #expect(await !elsewhere(foreign, userID: nil))
        #expect(await !elsewhere(shared))
        #expect(await !elsewhere(entitlement(token: Self.otherToken, expiresIn: -60)))
        #expect(await !elsewhere(entitlement(token: Self.otherToken, id: 2)))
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
        let monthly = AIStoreSubscriptionOffer(id: "a", displayPrice: "¥18.00", unit: .month, value: 3, periodCount: 1, paymentMode: .payUpFront)
        let other = AIStoreSubscriptionOffer(id: "b", displayPrice: "¥12.00", unit: .month, value: 1, periodCount: 1, paymentMode: .payUpFront)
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
        let upFront = MembershipSheet.span(of: AIStoreSubscriptionOffer(id: "a", displayPrice: "¥18.00", unit: .month, value: 3, periodCount: 1, paymentMode: .payUpFront))
        #expect(upFront.unit == .month)
        #expect(upFront.count == 3)
        let payAsYouGo = MembershipSheet.span(of: AIStoreSubscriptionOffer(id: "b", displayPrice: "¥6.00", unit: .month, value: 1, periodCount: 2, paymentMode: .payAsYouGo))
        #expect(payAsYouGo.unit == .month)
        #expect(payAsYouGo.count == 2)
        let weeks = MembershipSheet.span(of: AIStoreSubscriptionOffer(id: "c", displayPrice: "¥1.00", unit: .week, value: 2, periodCount: 1, paymentMode: .payUpFront))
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

    @Test("上传订阅：没花钱的权益按免费交易交付")
    func uploadsFreeEntitlementAsFree() async {
        let api = FakeMembershipAPI(page: page(membership: nil))
        let storeKit = FakeMembershipStoreKit()
        var free = entitlement(token: nil, id: 6)
        free.isFree = true
        storeKit.entitlements = [free]
        var deliveredFreeFlags: [Bool] = []
        let store = makeStore(api: api, storeKit: storeKit) { transaction in
            deliveredFreeFlags.append(transaction.isFree)
            return .deferred(nil)
        }
        await store.refresh()
        let expectedFlags: [Bool] = [true]
        #expect(deliveredFreeFlags == expectedFlags)
    }

    // MARK: - 挽留优惠

    /// 年付挽留优惠 ID，和 App Store Connect 一致。
    nonisolated static let yearlyRetentionID = "retain_year_1y"

    /// 月付挽留优惠 ID，和 App Store Connect 一致。
    nonisolated static let monthlyRetentionID = "retain_month_3m"

    /// 服务端的挽留优惠名单：年付「首年」、月付「3 个月」。
    private var allowedRetentionOffers: [AIMembershipRetentionOffer] {
        [
            AIMembershipRetentionOffer(productID: Self.yearlyID, offerID: Self.yearlyRetentionID),
            AIMembershipRetentionOffer(productID: Self.monthlyID, offerID: Self.monthlyRetentionID),
        ]
    }

    /// 两档会员商品（带促销优惠），和 `FakeMembershipStoreKit` 查到的一样。
    private var retentionProducts: [AIStoreProduct] {
        [FakeMembershipStoreKit.product(id: Self.yearlyID), FakeMembershipStoreKit.product(id: Self.monthlyID)]
    }

    /// 造一个这台设备的 Apple 账号自己的订阅。
    private func subscription(
        productID: String,
        willAutoRenew: Bool?,
        autoRenewProductID: String? = nil,
        renewalOfferID: String? = nil,
        firstPurchasedDaysAgo: Double = 400,
        expiresIn: TimeInterval = 86_400 * 5,
        token: UUID? = MembershipStoreTests.token,
        isFamilyShared: Bool = false,
        id: UInt64 = 1
    ) -> AIStoreSubscriptionEntitlement {
        AIStoreSubscriptionEntitlement(
            transactionID: id,
            productID: productID,
            signedTransaction: "jws-\(id)",
            appAccountToken: token,
            expiresAt: Self.now.addingTimeInterval(expiresIn),
            willAutoRenew: willAutoRenew,
            autoRenewProductID: autoRenewProductID,
            renewalOfferID: renewalOfferID,
            firstPurchasedAt: Self.now.addingTimeInterval(-86_400 * firstPurchasedDaysAgo),
            isFamilyShared: isFamilyShared
        )
    }

    /// 按规则算挽留优惠。
    private func retention(
        _ subscription: AIStoreSubscriptionEntitlement?,
        allowed: [AIMembershipRetentionOffer]? = nil,
        products: [AIStoreProduct]? = nil,
        completed: MembershipStore.CompletedRetention? = nil
    ) -> MembershipStore.Retention? {
        MembershipStore.retention(
            subscription: subscription,
            allowedOffers: allowed ?? allowedRetentionOffers,
            products: products ?? retentionProducts,
            completed: completed,
            now: Self.now
        )
    }

    /// 把挽留优惠写成一句好比较的话，例如 `keep:retain_year_1y`、`switched:retain_year_1y:confirmed`；没有时为 nil。
    private func describe(_ retention: MembershipStore.Retention?) -> String? {
        switch retention {
        case let .keep(offer)?:
            return "keep:\(offer.offerID)"
        case let .kept(offer)?:
            return "kept:\(offer.offerID)"
        case let .switchToYearly(offer)?:
            return "switch:\(offer.offerID)"
        case let .switchedToYearly(offer, confirmsOffer)?:
            let state = confirmsOffer ? "confirmed" : "unconfirmed"
            return "switched:\(offer.offerID):\(state)"
        case nil:
            return nil
        }
    }

    /// 服务端给的签名。
    private func signature(token: UUID?) -> AIRetentionOfferSignature {
        AIRetentionOfferSignature(
            keyID: "ABCDE12345",
            nonce: UUID(uuidString: "0F8FAD5B-D9CB-469F-A165-70867728950E")!,
            timestamp: 1_766_217_600_000,
            signature: Data("signature".utf8),
            appAccountToken: token
        )
    }

    /// 带挽留优惠名单的会员页；服务端认定的会员到期日和订阅一致，刷新时不再上传订阅。
    private func retentionPage(token: UUID? = MembershipStoreTests.token, offers: [AIMembershipRetentionOffer]? = nil) -> AIMembershipPage {
        AIMembershipPage(
            isEnabled: true,
            appAccountToken: token,
            plans: [
                AIMembershipPlan(productID: Self.yearlyID, period: .year),
                AIMembershipPlan(productID: Self.monthlyID, period: .month),
            ],
            monthlyPoints: 300,
            membership: token == nil ? nil : AIMembershipStatus(
                productID: Self.yearlyID,
                period: .year,
                expiresAt: Self.now.addingTimeInterval(86_400 * 5)
            ),
            retentionOffers: offers ?? allowedRetentionOffers
        )
    }

    @Test("会员页解码挽留优惠名单：解不了的一项只丢掉那一项，旧服务端没有这个字段时为空")
    func decodesRetentionOffers() throws {
        let json = """
        {"enabled":true,"plans":[],"monthlyPoints":300,"pointsValidDays":31,
         "retentionOffers":[{"productId":"\(Self.yearlyID)","offerId":"retain_year_1y"},{"productId":"\(Self.monthlyID)"}]}
        """
        let page = try JSONDecoder().decode(AIMembershipPage.self, from: Data(json.utf8))
        let expected: [AIMembershipRetentionOffer] = [AIMembershipRetentionOffer(productID: Self.yearlyID, offerID: "retain_year_1y")]
        #expect(page.retentionOffers == expected)

        let old = try JSONDecoder().decode(
            AIMembershipPage.self,
            from: Data(#"{"enabled":true,"plans":[],"monthlyPoints":300,"pointsValidDays":31}"#.utf8)
        )
        #expect(old.retentionOffers.isEmpty)
    }

    @Test("要签名的请求：POST，带本产品代号、商品 ID 和优惠 ID；未登录时不带鉴权头")
    func signatureRequest() throws {
        let api = AIBillingAPI(endpoint: URL(string: "https://ai.example.com")!) { "unused" }
        let request = api.makeURLRequest(.retentionOfferSignature(productID: Self.yearlyID, offerID: Self.yearlyRetentionID), token: nil)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/v1/store/membership/offer-signature")
        #expect(request.url?.query == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
        let expected: [String: String] = ["product": "yadoa", "productId": Self.yearlyID, "offerId": Self.yearlyRetentionID]
        #expect(json == expected)
        let signedIn = api.makeURLRequest(.retentionOfferSignature(productID: Self.yearlyID, offerID: Self.yearlyRetentionID), token: "abc")
        #expect(signedIn.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
    }

    @Test("签名解码：base64 解成 Data，游客的 appAccountToken 为 null")
    func decodesSignature() throws {
        let encoded = Data("signature".utf8).base64EncodedString()
        let signedIn = try AIBillingAPI.retentionOfferSignature(
            statusCode: 200,
            data: Data("""
            {"keyId":"ABCDE12345","nonce":"0f8fad5b-d9cb-469f-a165-70867728950e","timestamp":1766217600000,
             "signature":"\(encoded)","appAccountToken":"7f1c2a8e-5b6d-4c3f-9a2b-1e4d5c6b7a89"}
            """.utf8)
        )
        #expect(signedIn == signature(token: Self.token))

        let guest = try AIBillingAPI.retentionOfferSignature(
            statusCode: 200,
            data: Data("""
            {"keyId":"ABCDE12345","nonce":"0f8fad5b-d9cb-469f-a165-70867728950e","timestamp":1766217600000,
             "signature":"\(encoded)","appAccountToken":null}
            """.utf8)
        )
        #expect(guest.appAccountToken == nil)
    }

    /// 要签名的响应映射成的错误；没出错时为 nil。
    private func signatureError(status: Int, body: String) -> AIRetentionOfferSignatureError? {
        do {
            _ = try AIBillingAPI.retentionOfferSignature(statusCode: status, data: Data(body.utf8))
            return nil
        } catch {
            return error as? AIRetentionOfferSignatureError
        }
    }

    @Test("要签名出错：不在名单、没配密钥时收起优惠；次数太多、别的错误按服务暂时不可用处理")
    func signatureErrors() {
        #expect(signatureError(status: 400, body: #"{"code":"PROMO_OFFER_NOT_ALLOWED","message":"x"}"#) == .notOffered)
        #expect(signatureError(status: 503, body: #"{"code":"PROMO_OFFER_NOT_CONFIGURED","message":"x"}"#) == .notOffered)
        #expect(signatureError(status: 429, body: #"{"code":"RATE_LIMITED","message":"x"}"#) == .billing(.serviceUnavailable))
        #expect(signatureError(status: 503, body: #"{"code":"SERVICE_UNAVAILABLE","message":"x"}"#) == .billing(.serviceUnavailable))
        #expect(signatureError(status: 400, body: #"{"code":"VALIDATION_ERROR","message":"x"}"#) == .billing(.invalidContract))
        #expect(signatureError(status: 200, body: #"{"keyId":"k"}"#) == .billing(.invalidContract))
    }

    @Test("触点一：关了自动续费的会员，年付用年付的优惠、月付用月付的优惠留下来")
    func autoRenewOffShowsKeep() {
        let yearly = retention(subscription(productID: Self.yearlyID, willAutoRenew: false))
        #expect(describe(yearly) == "keep:retain_year_1y")
        #expect(yearly?.offer.offer.displayPrice == "¥68.00")
        #expect(yearly?.offer.startsAt == Self.now.addingTimeInterval(86_400 * 5))
        let monthly = retention(subscription(productID: Self.monthlyID, willAutoRenew: false, firstPurchasedDaysAgo: 20))
        #expect(describe(monthly) == "keep:retain_month_3m")
        #expect(monthly?.offer.period == .month)
    }

    @Test("触点二：月付满 3 个月、仍自动续费时换成年卡；不满 3 个月、年付自动续费都不显示")
    func monthlySwitchRules() {
        #expect(describe(retention(subscription(productID: Self.monthlyID, willAutoRenew: true, firstPurchasedDaysAgo: 100))) == "switch:retain_year_1y")
        #expect(retention(subscription(productID: Self.monthlyID, willAutoRenew: true, firstPurchasedDaysAgo: 80)) == nil)
        #expect(retention(subscription(productID: Self.yearlyID, willAutoRenew: true)) == nil)
    }

    @Test("触点二：下次续费已经改成年付时显示换好了，续期信息里的优惠是它时才写首年价；下次续费带着别的优惠时不再推")
    func monthlySwitchedState() {
        let confirmed = retention(subscription(
            productID: Self.monthlyID,
            willAutoRenew: true,
            autoRenewProductID: Self.yearlyID,
            renewalOfferID: Self.yearlyRetentionID
        ))
        #expect(describe(confirmed) == "switched:retain_year_1y:confirmed")
        let unconfirmed = retention(subscription(productID: Self.monthlyID, willAutoRenew: true, autoRenewProductID: Self.yearlyID))
        #expect(describe(unconfirmed) == "switched:retain_year_1y:unconfirmed")
        let pendingOffer = retention(subscription(productID: Self.monthlyID, willAutoRenew: true, renewalOfferID: Self.monthlyRetentionID))
        #expect(pendingOffer == nil)
    }

    @Test("服务端名单为空、StoreKit 里没有这个优惠、取不到续期信息、没有订阅时都不显示")
    func retentionHiddenWithoutOffer() {
        let off = subscription(productID: Self.yearlyID, willAutoRenew: false)
        #expect(retention(off, allowed: []) == nil)
        let withoutPromotions = retentionProducts.map { product in
            AIStoreProduct(
                id: product.id,
                displayName: product.displayName,
                displayPrice: product.displayPrice,
                price: product.price,
                currencyCode: product.currencyCode,
                priceLocale: product.priceLocale,
                subscriptionPeriod: product.subscriptionPeriod
            )
        }
        #expect(retention(off, products: withoutPromotions) == nil)
        #expect(retention(off, products: []) == nil)
        #expect(retention(subscription(productID: Self.yearlyID, willAutoRenew: nil)) == nil)
        #expect(retention(nil) == nil)
        let switchOnly: [AIMembershipRetentionOffer] = [AIMembershipRetentionOffer(productID: Self.yearlyID, offerID: Self.yearlyRetentionID)]
        #expect(retention(subscription(productID: Self.monthlyID, willAutoRenew: false), allowed: switchOnly) == nil)
    }

    @Test("这次打开 App 里刚办好的：续期信息还没更新也按办好的显示")
    func completedRetentionWins() {
        let kept = retention(
            subscription(productID: Self.yearlyID, willAutoRenew: false),
            completed: MembershipStore.CompletedRetention(
                kind: .kept,
                allowed: AIMembershipRetentionOffer(productID: Self.yearlyID, offerID: Self.yearlyRetentionID)
            )
        )
        #expect(describe(kept) == "kept:retain_year_1y")
        let switched = retention(
            subscription(productID: Self.monthlyID, willAutoRenew: true),
            completed: MembershipStore.CompletedRetention(
                kind: .switchedToYearly,
                allowed: AIMembershipRetentionOffer(productID: Self.yearlyID, offerID: Self.yearlyRetentionID)
            )
        )
        #expect(describe(switched) == "switched:retain_year_1y:confirmed")
    }

    @Test("只看这台设备 Apple 账号自己的订阅：家人共享来的、绑在另一个芽豆账号上的不算；未登录时照样算")
    func retentionSubscriptionOwnership() {
        let shared = subscription(productID: Self.yearlyID, willAutoRenew: false, isFamilyShared: true)
        #expect(MembershipStore.retentionSubscription(
            isSignedIn: true, cache: cache(expiresAt: nil), entitlements: [shared], foreignTransactionIDs: [], now: Self.now
        ) == nil)
        let other = subscription(productID: Self.yearlyID, willAutoRenew: false, token: Self.otherToken)
        #expect(MembershipStore.retentionSubscription(
            isSignedIn: true, cache: cache(expiresAt: nil), entitlements: [other], foreignTransactionIDs: [], now: Self.now
        ) == nil)
        let foreign = subscription(productID: Self.yearlyID, willAutoRenew: false, token: nil, id: 7)
        #expect(MembershipStore.retentionSubscription(
            isSignedIn: true, cache: cache(expiresAt: nil), entitlements: [foreign], foreignTransactionIDs: [7], now: Self.now
        ) == nil)
        let mine = subscription(productID: Self.yearlyID, willAutoRenew: false)
        #expect(MembershipStore.retentionSubscription(
            isSignedIn: true, cache: cache(expiresAt: nil), entitlements: [mine], foreignTransactionIDs: [], now: Self.now
        ) == mine)
        #expect(MembershipStore.retentionSubscription(
            isSignedIn: false, cache: nil, entitlements: [other], foreignTransactionIDs: [], now: Self.now
        ) == other)
    }

    @Test("首页小卡：只给触点一，到期前 7 天内出现；这一期关掉过就不再出现，下一期再出现")
    func retentionBannerWindow() {
        func shows(expiresInDays days: Double, dismissed: Date? = nil, renews: Bool = false) -> Bool {
            let keep = retention(subscription(productID: Self.yearlyID, willAutoRenew: renews, expiresIn: 86_400 * days))
            return MembershipStore.showsRetentionBanner(keep, dismissedPeriodEnd: dismissed, now: Self.now)
        }
        #expect(!shows(expiresInDays: 8))
        #expect(shows(expiresInDays: 7))
        #expect(shows(expiresInDays: 0.5))
        #expect(!shows(expiresInDays: -0.1))
        let periodEnd = Self.now.addingTimeInterval(86_400 * 5)
        #expect(!shows(expiresInDays: 5, dismissed: periodEnd))
        #expect(shows(expiresInDays: 5, dismissed: periodEnd.addingTimeInterval(-86_400 * 365)))
        #expect(!shows(expiresInDays: 5, renews: true))
    }

    @Test("继续续费：要签名后带签名里的 token、用促销优惠买，交易上传入账，原地办好")
    func keepPurchaseUsesSignature() async {
        let api = FakeMembershipAPI(page: retentionPage())
        api.signature = signature(token: Self.token)
        let storeKit = FakeMembershipStoreKit()
        storeKit.entitlements = [subscription(productID: Self.yearlyID, willAutoRenew: false, id: 42)]
        var deliveredIDs: [UInt64] = []
        let store = makeStore(api: api, storeKit: storeKit) { transaction in
            deliveredIDs.append(transaction.id)
            return .deferred(nil)
        }
        await store.refresh()
        guard case let .keep(offer)? = store.retention else {
            Issue.record("应当显示留下来")
            return
        }
        #expect(store.showsRetentionBanner)
        let done = await store.purchaseRetentionOffer(offer)
        #expect(done)
        let expectedRequests: [FakeMembershipAPI.SignatureRequest] = [
            FakeMembershipAPI.SignatureRequest(productID: Self.yearlyID, offerID: Self.yearlyRetentionID, guestRegion: nil)
        ]
        #expect(api.signatureRequests == expectedRequests)
        let expectedPurchases: [FakeMembershipStoreKit.PromotionalPurchase] = [
            FakeMembershipStoreKit.PromotionalPurchase(productID: Self.yearlyID, token: Self.token, offerID: Self.yearlyRetentionID)
        ]
        #expect(storeKit.promotionalPurchases == expectedPurchases)
        #expect(deliveredIDs == [42])
        #expect(describe(store.retention) == "kept:retain_year_1y")
        #expect(!store.showsRetentionBanner)
        #expect(store.membership?.willAutoRenew == true)
        #expect(store.notice == nil)
        #expect(store.welcome == nil)
    }

    @Test("未登录也能用：不带凭证按 App Store 地区要签名，签的是空串时购买不带 appAccountToken、不上传")
    func guestKeepPurchaseHasNoToken() async {
        let api = FakeMembershipAPI(page: retentionPage(), guestPage: retentionPage(token: nil))
        api.signature = signature(token: nil)
        let storeKit = FakeMembershipStoreKit()
        storeKit.entitlements = [subscription(productID: Self.monthlyID, willAutoRenew: false, token: nil)]
        var deliveredIDs: [UInt64] = []
        let store = makeStore(api: api, storeKit: storeKit, userID: nil) { transaction in
            deliveredIDs.append(transaction.id)
            return .deferred(nil)
        }
        await store.refresh()
        guard case let .keep(offer)? = store.retention else {
            Issue.record("应当显示留下来")
            return
        }
        #expect(offer.offerID == Self.monthlyRetentionID)
        #expect(await store.purchaseRetentionOffer(offer))
        let expectedRegions: [ServerRegion?] = [.mainland]
        #expect(api.signatureRequests.map(\.guestRegion) == expectedRegions)
        let expectedTokens: [UUID?] = [nil]
        #expect(storeKit.promotionalPurchases.map(\.token) == expectedTokens)
        #expect(deliveredIDs.isEmpty)
        #expect(describe(store.retention) == "kept:retain_month_3m")
    }

    @Test("换成年卡：买年付的促销优惠，换好后重新打开也按续期信息显示换好了")
    func switchPurchasePersists() async {
        let api = FakeMembershipAPI(page: retentionPage())
        api.signature = signature(token: Self.token)
        let storeKit = FakeMembershipStoreKit()
        storeKit.entitlements = [subscription(productID: Self.monthlyID, willAutoRenew: true, firstPurchasedDaysAgo: 120)]
        let defaults = UserDefaults(suiteName: "membership-tests-\(UUID().uuidString)")!
        let store = makeStore(api: api, storeKit: storeKit, defaults: defaults) { _ in .deferred(nil) }
        await store.refresh()
        guard case let .switchToYearly(offer)? = store.retention else {
            Issue.record("应当显示换成年卡")
            return
        }
        #expect(!store.showsRetentionBanner)
        #expect(await store.purchaseRetentionOffer(offer))
        #expect(storeKit.promotionalPurchases.map(\.productID) == [Self.yearlyID])
        #expect(describe(store.retention) == "switched:retain_year_1y:confirmed")

        let reopened = makeStore(api: api, storeKit: storeKit, defaults: defaults) { _ in .deferred(nil) }
        await reopened.refresh()
        #expect(describe(reopened.retention) == "switched:retain_year_1y:confirmed")
    }

    @Test("服务端不再给这个优惠签名：提示没有扣款，收起优惠，不发起购买")
    func notOfferedHidesRetention() async {
        let api = FakeMembershipAPI(page: retentionPage())
        api.signatureError = AIRetentionOfferSignatureError.notOffered
        let storeKit = FakeMembershipStoreKit()
        storeKit.entitlements = [subscription(productID: Self.yearlyID, willAutoRenew: false)]
        let store = makeStore(api: api, storeKit: storeKit) { _ in .deferred(nil) }
        await store.refresh()
        guard case let .keep(offer)? = store.retention else {
            Issue.record("应当显示留下来")
            return
        }
        #expect(await store.purchaseRetentionOffer(offer) == false)
        #expect(store.notice == .retentionFailed)
        #expect(store.retention == nil)
        #expect(storeKit.promotionalPurchases.isEmpty)
    }

    @Test("要不到签名（断网、次数太多）或 Apple 拒绝：提示没有扣款，优惠留着可以再试")
    func retentionFailuresKeepOffer() async {
        let api = FakeMembershipAPI(page: retentionPage())
        api.signatureError = AIRetentionOfferSignatureError.billing(.serviceUnavailable)
        let storeKit = FakeMembershipStoreKit()
        storeKit.entitlements = [subscription(productID: Self.yearlyID, willAutoRenew: false)]
        let store = makeStore(api: api, storeKit: storeKit) { _ in .deferred(nil) }
        await store.refresh()
        guard case let .keep(offer)? = store.retention else {
            Issue.record("应当显示留下来")
            return
        }
        #expect(await store.purchaseRetentionOffer(offer) == false)
        #expect(store.notice == .retentionFailed)
        #expect(describe(store.retention) == "keep:retain_year_1y")
        #expect(storeKit.promotionalPurchases.isEmpty)

        store.dismissNotice()
        api.signatureError = nil
        api.signature = signature(token: Self.token)
        storeKit.promotionalPurchaseError = AIStoreKitError.unverified
        #expect(await store.purchaseRetentionOffer(offer) == false)
        #expect(store.notice == .retentionFailed)
        #expect(describe(store.retention) == "keep:retain_year_1y")
    }

    @Test("首页小卡点了 ✕：这一期不再出现，重启 App 也记得")
    func dismissingBannerPersists() async {
        let api = FakeMembershipAPI(page: retentionPage())
        let storeKit = FakeMembershipStoreKit()
        storeKit.entitlements = [subscription(productID: Self.yearlyID, willAutoRenew: false)]
        let defaults = UserDefaults(suiteName: "membership-tests-\(UUID().uuidString)")!
        let store = makeStore(api: api, storeKit: storeKit, defaults: defaults) { _ in .deferred(nil) }
        await store.refresh()
        #expect(store.showsRetentionBanner)
        store.dismissRetentionBanner()
        #expect(!store.showsRetentionBanner)
        #expect(describe(store.retention) == "keep:retain_year_1y")

        let restarted = makeStore(api: api, storeKit: storeKit, defaults: defaults) { _ in .deferred(nil) }
        await restarted.refresh()
        #expect(!restarted.showsRetentionBanner)
    }

    @Test("服务端名单变空（没配签名密钥）：刷新后会员页和首页都收起")
    func emptyServerListHidesAfterRefresh() async {
        let api = FakeMembershipAPI(page: retentionPage())
        let storeKit = FakeMembershipStoreKit()
        storeKit.entitlements = [subscription(productID: Self.yearlyID, willAutoRenew: false)]
        let store = makeStore(api: api, storeKit: storeKit) { _ in .deferred(nil) }
        await store.refresh()
        #expect(store.retention != nil)
        api.page = retentionPage(offers: [])
        await store.refresh()
        #expect(store.retention == nil)
        #expect(!store.showsRetentionBanner)
    }
}

/// 假的会员页接口。
@MainActor
final class FakeMembershipAPI: AIMembershipFetching {
    /// 一次要签名的请求。
    struct SignatureRequest: Equatable {
        /// 商品 ID。
        let productID: String

        /// 优惠 ID。
        let offerID: String

        /// 未登录时连的服务器地区；登录时为 nil。
        let guestRegion: ServerRegion?
    }

    /// 登录时返回的会员页。
    var page: AIMembershipPage

    /// 未登录时返回的会员页；没给时用 `page`。
    var guestPage: AIMembershipPage?

    /// 设了时两个接口都抛出它（模拟断网）。
    var error: Error?

    /// 要签名时返回的签名；没设时按服务端不再给这个优惠签名处理。
    var signature: AIRetentionOfferSignature?

    /// 设了时要签名抛出它。
    var signatureError: Error?

    /// 登录时查了几次。
    private(set) var signedInFetchCount = 0

    /// 未登录时每次查询连的服务器地区。
    private(set) var guestRegions: [ServerRegion] = []

    /// 依次要过的签名。
    private(set) var signatureRequests: [SignatureRequest] = []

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

    func fetchRetentionOfferSignature(productID: String, offerID: String, guestRegion: ServerRegion?) async throws -> AIRetentionOfferSignature {
        signatureRequests.append(SignatureRequest(productID: productID, offerID: offerID, guestRegion: guestRegion))
        if let signatureError { throw signatureError }
        guard let signature else { throw AIRetentionOfferSignatureError.notOffered }
        return signature
    }
}

/// 假的 StoreKit：两档会员商品都查得到，年付有「首年 ¥88」、月付有「首月 ¥6」；
/// 和 App Store Connect 一样各设了一个回归优惠：月付「¥18 开通 3 个月」（`winback_month_3m`）、年付「首年 ¥68」（`winback_year_1y`），
/// 和一个挽留优惠（促销优惠）：月付「3 个月 ¥18」（`retain_month_3m`）、年付「首年 ¥68」（`retain_year_1y`）。
@MainActor
final class FakeMembershipStoreKit: AIStoreKitProviding {
    /// 一次用促销优惠的购买。
    struct PromotionalPurchase: Equatable {
        /// 商品 ID。
        let productID: String

        /// 带的 appAccountToken；不带时为 nil。
        let token: UUID?

        /// 促销优惠 ID。
        let offerID: String
    }

    /// 有首期优惠资格的商品。
    var eligibleIDs: Set<String> = []

    /// Apple 说能用的回归优惠 ID，按 Apple 给的顺序。
    var eligibleWinBackIDs: [String] = []

    /// 当前有效的订阅；购买成功后加上一笔。
    var entitlements: [AIStoreSubscriptionEntitlement] = []

    /// 恢复购买（App Store 同步）后换成的有效订阅；为 nil 时同步不改变什么。
    var entitlementsAfterSync: [AIStoreSubscriptionEntitlement]?

    /// 设了时用促销优惠购买抛出它（模拟 Apple 说没资格、签名不对）。
    var promotionalPurchaseError: Error?

    /// 购买时带的 appAccountToken；未登录购买时为 nil。
    private(set) var purchasedTokens: [UUID?] = []

    /// 购买时带的回归优惠 ID；不带时为 nil。
    private(set) var purchasedWinBackOfferIDs: [String?] = []

    /// 依次用促销优惠的购买。
    private(set) var promotionalPurchases: [PromotionalPurchase] = []

    /// 一档会员商品：价格、首期优惠、回归优惠和挽留优惠。
    ///
    /// - Parameter id: 商品 ID，按结尾认年付、月付。
    /// - Returns: 商品。
    static func product(id: String) -> AIStoreProduct {
        let isYearly = id.hasSuffix("yearly")
        let unit: AIStoreProduct.PeriodUnit = isYearly ? .year : .month
        return AIStoreProduct(
            id: id,
            displayName: isYearly ? "Yearly" : "Monthly",
            displayPrice: isYearly ? "¥128.00" : "¥18.00",
            price: isYearly ? 128 : 18,
            currencyCode: "CNY",
            priceLocale: Locale(identifier: "zh_CN"),
            subscriptionPeriod: (unit: unit, value: 1),
            introOffer: AIStoreIntroOffer(
                displayPrice: isYearly ? "¥88.00" : "¥6.00",
                unit: unit,
                value: 1,
                periodCount: 1,
                paymentMode: .payUpFront
            ),
            winBackOffers: [
                AIStoreSubscriptionOffer(
                    id: isYearly ? "winback_year_1y" : "winback_month_3m",
                    displayPrice: isYearly ? "¥68.00" : "¥18.00",
                    unit: unit,
                    value: isYearly ? 1 : 3,
                    periodCount: 1,
                    paymentMode: .payUpFront
                )
            ],
            promotionalOffers: [
                AIStoreSubscriptionOffer(
                    id: isYearly ? "retain_year_1y" : "retain_month_3m",
                    displayPrice: isYearly ? "¥68.00" : "¥18.00",
                    unit: unit,
                    value: isYearly ? 1 : 3,
                    periodCount: 1,
                    paymentMode: .payUpFront
                )
            ]
        )
    }

    func products(for ids: [String]) async throws -> [AIStoreProduct] {
        ids.map { Self.product(id: $0) }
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

    /// 和 App Store 一样：已经是会员时这一期不变，自动续费打开，下次续费改成买的这一档、带上这个优惠；交易是当前这一期的。
    func purchase(
        productID: String,
        appAccountToken: UUID?,
        promotionalOfferID: String,
        signature: AIRetentionOfferSignature
    ) async throws -> AIStoreKitPurchaseOutcome {
        if let promotionalPurchaseError { throw promotionalPurchaseError }
        promotionalPurchases.append(PromotionalPurchase(productID: productID, token: appAccountToken, offerID: promotionalOfferID))
        entitlements = entitlements.map { current in
            AIStoreSubscriptionEntitlement(
                transactionID: current.transactionID,
                productID: current.productID,
                signedTransaction: current.signedTransaction,
                appAccountToken: current.appAccountToken,
                expiresAt: current.expiresAt,
                willAutoRenew: true,
                autoRenewProductID: productID,
                renewalOfferID: promotionalOfferID,
                firstPurchasedAt: current.firstPurchasedAt,
                isFamilyShared: current.isFamilyShared
            )
        }
        let current = entitlements.first
        return .success(
            AIStoreTransaction(
                id: current?.transactionID ?? 99,
                productID: current?.productID ?? productID,
                signedTransaction: current?.signedTransaction ?? "jws-99",
                appAccountToken: current?.appAccountToken,
                finish: {}
            )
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
