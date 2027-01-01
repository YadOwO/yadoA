import SwiftUI

/// 「默认记到这本」：选哪几天，截图记账、小组件，还有在图表、账户、我的三页说的话都进这一本；过了自己停。
///
/// 两个本子，三张小纸片（截图、小组件、话筒）插在正在记的那本里；换一本，纸片就跳过去。选了马上生效。
/// 下面的日历一直排好、只是先藏着：弹层升起来时只管露出来，不用边升边排，才不会卡。
struct SmallLedgerDefaultSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 还记到日常时弹层多高：到说明那两行为止。
    private static let compactDetent = PresentationDetent.height(424)

    /// 打开以后弹层多高：放得下六周的日历。矮的手机上由系统压到最高，里面可以滚。
    private static let fullDetent = PresentationDetent.height(772)

    /// 点小纸条进来时，等弹层站稳再替用户打开，看得到纸片跳过去。
    private static let turnOnDelay: Duration = .milliseconds(560)

    /// 打开时等纸片先跳起来，弹层再跟着升，两个动作接着来。
    private static let growDelay: Duration = .milliseconds(140)

    /// 弹层升降用多久；停稳以后才收掉用不上的那一档，免得能拖出一截空白。
    private static let settleDelay: Duration = .milliseconds(700)

    /// 要设的那本。
    let ledger: SmallLedgerShelf.OpenLedger

    /// 是不是点了「改成记到这本」进来的：弹层站稳后直接打开。
    let turnsOnWhenShown: Bool

    /// 记着设置的地方。
    private let shelf: SmallLedgerShelf

    /// 是不是正默认记到这本。
    @State private var isOn: Bool

    /// 选好的日子；关掉再打开时还是这几天。
    @State private var range: ClosedRange<Int>

    /// 点了新的开始那天、还没点结束；这时原来的日子还在用。
    @State private var pendingDay: Int?

    /// 日历停在哪个月。
    @State private var month: HomeMonth

    /// 弹层现在多高。
    @State private var detent: PresentationDetent

    /// 弹层能停在哪几个高度。
    @State private var detents: Set<PresentationDetent>

    /// 弹在这一层里的轻提示。
    @State private var toast: AppToast?

    /// - Parameters:
    ///   - ledger: 要设的那本。
    ///   - turnsOnWhenShown: 是不是弹出来就打开。
    ///   - shelf: 记着设置的地方；为空时用全 App 那一份。
    ///   - calendar: 取今天用的日历。
    init(
        ledger: SmallLedgerShelf.OpenLedger,
        turnsOnWhenShown: Bool = false,
        shelf: SmallLedgerShelf? = nil,
        calendar: Calendar = .current
    ) {
        self.ledger = ledger
        self.turnsOnWhenShown = turnsOnWhenShown
        let shelf = shelf ?? .shared
        self.shelf = shelf
        let today = TransactionDay.encode(.now, calendar: calendar)
        let period = shelf.defaultPeriod.flatMap { $0.ledger.id == ledger.id && $0.endDay >= today ? $0 : nil }
        let range = period.map { $0.startDay...max($0.startDay, $0.endDay) }
            ?? SmallLedgerDefaultDays.initialRange(from: .now, calendar: calendar)
        let isOn = period != nil
        let detent = isOn ? Self.fullDetent : Self.compactDetent
        _isOn = State(initialValue: isOn)
        _range = State(initialValue: range)
        _month = State(initialValue: HomeMonth(value: max(range.lowerBound, today) / 100) ?? .fallback)
        _detent = State(initialValue: detent)
        // 马上就要打开的，先把两个高度都备好，纸片起跳那一刻不用再去改弹层
        _detents = State(initialValue: turnsOnWhenShown ? [Self.compactDetent, Self.fullDetent] : [detent])
    }

    /// 别的一本正占着默认（开着或还没到开始那天）时的那一段；没有时为 `nil`。
    private var otherPeriod: SmallLedgerShelf.DefaultPeriod? {
        let today = TransactionDay.encode(.now, calendar: calendar)
        return shelf.defaultPeriod.flatMap { $0.ledger.id != ledger.id && $0.endDay >= today ? $0 : nil }
    }

    /// 两个词底下的说明：别的一本占着默认时写明现在记到哪本。
    private var hint: String {
        if isOn { return text("smallLedger.default.hint.on") }
        guard let otherPeriod else { return text("smallLedger.default.hint.off") }
        let today = TransactionDay.encode(.now, calendar: calendar)
        return SmallLedgerDefaultDays.line(for: otherPeriod, today: today, calendar: calendar, locale: locale)
    }

    /// 弹层能停的高度；字号调得很大时直接铺满。
    private var sheetDetents: Set<PresentationDetent> {
        dynamicTypeSize.isAccessibilitySize ? [.large] : detents
    }

    /// 日历露出和藏起的动画：出来时跟着弹层慢慢显，收起时先淡掉再降。
    private var daysAnimation: Animation? {
        if reduceMotion { return nil }
        return isOn ? .smooth(duration: 0.42).delay(0.16) : .easeOut(duration: 0.14)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    Button { choose(!isOn) } label: {
                        SmallLedgerTicketScene(ledger: ledger, isOn: isOn)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                    choices
                        .padding(.top, 10)
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .contentTransition(.opacity)
                        .padding(.top, 8)
                    days
                        .padding(.top, 10)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .scrollDisabled(!isOn && !dynamicTypeSize.isAccessibilitySize)
            .paperPage()
            .appToast($toast)
            .navigationTitle(text("smallLedger.default.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close"), systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("small-ledger-default-close")
                }
            }
        }
        .presentationDetents(sheetDetents, selection: $detent)
        .presentationDragIndicator(.visible)
        .task(id: isOn) { await resize() }
        .task {
            guard turnsOnWhenShown, (try? await Task.sleep(for: Self.turnOnDelay)) != nil else { return }
            choose(true)
        }
    }

    /// 两个词，各在自己那本底下。
    private var choices: some View {
        HStack(spacing: 0) {
            SmallLedgerInkChoice(title: text("smallLedger.default.daily"), isSelected: !isOn && otherPeriod == nil, seed: 90) { choose(false) }
                .frame(width: SmallLedgerTicketScene.bookDistance)
                .accessibilityIdentifier("small-ledger-default-off")
            SmallLedgerInkChoice(title: text("smallLedger.default.this"), isSelected: isOn, seed: 108) { choose(true) }
                .frame(width: SmallLedgerTicketScene.bookDistance)
                .accessibilityIdentifier("small-ledger-default-on")
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    /// 日历和选好的日子；没打开时藏着，不能点。
    private var days: some View {
        VStack(spacing: 10) {
            SmallLedgerRangeCalendar(
                month: reduceMotion ? $month : $month.animation(.easeInOut(duration: 0.22)),
                range: pendingDay.map { $0...$0 } ?? range,
                earliestDay: TransactionDay.encode(.now, calendar: calendar),
                marksRecordedDays: false,
                onSelect: select
            )
            Text(pendingDay == nil
                ? AccountLocalization.formatted(
                    "smallLedger.default.range",
                    value: SmallLedgerDefaultDays.text(range, calendar: calendar, locale: locale),
                    locale: locale
                )
                : text("smallLedger.default.pick_end"))
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
                .accessibilityIdentifier("small-ledger-default-range")
        }
        .opacity(isOn ? 1 : 0)
        .offset(y: isOn || reduceMotion ? 0 : 14)
        .animation(daysAnimation, value: isOn)
        .allowsHitTesting(isOn)
        .accessibilityHidden(!isOn)
    }

    /// 打开或关掉，马上生效；别的一本正开着时它就停了，说一声。
    private func choose(_ value: Bool) {
        // 改设置之前先记下，改完就读不到了
        let other = otherPeriod?.ledger
        // 这本本来就没开，但别的一本开着时，点「记到日常」也要把它关掉
        guard isOn != value || (!value && other != nil) else { return }
        AppHaptics.play(.tap)
        withAnimation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.2)) {
            isOn = value
            pendingDay = nil
        }
        if value {
            save()
        } else {
            shelf.setDefault(nil)
        }
        if let other {
            toast = .info(AccountLocalization.formatted("smallLedger.default.replaced", value: other.name, locale: locale))
        }
    }

    /// 点了一天：第一下是开始，第二下是结束，倒着点也行；点完第二下才换掉原来的日子。
    private func select(_ day: Int) {
        AppHaptics.play(.selection)
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.26)) {
            if let first = pendingDay {
                range = min(first, day)...max(first, day)
                pendingDay = nil
            } else {
                pendingDay = day
            }
        }
        if pendingDay == nil { save() }
    }

    /// 存下现在选的。
    private func save() {
        shelf.setDefault(.init(ledger: ledger, startDay: range.lowerBound, endDay: range.upperBound))
    }

    /// 弹层跟着升降：先让两个高度都能停，换过去，停稳了再收掉用不上的那个。
    private func resize() async {
        let target = isOn ? Self.fullDetent : Self.compactDetent
        // 刚弹出来、高度本来就对
        guard detent != target else { return }
        if detents.count == 1 { detents = [Self.compactDetent, Self.fullDetent] }
        if isOn, (try? await Task.sleep(for: Self.growDelay)) == nil { return }
        detent = target
        guard (try? await Task.sleep(for: Self.settleDelay)) != nil else { return }
        detents = [target]
    }

    /// 按应用当前语言解析文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 两个本子和三张小纸片：纸片插在正在记的那本里，换一本时一张接一张跳过去。
private struct SmallLedgerTicketScene: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 一张纸片：画着从哪里记的，插在本子里的位置。
    private struct Ticket: Identifiable {
        /// 第几张。
        let id: Int

        /// 系统图标。
        let symbol: String

        /// 插好时离那本正中多远、顶边离画面顶多远。
        let rest: CGPoint

        /// 插好时歪多少度。
        let angle: Double
    }

    /// 两个本子正中隔多远；底下两个词也按它排。
    static let bookDistance: CGFloat = 168

    /// 本子的顶边离画面顶多远，上面留给纸片跳。
    private static let bookTop: CGFloat = 74

    private static let tickets = [
        Ticket(id: 0, symbol: "viewfinder", rest: CGPoint(x: -27, y: 38), angle: -4),
        Ticket(id: 1, symbol: "plus.app", rest: CGPoint(x: 0, y: 31), angle: 1),
        Ticket(id: 2, symbol: "mic.fill", rest: CGPoint(x: 27, y: 41), angle: 5),
    ]

    /// 右边那本。
    let ledger: SmallLedgerShelf.OpenLedger

    /// 是不是正记到右边那本。
    let isOn: Bool

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(Self.tickets) { ticket in
                paper(ticket)
                    .modifier(SmallLedgerTicketFlight(
                        progress: isOn ? 1 : 0,
                        start: CGPoint(x: ticket.rest.x - Self.bookDistance / 2, y: ticket.rest.y),
                        end: CGPoint(x: ticket.rest.x + Self.bookDistance / 2, y: ticket.rest.y),
                        angle: ticket.angle
                    ))
                    .animation(hop(of: ticket), value: isOn)
            }
            book(
                name: AccountLocalization.string("smallLedger.daily", locale: locale),
                kind: .daily, seed: 40, isChosen: !isOn
            )
            .offset(x: -Self.bookDistance / 2, y: Self.bookTop)
            book(name: ledger.name, kind: .ledger, seed: ledger.id.uuidString.handDrawnSeed, isChosen: isOn)
                .offset(x: Self.bookDistance / 2, y: Self.bookTop)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.bookTop + SmallLedgerCover.defaultSize.height + 2, alignment: .top)
        .contentShape(Rectangle())
    }

    /// 一张跳过去的节奏：靠近目的地的那张先走，后面的跟上；落下时略沉一点再弹回来。
    private func hop(of ticket: Ticket) -> Animation? {
        guard !reduceMotion else { return nil }
        let order = isOn ? Self.tickets.count - 1 - ticket.id : ticket.id
        return .spring(duration: 0.6, bounce: 0.24).delay(Double(order) * 0.055)
    }

    /// 一张纸片。
    private func paper(_ ticket: Ticket) -> some View {
        let shape = HandDrawnBox(cornerRadius: 4, seed: UInt64(81 + ticket.id))
        return Image(systemName: ticket.symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.primary)
            .frame(width: 27, height: 31)
            .frame(height: 66, alignment: .top)
            .background {
                shape.fill(Color(.paperSurface))
                shape.stroke(Color.primary.opacity(0.75), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            }
    }

    /// 一本；没在记的那本蒙一层纸色退到后面。不用透明度：插在后面的纸片会透出来。
    private func book(name: String, kind: SmallLedgerCover.Kind, seed: UInt64, isChosen: Bool) -> some View {
        SmallLedgerCover(name: name, kind: kind, seed: seed)
            .overlay {
                HandDrawnBox(cornerRadius: 9, seed: seed)
                    .fill(Color(.paperBackground))
                    .padding(-1.5)
                    .opacity(isChosen ? 0 : 0.58)
            }
            .scaleEffect(isChosen ? 1 : 0.95, anchor: .bottom)
            .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: isChosen)
    }
}

/// 一张纸片从一本跳到另一本：先往上抽出来，划一道弧过去，再插进那一本。
///
/// 只动位置和角度，每一帧不用重新排版；中途反悔时从半空顺着原路回去，不会跳一下。
private struct SmallLedgerTicketFlight: GeometryEffect {
    /// 走到哪了，0 是左边那本，1 是右边那本；弹簧冲过头的那一点变成往本子里多插一截。
    var progress: CGFloat

    /// 插在左边那本时的位置。
    let start: CGPoint

    /// 插在右边那本时的位置。
    let end: CGPoint

    /// 插好时歪多少度。
    let angle: Double

    /// 弧顶比插好时高多少：纸片底边刚好越过本子的顶边。
    private static let lift: CGFloat = 42

    /// 路上最多晃多少度：起步时往后仰，快到时往前倾。
    private static let swing: Double = 7

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let inside = min(max(progress, 0), 1)
        // 横着走的两头放慢，先抽出来再走、到了上方再落
        let across = inside * inside * (3 - 2 * inside)
        let x = start.x + (end.x - start.x) * across
        let y = start.y + (end.y - start.y) * inside - Self.lift * 4 * progress * (1 - progress)
        let degrees = angle - Self.swing * sin(Double(progress) * 2 * .pi)
        let transform = CGAffineTransform(translationX: x + size.width / 2, y: y + size.height / 2)
            .rotated(by: degrees * .pi / 180)
            .translatedBy(x: -size.width / 2, y: -size.height / 2)
        return ProjectionTransform(transform)
    }
}

/// 「默认记到这本」的日子：默认选哪几天，怎么写。
enum SmallLedgerDefaultDays {
    /// 默认选几天，今天也算。
    static let initialCount = 7

    /// 刚打开时选的日子：从今天起一周。
    ///
    /// - Parameters:
    ///   - date: 今天。
    ///   - calendar: 取时区用的日历。
    static func initialRange(from date: Date, calendar: Calendar) -> ClosedRange<Int> {
        let start = TransactionDay.encode(date, calendar: calendar)
        let last = TransactionDay.gregorianCalendar(basedOn: calendar)
            .date(byAdding: .day, value: initialCount - 1, to: date)
        return start...max(start, last.map { TransactionDay.encode($0, calendar: calendar) } ?? start)
    }

    /// 一段日子，例如「1月3日 – 1月10日」；只有一天时写那一天。
    static func text(_ range: ClosedRange<Int>, calendar: Calendar, locale: Locale) -> String {
        let start = text(range.lowerBound, calendar: calendar, locale: locale)
        guard range.lowerBound != range.upperBound else { return start }
        return "\(start) – \(text(range.upperBound, calendar: calendar, locale: locale))"
    }

    /// 一天，例如「1月10日」。
    static func text(_ day: Int, calendar: Calendar, locale: Locale) -> String {
        TransactionDay.date(from: day, calendar: calendar, locale: locale)?
            .formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month().day()) ?? ""
    }

    /// 写在那一行右边的现状：「到 1月10日」，还没开始时是「1月3日开始」。
    ///
    /// - Parameters:
    ///   - period: 开着的那一段。
    ///   - today: 今天，`YYYYMMDD`。
    ///   - calendar: 取时区用的日历。
    ///   - locale: 文案使用的语言环境。
    static func status(of period: SmallLedgerShelf.DefaultPeriod, today: Int, calendar: Calendar, locale: Locale) -> String {
        let isWaiting = period.startDay > today
        return AccountLocalization.formatted(
            isWaiting ? "smallLedger.default.from" : "smallLedger.default.until",
            value: text(isWaiting ? period.startDay : period.endDay, calendar: calendar, locale: locale),
            locale: locale
        )
    }

    /// 说清现在默认记到哪本，例如「默认记到日本旅行，到 1月10日」。
    ///
    /// - Parameters:
    ///   - period: 开着的那一段。
    ///   - today: 今天，`YYYYMMDD`。
    ///   - calendar: 取时区用的日历。
    ///   - locale: 文案使用的语言环境。
    static func line(for period: SmallLedgerShelf.DefaultPeriod, today: Int, calendar: Calendar, locale: Locale) -> String {
        String(
            format: AccountLocalization.string("smallLedger.default.line", locale: locale),
            locale: locale,
            period.ledger.name,
            status(of: period, today: today, calendar: calendar, locale: locale)
        )
    }
}

#Preview {
    Color(.paperBackground)
        .sheet(isPresented: .constant(true)) {
            SmallLedgerDefaultSheet(
                ledger: .init(id: UUID(), name: "日本旅行"),
                shelf: SmallLedgerShelf(defaults: UserDefaults(suiteName: "preview.small-ledger") ?? .standard)
            )
        }
}
