import SwiftUI

/// 截图记账的演示：一部墨线手机停在付款成功页，付完款 → 背面两圈波纹（敲两下，配两下触感）→ 灵动岛转一下（快捷指令在跑）→ 通知落下，
/// 下面三步小字跟着走。
///
/// 全程是脚本：不截屏、不联网、不写入账本。商家和付款方式都是通用叫法，不像任何一家；快捷指令截屏没有闪光和缩略图，演示里也不画。
/// `isActive` 变成 true 时放一遍，点手机再看一遍。首次引导的「敲两下，就记好了」那一幕和升级后弹一次的截图记账介绍共用它。
struct ScreenshotBookkeepingDemo: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 触感：两下轻敲、通知落下。
    let haptics: OnboardingHaptics

    /// 能不能放：从 false 变成 true 时放一遍；为 false 时点手机不重放。
    let isActive: Bool

    /// 手机放大多少倍；下面的三步小字不跟着放大。首次引导里手机是主角，画得大一些。
    var phoneScale: CGFloat = 1

    /// 怎么等下一步；为 nil 时按真实时间等。首次引导传自己的时钟，按住暂停时演示一起停。
    var wait: ((Double) async throws -> Void)?

    /// 演示走到哪一步，手机下面的三步小字跟着走。
    enum Phase: Int, CaseIterable, Identifiable {
        /// 付完款，停在付款结果页。
        case paid
        /// 敲两下背面，快捷指令在跑。
        case tapped
        /// 通知落下，记好了。
        case recorded

        var id: Int { rawValue }

        /// 小字的文案键。
        var titleKey: String {
            switch self {
            case .paid: "onboarding.screenshot.step.paid"
            case .tapped: "onboarding.screenshot.step.tapped"
            case .recorded: "onboarding.screenshot.step.recorded"
            }
        }
    }

    /// 示意手机的大小；下半截在演示区底部淡出。
    private static let phoneSize = CGSize(width: 196, height: 410)

    /// 手机上沿离演示区顶部的距离，给往外扩的波纹留地方。
    private static let phoneTop: CGFloat = 26

    /// 演示区的高度。
    private static let stageHeight: CGFloat = 318

    /// 机身轮廓的圆角和笔迹种子。
    private static let phoneCornerRadius: CGFloat = 36
    private static let phoneSeed: UInt64 = 11

    /// 机身轮廓在演示区坐标里的路径；首次引导的墨线先围成一模一样的一圈，再交给演示自己画。
    ///
    /// - Parameters:
    ///   - width: 演示区宽度，手机在里面居中。
    ///   - scale: 手机放大多少倍，和 `phoneScale` 一致。
    static func phoneOutline(width: CGFloat, scale: CGFloat) -> Path {
        HandDrawnBox(cornerRadius: phoneCornerRadius, seed: phoneSeed)
            .path(in: CGRect(origin: .zero, size: phoneSize))
            .applying(CGAffineTransform(
                a: scale, b: 0, c: 0, d: scale,
                tx: (width - phoneSize.width * scale) / 2, ty: phoneTop * scale
            ))
    }

    /// 灵动岛离机身上沿的距离和它的高度。
    private static let islandTop: CGFloat = 16
    private static let islandHeight: CGFloat = 17

    /// 屏幕离机身边缘的距离。
    private static let screenInset: CGFloat = 7

    /// 通知上沿离屏幕上沿的距离：落在灵动岛下面，和真机一样不被岛挡住。
    private static let bannerTop = islandTop + islandHeight + 5 - screenInset

    /// 两下轻敲之间隔多久，单位为秒。
    private static let tapInterval = 0.26

    @State private var phase = Phase.paid

    /// 每加 1 放一遍演示；点手机时加 1，正在放的那一遍随之取消。
    @State private var playCount = 0

    /// 第一下、第二下轻敲；每加 1 对应的那圈波纹扩一次，手机往下一沉。
    @State private var firstTap = 0
    @State private var secondTap = 0

    /// 灵动岛里快捷指令是否在跑。
    @State private var isShortcutRunning = false

    /// 结果通知是否已经落下。
    @State private var isBannerVisible = false

    @Namespace private var stepUnderline

    var body: some View {
        VStack(spacing: 0) {
            stage
                .scaleEffect(phoneScale, anchor: .top)
                .frame(height: Self.stageHeight * phoneScale, alignment: .top)
            steps
                .padding(.top, 4)
        }
        .onChange(of: isActive, initial: true) { _, isActive in
            if isActive { playCount += 1 }
        }
        .task(id: playCount) {
            guard playCount > 0 else { return }
            await play()
        }
    }

    // MARK: - 演示区

    /// 一部墨线手机，背面两圈波纹；手机下半截淡出。点一下再看一遍。
    private var stage: some View {
        Button {
            playCount += 1
        } label: {
            ZStack(alignment: .top) {
                ring(trigger: firstTap, color: Color(.ledgerRed), opacity: 0.55, seed: 30)
                ring(trigger: secondTap, color: .primary, opacity: 0.3, seed: 31)
                phone
                    .keyframeAnimator(initialValue: CGFloat.zero, trigger: firstTap + secondTap) { content, dip in
                        content.offset(y: dip)
                    } keyframes: { _ in
                        KeyframeTrack {
                            CubicKeyframe(2, duration: 0.05)
                            CubicKeyframe(0, duration: 0.12)
                        }
                    }
            }
            .padding(.top, Self.phoneTop)
            .frame(maxWidth: .infinity, alignment: .top)
            .frame(height: Self.stageHeight, alignment: .top)
            .clipped()
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.72),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isActive)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(stageAccessibilityLabel))
        .accessibilityHint(Text(text("onboarding.screenshot.replay.hint")))
        .accessibilityIdentifier("onboarding-screenshot-demo")
    }

    /// 沿着机身轮廓往外扩的一圈波纹，每轻敲一下扩一次后淡掉。
    private func ring(trigger: Int, color: Color, opacity: Double, seed: UInt64) -> some View {
        let grow: CGFloat = 10
        return HandDrawnBox(cornerRadius: 36 + grow, seed: seed)
            .stroke(color.opacity(opacity), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            .frame(width: Self.phoneSize.width + grow * 2, height: Self.phoneSize.height + grow * 2)
            .offset(y: -grow)
            .keyframeAnimator(initialValue: OnboardingScreenshotRing(), trigger: trigger) { content, ring in
                content
                    .scaleEffect(x: ring.scaleX, y: ring.scaleY)
                    .opacity(ring.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scaleX) {
                    MoveKeyframe(1)
                    CubicKeyframe(1.12, duration: 0.7)
                }
                KeyframeTrack(\.scaleY) {
                    MoveKeyframe(1)
                    CubicKeyframe(1.06, duration: 0.7)
                }
                KeyframeTrack(\.opacity) {
                    MoveKeyframe(1)
                    CubicKeyframe(0, duration: 0.7)
                }
            }
            .accessibilityHidden(true)
    }

    /// 手机：墨线机身、灵动岛，屏幕上是付款成功页，通知从顶上落下。
    private var phone: some View {
        ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                Color.primary.opacity(0.04)
                paymentScreen
                banner
                    .padding(.horizontal, 7)
                    .padding(.top, Self.bannerTop)
                    .offset(y: isBannerVisible ? 0 : -120)
                    .opacity(isBannerVisible ? 1 : 0)
            }
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .padding(Self.screenInset)

            island
                .padding(.top, Self.islandTop)
        }
        .frame(width: Self.phoneSize.width, height: Self.phoneSize.height)
        .background(Color(.paperBackground), in: RoundedRectangle(cornerRadius: Self.phoneCornerRadius, style: .continuous))
        .overlay {
            HandDrawnBox(cornerRadius: Self.phoneCornerRadius, seed: Self.phoneSeed)
                .stroke(Color.primary.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
    }

    /// 灵动岛：快捷指令在跑时变宽，右边转一个小圈。
    private var island: some View {
        Capsule()
            .fill(.black)
            .frame(width: isShortcutRunning ? 82 : 56, height: Self.islandHeight)
            .overlay(alignment: .trailing) {
                if isShortcutRunning {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                        .scaleEffect(0.7)
                        .padding(.trailing, 4)
                        .transition(.opacity)
                }
            }
    }

    /// 通用的付款成功页：对勾、金额、商家，下面几行明细；不像任何一家支付 App。
    private var paymentScreen: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(text("onboarding.screenshot.pay.title"))
                    .font(.system(size: 11.5, weight: .semibold))
                HStack {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 31)

            ZStack {
                HandDrawnRing(seed: 21)
                    .stroke(Color.primary.opacity(0.8), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
            }
            .frame(width: 32, height: 32)
            .padding(.top, 14)

            Text(text("onboarding.screenshot.pay.success"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.top, 8)

            Text(OnboardingScreenshotSamples.amount(locale: locale, currencyCode: currencyCode))
                .font(.system(size: 27, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 12)
                .padding(.top, 2)

            Text(text("onboarding.screenshot.pay.merchant"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.top, 2)

            VStack(spacing: 0) {
                ForEach(Array(paymentRows.enumerated()), id: \.offset) { index, row in
                    HStack {
                        Text(row.label).foregroundStyle(.secondary)
                        Spacer(minLength: 6)
                        Text(row.value).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .font(.system(size: 10).monospacedDigit())
                    .frame(height: 27)
                    .overlay(alignment: .top) {
                        if index > 0 {
                            Rectangle()
                                .fill(Color.primary.opacity(0.12))
                                .frame(height: 0.5)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 2)
            .background(Color(.paperSurface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.top, 14)

            Spacer(minLength: 0)
        }
        .foregroundStyle(.primary)
    }

    /// 付款页上的三行明细：付款方式、商品、支付时间（今天 12:31）。
    private var paymentRows: [(label: String, value: String)] {
        [
            (text("onboarding.screenshot.pay.method"), text("onboarding.screenshot.pay.method.value")),
            (text("onboarding.screenshot.pay.item"), text("onboarding.screenshot.pay.item.value")),
            (text("onboarding.screenshot.pay.time"), OnboardingScreenshotSamples.paidAt.formatted(
                .dateTime.month(.defaultDigits).day().hour().minute().locale(locale)
            )),
        ]
    }

    /// 系统通知横幅的样子：App 标记、「截图记账」、右上角「现在」，正文和真正截图记账发的同一句。
    private var banner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(.brandMark)
                .resizable()
                .scaledToFit()
                .padding(3)
                .frame(width: 24, height: 24)
                .background(Color(.paperBackground), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
                }
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline) {
                    Text(text("shortcut.screenshot.title"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(text("onboarding.screenshot.banner.time"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                Text(bannerText)
                    .font(.system(size: 10.5))
                    .lineSpacing(1)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.paperSurface), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 9, y: 4)
    }

    /// 通知正文，例如「已记 1 笔：城市便利店 ¥28.00（储蓄卡）」。
    private var bannerText: String {
        VoiceSessionSummary.text(
            forItems: [OnboardingScreenshotSamples.summaryItem(locale: locale, currencyCode: currencyCode)],
            locale: locale
        )
    }

    /// 读屏时整块演示读成一句：「示例，截图记账，已记 1 笔：…」。
    private var stageAccessibilityLabel: String {
        [text("onboarding.sample.badge"), text("shortcut.screenshot.title"), bannerText].joined(separator: ", ")
    }

    // MARK: - 三步小字

    /// 付完款 · 敲两下背面 · 记好了；走到的那一步加粗，下面压一道账本红的墨线，跟着滑过去。
    private var steps: some View {
        HStack(spacing: 20) {
            ForEach(Phase.allCases) { step in
                let isCurrent = step == phase
                VStack(spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(step.rawValue + 1, format: .number)
                            .font(.system(.footnote, design: .serif))
                        Text(text(step.titleKey))
                            .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                    }
                    .foregroundStyle(isCurrent ? Color.primary : step.rawValue < phase.rawValue ? Color.secondary : Color(uiColor: .tertiaryLabel))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    ZStack {
                        if isCurrent {
                            HandDrawnRule(seed: 81)
                                .stroke(Color(.ledgerRed), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .matchedGeometryEffect(id: "underline", in: stepUnderline)
                        }
                    }
                    .frame(height: 3)
                }
                // 按文字宽度排：墨线正好压在这几个字下面，英文也不会被截断
                .fixedSize()
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
        // 文字按原宽排，字号再大一行放不下；这行只是装饰（旁白不读），上面的手机画面字号也是固定的，引导舞台同样用这个字号
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    // MARK: - 演示

    /// 付完款 → 敲两下（两圈波纹、两下触感）→ 灵动岛转一下 → 通知落下；减弱动态效果时直接停在记好的样子。
    private func play() async {
        withAnimation(.easeOut(duration: 0.2)) {
            phase = .paid
            isShortcutRunning = false
            isBannerVisible = false
        }
        if reduceMotion {
            phase = .recorded
            isBannerVisible = true
            return
        }

        guard await pause(1.3) else { return }
        withAnimation(.spring(duration: 0.45, bounce: 0.15)) {
            phase = .tapped
        }

        guard await pause(0.25) else { return }
        haptics.backTap(interval: Self.tapInterval)
        firstTap += 1
        guard await pause(Self.tapInterval) else { return }
        secondTap += 1

        guard await pause(0.5) else { return }
        withAnimation(.spring(duration: 0.4, bounce: 0.25)) {
            isShortcutRunning = true
        }
        guard await pause(1.3) else { return }
        withAnimation(.spring(duration: 0.35, bounce: 0.15)) {
            isShortcutRunning = false
        }

        guard await pause(0.22) else { return }
        withAnimation(.spring(duration: 0.5, bounce: 0.25)) {
            isBannerVisible = true
            phase = .recorded
        }
        guard await pause(0.3) else { return }
        haptics.tick()
    }

    /// 等一会儿；这一遍被取消（点手机重放、离开这一行）时返回 false。
    private func pause(_ seconds: Double) async -> Bool {
        if let wait {
            try? await wait(seconds)
        } else {
            try? await Task.sleep(for: .seconds(seconds))
        }
        return !Task.isCancelled
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 波纹的一帧：横竖放大的倍数不同，四边往外扩的距离差不多。
private struct OnboardingScreenshotRing {
    var scaleX: CGFloat = 1
    var scaleY: CGFloat = 1
    /// 不播放时为 0。
    var opacity: Double = 0
}

/// 截图记账演示用的示例：城市便利店 28 元，储蓄卡付。金额按账本币种显示。
enum OnboardingScreenshotSamples {
    /// 示例金额。
    static let amountValue: Decimal = 28

    /// 付款时间：今天 12:31。
    static var paidAt: Date {
        Calendar.current.date(bySettingHour: 12, minute: 31, second: 0, of: .now) ?? .now
    }

    /// 付款页上的大金额。
    static func amount(locale: Locale, currencyCode: String) -> String {
        OnboardingSamples.currency(amountValue, locale: locale, currencyCode: currencyCode)
    }

    /// 通知里的那一笔：商家、金额、账户，和截图记账生成通知用的是同一个摘要。
    static func summaryItem(locale: Locale, currencyCode: String) -> VoiceSessionSummary.Item {
        VoiceSessionSummary.Item(
            kind: .created,
            label: AccountLocalization.string("onboarding.screenshot.pay.merchant", locale: locale),
            formattedAmount: amount(locale: locale, currencyCode: currencyCode),
            accountName: AccountLocalization.string("onboarding.screenshot.account", locale: locale)
        )
    }
}
