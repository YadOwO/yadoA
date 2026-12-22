import CoreGraphics
import Foundation
import SwiftUI

/// 分享图罐子里的一颗豆：一笔支出一颗，收入不算。
nonisolated struct BillShareBean: Identifiable, Equatable, Sendable {
    /// 对应流水的 UUID。
    let id: UUID

    /// 正数金额，只用来决定豆子大小。
    let amount: Double
}

/// 罐子里豆子的摆法：让豆子一颗颗落下、互相挤开，落稳后的位置就是画面。
///
/// 坐标是罐子自己的画布（和 `BillJarDrawing` 的罐身同一套）。相同的账总是得到相同的摆法，
/// 打开几次、预览和导出都一样。豆子多时要算几百毫秒，放到后台算。
nonisolated enum BillJarLayout {
    /// 摆好的一颗豆。
    nonisolated struct Bean: Identifiable, Equatable, Sendable {
        /// 对应流水的 UUID。
        let id: UUID
        /// 豆子中心。
        var center: CGPoint
        /// 豆子大小（外接圆半径）。
        let radius: CGFloat
        /// 转了多少度。
        let degrees: Double
        /// 是否是金额最大的一颗；它最后落下，停在豆堆最上面。
        let isLargest: Bool
    }

    /// 罐子内壁左侧。
    private static let left: CGFloat = 82
    /// 罐子内壁右侧。
    private static let right: CGFloat = 278
    /// 罐底。
    private static let bottom: CGFloat = 402
    /// 罐肩，豆子最多堆到这附近。
    private static let shoulder: CGFloat = 168
    /// 罐底圆角。
    private static let corner: CGFloat = 26

    /// 摆好一罐豆。
    ///
    /// 豆子面积按金额开方，最小的也有最大的四成多，免得一笔房租把别的豆压得看不见；
    /// 笔数越多罐子越满，到一百笔左右满八成，再多就整体缩小。
    ///
    /// - Parameters:
    ///   - beans: 这个月的全部支出。
    ///   - largestID: 金额最大的那一笔；不在 `beans` 里时按金额挑。
    ///   - seed: 笔迹种子，同一个月固定。
    /// - Returns: 每颗豆的位置，最大的一颗排在最后。
    static func pack(_ beans: [BillShareBean], largestID: UUID?, seed: UInt64) -> [Bean] {
        guard let largest = beans.first(where: { $0.id == largestID }) ?? beans.max(by: { $0.amount < $1.amount })
        else { return [] }
        var random = BillJarRandom(seed: seed)
        var ordered = beans.filter { $0.id != largest.id }
        ordered.shuffle(using: &random)
        ordered.append(largest)

        let count = ordered.count
        let top = max(largest.amount, 0.01)
        let sizes: [CGFloat] = ordered.map { bean in
            let share = min(max(bean.amount / top, 0), 1)
            return CGFloat(0.42 + 0.58 * share.squareRoot())
        }
        let area = sizes.reduce(CGFloat.zero) { $0 + CGFloat.pi * $1 * $1 }
        let fill = min(0.8, 0.2 + CGFloat(count) / 88 * 0.52)
        let room = (right - left) * (bottom - shoulder) * fill * 0.8
        let unit = min(25, (room / area).squareRoot())
        let radii = sizes.map { max($0 * unit, 1.5) }

        // 起始位置：从罐底往上错开排成一列，后面的在更高处；最大的一颗最高，最后落下
        let lift = min(4.5, 400 / CGFloat(count))
        var centers: [CGPoint] = (0..<count).map { index in
            CGPoint(
                x: left + 30 + random.unit() * (right - left - 60),
                y: bottom - 10 - CGFloat(index) * lift - random.unit() * 20
            )
        }
        var degrees: [Double] = (0..<count).map { _ in Double(random.unit()) * 360 }
        centers[count - 1].x = 226
        centers[count - 1].y -= 50
        degrees[count - 1] = -16

        settle(&centers, radii: radii)

        return (0..<count).map { index in
            Bean(
                id: ordered[index].id,
                center: centers[index],
                radius: radii[index],
                degrees: degrees[index],
                isLargest: index == count - 1
            )
        }
    }

    /// 一步步往下落，重叠的互相推开，碰到罐壁停住。
    ///
    /// - Parameters:
    ///   - centers: 豆子中心，就地改成落稳后的位置。
    ///   - radii: 每颗豆的半径，和 `centers` 一一对应。
    private static func settle(_ centers: inout [CGPoint], radii: [CGFloat]) {
        var order = Array(0..<centers.count)
        // 几百颗豆要算上百万次，直接读写缓冲区，省掉每次取数组元素的检查
        centers.withUnsafeMutableBufferPointer { centers in
            radii.withUnsafeBufferPointer { radii in
                order.withUnsafeMutableBufferPointer { order in
                    settle(centers, radii: radii, order: order)
                }
            }
        }
    }

    /// `settle(_:radii:)` 的计算部分。
    ///
    /// - Parameters:
    ///   - centers: 豆子中心，就地修改。
    ///   - radii: 每颗豆的半径。
    ///   - order: 从高到低的次序，计算时反复更新。
    private static func settle(
        _ centers: UnsafeMutableBufferPointer<CGPoint>,
        radii: UnsafeBufferPointer<CGFloat>,
        order: UnsafeMutableBufferPointer<Int>
    ) {
        let count = centers.count
        let widest = radii.max() ?? 0
        for step in 0..<800 {
            let fall: CGFloat = step < 680 ? 0.9 : 0.25
            for index in 0..<count { centers[index].y += fall }
            for _ in 0..<3 {
                sortByHeight(order, centers: centers)
                for position in 0..<count {
                    let first = order[position]
                    // 按高低排好，只和下面碰得到的邻居比，几百颗也不慢
                    let farthest = radii[first] + widest
                    var next = position + 1
                    while next < count {
                        let second = order[next]
                        next += 1
                        let dy = centers[second].y - centers[first].y
                        if dy > farthest { break }
                        let dx = centers[second].x - centers[first].x
                        let reach = (radii[first] + radii[second]) * 0.985
                        let squared = dx * dx + dy * dy
                        guard squared < reach * reach, squared > 0 else { continue }
                        let distance = squared.squareRoot()
                        let push = (reach - distance) / 2 / distance
                        centers[first].x -= dx * push
                        centers[first].y -= dy * push
                        centers[second].x += dx * push
                        centers[second].y += dy * push
                    }
                }
                for index in 0..<count {
                    centers[index] = insideJar(centers[index], radius: radii[index])
                }
            }
        }
    }

    /// 插入排序：每一步之间顺序几乎不变，比重新排快得多。
    private static func sortByHeight(
        _ order: UnsafeMutableBufferPointer<Int>,
        centers: UnsafeMutableBufferPointer<CGPoint>
    ) {
        guard order.count > 1 else { return }
        for position in 1..<order.count {
            let moving = order[position]
            let height = centers[moving].y
            var slot = position
            while slot > 0, centers[order[slot - 1]].y > height {
                order[slot] = order[slot - 1]
                slot -= 1
            }
            order[slot] = moving
        }
    }

    /// 把一颗豆推回罐壁以内，两个底角按圆角算。
    private static func insideJar(_ center: CGPoint, radius: CGFloat) -> CGPoint {
        let inset = radius + 3.5
        var point = CGPoint(
            x: max(left + inset, min(right - inset, center.x)),
            y: min(bottom - inset, center.y)
        )
        let cornerY = bottom - corner
        guard point.y > cornerY else { return point }
        for cornerX in [left + corner, right - corner] {
            let isLeft = cornerX < (left + right) / 2
            guard isLeft ? point.x < cornerX : point.x > cornerX else { continue }
            let dx = point.x - cornerX
            let dy = point.y - cornerY
            let distance = (dx * dx + dy * dy).squareRoot()
            let limit = max(0, corner - inset)
            if distance > limit, distance > 0 {
                point = CGPoint(x: cornerX + dx / distance * limit, y: cornerY + dy / distance * limit)
            }
        }
        return point
    }
}

/// 罐子画面用的确定性随机数（SplitMix64），相同种子得到相同结果；后台线程也能用。
nonisolated struct BillJarRandom: RandomNumberGenerator {
    /// 当前状态。
    private var state: UInt64

    /// - Parameter seed: 决定摆法和笔迹的种子。
    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    /// 0 到 1 之间的一个数。
    mutating func unit() -> CGFloat {
        CGFloat(next() >> 11) / CGFloat(UInt64(1) << 53)
    }

    /// 正负 `amount` 以内的一点抖动。
    mutating func jitter(_ amount: CGFloat) -> CGFloat {
        (unit() * 2 - 1) * amount
    }
}

/// 罐子、豆子和引线的手绘线条，坐标都在罐子自己的画布里。
nonisolated enum BillJarDrawing {
    /// 经过每个点的平滑曲线（Catmull-Rom）。
    static func curve(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for index in 0..<(points.count - 1) {
            let previous = index > 0 ? points[index - 1] : points[index]
            let start = points[index]
            let end = points[index + 1]
            let following = index + 2 < points.count ? points[index + 2] : end
            path.addCurve(
                to: end,
                control1: CGPoint(x: start.x + (end.x - previous.x) / 6, y: start.y + (end.y - previous.y) / 6),
                control2: CGPoint(x: end.x - (following.x - start.x) / 6, y: end.y - (following.y - start.y) / 6)
            )
        }
        return path
    }

    /// 罐身，从罐口左侧绕过罐底到罐口右侧，不封口。
    static let body: Path = sketch([
        (104, 150), (97, 160), (84, 174), (81, 200), (82, 260), (81, 330), (82, 376), (88, 396), (108, 405),
        (180, 406), (252, 405), (272, 396), (278, 376), (279, 330), (278, 260), (279, 200), (276, 174),
        (263, 160), (256, 150)
    ], jitter: 0.7, seed: 101)

    /// 罐口的一圈。
    static let neck: Path = sketch([(99, 149), (140, 151), (220, 150), (261, 149)], jitter: 0, seed: 0)

    /// 罐身左侧的一道反光。
    static let shine: Path = sketch([(92, 196), (91, 230), (92, 262)], jitter: 0, seed: 0)

    /// 盖子，封口。
    static let lid: Path = {
        var path = sketch([
            (100, 147), (96, 143), (95.5, 134), (97, 126), (102, 122.6), (140, 121.6), (180, 121.4), (220, 121.8),
            (258, 122.6), (263, 126), (264.5, 134), (264, 143), (260, 147), (220, 147.8), (180, 147.4), (140, 147.8),
            (100, 147)
        ], jitter: 0, seed: 0)
        path.closeSubpath()
        return path
    }()

    /// 盖子上的一排竖纹。
    static let ridges: Path = {
        var random = BillJarRandom(seed: 57)
        var path = Path()
        for index in 0..<13 {
            let x = 108 + CGFloat(index) * 12
            path.move(to: CGPoint(x: x + random.jitter(0.5), y: 129 + random.jitter(0.8)))
            path.addLine(to: CGPoint(x: x + random.jitter(0.5), y: 141 + random.jitter(0.8)))
        }
        return path
    }()

    /// 豆子画得比摆放时略小一点，挨着的两颗之间留一条缝。
    static let beanScale: CGFloat = 0.97

    /// 豆子反光的浓淡。
    static let beanShineOpacity: CGFloat = 0.75

    /// 豆子反光的线宽。
    ///
    /// - Parameter radius: 画出来的豆子大小。
    static func beanShineWidth(radius: CGFloat) -> CGFloat {
        max(0.6, radius * 0.1)
    }

    /// 一颗豆的轮廓，中心在原点。
    ///
    /// - Parameters:
    ///   - radius: 豆子大小。
    ///   - seed: 笔迹种子，每颗豆略有不同。
    static func bean(radius r: CGFloat, seed: UInt64) -> Path {
        var random = BillJarRandom(seed: seed)
        /// 豆子坐标系里的一个点，纵向带一点抖动。
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: x * r, y: y * r + random.jitter(r * 0.05))
        }
        let start = CGPoint(x: -1.12 * r, y: 0.05 * r)
        var path = Path()
        path.move(to: start)
        path.addCurve(to: CGPoint(x: 0.1 * r, y: -0.84 * r), control1: point(-1.15, -0.75), control2: point(-0.45, -0.92))
        path.addCurve(to: CGPoint(x: 1.06 * r, y: 0.34 * r), control1: point(0.85, -0.76), control2: point(1.22, -0.2))
        path.addCurve(to: CGPoint(x: 0.08 * r, y: 0.6 * r), control1: point(0.92, 0.85), control2: point(0.46, 0.7))
        path.addCurve(to: start, control1: point(-0.36, 0.52), control2: point(-1.02, 0.94))
        path.closeSubpath()
        return path
    }

    /// 豆子上的一道反光，中心在原点。
    static func beanShine(radius r: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: -0.72 * r, y: -0.28 * r))
        path.addQuadCurve(
            to: CGPoint(x: -0.08 * r, y: -0.6 * r),
            control: CGPoint(x: -0.5 * r, y: -0.6 * r)
        )
        return path
    }

    /// 把一串坐标连成略有抖动的曲线。
    private static func sketch(_ points: [(CGFloat, CGFloat)], jitter: CGFloat, seed: UInt64) -> Path {
        var random = BillJarRandom(seed: seed)
        var sketched: [CGPoint] = []
        for (x, y) in points {
            sketched.append(CGPoint(x: x + random.jitter(jitter), y: y + random.jitter(jitter)))
        }
        return curve(sketched)
    }
}
