import SwiftUI

/// 摆一罐豆子要的数据。
struct BeanJarPileRequest: Equatable {
    /// 全部豆子。
    let beans: [BillShareBean]

    /// 最大的一颗；都一样大（例如这个月没有收入）时为 `nil`。
    let largestID: Int?

    /// 摆法的种子，同一个月固定。
    let seed: UInt64

    /// 小图标用的示意豆子，不对应真实的日子。
    ///
    /// - Parameters:
    ///   - count: 几颗。
    ///   - seed: 摆法的种子，每只图标不同；避开真实月份的 `YYYYMM`。
    static func sample(count: Int, seed: UInt64) -> BeanJarPileRequest {
        var random = BillJarRandom(seed: seed)
        let beans = (0..<count).map { index in
            BillShareBean(id: Int(seed) * 100 + index, amount: Double(10 + random.unit() * 90))
        }
        return BeanJarPileRequest(beans: beans, largestID: nil, seed: seed)
    }
}

/// 摆好的豆子，按罐子记着：豆架滚回来、点开一罐、再点分享都不用重摆。只在内存里，账变了就重摆。
final class BeanJarPileCache {
    /// App 里共用的一份。
    static let shared = BeanJarPileCache()

    /// 摆好的一罐。
    private struct Pile {
        let request: BeanJarPileRequest
        let beans: [BillJarLayout.Bean]
    }

    /// 种子对应的最近一次摆法。
    private var piles: [UInt64: Pile] = [:]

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
    func beans(for request: BeanJarPileRequest) async -> [BillJarLayout.Bean] {
        if let cached = cached(request) { return cached }
        let source = request.beans
        let largestID = request.largestID
        let seed = request.seed
        let beans = await Task.detached(priority: .userInitiated) {
            BillJarLayout.pack(source, largestID: largestID, seed: seed)
        }.value
        piles[seed] = Pile(request: request, beans: beans)
        return beans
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
        /// 豆架上的一格：左右只留一条缝，底边正好是罐底。
        case shelf
        /// 豆架上有罐子开着盖的那一层：上面多留一些，放悬着的盖子。
        case openShelf
        /// 小图标：贴着盖好的罐子裁。
        case icon
        /// 开着盖的小图标：上面多留一些，放悬着的盖子。
        case openIcon

        /// 罐子坐标里的矩形。
        var rect: CGRect {
            switch self {
            case .shelf: CGRect(x: 62, y: 96, width: 236, height: 311)
            case .openShelf: CGRect(x: 62, y: 66, width: 236, height: 341)
            case .icon: CGRect(x: 76, y: 114, width: 208, height: 293)
            case .openIcon: CGRect(x: 76, y: 60, width: 208, height: 347)
            }
        }

        /// 宽高比。
        var aspectRatio: CGFloat { rect.width / rect.height }

        /// 线条加粗几倍，罐子越小越粗。
        var thickness: CGFloat {
            switch self {
            case .shelf, .openShelf: 1.3
            case .icon, .openIcon: 3.2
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

    /// 结余为负的豆子用什么颜色。
    @AppStorage(AmountColorConvention.storageKey) private var convention: AmountColorConvention = .regionDefault()

    var body: some View {
        BeanJarPileReader(request: pile) { beans in
            Canvas { context, size in
                let rect = viewport.rect
                let scale = size.width / rect.width
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -rect.minX, y: -rect.minY)
                let painter = BeanJarPainter(palette: .app(convention), thickness: viewport.thickness, seal: seal)
                painter.draw(in: context, beans: beans, marksLargest: false, closure: closure)
            }
        }
        .aspectRatio(viewport.aspectRatio, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// 入口旁边的小罐子图标：给了豆架上的一罐就画那一罐，没给时是示意的豆子。
struct BeanJarIcon: View {
    @Environment(\.locale) private var locale

    /// 罐子盖好时的高度；开着盖的会更高一些，罐身还是一样大。
    let height: CGFloat

    /// 里面的豆子。
    private let pile: BeanJarPileRequest

    /// 盖子的样子。
    private let closure: BeanJarClosure

    /// 示意的罐子，不对应真实的月份。
    ///
    /// - Parameter height: 罐子的高度。
    init(height: CGFloat) {
        self.height = height
        pile = .sample(count: 22, seed: 41)
        closure = .closed
    }

    /// 豆架上的一罐，盖子和特别版的封条都和架上一样。
    ///
    /// - Parameters:
    ///   - height: 罐子盖好时的高度。
    ///   - jar: 哪一罐。
    ///   - measure: 豆子的大小看什么。
    init(height: CGFloat, jar: BeanShelfJar, measure: BeanMeasure) {
        self.height = height
        pile = jar.pile(by: measure)
        closure = jar.closure
    }

    var body: some View {
        let scale = height / BeanJarView.Viewport.icon.rect.height
        BeanJarView(pile: pile, closure: closure, seal: seal, viewport: viewport)
            .frame(width: viewport.rect.width * scale, height: viewport.rect.height * scale)
    }

    /// 特别版封条上的字；普通罐子为 `nil`。
    private var seal: BeanJarSeal? {
        closure == .sealed ? BeanJarSeal(locale: locale) : nil
    }

    /// 开着盖的要多露出上面一截。
    private var viewport: BeanJarView.Viewport {
        closure == .open ? .openIcon : .icon
    }
}
