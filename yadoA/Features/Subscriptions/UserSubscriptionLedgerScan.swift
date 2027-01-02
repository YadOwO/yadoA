import Foundation
import SwiftData

/// 订阅页和启动页读账本找疑似订阅：取最近两年多的支出交给 `UserSubscriptionLedgerDetector`，全在本机算。
enum UserSubscriptionLedgerScan {
    /// 找出疑似订阅。
    ///
    /// 只看按账本币种记、写了备注、不是周期记账生成的支出；已有订阅的名称和没结束的周期记账备注对得上的不再提。
    /// - Parameters:
    ///   - context: 读流水用的上下文。
    ///   - ledgerCurrencyCode: 账本币种。
    ///   - subscriptions: 已有的订阅。
    ///   - rules: 已有的周期记账。
    ///   - dismissedKeys: 用户点过「不是」的备注键。
    ///   - today: 今天的 `YYYYMMDD`。
    /// - Returns: 按下一次扣费从近到远排好的候选；读不出流水时为空。
    static func candidates(
        context: ModelContext,
        ledgerCurrencyCode: String,
        subscriptions: [UserSubscription],
        rules: [RecurringRule],
        dismissedKeys: Set<String>,
        today: Int
    ) -> [UserSubscriptionLedgerCandidate] {
        let descriptor = expensesDescriptor(today: today, sortBy: [])
        // 只是给用户的提示，读失败就当没找到，不打扰
        guard let transactions = try? context.fetch(descriptor) else { return [] }
        return UserSubscriptionLedgerDetector.candidates(
            expenses: transactions.compactMap { expense(from: $0, ledgerCurrencyCode: ledgerCurrencyCode) },
            existingNames: existingNames(subscriptions: subscriptions, rules: rules),
            dismissedKeys: dismissedKeys,
            today: today
        )
    }

    /// 每读这么多笔流水让出一次主线程（启动页在后台慢慢找时用）。
    static let pageSize = 1_000

    /// 找出疑似订阅，边读边让出主线程：启动页用它，滚动、点按不会被一次读完两年流水卡住。
    ///
    /// 用一个临时 context 按页读（每页 `pageSize` 笔，按 `id` 排序保证不重不漏），每读完一页让出一次主线程，
    /// 读出的是值类型 `UserSubscriptionLedgerExpense`，随临时 context 一起释放，不留在界面的 context 里；
    /// 流水都读成值类型后，识别算法（`UserSubscriptionLedgerDetector`）放到后台线程跑，主线程只等结果。
    /// `@Model` 类型随工程默认隔离在 MainActor 上，读流水只能在主线程，做法和 `BalanceHistoryStore` 一样。
    ///
    /// - Parameters:
    ///   - container: 本地数据容器。
    ///   - ledgerCurrencyCode: 账本币种。
    ///   - existingNames: 已有订阅的名称和没结束的周期记账备注，见 `existingNames(subscriptions:rules:)`。
    ///   - dismissedKeys: 用户点过「不是」的备注键。
    ///   - today: 今天的 `YYYYMMDD`。
    /// - Returns: 按下一次扣费从近到远排好的候选；读不出流水时为空；读到一半被取消时为 `nil`。
    static func candidates(
        container: ModelContainer,
        ledgerCurrencyCode: String,
        existingNames: [String],
        dismissedKeys: Set<String>,
        today: Int
    ) async -> [UserSubscriptionLedgerCandidate]? {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var descriptor = expensesDescriptor(
            today: today,
            sortBy: [SortDescriptor(\AccountTransaction.id, order: .forward)]
        )
        descriptor.fetchLimit = pageSize
        var expenses: [UserSubscriptionLedgerExpense] = []
        var offset = 0
        while true {
            descriptor.fetchOffset = offset
            // 只是给用户的提示，读失败就当没找到，不打扰
            guard let page = try? context.fetch(descriptor) else { return [] }
            expenses.append(contentsOf: page.compactMap { expense(from: $0, ledgerCurrencyCode: ledgerCurrencyCode) })
            offset += page.count
            if page.count < pageSize { break }
            await Task.yield()
            if Task.isCancelled { return nil }
        }
        // 流水对象读字段要靠它所在的 context，取完之前不能让 context 提前释放
        withExtendedLifetime(context) {}
        if Task.isCancelled { return nil }
        // 识别算法只算值类型，放到后台线程，不占主线程
        let found = await Task.detached(priority: .utility) {
            UserSubscriptionLedgerDetector.candidates(
                expenses: expenses,
                existingNames: existingNames,
                dismissedKeys: dismissedKeys,
                today: today
            )
        }.value
        guard !Task.isCancelled else { return nil }
        return found
    }

    /// 已有订阅的名称和没结束的周期记账备注：和它们对得上的支出不再当成疑似订阅。
    ///
    /// - Parameters:
    ///   - subscriptions: 已有的订阅。
    ///   - rules: 已有的周期记账。
    /// - Returns: 名称和备注，订阅在前。
    static func existingNames(subscriptions: [UserSubscription], rules: [RecurringRule]) -> [String] {
        subscriptions.map(\.name) + rules.filter { !$0.isFinished }.compactMap(\.note)
    }

    /// 读最近两年多的支出：先按年份粗取一段，精确的天数由识别算法再筛。
    ///
    /// - Parameters:
    ///   - today: 今天的 `YYYYMMDD`。
    ///   - sortBy: 排序；分页读时要给稳定的顺序。
    private static func expensesDescriptor(
        today: Int,
        sortBy: [SortDescriptor<AccountTransaction>]
    ) -> FetchDescriptor<AccountTransaction> {
        let lookbackYears = UserSubscriptionLedgerDetector.lookbackDays / 365 + 1
        return AccountTransaction.bookkeepingEntriesDescriptor(
            from: today - lookbackYears * 10_000,
            through: today,
            entryType: .expense,
            includesKeptApart: true,
            sortBy: sortBy
        )
    }

    /// 一笔支出交给识别算法前的样子：只看按账本币种记、写了备注、不是周期记账生成的。
    ///
    /// - Parameters:
    ///   - transaction: 一笔支出流水。
    ///   - ledgerCurrencyCode: 账本币种。
    /// - Returns: 识别用的支出；不看的为 `nil`。
    private static func expense(
        from transaction: AccountTransaction,
        ledgerCurrencyCode: String
    ) -> UserSubscriptionLedgerExpense? {
        guard transaction.recurringRuleID == nil,
              transaction.currencyCode == ledgerCurrencyCode,
              // 全额退款的金额是 0，不当成扣费
              let amount = transaction.amount, amount > 0,
              let note = transaction.note?.trimmingCharacters(in: .whitespacesAndNewlines),
              !note.isEmpty
        else { return nil }
        return UserSubscriptionLedgerExpense(
            day: transaction.transactionDay,
            amount: amount,
            foreign: transaction.foreignAmount,
            note: note,
            accountID: transaction.accountID,
            categoryKey: transaction.categoryRawValue
        )
    }

    /// 按候选打开编辑页时预填的内容：名称、金额、周期、下次扣费日，扣费渠道按记账的账户猜。
    ///
    /// 开始订阅的日子取规律里最早的一笔；变过价的带上一条价格变化（同一种货币，从新价格那一笔起）。
    ///
    /// - Parameters:
    ///   - candidate: 账本里找出来的疑似订阅。
    ///   - account: 最近一笔记在的账户；已经删掉时为 `nil`。
    ///   - ledgerCurrencyCode: 账本币种，记价格变化时写明货币。
    /// - Returns: 编辑页的预填内容。
    static func draft(
        for candidate: UserSubscriptionLedgerCandidate,
        account: Account?,
        ledgerCurrencyCode: String
    ) -> UserSubscriptionDraft {
        UserSubscriptionDraft(
            name: candidate.name,
            amount: candidate.amount,
            foreign: candidate.foreign,
            frequency: candidate.frequency,
            chargeDay: candidate.nextChargeDay,
            channel: suggestedChannel(note: candidate.name, accountTemplateID: account?.templateID, accountType: account?.accountType),
            bookkeepingAccountID: account?.id,
            bookkeepingCategoryKey: candidate.categoryKey,
            isFromLedger: true,
            startDay: candidate.firstChargeDay,
            priceHistory: priceHistory(for: candidate, ledgerCurrencyCode: ledgerCurrencyCode)
        )
    }

    /// 候选变过价时的那条价格变化；没变过价、或价格对不上时为空。
    ///
    /// - Parameters:
    ///   - candidate: 账本里找出来的疑似订阅。
    ///   - ledgerCurrencyCode: 账本币种；按主货币记的候选用它。
    /// - Returns: 最多一条价格变化。
    static func priceHistory(
        for candidate: UserSubscriptionLedgerCandidate,
        ledgerCurrencyCode: String
    ) -> [UserSubscriptionPriceChange] {
        guard let previous = candidate.previousAmount, let day = candidate.priceChangedDay else { return [] }
        let change = UserSubscriptionPriceChange(
            effectiveDay: day,
            previousAmount: previous,
            amount: candidate.foreign?.amount ?? candidate.amount,
            currencyCode: candidate.foreign?.currencyCode ?? ledgerCurrencyCode
        )
        return change.isValid ? [change] : []
    }

    /// 按备注和记账的账户猜扣费渠道：备注里有苹果、iCloud 的算 App Store，支付宝、花呗算支付宝，
    /// 微信、微信分付算微信支付，别的信用支付（白条、月付）算「其他」，银行卡算官网信用卡，其余算「其他」。
    ///
    /// - Parameters:
    ///   - note: 订阅名称或流水备注。
    ///   - accountTemplateID: 账户模板，例如 `virtualAccount.alipay`。
    ///   - accountType: 账户类型。
    /// - Returns: 猜出来的扣费渠道。
    static func suggestedChannel(
        note: String,
        accountTemplateID: String?,
        accountType: AccountType?
    ) -> UserSubscriptionChannel {
        let lowered = note.lowercased()
        if ["apple", "app store", "appstore", "icloud", "苹果", "蘋果"].contains(where: lowered.contains) {
            return .appStore
        }
        switch accountTemplateID {
        case "virtualAccount.alipay", "creditCard.huabei":
            return .alipay
        case "virtualAccount.wechat", "creditCard.fenfu":
            return .wechat
        default:
            break
        }
        if AccountTemplate.isPayLater(id: accountTemplateID) {
            return .other
        }
        switch accountType {
        case .debitCard, .creditCard:
            return .card
        default:
            return .other
        }
    }
}
