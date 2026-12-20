import Foundation
import Observation

/// 一份汇率表：以某个币种为基准，每种币 1 基准币能换多少。来自 yado_hub 的 `GET /v1/exchange-rates/latest`。
///
/// 任意两种币之间的汇率经基准币换算，所以表里只要有这两种币就能算。
nonisolated struct ExchangeRateTable: Codable, Equatable, Sendable {
    /// 数据源给出这份汇率的日期，`YYYY-MM-DD`，只用来显示「汇率更新于」。
    let date: String

    /// 基准币种，目前是 `USD`。
    let base: String

    /// 币种代码到「1 基准币 = 多少该币」的汇率；都大于零。
    let rates: [String: Decimal]

    /// 本机取到这份表的时间，决定什么时候再取。
    let fetchedAt: Date

    /// 两种币之间的汇率：1 `from` 折合多少 `to`。
    ///
    /// - Parameters:
    ///   - from: 原币代码。
    ///   - to: 主货币代码。
    /// - Returns: 保留 `ForeignAmount.rateSignificantDigits` 位有效数字的汇率；同一种币时是 1，表里缺任一种币时为 `nil`。
    func rate(from: String, to: String) -> Decimal? {
        guard from != to else { return 1 }
        guard let fromRate = units(of: from), let toRate = units(of: to) else { return nil }
        return ForeignAmount.roundedRate(toRate / fromRate)
    }

    /// 1 基准币能换多少该币；基准币自己是 1。
    private func units(of code: String) -> Decimal? {
        if code == base { return 1 }
        guard let value = rates[code], value > 0 else { return nil }
        return value
    }

    /// 解析 hub 的响应：汇率按字符串传，避免浮点误差；不合法的币种和汇率直接跳过。
    ///
    /// - Parameters:
    ///   - data: 响应体。
    ///   - fetchedAt: 本机取到的时间。
    /// - Returns: 汇率表；格式不对或一种汇率都没有时为 `nil`。
    static func decodeResponse(_ data: Data, fetchedAt: Date) -> ExchangeRateTable? {
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              BookkeepingCurrency.isWellFormed(response.base)
        else { return nil }
        let posix = Locale(identifier: "en_US_POSIX")
        var rates: [String: Decimal] = [:]
        for (code, text) in response.rates where BookkeepingCurrency.isWellFormed(code) {
            if let value = Decimal(string: text, locale: posix), value > 0 {
                rates[code] = value
            }
        }
        guard !rates.isEmpty else { return nil }
        return ExchangeRateTable(date: response.date, base: response.base, rates: rates, fetchedAt: fetchedAt)
    }

    /// hub 响应体里用到的字段。
    private struct Response: Decodable {
        /// 汇率日期。
        let date: String
        /// 基准币种。
        let base: String
        /// 币种代码到汇率字符串。
        let rates: [String: String]
    }
}

/// 取最新汇率的网络接口，测试里可以换成假的。
protocol ExchangeRateFetching {
    /// 取 hub 的最新汇率响应体。
    func fetchLatest() async throws -> Data
}

/// 调 yado_hub 的 `GET /v1/exchange-rates/latest`；不用登录，地址跟着当前环境和地区走。
struct ExchangeRateAPI: ExchangeRateFetching {
    /// 请求用的会话。
    var session: URLSession = .shared

    func fetchLatest() async throws -> Data {
        var request = URLRequest(url: AuthConfig.hubServiceURL.appending(path: "v1/exchange-rates/latest"))
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}

/// 本机的汇率：存一份最新的汇率表，记账页、周期记账、订阅合计、语音记账都从这里取。
///
/// - 打开 App、回到前台、打开币种相关页面时调 `refreshIfStale()`，离上次取超过 12 小时才联网；
///   没同意隐私协议、离线模式时不联网。
/// - 没网或取失败时一直用上次存的；从来没取到过时 `rate(from:to:)` 返回 `nil`，记账页让用户自己填主货币金额。
/// - 也记着最近用过的外币，币种列表里排在前面。
@MainActor
@Observable
final class ExchangeRateStore {
    /// 全 App 共用的一份。没有放进环境，避免某个入口忘了注入时崩溃。
    static let shared = ExchangeRateStore()

    /// 汇率表在 `UserDefaults` 里的键。
    static let cacheStorageKey = "exchangeRates.latest"

    /// 最近用过的外币在 `UserDefaults` 里的键。
    static let recentStorageKey = "exchangeRates.recentForeignCodes"

    /// 离上次取超过这么久才再取。
    static let refreshInterval: TimeInterval = 12 * 60 * 60

    /// 最近用过的外币最多记几个。
    static let recentLimit = 5

    /// 本机存的最新汇率表；从来没取到过时为 `nil`。
    private(set) var table: ExchangeRateTable?

    /// 最近用过的外币，最近的在前。
    private(set) var recentForeignCodes: [String]

    /// 现在能不能联网；App 启动时换成隐私协议的判断，默认不联网（预览、测试）。
    @ObservationIgnored var isNetworkAllowed: () -> Bool = { false }

    /// 网络接口。
    @ObservationIgnored private let fetcher: ExchangeRateFetching

    /// 存汇率表和最近外币的地方。
    @ObservationIgnored private let defaults: UserDefaults

    /// 正在取，避免同时发好几个请求。
    @ObservationIgnored private var isRefreshing = false

    /// 读出本机存的汇率表和最近外币。
    ///
    /// - Parameters:
    ///   - fetcher: 网络接口；为空时用正式的 hub 接口。
    ///   - defaults: 存储位置。
    init(fetcher: ExchangeRateFetching? = nil, defaults: UserDefaults = .standard) {
        self.fetcher = fetcher ?? ExchangeRateAPI()
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.cacheStorageKey) {
            table = try? JSONDecoder().decode(ExchangeRateTable.self, from: data)
        } else {
            table = nil
        }
        recentForeignCodes = (defaults.stringArray(forKey: Self.recentStorageKey) ?? [])
            .filter(BookkeepingCurrency.isWellFormed)
    }

    /// 两种币之间的汇率：1 `from` 折合多少 `to`。
    ///
    /// - Parameters:
    ///   - from: 原币代码。
    ///   - to: 主货币代码。
    /// - Returns: 汇率；本机没有汇率表或表里缺这两种币时为 `nil`。
    func rate(from: String, to: String) -> Decimal? {
        table?.rate(from: from, to: to)
    }

    /// 离上次取超过 `refreshInterval`（或从来没取到过）时联网取一次；失败时不动本机存的。
    ///
    /// - Parameter now: 当前时间，测试可注入。
    func refreshIfStale(now: Date = .now) async {
        if let table, now.timeIntervalSince(table.fetchedAt) < Self.refreshInterval, table.fetchedAt <= now {
            return
        }
        await refresh(now: now)
    }

    /// 不管新旧都联网取一次；失败时不动本机存的。
    ///
    /// - Parameter now: 当前时间，测试可注入。
    func refresh(now: Date = .now) async {
        guard isNetworkAllowed(), !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        guard let data = try? await fetcher.fetchLatest(),
              let fetched = ExchangeRateTable.decodeResponse(data, fetchedAt: now)
        else { return }
        replaceTable(fetched)
    }

    /// 换成一份新的汇率表并存下来；`nil` 清掉本机存的。测试和截图夹具也用它。
    ///
    /// - Parameter newTable: 新的汇率表。
    func replaceTable(_ newTable: ExchangeRateTable?) {
        table = newTable
        if let newTable, let data = try? JSONEncoder().encode(newTable) {
            defaults.set(data, forKey: Self.cacheStorageKey)
        } else {
            defaults.removeObject(forKey: Self.cacheStorageKey)
        }
    }

    /// 记下用过一种外币，排到最前面。
    ///
    /// - Parameter code: 外币代码；格式不对时忽略。
    func noteUsed(_ code: String) {
        guard BookkeepingCurrency.isWellFormed(code) else { return }
        var codes = recentForeignCodes.filter { $0 != code }
        codes.insert(code, at: 0)
        recentForeignCodes = Array(codes.prefix(Self.recentLimit))
        defaults.set(recentForeignCodes, forKey: Self.recentStorageKey)
    }
}
