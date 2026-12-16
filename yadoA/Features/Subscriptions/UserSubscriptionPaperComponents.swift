import SwiftUI

/// 竖版穿孔票据轮廓：供概览顶部扇形卡叠使用，左右两侧在分隔线高度各切一个半圆缺口。
struct PerforatedVerticalTicketShape: Shape {
    /// 穿孔线所在高度占整张票据高度的比例（0...1）。
    var dividerRatio: CGFloat = 0.62

    /// 左右穿孔半圆半径。
    var notchRadius: CGFloat = 7

    /// 四角圆角半径。
    var cornerRadius: CGFloat = 20

    func path(in rect: CGRect) -> Path {
        let r = min(cornerRadius, min(rect.width, rect.height) / 2)
        let notchY = rect.minY + min(max(rect.height * dividerRatio, r + notchRadius + 6), rect.height - r - notchRadius - 6)
        let nr = notchRadius

        var path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )

        // 右边至右穿孔上沿
        path.addLine(to: CGPoint(x: rect.maxX, y: notchY - nr))
        path.addArc(
            center: CGPoint(x: rect.maxX, y: notchY),
            radius: nr,
            startAngle: .degrees(-90),
            endAngle: .degrees(90),
            clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.maxY - r),
            radius: r,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )

        // 下边与左下圆角
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.maxY - r),
            radius: r,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )

        // 左边至左穿孔下沿
        path.addLine(to: CGPoint(x: rect.minX, y: notchY + nr))
        path.addArc(
            center: CGPoint(x: rect.minX, y: notchY),
            radius: nr,
            startAngle: .degrees(90),
            endAngle: .degrees(-90),
            clockwise: true
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

/// 45 度斜纹阴影图案：用来绘制三态进度条和图例里的「待扣」部分，不靠彩色就能与实心「已扣」区分。
struct SubscriptionDiagonalHatchShape: Shape {
    /// 相邻斜线之间的间距。
    var spacing: CGFloat = 5.5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step = max(spacing, 2)
        var x = rect.minX - rect.height
        while x < rect.maxX + rect.height {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += step
        }
        return path
    }
}

/// 手绘双圈「已扣」印章：略微倾斜盖在票据穿孔线左侧，写出「已扣」与 `MM.dd` 扣费日。
struct SubscriptionPaidStamp: View {
    /// 印章标题，例如「已扣」。
    let title: String

    /// 短日期文本，例如 `12.01`。
    let dateText: String

    /// 笔迹种子。
    var seed: UInt64 = 19

    var body: some View {
        ZStack {
            HandDrawnStampRing(seed: seed)
                .stroke(Color(.ledgerRed).opacity(0.62), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
            Circle()
                .inset(by: 3.5)
                .stroke(
                    Color(.ledgerRed).opacity(0.42),
                    style: StrokeStyle(lineWidth: 0.75, lineCap: .round, dash: [2.5, 1.8])
                )
            VStack(spacing: 0) {
                Text(title)
                    .font(.system(size: 10, weight: .bold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(verbatim: dateText)
                    .font(.system(size: 7.5, weight: .medium, design: .serif).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(Color(.ledgerRed).opacity(0.78))
            .padding(.horizontal, 3)
        }
        .frame(width: 44, height: 44)
        .rotationEffect(.degrees(-11))
        .accessibilityHidden(true)
    }
}

/// 印章外圈：带轻微手画抖动的闭合圆环。
private struct HandDrawnStampRing: Shape {
    /// 笔迹种子。
    var seed: UInt64

    func path(in rect: CGRect) -> Path {
        var jitter = HandDrawnJitter(seed: seed)
        let pointCount = 12
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let rx = rect.width / 2 - 1
        let ry = rect.height / 2 - 1

        var points: [CGPoint] = []
        for index in 0..<pointCount {
            let angle = CGFloat(index) / CGFloat(pointCount) * 2 * .pi
            let reach = 1 + jitter.next() * 0.035
            points.append(
                CGPoint(
                    x: center.x + cos(angle) * rx * reach,
                    y: center.y + sin(angle) * ry * reach
                )
            )
        }

        func middle(_ index: Int) -> CGPoint {
            let current = points[index % pointCount]
            let next = points[(index + 1) % pointCount]
            return CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2)
        }

        var path = Path()
        path.move(to: middle(pointCount - 1))
        for index in 0..<pointCount {
            path.addQuadCurve(to: middle(index), control: points[index])
        }
        path.closeSubpath()
        return path
    }
}

/// 穿孔票据上的状态表现：概览行与月历行统一映射到这一组视觉元素。
enum SubscriptionTicketVisualStatus: Equatable {
    /// 今天扣费（红框 + 红底胶囊）。
    case dueToday(label: String)

    /// 待扣或试用（浅墨胶囊）。
    case pill(label: String)

    /// 已扣（手绘双圈红章 + 短日期）。
    case paidStamp(title: String, dateText: String)

    /// 无附加标记。
    case plain

    /// 是否需要把整张票据描成浅账本红边框。
    var highlightsToday: Bool {
        if case .dueToday = self { return true }
        return false
    }

    /// 供无障碍合并播报的状态文字。
    var spokenText: String? {
        switch self {
        case let .dueToday(label), let .pill(label):
            label
        case let .paidStamp(title, dateText):
            "\(title) \(dateText)"
        case .plain:
            nil
        }
    }
}

/// 概览「全部订阅」和月历「选中日 / 当月明细」共用的横版穿孔手账票据。
///
/// 刚新增的订阅（`isNewlyAdded`）和首页新记一笔一样：整张短暂标成账本红，图标位置写出一笔对勾，随后褪回原样。
struct SubscriptionTicketCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 笔迹种子。
    let seed: UInt64

    /// 订阅名称。
    let title: String

    /// 分类图标。
    let symbolName: String

    /// 副行说明文字。
    let subtitle: String

    /// 右侧副券主货币金额。
    let primaryAmountText: String

    /// 右侧副券外币原价小字；主货币订阅为 `nil`。
    let secondaryAmountText: String?

    /// 状态胶囊或已扣圆章。
    let status: SubscriptionTicketVisualStatus

    /// 是否打开了自动记账。
    let hasAutoBookkeeping: Bool

    /// 是否为已取消或已到期（整张票面变淡）。
    var isInactive = false

    /// 是不是刚新增、要标红写对勾的订阅；变成 `true` 时从头播放一次。
    var isNewlyAdded = false

    /// 右侧金额副券宽度。
    private let stubWidth: CGFloat = 108

    /// 新增提示里图标位置那笔对勾的书写进度。
    @State private var tickProgress: CGFloat = 0

    /// 新增提示是否已经褪回原样。
    @State private var hasSettled = false

    /// 当前是否处于「刚加上」的标红状态。
    private var isAddedMarked: Bool {
        isNewlyAdded && !hasSettled
    }

    /// 标题和主货币金额的颜色：刚加上时、今天扣的用账本红。
    private var emphasisColor: Color {
        isAddedMarked || status.highlightsToday ? Color(.ledgerRed) : Color.primary
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                accessibilityLayout
            } else {
                standardTicketLayout
            }
        }
        .opacity(isInactive ? 0.55 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .task(id: isNewlyAdded) {
            await playAddedMark()
        }
    }

    /// 刚加上的提示，节奏和首页新记一笔一致：等列表把这一行插好 → 写出对勾 → 停一会 → 褪回原样。
    ///
    /// 颜色渐变不涉及位移，减弱动态效果时同样保留，只是对勾直接写完、褪色更短。
    private func playAddedMark() async {
        hasSettled = false
        tickProgress = 0
        guard isNewlyAdded else { return }
        do {
            try await Task.sleep(for: .milliseconds(300))
            if reduceMotion {
                tickProgress = 1
            } else {
                withAnimation(.easeInOut(duration: 0.4)) { tickProgress = 1 }
            }
            try await Task.sleep(for: .milliseconds(1100))
            withAnimation(.easeInOut(duration: reduceMotion ? 0.6 : 1.2)) {
                hasSettled = true
            }
        } catch {
            // 行被回收时直接结束，状态随视图一起丢弃
        }
    }

    /// 常规字号下的左右穿孔票据布局。
    private var standardTicketLayout: some View {
        let shape = HandDrawnTicket(stubWidth: stubWidth, seed: seed)
        let borderColor = isAddedMarked || status.highlightsToday
            ? Color(.ledgerRed).opacity(isAddedMarked ? 0.75 : 0.55)
            : Color.primary.opacity(0.3)

        return HStack(spacing: 0) {
            HStack(spacing: 12) {
                iconBadge

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.body.weight(.medium))
                            .foregroundStyle(isAddedMarked ? Color(.ledgerRed) : Color.primary)
                            .lineLimit(1)

                        if hasAutoBookkeeping {
                            Image(systemName: "repeat")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }

                        statusPillView
                    }

                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if case let .paidStamp(stampTitle, dateText) = status {
                    SubscriptionPaidStamp(title: stampTitle, dateText: dateText, seed: seed)
                        .padding(.trailing, 2)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 12)

            // 上下穿孔之间的竖向撕票虚线
            HandDrawnRule(seed: seed &+ 1, axis: .vertical)
                .stroke(
                    status.highlightsToday ? Color(.ledgerRed).opacity(0.38) : Color.primary.opacity(0.2),
                    style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3.5, 3.5])
                )
                .frame(width: 3)
                .padding(.vertical, 9)
                .accessibilityHidden(true)

            VStack(alignment: .trailing, spacing: 3) {
                Text(primaryAmountText)
                    .font(.system(.body, design: .serif, weight: .medium).monospacedDigit())
                    .foregroundStyle(emphasisColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)

                if let secondaryAmountText {
                    Text(verbatim: secondaryAmountText)
                        .font(.system(.caption, design: .serif).monospacedDigit())
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(width: stubWidth, alignment: .trailing)
        }
        .frame(minHeight: 68)
        .background {
            // 和其他手绘框一样直接画在纸上，不铺白底
            shape.stroke(
                borderColor,
                style: StrokeStyle(
                    lineWidth: isAddedMarked || status.highlightsToday ? 1.35 : 1.1,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
        }
    }

    /// 辅助功能超大字号下改为上下堆叠手绘方框，保证名称和金额都能完整显示。
    private var accessibilityLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(isAddedMarked ? Color(.ledgerRed) : Color.primary)
                statusPillView
            }
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(primaryAmountText)
                    .font(.system(.title3, design: .serif, weight: .medium).monospacedDigit())
                    .foregroundStyle(emphasisColor)
                if let secondaryAmountText {
                    Text(verbatim: secondaryAmountText)
                        .font(.system(.subheadline, design: .serif).monospacedDigit())
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            HandDrawnBox(cornerRadius: 16, seed: seed)
                .stroke(
                    isAddedMarked || status.highlightsToday ? Color(.ledgerRed).opacity(0.6) : Color.primary.opacity(0.3),
                    style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
                )
        }
    }

    /// 查到服务的真实 App 图标时显示图标，否则是与周期记账、分类排行一致的手绘墨点底分类图标。
    ///
    /// 刚加上时图标让位给一笔账本红对勾，垫在淡红墨点上；褪色时再交还给图标。
    private var iconBadge: some View {
        ZStack {
            SubscriptionServiceIcon(name: title, size: 36) {
                Image(systemName: symbolName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 36, height: 36)
                    .background(Color.accentColor.opacity(0.08), in: HandDrawnBlob(seed: seed))
            }
            .opacity(isAddedMarked ? 0 : 1)

            HandDrawnTick(progress: tickProgress)
                .frame(width: 22)
                .frame(width: 36, height: 36)
                .background(Color(.ledgerRed).opacity(0.12), in: HandDrawnBlob(seed: seed))
                .opacity(isAddedMarked ? 1 : 0)
                .accessibilityHidden(true)
        }
    }

    /// 标题右侧的短胶囊标签；印章在常规布局单独盖章，辅助字号下退化为浅红胶囊。
    @ViewBuilder
    private var statusPillView: some View {
        switch status {
        case let .dueToday(label):
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color(.ledgerRed))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color(.ledgerRed).opacity(0.12), in: Capsule())
                .fixedSize()
        case let .pill(label):
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.07), in: Capsule())
                .fixedSize()
        case let .paidStamp(stampTitle, _) where dynamicTypeSize.isAccessibilitySize:
            Text(stampTitle)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color(.ledgerRed))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color(.ledgerRed).opacity(0.1), in: Capsule())
        case .paidStamp, .plain:
            EmptyView()
        }
    }

    /// 合并播报标题、状态、金额、外币原价、副行说明与自动记账。
    private var accessibilitySummary: String {
        var parts: [String] = [title]
        if let spokenStatus = status.spokenText {
            parts.append(spokenStatus)
        }
        parts.append(primaryAmountText)
        if let secondaryAmountText {
            parts.append(secondaryAmountText)
        }
        parts.append(subtitle)
        if hasAutoBookkeeping {
            parts.append(AccountLocalization.string("subscription.row.auto_bookkeeping", locale: locale))
        }
        return parts.joined(separator: "，")
    }
}

/// 订阅页、详情页共用的分节标题：衬线标题加手绘重线，右侧可附笔数或小计；与首页、分类管理一致。
struct SubscriptionSectionHeader: View {
    /// 标题。
    let title: String

    /// 右侧的小字；没有时为 `nil`。
    let trailing: String?

    /// 重线的笔迹种子。
    let seed: UInt64

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(.headline, design: .serif))
                .foregroundStyle(Color.primary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.system(.subheadline, design: .serif).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .ledgerHeadingRule(seed: seed)
    }
}

/// 自然月实际扣费三态汇总框（概览与月历共用）：手绘墨线外框、总额大字、已扣 / 今天扣 / 待扣分段条与三列明细。
struct SubscriptionMonthThreeStateCard<HeaderAccessory: View>: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 月度三态汇总数据。
    let summary: UserSubscriptionMonthSummaryPresentation

    /// 卡片顶部的标题说明，例如「12月 · 本月实扣」。
    let title: String

    /// 方框笔迹种子。
    var seed: UInt64 = 29

    /// 顶部右侧附加视图（例如笔数说明）。
    @ViewBuilder var headerAccessory: HeaderAccessory

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                headerAccessory
            }

            Text(summary.totalAmount.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode))
                .font(.system(.title, design: .serif, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .contentTransition(.numericText())
                .accessibilityIdentifier("subscription-month-total")

            threeStateBar

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    legendColumns
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        legendColumns
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        legendColumns
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(.paperSurface))
            HandDrawnBox(cornerRadius: 22, seed: seed)
                .stroke(
                    Color.primary.opacity(0.82),
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
                )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("subscription-month-card")
    }

    /// 三态分段条：实心墨色「已扣」、账本红「今天扣」（为 0 时自动收起）、45° 斜纹「待扣」。
    private var threeStateBar: some View {
        GeometryReader { proxy in
            let availableWidth = proxy.size.width
            let total = NSDecimalNumber(decimal: summary.totalAmount).doubleValue
            let paid = max(0, NSDecimalNumber(decimal: summary.paidAmount).doubleValue)
            let dueToday = max(0, NSDecimalNumber(decimal: summary.dueTodayAmount).doubleValue)
            let pending = max(0, NSDecimalNumber(decimal: summary.pendingAmount).doubleValue)

            if total <= 0 {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
            } else {
                let activeSegments = (paid > 0 ? 1 : 0) + (dueToday > 0 ? 1 : 0) + (pending > 0 ? 1 : 0)
                let gap: CGFloat = 4
                let usableWidth = max(0, availableWidth - CGFloat(max(0, activeSegments - 1)) * gap)

                HStack(spacing: gap) {
                    if paid > 0 {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.primary.opacity(0.78))
                            .frame(width: max(6, usableWidth * CGFloat(paid / total)))
                    }
                    if dueToday > 0 {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color(.ledgerRed))
                            .frame(width: max(6, usableWidth * CGFloat(dueToday / total)))
                    }
                    if pending > 0 {
                        SubscriptionHatchedSegment()
                            .frame(width: max(6, usableWidth * CGFloat(pending / total)))
                    }
                }
            }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }

    /// 已扣 / 今天扣 / 待扣三列数字。
    @ViewBuilder
    private var legendColumns: some View {
        stateColumn(
            state: .paid,
            amount: summary.paidAmount,
            count: summary.paidCount,
            identifier: "subscription-month-paid"
        )
        stateColumn(
            state: .dueToday,
            amount: summary.dueTodayAmount,
            count: summary.dueTodayCount,
            identifier: "subscription-month-due-today"
        )
        stateColumn(
            state: .pending,
            amount: summary.pendingAmount,
            count: summary.pendingCount,
            identifier: "subscription-month-pending"
        )
    }

    /// 单列状态图例与金额。
    private func stateColumn(
        state: UserSubscriptionChargeState,
        amount: Decimal,
        count: Int,
        identifier: String
    ) -> some View {
        let label = AccountLocalization.string(state.titleKey, locale: locale)
        let formattedAmount = amount.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode)
        let countText = String(
            format: AccountLocalization.string("subscription.month.count", locale: locale),
            locale: locale,
            count
        )

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                swatch(for: state)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(state == .dueToday && count > 0 ? Color(.ledgerRed) : Color.secondary)
                    .lineLimit(1)
            }
            Text(formattedAmount)
                .font(.system(.subheadline, design: .serif, weight: .medium).monospacedDigit())
                .foregroundStyle(state == .dueToday && count > 0 ? Color(.ledgerRed) : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(countText)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label)，\(formattedAmount)，\(countText)")
        .accessibilityIdentifier(identifier)
    }

    /// 与进度条纹理一一对应的图例色块。
    @ViewBuilder
    private func swatch(for state: UserSubscriptionChargeState) -> some View {
        switch state {
        case .paid:
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(Color.primary.opacity(0.78))
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
        case .dueToday:
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(Color(.ledgerRed))
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
        case .pending:
            SubscriptionHatchedSegment(cornerRadius: 2.5, hatchSpacing: 3.5)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
        }
    }
}

/// 铺满 45° 斜纹的圆角条块。
private struct SubscriptionHatchedSegment: View {
    var cornerRadius: CGFloat = 4
    var hatchSpacing: CGFloat = 5.5

    var body: some View {
        let clip = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        clip
            .fill(Color.primary.opacity(0.04))
            .overlay {
                SubscriptionDiagonalHatchShape(spacing: hatchSpacing)
                    .stroke(Color.primary.opacity(0.36), lineWidth: 1)
                    .clipShape(clip)
            }
            .overlay {
                clip.stroke(Color.primary.opacity(0.24), lineWidth: 0.8)
            }
    }
}
