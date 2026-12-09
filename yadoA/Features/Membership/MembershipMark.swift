import CoreHaptics
import QuartzCore
import SwiftUI

/// App 图标上的 A，会员卡右侧的大 A、欢迎页和会员印（`MembershipSeal`）都用它；红勾用现成的 `HandDrawnTick`。
///
/// A 的形状取自 `AppIcon.icon` 的 01-body，坐标是图标的 1024 × 1024 画布。
/// 「写出来」的效果和样稿一致：每一笔用一条沿笔画中线的粗线做遮罩，遮罩按进度从起笔画到收笔，
/// 笔顺是先左边一撇、再右边一捺、最后红勾划过当那一横。
nonisolated enum MembershipMarkGeometry {
    /// A 的外形（两笔合在一起的轮廓），图标画布坐标。
    static let bodyPath = "M480.3 153.2 L488.0 156.0 L494.9 160.4 L500.6 166.3 L504.9 173.3 L537.5 241.3 L570.4 307.9 L602.1 373.9 L631.8 439.6 L660.6 504.8 L689.0 569.4 L717.2 633.4 L743.5 697.8 L768.9 762.2 L795.8 825.7 L798.0 832.7 L798.7 840.1 L797.7 847.4 L795.1 854.3 L791.0 860.4 L785.7 865.5 L779.3 869.3 L772.3 871.5 L765.0 872.2 L757.7 871.2 L750.8 868.6 L744.6 864.5 L739.5 859.2 L735.7 852.8 L705.9 790.5 L674.7 728.6 L644.1 666.1 L615.2 602.4 L586.0 538.3 L556.4 473.6 L526.8 408.0 L507.5 363.2 L504.0 371.3 L480.4 426.0 L455.8 481.7 L430.0 538.3 L403.6 595.9 L377.5 654.9 L350.5 714.5 L322.5 774.8 L295.2 836.2 L288.7 851.8 L285.1 858.3 L280.2 863.8 L274.2 868.1 L267.4 870.9 L260.1 872.1 L252.7 871.7 L245.6 869.7 L239.2 866.1 L233.7 861.2 L229.4 855.2 L226.6 848.4 L225.3 841.1 L225.8 833.8 L227.8 826.7 L252.9 763.7 L277.1 701.2 L301.7 639.9 L327.2 580.1 L351.9 521.2 L376.2 463.5 L400.7 407.3 L425.2 352.7 L449.2 299.5 L465.2 263.7 L461.7 255.7 L438.5 204.2 L435.9 196.4 L435.1 188.2 L436.2 180.1 L439.0 172.4 L443.4 165.5 L449.3 159.8 L456.3 155.6 L464.1 152.9 L472.2 152.1 Z"

    /// 左边一撇的书写中线：从顶端起笔，先往下一点再撇到左下，避开顶端尖角处的缺口。
    static let leftStroke: [CGPoint] = [CGPoint(x: 466, y: 170), CGPoint(x: 488, y: 250), CGPoint(x: 256, y: 850)]

    /// 右边一捺的书写中线。
    static let rightStroke: [CGPoint] = [CGPoint(x: 466, y: 172), CGPoint(x: 772, y: 850)]

    /// A 的两笔遮罩线宽（图标画布单位），盖住笔画的全宽。
    static let bodyStrokeWidth: CGFloat = 96

    /// 整个 A（含红勾）在图标画布里的取景框。
    static let markViewBox = CGRect(x: 200, y: 130, width: 625, height: 750)

    /// `HandDrawnTick` 的外框在图标画布里的位置（和它的 designBounds 一致），用来把红勾放到 A 上。
    static let tickBounds = CGRect(x: 338, y: 497, width: 420, height: 244)

    /// 把图标画布里的一组点按取景框等比放进目标矩形。
    ///
    /// - Parameters:
    ///   - viewBox: 取景框。
    ///   - rect: 目标矩形。
    /// - Returns: 缩放比例和平移量。
    static func transform(viewBox: CGRect, in rect: CGRect) -> CGAffineTransform {
        let scale = min(rect.width / viewBox.width, rect.height / viewBox.height)
        let offsetX = rect.midX - viewBox.midX * scale
        let offsetY = rect.midY - viewBox.midY * scale
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: offsetX, ty: offsetY)
    }

    /// 解析好的 A 外形（折线近似，曲线已细分），只解析一次。
    static let bodyPolyline = LineAvatarGeometry.polyline(fromSVGPath: bodyPath)

}

/// 按取景框画一个闭合外形（A 的轮廓或红勾）。
private struct MarkOutlineShape: Shape {
    /// 外形的点（图标画布坐标）。
    let points: [CGPoint]

    /// 取景框。
    let viewBox: CGRect

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        path.closeSubpath()
        return path.applying(MembershipMarkGeometry.transform(viewBox: viewBox, in: rect))
    }
}

/// 按取景框画一条书写中线，配合 `trim` 做遮罩。
private struct MarkStrokeShape: Shape {
    /// 中线的点（图标画布坐标）。
    let points: [CGPoint]

    /// 取景框。
    let viewBox: CGRect

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        return path.applying(MembershipMarkGeometry.transform(viewBox: viewBox, in: rect))
    }
}

/// A 记号：墨色的两笔加红勾，三笔各有自己的书写进度（0 未写，1 写完）。红勾是 `HandDrawnTick`，账本红。
struct MembershipMark: View {
    /// 左边一撇的进度。
    var leftProgress: CGFloat = 1

    /// 右边一捺的进度。
    var rightProgress: CGFloat = 1

    /// 红勾的进度。
    var tickProgress: CGFloat = 1

    /// A 两笔的颜色；会员卡上是浅色，纸面上是墨色。
    var ink: Color = .primary

    var body: some View {
        GeometryReader { proxy in
            let rect = CGRect(origin: .zero, size: proxy.size)
            let transform = MembershipMarkGeometry.transform(viewBox: MembershipMarkGeometry.markViewBox, in: rect)
            let tickFrame = MembershipMarkGeometry.tickBounds.applying(transform)
            ZStack(alignment: .topLeading) {
                stroke(MembershipMarkGeometry.leftStroke, progress: leftProgress, scale: transform.a)
                stroke(MembershipMarkGeometry.rightStroke, progress: rightProgress, scale: transform.a)
                HandDrawnTick(progress: tickProgress)
                    .frame(width: tickFrame.width, height: tickFrame.height)
                    .offset(x: tickFrame.minX, y: tickFrame.minY)
            }
        }
        .aspectRatio(MembershipMarkGeometry.markViewBox.width / MembershipMarkGeometry.markViewBox.height, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// A 的一笔：外形整个填色，只露出遮罩线画过的部分。
    private func stroke(_ points: [CGPoint], progress: CGFloat, scale: CGFloat) -> some View {
        MarkOutlineShape(points: MembershipMarkGeometry.bodyPolyline, viewBox: MembershipMarkGeometry.markViewBox)
            .fill(ink)
            .mask {
                MarkStrokeShape(points: points, viewBox: MembershipMarkGeometry.markViewBox)
                    .trim(from: 0, to: progress)
                    .stroke(style: StrokeStyle(lineWidth: MembershipMarkGeometry.bodyStrokeWidth * scale, lineCap: .round, lineJoin: .round))
            }
    }
}

/// 整个 A 记号（两笔和红勾）用同一种颜色填满，不带书写动画；会员印上阴刻的印面用它。
struct MembershipMarkSilhouette: View {
    /// 填充颜色。
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let rect = CGRect(origin: .zero, size: proxy.size)
            let transform = MembershipMarkGeometry.transform(viewBox: MembershipMarkGeometry.markViewBox, in: rect)
            let tickFrame = MembershipMarkGeometry.tickBounds.applying(transform)
            ZStack(alignment: .topLeading) {
                MarkOutlineShape(points: MembershipMarkGeometry.bodyPolyline, viewBox: MembershipMarkGeometry.markViewBox)
                    .fill(color)
                HandDrawnTickShape()
                    .fill(color)
                    .frame(width: tickFrame.width, height: tickFrame.height)
                    .offset(x: tickFrame.minX, y: tickFrame.minY)
            }
        }
        .aspectRatio(MembershipMarkGeometry.markViewBox.width / MembershipMarkGeometry.markViewBox.height, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// 会员页的触感，用 Core Haptics：卡片翻起一下轻的，红勾落下一下重的，权益格的小勾依次轻点。
///
/// 设备不支持 Core Haptics 时退回系统触感。受设置里的触感开关控制（见 `AppHaptics`）。
final class MembershipHaptics {
    /// 设备是否支持 Core Haptics。
    private let supportsCoreHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    /// 触感引擎，会员页出现时创建，消失时停止。
    private var engine: CHHapticEngine?

    /// 创建并启动引擎；设置里关了触感或设备不支持时不创建。
    func start() {
        guard supportsCoreHaptics, engine == nil, AppHaptics.isEnabled() else { return }
        do {
            let engine = try CHHapticEngine()
            engine.isAutoShutdownEnabled = true
            engine.resetHandler = { @Sendable [weak self] in
                Task { @MainActor in
                    try? self?.engine?.start()
                }
            }
            try engine.start()
            self.engine = engine
        } catch {
            engine = nil
        }
    }

    /// 停止引擎并释放。
    func stop() {
        engine?.stop()
        engine = nil
    }

    /// 轻的一下：卡片翻起、权益格的小勾、切换档位。
    func light() {
        guard engine != nil else {
            AppHaptics.play(.selection)
            return
        }
        play(intensity: 0.35, sharpness: 0.5)
    }

    /// 重的一下：红勾写完落定、开通成功。
    func heavy() {
        guard engine != nil else {
            AppHaptics.play(.success)
            return
        }
        play(intensity: 0.9, sharpness: 0.35)
    }

    /// 立即播放一下；引擎不可用或播放失败时静默跳过。
    private func play(intensity: Float, sharpness: Float) {
        guard let engine else { return }
        let event = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
            ],
            relativeTime: 0
        )
        do {
            let pattern = try CHHapticPattern(events: [event], parameterCurves: [])
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            // 触感只是点缀
        }
    }
}
