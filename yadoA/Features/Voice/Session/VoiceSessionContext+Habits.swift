import Foundation
import SwiftData

/// 把「记住的习惯」（`BookkeepingHabitStore`）里能用的挑出来，随请求发给 AI，AI 优先照它选分类和账户。
///
/// 习惯都是用户亲手定过的，怎么学、有冲突听谁的在 `BookkeepingHabitStore`，这里只管发哪些。
extension VoiceSessionContext {
    /// 超过上限时留给最近刚定下来的几条：刚改过一次的也要能带上，不会被常用的挤掉。
    static let recentHabitSlots = 10

    /// 要发给 AI 的商家习惯。
    ///
    /// - 分类已删除、不固定的不带分类；「其他」也不带：AI 会把它当成没分出来，本机识别照样用。
    /// - 账户就是默认记账账户的不带：没提账户本来就记到它。停用的、外币的、币种和账本对不上的也不带：
    ///   只说「午饭 20」时照习惯记进外币账户，会把 20 当成外币。
    /// - 分类、账户都没有的整条不带。
    ///
    /// - Parameters:
    ///   - habits: 能照着记的习惯，最近定的在前。
    ///   - context: 读取流水的上下文，超过上限时据此看哪些常用。
    ///   - accounts: 全部账户。
    ///   - categories: 这次发给 AI 的分类；已删除的不在里面。
    ///   - defaultAccountID: 当前有效的默认记账账户。
    ///   - ledgerCurrencyCode: 当前账本币种。
    /// - Returns: 最多 `VoiceSessionLimits.maxNoteHabits` 条。
    static func noteHabits(
        from habits: [BookkeepingHabit],
        in context: ModelContext,
        accounts: [Account],
        categories: [VoiceCategoryOption],
        defaultAccountID: UUID?,
        ledgerCurrencyCode: String
    ) -> [VoiceNoteHabit] {
        let categoryKeysByType = Dictionary(grouping: categories, by: \.type).mapValues { Set($0.map(\.id)) }
        var accountIDs = habitAccountIDs(accounts, ledgerCurrencyCode: ledgerCurrencyCode)
        if let defaultAccountID { accountIDs.remove(defaultAccountID) }

        let usable = habits.compactMap { habit -> (habit: BookkeepingHabit, option: VoiceNoteHabit)? in
            guard case let .merchant(isIncome) = habit.subject else { return nil }
            let type: VoiceEntryType = isIncome ? .income : .expense
            let categoryKey = habit.categoryKey.flatMap { key in
                key != BookkeepingCategoryKey.other && categoryKeysByType[type]?.contains(key) == true ? key : nil
            }
            let accountID = habit.accountID.flatMap { accountIDs.contains($0) ? $0 : nil }
            guard categoryKey != nil || accountID != nil else { return nil }
            return (habit, VoiceNoteHabit(
                note: habit.name, type: type, categoryId: categoryKey, accountId: accountID?.uuidString
            ))
        }
        let limit = VoiceSessionLimits.maxNoteHabits
        guard usable.count > limit else { return usable.map(\.option) }

        // 装不下时先带最近流水里出现得多的，再留几个给刚定下来的
        let counts = recentMerchantCounts(in: context)
        let ranked = usable.enumerated().sorted { lhs, rhs in
            let left = counts[MerchantKey(lhs.element.habit)] ?? 0
            let right = counts[MerchantKey(rhs.element.habit)] ?? 0
            return left != right ? left > right : lhs.offset < rhs.offset
        }
        let frequent = ranked.prefix(limit - recentHabitSlots)
        let frequentOffsets = Set(frequent.map(\.offset))
        let recent = usable.enumerated().filter { !frequentOffsets.contains($0.offset) }.prefix(recentHabitSlots)
        return frequent.map(\.element.option) + recent.map(\.element.option)
    }

    /// 要发给 AI 的付款方式习惯：账户还能记的，最近定的在前。
    ///
    /// 默认记账账户也带：截图里写着「招商银行(9999)」时，不带它 AI 会按名字找到别的卡上去。
    /// 定下以后才新建了它的账户的不带（`BookkeepingHabit.newerAccount`），否则 AI 会照旧的记。
    ///
    /// - Parameters:
    ///   - habits: 能照着记的习惯，最近定的在前。
    ///   - accounts: 全部账户。
    ///   - ledgerCurrencyCode: 当前账本币种。
    ///   - locale: 账户名称的语言，按名称对账户时用。
    /// - Returns: 最多 `VoiceSessionLimits.maxPaymentHabits` 条。
    static func paymentHabits(
        from habits: [BookkeepingHabit],
        accounts: [Account],
        ledgerCurrencyCode: String,
        locale: Locale
    ) -> [VoicePaymentHabit] {
        let accountIDs = habitAccountIDs(accounts, ledgerCurrencyCode: ledgerCurrencyCode)
        let candidates = ScreenshotLocalBookkeeper.candidates(
            from: accounts, currencyCode: ledgerCurrencyCode, locale: locale
        )
        let options = habits.compactMap { habit -> VoicePaymentHabit? in
            // 用户在截图记账的弹窗里选过「不关联账户」的也带上，AI 看整张图时才不会记到别的卡
            guard habit.subject == .paymentMethod, let accountID = habit.accountID,
                  accountIDs.contains(accountID) || accountID == Account.unlinkedID,
                  habit.newerAccount(in: candidates) == nil
            else { return nil }
            return VoicePaymentHabit(method: habit.name, accountId: accountID.uuidString)
        }
        return Array(options.prefix(VoiceSessionLimits.maxPaymentHabits))
    }

    /// 说话、打字记的几笔，哪几项是照习惯定的：这个商家的习惯发给了 AI，AI 选的又和它一样。
    ///
    /// 账户还要是 AI 标了待确认的：用户自己说了账户的不标，那是照说的记，碰巧一样。
    ///
    /// - Parameters:
    ///   - calls: 要执行的操作。
    ///   - sent: 这次发给 AI 的商家习惯。
    ///   - habits: 「记住的习惯」。
    /// - Returns: 按工具调用的 id 取；和习惯没关系的没有。
    static func habitTraces(
        of calls: [VoiceToolCall],
        sent: [VoiceNoteHabit],
        habits: BookkeepingHabitStore?
    ) -> [String: BookkeepingHabitTrace] {
        guard let habits, !sent.isEmpty else { return [:] }
        var traces: [String: BookkeepingHabitTrace] = [:]
        for case let .createTransaction(id, input) in calls {
            guard let habit = habits.habit(forMerchant: input.note, isIncome: input.type == .income),
                  let option = sent.first(where: {
                      $0.type == input.type && BookkeepingHabitName.merchant($0.note)?.key == habit.key
                  })
            else { continue }
            var trace = BookkeepingHabitTrace()
            if option.categoryId == input.categoryId {
                trace.category = .init(habitID: habit.id, value: input.categoryId)
            }
            if input.inferredFields.contains(.account), option.accountId == input.accountId,
               let accountID = UUID(uuidString: input.accountId) {
                trace.account = .init(habitID: habit.id, value: accountID)
            }
            if !trace.isEmpty { traces[id] = trace }
        }
        return traces
    }

    /// 能当习惯带上的账户：能记账、不是外币账户、不是「不关联账户」。
    private static func habitAccountIDs(_ accounts: [Account], ledgerCurrencyCode: String) -> Set<UUID> {
        Set(
            accounts
                .filter {
                    !$0.isUnlinked && !$0.isForeignCurrency
                        && $0.acceptsBookkeepingEntries(ledgerCurrencyCode: ledgerCurrencyCode)
                }
                .map(\.id)
        )
    }

    /// 数次数时认作同一个商家的依据。
    private struct MerchantKey: Hashable {
        /// 整理过的名字，见 `BookkeepingHabitName.merchant(_:)`。
        let key: String

        /// 是不是收入。
        let isIncome: Bool

        init(key: String, isIncome: Bool) {
            self.key = key
            self.isIncome = isIncome
        }

        init(_ habit: BookkeepingHabit) {
            key = habit.key
            isIncome = habit.subject == .merchant(isIncome: true)
        }
    }

    /// 最近的流水里每个商家各出现几次；读取失败时为空，等于只按先后挑。
    private static func recentMerchantCounts(in context: ModelContext) -> [MerchantKey: Int] {
        var descriptor = FetchDescriptor<AccountTransaction>(sortBy: [SortDescriptor(\.savedAt, order: .reverse)])
        descriptor.fetchLimit = recentEntryScanLimit
        var counts: [MerchantKey: Int] = [:]
        for entry in (try? context.fetch(descriptor)) ?? [] {
            let isIncome = entry.transactionType == .income
            guard isIncome || entry.transactionType == .expense,
                  let key = BookkeepingHabitName.merchant(entry.note)?.key
            else { continue }
            counts[MerchantKey(key: key, isIncome: isIncome), default: 0] += 1
        }
        return counts
    }
}
