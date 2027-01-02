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

    /// 放好了；为空时只收起这一层。
    private let onAdded: (() -> Void)?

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
    ///   - onAdded: 放好了，由它来收起；为空时只收起这一层。
    init(
        ledger: SmallLedgerShelf.OpenLedger,
        countsInMonth: Bool,
        calendar: Calendar = .current,
        onAdded: (() -> Void)? = nil
    ) {
        self.onAdded = onAdded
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
                onAdded: { if let onAdded { onAdded() } else { dismiss() } }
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
