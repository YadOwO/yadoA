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

    /// 收成一行时写的：花得最多的那一类占多少，例如「旅行 86%」；一笔支出都没有时为 `nil`。
    ///
    /// - Parameter locale: 百分号和数字的写法。
    func headline(locale: Locale) -> String? {
        guard let top = items.first, total > 0 else { return nil }
        let share = NSDecimalNumber(decimal: top.amount / total).doubleValue
        return "\(top.title) \(share.formatted(.percent.precision(.fractionLength(0)).locale(locale)))"
    }
}

/// 「钱花在哪」：点页面上收成一行的那句弹出，写着一共花了多少和每个分类占多少。
struct SmallLedgerRankingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode

    /// 汇总框的眼睛：藏着金额时总数也不写。
    @AppStorage("home.summary.amountsVisible") private var areAmountsVisible = false

    /// 这本的名字。
    let ledgerName: String

    /// 排好的分类。
    let ranking: SmallLedgerRanking

    var body: some View {
        NavigationStack {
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
                        Text([ledgerName, ranking.days].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .accessibilityElement(children: .combine)
                    CategoryRankingView(title: nil, items: ranking.items, currencyCode: currencyCode)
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AccountLocalization.string("common.close", locale: locale), systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("small-ledger-ranking-close")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
