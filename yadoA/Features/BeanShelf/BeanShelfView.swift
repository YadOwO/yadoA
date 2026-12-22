import SwiftData
import SwiftUI

/// 豆架：每个月一罐，一层三罐，年和月都从新到旧，这个月的在左上角。从账单页进来，点一罐看里面。
///
/// 记过账的一天一颗豆；豆子的大小看什么（`BeanMeasure`）在右上角选，点开一罐和分享图跟着变。
/// 所有人免费。这个月的罐子开着盖，过完自动盖上；活动月份记满了就贴上封条（`BeanJarEdition`）。
struct BeanShelfView: View {
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 豆子的大小看什么。
    @AppStorage(BeanMeasure.storageKey) private var measure = BeanMeasure.standard

    /// 架上的罐子，和点开的一罐共用。
    private let store = BeanShelfStore.shared

    var body: some View {
        let jars = store.shelf?.jars ?? []
        let years = store.shelf?.years ?? []
        ScrollView {
            // 一层一层地懒加载，几年的罐子也只画屏幕附近的几层
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(years) { year in
                    BeanShelfYearSection(
                        year: year,
                        measure: measure,
                        columns: columns,
                        isFirst: year.id == years.first?.id
                    )
                }
                if store.isComplete, jars.count == 1 {
                    firstJarNote
                        .padding(.top, 20)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
        }
        .readableContentWidth()
        .paperPage()
        .navigationTitle(text("bean.shelf.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { measureMenu }
        }
        .accessibilityIdentifier("bean-shelf")
        .refreshesBeanShelf()
        .task(id: store.isComplete) {
            guard store.isComplete, let shelf = store.shelf else { return }
            BeanShelfHomeHint.markShelfOpened(shelf.jars)
        }
        .appHaptic(.selection, trigger: measure)
    }

    /// 右上角选豆子的大小看什么，按钮上写着现在看的。
    private var measureMenu: some View {
        Menu {
            Picker(text("bean.measure.title"), selection: $measure) {
                ForEach(BeanMeasure.allCases) { option in
                    Text(text(option.menuTitleKey)).tag(option)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(text(measure.titleKey))
                    .font(.subheadline.weight(.medium))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .padding(.horizontal, 4)
        }
        .foregroundStyle(.primary)
        .accessibilityLabel(text("bean.measure.title"))
        .accessibilityValue(text(measure.menuTitleKey))
        .accessibilityIdentifier("bean-shelf-measure")
    }

    /// 一层几罐；超大字号时少放一罐，标签才写得下。
    private var columns: Int {
        dynamicTypeSize.isAccessibilitySize ? 2 : 3
    }

    /// 架上只有一罐时说清楚以后会怎样，顺手提醒可以导入旧账。
    private var firstJarNote: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(text("bean.shelf.first.message"))
                .font(.system(.callout, design: .serif, weight: .semibold))
                .lineSpacing(5)
            VStack(alignment: .leading, spacing: 0) {
                Text(text("bean.shelf.first.import"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                BillImportEntryView(container: modelContext.container)
                    .labelStyle(BeanShelfImportLabelStyle())
                    .buttonStyle(.plain)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }

    /// 按当前应用语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 豆架上导入入口的样子：一行字加箭头，不带图标。
private struct BeanShelfImportLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
                .font(.subheadline.weight(.semibold))
            LedgerChevron()
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// 豆架上的一年：标题一行，下面一层层罐子。
private struct BeanShelfYearSection: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode

    /// 哪一年和里面的罐子。
    let year: BeanShelfYear

    /// 豆子的大小看什么。
    let measure: BeanMeasure

    /// 一层几罐。
    let columns: Int

    /// 是不是最上面的一年；其余和上一年隔开一些。
    let isFirst: Bool

    var body: some View {
        // 不套 VStack：每一层都直接放在外面的 LazyVStack 里，滚到才画
        Section {
            ForEach(rows) { row in
                BeanShelfRow(row: row, measure: measure, columns: columns)
            }
        } header: {
            header
                .padding(.top, topSpacing)
        }
    }

    /// 标题上面多留的空。
    private var topSpacing: CGFloat {
        isFirst ? 0 : 26
    }

    /// 「2026年」和「7 罐 · ¥63,204」。
    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(shelfText.yearTitle(year.year))
                .font(.system(.title3, design: .serif, weight: .semibold))
            Spacer(minLength: 8)
            Text(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("bean-shelf-year-\(year.year)")
    }

    /// 几罐、这一年合计多少。
    private var summary: String {
        [shelfText.jars(year.jars.count), shelfText.amount(measure, of: year.totals)].joined(separator: " · ")
    }

    /// 文案工具。
    private var shelfText: BeanShelfText {
        BeanShelfText(locale: locale, calendar: calendar, currencyCode: currencyCode)
    }

    /// 按一层几罐切开。
    private var rows: [BeanShelfRow.Row] {
        stride(from: 0, to: year.jars.count, by: columns).map { start in
            BeanShelfRow.Row(jars: Array(year.jars[start..<min(start + columns, year.jars.count)]))
        }
    }
}

/// 一层：几只罐子站在一条手绘的线上，下面一行写月份和这个月多少。
private struct BeanShelfRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode

    /// 一层里的罐子。
    struct Row: Identifiable {
        /// 从左到右。
        let jars: [BeanShelfJar]
        /// 用第一只罐子的月份当标识。
        var id: Int { jars.first?.id ?? 0 }
    }

    /// 这一层的罐子。
    let row: Row

    /// 豆子的大小看什么。
    let measure: BeanMeasure

    /// 一层最多几罐；不满时右边空着。
    let columns: Int

    /// 罐子脚下那条线占的高度。
    private static let ruleHeight: CGFloat = 3

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(row.jars) { jar in
                NavigationLink(value: ProfileRoute.beanJar(jar.month)) {
                    cell(jar)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel(jar))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("bean-shelf-jar-\(jar.id)")
            }
            ForEach(row.jars.count..<max(columns, row.jars.count), id: \.self) { _ in
                Color.clear
                    .aspectRatio(viewport.aspectRatio, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
        }
        .background(alignment: .top) { rule }
    }

    /// 这一层的格子多高：有罐子开着盖时上面多留一些。
    private var viewport: BeanJarView.Viewport {
        row.jars.contains { $0.closure == .open } ? .openShelf : .shelf
    }

    /// 一只罐子和它的标签。
    private func cell(_ jar: BeanShelfJar) -> some View {
        VStack(spacing: 0) {
            BeanJarView(
                pile: jar.pile(by: measure),
                closure: jar.closure,
                seal: jar.isSealed ? BeanJarSeal(locale: locale) : nil,
                viewport: viewport
            )
            Color.clear
                .frame(height: Self.ruleHeight + 5)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(shelfText.monthTitle(jar.month))
                    .font(.system(.footnote, design: .serif, weight: .semibold))
                    .layoutPriority(1)
                detail(jar)
                    .font(.caption2)
            }
            .padding(.horizontal, 2)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    /// 月份右边的小字：特别版写红字，进行中的活动写还差几天，其余写这个月多少。
    @ViewBuilder
    private func detail(_ jar: BeanShelfJar) -> some View {
        if jar.isSealed {
            Text(shelfText.string("bean.shelf.edition.label"))
                .foregroundStyle(Color(.ledgerRed))
        } else if let daysLeft = jar.daysLeftToSeal {
            Text(shelfText.daysLeft(daysLeft))
                .foregroundStyle(Color(.ledgerRed))
        } else {
            Text(shelfText.amount(measure, of: jar.totals))
                .amountTone(amountTone(jar))
                .foregroundStyle(.secondary)
        }
    }

    /// 和豆子同一个规则上色：看结余时只给选的那一边上色。
    private func amountTone(_ jar: BeanShelfJar) -> AmountTone {
        switch measure.tint(of: measure.value(of: jar.totals)) {
        case .positive: .positive
        case .negative: .negative
        case nil: .neutral
        }
    }

    /// 罐子脚下的线。高度按一层罐子的宽高比算，正好接在罐底。
    private var rule: some View {
        VStack(spacing: 0) {
            Color.clear
                .aspectRatio(viewport.aspectRatio * CGFloat(columns), contentMode: .fit)
            HandDrawnRule(seed: UInt64(row.id))
                .stroke(Color.primary, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .frame(height: Self.ruleHeight)
        }
        .accessibilityHidden(true)
    }

    /// 文案工具。
    private var shelfText: BeanShelfText {
        BeanShelfText(locale: locale, calendar: calendar, currencyCode: currencyCode)
    }

    /// 读屏念「2026年11月, 26 颗豆, 支出, ¥6,277」，特别版和进行中的活动多念一句。
    private func accessibilityLabel(_ jar: BeanShelfJar) -> String {
        var parts = [
            jar.month.formatted(locale: locale, calendar: calendar),
            shelfText.beans(jar.recordedDays),
            shelfText.string(measure.titleKey),
            shelfText.amount(measure, of: jar.totals)
        ]
        if jar.isSealed {
            parts.append(shelfText.string("bean.shelf.edition.label"))
        } else if let daysLeft = jar.daysLeftToSeal {
            parts.append(shelfText.daysLeft(daysLeft))
        }
        return parts.joined(separator: ", ")
    }
}

/// 豆架各处的文案：月份、罐数、颗数、金额和还差几天，数字按当前语言格式化，英文分单复数。
struct BeanShelfText {
    let locale: Locale
    let calendar: Calendar

    /// 账本币种；不写金额的地方留空。
    var currencyCode = ""

    /// 取一条文案。
    func string(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }

    /// 带一个数量的文案；数量是 1 时取 `<键>.one`。
    ///
    /// - Parameters:
    ///   - key: 文案键。
    ///   - count: 数量。
    func counted(_ key: String, _ count: Int) -> String {
        AccountLocalization.formatted(
            count == 1 ? key + ".one" : key,
            value: count.formatted(.number.locale(locale)),
            locale: locale
        )
    }

    /// 「7 罐」。
    func jars(_ count: Int) -> String {
        counted("bean.shelf.jars", count)
    }

    /// 「26 颗豆」。
    func beans(_ count: Int) -> String {
        counted("bean.shelf.beans", count)
    }

    /// 一个月或一年在这个维度上一共多少：看笔数写「95 笔」，其余写取整的金额。
    ///
    /// - Parameters:
    ///   - measure: 看什么。
    ///   - totals: 这段时间的收支。
    func amount(_ measure: BeanMeasure, of totals: BillTotals) -> String {
        guard measure != .count else { return counted("bean.shelf.entries", totals.transactionCount) }
        return report.wholeMoney(measure.value(of: totals))
    }

    /// 「还差 3 天」。
    func daysLeft(_ count: Int) -> String {
        counted("bean.shelf.edition.days_left", count)
    }

    /// 「11月」。
    func monthTitle(_ month: HomeMonth) -> String {
        report.monthTitle(month)
    }

    /// 「2026年」。
    func yearTitle(_ year: Int) -> String {
        report.periodTitle(.year(year))
    }

    /// 月份、年份、金额的写法和账单报告一致。
    private var report: BillReportText {
        BillReportText(locale: locale, calendar: calendar, currencyCode: currencyCode)
    }
}

/// 账单页汇总框下面的入口：最近的三罐站在线上，「豆架 / 攒了 7 罐」。罐子和豆架第一层一样，也从新到旧。
struct BeanShelfEntryRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 最多放几罐。
    static let visibleJars = 3

    /// 豆子的大小看什么，在豆架上选。
    @AppStorage(BeanMeasure.storageKey) private var measure = BeanMeasure.standard

    /// 最近的几罐，从新到旧，第一只是这个月的。
    let jars: [BeanShelfJar]

    /// 装了豆子的罐子一共有几只。
    let jarCount: Int

    var body: some View {
        NavigationLink(value: ProfileRoute.beanShelf) {
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 18) {
                    HStack(alignment: .bottom, spacing: 5) {
                        ForEach(jars) { jar in
                            BeanJarIcon(height: 48, jar: jar, measure: measure)
                        }
                    }
                    .padding(.leading, 8)
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(text.string("bean.shelf.title"))
                                .font(.system(.body, design: .serif, weight: .semibold))
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        LedgerChevron()
                    }
                    .frame(minHeight: 48)
                    .padding(.bottom, 4)
                }
                HandDrawnRule(seed: 29)
                    .stroke(Color.primary.opacity(0.85), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                    .frame(height: 3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([text.string("bean.shelf.title"), subtitle].joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("bill-bean-shelf")
    }

    /// 文案工具。
    private var text: BeanShelfText {
        BeanShelfText(locale: locale, calendar: calendar)
    }

    /// 活动进行中写还差几天；平时写攒了几罐，一罐都没有时说这是什么。
    private var subtitle: String {
        if let daysLeftToSeal = jars.first?.daysLeftToSeal { return text.counted("bean.shelf.entry.edition", daysLeftToSeal) }
        guard jarCount > 0 else { return text.string("bean.shelf.entry.empty") }
        return text.counted("bean.shelf.entry", jarCount)
    }
}
