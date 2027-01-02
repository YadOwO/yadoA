import SwiftData
import SwiftUI

/// 本月的支出，分成「不含这本」和「这本里的」两份，给「算进日常」的画用；和这本现在算不算无关。
struct SmallLedgerMonthExpense {
    /// 不含这本时，本月的支出。
    let base: Decimal

    /// 这本里记在本月的支出。
    let ledger: Decimal

    /// 本月全部支出的查询，单独算的也读出来，由初始化方法分开。
    static func descriptor(today: Date = .now, calendar: Calendar = .current) -> FetchDescriptor<AccountTransaction> {
        let month = TransactionDay.encode(today, calendar: calendar) / 100
        return AccountTransaction.bookkeepingEntriesDescriptor(
            from: month * 100, through: month * 100 + 99, entryType: .expense, includesKeptApart: true
        )
    }

    /// 按所在的账本分开相加。
    ///
    /// - Parameters:
    ///   - entries: 本月全部支出。
    ///   - ledgerID: 正在看的小账本；还没建时为 `nil`。
    init(entries: [AccountTransaction], ledgerID: UUID?) {
        var base = Decimal.zero
        var ledger = Decimal.zero
        for entry in entries {
            let amount = entry.amount ?? 0
            if let ledgerID, entry.smallLedgerID == ledgerID {
                ledger += amount
            } else if !entry.isKeptApart {
                base += amount
            }
        }
        self.base = base
        self.ledger = ledger
    }
}

/// 新建一本，或给一本改名。新建时下面多一块「算进日常」，默认不算。
struct SmallLedgerNameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext

    /// 全部小账本，用来拦下重名。
    @Query private var ledgers: [SmallLedger]

    /// 本月的支出，给「算进日常」的画用。
    @Query private var monthEntries: [AccountTransaction]

    /// 要改名的那本；新建时为 `nil`。
    let ledger: SmallLedgerShelf.OpenLedger?

    /// 保存好了，带回这本的标识和新名字。
    let onSaved: (SmallLedgerShelf.OpenLedger) -> Void

    /// 正在写的名字。
    @State private var name: String

    /// 算不算进每月。
    @State private var countsInMonth = false

    /// 最近一次保存是否失败。
    @State private var didFail = false

    @FocusState private var isNameFocused: Bool

    /// - Parameters:
    ///   - ledger: 要改名的那本；新建时传 `nil`。
    ///   - onSaved: 保存好了。
    init(ledger: SmallLedgerShelf.OpenLedger?, onSaved: @escaping (SmallLedgerShelf.OpenLedger) -> Void) {
        self.ledger = ledger
        self.onSaved = onSaved
        _name = State(initialValue: ledger?.name ?? "")
        _monthEntries = Query(SmallLedgerMonthExpense.descriptor())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    nameField
                    if let problem {
                        Text(problem)
                            .font(.footnote)
                            .foregroundStyle(Color(.ledgerRed))
                            .accessibilityIdentifier("small-ledger-name-problem")
                    }
                    if ledger == nil {
                        let expense = SmallLedgerMonthExpense(entries: monthEntries, ledgerID: nil)
                        SmallLedgerCountingView(
                            name: SmallLedger.sanitizedName(name) ?? "",
                            seed: 47,
                            monthExpense: expense.base,
                            ledgerMonthExpense: 0,
                            showsTitle: true,
                            countsInMonth: $countsInMonth
                        )
                    }
                    Button(text(ledger == nil ? "smallLedger.create" : "common.save"), action: save)
                        .buttonStyle(InkCapsuleButtonStyle(isFullWidth: true))
                        .disabled(!canSave)
                        .accessibilityIdentifier("small-ledger-save")
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
            .paperPage()
            .navigationTitle(text(ledger == nil ? "smallLedger.create.title" : "smallLedger.rename"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.cancel"), systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents(ledger == nil ? [.large] : [.medium])
        .presentationDragIndicator(.visible)
        .onAppear { isNameFocused = true }
    }

    /// 名字：居中写在一条墨线上，灰字里带着例子。
    private var nameField: some View {
        VStack(spacing: 6) {
            TextField(text("smallLedger.name.placeholder"), text: $name)
                .font(.system(.title2, design: .serif, weight: .medium))
                .multilineTextAlignment(.center)
                .submitLabel(.done)
                .focused($isNameFocused)
                .onSubmit(save)
                .onChange(of: name) { _, value in
                    didFail = false
                    // 拼音还没选字时也算字数，超出一点不截断，由 `canSave` 拦下，免得打断输入法
                    if value.count > SmallLedger.maxNameLength * 2 {
                        name = String(value.prefix(SmallLedger.maxNameLength * 2))
                    }
                }
                .accessibilityIdentifier("small-ledger-name")
            HandDrawnRule(seed: 9)
                .stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                .frame(height: 3)
                .accessibilityHidden(true)
        }
        .padding(.top, 12)
    }

    /// 名字为什么不能用；还没写、能用时为 `nil`。
    private var problem: String? {
        if didFail { return text("smallLedger.save_failed") }
        guard let cleaned = SmallLedger.sanitizedName(name) else { return nil }
        if cleaned.count > SmallLedger.maxNameLength {
            return AccountLocalization.formatted(
                "smallLedger.name.too_long", value: "\(SmallLedger.maxNameLength)", locale: locale
            )
        }
        return isTaken(cleaned) ? text("smallLedger.name.taken") : nil
    }

    /// 能不能保存。
    private var canSave: Bool {
        guard let cleaned = SmallLedger.sanitizedName(name) else { return false }
        return cleaned.count <= SmallLedger.maxNameLength && !isTaken(cleaned)
    }

    /// 是不是和已有的一本、或「日常」重名。
    private func isTaken(_ name: String) -> Bool {
        name == text("smallLedger.daily") || ledgers.contains { $0.id != ledger?.id && $0.name == name }
    }

    /// 保存并收起；失败时留在这里，可以再试。
    private func save() {
        guard canSave, let cleaned = SmallLedger.sanitizedName(name) else { return }
        let repository = LocalSmallLedgerRepository(container: modelContext.container)
        do {
            let id: UUID
            if let ledger {
                try repository.rename(ledger.id, to: cleaned)
                id = ledger.id
            } else {
                id = try repository.create(name: cleaned, countsInMonth: countsInMonth)
            }
            AppHaptics.play(.success)
            onSaved(SmallLedgerShelf.OpenLedger(id: id, name: cleaned))
            dismiss()
        } catch {
            AppHaptics.play(.error)
            didFail = true
        }
    }

    /// 按应用当前语言解析文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 「算进日常」：改一本算不算，选了马上生效。
struct SmallLedgerCountingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext

    /// 本月的支出，给画用。
    @Query private var monthEntries: [AccountTransaction]

    /// 要改的那本。
    let ledger: SmallLedgerShelf.OpenLedger

    /// 现在的算法；改了马上保存，失败时退回来。
    @State private var countsInMonth: Bool

    /// 没存上时弹在这一层里的轻提示。
    @State private var toast: AppToast?

    /// - Parameters:
    ///   - ledger: 要改的那本。
    ///   - countsInMonth: 它现在算不算进每月。
    init(ledger: SmallLedgerShelf.OpenLedger, countsInMonth: Bool) {
        self.ledger = ledger
        _countsInMonth = State(initialValue: countsInMonth)
        _monthEntries = Query(SmallLedgerMonthExpense.descriptor())
    }

    var body: some View {
        NavigationStack {
            let expense = SmallLedgerMonthExpense(entries: monthEntries, ledgerID: ledger.id)
            ScrollView {
                SmallLedgerCountingView(
                    name: ledger.name,
                    seed: ledger.id.uuidString.handDrawnSeed,
                    monthExpense: expense.base,
                    ledgerMonthExpense: expense.ledger,
                    countsInMonth: Binding(get: { countsInMonth }, set: { save($0) })
                )
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
            .paperPage()
            .appToast($toast)
            .navigationTitle(AccountLocalization.string("smallLedger.counting.title", locale: locale))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AccountLocalization.string("common.close", locale: locale), systemImage: "checkmark") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    /// 保存新的算法。
    private func save(_ value: Bool) {
        let previous = countsInMonth
        countsInMonth = value
        do {
            try LocalSmallLedgerRepository(container: modelContext.container).setCountsInMonth(value, for: ledger.id)
        } catch {
            countsInMonth = previous
            AppHaptics.play(.error)
            toast = .error(AccountLocalization.string("smallLedger.save_failed", locale: locale))
        }
    }
}
