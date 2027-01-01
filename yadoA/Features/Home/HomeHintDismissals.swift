import Foundation
import Observation
import SwiftUI

/// 启动页那一句提醒收起过哪些：点了「×」的，和点开看过的扣费。
///
/// - 扣费按「哪个订阅、哪天扣」记：这一期收起了不再写，下一期照常写；
/// - 收起一条的当天安静下来，不马上换一条出来；只有今天、明天就要扣费的还能写。
///
/// 登错账号的提醒（`AccountMismatch`）同一种收起满 3 次就不再写：有人是故意这样用的，例如一家人共用一个 Apple 账号。
/// 换了芽豆账号登录后重新数。
///
/// 礼包、罐子和「账本里像订阅」收起过没有由它们各自记着，这里只管当天安静。
/// 只是这台设备上的提示偏好，不同步、不进备份；清空数据后留着也无妨。
@Observable
final class HomeHintDismissals {
    /// App 里共用的一份：记账页和账户页都读它。
    static let shared = HomeHintDismissals()

    /// 收起过的扣费存在 UserDefaults 里的键。
    static let chargeKeysKey = "home.hint.dismissedCharges"

    /// 最近一次收起是哪天，存在 UserDefaults 里的键。
    static let quietDayKey = "home.hint.quietDay"

    /// 登错账号的提醒各收起过几次，存在 UserDefaults 里的键；键为 `AccountMismatch` 的原始值。
    static let mismatchCountsKey = "home.hint.mismatchCounts"

    /// 上面的次数是哪个芽豆账号登录时记的，存在 UserDefaults 里的键。
    static let mismatchUserKey = "home.hint.mismatchUser"

    /// 登错账号的提醒同一种最多收起几次，满了不再写。
    static let mismatchLimit = 3

    /// 最多记多少个扣费，超过时丢掉最早的。
    static let limit = 200

    /// 收起过的扣费，见 `HomeSubscriptionCharge.key(subscriptionID:day:)`。
    private(set) var chargeKeys: Set<String>

    /// 最近一次收起是哪天 `YYYYMMDD`；没收起过时为 0。
    private(set) var quietDay: Int

    /// 登错账号的提醒各收起过几次。
    private(set) var mismatchCounts: [String: Int]

    /// 启动页最近写的那条扣费；从详情页回来时靠它知道看过的是哪条。
    @ObservationIgnored private var shownCharge: HomeSubscriptionCharge?

    /// 读写用的存储。
    @ObservationIgnored private let defaults: UserDefaults

    /// 创建存储。
    ///
    /// - Parameter defaults: 读写用的存储，默认是标准的 UserDefaults；测试传入隔离的实例。
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        chargeKeys = Set(defaults.stringArray(forKey: Self.chargeKeysKey) ?? [])
        quietDay = defaults.integer(forKey: Self.quietDayKey)
        mismatchCounts = defaults.dictionary(forKey: Self.mismatchCountsKey) as? [String: Int] ?? [:]
    }

    /// 今天是不是已经收起过一条。
    ///
    /// - Parameter today: 今天的 `YYYYMMDD`。
    func isQuiet(on today: Int) -> Bool {
        quietDay == today
    }

    /// 收起了一条，当天安静下来。
    ///
    /// - Parameter today: 今天的 `YYYYMMDD`。
    func quiet(on today: Int) {
        guard quietDay != today else { return }
        quietDay = today
        defaults.set(today, forKey: Self.quietDayKey)
    }

    /// 收起一条扣费：这一天要扣的几个订阅都不再写，下一期再写。
    ///
    /// - Parameters:
    ///   - charge: 正写着的那条扣费。
    ///   - today: 今天的 `YYYYMMDD`。
    func dismiss(_ charge: HomeSubscriptionCharge, today: Int) {
        var stored = defaults.stringArray(forKey: Self.chargeKeysKey) ?? []
        stored.append(contentsOf: charge.keys.filter { !stored.contains($0) })
        stored = Array(stored.suffix(Self.limit))
        defaults.set(stored, forKey: Self.chargeKeysKey)
        chargeKeys = Set(stored)
        quiet(on: today)
    }

    /// 这种登错账号的提醒是不是收起够次数、不再写了。
    ///
    /// - Parameter mismatch: 哪一种。
    func isMuted(_ mismatch: AccountMismatch) -> Bool {
        mismatchCounts[mismatch.rawValue, default: 0] >= Self.mismatchLimit
    }

    /// 收起一条登错账号的提醒：今天不再写，明天还没换回去再写，收起满 `mismatchLimit` 次就不写了。
    ///
    /// - Parameters:
    ///   - mismatch: 正写着的那一种。
    ///   - userID: 现在登录的芽豆账号。
    ///   - today: 今天的 `YYYYMMDD`。
    func dismiss(_ mismatch: AccountMismatch, userID: String?, today: Int) {
        noteSignedIn(userID: userID)
        mismatchCounts[mismatch.rawValue, default: 0] += 1
        defaults.set(mismatchCounts, forKey: Self.mismatchCountsKey)
        defaults.set(userID, forKey: Self.mismatchUserKey)
        quiet(on: today)
    }

    /// 现在登录的是哪个账号；和收起提醒时的不是同一个，就重新数。
    ///
    /// - Parameter userID: 现在登录的芽豆账号；没登录时为 nil，次数先留着，免得退出再登录同一个账号又从头提醒。
    func noteSignedIn(userID: String?) {
        guard let userID, !mismatchCounts.isEmpty, defaults.string(forKey: Self.mismatchUserKey) != userID else { return }
        mismatchCounts = [:]
        defaults.removeObject(forKey: Self.mismatchCountsKey)
        defaults.removeObject(forKey: Self.mismatchUserKey)
    }

    /// 启动页写出了一条扣费。
    ///
    /// - Parameter charge: 写出来的那条。
    func noteShown(_ charge: HomeSubscriptionCharge) {
        shownCharge = charge
    }

    /// 从那条扣费点进去看过订阅详情、离开时：看过就算知道了，把它收起。
    ///
    /// 看的时候那条已经换成别的了（例如刚把这个订阅取消掉），就不动现在写着的。
    ///
    /// - Parameters:
    ///   - subscriptionID: 看过的订阅。
    ///   - today: 今天的 `YYYYMMDD`。
    func dismissOpenedCharge(subscriptionID: UUID, today: Int) {
        guard let shownCharge, shownCharge.subscriptionID == subscriptionID else { return }
        self.shownCharge = nil
        dismiss(shownCharge, today: today)
    }

    #if DEBUG
    /// 忘掉收起过的，首页可以重新写；「开发」页测试用。
    func resetForTesting() {
        defaults.removeObject(forKey: Self.chargeKeysKey)
        defaults.removeObject(forKey: Self.quietDayKey)
        defaults.removeObject(forKey: Self.mismatchCountsKey)
        defaults.removeObject(forKey: Self.mismatchUserKey)
        mismatchCounts = [:]
        chargeKeys = []
        quietDay = 0
        LedgerGiftHomeHint.resetForTesting(defaults: defaults)
        BeanShelfHomeHint.resetForTesting(defaults: defaults)
    }
    #endif
}

/// 提醒收起时的动画：纸条缩回汇总框底下，下面的明细跟着移上来。
enum HomeHintMotion {
    /// 收起用的动画；打开「减弱动态效果」时直接消失。
    ///
    /// - Parameter reduceMotion: 是否打开了「减弱动态效果」。
    static func dismissal(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .snappy(duration: 0.3)
    }
}

/// 一句提醒，右边带一个「×」。点「×」收起，点别处照旧打开。
struct DismissibleHint<Content: View>: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// UI 测试标识的前缀：记账页是 `home`，账户页是 `account-list`。
    let identifierPrefix: String

    /// 是否写在汇总框底下的纸条上：「×」上下多出一截可点，不撑高纸条。
    var isCompact = false

    /// 点了「×」。
    let onDismiss: () -> Void

    /// 提醒本身。
    @ViewBuilder let content: Content

    /// 「×」可点的边长。
    private static var buttonSide: CGFloat { 44 }

    /// 在纸条上时「×」占的高度，和一行字一样高。
    private static var compactHeight: CGFloat { 20 }

    var body: some View {
        // 超大字号时一句分几行写，「×」跟着第一行
        HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 0) {
            content
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: Self.buttonSide, height: Self.buttonSide)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, isCompact ? (Self.compactHeight - Self.buttonSide) / 2 : 0)
            // 可点的地方到纸条的右边为止，叉离边不会太远
            .padding(.trailing, -HomeHintSlip.innerPadding)
            .accessibilityLabel(AccountLocalization.string("home.hint.dismiss", locale: locale))
            .accessibilityIdentifier("\(identifierPrefix)-hint-dismiss")
        }
    }
}

extension View {
    /// 挂在从启动页那条扣费点进来的订阅详情上：离开时把那条扣费收起。
    ///
    /// - Parameter subscriptionID: 正在看的订阅。
    func dismissesChargeHintOnLeave(subscriptionID: UUID) -> some View {
        modifier(ChargeHintLeaveModifier(subscriptionID: subscriptionID))
    }
}

/// 离开订阅详情时收起启动页的那条扣费。等离开再收，返回时能看见它缩回去，不是凭空没了。
private struct ChargeHintLeaveModifier: ViewModifier {
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 正在看的订阅。
    let subscriptionID: UUID

    func body(content: Content) -> some View {
        content.onDisappear {
            withAnimation(HomeHintMotion.dismissal(reduceMotion: reduceMotion)) {
                HomeHintDismissals.shared.dismissOpenedCharge(
                    subscriptionID: subscriptionID,
                    today: TransactionDay.encode(.now, calendar: calendar)
                )
            }
        }
    }
}
