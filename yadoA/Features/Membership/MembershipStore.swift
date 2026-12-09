import Foundation
import Observation

/// 会员：谁是会员、会员页的档位与价格、购买和恢复购买。整个 App 共用一份，在根视图注入环境。
///
/// 会员绑定芽豆账号（买的时候带上服务端给的 appAccountToken），判断规则：
/// 1. 服务端说是会员（本机缓存到这一期的到期时刻）；或
/// 2. 当前 Apple 账号在 StoreKit 里有有效的会员订阅，并且它带的 appAccountToken 是当前账号的（本机还不知道当前账号的 token 时也认）。
/// 两条任意一条满足就算会员，所以断网、服务端暂时不可用都不会把会员锁住。
/// 未登录时一律不是会员（会员属于账号）。同一个 Apple ID 在另一个芽豆账号下买的会员不算，界面提示「这个会员属于另一个账号」。
///
/// 免费版的上限（订阅 3 个、周期记账 3 条）见 `MembershipLimits`；锁住的地方（含记账时选外币）点开先看会员功能演示（`MembershipFeature`），再从演示里开通。
@Observable
final class MembershipStore {
    /// 会员页上的一档：服务端的档位加上 StoreKit 的价格和首期优惠资格。
    struct PlanOffer: Equatable, Identifiable {
        /// 服务端的档位。
        let plan: AIMembershipPlan

        /// StoreKit 的商品。
        let product: AIStoreProduct

        /// 当前 Apple 账号能不能用新人首期优惠。
        let isIntroEligible: Bool

        var id: String { plan.productID }

        /// 这一档此刻要显示的首期优惠；没资格或没设时为 nil。
        var activeIntroOffer: AIStoreIntroOffer? {
            isIntroEligible ? product.introOffer : nil
        }
    }

    /// 开发页可以手动指定的会员状态。
    enum DebugOverride: String, CaseIterable {
        /// 当作会员。
        case member

        /// 当作非会员。
        case notMember
    }

    /// 当前账号的会员状态。
    enum State: Equatable {
        /// 是会员。
        case member(Membership)

        /// 不是会员。
        case notMember

        /// 当前 Apple 账号有有效的会员，但属于另一个芽豆账号。
        case ownedByOtherAccount
    }

    /// 一个有效会员的信息，界面显示到期日和是否自动续费用。
    struct Membership: Equatable {
        /// 当前这一期的到期时刻；取不到时为 nil。
        let expiresAt: Date?

        /// 是否会自动续费；取不到时为 nil（按会续费显示）。
        let willAutoRenew: Bool?

        /// 计费周期；取不到时为 nil。
        let period: AIMembershipPeriod?

        /// 是否是测试购买（沙盒）。
        let isSandbox: Bool
    }

    /// 开通成功后欢迎页要显示的内容。
    struct Welcome: Equatable, Identifiable {
        /// 会员到期（下次续费）的时刻；取不到时为 nil。
        let expiresAt: Date?

        /// 这个月到账的会员点数；没到账（测试购买不发、还没入账）时为 nil。
        let creditedPoints: Int?

        /// 测试购买不发点数的原因；正式购买为 nil。
        let withheldReason: AIStoreWithheldReason?

        var id: String { "\(expiresAt?.timeIntervalSince1970 ?? 0)-\(creditedPoints ?? -1)" }
    }

    /// 购买、恢复购买的结果提示；用户关掉后清空。
    enum Notice: Equatable, Identifiable {
        /// 等待批准（询问购买、银行验证），批准后自动开通。
        case pending

        /// 已付款，但这个会员属于另一个芽豆账号。
        case otherAccount

        /// 没能发起购买，没有扣款。
        case failed

        /// 恢复购买：没有找到这个 Apple 账号的会员。
        case nothingToRestore

        /// 恢复购买：找回了会员。
        case restored

        /// 恢复购买失败（取消登录、App Store 暂时不可用）。
        case restoreFailed

        var id: String {
            switch self {
            case .pending: "pending"
            case .otherAccount: "otherAccount"
            case .failed: "failed"
            case .nothingToRestore: "nothingToRestore"
            case .restored: "restored"
            case .restoreFailed: "restoreFailed"
            }
        }
    }

    /// 会员页的档位，按服务端顺序；还没加载、没开放或 StoreKit 查不到时为空。
    private(set) var offers: [PlanOffer] = []

    /// 会员每月送的点数；还没加载时用缓存里的，都没有时为 300。
    private(set) var monthlyPoints = MembershipStore.defaultMonthlyPoints

    /// 本产品是否开放会员购买；还没加载时沿用缓存里的判断。
    private(set) var isPurchaseEnabled = false

    /// 是否正在加载会员页。
    private(set) var isLoading = false

    /// 正在购买的商品 ID；用来显示转圈并拦住重复点击。
    private(set) var purchasingProductID: String?

    /// 是否正在恢复购买。
    private(set) var isRestoring = false

    /// 最近一次购买、恢复购买的提示。
    private(set) var notice: Notice?

    /// 刚开通会员，欢迎页要显示的内容；会员页显示后调用 `dismissWelcome()` 清空。
    private(set) var welcome: Welcome?

    /// 当前账号的会员状态；登录、刷新、购买后更新。
    private(set) var state: State = .notMember

    /// UI 自动化和宣传图用：不论登录和购买，一律当作会员（见 `unlocksForTesting()`）。
    private var isUnlockedForTesting = false

    /// 开发页手动指定的会员状态；为 nil 时跟随账号。只有调试包会读写它，正式包里一直是 nil。
    ///
    /// 只改本机判断「是不是会员」，不碰服务端和 StoreKit：会员页、上限、锁住的入口都按它走，方便来回看两种样子。
    private(set) var debugOverride: DebugOverride?

    /// 是否是会员。
    var isMember: Bool {
        if isUnlockedForTesting { return true }
        if let debugOverride { return debugOverride == .member }
        if case .member = state { return true }
        return false
    }

    /// 是否在「我的」页头和首页汇总框上显示会员身份（墨圈、会员印、「芽豆资产会员」一行）。
    ///
    /// 真会员和开发页指定的会员显示；UI 自动化和宣传图的「一律当作会员」只为解锁功能，不盖印，截图里的首页和「我的」页保持原样。
    var showsMemberMark: Bool {
        !isUnlockedForTesting && isMember
    }

    /// 当前会员的信息；不是会员时为 nil。
    var membership: Membership? {
        if case let .member(membership) = state { return membership }
        return nil
    }

    /// 服务端认定的会员缓存（按账号），断网时用；见 `Cache`。
    private var cache: Cache?

    /// 当前 Apple 账号在 StoreKit 里有效的会员订阅。
    private var entitlements: [AIStoreSubscriptionEntitlement] = []

    /// 上传时服务端说属于另一个账号的交易 ID；这些会员不算当前账号的。
    private var foreignTransactionIDs: Set<UInt64> = []

    /// 当前状态所属的账号键（服务器地区:用户 ID）；换账号时清空状态。
    private var ownerKey: String?

    /// 服务端接口。
    private let api: AIMembershipFetching

    /// StoreKit；和点数包分开一份，购买时要用它查到的 `Product`。
    private let storeKit: AIStoreKitProviding

    /// 交易入账：会员交易和点数包走同一条上传路径（同一笔交易只传一次、跨服务器地区的保护都在那里）。
    private let deliver: (AIStoreTransaction) async -> AIPointsShop.DeliveryResult

    /// 读取当前登录账号 ID 的动作；未登录时返回 nil。
    private let currentUserID: () -> String?

    /// 读取当前服务器地区的动作。
    private let currentServerRegion: () -> ServerRegion

    /// 当前是否允许联网（中国大陆地区同意隐私政策之前为 false）。
    private let isNetworkAllowed: () -> Bool

    /// 缓存会员状态的本机存储。
    private let defaults: UserDefaults

    /// 当前时间；测试注入。
    private let now: () -> Date

    /// 服务端没给每月点数时的默认值，和 yado_ai `STORE_MEMBERSHIPS` 一致。
    static let defaultMonthlyPoints = 300

    /// 本机缓存的存储键：值是字典，键为账号键，值为 `Cache` 的 JSON。
    static let cacheStorageKey = "membership.cache"

    /// 开发页手动指定会员状态的存储键，值为 `DebugOverride.rawValue`；没存表示跟随账号。
    static let debugOverrideStorageKey = "membership.debugOverride"

    /// 创建会员状态。
    ///
    /// - Parameters:
    ///   - api: 服务端接口。
    ///   - storeKit: StoreKit。
    ///   - deliver: 上传一笔交易入账，通常是 `AIPointsShop.deliver(_:)`。
    ///   - currentUserID: 读取当前登录账号 ID 的动作。
    ///   - currentServerRegion: 读取当前服务器地区的动作。
    ///   - isNetworkAllowed: 查询当前是否允许联网的动作。
    ///   - defaults: 缓存会员状态的本机存储；测试传入独立的存储。
    ///   - now: 当前时间；测试注入。
    init(
        api: AIMembershipFetching,
        storeKit: AIStoreKitProviding,
        deliver: @escaping (AIStoreTransaction) async -> AIPointsShop.DeliveryResult,
        currentUserID: @escaping () -> String?,
        currentServerRegion: @escaping () -> ServerRegion = { ServerRegion.current },
        isNetworkAllowed: @escaping () -> Bool = { true },
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init
    ) {
        self.api = api
        self.storeKit = storeKit
        self.deliver = deliver
        self.currentUserID = currentUserID
        self.currentServerRegion = currentServerRegion
        self.isNetworkAllowed = isNetworkAllowed
        self.defaults = defaults
        self.now = now
        #if DEBUG
        debugOverride = defaults.string(forKey: Self.debugOverrideStorageKey).flatMap(DebugOverride.init(rawValue:))
        #endif
        loadCacheForCurrentAccount()
        recomputeState()
    }

    /// 用登录状态和点数充值创建：凭证取自 AI 服务的 access token，交易经 `shop` 上传入账。
    ///
    /// - Parameters:
    ///   - authStore: 全局登录状态。
    ///   - shop: 点数充值，负责交易上传。
    ///   - isNetworkAllowed: 查询当前是否允许联网的动作。
    convenience init(authStore: AuthStore, shop: AIPointsShop, isNetworkAllowed: @escaping () -> Bool) {
        self.init(
            api: AIBillingAPI { try await authStore.accessTokenForAIService() },
            storeKit: AIStoreKitClient(),
            deliver: { [weak shop] transaction in
                await shop?.deliver(transaction) ?? .deferred(nil)
            },
            currentUserID: { authStore.userID },
            isNetworkAllowed: isNetworkAllowed
        )
    }

    // MARK: - 刷新

    /// 刷新会员状态和会员页：App 启动、回到前台、登录后、打开会员页时调用。
    ///
    /// 先读 StoreKit 的有效订阅（本机，不联网），再在能联网时查服务端；服务端查不到时保留缓存，不提示错误。
    func refresh() async {
        switchAccountIfNeeded()
        guard let owner = ownerKey else {
            recomputeState()
            return
        }
        entitlements = await storeKit.subscriptionEntitlements(productIDs: memberProductIDs)
        recomputeState()
        guard isNetworkAllowed() else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await api.fetchMembershipPage()
            guard ownerKey == owner else { return }
            apply(page)
            var products: [AIStoreProduct] = []
            if page.isEnabled, page.appAccountToken != nil {
                products = (try? await storeKit.products(for: page.plans.map(\.productID))) ?? []
            }
            var eligible: [String: Bool] = [:]
            for product in products where product.introOffer != nil {
                eligible[product.id] = await storeKit.isEligibleForIntroOffer(productID: product.id)
            }
            entitlements = await storeKit.subscriptionEntitlements(productIDs: memberProductIDs)
            guard ownerKey == owner else { return }
            offers = Self.offers(plans: page.plans, products: products, eligibility: eligible)
            recomputeState()
            await uploadUnknownEntitlements()
        } catch {
            // 保留缓存的会员状态，下次再试
        }
    }

    /// UI 自动化和宣传图用：之后一律当作会员，会员功能都不锁。只在 DEBUG 包的测试启动参数下调用。
    func unlocksForTesting() {
        isUnlockedForTesting = true
    }

    #if DEBUG
    /// 开发页切换会员状态：当作会员、当作非会员，或传 nil 回到跟随账号。存在本机，重启 App 后还在。
    ///
    /// - Parameter value: 要指定的状态；nil 表示跟随账号。
    func setDebugOverride(_ value: DebugOverride?) {
        debugOverride = value
        defaults.set(value?.rawValue, forKey: Self.debugOverrideStorageKey)
    }
    #endif

    /// 关掉购买、恢复购买的提示。
    func dismissNotice() {
        notice = nil
    }

    /// 欢迎页看完了。
    func dismissWelcome() {
        welcome = nil
    }

    // MARK: - 购买

    /// 开通会员：StoreKit 付款成功后上传入账，成功时准备欢迎页，其他情况放进 `notice`。
    ///
    /// - Parameter offer: 要开通的一档。
    func purchase(_ offer: PlanOffer) async {
        guard purchasingProductID == nil, let token = cache?.appAccountToken, ownerKey != nil else { return }
        purchasingProductID = offer.id
        defer { purchasingProductID = nil }
        do {
            switch try await storeKit.purchase(productID: offer.id, appAccountToken: token) {
            case let .success(transaction):
                let result = await deliver(transaction)
                await handlePurchaseDelivery(result, transaction: transaction)
            case .pending:
                notice = .pending
            case .cancelled:
                break
            }
        } catch {
            notice = .failed
        }
    }

    /// 恢复购买：让 App Store 同步这个 Apple 账号的购买，再把有效的会员告诉服务端。
    func restore() async {
        guard !isRestoring else { return }
        isRestoring = true
        defer { isRestoring = false }
        do {
            try await storeKit.syncPurchases()
        } catch {
            notice = .restoreFailed
            return
        }
        await refresh()
        if isMember {
            notice = .restored
        } else if state == .ownedByOtherAccount {
            notice = .otherAccount
        } else {
            notice = .nothingToRestore
        }
    }

    // MARK: - 私有

    /// 本机缓存的会员信息（按账号）：服务端最近一次认定的结果，加上这个账号的 appAccountToken 和会员商品 ID。
    struct Cache: Codable, Equatable {
        /// 服务端认定的会员到期时刻；不是会员时为 nil。
        var expiresAt: Date?

        /// 服务端认定的计费周期。
        var period: String?

        /// 是否是测试购买。
        var isSandbox: Bool

        /// 当前账号的 appAccountToken；用来判断 StoreKit 里的会员是不是这个账号的。
        var appAccountToken: UUID?

        /// 会员的商品 ID，断网时按它查 StoreKit 的有效订阅。
        var productIDs: [String]

        /// 每月送的点数。
        var monthlyPoints: Int

        /// 本产品是否开放会员购买。
        var isEnabled: Bool
    }

    /// 会员的商品 ID：服务端给过的就用，没给过时按本环境的 Bundle ID 拼出两档。
    private var memberProductIDs: Set<String> {
        if let ids = cache?.productIDs, !ids.isEmpty {
            return Set(ids)
        }
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        return [AIMembershipPeriod.month, .year].reduce(into: Set<String>()) { ids, period in
            ids.insert("\(bundleID).\(Self.sku(for: period))")
        }
    }

    /// 各周期的 sku，和 yado_ai `STORE_MEMBERSHIPS` 一致；只在服务端还没给过商品 ID 时兜底用。
    ///
    /// - Parameter period: 计费周期。
    /// - Returns: sku。
    static func sku(for period: AIMembershipPeriod) -> String {
        switch period {
        case .month: "member_monthly"
        case .year: "member_yearly"
        }
    }

    /// 换账号（或退出登录）时清空上一个账号的状态，读这个账号的缓存。
    private func switchAccountIfNeeded() {
        let owner = currentOwnerKey()
        guard owner != ownerKey else { return }
        offers = []
        entitlements = []
        foreignTransactionIDs = []
        welcome = nil
        loadCacheForCurrentAccount()
    }

    /// 读当前账号的缓存。
    private func loadCacheForCurrentAccount() {
        ownerKey = currentOwnerKey()
        guard let owner = ownerKey,
              let stored = defaults.dictionary(forKey: Self.cacheStorageKey) as? [String: Data],
              let data = stored[owner] else {
            cache = nil
            monthlyPoints = Self.defaultMonthlyPoints
            isPurchaseEnabled = false
            return
        }
        cache = try? JSONDecoder().decode(Cache.self, from: data)
        monthlyPoints = cache?.monthlyPoints ?? Self.defaultMonthlyPoints
        isPurchaseEnabled = cache?.isEnabled ?? false
    }

    /// 存当前账号的缓存。
    private func saveCache() {
        guard let owner = ownerKey, let cache, let data = try? JSONEncoder().encode(cache) else { return }
        var stored = defaults.dictionary(forKey: Self.cacheStorageKey) as? [String: Data] ?? [:]
        stored[owner] = data
        defaults.set(stored, forKey: Self.cacheStorageKey)
    }

    /// 用服务端的会员页更新缓存。
    ///
    /// - Parameter page: 会员页。
    private func apply(_ page: AIMembershipPage) {
        var next = cache ?? Cache(isSandbox: false, productIDs: [], monthlyPoints: Self.defaultMonthlyPoints, isEnabled: false)
        next.isEnabled = page.isEnabled
        if let token = page.appAccountToken {
            next.appAccountToken = token
        }
        if !page.plans.isEmpty {
            next.productIDs = page.plans.map(\.productID)
        }
        if page.monthlyPoints > 0 {
            next.monthlyPoints = page.monthlyPoints
        }
        apply(page.membership, to: &next)
        cache = next
        monthlyPoints = next.monthlyPoints
        isPurchaseEnabled = next.isEnabled
        saveCache()
    }

    /// 把服务端的会员状态写进缓存。
    ///
    /// - Parameters:
    ///   - membership: 服务端的会员状态；nil 表示不是会员。
    ///   - cache: 要更新的缓存。
    private func apply(_ membership: AIMembershipStatus?, to cache: inout Cache) {
        cache.expiresAt = membership?.expiresAt
        cache.period = membership?.period?.rawValue
        cache.isSandbox = membership?.isSandbox ?? false
    }

    /// 按缓存和 StoreKit 的有效订阅算出当前状态。
    private func recomputeState() {
        state = Self.state(
            isSignedIn: ownerKey != nil,
            cache: cache,
            entitlements: entitlements.filter { !foreignTransactionIDs.contains($0.transactionID) },
            hasForeignEntitlement: entitlements.contains { foreignTransactionIDs.contains($0.transactionID) },
            now: now()
        )
    }

    /// 算出会员状态（纯函数，便于测试）。
    ///
    /// - Parameters:
    ///   - isSignedIn: 是否已登录。
    ///   - cache: 当前账号的缓存。
    ///   - entitlements: StoreKit 里有效的会员订阅（已去掉服务端说属于别的账号的）。
    ///   - hasForeignEntitlement: 是否有服务端说属于别的账号的有效订阅。
    ///   - now: 当前时间。
    /// - Returns: 会员状态。
    static func state(
        isSignedIn: Bool,
        cache: Cache?,
        entitlements: [AIStoreSubscriptionEntitlement],
        hasForeignEntitlement: Bool,
        now: Date
    ) -> State {
        guard isSignedIn else { return .notMember }
        let token = cache?.appAccountToken
        let mine = entitlements.filter { entitlement in
            // 本机还不知道当前账号的 token（从没联网查过）时也认；交易没带 token 的（兑换码等）同样认，交给服务端判断
            guard let token, let owner = entitlement.appAccountToken else { return true }
            return owner == token
        }
        let latestMine = mine.max { ($0.expiresAt ?? .distantPast) < ($1.expiresAt ?? .distantPast) }
        if let expiresAt = cache?.expiresAt, expiresAt > now {
            return .member(
                Membership(
                    expiresAt: max(expiresAt, latestMine?.expiresAt ?? expiresAt),
                    willAutoRenew: latestMine?.willAutoRenew,
                    period: cache?.period.flatMap(AIMembershipPeriod.init(rawValue:)),
                    isSandbox: cache?.isSandbox ?? false
                )
            )
        }
        if let latestMine {
            return .member(
                Membership(
                    expiresAt: latestMine.expiresAt,
                    willAutoRenew: latestMine.willAutoRenew,
                    period: nil,
                    isSandbox: false
                )
            )
        }
        if hasForeignEntitlement || entitlements.count > mine.count {
            return .ownedByOtherAccount
        }
        return .notMember
    }

    /// StoreKit 里有当前账号的有效会员、服务端却说不是会员时（例如恢复购买、在别的设备上买的还没传上去），把它传给服务端。
    private func uploadUnknownEntitlements() async {
        guard cache?.expiresAt.map({ $0 <= now() }) ?? true else { return }
        for entitlement in entitlements where !foreignTransactionIDs.contains(entitlement.transactionID) {
            let transaction = AIStoreTransaction(
                id: entitlement.transactionID,
                productID: entitlement.productID,
                signedTransaction: entitlement.signedTransaction,
                appAccountToken: entitlement.appAccountToken,
                finish: {}
            )
            switch await deliver(transaction) {
            case let .delivered(result):
                if let membership = result.membership {
                    updateMembership(membership)
                }
            case .deferred(.otherAccount), .abandoned:
                foreignTransactionIDs.insert(entitlement.transactionID)
            case .deferred:
                break
            }
        }
        recomputeState()
    }

    /// 处理购买后的上传结果：开通成功准备欢迎页，属于别的账号时提示。
    ///
    /// - Parameters:
    ///   - result: 上传结果。
    ///   - transaction: 这次购买的交易。
    private func handlePurchaseDelivery(_ result: AIPointsShop.DeliveryResult, transaction: AIStoreTransaction) async {
        entitlements = await storeKit.subscriptionEntitlements(productIDs: memberProductIDs)
        switch result {
        case let .delivered(purchase):
            if let membership = purchase.membership {
                updateMembership(membership)
            }
            recomputeState()
            welcome = Welcome(
                expiresAt: purchase.membership?.expiresAt ?? membership?.expiresAt,
                creditedPoints: purchase.status == .credited ? purchase.points : nil,
                withheldReason: purchase.status == .withheld ? (purchase.withheldReason ?? .notAllowlisted) : nil
            )
        case .deferred(.otherAccount), .abandoned:
            foreignTransactionIDs.insert(transaction.id)
            recomputeState()
            notice = .otherAccount
        case .deferred:
            // 付了款，服务端暂时没确认：StoreKit 里已经有效，照样开通，点数等上传成功后到账
            recomputeState()
            welcome = Welcome(expiresAt: membership?.expiresAt, creditedPoints: nil, withheldReason: nil)
        }
    }

    /// 用上传结果里的会员状态更新缓存。
    ///
    /// - Parameter membership: 服务端返回的会员状态。
    private func updateMembership(_ membership: AIMembershipStatus) {
        guard var next = cache else { return }
        apply(membership, to: &next)
        cache = next
        saveCache()
    }

    /// 当前登录账号的账号键；未登录时为 nil。
    private func currentOwnerKey() -> String? {
        currentUserID().map { currentServerRegion().accountKey(for: $0) }
    }

    /// 按服务端的顺序，留下 StoreKit 也查得到的档位。
    ///
    /// - Parameters:
    ///   - plans: 服务端的档位。
    ///   - products: StoreKit 查到的商品。
    ///   - eligibility: 各商品的首期优惠资格。
    /// - Returns: 会员页上展示的档位。
    static func offers(plans: [AIMembershipPlan], products: [AIStoreProduct], eligibility: [String: Bool]) -> [PlanOffer] {
        let productsByID = Dictionary(products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return plans.compactMap { plan in
            productsByID[plan.productID].map {
                PlanOffer(plan: plan, product: $0, isIntroEligible: eligibility[plan.productID] ?? false)
            }
        }
    }
}

/// 免费版的上限。超出上限的已有内容照常显示、提醒、自动记账，也能改、能删，只是不能再新建。
///
/// 怎么数：订阅只数还在用的（订阅中、试用中），已取消的不算；周期记账只数自己建的、还没结束的，
/// 订阅里打开「自动记账」带出来的那条跟着订阅走，不算。
enum MembershipLimits {
    /// 免费版最多记几个订阅。
    static let freeSubscriptions = 3

    /// 免费版最多几条周期记账。
    static let freeRecurringRules = 3

    /// 算进上限的订阅个数：已取消的不算。
    ///
    /// - Parameter subscriptions: 全部订阅。
    /// - Returns: 订阅中、试用中（以及新版本同步来的不认识的状态）的个数。
    static func countedSubscriptions(_ subscriptions: [UserSubscription]) -> Int {
        subscriptions.filter { $0.status != .cancelled }.count
    }

    /// 算进上限的周期记账条数：订阅带出来的、已经结束的不算。
    ///
    /// - Parameters:
    ///   - rules: 全部周期记账。
    ///   - subscriptions: 全部订阅，用来认出哪些规则属于订阅。
    /// - Returns: 自己建的、还没结束的条数。
    static func countedRecurringRules(_ rules: [RecurringRule], subscriptions: [UserSubscription]) -> Int {
        let subscriptionRuleIDs = Set(subscriptions.compactMap(\.recurringRuleID))
        return rules.filter { !subscriptionRuleIDs.contains($0.id) && !$0.isFinished }.count
    }

    /// 还能不能再新建一个订阅。
    ///
    /// - Parameters:
    ///   - existingCount: 算进上限的订阅个数，见 `countedSubscriptions(_:)`。
    ///   - isMember: 是否是会员。
    /// - Returns: 会员一律可以；免费版不到上限时可以。
    static func canAddSubscription(existingCount: Int, isMember: Bool) -> Bool {
        isMember || existingCount < freeSubscriptions
    }

    /// 还能不能再新建一条周期记账。
    ///
    /// - Parameters:
    ///   - existingCount: 算进上限的周期记账条数，见 `countedRecurringRules(_:subscriptions:)`。
    ///   - isMember: 是否是会员。
    /// - Returns: 会员一律可以；免费版不到上限时可以。
    static func canAddRecurringRule(existingCount: Int, isMember: Bool) -> Bool {
        isMember || existingCount < freeRecurringRules
    }
}

/// 会员状态的刷新时机：换账号、同意隐私政策（允许联网）后都要重新查一次。
struct MembershipRefreshTrigger: Equatable {
    /// 当前登录账号。
    let userID: String?

    /// 是否允许联网。
    let allowsNetwork: Bool
}
