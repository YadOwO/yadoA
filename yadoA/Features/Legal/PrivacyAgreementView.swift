import SwiftUI

/// 中国大陆地区首次启动时问「要联网吗」的小卡：浮在界面中间，后面压暗，用户做出选择之前不显示引导。
///
/// 只问一件事：记账、账户和图表不联网也能用，登录、云同步、AI 记账和意见反馈要联网。
/// 点「同意并联网」才会联网；点「先不联网」直接进入离线记账，不再二次确认，之后可以在「我的」页打开联网。
/// 卡片本身不发任何请求；用户主动点《用户协议》《隐私政策》链接时，会在 App 内用 Safari 打开网页，这是用户自己的操作。
struct PrivacyAgreementView: View {
    @Environment(\.locale) private var locale

    /// 隐私政策同意状态。
    let store: PrivacyAgreementStore

    /// 正在 App 内打开的法律文档。
    @State private var presentedDocument: LegalDocument?

    var body: some View {
        LightConsentPrompt(
            title: text("privacy.agreement.title"),
            message: Text(text("privacy.agreement.intro")),
            agreeTitle: text("privacy.agreement.agree"),
            declineTitle: text("privacy.agreement.decline"),
            agreeIdentifier: "privacy-agreement-agree",
            declineIdentifier: "privacy-agreement-decline",
            onAgree: {
                withAnimation(.easeOut(duration: 0.25)) { store.agree() }
            },
            onDecline: {
                withAnimation(.easeOut(duration: 0.25)) { store.decline() }
            }
        ) {
            links
        }
        .lightConsentCard()
        .legalDocumentSheet($presentedDocument)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("privacy-agreement-card")
    }

    /// 带《用户协议》《隐私政策》链接的一行小字；点链接在 App 内打开，不交给系统。
    private var links: some View {
        Text(LegalDocument.linkedText("privacy.agreement.links", locale: locale))
            .tint(Color.primary)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { url in
                guard let document = LegalDocument(linkURL: url) else { return .systemAction }
                presentedDocument = document
                return .handled
            })
            .accessibilityIdentifier("privacy-agreement-links")
    }

    /// 按当前语言取文案。
    ///
    /// - Parameter key: 本地化键。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

#Preview {
    PrivacyAgreementView(store: PrivacyAgreementStore(requiresAgreement: true))
}
