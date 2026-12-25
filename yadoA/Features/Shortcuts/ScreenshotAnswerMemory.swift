import Foundation

/// 本机识别问过用户的答案：某种付款方式记在哪个账户、哪些商家用户说了就归「其他」。下次一样的不再问。
///
/// 存在本机偏好设置，不改账本；清除本机数据时一起删掉。同一个商家选的分类不存在这里：
/// 上一笔流水上就有（见 `ScreenshotLocalBookkeeper.historyCategoryKey`）。
struct ScreenshotAnswerMemory {
    /// 偏好设置里的键。
    static let storageKey = "screenshotBookkeeping.answers"

    /// 最多记多少种付款方式，超过的把最早记下的去掉。
    static let paymentLimit = 50

    /// 最多记多少个归「其他」的商家，超过的把最早记下的去掉。
    static let merchantLimit = 200

    /// 一种付款方式最近一次记在哪里。
    private struct Payment: Codable {
        /// 整理过的付款方式，见 `methodKey(_:)`。
        var method: String

        /// 当时记到的账户。
        var accountID: UUID

        /// 当时记的那笔流水；用户后来把它改到别的账户，下次就跟着改。
        var transactionID: UUID

        /// 账户是不是用户选的、或已经跟着用户改过；为 false 时是按默认账户等猜的，下次还要问。
        var isConfirmed: Bool
    }

    /// 存下来的全部内容，新的在后面。
    private struct Stored: Codable {
        var payments: [Payment] = []
        var otherMerchants: [String] = []
    }

    /// 偏好设置；测试注入临时的一份。
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - 付款方式记在哪个账户

    /// 这种付款方式以前定下来记在哪个账户。
    ///
    /// 用户选过的用选的那个；上次那笔后来被用户改到了别的账户，就用改过之后的，选错了改一次流水就能纠正。
    ///
    /// - Parameters:
    ///   - paymentMethod: 截图里的付款方式，例如「招商银行(9999)」。
    ///   - currentAccountID: 查一笔流水现在记在哪个账户；流水不在了时返回 nil。
    /// - Returns: 账户 ID；没记过、或上次是猜的而用户没改过时为 nil。账户还能不能记由调用方判断。
    func accountID(for paymentMethod: String, currentAccountID: (UUID) -> UUID?) -> UUID? {
        guard let key = Self.methodKey(paymentMethod),
              let payment = load().payments.last(where: { $0.method == key })
        else { return nil }
        if let current = currentAccountID(payment.transactionID), current != payment.accountID { return current }
        return payment.isConfirmed ? payment.accountID : nil
    }

    /// 记下这种付款方式这次记到了哪个账户。
    ///
    /// - Parameters:
    ///   - paymentMethod: 截图里的付款方式。
    ///   - accountID: 记到的账户。
    ///   - transactionID: 这次记的流水。
    ///   - isConfirmed: 账户定下来了没有；按默认账户等猜的为 false。
    func rememberAccount(_ accountID: UUID, for paymentMethod: String, transactionID: UUID, isConfirmed: Bool) {
        guard let key = Self.methodKey(paymentMethod) else { return }
        var stored = load()
        stored.payments.removeAll { $0.method == key }
        stored.payments.append(Payment(
            method: key, accountID: accountID, transactionID: transactionID, isConfirmed: isConfirmed
        ))
        stored.payments = Array(stored.payments.suffix(Self.paymentLimit))
        save(stored)
    }

    /// 整理付款方式，认字时多出的空格、全角半角括号、括号里的说明不影响对上：「招商银行（9999）」→「招商银行|9999」。
    static func methodKey(_ paymentMethod: String) -> String? {
        let base = ScreenshotAccountMatcher.baseName(paymentMethod).filter { !$0.isWhitespace }
        let digits = ScreenshotAccountMatcher.lastFourDigits(in: paymentMethod) ?? ""
        return base.isEmpty && digits.isEmpty ? nil : "\(base)|\(digits)"
    }

    // MARK: - 归「其他」的商家

    /// 用户是不是亲自给这个商家选过「其他」；选过的下次照样记在「其他」，不再问。
    func isOtherChosen(for merchant: String, isIncome: Bool) -> Bool {
        load().otherMerchants.contains(Self.merchantKey(merchant, isIncome: isIncome))
    }

    /// 记下用户给这个商家选了「其他」。
    func rememberOther(for merchant: String, isIncome: Bool) {
        let key = Self.merchantKey(merchant, isIncome: isIncome)
        var stored = load()
        stored.otherMerchants.removeAll { $0 == key }
        stored.otherMerchants.append(key)
        stored.otherMerchants = Array(stored.otherMerchants.suffix(Self.merchantLimit))
        save(stored)
    }

    /// 收入和支出各有一个「其他」，分开记。
    private static func merchantKey(_ merchant: String, isIncome: Bool) -> String {
        "\(isIncome ? "income" : "expense")|\(merchant)"
    }

    // MARK: - 读写

    /// 读出存着的内容；没存过或读不出来时为空，等于重新问。
    private func load() -> Stored {
        guard let data = defaults.data(forKey: Self.storageKey) else { return Stored() }
        return (try? JSONDecoder().decode(Stored.self, from: data)) ?? Stored()
    }

    private func save(_ stored: Stored) {
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
