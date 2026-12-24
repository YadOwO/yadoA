import SwiftUI
import UIKit

/// 鲸鱼在页面上的一个姿势：在哪、多大、转了多少、尾巴摆到哪。
nonisolated struct InkWhalePose: Equatable {
    /// 画板中心。
    var center: CGPoint

    /// 画板宽度。
    var width: CGFloat

    /// 绕中心转多少度；鲸鱼头朝左，负数是低头，正数是抬头。
    var degrees: Double = 0

    /// 尾巴摆了多少度，越靠近尾巴摆得越多；0 是原来的样子。
    var flap: Double = 0
}

/// DeepSeek 的手绘鲸鱼：照着他们 logo 的外形，用毛笔重新描了一遍，背上留几道没蘸到墨的飞白。
///
/// App 里所有的鲸鱼（模型卡片、会员演示、聊天页的模型按钮和等回复时游的那条）都从这里画，颜色由用的地方定。
/// 以后要换成别的图形，只改这里的 `outline`、`dryStrokes` 和 `designBounds`，用的地方不用动。
enum InkWhale {
    /// 一道飞白：起点、两个控制点、终点和笔宽，坐标和 `outline` 同一块画板。
    private struct DryStroke {
        /// 起点。
        let start: CGPoint

        /// 靠近起点的控制点。
        let control1: CGPoint

        /// 靠近终点的控制点。
        let control2: CGPoint

        /// 终点。
        let end: CGPoint

        /// 笔宽。
        let width: CGFloat
    }

    /// 图形所在的画板：比外形四周多留一两个单位，抖动的笔迹不会被裁掉。
    static let designBounds = CGRect(x: -2, y: -1, width: 61, height: 46)

    /// 画板的高宽比，按宽度算高度时用。
    static var heightRatio: CGFloat { designBounds.height / designBounds.width }

    /// 鲸鱼的外形，画在 `designBounds` 上；肚皮和眼睛是镂空的，按奇偶规则填色。
    static let path: Path = {
        var path = Path()
        for points in outline {
            addLoop(points, to: &path)
        }
        return path
    }()

    /// 菜单里用的小图标：系统菜单只认图片，画成一张可以跟着文字变色的图。
    static let menuImage: UIImage = {
        let size = CGSize(width: 24, height: 24 * heightRatio)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let scale = size.width / designBounds.width
            context.cgContext.scaleBy(x: scale, y: scale)
            context.cgContext.translateBy(x: -designBounds.minX, y: -designBounds.minY)
            context.cgContext.addPath(path.cgPath)
            context.cgContext.setFillColor(UIColor.black.cgColor)
            context.cgContext.fillPath(using: .evenOdd)
        }
        return image.withRenderingMode(.alwaysTemplate)
    }()

    /// 在画布上画一条鲸鱼。
    ///
    /// - Parameters:
    ///   - context: 画布。
    ///   - rect: 画板放在哪里，高宽比要和 `designBounds` 一致。
    ///   - shading: 用什么填。
    ///   - angle: 绕画板中心转多少度。
    ///   - showsDryStrokes: 是否留飞白；图标很小时飞白只会糊成一团，不画。
    static func draw(
        in context: GraphicsContext,
        rect: CGRect,
        shading: GraphicsContext.Shading,
        angle: Angle = .zero,
        showsDryStrokes: Bool = true
    ) {
        let scale = rect.width / designBounds.width
        var whale = context
        whale.translateBy(x: rect.midX, y: rect.midY)
        whale.rotate(by: angle)
        whale.scaleBy(x: scale, y: scale)
        whale.translateBy(x: -designBounds.midX, y: -designBounds.midY)
        guard showsDryStrokes else {
            whale.fill(path, with: shading, style: FillStyle(eoFill: true))
            return
        }
        // 单独一层：先填整条鲸鱼，再把飞白擦掉，不影响下面已经画好的水
        whale.drawLayer { layer in
            layer.fill(path, with: shading, style: FillStyle(eoFill: true))
            layer.blendMode = .destinationOut
            for stroke in dryStrokes {
                var line = Path()
                line.move(to: stroke.start)
                line.addCurve(to: stroke.end, control1: stroke.control1, control2: stroke.control2)
                layer.stroke(line, with: .color(.black), style: StrokeStyle(lineWidth: stroke.width, lineCap: .round))
            }
        }
    }

    // MARK: - 游动的大鲸鱼

    /// 某个姿势下的整条鲸鱼，已经算成页面上的路径；水上、水下两层共用一份。
    struct Figure {
        /// 外形，按奇偶规则填色。
        fileprivate let path: Path

        /// 不带镂空的整个身子，用来垫肚皮的颜色。
        fileprivate let body: Path

        /// 一直都有的几道飞白，和各自的笔宽。
        fileprivate let dryLines: [(path: Path, width: CGFloat)]

        /// 凑近了才看得见的笔丝：两头细、中间粗。
        fileprivate let bristles: Path

        /// 离得多近：0 是卡片里的大小，1 是占满屏幕。
        fileprivate let closeness: CGFloat

        /// 外形占的范围。
        var bounds: CGRect { path.boundingRect }

        /// 是否离得够近，画得出细笔丝。
        var showsBristles: Bool { !bristles.isEmpty }
    }

    /// 算出某个姿势下的鲸鱼。姿势不摆尾、宽度和卡片里一样时，和 `draw(in:rect:…)` 画出来的完全一样。
    static func figure(_ pose: InkWhalePose) -> Figure {
        let scale = pose.width / designBounds.width
        let closeness = min(1, max(0, (pose.width - 126) / 132))
        let place = placement(of: pose, scale: scale)

        var path = Path()
        var body = Path()
        for (index, loop) in outline.enumerated() {
            let values = stride(from: 0, to: loop.count - 1, by: 2).flatMap { offset -> [CGFloat] in
                let point = place(CGPoint(x: loop[offset], y: loop[offset + 1]))
                return [point.x, point.y]
            }
            addLoop(values, to: &path)
            if index == 0 {
                addLoop(values, to: &body)
            }
        }
        let dryLines = dryStrokes.map { stroke in
            var line = Path()
            line.move(to: place(stroke.start))
            line.addCurve(to: place(stroke.end), control1: place(stroke.control1), control2: place(stroke.control2))
            return (path: line, width: stroke.width * scale)
        }
        var bristles = Path()
        if closeness > 0 {
            for stroke in closeStrokes {
                addBristle(stroke, width: stroke.width * scale * closeness, place: place, to: &bristles)
            }
        }
        return Figure(path: path, body: body, dryLines: dryLines, bristles: bristles, closeness: closeness)
    }

    /// 在画布上画一条算好的鲸鱼。
    ///
    /// - Parameters:
    ///   - figure: 算好的鲸鱼。
    ///   - context: 画布。
    ///   - color: 身子的颜色。
    ///   - belly: 肚皮的颜色。离得近时垫一层，后面的字不会从肚皮里透出来；缩回卡片大小时淡到没有。
    static func draw(_ figure: Figure, in context: GraphicsContext, color: Color, belly: Color) {
        if figure.closeness > 0 {
            context.fill(figure.body, with: .color(belly.opacity(figure.closeness)))
        }
        context.drawLayer { layer in
            layer.fill(figure.path, with: .color(color), style: FillStyle(eoFill: true))
            layer.blendMode = .destinationOut
            for line in figure.dryLines {
                layer.stroke(line.path, with: .color(.black), style: StrokeStyle(lineWidth: line.width, lineCap: .round))
            }
            layer.fill(figure.bristles, with: .color(.black))
        }
    }

    /// 画板上的一点，摆好姿势后落在页面的哪里。
    private static func placement(of pose: InkWhalePose, scale: CGFloat) -> (CGPoint) -> CGPoint {
        let turn = CGFloat(pose.degrees) * .pi / 180
        return { point in
            let bent = bend(point, flap: pose.flap)
            let x = (bent.x - designBounds.midX) * scale
            let y = (bent.y - designBounds.midY) * scale
            return CGPoint(
                x: pose.center.x + x * cos(turn) - y * sin(turn),
                y: pose.center.y + x * sin(turn) + y * cos(turn)
            )
        }
    }

    /// 摆尾：绕身子中间弯，越靠近尾巴弯得越多，头往反方向带一点。
    private static func bend(_ point: CGPoint, flap: Double) -> CGPoint {
        guard flap != 0 else { return point }
        let tail = smooth((point.x - 26) / 30)
        let head = smooth((20 - point.x) / 24) * 0.35
        let angle = CGFloat(flap) * (tail - head) * .pi / 180
        let pivot = CGPoint(x: 30, y: 20)
        let x = point.x - pivot.x
        let y = point.y - pivot.y
        return CGPoint(
            x: pivot.x + x * cos(angle) - y * sin(angle),
            y: pivot.y + x * sin(angle) + y * cos(angle)
        )
    }

    /// 0 到 1 之间平滑过渡，两头放慢。
    private static func smooth(_ value: CGFloat) -> CGFloat {
        let value = min(1, max(0, value))
        return value * value * (3 - 2 * value)
    }

    /// 加一道两头细、中间粗的笔丝。
    private static func addBristle(
        _ stroke: DryStroke, width: CGFloat, place: (CGPoint) -> CGPoint, to path: inout Path
    ) {
        let start = place(stroke.start)
        let control1 = place(stroke.control1)
        let control2 = place(stroke.control2)
        let end = place(stroke.end)
        let count = 14
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for index in 0 ... count {
            let u = CGFloat(index) / CGFloat(count)
            let v = 1 - u
            // 三次贝塞尔曲线上的点
            let a = v * v * v
            let b = 3 * v * v * u
            let c = 3 * v * u * u
            let d = u * u * u
            let x = a * start.x + b * control1.x + c * control2.x + d * end.x
            let y = a * start.y + b * control1.y + c * control2.y + d * end.y
            // 这一点往哪走，笔宽朝它的两侧量
            let e = 3 * v * v
            let f = 6 * v * u
            let g = 3 * u * u
            let dx = e * (control1.x - start.x) + f * (control2.x - control1.x) + g * (end.x - control2.x)
            let dy = e * (control1.y - start.y) + f * (control2.y - control1.y) + g * (end.y - control2.y)
            let length = max(0.001, hypot(dx, dy))
            let taper: CGFloat = 0.35 + 0.65 * sin(u * .pi)
            let half = width / 2 * taper
            left.append(CGPoint(x: x - dy / length * half, y: y + dx / length * half))
            right.append(CGPoint(x: x + dy / length * half, y: y - dx / length * half))
        }
        path.addLines(left + right.reversed())
        path.closeSubpath()
    }

    /// 把一圈点连成没有折角的闭合曲线：相邻两点的中点是端点，点本身是控制点。
    ///
    /// - Parameters:
    ///   - values: 依次是每个点的 x、y。
    ///   - path: 要加到哪条路径上。
    private static func addLoop(_ values: [CGFloat], to path: inout Path) {
        let points = stride(from: 0, to: values.count - 1, by: 2).map { CGPoint(x: values[$0], y: values[$0 + 1]) }
        guard let first = points.first, let last = points.last else { return }
        path.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for index in points.indices {
            let point = points[index]
            let next = points[(index + 1) % points.count]
            path.addQuadCurve(to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), control: point)
        }
        path.closeSubpath()
    }

    /// 背上和尾巴边的三道飞白。
    private static let dryStrokes = [
        DryStroke(
            start: CGPoint(x: 4.6, y: 12.6), control1: CGPoint(x: 8, y: 7.6),
            control2: CGPoint(x: 13, y: 5.2), end: CGPoint(x: 19.4, y: 4.9), width: 0.42
        ),
        DryStroke(
            start: CGPoint(x: 22.5, y: 5.3), control1: CGPoint(x: 27, y: 6),
            control2: CGPoint(x: 30.5, y: 8.6), end: CGPoint(x: 33.4, y: 11.4), width: 0.36
        ),
        DryStroke(
            start: CGPoint(x: 45, y: 19.5), control1: CGPoint(x: 44.4, y: 24),
            control2: CGPoint(x: 42.4, y: 28), end: CGPoint(x: 39.8, y: 31), width: 0.34
        ),
    ]

    /// 凑近了才看得见的笔丝：背上、脸颊、下巴和两片尾鳍。只有入场时的大鲸鱼画，变小时收细到没有。
    private static let closeStrokes = [
        DryStroke(
            start: CGPoint(x: 6.2, y: 13.2), control1: CGPoint(x: 9.6, y: 9.2),
            control2: CGPoint(x: 13.6, y: 7.2), end: CGPoint(x: 18.2, y: 6.7), width: 0.2
        ),
        DryStroke(
            start: CGPoint(x: 8.4, y: 12.9), control1: CGPoint(x: 11.4, y: 10.2),
            control2: CGPoint(x: 14.6, y: 9), end: CGPoint(x: 17.6, y: 8.7), width: 0.14
        ),
        DryStroke(
            start: CGPoint(x: 21.4, y: 7.4), control1: CGPoint(x: 25.6, y: 8.2),
            control2: CGPoint(x: 29, y: 10.4), end: CGPoint(x: 31.6, y: 13), width: 0.22
        ),
        DryStroke(
            start: CGPoint(x: 23, y: 9.6), control1: CGPoint(x: 26, y: 10.6),
            control2: CGPoint(x: 28.2, y: 12), end: CGPoint(x: 30, y: 13.8), width: 0.13
        ),
        DryStroke(
            start: CGPoint(x: 43.2, y: 20.4), control1: CGPoint(x: 42.6, y: 24),
            control2: CGPoint(x: 41, y: 27.2), end: CGPoint(x: 38.8, y: 29.8), width: 0.2
        ),
        DryStroke(
            start: CGPoint(x: 41.4, y: 21.6), control1: CGPoint(x: 40.8, y: 24.2),
            control2: CGPoint(x: 39.6, y: 26.6), end: CGPoint(x: 38, y: 28.6), width: 0.13
        ),
        DryStroke(
            start: CGPoint(x: 2.2, y: 19), control1: CGPoint(x: 2.4, y: 24.4),
            control2: CGPoint(x: 4.2, y: 28.8), end: CGPoint(x: 7.4, y: 32.6), width: 0.2
        ),
        DryStroke(
            start: CGPoint(x: 45.2, y: 11.6), control1: CGPoint(x: 48.6, y: 11),
            control2: CGPoint(x: 51.4, y: 9.6), end: CGPoint(x: 53.4, y: 7.2), width: 0.2
        ),
        DryStroke(
            start: CGPoint(x: 39.2, y: 3.6), control1: CGPoint(x: 39.4, y: 6.2),
            control2: CGPoint(x: 40.6, y: 8.6), end: CGPoint(x: 42.6, y: 10.4), width: 0.18
        ),
    ]

    /// 沿外形取的点，已经按笔势轻轻抖过；一圈一组，依次是身子、肚皮、眼睛和嘴边的缺口。
    /// 从样稿 `docs/prototypes/2026-12-23-deepseek-model.html` 导出，不要手改。
    private static let outline: [[CGFloat]] = [
        [
            55.71, 3.26, 54.33, 4, 53.27, 5.05, 51.94, 5.73, 50.45, 5.81, 49, 6.08, 47.66, 6.64, 46.35, 7.32, 45.78, 6.98, 45.15, 5.55,
            43.88, 4.67, 42.52, 4.05, 41.16, 3.36, 40.34, 2.08, 39.75, 0.71, 38.8, 0.19, 38.06, 1.46, 37.35, 2.84, 37.29, 4.37, 37.44, 5.87,
            37.94, 7.29, 38.28, 8.72, 38.96, 10.03, 39.8, 11.27, 40.93, 12.25, 41.94, 13.27, 41.54, 14.61, 41.1, 15.87, 39.71, 15.61, 38.34, 14.95,
            37.21, 13.93, 36.21, 12.81, 35.22, 11.68, 34.12, 10.67, 33.13, 9.54, 32.02, 8.53, 30.86, 7.57, 29.47, 6.95, 28.3, 5.94, 27.8, 4.45,
            28.6, 3.18, 29.65, 2.2, 29.48, 1.09, 27.97, 1.03, 26.46, 1.04, 25.03, 1.52, 23.64, 2.05, 22.27, 2.65, 20.77, 2.9, 19.32, 2.57,
            17.82, 2.4, 16.31, 2.52, 14.82, 2.66, 13.34, 2.78, 11.88, 3.12, 10.47, 3.58, 9.11, 4.17, 7.67, 4.64, 6.37, 5.41, 5.19, 6.36,
            4.36, 7.65, 3.43, 8.81, 2.65, 10.08, 1.8, 11.31, 1.32, 12.72, 0.71, 14.09, 0.29, 15.52, -0.16, 16.98, -0.08, 18.5, 0.09, 20,
            0.36, 21.47, 0.42, 22.96, 0.66, 24.43, 1.03, 25.88, 1.52, 27.29, 2.02, 28.71, 2.65, 30.08, 3.59, 31.27, 4.6, 32.38, 5.63, 33.45,
            6.48, 34.69, 7.52, 35.76, 8.62, 36.8, 9.9, 37.58, 11.08, 38.51, 12.44, 39.16, 13.81, 39.77, 15.3, 40.02, 16.69, 40.55, 18.12, 40.97,
            19.57, 41.45, 21.08, 41.44, 22.58, 41.43, 24.07, 41.26, 25.56, 41.17, 27.02, 40.8, 28.44, 40.36, 29.85, 39.93, 31.3, 39.53, 32.7, 38.94,
            33.89, 38, 34.99, 36.98, 36.41, 37.38, 37.86, 37.75, 39.35, 37.78, 40.83, 37.82, 42.3, 37.64, 43.86, 37.55, 44.75, 36.2, 43.76, 34.99,
            42.27, 34.67, 40.91, 34.04, 39.48, 33.53, 39.89, 32.38, 40.8, 31.19, 41.88, 30.15, 42.85, 29, 43.76, 27.79, 44.29, 26.37, 44.76, 24.94,
            45.29, 23.55, 45.89, 22.19, 46.39, 20.78, 46.69, 19.31, 47.04, 17.85, 47.29, 16.37, 47.31, 14.86, 48.14, 14.04, 49.55, 13.62, 50.89, 13.03,
            52.31, 12.52, 53.47, 11.56, 54.5, 10.45, 55.13, 9.07, 55.79, 7.72, 56.01, 6.23, 56.14, 4.74
        ],
        [
            27.12, 35.12, 26.03, 34.08, 24.75, 33.28, 23.56, 32.34, 22.3, 31.52, 21, 30.77, 19.56, 30.36, 18.47, 30.53, 18.42, 31.88, 18.87, 33.33,
            19.16, 34.53, 18.02, 35.26, 16.54, 35.24, 15.08, 34.87, 13.76, 34.17, 12.4, 33.48, 11.25, 32.5, 10.2, 31.41, 9.38, 30.13, 8.35, 29.05,
            7.44, 27.86, 6.49, 26.67, 5.93, 25.27, 5.24, 23.93, 4.77, 22.49, 4.28, 21.06, 4.23, 19.54, 4.06, 18.05, 3.92, 16.57, 4.07, 15.13,
            5.56, 14.73, 7.08, 14.66, 8.57, 14.9, 10.06, 15.14, 11.51, 15.55, 12.89, 16.15, 14.24, 16.78, 15.63, 17.33, 17.07, 17.85, 18.33, 18.69,
            19.48, 19.67, 20.49, 20.8, 21.62, 21.8, 22.55, 22.97, 23.5, 24.13, 24.28, 25.42, 25.35, 26.5, 26.27, 27.7, 27.19, 28.88, 27.82, 30.27,
            28.71, 31.49, 29.63, 32.69, 30.77, 33.68, 31.8, 34.79, 33.02, 35.68, 34.29, 36.52, 32.81, 36.91, 31.29, 36.74, 29.84, 36.31, 28.49, 35.7
        ],
        [
            29.44, 20.04, 29.59, 19.61, 29.96, 19.34, 30.41, 19.34, 30.78, 19.61, 30.9, 20.05, 30.76, 20.46, 30.4, 20.71, 29.96, 20.72, 29.6, 20.47
        ],
        [
            36.81, 23.94, 35.33, 24.19, 33.86, 23.92, 32.73, 22.94, 32.06, 21.6, 32.41, 20.14, 31.92, 18.66, 30.47, 18.07, 29.09, 17.76, 29.83, 16.44,
            31.37, 16.35, 32.75, 16.93, 33.89, 17.86, 34.96, 18.87, 35.73, 20.13, 36.51, 21.37, 37.14, 22.67
        ]
    ]
}

/// 小鲸鱼图标：放在模型名字前面，颜色跟着文字走。
struct InkWhaleIcon: View {
    /// 图标宽度。
    var width: CGFloat = 20

    var body: some View {
        Canvas { context, size in
            InkWhale.draw(
                in: context,
                rect: CGRect(origin: .zero, size: size),
                shading: .foreground,
                showsDryStrokes: false
            )
        }
        .frame(width: width, height: width * InkWhale.heightRatio)
        .accessibilityHidden(true)
    }
}

/// 等 DeepSeek 回复时的动画：小鲸鱼沿着一条墨线往前游，一沉一浮，沉下去的部分被墨线挡住。
///
/// 开了「减弱动态效果」时停在浮出水面的样子。
struct InkWhaleSwim: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 游完一程的时长。
    private static let period: TimeInterval = 2.6

    /// 样稿里的画布大小；墨线从 x = 2 画到 132。
    private static let canvas = CGSize(width: 134, height: 46)

    /// 鲸鱼画板的宽度。
    private static let whaleWidth: CGFloat = 44

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { timeline in
            // 停住时取浮到最高的那一刻
            let time = reduceMotion ? Self.period / 4 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, _ in
                Self.draw(in: context, time: time)
            }
        }
        .frame(width: Self.canvas.width, height: Self.canvas.height)
        .accessibilityHidden(true)
    }

    /// 画某一刻的墨线和鲸鱼。
    ///
    /// - Parameters:
    ///   - context: 画布。
    ///   - time: 时刻（秒）。
    private static func draw(in context: GraphicsContext, time: TimeInterval) {
        var line = Path()
        line.move(to: CGPoint(x: 2, y: waterY(at: 2, time: time)))
        for x in stride(from: CGFloat(6), through: 132, by: 4) {
            line.addLine(to: CGPoint(x: x, y: waterY(at: x, time: time)))
        }

        let progress = time.truncatingRemainder(dividingBy: period) / period
        // 一程浮起来两次；起点和终点都沉在水下，回到开头时看不出跳
        let phase = progress * 4 * .pi - .pi / 2
        let left = 12 + CGFloat(progress) * 78
        let height = whaleWidth * InkWhale.heightRatio
        let lift = CGFloat(sin(phase)) * 17
        let top = waterY(at: left + whaleWidth / 2, time: time) - 13 - lift

        var above = context
        var sky = line
        sky.addLine(to: CGPoint(x: 132, y: -20))
        sky.addLine(to: CGPoint(x: 2, y: -20))
        sky.closeSubpath()
        above.clip(to: sky)
        InkWhale.draw(
            in: above,
            rect: CGRect(x: left, y: top, width: whaleWidth, height: height),
            shading: .foreground,
            angle: .degrees(-cos(phase) * 13),
            showsDryStrokes: false
        )
        context.stroke(line, with: .foreground, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
    }

    /// 墨线在某个位置的高度，轻轻起伏着往前走。
    ///
    /// - Parameters:
    ///   - x: 横坐标。
    ///   - time: 时刻（秒）。
    private static func waterY(at x: CGFloat, time: TimeInterval) -> CGFloat {
        // 先取余再算：开机以来的秒数太大，直接乘进去会丢精度
        let time = time.truncatingRemainder(dividingBy: 20 * .pi)
        let slow = sin(Double(x) * 0.07 - time * 2.6) * 2.1
        let quick = sin(Double(x) * 0.16 - time * 3.4) * 0.8
        return 36 + CGFloat(slow + quick)
    }
}

#Preview("小鲸鱼") {
    VStack(spacing: 32) {
        InkWhaleIcon(width: 120)
        InkWhaleIcon()
        InkWhaleSwim()
    }
    .padding()
}
