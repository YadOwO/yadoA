import Foundation
import Observation

/// 点数充值：在售商品、购买和交易入账。只有登录后才有，未登录时什么都不显示。
///
/// 一笔购买分两步：StoreKit 付款成功 → 把 Apple 签名的交易上传给 yado_ai 入账，服务端确认后才结束（finish）交易。
/// 上传失败（断网、服务端暂时不可用、登录的是别的账号）时交易留在 StoreKit 里，下次 App 启动、换账号登录或打开点数页时再传，
/// 付了钱的点数不会丢。服务端也会收到 Apple 的购买通知，App 没来得及上传时由它兜底入账，两边重复也只入账一次。
///
/// 商品由服务端列出（入账点数、角标），名称和价格以 StoreKit 为准；只展示两边都有的商品。
/// 以后服务端开卖订阅时，这里按 StoreKit 的商品类型显示周期和续订说明，旧版 App 不用更新也能买（入账由服务端处理）。
///
/// 同一次加载还会算出 `pointValue`：服务端指定的锚点商品在 StoreKit 里的当地价格，用来在得到点数的地方（签到、开礼包、
/// 礼包里程碑、点数页余额）显示这些点数值多少钱。拿不到价值时它是 nil，各处整行不显示，也不影响签到和页面加载。
@Observable
final class AIPointsShop {
    /// 界面上的一个商品：服务端给的点数和角标，加上 StoreKit 给的名称和价格。
    struct Offer: Equatable, Identifiable {
        /// 服务端的商品信息。
        let item: AIStoreItem

        /// StoreKit 的商品信息。
        let product: AIStoreProduct

        var id: String { item.productID }
    }

    /// 一次购买的结果，界面据此弹出提示；用户关掉提示后清空。
    enum PurchaseNotice: Equatable, Identifiable {
        /// 已入账，带入账的点数。
        case credited(points: Int)

        /// 等待批准（询问购买、银行验证），批准后自动入账。
        case pending

        /// 已付款，但点数还没入账（网络或服务暂时不可用）；稍后自动重试，不用再买。
        case creditDelayed

        /// 已付款，但这笔购买属于另一个芽豆账号；换回那个账号登录后入账。
        case otherAccount

        /// 已付款，但这笔购买永远入不了账（买它的账号已注销，或不属于这套环境），交易已结束，用户需要向 Apple 申请退款。
        case cannotCredit

        /// 没能发起购买（商品已下架、App Store 暂时不可用等），没有扣款。
        case failed

        /// 测试版（TestFlight）的购买，不扣款、不发放点数；带上原因，额度用完和账号不发放的说法不同。
        case testPurchaseWithheld(AIStoreWithheldReason)

        var id: String {
            switch self {
            case let .credited(points): "credited-\(points)"
            case .pending: "pending"
            case .creditDelayed: "creditDelayed"
            case .otherAccount: "otherAccount"
            case .cannotCredit: "cannotCredit"
            case .failed: "failed"
            case let .testPurchaseWithheld(reason): "testPurchaseWithheld-\(reason.rawValue)"
            }
        }
    }

    /// 可以买的商品，按服务端的顺序，新人包（有的话）排在最前；未登录、没开放购买或还没加载时为空。
    private(set) var offers: [Offer] = []

    /// 点数价值的折算依据；未登录、没开放购买、后端没给锚点、StoreKit 查不到锚点商品或还没加载时为 nil。
    private(set) var pointValue: AIPointValue?

    /// 是否正在加载商品。
    private(set) var isLoading = false

    /// 最近一次加载商品失败的原因，充值区据此写取不到、可以重试；加载成功、没开放购买、没登录时为 nil。
    private(set) var loadFailure: AIBillingAPIError?

    /// 正在购买的商品 ID；用来显示转圈并拦住重复点击。
    private(set) var purchasingProductID: String?

    /// 最近一次购买的结果提示；界面展示后调用 `dismissNotice()` 清空。
    private(set) var notice: PurchaseNotice?

    /// 在售商品列表；`offers` 的服务端来源，也带着本账号的 appAccountToken。
    private var catalog: AIStoreCatalog?

    /// 当前商品列表所属的账号键（“服务器地区:用户 ID”，见 `ServerRegion.accountKey(for:)`）；换账号或退出登录时清空。
    /// 带地区：两套服务器上复制过去的老账号用户 ID 相同，换地区登录后不能拿另一套服务器给的 appAccountToken 付款。
    private var ownerKey: String?

    /// 正在上传的交易 ID；同一笔交易同时从购买结果和交易更新两条路过来时只传一次。
    private var uploadingTransactionIDs: Set<UInt64> = []

    /// 服务端说属于另一个芽豆账号的交易，和问的时候登录的是哪个账号。
    private nonisolated struct OtherAccountRecord: Codable {
        /// 账号键（`ServerRegion.accountKey(for:)`）。
        let ownerKey: String
        /// 键为交易 ID，值为商品 ID。
        let productIDs: [UInt64: String]
    }

    /// 见 `otherAccountPurchases`；改动用 `saveOtherAccountPurchases(_:owner:)`，同时存到本机。
    private var otherAccountRecord: OtherAccountRecord?

    /// 上面那份记录在本机存储里的键。
    static let otherAccountRecordKey = "ai.store.otherAccountPurchases"

    /// 交易更新的监听任务；整个 App 生命周期只有一个。
    private var updatesTask: Task<Void, Never>?

    /// 服务端接口。
    private let api: AIStorePurchasing

    /// StoreKit。
    private let storeKit: AIStoreKitProviding

    /// 读取当前登录账号 ID 的动作；未登录时返回 nil。
    private let currentUserID: () -> String?

    /// 读取当前服务器地区的动作；商品列表和 appAccountToken 按地区区分。
    private let currentServerRegion: () -> ServerRegion

    /// 记下每个 appAccountToken 由哪套服务器给出的本机存储，见 `tokenRegionsStorageKey`。
    private let defaults: UserDefaults

    /// 当前是否允许联网：中国大陆地区同意隐私政策之前为 false，此时不查商品、不上传交易（交易留到能联网后再传）。
    private let isNetworkAllowed: () -> Bool

    /// 入账成功后刷新余额的动作。
    private let didCredit: () async -> Void

    /// 创建充值状态。
    ///
    /// - Parameters:
    ///   - api: 服务端接口。
    ///   - storeKit: StoreKit。
    ///   - currentUserID: 读取当前登录账号 ID 的动作。
    ///   - currentServerRegion: 读取当前服务器地区的动作，默认读登录时存下的地区。
    ///   - defaults: 记下 appAccountToken 所属服务器的本机存储；测试传入独立的存储。
    ///   - isNetworkAllowed: 查询当前是否允许联网的动作。
    ///   - didCredit: 入账成功后调用，用来刷新余额。
    init(
        api: AIStorePurchasing,
        storeKit: AIStoreKitProviding,
        currentUserID: @escaping () -> String?,
        currentServerRegion: @escaping () -> ServerRegion = { ServerRegion.current },
        defaults: UserDefaults = .standard,
        isNetworkAllowed: @escaping () -> Bool = { true },
        didCredit: @escaping () async -> Void = {}
    ) {
        self.api = api
        self.storeKit = storeKit
        self.currentUserID = currentUserID
        self.currentServerRegion = currentServerRegion
        self.defaults = defaults
        self.isNetworkAllowed = isNetworkAllowed
        self.didCredit = didCredit
        otherAccountRecord = defaults.data(forKey: Self.otherAccountRecordKey)
            .flatMap { try? JSONDecoder().decode(OtherAccountRecord.self, from: $0) }
    }

    /// 用登录状态和点数状态创建：凭证取自 AI 服务的 access token，入账后刷新 `aiPoints` 的余额。
    ///
    /// - Parameters:
    ///   - authStore: 全局登录状态。
    ///   - aiPoints: 当前账号的点数。
    ///   - isNetworkAllowed: 查询当前是否允许联网的动作。
    convenience init(authStore: AuthStore, aiPoints: AIPointsStore, isNetworkAllowed: @escaping () -> Bool) {
        self.init(
            api: AIBillingAPI { try await authStore.accessTokenForAIService() },
            storeKit: AIStoreKitClient(),
            currentUserID: { authStore.userID },
            isNetworkAllowed: isNetworkAllowed,
            didCredit: { await aiPoints.refresh() }
        )
    }

    /// 服务端明确说属于另一个芽豆账号的交易：键为交易 ID，值为商品 ID，点数包和会员都在里面。换了账号登录后为空。
    ///
    /// 只记服务端答复的「换回那个账号就行」，不含买它的账号认不出、在另一套服务器上买的：那些换账号不一定解决得了。
    /// 存在本机：首页一打开就能提醒，不用等这次补传的答复；有人打开 App 说完一句就走，等不到。
    var otherAccountPurchases: [UInt64: String] {
        guard let otherAccountRecord, otherAccountRecord.ownerKey == currentOwnerKey() else { return [:] }
        return otherAccountRecord.productIDs
    }

    /// 是否有订阅类商品；有时界面要显示续订说明、管理订阅和恢复购买。
    var hasSubscriptions: Bool {
        offers.contains { $0.product.isSubscription }
    }

    /// 当前账号可以买的新人包；没有资格、资格已到期、没开放购买或还没加载时为 nil。
    var starterOffer: Offer? {
        visibleOffers(now: Date()).first { $0.item.isStarter }
    }

    /// 此刻应该展示的商品：`offers` 去掉资格已到期的新人包，其余商品原样保留，顺序不变。
    ///
    /// 资格在页面停留期间到期时，新人包不再显示；`offers` 本身要等下次刷新才会更新。
    ///
    /// - Parameter now: 当前时间。
    /// - Returns: 展示用的商品。
    func visibleOffers(now: Date) -> [Offer] {
        offers.filter { offer in
            guard offer.item.isStarter, let endsAt = offer.item.promotionEndsAt else { return true }
            return endsAt > now
        }
    }

    // MARK: - 生命周期

    /// 开始监听交易更新（询问购买获批、银行验证完成、订阅续订、系统弹出的回归优惠里开通、兑换码等），App 启动时调用一次，重复调用无效。
    ///
    /// - Parameter afterEach: 每笔交易上传（或因未登录等原因暂缓）之后带着上传结果调用，用来报兑换码的结果、
    ///   让会员状态马上重新判断；不需要时为 nil。
    func startObservingTransactions(afterEach: (@MainActor (AIStoreTransaction, DeliveryResult) async -> Void)? = nil) {
        guard updatesTask == nil else { return }
        updatesTask = storeKit.observeTransactionUpdates { [weak self] transaction in
            guard let self else { return }
            let result = await deliver(transaction)
            await afterEach?(transaction, result)
        }
    }

    /// 补传还没结束的交易：App 启动、换账号登录、打开点数页时调用。未登录或不能联网时什么都不做。
    func processUnfinishedTransactions() async {
        guard isNetworkAllowed(), currentUserID() != nil else { return }
        let transactions = await storeKit.unfinishedTransactions()
        forgetSettledPurchases(unfinishedIDs: Set(transactions.map(\.id)))
        for transaction in transactions {
            await deliver(transaction)
        }
    }

    /// 刷新在售商品，并补传还没结束的交易。未登录或不能联网时清空商品。
    ///
    /// 失败时保留上一次的商品并记下 `loadFailure`：手上有商品时充值区保持原样，一个都没有时写取不到、可以重试。
    func refresh() async {
        guard isNetworkAllowed(), let userID = currentUserID() else {
            clear()
            return
        }
        let region = currentServerRegion()
        let owner = region.accountKey(for: userID)
        if ownerKey != owner {
            clear()
            ownerKey = owner
        }
        isLoading = true
        defer { isLoading = false }
        do {
            // 商店地区只用来让服务端过滤限时活动；取不到时不带，服务端按不限地区处理
            let storefront = await storeKit.storefrontCountryCode()
            let catalog = try await api.fetchStoreCatalog(storefront: storefront)
            var products: [AIStoreProduct] = []
            if catalog.isEnabled, catalog.appAccountToken != nil {
                products = try await storeKit.products(for: catalog.items.map(\.productID))
            }
            guard currentOwnerKey() == owner else { return }
            if let token = catalog.appAccountToken {
                remember(token, issuedBy: region)
            }
            self.catalog = catalog
            offers = Self.offers(items: catalog.items, products: products)
            pointValue = Self.pointValue(catalog: catalog, products: products)
            // 服务端有商品、App Store 一个都没给，也算没取到（断网时 StoreKit 可能返回空的，不报错）
            let isMissingProducts = catalog.isEnabled && catalog.appAccountToken != nil
                && !catalog.items.isEmpty && products.isEmpty
            loadFailure = isMissingProducts ? .serviceUnavailable : nil
        } catch {
            // 保留上一次的商品，下次进入页面再试；离开页面时取消的不算失败
            if !Task.isCancelled, currentOwnerKey() == owner {
                loadFailure = error as? AIBillingAPIError ?? .network
            }
        }
        await processUnfinishedTransactions()
    }

    /// 签到页和「我的」页用：本账号还没成功加载过商品列表、也没在加载时才刷新一次，失败不提示，下次进页面再试。
    ///
    /// 调用方不要让签到、余额、日历等加载等它：它只是在后台准备点数价值。
    func refreshIfNeeded() async {
        guard !isLoading, catalog == nil || ownerKey != currentOwnerKey() else { return }
        await refresh()
    }

    /// 关掉购买结果提示。
    func dismissNotice() {
        notice = nil
    }

    // MARK: - 购买

    /// 购买一个商品：StoreKit 付款成功后马上上传入账，结果放进 `notice`。
    ///
    /// - Parameter offer: 要买的商品。
    func purchase(_ offer: Offer) async {
        guard purchasingProductID == nil,
              let owner = currentOwnerKey(),
              owner == ownerKey,
              let token = catalog?.appAccountToken else { return }
        purchasingProductID = offer.id
        defer { purchasingProductID = nil }
        do {
            switch try await storeKit.purchase(productID: offer.id, appAccountToken: token) {
            case let .success(transaction):
                notice = Self.notice(for: await deliver(transaction))
            case .pending:
                notice = .pending
            case .cancelled:
                break
            }
        } catch {
            notice = .failed
        }
    }

    // MARK: - 入账

    /// 一笔交易的上传结果。
    enum DeliveryResult: Equatable {
        /// 服务端已处理（入账、重复或已退款），交易已结束。
        case delivered(AIStorePurchaseResult)

        /// 永远入不了账（买它的账号已注销），交易已结束。
        case abandoned

        /// 这次没传成，交易留着下次再传。
        case deferred(AIStoreUploadError?)
    }

    /// 上传一笔交易，服务端确认后结束它；没传成时交易留着。同一笔交易正在上传时直接返回 `.deferred(nil)`。
    ///
    /// 交易带的 appAccountToken 是本机从另一套服务器拿到的（买完还没入账就换了服务器地区登录）时不上传，
    /// 返回 `.deferred(.otherAccount)`：这边的服务器不认识这个标识，会当成已注销账号的交易让 App 结束它，点数就入不了账了。
    /// 交易留着，换回那套服务器登录后再传。
    ///
    /// - Parameter transaction: 待入账的交易。
    /// - Returns: 上传结果。
    @discardableResult
    func deliver(_ transaction: AIStoreTransaction) async -> DeliveryResult {
        guard isNetworkAllowed(), currentUserID() != nil else { return .deferred(.billing(.notSignedIn)) }
        if let token = transaction.appAccountToken,
           let issuer = issuingRegion(of: token),
           issuer != currentServerRegion() {
            return .deferred(.otherAccount)
        }
        guard uploadingTransactionIDs.insert(transaction.id).inserted else { return .deferred(nil) }
        defer { uploadingTransactionIDs.remove(transaction.id) }
        let owner = currentOwnerKey()
        do {
            let result = try await api.submitPurchase(signedTransaction: transaction.signedTransaction)
            noteOwnership(of: transaction, isOtherAccount: false, askedBy: owner)
            await transaction.finish()
            // 服务端只要有这个账号付过钱的购买记录，新人包资格就没了（免费兑换码不算，新人包留着）；
            // 不重新拉列表，免得和补传交易互相调用
            if !transaction.isFree {
                offers.removeAll { $0.item.isStarter }
            }
            await didCredit()
            return .delivered(result)
        } catch let error as AIStoreUploadError {
            if error == .otherAccount {
                noteOwnership(of: transaction, isOtherAccount: true, askedBy: owner)
            }
            if error.shouldFinishTransaction {
                await transaction.finish()
                return .abandoned
            }
            return .deferred(error)
        } catch {
            return .deferred(nil)
        }
    }

    // MARK: - 私有

    /// 记下服务端说这笔交易是不是另一个账号的；等答复时已经换了账号的不记。
    ///
    /// - Parameters:
    ///   - transaction: 刚上传的交易。
    ///   - isOtherAccount: 服务端是否说它属于另一个账号。
    ///   - owner: 上传时登录的账号键。
    private func noteOwnership(of transaction: AIStoreTransaction, isOtherAccount: Bool, askedBy owner: String?) {
        guard let owner, owner == currentOwnerKey() else { return }
        var productIDs = otherAccountPurchases
        productIDs[transaction.id] = isOtherAccount ? transaction.productID : nil
        saveOtherAccountPurchases(productIDs, owner: owner)
    }

    /// 上次记下的点数包，交易已经结束了（换回原账号入了账、退了款）就不再算。
    ///
    /// 会员不在这里去掉：它的交易早就结束了，还有没有效由 `MembershipStore` 对照 StoreKit 的有效订阅判断。
    ///
    /// - Parameter unfinishedIDs: StoreKit 里还没结束的交易。
    private func forgetSettledPurchases(unfinishedIDs: Set<UInt64>) {
        guard let owner = currentOwnerKey() else { return }
        saveOtherAccountPurchases(
            otherAccountPurchases.filter { id, productID in
                unfinishedIDs.contains(id) || MembershipStore.period(forProductID: productID) != nil
            },
            owner: owner
        )
    }

    /// 更新属于另一个账号的交易，并存到本机；没变就不写，免得首页跟着白算一遍。
    ///
    /// - Parameters:
    ///   - productIDs: 键为交易 ID，值为商品 ID。
    ///   - owner: 登录着的账号键。
    private func saveOtherAccountPurchases(_ productIDs: [UInt64: String], owner: String) {
        guard productIDs != otherAccountPurchases else { return }
        let record = OtherAccountRecord(ownerKey: owner, productIDs: productIDs)
        otherAccountRecord = record
        defaults.set(try? JSONEncoder().encode(record), forKey: Self.otherAccountRecordKey)
    }

    /// 清空与账号相关的状态。正在进行的购买不打断，它的结果仍会提示。
    private func clear() {
        catalog = nil
        offers = []
        pointValue = nil
        loadFailure = nil
        ownerKey = nil
    }

    /// 当前登录账号的账号键：服务器地区加用户 ID（`ServerRegion.accountKey(for:)`）；未登录时为 nil。
    private func currentOwnerKey() -> String? {
        currentUserID().map { currentServerRegion().accountKey(for: $0) }
    }

    /// 本机记下 appAccountToken 由哪套服务器给出的存储键：值是字典，键为小写的 token，值为 `ServerRegion.rawValue`。
    ///
    /// 每个账号在每套服务器上只有一个 token，条目很少，不清理；退出登录后也要留着，换回那套服务器时才认得出没入账的交易。
    static let tokenRegionsStorageKey = "ai.store.accountTokenRegions"

    /// 记下一个 appAccountToken 由哪套服务器给出。
    ///
    /// - Parameters:
    ///   - token: 商品列表里带的 appAccountToken。
    ///   - region: 给出它的服务器地区。
    private func remember(_ token: UUID, issuedBy region: ServerRegion) {
        var regions = defaults.dictionary(forKey: Self.tokenRegionsStorageKey) as? [String: String] ?? [:]
        let key = token.uuidString.lowercased()
        guard regions[key] != region.rawValue else { return }
        regions[key] = region.rawValue
        defaults.set(regions, forKey: Self.tokenRegionsStorageKey)
    }

    /// 一个 appAccountToken 由哪套服务器给出。
    ///
    /// - Parameter token: 交易带的 appAccountToken。
    /// - Returns: 给出它的服务器地区；本机没见过（例如在另一台设备上买的）时为 nil，照常上传。
    private func issuingRegion(of token: UUID) -> ServerRegion? {
        let regions = defaults.dictionary(forKey: Self.tokenRegionsStorageKey) as? [String: String]
        return regions?[token.uuidString.lowercased()].flatMap(ServerRegion.init(rawValue:))
    }

    /// 按服务端的顺序，留下 StoreKit 也查得到的商品；新人包挪到最前面，其余保持服务端顺序。
    ///
    /// - Parameters:
    ///   - items: 服务端列出的商品。
    ///   - products: StoreKit 查到的商品。
    /// - Returns: 界面上展示的商品。
    static func offers(items: [AIStoreItem], products: [AIStoreProduct]) -> [Offer] {
        let productsByID = Dictionary(products.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let available = items.compactMap { item in
            productsByID[item.productID].map { Offer(item: item, product: $0) }
        }
        // 稳定排序：先新人包，再其他
        return available.filter { $0.item.isStarter } + available.filter { !$0.item.isStarter }
    }

    /// 新人包资格还剩几天：不足一天按 1 天算。
    ///
    /// - Parameters:
    ///   - endsAt: 资格到期的时刻。
    ///   - now: 当前时间。
    /// - Returns: 剩余天数（向上取整，最小为 1）；已经到期时为 nil。
    static func starterDaysLeft(endsAt: Date, now: Date) -> Int? {
        let remaining = endsAt.timeIntervalSince(now)
        guard remaining > 0 else { return nil }
        return max(Int((remaining / 86_400).rounded(.up)), 1)
    }

    /// 限时多送结束日期的显示时刻。
    ///
    /// 限时多送的结束时刻不含在活动内，显示日期取它前 1 秒，也就是活动的最后一刻。
    ///
    /// - Parameter endsAt: 服务端给的活动结束时刻（不含）。
    /// - Returns: 用来取显示日期的时刻。
    static func bonusLastMoment(endsAt: Date) -> Date {
        endsAt.addingTimeInterval(-1)
    }

    /// 找出点数价值的折算依据：服务端指定的锚点商品，要在商品列表和 StoreKit 结果里都找得到。
    ///
    /// - Parameters:
    ///   - catalog: 服务端的在售商品列表。
    ///   - products: StoreKit 查到的商品。
    /// - Returns: 折算依据；没开放购买、没有锚点或任一边找不到锚点商品时为 nil。
    static func pointValue(catalog: AIStoreCatalog, products: [AIStoreProduct]) -> AIPointValue? {
        guard catalog.isEnabled,
              let anchorID = catalog.valueAnchorProductID,
              let item = catalog.items.first(where: { $0.productID == anchorID }),
              let product = products.first(where: { $0.id == anchorID }) else { return nil }
        return AIPointValue(item: item, product: product)
    }

    /// 把购买后的上传结果转成提示。
    ///
    /// - Parameter result: 上传结果。
    /// - Returns: 要展示的提示；入账后已退款等不用打扰用户的情况为 nil。
    static func notice(for result: DeliveryResult) -> PurchaseNotice? {
        switch result {
        case let .delivered(purchase):
            switch purchase.status {
            case .revoked: nil
            case .withheld: .testPurchaseWithheld(purchase.withheldReason ?? .notAllowlisted)
            case .credited, .duplicate, .unknown: .credited(points: purchase.points)
            }
        case .abandoned:
            .cannotCredit
        case .deferred(.otherAccount):
            .otherAccount
        case .deferred:
            .creditDelayed
        }
    }
}

/// 按锚点商品的当地价格折算点数价值，只在得到点数的地方显示。
///
/// 算法：N 点的价值 = 锚点价格 × N ÷ 锚点点数，全程用 `Decimal`，按锚点商品的币种和地区格式输出，小数位跟着货币走。
nonisolated struct AIPointValue: Equatable, Sendable {
    /// 锚点商品在 StoreKit 里的当地价格。
    let anchorPrice: Decimal

    /// 锚点商品入账的点数。
    let anchorPoints: Int

    /// 价格的币种代码，例如 `CNY`、`USD`。
    let currencyCode: String

    /// 价格的地区格式，决定货币符号和小数位的写法。
    let priceLocale: Locale

    /// 用服务端的锚点商品和 StoreKit 的同一个商品创建。
    ///
    /// - Parameters:
    ///   - item: 服务端列出的锚点商品。
    ///   - product: StoreKit 查到的锚点商品。
    /// - Returns: 折算依据；两边不是同一个商品、点数或价格不大于 0 时为 nil（除数为 0 或价格为 0 都算不出有意义的价值）。
    init?(item: AIStoreItem, product: AIStoreProduct) {
        guard item.productID == product.id, item.points > 0, product.price > 0 else { return nil }
        anchorPrice = product.price
        anchorPoints = item.points
        currencyCode = product.currencyCode
        priceLocale = product.priceLocale
    }

    /// 折算 N 点值多少钱，已按币种格式化。
    ///
    /// 先乘后除，不先把每点的价格取整，小数位由货币的格式决定。
    ///
    /// - Parameter points: 点数。
    /// - Returns: 例如 `¥1.20`；点数不大于 0 时为 nil。
    func amountText(points: Int) -> String? {
        guard points > 0 else { return nil }
        let amount = anchorPrice * Decimal(points) / Decimal(anchorPoints)
        return amount.formatted(Decimal.FormatStyle.Currency(code: currencyCode, locale: priceLocale))
    }
}
