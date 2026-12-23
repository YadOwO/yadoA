import SwiftUI

/// 首页预算引导：第一次定好预算、在首页看到汇总框变成预算时，从框上弹出的说明小卡，只弹一次。
///
/// 样子和签到引导一样，只讲两件看图看不出来的事：线是什么，豆子站在哪算花快了。
struct HomeBudgetGuideCard: View {
    @Environment(\.locale) private var locale

    /// 点「知道了」。
    let onDismiss: () -> Void

    /// 看过没有，存在本机。
    static let seenKey = "budget.home.guideSeen"

    var body: some View {
        GuideCard(
            title: AccountLocalization.string("budget.guide.title", locale: locale),
            accessibilityIdentifier: "home-budget-guide",
            onDismiss: onDismiss
        ) {
            Image(systemName: "gauge.with.needle")
        } content: {
            row("budget.guide.line") {
                BudgetRowInk(spent: 0.4, seed: "budget.guide".handDrawnSeed)
            }
            row("budget.guide.bean") {
                Canvas { context, size in
                    BudgetInkStyle.drawBean(
                        in: context,
                        at: CGPoint(x: size.width / 2, y: size.height / 2),
                        scale: 1.2,
                        rotation: .degrees(18)
                    )
                }
                .frame(height: 20)
                .accessibilityHidden(true)
            }
        }
    }

    /// 一行说明，前面画着它说的那样东西。
    private func row(_ key: String, @ViewBuilder sample: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            sample()
                .frame(width: 30)
                .frame(minHeight: 20)
            Text(AccountLocalization.string(key, locale: locale))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
