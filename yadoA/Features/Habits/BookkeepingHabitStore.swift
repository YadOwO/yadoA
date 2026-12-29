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

/// 这次学到了什么，用来告诉用户。
nonisolated enum BookkeepingHabitLesson: Equatable, Sendable {
    /// 某个商家以后归哪个分类。
    case category(name: String, isIncome: Bool, categoryKey: String)

    /// 某个商家来回换过几次分类，以后看买了什么再定。
    case varying(name: String)

    /// 某个商家或付款方式以后记到哪个账户。
    case account(name: String, accountID: UUID)
}

/// 「记住的习惯」：用户亲手定过的分类和账户，下次同一个商家、同一种付款方式照着记。
///
/// 怎么学、有冲突听谁的，都在手机上按固定规则来，不经过 AI。语音、打字、截图的 AI 记账发请求时带上，本机识别直接查，
/// 两边用同一份。存在本机偏好设置，不进云同步；清除本机数据时一起删掉。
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

    /// 最多盯着多少笔截图记的流水，用户改它们的账户时知道改的是哪种付款方式。
    static let openPaymentLimit = 50

    /// 截图记上的一笔用的什么付款方式。
    private struct OpenPayment: Codable {
        /// 流水 ID。
        var transactionID: UUID

        /// 截图里的付款方式。
        var method: String
    }

    /// 存下来的全部内容。
    private struct Stored: Codable {
        var isEnabled = true
        var habits: [BookkeepingHabit] = []
        var openPayments: [OpenPayment] = []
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

    /// 某种付款方式定过的账户；没定过、去掉了勾、总开关关着，或后来新建了它的账户（`BookkeepingHabit.isOutdated`）时为 nil。
    /// 定过的账户还能不能记由调用方判断。
    ///
    /// - Parameters:
    ///   - method: 截图里的付款方式，例如「招商银行(9999)」。
    ///   - accounts: 能记进去的账户。
    func accountID(forPaymentMethod method: String, in accounts: [ScreenshotAccountCandidate]) -> UUID? {
        guard isEnabled, let key = BookkeepingHabitName.paymentMethod(method)?.key,
              let habit = stored.habits.first(where: { $0.isEnabled && $0.key == key && $0.subject == .paymentMethod }),
              !habit.isOutdated(in: accounts)
        else { return nil }
        return habit.accountID
    }

    // MARK: - 学

    /// 用户给一笔选了分类。
    ///
    /// - Parameters:
    ///   - entry: 选好之后的这笔。
    ///   - source: 在哪里选的。
    ///   - date: 选的时刻。
    /// - Returns: 学到了什么；备注认不出是谁、去掉了勾、或和以前一样时为 nil。
    @discardableResult
    func learnCategory(
        of entry: BookkeepingHabitEntry,
        source: BookkeepingHabit.Source,
        at date: Date = .now
    ) -> BookkeepingHabitLesson? {
        guard let merchant = BookkeepingHabitName.merchant(entry.note),
              let change = update(merchant, subject: .merchant(isIncome: entry.isIncome), source: source, at: date, {
                  $0.pickCategory(entry.categoryKey, transactionID: entry.transactionID)
              })
        else { return nil }
        if change.after.isCategoryVarying {
            return change.before?.isCategoryVarying == true ? nil : .varying(name: change.after.name)
        }
        guard let categoryKey = change.after.categoryKey, categoryKey != change.before?.categoryKey else { return nil }
        return .category(name: change.after.name, isIncome: entry.isIncome, categoryKey: categoryKey)
    }

    /// 用户给一笔选了账户。截图里写了付款方式的，记住的是付款方式，不是商家。
    ///
    /// - Parameters:
    ///   - entry: 选好之后的这笔。
    ///   - source: 在哪里选的。
    ///   - date: 选的时刻。
    /// - Returns: 学到了什么；还没到能照着记的次数、或和以前一样时为 nil。
    @discardableResult
    func learnAccount(
        of entry: BookkeepingHabitEntry,
        source: BookkeepingHabit.Source,
        at date: Date = .now
    ) -> BookkeepingHabitLesson? {
        // 「不关联账户」是不想动余额，不是用哪个账户付的
        guard entry.accountID != Account.unlinkedID else { return nil }
        if let method = stored.openPayments.last(where: { $0.transactionID == entry.transactionID })?.method {
            return learnPaymentMethod(method, accountID: entry.accountID, transactionID: entry.transactionID, source: source, at: date)
        }
        guard let merchant = BookkeepingHabitName.merchant(entry.note) else { return nil }
        return accountLesson(update(merchant, subject: .merchant(isIncome: entry.isIncome), source: source, at: date) {
            $0.pickAccount(entry.accountID, transactionID: entry.transactionID)
        })
    }

    /// 用户给一种付款方式选了账户。
    ///
    /// - Parameters:
    ///   - method: 截图里的付款方式。
    ///   - accountID: 选的账户。
    ///   - transactionID: 在哪一笔上选的。
    ///   - source: 在哪里选的。
    ///   - date: 选的时刻。
    /// - Returns: 学到了什么；和以前一样时为 nil。
    @discardableResult
    func learnPaymentMethod(
        _ method: String,
        accountID: UUID,
        transactionID: UUID,
        source: BookkeepingHabit.Source,
        at date: Date = .now
    ) -> BookkeepingHabitLesson? {
        // 改流水时改成「不关联账户」是不想动余额，不算；弹窗里明说以后都不关联的才算
        guard accountID != Account.unlinkedID || source == .asked,
              let name = BookkeepingHabitName.paymentMethod(method)
        else { return nil }
        return accountLesson(update(name, subject: .paymentMethod, source: source, at: date) {
            $0.pickAccount(accountID, transactionID: transactionID)
        })
    }

    /// 用户改了一笔已经记上的：分类、账户各自变了才学。只改金额、备注、日期的不学，没动的那项不算用户选过。
    ///
    /// - Parameters:
    ///   - old: 改之前。
    ///   - new: 改之后。
    ///   - isCategoryPicked: 改后的分类是否算用户定的；只是切换收支方向时预填、用户没点选过时传 `false`。
    ///   - date: 改的时刻。
    /// - Returns: 学到了什么，两样都学到时先说分类。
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
        return categoryLesson ?? accountLesson
    }

    /// 盯着截图记上的一笔：用户以后改它的账户，就知道改的是哪种付款方式。
    ///
    /// - Parameters:
    ///   - method: 截图里的付款方式。
    ///   - transactionID: 记上的流水。
    func trackPaymentMethod(_ method: String, transactionID: UUID) {
        guard isEnabled, BookkeepingHabitName.paymentMethod(method) != nil else { return }
        stored.openPayments.removeAll { $0.transactionID == transactionID }
        stored.openPayments.append(OpenPayment(transactionID: transactionID, method: method))
        stored.openPayments = Array(stored.openPayments.suffix(Self.openPaymentLimit))
        save()
    }

    /// 用户撤销了在某一笔上做的改动：那次选的不算了，没有别的依据的整条去掉。
    func forget(transactionID: UUID) {
        for index in stored.habits.indices {
            stored.habits[index].forgetPicks(onTransaction: transactionID)
        }
        // 去掉了勾的留着，那是用户说过不要的
        stored.habits.removeAll { $0.isEnabled && $0.categoryPicks.isEmpty && $0.accountPicks.isEmpty }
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

    /// 照着记的账户变了才算学到。
    private func accountLesson(_ change: (before: BookkeepingHabit?, after: BookkeepingHabit)?) -> BookkeepingHabitLesson? {
        guard let change, let accountID = change.after.accountID, accountID != change.before?.accountID else { return nil }
        return .account(name: change.after.name, accountID: accountID)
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
