import SwiftUI

/// 可复用分类排行的展示数据，不依赖 Charts 页面或 SwiftData 查询。
struct CategoryRankingItem: Identifiable, Equatable {
    /// 分类的稳定标识。
    let id: String
    /// 已本地化的分类名称。
    let title: String
    /// 分类的 SF Symbols 图标。
    let symbolName: String
    /// 分类汇总金额，使用 Decimal 保持金额精度。
    let amount: Decimal
}

/// 分类排行榜，直接写在纸面上、不带卡片底；调用方传入当前筛选下的分类汇总，组件负责排序和占比展示。
///
/// 传了 `route` 时每一行都能点，用 `NavigationLink(value:)` 推入这个分类的明细（图表页、分类统计页、账单报告）；
/// 不传时只展示（引导页的演示），用不带路由的初始化方法。
/// 账单报告另外用到两项：只先列前几名、其余收成一行点开再看（`visibleLimit`），以及占比后面的一小段说明（`note`，例如和上月比）。
struct CategoryRankingView<Route: Hashable>: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 已本地化的排行榜标题；外面已经写了标题时为 `nil`，连下面那道线一起不画。
    let title: String?
    /// 每个分类一项的汇总数据；零额分类不展示。
    let items: [CategoryRankingItem]
    /// 金额展示使用的货币代码，由调用方传入（图表取账本币种）。
    let currencyCode: String
    /// 点某个分类时推入的路由；为 `nil` 时各行不能点。
    let route: ((CategoryRankingItem) -> Route)?
    /// 先列出的前几名，其余收成一行「展开其余 N 类」；为 `nil` 时全部列出。
    private(set) var visibleLimit: Int?
    /// 占比后面跟的一小段说明，例如「↑12%」；为 `nil` 或返回 `nil` 时不写。
    private(set) var note: ((CategoryRankingItem) -> String?)?

    /// 是否已经展开了收起的那几类。
    @State private var isExpanded = false

    /// 创建可点的排行榜。
    ///
    /// - Parameters:
    ///   - title: 已本地化的排行榜标题；外面已经写了时传 `nil`。
    ///   - items: 每个分类一项的汇总数据。
    ///   - currencyCode: 金额展示使用的货币代码。
    ///   - visibleLimit: 先列出的前几名，其余收成一行；为 `nil` 时全部列出。
    ///   - note: 占比后面跟的一小段说明；为 `nil` 时不写。
    ///   - route: 点某个分类时推入的路由，所在导航栈要注册这种路由的目标页。
    init(
        title: String?,
        items: [CategoryRankingItem],
        currencyCode: String,
        visibleLimit: Int? = nil,
        note: ((CategoryRankingItem) -> String?)? = nil,
        route: @escaping (CategoryRankingItem) -> Route
    ) {
        self.title = title
        self.items = items
        self.currencyCode = currencyCode
        self.visibleLimit = visibleLimit
        self.note = note
        self.route = route
    }

    var body: some View {
        let rankedItems = items.filter { $0.amount > 0 }.sorted {
            $0.amount == $1.amount ? $0.id < $1.id : $0.amount > $1.amount
        }
        let total = rankedItems.reduce(Decimal.zero) { $0 + $1.amount }
        let maximum = rankedItems.first?.amount ?? .zero
        // 收起时只列前几名；占比和比例线仍按全部分类算
        let shownItems = isExpanded ? rankedItems : Array(rankedItems.prefix(visibleLimit ?? rankedItems.count))
        let hiddenItems = rankedItems.dropFirst(shownItems.count)

        VStack(alignment: .leading, spacing: 14) {
            if let title {
                VStack(alignment: .leading, spacing: 7) {
                    Text(title)
                        .font(.system(.headline, design: .serif))
                        .accessibilityAddTraits(.isHeader)
                    // 与首页日期标题下的重线一致，标出一段明细的开头。
                    HandDrawnRule(seed: 17)
                        .stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                        .frame(height: 3)
                        .accessibilityHidden(true)
                }
            }

            if rankedItems.isEmpty {
                Text(AccountLocalization.string("category.ranking.empty", locale: locale))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 64)
            } else {
                ForEach(shownItems) { item in
                    if let route {
                        NavigationLink(value: route(item)) {
                            rankingRow(item, total: total, maximum: maximum, isLink: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(Text(AccountLocalization.formatted(
                            "category.ranking.open.hint",
                            value: item.title,
                            locale: locale
                        )))
                    } else {
                        rankingRow(item, total: total, maximum: maximum, isLink: false)
                    }
                }
                if !hiddenItems.isEmpty {
                    showAllRow(Array(hiddenItems))
                }
            }
        }
        .padding(.horizontal, 2)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        // 先声明为容器：各行能点进明细，整块的标识不能盖掉每一行自己的标识
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("category-ranking")
    }

    /// 收起的那几类合成一行：写几类、合计多少，点一下全部列出。
    private func showAllRow(_ hiddenItems: [CategoryRankingItem]) -> some View {
        let amount = hiddenItems.reduce(Decimal.zero) { $0 + $1.amount }
            .formattedCurrency(locale: locale, currencyCode: currencyCode)
        return Button {
            withAnimation(.easeInOut(duration: 0.25)) {
                isExpanded = true
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(AccountLocalization.formatted(
                    "category.ranking.showAll",
                    value: hiddenItems.count.formatted(.number.locale(locale)),
                    locale: locale
                ))
                .font(.subheadline)
                Spacer(minLength: 8)
                Text(amount)
                    .font(.system(.subheadline, design: .serif).monospacedDigit())
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.secondary)
            // 和上面各行的文字对齐：让出图标那一列
            .padding(.leading, 48)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("category-ranking-show-all")
    }

    /// 一行分类信息；大字号下将金额移至下一行，保证名称和金额可完整阅读。
    ///
    /// - Parameter isLink: 能点进明细时行尾加一个箭头，整行都是点击区域。
    private func rankingRow(
        _ item: CategoryRankingItem,
        total: Decimal,
        maximum: Decimal,
        isLink: Bool
    ) -> some View {
        let share = ratio(item.amount, to: total)
            .formatted(.percent.precision(.fractionLength(1)).locale(locale))
        // 占比后面接上说明（例如和上月比），读屏也一起念
        let percentage = [share, note?(item)].compactMap { $0 }.joined(separator: " · ")
        let amount = item.amount.formattedCurrency(locale: locale, currencyCode: currencyCode)

        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.symbolName)
                .font(.body)
                .foregroundStyle(Color.accentColor)
                .frame(width: 36, height: 36)
                .background(Color.accentColor.opacity(0.08), in: HandDrawnBlob(seed: item.id.handDrawnSeed))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                if dynamicTypeSize.isAccessibilitySize {
                    categoryLabel(item, percentage: percentage)
                    Text(amount)
                        .font(.system(.subheadline, design: .serif).monospacedDigit())
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            categoryLabel(item, percentage: percentage)
                            Spacer(minLength: 0)
                            Text(amount)
                                .font(.system(.subheadline, design: .serif).monospacedDigit())
                                .fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            categoryLabel(item, percentage: percentage)
                            Text(amount)
                                .font(.system(.subheadline, design: .serif).monospacedDigit())
                        }
                    }
                }

                LedgerRankingBar(value: ratio(item.amount, to: maximum), seed: item.id.handDrawnSeed)
            }

            if isLink {
                // 和左边图标等高，箭头落在图标的垂直中线上
                LedgerChevron()
                    .frame(height: 36)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.title))
        .accessibilityValue(Text("\(amount), \(percentage)"))
        .accessibilityIdentifier("category-ranking-\(item.id)")
    }

    /// 分类名称与本周期金额占比。
    private func categoryLabel(_ item: CategoryRankingItem, percentage: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(item.title)
                .font(.subheadline.weight(.medium))
            Text(percentage)
                .font(.system(.caption, design: .serif).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }

    /// 只在绘制比例时转为 Double，空分母返回零。
    private func ratio(_ amount: Decimal, to total: Decimal) -> Double {
        guard total > 0 else { return 0 }
        return min(max(NSDecimalNumber(decimal: amount / total).doubleValue, 0), 1)
    }
}

extension CategoryRankingView where Route == Never {
    /// 创建只展示、不能点的排行榜，例如引导页里的演示。
    ///
    /// - Parameters:
    ///   - title: 已本地化的排行榜标题；外面已经写了时传 `nil`。
    ///   - items: 每个分类一项的汇总数据。
    ///   - currencyCode: 金额展示使用的货币代码。
    init(title: String?, items: [CategoryRankingItem], currencyCode: String) {
        self.title = title
        self.items = items
        self.currencyCode = currencyCode
        self.route = nil
    }
}

/// 排行里的一道比例线：一笔粗墨线表示这一项相对最高一项的比例，底下的淡线是满格长度。分类排行和资产排行共用。
struct LedgerRankingBar: View {
    /// 比例，0...1。
    let value: Double

    /// 笔迹种子，同一项每次画出来的抖动一样。
    let seed: UInt64

    var body: some View {
        let style = StrokeStyle(lineWidth: 4, lineCap: .round)
        ZStack {
            HandDrawnRule(seed: seed)
                .stroke(Color.primary.opacity(0.1), style: style)
            HandDrawnRule(seed: seed)
                .trim(from: 0, to: value)
                .stroke(Color.primary.opacity(0.85), style: style)
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

#Preview("Expense ranking") {
    CategoryRankingView(
        title: "支出排行榜",
        items: [
            .init(id: "dining", title: "餐饮", symbolName: "fork.knife", amount: 407.55),
            .init(id: "shopping", title: "购物", symbolName: "bag", amount: 500.13),
            .init(id: "entertainment", title: "娱乐", symbolName: "gamecontroller", amount: 1525.34)
        ],
        currencyCode: BookkeepingCurrency.fallbackCode
    )
    .padding()
    .paperPage()
}

#Preview("Empty ranking") {
    CategoryRankingView(title: "Income ranking", items: [], currencyCode: BookkeepingCurrency.fallbackCode)
        .padding()
        .preferredColorScheme(.dark)
}
