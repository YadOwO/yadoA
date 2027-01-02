import SwiftData
import SwiftUI

/// 统一收支详情外层：管理编辑、删除和保存后的查询刷新。
///
/// 删除后关掉自己：作为两栏导航右栏的根页面时用容器的关闭动作（两栏展开时 `dismiss()` 对它没有效果），
/// 在右栏里被推入、在导航栈里或弹层里打开时沿用 `dismiss()`。
struct BookkeepingTransactionDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    /// 两栏导航右栏根页面关掉自己的动作；不是右栏根页面时为 nil。
    @Environment(\.tabDetailClose) private var closeDetail
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @State private var editDraft: DiningExpenseEditDraft?
    @State private var deletionSelection: BookkeepingTransactionDetailPresentation?
    @State private var isDeleteConfirmationPresented = false
    @State private var isDeleteFailed = false
    @State private var queryRefreshToken = UUID()

    /// 各导航入口共同传入的稳定流水标识。
    let transactionID: UUID

    var body: some View {
        BookkeepingTransactionDetailQueryContent(
            transactionID: transactionID,
            onEdit: { editDraft = $0 },
            onDelete: {
                deletionSelection = $0
                isDeleteConfirmationPresented = true
            }
        )
        .id(queryRefreshToken)
        .sheet(item: $editDraft) { draft in
            NavigationStack {
                DiningExpenseQuickEditView(draft: draft) { updatedDraft in
                    // 保存后流水即被改写，先拷贝修改前的首页行，供首页展示从什么改成了什么。
                    let previousRow = transaction(id: updatedDraft.id).flatMap {
                        HomeOverviewPresentation.row(
                            for: $0, locale: locale, calendar: calendar, catalog: currentCatalog()
                        )
                    }
                    let previousLedgerID = transaction(id: updatedDraft.id)?.smallLedgerID
                    try LocalExpenseRepository(container: modelContext.container).update(updatedDraft)
                    SmallLedgerMoveNotice.announce(
                        from: previousLedgerID, draft: updatedDraft, in: modelContext, locale: locale
                    )
                    queryRefreshToken = UUID()
                    // 日期改到别的月份时首页会跟着切过去。
                    HomeRecentEntryHighlight.shared.mark(
                        id: updatedDraft.id,
                        transactionDay: updatedDraft.transactionDay,
                        change: .updated(previous: previousRow)
                    )
                }
            }
        }
        .alert(
            text("bookkeeping.delete.title"),
            isPresented: $isDeleteConfirmationPresented,
            presenting: deletionSelection
        ) { selection in
            Button(text("bookkeeping.delete.action"), role: .destructive) {
                deleteTransaction(id: selection.id)
            }
            Button(text("common.cancel"), role: .cancel) {}
        } message: { selection in
            Text(String(
                format: text("bookkeeping.delete.message"),
                locale: locale,
                selection.title,
                selection.formattedAmount,
                selection.accountName ?? ""
            ))
        }
        .alert(text("bookkeeping.delete.failed"), isPresented: $isDeleteFailed) {
            Button(text("common.close"), role: .cancel) {}
        }
        .paperPage()
        // 关闭动作只给这一页自己用，编辑弹层等下层页面不继承
        .environment(\.tabDetailClose, nil)
    }

    /// 只有持久化成功才离开详情；失败保留当前页面和可重试入口。
    private func deleteTransaction(id: UUID) {
        // 删除后流水对象即失效，先拷贝首页行快照，供首页在原位置画出被划掉的残影。
        let deletedRow = transaction(id: id).flatMap {
            HomeOverviewPresentation.deletedRow(
                for: $0, locale: locale, calendar: calendar, catalog: currentCatalog()
            )
        }
        do {
            try LocalExpenseRepository(container: modelContext.container).delete(id: id)
            AppHaptics.play(.destructive)
            if let deletedRow {
                HomeRecentEntryHighlight.shared.markDeleted(deletedRow)
            }
            if let closeDetail {
                closeDetail()
            } else {
                dismiss()
            }
        } catch {
            queryRefreshToken = UUID()
            AppHaptics.play(.error)
            isDeleteFailed = true
        }
    }

    /// 从主上下文读取流水当前的持久化状态，用于在修改或删除前拷贝首页行快照。
    ///
    /// - Parameter id: 流水 UUID。
    /// - Returns: 对应流水；不存在或读取失败时返回 `nil`。
    private func transaction(id: UUID) -> AccountTransaction? {
        try? modelContext.fetch(BookkeepingSearchPresentation.descriptor(transactionID: id)).first
    }

    /// 从主上下文读取当前分类目录，保证快照中的分类名称与图标与首页一致。
    private func currentCatalog() -> BookkeepingCategoryCatalog {
        let categories = (try? modelContext.fetch(FetchDescriptor<BookkeepingCategory>())) ?? []
        return BookkeepingCategoryCatalog(categories: categories)
    }

    /// 按当前应用语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 查询稳定流水 UUID，向所有入口提供相同的查看和纠错操作。
private struct BookkeepingTransactionDetailQueryContent: View {
    @Environment(\.calendar) private var environmentCalendar
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Query private var transactions: [AccountTransaction]
    @Query private var accounts: [Account]
    @Query private var categories: [BookkeepingCategory]

    /// 导航栈传入的稳定流水标识。
    let transactionID: UUID

    /// 由外层协调编辑 Sheet 与删除确认。
    let onEdit: (DiningExpenseEditDraft) -> Void
    let onDelete: (BookkeepingTransactionDetailPresentation) -> Void

    /// 初始化详情页的全量流水与账户快照查询。
    init(
        transactionID: UUID,
        onEdit: @escaping (DiningExpenseEditDraft) -> Void,
        onDelete: @escaping (BookkeepingTransactionDetailPresentation) -> Void
    ) {
        self.onEdit = onEdit
        self.onDelete = onDelete
        self.transactionID = transactionID
        _transactions = Query(
            BookkeepingSearchPresentation.descriptor(transactionID: transactionID)
        )
        _accounts = Query(BookkeepingSearchPresentation.accountDescriptor())
        _categories = Query()
    }

    /// 存储中的分类设置与预置默认值合并后的目录。
    private var catalog: BookkeepingCategoryCatalog {
        BookkeepingCategoryCatalog(categories: categories)
    }

    var body: some View {
        let presentation = BookkeepingSearchPresentation.detail(
            transactionID: transactionID,
            transactions: transactions,
            accounts: accounts,
            ledgerCurrencyCode: currencyCode,
            calendar: environmentCalendar,
            locale: locale,
            catalog: catalog
        )

        Group {
            if let presentation {
                detailContent(presentation)
            } else {
                unavailableContent
            }
        }
        .navigationTitle(
            AccountLocalization.string(
                "bookkeeping.search.detail.title",
                locale: locale
            )
        )
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let presentation, presentation.canEdit {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if let transaction = transactions.first(where: { $0.id == transactionID }),
                           let draft = DiningExpenseEditDraft(
                               transaction: transaction,
                               ledgerCurrencyCode: currencyCode,
                               catalog: catalog
                           ) {
                            onEdit(draft)
                        }
                    } label: {
                        // 标题加图标：iPhone Duo 外屏把工具栏竖排在侧边时只有带图标的按钮能竖排
                        Label(
                            AccountLocalization.string(
                                "bookkeeping.search.detail.edit",
                                locale: locale
                            ),
                            systemImage: "pencil"
                        )
                    }
                    .accessibilityIdentifier("bookkeeping-detail-edit")
                }
            }
        }
    }

    /// 一张收据式的卡片写完摘要和各项资料，删除操作单独放在卡片下方。
    @ViewBuilder
    private func detailContent(
        _ presentation: BookkeepingTransactionDetailPresentation
    ) -> some View {
        List {
            Section {
                receipt(presentation)
                    // 方框画在内容自己的背景上；画成系统行底会被行的圆角裁掉四个角。
                    .listRowInsets(EdgeInsets(top: 8, leading: 2, bottom: 8, trailing: 2))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if presentation.canEdit {
                Section {
                    Button(role: .destructive) {
                        onDelete(presentation)
                    } label: {
                        Label(AccountLocalization.string("bookkeeping.delete.action", locale: locale), systemImage: "trash")
                            .foregroundStyle(Color(.ledgerRed))
                            .frame(maxWidth: .infinity)
                    }
                    .ledgerRow(seed: 57, showsRule: false)
                    .accessibilityIdentifier("bookkeeping-detail-delete")
                }
            }
        }
        .listStyle(.insetGrouped)
        // 宽容器里收据卡片不横跨整栏
        .readableListWidth()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bookkeeping-detail-content")
    }

    /// 收据卡片：上半是摘要，一条细线之后逐行列出类型、分类、账户和备注。
    private func receipt(
        _ presentation: BookkeepingTransactionDetailPresentation
    ) -> some View {
        VStack(spacing: 20) {
            transactionSummary(presentation)

            HandDrawnRule(seed: 52)
                .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
                .accessibilityHidden(true)

            VStack(spacing: 12) {
                LedgerField(
                    title: AccountLocalization.string("bookkeeping.entry.type", locale: locale),
                    value: presentation.entryType.localizedTitle(locale: locale)
                )
                .accessibilityIdentifier("bookkeeping-detail-type")

                LedgerField(
                    title: AccountLocalization.string("bookkeeping.search.detail.category", locale: locale),
                    value: presentation.categoryTitle
                )
                .accessibilityIdentifier("bookkeeping-detail-category")

                // 有退款的写清付了多少、退了多少，上面的大字金额是实际花的
                if let paidAmountText = presentation.paidAmountText {
                    LedgerField(
                        title: AccountLocalization.string("expense.refund.paid", locale: locale),
                        value: paidAmountText
                    )
                    .accessibilityIdentifier("bookkeeping-detail-paid-amount")
                }
                if let refundedAmountText = presentation.refundedAmountText {
                    LedgerField(
                        title: AccountLocalization.string("expense.refund.refunded", locale: locale),
                        value: refundedAmountText
                    )
                    .accessibilityIdentifier("bookkeeping-detail-refunded-amount")
                }

                // 外币记的账写出原币金额和记账时锁定的汇率，上面的大字金额是折算后的主货币
                if let originalAmountText = presentation.originalAmountText {
                    LedgerField(
                        title: AccountLocalization.string("bookkeeping.search.detail.original_amount", locale: locale),
                        value: originalAmountText
                    )
                    .accessibilityIdentifier("bookkeeping-detail-original-amount")
                }
                if let exchangeRateText = presentation.exchangeRateText {
                    LedgerField(
                        title: AccountLocalization.string("bookkeeping.search.detail.exchange_rate", locale: locale),
                        value: exchangeRateText
                    )
                    .accessibilityIdentifier("bookkeeping-detail-exchange-rate")
                }

                // 账户名前带上账户图标（如招商银行的品牌图），不必读字就能认出是哪个账户。
                LedgerField(
                    title: AccountLocalization.string("bookkeeping.search.detail.account", locale: locale),
                    value: presentation.accountName ?? accountStatusText(presentation.accountState)
                ) {
                    if let icon = presentation.accountIcon {
                        AccountIconView(presentation: icon, size: 22)
                    }
                }
                .accessibilityIdentifier("bookkeeping-detail-account")

                // 账户正常时这一行只会写"正常"，没有信息量；只在停用、删除等异常状态下出现。
                if presentation.accountState != .active {
                    LedgerField(
                        title: AccountLocalization.string("bookkeeping.search.detail.account_status", locale: locale),
                        value: accountStatusText(presentation.accountState)
                    )
                    .accessibilityIdentifier("bookkeeping-detail-account-status")
                }

                if presentation.isRecurring {
                    LedgerField(
                        title: AccountLocalization.string("bookkeeping.search.detail.source", locale: locale),
                        value: AccountLocalization.string("bookkeeping.search.detail.source.recurring", locale: locale)
                    )
                    .accessibilityIdentifier("bookkeeping-detail-recurring")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .background {
            HandDrawnBox(cornerRadius: 22, seed: 51)
                .stroke(
                    Color.primary.opacity(0.85),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                )
        }
    }

    /// 收据式摘要突出交易名称和带收支方向的金额，同时保留字段语义供辅助功能读取。
    private func transactionSummary(
        _ presentation: BookkeepingTransactionDetailPresentation
    ) -> some View {
        VStack(spacing: 16) {
            Image(systemName: presentation.categorySymbolName)
                .font(.title2.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 60, height: 60)
                .background(Color.accentColor.opacity(0.08), in: HandDrawnBlob(seed: presentation.id.handDrawnSeed))
                .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text(presentation.title)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text(
                        "\(AccountLocalization.string(titleFieldKey(presentation), locale: locale)), \(presentation.title)"
                    ))
                    .accessibilityIdentifier("bookkeeping-detail-title")

                Text(presentation.formattedAmount)
                    .font(.system(.largeTitle, design: .serif, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityLabel(Text(
                        "\(AccountLocalization.string("bookkeeping.search.detail.amount", locale: locale)), \(presentation.formattedAmount)"
                    ))
                    .accessibilityIdentifier("bookkeeping-detail-amount")

                Text(presentation.formattedDate)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text(
                        "\(AccountLocalization.string("bookkeeping.search.detail.date", locale: locale)), \(presentation.formattedDate)"
                    ))
                    .accessibilityIdentifier("bookkeeping-detail-date")
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    /// 流水缺失、失效或损坏时的安全降级状态。
    private var unavailableContent: some View {
        ContentUnavailableView {
            Label(
                AccountLocalization.string(
                    "bookkeeping.search.detail.unavailable.title",
                    locale: locale
                ),
                systemImage: "doc.text.magnifyingglass"
            )
        } description: {
            Text(
                AccountLocalization.string(
                    "bookkeeping.search.detail.unavailable.message",
                    locale: locale
                )
            )
        }
        .accessibilityIdentifier("bookkeeping-detail-unavailable")
    }

    /// 生成账户生命周期状态的本地化标题。
    private func accountStatusText(
        _ state: BookkeepingTransactionAccountState
    ) -> String {
        state.localizedTitle(locale: locale)
    }

    /// 主标题播报时的字段名：主标题是备注时读「备注」，回退到分类名时读「分类」。
    private func titleFieldKey(_ presentation: BookkeepingTransactionDetailPresentation) -> String {
        presentation.note == nil ? "bookkeeping.search.detail.category" : "account.detail.note"
    }
}

#if DEBUG
#Preview("Transaction receipt · populated") {
    if let container = try? HomeDesignPreviewData.makeContainer(),
       let transactions = try? container.mainContext.fetch(FetchDescriptor<AccountTransaction>()),
       let transaction = transactions.first {
        NavigationStack {
            BookkeepingTransactionDetailView(transactionID: transaction.id)
        }
        .modelContainer(container)
        .environment(\.locale, Locale(identifier: "zh-Hans"))
    }
}
#endif
