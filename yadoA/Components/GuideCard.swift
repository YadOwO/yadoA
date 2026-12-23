import SwiftUI

/// 第一次遇到一个新东西时，从它身上弹出的说明小卡：图标加标题、几句话、右下角「知道了」。
///
/// 签到引导（`CheckInGuideCard`）和首页预算引导（`HomeBudgetGuideCard`）共用。放在 `popover` 里，手机上也保持气泡的样子：
/// 调用方加 `.presentationCompactAdaptation(.popover)`；看没看过由调用方记，在卡片真正出现（`onAppear`）时才记。
struct GuideCard<Icon: View, Content: View>: View {
    @Environment(\.locale) private var locale

    /// 已本地化的标题。
    let title: String

    /// 无障碍标识；「知道了」是它后面加 `-dismiss`。
    let accessibilityIdentifier: String

    /// 点「知道了」。
    let onDismiss: () -> Void

    /// 标题前的图标，只是装饰。
    @ViewBuilder let icon: Icon

    /// 标题下面的几句话。
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                icon
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(.headline, design: .serif))
                    .accessibilityAddTraits(.isHeader)
            }

            content
                .font(.subheadline)

            HStack {
                Spacer()
                Button(action: onDismiss) {
                    Text(AccountLocalization.string("checkIn.guide.dismiss", locale: locale))
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 6)
                        .onAccentForeground()
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("\(accessibilityIdentifier)-dismiss")
            }
        }
        .padding(18)
        .frame(width: 280, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}
