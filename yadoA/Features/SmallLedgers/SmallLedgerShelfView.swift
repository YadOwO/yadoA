import SwiftData
import SwiftUI

/// 「多账本」：首页左上角小本子点开的半屏，一排小本子，点一本就翻到那本，末尾是「新建」。
///
/// 一本都没建过时下面写一句多账本是干什么用的，建过就不再写。
struct SmallLedgerShelfView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 首页汇总框的眼睛：藏着金额时封面底下只写笔数。
    @AppStorage("home.summary.amountsVisible") private var areAmountsVisible = false

    /// 全部小账本，先建的在前。
    @Query(sort: \SmallLedger.createdAt) private var ledgers: [SmallLedger]

    /// 小账本里的流水，算每本一共花了多少。
    @Query(filter: #Predicate<AccountTransaction> { $0.smallLedgerID != nil }) private var ledgerEntries: [AccountTransaction]

    /// 本月算进每月收支的流水，写在日常下面。
    @Query private var monthEntries: [AccountTransaction]

    /// 现在翻开的小账本；`nil` 是日常。
    let openLedgerID: UUID?

    /// 点了一本：翻过去；`nil` 是日常。
    let onOpen: (SmallLedgerShelf.OpenLedger?) -> Void

    /// 是否打开新建。
    @State private var isCreating = false

    /// 建好还没翻过去的一本：等新建的弹层收起来再翻。
    @State private var createdLedger: SmallLedgerShelf.OpenLedger?

    /// 是否打开会员页。
    @State private var isMembershipPresented = false

    /// 点了「默认记到日本旅行」那一行，要改的那本。
    @State private var defaultRequest: SmallLedgerDefaultRequest?

    /// 创建这一层。
    ///
    /// - Parameters:
    ///   - openLedgerID: 现在翻开的小账本。
    ///   - today: 今天，决定日常下面写哪个月的支出。
    ///   - calendar: 取时区用的日历。
    ///   - onOpen: 点了一本。
    init(
        openLedgerID: UUID?,
        today: Date = .now,
        calendar: Calendar = .current,
        onOpen: @escaping (SmallLedgerShelf.OpenLedger?) -> Void
    ) {
        self.openLedgerID = openLedgerID
        self.onOpen = onOpen
        let month = TransactionDay.encode(today, calendar: calendar) / 100
        _monthEntries = Query(
            AccountTransaction.bookkeepingEntriesDescriptor(
                from: month * 100, through: month * 100 + 99, entryType: .expense
            )
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    shelf
                    if ledgers.isEmpty {
                        Text(text("smallLedger.intro"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineSpacing(4)
                            .padding(.horizontal, 30)
                            .padding(.top, 24)
                            .accessibilityIdentifier("small-ledger-intro")
                    }
                    SmallLedgerDefaultLine { defaultRequest = SmallLedgerDefaultRequest(ledger: $0) }
                }
                .padding(.bottom, 24)
            }
            .paperPage()
            .navigationTitle(text("smallLedger.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close"), systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $isCreating, onDismiss: openCreatedLedger) {
            SmallLedgerNameSheet(ledger: nil) { createdLedger = $0 }
        }
        .sheet(item: $defaultRequest) { SmallLedgerDefaultSheet(ledger: $0.ledger) }
        .membershipSheet(isPresented: $isMembershipPresented)
    }

    /// 一排小本子；翻开的那本滚到看得见的地方。
    private var shelf: some View {
        let totals = Self.expenseTotals(of: ledgerEntries)
        let counts = Dictionary(grouping: ledgerEntries, by: \.smallLedgerID).mapValues(\.count)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    book(
                        id: nil,
                        name: text("smallLedger.daily"),
                        kind: .daily,
                        caption: areAmountsVisible
                            ? "\(monthTitle) \(amount(monthEntries.reduce(Decimal.zero) { $0 + ($1.amount ?? 0) }))"
                            : monthTitle
                    )
                    ForEach(ledgers) { ledger in
                        let count = counts[ledger.id] ?? 0
                        book(
                            id: ledger.id,
                            name: ledger.name,
                            kind: .ledger,
                            caption: count == 0
                                ? text("smallLedger.shelf.empty")
                                : areAmountsVisible
                                ? amount(totals[ledger.id] ?? 0)
                                : String(format: text("smallLedger.page.count"), locale: locale, count)
                        )
                    }
                    createButton
                }
                .padding(.horizontal, 26)
                .padding(.top, 22)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.hidden)
            .onAppear {
                guard let openLedgerID else { return }
                proxy.scrollTo(openLedgerID.uuidString, anchor: .center)
            }
        }
    }

    /// 一本。
    private func book(id: UUID?, name: String, kind: SmallLedgerCover.Kind, caption: String) -> some View {
        let isOpen = id == openLedgerID
        return Button {
            AppHaptics.play(.tap)
            onOpen(id.map { SmallLedgerShelf.OpenLedger(id: $0, name: name) })
            dismiss()
        } label: {
            VStack(spacing: 3) {
                SmallLedgerCover(
                    name: name,
                    kind: kind,
                    seed: id?.uuidString.handDrawnSeed ?? 40,
                    isOpen: isOpen
                )
                // 翻开的那本从架子上抽出来一点
                .offset(y: isOpen ? -9 : 0)
                .padding(.bottom, 12)
                Text(name)
                    .font(.system(.subheadline, design: .serif, weight: .semibold))
                    .lineLimit(1)
                Text(caption)
                    .font(.system(.caption, design: .serif))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 98)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(id?.uuidString ?? "daily")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .accessibilityIdentifier(id.map { "small-ledger-\($0.uuidString.lowercased())" } ?? "small-ledger-daily")
    }

    /// 末尾的「新建」：第一本免费，再建要会员，没开通的点了打开会员页。
    private var createButton: some View {
        Button {
            AppHaptics.play(.tap)
            if canCreate { isCreating = true } else { isMembershipPresented = true }
        } label: {
            VStack(spacing: 3) {
                SmallLedgerCover(name: "", kind: .blank, seed: 97)
                    .padding(.bottom, 12)
                Text(text("smallLedger.create"))
                    .font(.system(.subheadline, design: .serif, weight: .semibold))
                if !canCreate { MembershipBadge() }
            }
            .frame(width: 98)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("small-ledger-create")
        .accessibilityHint(canCreate ? "" : text("membership.locked.hint"))
    }

    /// 现在能不能再建一本；预览里没有会员状态时按会员算。
    private var canCreate: Bool {
        SmallLedgerPolicy.canCreate(existingCount: ledgers.count, isMember: membership?.isMember ?? true)
    }

    /// 新建的弹层收起来以后翻到新的一本。
    private func openCreatedLedger() {
        guard let createdLedger else { return }
        self.createdLedger = nil
        onOpen(createdLedger)
        dismiss()
    }

    /// 本月的名字，例如「12月」。
    private var monthTitle: String {
        Date.now.formatted(.dateTime.month(.abbreviated).locale(locale))
    }

    /// 封面底下的金额，不写小数。
    private func amount(_ value: Decimal) -> String {
        value.formatted(.currency(code: currencyCode).precision(.fractionLength(0)).presentation(.narrow).locale(locale))
    }

    /// 每本一共花了多少；只有收入、没有支出的写 0。
    static func expenseTotals(of entries: [AccountTransaction]) -> [UUID: Decimal] {
        var totals: [UUID: Decimal] = [:]
        for entry in entries {
            guard let ledgerID = entry.smallLedgerID else { continue }
            totals[ledgerID, default: 0] += entry.transactionType == .expense ? (entry.amount ?? 0) : 0
        }
        return totals
    }

    /// 按应用当前语言解析文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
