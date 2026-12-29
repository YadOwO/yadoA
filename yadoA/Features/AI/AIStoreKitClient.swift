import Foundation
import StoreKit

/// StoreKit 里的一个商品，只留界面和购买用得到的信息；测试用假数据创建，不依赖 StoreKit 的 `Product`。
nonisolated struct AIStoreProduct: Equatable, Identifiable, Sendable {
    /// 自动续期订阅的周期单位。
    nonisolated enum PeriodUnit: Equatable, Sendable {
        case day, week, month, year
    }

    /// 商品 ID。
    let id: String

    /// App Store Connect 里填的商品名称，已按用户的语言本地化。
    let displayName: String

    /// 当地价格文本，例如“¥6.00”“$0.99”。
    let displayPrice: String

    /// StoreKit 的 `Product.price`：当地货币的价格数值，用来折算点数价值；显示价格用 `displayPrice`。
    let price: Decimal

    /// 价格的币种代码（取自 `Product.priceFormatStyle`），例如 `CNY`、`USD`。
    let currencyCode: String

    /// 价格的地区格式（取自 `Product.priceFormatStyle`），决定金额的小数位、分隔符和货币符号位置。
    let priceLocale: Locale

    /// 自动续期订阅的周期，例如 1 个月；不是订阅时为 nil。以后服务端开卖订阅时，旧版 App 也能据此显示周期和续订说明。
    let subscriptionPeriod: (unit: PeriodUnit, value: Int)?

    /// 自动续期订阅的新人首期优惠（App Store Connect 里的推介促销）；没设、或不是订阅时为 nil。
    /// 有没有资格另外问 `AIStoreKitProviding.isEligibleForIntroOffer(productID:)`。
    let introOffer: AIStoreIntroOffer?

    /// 自动续期订阅的回归优惠（App Store Connect 里的赢回优惠，给订过又停掉的老用户）；没设、或不是订阅时为空。
    /// 哪些能用由 Apple 判断，另外问 `AIStoreKitProviding.eligibleWinBackOfferIDs(productIDs:)`。
    let winBackOffers: [AIStoreSubscriptionOffer]

    /// 自动续期订阅的促销优惠（App Store Connect 里的 Promotional Offer，给现有会员的挽留优惠）；没设、或不是订阅时为空。
    /// 购买前要向服务端要签名（`AIMembershipFetching.fetchRetentionOfferSignature`），有没有资格由 Apple 在购买时判断。
    let promotionalOffers: [AIStoreSubscriptionOffer]

    /// 是否是自动续期订阅。
    var isSubscription: Bool {
        subscriptionPeriod != nil
    }

    /// 逐字段创建。
    init(
        id: String,
        displayName: String,
        displayPrice: String,
        price: Decimal,
        currencyCode: String,
        priceLocale: Locale,
        subscriptionPeriod: (unit: PeriodUnit, value: Int)? = nil,
        introOffer: AIStoreIntroOffer? = nil,
        winBackOffers: [AIStoreSubscriptionOffer] = [],
        promotionalOffers: [AIStoreSubscriptionOffer] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.displayPrice = displayPrice
        self.price = price
        self.currencyCode = currencyCode
        self.priceLocale = priceLocale
        self.subscriptionPeriod = subscriptionPeriod
        self.introOffer = introOffer
        self.winBackOffers = winBackOffers
        self.promotionalOffers = promotionalOffers
    }

    static func == (lhs: AIStoreProduct, rhs: AIStoreProduct) -> Bool {
        lhs.id == rhs.id && lhs.displayName == rhs.displayName && lhs.displayPrice == rhs.displayPrice
            && lhs.price == rhs.price && lhs.currencyCode == rhs.currencyCode && lhs.priceLocale == rhs.priceLocale
            && lhs.subscriptionPeriod?.unit == rhs.subscriptionPeriod?.unit
            && lhs.subscriptionPeriod?.value == rhs.subscriptionPeriod?.value
            && lhs.introOffer == rhs.introOffer
            && lhs.winBackOffers == rhs.winBackOffers
            && lhs.promotionalOffers == rhs.promotionalOffers
    }
}

/// 自动续期订阅上一个带 ID 的优惠：回归优惠（Apple 的 win-back offer，给订过又停掉的老用户）或促销优惠
/// （Promotional Offer，给现有会员的挽留优惠），例如「¥18 开通 3 个月」「首年 ¥68」，之后按原价续费。
nonisolated struct AIStoreSubscriptionOffer: Equatable, Sendable {
    /// App Store Connect 里的优惠 ID，例如 `winback_month_3m`、`retain_year_1y`；购买时按它找到 StoreKit 的优惠。
    let id: String

    /// 优惠价的当地价格文本；先付时是整个优惠期一次付清的金额，例如“¥18.00”。
    let displayPrice: String

    /// 每期的周期单位。
    let unit: AIStoreProduct.PeriodUnit

    /// 每期的周期长度，例如 3（个月）。
    let value: Int

    /// 优惠持续几期。
    let periodCount: Int

    /// 付款方式。
    let paymentMode: AIStoreIntroOffer.PaymentMode

    /// 优惠一共覆盖多久：`value × periodCount` 个单位（先付时 StoreKit 给的是整段时长、periodCount 为 1）。
    var totalDuration: (unit: AIStoreProduct.PeriodUnit, value: Int) {
        (unit, value * max(periodCount, 1))
    }
}

/// 自动续期订阅的新人首期优惠：例如「首月 ¥6」「首年 ¥88」（先付一期）。
nonisolated struct AIStoreIntroOffer: Equatable, Sendable {
    /// 付款方式。
    nonisolated enum PaymentMode: Equatable, Sendable {
        /// 先付：一次付清整个优惠期。
        case payUpFront

        /// 按期付：优惠期内每期按优惠价付。
        case payAsYouGo

        /// 免费试用。
        case freeTrial
    }

    /// 优惠价的当地价格文本，例如“¥88.00”。
    let displayPrice: String

    /// 每期的周期单位。
    let unit: AIStoreProduct.PeriodUnit

    /// 每期的周期长度，例如 1（个月）。
    let value: Int

    /// 优惠持续几期。
    let periodCount: Int

    /// 付款方式。
    let paymentMode: PaymentMode
}

/// 当前 Apple 账号下一个有效的会员订阅（StoreKit 本机的有效购买）；没网时靠它判断会员。
nonisolated struct AIStoreSubscriptionEntitlement: Equatable, Sendable {
    /// 当前这一期的交易 ID。
    let transactionID: UInt64

    /// 商品 ID。
    let productID: String

    /// Apple 签名的交易（JWS）；服务端还不知道这个会员时（例如恢复购买后）上传给它。
    let signedTransaction: String

    /// 购买时带的 appAccountToken；服务端靠它认账号，本机用它判断这个会员是不是当前账号的。
    let appAccountToken: UUID?

    /// 当前这一期的到期时刻；取不到时为 nil。
    let expiresAt: Date?

    /// 是否会自动续费；取不到时为 nil。
    let willAutoRenew: Bool?

    /// 下次续费要续的商品 ID（续期信息的 autoRenewPreference）：月付会员换成年卡后是年付的商品；取不到时为 nil。
    var autoRenewProductID: String? = nil

    /// 下次续费已经带上的优惠 ID（续期信息里的 offer，例如刚用了的挽留优惠）；没有或取不到时为 nil。
    var renewalOfferID: String? = nil

    /// 第一次订阅会员的时刻（交易的 originalPurchaseDate，同一个订阅群组里的第一次购买）；取不到时为 nil。
    var firstPurchasedAt: Date? = nil

    /// 是否是家人共享来的订阅（不是这个 Apple 账号自己买的）：共享来的管不了续费，也用不了挽留优惠。
    var isFamilyShared = false

    /// 这一期是否没花钱（例如免费兑换码换来的）；上传时带上，免得当成付费购买把新人包撤掉。
    var isFree = false

    /// 一笔订阅交易此刻还算不算有效会员：没退款（撤销），也没到期；没有到期时刻的按有效算。
    ///
    /// - Parameters:
    ///   - revocationDate: 交易的退款（撤销）时刻；没退款时为 nil。
    ///   - expirationDate: 这一期的到期时刻。
    ///   - now: 当前时间。
    /// - Returns: 有效时为 true。
    static func isActive(revocationDate: Date?, expirationDate: Date?, now: Date) -> Bool {
        revocationDate == nil && (expirationDate ?? .distantFuture) > now
    }

    /// 此刻是否还没到期：读出来以后 App 一直开着，可能已经过了这一期的到期时刻。
    ///
    /// - Parameter now: 当前时间。
    /// - Returns: 没有到期时刻或还没到期时为 true。
    func isActive(at now: Date) -> Bool {
        Self.isActive(revocationDate: nil, expirationDate: expiresAt, now: now)
    }
}

/// 一笔已经通过 StoreKit 本机校验、等待入账的交易。
struct AIStoreTransaction: Sendable {
    /// App Store 的交易 ID。
    let id: UInt64

    /// 商品 ID。
    let productID: String

    /// Apple 签名的交易（JWS），上传给服务端校验入账。
    let signedTransaction: String

    /// 购买时带的 appAccountToken（服务端给每个账号的标识）；在 App Store 商品页直接购买等没带时为 nil。
    let appAccountToken: UUID?

    /// 是否是用兑换码换来的交易。
    let isOfferCode: Bool

    /// 是否没花钱（免费兑换码换来的）；打折的兑换码付了钱，不算。
    let isFree: Bool

    /// 结束这笔交易；只能在服务端入账成功（或确定永远入不了账）之后调用，否则 StoreKit 不会再交付它。
    let finish: @Sendable () async -> Void

    /// 逐字段创建。
    init(
        id: UInt64,
        productID: String,
        signedTransaction: String,
        appAccountToken: UUID? = nil,
        isOfferCode: Bool = false,
        isFree: Bool = false,
        finish: @escaping @Sendable () async -> Void
    ) {
        self.id = id
        self.productID = productID
        self.signedTransaction = signedTransaction
        self.appAccountToken = appAccountToken
        self.isOfferCode = isOfferCode
        self.isFree = isFree
        self.finish = finish
    }
}

/// 一次购买在 StoreKit 这一侧的结果。
enum AIStoreKitPurchaseOutcome: Sendable {
    /// 付款成功，交易等待入账。
    case success(AIStoreTransaction)

    /// 等待中：家长批准（询问购买）或银行验证，完成后从交易更新里交付。
    case pending

    /// 用户取消。
    case cancelled
}

/// StoreKit 购买出错的原因。
enum AIStoreKitError: Error, Equatable {
    /// 商品还没从 StoreKit 加载，或已下架。
    case productUnavailable

    /// StoreKit 本机校验交易失败（签名不对），不交付、不上传。
    case unverified
}

/// StoreKit 的能力：查商品、购买、读取没结束的交易、监听交易更新；测试注入假实现。
protocol AIStoreKitProviding: AnyObject {
    /// 按商品 ID 查商品；查不到的商品（没在 App Store Connect 建好、已下架）不在结果里。
    ///
    /// - Parameter ids: 商品 ID。
    /// - Returns: 查到的商品。
    /// - Throws: StoreKit 的网络或系统错误。
    func products(for ids: [String]) async throws -> [AIStoreProduct]

    /// 购买一个已查到的商品。
    ///
    /// - Parameters:
    ///   - productID: 商品 ID，必须先用 `products(for:)` 查过。
    ///   - appAccountToken: 服务端给的账号标识，Apple 原样写进交易，服务端据此确认交易属于哪个账号；
    ///     未登录开通会员时为 nil，交易不带标识，登录后第一个上传它的芽豆账号认领。
    ///   - winBackOfferID: 要用的回归优惠 ID（`AIStoreSubscriptionOffer.id`）；不用时为 nil。商品上找不到这个优惠时抛
    ///     `AIStoreKitError.productUnavailable`，不按原价扣款（按钮上写的是优惠价）。
    /// - Returns: 购买结果。
    /// - Throws: `AIStoreKitError` 或 StoreKit 的错误。
    func purchase(productID: String, appAccountToken: UUID?, winBackOfferID: String?) async throws -> AIStoreKitPurchaseOutcome

    /// 用促销优惠（给现有会员的挽留优惠）购买一个已查到的会员商品：已经是会员时从下次续费起生效，现在不扣钱。
    ///
    /// - Parameters:
    ///   - productID: 商品 ID，必须先用 `products(for:)` 查过。
    ///   - appAccountToken: 签名里签进去的 appAccountToken（`AIRetentionOfferSignature.appAccountToken`），必须原样一致，
    ///     否则 Apple 验签失败；为 nil 时不带。
    ///   - promotionalOfferID: 促销优惠 ID（`AIStoreSubscriptionOffer.id`）。商品上找不到这个优惠时抛
    ///     `AIStoreKitError.productUnavailable`，不按原价扣款。
    ///   - signature: 服务端给的签名。
    /// - Returns: 购买结果。
    /// - Throws: `AIStoreKitError` 或 StoreKit 的错误（例如没资格、签名不对）。
    func purchase(
        productID: String,
        appAccountToken: UUID?,
        promotionalOfferID: String,
        signature: AIRetentionOfferSignature
    ) async throws -> AIStoreKitPurchaseOutcome

    /// 当前 Apple 账号下还没结束的交易（付了款但还没确认入账的）。
    ///
    /// - Returns: 通过本机校验的交易。
    func unfinishedTransactions() async -> [AIStoreTransaction]

    /// 开始监听交易更新（询问购买获批、在其他设备购买、订阅续订等），整个 App 生命周期只调用一次。
    ///
    /// - Parameter handler: 收到一笔通过本机校验的交易时调用。
    /// - Returns: 监听任务。
    func observeTransactionUpdates(_ handler: @escaping @MainActor (AIStoreTransaction) async -> Void) -> Task<Void, Never>

    /// StoreKit 当前 Storefront 的国家代码（ISO 3166-1 三位字母码），取不到时为 nil。
    ///
    /// - Returns: 例如 `CHN`、`USA`；服务端据此只给对应地区的限时活动。
    func storefrontCountryCode() async -> String?

    /// 当前 Apple 账号能不能享受这个订阅的新人首期优惠（同一个订阅群组只能用一次）。
    ///
    /// - Parameter productID: 订阅的商品 ID，必须先用 `products(for:)` 查过。
    /// - Returns: 有资格时为 true；查不到商品、不是订阅时为 false。
    func isEligibleForIntroOffer(productID: String) async -> Bool

    /// 当前 Apple 账号能用的回归优惠 ID：Apple 按订阅群组的续期信息给出（订过又停掉的老用户才有），越靠前越合适。
    ///
    /// - Parameter productIDs: 会员的商品 ID，必须先用 `products(for:)` 查过；按它们所在的订阅群组查。
    /// - Returns: 能用的优惠 ID，按 Apple 给的顺序；没有资格、查不到时为空。
    func eligibleWinBackOfferIDs(productIDs: [String]) async -> [String]

    /// 当前 Apple 账号下还有效的会员订阅。
    ///
    /// - Parameter productIDs: 会员的商品 ID。
    /// - Returns: 通过本机校验、没退款、没到期的订阅。
    func subscriptionEntitlements(productIDs: Set<String>) async -> [AIStoreSubscriptionEntitlement]

    /// 恢复购买：让 App Store 把这个 Apple 账号的购买同步到本机（会弹出 Apple 账号登录）。
    ///
    /// - Throws: 用户取消或 App Store 不可用。
    func syncPurchases() async throws
}

extension AIStoreKitProviding {
    /// 不带回归优惠购买（点数包、普通开通会员）。
    ///
    /// - Parameters:
    ///   - productID: 商品 ID，必须先用 `products(for:)` 查过。
    ///   - appAccountToken: 服务端给的账号标识；未登录开通会员时为 nil。
    /// - Returns: 购买结果。
    /// - Throws: `AIStoreKitError` 或 StoreKit 的错误。
    func purchase(productID: String, appAccountToken: UUID?) async throws -> AIStoreKitPurchaseOutcome {
        try await purchase(productID: productID, appAccountToken: appAccountToken, winBackOfferID: nil)
    }

    // 默认实现给只关心点数包的测试替身用：没有首期优惠资格、没有回归优惠、买不了促销优惠、没有有效订阅、恢复购买什么都不做

    func purchase(
        productID: String,
        appAccountToken: UUID?,
        promotionalOfferID: String,
        signature: AIRetentionOfferSignature
    ) async throws -> AIStoreKitPurchaseOutcome {
        throw AIStoreKitError.productUnavailable
    }

    func isEligibleForIntroOffer(productID: String) async -> Bool {
        false
    }

    func eligibleWinBackOfferIDs(productIDs: [String]) async -> [String] {
        []
    }

    func subscriptionEntitlements(productIDs: Set<String>) async -> [AIStoreSubscriptionEntitlement] {
        []
    }

    func syncPurchases() async throws {}
}

/// 基于 StoreKit 2 的实现。
final class AIStoreKitClient: AIStoreKitProviding {
    /// 查到的商品，购买时要用 StoreKit 的 `Product` 对象。
    private var loadedProducts: [String: Product] = [:]

    func products(for ids: [String]) async throws -> [AIStoreProduct] {
        guard !ids.isEmpty else { return [] }
        let products = try await Product.products(for: ids)
        for product in products {
            loadedProducts[product.id] = product
        }
        return products.map(Self.storeProduct)
    }

    func purchase(productID: String, appAccountToken: UUID?, winBackOfferID: String?) async throws -> AIStoreKitPurchaseOutcome {
        guard let product = loadedProducts[productID] else {
            throw AIStoreKitError.productUnavailable
        }
        var options: Set<Product.PurchaseOption> = appAccountToken.map { [.appAccountToken($0)] } ?? []
        if let winBackOfferID {
            // 按钮上写的是优惠价，找不到优惠就不买，免得按原价扣款
            guard let offer = product.subscription?.winBackOffers.first(where: { $0.id == winBackOfferID }) else {
                throw AIStoreKitError.productUnavailable
            }
            options.insert(.winBackOffer(offer))
        }
        return try await purchase(product, options: options)
    }

    func purchase(
        productID: String,
        appAccountToken: UUID?,
        promotionalOfferID: String,
        signature: AIRetentionOfferSignature
    ) async throws -> AIStoreKitPurchaseOutcome {
        // 界面上写的是优惠价，商品上没有这个优惠就不买，免得按原价续费
        guard let product = loadedProducts[productID],
              product.subscription?.promotionalOffers.contains(where: { $0.id == promotionalOfferID }) == true else {
            throw AIStoreKitError.productUnavailable
        }
        // 签名里签进去的 token 和这里带的必须一致：签的是空串（游客）时不带
        var options: Set<Product.PurchaseOption> = appAccountToken.map { [.appAccountToken($0)] } ?? []
        // 服务端给的是经典签名（不是 JWS），用经典的写法；它从 iOS 26 起标了过时，以后服务端改签 JWS 时换成 promotionalOffer(_:compactJWS:)
        options.insert(
            .promotionalOffer(
                offerID: promotionalOfferID,
                keyID: signature.keyID,
                nonce: signature.nonce,
                signature: signature.signature,
                timestamp: signature.timestamp
            )
        )
        return try await purchase(product, options: options)
    }

    /// 带着选项向 StoreKit 发起购买，把结果转成购买结果。
    ///
    /// - Parameters:
    ///   - product: 已查到的 StoreKit 商品。
    ///   - options: 购买选项（appAccountToken、优惠）。
    /// - Returns: 购买结果。
    /// - Throws: 交易没通过本机校验时为 `AIStoreKitError.unverified`，或 StoreKit 的错误。
    private func purchase(_ product: Product, options: Set<Product.PurchaseOption>) async throws -> AIStoreKitPurchaseOutcome {
        let result = try await product.purchase(options: options)
        switch result {
        case let .success(verification):
            guard let transaction = Self.storeTransaction(from: verification) else {
                throw AIStoreKitError.unverified
            }
            return .success(transaction)
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .cancelled
        }
    }

    func unfinishedTransactions() async -> [AIStoreTransaction] {
        var transactions: [AIStoreTransaction] = []
        for await verification in Transaction.unfinished {
            if let transaction = Self.storeTransaction(from: verification) {
                transactions.append(transaction)
            }
        }
        return transactions
    }

    func observeTransactionUpdates(_ handler: @escaping @MainActor (AIStoreTransaction) async -> Void) -> Task<Void, Never> {
        Task {
            for await verification in Transaction.updates {
                if let transaction = Self.storeTransaction(from: verification) {
                    await handler(transaction)
                }
            }
        }
    }

    func storefrontCountryCode() async -> String? {
        await Storefront.current?.countryCode
    }

    func isEligibleForIntroOffer(productID: String) async -> Bool {
        guard let subscription = loadedProducts[productID]?.subscription else { return false }
        return await subscription.isEligibleForIntroOffer
    }

    func eligibleWinBackOfferIDs(productIDs: [String]) async -> [String] {
        let groupIDs = productIDs.compactMap { loadedProducts[$0]?.subscription?.subscriptionGroupID }
        var ids: [String] = []
        for groupID in Set(groupIDs) {
            guard let statuses = try? await Product.SubscriptionInfo.status(for: groupID) else { continue }
            for status in statuses {
                guard case let .verified(renewalInfo) = status.renewalInfo else { continue }
                for id in renewalInfo.eligibleWinBackOfferIDs where !ids.contains(id) {
                    ids.append(id)
                }
            }
        }
        return ids
    }

    func subscriptionEntitlements(productIDs: Set<String>) async -> [AIStoreSubscriptionEntitlement] {
        var entitlements: [AIStoreSubscriptionEntitlement] = []
        let now = Date()
        for await verification in Transaction.currentEntitlements {
            guard case let .verified(transaction) = verification,
                  transaction.productType == .autoRenewable,
                  productIDs.contains(transaction.productID),
                  AIStoreSubscriptionEntitlement.isActive(
                      revocationDate: transaction.revocationDate,
                      expirationDate: transaction.expirationDate,
                      now: now
                  ) else { continue }
            let renewal = await Self.renewal(of: transaction)
            entitlements.append(
                AIStoreSubscriptionEntitlement(
                    transactionID: transaction.id,
                    productID: transaction.productID,
                    signedTransaction: verification.jwsRepresentation,
                    appAccountToken: transaction.appAccountToken,
                    expiresAt: transaction.expirationDate,
                    willAutoRenew: renewal?.willAutoRenew,
                    autoRenewProductID: renewal?.autoRenewProductID,
                    renewalOfferID: renewal?.offerID,
                    firstPurchasedAt: transaction.originalPurchaseDate,
                    isFamilyShared: transaction.ownershipType == .familyShared,
                    isFree: transaction.price == 0
                )
            )
        }
        return entitlements
    }

    func syncPurchases() async throws {
        try await AppStore.sync()
    }

    /// 一个订阅下次怎么续费：续期信息里用得到的几项。
    private struct Renewal {
        /// 是否会自动续费。
        let willAutoRenew: Bool

        /// 下次续费要续的商品 ID；取不到时为 nil。
        let autoRenewProductID: String?

        /// 下次续费带的优惠 ID；没有时为 nil。
        let offerID: String?
    }

    /// 一个订阅下次怎么续费：从订阅群组的状态里找到同一个订阅的续期信息。
    ///
    /// - Parameter transaction: 有效的订阅交易。
    /// - Returns: 会不会自动续费、续哪个商品、带什么优惠；取不到时为 nil。
    private static func renewal(of transaction: Transaction) async -> Renewal? {
        guard let groupID = transaction.subscriptionGroupID,
              let statuses = try? await Product.SubscriptionInfo.status(for: groupID) else { return nil }
        for status in statuses {
            guard case let .verified(statusTransaction) = status.transaction,
                  statusTransaction.originalID == transaction.originalID,
                  case let .verified(renewalInfo) = status.renewalInfo else { continue }
            return Renewal(
                willAutoRenew: renewalInfo.willAutoRenew,
                autoRenewProductID: renewalInfo.autoRenewPreference,
                offerID: renewalInfo.offer?.id
            )
        }
        return nil
    }

    /// 把 StoreKit 的商品转成界面用的商品。
    ///
    /// - Parameter product: StoreKit 商品。
    /// - Returns: 界面用的商品。
    private static func storeProduct(_ product: Product) -> AIStoreProduct {
        let period = product.type == .autoRenewable ? product.subscription?.subscriptionPeriod : nil
        let intro = product.type == .autoRenewable ? product.subscription?.introductoryOffer : nil
        let winBacks = product.type == .autoRenewable ? product.subscription?.winBackOffers ?? [] : []
        let promotions = product.type == .autoRenewable ? product.subscription?.promotionalOffers ?? [] : []
        return AIStoreProduct(
            id: product.id,
            displayName: product.displayName,
            displayPrice: product.displayPrice,
            price: product.price,
            currencyCode: product.priceFormatStyle.currencyCode,
            priceLocale: product.priceFormatStyle.locale,
            subscriptionPeriod: period.map { (unit: periodUnit($0.unit), value: $0.value) },
            introOffer: intro.map { offer in
                AIStoreIntroOffer(
                    displayPrice: offer.displayPrice,
                    unit: periodUnit(offer.period.unit),
                    value: offer.period.value,
                    periodCount: offer.periodCount,
                    paymentMode: paymentMode(offer.paymentMode)
                )
            },
            winBackOffers: winBacks.compactMap { subscriptionOffer($0) },
            promotionalOffers: promotions.compactMap { subscriptionOffer($0) }
        )
    }

    /// 把 StoreKit 的回归优惠、促销优惠转成界面用的优惠。
    ///
    /// - Parameter offer: StoreKit 的优惠。
    /// - Returns: 界面用的优惠；没有 ID 时为 nil（这两种优惠一定有 App Store Connect 里填的 ID，没有的跳过）。
    private static func subscriptionOffer(_ offer: Product.SubscriptionOffer) -> AIStoreSubscriptionOffer? {
        offer.id.map { id in
            AIStoreSubscriptionOffer(
                id: id,
                displayPrice: offer.displayPrice,
                unit: periodUnit(offer.period.unit),
                value: offer.period.value,
                periodCount: offer.periodCount,
                paymentMode: paymentMode(offer.paymentMode)
            )
        }
    }

    /// 首期优惠付款方式的转换。
    ///
    /// - Parameter mode: StoreKit 的付款方式。
    /// - Returns: 界面用的付款方式；不认识的按先付处理。
    private static func paymentMode(_ mode: Product.SubscriptionOffer.PaymentMode) -> AIStoreIntroOffer.PaymentMode {
        switch mode {
        case .freeTrial: .freeTrial
        case .payAsYouGo: .payAsYouGo
        default: .payUpFront
        }
    }

    /// 订阅周期单位的转换。
    ///
    /// - Parameter unit: StoreKit 的周期单位。
    /// - Returns: 界面用的周期单位。
    private static func periodUnit(_ unit: Product.SubscriptionPeriod.Unit) -> AIStoreProduct.PeriodUnit {
        switch unit {
        case .day: .day
        case .week: .week
        case .month: .month
        case .year: .year
        @unknown default: .month
        }
    }

    /// 只交付通过 StoreKit 本机校验的交易；没通过的不上传，也不结束（服务端同样会拒绝它）。
    ///
    /// - Parameter verification: StoreKit 的校验结果。
    /// - Returns: 待入账的交易；没通过校验时为 nil。
    static func storeTransaction(from verification: VerificationResult<Transaction>) -> AIStoreTransaction? {
        guard case let .verified(transaction) = verification else { return nil }
        return AIStoreTransaction(
            id: transaction.id,
            productID: transaction.productID,
            signedTransaction: verification.jwsRepresentation,
            appAccountToken: transaction.appAccountToken,
            isOfferCode: transaction.offer?.type == .code,
            isFree: transaction.price == 0,
            finish: { await transaction.finish() }
        )
    }
}
