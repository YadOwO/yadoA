import SwiftData
import SwiftUI

/// 订阅提醒的两个全局设置：几点提醒（默认上午 9 点）、新加的订阅默认怎么提醒。
///
/// 不另开设置页：从编辑页「扣费提醒」菜单的最后一项「提醒时间和默认」打开，就在用得着的地方。
/// 改完马上生效；几点提醒变了，关上时按新时刻重排全部订阅的提醒。
struct UserSubscriptionReminderSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 几点提醒，从 0 点起的分钟数。
    @AppStorage(UserSubscriptionReminderPreferences.minutesKey)
    private var minutes = UserSubscriptionReminder.defaultFireMinutes

    /// 新订阅默认提前几天提醒；不提醒存成 `UserSubscriptionReminderPreferences.noneValue`。
    @AppStorage(UserSubscriptionReminderPreferences.defaultDaysBeforeKey)
    private var defaultDaysBefore = UserSubscriptionReminderPreferences.noneValue

    /// 打开时的提醒时刻；关上时和它比，变了才重排。
    @State private var openedMinutes: Int?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    LedgerCard(seed: 160) {
                        LedgerFormRow(title: text("subscription.reminder.settings.time")) {
                            DatePicker(
                                text("subscription.reminder.settings.time"),
                                selection: timeBinding,
                                displayedComponents: .hourAndMinute
                            )
                            .labelsHidden()
                            .accessibilityIdentifier("subscription-reminder-settings-time")
                        }
                        LedgerFormRow(title: text("subscription.reminder.settings.default")) {
                            Menu {
                                Picker(text("subscription.reminder.settings.default"), selection: $defaultDaysBefore) {
                                    Text(text("subscription.reminder.option.none"))
                                        .tag(UserSubscriptionReminderPreferences.noneValue)
                                    ForEach(UserSubscriptionReminderOption.daysBefore, id: \.self) { days in
                                        Text(UserSubscriptionDetailPresentation.reminderOptionTitle(days, locale: locale))
                                            .tag(days)
                                    }
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Text(defaultTitle)
                                        .foregroundStyle(Color.primary)
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                        .accessibilityHidden(true)
                                }
                            }
                            .accessibilityIdentifier("subscription-reminder-settings-default")
                        }
                    }
                    Text(text("subscription.reminder.settings.footer"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .paperPage()
            .navigationTitle(text("subscription.reminder.settings.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.close"), systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            openedMinutes = minutes
        }
        .onChange(of: defaultDaysBefore) { oldValue, newValue in
            // 从不提醒改成提醒时先要通知权限；被拒也保留设置，新订阅照样带上，只是收不到
            guard UserSubscriptionReminderPreferences.daysBefore(fromStored: oldValue) == nil,
                  UserSubscriptionReminderPreferences.daysBefore(fromStored: newValue) != nil
            else { return }
            Task { _ = await BookkeepingReminderScheduler.requestAuthorization() }
        }
        .onDisappear {
            guard let openedMinutes, openedMinutes != minutes else { return }
            let container = modelContext.container
            let locale = locale
            let calendar = calendar
            Task {
                await UserSubscriptionReminderScheduler.reschedule(container: container, locale: locale, calendar: calendar)
            }
        }
    }

    /// 新订阅默认那一行写的选项名。
    private var defaultTitle: String {
        guard let days = UserSubscriptionReminderPreferences.daysBefore(fromStored: defaultDaysBefore) else {
            return text("subscription.reminder.option.none")
        }
        return UserSubscriptionDetailPresentation.reminderOptionTitle(days, locale: locale)
    }

    /// 时刻选择器读写的日期：今天的那个时刻；改了只存时和分。
    private var timeBinding: Binding<Date> {
        Binding(
            get: {
                let clamped = UserSubscriptionReminderPreferences.clampedMinutes(minutes)
                return calendar.date(
                    bySettingHour: clamped / 60,
                    minute: clamped % 60,
                    second: 0,
                    of: calendar.startOfDay(for: .now)
                ) ?? .now
            },
            set: { date in
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                minutes = UserSubscriptionReminderPreferences.clampedMinutes((parts.hour ?? 9) * 60 + (parts.minute ?? 0))
            }
        )
    }

    /// 按当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
