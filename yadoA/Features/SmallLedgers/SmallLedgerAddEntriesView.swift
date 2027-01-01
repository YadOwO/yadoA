import SwiftData
import SwiftUI

/// 「按日期添加」：在日历上点开始和结束两天，把这几天记过的账一次放进这本。
///
/// 默认全部勾上；自动记的（周期记账、订阅扣费，例如房租）和已经在别的小账本里的不勾，要的话自己点。
struct SmallLedgerAddEntriesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 要放进哪本。
    let ledger: SmallLedgerShelf.OpenLedger

    /// 这本算不算进每月；单独算的，放进来以后日常里就看不到了，按钮上面提醒一句。
    let countsInMonth: Bool

    /// 日历现在停在哪个月。
    @State private var month: HomeMonth

    /// 先点的那天。
    @State private var firstDay: Int?

    /// 后点的那天；只点了一天时为 `nil`，按这一天算。
    @State private var secondDay: Int?

    /// - Parameters:
    ///   - ledger: 要放进哪本。
    ///   - countsInMonth: 这本算不算进每月。
    ///   - calendar: 决定打开时停在哪个月。
    init(ledger: SmallLedgerShelf.OpenLedger, countsInMonth: Bool, calendar: Calendar = .current) {
        self.ledger = ledger
        self.countsInMonth = countsInMonth
        _month = State(initialValue: HomeMonth.containing(.now, calendar: calendar, locale: .current))
    }

    /// 选好的日期范围；还没点时为 `nil`，倒着点也行。
    private var range: ClosedRange<Int>? {
        guard let firstDay else { return nil }
        let other = secondDay ?? firstDay
        return min(firstDay, other)...max(firstDay, other)
    }

    var body: some View {
        NavigationStack {
            SmallLedgerEntryPicker(
                ledger: ledger,
                countsInMonth: countsInMonth,
                range: range,
                onAdded: { dismiss() }
            ) {
                SmallLedgerRangeCalendar(month: $month, range: range, onSelect: select)
            }
            // 换了范围就从头勾选
            .id(range.map { "\($0.lowerBound)-\($0.upperBound)" } ?? "none")
            .paperPage()
            .navigationTitle(AccountLocalization.string("smallLedger.add.title", locale: locale))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AccountLocalization.string("common.cancel", locale: locale), systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    /// 点了一天：第一下是一头，第二下是另一头，第三下重新选。
    private func select(_ day: Int) {
        AppHaptics.play(.selection)
        if firstDay != nil, secondDay == nil {
            secondDay = day
        } else {
            firstDay = day
            secondDay = nil
        }
    }
}

/// 选日期范围用的月历：记过账的日子下面有一个点，选中的一段连成一条淡墨。
private struct SmallLedgerRangeCalendar: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var environmentCalendar

    /// 停在哪个月。
    @Binding var month: HomeMonth

    /// 选好的范围。
    let range: ClosedRange<Int>?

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
                Text(month.formatted(locale: locale, calendar: calendar))
                    .font(.system(.headline, design: .serif))
                    .frame(maxWidth: .infinity)
                flipButton(by: 1, systemImage: "chevron.right", titleKey: "home.calendar.next_month")
            }
            SmallLedgerCalendarGrid(month: month, range: range, calendar: calendar, onSelect: onSelect)
        }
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

/// 月历的格子；按月查哪几天记过账。
private struct SmallLedgerCalendarGrid: View {
    @Environment(\.locale) private var locale

    /// 这个月的收支，只看哪几天有。
    @Query private var entries: [AccountTransaction]

    /// 停在哪个月。
    private let month: HomeMonth

    /// 选好的范围。
    private let range: ClosedRange<Int>?

    /// 排格子用的公历。
    private let calendar: Calendar

    /// 点了一天。
    private let onSelect: (Int) -> Void

    init(month: HomeMonth, range: ClosedRange<Int>?, calendar: Calendar, onSelect: @escaping (Int) -> Void) {
        self.month = month
        self.range = range
        self.calendar = calendar
        self.onSelect = onSelect
        _entries = Query(AccountTransaction.bookkeepingEntriesDescriptor(
            from: month.value * 100, through: month.value * 100 + 99, includesKeptApart: true
        ))
    }

    var body: some View {
        let recordedDays = Set(entries.map(\.transactionDay))
        let firstDate = month.firstDate(calendar: calendar)
        let dayCount = firstDate.flatMap { calendar.range(of: .day, in: .month, for: $0)?.count } ?? 0
        let blankCount = firstDate.map {
            (calendar.component(.weekday, from: $0) - calendar.firstWeekday + 7) % 7
        } ?? 0
        VStack(spacing: 4) {
            // 星期单独一行，不和日期放进同一个网格：两边的编号重了，1 到 6 号会画不出来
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
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
                // 空格用负数编号，同样不和日期重
                ForEach(-blankCount..<0, id: \.self) { _ in
                    Color.clear.frame(height: 1).accessibilityHidden(true)
                }
                ForEach(Array(1...max(dayCount, 1)), id: \.self) { day in
                    dayButton(day, isRecorded: recordedDays.contains(month.value * 100 + day))
                }
            }
        }
    }

    /// 一天。
    private func dayButton(_ day: Int, isRecorded: Bool) -> some View {
        let transactionDay = month.value * 100 + day
        let isInRange = range?.contains(transactionDay) == true
        let isEnd = range.map { transactionDay == $0.lowerBound || transactionDay == $0.upperBound } ?? false
        return Button { onSelect(transactionDay) } label: {
            VStack(spacing: 3) {
                Text(day, format: .number.locale(locale))
                    .font(.system(.body, design: .serif, weight: isEnd ? .semibold : .regular))
                    .foregroundStyle(isEnd ? Color(.onAccent) : Color.primary)
                    .frame(width: 34, height: 34)
                    .background { if isEnd { HandDrawnBlob(seed: UInt64(transactionDay)).fill(Color.accentColor) } }
                Circle()
                    .fill(Color.primary.opacity(isRecorded ? 0.55 : 0))
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Color.accentColor.opacity(isInRange && !isEnd ? 0.09 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            TransactionDay.date(from: transactionDay, calendar: calendar)?
                .formatted(.dateTime.month().day().locale(locale)) ?? "\(day)"
        )
        .accessibilityAddTraits(isInRange ? .isSelected : [])
        .accessibilityIdentifier("small-ledger-day-\(transactionDay)")
    }
}

/// 选好日期后列出这几天的每一笔，勾上的放进这本；上面留出放日历的位置。
private struct SmallLedgerEntryPicker<Header: View>: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.modelContext) private var modelContext
    @Environment(\.ledgerCurrencyCode) private var currencyCode

    /// 这几天的收支，包括已经在别的小账本里的。
    @Query private var entries: [AccountTransaction]

    /// 分类名称和图标。
    @Query private var categories: [BookkeepingCategory]

    /// 小账本的名字，写在已经在别本里的那几笔后面。
    @Query private var ledgers: [SmallLedger]

    /// 要放进哪本。
    let ledger: SmallLedgerShelf.OpenLedger

    /// 这本算不算进每月。
    let countsInMonth: Bool

    /// 选好的范围。
    let range: ClosedRange<Int>?

    /// 放好了。
    let onAdded: () -> Void

    /// 列表上面的日历。
    let header: Header

    /// 和默认勾选不一样的那几笔：点一下就反过来。
    @State private var toggledIDs: Set<UUID> = []

    /// 最近一次保存是否失败。
    @State private var didFail = false

    init(
        ledger: SmallLedgerShelf.OpenLedger,
        countsInMonth: Bool,
        range: ClosedRange<Int>?,
        onAdded: @escaping () -> Void,
        @ViewBuilder header: () -> Header
    ) {
        self.ledger = ledger
        self.countsInMonth = countsInMonth
        self.range = range
        self.onAdded = onAdded
        self.header = header()
        _entries = Query(AccountTransaction.bookkeepingEntriesDescriptor(
            from: range?.lowerBound ?? 0, through: range?.upperBound ?? 0, includesKeptApart: true
        ))
        _categories = Query()
    }

    var body: some View {
        let candidates = entries.filter { $0.smallLedgerID != ledger.id }
        let selectedIDs = candidates.filter(isSelected).map(\.id)
        List {
            Section { header }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
            Section {
                ForEach(candidates) { entry in
                    row(entry)
                        .ledgerRow(seed: entry.id.handDrawnSeed, showsRule: entry.id != candidates.last?.id)
                }
            } footer: {
                if range == nil {
                    hint("smallLedger.add.pick_days")
                } else if candidates.isEmpty {
                    hint("smallLedger.add.none")
                }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 8, for: .scrollContent)
        .readableListWidth()
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if didFail {
                    Text(text("smallLedger.save_failed")).font(.footnote).foregroundStyle(Color(.ledgerRed))
                } else if !countsInMonth, !selectedIDs.isEmpty {
                    Text(text("smallLedger.add.leaves_daily")).font(.footnote).foregroundStyle(.secondary)
                }
                Button(AccountLocalization.formatted(
                    "smallLedger.add.action", value: "\(selectedIDs.count)", locale: locale
                )) { add(selectedIDs) }
                    .buttonStyle(InkCapsuleButtonStyle(isFullWidth: true))
                    .disabled(selectedIDs.isEmpty)
                    .accessibilityIdentifier("small-ledger-add-confirm")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(maxWidth: ReadableContentWidth.maxContentWidth)
            .frame(maxWidth: .infinity)
            .background(Color(.paperBackground))
        }
    }

    /// 默认勾不勾：自己记的、还在日常里的才勾。
    private func isSelectedByDefault(_ entry: AccountTransaction) -> Bool {
        entry.recurringRuleID == nil && entry.smallLedgerID == nil
    }

    /// 现在勾没勾。
    private func isSelected(_ entry: AccountTransaction) -> Bool {
        isSelectedByDefault(entry) != toggledIDs.contains(entry.id)
    }

    /// 一笔。
    private func row(_ entry: AccountTransaction) -> some View {
        let catalog = BookkeepingCategoryCatalog(categories: categories)
        let presentation = HomeOverviewPresentation.row(
            for: entry, locale: locale, calendar: calendar, catalog: catalog
        )
        let isOn = isSelected(entry)
        return Button {
            AppHaptics.play(.selection)
            toggledIDs.formSymmetricDifference([entry.id])
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                VStack(alignment: .leading, spacing: 2) {
                    Text(presentation?.title ?? "")
                        .lineLimit(1)
                    Text(detail(of: entry))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(presentation?.formattedAmount ?? "")
                    .font(.system(.body, design: .serif))
                    .monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// 第二行小字：日期；自动记的、已经在别本里的写明，看得出为什么没勾。
    private func detail(of entry: AccountTransaction) -> String {
        var parts: [String] = []
        if let date = TransactionDay.date(from: entry.transactionDay, calendar: calendar, locale: locale) {
            parts.append(date.formatted(.dateTime.month().day().locale(locale)))
        }
        if entry.recurringRuleID != nil { parts.append(text("smallLedger.add.automatic")) }
        if let name = ledgers.first(where: { $0.id == entry.smallLedgerID })?.name {
            parts.append(AccountLocalization.formatted("smallLedger.add.in_other", value: name, locale: locale))
        }
        return parts.joined(separator: " · ")
    }

    /// 把勾上的放进这本。
    private func add(_ ids: [UUID]) {
        do {
            try LocalSmallLedgerRepository(container: modelContext.container).move(ids, to: ledger.id)
            AppHaptics.play(.success)
            onAdded()
        } catch {
            AppHaptics.play(.error)
            didFail = true
        }
    }

    /// 列表空着时的一句提示。
    private func hint(_ key: String) -> some View {
        Text(text(key))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
    }

    /// 按应用当前语言解析文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
