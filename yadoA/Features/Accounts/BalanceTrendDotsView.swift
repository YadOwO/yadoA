import SwiftUI

/// 一排点：记过账的每一天是一颗豆子，高低是那天真实的金额；还没记的几天是空圈，停在最近一天的高度上。
///
/// 记满天数以后，豆子先落到线上各自的位置（`glide`），线从左往右画过来，划过的豆子随之淡掉（`drawn`）。
struct BalanceTrendDotsRow: View, Animatable {
    /// 线画到头以后再多走这么多，最后一颗豆子才来得及淡掉。
    static let drawnEnd = 1.15

    /// 线划过一颗豆子以后，再往前走多远它就全淡了。
    private static let fadeLength = 0.12

    /// 豆子画多大：原图宽约 16pt。
    private static let beanScale: CGFloat = 0.52

    /// 最左最右两颗离边多远。
    private static let inset: CGFloat = 5

    /// 要画的点。
    let dots: BalanceTrendDots

    /// 连成线以后各点的位置，见 `BalanceTrendDots.positions(on:)`；还没到连线的时候为空。
    var targets: [CGPoint] = []

    /// 0 停在一排里自己的格子上，1 落在线上。
    var glide = 0.0

    /// 线画到了哪里，0 到 1；豆子据此淡掉。
    var drawn = 0.0

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(glide, drawn) }
        set {
            glide = newValue.first
            drawn = newValue.second
        }
    }

    var body: some View {
        Canvas { context, size in
            let heights = dots.heights
            let slotCount = BalanceTrendDots.slotCount

            /// 一排里第几格、放多高。
            func slot(_ index: Int, height: Double) -> CGPoint {
                CGPoint(
                    x: Self.inset + (size.width - Self.inset * 2) * CGFloat(index) / CGFloat(slotCount - 1),
                    y: Self.inset + (size.height - Self.inset * 2) * CGFloat(1 - height)
                )
            }

            for (index, height) in heights.enumerated() {
                var center = slot(index, height: height)
                var opacity = 1.0
                if targets.indices.contains(index) {
                    let target = targets[index]
                    center.x += (target.x * size.width - center.x) * CGFloat(glide)
                    center.y += (target.y * size.height - center.y) * CGFloat(glide)
                    opacity = 1 - min(max((drawn - Double(target.x)) / Self.fadeLength, 0), 1)
                }
                var bean = context
                bean.opacity = opacity
                bean.translateBy(x: center.x, y: center.y)
                // 每颗歪的角度不一样，像随手点上去的；按位置定，重画时不变
                bean.rotate(by: .degrees(Double(index * 47 % 60) - 30))
                bean.scaleBy(x: Self.beanScale, y: Self.beanScale)
                bean.fill(BudgetInkStyle.bean, with: .color(.primary))
            }

            let restingHeight = heights.last ?? 0.5
            for index in heights.count ..< max(slotCount, heights.count) {
                let center = slot(index, height: restingHeight)
                context.stroke(
                    Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6)),
                    with: .color(.primary.opacity(0.3)),
                    lineWidth: 1.1
                )
            }
        }
        .accessibilityHidden(true)
    }

    /// 点下面那句「再记 3 天，就能连成走势」。
    ///
    /// - Parameters:
    ///   - dots: 现在的点。
    ///   - locale: 语言环境。
    static func remainingText(_ dots: BalanceTrendDots, locale: Locale) -> String {
        let days = dots.remainingDays
        return AccountLocalization.formatted(
            days == 1 ? "account.trend.dots.remaining.one" : "account.trend.dots.remaining",
            value: days.formatted(.number.locale(locale)),
            locale: locale
        )
    }
}

/// 从左往右露出走势的遮罩；四周多留一点，线的圆头不会被切掉。
private struct BalanceTrendReveal: Shape {
    /// 露出多少，0 到 1。
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let full = rect.insetBy(dx: -4, dy: -4)
        return Path(CGRect(x: full.minX, y: full.minY, width: full.width * min(max(progress, 0), 1), height: full.height))
    }
}

/// 账户页汇总卡片里的走势：没记满天数时是一排点，记满以后是一条没有坐标轴的线。
///
/// 画过点的用户记满天数后第一次看到这张卡片时，点落到线上、从左往右连成线，只有这一次；
/// 页面不在屏幕上时等着，中途切走下次从头再来。一直有线的用户看不到这一段。
struct AccountSummaryTrend<Accessory: View>: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 记满天数后的走势；还没记满时为 `nil`。
    let trend: BalanceTrendSeries?

    /// 最近记过账的几天。
    let dots: BalanceTrendDots?

    /// 页面是否露在外面。
    let isVisible: Bool

    /// 下面那行字右边的附加内容，例如向右的箭头。
    @ViewBuilder let accessory: () -> Accessory

    /// 画过点、还没连成线。
    @AppStorage(BalanceTrendDots.awaitsConnectionKey) private var awaitsConnection = false

    /// 豆子落到线上了多少。
    @State private var glide = 0.0

    /// 线画到了哪里。
    @State private var drawn = 0.0

    /// 该连线的时机：点变成线了，或回到这一页。
    private struct Trigger: Equatable {
        let isConnecting: Bool
        let isVisible: Bool
    }

    /// 这张卡片上有没有东西可画；没有时卡片不留这一块。
    ///
    /// - Parameters:
    ///   - trend: 记满天数后的走势。
    ///   - dots: 最近记过账的几天。
    static func hasContent(trend: BalanceTrendSeries?, dots: BalanceTrendDots?) -> Bool {
        trend?.canDraw == true || dots?.points.isEmpty == false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let trend, let first = trend.points.first, trend.canDraw {
                line(trend, since: first.date)
            } else if let dots, !dots.points.isEmpty {
                BalanceTrendDotsRow(dots: dots)
                    .frame(height: 34)
                caption {
                    Text(BalanceTrendDotsRow.remainingText(dots, locale: locale))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .onAppear { awaitsConnection = true }
            }
        }
    }

    /// 迷你走势和下面一行；正在连线时点盖在线上，那一行先说一声记满了。
    ///
    /// - Parameters:
    ///   - trend: 走势。
    ///   - since: 走势的第一天。
    @ViewBuilder
    private func line(_ trend: BalanceTrendSeries, since: Date) -> some View {
        let connectingDots = awaitsConnection ? dots.flatMap { $0.points.isEmpty ? nil : $0 } : nil
        let isConnecting = connectingDots != nil

        ZStack {
            BalanceTrendChart(series: trend, style: .sparkline)
                .mask { BalanceTrendReveal(progress: isConnecting ? drawn : 1) }
            if let connectingDots {
                BalanceTrendDotsRow(
                    dots: connectingDots,
                    targets: connectingDots.positions(on: trend),
                    glide: glide,
                    drawn: drawn
                )
            }
        }
        .frame(height: 44)
        .task(id: Trigger(isConnecting: isConnecting, isVisible: isVisible)) {
            guard isConnecting else { return }
            // 切走时先归位：下次回来一露面就是一排点，不会先闪一下画到一半的线
            guard isVisible else {
                glide = 0
                drawn = 0
                return
            }
            await connect()
        }

        caption {
            if isConnecting {
                Text(AccountLocalization.formatted(
                    "account.trend.dots.connected",
                    value: BalanceTrendDots.slotCount.formatted(.number.locale(locale)),
                    locale: locale
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
            } else {
                BalanceTrendChangeLine(series: trend, since: since)
            }
        }
    }

    /// 走势下面那一行：左边一句话，右边是附加内容。
    private func caption(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            content()
            Spacer(minLength: 8)
            accessory()
        }
    }

    /// 把点连成线：先停一下让人看清是那几个点，点落到线上，线从左往右画过，画完轻轻震一下，再换成「较某天」的变化。
    ///
    /// 减弱动态效果时不移动，直接换成线。
    private func connect() async {
        glide = 0
        drawn = 0
        guard await pause(0.8) else { return }
        guard !reduceMotion else {
            glide = 1
            drawn = BalanceTrendDotsRow.drawnEnd
            guard await pause(1.4) else { return }
            awaitsConnection = false
            return
        }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) { glide = 1 }
        guard await pause(0.46) else { return }
        withAnimation(.easeInOut(duration: 1)) { drawn = BalanceTrendDotsRow.drawnEnd }
        guard await pause(0.92) else { return }
        AppHaptics.play(.tap)
        guard await pause(1) else { return }
        withAnimation(.easeInOut(duration: 0.3)) { awaitsConnection = false }
    }

    /// 等一会儿；离开这一页时返回 `false`。
    private func pause(_ seconds: Double) async -> Bool {
        (try? await Task.sleep(for: .seconds(seconds))) != nil
    }
}

/// 资产分析页里没记满天数时的走势卡片内容：金额照样写，下面是一排点。
struct BalanceTrendDotsPanel: View {
    @Environment(\.locale) private var locale

    /// 金额上方的小标题，例如「净资产」。
    let title: String

    /// 走势，只用来取最后一天的金额。
    let series: BalanceTrendSeries

    /// 最近记过账的几天。
    let dots: BalanceTrendDots

    /// 标题要的选中状态；点不能选，一直是空的。
    @State private var selection = BalanceTrendSelection()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            BalanceTrendHeader(title: title, series: series, selection: selection, showsChange: false)
            VStack(alignment: .leading, spacing: 10) {
                BalanceTrendDotsRow(dots: dots)
                    .frame(height: 46)
                Text(BalanceTrendDotsRow.remainingText(dots, locale: locale))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

#if DEBUG
#Preview("走势 · 一排点") {
    let start = Date.now.addingTimeInterval(-3 * 86_400)
    let points = [1000, 940, 900, 780].enumerated().map { index, amount in
        BalanceTrendPoint(day: index, date: start.addingTimeInterval(Double(index) * 86_400), amount: Decimal(amount))
    }
    BalanceTrendDotsPanel(
        title: "净资产",
        series: BalanceTrendSeries(points: points, direction: .asset),
        dots: BalanceTrendDots(points: points)
    )
    .padding(24)
    .paperPage()
}
#endif
