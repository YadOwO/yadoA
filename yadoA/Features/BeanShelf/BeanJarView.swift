import CoreGraphics
import Foundation
import SwiftUI

/// 摆一罐豆子要的数据。
nonisolated struct BeanJarPileRequest: Equatable, Sendable {
    /// 全部豆子。
    let beans: [BillShareBean]

    /// 金额最大的一颗。
    let largestID: UUID?

    /// 摆法的种子，同一个月固定。
    let seed: UInt64

    /// 小图标用的示意豆子，不对应真实流水。
    ///
    /// - Parameters:
    ///   - count: 几颗。
    ///   - seed: 摆法的种子，每只图标不同；避开真实月份的 `YYYYMM`。
    static func sample(count: Int, seed: UInt64) -> BeanJarPileRequest {
        var random = BillJarRandom(seed: seed)
        let beans = (0..<count).map { index in
            BillShareBean(
                id: UUID(uuid: (UInt8(seed & 0xFF), UInt8(index & 0xFF), 7, 11, 13, 17, 19, 23, 0, 0, 0, 0, 0, 0, 0, 0)),
                amount: Double(10 + random.unit() * 90)
            )
        }
        return BeanJarPileRequest(beans: beans, largestID: nil, seed: seed)
    }
}

/// 在后台摆豆子、画豆子。一次只做一罐：滚动很快时排队等着的罐子已经滚走，轮到时直接跳过。
private actor BeanJarWorker {
    /// 摆好一罐；等待期间已经不需要了时为 `nil`。
    ///
    /// - Parameter request: 要摆的豆子。
    func pack(_ request: BeanJarPileRequest) -> [BillJarLayout.Bean]? {
        guard !Task.isCancelled else { return nil }
        return BillJarLayout.pack(request.beans, largestID: request.largestID, seed: request.seed)
    }

    /// 画好一堆；等待期间已经不需要了时为 `nil`。
    ///
    /// - Parameters:
    ///   - beans: 摆好的豆子。
    ///   - request: 要哪张图。
    func paint(_ beans: [BillJarLayout.Bean], for request: BeanPilePictureRequest) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return BeanPilePainter.paint(beans, skipsLargest: request.skipsLargest, pixelWidth: request.pixelWidth)
    }
}

/// 摆好的豆子和画好的图，按罐子记着：豆架滚回来、点开一罐、再点分享都不用重来。只在内存里，账变了就重摆重画。
final class BeanJarPileCache {
    /// App 里共用的一份。
    static let shared = BeanJarPileCache()

    /// 画好的图最多占多少内存，大约够五年的罐子；超过时系统先清掉旧的，要看时再画。
    private static let pictureMemoryLimit = 32 * 1024 * 1024

    /// 摆好的一罐。
    private struct Pile {
        let request: BeanJarPileRequest
        let beans: [BillJarLayout.Bean]
    }

    /// 画好的一张图。
    private final class Picture {
        let request: BeanPilePictureRequest
        let image: CGImage

        init(request: BeanPilePictureRequest, image: CGImage) {
            self.request = request
            self.image = image
        }
    }

    /// 种子对应的最近一次摆法。
    private var piles: [UInt64: Pile] = [:]

    /// 画好的图；内存紧张时系统会清掉。
    private let pictures: NSCache<NSString, Picture> = {
        let cache = NSCache<NSString, Picture>()
        cache.totalCostLimit = BeanJarPileCache.pictureMemoryLimit
        return cache
    }()

    /// 三个后台工人，架上一层的三罐各归一个，同时最多占三个核。
    private let workers = [BeanJarWorker(), BeanJarWorker(), BeanJarWorker()]

    /// 已经摆好时直接给；没摆过或账变了时为 `nil`。
    ///
    /// - Parameter request: 要摆的豆子。
    func cached(_ request: BeanJarPileRequest) -> [BillJarLayout.Bean]? {
        guard let pile = piles[request.seed], pile.request == request else { return nil }
        return pile.beans
    }

    /// 取摆好的豆子，没有时在后台摆。
    ///
    /// - Parameter request: 要摆的豆子。
    /// - Returns: 摆好的豆子；所在任务被取消、还没轮到摆时为空。
    func beans(for request: BeanJarPileRequest) async -> [BillJarLayout.Bean] {
        if let cached = cached(request) { return cached }
        guard let beans = await worker(for: request).pack(request) else { return [] }
        piles[request.seed] = Pile(request: request, beans: beans)
        return beans
    }

    /// 已经画好时直接给；没画过、账变了或被系统清掉时为 `nil`。
    ///
    /// - Parameter request: 要哪张图。
    func cachedPicture(_ request: BeanPilePictureRequest) -> CGImage? {
        guard let picture = pictures.object(forKey: key(for: request)), picture.request == request else { return nil }
        return picture.image
    }

    /// 取画好的一堆豆子，没有时在后台摆好、画好。
    ///
    /// - Parameter request: 要哪张图。
    /// - Returns: 画好的图；一颗豆都没有，或所在任务被取消时为 `nil`。
    func picture(for request: BeanPilePictureRequest) async -> CGImage? {
        if let cached = cachedPicture(request) { return cached }
        guard request.pixelWidth > 0, !request.pile.beans.isEmpty else { return nil }
        let beans = await beans(for: request.pile)
        guard !beans.isEmpty, let image = await worker(for: request.pile).paint(beans, for: request) else { return nil }
        pictures.setObject(
            Picture(request: request, image: image),
            forKey: key(for: request),
            cost: image.bytesPerRow * image.height
        )
        return image
    }

    /// 趁空闲把还没看到的罐子也先摆好，往下滚时不用等。
    ///
    /// - Parameter requests: 要摆的豆子，先看到的在前。
    func prepare(_ requests: [BeanJarPileRequest]) async {
        for request in requests {
            guard !Task.isCancelled else { return }
            _ = await beans(for: request)
        }
    }

    /// 这一罐归哪个工人。
    private func worker(for request: BeanJarPileRequest) -> BeanJarWorker {
        workers[Int(request.seed % UInt64(workers.count))]
    }

    /// 图的键：哪一罐、多大、画不画最大的一颗。
    private func key(for request: BeanPilePictureRequest) -> NSString {
        "\(request.pile.seed)-\(request.pixelWidth)-\(request.skipsLargest)" as NSString
    }
}

/// 摆好豆子再画里面的内容；还没摆好时先给空的一堆。
struct BeanJarPileReader<Content: View>: View {
    /// 要摆的豆子。
    let request: BeanJarPileRequest

    /// 用摆好的豆子画内容。
    @ViewBuilder let content: ([BillJarLayout.Bean]) -> Content

    /// 这个视图等到的摆法。
    @State private var beans: [BillJarLayout.Bean] = []

    var body: some View {
        content(BeanJarPileCache.shared.cached(request) ?? beans)
            .task(id: request) {
                beans = await BeanJarPileCache.shared.beans(for: request)
            }
    }
}

/// 一只罐子，按给的宽度或高度等比缩放。豆架上和小图标里用；点开后的大罐子见 `BeanJarScene`。
struct BeanJarView: View {
    /// 罐子坐标里要露出的范围。
    enum Viewport {
        /// 豆架上的一格：左右留白，上面留出悬着的盖子，底边正好是罐底。
        case shelf
        /// 小图标：贴着盖好的罐子裁。
        case icon

        /// 罐子坐标里的矩形。
        var rect: CGRect {
            switch self {
            case .shelf: CGRect(x: 40, y: 62, width: 280, height: 345)
            case .icon: CGRect(x: 76, y: 114, width: 208, height: 293)
            }
        }

        /// 宽高比。
        var aspectRatio: CGFloat { rect.width / rect.height }

        /// 线条加粗几倍，罐子越小越粗。
        var thickness: CGFloat {
            switch self {
            case .shelf: 1.55
            case .icon: 3.2
            }
        }
    }

    /// 里面的豆子。
    let pile: BeanJarPileRequest

    /// 盖子的样子。
    let closure: BeanJarClosure

    /// 特别版封条上的字。
    var seal: BeanJarSeal?

    /// 露出的范围。
    let viewport: Viewport

    var body: some View {
        ZStack {
            BeanPileLayer(pile: pile, viewport: viewport.rect, fadesIn: viewport == .shelf)
                .foregroundStyle(BeanJarPalette.app.ink)
            Canvas { context, size in
                let rect = viewport.rect
                let scale = size.width / rect.width
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -rect.minX, y: -rect.minY)
                BeanJarPainter(thickness: viewport.thickness, seal: seal).drawJar(in: context, closure: closure)
            }
        }
        .aspectRatio(viewport.aspectRatio, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// 入口旁边的小罐子图标，里面是示意的豆子。
struct BeanJarIcon: View {
    /// 图标的高度。
    let height: CGFloat

    /// 第几只，决定里面有多少豆子、怎么摆。
    var index = 0

    /// 每只图标里的豆子数。
    private static let counts = [34, 26, 34]

    var body: some View {
        BeanJarView(
            pile: .sample(count: Self.counts[index % Self.counts.count], seed: UInt64(41 + index)),
            closure: .closed,
            viewport: .icon
        )
        .frame(width: height * BeanJarView.Viewport.icon.aspectRatio, height: height)
    }
}
