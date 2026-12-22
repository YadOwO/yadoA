import SwiftUI

/// 月度分享图上要写的全部内容，文字都已按当前语言排好；打开分享页时从月度报告取一次。
struct BillShareContent: Identifiable {
    /// 罐子右边的一条小字：小标题、衬线大字、下面一行说明。
    struct Note: Equatable {
        /// 小标题，例如「最多的豆」。
        let label: String
        /// 衬线字，例如「餐饮 31 颗」。
        let value: String
        /// 说明，例如「11月11日」；没有时为 `nil`。
        var detail: String? = nil
    }

    /// 哪个月 `YYYYMM`，也是豆子摆法的种子。
    let id: Int

    /// 一笔支出一颗豆。
    let beans: [BillShareBean]

    /// 金额最大的一笔。
    let largestID: UUID

    /// 「十一月，攒了 88 颗豆。」
    let headline: String

    /// 「一共花了 ¥6,070。」只在显示金额时写。
    let totalLine: String

    /// 说明怎么看：「一笔支出一颗豆，花得越多，豆越大。」
    let caption: String

    /// 最大的一颗：只写分类和日期，不写备注、商家，免得带出隐私。
    let largest: Note

    /// 最大一颗的金额，只在显示金额时写，换掉日期。
    let largestAmount: String

    /// 最多的豆是哪个分类。
    let frequent: Note?

    /// 记了几天。
    let recorded: Note

    /// 落款左边的 App 名。
    let appName: String

    /// 落款右边的年月。
    let period: String

    /// 从月度报告取内容；年度报告、这个月没有支出时为 `nil`。
    ///
    /// - Parameters:
    ///   - report: 月度报告。
    ///   - text: 报告的文案工具，带当前语言和账本币种。
    init?(report: BillReportPresentation, text: BillReportText) {
        guard case let .month(month) = report.scope, let largestEntry = report.largestExpenses.first else { return nil }
        let count = report.expenseBeans.count
        id = month.value
        beans = report.expenseBeans
        largestID = largestEntry.id
        headline = text.format(
            count == 1 ? "bill.share.headline.one" : "bill.share.headline",
            text.fullMonthTitle(month),
            count.formatted(.number.locale(text.locale))
        )
        totalLine = text.format("bill.share.total", text.wholeMoney(report.totals.expense))
        caption = text.string("bill.share.caption")
        largest = Note(
            label: text.string("bill.share.largest"),
            value: largestEntry.categoryTitle,
            detail: text.dayTitle(largestEntry.transactionDay)
        )
        largestAmount = text.wholeMoney(largestEntry.amount)
        frequent = report.mostFrequentExpense.map { frequent in
            Note(
                label: text.string("bill.share.frequent"),
                value: text.format(
                    "bill.share.frequent.value",
                    frequent.item.title,
                    frequent.count.formatted(.number.locale(text.locale))
                )
            )
        }
        recorded = Note(
            label: text.string("bill.report.fact.recorded"),
            value: text.format(
                "bill.report.fact.recorded.value",
                report.recordedDays.formatted(.number.locale(text.locale))
            )
        )
        appName = text.string("app.name")
        period = text.periodTitle(report.scope)
    }

    /// 读屏念的整张图内容，和图上写的一致。
    ///
    /// - Parameters:
    ///   - marksLargest: 图上是否标出最大的一颗。
    ///   - showsAmounts: 图上是否写金额。
    func accessibilityText(marksLargest: Bool, showsAmounts: Bool) -> String {
        var parts = [headline]
        if showsAmounts { parts.append(totalLine) }
        if marksLargest {
            parts.append(contentsOf: [largest.label, largest.value])
            if showsAmounts {
                parts.append(largestAmount)
            } else if let detail = largest.detail {
                parts.append(detail)
            }
        }
        if let frequent { parts.append(contentsOf: [frequent.label, frequent.value]) }
        parts.append(contentsOf: [recorded.label, recorded.value])
        return parts.joined(separator: ", ")
    }
}

/// 月度分享图「一罐豆」：一笔支出一颗豆，月底攒成一罐。3:4 竖图，按 3 倍导出是 1080×1440。
///
/// 这是发到外面去的一张图，不跟随深色外观和系统字号，永远是浅色纸面；颜色因此写死，和浅色下的纸色、墨色、账本红一致。
struct BillShareImage: View {
    /// 设计尺寸，图里所有坐标都按它写。
    static let size = CGSize(width: 360, height: 480)

    /// 纸色。
    private static let paper = Color(red: 0xF2 / 255, green: 0xEF / 255, blue: 0xE7 / 255)
    /// 墨色。
    private static let ink = Color(red: 0x17 / 255, green: 0x18 / 255, blue: 0x1A / 255)
    /// 账本红，只用在最大的一颗豆上。
    private static let red = Color(red: 0xD5 / 255, green: 0x45 / 255, blue: 0x2B / 255)

    /// 罐子缩小一点、靠左放，右边留给小字。
    private static let jarScale: CGFloat = 0.93
    /// 罐子整体往左移多少。
    private static let jarOffsetX: CGFloat = -48
    /// 桌面那条线的高度，罐子缩小时底部贴着它。
    private static let ground: CGFloat = 410
    /// 右边小字的左沿。
    private static let noteX: CGFloat = 234

    /// 图上的文字和豆子。
    let content: BillShareContent

    /// 摆好的豆子；还没算好时是空罐子。
    let beans: [BillJarLayout.Bean]

    /// 是否把最大的一颗画成红豆并写明是什么；关掉时它和别的豆一样是黑的。
    let marksLargest: Bool

    /// 是否写金额。
    let showsAmounts: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Self.paper
            drawing
            title
                .frame(width: 304, alignment: .leading)
                .offset(x: 28, y: 38)
            notes
            footer
                .frame(width: 304, height: 20)
                .offset(x: 28, y: 436)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .clipped()
        .foregroundStyle(Self.ink)
        .environment(\.colorScheme, .light)
        .dynamicTypeSize(.large)
    }

    // MARK: - 文字

    /// 左上角的标题、总支出和一句说明。
    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(content.headline)
                .font(.system(size: 23, weight: .bold, design: .serif))
            if showsAmounts {
                Text(content.totalLine)
                    .font(.system(size: 23, weight: .bold, design: .serif))
            }
            Text(content.caption)
                .font(.system(size: 11.5))
                .foregroundStyle(Self.ink.opacity(0.62))
                .padding(.top, 4)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    /// 罐子右边的几条小字。最大的一颗跟着红豆的高度走，另外两条排在它下面；
    /// 豆子少、红豆很低时改放到上面，免得压到桌面线。
    private var notes: some View {
        let slots = noteSlots
        return ZStack(alignment: .topLeading) {
            if marksLargest {
                note(content.largest, amount: showsAmounts ? content.largestAmount : nil)
                    .offset(x: Self.noteX, y: slots.largest - 10)
            }
            if let frequent = content.frequent {
                note(frequent, amount: nil)
                    .offset(x: Self.noteX, y: slots.frequent - 10)
            }
            note(content.recorded, amount: nil)
                .offset(x: Self.noteX, y: slots.recorded - 10)
        }
    }

    /// 一条小字。
    ///
    /// - Parameters:
    ///   - note: 小标题、大字和说明。
    ///   - amount: 金额；有值时用红字写在说明的位置上。
    private func note(_ note: BillShareContent.Note, amount: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(note.label)
                .font(.system(size: 11))
                .foregroundStyle(Self.ink.opacity(0.62))
            Text(note.value)
                .font(.system(size: 16.5, weight: .semibold, design: .serif))
            if let amount {
                Text(amount)
                    .font(.system(size: 16.5, weight: .semibold, design: .serif))
                    .foregroundStyle(Self.red)
            } else if let detail = note.detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Self.ink.opacity(0.7))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(width: 104, alignment: .leading)
    }

    /// 落款：标记、App 名和年月。
    private var footer: some View {
        HStack(spacing: 5) {
            Image(.brandMark)
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
            Text(content.appName)
                .font(.system(size: 12, weight: .semibold))
            Spacer(minLength: 8)
            Text(content.period)
                .font(.system(size: 12))
                .foregroundStyle(Self.ink.opacity(0.62))
        }
        .lineLimit(1)
    }

    // MARK: - 位置

    /// 最大的一颗在整张图里的位置。
    private var largestCenter: CGPoint? {
        beans.last(where: \.isLargest).map { bean in
            CGPoint(
                x: bean.center.x * Self.jarScale + Self.jarOffsetX,
                y: Self.ground + (bean.center.y - Self.ground) * Self.jarScale
            )
        }
    }

    /// 三条小字各自的高度。
    private var noteSlots: (largest: CGFloat, frequent: CGFloat, recorded: CGFloat) {
        guard marksLargest, let center = largestCenter else { return (172, 250, 314) }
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

    // MARK: - 画

    /// 罐子、豆子、桌面线和指向最大一颗的引线。
    private var drawing: some View {
        Canvas { context, _ in
            var jar = context
            jar.translateBy(x: Self.jarOffsetX, y: Self.ground * (1 - Self.jarScale))
            jar.scaleBy(x: Self.jarScale, y: Self.jarScale)
            drawBeans(in: jar)
            drawJar(in: jar)

            context.stroke(
                BillJarDrawing.curve([
                    CGPoint(x: 24, y: 411), CGPoint(x: 120, y: 410), CGPoint(x: 230, y: 411.4), CGPoint(x: 336, y: 410.6)
                ]),
                with: .color(Self.ink),
                style: Self.pen(1.3)
            )
            drawLeader(in: context)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    /// 一颗颗豆子，最大的一颗按开关画成红色。
    private func drawBeans(in context: GraphicsContext) {
        for bean in beans {
            var local = context
            local.translateBy(x: bean.center.x, y: bean.center.y)
            local.rotate(by: .degrees(bean.degrees))
            let radius = bean.radius * 0.97
            let color = bean.isLargest && marksLargest ? Self.red : Self.ink
            local.fill(BillJarDrawing.bean(radius: radius, seed: bean.id.handDrawnSeed), with: .color(color))
            local.stroke(
                BillJarDrawing.beanShine(radius: radius),
                with: .color(Self.paper.opacity(0.75)),
                style: Self.pen(max(0.6, radius * 0.1))
            )
        }
    }

    /// 罐身、罐口、反光和盖子。
    private func drawJar(in context: GraphicsContext) {
        let ink = GraphicsContext.Shading.color(Self.ink)
        context.stroke(BillJarDrawing.body, with: ink, style: Self.pen(2.2))
        context.stroke(BillJarDrawing.shine, with: .color(Self.ink.opacity(0.35)), style: Self.pen(1.4))
        context.stroke(BillJarDrawing.neck, with: ink, style: Self.pen(1.6))
        let lid = BillJarDrawing.lid
        context.fill(lid, with: .color(Self.paper))
        context.stroke(lid, with: ink, style: Self.pen(2.2))
        context.stroke(BillJarDrawing.ridges, with: .color(Self.ink.opacity(0.55)), style: Self.pen(1.1))
    }

    /// 从红豆拉到右边小字的一条细线。
    private func drawLeader(in context: GraphicsContext) {
        guard marksLargest, let bean = beans.last(where: \.isLargest), let center = largestCenter else { return }
        let radius = bean.radius
        let noteY = noteSlots.largest
        let line = BillJarDrawing.curve([
            CGPoint(x: center.x + radius * 0.5, y: center.y - radius * Self.jarScale - 4),
            CGPoint(x: center.x + radius * 0.8 + 5, y: noteY + 5),
            CGPoint(x: Self.noteX - 6, y: noteY - 3)
        ])
        context.stroke(line, with: .color(Self.red), style: Self.pen(1.4))
    }

    /// 圆头的笔。
    private static func pen(_ width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    }
}
