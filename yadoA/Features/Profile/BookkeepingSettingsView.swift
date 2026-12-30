import SwiftData
import SwiftUI

/// “我的 › 记账设置”二级页面：记账怎么记。
///
/// 「账本」是记账时用到的东西：分类、默认账户、币种、要不要显示金额；「帮你记」是让记账更省事的几样：
/// 截图记账、记住的习惯、每日提醒。
struct BookkeepingSettingsView: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.modelContext) private var modelContext
    /// 会员状态：截图记账是会员功能，非会员在这一行标「会员」；没注入时不标（预览）。
    @Environment(MembershipStore.self) private var membership: MembershipStore?
    @Query private var accounts: [Account]
    @Query private var preferences: [BookkeepingPreference]

    /// 与首页共用金额显隐偏好，修改后立即同步。
    @AppStorage("home.summary.amountsVisible") private var areAmountsVisible = false
    /// 每日记账提醒开关；只有拿到通知权限才会打开。
    @AppStorage(BookkeepingReminder.isEnabledKey) private var isReminderEnabled = false
    /// 每日记账提醒的时间，从 0 点开始的分钟数。
    @AppStorage(BookkeepingReminder.minutesKey) private var reminderMinutes = BookkeepingReminder.defaultMinutes
    /// 打开提醒时发现通知权限被拒绝。
    @State private var isReminderDeniedPresented = false
    /// 系统里是否允许发通知；页面出现和回到前台时现查。提醒开着但这里为 false 时，在开关下面提示去设置。
    @State private var isNotificationAllowed = true
    /// 默认账户选择沿用现有独立弹层流程。
    @State private var isDefaultSelectionPresented = false
    /// 记账币种选择弹层。
    @State private var isCurrencyPickerPresented = false
    /// 用户最近选的、等确认「只换符号，金额不换算」的新币种；确认框收起时保留，免得标题在收起动画里闪成空白。
    @State private var pendingCurrencyCode: String?
    /// 选了不同的币种、选择弹层收起后要弹出确认框。
    @State private var isCurrencyConfirmationQueued = false
    /// 是否弹出更换币种的确认框；要等选择弹层完全收起后再弹，所以由 `onDismiss` 置位。
    @State private var isCurrencyConfirmationPresented = false
    /// 更换币种保存失败的提示。
    @State private var isCurrencyChangeFailed = false

    var body: some View {
        ScrollView {
            VStack(spacing: ProfileSettingsLayout.sectionSpacing) {
                ledgerSection
                assistSection
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        // 两栏右栏、iPad 横屏这类宽容器里居中排成一栏，设置项的标题和取值不会隔得太远
        .readableContentWidth()
        .paperPage()
        .navigationTitle(text("settings.bookkeeping.title"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isDefaultSelectionPresented) {
            NavigationStack { DefaultAccountSelectionView() }
        }
        .sheet(
            isPresented: $isCurrencyPickerPresented,
            onDismiss: {
                // 选择页收起后再弹确认框，两层弹层不能同时出现
                if isCurrencyConfirmationQueued {
                    isCurrencyConfirmationQueued = false
                    isCurrencyConfirmationPresented = true
                }
            }
        ) {
            LedgerCurrencyPicker(selection: ledgerCurrencyCode) { code in
                // 选了和当前相同的币种直接关掉，什么都不改
                if code != ledgerCurrencyCode {
                    pendingCurrencyCode = code
                    isCurrencyConfirmationQueued = true
                }
                isCurrencyPickerPresented = false
            }
        }
        .alert(
            currencyConfirmationTitle,
            isPresented: $isCurrencyConfirmationPresented,
            presenting: pendingCurrencyCode
        ) { code in
            Button(text("settings.currency.confirm.action")) {
                changeCurrency(to: code)
            }
            .accessibilityIdentifier("settings-ledger-currency-confirm")

            Button(text("common.cancel"), role: .cancel) {}
        } message: { code in
            Text(String(
                format: text("settings.currency.confirm.message"),
                locale: locale,
                BookkeepingCurrency.displayName(for: code, locale: locale)
            ))
        }
        .alert(text("settings.currency.failed"), isPresented: $isCurrencyChangeFailed) {
            Button(text("common.close"), role: .cancel) {}
        }
        .alert(text("reminder.denied.title"), isPresented: $isReminderDeniedPresented) {
            Button(text("reminder.denied.settings")) {
                SystemPermission.openAppSettings()
            }
            Button(text("common.cancel"), role: .cancel) {}
        } message: {
            Text(text("reminder.denied.message"))
        }
        .refreshesNotificationPermission(into: $isNotificationAllowed)
        .onChange(of: reminderMinutes) { _, _ in
            Task { await rescheduleReminders() }
        }
    }

    /// 「账本」：分类管理、默认账户、币种和金额显隐。
    private var ledgerSection: some View {
        ProfileSettingsSection("settings.bookkeeping.section.ledger") {
            NavigationLink(value: ProfileRoute.categories) {
                ProfileSettingsRow(titleKey: "category.management.title", symbol: "square.grid.2x2")
            }
            .accessibilityIdentifier("profile-category-management")

            ProfileSettingsRowDivider()

            Button {
                isDefaultSelectionPresented = true
            } label: {
                ProfileSettingsRow(titleKey: "account.management.default.title", symbol: "star", value: defaultAccountName)
            }
            .accessibilityIdentifier("profile-default-account")

            ProfileSettingsRowDivider()

            Button {
                isCurrencyPickerPresented = true
            } label: {
                ProfileSettingsRow(
                    titleKey: "settings.currency.title",
                    symbol: "dollarsign.circle",
                    value: currencyValue(for: ledgerCurrencyCode)
                )
            }
            .accessibilityIdentifier("settings-ledger-currency")

            ProfileSettingsRowDivider()

            Toggle(isOn: $areAmountsVisible) {
                Label(text("profile.show_amounts"), systemImage: "eye")
                    .labelStyle(ProfileSettingsLabelStyle())
            }
            .profileControlRow()
            .accessibilityIdentifier("profile-show-amounts")
        }
    }

    /// 「帮你记」：截图记账、记住的习惯和每日提醒。
    private var assistSection: some View {
        ProfileSettingsSection("settings.bookkeeping.section.assist") {
            NavigationLink {
                ScreenshotShortcutSetupView()
            } label: {
                ProfileSettingsRow(
                    titleKey: "shortcut.screenshot.title",
                    symbol: "viewfinder",
                    value: text("shortcut.screenshot.beta"),
                    showsMembershipBadge: membership?.isMember == false
                )
            }
            .accessibilityIdentifier("profile-screenshot-shortcut")

            ProfileSettingsRowDivider()

            // AI 和本机识别共用一份，没登录也看得到，所以不放在 AI 点数页
            NavigationLink {
                BookkeepingHabitsView()
            } label: {
                ProfileSettingsRow(titleKey: "habit.title", symbol: "bookmark", value: habitsValue)
            }
            .accessibilityIdentifier("settings-habits")

            ProfileSettingsRowDivider()

            reminderRows
        }
    }

    /// 每日记账提醒的开关，打开后多一行时间。
    @ViewBuilder
    private var reminderRows: some View {
        Toggle(isOn: Binding(get: { isReminderEnabled }, set: { setReminderEnabled($0) })) {
            Label(text("reminder.title"), systemImage: "bell")
                .labelStyle(ProfileSettingsLabelStyle())
        }
        .profileControlRow()
        .accessibilityIdentifier("settings-reminder")

        // 开关开着但系统通知被关了：开关保持用户的选择，到系统里打开通知后提醒自动恢复
        if isReminderEnabled, !isNotificationAllowed {
            SystemPermissionOffNotice(message: text("reminder.notifications_off"), isAllowed: $isNotificationAllowed)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
                .accessibilityIdentifier("settings-reminder-notifications-off")
        }

        if isReminderEnabled {
            ProfileSettingsRowDivider()

            DatePicker(
                selection: reminderTime,
                displayedComponents: .hourAndMinute
            ) {
                Label(text("reminder.time"), systemImage: "clock")
                    .labelStyle(ProfileSettingsLabelStyle())
            }
            .profileControlRow()
            .accessibilityIdentifier("settings-reminder-time")
        }
    }

    /// 提醒时间与日期选择器之间的换算；只用到时和分。
    private var reminderTime: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: reminderMinutes / 60,
                    minute: reminderMinutes % 60,
                    second: 0,
                    of: .now
                ) ?? .now
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                reminderMinutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            }
        )
    }

    /// 打开或关闭每日提醒；打开时先要通知权限，被拒绝时开关保持关闭并说明怎么开启。
    ///
    /// - Parameter isEnabled: 用户想要的开关状态。
    private func setReminderEnabled(_ isEnabled: Bool) {
        Task {
            if isEnabled {
                // 每次打开都现问：没问过的弹系统窗，拒绝过的直接提示去设置
                guard await BookkeepingReminderScheduler.requestAuthorization() else {
                    isNotificationAllowed = false
                    isReminderDeniedPresented = true
                    return
                }
                isNotificationAllowed = true
            }
            isReminderEnabled = isEnabled
            await rescheduleReminders()
        }
    }

    /// 「记住的习惯」行尾：记住了几条；关着时写「已关闭」，还没有时不写。
    private var habitsValue: String {
        let store = BookkeepingHabitStore.shared
        guard store.isEnabled else { return text("habit.off") }
        let count = store.habits.count
        return count == 0
            ? ""
            : AccountLocalization.formatted("habit.count", value: count.formatted(.number.locale(locale)), locale: locale)
    }

    /// 按当前偏好重排每日提醒。
    private func rescheduleReminders() async {
        await BookkeepingReminderScheduler.reschedule(
            container: modelContext.container,
            locale: locale,
            calendar: .current
        )
    }

    /// 币种在设置行里的写法：名称加符号，例如「美元 US$」。
    private func currencyValue(for code: String) -> String {
        "\(BookkeepingCurrency.displayName(for: code, locale: locale)) \(BookkeepingCurrency.symbol(for: code, locale: locale))"
    }

    /// 更换币种确认框的标题，带新币种的名称；没有待确认的币种时为空。
    private var currencyConfirmationTitle: String {
        guard let code = pendingCurrencyCode else { return "" }
        return String(
            format: text("settings.currency.confirm.title"),
            locale: locale,
            BookkeepingCurrency.displayName(for: code, locale: locale)
        )
    }

    /// 确认后把整个账本换成新币种：所有账户和流水在一次保存里改写，失败时提示且数据不变。
    ///
    /// - Parameter code: 新币种代码。
    private func changeCurrency(to code: String) {
        do {
            try LocalLedgerCurrencyRepository(container: modelContext.container).change(to: code)
            AppHaptics.play(.success)
        } catch {
            AppHaptics.play(.error)
            isCurrencyChangeFailed = true
        }
    }

    /// 显示当前生效的默认账户，保持与记账入口相同的解析规则。
    private var defaultAccountName: String {
        let id = BookkeepingPreference.resolvedAccountID(
            preference: preferences.first { $0.id == BookkeepingPreference.singletonID },
            accounts: accounts
        )
        return id.flatMap { Account.displayNames(for: accounts, locale: locale)[$0] } ?? text("account.management.no_default")
    }

    /// 按应用当前语言解析已有 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

#Preview {
    NavigationStack {
        BookkeepingSettingsView()
            .navigationDestination(for: ProfileRoute.self) { $0.destination }
    }
        .modelContainer(for: [Account.self, AccountTransaction.self, BookkeepingPreference.self], inMemory: true)
}
