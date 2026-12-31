import SwiftData
import SwiftUI

/// 两栏展开时记账页点一行打开的编辑小票：与单栏时弹出的半屏小票是同一个页面，放在右栏。
///
/// 保存、取消后用容器的关闭动作把右栏换回占位；有没有改了没保存的内容报给容器，左栏换页前据此先问一句。
/// 保存后左栏就地播放「划掉旧值、写上新值」，日期改到别处时才切过去并滚到这一笔，和半屏小票一致。
/// 单栏时（例如 iPhone Duo 合上）它成了推入的一页，关闭动作同样有效，效果与返回一致。
struct HomeEntryEditPage: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    /// 右栏根页面关掉自己的动作；不是右栏根页面时为 nil，改用 `dismiss()`。
    @Environment(\.tabDetailClose) private var closeDetail
    @Environment(\.dismiss) private var dismiss
    /// 右栏根页面报告有没有没保存内容的动作；不是右栏根页面时为 nil。
    @Environment(\.tabDetailUnsavedChanges) private var reportUnsavedChanges

    /// 点开时从流水生成的编辑草稿。
    let draft: DiningExpenseEditDraft

    /// 行上点的是金额或备注时打开后停在那一项；为空时不弹键盘。
    let initialFocus: BookkeepingEntryFormField?

    /// 小票末尾「查看详情」的动作。
    let onOpenDetail: () -> Void

    var body: some View {
        DiningExpenseQuickEditView(
            draft: draft,
            configuration: .quickEdit,
            onOpenDetail: onOpenDetail,
            initialFocus: initialFocus,
            onFinish: { finish() },
            onUnsavedChangesChange: { reportUnsavedChanges?($0) },
            save: { try saveEdit($0) }
        )
        // 关闭动作和报告都已经交给小票，小票里的弹层（分类、账户选择）不再继承
        .environment(\.tabDetailClose, nil)
        .environment(\.tabDetailUnsavedChanges, nil)
    }

    /// 保存、取消后的收尾：右栏根页面换回占位，其他情况关闭自己。
    private func finish() {
        if let closeDetail {
            closeDetail()
        } else {
            dismiss()
        }
    }

    /// 保存修改，并让左栏的记账页播放修改提示。
    ///
    /// - Parameter updatedDraft: 小票提交的草稿。
    /// - Throws: 持久化失败时抛出，小票保留草稿并提示重试。
    private func saveEdit(_ updatedDraft: DiningExpenseEditDraft) throws {
        // 保存后流水即被改写，先拷贝修改前的首页行，供首页展示从什么改成了什么。
        let previous = try? modelContext.fetch(
            BookkeepingSearchPresentation.descriptor(transactionID: updatedDraft.id)
        ).first
        let previousDay = previous?.transactionDay
        let catalog = BookkeepingCategoryCatalog(
            categories: (try? modelContext.fetch(FetchDescriptor<BookkeepingCategory>())) ?? []
        )
        let previousRow = previous.flatMap {
            HomeOverviewPresentation.row(for: $0, locale: locale, calendar: calendar, catalog: catalog)
        }
        let previousLedgerID = previous?.smallLedgerID
        try LocalExpenseRepository(container: modelContext.container).update(updatedDraft)
        SmallLedgerMoveNotice.announce(from: previousLedgerID, draft: updatedDraft, in: modelContext, locale: locale)
        // 左栏一直看得到这一行：日期没变就地改写，不滚动列表
        HomeRecentEntryHighlight.shared.mark(
            id: updatedDraft.id,
            transactionDay: updatedDraft.transactionDay,
            change: .updated(previous: previousRow),
            scrollsIntoView: previousDay != updatedDraft.transactionDay
        )
    }
}
