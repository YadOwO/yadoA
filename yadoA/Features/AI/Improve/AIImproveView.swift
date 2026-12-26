import SwiftUI

/// 「我的 › AI 点数 › 帮忙改进 AI」：和同意卡上同一个开关，下面说清留什么、谁看、存哪里、存多久、怎么撤回。
///
/// 默认关，按账号记在本机，由根部注入的 `AIFeedbackStore` 读写；打开送的点数由 `AIPointsStore` 领，每个账号只送一次。
struct AIImproveView: View {
    @Environment(\.locale) private var locale
    /// 赞踩和「帮忙改进 AI」；预览中没有注入时为 nil。
    @Environment(AIFeedbackStore.self) private var feedback: AIFeedbackStore?
    /// 当前账号的 AI 点数；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var points: AIPointsStore?
    /// 登录时定下的服务器地区（`ServerRegion` 的原始值）；内容存在哪里按它写。
    @AppStorage(ServerRegion.storageKey) private var storedServerRegion: String?

    /// 打开时能送几点；进页面时定下，领到以后数字还留在行尾，不会突然消失。
    @State private var giftPoints: Int?

    /// 送点到账、关掉开关时的轻提示。
    @State private var toast: AppToast?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let feedback {
                    AIImproveSwitch(
                        isOn: Binding(
                            get: { feedback.isImproveEnabled },
                            set: { setEnabled($0, feedback: feedback) }
                        ),
                        points: giftPoints
                    )
                }
                VStack(alignment: .leading, spacing: 14) {
                    // 按用户最关心的先后排：留什么、遮什么、谁看、存哪里、怎么撤回
                    noteRow("ai.improve.note.what", symbol: "text.bubble")
                    noteRow("ai.improve.note.masked", symbol: "eye.slash")
                    noteRow("ai.improve.note.reader", symbol: "sparkles")
                    noteRow(regionStorageKey, symbol: "server.rack")
                    noteRow("ai.improve.note.withdraw", symbol: "arrow.uturn.backward")
                }
                .padding(.horizontal, 6)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        // 宽屏（iPad、iPhone Duo 两栏的右栏）居中排成阅读宽度，不铺满整栏
        .readableContentWidth()
        .paperPage()
        .navigationTitle(text("ai.improve.title"))
        .navigationBarTitleDisplayMode(.inline)
        .appToast($toast)
        .task {
            await points?.refreshImproveGift()
            giftPoints = points?.improveGiftPoints
            // 上次打开时没联上网、点数没领到：补领
            if feedback?.isImproveEnabled == true, giftPoints != nil { await claimGift() }
        }
    }

    /// 存在哪里、交给谁整理，按服务器地区写。
    private var regionStorageKey: String {
        ServerRegion.stored(rawValue: storedServerRegion).aiImproveStorageLocalizationKey
    }

    /// 一条说明：图标列对齐，文字可换行。
    private func noteRow(_ key: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(text(key))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// 打开或关掉：打开时领赠点，关掉时说一声交过的句子会一起删。
    private func setEnabled(_ isEnabled: Bool, feedback: AIFeedbackStore) {
        feedback.setImproveEnabled(isEnabled)
        if isEnabled {
            Task { await claimGift() }
        } else {
            toast = .info(text("ai.improve.toast.off"))
        }
    }

    /// 领赠点；到账时弹一句，早就领过、没联上网时不弹。
    private func claimGift() async {
        guard let claimed = await points?.claimImproveGift(), claimed > 0 else { return }
        toast = .success(AccountLocalization.formatted("ai.improve.toast.gift", value: String(claimed), locale: locale))
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

#Preview {
    NavigationStack { AIImproveView() }
}
