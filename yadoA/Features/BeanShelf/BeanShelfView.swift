import SwiftData
import SwiftUI

/// 豆架：每个月一罐，一层三罐，年和月都从新到旧，这个月的在左上角。从账单页进来，点一罐看里面。
///
/// 所有人免费。这个月的罐子开着盖，过完自动盖上；活动月份记满了就贴上封条（`BeanJarEdition`）。
struct BeanShelfView: View {
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 架上的罐子，和点开的一罐共用。
    private let store = BeanShelfStore.shared

    var body: some View {
        let jars = store.shelf?.jars ?? []
        let years = store.shelf?.years ?? []
        ScrollView {
            // 一层一层地懒加载，几年的罐子也只画屏幕附近的几层
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(years) { year in
                    BeanShelfYearSection(year: year, columns: columns, isFirst: year.id == years.first?.id)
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
        .accessibilityIdentifier("bean-shelf")
        .refreshesBeanShelf()
        .task(id: store.isComplete, priority: .utility) {
            guard store.isComplete, let shelf = store.shelf else { return }
            BeanShelfHomeHint.markShelfOpened(shelf.jars)
            // 屏幕上的先摆，空下来再摆下面的
            try? await Task.sleep(for: .milliseconds(800))
            await BeanJarPileCache.shared.prepare(shelf.jars.map(\.pile))
        }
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

    /// 哪一年和里面的罐子。
    let year: BeanShelfYear

    /// 一层几罐。
    let columns: Int

    /// 是不是最上面的一年；其余和上一年隔开一些。
    let isFirst: Bool

    var body: some View {
        // 不套 VStack：每一层都直接放在外面的 LazyVStack 里，滚到才画
        Section {
            ForEach(rows) { row in
                BeanShelfRow(row: row, columns: columns)
            }
        } header: {
            header
                .padding(.top, topSpacing)
        }
    }

    /// 标题上面多留的空。
    private var topSpacing: CGFloat {
        isFirst ? 0 : 20
    }

    /// 「2026年」和「7 罐 · 502 颗豆」。
    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(BeanShelfText(locale: locale, calendar: calendar).yearTitle(year.year))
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

    /// 几罐、几颗豆。
    private var summary: String {
        let text = BeanShelfText(locale: locale, calendar: calendar)
        return [text.jars(year.jars.count), text.beans(year.beanCount)].joined(separator: " · ")
    }

    /// 按一层几罐切开。
    private var rows: [BeanShelfRow.Row] {
        stride(from: 0, to: year.jars.count, by: columns).map { start in
            BeanShelfRow.Row(jars: Array(year.jars[start..<min(start + columns, year.jars.count)]))
        }
    }
}

/// 一层：几只罐子站在一块手绘的木板上，下面写月份和颗数。
private struct BeanShelfRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 一层里的罐子。
    struct Row: Identifiable {
        /// 从左到右。
        let jars: [BeanShelfJar]
        /// 用第一只罐子的月份当标识。
        var id: Int { jars.first?.id ?? 0 }
    }

    /// 这一层的罐子。
    let row: Row

    /// 一层最多几罐；不满时右边空着。
    let columns: Int

    /// 木板的厚度。
    private static let plankHeight: CGFloat = 9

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
                    .aspectRatio(BeanJarView.Viewport.shelf.aspectRatio, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
        }
        .background(alignment: .top) { plank }
    }

    /// 一只罐子和它的标签。
    private func cell(_ jar: BeanShelfJar) -> some View {
        VStack(spacing: 0) {
            BeanJarView(
                pile: jar.pile,
                closure: jar.closure,
                seal: jar.isSealed ? BeanJarSeal(locale: locale) : nil,
                viewport: .shelf
            )
            Color.clear
                .frame(height: Self.plankHeight + 7)
            Text(shelfText.monthTitle(jar.month))
                .font(.system(.subheadline, design: .serif, weight: .semibold))
            detail(jar)
                .font(.caption2)
                .padding(.top, 2)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    /// 月份下面的小字：特别版写红字，进行中的活动写还差几天，其余写颗数。
    @ViewBuilder
    private func detail(_ jar: BeanShelfJar) -> some View {
        if jar.isSealed {
            Text(shelfText.string("bean.shelf.edition.label"))
                .foregroundStyle(Color(.ledgerRed))
        } else if let daysLeft = jar.daysLeftToSeal {
            Text(shelfText.daysLeft(daysLeft))
                .foregroundStyle(Color(.ledgerRed))
        } else {
            Text(shelfText.beans(jar.beans.count, isShort: true))
                .foregroundStyle(.secondary)
        }
    }

    /// 罐子脚下的木板：两条横线，两头封口。高度按一层罐子的宽高比算，正好接在罐底。
    private var plank: some View {
        VStack(spacing: 0) {
            Color.clear
                .aspectRatio(BeanJarView.Viewport.shelf.aspectRatio * CGFloat(columns), contentMode: .fit)
            BeanShelfPlank(seed: UInt64(row.id))
                .stroke(Color.primary, style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                .frame(height: Self.plankHeight)
        }
        .accessibilityHidden(true)
    }

    /// 文案工具。
    private var shelfText: BeanShelfText {
        BeanShelfText(locale: locale, calendar: calendar)
    }

    /// 读屏念「2026年11月, 95 颗豆」，特别版和进行中的活动多念一句。
    private func accessibilityLabel(_ jar: BeanShelfJar) -> String {
        var parts = [jar.month.formatted(locale: locale, calendar: calendar), shelfText.beans(jar.beans.count)]
        if jar.isSealed {
            parts.append(shelfText.string("bean.shelf.edition.label"))
        } else if let daysLeft = jar.daysLeftToSeal {
            parts.append(shelfText.daysLeft(daysLeft))
        }
        return parts.joined(separator: ", ")
    }
}

/// 一块侧面看的薄木板：上下两条手绘横线，两头用短线封住。
private struct BeanShelfPlank: Shape {
    /// 笔迹种子，每一层略有不同。
    let seed: UInt64

    func path(in rect: CGRect) -> Path {
        var random = BillJarRandom(seed: seed)
        /// 一条略有起伏的横线。
        func line(from start: CGFloat, to end: CGFloat, y: CGFloat) -> Path {
            let points = (0...5).map { index in
                CGPoint(x: start + (end - start) * CGFloat(index) / 5, y: y + random.jitter(0.6))
            }
            return BillJarDrawing.curve(points)
        }
        var path = line(from: rect.minX, to: rect.maxX, y: rect.minY + 1)
        path.addPath(line(from: rect.minX + 2, to: rect.maxX - 2, y: rect.maxY - 1))
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + 1))
        path.addLine(to: CGPoint(x: rect.minX + 2, y: rect.maxY - 1))
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY + 1))
        path.addLine(to: CGPoint(x: rect.maxX - 2, y: rect.maxY - 1))
        return path
    }
}

/// 豆架各处的文案：月份、罐数、颗数和还差几天，数字按当前语言格式化，英文分单复数。
struct BeanShelfText {
    let locale: Locale
    let calendar: Calendar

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

    /// 「95 颗豆」；豆架上每一罐下面只写「95 颗」。
    ///
    /// - Parameters:
    ///   - count: 颗数。
    ///   - isShort: 是否用短的写法。
    func beans(_ count: Int, isShort: Bool = false) -> String {
        counted(isShort ? "bean.shelf.beans.short" : "bean.shelf.beans", count)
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

    /// 月份、年份的写法和账单报告一致；这里用不到金额，币种留空。
    private var report: BillReportText {
        BillReportText(locale: locale, calendar: calendar, currencyCode: "")
    }
}

/// 账单页汇总框下面的入口：三只小罐子站在线上，「豆架 / 攒了 7 罐」。
struct BeanShelfEntryRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 装了豆子的罐子有几只。
    let jarCount: Int

    /// 这个月的活动还差几天；没有活动或已经封好时为 `nil`。
    let daysLeftToSeal: Int?

    var body: some View {
        NavigationLink(value: ProfileRoute.beanShelf) {
            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 18) {
                    HStack(alignment: .bottom, spacing: 5) {
                        ForEach(0..<min(max(jarCount, 1), 3), id: \.self) { index in
                            BeanJarIcon(height: 48, index: index)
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
        if let daysLeftToSeal { return text.counted("bean.shelf.entry.edition", daysLeftToSeal) }
        guard jarCount > 0 else { return text.string("bean.shelf.entry.empty") }
        return text.counted("bean.shelf.entry", jarCount)
    }
}
