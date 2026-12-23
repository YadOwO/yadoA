import SwiftUI

/// 首页汇总框上的预算：两层墨线（线在底下、豆子在装饰上面）共用同一份进度，由汇总框持有。
///
/// 平时直接画成现在的样子，记一笔时黑线短一截；第一次定好预算和每个月第一次打开时，
/// 从胶带那里画满一圈，再把花掉的那段变淡，豆子走到今天。
enum HomeBudgetFrameStore {
    /// 上次画满一圈是哪个月，存成 `YYYYMM`；第一次定好预算时清零。
    static let drawnMonthKey = "budget.home.drawnMonth"

    /// 画满一圈要多久。
    static let drawDuration = 0.9

    /// 花掉的那段变淡、豆子走到今天要多久。
    static let settleDuration = 0.95
}

/// 汇总框里预算那两行小字：支出下面写还能花多少，收入下面写每天约多少。
struct HomeBudgetNotes: Equatable {
    /// 「还能花 ¥2,137.50」「超了 ¥142.50」。
    let left: String

    /// 「每天约 ¥213」「这个月还有 10 天」。
    let daily: String

    /// 是否花超了，第一行写成红的。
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
        daily = status.isOver
            ? AccountLocalization.formatted(
                "budget.home.days_left_format",
                value: status.daysLeft.formatted(.number.locale(locale)),
                locale: locale
            )
            : AccountLocalization.formatted(
                "budget.home.daily_format",
                value: isVisible
                    ? BudgetDailyText.string(status.dailyAllowance(), locale: locale, currencyCode: currencyCode)
                    : mask,
                locale: locale
            )
    }
}
