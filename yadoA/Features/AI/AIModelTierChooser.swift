import SwiftUI

extension View {
    /// 选模型档位的统一入口：把用户点的档位写进 `picked`，能直接用的马上选中；会员专属的先过关再选中。
    ///
    /// 不是会员时先看 DeepSeek 的功能演示，开通后接着往下走；会员绑在别的芽豆账号上时说明要用哪个账号登录。
    /// 中途关掉就什么都不改，还用原来的模型。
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

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
