import Foundation

/// 「我的」页常用四项的图标该画成什么样：账单纸上写几月、预算圆环还剩多少、订阅和周期记账有没有没看过的自动记账。
///
/// 上次画成的样子存在本机：只有变过的图标才动，从上次的样子动到现在的样子，动过一次就不再动。
struct ProfileToolsLook: Codable, Equatable {
    /// 预算圆环：还剩几成，超了几成；两个里最多一个大于 0。
    struct Ring: Codable, Equatable {
        /// 还剩的比例，0 到 1。
        var left: Double

        /// 超出的比例，0 到 1；超了一倍以上也是 1。
        var over: Double

        /// 是否花超了。
        var isOver: Bool { over > 0 }

        /// - Parameter spent: 花掉的比例，花超了大于 1。
        init(spent: Double) {
            left = min(max(1 - spent, 0), 1)
            over = min(max(spent - 1, 0), 1)
        }
    }

    /// 现在是哪个月，`YYYYMM`。
    var month: Int

    /// 预算圆环；没设总预算时为 `nil`，画原来的图标。
    var ring: Ring?

    /// 没看过的订阅扣费是哪几笔；没有时为 `nil`。只用来认出是不是同一批，不显示。
    var subscriptionNews: String?

    /// 没看过的周期记账是哪几笔；没有时为 `nil`。只用来认出是不是同一批，不显示。
    var recurringNews: String?

    /// 账单纸上写的月份，1 到 12。
    var monthNumber: Int { month % 100 }

    /// - Parameters:
    ///   - month: 现在是哪个月，`YYYYMM`。
    ///   - spent: 总预算花掉的比例；没设时为 `nil`。
    ///   - chargedSubscriptions: 刚扣过费、还没看过的订阅。
    ///   - unseenEntries: 还没看过的自动记账，含订阅带出来的。
    ///   - ruleIDs: 现在还在的规则。
    ///   - subscriptionRuleIDs: 订阅自动记账用的规则。这些只在「订阅」上打勾，不会两个图标一起亮。
    init(
        month: Int,
        spent: Double?,
        chargedSubscriptions: [UUID],
        unseenEntries: [RecurringEntryNews.Entry],
        ruleIDs: Set<UUID>,
        subscriptionRuleIDs: Set<UUID>
    ) {
        self.month = month
        ring = spent.map(Ring.init(spent:))
        subscriptionNews = Self.token(chargedSubscriptions)
        recurringNews = Self.token(
            unseenEntries
                .filter { ruleIDs.contains($0.ruleID) && !subscriptionRuleIDs.contains($0.ruleID) }
                .map(\.id)
        )
    }

    /// 认出同一批用的记号：几笔加最后一笔；多记了一笔就不一样。
    private static func token(_ ids: [UUID]) -> String? {
        guard let last = ids.last else { return nil }
        return "\(ids.count)-\(last.uuidString)"
    }

    // MARK: - 上次画成的样子

    /// 存在本机的键。
    static let storageKey = "profile.tools.look"

    /// 上次画成的样子；没存过或读不出来时为 `nil`。
    static func stored(in defaults: UserDefaults = .standard) -> ProfileToolsLook? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(ProfileToolsLook.self, from: data)
    }

    /// 记下现在画成的样子。
    func store(in defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    #if DEBUG
    /// 当作上个月看过、预算那时还满着，下次回到「我的」每个图标都重新动一遍；「开发」页测试用。
    static func resetForTesting(defaults: UserDefaults = .standard) {
        guard var look = stored(in: defaults) else { return }
        look.month = look.monthNumber == 1 ? look.month - 89 : look.month - 1
        look.ring = look.ring.map { _ in Ring(spent: 0) }
        look.subscriptionNews = nil
        look.recurringNews = nil
        look.store(in: defaults)
    }
    #endif
}
