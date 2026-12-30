import SwiftUI

/// 概览顶部的「即将扣费」扇形票据卡叠与手绘时间刻度尺。
///
/// 支持左右横向滑动（`HorizontalScrubGesture` 不与列表纵向滚动冲突）、点选背景扇页、点刻度尺与无障碍上下调节。
/// 窄分屏下舞台按可用宽度等比收小，辅助功能超大字号下自动退化为不重叠的单张竖票。
///
/// 选中的卡片按卡片本身记，不按第几张记：前面插进一张时，正看着的那张不会悄悄换成别的。
/// 刚新增的订阅由订阅页指定 `droppingItemID`，那张卡从上面落进卡叠；落定后 `markedItemID` 让它描一圈账本红、写一笔对勾，
/// 今天扣费的那张也用它。进页面时卡叠从收成一摞展开（`hasOpened`），接着「我的」页那个小卡叠图标的动作。
struct UserSubscriptionUpcomingFanView: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 按时间排好序的近期扣费卡片（调用方保证非空）。
    let items: [UserSubscriptionUpcomingItem]

    /// 当前聚焦的卡片；为 `nil` 时是第一张。
    @Binding var selection: UserSubscriptionUpcomingSelection?

    /// 从上面落进卡叠的那张卡片（刚新增的订阅）；其余卡片出现时只淡入。
    var droppingItemID: String? = nil

    /// 落定后描红、写对勾的那张卡片。
    var markedItemID: String? = nil

    /// 订阅页正在把新卡插进来：期间换卡不再震，落定时由订阅页轻震一下。
    var isRevealing = false

    /// 是否已经展开过；为 `false` 时先收成一摞，等推入的转场走得差不多再展开，展开后改成 `true`。默认不演，直接是展开的。
    var hasOpened: Binding<Bool> = .constant(true)

    /// 点击当前聚焦卡片时打开对应订阅的详情页。
    let onOpenSubscription: (UUID) -> Void

    /// 容器当前可用宽度，供窄屏等比缩放舞台。
    @State private var availableWidth: CGFloat = 340

    /// 横向滑动开始时的手指横坐标与起始下标。
    @State private var scrubStartX: CGFloat?
    @State private var scrubStartIndex: Int?

    /// 落定后那笔对勾的书写进度。
    @State private var markTickProgress: CGFloat = 0

    /// 已经放下来的那张新卡：订阅页设好 `droppingItemID` 后，那张卡先停在上方、透明，卡叠自己用弹簧把它放下来。
    @State private var landedDropID: String?

    /// 正在展开时展开了多少，0 是收成一摞；展开过以后不再看它。
    @State private var openProgress: Double = 0

    /// 舞台基准设计宽度与单张竖票尺寸。
    private static let stageDesignWidth: CGFloat = 316
    private static let cardSize = CGSize(width: 186, height: 222)
    private static let scrubPointsPerCard: CGFloat = 34

    var body: some View {
        let clampedIndex = UserSubscriptionListPresentation.upcomingIndex(for: selection, in: items)
        let current = items[clampedIndex]
        let ticks = UserSubscriptionListPresentation.rulerTicks(
            items: items,
            selectedIndex: clampedIndex,
            locale: locale,
            calendar: calendar
        )

        VStack(alignment: .leading, spacing: 14) {
            header(current: current, index: clampedIndex)

            if dynamicTypeSize.isAccessibilitySize {
                accessibilityCard(current)
            } else {
                fanStage(clampedIndex: clampedIndex)
            }

            timelineRuler(ticks: ticks, clampedIndex: clampedIndex)
        }
        .padding(.vertical, 6)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if width > 0 {
                availableWidth = width
            }
        }
        .gesture(
            HorizontalScrubGesture(
                onChanged: { location in
                    handleScrubChanged(x: location.x, currentIndex: clampedIndex)
                },
                onEnded: {
                    scrubStartX = nil
                    scrubStartIndex = nil
                }
            )
        )
        // 换到另一张卡时轻震；插新卡时卡叠自己挪动，不震，落定那一下由订阅页震
        .appHaptic(
            .selection,
            trigger: SelectionHapticKey(itemID: current.id, isRevealing: isRevealing)
        ) { old, new in
            !old.isRevealing && !new.isRevealing && old.itemID != new.itemID
        }
        .task(id: markedItemID) {
            await writeMarkTick()
        }
        .task(id: droppingItemID) {
            await dropIn()
        }
        .task { await openIfNeeded() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("subscription-upcoming-fan")
    }

    // MARK: - 顶部倒计时与翻页器

    /// 左边写「6 天后 / 今天扣」和具体日期渠道，右边放轻量页码与前后翻页按钮。
    private func header(current: UserSubscriptionUpcomingItem, index: Int) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(current.countdownTitle)
                    .font(.system(.title2, design: .serif, weight: .semibold).monospacedDigit())
                    .foregroundStyle(current.daysUntil == 0 ? Color(.ledgerRed) : Color.primary)
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("subscription-upcoming-countdown")

                Text(current.headerSubtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if items.count > 1 {
                HStack(spacing: 2) {
                    stepButton(
                        symbol: "chevron.left",
                        labelKey: "subscription.upcoming.previous",
                        identifier: "subscription-upcoming-previous",
                        isEnabled: index > 0
                    ) {
                        select(index - 1)
                    }

                    Text("\( (index + 1).formatted(.number.locale(locale)) )/\( items.count.formatted(.number.locale(locale)) )")
                        .font(.system(.caption, design: .serif).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 32)

                    stepButton(
                        symbol: "chevron.right",
                        labelKey: "subscription.upcoming.next",
                        identifier: "subscription-upcoming-next",
                        isEnabled: index < items.count - 1
                    ) {
                        select(index + 1)
                    }
                }
            }
        }
    }

    /// 前后切换一张近期扣费卡片的小按钮，保留 44pt 触控高。
    ///
    /// - Parameters:
    ///   - symbol: SF Symbol 名称。
    ///   - labelKey: 读屏名称的本地化键。
    ///   - identifier: 自动化标识，同时是会员功能演示里“手指”点它用的目标。
    ///   - isEnabled: 是否还能往这个方向翻。
    ///   - action: 点按后翻页。
    private func stepButton(
        symbol: String,
        labelKey: String,
        identifier: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .frame(width: 34, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isEnabled ? Color.primary : Color.secondary.opacity(0.32))
        .disabled(!isEnabled)
        .featureDemoTapTarget(identifier)
        .accessibilityLabel(AccountLocalization.string(labelKey, locale: locale))
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 扇形竖票舞台

    /// 最多同时画出中心卡左右各两张背景扇页；窄容器下整体等比缩小。
    ///
    /// 卡片按卡片本身标识：插进新卡时旁边的卡片滑开让位，而不是原地换内容。
    private func fanStage(clampedIndex: Int) -> some View {
        let scale = min(1, max(0.72, availableWidth / Self.stageDesignWidth))
        let spread: Double = hasOpened.wrappedValue ? 1 : openProgress
        let visibleRange = max(0, clampedIndex - 2)...min(items.count - 1, clampedIndex + 2)
        // 先画两侧远端扇页，最后画正中焦点卡片，保证层级正确。
        let orderedIndices = Array(visibleRange).sorted {
            abs($0 - clampedIndex) > abs($1 - clampedIndex)
        }

        return ZStack {
            ForEach(orderedIndices.map { FanSlot(index: $0, item: items[$0]) }) { slot in
                let index = slot.index
                let item = slot.item
                let relative = index - clampedIndex
                let isCenter = relative == 0

                Button {
                    if isCenter {
                        onOpenSubscription(item.subscriptionID)
                    } else {
                        select(index)
                    }
                } label: {
                    verticalTicketCard(item: item, isCenter: isCenter, isMarked: isCenter && item.id == markedItemID)
                }
                .buttonStyle(.plain)
                .scaleEffect(1 - Double(abs(relative)) * 0.065 * spread)
                .rotationEffect(.degrees(Double(relative) * 7.5 * spread), anchor: .bottom)
                .offset(
                    x: Double(relative) * 38 * spread,
                    y: Double(abs(relative)) * 8 * spread
                )
                .modifier(UpcomingCardDropModifier(progress: dropProgress(for: item)))
                .zIndex(Double(10 - abs(relative)))
                .transition(cardTransition(for: item))
                .accessibilityHidden(!isCenter)
                .accessibilityIdentifier(isCenter ? "subscription-upcoming-active-card" : "subscription-upcoming-bg-\(index)")
            }
        }
        .frame(width: Self.stageDesignWidth, height: Self.cardSize.height + 20)
        .scaleEffect(scale)
        .frame(maxWidth: .infinity)
        .frame(height: (Self.cardSize.height + 20) * scale)
        .animation(reduceMotion ? nil : .snappy(duration: 0.26), value: clampedIndex)
        // 卡叠在列表的一行里，订阅页传进来的新卡片列表会被列表直接套上、不带动画；
        // 插新卡时页码常常不变（新卡正好排在原来那张的位置），上面那条不触发，旁边的卡会一帧跳开。这里按卡片列表自己带动画
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: items.map(\.id))
    }

    /// 单张竖版穿孔手账票据。
    ///
    /// - Parameters:
    ///   - item: 卡片内容。
    ///   - isCenter: 是不是正中的焦点卡片。
    ///   - isMarked: 是不是刚插进来、正描红写对勾的那张。
    private func verticalTicketCard(item: UserSubscriptionUpcomingItem, isCenter: Bool, isMarked: Bool) -> some View {
        let isToday = item.daysUntil == 0
        let shape = PerforatedVerticalTicketShape(dividerRatio: 0.60)
        let borderColor: Color = if isMarked {
            Color(.ledgerRed).opacity(0.85)
        } else if isCenter && isToday {
            Color(.ledgerRed).opacity(0.7)
        } else if isCenter {
            Color.primary.opacity(0.38)
        } else {
            Color.primary.opacity(0.18)
        }

        return VStack(spacing: 0) {
            // 上券：服务的真实 App 图标（没查到时是手绘墨点分类图标）、服务名称、扣费日期
            VStack(spacing: 8) {
                SubscriptionServiceIcon(name: item.title, size: 46) {
                    Image(systemName: item.symbolName)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(isToday && isCenter ? Color(.ledgerRed) : Color.accentColor)
                        .frame(width: 46, height: 46)
                        .background(
                            (isToday && isCenter ? Color(.ledgerRed) : Color.accentColor).opacity(0.09),
                            in: HandDrawnBlob(seed: item.subscriptionID.handDrawnSeed)
                        )
                }

                Text(item.title)
                    .font(.system(.subheadline, design: .serif, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(item.cardDateText)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: Self.cardSize.height * 0.60)

            // 左右缺口之间的横向撕票虚线
            SubscriptionHorizontalPerforationLine()
                .stroke(
                    isToday && isCenter ? Color(.ledgerRed).opacity(0.4) : Color.primary.opacity(0.22),
                    style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [4, 3.5])
                )
                .frame(height: 1)
                .padding(.horizontal, 14)
                .accessibilityHidden(true)

            // 下券：主货币衬线大字与外币原价
            VStack(spacing: 3) {
                Text(item.amount.primaryText)
                    .font(.system(.title3, design: .serif, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isToday && isCenter ? Color(.ledgerRed) : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                if let foreignText = item.amount.secondaryForeignText {
                    Text(verbatim: foreignText)
                        .font(.system(.caption, design: .serif).monospacedDigit())
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                } else if item.isTrialFirstCharge {
                    Text(AccountLocalization.string("subscription.upcoming.trial_ends", locale: locale))
                        .font(.caption2)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: Self.cardSize.width, height: Self.cardSize.height)
        .opacity(isCenter ? 1 : 0.88)
        .background {
            shape
                .fill(Color(.paperSurface))
                .shadow(
                    color: Color.black.opacity(isCenter ? 0.08 : 0.03),
                    radius: isCenter ? 10 : 4,
                    y: isCenter ? 4 : 2
                )
            shape.stroke(borderColor, lineWidth: isMarked ? 1.5 : (isCenter ? 1.3 : 0.95))
        }
        // 刚插进来的那张：右上角写一笔账本红对勾，和首页新记一笔一样，随后连同红框一起褪掉
        .overlay(alignment: .topTrailing) {
            HandDrawnTick(progress: markTickProgress)
                .frame(width: 22)
                .padding(14)
                .opacity(isMarked ? 1 : 0)
                .accessibilityHidden(true)
        }
    }

    /// 辅助功能大字号下的单张平铺卡片。
    private func accessibilityCard(_ item: UserSubscriptionUpcomingItem) -> some View {
        Button {
            onOpenSubscription(item.subscriptionID)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(item.title)
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                Text(item.cardDateText)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                Text(item.amount.primaryText)
                    .font(.system(.title2, design: .serif, weight: .semibold).monospacedDigit())
                    .foregroundStyle(item.daysUntil == 0 ? Color(.ledgerRed) : Color.primary)
                if let foreignText = item.amount.secondaryForeignText {
                    Text(verbatim: foreignText)
                        .font(.system(.subheadline, design: .serif).monospacedDigit())
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.paperSurface))
                HandDrawnBox(cornerRadius: 18, seed: item.subscriptionID.handDrawnSeed)
                    .stroke(Color.primary.opacity(0.45), lineWidth: 1.2)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 手绘时间刻度尺

    /// 卡叠下方的手绘日期刻度尺：中心立一根账本红指针，周围展开连续日号与细刻度。
    private func timelineRuler(ticks: [UserSubscriptionRulerTick], clampedIndex: Int) -> some View {
        VStack(spacing: 4) {
            // 从中心卡片下沿垂下来的账本红指针针尖
            Capsule()
                .fill(Color(.ledgerRed))
                .frame(width: 2.2, height: 14)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)

            ZStack(alignment: .top) {
                HandDrawnRule(seed: 503)
                    .stroke(Color.primary.opacity(0.22), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .frame(height: 3)
                    .accessibilityHidden(true)

                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(ticks.enumerated()), id: \.element.id) { offset, tick in
                        rulerTickButton(tick: tick, clampedIndex: clampedIndex)
                            .frame(maxWidth: .infinity)

                        if offset < ticks.count - 1 {
                            minorSubTicks
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AccountLocalization.string("subscription.upcoming.ruler", locale: locale))
        .accessibilityValue(items[clampedIndex].countdownTitle + "，" + items[clampedIndex].title)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                select(clampedIndex + 1)
            case .decrement:
                select(clampedIndex - 1)
            @unknown default:
                break
            }
        }
    }

    /// 单个日期主刻度：有扣费安排的那天在刻度上方点一颗小墨点，点按可跳到该天或前后翻页。
    private func rulerTickButton(tick: UserSubscriptionRulerTick, clampedIndex: Int) -> some View {
        let hasCharge = tick.targetItemIndex != nil

        return Button {
            if let target = tick.targetItemIndex {
                select(target)
            } else if tick.day < items[clampedIndex].chargeDay {
                select(clampedIndex - 1)
            } else if tick.day > items[clampedIndex].chargeDay {
                select(clampedIndex + 1)
            }
        } label: {
            VStack(spacing: 4) {
                Capsule()
                    .fill(tick.isCenter ? Color(.ledgerRed) : Color.primary.opacity(hasCharge ? 0.55 : 0.25))
                    .frame(width: tick.isCenter ? 2 : 1.2, height: tick.isCenter ? 14 : (hasCharge ? 10 : 7))

                HStack(spacing: 2) {
                    Text(tick.label)
                        .font(
                            .system(
                                .caption2,
                                design: .serif,
                                weight: tick.isCenter ? .bold : (hasCharge ? .medium : .regular)
                            )
                            .monospacedDigit()
                        )
                        .foregroundStyle(
                            tick.isCenter
                                ? AnyShapeStyle(Color(.ledgerRed))
                                : (hasCharge ? AnyShapeStyle(Color.primary) : AnyShapeStyle(Color.secondary.opacity(0.75)))
                        )
                        .lineLimit(1)
                }

                Circle()
                    .fill(tick.isCenter ? Color(.ledgerRed) : Color.primary.opacity(0.55))
                    .frame(width: 3.5, height: 3.5)
                    .opacity(hasCharge ? 1 : 0)
            }
            .frame(minHeight: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 两个日刻度之间的三根短细刻度。
    private var minorSubTicks: some View {
        HStack(spacing: 4) {
            ForEach(0..<2, id: \.self) { _ in
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: 0.9, height: 4.5)
            }
        }
        .padding(.top, 1.5)
        .accessibilityHidden(true)
    }

    // MARK: - 交互辅助

    /// 处理横向滑动：左滑看后面的扣费，右滑回到更近的扣费，与卡叠左右排列方向一致。
    private func handleScrubChanged(x: CGFloat, currentIndex: Int) {
        if scrubStartX == nil || scrubStartIndex == nil {
            scrubStartX = x
            scrubStartIndex = currentIndex
        }
        guard let startX = scrubStartX, let startIndex = scrubStartIndex else { return }
        let deltaCards = Int(((startX - x) / Self.scrubPointsPerCard).rounded())
        // 下标没变时 select 自己会跳过
        select(startIndex + deltaCards)
    }

    /// 切换到指定卡片下标。
    private func select(_ index: Int) {
        guard !items.isEmpty else { return }
        let clamped = min(max(index, 0), items.count - 1)
        guard clamped != UserSubscriptionListPresentation.upcomingIndex(for: selection, in: items) else { return }
        let next = UserSubscriptionUpcomingSelection(item: items[clamped])
        if reduceMotion {
            selection = next
        } else {
            withAnimation(.snappy(duration: 0.25)) {
                selection = next
            }
        }
    }

    /// 刚插进来的卡片落定后写出那笔对勾；减弱动态效果时直接写完。
    ///
    /// 只在开始标记新卡时才把进度归零；取消标记时不动进度，对勾连同红框一起褪掉，不会一下子消失。
    private func writeMarkTick() async {
        guard markedItemID != nil else { return }
        markTickProgress = 0
        if reduceMotion {
            markTickProgress = 1
            return
        }
        // 先让进度归零生效，再开始书写
        try? await Task.sleep(for: .milliseconds(30))
        withAnimation(.easeInOut(duration: 0.4)) {
            markTickProgress = 1
        }
    }

    /// 进页面时展开一次：等推入的转场走完一大半，侧边的卡从中间那张后面滑出来。减弱动态效果时直接是展开的。
    private func openIfNeeded() async {
        guard !hasOpened.wrappedValue else { return }
        // 中途离开也算展开过，不能停在收着的样子
        defer { hasOpened.wrappedValue = true }
        guard !reduceMotion else { return }
        guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
        withAnimation(.spring(response: 0.48, dampingFraction: 0.74)) { openProgress = 1 }
        try? await Task.sleep(for: .milliseconds(800))
    }

    /// 新卡落下的进度：正落进来、还没放下的那张是 0（上方、倾斜、透明），其余都是 1。
    private func dropProgress(for item: UserSubscriptionUpcomingItem) -> Double {
        item.id == droppingItemID && landedDropID != item.id && !reduceMotion ? 0 : 1
    }

    /// 把正落进来的新卡放下来：等它先在上方画出来一帧、旁边的卡开始让位，再用弹簧落到正中。
    ///
    /// 不用插入过渡（`.transition`）：卡叠在列表的一行里，订阅页传进来的变化会被列表直接套上，过渡不按设计播，
    /// 新卡只会在原地淡入、最后一下弹正。由卡叠自己的状态驱动，和对勾一样每一帧都画得出来。
    private func dropIn() async {
        guard let id = droppingItemID, !reduceMotion else { return }
        try? await Task.sleep(for: .milliseconds(70))
        guard !Task.isCancelled else { return }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) {
            landedDropID = id
        }
    }

    /// 卡片进出卡叠的过渡：正落进来的新卡由 `dropProgress(for:)` 自己出现，其余淡入淡出。
    private func cardTransition(for item: UserSubscriptionUpcomingItem) -> AnyTransition {
        if item.id == droppingItemID && !reduceMotion {
            return AnyTransition.identity
        } else {
            return AnyTransition.opacity
        }
    }

    /// 换卡震动的触发值：插新卡期间不震。
    private struct SelectionHapticKey: Equatable {
        let itemID: String
        let isRevealing: Bool
    }

    /// 舞台上的一张卡片：按卡片本身标识，带着它在全部卡片里的下标。
    private struct FanSlot: Identifiable {
        let index: Int
        let item: UserSubscriptionUpcomingItem

        var id: String { item.id }
    }

    /// 新卡落下时间：从开始插入到第一次落到正中，约 0.33 秒（旁边的卡先让位，新卡晚 0.07 秒落下）；订阅页按它在落定时轻震。
    static let dropLandingDelay: Duration = .milliseconds(330)
}

/// 新卡落进卡叠的过程：`progress` 从 0（上方 60pt、稍微向左倾、略大、透明）到 1（落在正中）。
/// 淡入比位移快，落到一半时已经看清；弹簧回弹时会略超过 1，正好往下压一点再弹回。
private struct UpcomingCardDropModifier: ViewModifier, Animatable {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let remaining = 1 - progress
        content
            .scaleEffect(1 + 0.05 * remaining)
            .rotationEffect(.degrees(-4 * remaining), anchor: .bottom)
            .offset(y: -60 * remaining)
            .opacity(min(1, max(0, progress * 2)))
    }
}

/// 竖票左右缺口之间的水平虚线路径。
private struct SubscriptionHorizontalPerforationLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
