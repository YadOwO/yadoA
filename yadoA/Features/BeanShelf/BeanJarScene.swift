import SwiftUI

/// 一只大罐子站在桌面线上，右边写几条小字或数天数的笔画。月度分享图和豆架里点开一罐共用。
///
/// 坐标是 360×480 的一张图（和 `BillShareImage` 同一套）。需要放大时用 `scale` 按原大画，不套 `scaleEffect`，字才不会糊。
struct BeanJarScene: View, Animatable {
    /// 一条小字：小标题、衬线大字、下面一行说明。
    struct Note: Equatable {
        /// 小标题，例如「最多的豆」。
        let label: String
        /// 衬线字，例如「餐饮 31 颗」。
        let value: String
        /// 说明，例如「11月11日」；没有时为 `nil`。
        var detail: String?
        /// 说明是不是金额；是时用红色大字。
        var isDetailAmount = false
    }

    /// 罐子右边写什么。
    enum Side: Equatable {
        /// 什么都不写。
        case none
        /// 几条小字。`largest` 有值时从红豆拉一条线过来。
        case notes(largest: Note?, frequent: Note?, recorded: Note)
        /// 一天一笔，写满 `total` 笔；没记到的是淡的。
        case tally(days: Int, total: Int)
    }

    /// 整张图的设计尺寸。
    static let size = CGSize(width: 360, height: 480)
    /// 罐子缩小一点、靠左放，右边留给小字。
    private static let jarScale: CGFloat = 0.93
    /// 罐子整体往左移多少。
    private static let jarOffsetX: CGFloat = -48
    /// 桌面那条线的高度，罐子缩小时底部贴着它。
    private static let ground: CGFloat = 410
    /// 右边小字的左沿。
    private static let noteX: CGFloat = 234
    /// 整张图对应罐子坐标里的哪一块，贴豆子图时用。
    private static let jarViewport = CGRect(
        x: -jarOffsetX / jarScale,
        y: ground - ground / jarScale,
        width: size.width / jarScale,
        height: size.height / jarScale
    )

    @Environment(\.locale) private var locale

    /// 摆好的豆子；还没算好时是空罐子。
    let beans: [BillJarLayout.Bean]
    /// 有值时豆子贴后台画好的图，封罐动画和翻页不用逐颗重画，这里只画最大的红豆；底色必须是纸色。
    /// 分享图要按原大导出，不传，逐颗画。
    var pile: BeanJarPileRequest?
    /// 颜色。
    let palette: BeanJarPalette
    /// 是否把最大的一颗画成红豆。
    let marksLargest: Bool
    /// 盖子的样子。
    let closure: BeanJarClosure
    /// 右边写什么。
    let side: Side
    /// 封罐动画的进度，只在 `closure` 是特别版时用；1 是封好了。
    var ceremony: CGFloat = 1
    /// 按设计尺寸放大几倍画。
    var scale: CGFloat = 1

    /// 封罐动画逐帧重画靠它。
    var animatableData: CGFloat {
        get { ceremony }
        set { ceremony = newValue }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let pile {
                BeanPileLayer(pile: pile, viewport: Self.jarViewport, skipsLargest: marksLargest)
            }
            drawing
            if case let .notes(largest, frequent, recorded) = side {
                let slots = noteSlots
                if let largest { placed(largest, at: slots.largest) }
                if let frequent { placed(frequent, at: slots.frequent) }
                placed(recorded, at: slots.recorded)
            }
        }
        .frame(width: Self.size.width * scale, height: Self.size.height * scale, alignment: .topLeading)
        .foregroundStyle(palette.ink)
    }

    // MARK: - 小字

    /// 放到位的一条小字。
    private func placed(_ note: Note, at y: CGFloat) -> some View {
        BeanJarNoteView(note: note, palette: palette, scale: scale)
            .frame(width: 104 * scale, alignment: .leading)
            .offset(x: Self.noteX * scale, y: (y - 10) * scale)
    }

    /// 最大的一颗在整张图里的位置。
    private var largestCenter: CGPoint? {
        beans.last(where: \.isLargest).map { bean in
            CGPoint(
                x: bean.center.x * Self.jarScale + Self.jarOffsetX,
                y: Self.ground + (bean.center.y - Self.ground) * Self.jarScale
            )
        }
    }

    /// 三条小字各自的高度：最大的一颗跟着红豆的高度走，另外两条排在它下面；
    /// 豆子少、红豆很低时改放到上面，免得压到桌面线。
    private var noteSlots: (largest: CGFloat, frequent: CGFloat, recorded: CGFloat) {
        guard hasLargestNote, let center = largestCenter else { return (172, 250, 314) }
        let largest = max(172, min(center.y - 34, 322))
        if largest <= 240 {
            return (largest, largest + 76, largest + 140)
        }
        if largest <= 300 {
            // 半罐左右：上面一条，下面一条
            return (largest, largest - 66, largest + 76)
        }
        return (largest, largest - 132, largest - 68)
    }

    /// 有没有「最大的一颗」那一条。
    private var hasLargestNote: Bool {
        if case let .notes(largest, _, _) = side { return largest != nil }
        return false
    }

    // MARK: - 画

    /// 在这一层逐颗画的豆子：豆子已经贴了图时只剩红豆。
    private var drawnBeans: [BillJarLayout.Bean] {
        guard pile != nil else { return beans }
        return marksLargest ? beans.filter { $0.isLargest } : []
    }

    /// 罐子、豆子、桌面线，以及引线或笔画。
    private var drawing: some View {
        Canvas { context, _ in
            context.scaleBy(x: scale, y: scale)
            var jar = context
            jar.translateBy(x: Self.jarOffsetX, y: Self.ground * (1 - Self.jarScale))
            jar.scaleBy(x: Self.jarScale, y: Self.jarScale)
            let isSealed = closure == .sealed
            let painter = BeanJarPainter(palette: palette, seal: isSealed ? BeanJarSeal(locale: locale) : nil)
            painter.draw(
                in: jar,
                beans: drawnBeans,
                marksLargest: marksLargest,
                closure: isSealed ? BeanJarClosure(ceremony: ceremony) : closure
            )
            context.stroke(
                BillJarDrawing.curve([
                    CGPoint(x: 24, y: 411), CGPoint(x: 120, y: 410), CGPoint(x: 230, y: 411.4), CGPoint(x: 336, y: 410.6)
                ]),
                with: .color(palette.ink),
                style: painter.pen(1.3)
            )
            drawLeader(in: context, painter: painter)
            drawTally(in: context, painter: painter)
        }
        .frame(width: Self.size.width * scale, height: Self.size.height * scale)
        .accessibilityHidden(true)
    }

    /// 从红豆拉到右边小字的一条细线。
    private func drawLeader(in context: GraphicsContext, painter: BeanJarPainter) {
        guard hasLargestNote, let bean = beans.last(where: \.isLargest), let center = largestCenter else { return }
        let radius = bean.radius
        let noteY = noteSlots.largest
        let line = BillJarDrawing.curve([
            CGPoint(x: center.x + radius * 0.5, y: center.y - radius * Self.jarScale - 4),
            CGPoint(x: center.x + radius * 0.8 + 5, y: noteY + 5),
            CGPoint(x: Self.noteX - 6, y: noteY - 3)
        ])
        context.stroke(line, with: .color(palette.red), style: painter.pen(1.4))
    }

    /// 一天一笔：记过的是墨色粗线，没记到的淡而细。
    private func drawTally(in context: GraphicsContext, painter: BeanJarPainter) {
        guard case let .tally(days, total) = side else { return }
        let isChinese = locale.writesBeanTallyInChinese
        for index in 0..<total {
            let mark = index / BeanTallyDrawing.strokesPerMark
            let cell = CGRect(x: 250, y: 249 + CGFloat(mark) * 74, width: 52, height: 52)
            let isDone = index < days
            context.stroke(
                BeanTallyDrawing.stroke(index, in: cell, isChinese: isChinese),
                with: .color(palette.ink.opacity(isDone ? 1 : 0.2)),
                style: painter.pen(isDone ? 4 : 2.2)
            )
        }
    }
}

/// 罐子旁边的一条小字。
struct BeanJarNoteView: View {
    /// 写什么。
    let note: BeanJarScene.Note
    /// 颜色。
    let palette: BeanJarPalette
    /// 字按设计尺寸放大几倍。
    var scale: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 3 * scale) {
            Text(note.label)
                .font(.system(size: 11 * scale))
                .foregroundStyle(palette.ink.opacity(0.62))
            Text(note.value)
                .font(valueFont)
            if let detail = note.detail {
                if note.isDetailAmount {
                    Text(detail)
                        .font(valueFont)
                        .foregroundStyle(palette.red)
                } else {
                    Text(detail)
                        .font(.system(size: 12 * scale))
                        .foregroundStyle(palette.ink.opacity(0.7))
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    /// 衬线大字。
    private var valueFont: Font {
        .system(size: 16.5 * scale, weight: .semibold, design: .serif)
    }
}
