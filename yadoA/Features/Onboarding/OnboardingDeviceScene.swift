import SwiftUI

/// 「只存在这台设备上」里设备屏幕上的东西：几行账本横线、灵动岛、折痕或分栏线。外框和豆子由墨线那一层画。
struct OnboardingDeviceDrawing: View {
    /// 用户手里的设备。
    let shape: OnboardingDeviceShape

    var body: some View {
        let frame = shape.frame
        ZStack(alignment: .topLeading) {
            switch shape {
            case .phone:
                Capsule()
                    .stroke(Color.primary.opacity(0.5), lineWidth: 1.2)
                    .frame(width: 40, height: 10)
                    .offset(x: frame.midX - 20, y: frame.minY + 13)
                lines(x: frame.minX + 24, width: frame.width - 48, top: frame.minY + 70, count: 5)
            case .foldClosed:
                lines(x: frame.minX + 24, width: frame.width - 48, top: frame.minY + 56, count: 5)
            case .foldOpen(isWide: true):
                crease(axis: .vertical, in: frame)
                lines(x: frame.minX + 22, width: frame.width / 2 - 44, top: frame.minY + 46, count: 5)
            case .foldOpen(isWide: false):
                crease(axis: .horizontal, in: frame)
                lines(x: frame.minX + 24, width: frame.width - 48, top: frame.minY + 36, count: 4)
            case .pad:
                // 左栏是明细，右栏是详情，和 iPad 上的两栏一样
                HandDrawnRule(seed: 43, axis: .vertical)
                    .stroke(Color.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                    .frame(width: 3, height: frame.height - 28)
                    .offset(x: frame.minX + frame.width * 0.4 - 1.5, y: frame.minY + 14)
                lines(
                    x: frame.minX + 16, width: frame.width * 0.4 - 32, top: frame.minY + 46,
                    count: Int((frame.height - 80) / 34)
                )
            }
        }
        .frame(width: OnboardingStageMetrics.size.width, height: OnboardingStageMetrics.size.height, alignment: .topLeading)
    }

    /// 几行账本横线。
    private func lines(x: CGFloat, width: CGFloat, top: CGFloat, count: Int) -> some View {
        ForEach(0..<count, id: \.self) { index in
            HandDrawnRule(seed: UInt64(60 + index))
                .stroke(Color.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                .frame(width: width, height: 3)
                .offset(x: x, y: top + CGFloat(index) * 34)
        }
    }

    /// 屏幕正中的折痕。
    @ViewBuilder
    private func crease(axis: Axis, in frame: CGRect) -> some View {
        let isVertical = axis == .vertical
        HandDrawnRule(seed: 41, axis: axis)
            .stroke(Color.primary.opacity(0.4), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [4, 6]))
            .frame(width: isVertical ? 3 : frame.width - 16, height: isVertical ? frame.height - 16 : 3)
            .offset(
                x: isVertical ? frame.midX - 1.5 : frame.minX + 8,
                y: isVertical ? frame.minY + 8 : frame.midY - 1.5
            )
    }
}
