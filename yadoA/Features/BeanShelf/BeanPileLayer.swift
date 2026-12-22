import CoreGraphics
import SwiftUI

/// 一堆豆子画成的图要的数据。
nonisolated struct BeanPilePictureRequest: Equatable, Sendable {
    /// 要画的豆子。
    let pile: BeanJarPileRequest

    /// 不画最大的一颗，留给上面一层用红色画。
    let skipsLargest: Bool

    /// 图有多少像素宽。
    let pixelWidth: Int
}

/// 把一堆豆子画成一张透明底的图：一罐几百颗，每颗两笔，在后台画好，界面上只贴一张图，滚动和动画时不用重画。
///
/// 图里只有浓淡、没有颜色，显示时再染成墨色，深浅色外观共用一张；反光是挖淡的一道，露出后面的纸色。
nonisolated enum BeanPilePainter {
    /// 罐子坐标里豆子会到的范围，左右和罐底各留一点余量。
    static let area = CGRect(x: 76, y: 100, width: 208, height: 307)

    /// 某个像素宽度对应的像素高度。
    ///
    /// - Parameter pixelWidth: 图有多少像素宽。
    static func pixelHeight(pixelWidth: Int) -> Int {
        Int((CGFloat(pixelWidth) * area.height / area.width).rounded(.up))
    }

    /// 画出这一堆。
    ///
    /// - Parameters:
    ///   - beans: 摆好的豆子。
    ///   - skipsLargest: 是否不画最大的一颗。
    ///   - pixelWidth: 图有多少像素宽。
    /// - Returns: 画好的图；尺寸不合法时为 `nil`。
    static func paint(_ beans: [BillJarLayout.Bean], skipsLargest: Bool, pixelWidth: Int) -> CGImage? {
        let height = pixelHeight(pixelWidth: pixelWidth)
        guard pixelWidth > 0, height > 0,
              let context = CGContext(
                data: nil,
                width: pixelWidth,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        // 位图的原点在左下角，翻成和罐子坐标一样的左上角
        let scale = CGFloat(pixelWidth) / area.width
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -area.minX, y: -area.minY)
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.setStrokeColor(red: 0, green: 0, blue: 0, alpha: BillJarDrawing.beanShineOpacity)
        context.setLineCap(.round)
        for bean in beans where !(skipsLargest && bean.isLargest) {
            let radius = bean.radius * BillJarDrawing.beanScale
            context.saveGState()
            context.translateBy(x: bean.center.x, y: bean.center.y)
            context.rotate(by: CGFloat(bean.degrees) * .pi / 180)
            context.addPath(BillJarDrawing.bean(radius: radius, seed: bean.id.handDrawnSeed).cgPath)
            context.fillPath()
            context.setBlendMode(.destinationOut)
            context.setLineWidth(BillJarDrawing.beanShineWidth(radius: radius))
            context.addPath(BillJarDrawing.beanShine(radius: radius).cgPath)
            context.strokePath()
            context.restoreGState()
        }
        return context.makeImage()
    }
}

/// 罐子里的一堆豆子，贴的是后台画好的图。放在罐身下面一层，颜色用外面的 `foregroundStyle`。
struct BeanPileLayer: View {
    @Environment(\.displayScale) private var displayScale

    /// 要画的豆子。
    let pile: BeanJarPileRequest

    /// 这个视图对应罐子坐标里的哪一块，用来算大小和位置。
    let viewport: CGRect

    /// 不画最大的一颗。
    var skipsLargest = false

    /// 第一次画好时淡入；已经画过的直接出现。
    var fadesIn = false

    var body: some View {
        GeometryReader { proxy in
            let area = BeanPilePainter.area
            let scale = proxy.size.width / viewport.width
            // 按屏幕像素取整，图和屏幕一比一，线条才不糊
            let pixelWidth = Int((area.width * scale * displayScale).rounded())
            BeanPilePicture(
                request: BeanPilePictureRequest(pile: pile, skipsLargest: skipsLargest, pixelWidth: pixelWidth),
                fadesIn: fadesIn
            )
            .frame(
                width: CGFloat(pixelWidth) / displayScale,
                height: CGFloat(BeanPilePainter.pixelHeight(pixelWidth: pixelWidth)) / displayScale
            )
            .offset(x: (area.minX - viewport.minX) * scale, y: (area.minY - viewport.minY) * scale)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 取一张画好的豆子图：缓存里有就直接显示，没有时在后台画。
private struct BeanPilePicture: View {
    /// 要哪张图。
    let request: BeanPilePictureRequest

    /// 画好时是否淡入。
    let fadesIn: Bool

    /// 这个视图等到的图；缓存被系统清掉时靠它继续显示。
    @State private var loaded: CGImage?

    var body: some View {
        ZStack {
            if let picture = BeanJarPileCache.shared.cachedPicture(request) ?? loaded {
                Image(decorative: picture, scale: 1)
                    .renderingMode(.template)
                    .resizable()
                    .transition(.opacity)
            }
        }
        .task(id: request) {
            if let cached = BeanJarPileCache.shared.cachedPicture(request) {
                loaded = cached
                return
            }
            let picture = await BeanJarPileCache.shared.picture(for: request)
            guard !Task.isCancelled else { return }
            withAnimation(fadesIn ? .easeOut(duration: 0.2) : nil) { loaded = picture }
        }
    }
}
