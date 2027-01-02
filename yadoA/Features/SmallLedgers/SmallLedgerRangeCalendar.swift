import SwiftData
import SwiftUI

/// 选日期范围用的月历：选中的一段连成一条淡墨。「按日期添加」和「默认记到这本」共用。
struct SmallLedgerRangeCalendar: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var environmentCalendar

    /// 停在哪个月。
    @Binding var month: HomeMonth

    /// 选好的范围。
    let range: ClosedRange<Int>?

    /// 最早能选哪天，`YYYYMMDD`；更早的日子写淡、点不了，也翻不到更早的月份。为空时不限。
    var earliestDay: Int?

    /// 记过账的日子下面要不要点一个点。
    var marksRecordedDays = true

    /// 点了一天。
    let onSelect: (Int) -> Void

    /// 换月、排格子用的公历；每周从星期几开始跟着系统设置，和首页日历一致。
    private var calendar: Calendar {
        var calendar = TransactionDay.gregorianCalendar(basedOn: environmentCalendar, locale: locale)
        calendar.firstWeekday = environmentCalendar.firstWeekday
        return calendar
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                flipButton(by: -1, systemImage: "chevron.left", titleKey: "home.calendar.previous_month")
                    .disabled(earliestDay.map { month.value <= $0 / 100 } ?? false)
                Text(month.formatted(locale: locale, calendar: calendar))
                    .font(.system(.headline, design: .serif))
                    .contentTransition(.opacity)
                    .frame(maxWidth: .infinity)
                flipButton(by: 1, systemImage: "chevron.right", titleKey: "home.calendar.next_month")
            }
            ZStack(alignment: .top) {
                if marksRecordedDays {
                    SmallLedgerRecordedDays(month: month) { grid(recordedDays: $0) }
                } else {
                    grid(recordedDays: nil)
                        // 换月时新旧两页淡入淡出；换月不带动画时直接换
                        .id(month.value)
                        .transition(.opacity)
                }
            }
        }
    }

    /// 这个月的格子。
    private func grid(recordedDays: Set<Int>?) -> some View {
        SmallLedgerCalendarGrid(
            month: month,
            range: range,
            earliestDay: earliestDay,
            recordedDays: recordedDays,
            calendar: calendar,
            onSelect: onSelect
        )
        .equatable()
    }

    /// 前后翻月的按钮。
    private func flipButton(by count: Int, systemImage: String, titleKey: String) -> some View {
        Button {
            guard let date = month.firstDate(calendar: calendar).flatMap({
                calendar.date(byAdding: .month, value: count, to: $0)
            }) else { return }
            month = HomeMonth.containing(date, calendar: calendar, locale: locale)
        } label: {
            Image(systemName: systemImage)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AccountLocalization.string(titleKey, locale: locale))
        .accessibilityIdentifier(count < 0 ? "small-ledger-previous-month" : "small-ledger-next-month")
    }
}

/// 按月查哪几天记过账，交给里面的格子画点。
private struct SmallLedgerRecordedDays<Content: View>: View {
    /// 这个月的收支，只看哪几天有。
    @Query private var entries: [AccountTransaction]

    /// 用查到的日子画格子。
    private let content: (Set<Int>) -> Content

    init(month: HomeMonth, @ViewBuilder content: @escaping (Set<Int>) -> Content) {
        self.content = content
        _entries = Query(AccountTransaction.bookkeepingEntriesDescriptor(
            from: month.value * 100, through: month.value * 100 + 99, includesKeptApart: true
        ))
    }

    var body: some View {
        content(Set(entries.map(\.transactionDay)))
    }
}

/// 月历的格子。
///
/// 月份和日子都没变时不重算：外面换别的状态、播动画的那一刻，几十个格子不用陪着再排一遍。
private struct SmallLedgerCalendarGrid: View, Equatable {
    @Environment(\.locale) private var locale

    /// 停在哪个月。
    let month: HomeMonth

    /// 选好的范围。
    let range: ClosedRange<Int>?

    /// 最早能选哪天；为空时不限。
    let earliestDay: Int?

    /// 记过账的日子，下面点一个点；为空时不留点的位置，格子矮一点。
    let recordedDays: Set<Int>?

    /// 排格子用的公历。
    let calendar: Calendar

    /// 点了一天。
    let onSelect: (Int) -> Void

    /// 点了一天做什么不参与比较：它读的是外面保存的状态，旧的那份照样管用。
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.month == rhs.month && lhs.range == rhs.range && lhs.earliestDay == rhs.earliestDay
            && lhs.recordedDays == rhs.recordedDays && lhs.calendar == rhs.calendar
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                ForEach(
                    Array(CheckInCalendarMonth.weekdaySymbols(firstWeekday: calendar.firstWeekday, locale: locale).enumerated()),
                    id: \.offset
                ) { _, symbol in
                    Text(symbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            // 一次排好整个月，不用 `LazyVGrid`：藏在弹层下面的格子要等露出来才建，弹层升起时会卡一下
            Grid(horizontalSpacing: 0, verticalSpacing: recordedDays == nil ? 2 : 4) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    GridRow {
                        // 按格子的位置编号，不按日期：空格没有日期
                        ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                            if let day {
                                dayButton(day)
                            } else {
                                Color.clear.frame(height: 1).accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
        }
    }

    /// 这个月按周排开，每周七格，月头月尾的空格为 `nil`。
    private var weeks: [[Int?]] {
        guard let firstDate = month.firstDate(calendar: calendar),
              let dayCount = calendar.range(of: .day, in: .month, for: firstDate)?.count
        else { return [] }
        let blankCount = (calendar.component(.weekday, from: firstDate) - calendar.firstWeekday + 7) % 7
        var cells = [Int?](repeating: nil, count: blankCount) + (1...dayCount).map(Optional.some)
        cells += [Int?](repeating: nil, count: (7 - cells.count % 7) % 7)
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }

    /// 一天。
    private func dayButton(_ day: Int) -> some View {
        let transactionDay = month.value * 100 + day
        let isInRange = range?.contains(transactionDay) == true
        let isEnd = range.map { transactionDay == $0.lowerBound || transactionDay == $0.upperBound } ?? false
        let isTooEarly = earliestDay.map { transactionDay < $0 } ?? false
        return Button { onSelect(transactionDay) } label: {
            VStack(spacing: 3) {
                Text(day, format: .number.locale(locale))
                    .font(.system(.body, design: .serif, weight: isEnd ? .semibold : .regular))
                    .foregroundStyle(
                        isEnd ? AnyShapeStyle(Color(.onAccent))
                            : AnyShapeStyle(isTooEarly ? Color.secondary : Color.primary)
                    )
                    .frame(width: 34, height: 34)
                    .background {
                        if isEnd {
                            HandDrawnBlob(seed: UInt64(transactionDay)).fill(Color.accentColor)
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                if let recordedDays {
                    Circle()
                        .fill(Color.primary.opacity(recordedDays.contains(transactionDay) ? 0.55 : 0))
                        .frame(width: 4, height: 4)
                }
            }
            .frame(maxWidth: .infinity, minHeight: recordedDays == nil ? 40 : 46)
            .background(Color.accentColor.opacity(isInRange && !isEnd ? 0.09 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isTooEarly)
        .accessibilityLabel(
            TransactionDay.date(from: transactionDay, calendar: calendar)?
                .formatted(.dateTime.month().day().locale(locale)) ?? "\(day)"
        )
        .accessibilityAddTraits(isInRange ? .isSelected : [])
        .accessibilityIdentifier("small-ledger-day-\(transactionDay)")
    }
}
