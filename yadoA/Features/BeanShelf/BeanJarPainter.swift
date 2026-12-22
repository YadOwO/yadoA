import SwiftUI

/// 画罐子用的几种颜色。App 里跟着深浅色外观走，分享图永远是浅色纸面。
struct BeanJarPalette {
    /// 墨色：线条和字。
    let ink: Color
    /// 豆子：浅色下就是墨色，深色下比线条暗一些，一架子豆子才不刺眼。
    let bean: Color
    /// 看结余时，结余为正的那几天；跟着「设置 › 正负颜色」。
    let positive: Color
    /// 看结余时，结余为负的那几天。
    let negative: Color
    /// 纸色：盖子的底、豆子上的反光。
    let paper: Color
    /// 封条的纸，比纸面亮一点。
    let slip: Color
    /// 账本红：最大的一颗、封条上的印。
    let red: Color

    /// App 里用的颜色。
    ///
    /// - Parameter convention: 用户选的正负颜色。
    static func app(_ convention: AmountColorConvention) -> BeanJarPalette {
        BeanJarPalette(
            ink: .primary,
            bean: Color(.beanInk),
            positive: convention.color(for: .positive) ?? Color(.beanInk),
            negative: convention.color(for: .negative) ?? Color(.beanInk),
            paper: Color(.paperBackground),
            slip: Color(.paperSurface),
            red: Color(.ledgerRed)
        )
    }

    /// 分享图用的颜色：写死，和浅色下的纸色、墨色、账本红、账本绿一致。
    ///
    /// - Parameter convention: 用户选的正负颜色。
    static func share(_ convention: AmountColorConvention) -> BeanJarPalette {
        let ink = Color(red: 0x17 / 255, green: 0x18 / 255, blue: 0x1A / 255)
        let red = Color(red: 0xD5 / 255, green: 0x45 / 255, blue: 0x2B / 255)
        let green = Color(red: 0x2E / 255, green: 0x7D / 255, blue: 0x52 / 255)
        return BeanJarPalette(
            ink: ink,
            bean: ink,
            positive: convention.usesRed(for: .positive) == true ? red : green,
            negative: convention.usesRed(for: .negative) == true ? red : green,
            paper: Color(red: 0xF2 / 255, green: 0xEF / 255, blue: 0xE7 / 255),
            slip: Color(red: 0xFB / 255, green: 0xF9 / 255, blue: 0xF3 / 255),
            red: red
        )
    }
}

/// 盖子、封条和红印各盖到了哪一步，都是 0 到 1。
struct BeanJarClosure: Equatable {
    /// 盖子：0 斜着悬在罐口上方，1 盖好。
    var lid: CGFloat
    /// 封条：0 没有，1 贴好。
    var strip: CGFloat = 0
    /// 红印：0 没有，1 盖好。
    var stamp: CGFloat = 0

    /// 还没过完的这个月：盖子开着。
    static let open = BeanJarClosure(lid: 0)
    /// 过完的月份：盖好。
    static let closed = BeanJarClosure(lid: 1)
    /// 特别版：盖好、贴着封条、盖了红印。
    static let sealed = BeanJarClosure(lid: 1, strip: 1, stamp: 1)

    init(lid: CGFloat, strip: CGFloat = 0, stamp: CGFloat = 0) {
        self.lid = lid
        self.strip = strip
        self.stamp = stamp
    }

    /// 封罐动画走到某一刻的样子：先落盖子，再贴封条，最后盖印。
    ///
    /// - Parameter progress: 整段动画的进度，0 到 1。
    init(ceremony progress: CGFloat) {
        /// 整段里 `start` 到 `end` 这一截自己的进度，头尾放慢。
        func part(_ start: CGFloat, _ end: CGFloat) -> CGFloat {
            let value = min(max((progress - start) / (end - start), 0), 1)
            return value * value * (3 - 2 * value)
        }
        self.init(lid: part(0, 0.36), strip: part(0.46, 0.76), stamp: part(0.88, 1))
    }
}

/// 特别版封条和红印上的字，按当前语言取。
struct BeanJarSeal: Equatable {
    /// 封条上的字，例如「新年第一罐」。
    let strip: String
    /// 印章上的字，例如「封」。
    let stamp: String
    /// 中文一个字一个字往下排；英文整行转过来写。
    let stacksCharacters: Bool

    /// - Parameter locale: 当前语言环境。
    init(locale: Locale) {
        strip = AccountLocalization.string("bean.shelf.edition.strip", locale: locale)
        stamp = AccountLocalization.string("bean.shelf.edition.stamp", locale: locale)
        stacksCharacters = locale.writesBeanTallyInChinese
    }
}

extension Locale {
    /// 记天数写「正」字、封条竖着写的语言（中文）；其他语言用四竖一斜。
    var writesBeanTallyInChinese: Bool {
        language.languageCode == .chinese
    }
}

/// 画一只罐子：豆子、罐身、盖子、封条和红印。豆架、点开一罐、分享图和小图标共用。
///
/// 坐标都是罐子自己的画布（和 `BillJarDrawing` 同一套），调用方先把画布缩放、平移好。
struct BeanJarPainter {
    /// 颜色。
    let palette: BeanJarPalette

    /// 线条加粗几倍：罐子缩得很小时线要画粗一点才看得清。
    var thickness: CGFloat = 1

    /// 特别版封条上的字；普通罐子为 `nil`，不画封条。
    var seal: BeanJarSeal?

    /// 画整只罐子。
    ///
    /// - Parameters:
    ///   - context: 已经换到罐子坐标的画布。
    ///   - beans: 摆好的豆子。
    ///   - marksLargest: 是否把最大的一颗画成红豆。
    ///   - closure: 盖子和封条盖到哪一步。
    func draw(in context: GraphicsContext, beans: [BillJarLayout.Bean], marksLargest: Bool, closure: BeanJarClosure) {
        drawBeans(in: context, beans: beans, marksLargest: marksLargest)
        let ink = GraphicsContext.Shading.color(palette.ink)
        context.stroke(BillJarDrawing.body, with: ink, style: pen(2.2))
        context.stroke(BillJarDrawing.shine, with: .color(palette.ink.opacity(0.35)), style: pen(1.4))
        context.stroke(BillJarDrawing.neck, with: ink, style: pen(1.6))
        drawLid(in: context, progress: closure.lid)
        if let seal {
            drawStrip(in: context, seal: seal, progress: closure.strip)
            drawStamp(in: context, seal: seal, progress: closure.stamp)
        }
    }

    /// 一颗颗豆子。
    private func drawBeans(in context: GraphicsContext, beans: [BillJarLayout.Bean], marksLargest: Bool) {
        for bean in beans {
            var local = context
            local.translateBy(x: bean.center.x, y: bean.center.y)
            local.rotate(by: .degrees(bean.degrees))
            let radius = bean.radius * 0.97
            local.fill(
                BillJarDrawing.bean(radius: radius, seed: UInt64(bean.id)),
                with: .color(color(of: bean, marksLargest: marksLargest))
            )
            local.stroke(
                BillJarDrawing.beanShine(radius: radius),
                with: .color(palette.paper.opacity(0.75)),
                style: StrokeStyle(lineWidth: max(0.6, radius * 0.1), lineCap: .round)
            )
        }
    }

    /// 一颗豆的颜色：看结余时按正负上色，要标出来的最大一颗用红色，其余都一样。
    private func color(of bean: BillJarLayout.Bean, marksLargest: Bool) -> Color {
        switch bean.tint {
        case .positive: palette.positive
        case .negative: palette.negative
        case nil: bean.isLargest && marksLargest ? palette.red : palette.bean
        }
    }

    /// 盖子；没盖上时斜着悬在罐口右上方。
    private func drawLid(in context: GraphicsContext, progress: CGFloat) {
        var local = context
        let lift = 1 - progress
        local.translateBy(x: 14 * lift, y: -34 * lift)
        // 绕盖子中心转
        local.translateBy(x: 180, y: 134)
        local.rotate(by: .degrees(-11 * Double(lift)))
        local.translateBy(x: -180, y: -134)
        let lid = BillJarDrawing.lid
        local.fill(lid, with: .color(palette.paper))
        local.stroke(lid, with: .color(palette.ink), style: pen(2.2))
        local.stroke(BillJarDrawing.ridges, with: .color(palette.ink.opacity(0.55)), style: pen(1.1))
    }

    /// 从盖子贴到罐身的封条，按进度从上往下展开。
    private func drawStrip(in context: GraphicsContext, seal: BeanJarSeal, progress: CGFloat) {
        guard progress > 0 else { return }
        var local = context
        local.clip(to: Path(CGRect(x: 150, y: 110, width: 60, height: 6 + 134 * progress)))
        var slip = Path()
        slip.move(to: CGPoint(x: 161, y: 118.5))
        slip.addLine(to: CGPoint(x: 199, y: 118))
        slip.addLine(to: CGPoint(x: 199.6, y: 246))
        slip.addLine(to: CGPoint(x: 160.6, y: 246.6))
        slip.closeSubpath()
        local.fill(slip, with: .color(palette.slip))
        local.stroke(slip, with: .color(palette.ink), style: pen(1.6))
        var margins = Path()
        for x in [164.5, 195.5] {
            margins.move(to: CGPoint(x: x, y: 122))
            margins.addLine(to: CGPoint(x: x, y: 242))
        }
        local.stroke(margins, with: .color(palette.ink.opacity(0.35)), style: pen(0.8))

        if seal.stacksCharacters {
            for (index, character) in seal.strip.enumerated() {
                local.draw(
                    label(String(character), size: 16, color: palette.ink),
                    at: CGPoint(x: 180, y: 135.5 + CGFloat(index) * 18.4)
                )
            }
        } else {
            local.translateBy(x: 180, y: 170)
            local.rotate(by: .degrees(90))
            local.draw(label(seal.strip, size: 11.5, color: palette.ink), at: .zero)
        }
    }

    /// 封条下端的红印，盖下去时从大到小。
    private func drawStamp(in context: GraphicsContext, seal: BeanJarSeal, progress: CGFloat) {
        guard progress > 0 else { return }
        var local = context
        local.opacity = Double(min(1, progress * 2))
        local.translateBy(x: 203, y: 241)
        local.rotate(by: .degrees(-9))
        let scale = 1 + (1 - progress) * 0.7
        local.scaleBy(x: scale, y: scale)
        local.fill(Path(roundedRect: CGRect(x: -19, y: -19, width: 38, height: 38), cornerRadius: 5), with: .color(palette.red))
        local.stroke(
            Path(roundedRect: CGRect(x: -15.6, y: -15.6, width: 31.2, height: 31.2), cornerRadius: 3),
            with: .color(palette.paper),
            lineWidth: 1.2
        )
        local.draw(label(seal.stamp, size: seal.stacksCharacters ? 23 : 15, color: palette.paper), at: .zero)
    }

    /// 封条和印章上的衬线字；画在罐子坐标里，不跟随系统字号。
    private func label(_ text: String, size: CGFloat, color: Color) -> Text {
        Text(verbatim: text)
            .font(.system(size: size, weight: .bold, design: .serif))
            .foregroundStyle(color)
    }

    /// 圆头的笔。
    ///
    /// - Parameter width: 罐子原大时的线宽。
    func pen(_ width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: width * thickness, lineCap: .round, lineJoin: .round)
    }
}

/// 数天数的笔画：中文写「正」字，其他语言画四竖一斜，都是五笔一组。
nonisolated enum BeanTallyDrawing {
    /// 一组几笔。
    static let strokesPerMark = 5

    /// 「正」字的五笔，在 1×1 的格子里。
    private static let chinese: [(CGPoint, CGPoint)] = [
        (CGPoint(x: 0.14, y: 0.12), CGPoint(x: 0.86, y: 0.1)),
        (CGPoint(x: 0.5, y: 0.11), CGPoint(x: 0.5, y: 0.9)),
        (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.82, y: 0.48)),
        (CGPoint(x: 0.24, y: 0.46), CGPoint(x: 0.24, y: 0.9)),
        (CGPoint(x: 0.02, y: 0.91), CGPoint(x: 0.98, y: 0.89))
    ]

    /// 四竖一斜，在 1×1 的格子里。
    private static let western: [(CGPoint, CGPoint)] = [
        (CGPoint(x: 0.17, y: 0.1), CGPoint(x: 0.15, y: 0.9)),
        (CGPoint(x: 0.39, y: 0.12), CGPoint(x: 0.38, y: 0.91)),
        (CGPoint(x: 0.61, y: 0.09), CGPoint(x: 0.62, y: 0.89)),
        (CGPoint(x: 0.84, y: 0.11), CGPoint(x: 0.83, y: 0.9)),
        (CGPoint(x: 0, y: 0.72), CGPoint(x: 1, y: 0.28))
    ]

    /// 第几笔的线条，略有弯曲。
    ///
    /// - Parameters:
    ///   - index: 从 0 数的第几笔，决定落在第几组、哪一画。
    ///   - rect: 这一组所在的格子。
    ///   - isChinese: 是否写「正」字。
    static func stroke(_ index: Int, in rect: CGRect, isChinese: Bool) -> Path {
        let strokes = isChinese ? chinese : western
        let (start, end) = strokes[index % strokesPerMark]
        var random = BillJarRandom(seed: UInt64(index) + 14)
        let bend = rect.width * 0.025
        let from = CGPoint(x: rect.minX + start.x * rect.width, y: rect.minY + start.y * rect.height)
        let to = CGPoint(x: rect.minX + end.x * rect.width, y: rect.minY + end.y * rect.height)
        let middle = CGPoint(x: (from.x + to.x) / 2 + random.jitter(bend), y: (from.y + to.y) / 2 + random.jitter(bend))
        return BillJarDrawing.curve([from, middle, to])
    }
}
