import Foundation

/// 本机的图标库名单：常见服务的正式名称、图标、分类和各种叫法，从 yado_ai 下载；从没下载过时用 App 自带的一份兜底。
///
/// - 添加、编辑订阅时边打字边在本机比对：名字下面给候选、认出来就换上图标并自动选分类、简称提示改成正式名称。
///   打字时不联网，不把用户打的字发出去。
/// - 名单 3 天问一次服务端，带上次的版本号，没变时服务端只回「没变」；不用登录、不带账号。离线模式下不问，手上有的照常用。
/// - 自带的一份是 `SubscriptionIconCatalogBuiltIn.json`，格式就是接口的响应：要更新时把线上 `GET /v1/yadoa/subscription-icons/catalog`
///   的响应存成这个文件。图标只记地址，图片照旧从 Apple 图片 CDN 下载，没网时显示分类图标。
/// - 存在 Caches 目录：被系统清掉了就先用自带的，再重新下载。名单是公开信息、不含用户数据，清除本地数据时不用删。
/// - 订阅列表的图标也先看这里：名单里有的名字不用再按名字去服务端查。
@Observable
final class SubscriptionIconCatalog {
    /// 名单里的一个服务。
    nonisolated struct Service: Equatable, Sendable {
        /// 正式名称，例如 ChatGPT、哔哩哔哩。
        let name: String

        /// 128px 图标地址（Apple 图片 CDN）。
        let iconURL: URL

        /// 分类；服务端不知道或是这一版不认识的分类时为 `nil`。
        let category: UserSubscriptionCategory?

        /// 归一化后的叫法，正式名称的在前，见 `SubscriptionNameMatching.aliasKey`。
        let keys: [String]
    }

    /// 打字时的一个候选，或「改成正式名称」的建议。
    nonisolated struct Suggestion: Equatable, Identifiable, Sendable {
        /// 候选的服务。
        let service: Service

        /// 换成的完整订阅名：正式名称接上用户写的套餐说法（「ChatGPT Plus」）。
        let name: String

        /// 用户写的是别名时对上的那个叫法（「网飞」），显示在候选右边；按正式名称对上的为 `nil`。
        let matchedAlias: String?

        var id: String { service.name }
    }

    /// 存在本机的名单。
    nonisolated struct Snapshot: Codable, Equatable, Sendable {
        /// 服务端给的版本号。
        let version: String

        /// 上次问服务端的时刻（名单没变也更新）。
        var checkedAt: Date

        /// 名单来自哪个服务端：换了服务器（地区）要重新下载。
        let source: String

        /// 服务，越常见的越靠前。
        let services: [SubscriptionIconAPI.CatalogService]
    }

    /// App 里共用的一份。跑测试和 UI 自动化时不用自带的、也不去下载，画面和断言不受名单内容影响。
    static let shared = SubscriptionIconCatalog(builtIn: isDisabled ? [] : loadBuiltIn())

    /// 是否不用自带的、不去下载。
    private static var isDisabled: Bool {
        #if DEBUG
        AppRegion.isRunningTests
        #else
        false
        #endif
    }

    /// 多久问一次服务端。
    nonisolated static let refreshInterval: TimeInterval = 3 * 24 * 60 * 60

    /// 打字时最多给几个候选。
    nonisolated static let maxSuggestions = 3

    /// 用户点过「×」不想改成正式名称的叫法，存在 `UserDefaults` 的键。
    nonisolated static let dismissedRenamesKey = "subscription.nameSuggestion.dismissed.v1"

    /// 最多记多少个不想改的叫法。
    nonisolated static let maxDismissedRenames = 200

    /// 名单里的服务。
    private(set) var services: [Service] = []

    /// 用户点过「×」的叫法。
    private(set) var dismissedRenameKeys: Set<String>

    /// 叫法 → 服务在 `services` 里的位置。
    @ObservationIgnored private var serviceIndexByKey: [String: Int] = [:]

    /// 下载过的名单（含版本号、上次问的时刻）；用的是自带的时为 `nil`。
    @ObservationIgnored private var snapshot: Snapshot?

    /// 是否正在问服务端。
    @ObservationIgnored private var isRefreshing = false

    /// 名单文件。
    @ObservationIgnored private let fileURL: URL

    /// 存「不想改」的 `UserDefaults`。
    @ObservationIgnored private let defaults: UserDefaults

    /// 创建名单并读出本机存的那份；没存过或读不出来时用自带的。
    ///
    /// - Parameters:
    ///   - fileURL: 名单文件；默认放在 Caches 目录，测试可注入临时文件。
    ///   - defaults: 存「不想改」的 `UserDefaults`。
    ///   - builtIn: 自带的服务，只在需要兜底时才读。
    init(
        fileURL: URL = SubscriptionIconCatalog.defaultFileURL,
        defaults: UserDefaults = .standard,
        builtIn: @autoclosure () -> [SubscriptionIconAPI.CatalogService] = []
    ) {
        self.fileURL = fileURL
        self.defaults = defaults
        dismissedRenameKeys = Set(defaults.stringArray(forKey: Self.dismissedRenamesKey) ?? [])
        if let data = try? Data(contentsOf: fileURL),
           let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data), !snapshot.services.isEmpty {
            apply(snapshot)
        } else {
            use(builtIn())
        }
    }

    // MARK: - 比对

    /// 名字按叫法完全对上的服务（「B站大会员」对上哔哩哔哩）。
    ///
    /// - Parameter name: 订阅名。
    /// - Returns: 对上的服务；没有时为 `nil`。
    func service(forName name: String) -> Service? {
        let key = SubscriptionNameMatching.aliasKey(name)
        guard key.count >= SubscriptionNameMatching.minKeyLength, let index = serviceIndexByKey[key] else { return nil }
        return services[index]
    }

    /// 打字时的候选：叫法以打的字开头的服务，完全对上的在前，其余按名单顺序，最多 `maxSuggestions` 个。
    ///
    /// 已经是正式名称的不给（打完「Netflix」不再提示 Netflix）；只打了一个英文字母时不给，免得一下出一堆。
    ///
    /// - Parameter text: 名称框里的文字。
    /// - Returns: 候选。
    func suggestions(for text: String) -> [Suggestion] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = SubscriptionNameMatching.aliasKey(trimmed)
        guard !key.isEmpty, !(key.allSatisfy(\.isASCII) && key.count < SubscriptionNameMatching.minKeyLength) else {
            return []
        }
        let tail = SubscriptionNameMatching.splitPlan(trimmed).tail
        var exact: [Suggestion] = []
        var prefixed: [Suggestion] = []
        for service in services {
            let matched = service.keys.contains(key) ? key : service.keys.first { $0.hasPrefix(key) }
            guard let matched else { continue }
            let name = SubscriptionNameMatching.renamed(officialName: service.name, tail: tail)
            guard name != trimmed else { continue }
            let suggestion = Suggestion(
                service: service,
                name: name,
                matchedAlias: matched == service.keys.first ? nil : matched
            )
            if matched == key {
                exact.append(suggestion)
            } else {
                prefixed.append(suggestion)
            }
            if exact.count >= Self.maxSuggestions { break }
        }
        return Array((exact + prefixed).prefix(Self.maxSuggestions))
    }

    /// 名字是简称、别名时建议改成正式名称（「GPT」→「ChatGPT」、「B站大会员」→「哔哩哔哩大会员」）。
    ///
    /// 只在叫法完全对上、和正式名称不是同一个键时建议；只差大小写、空格的（「chatgpt plus」）不提，
    /// 用户点过「×」的叫法也不再提。
    ///
    /// - Parameter name: 订阅名。
    /// - Returns: 建议；不用改时为 `nil`。
    func renameSuggestion(for name: String) -> Suggestion? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = SubscriptionNameMatching.aliasKey(trimmed)
        guard !dismissedRenameKeys.contains(key), let service = service(forName: trimmed),
              key != SubscriptionNameMatching.aliasKey(service.name) else { return nil }
        let renamed = SubscriptionNameMatching.renamed(
            officialName: service.name,
            tail: SubscriptionNameMatching.splitPlan(trimmed).tail
        )
        guard renamed != trimmed else { return nil }
        return Suggestion(service: service, name: renamed, matchedAlias: key)
    }

    /// 用户点了「×」：这个叫法以后不再建议改名。
    ///
    /// - Parameter name: 订阅名。
    func dismissRename(for name: String) {
        let key = SubscriptionNameMatching.aliasKey(name)
        guard !key.isEmpty, dismissedRenameKeys.insert(key).inserted else { return }
        let kept = Array(dismissedRenameKeys.sorted().suffix(Self.maxDismissedRenames))
        dismissedRenameKeys = Set(kept)
        defaults.set(kept, forKey: Self.dismissedRenamesKey)
    }

    /// 清掉「不想改」的记录：清除本地数据时调用，里面是用户写过的订阅名。
    ///
    /// - Parameter defaults: 存记录的 `UserDefaults`。
    static func clearDismissedRenames(in defaults: UserDefaults) {
        defaults.removeObject(forKey: dismissedRenamesKey)
        if defaults === UserDefaults.standard {
            shared.dismissedRenameKeys = []
        }
    }

    // MARK: - 下载

    /// 打开订阅页、详情页、编辑页时调用：到时间了就更新名单，没登录也更新。
    ///
    /// 调用前要先确认允许联网。
    ///
    /// - Parameter isSignedIn: 是否已登录；没登录时本机没存地区，按 App Store 地区现算该连哪套服务器。
    func refreshIfNeeded(isSignedIn: Bool) async {
        guard !Self.isDisabled else { return }
        let endpoint = isSignedIn
            ? AuthConfig.aiServiceURL
            : AuthConfig.aiServiceURL(for: await GuestAITrial.resolveRegion())
        await refreshIfNeeded(api: SubscriptionIconAPI(endpoint: endpoint))
    }

    /// 到时间了就问服务端要新名单；没变时只记下问过。失败时什么都不改、不提示，下次再问。
    ///
    /// - Parameters:
    ///   - api: 下载接口。
    ///   - now: 当前时刻，测试可注入。
    func refreshIfNeeded(api: SubscriptionIconAPI, now: Date = .now) async {
        let source = api.endpoint.absoluteString
        guard !isRefreshing, Self.needsRefresh(snapshot, source: source, now: now) else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let knownVersion = snapshot?.source == source ? snapshot?.version : nil
        guard let response = try? await api.catalog(version: knownVersion) else { return }
        let updated: Snapshot
        if response.isUnchanged, var current = snapshot, current.version == response.version {
            current.checkedAt = now
            updated = current
        } else if !response.isUnchanged, !response.services.isEmpty {
            // 服务端刚启动、名单还没写完时可能给一份空的，不拿它换掉手上的
            updated = Snapshot(version: response.version, checkedAt: now, source: source, services: response.services)
        } else {
            return
        }
        apply(updated)
        save(updated)
    }

    /// 该不该问服务端：没有名单、换了服务端、上次问过了 `refreshInterval`。
    ///
    /// - Parameters:
    ///   - snapshot: 本机存的名单。
    ///   - source: 当前服务端地址。
    ///   - now: 当前时刻。
    /// - Returns: 该问时为 `true`。
    nonisolated static func needsRefresh(_ snapshot: Snapshot?, source: String, now: Date) -> Bool {
        guard let snapshot, snapshot.source == source else { return true }
        return now.timeIntervalSince(snapshot.checkedAt) >= refreshInterval
    }

    // MARK: - 存取

    /// 默认的名单文件：Caches 目录下。
    nonisolated static var defaultFileURL: URL {
        URL.cachesDirectory.appending(path: "subscription-icon-catalog.json")
    }

    /// App 自带的一份；读不出来时为空，等下载。
    nonisolated static func loadBuiltIn() -> [SubscriptionIconAPI.CatalogService] {
        guard let url = Bundle.main.url(forResource: "SubscriptionIconCatalogBuiltIn", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let response = try? JSONDecoder().decode(SubscriptionIconAPI.CatalogResponse.self, from: data) else { return [] }
        return response.services
    }

    /// 换上一份下载的名单。
    private func apply(_ snapshot: Snapshot) {
        self.snapshot = snapshot
        use(snapshot.services)
    }

    /// 换上这些服务并建好叫法索引；图标地址不合格的跳过。
    private func use(_ items: [SubscriptionIconAPI.CatalogService]) {
        var services: [Service] = []
        var index: [String: Int] = [:]
        for item in items {
            guard let url = SubscriptionIconStore.validatedIconURL(item.iconUrl), !item.keys.isEmpty else { continue }
            let service = Service(
                name: item.name,
                iconURL: url,
                category: item.category.flatMap(UserSubscriptionCategory.init(rawValue:)),
                keys: item.keys
            )
            for key in item.keys where index[key] == nil {
                index[key] = services.count
            }
            services.append(service)
        }
        self.services = services
        serviceIndexByKey = index
    }

    /// 把名单写进文件；写不进去时下次启动重新下载。
    private func save(_ snapshot: Snapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
