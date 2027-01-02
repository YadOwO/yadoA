import SwiftUI
import UIKit

// MARK: - 灵动岛的位置

/// 各机型灵动岛在屏幕上的位置和大小。
///
/// 系统没有公开灵动岛的位置：iOS 27.1 的 `reservedRegions(kind: .occlusion)` 给的是整条状态栏，私有接口不能上架。
/// 所以按机型记实测值；不认识的机型一律不显示落款，不会露在外面，出新机型时在 `pixelFrames` 里补一行。
enum DynamicIslandGeometry {
    /// 当前这台设备的灵动岛，单位 pt；没有灵动岛或不认识的机型为 nil。
    ///
    /// - Parameter screen: 窗口所在的屏幕。
    @MainActor
    static func frame(on screen: UIScreen) -> CGRect? {
        frame(
            machine: DeviceMachine.identifier,
            nativeWidth: screen.nativeBounds.width,
            pointWidth: screen.bounds.width
        )
    }

    /// 按机型查出灵动岛，再从像素换算成 pt。
    ///
    /// 用像素记、按屏幕实际宽度换算，系统里开了「放大显示」时位置也对得上。
    /// - Parameters:
    ///   - machine: 机型标识，例如 `iPhone18,1`。
    ///   - nativeWidth: 屏幕竖着时的像素宽度。
    ///   - pointWidth: 屏幕当前的 pt 宽度。
    /// - Returns: 灵动岛的位置，左右居中；不认识的机型为 nil。
    static func frame(machine: String, nativeWidth: CGFloat, pointWidth: CGFloat) -> CGRect? {
        guard let island = pixelFrames[machine], nativeWidth > 0, pointWidth > 0 else { return nil }
        let pixelsPerPoint = nativeWidth / pointWidth
        return CGRect(
            x: (nativeWidth - island.width) / 2 / pixelsPerPoint,
            y: island.top / pixelsPerPoint,
            width: island.width / pixelsPerPoint,
            height: island.height / pixelsPerPoint
        )
    }

    /// 灵动岛离屏幕顶部的距离和大小，单位是屏幕像素。
    struct PixelFrame: Equatable {
        /// 上沿离屏幕顶部的距离。
        let top: CGFloat
        /// 宽度。
        let width: CGFloat
        /// 高度。
        let height: CGFloat
    }

    /// 各机型的实测值（在各机型的模拟器上读系统内部的开孔位置得到，只用来测量，App 里不调用）。
    ///
    /// iPhone Duo（`iPhone19,4`）故意不列：有内外两块屏，还能旋转、分屏，开孔位置跟着变，一个数值对不上。iPad 没有灵动岛。
    static let pixelFrames: [String: PixelFrame] = [
        // iPhone 14 Pro
        "iPhone15,2": PixelFrame(top: 34, width: 375, height: 110),
        // iPhone 14 Pro Max
        "iPhone15,3": PixelFrame(top: 34, width: 376, height: 110),
        // iPhone 15
        "iPhone15,4": PixelFrame(top: 34, width: 375, height: 110),
        // iPhone 15 Plus
        "iPhone15,5": PixelFrame(top: 34, width: 376, height: 110),
        // iPhone 15 Pro
        "iPhone16,1": PixelFrame(top: 34, width: 375, height: 110),
        // iPhone 15 Pro Max
        "iPhone16,2": PixelFrame(top: 34, width: 376, height: 110),
        // iPhone 16 Pro
        "iPhone17,1": PixelFrame(top: 42, width: 375, height: 110),
        // iPhone 16 Pro Max
        "iPhone17,2": PixelFrame(top: 42, width: 376, height: 110),
        // iPhone 16
        "iPhone17,3": PixelFrame(top: 34, width: 375, height: 110),
        // iPhone 16 Plus
        "iPhone17,4": PixelFrame(top: 34, width: 376, height: 110),
        // iPhone 17 Pro
        "iPhone18,1": PixelFrame(top: 42, width: 375, height: 110),
        // iPhone 17 Pro Max
        "iPhone18,2": PixelFrame(top: 42, width: 376, height: 110),
        // iPhone 17
        "iPhone18,3": PixelFrame(top: 42, width: 375, height: 110),
        // iPhone Air
        "iPhone18,4": PixelFrame(top: 60, width: 376, height: 110),
        // iPhone 18 Pro
        "iPhone19,2": PixelFrame(top: 42, width: 284, height: 110),
        // iPhone 18 Pro Max
        "iPhone19,3": PixelFrame(top: 42, width: 284, height: 110)
    ]
}

// MARK: - 落款

/// 藏在灵动岛下面的落款：名字写在一条手绘横线上，线尾长出一棵顶着红豆的小芽。
///
/// 平时被灵动岛盖住，只有截屏、录屏里看得到。版式见 `docs/prototypes/2026-12-30-island-signature.html` 的 B。
struct IslandSignature: View {
    /// App 名，跟随 App 的界面语言。
    let name: String

    /// 整体缩小的比例；放不下时缩小，不放大。
    var scale: CGFloat = 1

    /// 墨色。按名字取资源：画成图片时 `Color.accentColor` 可能变回系统蓝，这个资源也没有自动生成的符号。
    private static let ink = Color("AccentColor")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 2 * scale) {
                Text(name)
                    .font(.system(size: 14.5 * scale, weight: .semibold, design: .serif))
                    .foregroundStyle(Self.ink)
                    .lineLimit(1)
                    .fixedSize()
                sprout
            }
            HandDrawnRule(seed: 7)
                .stroke(Self.ink, style: StrokeStyle(lineWidth: 1.1 * scale, lineCap: .round))
                .frame(height: 1.4 * scale)
        }
        .fixedSize()
        .accessibilityHidden(true)
    }

    /// 线尾的小芽，形状取自登录页的插画，线条相对加粗，缩到这么小也看得清。
    private var sprout: some View {
        // 插画画布上芽实际占的范围：左叶尖到右叶尖、豆子顶到地面
        let bounds = CGRect(x: 48, y: 37, width: 142, height: 159)
        let unit = 0.126 * scale
        return Canvas { context, _ in
            context.scaleBy(x: unit, y: unit)
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            var ink = SproutLinePart.stemPath
            ink.addPath(Self.leafOutline(.leftLeaf))
            ink.addPath(Self.leafOutline(.rightLeaf))
            context.stroke(
                ink,
                with: .color(Self.ink),
                style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round)
            )
            let bean = SproutGeometry.beanCenter
            let radius = SproutGeometry.beanRadius + 3
            context.fill(
                Path(ellipseIn: CGRect(x: bean.x - radius, y: bean.y - radius, width: radius * 2, height: radius * 2)),
                with: .color(Color(.ledgerRed))
            )
        }
        .frame(width: bounds.width * unit, height: bounds.height * unit)
    }

    /// 只取叶子的轮廓，不要叶脉：缩到这么小，叶脉会糊成一团。
    private static func leafOutline(_ part: SproutLinePart) -> Path {
        var outline = Path()
        var strokeCount = 0
        part.path.forEach { element in
            if case .move = element { strokeCount += 1 }
            guard strokeCount == 1 else { return }
            switch element {
            case let .move(to): outline.move(to: to)
            case let .line(to): outline.addLine(to: to)
            case let .quadCurve(to, control): outline.addQuadCurve(to: to, control: control)
            case let .curve(to, control1, control2): outline.addCurve(to: to, control1: control1, control2: control2)
            case .closeSubpath: outline.closeSubpath()
            }
        }
        return outline
    }
}

// MARK: - 挂到窗口上

/// 把落款挂到主窗口最上层的桥接视图；自身不可见，只用来找到所在的窗口。
///
/// 落款直接加在主窗口里，不另开窗口：另开窗口可能影响状态栏颜色和输入焦点。
struct IslandSignatureHost: UIViewRepresentable {
    @Environment(\.locale) private var locale

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.isUserInteractionEnabled = false
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return view
    }

    func updateUIView(_ uiView: HostView, context: Context) {
        context.coordinator.update(name: AccountLocalization.string("app.name", locale: locale))
    }

    static func dismantleUIView(_ uiView: HostView, coordinator: Coordinator) {
        coordinator.tearDown()
    }

    /// 占位视图：加入窗口后把窗口交出去。
    final class HostView: UIView {
        /// 所在窗口变化时的回调；脱离窗口时传 nil。
        var onWindowChange: ((UIWindow?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindowChange?(window)
        }
    }

    /// 摆放落款，并让它的颜色一直和状态栏的时间一致。
    @MainActor
    final class Coordinator {
        /// 落款四周离灵动岛边缘至少留多少，真机的开孔和实测值差一点也不会露出来。
        private static let margin = CGSize(width: 7, height: 5)

        /// 主窗口。
        private weak var window: UIWindow?
        /// 落款视图，加在主窗口里。
        private var signature: UIImageView?
        /// 画好的深浅两版落款。
        private var images: [UIUserInterfaceStyle: UIImage] = [:]
        /// App 名。
        private var name = ""
        /// 主线程每次忙完、休息之前检查一次颜色；没有动静时不会运行，不耗电。
        private var observer: CFRunLoopObserver?

        /// 换到新窗口，重新摆放。
        ///
        /// - Parameter window: 所在窗口；脱离窗口时为 nil，忽略。
        func attach(to window: UIWindow?) {
            guard let window, window !== self.window else { return }
            tearDown()
            self.window = window
            // 此刻窗口正在搭视图层级，等这一轮做完再往里加
            DispatchQueue.main.async { [weak self] in self?.rebuild() }
        }

        /// 更新名字，语言变化时重新摆放。
        ///
        /// - Parameter name: 当前界面语言下的 App 名。
        func update(name: String) {
            guard name != self.name else { return }
            self.name = name
            if window != nil { rebuild() }
        }

        /// 移除落款，停止检查。
        func tearDown() {
            signature?.removeFromSuperview()
            signature = nil
            if let observer { CFRunLoopObserverInvalidate(observer) }
            observer = nil
        }

        /// 是否正在拍宣传素材（App Store 截图或宣传视频）；演示场景只在 Debug 构建里有，正式版恒为否。
        private static var isCapturingPromo: Bool {
            #if DEBUG
            AppStoreScreenshotFixture.isEnabled || PromoRecording.isEnabled
            #else
            false
            #endif
        }

        /// 按灵动岛的位置摆好落款；没有灵动岛、不认识的机型、拍宣传素材时不放。
        private func rebuild() {
            tearDown()
            guard let window, !name.isEmpty,
                  !Self.isCapturingPromo,
                  let island = DynamicIslandGeometry.frame(on: window.screen)
            else { return }

            // 先按原大小画一次量尺寸，放不下再缩小重画
            guard let natural = Self.render(name: name, scale: 1, style: .light, on: window.screen)?.size,
                  natural.width > 0, natural.height > 0
            else { return }
            let scale = min(
                1,
                (island.width - Self.margin.width * 2) / natural.width,
                (island.height - Self.margin.height * 2) / natural.height
            )
            images = [:]
            for style in [UIUserInterfaceStyle.light, .dark] {
                images[style] = Self.render(name: name, scale: scale, style: style, on: window.screen)
            }
            guard let size = images[.light]?.size else { return }
            let view = UIImageView(frame: CGRect(
                x: island.midX - size.width / 2,
                y: island.midY - size.height / 2,
                width: size.width,
                height: size.height
            ))
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            // 之后弹出的整屏页面也是窗口的子视图，靠层级保持在它们上面
            view.layer.zPosition = 10_000
            window.addSubview(view)
            signature = view
            matchStatusBar()

            let observer = CFRunLoopObserverCreateWithHandler(
                kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, 0
            ) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.matchStatusBar() }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            self.observer = observer
        }

        /// 跟着状态栏换深浅：弹出整页弹层时背后变黑、状态栏变白，落款也跟着变。
        private func matchStatusBar() {
            guard let window, let signature else { return }
            let style: UIUserInterfaceStyle = switch window.windowScene?.statusBarManager?.statusBarStyle {
            case .lightContent: .dark
            case .darkContent: .light
            default: window.rootViewController?.traitCollection.userInterfaceStyle == .dark ? .dark : .light
            }
            if signature.image !== images[style] {
                signature.image = images[style]
            }
        }

        /// 把落款画成图片。
        ///
        /// 不直接放 SwiftUI 视图：系统会把它的内容推到安全区下面，正好露在灵动岛外。
        /// - Parameters:
        ///   - name: App 名。
        ///   - scale: 缩小的比例。
        ///   - style: 画浅色版还是深色版。
        ///   - screen: 窗口所在的屏幕，按它的精度画。
        private static func render(
            name: String, scale: CGFloat, style: UIUserInterfaceStyle, on screen: UIScreen
        ) -> UIImage? {
            let renderer = ImageRenderer(
                content: IslandSignature(name: name, scale: scale)
                    .environment(\.colorScheme, style == .dark ? .dark : .light)
            )
            renderer.scale = screen.scale
            return renderer.uiImage
        }
    }
}

#Preview {
    IslandSignature(name: "芽豆账本")
        .padding()
        .paperPage()
}
