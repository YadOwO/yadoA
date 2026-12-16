import SwiftData
import SwiftUI

/// 编辑记账入口：持有已有流水的草稿，页面本身与新增记账共用 `BookkeepingEntryForm`。
///
/// 详情页的「编辑」打开整页票据；首页点一行打开半屏小票（`.quickEdit`），小票末尾多一行「查看详情」。
struct DiningExpenseQuickEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @StateObject private var flow: DiningExpenseEditFlow
    @State private var isDiscardConfirmationPresented = false
    /// 丢弃确认是不是由「查看详情」触发的；确认丢弃后去详情，而不是只关闭。
    @State private var opensDetailAfterDiscard = false
    /// 所编辑的流水；在分类管理里随分类一起删除后结果变为空。
    @Query private var transactions: [AccountTransaction]

    /// 打开时的草稿，仅用于判断是否存在未保存修改。
    private let originalDraft: DiningExpenseEditDraft

    /// 票据排版与标识配置。
    private let configuration: BookkeepingEntryFormConfiguration

    /// 小票末尾「查看详情」的动作，由调用方关掉小票再打开详情；为空时不显示这一行。
    private let onOpenDetail: (() -> Void)?

    /// 半屏小票打开时直接聚焦并整段选中的输入框；为空时不弹键盘。
    private let initialFocus: BookkeepingEntryFormField?

    /// 是否有需要确认才能丢弃的修改：保存出来和打开时不同，且所编辑的流水还在（流水已被删除时草稿没有保留价值）。
    private var hasUnsavedChanges: Bool {
        !flow.draft.hasSameContent(as: originalDraft) && !flow.isTransactionRemoved
    }

    /// 创建独立的编辑草稿和可测试保存动作。
    ///
    /// - Parameters:
    ///   - draft: 从已保存流水生成的编辑草稿。
    ///   - configuration: 票据排版，默认整页编辑。
    ///   - onOpenDetail: 「查看详情」的动作；为空时不显示这一行。
    ///   - initialFocus: 半屏小票打开时直接聚焦并整段选中的输入框；为空时不弹键盘。
    ///   - save: 原子更新流水和账户余额的动作。
    init(
        draft: DiningExpenseEditDraft,
        configuration: BookkeepingEntryFormConfiguration = .edit,
        onOpenDetail: (() -> Void)? = nil,
        initialFocus: BookkeepingEntryFormField? = nil,
        save: @escaping DiningExpenseEditSaveAction
    ) {
        originalDraft = draft
        self.initialFocus = initialFocus
        self.configuration = configuration
        self.onOpenDetail = onOpenDetail
        _flow = StateObject(wrappedValue: DiningExpenseEditFlow(draft: draft, saveAction: save))
        _transactions = Query(BookkeepingSearchPresentation.descriptor(transactionID: draft.id))
    }

    var body: some View {
        BookkeepingEntryForm(
            flow: flow,
            configuration: configuration,
            onSaved: { dismiss() },
            initialFocus: initialFocus
        ) {
            if let onOpenDetail {
                detailRow(onOpenDetail)
            }
        }
        .navigationTitle(text("expense.edit.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(text("common.cancel"), systemImage: "xmark") {
                    // 流水已不存在时草稿没有保留价值，直接关闭。
                    if hasUnsavedChanges {
                        opensDetailAfterDiscard = false
                        isDiscardConfirmationPresented = true
                    } else {
                        dismiss()
                    }
                }
                .disabled(flow.isSaving)
                .accessibilityIdentifier("expense-edit-cancel")
            }
        }
        .interactiveDismissDisabled(
            flow.isSaving || hasUnsavedChanges
        )
        // 有修改时下滑或点小票外面关不掉，原来只是弹回去、没有任何提示；现在和点 ✕ 一样问要不要放弃修改
        .onSheetDismissAttempt {
            guard hasUnsavedChanges, !flow.isSaving else { return }
            opensDetailAfterDiscard = false
            isDiscardConfirmationPresented = true
        }
        .onChange(of: transactions.isEmpty) { _, isEmpty in
            // 分类管理里把原分类连同流水一起删除后，页面保留但禁止保存，并提示用户关闭。
            if isEmpty {
                flow.markTransactionRemoved()
            }
        }
        .confirmationDialog(text("bookkeeping.edit.discard.title"), isPresented: $isDiscardConfirmationPresented) {
            Button(text("bookkeeping.edit.discard.action"), role: .destructive) {
                if opensDetailAfterDiscard, let onOpenDetail {
                    onOpenDetail()
                } else {
                    dismiss()
                }
            }
            Button(text("common.cancel"), role: .cancel) {}
        }
    }

    /// 小票最后一行：进入原来的详情页，看语音原话等编辑里没有的内容。
    private func detailRow(_ action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            HandDrawnRule(seed: 65)
                .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
                .accessibilityHidden(true)
            Button {
                // 改了一半去详情会丢掉这些修改，先确认
                if hasUnsavedChanges {
                    opensDetailAfterDiscard = true
                    isDiscardConfirmationPresented = true
                } else {
                    action()
                }
            } label: {
                HStack(spacing: 8) {
                    Text(text("quick_edit.open_detail"))
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.secondary)
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(flow.isSaving)
            .accessibilityIdentifier("\(configuration.identifierPrefix)-open-detail")
        }
    }

    /// 按当前应用语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
