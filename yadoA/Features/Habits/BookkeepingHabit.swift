import Foundation

/// 用户亲手定过的一条记法：某个商家归哪个分类、记哪个账户，或者截图里写着某种付款方式时记哪个账户。
///
/// 只来自用户自己的动作（改分类、弹窗里选、手动记账时选、在「记住的习惯」页改），AI 判断的一律不算，
/// 免得它猜错了用户没发现，下次把自己猜的当成用户的习惯。
nonisolated struct BookkeepingHabit: Codable, Equatable, Identifiable, Sendable {
    /// 记的是谁的习惯。
    enum Subject: Codable, Hashable, Sendable {
        /// 商家或用途；收入、支出分开，买咖啡和咖啡退款互不影响。
        case merchant(isIncome: Bool)

        /// 截图里写的付款方式。
        case paymentMethod
    }

    /// 最近一次是怎么定下来的，在详情里告诉用户。
    enum Source: String, Codable, Sendable {
        /// 改了一笔已经记上的。
        case edited

        /// 弹窗问的时候选的。
        case asked

        /// 手动记账时选的。
        case manual

        /// 在「记住的习惯」页改的。
        case page
    }

    /// 选过的一次分类或账户。
    struct Pick<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
        /// 选的分类 key 或账户 ID。
        var value: Value

        /// 在哪一笔流水上选的；同一笔改来改去只算最后一次。在「记住的习惯」页里定的为 nil。
        var transactionID: UUID?
    }

    /// 看最近几次选的分类。
    static let categoryPickLimit = 4

    /// 看最近几次选的账户。
    static let accountPickLimit = 2

    /// 稳定标识。
    let id: UUID

    /// 商家还是付款方式。
    let subject: Subject

    /// 显示用的名字，最近一次怎么写就怎么存。
    var name: String

    /// 认作同一个的依据，见 `BookkeepingHabitName`。
    let key: String

    /// 最近几次选的分类，旧的在前；付款方式没有。
    var categoryPicks: [Pick<String>] = []

    /// 最近几次选的账户，旧的在前。
    var accountPicks: [Pick<UUID>] = []

    /// 用户要不要这一条；去掉勾以后不照着记，也不再学。
    var isEnabled = true

    /// 最近一次是怎么定下来的。
    var source: Source

    /// 最近一次定下来的时刻。
    var updatedAt: Date

    init(id: UUID = UUID(), subject: Subject, name: String, key: String, source: Source, updatedAt: Date) {
        self.id = id
        self.subject = subject
        self.name = name
        self.key = key
        self.source = source
        self.updatedAt = updatedAt
    }

    /// 照着记的分类；没定过，或来回换过、不固定时为 nil。
    var categoryKey: String? {
        isCategoryVarying ? nil : categoryPicks.last?.value
    }

    /// 分类不固定：最近几次里来回换过两次以上，例如什么都卖的商家。连着选几次同一个以后，又会固定下来。
    ///
    /// 只换过一次的算改主意，照新的记。
    var isCategoryVarying: Bool {
        zip(categoryPicks, categoryPicks.dropFirst()).filter { $0.value != $1.value }.count >= 2
    }

    /// 照着记的账户；没定过时为 nil。
    ///
    /// 付款方式选一次就算：同一张卡总在同一个账户里。商家要连着两次选同一个才算，偶尔换张卡付不当成习惯。
    var accountID: UUID? {
        guard let last = accountPicks.last?.value else { return nil }
        switch subject {
        case .paymentMethod:
            return last
        case .merchant:
            return accountPicks.count >= Self.accountPickLimit && accountPicks.allSatisfy { $0.value == last } ? last : nil
        }
    }

    /// 付款方式的习惯定下以后，账本里才新建了明确就是它的账户：谁后定的听谁的，这条先不照着用。
    ///
    /// 例如先选了「微信 → 现金」，后来建了微信账户。只看能唯一对准的账户，只是像的、对得上好几个的仍听习惯；
    /// 账户先有、习惯后定的也听习惯。商家的习惯不受影响。
    ///
    /// - Parameter accounts: 能记进去的账户。
    func isOutdated(in accounts: [ScreenshotAccountCandidate]) -> Bool {
        guard subject == .paymentMethod,
              let account = ScreenshotLocalBookkeeper.certainAccount(for: name, in: accounts), account.id != accountID,
              let createdAt = account.createdAt
        else { return false }
        return createdAt > updatedAt
    }

    /// 记下又选了一次分类。
    mutating func pickCategory(_ categoryKey: String, transactionID: UUID?) {
        Self.append(Pick(value: categoryKey, transactionID: transactionID), to: &categoryPicks, limit: Self.categoryPickLimit)
    }

    /// 记下又选了一次账户。
    mutating func pickAccount(_ accountID: UUID, transactionID: UUID?) {
        Self.append(Pick(value: accountID, transactionID: transactionID), to: &accountPicks, limit: Self.accountPickLimit)
    }

    /// 直接定下分类，以前选过的都不看了；为 nil 时不再管分类。
    mutating func setCategory(_ categoryKey: String?) {
        categoryPicks = categoryKey.map { [Pick(value: $0)] } ?? []
    }

    /// 直接定下账户，以前选过的都不看了；为 nil 时不再管账户。
    mutating func setAccount(_ accountID: UUID?) {
        accountPicks = accountID.map { Array(repeating: Pick(value: $0), count: Self.accountPickLimit) } ?? []
    }

    /// 去掉在某一笔流水上选的。
    mutating func forgetPicks(onTransaction transactionID: UUID) {
        categoryPicks.removeAll { $0.transactionID == transactionID }
        accountPicks.removeAll { $0.transactionID == transactionID }
    }

    /// 接到最后；同一笔流水上选过的先去掉，只留最近几次。
    private static func append<Value>(_ pick: Pick<Value>, to picks: inout [Pick<Value>], limit: Int) {
        if let transactionID = pick.transactionID {
            picks.removeAll { $0.transactionID == transactionID }
        }
        picks = Array((picks + [pick]).suffix(limit))
    }
}

/// 把商家、付款方式的写法整理成能互相对上的样子。
nonisolated enum BookkeepingHabitName {
    /// 太长的备注是一整句话，下次不会再说一样的；去掉括号以后还超过这个字数的不学。
    static let maxMerchantLength = 20

    /// 付款方式最多存这么长，与 yado_ai 的 `MAX_PAYMENT_METHOD_LENGTH` 一致。
    static let maxPaymentMethodLength = 40

    /// 商家的名字：去掉括号里的分店、说明，「瑞幸（万达店）」和「瑞幸」算同一个。
    ///
    /// - Parameter note: 流水的备注。
    /// - Returns: 显示用的名字和认作同一个的依据（不分大小写、全角半角和空格）；没有文字、有好几行或太长时为 nil。
    static func merchant(_ note: String?) -> (name: String, key: String)? {
        guard let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.contains(where: \.isNewline) else {
            return nil
        }
        let base = ScreenshotAccountMatcher.baseName(note)
        // 整个名字都在括号里时照原样用
        let name = base.contains(where: \.isLetter) ? base : note
        guard name.contains(where: \.isLetter), name.count <= maxMerchantLength else { return nil }
        let key = name
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
            .filter { !$0.isWhitespace }
        return (name, key)
    }

    /// 付款方式：认字时多出的空格、全角半角括号、括号里的说明不影响对上，「招商银行（9999）」→「招商银行|9999」。
    ///
    /// - Parameter text: 截图里的付款方式。
    /// - Returns: 显示用的名字和认作同一个的依据；看不出是什么时为 nil。
    static func paymentMethod(_ text: String) -> (name: String, key: String)? {
        let name = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxPaymentMethodLength))
        let base = ScreenshotAccountMatcher.baseName(name).filter { !$0.isWhitespace }
        let digits = ScreenshotAccountMatcher.lastFourDigits(in: name) ?? ""
        return base.isEmpty && digits.isEmpty ? nil : (name, "\(base)|\(digits)")
    }
}
