import SwiftUI

/// 首页按住顶部月份弹出的小卡：开没开、手指在哪一行、选了哪个。
///
/// 标题在导航栏里，小卡在页面里，两边共用这一份；手指从标题一路滑进小卡，位置由标题上的手势报过来。
/// 单独成一个对象，首页本身不读它，手指滑动时不会带着整个首页重算。
/// 动作和手感照 `docs/prototypes/2026-12-28-month-hold.html`。
@Observable
final class HomeMonthMenu {
    /// 小卡上的一行。
    enum Item: Hashable {
        /// 换到这个月。
        case month(HomeMonth)
        /// 打开年月滚轮。
        case other
    }

    /// 最多列几个月，含本月。
    static let maxMonthCount = 6

    /// 小卡摆在哪；没打开时为 `nil`。
    private(set) var layout: HomeMonthMenuLayout?

    /// 小卡上的几行，新的月份在上，最后一行是「其他月份」。
    private(set) var items: [Item] = []

    /// 手指正停在哪一行。
    private(set) var focusedIndex: Int?

    /// 选中的一行；下次打开时清空。
    private(set) var pickedItem: Item?

    /// 标题是不是正被按着、还没弹出小卡。
    private(set) var isPressing = false

    /// 小卡是否打开。
    var isOpen: Bool { layout != nil }

    /// 标题的位置，窗口坐标。
    @ObservationIgnored var titleFrame: CGRect = .zero

    /// 小卡能用的范围（导航栏下面的页面），窗口坐标。
    @ObservationIgnored private(set) var containerFrame: CGRect = .zero

    /// 一行的高度，跟着字号走。
    @ObservationIgnored var rowHeight = HomeMonthMenuLayout.standardRowHeight

    /// 弹出、换行、选中的触感；手指按下时就先唤醒马达。
    @ObservationIgnored private let haptics = AppHapticsSession()

    /// 选中以后等对钩写完再收起。
    @ObservationIgnored private var closeTask: Task<Void, Never>?

    /// 打开这次小卡时是否开着「减弱动态效果」。
    @ObservationIgnored private var reducesMotion = false

    /// 按住时列出的月份：从本月往前，新的在上。
    ///
    /// - Parameters:
    ///   - today: 今天。
    ///   - calendar: 提供时区的日历。
    static func recentMonths(today: Date, calendar: Calendar) -> [HomeMonth] {
        let current = HomeMonth.containing(today, calendar: calendar)
        return (0 ..< maxMonthCount).compactMap { current.adding(months: -$0, calendar: calendar) }
    }

    /// 刚按下标题。
    func beginPress() {
        haptics.prepare()
        isPressing = true
    }

    /// 松开了标题，或这一次作废。
    func endPress() {
        isPressing = false
    }

    /// 打开小卡。
    ///
    /// - Parameters:
    ///   - months: 要列的月份，放不下时只留前面几个。
    ///   - reducesMotion: 是否减弱动态效果。
    func open(months: [HomeMonth], reducesMotion: Bool = false) {
        isPressing = false
        guard !isOpen, !months.isEmpty else { return }
        self.reducesMotion = reducesMotion
        let layout = HomeMonthMenuLayout(
            container: containerFrame, title: titleFrame, rowHeight: rowHeight, maxMonthCount: months.count
        )
        closeTask?.cancel()
        items = months.prefix(layout.monthCount).map(Item.month) + [.other]
        focusedIndex = nil
        pickedItem = nil
        haptics.play(.begin)
        withAnimation(reducesMotion ? .easeOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.72)) {
            self.layout = layout
        }
    }

    /// 收起小卡。
    func close() {
        guard isOpen else { return }
        closeTask?.cancel()
        withAnimation(.easeIn(duration: 0.16)) { layout = nil }
    }

    /// 手指挪到了这里；换到另一行时轻轻一格，滑出小卡就哪一行都不停。
    ///
    /// - Parameters:
    ///   - location: 手指的窗口坐标。
    ///   - ticks: 换行时震不震；手指刚落在小卡上时不震，松手选中才震。
    func slide(to location: CGPoint, ticks: Bool = true) {
        guard let layout, pickedItem == nil else { return }
        let index = layout.rowIndex(at: location)
        guard index != focusedIndex else { return }
        if index != nil, ticks { haptics.play(.selection) }
        // 从一行滑到另一行时灰底跟着走（减弱动态效果时直接跳过去）；刚进来、滑出去时原地淡入淡出
        let moves = index != nil && focusedIndex != nil
        let animation: Animation?
        if !moves {
            animation = .easeOut(duration: 0.12)
        } else if !reducesMotion {
            animation = .snappy(duration: 0.18)
        } else {
            animation = nil
        }
        withAnimation(animation) { focusedIndex = index }
    }

    /// 手指松开：停在哪一行就选哪一行；不在小卡上时留着小卡，还能再点。
    ///
    /// - Parameter location: 松手的窗口坐标；按住以后一直没挪过时为 `nil`。
    func release(at location: CGPoint?) {
        guard let location else { return }
        slide(to: location)
        if let focusedIndex { pick(at: focusedIndex) }
    }

    /// 选中一行：对钩写到这一行，写完收起小卡。
    ///
    /// - Parameter index: 第几行。
    func pick(at index: Int) {
        guard isOpen, pickedItem == nil, items.indices.contains(index) else { return }
        let item = items[index]
        haptics.play(.commit)
        withAnimation(reducesMotion ? nil : .easeOut(duration: 0.2)) { pickedItem = item }
        guard item != .other else { return close() }
        closeTask = Task { [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(230))) != nil else { return }
            self?.close()
        }
    }

    /// 页面大小或位置变了（旋转、折叠屏开合）：小卡已经对不上标题，收起来。
    func containerDidChange(to frame: CGRect) {
        guard frame != containerFrame else { return }
        containerFrame = frame
        close()
    }
}

/// 小卡摆在哪、每一行在哪；位置都是窗口坐标，手指落在哪一行也由它算。
struct HomeMonthMenuLayout: Equatable {
    /// 标准字号下一行的高度。
    static let standardRowHeight: CGFloat = 46

    /// 第一行上面、最后一行下面的留白。
    static let verticalInset: CGFloat = 7

    /// 「其他月份」上面那道横线占的高度。
    static let dividerHeight: CGFloat = 13

    /// 离标题的距离。
    private static let titleGap: CGFloat = 4

    /// 离页面边缘至少留多少。
    private static let edgeMargin: CGFloat = 12

    /// 手指横着偏出小卡多远还算在这一行上。
    private static let horizontalTolerance: CGFloat = 40

    /// 小卡的位置和大小。
    let frame: CGRect

    /// 一行的高度。
    let rowHeight: CGFloat

    /// 列得下几个月。
    let monthCount: Int

    /// - Parameters:
    ///   - container: 小卡能用的范围。
    ///   - title: 标题的位置，小卡贴着它下面居中；还没量到时放在页面顶部居中。
    ///   - rowHeight: 一行的高度。
    ///   - maxMonthCount: 最多列几个月；放不下时少列几个，更早的从「其他月份」选。
    init(container: CGRect, title: CGRect, rowHeight: CGFloat, maxMonthCount: Int) {
        let hasTitle = title.width > 0
        let top = (hasTitle ? max(title.maxY, container.minY) : container.minY) + Self.titleGap
        let fixedHeight = Self.verticalInset * 2 + Self.dividerHeight + rowHeight
        let room = container.maxY - Self.edgeMargin - top - fixedHeight
        monthCount = min(max(Int(room / rowHeight), 1), maxMonthCount)
        self.rowHeight = rowHeight

        let width = min(rowHeight * 4.9, max(container.width - Self.edgeMargin * 2, 0))
        let leftmost = container.minX + Self.edgeMargin
        let rightmost = max(container.maxX - Self.edgeMargin - width, leftmost)
        let centered = (hasTitle ? title.midX : container.midX) - width / 2
        frame = CGRect(
            x: min(max(centered, leftmost), rightmost),
            y: top,
            width: width,
            height: fixedHeight + CGFloat(monthCount) * rowHeight
        )
    }

    /// 某一行的顶边，从小卡顶边算起；最后一行是「其他月份」。
    func rowTop(_ index: Int) -> CGFloat {
        Self.verticalInset + CGFloat(index) * rowHeight + (index >= monthCount ? Self.dividerHeight : 0)
    }

    /// 手指落在哪一行；上下出了小卡、横着偏得太远时为 `nil`。
    ///
    /// - Parameter location: 手指的窗口坐标。
    func rowIndex(at location: CGPoint) -> Int? {
        guard frame.insetBy(dx: -Self.horizontalTolerance, dy: 0).contains(location) else { return nil }
        let y = location.y - frame.minY
        // 横线那一截上下各归一半，手指经过时灰底不会闪一下
        guard y < rowTop(monthCount) - Self.dividerHeight / 2 else { return monthCount }
        return min(max(Int((y - Self.verticalInset) / rowHeight), 0), monthCount - 1)
    }
}

/// 首页顶部的月份：点一下打开日历；按住弹出最近几个月，不用松手，滑到哪个月松开就换到哪个月。
struct HomeMonthSelector: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 首页正在看的月份。
    let month: HomeMonth

    /// 今天，从它往前列月份。
    let today: Date

    /// 按住弹出的小卡。
    let menu: HomeMonthMenu

    /// 点了一下：打开日历。
    let onOpenCalendar: () -> Void

    /// 按住弹出了小卡。
    let onOpenMenu: () -> Void

    var body: some View {
        let title = month.formatted(locale: locale, calendar: calendar)
        HomeMonthSelectorLabel(formattedMonth: title, isOpen: menu.isOpen)
            // 按着时慢慢沉下去，弹出小卡的那一刻弹回来
            .scaleEffect(pressScale)
            .animation(pressAnimation, value: menu.isPressing)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                menu.titleFrame = frame
            }
            .gesture(HoldAndSlideGesture(onEvent: handle))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                AccountLocalization.formatted("home.month.selector.accessibility", value: title, locale: locale)
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default) { onOpenCalendar() }
            .accessibilityAction(named: AccountLocalization.string("home.month.picker.title", locale: locale)) {
                openMenu()
                AccessibilityNotification.ScreenChanged().post()
            }
            .accessibilityIdentifier("home-month-selector")
    }

    /// 标题的缩放：按着时缩小一点，减弱动态效果时不缩。
    private var pressScale: CGFloat { menu.isPressing && !reduceMotion ? 0.94 : 1 }

    /// 缩放的动画：按下时慢慢沉，松开时弹回来。
    private var pressAnimation: Animation {
        menu.isPressing ? .easeOut(duration: 0.28) : .spring(response: 0.32, dampingFraction: 0.5)
    }

    /// 手指走到了哪一步。
    private func handle(_ event: HoldAndSlideRecognizer.Event) {
        switch event {
        case .pressed:
            menu.beginPress()
        case .tapped:
            menu.endPress()
            // 小卡开着时再点标题是收起它，不接着打开日历
            if menu.isOpen { menu.close() } else { onOpenCalendar() }
        case .held:
            openMenu()
        case let .slid(location):
            menu.slide(to: location)
        case let .released(location):
            menu.release(at: location)
        case .cancelled:
            menu.endPress()
        }
    }

    /// 弹出小卡。
    private func openMenu() {
        menu.open(months: HomeMonthMenu.recentMonths(today: today, calendar: calendar), reducesMotion: reduceMotion)
        onOpenMenu()
    }
}

/// 盖在首页上的一层：小卡从标题下面弹出来，碰到别处就收起；没打开时不挡任何操作。
struct HomeMonthMenuOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 两栏展开时右栏正显示的页面；收成一栏时为 nil。
    @Environment(\.tabRouteSelection) private var selectedRoute

    /// 一行的高度，跟着字号走。
    @ScaledMetric(relativeTo: .body) private var rowHeight = HomeMonthMenuLayout.standardRowHeight

    /// 按住弹出的小卡。
    let menu: HomeMonthMenu

    /// 首页正在看的月份，对钩打在它上面。
    let month: HomeMonth

    /// 选了一个月。
    let onSelectMonth: (HomeMonth) -> Void

    /// 选了「其他月份」：打开年月滚轮。
    let onPickOtherMonth: () -> Void

    var body: some View {
        ZStack {
            if let layout = menu.layout {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in menu.close() })
                    .accessibilityHidden(true)

                let container = menu.containerFrame
                HomeMonthMenuCard(menu: menu, layout: layout, month: month)
                    .position(x: layout.frame.midX - container.minX, y: layout.frame.midY - container.minY)
                    .transition(cardTransition(layout: layout, container: container))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(menu.isOpen)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            menu.containerDidChange(to: frame)
        }
        .onChange(of: rowHeight, initial: true) { _, height in
            menu.rowHeight = height
        }
        .onChange(of: menu.pickedItem) { _, item in
            switch item {
            case let .month(month): onSelectMonth(month)
            case .other: onPickOtherMonth()
            case nil: break
            }
        }
        .onDisappear { menu.close() }
        // 两栏时打开别的页面只换右栏，这一页不会消失，要在这里收起小卡
        .onChange(of: selectedRoute) { _, _ in menu.close() }
    }

    /// 小卡从标题那里长出来、缩回去；减少动态效果时只淡入淡出。
    private func cardTransition(layout: HomeMonthMenuLayout, container: CGRect) -> AnyTransition {
        guard !reduceMotion, container.width > 0, container.height > 0 else { return .opacity }
        // 小卡铺在整页大小的一层里，锚点按整页的比例算，落在标题底边附近
        let anchor = UnitPoint(
            x: (layout.frame.midX - container.minX) / container.width,
            y: (layout.frame.minY - 14 - container.minY) / container.height
        )
        return .scale(scale: 0.72, anchor: anchor).combined(with: .opacity)
    }
}

/// 小卡本身：一行一个月，正在看的打红钩；钩一直占着右边的位置，月份左边对齐、不会跳。
private struct HomeMonthMenuCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    private static let cornerRadius: CGFloat = 22

    let menu: HomeMonthMenu

    let layout: HomeMonthMenuLayout

    /// 首页正在看的月份。
    let month: HomeMonth

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(menu.items.enumerated()), id: \.element) { index, item in
                if item == .other {
                    HandDrawnRule(seed: "home.month.menu".handDrawnSeed)
                        .stroke(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                        .frame(height: 3)
                        .padding(.horizontal, 16)
                        .frame(height: HomeMonthMenuLayout.dividerHeight)
                        .accessibilityHidden(true)
                }
                row(item, index: index)
            }
        }
        .padding(.vertical, HomeMonthMenuLayout.verticalInset)
        .frame(width: layout.frame.width, height: layout.frame.height, alignment: .top)
        .background(alignment: .top) { focusMark }
        .background {
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .fill(Color(.paperSurface))
                .shadow(color: .black.opacity(0.2), radius: 17, y: 12)
        }
        .overlay {
            HandDrawnBox(cornerRadius: Self.cornerRadius, seed: "home.month.menu".handDrawnSeed)
                .stroke(
                    Color.primary.opacity(0.8),
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        // 松开过标题以后再点、再滑，和从标题一路滑下来是同一套
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { menu.slide(to: $0.location, ticks: $0.translation != .zero) }
                .onEnded { menu.release(at: $0.location) }
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { menu.close() }
        .accessibilityIdentifier("home-month-menu")
    }

    /// 手指停着的那一行的灰底，跟着手指滑。
    @ViewBuilder
    private var focusMark: some View {
        if let index = menu.focusedIndex {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.primary.opacity(0.08))
                .frame(height: layout.rowHeight - 4)
                .padding(.horizontal, 7)
                .offset(y: layout.rowTop(index) + 2)
                .transition(.opacity)
        }
    }

    /// 一行。
    private func row(_ item: HomeMonthMenu.Item, index: Int) -> some View {
        let isCurrent = item == currentItem
        let name = title(of: item)
        return HStack(spacing: 12) {
            Text(name)
                .font(item == .other ? .callout : .system(.body, design: .serif, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(item == .other ? Color.secondary : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            HandDrawnTick(progress: isCurrent ? 1 : 0)
                .frame(width: 22)
        }
        .padding(.leading, 22)
        .padding(.trailing, 20)
        .frame(height: layout.rowHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { menu.pick(at: index) }
        .accessibilityIdentifier(identifier(of: item))
    }

    /// 打钩的一行：刚选中的月份，没选过时是首页正在看的月份。
    private var currentItem: HomeMonthMenu.Item {
        if let picked = menu.pickedItem, picked != .other { return picked }
        return .month(month)
    }

    /// 「2026年12月」「其他月份…」。
    private func title(of item: HomeMonthMenu.Item) -> String {
        switch item {
        case let .month(month): month.formatted(locale: locale, calendar: calendar)
        case .other: AccountLocalization.string("home.month.menu.other", locale: locale)
        }
    }

    /// 自动化标识。
    private func identifier(of item: HomeMonthMenu.Item) -> String {
        switch item {
        case let .month(month): "home-month-menu-\(month.value)"
        case .other: "home-month-menu-other"
        }
    }
}
