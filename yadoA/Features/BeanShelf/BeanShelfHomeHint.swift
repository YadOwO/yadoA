import Foundation
import SwiftData
import SwiftUI

/// 记账页汇总框下面的一行：「11月这一罐盖好了　看看」。
///
/// 月初头三天提醒上个月的罐子盖好了；活动月份记满的那天起三天，提醒特别版封好了。看过那一罐就不再写。
/// 特别版封好还送点数：登录了、还没领时改写「收下 100 点」，一直写到领了、点了「×」或领取结束，不受三天和看没看过的限制。
/// 月初那句写过一次、用户没理会，以后每个月都不写，哪天自己打开过豆架再恢复：只想记账的人最多见到一次。
/// 和订阅提示共用一个位置，同时只写一句，先后见 `HomeQueryContent`。
struct BeanShelfHomeHint: Equatable {
    /// 为什么写这一行。
    enum Kind: Equatable {
        /// 上个月过完了，罐子盖好了。
        case closed
        /// 活动记满了，贴上了封条。
        case sealed
        /// 贴上了封条，送的点数还没领。
        case gift(points: Int)
    }

    /// 出现几天。
    static let visibleDays = 3

    /// 看过的最晚一罐，存成 `YYYYMM`。
    static let seenKey = "beanShelf.homeHint.seenMonth"

    /// 月初那句最近一次写的是哪一罐，存成 `YYYYMM`；之后打开过豆架就清零。
    static let offeredKey = "beanShelf.homeHint.offeredMonth"

    /// 「收下 100 点」那句点过「×」的是哪一罐，存成 `YYYYMM`；点数还在罐子里，领取结束前都能领。
    static let dismissedGiftKey = "beanShelf.homeHint.dismissedGiftMonth"

    /// 点开哪一罐。
    let month: HomeMonth

    /// 为什么写这一行。
    let kind: Kind

    /// 送的点数一直没领、已经提醒过了：别的提示要写时让它们先写。
    var yieldsToSubscriptions = false

    /// 今天要写哪一行，需要读哪段流水：月初读上个月；活动罐子的点数还能领时读活动那个月；平时什么都不读。
    ///
    /// - Parameters:
    ///   - now: 现在。
    ///   - calendar: 提供时区的日历。
    /// - Returns: 查询描述；平时返回一个必定为空的范围。
    static func descriptor(now: Date = .now, calendar: Calendar = .current) -> FetchDescriptor<AccountTransaction> {
        let today = TransactionDay.encode(now, calendar: TransactionDay.gregorianCalendar(basedOn: calendar))
        guard let month = HomeMonth(value: today / 100) else { return emptyDescriptor }
        let edition = BeanJarEdition.withGift(on: today)
        if today % 100 <= visibleDays {
            let previous = BillReportScope.month(month).previous
            guard let edition, edition.canBeSealed(on: today) else {
                var descriptor = AccountTransaction.bookkeepingEntriesDescriptor(
                    from: previous.startDay, through: previous.endDay
                )
                // 记过一笔就有一罐，不用全读
                descriptor.fetchLimit = 1
                return descriptor
            }
            let scope = BillReportScope.month(edition.month)
            return AccountTransaction.bookkeepingEntriesDescriptor(
                from: min(previous.startDay, scope.startDay), through: max(previous.endDay, scope.endDay)
            )
        }
        guard let edition else { return emptyDescriptor }
        let scope = BillReportScope.month(edition.month)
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
    ///   - offeredMonth: 月初那句写过、还没被理会的一罐 `YYYYMM`；没有时为 0。
    ///   - dismissedGiftMonth: 「收下 100 点」那句点过「×」的一罐 `YYYYMM`；没有时为 0。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - gift: 某个活动月份（`YYYY-MM`）封罐送的点数领过没有；没登录、还没查到时为 `nil`，这时只写「封好了」。
    /// - Returns: 要写的那一行；没有时为 `nil`。
    static func make(
        entries: [AccountTransaction],
        seenMonth: Int,
        offeredMonth: Int,
        dismissedGiftMonth: Int = 0,
        today: Int,
        gift: (String) -> AIJarGiftStatus? = { _ in nil }
    ) -> BeanShelfHomeHint? {
        guard let month = HomeMonth(value: today / 100) else { return nil }
        let giftEdition = sealedEdition(entries: entries, today: today)
        let giftStatus = giftEdition.flatMap { gift($0.gift.month) }
        if let giftEdition, let giftStatus, giftStatus.isClaimable, giftEdition.month.value != dismissedGiftMonth {
            let isNew = giftEdition.month.value > seenMonth
                && isJustSealed(giftEdition, entries: entries, today: today)
            return BeanShelfHomeHint(
                month: giftEdition.month, kind: .gift(points: giftStatus.points), yieldsToSubscriptions: !isNew
            )
        }
        if today % 100 <= visibleDays {
            let previous = BillReportScope.month(month).previous
            guard case let .month(previousMonth) = previous,
                  previousMonth.value > seenMonth,
                  // 以前写过别的月份、一直没理会：不再打扰
                  offeredMonth == 0 || offeredMonth == previousMonth.value,
                  entries.contains(where: { previous.contains(day: $0.transactionDay) })
            else { return nil }
            return BeanShelfHomeHint(month: previousMonth, kind: .closed)
        }
        guard let edition = BeanJarEdition.edition(for: month), month.value > seenMonth,
              // 点数领过了就不再写
              giftStatus?.isClaimed != true,
              isJustSealed(edition, entries: entries, today: today)
        else { return nil }
        return BeanShelfHomeHint(month: month, kind: .sealed)
    }

    /// 已经封好、送的点数还在能领的日子里的活动；没有时为 `nil`。
    ///
    /// - Parameters:
    ///   - entries: `descriptor(now:calendar:)` 读到的流水。
    ///   - today: 今天的 `YYYYMMDD`。
    static func sealedEdition(entries: [AccountTransaction], today: Int) -> BeanJarEdition? {
        guard let edition = BeanJarEdition.withGift(on: today),
              let day = sealedDay(of: edition, entries: entries), today >= day
        else { return nil }
        return edition
    }

    /// 是不是刚封好：记满的那一天起算三天；提前记了未来日期、第 10 天还没到时不算。
    private static func isJustSealed(_ edition: BeanJarEdition, entries: [AccountTransaction], today: Int) -> Bool {
        guard today / 100 == edition.month.value, let day = sealedDay(of: edition, entries: entries) else { return false }
        return today >= day && today - day < visibleDays
    }

    /// 活动月份记满的那一天 `YYYYMMDD`；没记满时为 `nil`。
    private static func sealedDay(of edition: BeanJarEdition, entries: [AccountTransaction]) -> Int? {
        let scope = BillReportScope.month(edition.month)
        let days = Set(entries.map { $0.transactionDay }.filter { scope.contains(day: $0) }).sorted()
        return days.count >= edition.requiredDays ? days[edition.requiredDays - 1] : nil
    }

    /// 看过一罐：盖好或封好的才算，还开着盖的不算（下个月初还要提醒它盖好了）。
    ///
    /// - Parameters:
    ///   - jar: 看过的罐子。
    ///   - defaults: 存储，测试传入隔离的实例。
    private static func markSeen(_ jar: BeanShelfJar, defaults: UserDefaults = .standard) {
        guard !jar.isCurrent || jar.isSealed, jar.month.value > defaults.integer(forKey: seenKey) else { return }
        defaults.set(jar.month.value, forKey: seenKey)
    }

    /// 还没领的点数；别的提示为 `nil`。
    var claimablePoints: Int? {
        guard case let .gift(points) = kind else { return nil }
        return points
    }

    /// 月初那句写出来了，记下是哪一罐。特别版封好只会有一次，不用记。
    ///
    /// - Parameter defaults: 存储，测试传入隔离的实例。
    func markOffered(defaults: UserDefaults = .standard) {
        guard kind == .closed else { return }
        defaults.set(month.value, forKey: Self.offeredKey)
    }

    /// 点了「×」：这一罐不再写，和看过一样；还能领点数的另外记一下，看过也会一直写的那句才会停。
    ///
    /// - Parameter defaults: 存储，测试传入隔离的实例。
    func dismiss(defaults: UserDefaults = .standard) {
        if month.value > defaults.integer(forKey: Self.seenKey) {
            defaults.set(month.value, forKey: Self.seenKey)
        }
        if claimablePoints != nil {
            defaults.set(month.value, forKey: Self.dismissedGiftKey)
        }
    }

    #if DEBUG
    /// 忘掉看过和收起过的，首页可以重新写；「开发」页测试用。
    static func resetForTesting(defaults: UserDefaults = .standard) {
        for key in [seenKey, offeredKey, dismissedGiftKey] { defaults.removeObject(forKey: key) }
    }
    #endif

    /// 打开了豆架：说明用户感兴趣，下个月初照常提醒；架上已经盖好的都算看到了。
    ///
    /// - Parameters:
    ///   - jars: 架上的罐子，从新到旧。
    ///   - defaults: 存储，测试传入隔离的实例。
    static func markShelfOpened(_ jars: [BeanShelfJar], defaults: UserDefaults = .standard) {
        defaults.set(0, forKey: offeredKey)
        // 这个月刚封好的特别版不算，要点开看过封罐才算
        if let latest = jars.first(where: { !$0.isCurrent }) {
            markSeen(latest, defaults: defaults)
        }
    }

    /// 点开了一罐：同样说明感兴趣，这一罐也算看过了。
    ///
    /// - Parameters:
    ///   - jar: 点开的罐子。
    ///   - defaults: 存储，测试传入隔离的实例。
    static func markJarOpened(_ jar: BeanShelfJar, defaults: UserDefaults = .standard) {
        defaults.set(0, forKey: offeredKey)
        markSeen(jar, defaults: defaults)
    }
}

/// 首页那一行的样子：小罐子、衬线字、右边「看看」。
struct BeanShelfHomeHintRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 要写的那一行。
    let hint: BeanShelfHomeHint

    /// 是否写在汇总框底下的纸条上：罐子小一点，高度跟着文字走。
    var isCompact = false

    var body: some View {
        // 纸条矮，上下多出一截可点
        TabRouteLink(value: HomeRoute.beanJar(hint.month), marksSelection: false, selectionOutset: isCompact ? 12 : 6) {
            HStack(spacing: 10) {
                BeanJarIcon(height: isCompact ? 20 : 32)
                Text(title)
                    .font(.system(.subheadline, design: .serif, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(actionTitle)
                    .font(.footnote)
                    .underline()
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: isCompact ? 20 : 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 右边是「×」，不要系统的右箭头
        .navigationLinkIndicatorVisibility(.hidden)
        .accessibilityLabel(hint.claimablePoints == nil ? title : "\(title), \(actionTitle)")
        .accessibilityIdentifier("home-bean-jar")
        .onAppear { hint.markOffered() }
    }

    /// 「11月这一罐盖好了」；特别版写「新年第一罐封好了」。
    private var title: String {
        switch hint.kind {
        case .closed: AccountLocalization.formatted("bean.shelf.hint.closed", value: text.monthTitle(hint.month), locale: locale)
        case .sealed, .gift: text.string("bean.shelf.hint.sealed")
        }
    }

    /// 右边的「看看」；点数还没领时写「收下 100 点」，点进去封罐动画播完就能领。
    private var actionTitle: String {
        guard let points = hint.claimablePoints else { return text.string("bean.shelf.hint.open") }
        return AccountLocalization.formatted(
            "bean.shelf.hint.claim", value: points.formatted(.number.locale(locale)), locale: locale
        )
    }

    /// 文案工具。
    private var text: BeanShelfText {
        BeanShelfText(locale: locale, calendar: calendar)
    }
}
