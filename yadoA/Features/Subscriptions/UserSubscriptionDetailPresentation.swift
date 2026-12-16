import Foundation

/// 详情页状态那一句：「12 天后扣费 · 12月27日」「试用还剩 3 天 · 12月18日开始扣费」「已取消 · 能用到 12月31日」「已到期」。
struct UserSubscriptionDetailStatusLine: Equatable, Sendable {
    /// 已本地化的一句话。
    let text: String

    /// 是否要用账本红：今天扣费，或试用 3 天内结束。
    let isUrgent: Bool
}

/// 把订阅转换成详情页上的文字：状态那一句、日期、订了多久、提醒、价格变化。
///
/// 都是纯函数，单元测试直接调用；页面本身见 `UserSubscriptionDetailView`。
enum UserSubscriptionDetailPresentation {
    /// 试用还剩几天以内用账本红提醒。
    static let urgentTrialDays = 3

    /// 扣费记录先显示几笔，多的点「查看全部」。
    static let collapsedChargeCount = 4

    /// 状态那一句。
    ///
    /// - Parameters:
    ///   - subscription: 订阅。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - locale: 文案使用的语言环境。
    ///   - calendar: 日期运算使用的日历。
    /// - Returns: 一句话和要不要用账本红。
    static func statusLine(
        for subscription: UserSubscription,
        today: Int,
        locale: Locale,
        calendar: Calendar
    ) -> UserSubscriptionDetailStatusLine {
        func text(_ key: String) -> String {
            AccountLocalization.string(key, locale: locale)
        }
        let phase = subscription.phase(today: today)
        switch phase {
        case let .active(nextChargeDay):
            let days = max(0, UserSubscriptionSchedule.daysBetween(from: today, to: nextChargeDay, calendar: calendar))
            let dayText = dayText(nextChargeDay, today: today, locale: locale, calendar: calendar)
            switch days {
            case 0:
                return UserSubscriptionDetailStatusLine(text: text("subscription.detail.status.due_today"), isUrgent: true)
            case 1:
                return UserSubscriptionDetailStatusLine(
                    text: AccountLocalization.formatted("subscription.detail.status.due_tomorrow", value: dayText, locale: locale),
                    isUrgent: false
                )
            default:
                return UserSubscriptionDetailStatusLine(
                    text: String(format: text("subscription.detail.status.due_in_days"), locale: locale, days, dayText),
                    isUrgent: false
                )
            }
        case let .trial(endDay):
            let days = max(1, UserSubscriptionSchedule.daysBetween(from: today, to: endDay, calendar: calendar))
            let endText = dayText(endDay, today: today, locale: locale, calendar: calendar)
            let line = days == 1
                ? AccountLocalization.formatted("subscription.detail.status.trial_last_day", value: endText, locale: locale)
                : String(format: text("subscription.detail.status.trial"), locale: locale, days, endText)
            return UserSubscriptionDetailStatusLine(text: line, isUrgent: days <= urgentTrialDays)
        case let .cancelled(accessEndDay):
            guard let accessEndDay else {
                return UserSubscriptionDetailStatusLine(text: text("subscription.status.cancelled"), isUrgent: false)
            }
            return UserSubscriptionDetailStatusLine(
                text: AccountLocalization.formatted(
                    "subscription.detail.status.cancelled",
                    value: dayText(accessEndDay, today: today, locale: locale, calendar: calendar),
                    locale: locale
                ),
                isUrgent: false
            )
        case .expired:
            return UserSubscriptionDetailStatusLine(text: text("subscription.row.expired"), isUrgent: false)
        case .unknown:
            return UserSubscriptionDetailStatusLine(
                text: UserSubscriptionListPresentation.subtitle(
                    for: subscription,
                    phase: phase,
                    locale: locale,
                    calendar: calendar
                ),
                isUrgent: false
            )
        }
    }

    /// 一天的写法：今年的只写月日（「12月27日」「Dec 27」），别的年份带上年（「2025年9月27日」）。
    ///
    /// - Parameters:
    ///   - day: `YYYYMMDD`。
    ///   - today: 今天的 `YYYYMMDD`，判断是不是今年。
    ///   - locale: 语言环境。
    ///   - calendar: 日历。
    /// - Returns: 日期文字；日期无效时为空字符串。
    static func dayText(_ day: Int, today: Int, locale: Locale, calendar: Calendar) -> String {
        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar, locale: locale)
        guard let date = TransactionDay.date(from: day, calendar: gregorian, locale: locale) else { return "" }
        let template = day / 10_000 == today / 10_000 ? "MMMd" : "yMMMd"
        return BookkeepingDateFormatting.formatter(template: template, locale: locale, calendar: gregorian).string(from: date)
    }

    /// 带年份的完整日期，例如「2025年9月27日」；开始日、价格变化用。
    ///
    /// - Parameters:
    ///   - day: `YYYYMMDD`。
    ///   - locale: 语言环境。
    ///   - calendar: 日历。
    /// - Returns: 日期文字；日期无效时为空字符串。
    static func fullDayText(_ day: Int, locale: Locale, calendar: Calendar) -> String {
        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar, locale: locale)
        guard let date = TransactionDay.date(from: day, calendar: gregorian, locale: locale) else { return "" }
        return BookkeepingDateFormatting.formatter(template: "yMMMd", locale: locale, calendar: gregorian).string(from: date)
    }

    /// 订了多久：满一年的写年和月（「1 年 3 个月」），不满一年写月，不满一个月写天，当天开始的写「今天开始」。
    ///
    /// - Parameters:
    ///   - startDay: 开始日 `YYYYMMDD`。
    ///   - endDay: 算到哪天。
    ///   - locale: 语言环境。
    ///   - calendar: 日历。
    /// - Returns: 本地化的时长。
    static func durationText(from startDay: Int, to endDay: Int, locale: Locale, calendar: Calendar) -> String {
        let parts = UserSubscriptionChargeHistory.duration(from: startDay, to: endDay, calendar: calendar)
        let years = parts.year ?? 0
        let months = parts.month ?? 0
        let days = parts.day ?? 0
        let units: NSCalendar.Unit
        var shown = DateComponents()
        if years > 0 {
            units = months > 0 ? [.year, .month] : [.year]
            shown.year = years
            shown.month = months
        } else if months > 0 {
            units = [.month]
            shown.month = months
        } else if days > 0 {
            units = [.day]
            shown.day = days
        } else {
            return AccountLocalization.string("subscription.detail.duration.today", locale: locale)
        }
        let formatter = DateComponentsFormatter()
        var formatterCalendar = TransactionDay.gregorianCalendar(basedOn: calendar, locale: locale)
        formatterCalendar.locale = locale
        formatter.calendar = formatterCalendar
        formatter.unitsStyle = .full
        formatter.allowedUnits = units
        formatter.maximumUnitCount = 2
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: shown) ?? ""
    }

    /// 提醒选项的名字：当天、提前 1、3、7 天；同步来的其他天数写「提前 N 天」。
    ///
    /// - Parameters:
    ///   - days: 提前几天。
    ///   - locale: 语言环境。
    /// - Returns: 选项名。
    static func reminderOptionTitle(_ days: Int, locale: Locale) -> String {
        if UserSubscriptionReminderOption.daysBefore.contains(days) {
            return AccountLocalization.string("subscription.reminder.option.\(days)", locale: locale)
        }
        return String(format: AccountLocalization.string("subscription.reminder.option.other", locale: locale), locale: locale, days)
    }

    /// 提醒时刻的写法，例如「9:00」「上午9:00」，跟着系统的 12/24 小时制。
    ///
    /// - Parameters:
    ///   - minutes: 从 0 点起的分钟数。
    ///   - locale: 语言环境。
    ///   - calendar: 日历。
    /// - Returns: 时刻文字。
    static func timeText(minutes: Int, locale: Locale, calendar: Calendar) -> String {
        let clamped = UserSubscriptionReminderPreferences.clampedMinutes(minutes)
        let start = calendar.startOfDay(for: .now)
        guard let date = calendar.date(bySettingHour: clamped / 60, minute: clamped % 60, second: 0, of: start) else { return "" }
        return BookkeepingDateFormatting.formatter(template: "jmm", locale: locale, calendar: calendar).string(from: date)
    }

    /// 提醒一行：「提前 1 天 · 9:00」；不提醒时是「不提醒」。
    ///
    /// - Parameters:
    ///   - daysBefore: 提前几天；为 `nil` 表示不提醒。
    ///   - minutes: 提醒时刻。
    ///   - locale: 语言环境。
    ///   - calendar: 日历。
    /// - Returns: 提醒说明。
    static func reminderText(daysBefore: Int?, minutes: Int, locale: Locale, calendar: Calendar) -> String {
        guard let daysBefore else {
            return AccountLocalization.string("subscription.reminder.option.none", locale: locale)
        }
        return "\(reminderOptionTitle(daysBefore, locale: locale)) · \(timeText(minutes: minutes, locale: locale, calendar: calendar))"
    }

    /// 价格变化一行左边：「2026年10月27日起」。
    ///
    /// - Parameters:
    ///   - change: 价格变化。
    ///   - locale: 语言环境。
    ///   - calendar: 日历。
    /// - Returns: 说明文字。
    static func priceChangeSinceText(_ change: UserSubscriptionPriceChange, locale: Locale, calendar: Calendar) -> String {
        AccountLocalization.formatted(
            "subscription.detail.price.since",
            value: fullDayText(change.effectiveDay, locale: locale, calendar: calendar),
            locale: locale
        )
    }

    /// 价格变化一行右边：「¥19.00 → ¥25.00」。
    ///
    /// - Parameters:
    ///   - change: 价格变化。
    ///   - locale: 语言环境。
    /// - Returns: 前后价格。
    static func priceChangeAmountText(_ change: UserSubscriptionPriceChange, locale: Locale) -> String {
        let from = change.previousAmount.formattedCurrency(locale: locale, currencyCode: change.currencyCode)
        let to = change.amount.formattedCurrency(locale: locale, currencyCode: change.currencyCode)
        return "\(from) → \(to)"
    }
}
