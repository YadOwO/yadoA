import SwiftUI

/// 月度分享图上要写的全部内容，文字都已按当前语言排好；打开分享页时从月度报告取一次。
struct BillShareContent: Identifiable {
    /// 罐子右边的一条小字。
    typealias Note = BeanJarScene.Note

    /// 哪个月 `YYYYMM`，也是豆子摆法的种子。
    let id: Int

    /// 一笔支出一颗豆。
    let beans: [BillShareBean]

    /// 金额最大的一笔。
    let largestID: UUID

    /// 「十一月，攒了 88 颗豆。」
    let headline: String

    /// 「一共花了 ¥6,070。」只在显示金额时写。
    let totalLine: String

    /// 说明怎么看：「一笔支出一颗豆，花得越多，豆越大。」
    let caption: String

    /// 最大的一颗：只写分类和日期，不写备注、商家，免得带出隐私。
    let largest: Note

    /// 最大一颗的金额，只在显示金额时写，换掉日期。
    let largestAmount: String

    /// 最多的豆是哪个分类。
    let frequent: Note?

    /// 记了几天。
    let recorded: Note

    /// 落款左边的 App 名。
    let appName: String

    /// 落款右边的年月。
    let period: String

    /// 活动月份记满了天数时是特别版：标题换掉、贴封条、右边写满笔画，不写金额也没有开关；普通月份为 `nil`。
    let sealedEdition: BeanJarEdition?

    /// 封条和笔画按哪种语言写；导出图片时环境里没有 App 选的语言，要自己带着。
    let locale: Locale

    /// 从月度报告取内容；年度报告、这个月没有支出时为 `nil`。
    ///
    /// - Parameters:
    ///   - report: 月度报告。
    ///   - text: 报告的文案工具，带当前语言和账本币种。
    init?(report: BillReportPresentation, text: BillReportText) {
        guard case let .month(month) = report.scope, let largestEntry = report.largestExpenses.first else { return nil }
        let count = report.expenseBeans.count
        let countText = count.formatted(.number.locale(text.locale))
        let edition = BeanJarEdition.sealed(month: month, recordedDays: report.recordedDays)
        sealedEdition = edition
        locale = text.locale
        id = month.value
        beans = report.expenseBeans
        largestID = largestEntry.id
        if let edition {
            headline = text.string("bean.shelf.edition.share.headline")
            caption = text.format(
                count == 1 ? "bean.shelf.edition.caption.one" : "bean.shelf.edition.caption",
                edition.requiredDays.formatted(.number.locale(text.locale)),
                countText
            )
        } else {
            headline = text.format(
                count == 1 ? "bill.share.headline.one" : "bill.share.headline",
                text.fullMonthTitle(month),
                countText
            )
            caption = text.string("bill.share.caption")
        }
        totalLine = text.format("bill.share.total", text.wholeMoney(report.totals.expense))
        largest = Note(
            label: text.string("bill.share.largest"),
            value: largestEntry.categoryTitle,
            detail: text.dayTitle(largestEntry.transactionDay)
        )
        largestAmount = text.wholeMoney(largestEntry.amount)
        frequent = report.mostFrequentExpense.map { frequent in
            Note(
                label: text.string("bill.share.frequent"),
                value: text.format(
                    "bill.share.frequent.value",
                    frequent.item.title,
                    frequent.count.formatted(.number.locale(text.locale))
                )
            )
        }
        recorded = Note(
            label: text.string("bill.report.fact.recorded"),
            value: text.format(
                "bill.report.fact.recorded.value",
                report.recordedDays.formatted(.number.locale(text.locale))
            )
        )
        appName = text.string("app.name")
        period = text.periodTitle(report.scope)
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
        if marksLargest {
            parts.append(contentsOf: [largest.label, largest.value])
            if showsAmounts {
                parts.append(largestAmount)
            } else if let detail = largest.detail {
                parts.append(detail)
            }
        }
        if let frequent { parts.append(contentsOf: [frequent.label, frequent.value]) }
        parts.append(contentsOf: [recorded.label, recorded.value])
        return parts.joined(separator: ", ")
    }

    /// 摆豆子要的数据；种子是月份，豆架上、点开和分享出去的是同一堆。
    var pile: BeanJarPileRequest {
        BeanJarPileRequest(beans: beans, largestID: largestID, seed: UInt64(id))
    }

    /// 罐子右边写什么：特别版是写满的笔画，普通月份是几条小字。
    ///
    /// - Parameters:
    ///   - marksLargest: 是否写最大的一颗。
    ///   - showsAmounts: 是否用金额换掉最大一颗的日期。
    func side(marksLargest: Bool, showsAmounts: Bool) -> BeanJarScene.Side {
        if let sealedEdition {
            return .tally(days: sealedEdition.requiredDays, total: sealedEdition.requiredDays)
        }
        return .notes(
            largest: marksLargest ? largestNote(showsAmount: showsAmounts) : nil,
            frequent: frequent,
            recorded: recorded
        )
    }

    /// 「最大的一颗」那一条；写金额时不写日期。
    private func largestNote(showsAmount: Bool) -> Note {
        guard showsAmount else { return largest }
        return Note(label: largest.label, value: largest.value, detail: largestAmount, isDetailAmount: true)
    }
}

/// 月度分享图「一罐豆」：一笔支出一颗豆，月底攒成一罐。3:4 竖图，按 3 倍导出是 1080×1440。
///
/// 这是发到外面去的一张图，不跟随深色外观和系统字号，永远是浅色纸面，颜色见 `BeanJarPalette.share`。
struct BillShareImage: View {
    /// 设计尺寸，图里所有坐标都按它写。
    static let size = BeanJarScene.size

    /// 图上的文字和豆子。
    let content: BillShareContent

    /// 摆好的豆子；还没算好时是空罐子。
    let beans: [BillJarLayout.Bean]

    /// 是否把最大的一颗画成红豆并写明是什么；关掉时它和别的豆一样是黑的。特别版不标。
    let marksLargest: Bool

    /// 是否写金额；特别版不写。
    let showsAmounts: Bool

    /// 是不是贴着封条的特别版。
    private var isSealed: Bool { content.sealedEdition != nil }

    /// 墨色。
    private var ink: Color { BeanJarPalette.share.ink }

    var body: some View {
        ZStack(alignment: .topLeading) {
            BeanJarPalette.share.paper
            BeanJarScene(
                beans: beans,
                palette: .share,
                marksLargest: marksLargest && !isSealed,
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
