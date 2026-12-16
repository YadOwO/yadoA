import SwiftData
import SwiftUI

/// 「我已取消」：详情页的按钮和订阅页长按菜单共用。
///
/// 一点就把订阅标成已取消（效果和编辑页里改成已取消一样，见 `LocalUserSubscriptionRepository.markCancelled`），
/// 重排扣费提醒，再弹一条带「撤销」的轻提示；撤销把订阅和它管的周期记账都还原。
/// 编辑页不用它：那里改状态是整张表单一起保存，取消后还能改「能用到哪天」。
@MainActor
enum UserSubscriptionQuickCancel {
    /// 这条订阅能不能点「我已取消」：订阅中、试用中，而且不是来自更新版本（这一版存不回去）。
    ///
    /// - Parameters:
    ///   - subscription: 订阅。
    ///   - today: 今天的 `YYYYMMDD`。
    /// - Returns: 能不能点。
    static func isAvailable(for subscription: UserSubscription, today: Int) -> Bool {
        guard !subscription.isFromNewerVersion else { return false }
        switch subscription.phase(today: today) {
        case .active, .trial: return true
        case .cancelled, .expired, .unknown: return false
        }
    }

    /// 标成已取消，返回要弹的轻提示（带「撤销」）。
    ///
    /// 成功时震 `success`；点撤销成功震 `restore`，失败震 `error` 并调用 `onUndoFailed`。
    ///
    /// - Parameters:
    ///   - subscriptionID: 订阅 UUID。
    ///   - container: 本地财务容器。
    ///   - locale: 文案使用的语言环境。
    ///   - calendar: 日期运算使用的日历。
    ///   - onUndoFailed: 撤销没成功时调用，页面据此弹失败提示。
    /// - Returns: 轻提示。
    /// - Throws: 订阅不存在、已经取消或保存失败时抛出，数据不变。
    static func perform(
        subscriptionID: UUID,
        container: ModelContainer,
        locale: Locale,
        calendar: Calendar,
        onUndoFailed: @escaping @MainActor () -> Void
    ) throws -> AppToast {
        let today = TransactionDay.encode(.now, calendar: calendar)
        let repository = LocalUserSubscriptionRepository(container: container)
        let revert = try repository.markCancelled(id: subscriptionID, today: today, calendar: calendar)
        AppHaptics.play(.success)
        rescheduleReminders(container: container, locale: locale, calendar: calendar)

        let accessEndDay = (try? container.makeManualSaveContext().userSubscription(id: subscriptionID))?.accessEndDay
        let message = accessEndDay.map { day in
            AccountLocalization.formatted(
                "subscription.detail.cancelled.toast",
                value: UserSubscriptionDetailPresentation.dayText(day, today: today, locale: locale, calendar: calendar),
                locale: locale
            )
        } ?? AccountLocalization.string("subscription.detail.cancelled.toast_plain", locale: locale)
        let undo = AppToast.Action(
            title: AccountLocalization.string("subscription.detail.cancelled.undo", locale: locale),
            accessibilityIdentifier: "subscription-cancelled-undo"
        ) {
            do {
                try repository.undo(revert)
                AppHaptics.play(.restore)
                rescheduleReminders(container: container, locale: locale, calendar: calendar)
            } catch {
                AppHaptics.play(.error)
                onUndoFailed()
            }
        }
        return .success(message, accessibilityIdentifier: "subscription-cancelled-toast", action: undo)
    }

    /// 在后台重排扣费提醒：取消了就不再提醒，撤销后再排回来。
    private static func rescheduleReminders(container: ModelContainer, locale: Locale, calendar: Calendar) {
        Task {
            await UserSubscriptionReminderScheduler.reschedule(container: container, locale: locale, calendar: calendar)
        }
    }
}
