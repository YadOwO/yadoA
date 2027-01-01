import SwiftData
import SwiftUI
import UIKit

/// 新增记账入口：持有新草稿，页面本身与编辑记账共用 `BookkeepingEntryForm`。
struct DiningExpenseEntryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    @Query private var accounts: [Account]
    @Query private var preferences: [BookkeepingPreference]
    @StateObject private var flow: DiningExpenseEntryFlow

    /// 快捷指令传入的临时参考图，不作为流水附件持久化。
    private let screenshot: UIImage?
    /// 外部入口的关闭动作；普通导航录入沿用环境 dismiss。
    private let onFinish: (@MainActor () -> Void)?
    /// 截图入口之外也显示关闭按钮：两栏展开时本页是右栏根页面，没有系统返回按钮，需要自己提供取消入口。
    private let showsCloseButton: Bool
    /// 有没有填了没保存的内容变了就告诉调用方；两栏展开时交给容器，左栏换页前据此先问一句。
    private let onUnsavedChangesChange: (@MainActor (Bool) -> Void)?
    /// 打开时的金额和备注：预填的「再记一笔」本来就带着，只有改过才算填了没保存的内容。
    private let initialAmountText: String
    private let initialNote: String

    /// 创建支出录入页。
    ///
    /// - Parameters:
    ///   - draft: 可选的既有草稿，默认创建以今天为日期的新草稿。
    ///   - smallLedgerID: 新草稿记到哪本小账本，默认日常；传了 `draft` 时以草稿里的为准。
    ///   - screenshot: 截图入口的参考图片，为空时保持普通记账流程。
    ///   - onFinish: 外部展示容器在取消或保存成功后的收尾动作。
    ///   - showsCloseButton: 非截图入口时是否也显示关闭按钮，两栏展开且本页是右栏根页面时为 `true`。
    ///   - onUnsavedChangesChange: 有没有填了没保存的内容变化时的通知；打开时也会通知一次。
    ///   - save: 上层注入的本地餐饮支出保存动作。
    init(
        draft: DiningExpenseDraft? = nil,
        smallLedgerID: UUID? = nil,
        screenshot: UIImage? = nil,
        onFinish: (@MainActor () -> Void)? = nil,
        showsCloseButton: Bool = false,
        onUnsavedChangesChange: (@MainActor (Bool) -> Void)? = nil,
        save: @escaping DiningExpenseSaveAction
    ) {
        self.screenshot = screenshot
        self.onFinish = onFinish
        self.showsCloseButton = showsCloseButton
        self.onUnsavedChangesChange = onUnsavedChangesChange
        initialAmountText = draft?.amountText ?? ""
        initialNote = draft?.note ?? ""
        _flow = StateObject(
            wrappedValue: DiningExpenseEntryFlow(
                draft: draft,
                smallLedgerID: smallLedgerID,
                saveAction: save
            )
        )
    }

    var body: some View {
        BookkeepingEntryForm(
            flow: flow,
            configuration: .entry,
            screenshot: screenshot,
            // 截图入口先展示接收状态，让用户确认图片后主动选择分类。
            startsWithCategorySelection: screenshot == nil
        ) {
            // 首页回到前台后会把这一笔短暂标红，提示它记在了哪里。
            HomeRecentEntryHighlight.shared.mark(
                id: flow.draft.id,
                transactionDay: flow.draft.transactionDay
            )
            SmallLedgerMoveNotice.announceNewEntry(in: flow.draft.smallLedgerID, context: modelContext, locale: locale)
            learnHabits()
            // 手动记上的也给评分弹窗算一天；到时机时等本页关掉、不打断用户再弹
            ReviewPromptStore.shared.recordSuccessfulEntries(1)
            AppUpdateNotice.shared.noteEntrySaved()
            finishEntry()
        } prepareInitialDraft: {
            // 截图和最近记的账没有关系，预选了又不弹面板，容易存错分类。
            guard screenshot == nil else { return }
            flow.applyRecentCategories(BookkeepingRecentCategories.resolve(in: modelContext))
        }
        .navigationTitle(AccountLocalization.string("bookkeeping.entry.title", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(flow.isSaving)
        .toolbar {
            if screenshot != nil || showsCloseButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AccountLocalization.string("common.close", locale: locale), systemImage: "xmark") {
                        finishEntry()
                    }
                    .disabled(flow.isSaving)
                    // 截图入口沿用旧标识，UI 测试依赖它，且部分断言要求它在非截图入口不存在
                    .accessibilityIdentifier(screenshot != nil ? "screenshot-entry-close" : "expense-entry-close")
                }
            }
        }
        .task {
            // 又开始记下一笔了，上一笔留下的评分弹窗先不弹，免得盖住正在填的表单
            ReviewPromptStore.shared.cancelPending()
            applyInitialDefaultIfNeeded()
        }
        .onChange(of: hasUnsavedInput, initial: true) { _, hasInput in
            onUnsavedChangesChange?(hasInput)
        }
    }

    /// 是否填了没保存的内容：金额或备注和打开时不一样。分类、账户、日期点一下就能改回来，不算。
    private var hasUnsavedInput: Bool {
        flow.draft.amountText != initialAmountText || flow.draft.note != initialNote
    }

    /// 亲手点选的分类和账户记进「记住的习惯」。每记一个新商家都会学，所以不弹提示，在习惯页看得到。
    private func learnHabits() {
        guard let entry = BookkeepingHabitEntry(flow.draft) else { return }
        if flow.pickedCategoryTypes.contains(flow.draft.entryType) {
            BookkeepingHabitStore.shared.learnCategory(of: entry, source: .manual)
        }
        if flow.hasPickedAccount {
            BookkeepingHabitStore.shared.learnAccount(of: entry, source: .manual)
        }
    }

    /// 无论取消还是保存成功，都只关闭本次录入页面。
    private func finishEntry() {
        if let onFinish {
            onFinish()
        } else {
            dismiss()
        }
    }

    /// 从当前查询快照解析一次 canonical 默认，不将偏好变化绑定到现有草稿。
    ///
    /// 一个账户都没有（不算「不关联账户」）时先自动建一个「现金」账户并直接选上，用户不用先去建账户就能记第一笔。
    private func applyInitialDefaultIfNeeded() {
        if accounts.allSatisfy(\.isUnlinked) {
            do {
                let repository = LocalAccountRepository(container: modelContext.container)
                if let starterID = try repository.createStarterAccountIfNeeded(locale: locale) {
                    flow.applyInitialDefault(starterID)
                    return
                }
            } catch {
                // 建不成时退回原来的流程：不预选账户，用户在账户选择里自己建
            }
        }
        let preference = preferences.first { $0.id == BookkeepingPreference.singletonID }
        let defaultAccountID = BookkeepingPreference.resolvedAccountID(
            preference: preference,
            accounts: accounts
        )
        flow.applyInitialDefault(defaultAccountID)
    }
}
