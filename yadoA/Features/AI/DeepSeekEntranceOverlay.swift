import SwiftUI

/// 入场动画盖在模型选择页上的那一层：铺满整页的墨海、水下反白的字，和一条从深处冲上来的大鲸鱼。
///
/// 页面本身照常摆在下面，水退到哪就露到哪。水下的字是同一份页面内容按深色画的第二份，靠水线裁开；
/// 离水面越深越看不清，海收进卡片时再全部露出来。不接触摸，读屏跳过。
struct DeepSeekEntranceOverlay<Page: View>: View {
    /// 入场动画。
    let entrance: DeepSeekEntrance

    /// 页面内容的位置，`DeepSeekEntrance.pageSpace` 坐标；水下的那份要和它对齐。
    let contentFrame: CGRect

    /// 水下的那份页面内容。
    @ViewBuilder let page: () -> Page

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let origin = proxy.frame(in: .named(DeepSeekEntrance.pageSpace)).origin
            let submergedPage = page()
                .frame(width: contentFrame.width)
                .fixedSize(horizontal: false, vertical: true)
                .offset(x: contentFrame.minX - origin.x, y: contentFrame.minY - origin.y)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .environment(\.colorScheme, .dark)

            TimelineView(.animation) { timeline in
                Group {
                    if let stage = entrance.stage(size: size, origin: origin) {
                        let frame = DeepSeekEntranceScript.frame(at: entrance.time, on: stage)
                        let water = DeepSeekEntranceWater(frame: frame, stage: stage)
                        ZStack(alignment: .topLeading) {
                            sea(water)
                            submergedPage
                                .mask { visibleDepth(water) }
                            submergedWhale(water)
                        }
                    } else {
                        // 页面还没排好的那一两帧
                        Color(.inkSea)
                    }
                }
                .onChange(of: timeline.date, initial: true) { _, date in
                    entrance.advance(to: date, size: size, origin: origin)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 最下面一层：水滴、水面前那道淡淡的浪、水面以上的鲸鱼，再盖上墨水。
    private func sea(_ water: DeepSeekEntranceWater) -> some View {
        Canvas { context, size in
            let frame = water.frame
            for drop in frame.drops {
                context.fill(drop.path, with: .color(Color(.inkSea)))
            }

            var vessel = context
            vessel.clip(to: water.vessel)
            vessel.fill(water.surface(phase: 1.9, lowered: -7), with: .color(Color(.inkSea).opacity(0.13)))

            // 多画到水线以下一点点，墨水盖上来以后看不见缝
            var air = context
            air.clip(to: water.surface(lowered: 1.5), options: .inverse)
            InkWhale.draw(water.whale, in: air, color: .primary, belly: Color(.paperBackground))

            let surface = water.surface()
            vessel.fill(surface, with: .color(Color(.inkSea)))
            // 离水面近的地方透一点光，整页的墨才不会是死黑一片；收进卡片时淡掉
            vessel.clip(to: surface)
            let top = frame.level - 12
            vessel.fill(
                Path(CGRect(x: 0, y: top, width: size.width, height: 340)),
                with: .linearGradient(
                    Gradient(colors: [.white.opacity(0.075 * Double(1 - frame.gather)), .white.opacity(0)]),
                    startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: top + 340)
                )
            )
        }
    }

    /// 水下的字看得见多深：离水面近的清楚，往下慢慢没进黑里；海收进卡片时全部看得见。
    private func visibleDepth(_ water: DeepSeekEntranceWater) -> some View {
        Canvas { context, _ in
            let frame = water.frame
            let depth = 150 + 750 * CGFloat(DeepSeekEntranceScript.smooth(Double(frame.gather - 0.25) / 0.6))
            context.clip(to: water.vessel)
            context.fill(
                water.surface(),
                with: .linearGradient(
                    Gradient(colors: [.black, .clear]),
                    startPoint: CGPoint(x: 0, y: frame.level + depth * 0.25),
                    endPoint: CGPoint(x: 0, y: frame.level + depth)
                )
            )
        }
    }

    /// 最上面一层：水面以下的鲸鱼，纸色。
    private func submergedWhale(_ water: DeepSeekEntranceWater) -> some View {
        Canvas { context, _ in
            context.clip(to: water.vessel)
            context.clip(to: water.surface())
            context.opacity = water.frame.whaleOpacity
            InkWhale.draw(water.whale, in: context, color: Color(.onInkSea), belly: Color(.inkSea))
        }
    }
}

/// 某一刻的海：外面的边、上面的水面和里面的鲸鱼；几层画共用，每帧只算一次。
private struct DeepSeekEntranceWater {
    /// 这一刻的样子。
    let frame: DeepSeekEntranceFrame

    /// 场地。
    let stage: DeepSeekEntranceStage

    /// 装着海的边：从比屏幕大一圈，缩到正好是卡片的手绘方框。
    let vessel: Path

    /// 鲸鱼。
    let whale: InkWhale.Figure

    /// - Parameters:
    ///   - frame: 这一刻的样子。
    ///   - stage: 场地。
    init(frame: DeepSeekEntranceFrame, stage: DeepSeekEntranceStage) {
        self.frame = frame
        self.stage = stage
        let page = CGRect(origin: .zero, size: stage.size).insetBy(dx: -46, dy: -46)
        let card = stage.card
        /// 从铺满整页到收进卡片，走到哪了。
        func mix(_ page: CGFloat, _ card: CGFloat) -> CGFloat {
            page + (card - page) * frame.gather
        }
        let rect = CGRect(
            x: mix(page.minX, card.minX), y: mix(page.minY, card.minY),
            width: mix(page.width, card.width), height: mix(page.height, card.height)
        )
        vessel = HandDrawnBox(cornerRadius: 16, seed: DeepSeekTierCard.boxSeed).path(in: rect)
        whale = InkWhale.figure(frame.whale)
    }

    /// 水面以下的区域。
    ///
    /// - Parameters:
    ///   - phase: 浪错开多少。
    ///   - lowered: 比主水面低多少点。
    func surface(phase: Double = 0, lowered: CGFloat = 0) -> Path {
        let bottom = stage.size.height + 99
        let end = stage.size.width + 8
        var path = Path()
        path.move(to: CGPoint(x: -8, y: bottom))
        for x in stride(from: CGFloat(-8), through: end + 6, by: 6) {
            let swell = InkSeaFrame.swell(
                at: x - stage.card.minX, time: frame.time, amplitude: frame.amplitude, phase: phase
            )
            path.addLine(to: CGPoint(x: x, y: frame.level + swell + lowered))
        }
        path.addLine(to: CGPoint(x: end + 6, y: bottom))
        path.closeSubpath()
        return path
    }
}
