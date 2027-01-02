import SwiftData
import SwiftUI

/// 一本小账本里的钱花在哪：按分类相加，从多到少。
struct SmallLedgerRanking {
    /// 每个分类一项，金额大的在前，没有零额的。
    let items: [CategoryRankingItem]

    /// 一共花了多少。
    let total: Decimal

    /// 第一笔到最后一笔的日期，写在总数下面。
    let days: String?

    /// - Parameters:
    ///   - items: 每个分类一项，金额大的在前；零额的会去掉。
    ///   - days: 第一笔到最后一笔的日期。
    init(items: [CategoryRankingItem], days: String?) {
        let items = items.filter { $0.amount > 0 }
        self.items = items
        total = items.reduce(.zero) { $0 + $1.amount }
        self.days = days
    }

    /// 从这本里的全部收支算出来：支出按分类相加，从多到少。
    ///
    /// - Parameters:
    ///   - transactions: 这本里的全部收支。
    ///   - locale: 分类名称和日期使用的语言环境。
    ///   - calendar: 提供时区的日历。
    ///   - catalog: 解析分类名称与图标的目录。
    init(transactions: [AccountTransaction], locale: Locale, calendar: Calendar, catalog: BookkeepingCategoryCatalog) {
        var totals: [String: (payload: AccountTransactionPayload, amount: Decimal)] = [:]
        for transaction in transactions where transaction.transactionType == .expense {
            guard let payload = try? transaction.validatedPayload(),
                  let amount = payload.bookkeepingAmount?.amount,
                  let categoryID = payload.categoryID
            else { continue }
            totals[categoryID, default: (payload, 0)].amount += amount
        }
        self.init(
            items: CategoryRankingItem.ranked(totals.compactMap { categoryID, total in
                CategoryRankingItem(
                    categoryID: categoryID, payload: total.payload, amount: total.amount, locale: locale, catalog: catalog
                )
            }),
            days: Self.dayRange(of: transactions.map(\.transactionDay), locale: locale, calendar: calendar)
        )
    }

    /// 第一天到最后一天；只有一天时写那一天，一笔都没有时为 `nil`。
    private static func dayRange(of days: [Int], locale: Locale, calendar: Calendar) -> String? {
        guard let first = days.min().flatMap({ TransactionDay.date(from: $0, calendar: calendar, locale: locale) }),
              let last = days.max().flatMap({ TransactionDay.date(from: $0, calendar: calendar, locale: locale) })
        else { return nil }
        guard first != last else {
            return first.formatted(Date.FormatStyle(locale: locale, calendar: calendar).month().day())
        }
        return (first..<last).formatted(
            Date.IntervalFormatStyle(locale: locale, calendar: calendar).month().day()
        )
    }

    /// 收成一行时写的：花得最多的那一类占多少，例如「旅行 86%」；一笔支出都没有时为 `nil`。
    ///
    /// - Parameter locale: 百分号和数字的写法。
    func headline(locale: Locale) -> String? {
        guard let top = items.first, total > 0 else { return nil }
        let share = NSDecimalNumber(decimal: top.amount / total).doubleValue
        return "\(top.title) \(share.formatted(.percent.precision(.fractionLength(0)).locale(locale)))"
    }
}

/// 「钱花在哪」：点页面上收成一行的那句弹出，写着一共花了多少和每个分类占多少；和图表页的排行一样，点一类看它的每一笔。
struct SmallLedgerRankingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode

    /// 这本里的全部收支；在里面改了、删了一笔，排行跟着变。
    @Query private var transactions: [AccountTransaction]

    @Query private var categories: [BookkeepingCategory]

    /// 汇总框的眼睛：藏着金额时总数也不写。
    @AppStorage("home.summary.amountsVisible") private var areAmountsVisible = false

    /// 翻开的那本。
    let ledger: SmallLedgerShelf.OpenLedger

    /// 点开的分类。
    @State private var path: [SmallLedgerCategoryRoute] = []

    /// 弹层多高；点开一类就拉满，好看清每一笔。
    @State private var detent = PresentationDetent.medium

    /// - Parameter ledger: 翻开的那本。
    init(ledger: SmallLedgerShelf.OpenLedger) {
        self.ledger = ledger
        _transactions = Query(AccountTransaction.smallLedgerEntriesDescriptor(id: ledger.id))
        _categories = Query()
    }

    var body: some View {
        let catalog = BookkeepingCategoryCatalog(categories: categories)
        let ranking = SmallLedgerRanking(transactions: transactions, locale: locale, calendar: calendar, catalog: catalog)
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 4) {
                        Text(areAmountsVisible
                            ? ranking.total.formattedCurrency(locale: locale, currencyCode: currencyCode)
                            : AccountLocalization.string("home.summary.mask", locale: locale))
                            .font(.system(.title, design: .serif, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Text([ledger.name, ranking.days].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .accessibilityElement(children: .combine)
                    CategoryRankingView(title: nil, items: ranking.items, currencyCode: currencyCode) {
                        SmallLedgerCategoryRoute(categoryID: $0.id)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: ReadableContentWidth.maxContentWidth)
                .frame(maxWidth: .infinity)
            }
            .paperPage()
            .navigationTitle(AccountLocalization.string("smallLedger.page.categories", locale: locale))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: SmallLedgerCategoryRoute.self) { route in
                SmallLedgerCategoryEntriesView(
                    categoryID: route.categoryID, transactions: transactions, total: ranking.total, catalog: catalog
                )
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AccountLocalization.string("common.close", locale: locale), systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("small-ledger-ranking-close")
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .onChange(of: path) { _, path in
            if !path.isEmpty { detent = .large }
        }
        .presentationDragIndicator(.visible)
    }
}

/// 在「钱花在哪」里点开的一类。
private struct SmallLedgerCategoryRoute: Hashable {
    /// 含收支方向前缀的分类标识，例如 `expense.dining`。
    let categoryID: String
}

/// 一本小账本里某个分类的每一笔支出，写法和图表页的分类明细一样；点一笔进详情，可以改、可以删。
private struct SmallLedgerCategoryEntriesView: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode

    @Query(BookkeepingSearchPresentation.accountDescriptor()) private var accounts: [Account]

    /// 含收支方向前缀的分类标识。
    let categoryID: String

    /// 这本里的全部收支。
    let transactions: [AccountTransaction]

    /// 这本一共花了多少，算这一类的占比用。
    let total: Decimal

    /// 分类目录。
    let catalog: BookkeepingCategoryCatalog

    /// 点开的那一笔；不为空时推入详情。
    @State private var openedTransactionID: UUID?

    var body: some View {
        let entries = BookkeepingSearchPresentation(
            transactions: transactions,
            accounts: accounts,
            query: "",
            entryFilter: .expense,
            categoryID: categoryID,
            calendar: calendar,
            locale: locale,
            catalog: catalog
        )
        List {
            BookkeepingDayGroupSections(
                dayGroups: entries.dayGroups,
                identifierPrefix: "small-ledger-category",
                onOpen: { openedTransactionID = $0 }
            )
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(22)
        .contentMargins(.top, 8, for: .scrollContent)
        .readableListWidth()
        .overlay {
            if entries.dayGroups.isEmpty { CategoryEntriesEmptyView() }
        }
        .paperTopBar {
            if let summary = entries.summary, summary.count > 0 {
                Text(CategoryEntriesView.summaryText(
                    summary, total: total, entryType: .expense, locale: locale, currencyCode: currencyCode
                ))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .accessibilityIdentifier("small-ledger-category-summary")
            }
        }
        .paperPage()
        .navigationTitle(CategoryEntriesView.title(of: categoryID, entryType: .expense, in: catalog, locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openedTransactionID) { transactionID in
            BookkeepingTransactionDetailView(transactionID: transactionID)
        }
    }
}
