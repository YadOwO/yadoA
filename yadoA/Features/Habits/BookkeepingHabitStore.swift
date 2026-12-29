import Foundation
import Observation

/// 学习时看的一笔流水。
nonisolated struct BookkeepingHabitEntry: Equatable, Sendable {
    /// 流水 ID。
    var transactionID: UUID

    /// 备注，多是商家或用途。
    var note: String?

    /// 是不是收入。
    var isIncome: Bool

    /// 分类 key。
    var categoryKey: String

    /// 账户 ID。
    var accountID: UUID
}

extension BookkeepingHabitEntry {
    /// 从语音改动里的快照取。
    @MainActor
    init(_ snapshot: BookkeepingEntrySnapshot) {
        self.init(
            transactionID: snapshot.id,
            note: snapshot.note,
            isIncome: snapshot.entryType == .income,
            categoryKey: snapshot.categoryKey,
            accountID: snapshot.accountID
        )
    }

    /// 从账本里的流水取；转账、余额调整不是收支，为 nil。
    @MainActor
    init?(transaction: AccountTransaction) {
        guard transaction.transactionType == .expense || transaction.transactionType == .income,
              let categoryKey = transaction.categoryRawValue
        else { return nil }
        self.init(
            transactionID: transaction.id,
            note: transaction.note,
            isIncome: transaction.transactionType == .income,
            categoryKey: categoryKey,
            accountID: transaction.accountID
        )
    }

    /// 从编辑页的草稿取。
    @MainActor
    init(_ draft: DiningExpenseEditDraft) {
        self.init(
            transactionID: draft.id,
            note: draft.note,
            isIncome: draft.entryType == .income,
            categoryKey: draft.entryType == .income ? draft.incomeCategoryKey : draft.expenseCategoryKey,
            accountID: draft.accountID
        )
    }

    /// 从手动记账的草稿取；还没选账户时为 nil。
    @MainActor
    init?(_ draft: DiningExpenseDraft) {
        guard let accountID = draft.accountID else { return nil }
        self.init(
            transactionID: draft.id,
            note: draft.note,
            isIncome: draft.entryType == .income,
            categoryKey: draft.categoryKey,
            accountID: accountID
        )
    }
}

/// 这次学到了什么、作废了什么，用来告诉用户。
nonisolated enum BookkeepingHabitLesson: Equatable, Sendable {
    /// 某个商家以后归哪个分类。
    case category(name: String, isIncome: Bool, categoryKey: String)

    /// 某个商家来回换过几次分类，以后看买了什么再定。
    case varying(name: String)

    /// 某个商家或付款方式以后记到哪个账户。
    case account(name: String, accountID: UUID)

    /// 原来归这个分类的那条作废了，新的还要再选一次才记住。
    case categoryDropped(name: String, isIncome: Bool, categoryKey: String)

    /// 原来记到这个账户的那条作废了，新的还要再选一次才记住。
    case accountDropped(name: String, accountID: UUID)

    /// 是不是只作废了旧的、没记住新的。
    var isDropped: Bool {
        switch self {
        case .categoryDropped, .accountDropped: true
        case .category, .varying, .account: false
        }
    }
}

/// AI 或本机记上的一笔当时是怎么定下来的：用户以后改了它，据此知道该作废哪条习惯、该学哪种付款方式。
nonisolated struct BookkeepingHabitTrace: Codable, Equatable, Sendable {
    /// 照某条习惯定下的一项。
    struct Applied<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
        /// 照的是哪条习惯。
        var habitID: UUID

        /// 当时定成了什么；和流水现在的不一样时，说明已经改过了。
        var value: Value
    }

    /// 用户以后改这笔的账户，记住的是哪种付款方式：截图里写着的，或没写、但照着这个钱包的习惯记的（「微信」）。
    /// 为 nil 时记住的是商家：例如页面上没写付款方式、本来就记在微信账户上的，改成招行卡是微信里绑的卡。
    var method: String?

    /// 截图记的，那一页是哪个钱包的，见 `BookkeepingHabit.Pick.page`；不是截图记的为 nil。
    var page: String?

    /// 是不是转给个人，见 `BookkeepingHabit.isPerson`。
    var isPerson = false

    /// 分类是照习惯定的；不是时为 nil。
    var category: Applied<String>?

    /// 账户是照习惯定的；不是时为 nil。
    var account: Applied<UUID>?

    /// 是不是什么都没有，不用留着。
    var isEmpty: Bool { self == BookkeepingHabitTrace() }
}

/// 「记住的习惯」：用户亲手定过的分类和账户，下次同一个商家、同一种付款方式照着记。
///
/// 怎么学、有冲突听谁的，都在手机上按固定规则来，不经过 AI。语音、打字、截图的 AI 记账发请求时带上，本机识别直接查，
/// 两边用同一份。哪笔是照哪条记的也记着（`BookkeepingHabitTrace`）：用户改了那笔，照的那条马上作废。存在本机偏好设置，不进云同步；清除本机数据时一起删掉。
/// 规则见 `docs/rules/voice-bookkeeping-session-rules.md` 的「记住的习惯」。
@MainActor
@Observable
final class BookkeepingHabitStore {
    /// App 共用的一份；后台截图记账和界面在同一个进程里，用的也是它。
    static let shared = BookkeepingHabitStore()

    /// 偏好设置里的键。
    static let storageKey = "bookkeeping.habits"

    /// 最多记多少条，超过时去掉最久没动过的。
    static let limit = 200

    /// 最多记着最近多少笔是怎么定下来的。
    static let traceLimit = 200

    /// 一笔流水和它当时是怎么定下来的。
    private struct TracedEntry: Codable {
        /// 流水 ID。
        var transactionID: UUID

        /// 旧版本只存了截图里的付款方式。
        var method: String?

        /// 当时是怎么定下来的；旧版本存的没有。
        var trace: BookkeepingHabitTrace?
    }

    /// 存下来的全部内容。
    private struct Stored: Codable {
        var isEnabled = true
        var habits: [BookkeepingHabit] = []
        /// 键名沿用旧版本的，那时只记截图的付款方式。
        var openPayments: [TracedEntry] = []
    }

    private var stored: Stored

    /// 偏好设置；测试注入临时的一份。
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        stored = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored()
    }

    // MARK: - 查

    /// 总开关；关着时既不照着记，也不学，已经记住的留着。
    var isEnabled: Bool { stored.isEnabled }

    /// 全部习惯，最近定的在前。
    var habits: [BookkeepingHabit] {
        stored.habits.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// 能照着记的习惯，最近定的在前；总开关关着时为空。
    var activeHabits: [BookkeepingHabit] {
        isEnabled ? habits.filter(\.isEnabled) : []
    }

    /// 某个商家的习惯；没记过、去掉了勾或总开关关着时为 nil。
    ///
    /// - Parameters:
    ///   - note: 备注或截图里的商家。
    ///   - isIncome: 是不是收入。
    func habit(forMerchant note: String?, isIncome: Bool) -> BookkeepingHabit? {
        guard isEnabled, let key = BookkeepingHabitName.merchant(note)?.key else { return nil }
        return stored.habits.first { $0.isEnabled && $0.key == key && $0.subject == .merchant(isIncome: isIncome) }
    }

    /// 某种付款方式定过账户的习惯；没定过、刚作废、去掉了勾、总开关关着，或后来新建了它的账户
    /// （`BookkeepingHabit.newerAccount`）时为 nil。定过的账户还能不能记由调用方判断。
    ///
    /// - Parameters:
    ///   - method: 截图里的付款方式，例如「招商银行(9999)」。
    ///   - accounts: 能记进去的账户。
    func habit(forPaymentMethod method: String, in accounts: [ScreenshotAccountCandidate]) -> BookkeepingHabit? {
        guard isEnabled, let key = BookkeepingHabitName.paymentMethod(method)?.key,
              let habit = stored.habits.first(where: { $0.isEnabled && $0.key == key && $0.subject == .paymentMethod }),
              habit.accountID != nil, habit.newerAccount(in: accounts) == nil
        else { return nil }
        return habit
    }

    /// 一笔流水的分类、账户现在还是照着哪几条习惯记的，分类的在前；用户改掉的、习惯已经删了的不在里面。
    ///
    /// - Parameter entry: 这笔现在的样子。
    func appliedHabits(of entry: BookkeepingHabitEntry) -> [BookkeepingHabit] {
        guard let trace = trace(of: entry.transactionID) else { return [] }
        var ids: [UUID] = []
        if let category = trace.category, category.value == entry.categoryKey { ids.append(category.habitID) }
        if let account = trace.account, account.value == entry.accountID, !ids.contains(account.habitID) {
            ids.append(account.habitID)
        }
        return ids.compactMap { id in stored.habits.first { $0.id == id } }
    }

    /// 一笔流水当时是怎么定下来的；太久以前的、手动记的为 nil。
    private func trace(of transactionID: UUID) -> BookkeepingHabitTrace? {
        stored.openPayments.last { $0.transactionID == transactionID }
            .map { $0.trace ?? BookkeepingHabitTrace(method: $0.method) }
    }

    // MARK: - 学

    /// 用户给一笔选了分类。这笔原来是照某条习惯归类的，那条马上作废。
    ///
    /// - Parameters:
    ///   - entry: 选好之后的这笔。
    ///   - source: 在哪里选的。
    ///   - date: 选的时刻。
    /// - Returns: 学到、作废了什么；备注认不出是谁、去掉了勾、或和以前一样时为 nil。
    @discardableResult
    func learnCategory(
        of entry: BookkeepingHabitEntry,
        source: BookkeepingHabit.Source,
        at date: Date = .now
    ) -> BookkeepingHabitLesson? {
        guard isEnabled else { return nil }
        let trace = trace(of: entry.transactionID)
        var lesson: BookkeepingHabitLesson?
        if let merchant = BookkeepingHabitName.merchant(entry.note),
           let change = update(merchant, subject: .merchant(isIncome: entry.isIncome), source: source, at: date, {
               if trace?.isPerson == true { $0.isPerson = true }
               $0.pickCategory(entry.categoryKey, transactionID: entry.transactionID)
           }) {
            let name = change.after.name
            let before = change.before?.categoryKey
            if change.after.isCategoryVarying {
                lesson = change.before?.isCategoryVarying == true ? nil : .varying(name: name)
            } else if let after = change.after.categoryKey {
                lesson = after == before ? nil : .category(name: name, isIncome: entry.isIncome, categoryKey: after)
            } else if let before {
                lesson = .categoryDropped(name: name, isIncome: entry.isIncome, categoryKey: before)
            }
        }
        guard let applied = trace?.category else { return lesson }
        updateTrace(of: entry.transactionID) { $0.category = nil }
        // 照的是另一条（改账时连备注一起改了）：那条也作废。改了收支方向的不算，那不是分类错了
        guard applied.value != entry.categoryKey,
              let index = stored.habits.firstIndex(where: { $0.id == applied.habitID && $0.isEnabled }),
              stored.habits[index].categoryKey == applied.value,
              stored.habits[index].subject == .merchant(isIncome: entry.isIncome)
        else { return lesson }
        let name = stored.habits[index].name
        stored.habits[index].categoryPicks = []
        dropEmptyHabits()
        save()
        return lesson ?? .categoryDropped(name: name, isIncome: entry.isIncome, categoryKey: applied.value)
    }

    /// 用户给一笔选了账户。截图里写了付款方式的，记住的是付款方式，不是商家。这笔原来是照某条习惯记的，那条马上作废。
    ///
    /// - Parameters:
    ///   - entry: 选好之后的这笔。
    ///   - source: 在哪里选的。
    ///   - date: 选的时刻。
    /// - Returns: 学到、作废了什么；还没到能照着记的次数、或和以前一样时为 nil。
    @discardableResult
    func learnAccount(
        of entry: BookkeepingHabitEntry,
        source: BookkeepingHabit.Source,
        at date: Date = .now
    ) -> BookkeepingHabitLesson? {
        guard isEnabled else { return nil }
        let trace = trace(of: entry.transactionID)
        var lesson: BookkeepingHabitLesson?
        if let method = trace?.method.flatMap({ BookkeepingHabitName.paymentMethod($0) }) {
            lesson = learnAccount(
                entry.accountID, for: method, subject: .paymentMethod, transactionID: entry.transactionID,
                isFirm: false, page: trace?.page, source: source, at: date
            )
        } else if let merchant = BookkeepingHabitName.merchant(entry.note) {
            lesson = learnAccount(
                entry.accountID, for: merchant, subject: .merchant(isIncome: entry.isIncome),
                transactionID: entry.transactionID, isFirm: false, page: trace?.page, source: source, at: date
            )
        }
        guard let applied = trace?.account else { return lesson }
        updateTrace(of: entry.transactionID) { $0.account = nil }
        // 照的不是刚学的那条，或改成了「不关联账户」：那条也作废
        guard applied.value != entry.accountID,
              let index = stored.habits.firstIndex(where: { $0.id == applied.habitID && $0.isEnabled }),
              stored.habits[index].accountID == applied.value
        else { return lesson }
        let name = stored.habits[index].name
        stored.habits[index].accountPicks = []
        dropEmptyHabits()
        save()
        return lesson ?? .accountDropped(name: name, accountID: applied.value)
    }

    /// 用户在弹窗里给一种付款方式选了账户：弹窗写明「选一次，以后都这样记」，一次就记住，「不关联账户」也算。
    ///
    /// - Parameters:
    ///   - method: 截图里的付款方式。
    ///   - accountID: 选的账户。
    ///   - transactionID: 在哪一笔上选的。
    ///   - date: 选的时刻。
    /// - Returns: 学到了什么；和以前一样时为 nil。
    @discardableResult
    func learnAskedPaymentMethod(
        _ method: String,
        accountID: UUID,
        transactionID: UUID,
        at date: Date = .now
    ) -> BookkeepingHabitLesson? {
        guard let name = BookkeepingHabitName.paymentMethod(method) else { return nil }
        return learnAccount(
            accountID, for: name, subject: .paymentMethod, transactionID: transactionID,
            isFirm: true, page: trace(of: transactionID)?.page, source: .asked, at: date
        )
    }

    /// 给一个商家或一种付款方式记下选的账户。
    ///
    /// 在流水上改成「不关联账户」是不想动余额，不是用哪个账户付的：不学，只去掉以前在这一笔上选的。
    /// 只有弹窗里选的「不关联账户」（`source` 为 `.asked`）才学。
    private func learnAccount(
        _ accountID: UUID,
        for name: (name: String, key: String),
        subject: BookkeepingHabit.Subject,
        transactionID: UUID,
        isFirm: Bool,
        page: String?,
        source: BookkeepingHabit.Source,
        at date: Date
    ) -> BookkeepingHabitLesson? {
        if accountID == Account.unlinkedID, !isFirm, source != .asked {
            guard let index = stored.habits.firstIndex(where: { $0.key == name.key && $0.subject == subject && $0.isEnabled })
            else { return nil }
            let habit = stored.habits[index]
            stored.habits[index].accountPicks.removeAll { $0.transactionID == transactionID }
            let after = stored.habits[index].accountID
            dropEmptyHabits()
            save()
            return after == nil ? habit.accountID.map { .accountDropped(name: habit.name, accountID: $0) } : nil
        }
        guard let change = update(name, subject: subject, source: source, at: date, {
            $0.pickAccount(accountID, transactionID: transactionID, isFirm: isFirm, page: page)
        }) else { return nil }
        let before = change.before?.accountID
        if let after = change.after.accountID {
            return after == before ? nil : .account(name: change.after.name, accountID: after)
        }
        return before.map { .accountDropped(name: change.after.name, accountID: $0) }
    }

    /// 用户改了一笔已经记上的：分类、账户各自变了才学。只改金额、备注、日期的不学，没动的那项不算用户选过。
    ///
    /// - Parameters:
    ///   - old: 改之前。
    ///   - new: 改之后。
    ///   - isCategoryPicked: 改后的分类是否算用户定的；只是切换收支方向时预填、用户没点选过时传 `false`。
    ///   - date: 改的时刻。
    /// - Returns: 学到、作废了什么；分类、账户都有时先说记住了的，再说分类。
    @discardableResult
    func learnEdit(
        from old: BookkeepingHabitEntry,
        to new: BookkeepingHabitEntry,
        isCategoryPicked: Bool = true,
        at date: Date = .now
    ) -> BookkeepingHabitLesson? {
        let isCategoryChanged = isCategoryPicked
            && (new.categoryKey != old.categoryKey || new.isIncome != old.isIncome)
        let categoryLesson = isCategoryChanged ? learnCategory(of: new, source: .edited, at: date) : nil
        let accountLesson = new.accountID != old.accountID ? learnAccount(of: new, source: .edited, at: date) : nil
        let lessons = [categoryLesson, accountLesson].compactMap { $0 }
        return lessons.first { !$0.isDropped } ?? lessons.first
    }

    /// 记着刚记上的一笔是怎么定下来的：用户以后改了它，就知道该作废哪条习惯、该学哪种付款方式。
    ///
    /// - Parameters:
    ///   - trace: 怎么定下来的；和习惯、截图都没关系的不用记。
    ///   - transactionID: 记上的流水。
    func track(_ trace: BookkeepingHabitTrace, transactionID: UUID) {
        guard isEnabled, !trace.isEmpty else { return }
        stored.openPayments.removeAll { $0.transactionID == transactionID }
        stored.openPayments.append(TracedEntry(transactionID: transactionID, trace: trace))
        stored.openPayments = Array(stored.openPayments.suffix(Self.traceLimit))
        save()
    }

    /// 截图上看出这个名字是个人：以前改一次就记住的，从现在起要连着两次选同一个才算，手机记、发给 AI 的都一样。
    ///
    /// - Parameter note: 收款人的名字。
    func markPerson(_ note: String?) {
        guard let key = BookkeepingHabitName.merchant(note)?.key,
              let index = stored.habits.firstIndex(where: { $0.key == key && $0.subject == .merchant(isIncome: false) }),
              stored.habits[index].isPerson != true
        else { return }
        stored.habits[index].isPerson = true
        save()
    }

    /// 用户撤销了在某一笔上做的改动：那次选的不算了，没有别的依据的整条去掉。
    func forget(transactionID: UUID) {
        for index in stored.habits.indices {
            stored.habits[index].forgetPicks(onTransaction: transactionID)
        }
        dropEmptyHabits()
        save()
    }

    // MARK: - 用户在「记住的习惯」页里改

    /// 打开或关掉总开关。
    func setEnabled(_ isEnabled: Bool) {
        stored.isEnabled = isEnabled
        save()
    }

    /// 要或不要某一条。
    func setHabitEnabled(_ isEnabled: Bool, id: BookkeepingHabit.ID) {
        guard let index = stored.habits.firstIndex(where: { $0.id == id }) else { return }
        stored.habits[index].isEnabled = isEnabled
        save()
    }

    /// 存下用户改过的一条；分类和账户都没了的整条去掉。
    func replace(_ habit: BookkeepingHabit) {
        guard let index = stored.habits.firstIndex(where: { $0.id == habit.id }) else { return }
        if habit.categoryPicks.isEmpty, habit.accountPicks.isEmpty {
            stored.habits.remove(at: index)
        } else {
            stored.habits[index] = habit
        }
        save()
    }

    /// 删掉一条，当没记过；以后再选会重新记住。
    func delete(id: BookkeepingHabit.ID) {
        stored.habits.removeAll { $0.id == id }
        save()
    }

    /// 全部清掉，回到刚装好的样子；清除本机数据时用。
    func erase() {
        stored = Stored()
        defaults.removeObject(forKey: Self.storageKey)
    }

    // MARK: - 存

    /// 找到或新建一条并改它。
    ///
    /// - Returns: 改之前（新建的为 nil）和改之后；总开关关着、或这条去掉了勾时不改，为 nil。
    private func update(
        _ name: (name: String, key: String),
        subject: BookkeepingHabit.Subject,
        source: BookkeepingHabit.Source,
        at date: Date,
        _ change: (inout BookkeepingHabit) -> Void
    ) -> (before: BookkeepingHabit?, after: BookkeepingHabit)? {
        guard isEnabled else { return nil }
        let index = stored.habits.firstIndex { $0.key == name.key && $0.subject == subject }
        let before = index.map { stored.habits[$0] }
        guard before?.isEnabled ?? true else { return nil }
        var habit = before ?? BookkeepingHabit(subject: subject, name: name.name, key: name.key, source: source, updatedAt: date)
        habit.name = name.name
        habit.source = source
        habit.updatedAt = date
        change(&habit)
        if let index {
            stored.habits[index] = habit
        } else {
            stored.habits.append(habit)
            dropOldest()
        }
        save()
        return (before, habit)
    }

    /// 改一笔当时是怎么定下来的；没记着的不管。
    private func updateTrace(of transactionID: UUID, _ change: (inout BookkeepingHabitTrace) -> Void) {
        guard let index = stored.openPayments.lastIndex(where: { $0.transactionID == transactionID }),
              var trace = trace(of: transactionID)
        else { return }
        change(&trace)
        stored.openPayments[index] = TracedEntry(transactionID: transactionID, trace: trace)
        save()
    }

    /// 分类、账户都没了的整条去掉；去掉了勾的留着，那是用户说过不要的。
    private func dropEmptyHabits() {
        stored.habits.removeAll { $0.isEnabled && $0.categoryPicks.isEmpty && $0.accountPicks.isEmpty }
    }

    /// 超过上限时去掉最久没动过的；用户去掉了勾的最后才去，去早了又会学回来。
    private func dropOldest() {
        guard stored.habits.count > Self.limit else { return }
        let ranked = stored.habits.sorted { lhs, rhs in
            lhs.isEnabled == rhs.isEnabled ? lhs.updatedAt > rhs.updatedAt : !lhs.isEnabled
        }
        stored.habits = Array(ranked.prefix(Self.limit))
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
