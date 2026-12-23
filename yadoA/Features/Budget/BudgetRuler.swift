import SwiftUI

/// 定预算那把尺子的刻度：一小格多少钱、松手后停在多少的倍数上。
///
/// 按参照的大小选，让常见的预算落在尺子前半段、拖一两下就到；日元这类数字大的币种一格也跟着大。
struct BudgetRulerScale: Equatable {
    /// 一小格多少钱，是 2、10、20、100、200 这样的数。
    let step: Decimal

    /// 一小格多宽。
    static let tickWidth: CGFloat = 10

    /// 几小格一个大刻度，大刻度下面写数字。
    static let ticksPerMajor = 10

    /// 参照大约落在第几小格上。
    private static let typicalTicks: Decimal = 55

    /// 松手后停在它的倍数上，是半小格。
    var snap: Decimal { step / 2 }

    /// 拉豆子试花时，金额按它取整。
    var pullUnit: Decimal { max(step / 10, 1) }

    /// - Parameter typicalAmount: 参照的金额：现在的预算、上个月花的，或按币种估的一个数。
    init(typicalAmount: Decimal) {
        let target = max(typicalAmount, 1) / Self.typicalTicks
        var best: Decimal = 2
        var candidate: Decimal = 2
        // 2、10、20、100……里挑离目标最近的（按倍数比，不按差值比）
        while candidate <= 1_000_000_000 {
            for value in [candidate, candidate * 5] where Self.distance(value, target) < Self.distance(best, target) {
                best = value
            }
            candidate *= 10
        }
        step = best
    }

    /// 两个数差几倍，总是不小于 1。
    private static func distance(_ lhs: Decimal, _ rhs: Decimal) -> Decimal {
        lhs > rhs ? lhs / rhs : rhs / lhs
    }

    /// 尺子一共多少小格：至少 600 格，手动输入更大的数时跟着变长；总是大刻度的整数倍。
    ///
    /// - Parameter amount: 现在的金额。
    func tickCount(for amount: Decimal) -> Int {
        let ticks = BudgetMonthStatus.double(amount / step)
        // 再大的数也不画更长的尺子，数字照样是对的
        let needed = min(Int(ticks.rounded(.up)) + 100, 5_000)
        let major = Self.ticksPerMajor
        return max((needed + major - 1) / major * major, 600)
    }

    /// 金额离零多远。
    func offset(of amount: Decimal) -> CGFloat {
        CGFloat(BudgetMonthStatus.double(amount / step)) * Self.tickWidth
    }

    /// 尺子停在某个位置时是多少钱。
    ///
    /// 停在参照（例如上个月的支出）上时就是那个数，其余取到半小格的倍数。
    ///
    /// - Parameters:
    ///   - offset: 离零多远。
    ///   - references: 能吸住的参照。
    func amount(atOffset offset: CGFloat, references: [Decimal]) -> Decimal {
        if let reference = references.first(where: { abs(self.offset(of: $0) - offset) < 0.6 }) {
            return reference
        }
        let halves = Int((max(offset, 0) / Self.tickWidth * 2).rounded())
        return Decimal(halves) * snap
    }

    /// 松手后该停在哪：离参照不到一格就吸过去，否则停在半小格上。
    ///
    /// - Parameters:
    ///   - offset: 系统算出来惯性滑到的位置。
    ///   - references: 能吸住的参照。
    func snappedOffset(_ offset: CGFloat, references: [Decimal]) -> CGFloat {
        let nearest = references
            .map { self.offset(of: $0) }
            .min { abs($0 - offset) < abs($1 - offset) }
        if let nearest, abs(nearest - offset) < Self.tickWidth { return nearest }
        let half = Self.tickWidth / 2
        return max((offset / half).rounded() * half, 0)
    }
}

/// 尺子松手后的停靠规则，见 `BudgetRulerScale.snappedOffset(_:references:)`。
private struct BudgetRulerTargetBehavior: ScrollTargetBehavior {
    let scale: BudgetRulerScale
    let references: [Decimal]

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        target.rect.origin.x = scale.snappedOffset(target.rect.origin.x, references: references)
    }
}

/// 定预算的尺子：左右拖，中间那一格就是预算。上面的墨线由 `BudgetLineCanvas` 画。
///
/// 用系统的横向滚动，惯性、停靠和系统返回手势的先后都交给系统。
struct BudgetRuler: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode

    /// 刻度。
    let scale: BudgetRulerScale

    /// 能吸住的参照。
    let references: [Decimal]

    /// 预算金额；拖尺子时改它，手动输入改了它时尺子自己滑过去。
    @Binding var amount: Decimal

    /// 尺子现在离零多远，墨线跟着它变长变短。
    @Binding var offset: CGFloat

    /// 滚动位置。
    @State private var position = ScrollPosition(edge: .leading)

    /// 手指正在拖，或松手后还在滑。只有这时才由尺子决定金额。
    @State private var isUserScrolling = false

    /// 上一次震动时在第几小格，和什么时候震的。
    @State private var lastTick = 0
    @State private var lastTickDate = Date.distantPast

    var body: some View {
        GeometryReader { proxy in
            let tickCount = scale.tickCount(for: amount)
            let majorWidth = BudgetRulerScale.tickWidth * CGFloat(BudgetRulerScale.ticksPerMajor)
            // 每一段以大刻度为中心，第一段的中心是零；左右留白让零和最后一格都能停在正中间
            let sideWidth = max((proxy.size.width - majorWidth) / 2, 0)
            let majorCount = tickCount / BudgetRulerScale.ticksPerMajor + 1
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(0 ..< majorCount, id: \.self) { index in
                        segment(index, isLast: index == majorCount - 1)
                            .frame(width: majorWidth, height: proxy.size.height)
                    }
                }
                .frame(width: CGFloat(majorCount) * majorWidth, alignment: .leading)
                .padding(.horizontal, sideWidth)
            }
            .scrollIndicators(.hidden)
            .scrollPosition($position)
            .scrollTargetBehavior(BudgetRulerTargetBehavior(scale: scale, references: references))
            .onScrollPhaseChange { _, phase in
                isUserScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.x + geometry.contentInsets.leading
            } action: { _, newOffset in
                offset = newOffset
                guard isUserScrolling else { return }
                let newAmount = scale.amount(atOffset: newOffset, references: references)
                if newAmount != amount { amount = newAmount }
                tickHaptic(at: newOffset)
            }
            // 换了刻度（换一个分类来设）或第一次出现时，直接停在现在的金额上
            .onChange(of: scale, initial: true) { _, _ in
                position.scrollTo(x: scale.offset(of: amount))
            }
            .task(id: amount) { await followTypedAmount() }
            // 两头淡出，不会一刀切断
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.28),
                        .init(color: .black, location: 0.72),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AccountLocalization.string("budget.ruler.accessibility", locale: locale))
        .accessibilityValue(amount.formattedCurrency(locale: locale, currencyCode: currencyCode))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: amount += scale.step
            case .decrement: amount = max(amount - scale.step, 0)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("budget-ruler")
    }

    /// 手动输入或读屏改了金额：等输入停一下，再让尺子滑到新的金额上。
    ///
    /// 键盘上一位一位地输，每一位都滑一次的话，前一次还没滑完，后一次就会被系统忽略，尺子停在半路。
    /// 滑完再核对一次，没到位就直接放过去，尺子和数字不能对不上。
    private func followTypedAmount() async {
        guard !isUserScrolling, isOff(from: amount) else { return }
        guard (try? await Task.sleep(for: .milliseconds(180))) != nil, !isUserScrolling else { return }
        withAnimation(.snappy) { position.scrollTo(x: scale.offset(of: amount)) }
        guard (try? await Task.sleep(for: .milliseconds(700))) != nil else { return }
        if !isUserScrolling, isOff(from: amount) {
            position.scrollTo(x: scale.offset(of: amount))
        }
    }

    /// 尺子现在的位置是不是和金额对不上。
    private func isOff(from amount: Decimal) -> Bool {
        abs(scale.offset(of: amount) - offset) > 1
    }

    /// 一个大刻度和它左右各半段的小刻度。
    private func segment(_ index: Int, isLast: Bool) -> some View {
        Canvas { context, size in
            let half = BudgetRulerScale.ticksPerMajor / 2
            for tick in -half ..< half {
                // 零左边、最后一格右边不画
                if index == 0, tick < 0 { continue }
                if isLast, tick > 0 { continue }
                let x = size.width / 2 + CGFloat(tick) * BudgetRulerScale.tickWidth
                let isMajor = tick == 0
                let isMiddle = tick == -half
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: isMajor ? 22 : (isMiddle ? 14 : 9)))
                context.stroke(
                    path,
                    with: .color(.primary.opacity(isMajor ? 0.9 : 0.4)),
                    style: StrokeStyle(lineWidth: isMajor ? 1.8 : 1.2, lineCap: .round)
                )
            }
            let value = scale.step * Decimal(index * BudgetRulerScale.ticksPerMajor)
            context.draw(
                Text(value.formatted(.number.locale(locale)))
                    .font(.system(.footnote, design: .serif))
                    .foregroundStyle(.secondary),
                at: CGPoint(x: size.width / 2, y: 40)
            )
        }
    }

    /// 每过一小格轻震一下，过大刻度重一点；划得快时少震几下，不连成一片。
    private func tickHaptic(at offset: CGFloat) {
        let tick = Int((offset / BudgetRulerScale.tickWidth).rounded())
        guard tick != lastTick else { return }
        let major = BudgetRulerScale.ticksPerMajor
        let crossedMajor = tick / major != lastTick / major || tick % major == 0
        lastTick = tick
        guard crossedMajor || Date.now.timeIntervalSince(lastTickDate) > 0.045 else { return }
        lastTickDate = .now
        AppHaptics.play(crossedMajor ? .tap : .selection)
    }
}
