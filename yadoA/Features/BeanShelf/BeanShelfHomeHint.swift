import Foundation
import SwiftData
import SwiftUI

/// 记账页明细最上面的一行：「11月这一罐盖好了　看看 ›」。
///
/// 月初头三天提醒上个月的罐子盖好了；活动月份记满的那天起三天，提醒特别版封好了。看过那一罐就不再写。
/// 和订阅提示共用一个位置，同时只写一句，先后见 `HomeQueryContent`。
struct BeanShelfHomeHint: Equatable {
    /// 为什么写这一行。
    enum Kind: Equatable {
        /// 上个月过完了，罐子盖好了。
        case closed
        /// 活动记满了，贴上了封条。
        case sealed
    }

    /// 出现几天。
    static let visibleDays = 3

    /// 看过的最晚一罐，存成 `YYYYMM`。
    static let seenKey = "beanShelf.homeHint.seenMonth"

    /// 点开哪一罐。
    let month: HomeMonth

    /// 为什么写这一行。
    let kind: Kind

    /// 今天要写哪一行，需要读哪段流水：月初读上个月，活动月份读这个月，平时什么都不读。
    ///
    /// - Parameters:
    ///   - now: 现在。
    ///   - calendar: 提供时区的日历。
    /// - Returns: 查询描述；平时返回一个必定为空的范围。
    static func descriptor(now: Date = .now, calendar: Calendar = .current) -> FetchDescriptor<AccountTransaction> {
        let today = TransactionDay.encode(now, calendar: TransactionDay.gregorianCalendar(basedOn: calendar))
        guard let month = HomeMonth(value: today / 100) else { return emptyDescriptor }
        if today % 100 <= visibleDays {
            let previous = BillReportScope.month(month).previous
            var descriptor = AccountTransaction.bookkeepingEntriesDescriptor(
                from: previous.startDay, through: previous.endDay, entryType: .expense
            )
            // 有一笔支出就有一罐，不用全读
            descriptor.fetchLimit = 1
            return descriptor
        }
        guard BeanJarEdition.edition(for: month) != nil else { return emptyDescriptor }
        let scope = BillReportScope.month(month)
        return AccountTransaction.bookkeepingEntriesDescriptor(from: scope.startDay, through: scope.endDay)
    }

    /// 必定读不到东西的查询。
    private static var emptyDescriptor: FetchDescriptor<AccountTransaction> {
        var descriptor = AccountTransaction.bookkeepingEntriesDescriptor(from: 0, through: 0)
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// 按读到的流水算出要写的那一行。
    ///
    /// - Parameters:
    ///   - entries: `descriptor(now:calendar:)` 读到的流水。
    ///   - seenMonth: 看过的最晚一罐 `YYYYMM`。
    ///   - today: 今天的 `YYYYMMDD`。
    /// - Returns: 要写的那一行；没有时为 `nil`。
    static func make(entries: [AccountTransaction], seenMonth: Int, today: Int) -> BeanShelfHomeHint? {
        guard let month = HomeMonth(value: today / 100) else { return nil }
        if today % 100 <= visibleDays {
            let previous = BillReportScope.month(month).previous
            guard case let .month(previousMonth) = previous,
                  previousMonth.value > seenMonth,
                  entries.contains(where: { previous.contains(day: $0.transactionDay) })
            else { return nil }
            return BeanShelfHomeHint(month: previousMonth, kind: .closed)
        }
        guard let edition = BeanJarEdition.edition(for: month), month.value > seenMonth else { return nil }
        let scope = BillReportScope.month(month)
        let days = Set(entries.map { $0.transactionDay }.filter { scope.contains(day: $0) }).sorted()
        guard days.count >= edition.requiredDays else { return nil }
        // 记满的那一天起算三天
        let sealedDay = days[edition.requiredDays - 1]
        guard today - sealedDay < visibleDays else { return nil }
        return BeanShelfHomeHint(month: month, kind: .sealed)
    }

    /// 看过一罐：盖好或封好的才算，还开着盖的不算（下个月初还要提醒它盖好了）。
    ///
    /// - Parameters:
    ///   - jar: 看过的罐子。
    ///   - defaults: 存储，测试传入隔离的实例。
    static func markSeen(_ jar: BeanShelfJar, defaults: UserDefaults = .standard) {
        guard !jar.isCurrent || jar.isSealed, jar.month.value > defaults.integer(forKey: seenKey) else { return }
        defaults.set(jar.month.value, forKey: seenKey)
    }
}

/// 首页那一行的样子：小罐子、衬线字、右边「看看 ›」。
struct BeanShelfHomeHintRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 要写的那一行。
    let hint: BeanShelfHomeHint

    var body: some View {
        TabRouteLink(value: HomeRoute.beanJar(hint.month), marksSelection: false, selectionOutset: 6) {
            HStack(spacing: 10) {
                BeanJarIcon(height: 32)
                Text(title)
                    .font(.system(.subheadline, design: .serif, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(text.string("bean.shelf.hint.open"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                LedgerChevron()
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 自己画了右箭头，不再叠系统的
        .navigationLinkIndicatorVisibility(.hidden)
        .accessibilityLabel(title)
        .accessibilityIdentifier("home-bean-jar")
    }

    /// 「11月这一罐盖好了」；特别版写「新年第一罐封好了」。
    private var title: String {
        switch hint.kind {
        case .closed: AccountLocalization.formatted("bean.shelf.hint.closed", value: text.monthTitle(hint.month), locale: locale)
        case .sealed: text.string("bean.shelf.hint.sealed")
        }
    }

    /// 文案工具。
    private var text: BeanShelfText {
        BeanShelfText(locale: locale, calendar: calendar)
    }
}
