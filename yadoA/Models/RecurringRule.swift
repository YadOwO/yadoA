import CryptoKit
import Foundation
import SwiftData

/// 周期记账的重复频率；rawValue 持久化并参与同步，只能新增不能改名。
nonisolated enum RecurringFrequency: String, CaseIterable, Identifiable, Sendable {
    /// 每天。
    case daily

    /// 每周同一天。
    case weekly

    /// 每两周同一天。
    case biweekly

    /// 每月同一天；当月没有这一天时取月末。
    case monthly

    /// 每三个月同一天；当月没有这一天时取月末。
    case quarterly

    /// 每年同月同日；平年没有 2 月 29 日时取 2 月 28 日。
    case yearly

    /// 每两个月同一天；当月没有这一天时取月末。订阅的周期，周期记账编辑页不提供。
    case bimonthly

    /// 每半年同一天；当月没有这一天时取月末。订阅的周期，周期记账编辑页不提供。
    case semiannually

    /// 每两年同月同日；当年没有 2 月 29 日时取 2 月 28 日。订阅的周期，周期记账编辑页不提供。
    case biennially

    /// 每三年同月同日；当年没有 2 月 29 日时取 2 月 28 日。订阅的周期，周期记账编辑页不提供。
    case triennially

    /// SwiftUI 选择器使用稳定值作为标识。
    var id: String { rawValue }

    /// 频率名称的本地化键。
    var titleKey: String { "recurring.frequency.\(rawValue)" }

    /// 周期记账编辑页可选的频率。
    ///
    /// 每两个月、每半年、每两年、每三年只给订阅用：订阅自动记账建的规则可能是这几种，
    /// 编辑这样的规则时照原样显示和保存（见 `RecurringRuleEditView`）。
    static let recurringRuleChoices: [RecurringFrequency] = [.daily, .weekly, .biweekly, .monthly, .quarterly, .yearly]

    /// 按月推进的频率每期跨几个月；按天推进的为 `nil`。
    var monthsPerPeriod: Int? {
        switch self {
        case .daily, .weekly, .biweekly: nil
        case .monthly: 1
        case .bimonthly: 2
        case .quarterly: 3
        case .semiannually: 6
        case .yearly: 12
        case .biennially: 24
        case .triennially: 36
        }
    }
}

/// 周期记账的排期计算；只处理 `YYYYMMDD` 整数，不受设备时区影响。
nonisolated enum RecurringSchedule {
    /// 只用来做日期运算的 UTC 公历。
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    /// 计算某一期之后的下一期。
    ///
    /// 按月、按年的日子始终从起始日推算：1 月 31 日起始时依次是 2 月 28 日、3 月 31 日，不会一路停在 28 日。
    ///
    /// - Parameters:
    ///   - day: 当前这一期的 `YYYYMMDD`。
    ///   - frequency: 重复频率。
    ///   - anchorDay: 起始日的 `YYYYMMDD`。
    /// - Returns: 下一期；日期无效时返回 `nil`。
    static func day(after day: Int, frequency: RecurringFrequency, anchorDay: Int) -> Int? {
        if let months = frequency.monthsPerPeriod {
            return adding(months: months, to: day, anchorDay: anchorDay)
        }
        return adding(days: daysPerPeriod(frequency), to: day)
    }

    /// 计算某一期之前的上一期；按月、按年的月末规则与 `day(after:frequency:anchorDay:)` 对称。
    ///
    /// - Parameters:
    ///   - day: 当前这一期的 `YYYYMMDD`。
    ///   - frequency: 重复频率。
    ///   - anchorDay: 起始日的 `YYYYMMDD`。
    /// - Returns: 上一期；日期无效或越过公历起点时返回 `nil`。
    static func day(before day: Int, frequency: RecurringFrequency, anchorDay: Int) -> Int? {
        if let months = frequency.monthsPerPeriod {
            return adding(months: -months, to: day, anchorDay: anchorDay)
        }
        return adding(days: -daysPerPeriod(frequency), to: day)
    }

    /// 按天推进的频率每期隔几天；按月推进的不会用到，返回 0。
    private static func daysPerPeriod(_ frequency: RecurringFrequency) -> Int {
        switch frequency {
        case .daily: 1
        case .weekly: 7
        case .biweekly: 14
        case .monthly, .bimonthly, .quarterly, .semiannually, .yearly, .biennially, .triennially: 0
        }
    }

    /// 从某一期开始往后找，第一个不早于目标日期的一期；恢复暂停的规则时用来跳过暂停期间的日期。
    ///
    /// - Parameters:
    ///   - target: 目标日期的 `YYYYMMDD`。
    ///   - start: 开始查找的一期。
    ///   - frequency: 重复频率。
    ///   - anchorDay: 起始日的 `YYYYMMDD`。
    /// - Returns: 找到的一期；日期无效时返回 `start`。
    static func firstDay(onOrAfter target: Int, from start: Int, frequency: RecurringFrequency, anchorDay: Int) -> Int {
        var current = start
        while current < target {
            guard let next = day(after: current, frequency: frequency, anchorDay: anchorDay), next > current else {
                return current
            }
            current = next
        }
        return current
    }

    /// 按天推进。
    private static func adding(days: Int, to day: Int) -> Int? {
        guard let date = TransactionDay.date(from: day, calendar: calendar),
              let shifted = calendar.date(byAdding: .day, value: days, to: date)
        else { return nil }
        return TransactionDay.encode(shifted, calendar: calendar)
    }

    /// 按月推进，日子取起始日当天，目标月没有这一天时取月末。
    private static func adding(months: Int, to day: Int, anchorDay: Int) -> Int? {
        let monthIndex = day / 10_000 * 12 + (day / 100 % 100 - 1) + months
        guard monthIndex >= 12 else { return nil }
        let year = monthIndex / 12
        let month = monthIndex % 12 + 1
        guard let firstOfMonth = TransactionDay.date(from: year * 10_000 + month * 100 + 1, calendar: calendar),
              let daysInMonth = calendar.range(of: .day, in: .month, for: firstOfMonth)?.count
        else { return nil }
        return year * 10_000 + month * 100 + min(anchorDay % 100, daysInMonth)
    }
}

/// SwiftData 中持久化的周期记账规则：按频率自动生成收支流水。
///
/// 已生成的流水是普通流水，可以单独修改或删除；改动或删除规则都不影响已生成的流水。
/// 规则见 `docs/rules/recurring-bookkeeping-rules.md`。
@Model
final class RecurringRule {
    /// 跨设备保持稳定的规则标识，也是每期流水标识的计算依据。
    @Attribute(.unique) var id: UUID

    /// `BookkeepingEntryType.rawValue` 的持久化值。
    var entryTypeRawValue: String

    /// 记入账户的稳定 UUID；账户不可用时规则暂不生成。
    var accountID: UUID

    /// 收支分类 key（预置 rawValue 或 `custom.<uuid>`）。
    var categoryKey: String

    /// 每期的正数金额，最多两位小数，按主货币（账本币种）记。
    ///
    /// 外币规则里它是按上次的汇率估出来的主货币金额：每期生成时按当时的汇率重算并更新，
    /// 还没升级的旧版 App 收到同步后用它生成流水，金额也大致对。
    var amount: Decimal

    /// 外币规则每期的原币金额；普通规则为 `nil`。
    var originalAmount: Decimal?

    /// 外币规则的原币 ISO 4217 代码；普通规则为 `nil`。
    var originalCurrencyCode: String?

    /// 外币规则上次用的汇率（1 原币折合多少主货币）；本机没有汇率时按它生成。普通规则为 `nil`。
    var exchangeRate: Decimal?

    /// 写入每期流水的可选备注。
    var note: String?

    /// `RecurringFrequency.rawValue` 的持久化值；未知值的规则不生成。
    var frequencyRawValue: String

    /// 排期起始日的 `YYYYMMDD`，决定按月、按年时取哪一天。
    var anchorDay: Int

    /// 下一期要记入的 `YYYYMMDD`。
    var nextDueDay: Int

    /// 最后一期不能晚于这一天的 `YYYYMMDD`；为空表示一直重复。
    var endDay: Int?

    /// 暂停时间；为空表示正常生成。
    var pausedAt: Date?

    /// 规则创建时间。
    var createdAt: Date

    /// 用户最近一次修改规则的时间；自动生成推进排期时不变。
    var updatedAt: Date

    /// 已知持久化值对应的收支方向；未知值返回 `nil`。
    var entryType: BookkeepingEntryType? {
        BookkeepingEntryType(rawValue: entryTypeRawValue)
    }

    /// 已知持久化值对应的重复频率；未知值返回 `nil`。
    var frequency: RecurringFrequency? {
        RecurringFrequency(rawValue: frequencyRawValue)
    }

    /// 外币规则的原币信息；三个字段不全或不合法时为 `nil`，按普通规则处理。
    var foreignAmount: ForeignAmount? {
        ForeignAmount(amount: originalAmount, currencyCode: originalCurrencyCode, rate: exchangeRate)
    }

    /// 写入或清空原币信息。
    ///
    /// - Parameter foreign: 原币信息，`nil` 表示普通的主货币规则。
    func setForeignAmount(_ foreign: ForeignAmount?) {
        originalAmount = foreign?.amount
        originalCurrencyCode = foreign?.currencyCode
        exchangeRate = foreign?.rate
    }

    /// 是否已经过了结束日期，不会再生成。
    var isFinished: Bool {
        endDay.map { nextDueDay > $0 } ?? false
    }

    /// 直接构造已完成校验的持久化规则。
    init(
        id: UUID,
        entryTypeRawValue: String,
        accountID: UUID,
        categoryKey: String,
        amount: Decimal,
        note: String?,
        frequencyRawValue: String,
        anchorDay: Int,
        nextDueDay: Int,
        endDay: Int?,
        pausedAt: Date?,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.entryTypeRawValue = entryTypeRawValue
        self.accountID = accountID
        self.categoryKey = categoryKey
        self.amount = amount
        self.note = note
        self.frequencyRawValue = frequencyRawValue
        self.anchorDay = anchorDay
        self.nextDueDay = nextDueDay
        self.endDay = endDay
        self.pausedAt = pausedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 用已校验的值覆盖除稳定标识外的全部持久化字段；恢复备份和应用同步记录时使用。
    func overwrite(with other: RecurringRule) {
        entryTypeRawValue = other.entryTypeRawValue
        accountID = other.accountID
        categoryKey = other.categoryKey
        amount = other.amount
        note = other.note
        frequencyRawValue = other.frequencyRawValue
        anchorDay = other.anchorDay
        nextDueDay = other.nextDueDay
        endDay = other.endDay
        pausedAt = other.pausedAt
        createdAt = other.createdAt
        updatedAt = other.updatedAt
        originalAmount = other.originalAmount
        originalCurrencyCode = other.originalCurrencyCode
        exchangeRate = other.exchangeRate
    }

    /// 计算某条规则某一期流水的标识。
    ///
    /// 同一条规则的同一期在任何设备上都得到同一个 UUID，所以两台设备离线时各自生成，同步后也只算一笔。
    ///
    /// - Parameters:
    ///   - ruleID: 规则 UUID。
    ///   - day: 这一期的 `YYYYMMDD`。
    /// - Returns: 这一期流水的 UUID。
    static func occurrenceID(ruleID: UUID, day: Int) -> UUID {
        let digest = SHA256.hash(data: Data("recurring:\(ruleID.uuidString.lowercased()):\(day)".utf8))
        var bytes = Array(digest.prefix(16))
        // 按 RFC 4122 标记版本 5 和变体，服务端的记录 ID 校验只看格式，这里仍保持合法
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

/// 新建或修改一条周期记账时提交的内容。
struct RecurringRuleInput: Equatable, Sendable {
    /// 规则 UUID；已存在时修改，否则新建。
    let id: UUID

    /// 记入账户的 UUID。
    let accountID: UUID

    /// 收支方向。
    let entryType: BookkeepingEntryType

    /// 收支分类 key。
    let categoryKey: String

    /// 每期金额，按主货币（账本币种）记；外币规则是按汇率折算后的金额。
    let amount: Decimal

    /// 外币规则的原币金额、币种和汇率；普通规则为 `nil`。
    let foreign: ForeignAmount?

    /// 可选备注，空白会被清理。
    let note: String

    /// 重复频率。
    let frequency: RecurringFrequency

    /// 下一期的 `YYYYMMDD`。
    let nextDueDay: Int

    /// 结束日期的 `YYYYMMDD`；为空表示一直重复。
    let endDay: Int?

    /// 由记账表单的草稿和周期选项组成提交内容。
    ///
    /// - Parameters:
    ///   - draft: 记账表单的草稿，`transactionDay` 表示下一期，`id` 表示规则。
    ///   - frequency: 重复频率。
    ///   - endDay: 结束日期。
    ///   - mainCurrencyCode: 主货币代码；草稿选了外币时按它折算每期金额。
    /// - Returns: 提交内容；草稿缺少账户或金额、外币缺汇率时为 `nil`。
    init?(draft: DiningExpenseDraft, frequency: RecurringFrequency, endDay: Int?, mainCurrencyCode: String) {
        guard let accountID = draft.accountID,
              let amount = draft.ledgerAmount(mainCurrencyCode: mainCurrencyCode)
        else { return nil }
        self.init(
            id: draft.id,
            accountID: accountID,
            entryType: draft.entryType,
            categoryKey: draft.categoryKey,
            amount: amount,
            foreign: draft.foreignAmount,
            note: draft.note,
            frequency: frequency,
            nextDueDay: draft.transactionDay,
            endDay: endDay
        )
    }

    /// 成员逐一初始化。
    init(
        id: UUID,
        accountID: UUID,
        entryType: BookkeepingEntryType,
        categoryKey: String,
        amount: Decimal,
        foreign: ForeignAmount? = nil,
        note: String,
        frequency: RecurringFrequency,
        nextDueDay: Int,
        endDay: Int?
    ) {
        self.id = id
        self.accountID = accountID
        self.entryType = entryType
        self.categoryKey = categoryKey
        self.amount = amount
        self.foreign = foreign
        self.note = note
        self.frequency = frequency
        self.nextDueDay = nextDueDay
        self.endDay = endDay
    }
}

/// 修改一条周期记账时要改的内容；`nil` 表示不改。
///
/// 语音会话按字段下发修改，仓库按「恢复 → 改内容 → 暂停」的顺序在同一次保存里执行。
struct RecurringRuleChange: Equatable, Sendable {
    /// 可以清空的字段（备注、结束日期）的修改方式。
    enum Clearable<Value: Equatable & Sendable>: Equatable, Sendable {
        /// 改为新值。
        case set(Value)

        /// 清空：备注置空，结束日期改为一直重复。
        case clear
    }

    /// 新的收支方向；改方向时必须同时给出匹配的分类。
    var entryType: BookkeepingEntryType?

    /// 新的分类 key。
    var categoryKey: String?

    /// 新的记入账户。
    var accountID: UUID?

    /// 新的每期金额，按改完后的币种填：外币规则是原币金额，普通规则是主货币金额。
    var amount: Decimal?

    /// 币种的修改方式：改成某种外币（必须带汇率），或改回主货币；`nil` 表示币种不变。
    /// 只改币种不改金额时，原来的数字按新币种理解（「其实是 20 美元」）。
    var foreignCurrency: Clearable<ForeignCurrencySelection>?

    /// 备注的修改方式。
    var note: Clearable<String>?

    /// 新的重复频率；改了频率时下一期成为新的起始日。
    var frequency: RecurringFrequency?

    /// 新的下一期 `YYYYMMDD`；改了下一期时它成为新的起始日。
    var nextDueDay: Int?

    /// 结束日期的修改方式。
    var endDay: Clearable<Int>?

    /// `true` 暂停，`false` 恢复。
    var isPaused: Bool?

    /// 是否改了规则内容（暂停、恢复以外的字段）。
    var changesContent: Bool {
        entryType != nil || categoryKey != nil || accountID != nil || amount != nil || foreignCurrency != nil
            || note != nil || frequency != nil || nextDueDay != nil || endDay != nil
    }

    /// 是否什么都没改。
    var isEmpty: Bool {
        !changesContent && isPaused == nil
    }
}

/// 周期记账规则全部持久化字段的值类型快照，撤销语音会话对规则的修改或删除时按它原样还原。
struct RecurringRuleSnapshot: Equatable, Sendable {
    /// 规则稳定 UUID。
    let id: UUID

    /// 收支方向的持久化值。
    let entryTypeRawValue: String

    /// 记入账户。
    let accountID: UUID

    /// 分类 key。
    let categoryKey: String

    /// 每期金额。
    let amount: Decimal

    /// 备注。
    let note: String?

    /// 重复频率的持久化值。
    let frequencyRawValue: String

    /// 排期起始日。
    let anchorDay: Int

    /// 下一期。
    let nextDueDay: Int

    /// 结束日期。
    let endDay: Int?

    /// 暂停时间。
    let pausedAt: Date?

    /// 创建时间。
    let createdAt: Date

    /// 最近一次修改时间。
    let updatedAt: Date

    /// 外币规则的原币金额；普通规则为 `nil`。
    let originalAmount: Decimal?

    /// 外币规则的原币代码；普通规则为 `nil`。
    let originalCurrencyCode: String?

    /// 外币规则上次用的汇率；普通规则为 `nil`。
    let exchangeRate: Decimal?

    /// 拷贝规则当前的全部字段。
    init(rule: RecurringRule) {
        id = rule.id
        entryTypeRawValue = rule.entryTypeRawValue
        accountID = rule.accountID
        categoryKey = rule.categoryKey
        amount = rule.amount
        note = rule.note
        frequencyRawValue = rule.frequencyRawValue
        anchorDay = rule.anchorDay
        nextDueDay = rule.nextDueDay
        endDay = rule.endDay
        pausedAt = rule.pausedAt
        createdAt = rule.createdAt
        updatedAt = rule.updatedAt
        originalAmount = rule.originalAmount
        originalCurrencyCode = rule.originalCurrencyCode
        exchangeRate = rule.exchangeRate
    }

    /// 按快照生成尚未插入 context 的规则。
    func makeRule() -> RecurringRule {
        let rule = RecurringRule(
            id: id, entryTypeRawValue: entryTypeRawValue, accountID: accountID, categoryKey: categoryKey,
            amount: amount, note: note, frequencyRawValue: frequencyRawValue, anchorDay: anchorDay,
            nextDueDay: nextDueDay, endDay: endDay, pausedAt: pausedAt, createdAt: createdAt, updatedAt: updatedAt
        )
        rule.originalAmount = originalAmount
        rule.originalCurrencyCode = originalCurrencyCode
        rule.exchangeRate = exchangeRate
        return rule
    }
}

/// 撤销语音会话中一次周期记账改动的反向变更。
enum RecurringRuleRevert: Equatable, Sendable {
    /// 删除新建的规则；它当场记入的流水由各自的撤销删除。
    case remove(ruleID: UUID)

    /// 把修改、暂停或恢复过的规则还原为快照；规则期间已被删除时失败。
    case restore(RecurringRuleSnapshot)

    /// 按快照插回被删除的规则。
    case reinsert(RecurringRuleSnapshot)
}
