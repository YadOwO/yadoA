import SwiftUI

/// 月度分享图上要写的全部内容，文字都已按当前语言排好；打开分享页时从月度报告取一次。点开豆架上的一罐也用它。
struct BillShareContent: Identifiable {
    /// 罐子右边的一条小字。
    typealias Note = BeanJarScene.Note

    /// 哪个月 `YYYYMM`。
    let id: Int

    /// 豆子的大小看什么。
    let measure: BeanMeasure

    /// 摆豆子要的数据；和豆架上的是同一堆。
    let pile: BeanJarPileRequest

    /// 「十一月，攒了 26 颗豆。」
    let headline: String

    /// 「一共花了 ¥6,070。」只在显示金额时写。
    let totalLine: String

    /// 说明怎么看：「一天一颗豆，花得越多，豆越大。」
    let caption: String

    /// 最大的一颗是哪天；都一样大（例如这个月没有收入）时为 `nil`。看笔数时带着那天记了几笔。
    let peak: Note?

    /// 最大一颗那天的金额，只在显示金额时写；看笔数时没有。
    let peakAmount: Note.Detail?

    /// 最大的一笔支出：只写分类和日期，不写备注、商家，免得带出隐私；没有支出时为 `nil`。
    let largest: Note?

    /// 最大一笔的金额，只在显示金额时写，换掉日期。
    let largestAmount: Note.Detail?

    /// 记得最多的支出分类；没有支出时为 `nil`。
    let frequent: Note?

    /// 落款左边的 App 名。
    let appName: String

    /// 落款右边的年月。
    let period: String

    /// 活动月份记满了天数时是特别版：标题换掉、贴封条、右边写满笔画，不写金额也没有开关；普通月份为 `nil`。
    let sealedEdition: BeanJarEdition?

    /// 封条和笔画按哪种语言写；导出图片时环境里没有 App 选的语言，要自己带着。
    let locale: Locale

    /// 从月度报告取内容；年度报告、这个月没记过账时为 `nil`。
    ///
    /// - Parameters:
    ///   - report: 月度报告。
    ///   - text: 报告的文案工具，带当前语言和账本币种。
    ///   - measure: 豆子的大小看什么。
    init?(report: BillReportPresentation, text: BillReportText, measure: BeanMeasure) {
        guard case let .month(month) = report.scope, !report.days.isEmpty else { return nil }
        let count = report.recordedDays
        let countText = count.formatted(.number.locale(text.locale))
        let edition = BeanJarEdition.sealed(month: month, recordedDays: count)
        sealedEdition = edition
        locale = text.locale
        id = month.value
        self.measure = measure
        pile = BeanJarPileRequest(month: month, days: report.days, measure: measure)
        if let edition {
            headline = text.string("bean.shelf.edition.share.headline")
            caption = text.format(
                "bean.shelf.edition.caption",
                edition.requiredDays.formatted(.number.locale(text.locale)),
                countText
            )
        } else {
            headline = text.format(
                count == 1 ? "bill.share.headline.one" : "bill.share.headline",
                text.fullMonthTitle(month),
                countText
            )
            caption = text.string("bill.share.caption.\(measure.rawValue)")
        }
        totalLine = Self.totalLine(report.totals, measure: measure, text: text)
        let peakDay = BeanJarDay.peak(in: report.days, by: measure)
        peak = peakDay.map { Self.peakNote($0, measure: measure, text: text) }
        peakAmount = peakDay.flatMap { Self.peakAmount($0, measure: measure, text: text) }
        let largestEntry = report.largestExpenses.first
        largest = largestEntry.map { entry in
            Note(
                label: text.string("bill.report.fact.largest"),
                value: entry.categoryTitle,
                detail: Note.Detail(text: text.dayTitle(entry.transactionDay))
            )
        }
        largestAmount = largestEntry.map { Note.Detail(text: text.wholeMoney($0.amount), style: .strong) }
        frequent = report.mostFrequentExpense.map { frequent in
            Note(
                label: text.string("bill.report.fact.frequent"),
                value: text.format(
                    "bill.share.frequent.value",
                    frequent.item.title,
                    frequent.count.formatted(.number.locale(text.locale))
                )
            )
        }
        appName = text.string("app.name")
        period = text.periodTitle(report.scope)
    }

    /// 标题下面那句总数；看笔数时没有对应的金额，写花了多少。
    private static func totalLine(_ totals: BillTotals, measure: BeanMeasure, text: BillReportText) -> String {
        switch measure {
        case .count, .expense: text.format("bill.share.total", text.wholeMoney(totals.expense))
        case .income: text.format("bill.share.total.income", text.wholeMoney(totals.income))
        case .balance, .surplus: text.format("bill.share.total.balance", text.wholeMoney(totals.balance))
        }
    }

    /// 「花得最多的一天，11月11日」；看结余时按正负分成结余最多、最少的一天，看笔数时带上几笔。
    private static func peakNote(_ day: BeanJarDay, measure: BeanMeasure, text: BillReportText) -> Note {
        let labelKey = switch measure {
        case .count: "bean.peak.count"
        case .expense: "bill.report.fact.peakDay"
        case .income: "bean.peak.income"
        case .balance, .surplus: day.totals.balance < 0 ? "bean.peak.balance.lowest" : "bean.peak.balance.highest"
        }
        var note = Note(label: text.string(labelKey), value: text.dayTitle(day.id))
        if measure == .count {
            let count = day.totals.transactionCount
            note.detail = Note.Detail(
                text: text.format(
                    count == 1 ? "bean.shelf.entries.one" : "bean.shelf.entries",
                    count.formatted(.number.locale(text.locale))
                ),
                style: .marked
            )
        }
        return note
    }

    /// 最大一颗那天的金额，颜色和那颗豆一样；看笔数时为 `nil`。
    private static func peakAmount(_ day: BeanJarDay, measure: BeanMeasure, text: BillReportText) -> Note.Detail? {
        guard measure != .count else { return nil }
        let value = measure.value(of: day.totals)
        let style: Note.Detail.Style = switch measure.tint(of: value) {
        case .positive: .positive
        case .negative: .negative
        case nil: measure.marksLargestInRed ? .marked : .strong
        }
        return Note.Detail(text: text.wholeMoney(value), style: style)
    }

    /// 读屏念的整张图内容，和图上写的一致。
    ///
    /// - Parameters:
    ///   - marksLargest: 图上是否标出最大的一颗。
    ///   - showsAmounts: 图上是否写金额。
    func accessibilityText(marksLargest: Bool, showsAmounts: Bool) -> String {
        if sealedEdition != nil { return [headline, caption].joined(separator: " ") }
        var parts = [headline]
        if showsAmounts { parts.append(totalLine) }
        for note in notes(marksLargest: marksLargest, showsAmounts: showsAmounts) {
            parts.append(contentsOf: [note.label, note.value])
            if let detail = note.detail { parts.append(detail.text) }
        }
        return parts.joined(separator: ", ")
    }

    /// 罐子右边写什么：特别版是写满的笔画，普通月份是几条小字。
    ///
    /// - Parameters:
    ///   - marksLargest: 是否写最大的一颗。
    ///   - showsAmounts: 是否写金额。
    func side(marksLargest: Bool, showsAmounts: Bool) -> BeanJarScene.Side {
        if let sealedEdition {
            return .tally(days: sealedEdition.requiredDays, total: sealedEdition.requiredDays)
        }
        return .notes(
            peak: marksLargest ? peakNote(showsAmount: showsAmounts) : nil,
            largest: largestNote(showsAmount: showsAmounts),
            frequent: frequent
        )
    }

    /// 要写的几条小字，按顺序排好；读屏和超大字号的排法用。
    ///
    /// - Parameters:
    ///   - marksLargest: 是否写最大的一颗。
    ///   - showsAmounts: 是否写金额。
    func notes(marksLargest: Bool, showsAmounts: Bool) -> [Note] {
        [
            marksLargest ? peakNote(showsAmount: showsAmounts) : nil,
            largestNote(showsAmount: showsAmounts),
            frequent
        ].compactMap { $0 }
    }

    /// 「最大的一颗」那一条，写金额时加在日期下面。
    private func peakNote(showsAmount: Bool) -> Note? {
        guard var note = peak else { return nil }
        if showsAmount, let peakAmount { note.detail = peakAmount }
        return note
    }

    /// 「最大的一笔」那一条；写金额时不写日期。
    private func largestNote(showsAmount: Bool) -> Note? {
        guard var note = largest else { return nil }
        if showsAmount { note.detail = largestAmount }
        return note
    }
}

/// 月度分享图「一罐豆」：记过账的一天一颗豆，月底攒成一罐。3:4 竖图，按 3 倍导出是 1080×1440。
///
/// 这是发到外面去的一张图，不跟随深色外观和系统字号，永远是浅色纸面，颜色见 `BeanJarPalette.share`。
struct BillShareImage: View {
    /// 设计尺寸，图里所有坐标都按它写。
    static let size = BeanJarScene.size

    /// 图上的文字和豆子。
    let content: BillShareContent

    /// 摆好的豆子；还没算好时是空罐子。
    let beans: [BillJarLayout.Bean]

    /// 是否标出最大的一颗并写明是哪天；关掉时它和别的豆一样。特别版不标。
    let marksLargest: Bool

    /// 是否写金额；特别版不写。
    let showsAmounts: Bool

    /// 用户选的正负颜色，结余为负的豆子用。
    let convention: AmountColorConvention

    /// 是不是贴着封条的特别版。
    private var isSealed: Bool { content.sealedEdition != nil }

    /// 图上的颜色。
    private var palette: BeanJarPalette { .share(convention) }

    /// 墨色。
    private var ink: Color { palette.ink }

    var body: some View {
        ZStack(alignment: .topLeading) {
            palette.paper
            BeanJarScene(
                beans: beans,
                palette: palette,
                marksLargest: marksLargest && !isSealed && content.measure.marksLargestInRed,
                closure: isSealed ? .sealed : .closed,
                side: content.side(marksLargest: marksLargest, showsAmounts: showsAmounts)
            )
            title
                .frame(width: 304, alignment: .leading)
                .offset(x: 28, y: 38)
            footer
                .frame(width: 304, height: 20)
                .offset(x: 28, y: 436)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .clipped()
        .foregroundStyle(ink)
        .environment(\.colorScheme, .light)
        .environment(\.locale, content.locale)
        .dynamicTypeSize(.large)
    }

    /// 左上角的标题、总支出和一句说明。特别版的标题写两行。
    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(content.headline)
                .font(.system(size: 23, weight: .bold, design: .serif))
                .lineLimit(isSealed ? 2 : 1)
            if showsAmounts, !isSealed {
                Text(content.totalLine)
                    .font(.system(size: 23, weight: .bold, design: .serif))
                    .lineLimit(1)
            }
            Text(content.caption)
                .font(.system(size: 11.5))
                .foregroundStyle(ink.opacity(0.62))
                .lineLimit(1)
                .padding(.top, 4)
        }
        .minimumScaleFactor(0.6)
    }

    /// 落款：标记、App 名和年月。
    private var footer: some View {
        HStack(spacing: 5) {
            Image(.brandMark)
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
            Text(content.appName)
                .font(.system(size: 12, weight: .semibold))
            Spacer(minLength: 8)
            Text(content.period)
                .font(.system(size: 12))
                .foregroundStyle(ink.opacity(0.62))
        }
        .lineLimit(1)
    }
}
