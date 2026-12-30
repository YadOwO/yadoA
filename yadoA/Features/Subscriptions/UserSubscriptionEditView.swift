import SwiftData
import SwiftUI

/// 打开订阅编辑页时带的内容。
struct UserSubscriptionEditSeed: Identifiable {
    /// 订阅 UUID；新建时是新生成的。
    let id: UUID

    /// 要编辑的订阅；新建时为 `nil`。
    let subscription: UserSubscription?

    /// 订阅当前管理的周期记账规则；没打开自动记账或规则已被删掉时为 `nil`。
    let linkedRule: RecurringRule?

    /// 新建时预先填好的内容；空白新建和编辑已有订阅时为 `nil`。
    let draft: UserSubscriptionDraft?

    /// 新建一条订阅。
    static func new() -> UserSubscriptionEditSeed {
        UserSubscriptionEditSeed(id: UUID(), subscription: nil, linkedRule: nil, draft: nil)
    }

    /// 新建一条预先填好的订阅，例如从账本里找到的疑似订阅点了「加入」。
    ///
    /// - Parameter draft: 预填的内容。
    /// - Returns: 新建内容。
    static func prefilled(_ draft: UserSubscriptionDraft) -> UserSubscriptionEditSeed {
        UserSubscriptionEditSeed(id: UUID(), subscription: nil, linkedRule: nil, draft: draft)
    }

    /// 编辑一条已有订阅。
    ///
    /// - Parameters:
    ///   - subscription: 要编辑的订阅。
    ///   - context: 读取它管理的周期记账规则使用的 context。
    /// - Returns: 编辑内容。
    /// - Throws: 读取周期记账失败时抛出，调用方应提示失败、不打开编辑页。
    @MainActor
    static func edit(_ subscription: UserSubscription, context: ModelContext) throws -> UserSubscriptionEditSeed {
        let rule = try subscription.recurringRuleID.map { try context.recurringRule(id: $0) } ?? nil
        return UserSubscriptionEditSeed(id: subscription.id, subscription: subscription, linkedRule: rule, draft: nil)
    }
}

/// 新建订阅时预先填好的内容：从账本里找到的疑似订阅点「加入」时带进编辑页。
///
/// 只预填票据上的几项和扣费渠道；自动记账仍然关着，账户和分类只在用户打开时预选。
struct UserSubscriptionDraft: Equatable {
    /// 名称。
    let name: String

    /// 每期的主货币金额。
    let amount: Decimal

    /// 按外币记的原币金额和汇率；按主货币记的为 `nil`。
    let foreign: ForeignAmount?

    /// 扣费周期。
    let frequency: RecurringFrequency

    /// 下一次扣费的 `YYYYMMDD`。
    let chargeDay: Int

    /// 扣费渠道。
    let channel: UserSubscriptionChannel

    /// 打开自动记账时预选的账户；为 `nil` 时按默认记账账户。
    let bookkeepingAccountID: UUID?

    /// 打开自动记账时预选的支出分类；为 `nil` 时按订阅分类建议。
    let bookkeepingCategoryKey: String?

    /// 是不是用户一直在手动记的支出：编辑页提醒自动记账先别开，免得记两遍。
    let isFromLedger: Bool

    /// 开始订阅的日子；账本里找到的取规律里最早的一笔。
    var startDay: Int? = nil

    /// 新建时一起带上的价格变化，例如账本里看到的涨价。
    var priceHistory: [UserSubscriptionPriceChange] = []
}

/// 新建或编辑一条订阅。
///
/// 样式和记账页一致：一张手绘票据，最上面是服务图标，下面填名称、金额、周期，再是分类和日期；状态、扣费渠道、提醒、
/// 自动记账和备注收在「更多选项」里，新建时默认收起，收起时写出当前设置。
///
/// 认服务靠本机的图标库名单（`SubscriptionIconCatalog`），打字时不联网：名称下面给候选，认出来就换上 App 图标、
/// 新建时自动选分类；名字是简称时提示改成正式名称，只提示不自动改。图标不对时点图标下面的小字，
/// 本机马上换回分类图形，关掉这一页时才告诉服务端，所以点错了可以撤销。
struct UserSubscriptionEditView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(AuthStore.self) private var authStore: AuthStore?
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?
    @Query private var accounts: [Account]
    @Query private var categories: [BookkeepingCategory]
    @Query private var preferences: [BookkeepingPreference]

    /// 打开时带的内容。
    private let seed: UserSubscriptionEditSeed

    /// 日期运算使用的日历。
    private let calendar: Calendar

    /// 打开时今天的日期，作为日期选择的下限。
    private let today: Date

    /// 名称。
    @State private var name: String

    /// 金额输入框的文字，使用当前语言的小数点；选了外币时是原币价格。
    @State private var amountText: String
    /// 金额框的算式。
    @State private var amountCalculator = AmountCalculator()

    /// 选的外币和汇率；为空表示价格按主货币记。
    @State private var foreignCurrency: ForeignCurrencySelection?

    /// 扣费周期。
    @State private var frequency: RecurringFrequency

    /// 订阅中是下一次扣费日，试用中是试用结束日。
    @State private var chargeDate: Date

    /// 分类。
    @State private var category: UserSubscriptionCategory

    /// 扣费渠道。
    @State private var channel: UserSubscriptionChannel

    /// 状态。
    @State private var status: UserSubscriptionStatus

    /// 已取消时还能用到的那天。
    @State private var accessEndDate: Date

    /// 提前几天提醒扣费；为空表示不提醒。
    @State private var reminderDaysBefore: Int?

    /// 开始订阅的日子；没填时为空。详情页按它算累计已付和订了多久。
    @State private var startDate: Date?

    /// 是否打开提醒的两个全局设置（几点提醒、新订阅默认怎么提醒）。
    @State private var isReminderSettingsPresented = false

    /// 提醒时刻（全局设置），提醒一行写出来。
    @AppStorage(UserSubscriptionReminderPreferences.minutesKey)
    private var reminderMinutes = UserSubscriptionReminder.defaultFireMinutes

    /// 备注。
    @State private var note: String

    /// 是否自动记账。
    @State private var isBookkeepingOn: Bool

    /// 自动记账记入的账户。
    @State private var bookkeepingAccountID: UUID?

    /// 自动记账用的支出分类。
    @State private var bookkeepingCategoryKey: String?

    /// 关掉自动记账后保存时，问保留还是删掉原来的周期记账。
    @State private var isUnlinkChoicePresented = false

    /// 是否显示删除确认。
    @State private var isDeleteConfirmationPresented = false

    /// 打开提醒时通知权限被拒绝。
    @State private var isReminderDeniedPresented = false

    /// 系统里是否允许发通知；页面出现和回到前台时现查。设了提醒但这里为 false 时，在提醒那一行下面提示去设置。
    @State private var isNotificationAllowed = true

    /// 最近一次保存或删除是否失败。
    @State private var isOperationFailed = false

    /// 「更多选项」是否展开；新建时收起，编辑时只有填过选填项才展开。
    @State private var showsMoreOptions: Bool

    /// 新建时是否已经把光标放进过名称，避免页面再次出现时又抢焦点。
    @State private var hasAutoFocused = false

    /// 用户是否自己选过分类：选过就不再按认出的服务自动改；编辑已有订阅时一开始就算选过。
    @State private var isCategoryTouched: Bool

    /// 刚从候选里点的那个名字：图标是用户自己挑的，不显示「图标不对？」。
    @State private var pickedSuggestionName: String?

    /// 说了「图标不对」的订阅名：本机先藏起图标，关掉这一页时才告诉服务端；撤销时清空。
    @State private var wrongIconName: String?

    /// 提醒是不是因为选了「试用中」自动设上的：换回别的状态时撤掉，通知权限被拒时不弹提示。
    ///
    /// 编辑已有订阅时，还在试用中且提醒正好等于该渠道的自动值，也算自动设上的，这样重新打开后改渠道、改状态仍然照规则处理。
    @State private var isReminderAutoSet = false

    /// 是否弹出「更多」里的扣费周期（每两个月、每半年、每两年、每三年）。
    @State private var isMoreCyclesPresented = false

    /// 当前正在输入的框。
    @FocusState private var focusedField: Field?

    /// 页面里的几个输入框。
    private enum Field: Hashable {
        /// 名称。
        case name

        /// 金额。
        case amount

        /// 备注。
        case note
    }

    /// 创建编辑页。
    ///
    /// - Parameters:
    ///   - seed: 打开时带的内容。
    ///   - calendar: 日期运算使用的日历。
    ///   - amountLocale: 金额输入框使用的语言环境；必须和解析时读取的环境 `locale` 一致，预填的小数点才和解析对得上。
    init(seed: UserSubscriptionEditSeed, calendar: Calendar, locale amountLocale: Locale) {
        self.seed = seed
        self.calendar = calendar
        let now = Date.now
        today = calendar.startOfDay(for: now)
        let todayDay = TransactionDay.encode(now, calendar: calendar)

        if let subscription = seed.subscription {
            let chargeDay = subscription.displayedChargeDay(today: todayDay)
            let chargeDate = TransactionDay.date(from: chargeDay, calendar: calendar) ?? today
            // 试用已经过了结束日的，按订阅中显示
            var status = subscription.status ?? .active
            if status == .trial, todayDay >= subscription.anchorDay { status = .active }
            let accessEndDay = subscription.accessEndDay
                ?? UserSubscriptionSchedule.defaultAccessEndDay(beforeChargeDay: chargeDay, calendar: calendar)
            _name = State(initialValue: subscription.name)
            // 外币订阅编辑的是原币价格，汇率沿用保存时的那个
            let foreign = subscription.foreignAmount
            _amountText = State(initialValue: Self.amountText(foreign?.amount ?? subscription.amount, locale: amountLocale))
            _foreignCurrency = State(initialValue: foreign.map { ForeignCurrencySelection($0) })
            _frequency = State(initialValue: subscription.frequency ?? .monthly)
            _chargeDate = State(initialValue: chargeDate)
            _category = State(initialValue: subscription.category)
            _channel = State(initialValue: subscription.channel)
            _status = State(initialValue: status)
            _accessEndDate = State(initialValue: TransactionDay.date(from: accessEndDay, calendar: calendar) ?? chargeDate)
            _reminderDaysBefore = State(initialValue: subscription.reminderDaysBefore)
            // 重新打开还在试用中的订阅：提醒正好是该渠道的自动值时，仍当作自动设上的，改渠道、改状态时照样跟着换、撤掉
            _isReminderAutoSet = State(
                initialValue: status == .trial
                    && subscription.reminderDaysBefore
                        == UserSubscriptionReminderOption.trialAutoDaysBefore(channel: subscription.channel)
            )
            _startDate = State(initialValue: subscription.startDay.flatMap { TransactionDay.date(from: $0, calendar: calendar) })
            _note = State(initialValue: subscription.note ?? "")
            // 选填项都还是默认值时收起，打开编辑页和新建一样清爽
            _showsMoreOptions = State(
                initialValue: status != .active
                    || subscription.channel != .appStore
                    || subscription.reminderDaysBefore != nil
                    || seed.linkedRule != nil
                    || !(subscription.note ?? "").isEmpty
            )
        } else if let draft = seed.draft {
            let chargeDate = TransactionDay.date(from: draft.chargeDay, calendar: calendar) ?? today
            _name = State(initialValue: draft.name)
            _amountText = State(initialValue: Self.amountText(draft.foreign?.amount ?? draft.amount, locale: amountLocale))
            _foreignCurrency = State(initialValue: draft.foreign.map { ForeignCurrencySelection($0) })
            _frequency = State(initialValue: draft.frequency)
            _chargeDate = State(initialValue: chargeDate)
            _category = State(initialValue: .other)
            _channel = State(initialValue: draft.channel)
            _status = State(initialValue: .active)
            _accessEndDate = State(initialValue: calendar.date(byAdding: .day, value: -1, to: chargeDate) ?? chargeDate)
            // 新加的订阅按全局设置里的默认提醒
            _reminderDaysBefore = State(initialValue: UserSubscriptionReminderPreferences.defaultDaysBefore())
            _startDate = State(initialValue: draft.startDay.flatMap { TransactionDay.date(from: $0, calendar: calendar) })
            _note = State(initialValue: "")
            _showsMoreOptions = State(initialValue: false)
        } else {
            let chargeDate = calendar.date(byAdding: .month, value: 1, to: today) ?? today
            _name = State(initialValue: "")
            _amountText = State(initialValue: "")
            _foreignCurrency = State(initialValue: nil)
            _frequency = State(initialValue: .monthly)
            _chargeDate = State(initialValue: chargeDate)
            _category = State(initialValue: .other)
            _channel = State(initialValue: .appStore)
            _status = State(initialValue: .active)
            _accessEndDate = State(initialValue: calendar.date(byAdding: .day, value: -1, to: chargeDate) ?? chargeDate)
            _reminderDaysBefore = State(initialValue: UserSubscriptionReminderPreferences.defaultDaysBefore())
            _startDate = State(initialValue: nil)
            _note = State(initialValue: "")
            _showsMoreOptions = State(initialValue: false)
        }
        _isCategoryTouched = State(initialValue: seed.subscription != nil)
        _isBookkeepingOn = State(initialValue: seed.linkedRule != nil)
        // 预填的账户、分类只在用户打开自动记账时用上；不可用时开关会换成默认值
        _bookkeepingAccountID = State(initialValue: seed.linkedRule?.accountID ?? seed.draft?.bookkeepingAccountID)
        _bookkeepingCategoryKey = State(initialValue: seed.linkedRule?.categoryKey ?? seed.draft?.bookkeepingCategoryKey)
    }

    /// 是否在新建。
    private var isNew: Bool { seed.subscription == nil }

    /// 打开时是否在自动记账。
    private var wasLinked: Bool { seed.linkedRule != nil }

    /// 存储中的分类设置与预置默认值合并后的目录。
    private var catalog: BookkeepingCategoryCatalog {
        BookkeepingCategoryCatalog(categories: categories)
    }

    /// 可以记账的账户：按账户页的顺序，数据库里已有的「不关联账户」排在最后；币种和账本不同的账户不能记。
    ///
    /// 「不关联账户」要到记账或选账户时才懒创建，还没建的不在这个列表里，由菜单补一行。
    private var bookkeepingAccounts: [Account] {
        let order = AccountDisplayOrder(preferences: preferences)
        let sorted = AccountListPresentation.sorted(accounts, order: order)
            .filter { $0.acceptsBookkeepingEntries(ledgerCurrencyCode: ledgerCurrencyCode) }
        return sorted + accounts.filter {
            $0.isUnlinked && $0.acceptsBookkeepingEntries(ledgerCurrencyCode: ledgerCurrencyCode)
        }
    }

    /// 这个账户标识能不能作为自动记账的账户。
    ///
    /// 「不关联账户」没建也能选，保存订阅时再建；其他账户必须在可记账账户里。
    /// - Parameter id: 当前选中的账户标识。
    /// - Returns: 标识为 `nil` 时为 `false`。
    private func isSelectableBookkeepingAccount(_ id: UUID?) -> Bool {
        guard let id else { return false }
        if id == Account.unlinkedID { return true }
        return bookkeepingAccounts.contains { $0.id == id }
    }

    /// 金额输入允许的小数位，按正在填的币种（日元、韩元没有小数）。
    private var amountFractionDigits: Int {
        BookkeepingCurrency.inputFractionDigits(for: foreignCurrency?.currencyCode ?? ledgerCurrencyCode)
    }

    /// 选了外币时配上原币价格的原币信息；没有汇率时为 `nil`。
    private var foreignAmount: ForeignAmount? {
        foreignCurrency?.foreignAmount(amount: amount)
    }

    /// 存进订阅的主货币金额：按主货币记时就是填的金额，外币按汇率折算。
    private var ledgerAmount: Decimal? {
        guard foreignCurrency != nil else { return amount }
        return foreignAmount.map { $0.convertedAmount(into: ledgerCurrencyCode) }.flatMap { $0 > 0 ? $0 : nil }
    }

    /// 输入框里的金额；不合法时为 `nil`。
    ///
    /// 按存储精度（两位小数）解析，而不是按账本币种的小数位：账本换成日元、韩元后，
    /// 带小数的旧订阅金额不改动时仍然合法，其他字段才能照常保存。新输入由金额框的 `onChange`
    /// 按账本币种限制小数位，无小数币种里一按键就会丢掉旧金额的小数，只有不动金额时才原样保留。
    private var amount: Decimal? {
        AccountAmountParser.amount(from: amountText, locale: locale, fractionDigits: 2)
            .flatMap { $0 > 0 ? $0 : nil }
    }

    /// 去掉首尾空白的名称。
    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 订阅的状态、周期、分类或扣费渠道是这一版不认识的值（来自更新版本）：只展示，不允许修改，避免保存时被悄悄改写。
    private var isFromNewerVersion: Bool {
        seed.subscription?.isFromNewerVersion ?? false
    }

    /// 名称、金额合法，自动记账选好了账户和分类时才能保存；来自更新版本的订阅不能保存。
    private var canSave: Bool {
        guard !isFromNewerVersion else { return false }
        guard !trimmedName.isEmpty,
              trimmedName.count <= LocalUserSubscriptionRepository.nameLengthLimit,
              ledgerAmount != nil
        else { return false }
        guard isBookkeepingOn, !isBookkeepingLocked else { return true }
        return isSelectableBookkeepingAccount(bookkeepingAccountID)
            && catalog.items(for: .expense).contains { $0.key == bookkeepingCategoryKey }
    }

    /// 已取消、原来又没在自动记账时，不能新打开自动记账。
    private var isBookkeepingLocked: Bool {
        status == .cancelled && !wasLinked
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if isFromNewerVersion {
                    footnote(text("subscription.edit.newerVersion"))
                }
                slip
                if let priceChangeNote {
                    // 改了价格（同一种货币）：说一声会记进价格变化，不另外弹问
                    footnote(priceChangeNote)
                        .transition(.opacity)
                }
                if status == .trial {
                    footnote(text("subscription.edit.trial.footer"))
                    if isReminderAutoSet, reminderDaysBefore == trialAutoReminderDays {
                        footnote(text(channel == .appStore
                            ? "subscription.edit.trial.reminder_footer_app_store"
                            : "subscription.edit.trial.reminder_footer"))
                            .transition(.opacity)
                    }
                }
                if seed.draft?.isFromLedger == true, !isBookkeepingOn {
                    // 这笔一直在手动记：提醒自动记账先别开，免得记两遍；打开后由自动记账的说明接手
                    footnote(text("subscription.edit.ledger.footer"))
                        .transition(.opacity)
                }
                moreOptions
                if !isNew {
                    deleteButton
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            // 开关自动记账时，账户、分类和下面的说明一起淡入淡出
            .animation(.snappy(duration: 0.25), value: isBookkeepingOn)
            // 打字时候选出现、消失，图标下面的小字切换
            .animation(.snappy(duration: 0.22), value: nameSuggestions)
            .animation(.snappy(duration: 0.22), value: wrongIconName)
            .animation(.snappy(duration: 0.22), value: isReminderAutoSet)
            .animation(.easeOut(duration: 0.2), value: priceChangeNote)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            submitBar
        }
        .paperPage()
        .navigationTitle(text(isNew ? "subscription.edit.title.new" : "subscription.edit.title.edit"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(text("common.cancel"), systemImage: "xmark") { dismiss() }
            }
            ToolbarItemGroup(placement: .keyboard) {
                if focusedField == .amount {
                    AmountOperatorKeys.keys(identifierPrefix: "subscription-edit", locale: locale, text: amountBinding)
                }
                Spacer()
                Button(text("common.done")) { focusedField = nil }
            }
        }
        .task {
            // 新建时直接把光标放进名称，填完名称和金额就能保存；预填好的不弹键盘，核对一下就能保存
            guard isNew, seed.draft == nil, !hasAutoFocused else { return }
            hasAutoFocused = true
            focusedField = .name
        }
        .task {
            await refreshCatalog()
            // 名单晚到时（首次安装、缓存被清、网络慢）名字可能已经填好了，补选一次分类
            applySuggestedCategory()
        }
        .onAppear {
            // 从账本里找到的预填名字，打开时就按认出的服务选好分类
            applySuggestedCategory()
        }
        .onChange(of: trimmedName) {
            applySuggestedCategory()
        }
        .onDisappear {
            sendWrongIconReport()
        }
        .onChange(of: status) { oldStatus, newStatus in
            // 改成已取消时，可用日期预填为已付费周期的最后一天
            if newStatus == .cancelled {
                let chargeDay = TransactionDay.encode(chargeDate, calendar: calendar)
                let accessEndDay = UserSubscriptionSchedule.defaultAccessEndDay(beforeChargeDay: chargeDay, calendar: calendar)
                accessEndDate = TransactionDay.date(from: accessEndDay, calendar: calendar) ?? chargeDate
            }
            // 试用最怕忘了取消：没设提醒的自动设上（App Store 提前 2 天，其余提前 1 天）；换回别的状态时撤掉自动设的
            if newStatus == .trial, reminderDaysBefore == nil {
                isReminderAutoSet = true
                reminderDaysBefore = trialAutoReminderDays
            } else if oldStatus == .trial, isReminderAutoSet {
                isReminderAutoSet = false
                if reminderDaysBefore == trialAutoReminderDays {
                    reminderDaysBefore = nil
                }
            }
        }
        .onChange(of: channel) { oldChannel, _ in
            // 自动设的试用提醒跟着渠道换：App Store 的要提前 24 小时以上取消
            guard status == .trial, isReminderAutoSet,
                  reminderDaysBefore == UserSubscriptionReminderOption.trialAutoDaysBefore(channel: oldChannel)
            else { return }
            reminderDaysBefore = trialAutoReminderDays
        }
        .onChange(of: reminderDaysBefore) { oldValue, newValue in
            guard oldValue == nil, newValue != nil else { return }
            Task {
                let isAllowed = await BookkeepingReminderScheduler.requestAuthorization()
                isNotificationAllowed = isAllowed
                if !isAllowed {
                    reminderDaysBefore = nil
                    // 自动设的提醒被拒就算了，不弹提示；用户自己选的才提示去设置里打开
                    if isReminderAutoSet {
                        isReminderAutoSet = false
                    } else {
                        isReminderDeniedPresented = true
                    }
                }
            }
        }
        .confirmationDialog(
            text("subscription.unlink.title"),
            isPresented: $isUnlinkChoicePresented,
            titleVisibility: .visible
        ) {
            Button(text("subscription.unlink.delete_rule"), role: .destructive) { commit(deletesRuleWhenUnlinking: true) }
                .accessibilityIdentifier("subscription-unlink-delete-rule")
            Button(text("subscription.unlink.keep_rule")) { commit(deletesRuleWhenUnlinking: false) }
                .accessibilityIdentifier("subscription-unlink-keep-rule")
            Button(text("common.cancel"), role: .cancel) {}
        } message: {
            Text(text("subscription.unlink.message"))
        }
        .confirmationDialog(
            text("subscription.delete.title"),
            isPresented: $isDeleteConfirmationPresented,
            titleVisibility: .visible
        ) {
            UserSubscriptionDeleteDialog.actions(hasAutoBookkeeping: wasLinked, locale: locale) { deletesRule in
                delete(deletesRule: deletesRule)
            }
        } message: {
            Text(text(wasLinked ? "subscription.delete.message.linked" : "subscription.delete.message"))
        }
        .refreshesNotificationPermission(into: $isNotificationAllowed)
        .alert(text("reminder.denied.title"), isPresented: $isReminderDeniedPresented) {
            Button(text("reminder.denied.settings")) {
                SystemPermission.openAppSettings()
            }
            Button(text("common.cancel"), role: .cancel) {}
        } message: {
            Text(text("subscription.reminder.denied.message"))
        }
        .alert(text("subscription.operation_failed"), isPresented: $isOperationFailed) {
            Button(text("common.close"), role: .cancel) {}
        }
        .sheet(isPresented: $isReminderSettingsPresented) {
            UserSubscriptionReminderSettingsView()
        }
    }

    /// 改成「试用中」时自动设上的提醒：App Store 提前 2 天，其余提前 1 天。
    private var trialAutoReminderDays: Int {
        UserSubscriptionReminderOption.trialAutoDaysBefore(channel: channel)
    }

    /// 改了已有订阅的价格时金额下面的一行小字：「新价格从 12月27日 起算，会记进价格变化」。
    ///
    /// 只在同一种货币里金额变了、而且不是已取消时出现；换了币种不算涨价，不提。
    private var priceChangeNote: String? {
        guard let subscription = seed.subscription, status != .cancelled, let amount else { return nil }
        let original = subscription.currentPrice(ledgerCurrencyCode: ledgerCurrencyCode)
        let currencyCode = foreignCurrency?.currencyCode ?? ledgerCurrencyCode
        guard original.currencyCode == currencyCode, original.amount != amount else { return nil }
        let todayDay = TransactionDay.encode(today, calendar: calendar)
        let effectiveDay = TransactionDay.encode(chargeDate, calendar: calendar)
        return AccountLocalization.formatted(
            "subscription.edit.price_change_note",
            value: UserSubscriptionDetailPresentation.dayText(effectiveDay, today: todayDay, locale: locale, calendar: calendar),
            locale: locale
        )
    }

    // MARK: - 票据

    /// 和记账页同样的一张手绘票据：服务图标、名称、金额和周期在上，分类和日期写在下面。
    ///
    /// 添加一条订阅只需要填这里；状态、渠道、提醒这些收在「更多选项」里。
    private var slip: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                iconHero
                VStack(spacing: 4) {
                    nameField
                    nameAssist
                }
                amountField
                HandDrawnRule(seed: 61)
                    .stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                    .frame(height: 3)
                    .accessibilityHidden(true)
                AmountExpressionResult(
                    result: amountCalculator.result,
                    currencyCode: foreignCurrency?.currencyCode ?? ledgerCurrencyCode,
                    identifierPrefix: "subscription-edit"
                )
                currencyControls
                frequencyChoice
                costHint
            }
            .padding(.bottom, 8)
            fieldRule(seed: 63)
            categoryRow
            fieldRule(seed: 64)
            dateRow
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .ledgerFormBorder(seed: 131)
    }

    /// 票据顶部的服务图标：认出服务时是它的 App 图标（像盖章一样落下，带一下轻触感），否则是分类图形。
    ///
    /// 显示 App 图标时下面一行小字「图标不对？」；刚从候选里挑的不显示。
    private var iconHero: some View {
        VStack(spacing: 4) {
            SubscriptionServiceIcon(iconURL: heroIconURL, size: Self.heroIconSize, animatesArrival: true) {
                categorySymbol(category, size: Self.heroIconSize, font: .title2.weight(.medium))
            }
            .frame(width: Self.heroIconSize, height: Self.heroIconSize)
            iconNote
        }
        .appHaptic(.tap, trigger: heroIconURL) { oldValue, newValue in
            newValue != nil && newValue != oldValue
        }
    }

    /// 图标下面的小字：显示着 App 图标时是「图标不对？」，点过以后是「已反馈 · 撤销」。
    @ViewBuilder
    private var iconNote: some View {
        if wrongIconName != nil, wrongIconName == trimmedName {
            HStack(spacing: 6) {
                Label(text("subscription.edit.icon.reported"), systemImage: "checkmark")
                    .foregroundStyle(.secondary)
                Button(text("subscription.edit.icon.undo")) {
                    wrongIconName = nil
                    AppHaptics.play(.restore)
                }
                .fontWeight(.medium)
                .foregroundStyle(Color.primary)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
                .accessibilityIdentifier("subscription-edit-icon-undo")
            }
            .font(.footnote)
            .buttonStyle(.plain)
            .transition(.opacity)
        } else if heroIconURL != nil, pickedSuggestionName != trimmedName {
            Button {
                wrongIconName = trimmedName
                focusedField = nil
                AppHaptics.play(.tap)
            } label: {
                Text(text("subscription.edit.icon.wrong"))
                    .underline(pattern: .dash, color: Color.secondary.opacity(0.6))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .transition(.opacity)
            .accessibilityIdentifier("subscription-edit-icon-wrong")
        }
    }

    /// 票据顶部要显示的 App 图标：服务端查到的或本机名单里的；说了「图标不对」、离线模式下为 `nil`。
    private var heroIconURL: URL? {
        guard privacyAgreement?.allowsNetwork ?? true, wrongIconName != trimmedName else { return nil }
        return SubscriptionIconStore.shared.iconURL(forName: trimmedName)
    }

    /// 票据顶部图标的边长。
    private static let heroIconSize: CGFloat = 64

    /// 名称下面的辅助：打字时是候选，打完是「改成正式名称」的建议。
    @ViewBuilder
    private var nameAssist: some View {
        if focusedField == .name {
            if !nameSuggestions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(nameSuggestions.enumerated()), id: \.element.id) { index, suggestion in
                        if index > 0 {
                            fieldRule(seed: 640 + UInt64(index))
                        }
                        suggestionRow(suggestion, index: index)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        } else if let suggestion = SubscriptionIconCatalog.shared.renameSuggestion(for: name) {
            renameChip(suggestion)
                .transition(.opacity)
        }
    }

    /// 名称框正在输入时的候选；没在输入名称时为空。
    private var nameSuggestions: [SubscriptionIconCatalog.Suggestion] {
        guard focusedField == .name else { return [] }
        return SubscriptionIconCatalog.shared.suggestions(for: name)
    }

    /// 一个候选：图标、换成的名字，右边小字写对上的别名和分类。点了换上名字、光标跳到金额。
    private func suggestionRow(_ suggestion: SubscriptionIconCatalog.Suggestion, index: Int) -> some View {
        let detail = [suggestion.matchedAlias, suggestion.service.category.map { text($0.titleKey) }]
            .compactMap { $0 }
            .joined(separator: " · ")
        return Button {
            pick(suggestion)
        } label: {
            HStack(spacing: 11) {
                SubscriptionServiceIcon(iconURL: suggestion.service.iconURL, size: 30) {
                    categorySymbol(suggestion.service.category ?? .other, size: 30, font: .footnote.weight(.medium))
                }
                .frame(width: 30, height: 30)
                Text(suggestion.name)
                    .fontWeight(.medium)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(suggestion.name)
        .accessibilityValue(detail)
        .accessibilityIdentifier("subscription-edit-suggestion-\(index)")
    }

    /// 「改成 ChatGPT」的小签：点了替换名字，点「×」这个叫法以后不再提。
    private func renameChip(_ suggestion: SubscriptionIconCatalog.Suggestion) -> some View {
        HStack(spacing: 2) {
            Button {
                name = suggestion.name
                pickedSuggestionName = suggestion.name
                AppHaptics.play(.selection)
            } label: {
                HStack(spacing: 8) {
                    SubscriptionServiceIcon(iconURL: suggestion.service.iconURL, size: 22) {
                        categorySymbol(suggestion.service.category ?? .other, size: 22, font: .caption2.weight(.medium))
                    }
                    .frame(width: 22, height: 22)
                    Text(AccountLocalization.formatted("subscription.edit.name.rename", value: suggestion.name, locale: locale))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                }
                .padding(.leading, 8)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("subscription-edit-rename")
            Button {
                SubscriptionIconCatalog.shared.dismissRename(for: name)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 32, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(text("subscription.edit.name.rename.dismiss"))
            .accessibilityIdentifier("subscription-edit-rename-dismiss")
        }
        .font(.subheadline)
        .buttonStyle(.plain)
        .background {
            HandDrawnBox(cornerRadius: 18, seed: 640)
                .stroke(Color.primary.opacity(0.35), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
        }
    }

    /// 分类图形：图标垫一块淡淡的墨色，和列表里没有 App 图标时的样子一致。
    private func categorySymbol(_ category: UserSubscriptionCategory, size: CGFloat, font: Font) -> some View {
        Image(systemName: category.symbolName)
            .font(font)
            .foregroundStyle(.tint)
            .frame(width: size, height: size)
            .background {
                HandDrawnBlob(seed: category.rawValue.handDrawnSeed)
                    .fill(Color.accentColor.opacity(0.08))
            }
            .contentTransition(.symbolEffect(.replace))
    }

    /// 票据里的分类一行：点开在固定的几个分类里选；新建时按认出的服务自动选好，选过就不再自动改。
    private var categoryRow: some View {
        HStack(spacing: 12) {
            Text(text("subscription.edit.category"))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Menu {
                Picker(text("subscription.edit.category"), selection: categoryBinding) {
                    ForEach(UserSubscriptionCategory.allCases) { option in
                        Label(text(option.titleKey), systemImage: option.symbolName).tag(option)
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    categorySymbol(category, size: 26, font: .footnote.weight(.medium))
                    Text(text(category.titleKey))
                        .foregroundStyle(Color.primary)
                        .id(category)
                        .transition(.subscriptionInkWriteIn)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(text("subscription.edit.category"))
            .accessibilityValue(text(category.titleKey))
            .accessibilityIdentifier("subscription-edit-category")
        }
        .frame(minHeight: 50)
    }

    /// 用户在菜单里选分类：记下选过，以后不再按服务自动改。
    private var categoryBinding: Binding<UserSubscriptionCategory> {
        Binding(
            get: { category },
            set: { newValue in
                isCategoryTouched = true
                category = newValue
            }
        )
    }

    /// 金额下面一行小字：年付写每月约多少，其他周期（周付、月付、每两年……）写一年约多少；金额没填时不显示。
    @ViewBuilder
    private var costHint: some View {
        if let costHintText {
            Text(costHintText)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .accessibilityIdentifier("subscription-edit-cost-hint")
        }
    }

    /// 年度或每月花费的说明文字，按正在填的币种写。
    private var costHintText: String? {
        guard let amount else { return nil }
        let currencyCode = foreignCurrency?.currencyCode ?? ledgerCurrencyCode
        if frequency == .yearly {
            let monthly = UserSubscriptionSchedule.monthlyAmount(amount, frequency: frequency)
            return AccountLocalization.formatted(
                "subscription.edit.cost.monthly",
                value: monthly.formattedCurrency(locale: locale, currencyCode: currencyCode),
                locale: locale
            )
        }
        let yearly = UserSubscriptionSchedule.yearlyAmount(amount, frequency: frequency)
        return AccountLocalization.formatted(
            "subscription.summary.yearly_line",
            value: yearly.formattedCurrency(locale: locale, currencyCode: currencyCode),
            locale: locale
        )
    }

    /// 订阅名称，居中写在服务图标下面。
    private var nameField: some View {
        TextField(
            text("subscription.edit.name"),
            text: $name,
            prompt: Text(text("subscription.edit.name.placeholder"))
        )
        .font(.system(.title3, design: .serif))
        .multilineTextAlignment(.center)
        .focused($focusedField, equals: .name)
        .submitLabel(.next)
        .onSubmit { focusedField = .amount }
        .frame(minHeight: 44)
        .accessibilityIdentifier("subscription-edit-name")
    }

    /// 每期金额：和记账页一样的大号衬线数字，写在一条手绘横线上。
    private var amountField: some View {
        TextField(
            text("subscription.edit.amount"),
            text: amountBinding,
            prompt: Text(verbatim: "0")
        )
        .font(.system(.largeTitle, design: .serif, weight: .medium))
        .monospacedDigit()
        .keyboardType(.decimalPad)
        .focused($focusedField, equals: .amount)
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.55)
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 56)
        .accessibilityIdentifier("subscription-edit-amount")
        // 离开金额框时算式已经算完，输入框换成结果
        .onChange(of: focusedField) { _, field in
            if field != .amount { amountCalculator.finish() }
        }
    }

    /// 金额框现在显示的文字：正在输入算式时是算式，否则是 `amountText`。
    private var displayedAmountText: String {
        amountCalculator.expression.map {
            AmountExpression.localizedText($0, decimalSeparator: locale.decimalSeparator ?? ".")
        } ?? amountText
    }

    /// 金额框的输入：带运算符时按算式处理，结果实时写进 `amountText`。
    ///
    /// 只接受不超过币种小数位的非负数字，其余输入忽略；没有小数的币种遇到旧金额的小数点时丢掉小数部分，
    /// 旧金额才能一位位删掉。文字没变时什么都不做，光是点进输入框不会改掉旧金额的小数。
    private var amountBinding: Binding<String> {
        let decimalSeparator = locale.decimalSeparator ?? "."
        return Binding(
            get: { displayedAmountText },
            set: { input in
                guard input != displayedAmountText,
                      let received = amountCalculator.receive(
                          input, decimalSeparator: decimalSeparator, fractionDigits: amountFractionDigits
                      ),
                      let normalized = AccountAmountParser.normalizedLiveAmountText(
                          received, decimalSeparator: ".", fractionDigits: amountFractionDigits
                      )
                else { return }
                amountText = AmountExpression.localizedText(normalized, decimalSeparator: decimalSeparator)
            }
        )
    }

    /// 金额下面的币种按钮和折算说明，和记账页同一套。
    private var currencyControls: some View {
        EntryCurrencyControls(
            mainCurrencyCode: ledgerCurrencyCode,
            selection: foreignCurrency,
            amount: amount,
            identifierPrefix: "subscription-edit",
            onWillPresent: { focusedField = nil },
            onNeedsAmount: { focusedField = .amount },
            onSelectCurrency: { selection in
                foreignCurrency = selection
                // 换成没有小数的币种时去掉已填价格的小数
                let digits = BookkeepingCurrency.inputFractionDigits(for: selection?.currencyCode ?? ledgerCurrencyCode)
                if digits == 0, let amount {
                    amountText = Self.amountText(ForeignAmount.rounded(amount, fractionDigits: 0), locale: locale)
                }
            },
            onUpdateRate: { rate in
                foreignCurrency?.rate = rate
            }
        )
        // 选了外币但当时本机没汇率时，取到汇率后自动补上
        .task(id: ExchangeRateStore.shared.table?.fetchedAt) {
            guard let selection = foreignCurrency, selection.rate == nil,
                  let rate = ExchangeRateStore.shared.rate(from: selection.currencyCode, to: ledgerCurrencyCode)
            else { return }
            foreignCurrency?.rate = rate
        }
    }

    /// 金额下面手写的扣费周期：常用的四种直接摆出来，每两个月、每半年这些收在最后的「更多」里；
    /// 选了其中一种时「更多」换成它的名字。放不下（如英文、大字号）时换成下拉菜单，「更多」是里面的子菜单。
    private var frequencyChoice: some View {
        ViewThatFits(in: .horizontal) {
            LedgerSwitch(
                label: text("subscription.edit.frequency"),
                selection: cycleChoice,
                options: cycleOptions,
                size: .compact
            )
            Menu {
                Picker(text("subscription.edit.frequency"), selection: $frequency) {
                    ForEach(commonFrequencyOptions) { option in
                        Text(text(option.titleKey)).tag(option)
                    }
                }
                Menu(text("subscription.edit.frequency.more")) {
                    Picker(text("subscription.edit.frequency"), selection: $frequency) {
                        ForEach(UserSubscriptionSchedule.moreCycles) { option in
                            Text(text(option.titleKey)).tag(option)
                        }
                    }
                }
                .accessibilityIdentifier("subscription-edit-frequency-more")
            } label: {
                menuLabel(text(frequency.titleKey))
                    .frame(minHeight: 44)
            }
            .accessibilityLabel(text("subscription.edit.frequency"))
            .accessibilityValue(text(frequency.titleKey))
            .accessibilityIdentifier("subscription-edit-frequency")
        }
        .frame(maxWidth: .infinity)
        .confirmationDialog(
            text("subscription.edit.frequency"),
            isPresented: $isMoreCyclesPresented,
            titleVisibility: .visible
        ) {
            ForEach(UserSubscriptionSchedule.moreCycles) { option in
                Button(text(option.titleKey)) {
                    frequency = option
                }
                .accessibilityIdentifier("subscription-edit-frequency-\(option.rawValue)")
            }
            Button(text("common.cancel"), role: .cancel) {}
        }
    }

    /// 周期一栏的选项：常用的一种，或「更多」（弹出其余周期）。
    private enum CycleChoice: Hashable {
        /// 直接摆出来的一种周期。
        case cycle(RecurringFrequency)

        /// 「更多」：每两个月、每半年、每两年、每三年。
        case more
    }

    /// 周期一栏的几个词：常用的四种，最后是「更多」；选了「更多」里的一种时写它的名字。
    private var cycleOptions: [LedgerSwitch<CycleChoice>.Option] {
        var options = commonFrequencyOptions.map { option in
            LedgerSwitch<CycleChoice>.Option(
                value: .cycle(option),
                title: text(option.titleKey),
                identifier: "subscription-edit-frequency-\(option.rawValue)"
            )
        }
        let moreTitle = UserSubscriptionSchedule.moreCycles.contains(frequency)
            ? text(frequency.titleKey)
            : text("subscription.edit.frequency.more")
        options.append(
            LedgerSwitch<CycleChoice>.Option(
                value: .more,
                title: moreTitle,
                identifier: "subscription-edit-frequency-more"
            )
        )
        return options
    }

    /// 直接摆出来的周期：常用的四种；同步来的其他频率（例如每两周）也放进去，保存前不会被悄悄改掉。
    private var commonFrequencyOptions: [RecurringFrequency] {
        UserSubscriptionSchedule.cycles.contains(frequency)
            ? UserSubscriptionSchedule.commonCycles
            : UserSubscriptionSchedule.commonCycles + [frequency]
    }

    /// 周期一栏选中的是哪一项：收在「更多」里的周期算「更多」。点「更多」不直接改周期，先弹出其余周期让用户挑。
    private var cycleChoice: Binding<CycleChoice> {
        Binding(
            get: {
                UserSubscriptionSchedule.moreCycles.contains(frequency) ? .more : .cycle(frequency)
            },
            set: { choice in
                switch choice {
                case let .cycle(option):
                    frequency = option
                case .more:
                    focusedField = nil
                    isMoreCyclesPresented = true
                }
            }
        )
    }

    /// 日期一行：订阅中是下次扣费，试用中是试用结束，已取消是还能用到哪天。
    @ViewBuilder
    private var dateRow: some View {
        switch status {
        case .active, .trial:
            DatePicker(selection: $chargeDate, in: today..., displayedComponents: .date) {
                Text(text(status == .trial ? "subscription.edit.trial_end" : "subscription.edit.next_charge"))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 50)
            .accessibilityIdentifier("subscription-edit-charge-date")
        case .cancelled:
            DatePicker(selection: $accessEndDate, displayedComponents: .date) {
                Text(text("subscription.edit.access_end"))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 50)
            .accessibilityIdentifier("subscription-edit-access-end")
        }
    }

    // MARK: - 更多选项

    /// 收起来的选填项：状态、扣费渠道、提醒、自动记账和备注，点开才显示。
    private var moreOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                focusedField = nil
                withAnimation(.snappy(duration: 0.25)) { showsMoreOptions.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(text("subscription.edit.more"))
                    if !showsMoreOptions {
                        // 收起时也写出里面设了什么，不用点开就知道
                        Text(moreOptionsSummary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .transition(.opacity)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: showsMoreOptions ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .padding(.horizontal, 4)
            .accessibilityIdentifier("subscription-edit-more")

            if showsMoreOptions {
                LedgerCard(seed: 132) {
                    statusRow
                    pickerRow(
                        "subscription.edit.channel",
                        selection: $channel,
                        current: text(channel.titleKey),
                        identifier: "subscription-edit-channel"
                    ) {
                        ForEach(UserSubscriptionChannel.allCases) { option in
                            Text(text(option.titleKey)).tag(option)
                        }
                    }
                    if !isNew, channel == .appStore, let url = UserSubscriptionChannel.appStoreManagementURL {
                        Link(destination: url) {
                            Label(text("subscription.edit.manage_app_store"), systemImage: "arrow.up.forward.app")
                                .foregroundStyle(.tint)
                                .ledgerCardRow()
                        }
                        .accessibilityIdentifier("subscription-edit-manage-app-store")
                    }
                    if status != .cancelled {
                        reminderRow
                        // 已经设着的提醒，系统通知后来被关了：保留设置，提示去设置里打开
                        if reminderDaysBefore != nil, !isNotificationAllowed {
                            SystemPermissionOffNotice(
                                message: text("subscription.reminder.notifications_off"),
                                isAllowed: $isNotificationAllowed
                            )
                                .ledgerCardRow()
                                .accessibilityIdentifier("subscription-edit-reminder-notifications-off")
                        }
                    }
                    startDayRow
                    bookkeepingRows
                    LedgerFormRow(title: text("subscription.edit.note")) {
                        TextField(
                            text("subscription.edit.note"),
                            text: $note,
                            prompt: Text(text("common.optional")),
                            axis: .vertical
                        )
                        .lineLimit(1...4)
                        .focused($focusedField, equals: .note)
                        .accessibilityIdentifier("subscription-edit-note")
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))

                if let bookkeepingFooterKey {
                    footnote(text(bookkeepingFooterKey))
                }
            }
        }
    }

    /// 状态：三个词手写并排；放不下时换成下拉菜单。
    private var statusRow: some View {
        LedgerFormRow(title: text("subscription.edit.status")) {
            ViewThatFits(in: .horizontal) {
                LedgerSwitch(
                    label: text("subscription.edit.status"),
                    selection: $status,
                    options: UserSubscriptionStatus.allCases.map { option in
                        LedgerSwitch<UserSubscriptionStatus>.Option(
                            value: option,
                            title: text(option.titleKey),
                            identifier: "subscription-edit-status-\(option.rawValue)"
                        )
                    },
                    size: .compact
                )
                Menu {
                    Picker(text("subscription.edit.status"), selection: $status) {
                        ForEach(UserSubscriptionStatus.allCases) { option in
                            Text(text(option.titleKey)).tag(option)
                        }
                    }
                } label: {
                    menuLabel(text(status.titleKey))
                }
                .accessibilityIdentifier("subscription-edit-status")
            }
        }
    }

    /// 扣费提醒：不提醒、当天、提前 1、3、7 天；菜单最后一项打开两个全局设置（几点提醒、新订阅默认怎么提醒）。
    private var reminderRow: some View {
        LedgerFormRow(title: text("subscription.edit.reminder")) {
            Menu {
                Picker(
                    text("subscription.edit.reminder"),
                    // 用户自己选过的提醒不再算自动设置的，换回别的状态时不撤掉
                    selection: Binding(
                        get: { reminderDaysBefore },
                        set: {
                            isReminderAutoSet = false
                            reminderDaysBefore = $0
                        }
                    )
                ) {
                    Text(text("subscription.reminder.option.none")).tag(Int?.none)
                    ForEach(reminderOptions, id: \.self) { days in
                        Text(reminderTitle(days)).tag(Int?.some(days))
                    }
                }
                Divider()
                Button {
                    focusedField = nil
                    isReminderSettingsPresented = true
                } label: {
                    Label(text("subscription.reminder.settings.entry"), systemImage: "clock")
                }
                .accessibilityIdentifier("subscription-edit-reminder-settings")
            } label: {
                menuLabel(UserSubscriptionDetailPresentation.reminderText(
                    daysBefore: reminderDaysBefore,
                    minutes: reminderMinutes,
                    locale: locale,
                    calendar: calendar
                ))
            }
            .accessibilityIdentifier("subscription-edit-reminder")
        }
    }

    /// 开始订阅的日子：没填时是一个「填一下」，填了是日期和清除按钮。详情页按它算累计已付和订了多久。
    private var startDayRow: some View {
        LedgerFormRow(title: text("subscription.edit.start_day")) {
            if let startDate {
                HStack(spacing: 4) {
                    DatePicker(
                        text("subscription.edit.start_day"),
                        selection: Binding(get: { startDate }, set: { self.startDate = $0 }),
                        in: ...today,
                        displayedComponents: .date
                    )
                    .labelsHidden()
                    .accessibilityIdentifier("subscription-edit-start-day")
                    Button {
                        self.startDate = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                            .frame(width: 32, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(text("subscription.detail.start_day.clear"))
                    .accessibilityIdentifier("subscription-edit-start-day-clear")
                }
            } else {
                Button {
                    focusedField = nil
                    // 先放在下一次扣费往前一个周期，多半就是上一期，用户再滚到真正开始的那天
                    startDate = min(suggestedStartDate, today)
                } label: {
                    Text(text("subscription.edit.start_day.add"))
                        .foregroundStyle(.tint)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("subscription-edit-start-day-add")
            }
        }
    }

    /// 点「填一下」时滚轮先停的日子：下一次扣费往前推一个周期；推不出来就是今天。
    private var suggestedStartDate: Date {
        let chargeDay = TransactionDay.encode(chargeDate, calendar: calendar)
        guard let previous = RecurringSchedule.day(before: chargeDay, frequency: frequency, anchorDay: chargeDay),
              let date = TransactionDay.date(from: previous, calendar: calendar)
        else { return today }
        return date
    }

    /// 自动记账开关；打开后多出记入账户和支出分类两行。
    @ViewBuilder
    private var bookkeepingRows: some View {
        Toggle(isOn: bookkeepingBinding) {
            Text(text("subscription.edit.bookkeeping"))
                .foregroundStyle(.secondary)
        }
        .disabled(isBookkeepingLocked)
        .ledgerCardRow()
        .accessibilityIdentifier("subscription-edit-bookkeeping")
        if isBookkeepingOn, !isBookkeepingLocked {
            // 同一家银行的几张卡名称带卡种，同名的再带尾号，选项才分得清
            let accountNames = Account.displayNames(for: accounts, locale: locale)
            let selectedAccountName = bookkeepingAccounts.first { $0.id == bookkeepingAccountID }
                .flatMap { accountNames[$0.id] }
            pickerRow(
                "subscription.edit.bookkeeping.account",
                selection: $bookkeepingAccountID,
                current: selectedAccountName
                    ?? (bookkeepingAccountID == Account.unlinkedID
                        ? AccountLocalization.string("account.unlinked.name", locale: locale)
                        : text("subscription.edit.choose")),
                identifier: "subscription-edit-bookkeeping-account"
            ) {
                if !isSelectableBookkeepingAccount(bookkeepingAccountID) {
                    Text(text("subscription.edit.choose")).tag(UUID?.none)
                }
                ForEach(bookkeepingAccounts) { account in
                    Text(accountNames[account.id] ?? account.localizedName(locale: locale)).tag(Optional(account.id))
                }
                // 「不关联账户」还没建时补一行，选中后保存订阅时再建
                if !bookkeepingAccounts.contains(where: { $0.id == Account.unlinkedID }) {
                    Text(AccountLocalization.string("account.unlinked.name", locale: locale))
                        .tag(Optional(Account.unlinkedID))
                }
            }
            let items = catalog.items(for: .expense)
            pickerRow(
                "subscription.edit.bookkeeping.category",
                selection: $bookkeepingCategoryKey,
                current: items.first { $0.key == bookkeepingCategoryKey }?.title(locale: locale)
                    ?? text("subscription.edit.choose"),
                identifier: "subscription-edit-bookkeeping-category"
            ) {
                if !items.contains(where: { $0.key == bookkeepingCategoryKey }) {
                    Text(text("subscription.edit.choose")).tag(String?.none)
                }
                ForEach(items, id: \.key) { item in
                    Label(item.title(locale: locale), systemImage: item.symbolName).tag(Optional(item.key))
                }
            }
        }
    }

    /// 「更多选项」收起时的一行摘要：状态 · 扣费渠道 · 提醒（已取消的不写提醒），开了自动记账再写一项。
    private var moreOptionsSummary: String {
        var parts = [text(status.titleKey), text(channel.titleKey)]
        if status != .cancelled {
            parts.append(reminderDaysBefore.map(reminderTitle) ?? text("subscription.reminder.option.none"))
        }
        if isBookkeepingOn, !isBookkeepingLocked {
            parts.append(text("subscription.edit.bookkeeping"))
        }
        return parts.joined(separator: " · ")
    }

    /// 可选的提前天数；同步来的其他天数也放进去。
    private var reminderOptions: [Int] {
        let options = UserSubscriptionReminderOption.daysBefore
        guard let reminderDaysBefore, !options.contains(reminderDaysBefore) else { return options }
        return (options + [reminderDaysBefore]).sorted()
    }

    /// 提醒选项的名称。
    private func reminderTitle(_ days: Int) -> String {
        UserSubscriptionDetailPresentation.reminderOptionTitle(days, locale: locale)
    }

    /// 自动记账的说明：只在打开了自动记账、或者因为已取消而有特别规则时才显示。
    private var bookkeepingFooterKey: String? {
        if isBookkeepingLocked { return "subscription.edit.bookkeeping.cancelled_footer" }
        guard isBookkeepingOn else { return nil }
        if status == .cancelled { return "subscription.edit.bookkeeping.stops_footer" }
        return "subscription.edit.bookkeeping.footer"
    }

    // MARK: - 票据之外

    /// 编辑时页面最下面的删除入口，用账本红的文字，不做成大按钮。
    private var deleteButton: some View {
        Button(role: .destructive) {
            focusedField = nil
            isDeleteConfirmationPresented = true
        } label: {
            Label(text("subscription.edit.delete"), systemImage: "trash")
                .foregroundStyle(Color(.ledgerRed))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("subscription-edit-delete")
    }

    /// 页面底部始终可见的保存按钮；键盘弹出时跟在键盘上方。
    private var submitBar: some View {
        LedgerSubmitButton(title: text("common.save"), isSaving: false) {
            focusedField = nil
            save()
        }
        .disabled(!canSave)
        .accessibilityIdentifier("subscription-edit-save")
        .ledgerBottomBar()
    }

    // MARK: - 小部件

    /// 卡片里"名称 — 下拉菜单"的一行。
    ///
    /// - Parameters:
    ///   - titleKey: 左边项目名的本地化键，也用作菜单标题。
    ///   - selection: 菜单选中的值。
    ///   - current: 右边显示的当前选项名称。
    ///   - identifier: 自动化标识。
    ///   - content: 菜单里的各个选项。
    private func pickerRow<Value: Hashable, Content: View>(
        _ titleKey: String,
        selection: Binding<Value>,
        current: String,
        identifier: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        LedgerFormRow(title: text(titleKey)) {
            Menu {
                Picker(text(titleKey), selection: selection) {
                    content()
                }
            } label: {
                menuLabel(current)
            }
            .accessibilityIdentifier(identifier)
        }
    }

    /// 下拉菜单的外观：墨色的当前选项加一个上下箭头。
    private func menuLabel(_ title: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .foregroundStyle(Color.primary)
            Image(systemName: "chevron.up.chevron.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }

    /// 卡片下方的一段灰色小字说明。
    private func footnote(_ content: String) -> some View {
        Text(content)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    /// 票据里两行之间的手绘细线。
    private func fieldRule(seed: UInt64) -> some View {
        HandDrawnRule(seed: seed)
            .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            .frame(height: 3)
            .accessibilityHidden(true)
    }

    /// 自动记账开关：打开时预选默认记账账户和按订阅分类建议的支出分类。
    private var bookkeepingBinding: Binding<Bool> {
        Binding(
            get: { isBookkeepingOn && !isBookkeepingLocked },
            set: { isOn in
                isBookkeepingOn = isOn
                guard isOn else { return }
                if !isSelectableBookkeepingAccount(bookkeepingAccountID) {
                    let preference = preferences.first { $0.id == BookkeepingPreference.singletonID }
                    let defaultID = BookkeepingPreference.resolvedAccountID(preference: preference, accounts: accounts)
                    bookkeepingAccountID = bookkeepingAccounts.first { $0.id == defaultID }?.id
                        ?? bookkeepingAccounts.first?.id
                        ?? Account.unlinkedID
                }
                if !catalog.items(for: .expense).contains(where: { $0.key == bookkeepingCategoryKey }) {
                    bookkeepingCategoryKey = category.defaultExpenseCategoryKey(in: catalog)
                }
            }
        )
    }

    // MARK: - 认服务

    /// 从候选里挑了一个：换上名字（套餐说法照旧），没选过分类的按服务选好，光标跳到金额。
    private func pick(_ suggestion: SubscriptionIconCatalog.Suggestion) {
        name = suggestion.name
        pickedSuggestionName = suggestion.name
        focusedField = .amount
    }

    /// 用户没自己选过分类时，按名字认出的服务选分类；认不出时回到「其他」。
    private func applySuggestedCategory() {
        guard !isCategoryTouched else { return }
        let suggested = SubscriptionIconCatalog.shared.service(forName: trimmedName)?.category ?? .other
        guard suggested != category else { return }
        withAnimation(.snappy(duration: 0.3)) {
            category = suggested
        }
    }

    /// 到时间了更新本机的图标库名单；没登录、离线模式下不更新，手上有的照常用。
    private func refreshCatalog() async {
        guard let authStore, authStore.isAuthenticated, privacyAgreement?.allowsNetwork ?? true else { return }
        let api = SubscriptionIconAPI(accessToken: { try await authStore.accessTokenForAIService() })
        await SubscriptionIconCatalog.shared.refreshIfNeeded(api: api)
    }

    /// 关掉页面时把「图标不对」告诉服务端：本机记下不再显示这个图标；没登录时只在本机记。
    private func sendWrongIconReport() {
        guard let reportedName = wrongIconName else { return }
        wrongIconName = nil
        let authStore = authStore
        let api = SubscriptionIconAPI(accessToken: {
            guard let authStore else { throw SubscriptionIconAPI.Failure.notSignedIn }
            return try await authStore.accessTokenForAIService()
        })
        Task {
            await SubscriptionIconStore.shared.reportWrongIcon(name: reportedName, api: api)
        }
    }

    // MARK: - 保存

    /// 保存；原来在自动记账、这次关掉了的，先问保留还是删掉那条周期记账。
    private func save() {
        guard canSave else { return }
        if wasLinked, !isBookkeepingOn {
            isUnlinkChoicePresented = true
            return
        }
        commit(deletesRuleWhenUnlinking: false)
    }

    /// 写入订阅；自动记账的这一期是今天的立即记入，然后重排扣费提醒并关闭页面。
    private func commit(deletesRuleWhenUnlinking: Bool) {
        guard let amount = ledgerAmount else { return }
        let todayDay = TransactionDay.encode(.now, calendar: calendar)
        var bookkeeping: UserSubscriptionBookkeeping?
        if isBookkeepingOn, !isBookkeepingLocked,
           let accountID = bookkeepingAccountID,
           let categoryKey = bookkeepingCategoryKey {
            bookkeeping = UserSubscriptionBookkeeping(accountID: accountID, categoryKey: categoryKey)
        }
        let input = UserSubscriptionInput(
            id: seed.id,
            name: name,
            amount: amount,
            foreign: foreignAmount,
            frequency: frequency,
            chargeDay: TransactionDay.encode(chargeDate, calendar: calendar),
            category: category,
            channel: channel,
            status: status,
            accessEndDay: status == .cancelled ? TransactionDay.encode(accessEndDate, calendar: calendar) : nil,
            reminderDaysBefore: status == .cancelled ? nil : reminderDaysBefore,
            note: note,
            bookkeeping: bookkeeping,
            deletesRuleWhenUnlinking: deletesRuleWhenUnlinking,
            startDay: .set(startDate.map { TransactionDay.encode($0, calendar: calendar) }),
            initialPriceHistory: seed.draft?.priceHistory ?? []
        )
        let container = modelContext.container
        do {
            // 选的是还没建的「不关联账户」时先建好，周期记账列表才找得到它；失败时什么都不保存
            if bookkeeping?.accountID == Account.unlinkedID {
                try LocalAccountRepository(container: container).ensureUnlinkedAccount(locale: locale)
            }
            let ruleID = try LocalUserSubscriptionRepository(container: container).save(input, today: todayDay)
            if let ruleID, status != .cancelled {
                let entries = LocalRecurringRuleRepository(container: container).generateDue(ruleID: ruleID, today: todayDay)
                for entry in entries {
                    HomeRecentEntryHighlight.shared.mark(id: entry.id, transactionDay: entry.transactionDay)
                }
            }
            if let code = foreignAmount?.currencyCode {
                ExchangeRateStore.shared.noteUsed(code)
            }
            AppHaptics.play(.success)
            rescheduleReminders(container: container)
            dismiss()
        } catch {
            AppHaptics.play(.error)
            isOperationFailed = true
        }
    }

    /// 删除订阅并关闭页面。
    private func delete(deletesRule: Bool) {
        let container = modelContext.container
        do {
            try LocalUserSubscriptionRepository(container: container).delete(id: seed.id, deletesRule: deletesRule)
            AppHaptics.play(.selection)
            rescheduleReminders(container: container)
            dismiss()
        } catch {
            AppHaptics.play(.error)
            isOperationFailed = true
        }
    }

    /// 页面关掉以后接着重排扣费提醒。
    private func rescheduleReminders(container: ModelContainer) {
        let locale = locale
        let calendar = calendar
        Task {
            await UserSubscriptionReminderScheduler.reschedule(container: container, locale: locale, calendar: calendar)
        }
    }

    /// 按当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }

    /// 已有金额在输入框里的写法：换成当前语言的小数点。
    private static func amountText(_ amount: Decimal, locale: Locale) -> String {
        AmountExpression.amountText(amount).replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }
}

private extension AnyTransition {
    /// 分类名像被写进去一样从左往右出现；换掉的旧字淡出。
    static var subscriptionInkWriteIn: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: SubscriptionInkWriteInModifier(progress: 0),
                identity: SubscriptionInkWriteInModifier(progress: 1)
            ),
            removal: .opacity
        )
    }
}

/// 写字动画的一帧：从左往右露出 `progress` 那么宽。
private struct SubscriptionInkWriteInModifier: ViewModifier {
    /// 露出的比例，0 到 1。
    let progress: CGFloat

    func body(content: Content) -> some View {
        content.mask(alignment: .leading) {
            Rectangle().scaleEffect(x: progress, y: 1, anchor: .leading)
        }
    }
}
