import SwiftData
import SwiftUI

/// 编辑记账入口：持有已有流水的草稿，页面本身与新增记账共用 `BookkeepingEntryForm`。
///
/// 详情页的「编辑」打开整页票据；首页点一行打开半屏小票（`.quickEdit`），小票末尾多一行「查看详情」。
/// 分类或账户是照「记住的习惯」定的，末尾多一行「按你的习惯记的」，点了改那条习惯；用户改掉这一项就不显示了。
/// 两栏展开时首页点一行不弹小票，同一张小票放在右栏（`HomeEntryEditPage`），保存、取消改由调用方收尾。
struct DiningExpenseQuickEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    @StateObject private var flow: DiningExpenseEditFlow
    @State private var isDiscardConfirmationPresented = false
    /// 丢弃确认是不是由「查看详情」触发的；确认丢弃后去详情，而不是只关闭。
    @State private var opensDetailAfterDiscard = false
    /// 正在改的习惯：点了「按你的习惯记的」打开的那条。
    @State private var editingHabit: BookkeepingHabit?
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

    /// 保存成功、取消或放弃修改后的收尾；为空时用环境里的 `dismiss()`。放在两栏的右栏时由调用方把右栏换回占位。
    private let onFinish: (@MainActor () -> Void)?

    /// 有没有没保存的修改变了就告诉调用方；放在两栏的右栏时交给容器，左栏换页前据此先问一句。
    private let onUnsavedChangesChange: (@MainActor (Bool) -> Void)?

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
    ///   - onFinish: 保存成功、取消或放弃修改后的收尾；为空时关闭自己所在的弹层或页面。
    ///   - onUnsavedChangesChange: 有没有没保存的修改变化时的通知；打开时也会通知一次。
    ///   - save: 原子更新流水和账户余额的动作。
    init(
        draft: DiningExpenseEditDraft,
        configuration: BookkeepingEntryFormConfiguration = .edit,
        onOpenDetail: (() -> Void)? = nil,
        initialFocus: BookkeepingEntryFormField? = nil,
        onFinish: (@MainActor () -> Void)? = nil,
        onUnsavedChangesChange: (@MainActor (Bool) -> Void)? = nil,
        save: @escaping DiningExpenseEditSaveAction
    ) {
        originalDraft = draft
        self.initialFocus = initialFocus
        self.configuration = configuration
        self.onOpenDetail = onOpenDetail
        self.onFinish = onFinish
        self.onUnsavedChangesChange = onUnsavedChangesChange
        _flow = StateObject(wrappedValue: DiningExpenseEditFlow(draft: draft, saveAction: save))
        _transactions = Query(BookkeepingSearchPresentation.descriptor(transactionID: draft.id))
    }

    var body: some View {
        BookkeepingEntryForm(
            flow: flow,
            configuration: configuration,
            onSaved: {
                learnHabits()
                finish()
            },
            initialFocus: initialFocus
        ) {
            ForEach(BookkeepingHabitStore.shared.appliedHabits(of: BookkeepingHabitEntry(flow.draft))) { habit in
                habitRow(habit)
            }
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
                        finish()
                    }
                }
                .disabled(flow.isSaving)
                .accessibilityIdentifier("expense-edit-cancel")
            }
        }
        .sheet(item: $editingHabit) { habit in
            NavigationStack {
                BookkeepingHabitEditView(habit: habit, store: .shared)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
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
        .onChange(of: hasUnsavedChanges, initial: true) { _, hasChanges in
            onUnsavedChangesChange?(hasChanges)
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
                    finish()
                }
            }
            Button(text("common.cancel"), role: .cancel) {}
        }
    }

    /// 改了分类或账户的，记进「记住的习惯」并轻提示一句：下次照着记，或原来那条不再用了，用户当场就知道。
    ///
    /// 这一页马上就关，提示交给 `AppToastCenter` 弹在回到的页面上。
    private func learnHabits() {
        guard let lesson = BookkeepingHabitStore.shared.learnEdit(
            from: BookkeepingHabitEntry(originalDraft), to: BookkeepingHabitEntry(flow.draft),
            isCategoryPicked: flow.pickedCategoryTypes.contains(flow.draft.entryType)
        ) else { return }
        AppToastCenter.shared.show(.success(
            lesson.message(in: modelContext, locale: locale), accessibilityIdentifier: "habit-learned-toast"
        ))
    }

    /// 保存成功、取消或放弃修改后的收尾：调用方给了收尾动作就交给它，否则关闭自己。
    private func finish() {
        if let onFinish {
            onFinish()
        } else {
            dismiss()
        }
    }

    /// 「按你的习惯记的：早餐店」：告诉用户为什么这么记，点了去改那条习惯；没保存的修改还留在小票上。
    private func habitRow(_ habit: BookkeepingHabit) -> some View {
        linkRow(
            AccountLocalization.formatted("quick_edit.habit", value: habit.name, locale: locale),
            identifier: "\(configuration.identifierPrefix)-habit-\(habit.id.uuidString)"
        ) {
            editingHabit = habit
        }
    }

    /// 小票最后一行：进入原来的详情页，看语音原话等编辑里没有的内容。
    private func detailRow(_ action: @escaping () -> Void) -> some View {
        linkRow(text("quick_edit.open_detail"), identifier: "\(configuration.identifierPrefix)-open-detail") {
            // 改了一半去详情会丢掉这些修改，先确认
            if hasUnsavedChanges {
                opensDetailAfterDiscard = true
                isDiscardConfirmationPresented = true
            } else {
                action()
            }
        }
    }

    /// 小票末尾打开别的页面的一行：上面一条手绘横线，右边一个箭头。
    private func linkRow(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            HandDrawnRule(seed: 65)
                .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
                .accessibilityHidden(true)
            Button(action: action) {
                HStack(spacing: 8) {
                    Text(title)
                        .lineLimit(1)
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
            .accessibilityIdentifier(identifier)
        }
    }

    /// 按当前应用语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
