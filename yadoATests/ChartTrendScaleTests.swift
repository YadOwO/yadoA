import Foundation
import Testing
@testable import yadoA

@Suite("趋势图的纵向比例")
@MainActor
struct ChartTrendScaleTests {
    @Test("没有特别大的日子：照实画，最高那天画到顶并写金额")
    func keepsProportionWithoutOutlier() {
        let points = makePoints([38, 62, 0, 680, 430, 355])
        let scale = ChartTrendScale(points: points)

        #expect(scale.cutBuckets.isEmpty)
        #expect(scale.labeledBuckets == [4])
        #expect(scale.top == 680)
        #expect(points.map { scale.plottedAmount(of: $0) } == [38, 62, 0, 680, 430, 355])
    }

    @Test("有一笔房租：只断开那一天，其余按自己的高低画")
    func cutsSingleOutlier() {
        let points = makePoints([3200, 62, 0, 680, 430, 355])
        let scale = ChartTrendScale(points: points)

        #expect(scale.cutBuckets == [1])
        #expect(scale.labeledBuckets == [1])
        #expect(scale.plottedAmount(of: points[0]) == scale.top)
        #expect(scale.top > 680 && scale.top < 3200)
        #expect(scale.plottedAmount(of: points[3]) == 680)
    }

    @Test("两天都特别大：两天都断开，大的排前面")
    func cutsTwoOutliers() {
        let scale = ChartTrendScale(points: makePoints([3000, 60, 3200, 200, 180, 90]))

        #expect(scale.cutBuckets == [3, 1])
        #expect(scale.labeledBuckets == [3, 1])
        #expect(scale.top > 200 && scale.top < 3000)
    }

    @Test("三天以上都很大，或剩下的日子太少：照实画", arguments: [
        [3000, 3100, 3200, 100, 90, 80],
        [3200, 60, 50, 0, 0, 0]
    ])
    func keepsProportionWhenCutMeansLittle(amounts: [Int]) {
        let scale = ChartTrendScale(points: makePoints(amounts))

        #expect(scale.cutBuckets.isEmpty)
        #expect(scale.top == 3200)
    }

    @Test("全是零也有能画的纵轴范围，顶上按比例留出写金额的地方")
    func providesValidDomain() {
        let empty = ChartTrendScale(points: makePoints([0, 0, 0]))
        #expect(empty.labeledBuckets.isEmpty)
        #expect(empty.domain(headroom: 0.2).upperBound > empty.domain(headroom: 0.2).lowerBound)

        let scale = ChartTrendScale(points: makePoints([10, 20, 100]))
        #expect(scale.domain(headroom: 0.25) == 0...125)
    }

    /// 按顺序生成一组点，时间桶从 1 开始编号。
    private func makePoints(_ amounts: [Int]) -> [ChartPointPresentation] {
        amounts.enumerated().map { index, amount in
            ChartPointPresentation(
                bucketValue: index + 1,
                formattedLabel: "\(index + 1)",
                formattedDetailLabel: "\(index + 1)",
                amount: Decimal(amount),
                formattedAmount: "\(amount)",
                transactionCount: amount == 0 ? 0 : 1
            )
        }
    }
}
