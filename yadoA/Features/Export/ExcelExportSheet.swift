import SwiftData
import SwiftUI

/// 「导出为 Excel」弹层：一页选时间范围（全部 / 今年 / 自定义），建过小账本的再选导出哪本，下面一行说表格里有什么，底部「导出」。
///
/// 点「导出」后在后台生成表格，好了直接弹系统分享面板（存到「文件」、发给别人都行）；
/// 分享真正完成（不是取消）后弹层跟着关掉，并通过 `onExported` 告诉入口，由设置页弹「已导出」轻提示。导出失败时弹提示，可以重试。
struct ExcelExportSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.dismiss) private var dismiss

    /// 这次导出的流程。
    let flow: ExcelExportFlow

    /// 分享真正完成、弹层要关掉时调用一次。
    let onExported: () -> Void

    /// 全部小账本，先建的在前；一本都没有时不显示「账本」这一行。
    @Query(sort: \SmallLedger.createdAt) private var smallLedgers: [SmallLedger]

    /// 选的账本，默认全部；读的时候用 `ledger`。
    @State private var pickedLedger: ExcelExportLedger = .all

    /// 选的时间范围，默认全部。
    @State private var rangeOption: ExcelExportRangeOption = .all

    /// 自定义范围的开始日期。
    @State private var customStart: Date

    /// 自定义范围的结束日期。
    @State private var customEnd: Date

    /// 当前范围里有几笔记录；还没数出来或范围无效时为 nil。
    @State private var recordCount: Int?

    /// 分享面板报告过「已完成」：面板关掉后连导出弹层一起关。
    @State private var didCompleteShare = false

    /// 用一个流程创建弹层；自定义范围默认本月初到今天，和搜索页的日期筛选一致。
    ///
    /// - Parameters:
    ///   - flow: 这次导出的流程。
    ///   - onExported: 分享真正完成、弹层要关掉时调用一次。
    init(flow: ExcelExportFlow, onExported: @escaping () -> Void = {}) {
        self.flow = flow
        self.onExported = onExported
        let calendar = TransactionDay.gregorianCalendar(basedOn: .current)
        let today = calendar.startOfDay(for: .now)
        _customStart = State(initialValue: calendar.dateInterval(of: .month, for: today)?.start ?? today)
        _customEnd = State(initialValue: today)
    }

    var body: some View {
        NavigationStack {
            page
                .navigationTitle(text("excel_export.entry.title"))
                .navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    exportButton
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(text("common.close"), systemImage: "xmark") {
                            dismiss()
                        }
                        .disabled(flow.isPreparing)
                        .accessibilityIdentifier("excel-export-close")
                    }
                }
        }
        // 内容不多，先停在半屏；选了自定义日期也放得下，想看全可以往上拉
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(flow.isPreparing)
        .task(id: CountTrigger(range: range, ledger: ledger)) {
            recordCount = range.map { flow.recordCount(in: $0, ledger: ledger) }
        }
        .alert(text("excel_export.error"), isPresented: failurePresented) {
            Button(text("common.retry")) {
                flow.retry()
            }
            Button(text("common.close"), role: .cancel) {
                flow.dismissFailure()
            }
        }
        .sheet(item: shareItem, onDismiss: finishSharing) { item in
            DataExportShareSheet(url: item.url) {
                markShareCompleted()
            }
        }
        .appHaptic(.error, trigger: flow.isFailed) { _, failed in failed }
    }

    // MARK: - 页面

    /// 范围切换、自定义日期和一行说明。
    private var page: some View {
        LedgerFormPage {
            LedgerSwitch(
                label: text("excel_export.range.accessibility"),
                selection: $rangeOption,
                options: ExcelExportRangeOption.allCases.map {
                    .init(value: $0, title: text($0.titleKey), identifier: "excel-export-range-\($0.rawValue)")
                }
            )
            .frame(maxWidth: .infinity)
            .disabled(flow.isPreparing)

            if rangeOption == .custom {
                customRangeCard
            }

            if !smallLedgers.isEmpty {
                ledgerCard
            }

            if let summary {
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier("excel-export-summary")
            }
        }
    }

    /// 自定义范围的起止日期；起止颠倒时把另一头带过去，范围始终有效。
    private var customRangeCard: some View {
        LedgerCard(seed: 131) {
            DatePicker(selection: $customStart, displayedComponents: .date) {
                Text(text("excel_export.range.start"))
                    .foregroundStyle(.secondary)
            }
            .ledgerCardRow()
            .accessibilityIdentifier("excel-export-start")

            DatePicker(selection: $customEnd, displayedComponents: .date) {
                Text(text("excel_export.range.end"))
                    .foregroundStyle(.secondary)
            }
            .ledgerCardRow()
            .accessibilityIdentifier("excel-export-end")
        }
        .disabled(flow.isPreparing)
        .onChange(of: customStart) { _, newValue in
            if newValue > customEnd { customEnd = newValue }
        }
        .onChange(of: customEnd) { _, newValue in
            if newValue < customStart { customStart = newValue }
        }
    }

    /// 导出哪本：点开菜单选，默认全部。
    private var ledgerCard: some View {
        LedgerCard(seed: 137) {
            Menu {
                Picker(text("smallLedger.form.title"), selection: $pickedLedger) {
                    Text(text("excel_export.range.all")).tag(ExcelExportLedger.all)
                    Text(text("smallLedger.daily")).tag(ExcelExportLedger.daily)
                    ForEach(smallLedgers) { ledger in
                        Text(ledger.name).tag(ExcelExportLedger.small(ledger.id))
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(text("smallLedger.form.title"))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Text(ledgerTitle)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .ledgerCardRow()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("excel-export-ledger")
        }
        .disabled(flow.isPreparing)
    }

    /// 底部「导出」：导出中转圈，范围里没有记录时不能点。
    private var exportButton: some View {
        LedgerSubmitButton(title: text("excel_export.action"), isSaving: flow.isPreparing) {
            export()
        }
        .disabled(!canExport)
        .ledgerBottomBar()
        .accessibilityIdentifier("excel-export-submit")
    }

    // MARK: - 状态

    /// 当前选项对应的时间范围；自定义起止颠倒的一瞬间为 nil。
    private var range: ExcelExportRange? {
        rangeOption.range(today: .now, calendar: calendar, customStart: customStart, customEnd: customEnd)
    }

    /// 导出哪本；选的那本刚在别处删了时按全部算。
    private var ledger: ExcelExportLedger {
        if case let .small(id) = pickedLedger, !smallLedgers.contains(where: { $0.id == id }) { return .all }
        return pickedLedger
    }

    /// 选的账本叫什么。
    private var ledgerTitle: String {
        switch ledger {
        case .all: text("excel_export.range.all")
        case .daily: text("smallLedger.daily")
        case let .small(id): smallLedgers.first { $0.id == id }?.name ?? ""
        }
    }

    /// 什么变了要重新数笔数。
    private struct CountTrigger: Equatable {
        /// 时间范围。
        let range: ExcelExportRange?

        /// 导出哪本。
        let ledger: ExcelExportLedger
    }

    /// 能不能点「导出」：不在导出中，范围里有记录。
    private var canExport: Bool {
        !flow.isPreparing && (recordCount ?? 0) > 0
    }

    /// 范围下面的一行：有记录时说一共几笔、另附账户表，只选一本时说明不含转账和余额；没有记录时直说。
    private var summary: String? {
        guard let recordCount else { return nil }
        guard recordCount > 0 else { return text("excel_export.summary.empty") }
        return AccountLocalization.formatted(
            ledger == .all ? "excel_export.summary" : "excel_export.summary.ledger",
            value: recordCount.formatted(.number.locale(locale)),
            locale: locale
        )
    }

    /// 按当前范围开始导出。
    private func export() {
        guard canExport, let range else { return }
        flow.startExport(ExcelExportRequest(range: range, ledger: ledger, locale: locale, calendar: calendar))
    }

    /// 分享面板关掉：删临时文件；分享真正完成过就连导出弹层一起关。
    private func finishSharing() {
        flow.finishSharing()
        if didCompleteShare {
            didCompleteShare = false
            onExported()
            dismiss()
        }
    }

    /// 分享面板报告「真正完成」。
    ///
    /// 面板还开着（流程仍在分享状态）时只做标记，等 `finishSharing` 关弹层；
    /// 回调晚于面板关闭到达时 `finishSharing` 已经跑过，不会再有人读标记，这里直接关弹层。
    private func markShareCompleted() {
        // 完成回调可能晚于内层 sheet 的 onDismiss 到达：此时流程已离开分享状态，
        // 留下标记只会让下一次取消分享被误当成完成，所以直接关弹层、不动标记
        if flow.shareItem == nil {
            onExported()
            dismiss()
        } else {
            didCompleteShare = true
        }
    }

    /// 失败状态换成系统 Alert 的布尔绑定。
    private var failurePresented: Binding<Bool> {
        Binding(
            get: { flow.isFailed },
            set: { isPresented in
                if !isPresented {
                    flow.dismissFailure()
                }
            }
        )
    }

    /// 分享文件换成 `.sheet(item:)` 的绑定；关闭由 `finishSharing` 负责。
    private var shareItem: Binding<DataExportShareItem?> {
        Binding(
            get: { flow.shareItem },
            set: { _ in }
        )
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
