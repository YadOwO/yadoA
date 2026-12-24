import SwiftUI

extension View {
    /// 选模型档位的统一入口：把用户点的档位写进 `picked`，能直接用的马上选中；会员专属的先过关再选中。
    ///
    /// 不是会员时先看 DeepSeek 的功能演示，开通后接着往下走；会员绑在别的芽豆账号上时说明要用哪个账号登录；
    /// 大陆第一次选 DeepSeek 时再问一次同不同意把内容发给它。中途关掉就什么都不改，还用原来的模型。
    /// 模型选择页和聊天页的模型菜单共用。
    ///
    /// - Parameters:
    ///   - scope: 为哪个入口选。
    ///   - picked: 用户刚点的档位；处理后自动清空。
    func aiModelTierChooser(scope: AIModelScope, picked: Binding<AIModelTier?>) -> some View {
        modifier(AIModelTierChooserModifier(scope: scope, picked: picked))
    }
}

/// 见 `aiModelTierChooser(scope:picked:)`。
private struct AIModelTierChooserModifier: ViewModifier {
    @Environment(\.locale) private var locale
    /// 当前账号的 AI 点数，保存所选档位；预览中没有注入时为 nil，点了没反应。
    @Environment(AIPointsStore.self) private var points: AIPointsStore?

    /// 为哪个入口选。
    let scope: AIModelScope

    /// 用户刚点的档位。
    @Binding var picked: AIModelTier?

    /// 正在过关的档位；过完选中，中途放弃时清空。
    @State private var pendingTier: AIModelTier?

    /// 是否显示 DeepSeek 的会员功能演示。
    @State private var isPreviewPresented = false

    /// 是否显示“内容会发给 DeepSeek”的同意小卡。
    @State private var isConsentPresented = false

    /// 是否提示会员在另一个芽豆账号上。
    @State private var isOtherAccountPresented = false

    func body(content: Content) -> some View {
        content
            .onChange(of: picked) { _, tier in
                guard let tier else { return }
                picked = nil
                pendingTier = tier
                proceed()
            }
            .membershipFeaturePreview(.deepSeek, isPresented: $isPreviewPresented, onDismiss: resumeAfterPreview)
            .sheet(isPresented: $isConsentPresented, onDismiss: resumeAfterConsent) {
                DeepSeekConsentSheet {
                    points?.grantDeepSeekConsent()
                    isConsentPresented = false
                }
            }
            .alert(text("ai.tier.memberAccount.title"), isPresented: $isOtherAccountPresented) {
                Button(text("common.close"), role: .cancel) {}
            } message: {
                Text(text("ai.tier.memberAccount.message"))
            }
    }

    /// 看这个档位还差哪一关：不差就选中，差就弹出对应的说明。
    private func proceed() {
        guard let points, let tier = pendingTier else { return }
        switch points.gate(for: tier) {
        case .open:
            pendingTier = nil
            points.selectTier(tier, for: scope)
        case .membership:
            isPreviewPresented = true
        case .memberAccount:
            pendingTier = nil
            isOtherAccountPresented = true
        case .consent:
            isConsentPresented = true
        }
    }

    /// 演示关掉后：已经开通了就接着往下走，没开通就算了。
    private func resumeAfterPreview() {
        guard let points, let tier = pendingTier else { return }
        if points.gate(for: tier) == .membership {
            pendingTier = nil
        } else {
            proceed()
        }
    }

    /// 同意小卡关掉后：同意了就选中，这时弹层已经收好，墨水涨满的动画看得完整；没同意就算了。
    private func resumeAfterConsent() {
        guard let points, let tier = pendingTier else { return }
        if points.gate(for: tier) == .consent {
            pendingTier = nil
        } else {
            proceed()
        }
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 大陆第一次选 DeepSeek 时的同意小卡：说清内容发给谁、发什么，同意后才选中。
///
/// 只问以前同意“AI 记账说明”时还没写到 DeepSeek 的人；现在的说明里已经写明，同意过的不会再看到这张卡。
/// 和 AI 记账说明同一种样子（`LightConsentPrompt` 贴底小弹层）。点「先不用」或下滑关掉都不改模型。
private struct DeepSeekConsentSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    /// 点了同意。
    let onAgree: () -> Void

    /// 点小字里的链接后要看的协议。
    @State private var presentedLegalDocument: LegalDocument?

    var body: some View {
        LightConsentPrompt(
            title: text("ai.deepseek.consent.title"),
            message: Text(text("ai.deepseek.consent.message")),
            agreeTitle: text("ai.deepseek.consent.agree"),
            declineTitle: text("ai.deepseek.consent.decline"),
            agreeIdentifier: "ai-deepseek-consent-agree",
            declineIdentifier: "ai-deepseek-consent-decline",
            onAgree: onAgree,
            onDecline: { dismiss() }
        ) {
            Text(LegalDocument.linkedText("ai.deepseek.consent.note", locale: locale))
                .tint(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let document = LegalDocument(linkURL: url) else { return .systemAction }
            presentedLegalDocument = document
            return .handled
        })
        .lightConsentSheet()
        .legalDocumentSheet($presentedLegalDocument)
        // 让弹层自成容器：按钮保留各自的标识，不被弹层这一层的标识盖掉
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai-deepseek-consent-sheet")
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
