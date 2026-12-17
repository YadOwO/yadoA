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
            // 线上包没有“帮助改进 AI”，所以不提这个开关
            section(
                symbol: "clock.arrow.circlepath",
                title: "ai.consent.purpose.title",
                body: AuthConfig.isAITraceConsentAvailable ? "ai.consent.purpose.body" : "ai.consent.purpose.bodyWithoutTrace"
            )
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

/// 首次使用 AI 记账前弹出的“AI 记账说明”：讲清哪些内容会发出去，用户同意后才发请求。
///
/// 点“同意并继续”先把同意写进 `AIPointsStore`，再通知调用方；点“暂不使用”或向下滑关掉都等同于不同意。
/// 弹层只继承挂载点外面的环境，读不到根导航环境里的语音状态，所以语音状态显式传入。
/// 导入账单这类不经过语音状态的入口用 `init(guestTrial:onAccept:onDecline:)`，自己处理同意或不同意。
struct AIProcessingConsentSheet: View {
    @Environment(\.locale) private var locale
    /// 当前账号的 AI 点数；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var points: AIPointsStore?
    /// 全局登录状态；未登录时多写一句免费试用的次数。预览中没有注入时为 nil，按已登录处理。
    @Environment(AuthStore.self) private var authStore: AuthStore?

    /// 未登录时的免费试用：写试用次数和处理地点。不支持未登录试用的入口（导入账单）为 nil。
    private let guestTrial: GuestAITrialStore?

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
            onAccept: { voice.acceptAIConsent() },
            onDecline: { voice.declineAIConsent() }
        )
    }

    /// 其他要把内容发给 AI 的入口用：调用方自己处理同意或不同意。
    ///
    /// - Parameters:
    ///   - guestTrial: 未登录时的免费试用；入口只给登录用户用时传 nil。
    ///   - onAccept: 点了“同意并继续”（同意已写进 `AIPointsStore`）。
    ///   - onDecline: 点了“暂不使用”。
    init(
        guestTrial: GuestAITrialStore? = nil,
        onAccept: @escaping () -> Void,
        onDecline: @escaping () -> Void
    ) {
        self.guestTrial = guestTrial
        self.onAccept = onAccept
        self.onDecline = onDecline
    }

    /// 是否是未登录试用时弹出的说明。
    private var isGuest: Bool {
        authStore?.isAuthenticated == false
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // 页首落款：告诉用户是谁在请求同意
                BrandLockup()
                    .padding(.bottom, 4)
                Text(text("ai.consent.title"))
                    .font(.system(.title, design: .serif, weight: .bold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(text("ai.consent.intro"))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if isGuest, let guestTrial {
                    // 未登录：先说清只能免费试几次，之后要登录芽豆账号
                    Text(String(format: text("ai.consent.guestTrial"), locale: locale, guestTrial.limit))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ai-consent-guest-trial")
                }
                AIProcessingConsentDetails(serverRegion: isGuest ? guestTrial?.region : nil)
                Text(text("ai.consent.footnote"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.top, 32)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Button {
                    points?.setAIProcessingConsented(true)
                    onAccept()
                } label: {
                    Text(text("ai.consent.agree"))
                }
                .buttonStyle(OnboardingPrimaryButtonStyle())
                .accessibilityIdentifier("ai-consent-agree")

                Button {
                    onDecline()
                } label: {
                    Text(text("ai.consent.decline"))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ai-consent-decline")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            .padding(.top, 8)
            .background(Color(.paperBackground))
        }
        .paperPage()
        .presentationDetents([.large])
        // 让弹层自成容器：按钮保留各自的标识，不被弹层这一层的标识盖掉
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai-consent-sheet")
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
                            set: { points.setAIProcessingConsented($0) }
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
