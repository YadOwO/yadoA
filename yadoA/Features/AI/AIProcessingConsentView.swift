import SwiftUI

/// “AI 记账说明”的正文：发出哪些内容、发给谁、语音怎么处理、用途和保存时间，共四段。
///
/// 首次使用 AI 时的弹层（`AIProcessingConsentSheet`）和“我的 › AI 点数 › AI 记账说明”页（`AIProcessingConsentView`）共用。
/// “发给谁”一段按服务器地区写处理地点（已登录是登录时定下的，未登录试用时是试用所在的），并链到第三方信息共享清单，点链接在 App 内打开。
struct AIProcessingConsentDetails: View {
    @Environment(\.locale) private var locale
    /// 全局登录状态；仅用于结合服务器地区判断是否展示大陆算法备案号，预览未注入时为 nil。
    @Environment(AuthStore.self) private var authStore: AuthStore?
    /// 登录时定下的服务器地区（`ServerRegion` 的原始值）；未登录时没存，回到默认。
    @AppStorage(ServerRegion.storageKey) private var storedServerRegion: String?
    /// 正在 App 内打开的法律文档（点了“发给谁”里的共享清单链接）。
    @State private var presentedLegalDocument: LegalDocument?

    /// 指定按哪套服务器写“发给谁”；未登录试用时传试用所在的地区（`GuestAITrialStore.region`），为 nil 时用登录时定下的。
    var serverRegion: ServerRegion?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            section(symbol: "text.bubble", title: "ai.consent.data.title", body: "ai.consent.data.body")
            recipientSection
            section(symbol: "waveform", title: "ai.consent.speech.title", body: "ai.consent.speech.body")
            section(symbol: "clock.arrow.circlepath", title: "ai.consent.purpose.title", body: "ai.consent.purpose.body")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .legalDocumentSheet($presentedLegalDocument)
    }

    /// “发给谁”：正文带第三方信息共享清单的链接，点链接在 App 内打开，不交给系统；大陆地区补充展示大模型与算法备案号。
    private var recipientSection: some View {
        let key = (serverRegion ?? ServerRegion.stored(rawValue: storedServerRegion)).aiConsentRecipientLocalizationKey
        return VStack(alignment: .leading, spacing: 8) {
            section(
                symbol: "server.rack",
                title: "ai.consent.recipient.title",
                body: Text(LegalDocument.linkedText(key, locale: locale))
            )
            .tint(Color.primary)
            .environment(\.openURL, OpenURLAction { url in
                guard let document = LegalDocument(linkURL: url) else { return .systemAction }
                presentedLegalDocument = document
                return .handled
            })

            // 左缩进 42pt（图标 28pt + 间距 14pt）与正文左对齐；独立在 section 外，避免被 .combine 吞掉无障碍标识
            AIAlgorithmFilingNotice(
                isSignedIn: authStore?.isAuthenticated ?? false,
                explicitServerRegion: serverRegion,
                font: .footnote,
                alignment: .leading,
                accessibilityIdentifier: "ai-consent-algorithm-filing"
            )
            .padding(.leading, 42)
        }
    }

    /// 一段纯文字说明：图标、小标题和正文。
    ///
    /// - Parameters:
    ///   - symbol: SF Symbols 图标名。
    ///   - title: 小标题的本地化 key。
    ///   - body: 正文的本地化 key。
    private func section(symbol: String, title: String, body: String) -> some View {
        section(symbol: symbol, title: title, body: Text(AccountLocalization.string(body, locale: locale)))
    }

    /// 一段说明：图标、小标题和已经排好的正文。
    ///
    /// - Parameters:
    ///   - symbol: SF Symbols 图标名。
    ///   - title: 小标题的本地化 key。
    ///   - body: 正文。
    private func section(symbol: String, title: String, body: Text) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(AccountLocalization.string(title, locale: locale))
                    .font(.headline)
                    .foregroundStyle(.primary)
                body
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 首次使用 AI 记账前弹出的小卡：一两句话说清会发出什么、发给谁，用户同意后才发请求。
///
/// 贴底的小弹层，高度随内容；四段完整说明放在「详细说明」后面，点开是同一份 `AIProcessingConsentDetails`。
/// 点“同意并继续”先把同意写进 `AIPointsStore`，再通知调用方；点“暂不使用”或向下滑关掉都等同于不同意。
/// 弹层只继承挂载点外面的环境，读不到根导航环境里的语音状态，所以语音状态显式传入。
/// 导入账单这类不经过语音状态的入口用 `init(guestTrial:titleKey:messageKey:includesDeepSeek:onAccept:onDecline:)`，自己处理同意或不同意，
/// 小卡正文换成那个入口自己的说法（发出去的东西不一样）。
struct AIProcessingConsentSheet: View {
    @Environment(\.locale) private var locale
    /// 当前账号的 AI 点数；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var points: AIPointsStore?
    /// 全局登录状态；未登录时多写一句免费试用的次数。预览中没有注入时为 nil，按已登录处理。
    @Environment(AuthStore.self) private var authStore: AuthStore?
    /// 赞踩和「帮忙改进 AI」；预览中没有注入时为 nil，不显示那个开关。
    @Environment(AIFeedbackStore.self) private var feedback: AIFeedbackStore?
    /// 登录时定下的服务器地区（`ServerRegion` 的原始值）；未登录时没存，回到默认。
    @AppStorage(ServerRegion.storageKey) private var storedServerRegion: String?

    /// 未登录时的免费试用：写试用次数和处理地点。不支持未登录试用的入口（导入账单）为 nil。
    private let guestTrial: GuestAITrialStore?

    /// 小卡标题的文案 key。
    private let titleKey: String

    /// 小卡正文的文案 key；正文里有一个 `%@`，填「发给谁」。
    private let messageKey: String

    /// 同意后内容会不会按所选模型发给 DeepSeek；会的入口（AI 记账）在大陆把它一起写明、一次问清。
    private let includesDeepSeek: Bool

    /// 卡上要不要放「帮忙改进 AI」的开关：只有 AI 记账放，导入账单不收这些。
    private let offersImprove: Bool

    /// 点了“同意并继续”，同意已写进 `AIPointsStore`。
    private let onAccept: () -> Void

    /// 点了“暂不使用”。
    private let onDecline: () -> Void

    /// 语音记账、AI 对话用：同意或不同意交给与麦克风、会话卡片共享的语音状态。
    ///
    /// - Parameter voice: 语音状态。
    init(voice: VoiceBookkeepingState) {
        self.init(
            guestTrial: voice.guestTrial,
            includesDeepSeek: true,
            offersImprove: true,
            onAccept: { voice.acceptAIConsent() },
            onDecline: { voice.declineAIConsent() }
        )
    }

    /// 其他要把内容发给 AI 的入口用：调用方自己处理同意或不同意。
    ///
    /// - Parameters:
    ///   - guestTrial: 未登录时的免费试用；入口只给登录用户用时传 nil。
    ///   - titleKey: 小卡标题的文案 key。
    ///   - messageKey: 小卡正文的文案 key，正文里一个 `%@` 填「发给谁」。
    ///   - includesDeepSeek: 这个入口会不会按所选模型把内容发给 DeepSeek；导入账单固定用默认的服务商，传 false。
    ///   - offersImprove: 卡上要不要放「帮忙改进 AI」的开关；只有 AI 记账传 true。
    ///   - onAccept: 点了“同意并继续”（同意已写进 `AIPointsStore`）。
    ///   - onDecline: 点了“暂不使用”。
    init(
        guestTrial: GuestAITrialStore? = nil,
        titleKey: String = "ai.consent.prompt.title",
        messageKey: String = "ai.consent.prompt.message",
        includesDeepSeek: Bool = false,
        offersImprove: Bool = false,
        onAccept: @escaping () -> Void,
        onDecline: @escaping () -> Void
    ) {
        self.guestTrial = guestTrial
        self.titleKey = titleKey
        self.messageKey = messageKey
        self.includesDeepSeek = includesDeepSeek
        self.offersImprove = offersImprove
        self.onAccept = onAccept
        self.onDecline = onDecline
    }

    /// 完整说明是否打开着。
    @State private var isDetailsPresented = false

    /// 「帮忙改进 AI」是否选上；默认不选，点「同意并继续」才生效，点「暂不使用」就当没选过。
    @State private var isImproveOn = false

    /// 是否是未登录试用时弹出的说明。
    private var isGuest: Bool {
        authStore?.isAuthenticated == false
    }

    /// 这次按哪套服务器说「发给谁」：未登录试用时和同意记录用同一个地区，没接上时（预览）用传入的试用所在的地区；
    /// 登录了用登录时定下的。
    private var serverRegion: ServerRegion {
        if isGuest, let guestTrial { return points?.guestServerRegion() ?? guestTrial.region }
        return ServerRegion.stored(rawValue: storedServerRegion)
    }

    /// 「详细说明」指定的服务器地区：有试用的未登录用户和小卡一致，其他情况为 nil（用登录时定下的）。
    private var detailsServerRegion: ServerRegion? {
        isGuest && guestTrial != nil ? serverRegion : nil
    }

    /// 要不要在这张卡上写明 DeepSeek：只有大陆会直接发给它；没登录用不了会员专属的模型，登录后还会再问，先不提。
    private var mentionsDeepSeek: Bool {
        includesDeepSeek && !isGuest && serverRegion == .mainland
    }

    /// 要不要显示「帮忙改进 AI」：没登录时没有账号可记、也没处送点，不显示。
    private var showsImprove: Bool {
        offersImprove && !isGuest && feedback != nil
    }

    /// 小卡正文：发出什么、发给谁（按服务器地区）、只用来记这一笔；下面有「帮忙改进 AI」时换一种说法，免得和它打架。
    private var message: String {
        String(
            format: text(showsImprove ? "ai.consent.prompt.message.improve" : messageKey),
            locale: locale,
            text(
                mentionsDeepSeek
                    ? serverRegion.aiConsentPromptRecipientWithDeepSeekLocalizationKey
                    : serverRegion.aiConsentPromptRecipientLocalizationKey
            )
        )
    }

    var body: some View {
        LightConsentPrompt(
            title: text(titleKey),
            message: Text(message),
            agreeTitle: text("ai.consent.agree"),
            declineTitle: text("ai.consent.decline"),
            agreeIdentifier: "ai-consent-agree",
            declineIdentifier: "ai-consent-decline",
            onAgree: {
                points?.setAIProcessingConsented(true, includingDeepSeek: mentionsDeepSeek)
                if showsImprove, isImproveOn { enableImprove() }
                onAccept()
            },
            onDecline: {
                onDecline()
            }
        ) {
            if isGuest, let guestTrial {
                // 未登录：先说清只能免费试几次，之后要登录芽豆账号
                Text(String(format: text("ai.consent.guestTrial"), locale: locale, guestTrial.limit))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ai-consent-guest-trial")
            }
            if mentionsDeepSeek {
                // DeepSeek 可能拿去改进模型，和别家不一样，要在同意之前说清
                Text(text("ai.consent.prompt.deepseekNote"))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ai-consent-deepseek-note")
            }
            Button {
                isDetailsPresented = true
            } label: {
                Text(text("ai.consent.prompt.details"))
                    .underline()
                    .foregroundStyle(.primary)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ai-consent-details")
            if showsImprove {
                AIImproveSwitch(isOn: $isImproveOn, points: points?.improveGiftPoints)
                    .padding(.top, 6)
            }
        }
        .lightConsentSheet()
        .task {
            if showsImprove { await points?.refreshImproveGift() }
        }
        .sheet(isPresented: $isDetailsPresented) {
            AIProcessingConsentDetailsSheet(serverRegion: detailsServerRegion)
        }
        // 让弹层自成容器：按钮保留各自的标识，不被弹层这一层的标识盖掉
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai-consent-sheet")
    }

    /// 打开「帮忙改进 AI」并领赠点；卡马上就关了，到账时用全局的轻提示说一声。
    private func enableImprove() {
        feedback?.setImproveEnabled(true)
        let points = points
        let locale = locale
        Task {
            guard let claimed = await points?.claimImproveGift(), claimed > 0 else { return }
            AppToastCenter.shared.show(.success(
                AccountLocalization.formatted("ai.improve.toast.gift", value: String(claimed), locale: locale)
            ))
        }
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 从首次使用的小卡里点「详细说明」打开的完整说明：四段说明加一句怎么撤回，右上角关掉回到小卡。
private struct AIProcessingConsentDetailsSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    /// 指定按哪套服务器写“发给谁”，见 `AIProcessingConsentDetails.serverRegion`。
    let serverRegion: ServerRegion?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    AIProcessingConsentDetails(serverRegion: serverRegion)
                    Text(text("ai.consent.footnote"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .paperPage()
            .navigationTitle(text("ai.consent.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Label(text("common.close"), systemImage: "xmark")
                    }
                    .accessibilityIdentifier("ai-consent-details-close")
                }
            }
        }
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// “我的 › AI 点数 › AI 记账说明”：完整说明和一个开关，关掉即撤回同意。
///
/// 同意状态按账号保存在本机，由根部注入的 `AIPointsStore` 读写；撤回后再使用 AI 时会重新弹出说明。
struct AIProcessingConsentView: View {
    @Environment(\.locale) private var locale
    /// 当前账号的 AI 点数；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var points: AIPointsStore?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                AIProcessingConsentDetails()
                    .padding(.horizontal, 20)

                if let points {
                    ProfileSettingsSection(nil, seed: "ai.processingConsent") {
                        Toggle(isOn: Binding(
                            get: { points.isAIProcessingConsented },
                            // 上面的说明已写明选 DeepSeek 时会发给谁
                            set: { points.setAIProcessingConsented($0, includingDeepSeek: true) }
                        )) {
                            Label(text("ai.processingConsent.toggle"), systemImage: "checkmark.shield")
                                .labelStyle(ProfileSettingsLabelStyle())
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                        .accessibilityIdentifier("ai-processing-consent-toggle")
                    }
                }

                Text(text("ai.processingConsent.footnote"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .paperPage()
        .navigationTitle(text("ai.consent.title"))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

extension View {
    /// 挂上“AI 记账说明”弹层；向下滑关掉等同于“暂不使用”，弹层完全关掉后再接着做同意后的事。
    ///
    /// 根导航和聊天页各挂一份：聊天页是全屏盖住的，根导航那份盖不上去，所以只让最上面一层弹。
    ///
    /// - Parameters:
    ///   - voice: 语音状态。
    ///   - isEnabled: 是否由这一层弹出。
    func aiProcessingConsentSheet(_ voice: VoiceBookkeepingState, isEnabled: Bool) -> some View {
        sheet(
            isPresented: Binding(
                get: { isEnabled && voice.isAIConsentPresented },
                set: { if !$0 { voice.declineAIConsent() } }
            ),
            onDismiss: { voice.finishAIConsent() }
        ) {
            AIProcessingConsentSheet(voice: voice)
        }
    }
}

#Preview("说明弹层") {
    AIProcessingConsentSheet(voice: VoiceBookkeepingState())
}

#Preview("说明页") {
    NavigationStack { AIProcessingConsentView() }
}
