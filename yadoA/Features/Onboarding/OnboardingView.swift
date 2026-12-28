import SwiftUI

/// 首次引导：一张纸上，一条墨线自己画下去，依次变成地面、声波、手机、一年的曲线、用户手里的设备；一颗账本红的豆子跟着走。
///
/// 约二十秒，不用操作：到时间自己往下放，轻点快进，按住暂停，一年那一幕可以左右拖；只有最后要点一次按钮进首页。
/// 「说一句」放完后停一下，把语音记账要的同意和系统权限一次问完（见 `OnboardingVoiceAsk`），不用问的人不停。
/// 开着旁白、切换控制或「减弱动态效果」时不自动换幕，由「继续」按钮往下走。
/// 引导不写账本；跳过、登录失败或中途退出，最后都落到能用的首页。
struct OnboardingView: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlOn
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AuthStore.self) private var authStore
    @Environment(SignInPresentation.self) private var signInPresentation
    /// 当前账号（未登录时为本机的未登录试用）同意过「AI 记账说明」没有；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var aiPoints: AIPointsStore?

    /// 引导状态。
    let store: OnboardingStore

    /// 引导结束：正常走完、跳过或重看结束时调用，由外层移除引导。
    let onFinish: () -> Void

    /// 剧本和画面状态。
    @State private var director = OnboardingDirector()

    /// 「说一句」放完后问权限的这一步。
    @State private var voiceAsk = OnboardingVoiceAsk()

    /// 这页纸是否正在被撕走。
    @State private var isTearing = false

    /// 跳过时整页淡出。
    @State private var isDismissing = false

    /// 登录页是从最后一幕打开的，关上时才按结果往下走。
    @State private var isWaitingForSignIn = false

    // MARK: 手势

    /// 手指是否按在纸上；手势被系统打断时会自己复位。
    @GestureState private var isTouching = false

    /// 这一次按下的时刻。
    @State private var touchBegan: Date?

    /// 这一次按下的起点；上一次按下被系统打断、没走到松手时，靠它认出这是新的一次。
    @State private var touchOrigin: CGPoint?

    /// 这一次按下时放到哪一幕；松手时已经自己换了幕，就不再往下跳。
    @State private var touchedStep: OnboardingStep?

    /// 按得够久，画面停住。
    @State private var isHolding = false

    /// 这一次按下是否在拖豆子。
    @State private var isScrubbing = false

    /// 顶部「跳过」那一条的高度。
    private static let topBarHeight: CGFloat = 48

    /// 标题区的高度：总是留两行，各幕的画面从同一处开始。
    private static let titleHeight: CGFloat = 84

    /// 按多久算按住。
    private static let holdDelay = 0.22

    /// 说明和按钮一栏的最大宽度。
    private static let textWidth: CGFloat = 520

    /// 整张纸的坐标空间名，和舞台版面用的是同一套坐标（安全区左上角为原点）。
    private static let paperSpace = "onboarding-paper"

    var body: some View {
        GeometryReader { proxy in
            let layout = stageLayout(in: proxy)
            paper(layout: layout, proxy: proxy)
                // 像便签一样从左上角撕下：先绕着左上角转一点，再整张落下去
                .rotationEffect(.degrees(isTearing && !reduceMotion ? 9 : 0), anchor: .topLeading)
                .offset(y: isTearing ? proxy.size.height * 1.15 : 0)
                .shadow(color: .black.opacity(isTearing ? 0.18 : 0), radius: 18, y: 8)
                .onChange(of: layout, initial: true) { _, layout in
                    director.layout = layout
                }
                // 剧本：换幕时上一幕立即取消；最后一幕换了设备形态（折叠、转动）时重画一遍
                .task(id: playID(layout: layout)) {
                    director.locale = locale
                    director.currencyCode = currencyCode
                    director.story.isStill = reduceMotion
                    await play()
                }
        }
        // 引导里不放「帮忙改进 AI」的开关：这里只问说话记账非要不可的几样
        .sheet(isPresented: $voiceAsk.isConsentPresented, onDismiss: { voiceAsk.finishConsent() }) {
            AIProcessingConsentSheet(
                guestTrial: GuestAITrialStore(),
                includesDeepSeek: true,
                onAccept: { voiceAsk.acceptConsent() },
                onDecline: { voiceAsk.declineConsent() }
            )
        }
        .opacity(isDismissing ? 0 : 1)
        .onAppear { director.haptics.start() }
        .onDisappear { director.haptics.stop() }
        .onChange(of: isPaused, initial: true) { _, isPaused in
            director.story.setPaused(isPaused)
        }
        .onChange(of: store.step) { _, _ in
            // 换了一幕，旁白从新标题读起
            if isVoiceOverOn {
                AccessibilityNotification.ScreenChanged().post()
            }
        }
        .onChange(of: signInPresentation.isPresented) { _, isPresented in
            // 登录成功、登录页关上后往下问同步；没登录就留在这一幕
            guard !isPresented, isWaitingForSignIn else { return }
            isWaitingForSignIn = false
            guard authStore.isAuthenticated else { return }
            director.haptics.success()
            store.draft.accountOutcome = .signedIn
            store.draft.syncChoice = nil
            advance()
        }
    }

    // MARK: - 版面

    /// 整张纸：最下面是画布和各幕，上面一层接手势，再上面是标题、跳过和按钮。
    private func paper(layout: OnboardingStageLayout, proxy: GeometryProxy) -> some View {
        ZStack(alignment: .topLeading) {
            Color(.paperBackground)
                .ignoresSafeArea()

            // 画布伸到安全区外，这里收回来，免得把整层撑高、把底部的按钮推出屏幕
            scenery(layout: layout, proxy: proxy)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if store.step.playsAutomatically {
                title(layout: layout, width: proxy.size.width)
                    .allowsHitTesting(false)
                touchLayer(layout: layout)
                    // 停下来问权限时，点别处不快进、按住也不暂停
                    .allowsHitTesting(askPhase == .idle)
                bottomBar
            }

            if store.step == .voiceDemo {
                voiceAskBar(scale: layout.scale)
                    .transition(.opacity)
            }

            if store.step == .device {
                deviceText(layout: layout, size: proxy.size)
                    .transition(.opacity)
            }

            if store.step == .account {
                OnboardingAccountStep(store: store, haptics: director.haptics, onContinue: advance)
                    .frame(maxWidth: ReadableContentWidth.maxContentWidth)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Self.topBarHeight)
                    .transition(stepTransition)
            }

            topBar
        }
        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        .coordinateSpace(.named(Self.paperSpace))
    }

    /// 墨线、豆子和各幕的画面。墨线叠在各幕之上，只有截图记账那部手机盖住它：豆子要绕到手机背后。
    private func scenery(layout: OnboardingStageLayout, proxy: GeometryProxy) -> some View {
        let insets = proxy.safeAreaInsets
        return ZStack(alignment: .topLeading) {
            if store.step == .opening {
                launchMark(layout: layout, start: launchMarkCenter(in: proxy))
                    .transition(.opacity)
                stage(layout) { openingName }
                    .transition(stepTransition)
            }
            if store.step == .voiceDemo {
                stage(layout) { OnboardingVoiceScene(director: director) }
                    .transition(stepTransition)
            }
            if store.step == .year {
                stage(layout) { OnboardingYearScene(director: director) }
                    .transition(stepTransition)
            }
            if store.step == .device {
                stage(layout) { OnboardingDeviceDrawing(shape: layout.device) }
                    .opacity(director.isDeviceDetailVisible && !hidesDrawing ? 1 : 0)
                    .transition(.opacity)
            }

            // 画布铺满整个屏幕，包括安全区，地面才能从左画到右
            OnboardingInkCanvas(
                story: director.story,
                origin: CGPoint(x: layout.origin.x + insets.leading, y: layout.origin.y + insets.top),
                scale: layout.scale
            )
            .frame(
                width: proxy.size.width + insets.leading + insets.trailing,
                height: proxy.size.height + insets.top + insets.bottom
            )
            .offset(x: -insets.leading, y: -insets.top)
            .opacity(hidesDrawing ? 0 : 1)

            if store.step == .screenshot {
                stage(layout) { screenshotDemo }
                    .transition(.opacity)
            }
            stage(layout) { pressedMicrophone }
        }
    }

    /// 把一幕放到舞台上：按 393×620 的画布摆放，再整体缩放。画布里字号固定，不随系统字号变。
    private func stage<Content: View>(
        _ layout: OnboardingStageLayout, @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(
                width: OnboardingStageMetrics.size.width, height: OnboardingStageMetrics.size.height,
                alignment: .topLeading
            )
            .coordinateSpace(.named(OnboardingStageMetrics.coordinateSpace))
            .dynamicTypeSize(.large)
            .scaleEffect(layout.scale, anchor: .topLeading)
            .offset(x: layout.origin.x, y: layout.origin.y)
    }

    /// 启动屏上的 A：第一帧和启动屏一样大、在同一处，再升上去给产品名让位。
    private func launchMark(layout: OnboardingStageLayout, start: CGPoint) -> some View {
        let isRaised = director.isMarkRaised
        return Image(.launchMark)
            .scaleEffect(isRaised ? 1.28 * layout.scale : 1)
            .position(
                x: isRaised ? layout.origin.x + OnboardingStageMetrics.size.width / 2 * layout.scale : start.x,
                y: isRaised ? layout.origin.y + 104 * layout.scale : start.y
            )
    }

    /// 启动屏上那个 A 的中心，安全区坐标。
    ///
    /// 普通 iPhone 和 iPad 上启动屏按安全区居中，和这里一致。iPhone Duo 的状态条竖在屏幕侧边，启动屏却不避开它，
    /// 仍按顶部有状态栏来排：横向在整块屏幕居中，纵向低 39 点（两块屏幕实测相同）；不补上，交接时 A 会跳一下。
    private func launchMarkCenter(in proxy: GeometryProxy) -> CGPoint {
        let insets = proxy.safeAreaInsets
        let hasSideBar = insets.leading != insets.trailing
        return CGPoint(
            x: (proxy.size.width + insets.trailing - insets.leading) / 2,
            y: proxy.size.height / 2 + (hasSideBar ? 39 : 0)
        )
    }

    /// 产品名，写在地面上方。
    private var openingName: some View {
        ZStack {
            if director.isNameVisible {
                OnboardingInkText(
                    text: text("app.name"),
                    font: .system(size: 38, weight: .semibold, design: .serif),
                    haptics: director.haptics
                )
            }
        }
        .position(x: OnboardingStageMetrics.size.width / 2, y: 226)
    }

    /// 截图记账演示，和升级介绍里是同一个；时间跟着引导的时钟走。
    private var screenshotDemo: some View {
        ScreenshotBookkeepingDemo(
            haptics: director.haptics,
            isActive: director.isScreenshotDemoActive,
            phoneScale: OnboardingDirector.screenshotScale,
            wait: director.story.wait(_:)
        )
        // 三步小字离屏幕边 24 点，手机仍在正中
        .padding(.horizontal, 24)
        .padding(.top, OnboardingDirector.screenshotTop)
        .opacity(director.isScreenshotDemoActive ? 1 : 0)
    }

    /// 豆子按住麦克风时，豆子上白色的声波。
    @ViewBuilder
    private var pressedMicrophone: some View {
        if let center = director.story.pressedMic {
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
                .position(center)
        }
    }

    /// 右上角的跳过；开场时、停下来问权限时不出现。
    private var topBar: some View {
        HStack {
            Spacer()
            if store.step != .opening, askPhase == .idle, !isTearing {
                Button(text(store.mode == .replay ? "common.close" : "onboarding.skip"), action: skip)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("onboarding-skip")
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: Self.topBarHeight)
    }

    /// 自己会放的几幕的标题，墨水写出来；截图记账是会员功能，标题下面写明。
    @ViewBuilder
    private func title(layout: OnboardingStageLayout, width: CGFloat) -> some View {
        if let key = titleKey {
            VStack(alignment: .leading, spacing: 8) {
                OnboardingInkText(
                    text: text(key),
                    font: Self.titleFont,
                    delay: 0.15,
                    haptics: director.haptics
                )
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("onboarding-title")

                if store.step == .screenshot {
                    HStack(spacing: 7) {
                        MembershipBadge()
                        ScreenshotBetaBadge(title: AccountLocalization.formatted(
                            "shortcut.screenshot.trial.badge",
                            value: ScreenshotFreeTrial.limit.formatted(.number.locale(locale)),
                            locale: locale
                        ))
                        ScreenshotBetaBadge(title: text("shortcut.screenshot.beta"))
                    }
                    .onboardingReveal(director.isScreenshotBadgeVisible)
                }
            }
            .padding(.horizontal, 24)
            // 和舞台左边对齐；舞台缩小时标题不跟着变窄
            .frame(
                width: min(width, max(OnboardingStageMetrics.size.width * layout.scale, OnboardingStageMetrics.size.width)),
                alignment: .leading
            )
            .frame(maxWidth: .infinity)
            .padding(.top, layout.origin.y - Self.titleHeight)
            .id(store.step)
            .transition(stepTransition)
        }
    }

    /// 当前这一幕的标题；开场写产品名，后两幕的标题跟说明放在一起。
    private var titleKey: String? {
        switch store.step {
        case .voiceDemo: "onboarding.voice.title"
        case .screenshot: "onboarding.screenshot.title"
        case .year: "onboarding.year.title"
        case .opening, .device, .account: nil
        }
    }

    /// 各幕标题的字体。
    private static let titleFont = Font.system(size: 30, weight: .medium, design: .serif)

    /// 底部：平时一行小字告诉用户可以快进，不自动换幕时换成「继续」。
    private var bottomBar: some View {
        let isHintShown = director.isHintVisible && askPhase == .idle
        return VStack {
            Spacer()
            if isManual, askPhase == .idle {
                Button(text("onboarding.continue"), action: proceed)
                    .buttonStyle(OnboardingPrimaryButtonStyle())
                    .accessibilityIdentifier("onboarding-continue")
                    .padding(.horizontal, 24)
                    .frame(maxWidth: Self.textWidth)
            } else {
                Text(text("onboarding.hint.advance"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .opacity(isHintShown ? 1 : 0)
                    .allowsHitTesting(false)
            }
        }
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
    }

    /// 「说一句」放完后停下来问权限：「按住说话」挪下来变成「继续」，下面一行小字说清接下来会问什么。
    ///
    /// 这一幕一开始就排好版、先不显示：豆子要落在按钮上沿，位置得提前量好。
    ///
    /// - Parameter scale: 舞台的缩放比例，把画布里挪动的距离换算到屏幕上。
    private func voiceAskBar(scale: CGFloat) -> some View {
        let isShown = director.isAskVisible
        // 没显示时停在「按住说话」那里，显示时一起挪下来
        let rise: CGFloat = isShown ? 0 : director.askDrop * scale
        let isNoteShown = voiceAsk.phase != .granted
        return VStack(spacing: 10) {
            Spacer()
            voiceAskButton
                .offset(y: -rise)
                // 量在位移外面：报告的是排好版的位置，不跟着动画跑
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named(Self.paperSpace))
                } action: { frame in
                    director.askButtonFrame = frame
                }

            Text(text("onboarding.voice.ask.note"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .opacity(isNoteShown ? 1 : 0)
                // 按钮的提示里已经读过
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
        .frame(maxWidth: Self.textWidth)
        .frame(maxWidth: .infinity)
        .opacity(isShown ? 1 : 0)
        .allowsHitTesting(isShown)
        .accessibilityHidden(!isShown)
        .animation(.easeOut(duration: 0.25), value: voiceAsk.phase)
    }

    /// 停下来问权限时的按钮：先是「继续」，都同意了换成打勾的「可以说话记账了」。
    private var voiceAskButton: some View {
        let isGranted = voiceAsk.phase == .granted
        let title: String = text(isGranted ? "onboarding.voice.ask.granted" : "onboarding.continue")
        let hint: String = isGranted ? "" : text("onboarding.voice.ask.note")
        return Button {
            voiceAsk.proceed(isConsented: isAIConsented)
        } label: {
            HStack(spacing: 8) {
                if isGranted {
                    Image(systemName: "checkmark")
                        .transition(.scale.combined(with: .opacity))
                }
                Text(title)
                    .contentTransition(.opacity)
            }
        }
        .buttonStyle(OnboardingPrimaryButtonStyle())
        .accessibilityHint(hint)
        .accessibilityIdentifier("onboarding-voice-ask")
    }

    /// 最后一幕的标题、说明和按钮；画面在上方，字号太大时画面让位，文字从顶部排起。
    private func deviceText(layout: OnboardingStageLayout, size: CGSize) -> some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: hidesDrawing ? Self.topBarHeight : layout.origin.y + 308 * layout.scale)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if director.isDeviceTitleVisible {
                        OnboardingInkText(
                            text: AccountLocalization.formatted(
                                "onboarding.device.title", value: UIDevice.current.model, locale: locale
                            ),
                            font: Self.titleFont,
                            haptics: director.haptics
                        )
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("onboarding-title")
                    }
                    Text(text("onboarding.device.message"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .onboardingReveal(director.isDeviceActionVisible)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)

            VStack(spacing: 4) {
                Button(text(hasAccountStep ? "onboarding.continue" : "onboarding.device.open"), action: advance)
                    .buttonStyle(OnboardingPrimaryButtonStyle())
                    .accessibilityIdentifier("onboarding-finish")

                if showsSignIn {
                    Button(text("onboarding.device.signIn")) {
                        director.haptics.selection()
                        isWaitingForSignIn = true
                        signInPresentation.present()
                    }
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("onboarding-sign-in")
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            .onboardingReveal(director.isDeviceActionVisible, delay: 0.2)
            .disabled(!director.isDeviceActionVisible || isTearing)
        }
        .frame(maxWidth: Self.textWidth)
        .frame(maxWidth: .infinity)
        .frame(height: size.height)
    }

    /// 新的一幕从下方浮上来，旧的一幕往上收。
    private var stepTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 22)),
            removal: .opacity.combined(with: .offset(y: -22))
        )
    }

    /// 量屏幕：标题下面、底部小字上面的地方给舞台，等比缩放、左右居中。
    private func stageLayout(in proxy: GeometryProxy) -> OnboardingStageLayout {
        let size = proxy.size, insets = proxy.safeAreaInsets
        let top = Self.topBarHeight + Self.titleHeight
        let bottom: CGFloat = isManual ? 74 : 30
        let scale = max(OnboardingStageMetrics.scale(in: CGSize(width: size.width, height: size.height - top - bottom)), 0.3)
        // 屏幕比画布高出很多时（iPad），标题和画面一起往下挪，上下留白一样多
        let spare = max(size.height - top - bottom - OnboardingStageMetrics.size.height * scale, 0)
        let origin = CGPoint(x: (size.width - OnboardingStageMetrics.size.width * scale) / 2, y: top + spare / 2)
        let screen = CGSize(
            width: size.width + insets.leading + insets.trailing,
            height: size.height + insets.top + insets.bottom
        )
        return OnboardingStageLayout(
            origin: origin,
            scale: scale,
            ground: (-(origin.x + insets.leading) / scale - 14)...((size.width + insets.trailing - origin.x) / scale + 14),
            dropTop: -(origin.y + insets.top) / scale - 40,
            device: .detect(idiom: UIDevice.current.userInterfaceIdiom, screen: screen)
        )
    }

    /// 后两幕在特大字号下不画画面，把地方让给文字。
    private var hidesDrawing: Bool {
        !store.step.playsAutomatically && dynamicTypeSize.isAccessibilitySize
    }

    // MARK: - 手势

    /// 接手势的一层：轻点快进，按住暂停，一年那一幕在卡片里左右拖看每个月。
    private func touchLayer(layout: OnboardingStageLayout) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isTouching) { _, isTouching, _ in isTouching = true }
                    .onChanged { value in
                        // 只在这里记按下：onChange(of: isTouching) 可能等很快的一次轻点松手后才到，会留下过期的时刻
                        if touchBegan == nil || touchOrigin != value.startLocation {
                            touchBegan = .now
                            touchOrigin = value.startLocation
                            touchedStep = store.step
                            isScrubbing = false
                        }
                        scrub(value, layout: layout)
                    }
                    .onEnded { value in
                        // 不用 value.time：它的起点和 Date 不同，算出来是负数，按住再松手会被当成轻点
                        let heldFor = Date.now.timeIntervalSince(touchBegan ?? .now)
                        let isTap = heldFor < Self.holdDelay && hypot(value.translation.width, value.translation.height) < 12
                        // 不自动换幕时只认「继续」按钮
                        if isTap, !isScrubbing, !isManual, touchedStep == store.step { proceed() }
                        touchBegan = nil
                        touchOrigin = nil
                    }
            )
            .onChange(of: isTouching) { _, isTouching in
                // 不在这里清 touchBegan：它可能先于 onEnded 执行，按住再松手会被当成轻点
                guard !isTouching else { return }
                isHolding = false
                director.story.endScrub()
            }
            .task(id: isTouching) {
                guard isTouching else { return }
                try? await Task.sleep(for: .seconds(Self.holdDelay))
                guard !Task.isCancelled, !isScrubbing else { return }
                isHolding = true
            }
            .accessibilityHidden(true)
    }

    /// 从趋势卡里横着拖：豆子跟到最近的月份，每过一个月震一下。
    private func scrub(_ value: DragGesture.Value, layout: OnboardingStageLayout) {
        guard store.step == .year, director.story.canScrub else { return }
        let start = CGPoint(
            x: (value.startLocation.x - layout.origin.x) / layout.scale,
            y: (value.startLocation.y - layout.origin.y) / layout.scale
        )
        guard isScrubbing || (OnboardingYearSamples.cardFrame.contains(start) && abs(value.translation.width) > 8) else { return }
        isScrubbing = true
        isHolding = false
        let x = (value.location.x - layout.origin.x) / layout.scale
        if director.story.scrub(toX: x, values: OnboardingYearSamples.heights) {
            director.haptics.selection()
        }
    }

    // MARK: - 流程

    /// 决定重新播放剧本的条件：换了一幕；停下来问权限时看问到哪、版面变没变；最后一幕还看设备形态。
    private struct PlayID: Equatable {
        /// 哪一幕。
        let step: OnboardingStep
        /// 问权限问到哪。
        let ask: OnboardingVoiceAsk.Phase
        /// 停下来问权限时的版面：屏幕变了，豆子要重新落到按钮上。
        let askLayout: OnboardingStageLayout?
        /// 最后一幕画的设备。
        let device: OnboardingDeviceShape?
    }

    private func playID(layout: OnboardingStageLayout) -> PlayID {
        PlayID(
            step: store.step,
            ask: askPhase,
            askLayout: askPhase == .waiting ? layout : nil,
            device: store.step == .device ? layout.device : nil
        )
    }

    /// 放当前这一幕，放完按规则往下走；停下来问权限时放的是等用户点「继续」的那一段。
    private func play() async {
        switch askPhase {
        case .idle:
            let step = store.step
            guard await director.play(step), step.playsAutomatically else { return }
            // 不自动换幕时也停下来问，其他几幕等用户点「继续」
            guard !startVoiceAskIfNeeded(), !isManual else { return }
            advance()
        case .waiting:
            await director.playVoiceAsk()
        case .granted:
            AccessibilityNotification.Announcement(text("onboarding.voice.ask.granted")).post()
            // 旁白要念完这一句
            guard await director.playVoiceGranted(holding: isVoiceOverOn ? 2 : 1) else { return }
            advance()
        case .declined:
            advance()
        }
    }

    /// 「说一句」这一幕里问权限问到哪；其他几幕一律当作没在问。
    private var askPhase: OnboardingVoiceAsk.Phase {
        store.step == .voiceDemo ? voiceAsk.phase : .idle
    }

    /// 是否已同意「AI 记账说明」；没注入点数状态（预览）时按没同意处理。
    private var isAIConsented: Bool {
        aiPoints?.isAIProcessingConsented ?? false
    }

    /// 「说一句」放完或被快进时，还有没问过的就停下来问。录宣传视频时不停。
    ///
    /// - Returns: 停下来了返回 true，调用方不要再换幕。
    private func startVoiceAskIfNeeded() -> Bool {
        guard store.step == .voiceDemo, askPhase == .idle, !PromoRecording.isEnabled,
              voiceAsk.isNeeded(mode: store.mode, isOffline: store.isOffline, isConsented: isAIConsented)
        else { return false }
        withAnimation(.easeOut(duration: 0.25)) {
            voiceAsk.start()
        }
        if isVoiceOverOn {
            AccessibilityNotification.ScreenChanged().post()
        }
        return true
    }

    /// 是否由用户点「继续」往下走：旁白要读完才换，切换控制点不中会动的画面，减弱动态效果时没有动画可看。
    private var isManual: Bool {
        isVoiceOverOn || isSwitchControlOn || reduceMotion
    }

    /// 画面是否停住：手指按着，或 App 不在前台。
    private var isPaused: Bool {
        isHolding || scenePhase != .active
    }

    /// 最后一幕后面还有没有「要不要同步」那一幕。
    private var hasAccountStep: Bool {
        store.sequence(isSignedIn: authStore.isAuthenticated).last == .account
    }

    /// 是否给已有芽豆账号的人一个登录入口：只在首次引导、能联网、还没登录时出现。
    private var showsSignIn: Bool {
        store.mode == .firstLaunch && !store.isOffline && !authStore.isAuthenticated
    }

    /// 用户轻点快进或点「继续」：「说一句」这一幕先看要不要停下来问权限，其他时候直接换到下一幕。
    private func proceed() {
        // 按下时演示还没放完、抬手时已经开始问权限的轻点，不能把问权限这一步跳过去
        guard askPhase == .idle else { return }
        guard !startVoiceAskIfNeeded() else { return }
        advance()
    }

    /// 换到下一幕；已经是最后一幕时撕下这页纸，进首页。
    private func advance() {
        guard !isTearing, !isDismissing else { return }
        let hasNext = withAnimation(reduceMotion ? .easeOut(duration: 0.25) : .spring(duration: 0.55, bounce: 0.12)) {
            store.advance(isSignedIn: authStore.isAuthenticated)
        }
        if !hasNext {
            Task { await tear() }
        }
    }

    /// 跳过：直接进入首页；重看时直接关闭。
    private func skip() {
        guard !isTearing, !isDismissing else { return }
        store.complete()
        withAnimation(.easeOut(duration: 0.3)) {
            isDismissing = true
        }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            onFinish()
        }
    }

    /// 撕下这页纸：整张纸连同墨线和豆子一起向下落走，露出底下的页面，然后移除引导。
    ///
    /// 首次引导和重看走同一段：首次时底下是首页，纸落走后语音入口跳一下、旁边浮出一句提示；重看时底下是开发页。
    private func tear() async {
        guard !isTearing else { return }
        store.complete()
        let duration = reduceMotion ? 0.3 : 0.75
        director.haptics.tear(duration: duration)
        withAnimation(.easeIn(duration: duration)) {
            isTearing = true
        }
        try? await Task.sleep(for: reduceMotion ? .milliseconds(500) : .milliseconds(980))
        if store.mode == .firstLaunch {
            // 语音入口在每个一级页面常显，不论启动页面选的是哪个都能落到它上面
            VoiceEntryBeacon.shared.pulse()
            VoiceEntryBeacon.shared.showHint()
        }
        onFinish()
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
