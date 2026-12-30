import Foundation

/// 趋势图的纵向比例：最高的一天画到顶，不留空着的上半截。
///
/// 有一两天特别大（房租、工资）时，照实画会把其他日子全压在底线上。这时那一两天只画到顶、线上断开一小截，
/// 旁边写真实金额，其余日子按自己的高低来画。没有特别大的日子时照实画，只在最高那天旁边写金额。
struct ChartTrendScale: Equatable {
    /// 比后面那天大多少倍算「特别大」。
    private static let cutRatio = 2.5

    /// 最多断开几天；再多就不是个别日子了，照实画。
    private static let maxCutCount = 2

    /// 断开以后至少还要剩几天有金额，不然其余部分没什么可看的。
    private static let minRemainingCount = 3

    /// 断开时，顶比剩下的最高一天再高多少倍，给断口留出位置。
    private static let cutHeadroom = 1.3

    /// 画到顶的金额；断开的日子也画在这个高度。
    let top: Double

    /// 最低的金额，一般是 0。
    let bottom: Double

    /// 断开画的时间桶，金额从大到小。
    let cutBuckets: [Int]

    /// 旁边写金额的时间桶，金额从大到小：断开的每一天，没有断开时是最高那天。
    let labeledBuckets: [Int]

    /// 按一个周期里的点算出比例。
    ///
    /// - Parameter points: 周期内的全部点。
    init(points: [ChartPointPresentation]) {
        let ranked = Self.ranked(points)
        let cutCount = Self.cutCount(in: ranked)

        if cutCount > 0 {
            top = ranked[cutCount].amount * Self.cutHeadroom
        } else {
            top = ranked.first?.amount ?? 1
        }
        let lowest = points.map { $0.amount.doubleValue }.min() ?? 0
        bottom = min(0, lowest)
        cutBuckets = ranked.prefix(cutCount).map { $0.bucket }
        labeledBuckets = ranked.prefix(max(cutCount, 1)).map { $0.bucket }
    }

    /// 排好序的一天（年视图为一个月）。
    private struct RankedBucket {
        /// 时间桶标识。
        let bucket: Int

        /// 金额。
        let amount: Double
    }

    /// 有金额的点按金额从大到小排，一样大时早的在前。
    private static func ranked(_ points: [ChartPointPresentation]) -> [RankedBucket] {
        var buckets: [RankedBucket] = []
        for point in points {
            let amount = point.amount.doubleValue
            guard amount > 0 else { continue }
            buckets.append(RankedBucket(bucket: point.bucketValue, amount: amount))
        }
        buckets.sort { lhs, rhs in
            if lhs.amount == rhs.amount { return lhs.bucket < rhs.bucket }
            return lhs.amount > rhs.amount
        }
        return buckets
    }

    /// 最大的几天要断开画；不用断开时为 0。
    private static func cutCount(in ranked: [RankedBucket]) -> Int {
        var result = 0
        for count in 1...maxCutCount {
            guard ranked.count >= count + minRemainingCount else { break }
            let threshold = ranked[count].amount * cutRatio
            if ranked[count - 1].amount >= threshold { result = count }
        }
        return result
    }

    /// 一个点画在多高；断开的日子停在顶上。
    ///
    /// - Parameter point: 图表上的点。
    func plottedAmount(of point: ChartPointPresentation) -> Double {
        min(point.amount.doubleValue, top)
    }

    /// 纵轴范围，顶上多留一截写金额。
    ///
    /// - Parameter headroom: 多留的高度占从最低到顶这一段的比例。
    func domain(headroom: Double) -> ClosedRange<Double> {
        bottom...(top + (top - bottom) * headroom)
    }
}
