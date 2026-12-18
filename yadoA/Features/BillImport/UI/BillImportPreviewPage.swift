import SwiftData
import SwiftUI

/// 预览页：先看总数，有问题的点进去看。
///
/// 最上面是能导入多少笔、什么时间段、支出收入合计，下面一行核对结果；再下面分类、跳过、没认出、开始记账日、账户
/// 各一行，点进去看细节；然后是最近几笔。底部固定「导入 N 笔」和「导入后 7 天内可以撤销」。
struct BillImportPreviewPage: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 账本的分类：最近几笔的图标和名字。
    @Query private var categories: [BookkeepingCategory]

    /// 共用文案和格式。
    let text: BillImportText

    /// 导入流程。
    let flow: BillImportFlow

    /// 点了预览说明里的「去登录」。
    let onRequestSignIn: () -> Void

    /// 最近几笔显示几笔。
    private static let recentCount = 5

    var body: some View {
        if let preview = flow.preview {
            content(preview)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 分类目录。
    private var catalog: BookkeepingCategoryCatalog {
        BookkeepingCategoryCatalog(categories: categories)
    }

    /// 有预览时的整页。
    private func content(_ preview: BillImportPreview) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                summary(preview)

                if let notice = flow.notice {
                    noticeView(notice)
                        .padding(.top, 12)
                }

                details(preview)
                    .padding(.top, 12)

                if !flow.ignoredSheets.isEmpty {
                    BillImportFootnote(text: text.ignoredSheetsLine(flow.ignoredSheets))
                        .padding(.top, 10)
                        .accessibilityIdentifier("bill-import-preview-ignored-sheets")
                }

                if !preview.entries.isEmpty {
                    BillImportSectionHeader(text: text.string("bill_import.preview.recent"))
                        .padding(.top, 12)
                        .padding(.bottom, 8)
                    recentEntries(preview)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .readableContentWidth()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomBar(preview)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bill-import-preview")
    }

    // MARK: - 汇总

    /// 汇总框：能导入几笔、日期范围、支出收入合计、核对结果。
    private func summary(_ preview: BillImportPreview) -> some View {
        let count = preview.entries.count
        let transition: ContentTransition = reduceMotion ? .identity : .numericText(value: Double(count))
        return VStack(alignment: .leading, spacing: 0) {
            Text(text.string("bill_import.preview.count.title"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(text.count(count))
                    .font(.system(size: 40, design: .serif))
                    .monospacedDigit()
                    .contentTransition(transition)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: count)
                Text(text.string("bill_import.preview.count.unit"))
                    .font(.title3)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("bill-import-preview-count")

            if let firstDay = preview.firstDay, let lastDay = preview.lastDay {
                Text(text.format(
                    "bill_import.preview.range",
                    text.day(firstDay, template: "yMMMd"),
                    text.day(lastDay, template: "yMMMd")
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            } else {
                Text(text.string("bill_import.preview.empty"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            BillImportRule(seed: 42, opacity: 0.3)
                .padding(.top, 12)

            HStack(spacing: 16) {
                total(title: text.string("bill_import.preview.expense"), amount: preview.expenseTotal)
                HandDrawnRule(seed: 43, axis: .vertical)
                    .stroke(Color.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .frame(width: 3)
                    .accessibilityHidden(true)
                total(title: text.string("bill_import.preview.income"), amount: preview.incomeTotal)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 12)

            BillImportRule(seed: 44, opacity: 0.3)
                .padding(.top, 12)

            checkLine(preview.check)
                .padding(.top, 12)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .billImportBox(seed: 41, cornerRadius: 24, opacity: 0.6, lineWidth: 1.2)
    }

    /// 支出或收入合计。
    private func total(title: String, amount: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(text.money(amount))
                .font(.system(.title3, design: .serif))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// 核对结果：对上了是红勾，合计对不上是一个提醒记号，不拦着导入。
    @ViewBuilder
    private func checkLine(_ check: BillImportCheck) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if case .totalsMismatch = check {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(Color(.ledgerRed))
                    .accessibilityHidden(true)
            } else {
                HandDrawnTick()
                    .frame(width: 18, height: 11)
                    .accessibilityHidden(true)
            }
            Text(text.check(check))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("bill-import-preview-check")
    }

    /// 没用上 AI 的说明；没登录时多一个「去登录」。
    private func noticeView(_ notice: BillImportNotice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(text.notice(notice))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if notice == .signInForCategories {
                Button(text.string("bill_import.signIn.action"), action: onRequestSignIn)
                    .font(.footnote.weight(.semibold))
                    .padding(.leading, 26)
                    .accessibilityIdentifier("bill-import-notice-sign-in")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .billImportBox(seed: 45, cornerRadius: 16, opacity: 0.35, lineWidth: 1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bill-import-preview-notice")
    }

    // MARK: - 明细入口

    /// 分类、跳过、没认出、开始记账日、账户。
    private func details(_ preview: BillImportPreview) -> some View {
        let skippedCount = preview.skippedCounts.values.reduce(0, +)
        return LedgerCard(seed: 46) {
            if !preview.categoryGroups.isEmpty {
                NavigationLink(value: BillImportRoute.categories) {
                    BillImportLinkRow(title: text.string("bill_import.preview.categories")) {
                        categoryValue(preview.categoryGroups)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bill-import-preview-categories")
            }

            if !preview.newCategories.isEmpty {
                NavigationLink(value: BillImportRoute.categories) {
                    HStack(spacing: 10) {
                        Text(text.newCategoriesLine(preview.newCategories))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        LedgerChevron()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bill-import-preview-new-categories")
            }

            if skippedCount > 0 || hiddenAfterStartCount(preview) > 0 {
                NavigationLink(value: BillImportRoute.skipped) {
                    BillImportLinkRow(title: text.string("bill_import.preview.skipped")) {
                        Text(text.format("bill_import.count.entries", text.count(skippedCount + hiddenAfterStartCount(preview))))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bill-import-preview-skipped")
            }

            if !preview.failures.isEmpty {
                NavigationLink(value: BillImportRoute.failures) {
                    BillImportLinkRow(title: text.string("bill_import.preview.failures")) {
                        Text(text.format("bill_import.count.entries", text.count(preview.failures.count)))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bill-import-preview-failures")
            }

            if let startDay = preview.startDay, preview.afterStartCount > 0 {
                startDayRow(preview, startDay: startDay)
            }

            NavigationLink(value: BillImportRoute.account) {
                BillImportLinkRow(title: text.string("bill_import.preview.account")) {
                    Text(text.string("bill_import.preview.account.value"))
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("bill-import-preview-account")
        }
    }

    /// 开始记账日之后、这次不导入的笔数；选了也导入时为 0。
    private func hiddenAfterStartCount(_ preview: BillImportPreview) -> Int {
        preview.includesAfterStart ? 0 : preview.afterStartCount
    }

    /// 分类那一行右边：几个对好，待确认的用账本红写出来。
    private func categoryValue(_ groups: [BillImportCategoryGroup]) -> some View {
        let pending = groups.filter(\.isUncertain).count
        let matched = groups.count - pending
        return HStack(spacing: 0) {
            Text(text.format("bill_import.preview.categories.matched", text.count(matched)))
            if pending > 0 {
                Text(text.string("bill_import.list.separator"))
                Text(text.format("bill_import.preview.categories.pending", text.count(pending)))
                    .foregroundStyle(Color(.ledgerRed))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    /// 开始记账日：说明这之后的默认不导入，一个开关改成也导入。
    private func startDayRow(_ preview: BillImportPreview, startDay: Int) -> some View {
        let key = preview.includesAfterStart ? "bill_import.preview.start.included" : "bill_import.preview.start.excluded"
        let message = text.format(key, text.day(startDay), text.count(preview.afterStartCount))
        return VStack(alignment: .leading, spacing: 6) {
            Text(text.string("bill_import.preview.start.title"))
                .foregroundStyle(.primary)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: Binding(
                get: { preview.includesAfterStart },
                set: { flow.setIncludesAfterStart($0) }
            )) {
                Text(text.string("bill_import.preview.start.toggle"))
                    .font(.subheadline)
            }
            .disabled(flow.isRevising || flow.isImporting)
            .accessibilityIdentifier("bill-import-preview-after-start")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 最近几笔

    /// 按日期从新到旧的前几笔。
    private func recentEntries(_ preview: BillImportPreview) -> some View {
        let catalog = self.catalog
        return LedgerCard(seed: 51) {
            ForEach(Array(preview.entries.prefix(Self.recentCount).enumerated()), id: \.offset) { _, entry in
                entryRow(entry, catalog: catalog)
            }
        }
    }

    /// 一笔：分类图标、备注（没有备注写分类名）、日期和分类、金额。
    private func entryRow(_ entry: BillImportEntry, catalog: BookkeepingCategoryCatalog) -> some View {
        let candidate = entry.candidate
        let item = catalog.resolvedItem(
            direction: BillImportLedgerStore.entryType(of: candidate.kind),
            key: entry.categoryKey
        )
        // 要新建的分类还不在账本里：显示它的名字和按名字挑的图标
        let categoryTitle = entry.newCategoryName ?? item.title(locale: locale)
        let symbolName = entry.newCategoryName.map { VoiceToolExecutor.suggestedCategorySymbol(for: $0, locale: locale) }
            ?? item.symbolName
        let title = candidate.note.isEmpty ? categoryTitle : candidate.note
        return HStack(spacing: 12) {
            BillImportBlobIcon(systemName: symbolName, seed: (entry.newCategoryName ?? item.key).handDrawnSeed)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(verbatim: "\(text.day(candidate.day)) · \(categoryTitle)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(text.signedMoney(candidate.amount, kind: candidate.kind))
                .font(.system(.body, design: .serif))
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
        .accessibilityElement(children: .combine)
    }

    // MARK: - 底部

    /// 底部固定的「导入 N 笔」和撤销说明；写入时按钮里转圈、宽度不变。
    private func bottomBar(_ preview: BillImportPreview) -> some View {
        VStack(spacing: 9) {
            Button {
                flow.confirmImport()
            } label: {
                ZStack {
                    Text(text.format("bill_import.preview.import", text.count(preview.entries.count)))
                        .opacity(flow.isImporting ? 0 : 1)
                    if flow.isImporting {
                        ProgressView()
                            .tint(Color(.onAccent))
                    }
                }
            }
            .buttonStyle(OnboardingPrimaryButtonStyle())
            .disabled(!flow.canImport && !flow.isImporting)
            .allowsHitTesting(!flow.isImporting)
            .accessibilityIdentifier("bill-import-confirm")

            Text(text.format("bill_import.preview.undo_hint", text.count(BillImportLimits.undoRetentionDays)))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .ledgerBottomBar()
    }
}
