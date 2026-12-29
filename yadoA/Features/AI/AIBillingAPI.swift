import Foundation

/// 点数查询接口调用失败的原因，界面据此给出提示。
enum AIBillingAPIError: Error, Equatable {
    /// 当前未登录。
    case notSignedIn

    /// 登录已失效，本地凭证已清除，需要重新登录。
    case sessionExpired

    /// AI 服务拒绝了身份凭证。
    case unauthorized

    /// 点数服务暂时不可用。
    case serviceUnavailable

    /// 请求超时。
    case timeout

    /// 网络不可用。
    case network

    /// 请求或响应不符合契约，属于程序错误。
    case invalidContract

    /// App 版本低于服务端要求，需要升级后才能查询点数。
    case upgradeRequired

    /// 要用补签卡签到，但服务端说此刻用不了（409，例如另一台设备刚改了状态或已跨过零点），这次没有签到。
    case checkInProtectionUnavailable
}

/// 查询点数余额、流水与模型档位的能力；测试注入假实现。
protocol AIBillingFetching {
    /// 查询当前账号的余额；本产品首次查询时服务端发放本产品的新用户赠送。
    ///
    /// - Returns: 余额。
    /// - Throws: `AIBillingAPIError`。
    func fetchWallet() async throws -> AIWallet

    /// 按时间倒序查询一页流水。
    ///
    /// - Parameter cursor: 上一页返回的游标；为 nil 时从最新一条开始。
    /// - Returns: 一页流水和下一页游标。
    /// - Throws: `AIBillingAPIError`。
    func fetchEntries(cursor: String?) async throws -> AICreditEntryPage

    /// 查询模型档位列表，用于让用户选档位并展示每句扣的点数。
    ///
    /// - Returns: 档位列表。
    /// - Throws: `AIBillingAPIError`。
    func fetchModelTiers() async throws -> AIModelTierList

    /// 查询签到状态。
    ///
    /// - Returns: 今天是否已签到、签到记录、当前连签天数、还没开完的礼包与各档礼包的规则。
    /// - Throws: `AIBillingAPIError`。
    func fetchCheckInStatus() async throws -> AICheckInStatus

    /// 每日签到：服务端随机发放点数，连签天数到了时同时发礼包；今天已签过时不重复入账，返回当天那次的结果。
    ///
    /// - Parameter useCard: 是否用补签卡保住昨天，由用户在签到时选择；今天已签过时服务端忽略。
    /// - Returns: 签到结果。
    /// - Throws: `AIBillingAPIError`；要用卡但用不了（409）时为 `.checkInProtectionUnavailable`，这次没有签到。
    func checkIn(useCard: Bool) async throws -> AICheckInResult

    /// 查询某个月的签到日历。
    ///
    /// - Parameter month: 月份，`YYYY-MM`。
    /// - Returns: 这个月签过的日子，以及今天和第一次签到的日期。
    /// - Throws: `AIBillingAPIError`。
    func fetchCheckInHistory(month: String) async throws -> AICheckInMonth

    /// 打开一次签到礼包。
    ///
    /// - Parameters:
    ///   - id: 礼包 id。
    ///   - seq: 要开第几次，应为已开次数 + 1；网络重发同一个 seq 时服务端返回那一次的结果，不重复入账。
    /// - Returns: 打开结果。
    /// - Throws: `AIBillingAPIError`；礼包不存在（404）或状态已变（409）时为 `.invalidContract`。
    func openCheckInGift(id: String, seq: Int) async throws -> AICheckInGiftOpenResult

    /// 查询哪几个月的记账礼包还没领过、现在可以开。
    ///
    /// - Returns: 记账礼包的状态。
    /// - Throws: `AIBillingAPIError`。
    func fetchLedgerGiftStatus() async throws -> AILedgerGiftStatus

    /// 打开某个月的记账礼包；每个账号每月一个，网络重发时服务端返回当时的结果，不重复入账。
    ///
    /// - Parameter month: 哪个月的礼包，`YYYY-MM`。
    /// - Returns: 打开结果。
    /// - Throws: `AIBillingAPIError`；这个月的现在开不了（409）时为 `.invalidContract`。
    func openLedgerGift(month: String) async throws -> AILedgerGiftOpenResult

    /// 查询「帮忙改进 AI」的赠点领过没有。
    ///
    /// - Returns: 领过没有，和没领过时能送几点。
    /// - Throws: `AIBillingAPIError`。
    func fetchImproveGiftStatus() async throws -> AIImproveGiftStatus

    /// 领「帮忙改进 AI」的赠点；每个账号只送一次，网络重发时服务端返回当时的结果，不重复入账。
    ///
    /// - Returns: 领取结果。
    /// - Throws: `AIBillingAPIError`。
    func claimImproveGift() async throws -> AIOneTimeGiftResult

    /// 查询某个活动月份的封罐赠点：送几点、领过没有、现在能不能领。
    ///
    /// - Parameter month: 哪个活动月份，`YYYY-MM`。
    /// - Returns: 赠点状态。
    /// - Throws: `AIBillingAPIError`；这个月没有赠点（404，旧服务端也是）时为 `.invalidContract`。
    func fetchJarGiftStatus(month: String) async throws -> AIJarGiftStatus

    /// 领封罐赠点；每个账号每个活动只送一次，网络重发时服务端返回当时的结果，不重复入账。
    ///
    /// - Parameter month: 哪个活动月份，`YYYY-MM`。
    /// - Returns: 领取结果。
    /// - Throws: `AIBillingAPIError`；不在能领的时间里（409）时为 `.invalidContract`。
    func claimJarGift(month: String) async throws -> AIOneTimeGiftResult

    /// 开发测试用：清空当前账号的签到、礼包和打开记录，再补出截至昨天的连签，已入账的点数保留。
    ///
    /// 只有 dev 环境的服务端开放这个接口，线上没有（返回 404），App 里只有 dev 包的「开发」页调用。
    ///
    /// - Parameter options: 补几天连签、昨天是否漏签、本月的补签卡是否已用。
    /// - Returns: 重置后的签到状态。
    /// - Throws: `AIBillingAPIError`；服务端没开放、或本月补出的签到里留不下补签卡的空档时为 `.invalidContract`。
    func resetCheckInForTesting(_ options: AICheckInResetOptions) async throws -> AICheckInStatus
}

/// 开发测试用的重置签到选项，对应 `POST /v1/billing/check-in/dev-reset` 的请求体。
nonisolated struct AICheckInResetOptions: Equatable, Sendable {
    /// 补出的连签天数：0 为清空、像从没签过；N 为今天签到就是第 N+1 天。
    var streak: Int

    /// 为 true 时补出的连签只到前天、昨天空着，今天签到时可以用补签卡。
    var missedYesterday = false

    /// 为 true 时把本月的补签卡标记成已用，用来测卡用完时照常断签。
    var cardUsed = false
}

/// 调用 yado_ai 点数与模型档位查询接口的网络客户端：查询、签到与打开签到礼包，不调用模型、不扣点。
final class AIBillingAPI: AIBillingFetching {
    /// 客户端用到的接口。
    enum Route: Equatable {
        /// `GET /v1/billing/wallet`：余额与各批点数的过期时刻。
        case wallet

        /// `GET /v1/billing/entries`：流水分页。
        case entries(cursor: String?, limit: Int)

        /// `GET /v1/models`：模型档位与每轮点数。
        case models

        /// `GET /v1/billing/check-in`：今天的签到状态。
        case checkInStatus

        /// `POST /v1/billing/check-in`：签到；`useCard` 为用户是否选择用补签卡。
        case checkIn(useCard: Bool)

        /// `GET /v1/billing/check-in/history`：某个月的签到日历。
        case checkInHistory(month: String)

        /// `POST /v1/billing/check-in/gifts/{id}/open`：打开一次签到礼包。
        case openCheckInGift(id: String, seq: Int)

        /// `GET /v1/billing/ledger-gift`：哪几个月的记账礼包可以开。
        case ledgerGiftStatus

        /// `POST /v1/billing/ledger-gift/open`：打开某个月的记账礼包。
        case openLedgerGift(month: String)

        /// `GET /v1/billing/ai-improve-gift`：「帮忙改进 AI」的赠点领过没有。
        case improveGiftStatus

        /// `POST /v1/billing/ai-improve-gift`：领「帮忙改进 AI」的赠点。
        case claimImproveGift

        /// `GET /v1/billing/jar-gift`：某个活动月份的封罐赠点。
        case jarGiftStatus(month: String)

        /// `POST /v1/billing/jar-gift`：领封罐赠点。
        case claimJarGift(month: String)

        /// `POST /v1/billing/check-in/dev-reset`：开发测试用的重置签到，只有 dev 环境开放。
        case devResetCheckIn(AICheckInResetOptions)

        /// `GET /v1/store/catalog`：在售商品和本账号的 appAccountToken；`storefront` 为 StoreKit 当前 Storefront 的国家代码，服务端据此给对应地区的限时活动，取不到时为 nil。
        case storeCatalog(storefront: String?)

        /// `POST /v1/store/purchases`：上传 Apple 签名的交易入账。
        case submitPurchase(signedTransaction: String)

        /// 会员页：档位、appAccountToken 和当前账号的会员状态（查询时服务端顺便补发当月会员点数）。
        case membership

        /// `POST /v1/store/membership/offer-signature`：给会员页 `retentionOffers` 里的一个「商品 + 优惠」要促销优惠签名；登录与否都能要。
        case retentionOfferSignature(productID: String, offerID: String)

        /// 上传交易的请求体。
        private nonisolated struct PurchaseBody: Encodable, Sendable {
            /// 本产品代号。
            let product: String
            /// StoreKit 2 交易的 jwsRepresentation。
            let signedTransaction: String
        }

        /// 要挽留优惠签名的请求体。
        private nonisolated struct RetentionOfferSignatureBody: Encodable, Sendable {
            /// 本产品代号。
            let product: String
            /// 要买的会员档位（完整商品 ID）。
            let productId: String
            /// 促销优惠 ID。
            let offerId: String
        }

        /// 签到的请求体。
        private nonisolated struct CheckInBody: Encodable, Sendable {
            /// 本产品代号。
            let product: String
            /// 是否用补签卡保住昨天；不支持补签卡的旧服务端会忽略这个字段。
            let useCard: Bool
        }

        /// 重置签到的请求体。
        private nonisolated struct DevResetCheckInBody: Encodable, Sendable {
            /// 本产品代号。
            let product: String
            /// 补出的连签天数。
            let streak: Int
            /// 昨天是否漏签。
            let missedYesterday: Bool
            /// 本月的补签卡是否已用。
            let cardUsed: Bool
        }

        /// 接口路径。
        var path: String {
            switch self {
            case .wallet: "v1/billing/wallet"
            case .entries: "v1/billing/entries"
            case .models: "v1/models"
            case .checkInStatus, .checkIn: "v1/billing/check-in"
            case .checkInHistory: "v1/billing/check-in/history"
            case let .openCheckInGift(id, _): "v1/billing/check-in/gifts/\(id)/open"
            case .ledgerGiftStatus: "v1/billing/ledger-gift"
            case .openLedgerGift: "v1/billing/ledger-gift/open"
            case .improveGiftStatus, .claimImproveGift: "v1/billing/ai-improve-gift"
            case .jarGiftStatus, .claimJarGift: "v1/billing/jar-gift"
            case .devResetCheckIn: "v1/billing/check-in/dev-reset"
            case .storeCatalog: "v1/store/catalog"
            case .submitPurchase: "v1/store/purchases"
            case .membership: "v1/store/membership"
            case .retentionOfferSignature: "v1/store/membership/offer-signature"
            }
        }

        /// 查询参数；余额和流水都要带本产品代号，服务端缺这个参数时返回 400；商品列表在拿得到商店地区时再带上 `storefront`。
        var queryItems: [URLQueryItem] {
            switch self {
            case .wallet, .checkInStatus, .ledgerGiftStatus, .improveGiftStatus, .membership:
                return [URLQueryItem(name: "product", value: AIBillingAPI.product)]
            case let .storeCatalog(storefront):
                var items = [URLQueryItem(name: "product", value: AIBillingAPI.product)]
                if let storefront, !storefront.isEmpty {
                    items.append(URLQueryItem(name: "storefront", value: storefront))
                }
                return items
            case let .checkInHistory(month), let .jarGiftStatus(month):
                return [
                    URLQueryItem(name: "product", value: AIBillingAPI.product),
                    URLQueryItem(name: "month", value: month)
                ]
            case let .entries(cursor, limit):
                var items = [
                    URLQueryItem(name: "product", value: AIBillingAPI.product),
                    URLQueryItem(name: "limit", value: String(limit))
                ]
                if let cursor {
                    items.append(URLQueryItem(name: "cursor", value: cursor))
                }
                return items
            case .models, .checkIn, .openCheckInGift, .openLedgerGift, .claimImproveGift, .claimJarGift, .devResetCheckIn, .submitPurchase,
                 .retentionOfferSignature:
                return []
            }
        }

        /// HTTP 方法；签到、打开礼包、重置签到、上传交易和要挽留优惠签名是 POST。
        var httpMethod: String {
            switch self {
            case .checkIn, .openCheckInGift, .openLedgerGift, .claimImproveGift, .claimJarGift, .devResetCheckIn, .submitPurchase,
                 .retentionOfferSignature: "POST"
            default: "GET"
            }
        }

        /// 请求体：签到带本产品代号和是否用补签卡，打开礼包带要开第几次，打开记账礼包带本产品代号和月份，重置签到带本产品代号和重置选项，上传交易带本产品代号和签名交易，
        /// 要挽留优惠签名带本产品代号、商品 ID 和优惠 ID；其余没有。
        var httpBody: Data? {
            switch self {
            case let .checkIn(useCard):
                try? JSONEncoder().encode(CheckInBody(product: AIBillingAPI.product, useCard: useCard))
            case let .openCheckInGift(_, seq): try? JSONEncoder().encode(["seq": seq])
            case let .openLedgerGift(month), let .claimJarGift(month): try? JSONEncoder().encode(["product": AIBillingAPI.product, "month": month])
            case .claimImproveGift: try? JSONEncoder().encode(["product": AIBillingAPI.product])
            case let .devResetCheckIn(options):
                try? JSONEncoder().encode(
                    DevResetCheckInBody(
                        product: AIBillingAPI.product,
                        streak: options.streak,
                        missedYesterday: options.missedYesterday,
                        cardUsed: options.cardUsed
                    )
                )
            case let .submitPurchase(signedTransaction):
                try? JSONEncoder().encode(PurchaseBody(product: AIBillingAPI.product, signedTransaction: signedTransaction))
            case let .retentionOfferSignature(productID, offerID):
                try? JSONEncoder().encode(
                    RetentionOfferSignatureBody(product: AIBillingAPI.product, productId: productID, offerId: offerID)
                )
            default: nil
            }
        }
    }

    /// 本产品代号，与 yado_ai `config/billing.ts` 的 `PRODUCT_CODES` 一致；服务端按它发放本产品的新用户赠送。
    static let product = "yadoa"

    /// 单次请求的超时时长；查询接口只访问数据库，不调用模型。
    static let requestTimeout: TimeInterval = 15

    /// 每页流水条数；服务端上限 50。
    static let pageSize = 20

    /// 指定的 AI 服务地址（不含路径）；为空时用当前环境的 `AuthConfig.aiServiceURL`。
    private let endpointOverride: URL?

    /// 网络会话；测试可注入。
    private let session: URLSession

    /// 获取 AI 服务 access token 的动作。
    private let accessToken: () async throws -> String

    /// 创建客户端。
    ///
    /// - Parameters:
    ///   - endpoint: AI 服务地址；为空时用当前环境的 `AuthConfig.aiServiceURL`。
    ///   - session: 网络会话。
    ///   - accessToken: 获取 access token 的动作，抛出 `ServiceAuthError`。
    init(
        endpoint: URL? = nil,
        session: URLSession = .shared,
        accessToken: @escaping () async throws -> String
    ) {
        self.endpointOverride = endpoint
        self.session = session
        self.accessToken = accessToken
    }

    /// 本次请求要连的地址。
    private var endpoint: URL {
        endpointOverride ?? AuthConfig.aiServiceURL
    }

    func fetchWallet() async throws -> AIWallet {
        try await send(.wallet)
    }

    func fetchEntries(cursor: String?) async throws -> AICreditEntryPage {
        try await send(.entries(cursor: cursor, limit: Self.pageSize))
    }

    func fetchModelTiers() async throws -> AIModelTierList {
        try await send(.models)
    }

    func fetchCheckInStatus() async throws -> AICheckInStatus {
        try await send(.checkInStatus)
    }

    func checkIn(useCard: Bool) async throws -> AICheckInResult {
        try await send(.checkIn(useCard: useCard))
    }

    func fetchCheckInHistory(month: String) async throws -> AICheckInMonth {
        try await send(.checkInHistory(month: month))
    }

    func openCheckInGift(id: String, seq: Int) async throws -> AICheckInGiftOpenResult {
        try await send(.openCheckInGift(id: id, seq: seq))
    }

    func fetchLedgerGiftStatus() async throws -> AILedgerGiftStatus {
        try await send(.ledgerGiftStatus)
    }

    func openLedgerGift(month: String) async throws -> AILedgerGiftOpenResult {
        try await send(.openLedgerGift(month: month))
    }

    func fetchImproveGiftStatus() async throws -> AIImproveGiftStatus {
        try await send(.improveGiftStatus)
    }

    func claimImproveGift() async throws -> AIOneTimeGiftResult {
        try await send(.claimImproveGift)
    }

    func fetchJarGiftStatus(month: String) async throws -> AIJarGiftStatus {
        try await send(.jarGiftStatus(month: month))
    }

    func claimJarGift(month: String) async throws -> AIOneTimeGiftResult {
        try await send(.claimJarGift(month: month))
    }

    func resetCheckInForTesting(_ options: AICheckInResetOptions) async throws -> AICheckInStatus {
        try await send(.devResetCheckIn(options))
    }

    /// 构造接口请求。
    ///
    /// - Parameters:
    ///   - route: 接口。
    ///   - token: access token；为 nil 时不带鉴权头（只有允许匿名访问的接口这样发，例如未登录时的会员页）。
    ///   - endpoint: 要连的 AI 服务地址；为 nil 时用本客户端的地址（当前服务器地区）。
    /// - Returns: 按接口方法构造、带鉴权头和超时设置的请求；有请求体时带 JSON 内容类型。
    func makeURLRequest(_ route: Route, token: String?, endpoint: URL? = nil) -> URLRequest {
        var url = (endpoint ?? self.endpoint).appending(path: route.path)
        let queryItems = route.queryItems
        if !queryItems.isEmpty {
            url.append(queryItems: queryItems)
        }
        var request = URLRequest(url: url)
        request.httpMethod = route.httpMethod
        request.timeoutInterval = Self.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        AppVersion.apply(to: &request)
        if let body = route.httpBody {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// 把非 200 响应映射为界面可处理的错误。
    ///
    /// - Parameter statusCode: HTTP 状态码。
    /// - Returns: 对应的错误。
    static func error(statusCode: Int) -> AIBillingAPIError {
        switch statusCode {
        case 401:
            .unauthorized
        case 426:
            .upgradeRequired
        case 429, 500...599:
            .serviceUnavailable
        default:
            .invalidContract
        }
    }

    /// 按接口把非 200 响应映射为错误：签到的 409 只会是补签卡用不了，单独区分出来；其余同 `error(statusCode:)`。
    ///
    /// - Parameters:
    ///   - statusCode: HTTP 状态码。
    ///   - route: 发出请求的接口。
    /// - Returns: 对应的错误。
    static func error(statusCode: Int, route: Route) -> AIBillingAPIError {
        if statusCode == 409, case .checkIn = route {
            return .checkInProtectionUnavailable
        }
        return error(statusCode: statusCode)
    }

    /// 获取凭证、发出请求并解码 200 响应。
    ///
    /// - Parameter route: 接口。
    /// - Returns: 解码后的响应。
    /// - Throws: `AIBillingAPIError`。
    private func send<Response: Decodable>(_ route: Route) async throws -> Response {
        let (data, httpResponse) = try await perform(route)
        guard httpResponse.statusCode == 200 else {
            throw Self.error(statusCode: httpResponse.statusCode, route: route)
        }
        return try Self.decode(data)
    }

    /// 解码 200 响应体。
    ///
    /// - Parameter data: 响应体。
    /// - Returns: 解码后的响应。
    /// - Throws: 不符合契约时为 `AIBillingAPIError.invalidContract`。
    private static func decode<Response: Decodable>(_ data: Data) throws -> Response {
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw AIBillingAPIError.invalidContract
        }
    }

    /// 获取凭证并发出请求，返回响应体和 HTTP 响应，不判断状态码；需要升级时直接抛出。
    ///
    /// - Parameter route: 接口。
    /// - Returns: 响应体和 HTTP 响应。
    /// - Throws: `AIBillingAPIError`。
    private func perform(_ route: Route) async throws -> (Data, HTTPURLResponse) {
        let token: String
        do {
            token = try await accessToken()
        } catch ServiceAuthError.notSignedIn {
            throw AIBillingAPIError.notSignedIn
        } catch ServiceAuthError.sessionExpired {
            throw AIBillingAPIError.sessionExpired
        } catch {
            throw AIBillingAPIError.network
        }
        return try await perform(makeURLRequest(route, token: token))
    }

    /// 发出一个已经构造好的请求，返回响应体和 HTTP 响应，不判断状态码；需要升级时直接抛出。
    ///
    /// - Parameter request: 请求。
    /// - Returns: 响应体和 HTTP 响应。
    /// - Throws: `AIBillingAPIError`。
    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw AIBillingAPIError.timeout
        } catch {
            throw AIBillingAPIError.network
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIBillingAPIError.invalidContract
        }
        if AppUpdatePrompt.checkUpgradeRequired(httpResponse) {
            throw AIBillingAPIError.upgradeRequired
        }
        return (data, httpResponse)
    }
}

// MARK: - App 内购买

/// 查询在售商品、上传交易入账的能力；测试注入假实现。
protocol AIStorePurchasing {
    /// 查询在售商品和本账号购买时要用的 appAccountToken。
    ///
    /// - Parameter storefront: StoreKit 当前 Storefront 的国家代码（ISO 3166-1 三位字母码）；服务端据此给对应地区的限时活动，取不到时为 nil，视为不限地区。
    /// - Returns: 商品列表；本产品没开放购买时 `isEnabled` 为 false。
    /// - Throws: `AIBillingAPIError`。
    func fetchStoreCatalog(storefront: String?) async throws -> AIStoreCatalog

    /// 上传一笔 Apple 签名的交易，服务端校验后入账；同一笔交易重传不会重复入账。
    ///
    /// - Parameter signedTransaction: StoreKit 2 交易的 `jwsRepresentation`。
    /// - Returns: 入账结果；返回即表示可以结束这笔交易。
    /// - Throws: `AIStoreUploadError`，据 `shouldFinishTransaction` 决定交易要不要结束。
    func submitPurchase(signedTransaction: String) async throws -> AIStorePurchaseResult
}

extension AIBillingAPI: AIStorePurchasing {
    /// 服务端错误响应里客户端用得到的部分：错误码和 `details.reason`。
    private nonisolated struct ErrorBody: Decodable, Sendable {
        /// 错误详情。
        nonisolated struct Details: Decodable, Sendable {
            /// 错误原因，例如 `other_account`。
            let reason: String?
        }

        /// 错误码，例如 `PURCHASE_ACCOUNT_MISMATCH`。
        let code: String?

        /// 错误详情。
        let details: Details?
    }

    func fetchStoreCatalog(storefront: String?) async throws -> AIStoreCatalog {
        try await send(.storeCatalog(storefront: storefront))
    }

    func submitPurchase(signedTransaction: String) async throws -> AIStorePurchaseResult {
        let data: Data
        let httpResponse: HTTPURLResponse
        do {
            (data, httpResponse) = try await perform(.submitPurchase(signedTransaction: signedTransaction))
        } catch let error as AIBillingAPIError {
            throw AIStoreUploadError.billing(error)
        }
        do {
            return try Self.purchaseResult(statusCode: httpResponse.statusCode, data: data)
        } catch let error as AIBillingAPIError {
            throw AIStoreUploadError.billing(error)
        }
    }

    /// 把上传交易的响应映射成入账结果或错误：200 解码结果；409 按 `details.reason` 区分是另一个账号还是已不存在的账号；
    /// 400 的 `PURCHASE_INVALID` 是服务端拒绝入账；其余同 `error(statusCode:)`。
    ///
    /// - Parameters:
    ///   - statusCode: HTTP 状态码。
    ///   - data: 响应体。
    /// - Returns: 入账结果。
    /// - Throws: `AIStoreUploadError`；通用错误为 `AIBillingAPIError`，由调用方包装。
    static func purchaseResult(statusCode: Int, data: Data) throws -> AIStorePurchaseResult {
        if statusCode == 200 {
            return try decode(data)
        }
        let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
        switch (statusCode, body?.code) {
        case (409, "PURCHASE_ACCOUNT_MISMATCH"):
            throw body?.details?.reason == "unknown_account" ? AIStoreUploadError.unknownAccount : .otherAccount
        case (400, "PURCHASE_INVALID"):
            throw AIStoreUploadError.rejected(reason: body?.details?.reason)
        default:
            throw error(statusCode: statusCode)
        }
    }
}

// MARK: - 会员

/// 查询会员页（档位、购买用的 appAccountToken、当前账号的会员状态）的能力；测试注入假实现。
protocol AIMembershipFetching {
    /// 查询会员页；服务端会顺便补发当月的会员点数。
    ///
    /// - Returns: 会员页；本产品没开放会员时 `isEnabled` 为 false。
    /// - Throws: `AIBillingAPIError`。
    func fetchMembershipPage() async throws -> AIMembershipPage

    /// 未登录时查询会员页：不带凭证，服务端只给档位、商品 ID 和每月点数，没有 appAccountToken 和会员状态。
    ///
    /// - Parameter region: 要连的服务器地区；未登录时本机没存地区，由调用方按 App Store 地区现算。
    /// - Returns: 会员页。
    /// - Throws: `AIBillingAPIError`。
    func fetchGuestMembershipPage(region: ServerRegion) async throws -> AIMembershipPage

    /// 给会员页 `retentionOffers` 里的一个「商品 + 优惠」要促销优惠签名，购买前现要一次（签名 24 小时内有效）。
    ///
    /// - Parameters:
    ///   - productID: 要买的会员档位（完整商品 ID）。
    ///   - offerID: 促销优惠 ID。
    ///   - guestRegion: 未登录时要连的服务器地区（不带凭证，签的是空的 appAccountToken）；登录时为 nil，带凭证连当前地区。
    /// - Returns: 签名。
    /// - Throws: `AIRetentionOfferSignatureError`。
    func fetchRetentionOfferSignature(productID: String, offerID: String, guestRegion: ServerRegion?) async throws -> AIRetentionOfferSignature
}

extension AIBillingAPI: AIMembershipFetching {
    func fetchMembershipPage() async throws -> AIMembershipPage {
        try await send(.membership)
    }

    func fetchGuestMembershipPage(region: ServerRegion) async throws -> AIMembershipPage {
        let endpoint = endpointOverride ?? AuthConfig.aiServiceURL(for: region)
        let (data, httpResponse) = try await perform(makeURLRequest(.membership, token: nil, endpoint: endpoint))
        guard httpResponse.statusCode == 200 else {
            throw Self.error(statusCode: httpResponse.statusCode, route: .membership)
        }
        return try Self.decode(data)
    }

    func fetchRetentionOfferSignature(productID: String, offerID: String, guestRegion: ServerRegion?) async throws -> AIRetentionOfferSignature {
        let route = Route.retentionOfferSignature(productID: productID, offerID: offerID)
        let data: Data
        let httpResponse: HTTPURLResponse
        do {
            if let guestRegion {
                let endpoint = endpointOverride ?? AuthConfig.aiServiceURL(for: guestRegion)
                (data, httpResponse) = try await perform(makeURLRequest(route, token: nil, endpoint: endpoint))
            } else {
                (data, httpResponse) = try await perform(route)
            }
        } catch let error as AIBillingAPIError {
            throw AIRetentionOfferSignatureError.billing(error)
        }
        return try Self.retentionOfferSignature(statusCode: httpResponse.statusCode, data: data)
    }

    /// 把要签名的响应映射成签名或错误：200 解码签名；服务端不再给这个优惠签名时（400 `PROMO_OFFER_NOT_ALLOWED`、
    /// 503 `PROMO_OFFER_NOT_CONFIGURED`）为 `.notOffered`；其余（含 429 次数太多）同 `error(statusCode:)`。
    ///
    /// - Parameters:
    ///   - statusCode: HTTP 状态码。
    ///   - data: 响应体。
    /// - Returns: 签名。
    /// - Throws: `AIRetentionOfferSignatureError`。
    static func retentionOfferSignature(statusCode: Int, data: Data) throws -> AIRetentionOfferSignature {
        if statusCode == 200 {
            do {
                return try decode(data)
            } catch let error as AIBillingAPIError {
                throw AIRetentionOfferSignatureError.billing(error)
            }
        }
        let body = try? JSONDecoder().decode(ErrorBody.self, from: data)
        switch (statusCode, body?.code) {
        case (400, "PROMO_OFFER_NOT_ALLOWED"), (503, "PROMO_OFFER_NOT_CONFIGURED"):
            throw AIRetentionOfferSignatureError.notOffered
        default:
            throw AIRetentionOfferSignatureError.billing(Self.error(statusCode: statusCode))
        }
    }
}
