import SwiftData
import SwiftUI
import UIKit

/// 一轮结果下面那一行：左边「由 AI 生成」，右边赞和踩；点踩后在下面展开「哪里不对？」。
///
/// 选项全在下面，不用用户自己发现纸条上还能圈：点一个词，纸条上对应的地方就被红笔圈住（`aiFeedbackRing`）。
/// 样稿见 `docs/prototypes/2026-12-24-ai-thumbs.html`。
struct AIFeedbackFooter: View {
    /// 是否显示「由 AI 生成」。
    let showsAIGeneratedLabel: Bool

    /// 这一轮的赞踩。
    let mark: AIFeedbackMark

    /// 点踩后能选哪几样。
    let reasons: [AIFeedbackReason]

    /// 手指是不是正按在「踩」上。
    @State private var isPressingDown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                if showsAIGeneratedLabel {
                    AIGeneratedLabel()
                }
                Spacer(minLength: 8)
                if mark.isActive {
                    AIFeedbackThumbs(mark: mark, isPressingDown: $isPressingDown)
                }
            }
            if mark.isActive {
                AIFeedbackPanel(
                    mark: mark, reasons: reasons, isOpen: mark.rating == .down, isExpected: isPressingDown
                )
            }
        }
    }
}

// MARK: - 拇指

/// 赞和踩两只手绘拇指；再点一次取消。
private struct AIFeedbackThumbs: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modelContext) private var modelContext
    @Environment(AIFeedbackStore.self) private var feedback: AIFeedbackStore?

    /// 这一轮的赞踩。
    let mark: AIFeedbackMark

    /// 手指按在「踩」上时为 true，下面据此提前准备。
    @Binding var isPressingDown: Bool

    var body: some View {
        HStack(spacing: 0) {
            AIFeedbackThumbButton(rating: .up, isOn: mark.rating == .up) { rate(.up) }
            AIFeedbackThumbButton(rating: .down, isOn: mark.rating == .down) { rate(.down) } onPress: { isPressingDown = $0 }
        }
        // 可点范围 44pt 高，但不把这一行撑高：上下各让出去一点
        .padding(.vertical, -7)
    }

    /// 点了一只：同一只再点一次取消。
    private func rate(_ rating: AIFeedbackRating) {
        guard let feedback else { return }
        AppHaptics.play(.selection)
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
            feedback.rate(mark.rating == rating ? nil : rating, turnID: mark.turnID)
        }
        feedback.reconcileSoon(container: modelContext.container)
    }
}

/// 一只拇指：平时淡淡的描边，选中时轻轻跳一下，赞变墨色、踩变红色。
///
/// 两种颜色各画一层，切换时只改透明度：颜色渐变要逐帧重画，会卡住主线程。
private struct AIFeedbackThumbButton: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 赞还是踩。
    let rating: AIFeedbackRating

    /// 是否选中。
    let isOn: Bool

    /// 点了。
    let action: () -> Void

    /// 手指按下、松开。
    var onPress: (Bool) -> Void = { _ in }

    /// 描边的粗细。
    private static let lineStyle = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)

    /// 选中时歪一点，像真的比了个手势。
    private var tilt: Angle {
        guard isOn, !reduceMotion else { return .zero }
        return .degrees(rating == .up ? -9 : -7)
    }

    /// 选中时往手指指的方向挪一点。
    private var shift: CGFloat {
        guard isOn, !reduceMotion else { return 0 }
        return rating == .up ? -2 : 2
    }

    var body: some View {
        let color = rating == .up ? Color.primary : Color(.ledgerRed)
        Button(action: action) {
            ZStack {
                AIFeedbackThumbOutline()
                    .stroke(Color.secondary, style: Self.lineStyle)
                    .opacity(isOn ? 0 : 1)
                if isOn {
                    ZStack {
                        AIFeedbackThumbFill().fill(color.opacity(0.16))
                        AIFeedbackThumbOutline().stroke(color, style: Self.lineStyle)
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: 21, height: 21)
            // 踩是同一只手上下翻过来
            .scaleEffect(x: 1, y: rating == .up ? 1 : -1)
            .rotationEffect(tilt)
            .offset(y: shift)
            // 只动这一只：回弹的时长和下面展开的分开
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.35, bounce: 0.5), value: isOn)
            .frame(width: 40, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(AIFeedbackPressStyle(onPress: onPress))
        .accessibilityLabel(AccountLocalization.string("ai.feedback.\(rating.rawValue)", locale: locale))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("ai-feedback-\(rating.rawValue)")
    }
}

/// 和 `.plain` 一样按下变淡，另外把按下、松开报出来。
private struct AIFeedbackPressStyle: ButtonStyle {
    /// 手指按下、松开。
    let onPress: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .onChange(of: configuration.isPressed) { _, isPressed in onPress(isPressed) }
    }
}

/// 拇指的描边：手掌一笔、袖口一笔，画在 22×22 的格子里再放大。
private struct AIFeedbackThumbOutline: Shape {
    /// 手掌，赞的方向。
    fileprivate static let palm = Path { path in
        path.move(to: CGPoint(x: 7.2, y: 10.4))
        path.addCurve(to: CGPoint(x: 10.7, y: 3.9), control1: CGPoint(x: 8.9, y: 8.9), control2: CGPoint(x: 10.4, y: 6.6))
        path.addCurve(to: CGPoint(x: 13.7, y: 5.2), control1: CGPoint(x: 10.9, y: 2.4), control2: CGPoint(x: 13.6, y: 2.6))
        path.addCurve(to: CGPoint(x: 12.9, y: 9.1), control1: CGPoint(x: 13.8, y: 6.8), control2: CGPoint(x: 13.2, y: 8.1))
        path.addCurve(to: CGPoint(x: 18.6, y: 9.1), control1: CGPoint(x: 15, y: 8.9), control2: CGPoint(x: 17.2, y: 8.8))
        path.addCurve(to: CGPoint(x: 18.9, y: 11.8), control1: CGPoint(x: 20.2, y: 9.5), control2: CGPoint(x: 20, y: 11.3))
        path.addCurve(to: CGPoint(x: 18.5, y: 14.5), control1: CGPoint(x: 20, y: 12.4), control2: CGPoint(x: 19.8, y: 14.2))
        path.addCurve(to: CGPoint(x: 17.6, y: 17), control1: CGPoint(x: 19.3, y: 15.2), control2: CGPoint(x: 18.9, y: 16.8))
        path.addCurve(to: CGPoint(x: 15.9, y: 19.2), control1: CGPoint(x: 18, y: 18), control2: CGPoint(x: 17.3, y: 19.1))
        path.addCurve(to: CGPoint(x: 7.3, y: 18.1), control1: CGPoint(x: 12.9, y: 19.4), control2: CGPoint(x: 9.9, y: 19.2))
    }

    /// 手掌加袖口。
    private static let outline: Path = {
        var path = palm
        path.move(to: CGPoint(x: 3.2, y: 10.1))
        path.addCurve(to: CGPoint(x: 7.1, y: 10.2), control1: CGPoint(x: 4.5, y: 9.8), control2: CGPoint(x: 5.9, y: 9.9))
        path.addCurve(to: CGPoint(x: 7.2, y: 18.4), control1: CGPoint(x: 7.4, y: 12.9), control2: CGPoint(x: 7.4, y: 15.6))
        path.addCurve(to: CGPoint(x: 3.4, y: 18.4), control1: CGPoint(x: 5.9, y: 18.7), control2: CGPoint(x: 4.6, y: 18.6))
        path.addCurve(to: CGPoint(x: 3.2, y: 10.1), control1: CGPoint(x: 3, y: 15.6), control2: CGPoint(x: 3, y: 12.8))
        path.closeSubpath()
        return path
    }()

    func path(in rect: CGRect) -> Path {
        Self.outline.applying(Self.transform(to: rect))
    }

    /// 从 22×22 的格子换算到要画的区域。
    fileprivate static func transform(to rect: CGRect) -> CGAffineTransform {
        CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 22, y: rect.height / 22)
    }
}

/// 拇指选中时淡淡的底色，只涂手掌。
private struct AIFeedbackThumbFill: Shape {
    func path(in rect: CGRect) -> Path {
        var path = AIFeedbackThumbOutline.palm
        path.closeSubpath()
        return path.applying(AIFeedbackThumbOutline.transform(to: rect))
    }
}

// MARK: - 哪里不对

/// 点踩后在下面展开的「哪里不对？」；没打开「帮忙改进 AI」时再问一句要不要附上这一句。
///
/// 没点踩之前不创建，翻聊天记录时不多花力气。创建内容是最费力的一下，所以和展开错开：手指按到「踩」上就先以零高度放进来，
/// 等它画完再从零长到全高。列表跟着一点点让位，不会跳一下。
private struct AIFeedbackPanel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 这一轮的赞踩。
    let mark: AIFeedbackMark

    /// 能选哪几样。
    let reasons: [AIFeedbackReason]

    /// 是否展开。
    let isOpen: Bool

    /// 是不是马上要展开了：手指正按在「踩」上。
    let isExpected: Bool

    /// 内容是否已经放进来。
    @State private var isMounted: Bool

    /// 放进来的内容是否已经画完，可以开始展开。
    @State private var isReady: Bool

    /// 展开到哪里，0 收起、1 全部展开。
    @State private var progress: CGFloat

    /// 创建。
    ///
    /// - Parameters:
    ///   - mark: 这一轮的赞踩。
    ///   - reasons: 能选哪几样。
    ///   - isOpen: 是否展开；翻回之前点过踩的一轮时直接是展开的，不重播。
    ///   - isExpected: 是不是马上要展开了。
    init(mark: AIFeedbackMark, reasons: [AIFeedbackReason], isOpen: Bool, isExpected: Bool) {
        self.mark = mark
        self.reasons = reasons
        self.isOpen = isOpen
        self.isExpected = isExpected
        _isMounted = State(initialValue: isOpen)
        _isReady = State(initialValue: isOpen)
        _progress = State(initialValue: isOpen ? 1 : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            if isMounted {
                AIFeedbackRevealLayout(progress: progress) {
                    AIFeedbackPanelContent(mark: mark, reasons: reasons)
                }
                .clipped()
                .padding(.horizontal, -AIFeedbackPanelContent.bleed)
                .opacity(Double(progress))
                .allowsHitTesting(isOpen)
                .accessibilityHidden(!isOpen)
                .task {
                    // 让过放进来的这一帧
                    try? await Task.sleep(for: .milliseconds(20))
                    isReady = true
                }
            }
        }
        .onChange(of: isExpected || isOpen) { _, isWanted in
            if isWanted { isMounted = true }
        }
        .onChange(of: isOpen && isReady) { _, canOpen in
            move(to: canOpen ? 1 : 0)
        }
    }

    /// 展开或收起；收完把内容撤掉。
    private func move(to target: CGFloat) {
        guard progress != target else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.32)) {
            progress = target
        } completion: {
            // 收到一半又点开的，这时不是 0，内容留着
            guard progress == 0 else { return }
            isMounted = false
            isReady = false
        }
    }
}

/// 一段内容的展开和收起：只有高度逐帧变，内容按全高排一次就不再动，不重新换行。
struct AIFeedbackRevealLayout: Layout {
    /// 展开到哪里，0 收起、1 全部展开。
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let size = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * max(progress, 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil)
        )
    }
}

/// 展开的内容：一句问话、几个选项、要不要附上这一句。
private struct AIFeedbackPanelContent: View {
    /// 左右各多留一点：手绘框的线会略微画出去，展开时按范围裁切，不留会切掉边。
    static let bleed: CGFloat = 3

    @Environment(\.locale) private var locale

    /// 这一轮的赞踩。
    let mark: AIFeedbackMark

    /// 能选哪几样。
    let reasons: [AIFeedbackReason]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(AccountLocalization.string("ai.feedback.question", locale: locale))
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            LedgerFlowLayout(spacing: 8) {
                ForEach(reasons) { reason in
                    AIFeedbackReasonChip(mark: mark, reason: reason)
                }
            }
            if mark.asksForSample {
                AIFeedbackSampleRow(mark: mark)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .padding(.horizontal, Self.bleed)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai-feedback-panel")
    }
}

/// 一个能选的词：手绘的小框，选中时涂满墨色。
///
/// 选中的样子另画一层盖在上面，切换时只改透明度，文字和框都不逐帧重画。
private struct AIFeedbackReasonChip: View {
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    @Environment(AIFeedbackStore.self) private var feedback: AIFeedbackStore?

    /// 这一轮的赞踩。
    let mark: AIFeedbackMark

    /// 哪个原因。
    let reason: AIFeedbackReason

    /// 框线的粗细。
    private static let lineStyle = StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)

    private var isOn: Bool { mark.reasons.contains(reason) }

    var body: some View {
        Button {
            guard let feedback else { return }
            AppHaptics.play(.selection)
            feedback.toggleReason(reason, turnID: mark.turnID)
            feedback.reconcileSoon(container: modelContext.container)
        } label: {
            let box = HandDrawnBox(cornerRadius: 15, seed: reason.rawValue.handDrawnSeed)
            word(Color.primary)
                .background { box.stroke(Color.primary.opacity(0.28), style: Self.lineStyle) }
                .overlay {
                    ZStack {
                        if isOn {
                            word(Color(.onAccent))
                                .background {
                                    box.fill(Color.accentColor)
                                    box.stroke(Color.accentColor, style: Self.lineStyle)
                                }
                                .transition(.opacity)
                        }
                    }
                    .animation(.easeOut(duration: 0.16), value: isOn)
                    // 读屏只读下面那一层
                    .accessibilityHidden(true)
                }
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("ai-feedback-reason-\(reason.rawValue)")
    }

    /// 框里的字，两层大小一样。
    private func word(_ color: Color) -> some View {
        Text(AccountLocalization.string(reason.titleKey, locale: locale))
            .font(.footnote)
            .foregroundStyle(color)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
    }
}

/// 「把这句话交给芽豆，帮 AI 改进？」；答应后原地换成一句谢谢，高度不变，下面的内容不动。
///
/// 按句不送点：送了会有人乱踩，要防刷就得记下是谁交的。只在谢谢下面带一句，引到「帮忙改进 AI」去领那一次赠点。
private struct AIFeedbackSampleRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    @Environment(AIFeedbackStore.self) private var feedback: AIFeedbackStore?
    /// 当前账号的 AI 点数，看「帮忙改进 AI」的赠点领过没有；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var points: AIPointsStore?

    /// 这一轮的赞踩。
    let mark: AIFeedbackMark

    var body: some View {
        let isAttached = mark.isSampleAttached
        ZStack(alignment: .leading) {
            HStack(spacing: 14) {
                Text(AccountLocalization.string("ai.feedback.attach.prompt", locale: locale))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: attach) {
                    Text(AccountLocalization.string("ai.feedback.attach", locale: locale))
                        .fontWeight(.semibold)
                        .underline()
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ai-feedback-attach")
            }
            .opacity(isAttached ? 0 : 1)
            .allowsHitTesting(!isAttached)
            .accessibilityHidden(isAttached)
            thanks
                .opacity(isAttached ? 1 : 0)
                .allowsHitTesting(isAttached)
                .accessibilityHidden(!isAttached)
        }
        .font(.footnote)
        .animation(.easeOut(duration: 0.2), value: isAttached)
        .task {
            // 等展开的动画走完再查赠点，不和它抢主线程；查到过的不会再查
            guard (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
            await points?.refreshImproveGift()
        }
    }

    /// 「帮忙改进 AI」现在能送几点；开关已经打开、领过了、还没查到时为 nil，只说谢谢。
    private var giftPoints: Int? {
        guard let feedback, !feedback.isImproveEnabled else { return nil }
        return points?.improveGiftPoints
    }

    /// 交完以后的一句谢谢；还能领赠点时下面多一行，点了去「帮忙改进 AI」。
    @ViewBuilder
    private var thanks: some View {
        let received = Text(AccountLocalization.string("ai.feedback.attached", locale: locale))
            .foregroundStyle(.secondary)
        if let giftPoints {
            NavigationLink(value: AIChatRoute.aiImprove) {
                VStack(alignment: .leading, spacing: 3) {
                    received
                    HStack(spacing: 4) {
                        Text(AccountLocalization.formatted(
                            "ai.feedback.attached.gift", value: String(giftPoints), locale: locale
                        ))
                        .fontWeight(.semibold)
                        .underline()
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ai-feedback-improve-gift")
        } else {
            received
                .accessibilityIdentifier("ai-feedback-attached")
        }
    }

    /// 答应附上。
    private func attach() {
        guard let feedback else { return }
        AppHaptics.play(.success)
        feedback.attachSample(turnID: mark.turnID)
        feedback.reconcileSoon(container: modelContext.container)
    }
}

// MARK: - 红圈

extension View {
    /// 选了对应的原因时，用红笔把这一处圈住；不占地方，也不挡点按。
    ///
    /// - Parameters:
    ///   - mark: 这一轮的赞踩；不圈时为 nil。
    ///   - reasons: 选了其中哪一个都圈这一处。
    ///   - outset: 圈比内容往外多出多少。
    func aiFeedbackRing(
        _ mark: AIFeedbackMark?, for reasons: Set<AIFeedbackReason>, outset: CGSize = CGSize(width: 6, height: 5)
    ) -> some View {
        overlay {
            if let mark {
                AIFeedbackRingOverlay(mark: mark, reasons: reasons)
                    .padding(.horizontal, -outset.width)
                    .padding(.vertical, -outset.height)
            }
        }
    }
}

/// 一处红圈：选中时从起笔画到收笔，取消时淡掉。只有它自己跟着选项变，纸条不动。没圈过之前不创建。
private struct AIFeedbackRingOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 这一轮的赞踩。
    let mark: AIFeedbackMark

    /// 选了哪几个原因就圈。
    let reasons: Set<AIFeedbackReason>

    /// 是否已经摆到界面上；之后才圈的要一笔画出来，翻回来时就圈着的直接是画好的。
    @State private var hasAppeared = false

    /// 是否圈过；圈过以后留着，再圈时不用重新创建。
    @State private var isCreated = false

    var body: some View {
        if mark.rating == .down {
            let isOn = mark.isPicked(anyOf: reasons)
            ZStack {
                if isOn || isCreated {
                    AIFeedbackRingStroke(isOn: isOn, drawsFirst: hasAppeared, reduceMotion: reduceMotion)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transition(.opacity)
            .onAppear { hasAppeared = true }
            .onChange(of: isOn) { _, _ in isCreated = true }
        }
    }
}

/// 把红圈交给系统的渲染进程画：SwiftUI 的 `trim` 要在主线程逐帧重画，画的时候会卡住滚动和别的动画。
private struct AIFeedbackRingStroke: UIViewRepresentable {
    /// 是否圈上。
    let isOn: Bool

    /// 创建时就圈着的，要不要一笔画出来。
    let drawsFirst: Bool

    /// 开了「减弱动态效果」时整圈淡入，不一笔画出来。
    let reduceMotion: Bool

    func makeUIView(context: Context) -> AIFeedbackRingView {
        // 从没圈上开始，紧接着的 `updateUIView` 会把它画出来
        AIFeedbackRingView(isOn: isOn && !drawsFirst)
    }

    func updateUIView(_ view: AIFeedbackRingView, context: Context) {
        view.setOn(isOn, reduceMotion: reduceMotion)
    }
}

/// 一圈红线，见 `AIFeedbackRingStroke`。
private final class AIFeedbackRingView: UIView {
    override static var layerClass: AnyClass { CAShapeLayer.self }

    /// 是否圈上。
    private var isOn: Bool

    /// 创建。
    ///
    /// - Parameter isOn: 是否已经圈上；翻回之前点过踩的一轮时直接是画好的，不重播。
    init(isOn: Bool) {
        self.isOn = isOn
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        ring?.fillColor = nil
        ring?.lineWidth = 2
        ring?.lineCap = .round
        ring?.lineJoin = .round
        ring?.opacity = isOn ? 1 : 0
        updateColor()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: Self, _) in
            view.updateColor()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// 画线的图层，就是这个视图自己的图层。
    private var ring: CAShapeLayer? { layer as? CAShapeLayer }

    override func layoutSubviews() {
        super.layoutSubviews()
        ring?.path = AIFeedbackRing().path(in: bounds).cgPath
    }

    /// 圈上或擦掉；没变时不动。
    ///
    /// - Parameters:
    ///   - isOn: 是否圈上。
    ///   - reduceMotion: 只淡入淡出，不一笔画出来。
    func setOn(_ isOn: Bool, reduceMotion: Bool) {
        guard isOn != self.isOn, let ring else { return }
        self.isOn = isOn
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = ring.presentation()?.opacity ?? ring.opacity
        ring.opacity = isOn ? 1 : 0
        if isOn, !reduceMotion {
            ring.removeAnimation(forKey: "opacity")
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.duration = 0.42
            draw.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.3, 1)
            ring.add(draw, forKey: "strokeEnd")
        } else {
            fade.duration = 0.18
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ring.add(fade, forKey: "opacity")
        }
    }

    /// 图层的颜色不会自己跟着深浅色变，要重新取一次。
    private func updateColor() {
        ring?.strokeColor = UIColor(resource: .ledgerRed).resolvedColor(with: traitCollection).cgColor
    }
}

/// 老师批作业那样随手一圈：略扁，收笔压过起笔，不封口。
struct AIFeedbackRing: Shape {
    func path(in rect: CGRect) -> Path {
        /// 按这一处的宽高取点，坐标是占宽高的比例。
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        var path = Path()
        path.move(to: point(0.88, 0.14))
        path.addCurve(to: point(0.07, 0.30), control1: point(0.62, 0.01), control2: point(0.22, 0.03))
        path.addCurve(to: point(0.58, 0.93), control1: point(-0.06, 0.58), control2: point(0.24, 0.92))
        path.addCurve(to: point(0.97, 0.42), control1: point(0.88, 0.94), control2: point(1.04, 0.70))
        path.addCurve(to: point(0.38, 0.09), control1: point(0.92, 0.22), control2: point(0.70, 0.06))
        return path
    }
}
