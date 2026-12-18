import SwiftUI

/// 没走下去时的说明页：标题说哪一步没成，正文说账本没变、下一步做什么，下面一个主要按钮和一个次要按钮。
///
/// 失败（打不开、太大、看不出是账单、AI 用不了、没同意）和不认识的格式要登录都用它。
struct BillImportMessagePage: View {
    /// 已本地化的标题。
    let title: String

    /// 已本地化的正文。
    let message: String

    /// SF Symbols 名，放在标题上面。
    let systemImage: String

    /// 主要按钮的文字和动作。
    let primary: (title: String, action: () -> Void)

    /// 次要按钮的文字和动作；没有时为 nil。
    var secondary: (title: String, action: () -> Void)?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                BillImportBlobIcon(systemName: systemImage, seed: title.handDrawnSeed, size: 64)
                    .padding(.bottom, 20)
                Text(title)
                    .font(.system(.title3, design: .serif, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)

                Button(action: primary.action) {
                    Text(primary.title)
                }
                .buttonStyle(OnboardingPrimaryButtonStyle())
                .padding(.top, 30)
                .accessibilityIdentifier("bill-import-message-primary")

                if let secondary {
                    Button(action: secondary.action) {
                        Text(secondary.title)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                    .accessibilityIdentifier("bill-import-message-secondary")
                }
            }
            .padding(.horizontal, 34)
            .padding(.top, 80)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .readableContentWidth()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bill-import-message")
    }
}

/// 完成页：一个写出来的红勾、「导入好了」、加进了多少笔、怎么撤销，和「完成」。
struct BillImportDonePage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 共用文案和格式。
    let text: BillImportText

    /// 这次导入的摘要。
    let info: BillImportUndoInfo

    /// 点了「完成」。
    let onDone: () -> Void

    /// 红勾的书写进度。
    @State private var tickProgress: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HandDrawnTick(progress: tickProgress)
                    .frame(width: 92, height: 56)
                    .padding(.bottom, 26)
                    .accessibilityHidden(true)
                Text(text.string("bill_import.done.title"))
                    .font(.system(.title2, design: .serif, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text(text.format("bill_import.done.message", text.count(info.count)))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                if let categoryCount = info.categoryCount, categoryCount > 0 {
                    Text(text.format("bill_import.done.categories", text.count(categoryCount)))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                        .accessibilityIdentifier("bill-import-done-categories")
                }
                Text(text.format("bill_import.done.undo", text.count(BillImportLimits.undoRetentionDays)))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)

                Button(action: onDone) {
                    Text(text.string("common.done"))
                        .padding(.horizontal, 52)
                }
                .buttonStyle(OnboardingPrimaryButtonStyle())
                .fixedSize()
                .padding(.top, 30)
                .accessibilityIdentifier("bill-import-done")
            }
            .padding(.horizontal, 34)
            .padding(.top, 110)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .readableContentWidth()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bill-import-done-page")
        .task {
            // 换到这一页后落笔写出红勾；减弱动态效果时直接是写好的样子
            guard !reduceMotion else {
                tickProgress = 1
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(.easeOut(duration: 0.45)) { tickProgress = 1 }
        }
    }
}
