import SwiftUI

/// 估值详情页顶部：估值大字和下面的成新刻度。
///
/// 每次启动 App 后第一次打开时播放进场：芽豆有物图标出现在刻度的位置，底板放大淡进纸里，竖条躺下拉长成刻度条；
/// 图标里的缺口躺下后正好落在 7 成处（默认值），右上角那道蓝灰斜面滑到条上方变成显示成新的气泡；
/// 刻度从左往右依次出现，估值从购入价合计滚到折算后的数。打开「减弱动态效果」时直接显示最后的样子。
/// 开发包（Xcode 装的 DEBUG 包）每次打开都播，右上角还有一个重播按钮，方便反复看效果。
///
/// 成新可以直接在刻度上拖（也能点一下跳过去）：指针跟手走，每过一格（半成）一下触感，松手吸到最近一格；
/// 拉过两端会有阻力并弹回。下面设置里的 −/+ 改成新时，缺口和气泡用弹簧滑过去，数字跟着滚动。
struct ItemValuationHero: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 联动状态；成新存在它的设置里。
    let store: DataLinkStore

    /// 本机缓存的汇总。
    let summary: ItemValueSummary

    /// 进场进度：0 是图标，1 是刻度。
    @State private var intro: CGFloat

    /// 刻度显示的成新比例；拖动时跟手、可以略微超出两端，其余时候等于设置里的成新。
    @State private var level: CGFloat

    /// 按住刻度的程度：0 松开，1 按住，气泡会略微放大。
    @State private var press: CGFloat = 0

    /// 估值大字是否已经出现。
    @State private var showsAmount: Bool

    /// 进场时估值先显示购入价合计，再滚到折算后的数。
    @State private var rollsFromPurchase: Bool

    /// 正在拖动刻度。
    @State private var isDragging = false

    /// 拖动时是否已经拉过两端；用来只在越界那一刻震一下。
    @State private var isPastEdge = false

    /// 刻度的宽度，换算手指位置用。
    @State private var gaugeWidth: CGFloat = 0

    /// 刻度的触感。
    @State private var haptics = ValuationGaugeHaptics()

    /// 正在播的进场；重播时先取消上一次。
    @State private var introTask: Task<Void, Never>?

    /// 本次启动是否已经播过进场：只在每次启动后第一次打开这一页时播放，来回进出不重复。
    private static var hasPlayedIntro = false

    /// 开发包里每次打开都播进场，并显示重播按钮。
    private static var replaysIntro: Bool { DeveloperTools.isEnabled }

    /// 创建页首；本次启动已经播过进场时直接从最后的样子开始，不闪一下图标。
    ///
    /// - Parameters:
    ///   - store: 联动状态。
    ///   - summary: 本机缓存的汇总。
    init(store: DataLinkStore, summary: ItemValueSummary) {
        self.store = store
        self.summary = summary
        let played = Self.hasPlayedIntro && !Self.replaysIntro
        _intro = State(initialValue: played ? 1 : 0)
        _showsAmount = State(initialValue: played)
        _rollsFromPurchase = State(initialValue: !played)
        _level = State(initialValue: CGFloat(store.settings.conditionPercent) / 100)
    }

    var body: some View {
        let percent = store.settings.conditionPercent

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text(text(store.settings.countsTowardNetWorth ? "itemValuation.amount.label" : "account.amount.not_in_net_worth"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)

                Text(amount(percent: percent).formattedCurrency(locale: locale, currencyCode: currencyCode))
                    .font(.system(.largeTitle, design: .serif, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .contentTransition(reduceMotion ? .identity : .numericText(value: amount(percent: percent).doubleValue))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: percent)
                    .accessibilityIdentifier("item-valuation-amount")
            }
            .opacity(showsAmount ? 1 : 0)
            .offset(y: showsAmount ? 0 : 6)

            gauge(percent: percent)
                .padding(.top, 16)
        }
        .overlay(alignment: .topTrailing) {
            if Self.replaysIntro { replayButton }
        }
        .onAppear {
            haptics.start()
            playIntroIfNeeded()
        }
        .onDisappear { haptics.stop() }
        .onChange(of: percent) { _, newValue in
            // 拖动时指针已经跟着手指，这里只处理 −/+ 和别处改的成新
            guard !isDragging else { return }
            haptics.detent(ValuationGaugeLayout.detent(forPercent: newValue))
            withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8)) {
                level = CGFloat(newValue) / 100
            }
        }
    }

    // MARK: - 刻度

    /// 刻度本身，加上拖动和读屏调整。
    ///
    /// - Parameter percent: 当前的成新百分比。
    private func gauge(percent: Int) -> some View {
        ValuationGaugeCanvas(
            intro: intro,
            level: level,
            press: press,
            bubbleText: ItemValuation.conditionText(percent: percent, locale: locale),
            maxText: text("itemValuation.gauge.max"),
            palette: ValuationGaugePalette(colorScheme: colorScheme)
        )
        .frame(height: ValuationGaugeCanvas.height)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gaugeWidth = $0 }
        .gesture(dragGesture)
        .accessibilityElement()
        .accessibilityLabel(text("itemValuation.setting.condition"))
        .accessibilityValue(ItemValuation.conditionText(percent: percent, locale: locale))
        .accessibilityHint(text("itemValuation.gauge.hint"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: setPercent(percent + ItemValuationSettings.conditionStep)
            case .decrement: setPercent(percent - ItemValuationSettings.conditionStep)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("item-valuation-gauge")
    }

    /// 在刻度上拖动或点按：指针跟手，过格时写入设置并震一下，松手吸到最近一格。
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let layout = ValuationGaugeCanvas.layout(width: gaugeWidth)
                let point = CGPoint(
                    x: value.location.x - ValuationGaugeCanvas.sideInset,
                    y: value.location.y - ValuationGaugeCanvas.barTop
                )
                let raw = layout.fraction(at: point)
                let range = CGFloat(ItemValuationSettings.conditionRange.lowerBound) / 100 ... 1
                let shown = ValuationGaugeLayout.rubberBanded(raw, in: range)

                if !isDragging {
                    // 第一下：点到哪里指针就滑过去，后面跟手
                    isDragging = true
                    haptics.grab()
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82)) {
                        press = 1
                        level = shown
                    }
                } else {
                    withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.16, dampingFraction: 0.86)) {
                        level = shown
                    }
                }

                let pastEdge = !range.contains(raw)
                if pastEdge, !isPastEdge { haptics.edge() }
                isPastEdge = pastEdge

                let snapped = ValuationGaugeLayout.percent(forFraction: raw)
                if snapped != store.settings.conditionPercent {
                    haptics.detent(ValuationGaugeLayout.detent(forPercent: snapped))
                    setPercent(snapped)
                }
            }
            .onEnded { _ in
                isDragging = false
                isPastEdge = false
                haptics.release()
                withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.74)) {
                    press = 0
                    level = CGFloat(store.settings.conditionPercent) / 100
                }
            }
    }

    // MARK: - 进场

    /// 本次启动第一次打开时播放进场（开发包每次打开都播）。
    private func playIntroIfNeeded() {
        guard Self.replaysIntro || !Self.hasPlayedIntro else { return }
        Self.hasPlayedIntro = true
        playIntro()
    }

    /// 从图标开始播一遍进场；正在播时先停掉上一遍。减弱动态效果时直接显示最后的样子。
    private func playIntro() {
        introTask?.cancel()
        // 不带动画地回到图标，盖掉还在跑的弹簧
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            intro = reduceMotion ? 1 : 0
            showsAmount = reduceMotion
            rollsFromPurchase = !reduceMotion
            press = 0
            level = CGFloat(store.settings.conditionPercent) / 100
        }
        guard !reduceMotion else { return }
        introTask = Task { @MainActor in
            do {
                // 先让图标在原地停一拍，看清是芽豆有物
                try await Task.sleep(for: .milliseconds(320))
                haptics.playIntro()
                withAnimation(.spring(response: 0.9, dampingFraction: 0.86)) { intro = 1 }
                // 条快躺平时数字浮上来
                try await Task.sleep(for: .milliseconds(340))
                withAnimation(.smooth(duration: 0.45)) { showsAmount = true }
                // 再从购入价合计滚到估值
                try await Task.sleep(for: .milliseconds(260))
                withAnimation(.smooth(duration: 0.8)) { rollsFromPurchase = false }
            } catch {
                // 被重播取消：新的一遍已经接手
            }
        }
    }

    /// 开发包里的重播按钮，只给自己看效果用，不做多语言。
    private var replayButton: some View {
        Button {
            playIntro()
        } label: {
            Image(systemName: "arrow.counterclockwise")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(.quaternary, in: Circle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(verbatim: "Replay intro"))
        .accessibilityIdentifier("item-valuation-replay-intro")
    }

    // MARK: - 工具

    /// 大字显示的金额：进场时先是购入价合计（全新），之后是按成新折算的估值。
    ///
    /// - Parameter percent: 当前的成新百分比。
    private func amount(percent: Int) -> Decimal {
        ItemValuation.amount(summary: summary, conditionPercent: rollsFromPurchase ? 100 : percent)
    }

    /// 写入新的成新；存储会夹进范围并对齐到半成。
    ///
    /// - Parameter percent: 新的成新百分比。
    private func setPercent(_ percent: Int) {
        var updated = store.settings
        updated.conditionPercent = percent
        store.settings = updated
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

// MARK: - 画布

/// 成新刻度的画布。进场进度、成新和按压程度都能做动画，每一帧按它们从 `ValuationGaugeLayout` 重新画。
private struct ValuationGaugeCanvas: View, Animatable {
    /// 进场进度：0 是图标，1 是刻度；弹簧可能略微冲过 1。
    var intro: CGFloat

    /// 显示的成新比例。
    var level: CGFloat

    /// 按住的程度，0...1。
    var press: CGFloat

    /// 气泡里的字，例如「7 成新」。
    let bubbleText: String

    /// 刻度右端的标注，例如「10 成」。
    let maxText: String

    /// 配色。
    let palette: ValuationGaugePalette

    /// 两侧留白：刻度线是斜的，两端会伸出条外一点。
    static let sideInset: CGFloat = 6

    /// 条顶离画布顶的距离：上面放气泡和细茎。
    static let barTop: CGFloat = ValuationGaugeLayout.bubbleGap + ValuationGaugeLayout.bubbleSize.height + 4

    /// 画布高度：气泡、条、刻度和两端标注。
    static let height: CGFloat = barTop + ValuationGaugeLayout.tickTop + ValuationGaugeLayout.majorTick + 22

    /// 进场开始时图标的边长。
    static let iconSide: CGFloat = 84

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(intro, AnimatablePair(level, press)) }
        set {
            intro = newValue.first
            level = newValue.second.first
            press = newValue.second.second
        }
    }

    /// 某个画布宽度下条的几何。
    ///
    /// - Parameter width: 画布宽度。
    static func layout(width: CGFloat) -> ValuationGaugeLayout {
        ValuationGaugeLayout(length: max(width - sideInset * 2, 1))
    }

    var body: some View {
        Canvas { context, size in
            draw(in: &context, size: size)
        }
        .accessibilityHidden(true)
    }

    // MARK: 绘制

    /// 画一帧：图标底板、刻度、两端标注、横条两块、斜面变成的气泡、细茎和气泡里的字。
    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let layout = Self.layout(width: size.width)
        let progress = intro
        let thickness = ValuationGaugeLayout.thickness
        let center = CGPoint(x: Self.sideInset + layout.length / 2, y: Self.barTop + thickness / 2)
        // 竖条「躺下」：图标里朝上的顶端转到右边
        let angle = -Double.pi / 2 * Double(1 - progress)
        let place = Placement(center: center, half: CGSize(width: layout.length / 2, height: thickness / 2), angle: angle)

        drawTile(in: &context, center: center, progress: progress)
        drawTicks(in: &context, layout: layout, progress: progress)

        let parts = layout.barParts(fraction: level)
        let shapeProgress = min(progress, 1.08)
        let bubble = scaledBubble(layout.bubbleFrame(fraction: level))
        let facetProgress = smoothstep(progress / 0.9)

        context.drawLayer { layer in
            layer.addFilter(.shadow(
                color: palette.shadow.opacity(palette.shadowOpacity(progress: progress)),
                radius: lerp(4, 2.5, progress),
                x: 0,
                y: lerp(3, 2, progress)
            ))
            // 折掉的部分随进场慢慢淡下去
            let fade = smoothstep((progress - 0.3) / 0.7)
            let material = smoothstep(progress / 0.8)
            fillBody(
                in: &layer,
                path: place.morph(ValuationGaugeLayout.iconDepreciated, parts.depreciated, iconSide: Self.iconSide, progress: shapeProgress),
                material: material,
                opacity: 1 - 0.72 * fade
            )
            fillBody(
                in: &layer,
                path: place.morph(ValuationGaugeLayout.iconRetained, parts.retained, iconSide: Self.iconSide, progress: shapeProgress),
                material: material,
                opacity: 1
            )

            // 蓝灰斜面 → 气泡：形状逐点插值，描边渐粗、圆头，最后正好是一颗胶囊
            let facet = place.morph(
                ValuationGaugeLayout.iconFacet,
                ValuationGaugeLayout.bubbleCore(in: bubble),
                iconSide: Self.iconSide,
                progress: facetProgress
            )
            let facetStroke = StrokeStyle(lineWidth: bubble.height * facetProgress, lineCap: .round, lineJoin: .round)
            let facetBounds = facet.boundingRect
            let facetShading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: palette.facet),
                startPoint: facetBounds.origin,
                endPoint: CGPoint(x: facetBounds.maxX, y: facetBounds.maxY)
            )
            layer.fill(facet, with: facetShading)
            layer.stroke(facet, with: facetShading, style: facetStroke)
            var mark = layer
            mark.opacity = facetProgress
            mark.fill(facet, with: .color(palette.mark))
            mark.stroke(facet, with: .color(palette.mark), style: facetStroke)
        }

        // 细茎：从气泡底边往下长，穿过脊接到缺口
        let stemIn = smoothstep((progress - 0.75) / 0.25)
        if stemIn > 0 {
            let stem = layout.stem(fraction: level)
            let top = place.point(stem.top)
            let bottom = place.point(stem.bottom)
            var line = Path()
            line.move(to: top)
            line.addLine(to: CGPoint(x: lerp(top.x, bottom.x, stemIn), y: lerp(top.y, bottom.y, stemIn)))
            context.stroke(line, with: .color(palette.mark), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }

        // 气泡里的字
        let labelIn = smoothstep((progress - 0.8) / 0.2)
        if labelIn > 0 {
            var label = context
            label.opacity = labelIn
            let text = label.resolve(
                Text(bubbleText)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.bubbleText)
            )
            label.draw(text, at: place.point(CGPoint(x: bubble.midX, y: bubble.midY)), anchor: .center)
        }
    }

    /// 图标底板：随进场放大、淡进纸里。
    private func drawTile(in context: inout GraphicsContext, center: CGPoint, progress: CGFloat) {
        let tileProgress = smoothstep(progress / 0.5)
        guard tileProgress < 1 else { return }
        let side = Self.iconSide * (1 + 0.45 * tileProgress)
        let rect = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        var tile = context
        tile.opacity = 1 - tileProgress
        tile.fill(
            Path(roundedRect: rect, cornerRadius: side * 0.225, style: .continuous),
            with: .linearGradient(
                Gradient(colors: palette.tile),
                startPoint: rect.origin,
                endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
            )
        )
    }

    /// 斜刻度：从左到右依次长出来；两端写 0 和满格。
    private func drawTicks(in context: inout GraphicsContext, layout: ValuationGaugeLayout, progress: CGFloat) {
        let top = ValuationGaugeLayout.tickTop
        for index in 0...ValuationGaugeLayout.tickCount {
            let grow = smoothstep((progress - 0.55 - CGFloat(index) * 0.012) / 0.18)
            guard grow > 0 else { continue }
            let tick = layout.tick(index)
            let length = ValuationGaugeLayout.tickLength(tick.detent) * grow
            var path = Path()
            path.move(to: barPoint(ValuationGaugeLayout.slantX(tick.x, at: top), top))
            path.addLine(to: barPoint(ValuationGaugeLayout.slantX(tick.x, at: top + length), top + length))
            var stroke = context
            stroke.opacity = grow
            stroke.stroke(
                path,
                with: .color(palette.tick),
                style: StrokeStyle(lineWidth: tick.detent == .major ? 1.2 : 1, lineCap: .round)
            )
        }

        let endsIn = smoothstep((progress - 0.7) / 0.3)
        guard endsIn > 0 else { return }
        var labels = context
        labels.opacity = endsIn
        let labelV = top + ValuationGaugeLayout.majorTick + 4
        let zero = labels.resolve(Text(verbatim: "0").font(.caption).foregroundStyle(palette.secondary))
        labels.draw(zero, at: barPoint(ValuationGaugeLayout.slantX(0, at: labelV), labelV), anchor: .top)
        // 满格的标注右边贴着画布右缘：再顺着斜线往右就会被画布裁掉
        let full = labels.resolve(Text(maxText).font(.caption).foregroundStyle(palette.secondary))
        labels.draw(full, at: barPoint(layout.length + Self.sideInset, labelV), anchor: .topTrailing)
    }

    /// 填一块竖条/横条：先铺图标里的白色质地，再按进度盖上刻度条的蓝灰质地。
    private func fillBody(in context: inout GraphicsContext, path: Path, material: CGFloat, opacity: CGFloat) {
        let bounds = path.boundingRect
        let start = bounds.origin, end = CGPoint(x: bounds.maxX, y: bounds.maxY)
        var body = context
        body.opacity = opacity
        body.fill(path, with: .linearGradient(Gradient(stops: palette.iconBody), startPoint: start, endPoint: end))
        body.opacity = opacity * material
        body.fill(path, with: .linearGradient(Gradient(stops: palette.bar), startPoint: start, endPoint: end))
    }

    /// 按住时气泡略微放大，以底边中点为基准。
    private func scaledBubble(_ frame: CGRect) -> CGRect {
        let scale = 1 + 0.08 * press
        let width = frame.width * scale, height = frame.height * scale
        return CGRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height)
    }

    /// 横条坐标换成画布坐标（不旋转，刻度和标注在条躺平后才出现）。
    private func barPoint(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
        CGPoint(x: Self.sideInset + u, y: Self.barTop + v)
    }
}

/// 进场时的摆放：横条坐标先移到以条中心为原点，再按进场角度旋转，最后放到画布上条中心的位置。
private struct Placement {
    /// 条中心在画布上的位置；图标也以这里为中心。
    let center: CGPoint

    /// 条长、条粗的一半。
    let half: CGSize

    /// 旋转角度，弧度；0 是躺平。
    let angle: Double

    /// 横条坐标里的一个点放到画布上。
    func point(_ bar: CGPoint) -> CGPoint {
        rotated(CGPoint(x: bar.x - half.width, y: bar.y - half.height))
    }

    /// 图标形状和横条形状按进度逐点插值后放到画布上。
    ///
    /// - Parameters:
    ///   - icon: 图标里的顶点，以图标中心为原点、以边长为单位。
    ///   - bar: 横条上同序的顶点。
    ///   - iconSide: 图标边长。
    ///   - progress: 0 是图标，1 是横条。
    func morph(_ icon: [CGPoint], _ bar: [CGPoint], iconSide: CGFloat, progress: CGFloat) -> Path {
        let points = zip(icon, bar).map { start, end in
            rotated(CGPoint(
                x: lerp(start.x * iconSide, end.x - half.width, progress),
                y: lerp(start.y * iconSide, end.y - half.height, progress)
            ))
        }
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }

    /// 以条中心为原点的点旋转后放到画布上。
    private func rotated(_ local: CGPoint) -> CGPoint {
        let cosine = CGFloat(cos(angle)), sine = CGFloat(sin(angle))
        return CGPoint(
            x: center.x + local.x * cosine - local.y * sine,
            y: center.y + local.x * sine + local.y * cosine
        )
    }
}

// MARK: - 配色

/// 刻度的配色：取自芽豆有物图标，深色模式用图标深色版的颜色；其余文字和刻度线用芽豆账本的墨色。
private struct ValuationGaugePalette {
    /// 图标底板的渐变。
    let tile: [Color]

    /// 图标里竖条的白色质地。
    let iconBody: [Gradient.Stop]

    /// 刻度条的蓝灰质地。
    let bar: [Gradient.Stop]

    /// 图标里那道斜面的渐变。
    let facet: [Color]

    /// 气泡和细茎的颜色。
    let mark: Color

    /// 气泡里字的颜色。
    let bubbleText: Color

    /// 刻度线的颜色。
    let tick: Color

    /// 两端标注的颜色。
    let secondary: Color

    /// 阴影的颜色。
    let shadow = Color(rgb: 0x2B3A44)

    /// 是否深色模式。
    private let isDark: Bool

    /// 按外观取配色。
    init(colorScheme: ColorScheme) {
        isDark = colorScheme == .dark
        if isDark {
            tile = [Color(rgb: 0x344652), Color(rgb: 0x10171E)]
            iconBody = Self.stops(0xFFFFFF, 0xC3D2DA, 0x7593A5)
            bar = Self.stops(0xDCE7EC, 0xA9BFCB, 0x7593A5)
            facet = [Color(rgb: 0xBAD8E7), Color(rgb: 0x729DB6), Color(rgb: 0x416880)]
            mark = Color(rgb: 0x9FC0D2)
            bubbleText = Color(rgb: 0x10171E)
            tick = Color(rgb: 0xF2EFE7).opacity(0.38)
            secondary = Color(rgb: 0xEBEBF5).opacity(0.6)
        } else {
            tile = [Color(rgb: 0xE6EDF0), Color(rgb: 0xA6BCC8)]
            iconBody = Self.stops(0xFFFFFF, 0xF5F3EC, 0xDCE5E7)
            bar = Self.stops(0xD3DEE4, 0xA6BCC8, 0x7895A8)
            facet = [Color(rgb: 0xDCEBF1), Color(rgb: 0x9AB8C8), Color(rgb: 0x7895A8)]
            mark = Color(rgb: 0x6F8DA0)
            bubbleText = .white
            tick = Color(rgb: 0x17181A).opacity(0.32)
            secondary = Color(rgb: 0x3C3C43).opacity(0.6)
        }
    }

    /// 阴影浓淡：图标时浓一些，躺平成条后淡一些；深色模式下更浓才看得出。
    func shadowOpacity(progress: CGFloat) -> Double {
        isDark ? 0.45 : Double(lerp(0.22, 0.14, progress))
    }

    /// 图标质地的三段渐变，中间一段在 42% 处，照图标原稿。
    private static func stops(_ first: UInt32, _ middle: UInt32, _ last: UInt32) -> [Gradient.Stop] {
        [
            .init(color: Color(rgb: first), location: 0),
            .init(color: Color(rgb: middle), location: 0.42),
            .init(color: Color(rgb: last), location: 1),
        ]
    }
}

private extension Color {
    /// 用 0xRRGGBB 创建 sRGB 颜色。
    init(rgb: UInt32) {
        self.init(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}

// MARK: - 插值

/// 线性插值。
private func lerp(_ start: CGFloat, _ end: CGFloat, _ progress: CGFloat) -> CGFloat {
    start + (end - start) * progress
}

/// 夹到 0...1 后做平滑过渡（smoothstep），用来让各段错开出场。
private func smoothstep(_ value: CGFloat) -> CGFloat {
    let x = min(max(value, 0), 1)
    return x * x * (3 - 2 * x)
}
