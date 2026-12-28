import SwiftUI

/// 首页汇总框上的预算：两层墨线（线在底下、豆子在装饰上面）共用同一份进度，由汇总框持有。
///
/// 平时直接画成现在的样子，记一笔时黑线短一截；第一次定好预算和每个月第一次打开时，
/// 从左上角画满一圈，再把花掉的那段变淡，豆子走到今天。之后每天第一次看到时，豆子从上次的位置滚到今天。
enum HomeBudgetFrameStore {
    /// 上次画满一圈是哪个月，存成 `YYYYMM`；第一次定好预算时清零。
    static let drawnMonthKey = "budget.home.drawnMonth"

    /// 上次看到时豆子站在哪天，存成 `YYYYMMDD`。
    static let beanDayKey = "budget.home.beanDay"

    /// 画满一圈要多久。
    static let drawDuration = 0.9

    /// 花掉的那段变淡、豆子走到今天要多久。
    static let settleDuration = 0.95

    /// 豆子从上次的位置滚到今天要多久。
    static let rollDuration = 0.9

    /// 豆子上次停在这个月的几号，今天要从那里滚过来。
    ///
    /// - Parameters:
    ///   - stored: `beanDayKey` 里存的那天。
    ///   - today: 今天，`YYYYMMDD`。
    /// - Returns: 几号；没存过、是上个月的、或今天已经走过时为 `nil`。
    static func previousBeanDay(stored: Int, today: Int) -> Int? {
        stored / 100 == today / 100 && stored < today ? stored % 100 : nil
    }

    #if DEBUG
    /// 首页的画圈、引导小卡和预算页的手势提示都当作没看过；「开发」页测试用。
    static func resetTipsForTesting(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: drawnMonthKey)
        defaults.removeObject(forKey: beanDayKey)
        defaults.removeObject(forKey: HomeBudgetGuideCard.seenKey)
        defaults.removeObject(forKey: BudgetView.gestureTipKey)
    }

    /// 把豆子退回昨天，回到首页再走一格；1 号退到起笔的地方。「开发」页测试用。
    static func moveBeanBackForTesting(now: Date = .now, defaults: UserDefaults = .standard) {
        defaults.set(TransactionDay.encode(now, calendar: .current) - 1, forKey: beanDayKey)
    }
    #endif
}

/// 汇总框里预算那两行小字：支出下面写这个月还能花多少，收入下面写今天还能花多少。
struct HomeBudgetNotes: Equatable {
    /// 「还能花 ¥2,137.50」「超了 ¥142.50」。
    let left: String

    /// 「今天还能花 ¥30」「今天多花了 ¥130」；这个月花超了写「这个月还有 10 天」。
    let daily: String

    /// 这个月是否花超了，第一行写成红的；只是今天多花了不算。
    let isOver: Bool

    /// - Parameters:
    ///   - status: 总预算的进度。
    ///   - isVisible: 是否显示金额；用户点了眼睛藏起来时写成圆点。
    ///   - locale: 语言环境。
    ///   - currencyCode: 账本币种。
    init(status: BudgetMonthStatus, isVisible: Bool, locale: Locale, currencyCode: String) {
        let mask = AccountLocalization.string("home.summary.mask", locale: locale)
        isOver = status.isOver
        left = AccountLocalization.formatted(
            status.isOver ? "budget.home.over_format" : "budget.home.left_format",
            value: isVisible ? abs(status.remaining).formattedCurrency(locale: locale, currencyCode: currencyCode) : mask,
            locale: locale
        )

        /// 今天那行的金额；藏起来时写成圆点。
        func money(_ amount: Decimal) -> String {
            isVisible ? BudgetToday.money(amount, locale: locale, currencyCode: currencyCode) : mask
        }
        daily = switch status.todayBudget.state {
        case let .left(amount):
            AccountLocalization.formatted("budget.home.today_left_format", value: money(amount), locale: locale)
        case let .overToday(amount):
            AccountLocalization.formatted("budget.home.today_over_format", value: money(amount), locale: locale)
        case .overMonth:
            AccountLocalization.formatted(
                "budget.home.days_left_format",
                value: status.daysLeft.formatted(.number.locale(locale)),
                locale: locale
            )
        }
    }
}

extension BudgetFrameValues {
    /// - Parameter status: 总预算的进度。
    init(_ status: BudgetMonthStatus) {
        self.init(spent: status.spentFraction, day: status.dayFraction)
    }

    /// 豆子还站在前几天、没走到今天的样子。
    ///
    /// - Parameters:
    ///   - status: 总预算的进度。
    ///   - day: 豆子还站在几号。
    init(_ status: BudgetMonthStatus, beanOn day: Int) {
        self.init(spent: status.spentFraction, day: Double(day) / Double(max(status.dayCount, 1)), roll: -1)
    }
}
