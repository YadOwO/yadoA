import SwiftUI

/// 「我的」页那几个会动的图标共用的尺寸：都画在 27pt 见方的格子里。
enum ProfileToolIconStyle {
    /// 一个图标占的边长。
    static let size: CGFloat = 27

    /// 普通线条的粗细。
    static let lineWidth: CGFloat = 1.7

    /// 一笔墨线。
    static func stroke(_ width: CGFloat = lineWidth) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    }
}

// MARK: - 预算

/// 圆环上的一段：从 12 点起顺时针，0 到 1 是一整圈；圆头也算在长度里，不会多伸出去一截。
struct ProfileRingArc: Shape {
    /// 从哪儿开始。
    var start: Double

    /// 到哪儿结束。
    var end: Double

    /// 圆环的粗细。
    let lineWidth: CGFloat

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(start, end) }
        set {
            start = newValue.first
            end = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let span = min(max(end - start, 0), 1)
        let radius = (min(rect.width, rect.height) - lineWidth) / 2
        guard span > 0.002, radius > 0 else { return Path() }
        if span > 0.999 {
            return Path(ellipseIn: CGRect(
                x: rect.midX - radius, y: rect.midY - radius, width: radius * 2, height: radius * 2
            ))
        }
        let cap = Double(lineWidth / 2) / (2 * .pi * Double(radius))
        let inset = min(cap, span / 2 - 0.0005)
        let from = Angle.degrees((start + inset) * 360 - 90)
        let to = Angle.degrees((end - inset) * 360 - 90)
        var path = Path()
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: radius,
            startAngle: from,
            endAngle: to,
            clockwise: false
        )
        return path
    }
}

/// 预算的圆环：黑的是还剩多少，花一点收一点，方向和锁屏小组件一样。
///
/// 花超了整圈变成淡红，再从头画出实红的一段，画多长就是超了多少；和首页的预算框（`BudgetFrameInk`）一个画法。
struct ProfileBudgetRing: View {
    /// 还剩的比例，0 到 1。
    let left: Double

    /// 超出的比例，0 到 1。
    let over: Double

    /// 圆环的粗细。
    private static let lineWidth: CGFloat = 4.6

    var body: some View {
        let style = StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round)
        ZStack {
            ProfileRingArc(start: 0, end: 1, lineWidth: Self.lineWidth)
                .stroke(Color.primary.opacity(0.14), style: style)
                .opacity(over > 0 ? 0 : 1)
            ProfileRingArc(start: 0, end: 1, lineWidth: Self.lineWidth)
                .stroke(Color(.ledgerRed).opacity(BudgetInkStyle.overTrackOpacity), style: style)
                .opacity(over > 0 ? 1 : 0)
            ProfileRingArc(start: 1 - left, end: 1, lineWidth: Self.lineWidth)
                .stroke(Color.primary, style: style)
            // 只超了一点点也要看得见一个红点
            ProfileRingArc(start: 0, end: over > 0 ? max(over, 0.012) : 0, lineWidth: Self.lineWidth)
                .stroke(Color(.ledgerRed), style: style)
        }
        .padding(0.5)
        .frame(width: ProfileToolIconStyle.size, height: ProfileToolIconStyle.size)
    }
}

// MARK: - 账单

/// 账单的一张纸：右上角折一角，纸上写着几月。
struct ProfileBillSheet: View {
    @Environment(\.locale) private var locale

    /// 几月，1 到 12。
    let month: Int

    var body: some View {
        ZStack {
            ProfileBillSheetShape(includesFold: false)
                .fill(Color(.paperBackground))
            ProfileBillSheetShape(includesFold: true)
                .stroke(Color.primary, style: ProfileToolIconStyle.stroke())
            Text(month.formatted(.number.locale(locale)))
                .font(.system(size: 10.5, weight: .bold, design: .serif))
                .foregroundStyle(.primary)
                .fixedSize()
                .offset(y: 3.4)
        }
        .frame(width: ProfileToolIconStyle.size, height: ProfileToolIconStyle.size)
    }
}

/// 账单那张纸的轮廓。
private struct ProfileBillSheetShape: Shape {
    /// 要不要画右上角折起来的那一道。
    let includesFold: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 7.2, y: 2.2))
        path.addLine(to: CGPoint(x: 15.6, y: 2.2))
        path.addLine(to: CGPoint(x: 22, y: 8.6))
        path.addLine(to: CGPoint(x: 22, y: 22.3))
        path.addQuadCurve(to: CGPoint(x: 19.5, y: 24.8), control: CGPoint(x: 22, y: 24.8))
        path.addLine(to: CGPoint(x: 7.2, y: 24.8))
        path.addQuadCurve(to: CGPoint(x: 4.7, y: 22.3), control: CGPoint(x: 4.7, y: 24.8))
        path.addLine(to: CGPoint(x: 4.7, y: 4.7))
        path.addQuadCurve(to: CGPoint(x: 7.2, y: 2.2), control: CGPoint(x: 4.7, y: 2.2))
        path.closeSubpath()
        guard includesFold else { return path }
        path.move(to: CGPoint(x: 15.4, y: 2.6))
        path.addLine(to: CGPoint(x: 15.4, y: 7))
        path.addQuadCurve(to: CGPoint(x: 17.2, y: 8.8), control: CGPoint(x: 15.4, y: 8.8))
        path.addLine(to: CGPoint(x: 21.6, y: 8.8))
        return path
    }
}

// MARK: - 订阅

/// 订阅的一小叠票据卡，是订阅页顶上那叠卡的缩小版；刚扣过费时展开一点，最前面那张签一笔红勾。
struct ProfileTicketFan: View {
    /// 展开了多少，0 是平时收着的样子，1 是展开。
    let spread: Double

    /// 红勾写了多少，0 到 1。
    let tick: CGFloat

    /// 红勾的不透明度；看过以后整笔淡掉。
    let tickOpacity: Double

    /// 一张卡收着和展开时的样子。
    private struct Pose {
        /// 转了几度。
        let angle: Swing
        /// 往右挪多少。
        let x: Swing
        /// 往下挪多少。
        let y: Swing
        /// 边线有多深。
        let opacity: Double
    }

    /// 收着时和展开时各是多少。
    private struct Swing {
        let closed: Double
        let open: Double

        /// 展开到一半时是多少；弹簧过头时照样往外算。
        func value(at spread: Double) -> Double { closed + (open - closed) * spread }
    }

    /// 从最后面到最前面三张。
    private static let poses = [
        Pose(angle: Swing(closed: 22, open: 31), x: Swing(closed: 3, open: 3.7), y: Swing(closed: 0.9, open: 1.2), opacity: 0.42),
        Pose(angle: Swing(closed: 11, open: 14), x: Swing(closed: 1.6, open: 1.9), y: Swing(closed: 0.3, open: 0.2), opacity: 0.68),
        Pose(angle: Swing(closed: 0, open: -4), x: Swing(closed: 0, open: 0), y: Swing(closed: 0, open: -0.7), opacity: 1)
    ]

    /// 绕着卡片底边转，像捏着一叠票。
    private static let pivot = UnitPoint(x: 9.8 / 27, y: 23 / 27)

    var body: some View {
        ZStack {
            ForEach(Self.poses.indices, id: \.self) { index in
                let pose = Self.poses[index]
                card(opacity: pose.opacity, isFront: index == Self.poses.count - 1)
                    .rotationEffect(.degrees(pose.angle.value(at: spread)), anchor: Self.pivot)
                    .offset(x: pose.x.value(at: spread), y: pose.y.value(at: spread))
            }
            HandDrawnTick(progress: tick, halo: .init(width: 1.2, color: Color(.paperBackground)))
                .frame(width: 16.5)
                .opacity(tickOpacity)
                .offset(x: 2.2, y: 5.1)
        }
        .frame(width: ProfileToolIconStyle.size, height: ProfileToolIconStyle.size)
    }

    /// 一张卡：先铺纸色盖住后面的线，再描边；最前面那张带一道撕票的虚线。
    private func card(opacity: Double, isFront: Bool) -> some View {
        let outline = ProfileTicketOutline()
        return ZStack {
            outline.fill(Color(.paperBackground))
            outline.stroke(Color(.paperBackground), style: ProfileToolIconStyle.stroke())
            outline.stroke(Color.primary.opacity(opacity), style: ProfileToolIconStyle.stroke(isFront ? 1.7 : 1.5))
            if isFront {
                ProfileTicketPerforation()
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: 1.35, lineCap: .round, dash: [1.2, 1.77]))
            }
        }
    }
}

/// 一张小票据卡的边。
private struct ProfileTicketOutline: Shape {
    func path(in rect: CGRect) -> Path {
        Path(
            roundedRect: CGRect(x: 3.6, y: 5, width: 12.4, height: 17.6),
            cornerRadius: 2.6,
            style: .continuous
        )
    }
}

/// 小票据卡上撕票的那道虚线。
private struct ProfileTicketPerforation: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 6.3, y: 16.4))
        path.addLine(to: CGPoint(x: 13.4, y: 16.4))
        return path
    }
}

// MARK: - 周期记账

/// 周期记账的两个箭头；有没看过的自动记账时，中间一笔红勾。
struct ProfileRecurringLoop: View {
    /// 转了几圈；转半圈后和原来一模一样。
    let turns: Double

    /// 红勾写了多少，0 到 1。
    let tick: CGFloat

    /// 红勾的不透明度；看过以后整笔淡掉。
    let tickOpacity: Double

    var body: some View {
        ZStack {
            ProfileLoopShape()
                .stroke(Color.primary, style: ProfileToolIconStyle.stroke(1.75))
                .rotationEffect(.degrees(turns * 360))
            HandDrawnTick(progress: tick)
                .frame(width: 14)
                .opacity(tickOpacity)
        }
        .frame(width: ProfileToolIconStyle.size, height: ProfileToolIconStyle.size)
    }
}

/// 首尾相接的两个箭头，转 180° 和自己重合。
private struct ProfileLoopShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        // 上面那支，箭头朝右
        path.move(to: CGPoint(x: 2.7, y: 12.9))
        path.addLine(to: CGPoint(x: 2.7, y: 10.4))
        path.addQuadCurve(to: CGPoint(x: 7.8, y: 5.3), control: CGPoint(x: 2.7, y: 5.3))
        path.addLine(to: CGPoint(x: 23.4, y: 5.3))
        path.move(to: CGPoint(x: 20.5, y: 2.2))
        path.addLine(to: CGPoint(x: 23.7, y: 5.3))
        path.addLine(to: CGPoint(x: 20.5, y: 8.4))
        // 下面那支，箭头朝左
        path.move(to: CGPoint(x: 24.3, y: 14.1))
        path.addLine(to: CGPoint(x: 24.3, y: 16.6))
        path.addQuadCurve(to: CGPoint(x: 19.2, y: 21.7), control: CGPoint(x: 24.3, y: 21.7))
        path.addLine(to: CGPoint(x: 3.6, y: 21.7))
        path.move(to: CGPoint(x: 6.5, y: 18.6))
        path.addLine(to: CGPoint(x: 3.3, y: 21.7))
        path.addLine(to: CGPoint(x: 6.5, y: 24.8))
        return path
    }
}

// MARK: - 同步

/// 「数据与同步」的云：开着同步时云里打勾，没开时划一道斜线，不再另外写字。
///
/// 勾是墨色的，表示「好了」；红勾只留给扣了钱的。刚打开同步、回到「我的」时，这笔勾写出来一次。
struct ProfileSyncCloud: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 是否开着同步。
    let isOn: Bool

    /// 「我的」页是否露在外面；没露出来时先不动，等回来再写。
    let isVisible: Bool

    /// 现在画的是不是开着的样子；为 `nil` 时还没画过，直接照 `isOn` 画。
    @State private var drawnOn: Bool?

    /// 墨色的勾写了多少。
    @State private var tick: CGFloat = 1

    /// 状态变了，或回到这一页。
    private struct Trigger: Equatable {
        let isOn: Bool
        let isVisible: Bool
    }

    var body: some View {
        let showsOn = drawnOn ?? isOn
        ZStack {
            ZStack {
                Image(systemName: "icloud")
                HandDrawnTick(progress: tick, color: .primary)
                    .frame(width: 9.5)
                    .offset(y: 1.6)
            }
            .opacity(showsOn ? 1 : 0)
            Image(systemName: "icloud.slash")
                .opacity(showsOn ? 0 : 1)
        }
        .task(id: Trigger(isOn: isOn, isVisible: isVisible)) { await follow() }
    }

    /// 露出来以后跟上现在的状态。
    private func follow() async {
        guard isVisible else { return }
        guard let drawnOn, drawnOn != isOn else {
            self.drawnOn = isOn
            tick = 1
            return
        }
        guard !reduceMotion else {
            tick = 1
            withAnimation(.easeInOut(duration: 0.2)) { self.drawnOn = isOn }
            return
        }
        guard (try? await Task.sleep(for: .milliseconds(420))) != nil else { return }
        if isOn { tick = 0 }
        withAnimation(.easeInOut(duration: 0.26)) { self.drawnOn = isOn }
        guard isOn else { return }
        // 中途离开也要把勾补完，不能停在空的云上
        defer { if tick < 1 { tick = 1 } }
        guard (try? await Task.sleep(for: .milliseconds(230))) != nil else { return }
        withAnimation(.easeInOut(duration: 0.38)) { tick = 1 }
        guard (try? await Task.sleep(for: .milliseconds(290))) != nil else { return }
        AppHaptics.play(.tap)
    }
}

#Preview {
    HStack(spacing: 24) {
        ProfileBillSheet(month: 12)
        ProfileBudgetRing(left: 0.33, over: 0)
        ProfileBudgetRing(left: 0, over: 0.2)
        ProfileTicketFan(spread: 0, tick: 0, tickOpacity: 1)
        ProfileTicketFan(spread: 1, tick: 1, tickOpacity: 1)
        ProfileRecurringLoop(turns: 0, tick: 1, tickOpacity: 1)
        ProfileSyncCloud(isOn: true, isVisible: true)
    }
    .padding(40)
    .paperPage()
}
