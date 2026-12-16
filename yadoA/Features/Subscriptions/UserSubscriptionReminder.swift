import Foundation
import SwiftData
import UserNotifications

/// 订阅扣费提醒的排期规则：在扣费日当天或前几天的设定时刻提醒（默认上午 9 点），试用中的在试用结束前提醒。
enum UserSubscriptionReminder {
    /// 订阅提醒通知标识的前缀；重排时按它找出全部旧提醒，不碰每日记账提醒。
    nonisolated static let identifierPrefix = "subscription.reminder."

    /// 默认在当天几点发出：上午 9 点，存成从 0 点起的分钟数。
    static let defaultFireMinutes = 9 * 60

    /// 每条订阅最多排几次扣费：只排下一次的话，一个月没打开 App，第二个月就收不到了。
    static let chargesPerSubscription = 2

    /// 一次最多排多少条：系统一个 App 最多 64 条待发通知，每日记账提醒占 14 条（`BookkeepingReminder.scheduledDays`），
    /// 这里留 40 条，合计 54 条，还有余量。
    static let maxScheduled = 40

    /// 通知 `userInfo` 里放订阅 UUID 的键；点通知时据此打开这条订阅的详情。
    nonisolated static let subscriptionIDKey = "subscriptionID"

    /// 试用快结束的提醒用的通知类别：带「留着」「去取消」两个按钮。
    nonisolated static let trialCategoryIdentifier = "subscription.reminder.trial"

    /// 「留着」按钮：只是收起通知，不打开 App。
    nonisolated static let keepActionIdentifier = "subscription.reminder.keep"

    /// 「去取消」按钮：打开这条订阅的详情，「怎么退订」展开。
    nonisolated static let cancelActionIdentifier = "subscription.reminder.cancel"

    /// 通知分组标识的前缀；实际分组标识是它后面接 `.` 和订阅 UUID（小写），让每条订阅的提醒各自归成一组。
    nonisolated static let threadIdentifier = "subscription.reminder"

    /// 排好的一条提醒。
    struct Plan: Equatable {
        /// 订阅 UUID。
        let subscriptionID: UUID

        /// 订阅名称。
        let name: String

        /// 每期金额；外币订阅是原币价格。
        let amount: Decimal

        /// 外币订阅的原币代码；普通订阅为 `nil`，金额按账本币种显示。
        var currencyCode: String? = nil

        /// 这次扣费（或试用结束）的 `YYYYMMDD`。
        let chargeDay: Int

        /// 这一天是不是试用结束日。
        let isTrialEnd: Bool

        /// 是不是从 App Store 扣费：试用的提醒正文要说至少提前 24 小时取消。
        var isAppStore = false

        /// 发出提醒的时刻。
        let fireDate: Date

        /// 交给系统的日历触发条件。
        let fireComponents: DateComponents

        /// 通知标识，同一条订阅的同一次扣费总是同一个标识。
        var identifier: String {
            "\(UserSubscriptionReminder.identifierPrefix)\(subscriptionID.uuidString.lowercased()).\(chargeDay)"
        }
    }

    /// 计算要排的提醒：开了提醒的订阅中、试用中的订阅，各取接下来几次扣费，提醒时刻已过的跳过。
    ///
    /// - Parameters:
    ///   - subscriptions: 全部订阅。
    ///   - now: 当前时刻。
    ///   - calendar: 用户当前日历。
    ///   - fireMinutes: 当天几点提醒，从 0 点起的分钟数；默认上午 9 点。
    /// - Returns: 按提醒时刻排好的提醒，最多 `maxScheduled` 条。
    static func plans(
        for subscriptions: [UserSubscription],
        now: Date,
        calendar: Calendar,
        fireMinutes: Int = defaultFireMinutes
    ) -> [Plan] {
        let today = TransactionDay.encode(now, calendar: calendar)
        let minutes = UserSubscriptionReminderPreferences.clampedMinutes(fireMinutes)
        let fireHour = minutes / 60
        let fireMinute = minutes % 60
        var plans: [Plan] = []
        for subscription in subscriptions {
            guard let daysBefore = subscription.reminderDaysBefore,
                  let frequency = subscription.frequency
            else { continue }
            let phase = subscription.phase(today: today)
            guard let first = phase.upcomingChargeDay else { continue }
            let chargeDays = UserSubscriptionSchedule.chargeDays(
                from: first,
                count: chargesPerSubscription,
                anchorDay: subscription.anchorDay,
                frequency: frequency
            )
            for chargeDay in chargeDays {
                guard let chargeDate = TransactionDay.date(from: chargeDay, calendar: calendar),
                      let fireDay = calendar.date(byAdding: .day, value: -daysBefore, to: chargeDate),
                      let fireDate = calendar.date(bySettingHour: fireHour, minute: fireMinute, second: 0, of: fireDay),
                      fireDate > now
                else { continue }
                var components = calendar.dateComponents([.year, .month, .day], from: fireDay)
                components.hour = fireHour
                components.minute = fireMinute
                var isTrialEnd = false
                if case .trial = phase, chargeDay == first {
                    isTrialEnd = true
                }
                plans.append(
                    Plan(
                        subscriptionID: subscription.id,
                        name: subscription.name,
                        // 外币订阅提醒写原币价格（「明天扣 $20.00」），和卡上扣的一致
                        amount: subscription.foreignAmount?.amount ?? subscription.amount,
                        currencyCode: subscription.foreignAmount?.currencyCode,
                        chargeDay: chargeDay,
                        isTrialEnd: isTrialEnd,
                        isAppStore: subscription.channel == .appStore,
                        fireDate: fireDate,
                        fireComponents: components
                    )
                )
            }
        }
        let sorted = plans.sorted { lhs, rhs in
            lhs.fireDate == rhs.fireDate ? lhs.identifier < rhs.identifier : lhs.fireDate < rhs.fireDate
        }
        return Array(sorted.prefix(maxScheduled))
    }
}

/// 订阅提醒的两个全局设置：每天几点提醒、新加的订阅默认怎么提醒。存在本机，不同步、不进备份，清空数据时也不清。
///
/// 放在编辑页提醒菜单的最后一项「提醒时间和默认」里，不另开设置页。
enum UserSubscriptionReminderPreferences {
    /// 提醒时刻的存储键，值是从 0 点起的分钟数；没设过时是上午 9 点。
    static let minutesKey = "subscription.reminder.minutes"

    /// 新订阅默认提醒的存储键，值是提前几天；没设过或存的是 `noneValue` 时不提醒。
    static let defaultDaysBeforeKey = "subscription.reminder.defaultDaysBefore"

    /// 「不提醒」存成的值；`@AppStorage` 不好存可选值，用 -1 表示。
    static let noneValue = -1

    /// 提醒时刻，从 0 点起的分钟数。
    ///
    /// - Parameter defaults: 存储；测试传入隔离的实例。
    /// - Returns: 0 到 1439 之间的分钟数。
    static func fireMinutes(in defaults: UserDefaults = .standard) -> Int {
        clampedMinutes(defaults.object(forKey: minutesKey) as? Int ?? UserSubscriptionReminder.defaultFireMinutes)
    }

    /// 新订阅默认提前几天提醒。
    ///
    /// - Parameter defaults: 存储；测试传入隔离的实例。
    /// - Returns: 提前几天；不提醒时为 `nil`。
    static func defaultDaysBefore(in defaults: UserDefaults = .standard) -> Int? {
        daysBefore(fromStored: defaults.object(forKey: defaultDaysBeforeKey) as? Int ?? noneValue)
    }

    /// 存储值换成提前几天：超出允许范围的当作不提醒。
    ///
    /// - Parameter stored: 存的值。
    /// - Returns: 提前几天；不提醒时为 `nil`。
    static func daysBefore(fromStored stored: Int) -> Int? {
        UserSubscriptionReminderOption.validRange.contains(stored) ? stored : nil
    }

    /// 把分钟数限制在一天之内。
    ///
    /// - Parameter minutes: 从 0 点起的分钟数。
    /// - Returns: 0 到 1439 之间的分钟数。
    static func clampedMinutes(_ minutes: Int) -> Int {
        min(max(minutes, 0), 24 * 60 - 1)
    }
}

/// 与系统通知中心打交道的部分：重排订阅的扣费提醒、登记试用提醒的按钮。权限请求复用 `BookkeepingReminderScheduler`。
@MainActor
enum UserSubscriptionReminderScheduler {
    /// 登记订阅提醒用到的通知类别：试用快结束的带「留着」「去取消」两个按钮。App 启动时调用一次。
    ///
    /// - Parameter locale: 按钮文字使用的语言环境。
    static func registerCategories(locale: Locale) {
        let keep = UNNotificationAction(
            identifier: UserSubscriptionReminder.keepActionIdentifier,
            title: AccountLocalization.string("subscription.reminder.action.keep", locale: locale),
            options: []
        )
        let cancel = UNNotificationAction(
            identifier: UserSubscriptionReminder.cancelActionIdentifier,
            title: AccountLocalization.string("subscription.reminder.action.cancel", locale: locale),
            options: [.foreground]
        )
        let trial = UNNotificationCategory(
            identifier: UserSubscriptionReminder.trialCategoryIdentifier,
            actions: [keep, cancel],
            intentIdentifiers: [],
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([trial])
    }

    /// 按当前订阅重排扣费提醒：先清掉已排好的订阅提醒，有权限时重新排。
    ///
    /// App 回到前台、进入后台和保存、删除订阅后都调用，所以同步来的改动、恢复备份和清空数据也会跟上。
    ///
    /// - Parameters:
    ///   - container: 读取订阅的本地财务容器。
    ///   - locale: 通知文案使用的语言环境。
    ///   - calendar: 用户当前日历。
    ///   - now: 当前时刻。
    static func reschedule(
        container: ModelContainer,
        locale: Locale,
        calendar: Calendar,
        now: Date = .now
    ) async {
        let center = UNUserNotificationCenter.current()
        let stale = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(UserSubscriptionReminder.identifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)

        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        let context = container.makeManualSaveContext()
        let subscriptions = (try? context.fetch(FetchDescriptor<UserSubscription>())) ?? []
        // 金额按账本币种写，不换算；读不到时退回默认币种
        let currencyCode = BookkeepingCurrency.currentOrFallback(in: context)
        let plans = UserSubscriptionReminder.plans(
            for: subscriptions,
            now: now,
            calendar: calendar,
            fireMinutes: UserSubscriptionReminderPreferences.fireMinutes()
        )
        // 按钮文字跟着当前语言，每次重排时重新登记
        registerCategories(locale: locale)
        for plan in plans {
            let content = UNMutableNotificationContent()
            content.title = AccountLocalization.string(
                plan.isTrialEnd ? "subscription.reminder.notification.trial_title" : "subscription.reminder.notification.title",
                locale: locale
            )
            content.body = body(for: plan, currencyCode: currencyCode, locale: locale, calendar: calendar)
            content.sound = .default
            // 点通知打开这条订阅的详情；试用快结束的带「留着」「去取消」
            content.userInfo = [UserSubscriptionReminder.subscriptionIDKey: plan.subscriptionID.uuidString.lowercased()]
            content.threadIdentifier = "\(UserSubscriptionReminder.threadIdentifier).\(plan.subscriptionID.uuidString.lowercased())"
            if plan.isTrialEnd {
                content.categoryIdentifier = UserSubscriptionReminder.trialCategoryIdentifier
            }
            try? await center.add(
                UNNotificationRequest(
                    identifier: plan.identifier,
                    content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: plan.fireComponents, repeats: false)
                )
            )
        }
    }

    /// 通知正文：哪条订阅、哪天、扣多少。
    private static func body(
        for plan: UserSubscriptionReminder.Plan,
        currencyCode: String,
        locale: Locale,
        calendar: Calendar
    ) -> String {
        let day = TransactionDay.date(from: plan.chargeDay, calendar: calendar, locale: locale)
            .map { BookkeepingDateFormatting.shortDate($0, locale: locale, calendar: calendar) } ?? ""
        let key = switch (plan.isTrialEnd, plan.isAppStore) {
        case (true, true): "subscription.reminder.notification.trial_body_app_store"
        case (true, false): "subscription.reminder.notification.trial_body"
        case (false, _): "subscription.reminder.notification.body"
        }
        return String(
            format: AccountLocalization.string(key, locale: locale),
            locale: locale,
            plan.name,
            day,
            plan.amount.formattedCurrency(locale: locale, currencyCode: plan.currencyCode ?? currencyCode)
        )
    }
}
