import Foundation

/// 截图记的一笔先记在「不关联账户」、记上以后要问用户的原因。
enum ScreenshotPendingAccount: Equatable {
    /// 账本里还没有截图里的那张卡或钱包。
    case missing(ScreenshotNewAccount)

    /// 说不准记到哪：没有依据，只剩现金可记，而付款截图上的钱不是现金付的。附带截图里的付款方式，页面没写时为 nil。
    case unknown(method: String?)

    /// 账本里还没有的那张卡或钱包；不是这个原因时为 nil。
    var newAccount: ScreenshotNewAccount? {
        if case let .missing(newAccount) = self { return newAccount }
        return nil
    }

    /// 用户选了账户以后，按哪种付款方式记住；页面没写、也认不出是哪个钱包时为 nil，记在这个商家名下。
    var method: String? {
        switch self {
        case let .missing(newAccount): newAccount.method
        case let .unknown(method): method
        }
    }
}

/// 截图记的一笔该记到哪个账户。手机自己记、AI 记的一笔写进账本前，用的都是这一份规则。
///
/// 顺序：
/// 1. 照用户以前定的：截图写着付款方式的看这种付款方式的习惯，没写的先看这个商家的、再看这个钱包的；
/// 2. 按写着的付款方式对尾号、名字；
/// 3. 账本里还没有这张卡、这个钱包：先不关联账户，记上以后问；
/// 4. AI 挑的；没写付款方式的，看是微信还是支付宝的页面；手机自己记时最后才用默认账户、唯一账户。
///
/// 现金没有依据不算：付款截图上的钱不是现金付的，先不关联账户再问。
struct ScreenshotAccountDecision: Equatable {
    /// 记到哪个账户；要问用户的（`pending`）是「不关联账户」，没有能记的账户时为 nil。
    var accountID: UUID?

    /// 是不是猜的，提示里要写明。
    var isGuessed = false

    /// 是不是有依据，不用再去问 AI。
    var hasEvidence = true

    /// 照的是哪条习惯；不是照习惯的为 nil。
    var habitID: UUID?

    /// 用户以后改这笔的账户，记住的是哪种付款方式；为 nil 时记住的是商家，见 `BookkeepingHabitTrace.method`。
    var method: String?

    /// 记上以后要问用户的；不用问时为 nil。
    var pending: ScreenshotPendingAccount?

    /// 是哪个钱包的页面；认不出时为 nil。
    var wallet: ScreenshotWallet?

    /// 记上以后留着的「这笔是怎么定下来的」。
    ///
    /// - Parameters:
    ///   - categoryHabit: 分类照的是哪条习惯、定成了什么；不是照习惯的为 nil。
    ///   - isToPerson: 是不是转给个人。
    func trace(
        categoryHabit: BookkeepingHabitTrace.Applied<String>?,
        isToPerson: Bool
    ) -> BookkeepingHabitTrace {
        var trace = BookkeepingHabitTrace(method: method, page: wallet?.methodName ?? "", isPerson: isToPerson)
        trace.category = categoryHabit
        if let habitID, let accountID { trace.account = .init(habitID: habitID, value: accountID) }
        return trace
    }

    /// AI 挑的账户。
    struct Suggestion: Equatable {
        /// 账户 ID。
        var id: UUID

        /// AI 说是猜的。
        var isGuessed: Bool
    }

    /// 定账户。
    ///
    /// - Parameters:
    ///   - paymentMethod: 截图里写的付款方式；没写时为 nil。AI 记的，只认出是哪个钱包、账本里又没有它时，是钱包的名字。
    ///   - wallet: 认出的是哪个钱包的页面；认不出时为 nil。
    ///   - merchant: 商家，按它找习惯。
    ///   - isIncome: 是不是收入。
    ///   - accounts: 能记进去的账户。
    ///   - habits: 「记住的习惯」。
    ///   - suggestion: AI 挑的账户；手机自己记的为 nil。
    ///   - defaultID: 默认记账账户；AI 记的不看它。
    ///   - canAddAccount: 能不能照截图添加账户；截图里是人民币，别的币种的账本不能。
    static func decide(
        paymentMethod: String?,
        wallet: ScreenshotWallet?,
        merchant: String?,
        isIncome: Bool,
        in accounts: [ScreenshotAccountCandidate],
        habits: BookkeepingHabitStore,
        suggestion: Suggestion? = nil,
        defaultID: UUID? = nil,
        canAddAccount: Bool
    ) -> ScreenshotAccountDecision {
        // 付款方式只写着钱包的名字、账本里又没有它：当没写付款方式、只认出是哪个钱包
        let namedWallet = paymentMethod.flatMap { ScreenshotWallet(methodName: $0) }
        let isWalletOnly = namedWallet.map { wallet in !accounts.contains { wallet.isAccount($0) } } ?? false
        let wallet = namedWallet ?? wallet
        var decision = decide(
            method: isWalletOnly ? nil : paymentMethod, wallet: wallet, merchant: merchant, isIncome: isIncome,
            in: accounts, habits: habits, suggestion: suggestion, defaultID: defaultID, canAddAccount: canAddAccount
        )
        decision.wallet = wallet
        return decision
    }

    /// 定账户的各步，`method` 是截图里真写着的付款方式；其余参数同上。
    private static func decide(
        method: String?,
        wallet: ScreenshotWallet?,
        merchant: String?,
        isIncome: Bool,
        in accounts: [ScreenshotAccountCandidate],
        habits: BookkeepingHabitStore,
        suggestion: Suggestion?,
        defaultID: UUID?,
        canAddAccount: Bool
    ) -> ScreenshotAccountDecision {
        func isCash(_ id: UUID) -> Bool { accounts.contains { $0.id == id && $0.isCash } }

        /// 照某种付款方式的习惯；没定过、定的账户不能记了时为 nil。用户选过「不关联账户」的也照着。
        func remembered(_ method: String) -> ScreenshotAccountDecision? {
            guard let habit = habits.habit(forPaymentMethod: method, in: accounts), let id = habit.accountID,
                  id == Account.unlinkedID || accounts.contains(where: { $0.id == id })
            else { return nil }
            return ScreenshotAccountDecision(accountID: id, habitID: habit.id, method: method)
        }

        /// 名字像、但没对准的账户。
        var similarID: UUID?
        if let method {
            if let decision = remembered(method) { return decision }
            if ScreenshotAccountMatcher.isCashPayment(method), let cash = accounts.first(where: \.isCash) {
                return ScreenshotAccountDecision(accountID: cash.id, method: method)
            }
            // 「现金抵用券」这类名字里带「现金」的不算用现金付的，账户名和它一样才算
            if let match = ScreenshotAccountMatcher.matchPayment(method, in: accounts),
               !isCash(match.id) || accounts.contains(where: { $0.id == match.id && $0.name == method }) {
                if match.isMatched { return ScreenshotAccountDecision(accountID: match.id, method: method) }
                similarID = match.id
            }
        } else {
            if let habit = habits.habit(forMerchant: merchant, isIncome: isIncome) {
                // 弹窗里连着两次选了「不关联账户」的：同一种页面照着记，不再问
                if habit.accountID == Account.unlinkedID,
                   habit.accountPicks.allSatisfy({ $0.page == (wallet?.methodName ?? "") }) {
                    return ScreenshotAccountDecision(accountID: Account.unlinkedID, habitID: habit.id)
                }
                if let id = habit.accountID(onPageOf: wallet, in: accounts) {
                    return ScreenshotAccountDecision(accountID: id, habitID: habit.id)
                }
            }
            if let wallet, let decision = remembered(wallet.methodName) { return decision }
        }
        if canAddAccount,
           let newAccount = ScreenshotNewAccount.detect(
               paymentMethod: method, wallet: wallet, in: accounts,
               extraCards: AccountInstitutionCatalog.shared.screenshotCards
           ) {
            return ScreenshotAccountDecision(
                accountID: Account.unlinkedID, isGuessed: true, method: newAccount.method, pending: .missing(newAccount)
            )
        }
        // 对家的钱包、没有依据的现金不用
        if let suggestion, !isCash(suggestion.id),
           method != nil || !accounts.contains(where: { $0.id == suggestion.id && wallet?.excludes($0) == true }) {
            return ScreenshotAccountDecision(accountID: suggestion.id, isGuessed: suggestion.isGuessed, method: method)
        }
        // 付的可能是钱包里绑的卡，仍算猜的
        if method == nil, let id = wallet?.accountID(in: accounts) {
            return ScreenshotAccountDecision(accountID: id, isGuessed: true)
        }
        let isOnlyAccount = accounts.count == 1
        let fallbackID = similarID
            ?? suggestion?.id
            ?? accounts.first { $0.id == defaultID }?.id
            ?? (isOnlyAccount ? accounts[0].id : nil)
        guard let fallbackID else {
            return ScreenshotAccountDecision(isGuessed: true, hasEvidence: false, method: method)
        }
        guard !isCash(fallbackID), suggestion == nil || fallbackID == similarID else {
            // 认出了钱包、账本里又没有它的，按钱包记住
            let asked = method ?? wallet.flatMap { wallet in
                accounts.contains { wallet.isAccount($0) } ? nil : wallet.methodName
            }
            return ScreenshotAccountDecision(
                accountID: Account.unlinkedID, isGuessed: true, hasEvidence: false, method: asked, pending: .unknown(method: asked)
            )
        }
        // 只有一个账户时没得选，不用再问 AI
        return ScreenshotAccountDecision(accountID: fallbackID, isGuessed: true, hasEvidence: isOnlyAccount, method: method)
    }
}
