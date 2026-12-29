import Foundation
import os

/// 现在用哪一份识别规则：服务端发布的比 App 自带的新就用服务端的，否则用自带的。
///
/// 规则由管理员在 yado_console「截图识别」里改、测试通过后发布；App 打开时、截图记账开始时在后台取一次存在手机里，从下一张截图起用。
/// 只下载、不上传，不带账号。没联网、取不到、收到的不能用时，照旧用手上这份。
nonisolated enum ScreenshotRulesStore {
    /// 正在用的一份，连同排好序的标签：认一张图要比几千次标签，不能每次都重排。
    private struct Loaded: Sendable {
        var rules: ScreenshotRules
        var labels: [(name: String, field: ScreenshotReceiptParser.Field)]
        var version: Int
    }

    /// 偏好设置里的键，存接口的原始响应。
    static let storageKey = "screenshotBookkeeping.rules"

    /// 还没读过时为 nil，第一次用到时读。
    private static let loaded = OSAllocatedUnfairLock<Loaded?>(initialState: nil)

    /// 正在用的规则。
    static var current: ScreenshotRules { active().rules }

    /// 各栏的标签，长的在前：「收款方全称」不会被当成「收款方」。
    static var labels: [(name: String, field: ScreenshotReceiptParser.Field)] { active().labels }

    /// 正在用的是哪个时刻发布的（Unix 秒），写在开发版提示里。
    static var currentVersion: Int { active().version }

    /// 每张截图开始识别前叫一次：把上次取到的规则换上来。一张截图从头到尾用同一份。
    ///
    /// - Parameter defaults: 偏好设置；测试注入临时的一份。
    static func reload(defaults: UserDefaults = .standard) {
        let stored = defaults.data(forKey: storageKey).flatMap { release(from: $0) }
        use(stored?.rules, version: stored?.version)
    }

    /// 换上一份规则。
    ///
    /// - Parameters:
    ///   - rules: 要用的规则；为 nil 时用自带的。
    ///   - version: 它是什么时候发布的（Unix 秒）。
    static func use(_ rules: ScreenshotRules?, version: Int?) {
        let next = makeLoaded(rules ?? .builtIn, version: version ?? ScreenshotRules.builtInVersion)
        loaded.withLock { $0 = next }
    }

    /// 服务端发布的一份。
    struct Release {
        /// 发布的时刻（Unix 秒）。
        var version: Int
        var rules: ScreenshotRules
    }

    /// 读接口的响应 `{"version": 1798535000, "rules": {…}}`。
    ///
    /// - Returns: 比自带的新、又能用的一份；没发布过（两项都是 null）、比自带的旧或写坏了时为 nil。
    static func release(from data: Data) -> Release? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = object["version"] as? Int, version > ScreenshotRules.builtInVersion,
              let rules = object["rules"].flatMap({ ScreenshotRules.merged(from: $0) })
        else { return nil }
        return Release(version: version, rules: rules)
    }

    /// 正在用的一份；第一次用到时从偏好设置里读。
    private static func active() -> Loaded {
        if let current = loaded.withLock({ $0 }) { return current }
        reload()
        return loaded.withLock { $0 } ?? makeLoaded(.builtIn, version: ScreenshotRules.builtInVersion)
    }

    private static func makeLoaded(_ rules: ScreenshotRules, version: Int) -> Loaded {
        let names = rules.labels
        let fields: [([String], ScreenshotReceiptParser.Field)] = [
            (names.merchant, .merchant), (names.fullName, .fullName), (names.payment, .payment), (names.time, .time),
            (names.item, .item), (names.category, .category), (names.amount, .amount)
        ]
        let labels = fields
            .flatMap { names, field in names.map { (name: $0, field: field) } }
            .sorted { $0.name.count > $1.name.count }
        return Loaded(rules: rules, labels: labels, version: version)
    }
}
