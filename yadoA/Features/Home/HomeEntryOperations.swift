import Observation
import SwiftData
import SwiftUI

/// 首页明细和小账本共用：点开一笔来改、再记一笔、删除时要做的事。
///
/// 两边是同一套流水行（`HomeDayGroupSections`），改、删的规则和提示也只写在这里；
/// 页面自己只管弹层挂在哪、改完滚到哪。
@MainActor
struct HomeEntryOperations {
    /// 读写流水的上下文。
    let modelContext: ModelContext

    /// 当前账户快照，判断哪些流水还能改，以及删除确认里显示账户名称。
    let accounts: [Account]

    /// 解析分类名称与图标的目录。
    let catalog: BookkeepingCategoryCatalog

    /// 账本币种；币种和它不同的流水只能查看。
    let ledgerCurrencyCode: String

    /// 文案和金额使用的语言环境。
    let locale: Locale

    /// 提供时区的日历。
    let calendar: Calendar

    /// 按 UUID 读出一笔流水；页面上的查询不一定包含它（例如别的月份），单独读。
    ///
    /// - Parameter id: 流水 UUID。
    /// - Returns: 流水；已不存在或读取失败时为 `nil`。
    func transaction(id: UUID) -> AccountTransaction? {
        var descriptor = BookkeepingSearchPresentation.descriptor(transactionID: id)
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    /// 为一笔流水准备半屏小票；改不了的（账户停用、已删除，或币种和账本不同）为 `nil`。
    ///
    /// - Parameters:
    ///   - transactionID: 要修改的流水。
    ///   - focus: 小票打开后停在哪一项；为空时不弹键盘。
    func quickEditRequest(for transactionID: UUID, focus: BookkeepingEntryFormField?) -> HomeQuickEditRequest? {
        guard let transaction = transaction(id: transactionID),
              HomeOverviewPresentation.editableTransactionIDs(
                  transactions: [transaction], accounts: accounts, ledgerCurrencyCode: ledgerCurrencyCode
              ).contains(transactionID)
        else { return nil }
        return DiningExpenseEditDraft(
            transaction: transaction,
            ledgerCurrencyCode: ledgerCurrencyCode,
            catalog: catalog
        ).map { HomeQuickEditRequest(draft: $0, initialFocus: focus) }
    }

    /// 点了一笔：能改的交回半屏小票，由页面弹出；两栏展开时改在右栏打开同一张小票；改不了的进入详情。
    ///
    /// - Parameters:
    ///   - transactionID: 流水 UUID。
    ///   - focus: 行上点的是金额或备注时，小票打开后停在那一项并整段选中；为空时不弹键盘。
    ///   - openRoute: 打开二级页面的动作；不在两栏容器里时为 `nil`。
    ///   - selectedRoute: 两栏展开时右栏正显示的页面。
    /// - Returns: 要由页面弹出的小票；已经在别处打开、或流水不在了时为 `nil`。
    func openQuickEdit(
        transactionID: UUID,
        focus: BookkeepingEntryFormField?,
        openRoute: TabRouteOpenAction?,
        selectedRoute: AnyHashable?
    ) -> HomeQuickEditRequest? {
        guard let request = quickEditRequest(for: transactionID, focus: focus) else {
            if transaction(id: transactionID) != nil { openRoute?(HomeRoute.transactionDetail(transactionID)) }
            return nil
        }
        guard let openRoute, openRoute.isExpanded else { return request }
        // 右栏已经在改这一笔：留着正在改的内容，不重新打开
        if let openedRoute = selectedRoute?.base as? HomeRoute,
           case .editEntry = openedRoute,
           openedRoute.transactionID == transactionID {
            return nil
        }
        openRoute(HomeRoute.editEntry(request.draft, focus: focus))
        return nil
    }

    /// 以一笔流水为模板再记一笔的草稿：沿用分类、金额、账户、备注和所在账本，日期改为今天。
    ///
    /// - Parameter transactionID: 作为模板的流水 UUID。
    func repeatDraft(of transactionID: UUID) -> DiningExpenseDraft? {
        transaction(id: transactionID).flatMap {
            DiningExpenseDraft(
                repeating: $0,
                accounts: accounts,
                ledgerCurrencyCode: ledgerCurrencyCode,
                transactionDay: TransactionDay.encode(.now, calendar: calendar),
                catalog: catalog
            )
        }
    }

    /// 保存小票里的修改，换了账本时弹一句。
    ///
    /// - Parameter draft: 小票提交的草稿。
    /// - Returns: 列表里要播放的「划掉旧值、写上新值」；日期没变时用户正看着这一行，就地播放、不滚动。
    /// - Throws: 持久化失败时抛出，小票保留草稿并提示重试。
    func save(_ draft: DiningExpenseEditDraft) throws -> HomeRecentEntryHighlight.Entry {
        // 保存后流水即被改写，先拷贝修改前的首页行，供列表展示从什么改成了什么。
        let previous = transaction(id: draft.id)
        let previousDay = previous?.transactionDay
        let previousLedgerID = previous?.smallLedgerID
        let previousRow = previous.flatMap {
            HomeOverviewPresentation.row(for: $0, locale: locale, calendar: calendar, catalog: catalog)
        }
        try LocalExpenseRepository(container: modelContext.container).update(draft)
        SmallLedgerMoveNotice.announce(from: previousLedgerID, draft: draft, in: modelContext, locale: locale)
        return HomeRecentEntryHighlight.Entry(
            id: draft.id,
            transactionDay: draft.transactionDay,
            change: .updated(previous: previousRow),
            savedAt: .now,
            scrollsIntoView: previousDay != draft.transactionDay
        )
    }

    /// 删除一笔流水并回滚余额。
    ///
    /// - Parameter id: 要删除的流水。
    /// - Returns: 列表里要在原位置播放的划掉提示；用户正看着这一行，不滚动。流水本来就不在列表里时为 `nil`。
    /// - Throws: 持久化失败时抛出。
    func delete(_ id: UUID) throws -> HomeRecentEntryHighlight.Entry? {
        // 删除后流水对象即失效，先拷贝首页行快照，供列表在原位置画出被划掉的残影。
        let deletedRow = transaction(id: id).flatMap {
            HomeOverviewPresentation.deletedRow(for: $0, locale: locale, calendar: calendar, catalog: catalog)
        }
        try LocalExpenseRepository(container: modelContext.container).delete(id: id)
        return deletedRow.map {
            HomeRecentEntryHighlight.Entry(
                id: id,
                transactionDay: $0.transactionDay,
                change: .deleted($0),
                savedAt: .now,
                scrollsIntoView: false
            )
        }
    }

    /// 流水所在账户的名称，用于删除确认；账户不存在时为空。
    ///
    /// - Parameter transactionID: 流水 UUID。
    fileprivate func accountName(forTransaction transactionID: UUID) -> String {
        guard let accountID = transaction(id: transactionID)?.accountID else { return "" }
        return Account.displayNames(for: accounts, locale: locale)[accountID] ?? ""
    }
}

/// 一页流水明细上正在播放的变更提示，和删除后暂时留在原位的残影；到期各自移除，互不影响。
@MainActor
@Observable
final class HomeRowMarkPlayer {
    /// 正在播放变更提示的行；语音记账一次可能有多条。
    private(set) var marks: [HomeRowMark] = []

    /// 刚删除、仍在原位置画出残影的流水内容。
    private(set) var deletedRows: [HomeOverviewDeletedRow] = []

    /// 新增或修改提示从出现到完全回到默认样式所需的总时长，之后清除标记。
    static var highlightLifetime: Duration {
        #if DEBUG
        // 截 App Store 宣传图时提示停住，不按时清除
        if AppStoreScreenshotFixture.holdsHighlights { return .seconds(600) }
        #endif
        return .milliseconds(4500)
    }

    /// 删除残影从出现、划掉到停留结束的时长，之后把这一行从列表中收起。
    private static var deletedRowLifetime: Duration {
        #if DEBUG
        // 截 App Store 宣传图时划掉的那一行留在列表里
        if AppStoreScreenshotFixture.holdsHighlights { return .seconds(600) }
        #endif
        return .milliseconds(1600)
    }

    /// 为一条流水变更播放提示，到期后只移除这一条，不影响同时播放的其他提示。
    ///
    /// - Parameters:
    ///   - entry: 流水变更：新增标红写对勾、修改划掉旧值换上新值、删除划掉后收起。
    ///   - reduceMotion: 是否减少动态效果；是时残影直接移除。
    func play(_ entry: HomeRecentEntryHighlight.Entry, reduceMotion: Bool) {
        // 同一笔流水的旧提示让位给新提示
        marks.removeAll { $0.transactionID == entry.id }
        switch entry.change {
        case .added:
            playMark(HomeRowMark(transactionID: entry.id, kind: .added))
        case let .updated(previous):
            playMark(HomeRowMark(transactionID: entry.id, kind: .updated(previous: previous)))
        case let .deleted(row):
            let mark = HomeRowMark(transactionID: entry.id, kind: .deleted)
            marks.append(mark)
            deletedRows.removeAll { $0.row.id == row.row.id }
            deletedRows.append(row)
            Task {
                try? await Task.sleep(for: Self.deletedRowLifetime)
                guard deletedRows.contains(row) else { return }
                // 收起使用列表原生的删除动画；减少动态效果时直接移除。
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
                    deletedRows.removeAll { $0 == row }
                    marks.removeAll { $0 == mark }
                }
            }
        }
    }

    /// 播放新增或修改提示，到期清除。
    private func playMark(_ mark: HomeRowMark) {
        marks.append(mark)
        Task {
            try? await Task.sleep(for: Self.highlightLifetime)
            marks.removeAll { $0 == mark }
        }
    }
}

/// 等待确认的删除。
struct HomeEntryDeletion {
    /// 要删除的流水行；弹窗收起时文字还在，不清空。
    fileprivate var row: HomeOverviewRowPresentation?

    /// 是否显示删除确认。
    fileprivate var isConfirming = false

    /// 左滑或长按里选了删除：先问一句。
    ///
    /// - Parameter row: 要删除的流水行。
    mutating func ask(about row: HomeOverviewRowPresentation) {
        self.row = row
        isConfirming = true
    }
}

extension View {
    /// 删除一笔流水的确认和失败提示；确认后删除，再把要播放的划掉提示交给页面。
    ///
    /// - Parameters:
    ///   - deletion: 等待确认的删除。
    ///   - operations: 删除用的操作。
    ///   - onDeleted: 删除成功后播放提示。
    func homeEntryDeletionAlerts(
        _ deletion: Binding<HomeEntryDeletion>,
        operations: HomeEntryOperations,
        onDeleted: @escaping (HomeRecentEntryHighlight.Entry) -> Void
    ) -> some View {
        modifier(HomeEntryDeletionAlerts(deletion: deletion, operations: operations, onDeleted: onDeleted))
    }
}

/// 删除确认和失败提示，见 `homeEntryDeletionAlerts(_:operations:onDeleted:)`。
private struct HomeEntryDeletionAlerts: ViewModifier {
    @Binding var deletion: HomeEntryDeletion

    /// 删除用的操作。
    let operations: HomeEntryOperations

    /// 删除成功后播放提示。
    let onDeleted: (HomeRecentEntryHighlight.Entry) -> Void

    /// 最近一次删除是否失败。
    @State private var isFailed = false

    func body(content: Content) -> some View {
        content
            .alert(
                text("bookkeeping.delete.title"),
                isPresented: $deletion.isConfirming,
                presenting: deletion.row
            ) { row in
                Button(text("bookkeeping.delete.action"), role: .destructive) {
                    delete(row)
                }
                Button(text("common.cancel"), role: .cancel) {}
            } message: { row in
                Text(String(
                    format: text("bookkeeping.delete.message"),
                    locale: operations.locale,
                    row.title,
                    row.formattedAmount,
                    operations.accountName(forTransaction: row.id)
                ))
            }
            .alert(text("bookkeeping.delete.failed"), isPresented: $isFailed) {
                Button(text("common.close"), role: .cancel) {}
            }
    }

    /// 确认后删除；成功时在原位置划掉，失败时提示。
    private func delete(_ row: HomeOverviewRowPresentation) {
        do {
            let entry = try operations.delete(row.id)
            AppHaptics.play(.destructive)
            if let entry { onDeleted(entry) }
        } catch {
            AppHaptics.play(.error)
            isFailed = true
        }
    }

    /// 按应用当前语言解析文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: operations.locale)
    }
}
