import SwiftUI

/// 新功能入口旁边的「新」字：入口第一次出现起显示 30 天，用过一次就不再显示。
///
/// 只记在这台设备上，不同步；换设备或重装后会再显示一段时间，无伤大雅。
struct FeatureNewMarkStore {
    /// 带「新」字的功能；rawValue 是存储键的一部分，不要改名。
    enum Feature: String {
        /// 订阅页「截图导入」。
        case subscriptionScreenshotImport
    }

    /// 从第一次出现算起，显示多少天。
    static let displayDays = 30

    /// 读写用的存储；测试传入隔离的实例。
    let defaults: UserDefaults

    /// 创建存储。
    ///
    /// - Parameter defaults: 读写用的存储，默认是标准的 UserDefaults。
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 现在要不要显示「新」字。
    ///
    /// 第一次问时记下这一刻，从这一刻起算天数，所以入口出现时就该问一次。
    /// - Parameters:
    ///   - feature: 哪个功能。
    ///   - now: 现在。
    /// - Returns: 还没用过、出现还不到 30 天时为 `true`。
    func isNew(_ feature: Feature, now: Date = .now) -> Bool {
        guard !defaults.bool(forKey: usedKey(feature)) else { return false }
        let firstShownKey = firstShownKey(feature)
        guard let firstShown = defaults.object(forKey: firstShownKey) as? Date else {
            defaults.set(now, forKey: firstShownKey)
            return true
        }
        return now.timeIntervalSince(firstShown) < TimeInterval(Self.displayDays) * 86_400
    }

    /// 用过一次，以后不再显示。
    ///
    /// - Parameter feature: 哪个功能。
    func noteUsed(_ feature: Feature) {
        defaults.set(true, forKey: usedKey(feature))
    }

    /// 第一次出现的时刻存在这个键下。
    private func firstShownKey(_ feature: Feature) -> String {
        "featureNewMark.\(feature.rawValue).firstShown"
    }

    /// 用过的标记存在这个键下。
    private func usedKey(_ feature: Feature) -> String {
        "featureNewMark.\(feature.rawValue).used"
    }
}

/// 写在入口文字旁边的小号账本红「新」字，和订阅页的已扣圆章同一种红。
struct FeatureNewMark: View {
    @Environment(\.locale) private var locale

    var body: some View {
        Text(AccountLocalization.string("feature.new_mark", locale: locale))
            .font(.system(size: 10, weight: .bold))
            .kerning(0.6)
            .foregroundStyle(Color(.ledgerRed))
            .accessibilityLabel(AccountLocalization.string("feature.new_mark.accessibility", locale: locale))
    }
}
