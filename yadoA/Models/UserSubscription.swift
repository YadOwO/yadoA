import Foundation
import SwiftData

/// 订阅的固定分类；rawValue 持久化并参与同步，只能新增不能改名。
///
/// 分类不让用户改：订阅页的饼图按它分块，分类少而固定才看得清。
enum UserSubscriptionCategory: String, CaseIterable, Identifiable, Sendable {
    /// 影音：视频、音乐、播客等。
    case media

    /// AI 服务。
    case ai

    /// 软件工具。
    case software

    /// 云存储。
    case cloud

    /// 生活会员：外卖、出行、购物会员等。
    case membership

    /// 其他。
    case other

    /// SwiftUI 选择器使用稳定值作为标识。
    var id: String { rawValue }

    /// 分类名称的本地化键。
    var titleKey: String { "subscription.category.\(rawValue)" }

    /// 分类图标。
    var symbolName: String {
        switch self {
        case .media: "play.rectangle"
        case .ai: "sparkles"
        case .software: "wrench.and.screwdriver"
        case .cloud: "icloud"
        case .membership: "ticket"
        case .other: "square.grid.2x2"
        }
    }

    /// 打开自动记账时建议的支出分类；预置分类被删掉时用 `defaultExpenseCategoryKey(in:)` 换成默认分类。
    var suggestedExpenseCategoryKey: String {
        switch self {
        case .media, .membership: ExpenseCategory.entertainment.rawValue
        case .ai, .software, .cloud, .other: BookkeepingCategoryKey.other
        }
    }

    /// 打开自动记账时预选的支出分类：编辑页和语音共用。
    ///
    /// - Parameter catalog: 当前分类目录。
    /// - Returns: 建议的分类还在目录里时用它，否则用目录的默认支出分类。
    func defaultExpenseCategoryKey(in catalog: BookkeepingCategoryCatalog) -> String {
        let suggested = suggestedExpenseCategoryKey
        return catalog.items(for: .expense).contains { $0.key == suggested }
            ? suggested
            : catalog.defaultKey(for: .expense)
    }
}

/// 订阅从哪里扣费；rawValue 持久化并参与同步，只能新增不能改名。
///
/// 用户想取消订阅时，一看就知道去哪里退。
enum UserSubscriptionChannel: String, CaseIterable, Identifiable, Sendable {
    /// App Store，可以跳到系统的订阅管理页。
    case appStore

    /// Google Play。
    case googlePlay

    /// 官网绑定的信用卡或借记卡。
    case card

    /// 支付宝。
    case alipay

    /// 微信支付。
    case wechat

    /// 其他。
    case other

    /// SwiftUI 选择器使用稳定值作为标识。
    var id: String { rawValue }

    /// 渠道名称的本地化键。
    var titleKey: String { "subscription.channel.\(rawValue)" }

    /// App Store 的订阅管理页；系统会在 App Store 里打开它。
    static let appStoreManagementURL = URL(string: "https://apps.apple.com/account/subscriptions")
}

/// 用户选的订阅状态；rawValue 持久化并参与同步，只能新增不能改名。
nonisolated enum UserSubscriptionStatus: String, CaseIterable, Identifiable, Sendable {
    /// 订阅中，按周期扣费。
    case active

    /// 试用中：试用结束那天开始扣费，`anchorDay` 就是试用结束日。
    case trial

    /// 已取消，不再扣费；`accessEndDay` 是还能用到的那天。
    case cancelled

    /// SwiftUI 选择器使用稳定值作为标识。
    var id: String { rawValue }

    /// 状态名称的本地化键。
    var titleKey: String { "subscription.status.\(rawValue)" }
}

/// 订阅在某一天的实际状态：试用过了结束日就按订阅中算，取消后过了可用日期就算到期。
enum UserSubscriptionPhase: Equatable, Sendable {
    /// 订阅中，下一次扣费在这一天。
    case active(nextChargeDay: Int)

    /// 试用中，这一天试用结束并开始扣费。
    case trial(endDay: Int)

    /// 已取消，还能用到这一天；为 `nil` 表示没填。
    case cancelled(accessEndDay: Int?)

    /// 已取消，并且过了可用日期。
    case expired

    /// 频率或状态是不认识的值（新版本同步来的），只展示不计算。
    case unknown

    /// 是否在扣费：只有订阅中的才算进每月合计和饼图。
    var isCharging: Bool {
        if case .active = self { return true }
        return false
    }

    /// 下一次扣费的日子；试用中是试用结束日，已取消和到期的没有。
    var upcomingChargeDay: Int? {
        switch self {
        case let .active(day): day
        case let .trial(day): day
        case .cancelled, .expired, .unknown: nil
        }
    }
}

/// 订阅的排期和金额折算；日期只处理 `YYYYMMDD` 整数，排期规则与周期记账一致。
nonisolated enum UserSubscriptionSchedule {
    /// 编辑页直接摆出来的常用周期。
    static let commonCycles: [RecurringFrequency] = [.weekly, .monthly, .quarterly, .yearly]

    /// 收在编辑页「更多」里的周期：每两个月、每半年、每两年、每三年。
    ///
    /// 旧版本不认识这几个值：同步、备份过去的只展示不计算（见 `UserSubscription.isFromNewerVersion`），
    /// 语音里只对声明了 `subscription_cycles` 的客户端开放。
    static let moreCycles: [RecurringFrequency] = [.bimonthly, .semiannually, .biennially, .triennially]

    /// 订阅可选的全部扣费周期；同步来的其他频率照样能算。
    static let cycles: [RecurringFrequency] = commonCycles + moreCycles

    /// 不早于某天的第一次扣费。
    ///
    /// 按月、按年的日子从 `anchorDay` 推算，当月没有这一天时取月末，与周期记账相同。
    ///
    /// - Parameters:
    ///   - today: 起算日的 `YYYYMMDD`。
    ///   - anchorDay: 排期起始的扣费日。
    ///   - frequency: 扣费周期。
    /// - Returns: 扣费日；起始日晚于 `today` 时就是起始日。
    static func nextChargeDay(onOrAfter today: Int, anchorDay: Int, frequency: RecurringFrequency) -> Int {
        RecurringSchedule.firstDay(onOrAfter: today, from: anchorDay, frequency: frequency, anchorDay: anchorDay)
    }

    /// 从某次扣费开始往后的几次扣费，供扣费提醒使用。
    ///
    /// - Parameters:
    ///   - first: 第一次扣费的 `YYYYMMDD`，包含在结果里。
    ///   - count: 最多几次。
    ///   - anchorDay: 排期起始的扣费日。
    ///   - frequency: 扣费周期。
    /// - Returns: 按时间排列的扣费日。
    static func chargeDays(from first: Int, count: Int, anchorDay: Int, frequency: RecurringFrequency) -> [Int] {
        var days: [Int] = []
        var current = first
        while days.count < count {
            days.append(current)
            guard let next = RecurringSchedule.day(after: current, frequency: frequency, anchorDay: anchorDay),
                  next > current
            else { break }
            current = next
        }
        return days
    }

    /// 把每期金额折算成一年的花费；周按 52 周、两周按 26 期、天按 365 天算，两年、三年的按年平摊。
    ///
    /// - Parameters:
    ///   - amount: 每期金额。
    ///   - frequency: 扣费周期。
    /// - Returns: 一年的花费，不取整，展示时再按币种格式化。
    static func yearlyAmount(_ amount: Decimal, frequency: RecurringFrequency) -> Decimal {
        switch frequency {
        case .daily: amount * 365
        case .weekly: amount * 52
        case .biweekly: amount * 26
        case .monthly: amount * 12
        case .bimonthly: amount * 6
        case .quarterly: amount * 4
        case .semiannually: amount * 2
        case .yearly: amount
        case .biennially: amount / 2
        case .triennially: amount / 3
        }
    }

    /// 把每期金额折算成平均每月的花费：一年的花费除以 12，年付的也摊到每个月。
    ///
    /// - Parameters:
    ///   - amount: 每期金额。
    ///   - frequency: 扣费周期。
    /// - Returns: 平均每月的花费，不取整，展示时再按币种格式化。
    static func monthlyAmount(_ amount: Decimal, frequency: RecurringFrequency) -> Decimal {
        yearlyAmount(amount, frequency: frequency) / 12
    }

    /// 改成「已取消」时预填的可用日期：下一次扣费的前一天，也就是已付费周期的最后一天。
    ///
    /// - Parameters:
    ///   - chargeDay: 下一次扣费（试用中是试用结束）的 `YYYYMMDD`。
    ///   - calendar: 日期运算使用的日历。
    /// - Returns: 前一天；日期无效时原样返回。
    static func defaultAccessEndDay(beforeChargeDay chargeDay: Int, calendar: Calendar) -> Int {
        guard let date = TransactionDay.date(from: chargeDay, calendar: calendar),
              let previous = calendar.date(byAdding: .day, value: -1, to: date)
        else { return chargeDay }
        return TransactionDay.encode(previous, calendar: calendar)
    }

    /// 计算某个自然月内所有的实际扣费日（按日期升序）。
    ///
    /// - 试用中（`status == .trial`）：`anchorDay` 是试用结束即首次扣费日，在此之前没有扣费；只算不早于 `anchorDay` 的各期。
    /// - 订阅中（`status == .active`）：表单填的是「下次扣费日」，当用户在本月某次扣费已过之后才录入（例如 12 月 8 日录入每月 1 日扣费、下次扣费填 1 月 1 日），
    ///   除从 `anchorDay` 往后推算外，还会按同一周期往回推算严格早于 `today` 的已发生扣费日，让当月已扣与月历回看保持准确；`today ..< anchorDay` 之间不会补出扣费。
    /// - 已取消（`status == .cancelled`）：不再扣费，返回空数组。
    ///
    /// - Parameters:
    ///   - year: 公历年份。
    ///   - month: 公历月份（1...12）。
    ///   - anchorDay: 排期起始扣费日 `YYYYMMDD`。
    ///   - frequency: 扣费周期。
    ///   - status: 订阅状态。
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - trialEndDay: 试用结束日 `YYYYMMDD`；这天之前是试用期，不算扣费；没试用过为空。
    /// - Returns: 落在该自然月内的全部扣费日 `YYYYMMDD`，升序且不重复。
    static func chargeDaysInMonth(
        year: Int,
        month: Int,
        anchorDay: Int,
        frequency: RecurringFrequency,
        status: UserSubscriptionStatus,
        today: Int,
        trialEndDay: Int? = nil
    ) -> [Int] {
        guard year >= 1, (1...12).contains(month), status != .cancelled else { return [] }
        // 试用结束日之前是试用期，不算扣费；无效的试用结束日当作没有
        let trialBound = trialEndDay.flatMap { TransactionDay.isValid($0) ? $0 : nil }
        let monthStart = year * 10_000 + month * 100 + 1
        let monthEnd = year * 10_000 + month * 100 + 31

        var forwardDays: [Int] = []
        var current = RecurringSchedule.firstDay(
            onOrAfter: monthStart,
            from: anchorDay,
            frequency: frequency,
            anchorDay: anchorDay
        )
        while current <= monthEnd {
            if current >= monthStart, current >= (trialBound ?? Int.min) {
                forwardDays.append(current)
            }
            guard let next = RecurringSchedule.day(after: current, frequency: frequency, anchorDay: anchorDay),
                  next > current
            else { break }
            current = next
        }

        guard status == .active, monthStart < min(anchorDay, today) else {
            return forwardDays
        }

        var backwardDays: [Int] = []
        var cursor = anchorDay
        while let previous = RecurringSchedule.day(before: cursor, frequency: frequency, anchorDay: anchorDay),
              previous < cursor,
              previous >= monthStart {
            if previous <= monthEnd, previous < today, previous >= (trialBound ?? Int.min) {
                backwardDays.append(previous)
            }
            cursor = previous
        }
        return backwardDays.reversed() + forwardDays
    }

    /// 数排期往前、往后推算时最多走几步，防止异常数据（例如很早以前的每周订阅）算太久。
    private static let maxScheduleSteps = 10_000

    /// 某天之后（不含这一天）到某天为止（含这一天）按排期会扣几次；算「取消后已省下」用。
    ///
    /// 排期起始日可能晚于开始那天（例如取消时把能用到的日子往前改了），先往回推到开始那天之后的第一期，再往后数。
    ///
    /// - Parameters:
    ///   - startDay: 从这一天之后算起，这一天本身不算。
    ///   - endDay: 算到这一天，含这一天。
    ///   - anchorDay: 排期起始的扣费日。
    ///   - frequency: 扣费周期。
    /// - Returns: 扣费次数；`endDay` 不晚于 `startDay` 时为 0。
    static func chargeCount(after startDay: Int, through endDay: Int, anchorDay: Int, frequency: RecurringFrequency) -> Int {
        guard endDay > startDay else { return 0 }
        var current = anchorDay
        var steps = 0
        // 起始日晚于开始那天：往回推到开始那天之后的第一期
        while current > startDay, steps < maxScheduleSteps,
              let previous = RecurringSchedule.day(before: current, frequency: frequency, anchorDay: anchorDay),
              previous < current, previous > startDay {
            current = previous
            steps += 1
        }
        // 起始日不晚于开始那天：往后推到开始那天之后的第一期
        while current <= startDay {
            guard steps < maxScheduleSteps,
                  let next = RecurringSchedule.day(after: current, frequency: frequency, anchorDay: anchorDay),
                  next > current
            else { return 0 }
            current = next
            steps += 1
        }
        var count = 0
        while current <= endDay, count < maxScheduleSteps {
            count += 1
            guard let next = RecurringSchedule.day(after: current, frequency: frequency, anchorDay: anchorDay),
                  next > current
            else { break }
            current = next
        }
        return count
    }

    /// 两个 `YYYYMMDD` 业务日之间相差的天数（`endDay - startDay`）。
    ///
    /// - Parameters:
    ///   - startDay: 起始业务日。
    ///   - endDay: 目标业务日。
    ///   - calendar: 提供公历规则的日历。
    /// - Returns: 相差天数；任一日期无效时返回 0。
    static func daysBetween(from startDay: Int, to endDay: Int, calendar: Calendar) -> Int {
        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar)
        guard let start = TransactionDay.date(from: startDay, calendar: gregorian),
              let end = TransactionDay.date(from: endDay, calendar: gregorian)
        else { return 0 }
        return gregorian.dateComponents([.day], from: start, to: end).day ?? 0
    }
}

/// 扣费提醒可选的提前天数。
enum UserSubscriptionReminderOption {
    /// 编辑页可选的提前天数：当天（0）、提前 1、3、7 天；不提醒存为 `nil`。
    static let daysBefore: [Int] = [0, 1, 3, 7]

    /// 改成「试用中」时自动设上的提醒提前几天：App Store 的试用要在结束前至少 24 小时取消，提前 2 天；其余提前 1 天。
    ///
    /// - Parameter channel: 扣费渠道。
    /// - Returns: 提前几天。
    static func trialAutoDaysBefore(channel: UserSubscriptionChannel) -> Int {
        channel == .appStore ? 2 : 1
    }

    /// 同步或备份里允许的提前天数范围，比编辑页宽一些，给以后加选项留余地。
    static let validRange = 0 ... 30
}

/// SwiftData 中持久化的一条订阅：记清楚订了什么、多少钱、哪天扣、从哪扣。
///
/// 订阅本身不生成流水；打开「自动记账」时由它创建并管理一条周期记账规则（`recurringRuleID`），
/// 流水由那条规则生成。规则见 `docs/rules/subscription-rules.md`。
@Model
final class UserSubscription {
    /// 跨设备保持稳定的订阅标识。
    @Attribute(.unique) var id: UUID

    /// 订阅名称，例如「ChatGPT Plus」。
    var name: String

    /// 每期的正数金额，按主货币（账本币种）记，最多两位小数。
    ///
    /// 外币订阅里它是按保存时的汇率估出来的主货币金额，只给还没升级的旧版 App 看；
    /// 新版显示原币价格，合计按当天汇率重新折算。
    var amount: Decimal

    /// 外币订阅每期的原币价格；普通订阅为 `nil`。
    var originalAmount: Decimal?

    /// 外币订阅的原币 ISO 4217 代码；普通订阅为 `nil`。
    var originalCurrencyCode: String?

    /// 外币订阅保存时用的汇率（1 原币折合多少主货币）；本机没有汇率时按它折算。普通订阅为 `nil`。
    var exchangeRate: Decimal?

    /// `RecurringFrequency.rawValue` 的持久化值；未知值只展示不计算。
    var frequencyRawValue: String

    /// 排期起始的扣费日 `YYYYMMDD`；试用中时是试用结束日。
    var anchorDay: Int

    /// `UserSubscriptionCategory.rawValue` 的持久化值；未知值按「其他」展示。
    var categoryRawValue: String

    /// `UserSubscriptionChannel.rawValue` 的持久化值；未知值按「其他」展示。
    var channelRawValue: String

    /// `UserSubscriptionStatus.rawValue` 的持久化值。
    var statusRawValue: String

    /// 已取消时还能用到的那天 `YYYYMMDD`；没填或未取消时为空。
    var accessEndDay: Int?

    /// 提前几天提醒扣费；为空表示不提醒。
    var reminderDaysBefore: Int?

    /// 可选备注。
    var note: String?

    /// 自动记账时由订阅管理的周期记账规则；为空表示不自动记账。规则可能已被删掉，读取时要判空。
    var recurringRuleID: UUID?

    /// 从哪天开始订的 `YYYYMMDD`；没填时为空，累计已付按记账以来（`createdAt`）推算。V6 新增。
    var startDay: Int?

    /// 价格变化记录，内容是 `[UserSubscriptionPriceChange]` 的 JSON；没变过价时为空。V6 新增。
    ///
    /// 只存这一列 JSON，不建子表：条数很少，同步、备份时跟着订阅一起走。读写用 `priceHistory`。
    var priceHistoryData: Data?

    /// 试用结束日 `YYYYMMDD`；没试用过时为空。V7 新增。
    ///
    /// 试用中的订阅保存时记下（就是当时的 `anchorDay`），之后改成订阅中或已取消也保留：
    /// 算累计已付时跳过这一天之前的排期，免得把试用期当成推算的扣费。老订阅没有这一项，按原样推算。
    var trialEndDay: Int?

    /// 创建时间。
    var createdAt: Date

    /// 用户最近一次修改的时间。
    var updatedAt: Date

    /// 已知持久化值对应的扣费周期；未知值返回 `nil`。
    var frequency: RecurringFrequency? {
        RecurringFrequency(rawValue: frequencyRawValue)
    }

    /// 外币订阅的原币信息；三个字段不全或不合法时为 `nil`，按普通订阅处理。
    var foreignAmount: ForeignAmount? {
        ForeignAmount(amount: originalAmount, currencyCode: originalCurrencyCode, rate: exchangeRate)
    }

    /// 写入或清空原币信息。
    ///
    /// - Parameter foreign: 原币信息，`nil` 表示普通的主货币订阅。
    func setForeignAmount(_ foreign: ForeignAmount?) {
        originalAmount = foreign?.amount
        originalCurrencyCode = foreign?.currencyCode
        exchangeRate = foreign?.rate
    }

    /// 按今天的汇率折成主货币的每期金额，订阅合计、饼图和语音查询共用。
    ///
    /// 普通订阅就是 `amount`；外币订阅按给的最新汇率折算，查不到时用保存时的汇率；
    /// 原币正好是主货币时（改过账本币种）直接用原币价格。
    ///
    /// - Parameters:
    ///   - mainCurrencyCode: 主货币代码。
    ///   - latestRate: 查最新汇率：传入原币代码，返回 1 原币折合多少主货币。
    /// - Returns: 主货币金额。
    func ledgerAmount(mainCurrencyCode: String, latestRate: (String) -> Decimal?) -> Decimal {
        guard let foreign = foreignAmount else { return amount }
        guard foreign.currencyCode != mainCurrencyCode else { return foreign.amount }
        let rate = latestRate(foreign.currencyCode) ?? foreign.rate
        let converted = ForeignAmount.converting(foreign.amount, rate: rate, into: mainCurrencyCode)
        return converted > 0 ? converted : amount
    }

    /// 已知持久化值对应的状态；未知值返回 `nil`。
    var status: UserSubscriptionStatus? {
        UserSubscriptionStatus(rawValue: statusRawValue)
    }

    /// 分类；未知值按「其他」。
    var category: UserSubscriptionCategory {
        UserSubscriptionCategory(rawValue: categoryRawValue) ?? .other
    }

    /// 扣费渠道；未知值按「其他」。
    var channel: UserSubscriptionChannel {
        UserSubscriptionChannel(rawValue: channelRawValue) ?? .other
    }

    /// 状态、周期、分类或扣费渠道里有这一版不认识的值。
    ///
    /// 这些值来自更新版本，这一版存不回去（保存会把它们改写成已知值），只能展示，不能编辑。
    /// 计算属性，不参与持久化。
    var isFromNewerVersion: Bool {
        status == nil
            || frequency == nil
            || UserSubscriptionCategory(rawValue: categoryRawValue) == nil
            || UserSubscriptionChannel(rawValue: channelRawValue) == nil
    }

    /// 直接构造已完成校验的持久化订阅。
    init(
        id: UUID,
        name: String,
        amount: Decimal,
        frequencyRawValue: String,
        anchorDay: Int,
        categoryRawValue: String,
        channelRawValue: String,
        statusRawValue: String,
        accessEndDay: Int?,
        reminderDaysBefore: Int?,
        note: String?,
        recurringRuleID: UUID?,
        createdAt: Date,
        updatedAt: Date,
        startDay: Int? = nil,
        priceHistoryData: Data? = nil,
        trialEndDay: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.amount = amount
        self.frequencyRawValue = frequencyRawValue
        self.anchorDay = anchorDay
        self.categoryRawValue = categoryRawValue
        self.channelRawValue = channelRawValue
        self.statusRawValue = statusRawValue
        self.accessEndDay = accessEndDay
        self.reminderDaysBefore = reminderDaysBefore
        self.note = note
        self.recurringRuleID = recurringRuleID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.startDay = startDay
        self.priceHistoryData = priceHistoryData
        self.trialEndDay = trialEndDay
    }

    /// 用已校验的值覆盖除稳定标识外的全部持久化字段；恢复备份和应用同步记录时使用。
    func overwrite(with other: UserSubscription) {
        name = other.name
        amount = other.amount
        frequencyRawValue = other.frequencyRawValue
        anchorDay = other.anchorDay
        categoryRawValue = other.categoryRawValue
        channelRawValue = other.channelRawValue
        statusRawValue = other.statusRawValue
        accessEndDay = other.accessEndDay
        reminderDaysBefore = other.reminderDaysBefore
        note = other.note
        recurringRuleID = other.recurringRuleID
        createdAt = other.createdAt
        updatedAt = other.updatedAt
        originalAmount = other.originalAmount
        originalCurrencyCode = other.originalCurrencyCode
        exchangeRate = other.exchangeRate
        startDay = other.startDay
        priceHistoryData = other.priceHistoryData
        trialEndDay = other.trialEndDay
    }

    /// 订阅在某一天的实际状态。
    ///
    /// - Parameter today: 今天的 `YYYYMMDD`。
    /// - Returns: 试用过了结束日按订阅中算；取消后过了可用日期算到期。
    func phase(today: Int) -> UserSubscriptionPhase {
        guard let status, let frequency else { return .unknown }
        switch status {
        case .trial where today < anchorDay:
            return .trial(endDay: anchorDay)
        case .active, .trial:
            return .active(
                nextChargeDay: UserSubscriptionSchedule.nextChargeDay(
                    onOrAfter: today,
                    anchorDay: anchorDay,
                    frequency: frequency
                )
            )
        case .cancelled:
            if let accessEndDay, accessEndDay < today { return .expired }
            return .cancelled(accessEndDay: accessEndDay)
        }
    }

    /// 订阅在某个自然月内的全部实际扣费日；状态或周期未知、已取消时为空。
    ///
    /// - Parameters:
    ///   - year: 公历年份。
    ///   - month: 公历月份（1...12）。
    ///   - today: 今天的 `YYYYMMDD`。
    /// - Returns: 按日期升序排列的 `YYYYMMDD` 数组。
    func chargeDays(inYear year: Int, month: Int, today: Int) -> [Int] {
        guard let status, let frequency else { return [] }
        return UserSubscriptionSchedule.chargeDaysInMonth(
            year: year,
            month: month,
            anchorDay: anchorDay,
            frequency: frequency,
            status: status,
            today: today,
            trialEndDay: trialEndDay
        )
    }
}

/// 自动记账的设置：记到哪个账户、哪个支出分类。
struct UserSubscriptionBookkeeping: Equatable, Sendable {
    /// 记入账户的 UUID。
    let accountID: UUID

    /// 支出分类 key。
    let categoryKey: String
}

/// 新建或修改一条订阅时提交的内容。
struct UserSubscriptionInput: Equatable, Sendable {
    /// 订阅 UUID；已存在时修改，否则新建。
    let id: UUID

    /// 名称，首尾空白会被去掉。
    let name: String

    /// 每期金额，按主货币（账本币种）记；外币订阅是按汇率估出来的主货币金额。
    let amount: Decimal

    /// 外币订阅的原币价格、币种和汇率；普通订阅为 `nil`。
    var foreign: ForeignAmount? = nil

    /// 扣费周期。
    let frequency: RecurringFrequency

    /// 表单上的日期：订阅中是下一次扣费日，试用中是试用结束日；已取消时沿用原值。
    let chargeDay: Int

    /// 分类。
    let category: UserSubscriptionCategory

    /// 扣费渠道。
    let channel: UserSubscriptionChannel

    /// 状态。
    let status: UserSubscriptionStatus

    /// 已取消时还能用到的那天。
    let accessEndDay: Int?

    /// 提前几天提醒扣费；为空表示不提醒。
    let reminderDaysBefore: Int?

    /// 备注，空白会被清理。
    let note: String

    /// 自动记账设置；为空表示不自动记账。
    let bookkeeping: UserSubscriptionBookkeeping?

    /// 关掉自动记账时是否同时删掉原来那条周期记账；`false` 时它留下来变成普通的周期记账。
    let deletesRuleWhenUnlinking: Bool

    /// 开始订阅的日子怎么改：编辑页和从账本加入时给新值（可以清空），AI 修改时沿用原值。
    var startDay: UserSubscriptionOptionalEdit<Int> = .keep

    /// 新建时带上的价格变化，例如账本里找到的「10月3日起从 ¥15 涨到 ¥18」；修改已有订阅时不用，价格变化由仓库自动记。
    var initialPriceHistory: [UserSubscriptionPriceChange] = []
}

/// 订阅里一个选填项这次怎么改：沿用原值，或者换成新值（新值可以是空，表示清掉）。
enum UserSubscriptionOptionalEdit<Value: Equatable & Sendable>: Equatable, Sendable {
    /// 沿用原值；新建时就是空。
    case keep

    /// 换成新值；为 `nil` 表示清掉。
    case set(Value?)

    /// 改完以后的值。
    ///
    /// - Parameter current: 原值；新建时为 `nil`。
    /// - Returns: 沿用时是原值，否则是新值。
    func resolved(current: Value?) -> Value? {
        switch self {
        case .keep: current
        case let .set(value): value
        }
    }
}
