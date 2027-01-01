import Foundation
import Observation
import StoreKit

/// 会员：谁是会员、会员页的档位与价格、购买和恢复购买。整个 App 共用一份，在根视图注入环境。
///
/// 会员功能大多在本机（分类统计、资产分析、外币记账、不限订阅和周期记账），按 App Store 审核规则不能要求先注册才能买，
/// 所以不登录也能开通（购买不带 appAccountToken），登录时购买照旧带上服务端给的 appAccountToken。判断规则：
/// 1. 这台设备的 Apple 账号在 StoreKit 里有有效的会员订阅（没退款、没到期），不论登录的是哪个芽豆账号、有没有登录；或
/// 2. 服务端说当前芽豆账号是会员（本机缓存到这一期的到期时刻），例如在另一台设备上买的。
/// 两条任意一条满足就解锁本机的会员功能，所以断网、服务端暂时不可用都不会把会员锁住。
///
/// 每月的会员点数只由服务端发到绑定的芽豆账号：带 token 的订阅绑定买的那个账号，不带 token 的由第一个上传它的账号认领
/// （登录、启动、回到前台时上传，见 `uploadUnknownEntitlements()`）。点数发到哪里记在 `Membership.pointsRecipient`：
/// 未登录时提示登录后到账；服务端说属于另一个芽豆账号时功能照样解锁，会员页只安静地写一句点数发到那个账号，不弹错误。
///
/// 免费版的上限（订阅 3 个、周期记账 3 条）见 `MembershipLimits`；锁住的地方（含记账时选外币）点开先看会员功能演示（`MembershipFeature`），再从演示里开通。
@Observable
final class MembershipStore {
    /// 会员页上的一档：服务端的档位加上 StoreKit 的价格、首期优惠资格和能用的回归优惠。
    struct PlanOffer: Equatable, Identifiable {
        /// 服务端的档位。
        let plan: AIMembershipPlan

        /// StoreKit 的商品。
        let product: AIStoreProduct

        /// 当前 Apple 账号能不能用新人首期优惠。
        let isIntroEligible: Bool

        /// 当前 Apple 账号能用的回归优惠（订过又停掉的老用户，Apple 判断）；没有时为 nil。有它时优先于新人首期优惠。
        var winBackOffer: AIStoreSubscriptionOffer? = nil

        var id: String { plan.productID }

        /// 这一档此刻要显示的首期优惠；没资格、没设，或有回归优惠时为 nil（老用户本来也没有新人资格）。
        var activeIntroOffer: AIStoreIntroOffer? {
            guard winBackOffer == nil, isIntroEligible else { return nil }
            return product.introOffer
        }
    }

    /// 开发页可以手动指定的会员状态。
    enum DebugOverride: String, CaseIterable {
        /// 当作会员。
        case member

        /// 当作非会员。
        case notMember
    }

    /// 本机的会员状态：决定会员功能解不解锁。
    enum State: Equatable {
        /// 是会员，会员功能解锁。
        case member(Membership)

        /// 不是会员。
        case notMember
    }

    /// 每月的会员点数发到哪里。
    enum PointsRecipient: Equatable {
        /// 当前登录的芽豆账号（服务端认定的会员，或这个账号自己的订阅、还在等服务端确认）。
        case currentAccount

        /// 还没登录：会员来自这台设备的 Apple 账号，登录后点数发到登录的账号。
        case afterSignIn

        /// 另一个芽豆账号：这个 Apple 账号的会员已经绑定在那边，当前账号只解锁本机功能。
        case otherAccount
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

        /// 每月点数发到哪里。
        var pointsRecipient: PointsRecipient = .currentAccount

        /// 是不是公告里送的：没有订阅，不会自动续费。
        var isGift = false

        /// 公告里送的、先存着的会员天数：现在这份订阅结束后自动接上；没有时为 0。
        var savedGiftDays = 0
    }

    /// 开通成功后欢迎页要显示的内容。
    struct Welcome: Equatable, Identifiable {
        /// 会员到期（下次续费）的时刻；取不到时为 nil。
        let expiresAt: Date?

        /// 这个月到账的会员点数；没到账（测试购买不发、还没入账）时为 nil。
        let creditedPoints: Int?

        /// 测试购买不发点数的原因；正式购买为 nil。
        let withheldReason: AIStoreWithheldReason?

        /// 每月点数发到哪里：未登录开通时登录后才发，属于另一个芽豆账号时发到那边。
        var pointsRecipient: PointsRecipient = .currentAccount

        var id: String { "\(expiresAt?.timeIntervalSince1970 ?? 0)-\(creditedPoints ?? -1)" }
    }

    /// 购买、恢复购买的结果提示；用户关掉后清空。
    ///
    /// 会员绑定在另一个芽豆账号不算错误，不弹提示，会员页底部安静地写一句（见 `PointsRecipient.otherAccount`）。
    enum Notice: Equatable, Identifiable {
        /// 等待批准（询问购买、银行验证），批准后自动开通。
        case pending

        /// 没能发起购买，没有扣款。
        case failed

        /// 恢复购买：没有找到这个 Apple 账号的会员。
        case nothingToRestore

        /// 恢复购买：找回了会员。
        case restored

        /// 恢复购买失败（取消登录、App Store 暂时不可用）。
        case restoreFailed

        /// 挽留优惠没用上（要不到签名、Apple 说没资格或签名不对），没有扣款，订阅没变。
        case retentionFailed

        var id: String {
            switch self {
            case .pending: "pending"
            case .failed: "failed"
            case .nothingToRestore: "nothingToRestore"
            case .restored: "restored"
            case .restoreFailed: "restoreFailed"
            case .retentionFailed: "retentionFailed"
            }
        }
    }

    /// 一个此刻能用的挽留优惠：服务端能给它签名，StoreKit 里也查得到它的价格和时长。
    struct RetentionOffer: Equatable, Identifiable {
        /// 服务端名单里的一项（商品 + 优惠 ID）。
        let allowed: AIMembershipRetentionOffer

        /// 要买的会员商品；之后的续费价取它的 `displayPrice`。
        let product: AIStoreProduct

        /// StoreKit 里这个促销优惠的价格和时长。
        let offer: AIStoreSubscriptionOffer

        /// 要买的这一档的计费周期。
        let period: AIMembershipPeriod

        /// 从什么时候起生效：当前这一期的到期（下次续费）时刻；取不到时为 nil。
        let startsAt: Date?

        /// 要买的商品 ID。
        var productID: String { allowed.productID }

        /// 促销优惠 ID。
        var offerID: String { allowed.offerID }

        var id: String { "\(allowed.productID)|\(allowed.offerID)" }
    }

    /// 会员页（和首页提示）上要显示的挽留优惠，按设计稿 `docs/prototypes/2026-12-20-retention-offers.html`。
    enum Retention: Equatable {
        /// 触点一：关了自动续费的会员，留下来（按当前这一档的促销优惠续费，从下次续费起生效）。
        case keep(RetentionOffer)

        /// 触点一办好了：这次打开 App 里刚用了优惠、打开了自动续费。
        case kept(RetentionOffer)

        /// 触点二：月付满 3 个月、仍自动续费的会员，换成年卡（年付的促销优惠，下次续费起生效）。
        case switchToYearly(RetentionOffer)

        /// 触点二办好了：下次续费已经改成年付。`confirmsOffer` 为 true 时知道续费带着这个优惠（刚换的，
        /// 或续期信息里的优惠就是它），可以写首年价；为 false 时只说改成年卡，不写价格。
        case switchedToYearly(RetentionOffer, confirmsOffer: Bool)

        /// 这一项的优惠。
        var offer: RetentionOffer {
            switch self {
            case let .keep(offer), let .kept(offer), let .switchToYearly(offer), let .switchedToYearly(offer, _): offer
            }
        }
    }

    /// 这次打开 App 里刚办好的挽留优惠：StoreKit 的续期信息可能晚一点才更新，办好的样子先按这条显示。
    struct CompletedRetention: Equatable {
        /// 办好的是哪一种。
        enum Kind: Equatable {
            /// 留下来（打开了自动续费）。
            case kept

            /// 换成年卡。
            case switchedToYearly
        }

        /// 办好的是哪一种。
        let kind: Kind

        /// 用的是哪个优惠。
        let allowed: AIMembershipRetentionOffer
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

    /// 本机的会员状态；登录、刷新、购买后更新。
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

    /// 当前登录的账号能不能用会员专属的模型（DeepSeek）。
    ///
    /// 用模型时由服务端按登录的芽豆账号核对会员，不看这台设备的 Apple 账号：会员绑在另一个芽豆账号上、或还没登录时，
    /// 本机功能照样解锁，但模型用不了。
    var membersOnlyAccess: AIMembersOnlyAccess {
        guard isMember else { return .notMember }
        if isUnlockedForTesting || debugOverride == .member { return .member }
        return membership?.pointsRecipient == .currentAccount ? .member : .otherAccount
    }

    /// 这个 Apple 账号自己买的会员是不是绑在另一个芽豆账号上，换回那个账号登录才用得全。
    ///
    /// 比 `membersOnlyAccess == .otherAccount` 窄：要服务端明确说属于另一个账号；家人共享来的不算，那个账号是家人的；
    /// 当前账号自己也有正式会员时不算。当前账号只有获赠的会员时照样算，买的那份还在另一个账号上。
    ///
    /// - Parameter transactionIDs: 服务端说属于另一个账号的交易，见 `AIPointsShop.otherAccountPurchases`。
    /// - Returns: 有这样的会员时为 true；没登录时为 false。
    func hasMembershipElsewhere(transactionIDs: Set<UInt64>) -> Bool {
        guard ownerKey != nil, !transactionIDs.isEmpty else { return false }
        if let cache, cache.isGift != true, let expiresAt = cache.expiresAt, expiresAt > now() { return false }
        return entitlements.contains {
            transactionIDs.contains($0.transactionID) && !$0.isFamilyShared && $0.isActive(at: now())
        }
    }

    /// 是否在「我的」页头和首页汇总框上显示会员身份（墨圈、会员印、「芽豆账本会员」一行）。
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

    /// 会员页上要显示的挽留优惠；没有时为 nil，会员页和原来一样。
    ///
    /// 只看这台设备的 Apple 账号自己的订阅（StoreKit 里取得到续期信息的，不算家人共享来的、绑在另一个芽豆账号上的），
    /// 并且服务端名单里有、StoreKit 里查得到这个优惠。规则见 `retention(subscription:allowedOffers:products:completed:now:)`。
    var retention: Retention? {
        guard !isUnlockedForTesting, debugOverride != .notMember else { return nil }
        let subscription = Self.retentionSubscription(
            isSignedIn: ownerKey != nil,
            cache: cache,
            entitlements: entitlements,
            foreignTransactionIDs: foreignTransactionIDs,
            now: now()
        )
        return Self.retention(
            subscription: subscription,
            allowedOffers: cache?.retentionOffers ?? [],
            products: offers.map(\.product),
            completed: completedRetention,
            now: now()
        )
    }

    /// 首页要不要放「会员快到期了，留下来」的小卡：关了自动续费、到期前 7 天内，这一期还没关掉过它。
    var showsRetentionBanner: Bool {
        Self.showsRetentionBanner(retention, dismissedPeriodEnd: retentionBannerDismissedPeriodEnd, now: now())
    }

    /// 服务端认定的会员和会员页的档位（按账号，未登录时单独一份），断网时用；见 `Cache`。
    private var cache: Cache?

    /// 当前 Apple 账号在 StoreKit 里有效的会员订阅。
    private var entitlements: [AIStoreSubscriptionEntitlement] = []

    /// 上传时服务端说属于另一个账号的交易 ID；这些会员照样解锁本机功能，只是点数不发到当前账号。
    private var foreignTransactionIDs: Set<UInt64> = []

    /// 这次打开 App 里刚办好的挽留优惠；换账号时清空。
    private var completedRetention: CompletedRetention?

    /// 首页「留下来」小卡关掉时那一期的到期时刻（一期只出现一次）；存在本机，见 `retentionBannerStorageKey`。
    private var retentionBannerDismissedPeriodEnd: Date?

    /// 当前状态所属的账号键（服务器地区:用户 ID）；未登录时为 nil。换账号时清空状态。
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

    /// 未登录时查会员页该连哪套服务器：本机没存地区，按 App Store 地区现算。
    private let guestServerRegion: () async -> ServerRegion

    /// 当前是否允许联网（中国大陆地区同意隐私政策之前为 false）。
    private let isNetworkAllowed: () -> Bool

    /// 缓存会员状态的本机存储。
    private let defaults: UserDefaults

    /// 当前时间；测试注入。
    private let now: () -> Date

    /// 服务端没给每月点数时的默认值，和 yado_ai `STORE_MEMBERSHIPS` 一致。
    static let defaultMonthlyPoints = 300

    /// 本机缓存的存储键：值是字典，键为账号键（未登录时为 `guestCacheKey`），值为 `Cache` 的 JSON。
    static let cacheStorageKey = "membership.cache"

    /// 未登录时缓存用的键：只存会员页的档位和每月点数，没有 appAccountToken 和会员状态。
    static let guestCacheKey = "guest"

    /// 开发页手动指定会员状态的存储键，值为 `DebugOverride.rawValue`；没存表示跟随账号。
    static let debugOverrideStorageKey = "membership.debugOverride"

    /// 首页「留下来」小卡关掉时那一期到期时刻的存储键，值为 `timeIntervalSince1970`。
    static let retentionBannerStorageKey = "membership.retention.bannerDismissedPeriodEnd"

    /// 首页「留下来」小卡在到期前几天出现。
    static let retentionBannerLeadDays = 7

    /// 月付会员订满几个月才显示「换成年卡」。
    static let switchToYearlyMinimumMonths = 3

    /// 创建会员状态。
    ///
    /// - Parameters:
    ///   - api: 服务端接口。
    ///   - storeKit: StoreKit。
    ///   - deliver: 上传一笔交易入账，通常是 `AIPointsShop.deliver(_:)`。
    ///   - currentUserID: 读取当前登录账号 ID 的动作。
    ///   - currentServerRegion: 读取当前服务器地区的动作。
    ///   - guestServerRegion: 未登录时查会员页该连哪套服务器，默认按 App Store 地区现算；测试注入固定值。
    ///   - isNetworkAllowed: 查询当前是否允许联网的动作。
    ///   - defaults: 缓存会员状态的本机存储；测试传入独立的存储。
    ///   - now: 当前时间；测试注入。
    init(
        api: AIMembershipFetching,
        storeKit: AIStoreKitProviding,
        deliver: @escaping (AIStoreTransaction) async -> AIPointsShop.DeliveryResult,
        currentUserID: @escaping () -> String?,
        currentServerRegion: @escaping () -> ServerRegion = { ServerRegion.current },
        guestServerRegion: @escaping () async -> ServerRegion = {
            await ServerRegion.resolvedFromStorefront { await Storefront.current?.countryCode }
        },
        isNetworkAllowed: @escaping () -> Bool = { true },
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init
    ) {
        self.api = api
        self.storeKit = storeKit
        self.deliver = deliver
        self.currentUserID = currentUserID
        self.currentServerRegion = currentServerRegion
        self.guestServerRegion = guestServerRegion
        self.isNetworkAllowed = isNetworkAllowed
        self.defaults = defaults
        self.now = now
        #if DEBUG
        debugOverride = defaults.string(forKey: Self.debugOverrideStorageKey).flatMap(DebugOverride.init(rawValue:))
        #endif
        if let dismissed = defaults.object(forKey: Self.retentionBannerStorageKey) as? Double {
            retentionBannerDismissedPeriodEnd = Date(timeIntervalSince1970: dismissed)
        }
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
    /// 先读 StoreKit 的有效订阅（本机，不联网），再在能联网时查服务端；未登录时不带凭证查（只有档位）。
    /// 服务端查不到时保留缓存的会员状态，档位按缓存里上次的列表向 StoreKit 查价格，不提示错误。
    /// 登录时还会把服务端还不知道的有效订阅传上去（见 `uploadUnknownEntitlements()`）。
    func refresh() async {
        switchAccountIfNeeded()
        let owner = ownerKey
        entitlements = await storeKit.subscriptionEntitlements(productIDs: memberProductIDs)
        guard ownerKey == owner else { return }
        recomputeState()
        guard isNetworkAllowed() else { return }
        isLoading = true
        defer { isLoading = false }
        let page: AIMembershipPage?
        if owner == nil {
            let region = await guestServerRegion()
            page = try? await api.fetchGuestMembershipPage(region: region)
        } else {
            page = try? await api.fetchMembershipPage()
        }
        guard ownerKey == owner else { return }
        if let page {
            apply(page)
        }
        // 服务端查不到时用缓存里上次的档位，断网也能向 StoreKit 查价格、开通
        let plans = page?.plans ?? cache?.plans?.compactMap(\.plan) ?? []
        // 登录时购买要带这个账号的 appAccountToken，没拿到过就不能开通；未登录时购买不带
        let canPurchase = (cache?.isEnabled ?? false) && (owner == nil || cache?.appAccountToken != nil)
        var products: [AIStoreProduct] = []
        if canPurchase, !plans.isEmpty {
            products = (try? await storeKit.products(for: plans.map(\.productID))) ?? []
        }
        var eligible: [String: Bool] = [:]
        for product in products where product.introOffer != nil {
            eligible[product.id] = await storeKit.isEligibleForIntroOffer(productID: product.id)
        }
        // 只有设了回归优惠时才查续期信息，Apple 判断这个账号能用哪些
        var winBackOfferIDs: [String] = []
        if products.contains(where: { !$0.winBackOffers.isEmpty }) {
            winBackOfferIDs = await storeKit.eligibleWinBackOfferIDs(productIDs: products.map(\.id))
        }
        entitlements = await storeKit.subscriptionEntitlements(productIDs: memberProductIDs)
        guard ownerKey == owner else { return }
        // 两边都没查到时保留上一次的档位
        if page != nil || !products.isEmpty {
            offers = Self.offers(plans: plans, products: products, eligibility: eligible, winBackOfferIDs: winBackOfferIDs)
        }
        recomputeState()
        if owner != nil, page != nil {
            await uploadUnknownEntitlements()
        }
    }

    /// 现在是不是会员；按缓存算出来不是时，先不联网读一次 StoreKit 的有效订阅再判断。
    ///
    /// 快捷指令在后台拉起 App 时界面没出现、没走过 `refresh()`：未登录开通的会员、兑换码开通的会员只记在 StoreKit 里，
    /// 缓存里的会员状态也可能停在上一期。截图记账判断会员之前用它，免得把会员当成非会员拦下。
    ///
    /// - Returns: 是不是会员。
    func refreshEntitlementsIfNeeded() async -> Bool {
        guard !isMember else { return true }
        switchAccountIfNeeded()
        let owner = ownerKey
        let latest = await storeKit.subscriptionEntitlements(productIDs: memberProductIDs)
        guard ownerKey == owner else { return isMember }
        entitlements = latest
        recomputeState()
        return isMember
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

    /// 首页「留下来」小卡点了 ✕ 或「看看」：这一期不再出现，下一期到期前再出现。
    func dismissRetentionBanner() {
        guard case let .keep(offer)? = retention, let periodEnd = offer.startsAt else { return }
        retentionBannerDismissedPeriodEnd = periodEnd
        defaults.set(periodEnd.timeIntervalSince1970, forKey: Self.retentionBannerStorageKey)
    }

    // MARK: - 购买

    /// 开通会员：StoreKit 付款成功后准备欢迎页，等待批准、失败放进 `notice`。
    ///
    /// 登录时带上这个账号的 appAccountToken，付款后马上上传入账；未登录时不带 token，交易留在 StoreKit 里，
    /// 本机功能立刻解锁，登录后再上传（第一个上传它的芽豆账号认领，每月点数发到那个账号）。
    ///
    /// - Parameter offer: 要开通的一档。
    func purchase(_ offer: PlanOffer) async {
        guard purchasingProductID == nil, currentOwnerKey() == ownerKey else { return }
        let token: UUID?
        if ownerKey == nil {
            token = nil
        } else {
            guard let accountToken = cache?.appAccountToken else { return }
            token = accountToken
        }
        purchasingProductID = offer.id
        defer { purchasingProductID = nil }
        do {
            switch try await storeKit.purchase(productID: offer.id, appAccountToken: token, winBackOfferID: offer.winBackOffer?.id) {
            case let .success(transaction):
                if token == nil {
                    // 本机功能靠 StoreKit 的有效订阅解锁，开通即交付，马上结束交易；登录后从有效订阅里上传认领，不依赖未结束的交易
                    await transaction.finish()
                    await handleGuestPurchase()
                } else {
                    let result = await deliver(transaction)
                    await handlePurchaseDelivery(result, transaction: transaction)
                }
            case .pending:
                notice = .pending
            case .cancelled:
                break
            }
        } catch {
            notice = .failed
        }
    }

    /// 恢复购买：让 App Store 同步这个 Apple 账号的购买，再重新判断会员；登录时把有效的会员告诉服务端。
    ///
    /// 登录与否都能用。会员绑定在另一个芽豆账号也算恢复成功（本机功能解锁），会员页底部另有说明。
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
        notice = membership != nil ? .restored : .nothingToRestore
    }

    /// 兑换码刚开通了会员：和买的一样准备开通仪式，会员页开着时调用。
    ///
    /// - Parameters:
    ///   - transaction: 兑换来的会员交易。
    ///   - result: 这笔交易的上传结果；未登录时不看它。
    func welcomeRedeemed(_ transaction: AIStoreTransaction, result: AIPointsShop.DeliveryResult) async {
        switchAccountIfNeeded()
        if ownerKey == nil {
            // 和未登录开通一样：本机靠 StoreKit 的有效订阅解锁，马上结束交易，登录后从有效订阅里上传认领
            await transaction.finish()
            await handleGuestPurchase()
        } else {
            await handlePurchaseDelivery(result, transaction: transaction)
        }
    }

    // MARK: - 挽留优惠

    /// 用挽留优惠续费（触点一「继续续费」、触点二「换成年卡」）：先向服务端要签名，再带着签名向 StoreKit 购买。
    ///
    /// 已经是会员，从下次续费起生效、现在不扣钱。购买带的 appAccountToken 取签名响应里的（签进去的必须原样带上），
    /// 游客签的是空串，不带。付款成功后和开通会员一样：登录时上传入账，未登录时马上结束交易（登录后再上传认领）；
    /// 不播开通仪式，会员页原地换成办好的样子（`Retention.kept`、`.switchedToYearly`）。
    /// 要不到签名、Apple 拒绝（没资格、签名不对）都提示没有扣款；服务端说不再给这个优惠签名时顺便收起它。
    ///
    /// - Parameter offer: 会员页上正在显示的挽留优惠（`retention` 里的 `.keep` 或 `.switchToYearly`）。
    /// - Returns: 办好了时为 true；取消、等待批准、失败时为 false。
    @discardableResult
    func purchaseRetentionOffer(_ offer: RetentionOffer) async -> Bool {
        guard purchasingProductID == nil, currentOwnerKey() == ownerKey else { return false }
        let kind: CompletedRetention.Kind
        switch retention {
        case let .keep(current)? where current == offer:
            kind = .kept
        case let .switchToYearly(current)? where current == offer:
            kind = .switchedToYearly
        default:
            return false
        }
        guard isNetworkAllowed() else {
            notice = .retentionFailed
            return false
        }
        let owner = ownerKey
        purchasingProductID = offer.productID
        defer { purchasingProductID = nil }
        let signature: AIRetentionOfferSignature
        do {
            // 未登录时不带凭证，连按 App Store 地区现算的服务器（和查会员页一样）
            var guestRegion: ServerRegion?
            if owner == nil {
                guestRegion = await guestServerRegion()
            }
            signature = try await api.fetchRetentionOfferSignature(
                productID: offer.productID,
                offerID: offer.offerID,
                guestRegion: guestRegion
            )
        } catch {
            guard ownerKey == owner else { return false }
            if case AIRetentionOfferSignatureError.notOffered = error {
                removeRetentionOffer(offer.allowed)
            }
            notice = .retentionFailed
            return false
        }
        guard ownerKey == owner else { return false }
        let outcome: AIStoreKitPurchaseOutcome
        do {
            outcome = try await storeKit.purchase(
                productID: offer.productID,
                appAccountToken: signature.appAccountToken,
                promotionalOfferID: offer.offerID,
                signature: signature
            )
        } catch {
            notice = .retentionFailed
            return false
        }
        switch outcome {
        case let .success(transaction):
            if owner == nil {
                // 和未登录开通一样：本机靠 StoreKit 的有效订阅判断，马上结束交易，登录后从有效订阅里上传认领
                await transaction.finish()
            } else {
                record(await deliver(transaction), transactionID: transaction.id)
            }
            guard ownerKey == owner else { return false }
            completedRetention = CompletedRetention(kind: kind, allowed: offer.allowed)
            entitlements = await storeKit.subscriptionEntitlements(productIDs: memberProductIDs)
            recomputeState()
            return true
        case .pending:
            notice = .pending
            return false
        case .cancelled:
            return false
        }
    }

    /// 选出挽留优惠看的那个订阅：这台设备的 Apple 账号自己的、还有效的会员订阅里到期最晚的一个（纯函数，便于测试）。
    ///
    /// 家人共享来的不算（管不了续费）；登录时绑在另一个芽豆账号上的也不算（续费和点数都归那个账号），
    /// 认法和 `state(isSignedIn:cache:entitlements:foreignTransactionIDs:now:)` 里「这个账号自己的订阅」一样。
    ///
    /// - Parameters:
    ///   - isSignedIn: 是否已登录。
    ///   - cache: 当前账号的缓存，用来取这个账号的 appAccountToken。
    ///   - entitlements: StoreKit 里有效的会员订阅。
    ///   - foreignTransactionIDs: 上传时服务端说属于另一个芽豆账号的交易 ID。
    ///   - now: 当前时间。
    /// - Returns: 要看的订阅；没有时为 nil。
    static func retentionSubscription(
        isSignedIn: Bool,
        cache: Cache?,
        entitlements: [AIStoreSubscriptionEntitlement],
        foreignTransactionIDs: Set<UInt64>,
        now: Date
    ) -> AIStoreSubscriptionEntitlement? {
        let active = entitlements.filter { $0.isActive(at: now) && !$0.isFamilyShared }
        guard isSignedIn else { return latest(of: active) }
        return latest(of: owned(active, token: cache?.appAccountToken, foreignTransactionIDs: foreignTransactionIDs))
    }

    /// 算出要显示的挽留优惠（纯函数，便于测试）。
    ///
    /// 规则（设计稿 `docs/prototypes/2026-12-20-retention-offers.html`）：
    /// - 订阅取不到续期信息（不知道会不会续费）、服务端名单为空时都不显示。
    /// - 这次打开 App 里刚办好的，显示办好的样子。
    /// - 关了自动续费：用当前这一档的促销优惠留下来（触点一）。
    /// - 月付、仍自动续费：下次续费已经改成年付时显示换好了；下次续费已经带着别的优惠时（例如刚留下来的 3 个月）不再推；
    ///   第一次订阅满 3 个月才显示换成年卡（触点二）。
    /// - 其余（年付自动续费等）不显示。
    /// 每一项都要服务端名单里有、StoreKit 查得到的商品上也有这个促销优惠，价格以 StoreKit 为准。
    ///
    /// - Parameters:
    ///   - subscription: 这台设备的 Apple 账号自己的有效订阅，见 `retentionSubscription(...)`；没有时为 nil。
    ///   - allowedOffers: 服务端能签名的挽留优惠。
    ///   - products: StoreKit 查到的会员商品（带促销优惠）。
    ///   - completed: 这次打开 App 里刚办好的挽留优惠。
    ///   - now: 当前时间。
    /// - Returns: 要显示的挽留优惠；不显示时为 nil。
    static func retention(
        subscription: AIStoreSubscriptionEntitlement?,
        allowedOffers: [AIMembershipRetentionOffer],
        products: [AIStoreProduct],
        completed: CompletedRetention?,
        now: Date
    ) -> Retention? {
        guard let subscription, !allowedOffers.isEmpty,
              let currentPeriod = Self.period(forProductID: subscription.productID),
              let willAutoRenew = subscription.willAutoRenew else { return nil }
        let productsByID = Dictionary(products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // 名单里第一个满足条件、StoreKit 里也查得到的优惠
        func resolve(_ matches: (AIMembershipRetentionOffer) -> Bool) -> RetentionOffer? {
            for allowed in allowedOffers where matches(allowed) {
                guard let product = productsByID[allowed.productID],
                      let planPeriod = Self.period(forProductID: allowed.productID),
                      let offer = product.promotionalOffers.first(where: { $0.id == allowed.offerID }) else { continue }
                return RetentionOffer(
                    allowed: allowed,
                    product: product,
                    offer: offer,
                    period: planPeriod,
                    startsAt: subscription.expiresAt
                )
            }
            return nil
        }
        if let completed {
            guard let offer = resolve({ $0 == completed.allowed }) else { return nil }
            switch completed.kind {
            case .kept: return Retention.kept(offer)
            case .switchedToYearly: return Retention.switchedToYearly(offer, confirmsOffer: true)
            }
        }
        if !willAutoRenew {
            guard let keep = resolve({ $0.productID == subscription.productID }) else { return nil }
            return Retention.keep(keep)
        }
        guard currentPeriod == .month,
              let yearly = resolve({ Self.period(forProductID: $0.productID) == .year }) else { return nil }
        if let preferred = subscription.autoRenewProductID, Self.period(forProductID: preferred) == .year {
            return Retention.switchedToYearly(yearly, confirmsOffer: subscription.renewalOfferID == yearly.offerID)
        }
        guard subscription.renewalOfferID == nil,
              let firstPurchasedAt = subscription.firstPurchasedAt,
              let eligibleFrom = Calendar(identifier: .gregorian).date(
                  byAdding: .month,
                  value: Self.switchToYearlyMinimumMonths,
                  to: firstPurchasedAt
              ),
              eligibleFrom <= now else { return nil }
        return Retention.switchToYearly(yearly)
    }

    /// 首页「留下来」小卡要不要出现（纯函数，便于测试）：只给触点一（关了自动续费），到期前 7 天内、还没到期，
    /// 这一期（按到期时刻认）没关掉过。
    ///
    /// - Parameters:
    ///   - retention: 要显示的挽留优惠。
    ///   - dismissedPeriodEnd: 上次关掉小卡时那一期的到期时刻；没关过时为 nil。
    ///   - now: 当前时间。
    /// - Returns: 要出现时为 true。
    static func showsRetentionBanner(_ retention: Retention?, dismissedPeriodEnd: Date?, now: Date) -> Bool {
        guard case let .keep(offer)? = retention, let periodEnd = offer.startsAt else { return false }
        let remaining = periodEnd.timeIntervalSince(now)
        guard remaining > 0, remaining <= TimeInterval(retentionBannerLeadDays) * 86_400 else { return false }
        // 到期时刻来自 StoreKit 的毫秒时间戳，存取后差不到一秒
        if let dismissedPeriodEnd, abs(dismissedPeriodEnd.timeIntervalSince(periodEnd)) < 1 {
            return false
        }
        return true
    }

    /// 服务端不再给这个优惠签名：从缓存的名单里去掉，会员页和首页收起它，下次刷新以服务端为准。
    ///
    /// - Parameter allowed: 要去掉的一项。
    private func removeRetentionOffer(_ allowed: AIMembershipRetentionOffer) {
        guard var next = cache else { return }
        next.retentionOffers = next.retentionOffers?.filter { $0 != allowed }
        cache = next
        saveCache()
    }

    // MARK: - 私有

    /// 缓存里的一档会员：只存服务端给的商品 ID、周期和角标，价格以 StoreKit 为准。
    struct CachedPlan: Codable, Equatable {
        /// 完整的 App Store 商品 ID。
        let productID: String

        /// 计费周期，`AIMembershipPeriod.rawValue`。
        let period: String

        /// 角标，`AIMembershipPlanBadge.rawValue`；没有时为 nil。
        let badge: String?

        /// 从服务端的档位创建。
        ///
        /// - Parameter plan: 服务端的档位。
        init(_ plan: AIMembershipPlan) {
            productID = plan.productID
            period = plan.period.rawValue
            badge = plan.badge?.rawValue
        }

        /// 还原成档位；周期认不出时为 nil。
        var plan: AIMembershipPlan? {
            AIMembershipPeriod(rawValue: period).map {
                AIMembershipPlan(productID: productID, period: $0, badge: badge.flatMap(AIMembershipPlanBadge.init(rawValue:)))
            }
        }
    }

    /// 本机缓存的会员信息（按账号，未登录时单独一份）：服务端最近一次认定的结果，加上这个账号的 appAccountToken 和会员页的档位。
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

        /// 上次服务端给的档位，按展示顺序；查不到服务端时用它向 StoreKit 查价格。旧版本存的缓存没有，为 nil。
        var plans: [CachedPlan]? = nil

        /// 上次服务端给的挽留优惠名单（能签名的「商品 + 优惠」）；为空或旧版本存的缓存没有（nil）时不显示挽留优惠。
        var retentionOffers: [AIMembershipRetentionOffer]? = nil

        /// 服务端认定的会员是公告里送的，不是 App Store 订阅；旧版本存的缓存没有，为 nil。
        var isGift: Bool? = nil

        /// 公告里送的、先存着的会员天数；旧版本存的缓存没有，为 nil。
        var savedGiftDays: Int? = nil
    }

    /// 公告里送的会员没有 App Store 商品，服务端的商品 ID 固定是这个；和 yado_ai `GIFT_MEMBERSHIP_PRODUCT_ID` 一致。
    static let giftProductID = "gift"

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

    /// 一档会员的计费周期：按商品 ID 结尾的 sku 认（`sku(for:)`），StoreKit 里的订阅只有商品 ID。
    ///
    /// - Parameter productID: 商品 ID。
    /// - Returns: 计费周期；认不出时为 nil。
    static func period(forProductID productID: String) -> AIMembershipPeriod? {
        [AIMembershipPeriod.month, .year].first { productID.hasSuffix(".\(sku(for: $0))") }
    }

    /// 换账号（或退出登录）时清空上一个账号的状态，读这个账号的缓存。
    ///
    /// 退出登录时正在显示的欢迎页也清掉；未登录开通后（还没登录）不会走到这里，欢迎页照常显示。
    private func switchAccountIfNeeded() {
        let owner = currentOwnerKey()
        guard owner != ownerKey else { return }
        offers = []
        entitlements = []
        foreignTransactionIDs = []
        welcome = nil
        completedRetention = nil
        loadCacheForCurrentAccount()
    }

    /// 读当前账号（未登录时读 `guestCacheKey`）的缓存。
    private func loadCacheForCurrentAccount() {
        ownerKey = currentOwnerKey()
        guard let stored = defaults.dictionary(forKey: Self.cacheStorageKey) as? [String: Data],
              let data = stored[ownerKey ?? Self.guestCacheKey] else {
            cache = nil
            monthlyPoints = Self.defaultMonthlyPoints
            isPurchaseEnabled = false
            return
        }
        cache = try? JSONDecoder().decode(Cache.self, from: data)
        monthlyPoints = cache?.monthlyPoints ?? Self.defaultMonthlyPoints
        isPurchaseEnabled = cache?.isEnabled ?? false
    }

    /// 存当前账号（未登录时存到 `guestCacheKey`）的缓存。
    private func saveCache() {
        guard let cache, let data = try? JSONEncoder().encode(cache) else { return }
        var stored = defaults.dictionary(forKey: Self.cacheStorageKey) as? [String: Data] ?? [:]
        stored[ownerKey ?? Self.guestCacheKey] = data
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
            next.plans = page.plans.map { CachedPlan($0) }
        }
        if page.monthlyPoints > 0 {
            next.monthlyPoints = page.monthlyPoints
        }
        // 服务端给空名单（没配签名密钥）时一并清掉，挽留优惠全部收起
        next.retentionOffers = page.retentionOffers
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
        cache.isGift = membership?.productID == Self.giftProductID
        cache.savedGiftDays = membership?.savedGiftDays
    }

    /// 按缓存和 StoreKit 的有效订阅算出当前状态。
    private func recomputeState() {
        state = Self.state(
            isSignedIn: ownerKey != nil,
            cache: cache,
            entitlements: entitlements,
            foreignTransactionIDs: foreignTransactionIDs,
            now: now()
        )
    }

    /// 算出会员状态（纯函数，便于测试）。
    ///
    /// 规则：StoreKit 里有没退款、没到期的会员订阅就是会员（不论登录的是哪个芽豆账号、有没有登录）；
    /// 登录时服务端认定的会员没到期也是会员。两者都没有才不是会员。点数发到哪里另外算：
    /// 未登录为 `.afterSignIn`；服务端认定的会员、或这个账号自己的订阅为 `.currentAccount`；
    /// 只有别的芽豆账号的订阅（带着别的账号的 token，或服务端说属于另一个账号）为 `.otherAccount`。
    ///
    /// - Parameters:
    ///   - isSignedIn: 是否已登录。
    ///   - cache: 当前账号的缓存；未登录时只用来读档位，里面的会员状态不算。
    ///   - entitlements: StoreKit 里有效的会员订阅。
    ///   - foreignTransactionIDs: 上传时服务端说属于另一个芽豆账号的交易 ID。
    ///   - now: 当前时间。
    /// - Returns: 会员状态。
    static func state(
        isSignedIn: Bool,
        cache: Cache?,
        entitlements: [AIStoreSubscriptionEntitlement],
        foreignTransactionIDs: Set<UInt64>,
        now: Date
    ) -> State {
        // 读出来以后 App 一直开着，这一期可能已经到期
        let active = entitlements.filter { $0.isActive(at: now) }
        guard isSignedIn else {
            return latest(of: active).map { .member(membership(from: $0, pointsRecipient: .afterSignIn)) } ?? .notMember
        }
        let mine = owned(active, token: cache?.appAccountToken, foreignTransactionIDs: foreignTransactionIDs)
        let latestMine = latest(of: mine)
        if let expiresAt = cache?.expiresAt, expiresAt > now {
            // 同时有自己的 App Store 订阅时按订阅算
            let isGift = cache?.isGift == true && latestMine == nil
            return .member(
                Membership(
                    expiresAt: max(expiresAt, latestMine?.expiresAt ?? expiresAt),
                    // 送的会员到期就结束，不能按「取不到就当会续费」显示
                    willAutoRenew: latestMine?.willAutoRenew ?? (isGift ? false : nil),
                    period: cache?.period.flatMap(AIMembershipPeriod.init(rawValue:)),
                    isSandbox: cache?.isSandbox ?? false,
                    isGift: isGift,
                    savedGiftDays: cache?.savedGiftDays ?? 0
                )
            )
        }
        if let latestMine {
            return .member(membership(from: latestMine, pointsRecipient: .currentAccount))
        }
        if let latestForeign = latest(of: active) {
            return .member(membership(from: latestForeign, pointsRecipient: .otherAccount))
        }
        return .notMember
    }

    /// 登录时算作当前芽豆账号自己的订阅：服务端没说属于另一个账号，交易带的 token 和这个账号的一样。
    ///
    /// - Parameters:
    ///   - entitlements: 有效的订阅。
    ///   - token: 当前账号的 appAccountToken；本机还不知道时为 nil。
    ///   - foreignTransactionIDs: 上传时服务端说属于另一个芽豆账号的交易 ID。
    /// - Returns: 当前账号自己的订阅。
    private static func owned(
        _ entitlements: [AIStoreSubscriptionEntitlement],
        token: UUID?,
        foreignTransactionIDs: Set<UInt64>
    ) -> [AIStoreSubscriptionEntitlement] {
        entitlements.filter { entitlement in
            guard !foreignTransactionIDs.contains(entitlement.transactionID) else { return false }
            // 本机还不知道当前账号的 token（从没联网查过）时也认；交易没带 token 的（未登录开通、兑换码等）同样认，交给服务端判断
            guard let token, let owner = entitlement.appAccountToken else { return true }
            return owner == token
        }
    }

    /// 到期最晚的一笔订阅。
    ///
    /// - Parameter entitlements: 有效的订阅。
    /// - Returns: 到期最晚的一笔（没有到期时刻的算最早）；没有时为 nil。
    private static func latest(of entitlements: [AIStoreSubscriptionEntitlement]) -> AIStoreSubscriptionEntitlement? {
        entitlements.max { ($0.expiresAt ?? .distantPast) < ($1.expiresAt ?? .distantPast) }
    }

    /// 只凭 StoreKit 的订阅得出的会员信息：周期按商品 ID 认，沙盒取不到按正式购买算。
    ///
    /// - Parameters:
    ///   - entitlement: 有效的订阅。
    ///   - pointsRecipient: 每月点数发到哪里。
    /// - Returns: 会员信息。
    private static func membership(
        from entitlement: AIStoreSubscriptionEntitlement,
        pointsRecipient: PointsRecipient
    ) -> Membership {
        Membership(
            expiresAt: entitlement.expiresAt,
            willAutoRenew: entitlement.willAutoRenew,
            period: period(forProductID: entitlement.productID),
            isSandbox: false,
            pointsRecipient: pointsRecipient
        )
    }

    /// 登录后 StoreKit 里有有效会员、服务端却说当前账号不是会员时（例如未登录时开通的、恢复购买、在别的设备上买的还没传上去），
    /// 把它传给服务端：不带 token 的订阅由第一个上传它的账号认领；服务端说属于另一个账号时记下来，本机功能照样解锁。
    private func uploadUnknownEntitlements() async {
        // 服务端认定的会员是送的时，订阅它还不知道，照样要传
        guard ownerKey != nil,
              cache?.isGift == true || (cache?.expiresAt.map { $0 <= now() } ?? true)
        else { return }
        for entitlement in entitlements where !foreignTransactionIDs.contains(entitlement.transactionID) {
            let transaction = AIStoreTransaction(
                id: entitlement.transactionID,
                productID: entitlement.productID,
                signedTransaction: entitlement.signedTransaction,
                appAccountToken: entitlement.appAccountToken,
                isFree: entitlement.isFree,
                finish: {}
            )
            record(await deliver(transaction), transactionID: entitlement.transactionID)
        }
        recomputeState()
    }

    /// 记下一笔会员交易的上传结果：服务端给了会员状态就写进缓存；属于另一个账号（或买它的账号已不在）时记下来，
    /// 本机功能照样解锁、点数不发到当前账号；没传成的下次再传。不重新判断会员，由调用方决定什么时候判断。
    ///
    /// - Parameters:
    ///   - result: 上传结果。
    ///   - transactionID: 这笔交易的 ID。
    private func record(_ result: AIPointsShop.DeliveryResult, transactionID: UInt64) {
        switch result {
        case let .delivered(purchase):
            if let membership = purchase.membership {
                updateMembership(membership)
            }
        case .deferred(.otherAccount), .abandoned:
            foreignTransactionIDs.insert(transactionID)
        case .deferred:
            break
        }
    }

    /// 未登录开通后：重新读 StoreKit 的有效订阅解锁会员功能，欢迎页写明登录后才发点数。登录后由 `uploadUnknownEntitlements` 上传认领。
    private func handleGuestPurchase() async {
        entitlements = await storeKit.subscriptionEntitlements(productIDs: memberProductIDs)
        recomputeState()
        welcome = Welcome(expiresAt: membership?.expiresAt, creditedPoints: nil, withheldReason: nil, pointsRecipient: .afterSignIn)
    }

    /// 处理购买后的上传结果：开通成功准备欢迎页；属于别的账号时同样开通（本机功能解锁），欢迎页写明点数发到那个账号。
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
            welcome = Welcome(expiresAt: membership?.expiresAt, creditedPoints: nil, withheldReason: nil, pointsRecipient: .otherAccount)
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
    ///   - winBackOfferIDs: Apple 说当前账号能用的回归优惠 ID，越靠前越合适；每档取它自己商品上排得最靠前的一个。
    /// - Returns: 会员页上展示的档位。
    static func offers(
        plans: [AIMembershipPlan],
        products: [AIStoreProduct],
        eligibility: [String: Bool],
        winBackOfferIDs: [String] = []
    ) -> [PlanOffer] {
        let productsByID = Dictionary(products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return plans.compactMap { plan in
            productsByID[plan.productID].map { product in
                PlanOffer(
                    plan: plan,
                    product: product,
                    isIntroEligible: eligibility[plan.productID] ?? false,
                    winBackOffer: winBackOffer(for: product, eligibleIDs: winBackOfferIDs)
                )
            }
        }
    }

    /// 一个商品此刻能用的回归优惠：按 Apple 给的顺序，取第一个属于这个商品的。
    ///
    /// - Parameters:
    ///   - product: StoreKit 商品。
    ///   - eligibleIDs: 能用的回归优惠 ID。
    /// - Returns: 能用的回归优惠；没有时为 nil。
    static func winBackOffer(for product: AIStoreProduct, eligibleIDs: [String]) -> AIStoreSubscriptionOffer? {
        for id in eligibleIDs {
            if let offer = product.winBackOffers.first(where: { $0.id == id }) {
                return offer
            }
        }
        return nil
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
