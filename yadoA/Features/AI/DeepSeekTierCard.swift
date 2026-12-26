import SwiftUI

/// 模型选择页上的 DeepSeek 卡片：别的档位是铅笔方框，它是一片墨海，水面上浮着一条手绘鲸鱼，会员名字旁盖着会员印。
///
/// 打开页面时鲸鱼不会呆呆地摆在卡片里：前几次由整页的入场动画开场（`DeepSeekEntrance`），以后从水里探出来。
/// 选中时鲸鱼一头扎下去，墨水涨满整张卡，水漫过的字反成纸色，鲸鱼再游回来，对勾跟着写上；换成别的模型时水退回去。
/// 整张卡可点，选中前要不要先开会员、先同意由外面处理（见 `aiModelTierChooser(scope:picked:)`）。
struct DeepSeekTierCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 会员状态，取每月送多少点；预览中没有注入时按默认的 300 点写。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 服务端的档位列表，用来取每句点数、和精准比差多少。
    let tierList: AIModelTierList

    /// 按当前余额还能说几句；还没取到余额时为 nil，不显示。
    let turnsLeft: Int?

    /// 是否为当前使用的档位。
    let isSelected: Bool

    /// 所在页面的入场动画；单独展示卡片时不传。
    var entrance: DeepSeekEntrance?

    /// 是否为入场动画里泡在水下的那一份：只有纸色的字和方框，水和鲸鱼由整页的那一层画。
    var isSubmergedCopy = false

    /// 点了这张卡。
    let onPick: () -> Void

    /// 下半截文字的高度，水面停在它上面一点；量到之前先按标准字号算。
    @State private var lowerHeight: CGFloat = 102

    /// 卡片在页面里的位置，入场动画据此把海收进来。
    @State private var cardFrame: CGRect = .zero

    /// 对勾写到多少；选中后等鲸鱼游回来才写。
    @State private var tickProgress: CGFloat = 0

    /// 鲸鱼画板的宽度。
    private static let whaleWidth: CGFloat = 110

    /// 四周的留白。
    private static let inset: CGFloat = 20

    /// 手绘方框的笔迹种子；入场时海收进来的边用同一个，正好和方框合上。
    static let boxSeed = "ai.tier.deepseek".handDrawnSeed

    /// 要不要按选中来画。入场动画还没放完就选了它的，等海收进卡片再扎下去。
    private var showsSelected: Bool {
        isSelected && entrance?.isRunning != true
    }

    /// 会员印盖上没有。
    private var showsSeal: Bool {
        entrance?.showsSeal ?? true
    }

    var body: some View {
        if isSubmergedCopy {
            submergedCopy
        } else {
            card
        }
    }

    /// 入场动画里泡在水下的那一份。
    private var submergedCopy: some View {
        labels(.underwater)
            .overlay {
                HandDrawnBox(cornerRadius: 16, seed: Self.boxSeed)
                    .stroke(
                        Color(.onInkSea).opacity(0.4),
                        style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
                    )
                    // 海收进卡片以后就用不着了，盖章时一起淡掉
                    .opacity(showsSeal ? 0 : 1)
                    .animation(.easeOut(duration: 0.3), value: showsSeal)
            }
    }

    /// 平时的卡片。
    private var card: some View {
        Button(action: onPick) {
            InkSeaSurface(
                isSelected: showsSelected,
                seed: Self.boxSeed,
                motion: entrance?.cardMotion,
                showsWater: entrance?.isRunning != true,
                layout: seaLayout
            ) { tone in
                labels(tone)
            }
            .overlay(alignment: .topTrailing) { tick }
            .contentShape(Rectangle())
        }
        .buttonStyle(InkSeaPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("ai-tier-deepseek")
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(DeepSeekEntrance.pageSpace))
        } action: { cardFrame = $0 }
        .onChange(
            of: DeepSeekEntrance.Placement(origin: cardFrame.origin, sea: seaLayout(cardFrame.size))
        ) { _, placement in
            guard cardFrame.width > 0 else { return }
            entrance?.place(placement)
        }
        .task(id: showsSelected) { await followSelection() }
    }

    /// 平时水面停在下半截文字上面一点，鲸鱼靠右，肚子泡在水里。
    private func seaLayout(_ size: CGSize) -> InkSeaLayout {
        let restLevel = max(60, size.height - Self.inset - 8 - lowerHeight)
        let whale = CGRect(
            x: size.width - Self.whaleWidth - 44,
            y: restLevel - 63,
            width: Self.whaleWidth,
            height: Self.whaleWidth * InkWhale.heightRatio
        )
        return InkSeaLayout(size: size, restLevel: restLevel, whale: whale)
    }

    // MARK: - 文字

    /// 上半截是名字和点数，下半截是特点；中间空出来给水面和鲸鱼。
    private func labels(_ tone: InkSeaTone) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                title(tone)
                pointsLine(tone)
                    // 右边留给鲸鱼
                    .padding(.trailing, Self.whaleWidth + 30)
            }
            Spacer(minLength: 40)
            features(tone)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { lowerHeight = $0 }
        }
        .padding(.horizontal, Self.inset)
        .padding(.top, 18)
        .padding(.bottom, Self.inset)
        .frame(maxWidth: .infinity, minHeight: 236, alignment: .topLeading)
    }

    /// 名字，会员专属时旁边盖一枚小会员印。
    private func title(_ tone: InkSeaTone) -> some View {
        HStack(spacing: 9) {
            Text(text(AIModelTier.deepseek.titleKey))
                .font(.system(.title3, design: .serif, weight: .semibold))
                .foregroundStyle(tone.primary)
            if tierList.isMembersOnly(.deepseek) {
                // 入场动画收尾时才盖上：印先重重落下，字跟着显出来
                HStack(spacing: 5) {
                    MembershipSealFace(size: 17, seed: 5)
                        .rotationEffect(.degrees(showsSeal ? -7 : -15))
                        .scaleEffect(showsSeal ? 1 : 1.75)
                        .opacity(showsSeal ? 1 : 0)
                        .animation(showsSeal ? .spring(duration: 0.3, bounce: 0.35) : nil, value: showsSeal)
                        .accessibilityHidden(true)
                    Text(text("ai.tier.membersOnly"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(tone.primary)
                        .opacity(showsSeal ? 1 : 0)
                        .animation(showsSeal ? .easeOut(duration: 0.25).delay(0.08) : nil, value: showsSeal)
                }
            }
        }
        // 右上角留给对勾
        .padding(.trailing, 36)
    }

    /// “每句 3 点 · 余额可说 32 句”；余额不够说一句时写明不够。
    @ViewBuilder
    private func pointsLine(_ tone: InkSeaTone) -> some View {
        if let pointsPerTurn = tierList.pointsPerTurn(for: AIModelTier.deepseek.rawValue) {
            Text(pointsText(pointsPerTurn: pointsPerTurn))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(tone.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 拼好的点数信息。
    ///
    /// - Parameter pointsPerTurn: 每句扣的点数。
    private func pointsText(pointsPerTurn: Int) -> String {
        let perTurn = AccountLocalization.formatted("ai.tier.perTurn", value: number(pointsPerTurn), locale: locale)
        guard let turnsLeft else { return perTurn }
        let left = turnsLeft > 0
            ? AccountLocalization.formatted("ai.tier.turnsLeft", value: number(turnsLeft), locale: locale)
            : text("ai.tier.turnsLeft.none")
        return "\(perTurn) · \(left)"
    }

    /// 一句话特点，和两条带点数的具体说明。
    private func features(_ tone: InkSeaTone) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(text(AIModelTier.deepseek.summaryKey))
                .font(.subheadline)
                .foregroundStyle(tone.primary)
                .fixedSize(horizontal: false, vertical: true)
            if let savings = DeepSeekTierValue.savings(in: tierList, locale: locale) {
                featureRow(savings, symbol: "minus.circle", tone: tone)
            }
            if showsMonthlyPoints,
               let monthly = DeepSeekTierValue.monthly(points: monthlyPoints, in: tierList, locale: locale) {
                featureRow(monthly, symbol: "gift", tone: tone)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 一条说明：小图标加一句话。
    private func featureRow(_ line: String, symbol: String, tone: InkSeaTone) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(line)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(tone.secondary)
    }

    // MARK: - 对勾和触感

    /// 右上角的对勾，照笔顺写出来；只在墨水涨满后出现，所以用纸色。
    private var tick: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Color(.onInkSea))
            .mask(alignment: .leading) {
                GeometryReader { proxy in
                    Rectangle()
                        .frame(width: proxy.size.width * tickProgress)
                }
            }
            .padding(Self.inset)
            .accessibilityHidden(true)
    }

    /// 跟着选中状态走：刚选中时，水花溅起来和鲸鱼浮上来的那两下各震一次，随后写对勾；取消选中时对勾立刻收掉。
    ///
    /// 打开页面时就是选中的，或开了「减弱动态效果」，直接显示对勾，不震。
    private func followSelection() async {
        guard showsSelected else {
            hasAppeared = true
            withAnimation(.easeOut(duration: 0.15)) { tickProgress = 0 }
            return
        }
        guard hasAppeared, !reduceMotion else {
            hasAppeared = true
            tickProgress = 1
            return
        }
        guard await pause(InkSeaMotion.Timeline.splash) else { return }
        AppHaptics.play(.landing)
        guard await pause(InkSeaMotion.Timeline.settled - InkSeaMotion.Timeline.splash) else { return }
        AppHaptics.play(.tap)
        withAnimation(.easeOut(duration: 0.34)) { tickProgress = 1 }
    }

    /// 这张卡是否已经按打开页面时的状态摆好；之后的变化才播动画的触感。
    @State private var hasAppeared = false

    /// 等一会儿。
    ///
    /// - Parameter seconds: 秒数。
    /// - Returns: 等待期间任务被取消（又换了模型、页面关了）时为 false。
    private func pause(_ seconds: Double) async -> Bool {
        (try? await Task.sleep(for: .seconds(seconds))) != nil
    }

    // MARK: - 文案

    /// 会员每月送的点数。
    private var monthlyPoints: Int {
        membership?.monthlyPoints ?? MembershipStore.defaultMonthlyPoints
    }

    /// 是否写「每月送的点数够说几句」：送的会员只有会员功能，不带每月点数，不写。
    private var showsMonthlyPoints: Bool {
        membership?.membership?.isGift != true
    }

    /// 按界面语言写一个数。
    private func number(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 墨海卡片按下去的样子：微微缩一点，松手弹回来。
private struct InkSeaPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.4), value: configuration.isPressed)
    }
}

/// DeepSeek 值在哪：模型选择页的卡片和会员功能演示共用的几句话，数字都按服务端给的点数现算。
enum DeepSeekTierValue {
    /// “比精准每句少 1 点”；没有精准、或并不比精准便宜时为 nil。
    ///
    /// - Parameters:
    ///   - tierList: 服务端的档位列表。
    ///   - locale: 界面语言。
    static func savings(in tierList: AIModelTierList, locale: Locale) -> String? {
        guard let saved = savedPoints(in: tierList) else { return nil }
        return AccountLocalization.formatted(
            "ai.tier.deepseek.savings", value: saved.formatted(.number.locale(locale)), locale: locale
        )
    }

    /// “每句 3 点，比精准少 1 点”；不比精准便宜时只写每句几点，还没取到档位列表时为 nil。
    ///
    /// - Parameters:
    ///   - tierList: 服务端的档位列表。
    ///   - locale: 界面语言。
    static func cost(in tierList: AIModelTierList?, locale: Locale) -> String? {
        guard let tierList, let points = tierList.pointsPerTurn(for: AIModelTier.deepseek.rawValue) else { return nil }
        let perTurn = points.formatted(.number.locale(locale))
        guard let saved = savedPoints(in: tierList) else {
            return AccountLocalization.formatted("ai.tier.perTurn", value: perTurn, locale: locale)
        }
        let format = AccountLocalization.string("membership.preview.deepSeek.point1", locale: locale)
        return String(format: format, locale: locale, perTurn, saved.formatted(.number.locale(locale)))
    }

    /// “会员每月送的 300 点，够说 100 句”；不扣点或还没取到档位列表时为 nil。
    ///
    /// - Parameters:
    ///   - points: 会员每月送的点数。
    ///   - tierList: 服务端的档位列表。
    ///   - locale: 界面语言。
    static func monthly(points: Int, in tierList: AIModelTierList?, locale: Locale) -> String? {
        guard let perTurn = tierList?.pointsPerTurn(for: AIModelTier.deepseek.rawValue), perTurn > 0 else { return nil }
        let turns = points / perTurn
        guard turns > 0 else { return nil }
        let format = AccountLocalization.string("membership.preview.deepSeek.point2", locale: locale)
        return String(
            format: format, locale: locale,
            points.formatted(.number.locale(locale)), turns.formatted(.number.locale(locale))
        )
    }

    /// 每句比精准少扣几点；没有精准或不更便宜时为 nil。
    private static func savedPoints(in tierList: AIModelTierList) -> Int? {
        guard let deepSeek = tierList.pointsPerTurn(for: AIModelTier.deepseek.rawValue),
              let precise = tierList.pointsPerTurn(for: AIModelTier.precise.rawValue),
              precise > deepSeek
        else { return nil }
        return precise - deepSeek
    }
}

#Preview("DeepSeek 卡片") {
    @Previewable @State var isSelected = false
    DeepSeekTierCard(
        tierList: AIModelTierList(defaultTier: "standard", tiers: [
            .init(id: "standard", pointsPerTurn: 2, isAvailable: true),
            .init(id: "precise", pointsPerTurn: 4, isAvailable: true),
            .init(id: "deepseek", pointsPerTurn: 3, isAvailable: true, isMembersOnly: true),
        ]),
        turnsLeft: 32,
        isSelected: isSelected
    ) {
        isSelected.toggle()
    }
    .padding(20)
    .environment(\.locale, Locale(identifier: "zh-Hans"))
}
