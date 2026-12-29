import SwiftUI

/// 首页日历的引导：这个月记过几天账以后，从顶部月份上弹出的说明小卡，只弹一次。
///
/// 样子和签到、预算引导一样，只讲两件看标题看不出来的事：点一下是日历，按住能直接换月份。
struct HomeCalendarGuideCard: View {
    @Environment(\.locale) private var locale

    /// 点「知道了」。
    let onDismiss: () -> Void

    /// 看过没有，存在本机；自己打开过日历也算看过。
    static let seenKey = "home.calendar.guideSeen"

    /// 这个月记满几天才弹：只记过一两天时日历几乎是空的，也不打扰刚开始记账的人。
    static let requiredDays = 3

    /// 现在该不该弹。
    ///
    /// - Parameters:
    ///   - didSee: 看过没有。
    ///   - recordedDays: 正在看的月份有几天记过账。
    ///   - awaitsBudgetGuide: 预算引导还没弹过；让它先来，不接连弹两张。
    static func isDue(didSee: Bool, recordedDays: Int, awaitsBudgetGuide: Bool) -> Bool {
        !didSee && !awaitsBudgetGuide && recordedDays >= requiredDays
    }

    var body: some View {
        GuideCard(
            title: AccountLocalization.string("home.calendar.guide.title", locale: locale),
            accessibilityIdentifier: "home-calendar-guide",
            onDismiss: onDismiss
        ) {
            Image(systemName: "calendar")
        } content: {
            row("home.calendar.guide.tap", systemImage: "hand.tap")
            row("home.calendar.guide.hold", systemImage: "chevron.up.chevron.down")
        }
    }

    /// 一行说明。
    private func row(_ key: String, systemImage: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(AccountLocalization.string(key, locale: locale))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
