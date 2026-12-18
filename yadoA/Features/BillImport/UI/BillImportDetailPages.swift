import SwiftData
import SwiftUI

// 预览页点进去的几页：分类对应、跳过的、没认出的、为什么不动余额。

/// 分类对应页：左边是原来 App 的分类（或商家），右边是我们的分类；待确认的在前面，点一行换分类。
///
/// 文件自带分类列时，对不上的分类默认按原来的名字新建（标「新」），点一下可以改成已有的分类，改了还能改回新建；
/// 没有分类列的文件（按商家定分类）和名字不合格的，对不上的放「其他」。
struct BillImportCategoriesPage: View {
    @Environment(\.locale) private var locale
    /// 账本的分类：名字、图标和换分类的面板。
    @Query private var categories: [BookkeepingCategory]

    /// 共用文案和格式。
    let text: BillImportText

    /// 导入流程。
    let flow: BillImportFlow

    /// 正在换分类的那一组。
    @State private var editingGroup: BillImportCategoryGroup?

    var body: some View {
        let groups = flow.preview?.categoryGroups ?? []
        let pending = groups.filter(\.isUncertain)
        let matched = groups.filter { !$0.isUncertain }
        let catalog = BookkeepingCategoryCatalog(categories: categories)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                BillImportFootnote(text: text.string("bill_import.categories.intro"))
                    .padding(.bottom, 14)

                if !pending.isEmpty {
                    groupList(pending, catalog: catalog, seed: 61)
                }

                if !matched.isEmpty {
                    if !pending.isEmpty {
                        BillImportSectionHeader(text: text.string("bill_import.categories.matched"))
                            .padding(.top, 12)
                            .padding(.bottom, 8)
                    }
                    groupList(matched, catalog: catalog, seed: 66)
                }

                BillImportFootnote(text: text.string("bill_import.categories.footnote"))
                    .padding(.top, 14)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .readableContentWidth()
        .paperPage()
        .navigationTitle(text.string("bill_import.categories.title"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingGroup) { group in
            categorySelection(for: group, catalog: catalog)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bill-import-categories")
    }

    /// 一框分组：一组一行，行间手绘细线；组多时懒加载。
    private func groupList(
        _ groups: [BillImportCategoryGroup],
        catalog: BookkeepingCategoryCatalog,
        seed: UInt64
    ) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                if index > 0 {
                    BillImportRule(seed: seed &+ UInt64(index % 8), opacity: 0.22)
                        .padding(.horizontal, 14)
                }
                groupRow(group, catalog: catalog)
            }
        }
        .billImportBox(seed: seed, opacity: 0.55, lineWidth: 1.15)
    }

    /// 一行：左边对方的名字和笔数，箭头，右边我们的分类（待确认的标红字）。
    private func groupRow(_ group: BillImportCategoryGroup, catalog: BookkeepingCategoryCatalog) -> some View {
        let item = catalog.resolvedItem(direction: BillImportLedgerStore.entryType(of: group.kind), key: group.target)
        let source = group.source.isEmpty ? text.string("bill_import.categories.unnamed") : group.source
        let countKey = group.kind == .income ? "bill_import.categories.count.income" : "bill_import.count.entries"
        // 要新建的分类还不在账本里：显示它的名字和按名字挑的图标
        let newName = group.createsNew ? group.newCategoryName : nil
        let targetTitle = newName ?? item.title(locale: locale)
        let targetSymbol = newName.map { VoiceToolExecutor.suggestedCategorySymbol(for: $0, locale: locale) } ?? item.symbolName
        return VStack(spacing: 0) {
            groupButton(
                group,
                source: source,
                countKey: countKey,
                targetTitle: targetTitle,
                targetSymbol: targetSymbol,
                seedKey: newName ?? item.key
            )
            // 用户把「新建」改成了已有的分类：这里能改回来
            if let name = group.newCategoryName, !group.createsNew {
                Button {
                    AppHaptics.play(.selection)
                    flow.resetCategory(for: group.id)
                } label: {
                    Text(text.format("bill_import.categories.createNew", name))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bill-import-category-create-new-\(group.id)")
            }
        }
    }

    /// 一组那一行的按钮：点开换分类的面板。
    private func groupButton(
        _ group: BillImportCategoryGroup,
        source: String,
        countKey: String,
        targetTitle: String,
        targetSymbol: String,
        seedKey: String
    ) -> some View {
        Button {
            editingGroup = group
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(source)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(text.format(countKey, text.count(group.count)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(targetTitle)
                        .lineLimit(1)
                    if group.createsNew {
                        Text(text.string("bill_import.categories.new"))
                            .font(.caption2)
                            .foregroundStyle(Color(.ledgerRed))
                    } else if group.isUncertain {
                        Text(text.string("bill_import.categories.pending"))
                            .font(.caption2)
                            .foregroundStyle(Color(.ledgerRed))
                    } else if group.isFallback {
                        Text(text.string("bill_import.categories.fallback"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                BillImportBlobIcon(systemName: targetSymbol, seed: seedKey.handDrawnSeed, size: 28)
                LedgerChevron()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("bill-import-category-\(group.id)")
    }

    /// 换分类的面板：和记账页同一个分类面板，收支方向固定为这一组的方向。
    private func categorySelection(
        for group: BillImportCategoryGroup,
        catalog: BookkeepingCategoryCatalog
    ) -> some View {
        let entryType = BillImportLedgerStore.entryType(of: group.kind)
        return BookkeepingCategorySelectionView(
            entryType: entryType,
            categories: catalog.items(for: entryType),
            selectedKey: group.createsNew ? nil : group.target,
            titleKey: "\(entryType.rawValue).category.selection.title",
            accessibilityPrefix: "bill-import-category-selection",
            onSelectEntryType: { _ in },
            onSelect: { item in
                AppHaptics.play(.selection)
                flow.setCategory(item.key, for: group.id)
                editingGroup = nil
            },
            showsEntryTypeSwitch: false
        )
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// 跳过的页：按原因分组写笔数，开始记账日之后没导入的也列在这里。
struct BillImportSkippedPage: View {
    /// 共用文案和格式。
    let text: BillImportText

    /// 导入流程。
    let flow: BillImportFlow

    var body: some View {
        let skipRows = rows(for: flow.preview)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                BillImportFootnote(text: text.string("bill_import.skipped.intro"))
                LedgerCard(seed: 71) {
                    ForEach(skipRows) { row in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(row.title)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Text(text.format("bill_import.count.entries", text.count(row.count)))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(minHeight: 50)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .readableContentWidth()
        .paperPage()
        .navigationTitle(text.string("bill_import.skipped.title"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bill-import-skipped")
    }

    /// 跳过页的一行：原因和笔数。
    private struct Row: Identifiable {
        /// 已本地化的原因，也当标识。
        let title: String

        /// 笔数。
        let count: Int

        var id: String { title }
    }

    /// 每种原因一行，笔数多的在前；开始记账日之后的放最后。
    private func rows(for preview: BillImportPreview?) -> [Row] {
        guard let preview else { return [] }
        var rows = preview.skippedCounts
            .filter { $0.value > 0 }
            .sorted { lhs, rhs in
                lhs.value == rhs.value ? lhs.key.rawValue < rhs.key.rawValue : lhs.value > rhs.value
            }
            .map { Row(title: text.skipReason($0.key), count: $0.value) }
        if !preview.includesAfterStart, preview.afterStartCount > 0 {
            rows.append(Row(title: text.string("bill_import.skip.afterStart"), count: preview.afterStartCount))
        }
        return rows
    }
}

/// 没认出的页：原样列出这几行和看不懂的地方，下面可以让 AI 照这几行改一次对照表。
struct BillImportFailuresPage: View {
    /// 共用文案和格式。
    let text: BillImportText

    /// 导入流程。
    let flow: BillImportFlow

    /// 最多列出几行，再多的只写还有几行。
    private static let listedRows = 200

    var body: some View {
        let failures = flow.preview?.failures ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                BillImportFootnote(text: text.string("bill_import.failures.intro"))

                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(failures.prefix(Self.listedRows).enumerated()), id: \.offset) { index, failure in
                        if index > 0 {
                            BillImportRule(seed: 82 &+ UInt64(index % 8), opacity: 0.22)
                                .padding(.horizontal, 14)
                        }
                        failureRow(failure)
                    }
                }
                .billImportBox(seed: 81)

                if failures.count > Self.listedRows {
                    BillImportFootnote(text: text.format(
                        "bill_import.failures.more",
                        text.count(failures.count - Self.listedRows)
                    ))
                }

                reviseSection
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .readableContentWidth()
        .paperPage()
        .navigationTitle(text.format("bill_import.failures.title", text.count(failures.count)))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bill-import-failures")
    }

    /// 一行：第几行、看不懂的地方，下面是原样的格子。
    private func failureRow(_ failure: BillImportFailure) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text.format(
                "bill_import.failures.row",
                text.count(failure.sourceRow + 1),
                text.failureReason(failure.reason)
            ))
            .font(.subheadline.weight(.medium))
            Text(verbatim: failure.cells.joined(separator: ", "))
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// 「让 AI 再看看这几行」、补救结果和说明；用完两次后只留说明。
    @ViewBuilder
    private var reviseSection: some View {
        if let outcome = flow.revisionOutcome {
            BillImportFootnote(text: text.revisionOutcome(outcome))
                .accessibilityIdentifier("bill-import-revision-outcome")
        }
        if flow.revisionsLeft > 0 {
            Button {
                flow.reviseFailures()
            } label: {
                HStack(spacing: 8) {
                    if flow.isRevising {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "sparkles")
                            .accessibilityHidden(true)
                    }
                    Text(text.string("bill_import.failures.revise"))
                }
            }
            .buttonStyle(OnboardingChoiceButtonStyle(seed: 86))
            .disabled(!flow.canRevise)
            .accessibilityIdentifier("bill-import-revise")

            BillImportFootnote(text: text.string("bill_import.failures.revise.footnote"))
        } else {
            BillImportFootnote(text: text.format(
                "bill_import.failures.revise.exhausted",
                text.count(BillImportLimits.maxRevisions)
            ))
        }
    }
}

/// 为什么默认不动余额：导入的是过去的账，余额已经是今天的数，再记一遍会多扣。
struct BillImportAccountPage: View {
    /// 共用文案和格式。
    let text: BillImportText

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(text.string("bill_import.account.body1"))
                Text(text.format("bill_import.account.body2", text.string("account.unlinked.name")))
                Text(text.string("bill_import.account.body3"))
                    .foregroundStyle(.secondary)
            }
            .font(.body)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .readableContentWidth()
        .paperPage()
        .navigationTitle(text.string("bill_import.account.title"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("bill-import-account")
    }
}
