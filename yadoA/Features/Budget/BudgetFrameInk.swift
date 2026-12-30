import SwiftUI

// 本文件同时编进主 App 和小组件扩展（yadoAWidgets），只能用两边都有的类型。

/// 预算墨线共用的笔触：黑的是还能花的，淡的是花掉的；花超了整圈变成淡红，实红的那段是超出的比例。
enum BudgetInkStyle {
    /// 花掉的那段有多淡。
    static let spentOpacity = 0.17

    /// 花超以后，垫在底下的那圈红有多淡；超得少时靠它一眼看出已经花超了。
    static let overTrackOpacity = 0.24

    /// 还能花的那段多粗。
    static let lineWidth: CGFloat = 2.4

    /// 一笔墨线。
    static func stroke(_ width: CGFloat = lineWidth) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    }

    /// 代表今天的那颗豆子，以中心为原点，宽约 16pt。
    static let bean: Path = {
        var path = Path()
        path.move(to: CGPoint(x: -7.8, y: 0.4))
        path.addCurve(to: CGPoint(x: 0.7, y: -5.9), control1: CGPoint(x: -8, y: -5.2), control2: CGPoint(x: -3.1, y: -6.4))
        path.addCurve(to: CGPoint(x: 7.4, y: 2.4), control1: CGPoint(x: 6, y: -5.3), control2: CGPoint(x: 8.5, y: -1.4))
        path.addCurve(to: CGPoint(x: 0.6, y: 4.2), control1: CGPoint(x: 6.4, y: 6), control2: CGPoint(x: 3.2, y: 4.9))
        path.addCurve(to: CGPoint(x: -7.8, y: 0.4), control1: CGPoint(x: -2.5, y: 3.6), control2: CGPoint(x: -7.1, y: 6.6))
        path.closeSubpath()
        return path
    }()

    /// 画一颗豆子：四周留一圈空，压在墨线上也分得清。
    ///
    /// App 里豆子单独一层，这一圈描成纸色；小组件里豆子和墨线在同一张画布上，直接把线擦掉一圈，
    /// 染色、透明主屏把所有颜色变成一种时，豆子才不会和线糊在一起。
    ///
    /// - Parameters:
    ///   - context: 画布。
    ///   - center: 豆子中心。
    ///   - scale: 放大几倍。
    ///   - rotation: 转了多少。
    ///   - color: 豆子的颜色。
    static func drawBean(
        in context: GraphicsContext,
        at center: CGPoint,
        scale: CGFloat,
        rotation: Angle = .zero,
        color: Color = .primary
    ) {
        var context = context
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: rotation)
        context.scaleBy(x: scale, y: scale)
        #if WIDGET_EXTENSION
        var eraser = context
        eraser.blendMode = .destinationOut
        eraser.stroke(bean, with: .color(.black), style: stroke(3.4))
        #else
        context.stroke(bean, with: .color(Color(.paperBackground)), style: stroke(2.6))
        #endif
        context.fill(bean, with: .color(color))
    }
}

// MARK: - 预算框

/// 预算框画到了哪一步。
struct BudgetFrameValues: Equatable {
    /// 墨线画出来多少，0 到 1；平时是 1，新的一个月重新画一圈。
    var drawn: Double = 1

    /// 花掉的比例；大于 1 是花超了。
    var spent: Double

    /// 今天在这个月里的位置，0 到 1。
    var day: Double

    /// 豆子离站定还差几圈，往前走时从负数滚到 0。
    var roll: Double = 0

    /// 新的一个月刚开始画的样子：什么都还没有。
    static let blank = BudgetFrameValues(drawn: 0, spent: 0, day: 0, roll: -2)

    /// 画完一圈、还没往下扣的样子。
    static let full = BudgetFrameValues(drawn: 1, spent: 0, day: 0, roll: -2)

    /// - Parameters:
    ///   - drawn: 墨线画出来多少。
    ///   - spent: 花掉的比例。
    ///   - day: 今天在这个月里的位置。
    ///   - roll: 豆子离站定还差几圈。
    init(drawn: Double = 1, spent: Double, day: Double, roll: Double = 0) {
        self.drawn = drawn
        self.spent = spent
        self.day = day
        self.roll = roll
    }
}

/// 设了预算的框：手绘框本身就是预算，花掉的那段变淡，豆子站在今天的位置上。首页汇总框和预算小组件共用。
///
/// 从左上角起笔，顺时针一圈是整个月的预算。头尾正好接上、谁也不压谁，
/// 所以设了预算的框不贴启动页的胶带。首页的线画在框的背景里，豆子画在雪、冬青这些装饰上面，所以分成两层各画一次；
/// 小组件没有装饰，一次画完。
struct BudgetFrameInk: View, Animatable {
    /// 画哪一层。
    enum Layer {
        /// 墨线。
        case line
        /// 豆子。
        case bean
        /// 墨线和豆子画在同一张画布上。
        case all
    }

    /// 画到了哪一步。
    var values: BudgetFrameValues

    /// 画哪一层。
    let layer: Layer

    /// 圆角和笔迹种子，和没设预算时的框一样。
    var cornerRadius: CGFloat = 22
    var seed: UInt64 = 7

    /// 墨色；App 里跟着文字颜色，小组件用自己的墨色。
    var ink: Color = .primary

    /// 画布比框大一圈：线会抖出去一点，豆子有一半在框外。
    private static let bleed: CGFloat = 12

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { AnimatablePair(AnimatablePair(values.drawn, values.spent), AnimatablePair(values.day, values.roll)) }
        set {
            values.drawn = newValue.first.first
            values.spent = newValue.first.second
            values.day = newValue.second.first
            values.roll = newValue.second.second
        }
    }

    var body: some View {
        Canvas { context, size in
            let box = CGRect(origin: .zero, size: size).insetBy(dx: Self.bleed, dy: Self.bleed)
            guard box.width > cornerRadius * 2, box.height > 0 else { return }
            let path = HandDrawnBox(cornerRadius: cornerRadius, seed: seed).path(in: box)
            let range = Self.range(in: box.size, cornerRadius: cornerRadius)

            /// 预算的 `from` 到 `to` 这一段。
            func part(_ from: Double, _ to: Double) -> Path {
                let length = range.upperBound - range.lowerBound
                return path.trimmedPath(
                    from: range.lowerBound + length * min(max(from, 0), 1),
                    to: range.lowerBound + length * min(max(to, 0), 1)
                )
            }

            if layer != .bean {
                let spent = min(max(values.spent, 0), 1)
                let drawn = min(max(values.drawn, 0), 1)
                let track = values.spent > 1
                    ? Color(.ledgerRed).opacity(BudgetInkStyle.overTrackOpacity)
                    : ink.opacity(BudgetInkStyle.spentOpacity)
                if drawn < 1 {
                    // 还没画完时先垫一圈淡的，框不会看着像缺了边
                    context.stroke(
                        part(0, 1),
                        with: .color(ink.opacity(BudgetInkStyle.spentOpacity)),
                        style: BudgetInkStyle.stroke(2)
                    )
                } else if spent > 0 {
                    context.stroke(
                        part(0, spent),
                        with: .color(track),
                        style: BudgetInkStyle.stroke(2)
                    )
                }
                if drawn > spent {
                    context.stroke(part(spent, drawn), with: .color(ink), style: BudgetInkStyle.stroke())
                }
                if values.spent > 1 {
                    // 从起笔的地方接着往下画第二圈：超了两成就红五分之一圈，超了一倍整圈都红
                    context.stroke(
                        part(0, values.spent - 1),
                        with: .color(Color(.ledgerRed)),
                        style: BudgetInkStyle.stroke(2.6)
                    )
                }
            }
            if layer != .line {
                // 取这一段的末端就是豆子的位置；正好在起点时线段是空的，往前挪一点点
                guard let center = part(0, max(values.day, 0.0005)).currentPoint else { return }
                BudgetInkStyle.drawBean(
                    in: context,
                    at: center,
                    scale: 1.05,
                    rotation: .degrees(18 + values.roll * 360),
                    color: ink
                )
            }
        }
        .padding(-Self.bleed)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 预算占用手绘框路径的哪一段。
    ///
    /// - Parameters:
    ///   - size: 框的大小。
    ///   - cornerRadius: 圆角。
    /// - Returns: 路径上的起止位置，0 到 1。
    static func range(in size: CGSize, cornerRadius: CGFloat) -> ClosedRange<Double> {
        let radius = min(cornerRadius, min(size.width, size.height) / 2)
        let perimeter = 2 * (size.width + size.height) - 8 * radius + 2 * .pi * radius
        let overrun = HandDrawnStyle.closingOverrun
        guard perimeter > overrun * 2 else { return 0 ... 1 }
        // 手绘框收笔时会越过起笔点一小截；不画那一截，不然没花完的浓线会盖住起点
        return 0 ... Double(1 - overrun / perimeter)
    }
}
