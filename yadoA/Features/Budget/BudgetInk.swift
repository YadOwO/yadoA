import SwiftUI

/// 预算墨线共用的笔触：黑的是还能花的，淡的是花掉的，红的是花超的。
enum BudgetInkStyle {
    /// 花掉的那段有多淡。
    static let spentOpacity = 0.17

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

    /// 画一颗豆子：四周留一圈纸色，压在墨线上也分得清。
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
        context.stroke(bean, with: .color(Color(.paperBackground)), style: stroke(2.6))
        context.fill(bean, with: .color(color))
    }
}

// MARK: - 首页汇总框

/// 首页汇总框上的预算画到了哪一步。
struct BudgetFrameValues: Equatable {
    /// 墨线画出来多少，0 到 1；平时是 1，新的一个月重新画一圈。
    var drawn: Double = 1

    /// 花掉的比例；大于 1 是花超了。
    var spent: Double

    /// 今天在这个月里的位置，0 到 1。
    var day: Double

    /// 豆子离站定还差几圈，往前走时从负数滚到 0。
    var roll: Double = 0

    /// - Parameter status: 总预算的进度。
    init(_ status: BudgetMonthStatus) {
        spent = status.spentFraction
        day = status.dayFraction
    }

    /// 豆子还站在前几天、没走到今天的样子。
    ///
    /// - Parameters:
    ///   - status: 总预算的进度。
    ///   - day: 豆子还站在几号。
    init(_ status: BudgetMonthStatus, beanOn day: Int) {
        self.init(status)
        self.day = Double(day) / Double(max(status.dayCount, 1))
        roll = -1
    }

    /// 新的一个月刚开始画的样子：什么都还没有。
    static let blank = BudgetFrameValues(drawn: 0, spent: 0, day: 0, roll: -2)

    /// 画完一圈、还没往下扣的样子。
    static let full = BudgetFrameValues(drawn: 1, spent: 0, day: 0, roll: -2)

    private init(drawn: Double, spent: Double, day: Double, roll: Double) {
        self.drawn = drawn
        self.spent = spent
        self.day = day
        self.roll = roll
    }
}

/// 设了预算的首页汇总框：手绘框本身就是预算，花掉的那段变淡，豆子站在今天的位置上。
///
/// 从左上角起笔，顺时针一圈是整个月的预算。贴着胶带时胶带是接头：从它右边起笔、到它左边收笔，
/// 头尾都不会被盖住。线画在框的背景里，豆子画在雪、彩灯这些装饰上面，所以分成两层各画一次。
struct BudgetFrameInk: View, Animatable {
    /// 画哪一层。
    enum Layer {
        /// 墨线。
        case line
        /// 豆子。
        case bean
    }

    /// 画到了哪一步。
    var values: BudgetFrameValues

    /// 画哪一层。
    let layer: Layer

    /// 框上是否贴着胶带。
    let hasTape: Bool

    /// 圆角和笔迹种子，和没设预算时的框一样。
    var cornerRadius: CGFloat = 22
    var seed: UInt64 = 7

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
            let range = Self.range(in: box.size, cornerRadius: cornerRadius, hasTape: hasTape)

            /// 预算的 `from` 到 `to` 这一段。
            func part(_ from: Double, _ to: Double) -> Path {
                let length = range.upperBound - range.lowerBound
                return path.trimmedPath(
                    from: range.lowerBound + length * min(max(from, 0), 1),
                    to: range.lowerBound + length * min(max(to, 0), 1)
                )
            }

            switch layer {
            case .line:
                let spent = min(max(values.spent, 0), 1)
                let drawn = min(max(values.drawn, 0), 1)
                if drawn < 1 {
                    // 还没画完时先垫一圈淡的，框不会看着像缺了边
                    context.stroke(
                        part(0, 1),
                        with: .color(.primary.opacity(BudgetInkStyle.spentOpacity)),
                        style: BudgetInkStyle.stroke(2)
                    )
                } else if spent > 0 {
                    context.stroke(
                        part(0, spent),
                        with: .color(.primary.opacity(BudgetInkStyle.spentOpacity)),
                        style: BudgetInkStyle.stroke(2)
                    )
                }
                if drawn > spent {
                    context.stroke(part(spent, drawn), with: .color(.primary), style: BudgetInkStyle.stroke())
                }
                if values.spent > 1 {
                    context.stroke(
                        part(0, values.spent - 1),
                        with: .color(Color(.ledgerRed)),
                        style: BudgetInkStyle.stroke(2.6)
                    )
                }
            case .bean:
                // 取这一段的末端就是豆子的位置；正好在起点时线段是空的，往前挪一点点
                guard let center = part(0, max(values.day, 0.0005)).currentPoint else { return }
                BudgetInkStyle.drawBean(in: context, at: center, scale: 1.05, rotation: .degrees(18 + values.roll * 360))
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
    ///   - hasTape: 是否贴着胶带。
    /// - Returns: 路径上的起止位置，0 到 1。
    static func range(in size: CGSize, cornerRadius: CGFloat, hasTape: Bool) -> ClosedRange<Double> {
        guard hasTape else { return 0 ... 1 }
        let radius = min(cornerRadius, min(size.width, size.height) / 2)
        let perimeter = 2 * (size.width + size.height) - 8 * radius + 2 * .pi * radius
        guard perimeter > StartPageDecorationLayout.tapeWidth * 2 else { return 0 ... 1 }
        // 手绘框收笔时会越过起笔点 12pt，那一小截本来就压在胶带下面
        return Double(StartPageDecorationLayout.tapeWidth / perimeter) ... Double(1 - 12 / perimeter)
    }
}

// MARK: - 预算页

/// 预算页那条墨线画到了哪一步；几个量各自都能动画。
struct BudgetLineValues: Equatable {
    /// 是定预算时的直线（1），还是预算页的坡（0）。
    var ruler: Double

    /// 从首页的框（0）展开成坡（1）。
    var unfold: Double

    /// 花掉的比例；大于 1 是花超了。
    var spent: Double

    /// 豆子被往下拉了多少，占预算的比例。
    var pull: Double = 0

    /// 豆子离今天几天，往前看是负的。
    var scrub: Double = 0
}

/// 预算页的墨线：定预算时是尺子上的一条直线，定好以后落成一道下坡，一直通到月底。
///
/// 坡的左半是这个月花过来的（淡），右半是剩下的钱平均花到月底（黑），豆子站在今天。
/// 往下拉豆子就是假设再花一笔，黑线跟着变平；左右滑看每一天剩多少。
struct BudgetLineCanvas: View, Animatable {
    /// 画到了哪一步。
    var values: BudgetLineValues

    /// 到每一天结束时花掉的比例，下标 0 是 0；最后一个是今天。
    let cumulative: [Double]

    /// 这个月一共几天。
    let dayCount: Int

    /// 照现在的速度几号花完；撑得到月底时为 `nil`。
    let runsOutDay: Int?

    /// 尺子拖到了离零多远。
    let rulerOffset: CGFloat

    /// 尺子上标出来的参照，例如「上个月 ¥5,480」和它离零多远。
    let rulerNotes: [RulerNote]

    /// 横轴上几号怎么写。
    let dayTitle: (Int) -> String

    /// 「28日花完」。
    let runsOutTitle: (Int) -> String

    /// 拉豆子时写在旁边的金额，例如「−¥800」；没在拉时为 `nil`。
    let pullTitle: String?

    /// 今天那个刻度的写法。
    let todayTitle: String

    /// 尺子上的一个参照。
    struct RulerNote: Equatable {
        /// 离零多远。
        let offset: CGFloat
        /// 写什么。
        let title: String
    }

    /// 画布高度，定预算和预算页一样高，换的时候页面不跳。
    static let height: CGFloat = 250

    /// 定预算时直线的高度，尺子的刻度从它下面开始。
    static let rulerY: CGFloat = 96

    /// 采样多少段；折线够密，看着就是曲线。
    private static let samples = 160

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, AnimatablePair<Double, Double>>> {
        get {
            AnimatablePair(
                AnimatablePair(values.ruler, values.unfold),
                AnimatablePair(values.spent, AnimatablePair(values.pull, values.scrub))
            )
        }
        set {
            values.ruler = newValue.first.first
            values.unfold = newValue.first.second
            values.spent = newValue.second.first
            values.pull = newValue.second.second.first
            values.scrub = newValue.second.second.second
        }
    }

    var body: some View {
        Canvas { context, size in
            let plot = BudgetPlot(size: size, dayCount: dayCount)
            drawAxis(in: context, plot: plot)
            drawRulerNotes(in: context, size: size)
            drawLine(in: context, plot: plot, size: size)
        }
        .frame(height: Self.height)
    }

    // MARK: 线

    /// 今天是几号。
    private var today: Int { max(cumulative.count - 1, 0) }

    /// 到某一天（可以是小数）花掉的比例；跟着 `values.spent` 整体缩放，记一笔时坡是慢慢落下去的。
    private func spent(atDay day: Double) -> Double {
        guard let total = cumulative.last, total > 0 else { return 0 }
        let clamped = min(max(day, 0), Double(today))
        let index = min(Int(clamped), today)
        let next = min(index + 1, today)
        let value = cumulative[index] + (cumulative[next] - cumulative[index]) * (clamped - Double(index))
        return value * values.spent / total
    }

    /// 线上 `u`（0 到 1，沿着预算走）现在在哪：框、坡、直线三个形状按进度混合。
    private func point(_ u: Double, plot: BudgetPlot, size: CGSize) -> CGPoint {
        let wobble = CGFloat(sin(u * 17 + 1) + sin(u * 41 + 2.3) * 0.5) * 0.6
        var point = slopePoint(u, plot: plot)
        point.y += wobble
        if values.unfold < 1 {
            point = BudgetPlot.mix(framePoint(u, size: size), point, values.unfold)
        }
        if values.ruler > 0 {
            let center = size.width / 2
            let start = max(center - rulerOffset, -12)
            let ruler = CGPoint(x: start + (center - start) * u, y: Self.rulerY + wobble)
            point = BudgetPlot.mix(point, ruler, values.ruler)
        }
        return point
    }

    /// 坡上的点：花掉的比例以前是这个月走过来的，以后是一条直线通到月底。
    private func slopePoint(_ u: Double, plot: BudgetPlot) -> CGPoint {
        let split = min(max(values.spent, 0), 1)
        if u <= split || split >= 1 {
            let day = split > 0 ? min(u / split, 1) * Double(today) : 0
            return plot.point(day: day, remaining: 1 - spent(atDay: day))
        }
        let progress = (u - split) / (1 - split)
        return BudgetPlot.mix(
            plot.point(day: Double(today), remaining: 1 - values.spent - values.pull),
            plot.point(day: Double(dayCount), remaining: 0),
            progress
        )
    }

    /// 框上的点，和首页汇总框一个方向：左上角起笔，顺时针一圈。
    private func framePoint(_ u: Double, size: CGSize) -> CGPoint {
        let rect = CGRect(x: 20, y: 56, width: max(size.width - 40, 1), height: 122)
        let perimeter = 2 * (rect.width + rect.height)
        var distance = CGFloat(min(max(u, 0), 1)) * perimeter
        if distance <= rect.width { return CGPoint(x: rect.minX + distance, y: rect.minY) }
        distance -= rect.width
        if distance <= rect.height { return CGPoint(x: rect.maxX, y: rect.minY + distance) }
        distance -= rect.height
        if distance <= rect.width { return CGPoint(x: rect.maxX - distance, y: rect.maxY) }
        distance -= rect.width
        return CGPoint(x: rect.minX, y: rect.maxY - distance)
    }

    /// 一段墨线。
    private func path(_ from: Double, _ to: Double, plot: BudgetPlot, size: CGSize) -> Path {
        var path = Path()
        guard to - from > 0.0005 else { return path }
        path.move(to: point(from, plot: plot, size: size))
        for index in 1 ... Self.samples {
            let u = from + (to - from) * Double(index) / Double(Self.samples)
            path.addLine(to: point(u, plot: plot, size: size))
        }
        return path
    }

    /// 花掉的淡线、花超的红线、剩下的黑线，最后是豆子。
    private func drawLine(in context: GraphicsContext, plot: BudgetPlot, size: CGSize) {
        let split = min(max(values.spent, 0), 1)
        context.stroke(
            path(0, split, plot: plot, size: size),
            with: .color(.primary.opacity(BudgetInkStyle.spentOpacity)),
            style: BudgetInkStyle.stroke(2)
        )

        let remaining = 1 - values.spent - values.pull
        let isShort = remaining < 0 && values.ruler < 0.5
        if values.spent > 1, today > 0 {
            // 从剩余变成负数的那天起，坡掉到线下面，画成红的
            let crossing = (0 ... Self.samples).first { index in
                spent(atDay: Double(today) * Double(index) / Double(Self.samples)) > 1
            }
            if let crossing {
                context.stroke(
                    path(Double(crossing) / Double(Self.samples), 1, plot: plot, size: size),
                    with: .color(Color(.ledgerRed)),
                    style: BudgetInkStyle.stroke(2.6)
                )
            }
        }
        if !isShort {
            // 从花掉的比例往后一点点起笔：正好在分界上的那个点属于淡线，拉豆子时会多连出一小段竖线
            let start = split > 0 ? split + 0.0008 : 0
            context.stroke(path(start, 1, plot: plot, size: size), with: .color(.primary), style: BudgetInkStyle.stroke(2.8))
        }

        BudgetInkStyle.drawBean(
            in: context,
            at: beanPoint(plot: plot, size: size),
            scale: 1.35,
            rotation: beanRotation(plot: plot),
            color: isShort ? Color(.ledgerRed) : .primary
        )
    }

    /// 豆子在哪：定预算时在直线末端，预算页上在今天，被拉、被滑时跟着手指。
    private func beanPoint(plot: BudgetPlot, size: CGSize) -> CGPoint {
        let day = min(max(Double(today) + values.scrub, 0), Double(dayCount))
        var point = plot.point(day: day, remaining: remaining(atDay: day) - (values.scrub == 0 ? values.pull : 0))
        if values.unfold < 1 {
            let frameDay = dayCount > 0 ? Double(today) / Double(dayCount) : 0
            point = BudgetPlot.mix(framePoint(frameDay, size: size), point, values.unfold)
        }
        return BudgetPlot.mix(point, CGPoint(x: size.width / 2, y: Self.rulerY), values.ruler)
    }

    /// 某一天剩下的比例；今天以后沿着黑线往下。
    private func remaining(atDay day: Double) -> Double {
        if day <= Double(today) || dayCount <= today { return 1 - spent(atDay: day) }
        return max(1 - values.spent, 0) * (Double(dayCount) - day) / Double(dayCount - today)
    }

    /// 豆子在坡上顺着坡歪一点；定预算时随着尺子滚。
    private func beanRotation(plot: BudgetPlot) -> Angle {
        let rolling = Double(rulerOffset) / 10 * 14
        let slope = atan2(plot.area.height, plot.area.width) * 0.6
        return .degrees(rolling.truncatingRemainder(dividingBy: 360) * values.ruler) + .radians(slope * (1 - values.ruler))
    }

    // MARK: 刻度和小字

    /// 预算页的底线、日期、平均花完的虚线，以及照现在的速度几号花完。
    private func drawAxis(in context: GraphicsContext, plot: BudgetPlot) {
        let shown = values.unfold * (1 - values.ruler)
        guard shown > 0.01 else { return }
        var context = context
        context.opacity = min(max(shown, 0), 1)
        let area = plot.area
        let labelY = area.maxY + 20

        var base = Path()
        base.move(to: CGPoint(x: area.minX - 4, y: area.maxY))
        base.addLine(to: CGPoint(x: area.maxX + 4, y: area.maxY))
        context.stroke(base, with: .color(.primary.opacity(0.22)), style: BudgetInkStyle.stroke(1.1))

        var even = Path()
        even.move(to: plot.point(day: 0, remaining: 1))
        even.addLine(to: plot.point(day: Double(dayCount), remaining: 0))
        context.stroke(
            even,
            with: .color(.primary.opacity(0.28)),
            style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [1, 6])
        )

        let day = min(max(Double(today) + values.scrub, 0), Double(dayCount))
        let isIdle = values.scrub == 0 && values.pull == 0
        let runsOut = isIdle ? runsOutDay : nil
        let shownDay = max(Int(day.rounded()), 1)
        let dayX = plot.point(day: day, remaining: 0).x

        /// 横轴下面的一个日期。
        func label(_ title: String, x: CGFloat, color: Color = .secondary) {
            context.draw(Text(title).font(.caption).foregroundStyle(color), at: CGPoint(x: x, y: labelY))
        }

        if day > 3 { label(dayTitle(1), x: area.minX) }
        let beanY = plot.point(day: day, remaining: remaining(atDay: day) - values.pull).y
        // 豆子掉到底线下面时，日期会和它叠在一起
        if beanY < area.maxY - 4 {
            label(shownDay == today ? todayTitle : dayTitle(shownDay), x: dayX, color: .primary)
            var drop = Path()
            drop.move(to: CGPoint(x: dayX, y: beanY + 12))
            drop.addLine(to: CGPoint(x: dayX, y: area.maxY))
            context.stroke(
                drop,
                with: .color(.primary.opacity(0.25)),
                style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [1, 5])
            )
        }

        if let runsOut {
            let from = plot.point(day: Double(today), remaining: max(1 - values.spent, 0))
            let to = plot.point(day: Double(runsOut), remaining: 0)
            var pace = Path()
            pace.move(to: from)
            pace.addLine(to: to)
            pace.move(to: CGPoint(x: to.x, y: to.y - 5))
            pace.addLine(to: CGPoint(x: to.x, y: to.y + 5))
            context.stroke(
                pace,
                with: .color(Color(.ledgerRed).opacity(0.9)),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 6])
            )
            // 和「今天」离得近时往下挪一行，不叠在一起
            let isCrowded = to.x - dayX < 56
            context.draw(
                Text(runsOutTitle(runsOut)).font(.caption).foregroundStyle(Color(.ledgerRed)),
                at: CGPoint(x: min(to.x, area.maxX - 24), y: labelY + (isCrowded ? 15 : 0))
            )
            if to.x < area.maxX - 64 { label(dayTitle(dayCount), x: area.maxX) }
        } else if day < Double(dayCount) - 3 {
            label(dayTitle(dayCount), x: area.maxX)
        }

        if let pullTitle, values.pull > 0 {
            let top = plot.point(day: Double(today), remaining: 1 - values.spent)
            let bottom = plot.point(day: Double(today), remaining: 1 - values.spent - values.pull)
            guard bottom.y - top.y > 14 else { return }
            var drop = Path()
            drop.move(to: top)
            drop.addLine(to: CGPoint(x: bottom.x, y: bottom.y - 10))
            context.stroke(
                drop,
                with: .color(Color(.ledgerRed)),
                style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [3, 5])
            )
            // 月初豆子在最左边，金额写到右边去
            let isLeading = top.x < area.minX + 80
            context.draw(
                Text(pullTitle).font(.system(.footnote, design: .serif, weight: .semibold)).foregroundStyle(Color(.ledgerRed)),
                at: CGPoint(x: top.x + (isLeading ? 12 : -12), y: (top.y + bottom.y) / 2),
                anchor: isLeading ? .leading : .trailing
            )
        }
    }

    /// 定预算时墨线上方的参照，一条短竖线加一行小字，两条错开高度。
    private func drawRulerNotes(in context: GraphicsContext, size: CGSize) {
        guard values.ruler > 0.01 else { return }
        // 从高的往低的画，低的那行字盖住高的那条竖线
        for (index, note) in rulerNotes.enumerated().reversed() {
            let x = size.width / 2 + note.offset - rulerOffset
            let fade = min(max(1.2 - Double(abs(x - size.width / 2)) / 170, 0), 1)
            guard fade > 0 else { continue }
            var context = context
            context.opacity = fade * values.ruler
            let y = Self.rulerY - 32 - CGFloat(index) * 24
            var tick = Path()
            tick.move(to: CGPoint(x: x, y: y + 10))
            tick.addLine(to: CGPoint(x: x, y: Self.rulerY - 9))
            context.stroke(tick, with: .color(.primary.opacity(0.45)), style: BudgetInkStyle.stroke(1.2))
            // 字底下垫一小块纸色：两条离得近时，上面那条的竖线不会从下面这行字里穿过去
            let title = context.resolve(Text(note.title).font(.caption).foregroundStyle(.secondary))
            let titleSize = title.measure(in: size)
            let center = CGPoint(x: min(max(x, titleSize.width / 2 + 12), size.width - titleSize.width / 2 - 12), y: y)
            let backing = CGRect(
                x: center.x - titleSize.width / 2 - 4,
                y: center.y - titleSize.height / 2,
                width: titleSize.width + 8,
                height: titleSize.height
            )
            context.fill(Path(backing), with: .color(Color(.paperBackground)))
            context.draw(title, at: center)
        }
    }
}

/// 预算页那道坡的坐标：横着是日子，竖着是还剩多少。
struct BudgetPlot {
    /// 坡占的地方。
    let area: CGRect

    /// 这个月一共几天。
    let dayCount: Int

    /// - Parameters:
    ///   - size: 画布大小。
    ///   - dayCount: 这个月一共几天。
    init(size: CGSize, dayCount: Int) {
        area = CGRect(x: 30, y: 24, width: max(size.width - 60, 1), height: max(size.height - 74, 1))
        self.dayCount = max(dayCount, 1)
    }

    /// - Parameters:
    ///   - day: 几号，0 是月初。
    ///   - remaining: 剩下的比例；负数落在底线下面，最多露出一小截。
    func point(day: Double, remaining: Double) -> CGPoint {
        CGPoint(
            x: area.minX + area.width * CGFloat(day / Double(dayCount)),
            y: min(area.maxY - area.height * CGFloat(remaining), area.maxY + 22)
        )
    }

    /// 横向位置对应几号，限制在 0 到月底。
    func day(atX x: CGFloat) -> Double {
        min(max(Double((x - area.minX) / area.width), 0), 1) * Double(dayCount)
    }

    /// 两个点之间按比例取一个；弹簧会冲过头，比例可以略微超出 0 到 1。
    static func mix(_ from: CGPoint, _ to: CGPoint, _ progress: Double) -> CGPoint {
        CGPoint(
            x: from.x + (to.x - from.x) * CGFloat(progress),
            y: from.y + (to.y - from.y) * CGFloat(progress)
        )
    }
}

/// 分类预算那一行底下的墨线：花掉的变淡，剩下的是黑的，花超的从头画红。
struct BudgetRowInk: View {
    /// 花掉的比例；大于 1 是花超了。
    let spent: Double

    /// 笔迹种子。
    let seed: UInt64

    var body: some View {
        let rule = HandDrawnRule(seed: seed)
        let split = CGFloat(min(max(spent, 0), 1))
        ZStack {
            rule.trim(from: 0, to: split)
                .stroke(Color.primary.opacity(BudgetInkStyle.spentOpacity), style: BudgetInkStyle.stroke(1.8))
            rule.trim(from: split, to: 1)
                .stroke(Color.primary, style: BudgetInkStyle.stroke(2.2))
            rule.trim(from: 0, to: CGFloat(min(max(spent - 1, 0), 1)))
                .stroke(Color(.ledgerRed), style: BudgetInkStyle.stroke(2.2))
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
