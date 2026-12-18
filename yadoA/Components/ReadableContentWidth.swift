import SwiftUI

/// 宽屏单栏时滚动内容的阅读宽度：内容居中排成约 620pt 一栏，纸色底和滚动条仍铺满整个容器。
///
/// 620pt 与表单页已有的 `.frame(maxWidth: 620)` 一致，算上页面左右各 20pt 的留白。
/// 普通 iPhone 宽度、两栏里的单栏都不超过这个宽度，不受影响。
enum ReadableContentWidth {
    /// 内容一栏的最大宽度，含页面自己的左右留白。
    static let maxContentWidth: CGFloat = 620

    /// 分组列表在普通宽度下的左右边距。列表现在改用 `readableListWidth()`，这个值只留给需要按外边距算列表宽度的场合。
    static let listSideMargin: CGFloat = 20

    /// 容器宽度对应的左右外边距。
    ///
    /// - Parameters:
    ///   - containerWidth: 滚动容器的宽度。
    ///   - sideMargin: 内容自己不带、要由外边距补上的左右留白；自己已经加了 20pt 内边距的 ScrollView 传 0。
    /// - Returns: 容器宽于 `maxContentWidth` 时的左右外边距；不宽于它时为 `nil`，保持系统默认的边距。
    static func horizontalMargin(containerWidth: CGFloat, sideMargin: CGFloat) -> CGFloat? {
        guard containerWidth > maxContentWidth else { return nil }
        return (containerWidth - maxContentWidth) / 2 + sideMargin
    }
}

extension View {
    /// 给一级页面的滚动容器限定阅读宽度：宽屏时左右加上对称的内容外边距，把内容居中排成约 620pt 一栏。
    ///
    /// 用 `contentMargins(_:_:for: .scrollContent)` 而不是给容器加 frame：滚动条贴在屏幕边上，纸色底和滚动手势铺满整个宽度；
    /// 不够宽时不改写任何边距，列表保持系统默认的样子。外边距改变时不会重建滚动视图，滚动位置保留。
    /// 只用于 ScrollView；分组列表（`List`）用 `readableListWidth()`。
    /// - Parameter sideMargin: 内容自己不带、要由外边距补上的左右留白；自己已经加了 20pt 内边距的 ScrollView 用默认的 0。
    func readableContentWidth(sideMargin: CGFloat = 0) -> some View {
        modifier(ReadableContentWidthModifier(sideMargin: sideMargin))
    }

    /// 给分组列表（`List`）限定阅读宽度：宽屏时把整个列表收窄到约 620pt 一栏居中，纸色底仍由外层的 `paperPage()` 铺满。
    ///
    /// 列表不用上面的内容外边距：iPad 上列表在首帧之后才拿到左右外边距，横向的滚动位置没跟着调整，
    /// 内容整体偏到左边、右边空出两份边距。直接收窄列表本身没有这个问题，代价是滚动条落在这一栏的边上。
    /// 普通 iPhone 宽度、两栏里的左栏都不超过这个宽度，不受影响。挂在 `paperPage()` 里面。
    func readableListWidth() -> some View {
        frame(maxWidth: ReadableContentWidth.maxContentWidth)
            .frame(maxWidth: .infinity)
    }
}

/// 量出滚动容器的宽度，宽屏时加上对称的内容外边距。
private struct ReadableContentWidthModifier: ViewModifier {
    /// 内容自己不带、要由外边距补上的左右留白。
    let sideMargin: CGFloat

    /// 滚动容器当前的宽度；首帧前为 0，按不够宽处理。
    @State private var containerWidth: CGFloat = 0

    func body(content: Content) -> some View {
        let margin = ReadableContentWidth.horizontalMargin(containerWidth: containerWidth, sideMargin: sideMargin)
        // 不够宽时边集为空：修饰符一直挂着、视图身份不变，但不改写系统默认的边距
        let edges: Edge.Set = margin == nil ? [] : .horizontal
        content
            .contentMargins(edges, margin ?? 0, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                containerWidth = width
            }
    }
}
