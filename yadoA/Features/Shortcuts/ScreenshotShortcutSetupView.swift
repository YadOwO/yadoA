import SwiftUI

/// 截图记账引导页：先选拿不准时要不要交给 AI，再用一张示意图和四步卡片说明如何添加快捷指令、绑定轻点背面、开启通知。
///
/// 记好的结果只用通知横幅提示，所以开通知单独一步，先说清楚没开就收不到、只能在快捷指令的提示框里点「完成」。
/// 功能还是 Beta 版。都先在手机上认，拿不准的交给 AI（扣点数）还是问用户，用一个开关选，在步骤前面先说清楚。
///
/// 截图记账是会员功能，不是会员的每台设备能先免费记成 10 张（`ScreenshotFreeTrial`）：谁都能进来看，非会员标题旁贴「会员」小标，
/// 「立即添加」照样能点，下面写还能免费试几次；次数用完后按钮换成「开通会员后添加」，点了打开会员页，开通后再换回来。
/// 开着「拿不准时交给 AI」、还没同意「AI 记账说明」的，点「立即添加」时先弹出说明，免得第一次敲背面才被拦下；不同意也照样能添加。
/// 真正拦的是后台：不是会员、免费次数也用完时截图不记（见 `ScreenshotAutoBookkeeper`），官网教程页的模板链接、会员到期后留在手机里的快捷指令都绕不过去。
/// 头图下面有「看教学视频」，在 App 内打开官网的教学页。
struct ScreenshotShortcutSetupView: View {
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    /// 当前账号的 AI 点数，用来写明交给 AI 的每张扣几点、余额还够几张；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var points: AIPointsStore?
    /// 会员状态；没注入时（预览）按会员处理，不锁。
    @Environment(MembershipStore.self) private var membership: MembershipStore?
    /// 不是会员的免费次数；和后台截图记账是同一份，在后台记完这里的数字也跟着变。
    private let freeTrial = ScreenshotFreeTrial.shared
    /// 登录状态；没登录时不提前问「AI 记账说明」。预览中没有注入时为 nil。
    @Environment(AuthStore.self) private var authStore: AuthStore?
    /// 是否正弹着「AI 记账说明」（点第一步的「立即添加」、还没同意时）。
    @State private var isConsentPresented = false
    /// 是否打开会员页（非会员点第一步的按钮时）。
    @State private var isPresentingMembership = false
    @State private var cannotOpenShortcuts = false
    @AppStorage(ScreenshotRecognitionMode.storageKey) private var recognitionMode = ScreenshotRecognitionMode.defaultMode
    /// 用户写给 AI 的补充，开关下面那一行显示开头几个字。
    @AppStorage(ScreenshotAINote.storageKey) private var aiNote = ""
    /// 现在能不能弹通知横幅；还没查到时为 nil。页面出现和回到前台时现查，不缓存。
    @State private var canShowBanner: Bool?
    /// 是否在 App 内打开官网的教学页。
    @State private var showsTutorial = false

    /// 官网上的截图记账教学页（yado_run `/works/yadoa/screenshot/`），放着教学视频。
    ///
    /// 中文界面打开中文页，其他语言打开英文页，规则和 `LegalDocument.url(locale:)` 一样；网站那边约定不改这个路径。
    ///
    /// - Parameter locale: App 当前的语言环境。
    /// - Returns: 对应语言的教学页地址。
    static func tutorialURL(locale: Locale) -> URL {
        let isChinese = locale.language.languageCode == .chinese
        return LegalDocument.baseURL.appending(path: (isChinese ? "zh/" : "") + "works/yadoa/screenshot/")
    }

    /// 系统设置中到达「轻点两下」的逐级路径，按顺序展示为面包屑。
    ///
    /// 苹果没有直达「轻点背面」的公开链接，私有的设置链接会被审核拒，所以只给路径和搜索提示，不放「打开系统设置」按钮：
    /// 公开接口（`AccessibilitySettings.Feature`，查过 iOS 27.2 SDK）最近只到「辅助触控」，还得返回一层到「触控」，用户会觉得跳错了。
    private static var backTapPathKeys: [String] {
        [
            "shortcut.screenshot.setup.path.settings",
            accessibilityKey,
            "shortcut.screenshot.setup.path.touch",
            "shortcut.screenshot.setup.path.back_tap",
            "shortcut.screenshot.setup.path.double_tap"
        ]
    }

    /// 「辅助功能」的叫法：简体中文从 iOS 27 起改叫「无障碍」（模拟器 26.5 和 27.2 的设置对照过），按系统版本取；
    /// 繁体中文、英文没改。
    private static var accessibilityKey: String {
        if #available(iOS 27, *) {
            return "shortcut.screenshot.setup.path.accessibility.ios27"
        }
        return "shortcut.screenshot.setup.path.accessibility"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                hero
                modePicker
                steps
                privacyNote

                #if DEBUG
                if ScreenshotShortcutUITestFixture.isEnabled {
                    Button("UITest screenshot") {
                        Task { await ScreenshotShortcutUITestFixture.invoke() }
                    }
                    .accessibilityIdentifier("screenshot-shortcut-test-invoke")
                }
                #endif
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .paperPage()
        .navigationTitle(text("shortcut.screenshot.title"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(text("shortcut.screenshot.setup.open_failed"), isPresented: $cannotOpenShortcuts) {
            Button(text("common.done"), role: .cancel) { }
        }
        .sheet(isPresented: $showsTutorial) {
            InAppSafariView(url: Self.tutorialURL(locale: locale))
                .ignoresSafeArea()
        }
        .membershipSheet(isPresented: $isPresentingMembership)
        // 同意、不同意或向下滑关掉，都接着去添加快捷指令：不同意的也能关掉开关，只在手机上认
        .sheet(isPresented: $isConsentPresented, onDismiss: openShortcutTemplate) {
            AIProcessingConsentSheet(
                includesDeepSeek: true,
                offersImprove: true,
                onAccept: { isConsentPresented = false },
                onDecline: { isConsentPresented = false }
            )
        }
        .task { await refreshNotificationState() }
        // 自己找到了截图记账，升级后的截图记账介绍就不用再弹了
        .onAppear { ScreenshotIntroNotice.markSeen() }
        // 每张扣几点由服务端定、随时可能调整，每次打开都重新查
        .task { await points?.refresh() }
        // 从系统设置开完通知回来时刷新
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await refreshNotificationState() }
        }
    }

    // MARK: - 头图

    /// 一句话说明功能价值，配合示意图让用户不读步骤也能理解效果。
    private var hero: some View {
        VStack(spacing: 18) {
            ScreenshotShortcutIllustration()

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    ScreenshotBetaBadge(title: text("shortcut.screenshot.beta"))
                    if !isMember {
                        MembershipBadge()
                    }
                }
                Text(text("shortcut.screenshot.setup.hero.title"))
                    .font(.system(.title2, design: .serif, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(text("shortcut.screenshot.setup.hero.subtitle"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            tutorialButton
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    /// 「看教学视频」：在 App 内打开官网的教学页，那里有一分钟的演示和设置视频。
    private var tutorialButton: some View {
        Button {
            showsTutorial = true
        } label: {
            Label(text("shortcut.screenshot.setup.tutorial"), systemImage: "play.circle")
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .accessibilityIdentifier("screenshot-shortcut-tutorial")
    }

    // MARK: - 识别方式

    /// 先说明手机自己先认，再放一个开关「拿不准时交给 AI」，下面一句 Beta 提示。
    ///
    /// 拨动马上存进偏好设置，下次轻点背面就按新的来，不用重新添加快捷指令。
    /// 开着时下面多一行「给 AI 的补充」；关着时补充不起作用，写过的说明一句。
    private var modePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text("shortcut.screenshot.mode.title"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                modeRow(
                    systemImage: "iphone",
                    title: "shortcut.screenshot.local.title",
                    detail: sendsEveryScreenshot ? "shortcut.screenshot.local.detail.note" : "shortcut.screenshot.local.detail"
                )
                .accessibilityElement(children: .combine)
                Divider()
                    .padding(.leading, 50)
                fallbackRow
                if usesAI {
                    Divider()
                        .padding(.leading, 50)
                    aiNoteRow
                }
            }
            .background {
                HandDrawnBox(cornerRadius: 18, seed: 57)
                    .stroke(
                        Color.primary.opacity(0.85),
                        style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
                    )
            }

            Label(text("shortcut.screenshot.setup.beta"), systemImage: "testtube.2")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 拿不准时是不是交给 AI。
    private var usesAI: Bool { recognitionMode == .ai }

    /// 写了「给 AI 的补充」时每张都交给 AI，手机不再自己先认，说明和隐私那句都要换。
    private var sendsEveryScreenshot: Bool { usesAI && !aiNote.isEmpty }

    /// 截图去哪里的那一句。
    private var privacyKey: String {
        if !usesAI { return "shortcut.screenshot.privacy.on_device" }
        return sendsEveryScreenshot ? "shortcut.screenshot.privacy.note" : "shortcut.screenshot.privacy"
    }

    /// 「拿不准时交给 AI」开关：说明跟着开关变，开着时写每张扣几点。
    private var fallbackRow: some View {
        Toggle(isOn: Binding(get: { usesAI }, set: { recognitionMode = $0 ? .ai : .onDevice })) {
            VStack(alignment: .leading, spacing: 4) {
                modeRow(
                    systemImage: "sparkles",
                    title: "shortcut.screenshot.fallback.title",
                    detail: usesAI ? "shortcut.screenshot.fallback.on" : "shortcut.screenshot.fallback.off",
                    isInset: false
                )
                if usesAI, let line = aiPointsLine {
                    Text(line)
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 38)
                        .accessibilityIdentifier("screenshot-mode-ai-points")
                }
                if !usesAI, !aiNote.isEmpty {
                    Text(text("shortcut.screenshot.fallback.note_unused"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 38)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .accessibilityIdentifier("screenshot-ai-fallback")
    }

    /// 一行说明：左边图标，标题下面一句话。
    ///
    /// - Parameters:
    ///   - systemImage: 图标。
    ///   - title: 标题的文案 key。
    ///   - detail: 说明的文案 key。
    ///   - isInset: 要不要自带四周留白；放进开关里时由开关留。
    private func modeRow(systemImage: String, title: String, detail: String, isInset: Bool = true) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.body)
                .foregroundStyle(.primary)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(text(title))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(text(detail))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, isInset ? 12 : 0)
        .padding(.vertical, isInset ? 14 : 0)
    }

    /// 「给 AI 的补充」：点进去写自己的记法，右边显示写了什么，没写时是「没写」。
    private var aiNoteRow: some View {
        let summary = ScreenshotAINote.summary(aiNote, locale: locale)
        return NavigationLink {
            ScreenshotAINoteView()
        } label: {
            HStack(spacing: 10) {
                Text(text("shortcut.screenshot.ai_note.title"))
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Text(summary.isEmpty ? text("shortcut.screenshot.ai_note.empty") : summary)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .font(.subheadline)
            .padding(.leading, 50)
            .padding(.trailing, 14)
            .padding(.vertical, 14)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("screenshot-ai-note")
    }

    /// 交给 AI 扣的点数，例如「交给 AI 的每张扣 1 点 · 余额够 120 张」；余额不够一张时后半句用账本红。
    ///
    /// 每张扣几点由服务端单独定（`AIPointsStore.pointsPerScreenshot`），和用户选的模型无关。
    /// 没登录、还没取到档位列表时为 nil，只留上面的文字说明；还没取到余额时只写每张扣几点。
    private var aiPointsLine: AttributedString? {
        guard let points, let pointsPerScreenshot = points.pointsPerScreenshot else { return nil }
        var line = AttributedString(AccountLocalization.formatted(
            "shortcut.screenshot.mode.ai.points",
            value: pointsPerScreenshot.formatted(.number.locale(locale)),
            locale: locale
        ))
        guard let balance = points.balance, pointsPerScreenshot > 0 else { return line }
        let left = max(balance, 0) / pointsPerScreenshot
        line += AttributedString(" · ")
        if left > 0 {
            line += AttributedString(AccountLocalization.formatted(
                "shortcut.screenshot.mode.ai.left",
                value: left.formatted(.number.locale(locale)),
                locale: locale
            ))
        } else {
            var warning = AttributedString(text("shortcut.screenshot.mode.ai.left.none"))
            warning.swiftUI.foregroundColor = Color(.ledgerRed)
            line += warning
        }
        return line
    }

    // MARK: - 步骤

    /// 四步放在同一张卡片内，用左侧序号和连线表达先后顺序。
    private var steps: some View {
        VStack(spacing: 0) {
            ScreenshotShortcutStep(
                number: 1,
                title: text("shortcut.screenshot.setup.create"),
                detail: text("shortcut.screenshot.setup.create.detail")
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    addShortcutButton
                    if let freeTrialLine {
                        Label(freeTrialLine, systemImage: "gift")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("screenshot-shortcut-free-trial")
                    }
                }
            }

            ScreenshotShortcutStep(
                number: 2,
                title: text("shortcut.screenshot.setup.back_tap"),
                detail: text("shortcut.screenshot.setup.back_tap.detail")
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    backTapPath
                    // 最常见的两种设错：绑成了系统自带的「截屏」，或者第一步没加就来这里找
                    Label(text("shortcut.screenshot.setup.back_tap.pitfall"), systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("screenshot-shortcut-pitfall")
                    Label(text("shortcut.screenshot.setup.action_button"), systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ScreenshotShortcutStep(
                number: 3,
                title: text("shortcut.screenshot.setup.notify"),
                detail: text("shortcut.screenshot.setup.notify.detail")
            ) {
                notificationStatus
            }

            ScreenshotShortcutStep(
                number: 4,
                title: text("shortcut.screenshot.setup.use"),
                detail: text("shortcut.screenshot.setup.use.detail"),
                isLast: true
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    Label(text("shortcut.screenshot.setup.use.buttons"), systemImage: "exclamationmark.circle")
                        .fixedSize(horizontal: false, vertical: true)
                    Label(text("shortcut.screenshot.setup.use.note"), systemImage: "info.circle")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .background {
            HandDrawnBox(cornerRadius: 22, seed: 101)
                .stroke(
                    Color.primary.opacity(0.85),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                )
        }
    }

    /// 当前用户是不是会员；没注入会员状态时（预览）按会员处理。
    private var isMember: Bool {
        membership?.isMember ?? true
    }

    /// 截图记账对当前用户是否锁着：不是会员，免费次数也用完了。
    private var isLocked: Bool {
        !isMember && freeTrial.remaining == 0
    }

    /// 「立即添加」下面那一行：能先免费试几次、还剩几次，或已经用完；会员不显示。
    private var freeTrialLine: String? {
        guard !isMember else { return nil }
        guard freeTrial.remaining > 0 else { return text("shortcut.screenshot.setup.trial.used_up") }
        return AccountLocalization.formatted(
            freeTrial.isUntouched ? "shortcut.screenshot.setup.trial.first" : "shortcut.screenshot.setup.trial.left",
            value: freeTrial.remaining.formatted(.number.locale(locale)),
            locale: locale
        )
    }

    /// 打开已发布的预设模板；不是会员、免费次数也用完时换成「开通会员后添加」，点了打开会员页。
    /// 新系统显示玻璃效果，iOS 18 保留原生实色按钮。
    @ViewBuilder
    private var addShortcutButton: some View {
        let isLocked = isLocked
        let button = Button {
            if isLocked {
                isPresentingMembership = true
                return
            }
            if Self.asksConsentBeforeAdding(
                mode: recognitionMode,
                isSignedIn: authStore?.isAuthenticated ?? false,
                isConsented: points?.isAIProcessingConsented ?? true
            ) {
                isConsentPresented = true
            } else {
                openShortcutTemplate()
            }
        } label: {
            Label(
                text(isLocked ? "shortcut.screenshot.setup.open.member" : "shortcut.screenshot.setup.open"),
                systemImage: isLocked ? "lock.fill" : "plus.circle.fill"
            )
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .onAccentForeground()
        }
        .controlSize(.large)
        .accessibilityIdentifier(isLocked ? "screenshot-shortcut-membership" : "screenshot-shortcut-create")

        if #available(iOS 26, *) {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.borderedProminent)
        }
    }

    /// 打开快捷指令的添加页；打不开时弹窗说明。
    private func openShortcutTemplate() {
        openURL(AuthConfig.screenshotShortcutTemplateURL(for: locale)) { accepted in
            cannotOpenShortcuts = !accepted
        }
    }

    /// 点「立即添加」时要不要先弹「AI 记账说明」。
    ///
    /// 不交给 AI 的不问。没登录的也不问：同意按账号记，登录后还得再同意一次，等登录后第一次截图时再问。
    ///
    /// - Parameters:
    ///   - mode: 拿不准时交给 AI 还是问用户。
    ///   - isSignedIn: 是否已登录。
    ///   - isConsented: 当前账号是否已同意「AI 记账说明」。
    /// - Returns: 要先弹说明时为 true。
    static func asksConsentBeforeAdding(
        mode: ScreenshotRecognitionMode,
        isSignedIn: Bool,
        isConsented: Bool
    ) -> Bool {
        mode == .ai && isSignedIn && !isConsented
    }

    /// 通知开没开：开了一行绿字「通知已开启」；没开时红字「通知还没开」，下面给「开启通知」按钮。
    @ViewBuilder
    private var notificationStatus: some View {
        switch canShowBanner {
        case .some(true):
            Label(text("shortcut.screenshot.setup.notification.on"), systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(.ledgerGreen))
                .accessibilityIdentifier("screenshot-shortcut-notifications-on")
        case .some(false):
            VStack(alignment: .leading, spacing: 8) {
                Label(text("shortcut.screenshot.setup.notification.off"), systemImage: "bell.slash.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.ledgerRed))
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Task { await enableNotifications() }
                } label: {
                    Label(text("shortcut.screenshot.setup.notification.enable"), systemImage: "bell")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("screenshot-shortcut-enable-notifications")
            }
        case .none:
            EmptyView()
        }
    }

    /// 现查一次能不能弹通知横幅。
    private func refreshNotificationState() async {
        canShowBanner = await SystemPermission.canShowNotificationBanner()
    }

    /// 点「开启通知」：没问过的就地弹系统窗，拒绝过的去系统设置；允许了但横幅关着的也去系统设置打开横幅。
    private func enableNotifications() async {
        if await SystemPermission.requestNotificationAccessOrOpenSettings(),
           await !SystemPermission.canShowNotificationBanner() {
            SystemPermission.openAppSettings()
        }
        await refreshNotificationState()
    }

    /// 系统设置路径的面包屑；空间不足时自动换行，朗读时合并为一句。
    private var backTapPath: some View {
        let names = Self.backTapPathKeys.map(text)
        return LedgerFlowLayout(spacing: 6) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                HStack(spacing: 6) {
                    Text(name)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
                    if index < names.count - 1 {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(names.formatted(.list(type: .and, width: .narrow).locale(locale)))
    }

    // MARK: - 隐私

    /// 截图涉及支付信息，在页面底部用一句话交代图片去向：拿不准时发给 AI，或一直不出手机。
    private var privacyNote: some View {
        Label(
            text(privacyKey),
            systemImage: "lock.fill"
        )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
    }

    /// 说明文案与快捷指令动作名称使用同一份原生本地化资源。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 标题上方的「Beta」小标签：手绘细框、灰字，和引导页示例数据的标签一个样子。
/// 截图记账设置页和首次引导里截图记账那一页共用。
struct ScreenshotBetaBadge: View {
    /// 标签文字。
    let title: String

    var body: some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .overlay {
                HandDrawnBox(cornerRadius: 6, seed: 7)
                    .stroke(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            }
    }
}

/// 引导页的单个步骤：左侧序号与连线，右侧标题、一句说明和该步骤的操作或提示。
private struct ScreenshotShortcutStep<Accessory: View>: View {
    /// 步骤序号，从 1 开始。
    let number: Int
    /// 步骤标题，保持为一个短语。
    let title: String
    /// 步骤说明，保持为一句话。
    let detail: String
    /// 最后一步不再绘制向下的连线和底部间距。
    var isLast = false
    /// 该步骤的操作按钮或补充提示。
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 6) {
                Text(number, format: .number)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color(.onAccent))
                    .frame(width: 28, height: 28)
                    .background(Color.accentColor, in: .circle)
                    .accessibilityHidden(true)
                if !isLast {
                    Capsule()
                        .fill(Color(uiColor: .separator))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                accessory
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 3)
            .padding(.bottom, isLast ? 0 : 24)
        }
    }
}

/// 头部示意图：轻点手机背面后，截图进入 yadoA 的记账表单。
///
/// 全部用系统语义色绘制且不含文字，因此无需为语言和深浅色分别准备图片。
private struct ScreenshotShortcutIllustration: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 驱动轻点涟漪的循环动画；开启「减弱动态效果」时保持静止。
    @State private var isPulsing = false

    var body: some View {
        HStack(spacing: 16) {
            phoneBack
            Image(systemName: "arrow.right")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.tertiary)
            phoneFront
        }
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 28))
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
                isPulsing = true
            }
        }
    }

    /// 手机背面：左上角摄像头模组，中部为轻点位置和两圈涟漪（对应轻点两下）。
    private var phoneBack: some View {
        phoneBody(fill: Color(uiColor: .secondarySystemGroupedBackground)) {
            ZStack {
                ripple(delay: 0)
                ripple(delay: 0.3)
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(Color(uiColor: .tertiarySystemFill))
                    .frame(width: 30, height: 30)
                    .overlay {
                        Circle()
                            .fill(Color(uiColor: .systemFill))
                            .frame(width: 14, height: 14)
                    }
                    .padding(9)
            }
        }
    }

    /// 手机正面：截图缩略图、金额和保存按钮的抽象版记账表单。
    private var phoneFront: some View {
        phoneBody(fill: Color(uiColor: .secondarySystemGroupedBackground)) {
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(uiColor: .tertiarySystemFill))
                    .frame(height: 44)
                    .overlay {
                        Image(systemName: "photo")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                    }
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 46, height: 9)
                Capsule()
                    .fill(Color(uiColor: .systemFill))
                    .frame(height: 6)
                Capsule()
                    .fill(Color(uiColor: .systemFill))
                    .frame(width: 40, height: 6)
                Spacer(minLength: 0)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(height: 20)
                    .overlay {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color(.onAccent))
                    }
            }
            .padding(10)
        }
    }

    /// 两台示意手机共用的圆角机身。
    private func phoneBody<Content: View>(
        fill: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(width: 88, height: 156)
            .background(fill, in: .rect(cornerRadius: 22))
            .overlay {
                RoundedRectangle(cornerRadius: 22)
                    .strokeBorder(Color(uiColor: .separator), lineWidth: 1.5)
            }
    }

    /// 从轻点位置向外扩散并淡出的一圈涟漪。
    private func ripple(delay: Double) -> some View {
        Circle()
            .stroke(Color.accentColor, lineWidth: 2)
            .frame(width: 44, height: 44)
            .scaleEffect(isPulsing ? 1.7 : 0.7)
            .opacity(isPulsing ? 0 : 0.8)
            .animation(
                reduceMotion ? nil : .easeOut(duration: 1.4).repeatForever(autoreverses: false).delay(delay),
                value: isPulsing
            )
    }
}

#Preview {
    NavigationStack { ScreenshotShortcutSetupView() }
}
