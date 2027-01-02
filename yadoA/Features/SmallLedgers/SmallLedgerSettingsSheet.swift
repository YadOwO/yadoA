import SwiftData
import SwiftUI

/// 「账本设置」：右上角「…」打开，一本小账本上设一次就不常动的都在这里。
///
/// 名字、默认记到这本、算进日常各弹一层去改，收起后回到这里，右边写着新的样子；「按日期添加」放好了直接回到账本。
struct SmallLedgerSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 从这里再弹出的一层。
    private enum Destination: String, Identifiable {
        /// 改名。
        case name

        /// 默认记到这本。
        case defaultPeriod

        /// 算不算进日常。
        case counting

        /// 按日期添加。
        case addEntries

        var id: String { rawValue }
    }

    /// 正在设的那本；改了名字、算法，这里跟着变。不在了（在别的设备上删了）时是空的。
    @Query private var ledgers: [SmallLedger]

    /// 确认了删除；这一层收起以后才真的删。
    private let onConfirmDeletion: () -> Void

    /// 再弹出的一层；没有时为 `nil`。
    @State private var destination: Destination?

    /// 是否在问要不要删。
    @State private var isConfirmingDeletion = false

    /// 内容有多高，弹层刚好包住它。
    @State private var contentHeight: CGFloat = 460

    /// - Parameters:
    ///   - ledger: 要设的那本。
    ///   - onConfirmDeletion: 确认了删除。
    init(ledger: SmallLedgerShelf.OpenLedger, onConfirmDeletion: @escaping () -> Void) {
        let id = ledger.id
        _ledgers = Query(filter: #Predicate<SmallLedger> { $0.id == id })
        self.onConfirmDeletion = onConfirmDeletion
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let ledger = ledgers.first {
                    rows(for: ledger)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height + geometry.contentInsets.top
            } action: { _, height in
                contentHeight = height
            }
            .paperPage()
            .navigationTitle(text("smallLedger.settings.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close"), systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("small-ledger-settings-close")
                }
            }
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(contentHeight)])
        .presentationDragIndicator(.visible)
        .sheet(item: $destination) { destination in
            if let ledger = ledgers.first {
                sheet(destination, for: ledger)
            }
        }
        .alert(
            AccountLocalization.formatted("smallLedger.delete.title", value: ledgers.first?.name ?? "", locale: locale),
            isPresented: $isConfirmingDeletion
        ) {
            Button(text("smallLedger.delete.action"), role: .destructive) {
                onConfirmDeletion()
                dismiss()
            }
            Button(text("common.cancel"), role: .cancel) {}
        } message: {
            Text(ledgers.first.map(deletionMessage) ?? "")
        }
    }

    /// 三项设置一个框，「按日期添加」一个框，最下面是删除。
    private func rows(for ledger: SmallLedger) -> some View {
        VStack(spacing: 16) {
            LedgerCard(seed: 61) {
                Button { destination = .name } label: {
                    SmallLedgerRowLabel(title: text("smallLedger.settings.name"), value: ledger.name)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("small-ledger-rename")
                SmallLedgerDefaultRow(ledger: .init(id: ledger.id, name: ledger.name)) { destination = .defaultPeriod }
                Button { destination = .counting } label: {
                    SmallLedgerRowLabel(
                        title: text("smallLedger.counting.title"),
                        detail: text(ledger.countsInMonth
                            ? "smallLedger.counting.month.hint" : "smallLedger.counting.apart.hint"),
                        value: text(ledger.countsInMonth ? "smallLedger.counting.month" : "smallLedger.counting.apart"),
                        isOn: ledger.countsInMonth
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("small-ledger-counting")
            }
            LedgerCard(seed: 62) {
                Button { destination = .addEntries } label: {
                    SmallLedgerRowLabel(
                        title: text("smallLedger.add.title"), detail: text("smallLedger.settings.add.detail")
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("small-ledger-add")
            }
            Button { isConfirmingDeletion = true } label: {
                Text(text("smallLedger.delete.menu"))
                    .foregroundStyle(Color(.ledgerRed))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("small-ledger-delete")
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
    }

    /// 再弹出的那一层。
    @ViewBuilder
    private func sheet(_ destination: Destination, for ledger: SmallLedger) -> some View {
        let openLedger = SmallLedgerShelf.OpenLedger(id: ledger.id, name: ledger.name)
        switch destination {
        case .name:
            SmallLedgerNameSheet(ledger: openLedger) { SmallLedgerShelf.shared.open($0) }
        case .defaultPeriod:
            SmallLedgerDefaultSheet(ledger: openLedger)
        case .counting:
            SmallLedgerCountingSheet(ledger: openLedger, countsInMonth: ledger.countsInMonth)
        case .addEntries:
            // 放好了想看的是账本，两层一起收起
            SmallLedgerAddEntriesView(ledger: openLedger, countsInMonth: ledger.countsInMonth, onAdded: { dismiss() })
        }
    }

    /// 删除前说清楚里面的账会怎样。
    private func deletionMessage(for ledger: SmallLedger) -> String {
        let count = (try? modelContext.fetchCount(AccountTransaction.smallLedgerEntriesDescriptor(id: ledger.id))) ?? 0
        guard count > 0 else { return text("smallLedger.delete.message.empty") }
        return String(
            format: text(ledger.countsInMonth ? "smallLedger.delete.message.month" : "smallLedger.delete.message.apart"),
            locale: locale,
            count
        )
    }

    /// 按应用当前语言解析文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 框里的一行：左边名称，下面可以有一句小字；右边写现状和箭头。「账本设置」和空账本页上的「默认记到这本」共用。
struct SmallLedgerRowLabel: View {
    /// 已本地化的名称。
    let title: String

    /// 名称下面的小字；没有时不写。
    var detail: String?

    /// 右边写的现状；没有时只有箭头。
    var value: String?

    /// 是不是开着：开着时现状写重一点。
    var isOn = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(Color.primary)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(.subheadline.weight(isOn ? .semibold : .regular))
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
                    .multilineTextAlignment(.trailing)
            }
            LedgerChevron()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
