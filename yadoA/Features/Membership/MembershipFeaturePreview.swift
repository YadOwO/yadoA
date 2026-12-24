import SwiftUI

/// 会员功能：非会员点到锁住的入口时，先弹的功能演示讲的是哪一个。
///
/// 每个功能一句话说明、一段用示例数据自己动起来的演示、几条打勾的要点；文案键按 `membership.preview.<rawValue>.*` 排。
enum MembershipFeature: String, Identifiable, CaseIterable {
    /// 图表页右上角的分类统计（环形图）。
    case categoryBreakdown

    /// 账户页汇总卡点进去的资产分析。
    case assetAnalysis

    /// 订阅页的日历和不限个数。概览人人都有，免费版最多 3 个；非会员点「日历」或记满后点「+」时演示。
    case subscriptions

    /// 周期记账不限条数（免费版 3 条）。
    case recurringRules

    /// 多币种：记账时用外币，以及建外币账户。
    case foreignCurrency

    /// 账单里的年度报告：一年的收支写成一页，12 个月一排看下来。月度报告免费。
    case yearReport

    /// 设置里的「导出为 Excel」：记录导成一张 xlsx 表格。备份导出和恢复、从其他 App 导入都免费。
    case excelExport

    /// 预算页的分类预算：给餐饮、购物这些单独设每月预算。每月总预算免费。
    case categoryBudgets

    /// 会员专属的模型 DeepSeek；非会员在模型选择页或聊天页的模型菜单里点它时演示。
    case deepSeek

    var id: String { rawValue }

    /// 演示页大标题的本地化键。
    var titleKey: String { "membership.preview.\(rawValue).title" }

    /// 标题下一句话说明的本地化键。
    var detailKey: String { "membership.preview.\(rawValue).detail" }

    /// 演示下面打勾的几条要点的本地化键。
    var pointKeys: [String] {
        let count = switch self {
        case .categoryBreakdown, .assetAnalysis, .subscriptions, .foreignCurrency, .yearReport, .excelExport: 3
        case .recurringRules, .categoryBudgets, .deepSeek: 2
        }
        return (1 ... count).map { "membership.preview.\(rawValue).point\($0)" }
    }

    /// 免费版的上限：订阅、周期记账的要点里要写这个数；其他功能为 nil。
    var freeLimit: Int? {
        switch self {
        case .subscriptions: MembershipLimits.freeSubscriptions
        case .recurringRules: MembershipLimits.freeRecurringRules
        case .categoryBreakdown, .assetAnalysis, .foreignCurrency, .yearReport, .excelExport, .categoryBudgets, .deepSeek: nil
        }
    }
}

extension View {
    /// 非会员点到会员功能时，用弹层打开这个功能的演示；底部「开通会员」在演示上面全屏打开会员页。
    /// 会员页点关闭回到演示；开通后看完仪式点「收下」，演示和会员页一起收起，回到原来的页面。
    ///
    /// 已经是会员的入口直接进功能，不要挂它。「我的」页会员卡、AI 回复里的「开通会员」本来就是去开通的，仍然直接用 `membershipSheet(isPresented:)`。
    ///
    /// - Parameters:
    ///   - feature: 要演示的功能。
    ///   - isPresented: 是否显示。
    ///   - onDismiss: 演示收起后要做的事；开没开通都会调用，由调用方自己看会员状态。
    /// - Returns: 带演示弹层的视图。
    func membershipFeaturePreview(
        _ feature: MembershipFeature,
        isPresented: Binding<Bool>,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            MembershipFeaturePreviewSheet(feature: feature)
        }
    }
}

/// 会员功能演示页：顶上「会员功能」小标、标题和一句话说明，中间是真组件加示例数据的演示，下面几条要点，底部固定「开通会员」。
///
/// 弹层高度按内容定（内容太高时到满屏为止，可以滚）；点「开通会员」后在上面全屏打开会员页。
/// 演示区右上角写「示例」，免得以为是自己的账；演示不能点、不震动，读屏只念一句「示例演示」，内容靠标题和要点讲清楚。
struct MembershipFeaturePreviewSheet: View {
    @Environment(MembershipStore.self) private var store: MembershipStore?
    /// AI 点数，DeepSeek 的要点里要写每句几点；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var aiPoints: AIPointsStore?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode

    /// 要演示的功能。
    let feature: MembershipFeature

    /// 是否打开会员页。
    @State private var showsMembership = false

    /// 是否已经开通并在仪式里点了「收下」。
    @State private var didAcceptWelcome = false

    /// 可滚动部分（标题、演示、要点）的内容高度；还没量到时为 nil。
    @State private var contentHeight: CGFloat?

    /// 底部按钮区的高度。
    @State private var footerHeight: CGFloat = 0

    /// 弹层底部的安全区高度（Home 指示条）。
    @State private var bottomInset: CGFloat = 0

    /// 顶栏（关闭按钮）的高度。
    private static let topBarHeight: CGFloat = 56

    /// 还没量到内容高度时先用的弹层高度，接近大多数演示的实际高度，量到后变化不明显。
    private static let estimatedHeight: CGFloat = 680

    var body: some View {
        preview
            .presentationDetents(detents)
            .presentationDragIndicator(.visible)
            // 开通后点「收下」：关掉演示，盖在上面的会员页跟着一起往下收，回到原来的页面，那一页的会员印接着盖下来
            .membershipSheet(isPresented: $showsMembership) {
                didAcceptWelcome = true
                dismiss()
            }
            .onChange(of: showsMembership) { _, isShown in
                // 兜底：系统只收起了会员页、演示还留着时，再把演示也关掉
                if !isShown, didAcceptWelcome {
                    dismiss()
                }
            }
    }

    /// 演示页的弹层高度：顶栏 + 内容 + 底部按钮 + 安全区。
    private var detents: Set<PresentationDetent> {
        guard let contentHeight else { return [.height(Self.estimatedHeight)] }
        return [.height((Self.topBarHeight + contentHeight + footerHeight + bottomInset).rounded(.up))]
    }

    // MARK: - 演示页

    /// 顶栏、可滚动的标题演示要点、固定在底部的按钮。
    private var preview: some View {
        VStack(spacing: 0) {
            topBar

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    demo
                        .padding(.top, 18)
                    points
                        .padding(.top, 20)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height
            } action: { _, height in
                contentHeight = height
            }

            footer
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
        }
        .readableContentWidth()
        .background(Color(.paperBackground).ignoresSafeArea())
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
        .accessibilityIdentifier("membership-preview-\(feature.rawValue)")
    }

    /// 顶栏：左边关闭，和会员页的关闭按钮一个样子。
    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Label(text("common.close"), systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color(.paperSurface)))
            }
            .accessibilityIdentifier("membership-preview-close")
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .frame(height: Self.topBarHeight, alignment: .top)
    }

    /// 「会员功能」小标、衬线大标题、一句话说明。
    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                HandDrawnTick()
                    .frame(width: 15, height: 9)
                    .accessibilityHidden(true)
                Text(text("membership.preview.badge"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(text(feature.titleKey))
                .font(.system(.title, design: .serif, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(detailText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    /// 这个功能的演示。
    @ViewBuilder
    private var demo: some View {
        switch feature {
        case .categoryBreakdown:
            CategoryBreakdownFeatureDemo()
        case .assetAnalysis:
            AssetAnalysisFeatureDemo()
        case .subscriptions:
            SubscriptionsFeatureDemo()
        case .recurringRules:
            RecurringRulesFeatureDemo()
        case .foreignCurrency:
            ForeignCurrencyFeatureDemo()
        case .yearReport:
            YearReportFeatureDemo()
        case .excelExport:
            ExcelExportFeatureDemo()
        case .categoryBudgets:
            CategoryBudgetsFeatureDemo()
        case .deepSeek:
            DeepSeekFeatureDemo()
        }
    }

    /// 打勾的要点，红勾在演示放完一轮前依次写出。
    private var points: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(pointTexts.enumerated()), id: \.offset) { index, point in
                MembershipFeaturePoint(text: point, delay: 0.5 + Double(index) * 0.16)
            }
        }
        .padding(.horizontal, 6)
    }

    /// 底部：「开通会员」和一行新人价、每月点数。
    private var footer: some View {
        VStack(spacing: 9) {
            Button {
                AppHaptics.play(.tap)
                showsMembership = true
            } label: {
                Text(text("membership.preview.join"))
                    .font(.system(size: 17, weight: .semibold))
                    .onAccentForeground()
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Capsule().fill(Color.accentColor))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("membership-preview-join")

            Text(finePrint)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .task {
            // 底部那行新人价要用 StoreKit 的价格；会员页自己也会再刷新一次
            await store?.refresh()
        }
    }

    // MARK: - 文案

    /// 打勾的几条要点；DeepSeek 的两条带点数，按服务端给的现算，还没取到档位列表时不写。
    private var pointTexts: [String] {
        guard feature == .deepSeek else { return feature.pointKeys.map { formatted($0) } }
        let tierList = aiPoints?.tierList
        let monthlyPoints = store?.monthlyPoints ?? MembershipStore.defaultMonthlyPoints
        return [
            DeepSeekTierValue.cost(in: tierList, locale: locale),
            DeepSeekTierValue.monthly(points: monthlyPoints, in: tierList, locale: locale),
        ].compactMap(\.self)
    }

    /// 一句话说明：订阅、周期记账带上免费版上限，外币写账本币种的名字。
    private var detailText: String {
        if feature == .foreignCurrency {
            return AccountLocalization.formatted(
                feature.detailKey,
                value: BookkeepingCurrency.displayName(for: ledgerCurrencyCode, locale: locale),
                locale: locale
            )
        }
        return formatted(feature.detailKey)
    }

    /// 按钮下面一行：有新人首年优惠时写「新人首年 ¥88 · 每月还送 300 点」，否则只写每月点数。
    private var finePrint: String {
        let points = (store?.monthlyPoints ?? MembershipStore.defaultMonthlyPoints).formatted(.number.locale(locale))
        if let intro = store?.offers.first(where: { $0.plan.period == .year })?.activeIntroOffer {
            return String(format: text("membership.preview.fine.intro_format"), locale: locale, intro.displayPrice, points)
        }
        return AccountLocalization.formatted("membership.preview.fine.points_format", value: points, locale: locale)
    }

    /// 带免费版上限的文案；没有上限的功能直接取文案。
    private func formatted(_ key: String) -> String {
        guard let limit = feature.freeLimit else { return text(key) }
        return AccountLocalization.formatted(key, value: limit.formatted(.number.locale(locale)), locale: locale)
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 演示页的一条要点：左边一个红勾按笔顺写出，右边一句话。
private struct MembershipFeaturePoint: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 已本地化的要点。
    let text: String

    /// 进场后多久开始写红勾（秒）。
    let delay: Double

    @State private var progress: CGFloat = 0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            HandDrawnTick(progress: progress)
                .frame(width: 18, height: 11)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task {
            guard !reduceMotion else {
                progress = 1
                return
            }
            try? await Task.sleep(for: .seconds(delay))
            withAnimation(.easeOut(duration: 0.36)) { progress = 1 }
        }
    }
}

// MARK: - 演示的共用部件

/// 演示外框：墨线手绘框（自带方框的卡片可以不画），右上角压一个铅笔小字「示例」，加上“手指”提示。
///
/// 里面的内容不能点、不震动；读屏把整块当成一个元素，只念「示例演示」。
struct FeatureDemoFrame<Content: View>: View {
    @Environment(\.locale) private var locale

    /// 方框的笔迹种子。
    let seed: UInt64

    /// 是否画方框；里面放的是自带方框的卡片时为 false，只留内边距为 0。
    var drawsBox = true

    /// “手指”这一下点在哪。
    let tap: FeatureDemoTap

    /// 演示内容。
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, drawsBox ? 18 : 0)
            .padding(.vertical, drawsBox ? 16 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if drawsBox {
                    HandDrawnBox(cornerRadius: 22, seed: seed)
                        .stroke(
                            Color.primary.opacity(0.85),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                        )
                }
            }
            .overlay(alignment: .topTrailing) {
                // 压在方框上沿：纸色垫底把线断开一小段
                Text(AccountLocalization.string("membership.preview.sample", locale: locale))
                    .font(.caption2.weight(.semibold))
                    .tracking(1)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .background(Color(.paperBackground))
                    .offset(x: -18, y: -7)
            }
            .modifier(FeatureDemoFinger(tap: tap))
            .allowsHitTesting(false)
            .environment(\.appHapticsMuted, true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AccountLocalization.string("membership.preview.sample.accessibility", locale: locale))
    }
}

/// 演示里“手指”这一下：点哪个目标、第几下（同一个目标连点两次也要重新按下去）。
struct FeatureDemoTap: Equatable {
    /// 要点的目标，见 `featureDemoTapTarget(_:)`；为 nil 时不显示。
    var targetID: String?

    /// 第几下。
    var count = 0

    /// 点一下某个目标。
    ///
    /// - Parameter id: 目标。
    mutating func press(_ id: String) {
        targetID = id
        count += 1
    }
}

/// 演示里可以被“手指”点的控件位置，按目标收集。
nonisolated struct FeatureDemoTapTargetsKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// 把这个控件登记成演示里“手指”能点的目标；不在演示里时没有任何效果。
    ///
    /// - Parameter id: 目标，演示用 `FeatureDemoTap.press(_:)` 点它。
    func featureDemoTapTarget(_ id: String) -> some View {
        anchorPreference(key: FeatureDemoTapTargetsKey.self, value: .bounds) { [id: $0] }
    }
}

/// 演示里的“手指”：一个淡墨圆点落到目标上按一下再抬起，告诉人这里能点。
private struct FeatureDemoFinger: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 这一下点在哪。
    let tap: FeatureDemoTap

    /// 是否按下。
    @State private var isPressed = false

    func body(content: Content) -> some View {
        content
            .overlayPreferenceValue(FeatureDemoTapTargetsKey.self) { anchors in
                GeometryReader { proxy in
                    if let id = tap.targetID, let anchor = anchors[id] {
                        let rect = proxy[anchor]
                        Circle()
                            .fill(Color.primary.opacity(0.16))
                            .overlay(Circle().stroke(Color.primary.opacity(0.28), lineWidth: 1.5))
                            .frame(width: 30, height: 30)
                            .scaleEffect(isPressed ? 1 : 0.6)
                            .opacity(isPressed ? 1 : 0)
                            // 落在目标左边偏中一点：图例、列表行这种很宽的目标，手指不会落在一整行正中
                            .position(x: rect.minX + min(rect.width / 2, 46), y: rect.midY)
                            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: rect)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .task(id: tap.count) {
                guard tap.count > 0, !reduceMotion else { return }
                withAnimation(.easeOut(duration: 0.15)) { isPressed = true }
                try? await Task.sleep(for: .milliseconds(340))
                withAnimation(.easeIn(duration: 0.25)) { isPressed = false }
            }
    }
}

/// 免费版上限那一道铅笔虚线：「免费版到这里」写在中间，后面的条目照样往下排。
struct FeatureDemoLimitLine: View {
    @Environment(\.locale) private var locale

    /// 笔迹种子。
    let seed: UInt64

    var body: some View {
        HStack(spacing: 8) {
            rule(seed)
            Text(AccountLocalization.string("membership.preview.limitLine", locale: locale))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
            rule(seed &+ 1)
        }
        .padding(.vertical, 6)
    }

    /// 一段虚线。
    private func rule(_ seed: UInt64) -> some View {
        HandDrawnRule(seed: seed)
            .stroke(
                Color.primary.opacity(0.45),
                style: StrokeStyle(lineWidth: 1.1, lineCap: .round, dash: [3, 4])
            )
            .frame(height: 3)
    }
}

/// 演示自动播放用：等一会儿，被取消（弹层关掉、换成会员页）时返回 false，调用方就此停下。
///
/// - Parameter seconds: 等几秒。
/// - Returns: 是否等完。
func featureDemoPause(_ seconds: Double) async -> Bool {
    do {
        try await Task.sleep(for: .seconds(seconds))
        return true
    } catch {
        return false
    }
}

#if DEBUG
#Preview("分类统计") {
    Color.clear.sheet(isPresented: .constant(true)) {
        MembershipFeaturePreviewSheet(feature: .categoryBreakdown)
    }
    .environment(\.locale, Locale(identifier: "zh-Hans"))
}

#Preview("订阅页") {
    Color.clear.sheet(isPresented: .constant(true)) {
        MembershipFeaturePreviewSheet(feature: .subscriptions)
    }
    .environment(\.locale, Locale(identifier: "zh-Hans"))
}

#Preview("导出为 Excel") {
    Color.clear.sheet(isPresented: .constant(true)) {
        MembershipFeaturePreviewSheet(feature: .excelExport)
    }
    .environment(\.locale, Locale(identifier: "zh-Hans"))
}

#Preview("Foreign currency") {
    Color.clear.sheet(isPresented: .constant(true)) {
        MembershipFeaturePreviewSheet(feature: .foreignCurrency)
    }
    .environment(\.locale, Locale(identifier: "en"))
}
#endif
