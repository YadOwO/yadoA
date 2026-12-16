import Foundation
import SwiftData

/// 订阅页读账本找疑似订阅：取最近两年多的支出交给 `UserSubscriptionLedgerDetector`，全在本机算。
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
        // 先按年份粗取一段，精确的天数由识别算法再筛
        let lookbackYears = UserSubscriptionLedgerDetector.lookbackDays / 365 + 1
        let descriptor = AccountTransaction.bookkeepingEntriesDescriptor(
            from: today - lookbackYears * 10_000,
            through: today,
            entryType: .expense,
            sortBy: []
        )
        // 只是给用户的提示，读失败就当没找到，不打扰
        guard let transactions = try? context.fetch(descriptor) else { return [] }
        let expenses = transactions.compactMap { transaction -> UserSubscriptionLedgerExpense? in
            guard transaction.recurringRuleID == nil,
                  transaction.currencyCode == ledgerCurrencyCode,
                  let amount = transaction.amount,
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
        let ruleNotes = rules.filter { !$0.isFinished }.compactMap(\.note)
        return UserSubscriptionLedgerDetector.candidates(
            expenses: expenses,
            existingNames: subscriptions.map(\.name) + ruleNotes,
            dismissedKeys: dismissedKeys,
            today: today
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

    /// 按备注和记账的账户猜扣费渠道：备注里有苹果、iCloud 的算 App Store，支付宝、花呗算支付宝，微信算微信支付，
    /// 银行卡算官网信用卡，其余算「其他」。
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
        case "virtualAccount.wechat":
            return .wechat
        default:
            break
        }
        switch accountType {
        case .debitCard, .creditCard:
            return .card
        default:
            return .other
        }
    }
}
