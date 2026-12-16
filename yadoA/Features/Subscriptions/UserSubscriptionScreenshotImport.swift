import PhotosUI
import SwiftUI

extension View {
    /// 订阅页「截图导入」：选好截图后压缩、存到本机，带一句「把截图里的订阅都加进来」发进 AI 对话。
    ///
    /// AI 对话本来就能看图、能建订阅、能撤销，这里只是入口；AI 一次建完、跳过已经记过的、缺价格的一次问齐，
    /// 规则见 `docs/rules/voice-bookkeeping-session-rules.md`。
    /// - Parameter isPresented: 是否打开相册。
    func subscriptionScreenshotImport(isPresented: Binding<Bool>) -> some View {
        modifier(UserSubscriptionScreenshotImport(isPresented: isPresented))
    }
}

/// 订阅页「截图导入」的相册、图片处理和发送。
private struct UserSubscriptionScreenshotImport: ViewModifier {
    @Environment(\.locale) private var locale
    /// 与首页、聊天页共享的语音状态；预览里没有注入时入口不显示，这里也什么都不做。
    @Environment(VoiceBookkeepingState.self) private var voice: VoiceBookkeepingState?

    /// 是否打开相册。
    @Binding var isPresented: Bool

    /// 相册里选中的截图。
    @State private var selection: [PhotosPickerItem] = []

    /// 截图读取或保存失败。
    @State private var isFailed = false

    /// 有截图没读出来时，用读出来的几张备好、等用户点「继续导入」再发出的那句话。
    @State private var partialDraft: VoiceChatDraft?

    /// 正在读取、压缩、保存选中的截图；期间显示转圈，不接受新的一批。
    @State private var isPreparing = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isPreparing {
                    ProgressView()
                        .controlSize(.large)
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityIdentifier("subscription-import-preparing")
                }
            }
            .allowsHitTesting(!isPreparing)
            .photosPicker(
                isPresented: $isPresented,
                selection: $selection,
                maxSelectionCount: VoiceSessionLimits.maxImages,
                matching: .images
            )
            .onChange(of: selection) { _, items in
                guard !items.isEmpty else { return }
                selection = []
                guard !isPreparing else { return }
                // 在起 Task 之前就置位，Task 还没跑时选的下一批也会被忽略
                isPreparing = true
                Task { await send(items) }
            }
            .alert(text("voice.chat.image.failed"), isPresented: $isFailed) {
                Button(text("common.close"), role: .cancel) {}
            }
            .alert(
                text("subscription.import.partial_failed"),
                isPresented: Binding(get: { partialDraft != nil }, set: { if !$0 { partialDraft = nil } }),
                presenting: partialDraft
            ) { draft in
                Button(text("subscription.import.partial_failed.continue")) {
                    AppHaptics.play(.commit)
                    voice?.sendToChat(draft)
                    partialDraft = nil
                }
            }
    }

    /// 读出并压缩截图，存到本机后发进 AI 对话。
    ///
    /// 一张都没读出来时提示失败；只读出来一部分时先提示，用户点「继续导入」后才发送读出来的几张。
    private func send(_ items: [PhotosPickerItem]) async {
        defer { isPreparing = false }
        guard let voice else { return }
        let loaded = await AIChatImageProcessor.loadData(from: items)
        let images = await AIChatImageProcessor.compressedJPEGs(from: loaded).compactMap { $0 }
        guard !images.isEmpty else {
            AppHaptics.play(.error)
            isFailed = true
            return
        }
        let uploads: [VoiceImageUpload]
        do {
            let fileNames = try AIChatImageStore.production.saveAll(images)
            uploads = zip(fileNames, images).map { VoiceImageUpload(fileName: $0, data: $1) }
        } catch {
            AppHaptics.play(.error)
            isFailed = true
            return
        }
        let draft = VoiceChatDraft(text: text("subscription.import.prompt"), images: uploads)
        if images.count < items.count {
            AppHaptics.play(.error)
            partialDraft = draft
            return
        }
        AppHaptics.play(.commit)
        voice.sendToChat(draft)
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
