import SwiftUI

/// 选一本「算进日常」还是不算：一页月历、一本小本子，算进去就用回形针夹在一起，月历上的支出跟着变。
///
/// 两个词用墨圈选，点画也能换。新建账本和单独的「算进日常」那一层共用。
struct SmallLedgerCountingView: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 首页汇总框的眼睛：藏着金额时月历上也不写数字。
    @AppStorage("home.summary.amountsVisible") private var areAmountsVisible = false

    /// 小本子的名字；还没起名时是空的。
    let name: String

    /// 小本子的笔迹种子。
    let seed: UInt64

    /// 不含这本时，本月的支出。
    let monthExpense: Decimal

    /// 这本里记在本月的支出。
    let ledgerMonthExpense: Decimal

    /// 两个词上面要不要写「算进日常」；标题已经写着时不用。
    var showsTitle = false

    /// 算不算进日常和每月。
    @Binding var countsInMonth: Bool

    var body: some View {
        VStack(spacing: 10) {
            Button { choose(!countsInMonth) } label: { scene }
                .buttonStyle(.plain)
                .accessibilityHidden(true)

            if showsTitle {
                Text(AccountLocalization.string("smallLedger.counting.title", locale: locale))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                    .padding(.bottom, -6)
            }
            HStack(spacing: 34) {
                choice("smallLedger.counting.apart", value: false, seed: 90)
                choice("smallLedger.counting.month", value: true, seed: 108)
            }

            Text(AccountLocalization.string(
                countsInMonth ? "smallLedger.counting.month.hint" : "smallLedger.counting.apart.hint",
                locale: locale
            ))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity)
    }

    /// 月历和小本子；算进去时本子靠过来压在月历上，夹上回形针。
    private var scene: some View {
        ZStack {
            calendarPage
                .rotationEffect(.degrees(countsInMonth ? -1.5 : 0))
                .offset(x: countsInMonth ? -34 : -72)
            SmallLedgerCover(name: name, seed: seed, size: CGSize(width: 96, height: 124))
                .overlay(alignment: .topLeading) { clip }
                .rotationEffect(.degrees(countsInMonth ? 7 : 3))
                .scaleEffect(countsInMonth ? 0.86 : 1)
                .offset(x: countsInMonth ? 44 : 78, y: countsInMonth ? 26 : 2)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 200)
        .contentShape(Rectangle())
    }

    /// 本月那一页。
    private var calendarPage: some View {
        VStack(spacing: 0) {
            Text(Date.now.formatted(.dateTime.month(.abbreviated).locale(locale)))
                .font(.system(size: 16, weight: .semibold, design: .serif))
                .frame(height: 46)
            HandDrawnRule(seed: 62)
                .stroke(Color.primary.opacity(0.35), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                .frame(height: 3)
                .padding(.horizontal, 4)
            Spacer(minLength: 0)
            Text(AccountLocalization.string("bookkeeping.entry.type.expense", locale: locale))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text(areAmountsVisible
                ? shownExpense.formatted(
                    .currency(code: currencyCode).precision(.fractionLength(0)).presentation(.narrow).locale(locale)
                )
                : AccountLocalization.string("home.summary.mask", locale: locale))
            .font(.system(size: 19, weight: .medium, design: .serif))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText(value: NSDecimalNumber(decimal: shownExpense).doubleValue))
            .padding(.horizontal, 6)
            Spacer(minLength: 0)
        }
        .frame(width: 118, height: 142)
        .background {
            HandDrawnBox(cornerRadius: 10, seed: 61).fill(Color(.paperBackground))
            HandDrawnBox(cornerRadius: 10, seed: 61)
                .stroke(Color.primary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .overlay(alignment: .top) {
            HStack(spacing: 48) {
                ForEach(0..<2, id: \.self) { _ in
                    Capsule().fill(Color.primary).frame(width: 1.8, height: 14)
                }
            }
            .offset(y: -6)
        }
    }

    /// 红回形针：算进去时从上往下一笔画出来。
    private var clip: some View {
        SmallLedgerPaperClip()
            .trim(from: 0, to: countsInMonth ? 1 : 0)
            .stroke(Color(.ledgerRed), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .frame(width: 13, height: 40)
            .rotationEffect(.degrees(-14))
            .offset(x: 4, y: -15)
            .opacity(countsInMonth ? 1 : 0)
    }

    /// 月历上写的支出：算进去时加上这本。
    private var shownExpense: Decimal {
        countsInMonth ? monthExpense + ledgerMonthExpense : monthExpense
    }

    /// 一个可选的词，选中时画上墨圈。
    private func choice(_ key: String, value: Bool, seed: UInt64) -> some View {
        SmallLedgerInkChoice(
            title: AccountLocalization.string(key, locale: locale),
            isSelected: countsInMonth == value,
            seed: seed
        ) { choose(value) }
            .accessibilityHint(AccountLocalization.string("smallLedger.counting.title", locale: locale))
            .accessibilityIdentifier(value ? "small-ledger-count-month" : "small-ledger-count-apart")
    }

    /// 换一种算法。
    private func choose(_ value: Bool) {
        guard countsInMonth != value else { return }
        AppHaptics.play(.tap)
        withAnimation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.22)) { countsInMonth = value }
    }
}

/// 一个可选的词，选中时用墨一笔圈上；「算进日常」和「默认记到这本」共用。
struct SmallLedgerInkChoice: View {
    /// 已本地化的词。
    let title: String

    /// 是不是选中的那个。
    let isSelected: Bool

    /// 墨圈的笔迹种子。
    let seed: UInt64

    /// 点了这个词。
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(.title3, design: .serif, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .padding(.horizontal, 18)
                .frame(minHeight: 48)
                .background {
                    SmallLedgerInkLoop(seed: seed)
                        .trim(from: 0, to: isSelected ? 1 : 0)
                        .stroke(Color.primary, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                        .opacity(isSelected ? 1 : 0)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 圈词的墨圈：一笔画的扁圆，收笔略越过起笔。
private struct SmallLedgerInkLoop: Shape {
    /// 笔迹种子。
    var seed: UInt64

    func path(in rect: CGRect) -> Path {
        var jitter = HandDrawnJitter(seed: seed)
        let inset = rect.insetBy(dx: 2, dy: 3)
        let count = 13
        var points: [CGPoint] = []
        for index in 0...count {
            let angle = -CGFloat.pi * 0.62 + CGFloat(index) / 12 * 2 * .pi
            points.append(CGPoint(
                x: inset.midX + cos(angle) * (inset.width / 2 + jitter.next() * 1.2),
                y: inset.midY + sin(angle) * (inset.height / 2 + jitter.next() * 1.2)
            ))
        }
        var path = Path()
        path.move(to: points[0])
        for index in 1..<(points.count - 1) {
            path.addQuadCurve(
                to: CGPoint(
                    x: (points[index].x + points[index + 1].x) / 2,
                    y: (points[index].y + points[index + 1].y) / 2
                ),
                control: points[index]
            )
        }
        return path
    }
}

/// 回形针：里外两圈，一笔画完。
private struct SmallLedgerPaperClip: Shape {
    func path(in rect: CGRect) -> Path {
        let width = rect.width, height = rect.height
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + width * x, y: rect.minY + height * y)
        }
        var path = Path()
        path.move(to: point(0.72, 0.3))
        path.addLine(to: point(0.72, 0.72))
        path.addQuadCurve(to: point(0.28, 0.72), control: point(0.5, 0.92))
        path.addLine(to: point(0.28, 0.2))
        path.addQuadCurve(to: point(1, 0.2), control: point(0.64, -0.1))
        path.addLine(to: point(1, 0.8))
        path.addQuadCurve(to: point(0, 0.8), control: point(0.5, 1.18))
        path.addLine(to: point(0, 0.34))
        return path
    }
}
