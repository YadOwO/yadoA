import SwiftUI

/// 轻量的同意小卡：一句标题、一两句话说清是怎么回事、一行小字，再加两个分量相当的按钮。
///
/// 联网同意、AI 记账说明、芽豆有物联动授权共用这一种样子，不再用整页说明加灰色小字的「不同意」：
/// 用户一眼看懂选了会怎样，哪个都敢点。完整说明放到小字里的链接或「详细说明」后面，不在卡上摊开。
/// 只负责内容和按钮，外面套浮在页面上的卡（`lightConsentCard()`）还是贴底的弹层（`lightConsentSheet()`）由调用方决定。
struct LightConsentPrompt<Notes: View>: View {
    /// 标题，一句问话或一句说明。
    let title: String

    /// 正文：一两句话说清这件事。
    let message: Text

    /// 主按钮（同意）的文字。
    let agreeTitle: String

    /// 次按钮（不同意、暂不）的文字。
    let declineTitle: String

    /// 主按钮的无障碍标识。
    let agreeIdentifier: String

    /// 次按钮的无障碍标识。
    let declineIdentifier: String

    /// 同意正在进行（例如在等授权请求）：主按钮转圈，两个按钮都不能点。
    var isBusy = false

    /// 点主按钮。
    let onAgree: () -> Void

    /// 点次按钮。
    let onDecline: () -> Void

    /// 正文下面的小字：协议链接、「详细说明」、出错提示等。
    @ViewBuilder let notes: () -> Notes

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(.title3, design: .serif, weight: .bold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 10)
            message
                .font(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                notes()
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.top, 12)
            buttons
                .padding(.top, 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 两个按钮：主按钮墨色实心，次按钮是同样字号的墨色文字，不做成灰色小字，免得像是「不让选」。
    private var buttons: some View {
        VStack(spacing: 4) {
            Button(action: onAgree) {
                ZStack {
                    Text(agreeTitle)
                        .opacity(isBusy ? 0 : 1)
                    if isBusy {
                        // 按钮底是强调色（墨色），转圈用反色才看得见
                        ProgressView()
                            .tint(Color(.onAccent))
                    }
                }
            }
            .buttonStyle(OnboardingPrimaryButtonStyle(isLoading: isBusy))
            .accessibilityIdentifier(agreeIdentifier)

            Button(action: onDecline) {
                Text(declineTitle)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(declineIdentifier)
        }
        .disabled(isBusy)
    }
}

extension View {
    /// 把同意小卡做成浮在页面中间的一张纸：纸色底、手绘边，后面压一层淡淡的暗色。
    ///
    /// 字号很大、卡片放不下时改成可以滚动，按钮不会被挤出屏幕。
    func lightConsentCard() -> some View {
        modifier(LightConsentCardModifier())
    }

    /// 把同意小卡做成贴底的弹层，高度随内容，不再一打开就占满整屏；「发现新版本」弹层也用它。
    ///
    /// 内容比屏幕还高时（字号很大）弹层最高到整屏，里面可以滚动。
    func lightConsentSheet() -> some View {
        modifier(LightConsentSheetModifier())
    }
}

/// 浮在页面中间的同意小卡，见 `lightConsentCard()`。
private struct LightConsentCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        ZStack {
            // 压暗后面的页面，告诉用户要先选一下；不拦整页、也看得见后面是 App 本身
            Color.black.opacity(0.3)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                card(content)
                ScrollView {
                    card(content)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }

    /// 一张纸：纸色底、手绘边，宽屏时限制宽度。
    ///
    /// - Parameter content: 卡里的内容。
    private func card(_ content: Content) -> some View {
        content
            .padding(.horizontal, 22)
            .padding(.top, 24)
            .padding(.bottom, 10)
            .background {
                HandDrawnBox(cornerRadius: 22, seed: 23)
                    .fill(Color(.paperBackground))
                    .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
                HandDrawnBox(cornerRadius: 22, seed: 23)
                    .stroke(
                        Color.primary.opacity(0.4),
                        style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
                    )
            }
            .frame(maxWidth: 400)
    }
}

/// 高度随内容的贴底弹层，见 `lightConsentSheet()`。
private struct LightConsentSheetModifier: ViewModifier {
    /// 内容的实际高度；量到之前为 0，先用半屏。
    @State private var contentHeight: CGFloat = 0

    /// 弹层底部的安全区（Home 指示条那一截）；停靠高度要把它算进去，否则内容底下会被裁掉一截。
    @State private var bottomInset: CGFloat = 0

    /// 弹层的停靠高度：量到内容后按内容高加底部安全区，之前先用半屏。
    private var detents: Set<PresentationDetent> {
        contentHeight > 0 ? [.height(contentHeight + bottomInset)] : [.medium]
    }

    func body(content: Content) -> some View {
        ScrollView {
            content
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 8)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    contentHeight = height
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.safeAreaInsets.bottom
        } action: { inset in
            bottomInset = inset
        }
        .paperPage()
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
    }
}
