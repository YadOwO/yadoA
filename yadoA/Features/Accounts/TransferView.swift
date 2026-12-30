import SwiftData
import SwiftUI
import UIKit

/// 账户之间转账的表单：选转出、转入账户，填金额、日期和备注，一次保存同时更新两边余额。
///
/// 两个账户余额的币种不同（有一边是外币账户）时就是换汇：转出金额按转出账户的币种，下面多一行到账金额，
/// 按本机汇率自动填，可以改成实际到账的数。
struct TransferView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.calendar) private var calendar
    @FocusState private var focusedField: FocusedField?
    @AccessibilityFocusState private var isSaveErrorFocused: Bool
    @Query private var queriedAccounts: [Account]
    /// 记账偏好，用于读取账户分类顺序。
    @Query private var preferences: [BookkeepingPreference]
    @StateObject private var flow: TransferFlow
    /// 转出金额框的算式。
    @State private var amountCalculator = AmountCalculator()
    /// 到账金额框的算式。
    @State private var counterpartCalculator = AmountCalculator()
    /// 正在选择账户的那一行（「转出」或「转入」的本地化键）；为空时不弹出账户列表。
    @State private var pickingTitleKey: String?

    /// 仅在转账保存成功后交由上层关闭表单并刷新。
    private let onSaved: @MainActor () -> Void

    /// 创建转账表单。
    ///
    /// - Parameters:
    ///   - draft: 预选好账户的草稿；从账户详情进入时当前账户是转出账户。
    ///   - save: 原子保存转账和两边余额的动作。
    ///   - onSaved: 保存成功后的关闭与刷新动作。
    init(
        draft: TransferDraft,
        save: @escaping TransferSaveAction,
        onSaved: @escaping @MainActor () -> Void
    ) {
        self.onSaved = onSaved
        _flow = StateObject(wrappedValue: TransferFlow(draft: draft, saveAction: save))
    }

    var body: some View {
        let accounts = Self.transferableAccounts(queriedAccounts, order: AccountDisplayOrder(preferences: preferences))

        let currencies = transferCurrencies(in: accounts)

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                accountsCard(accounts)
                detailsCard(currencies)
                inlineFeedback
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(text("account.transfer.title"))
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(flow.isSaving)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            LedgerSubmitButton(
                title: text(flow.hasSaveError ? "common.retry" : "common.save"),
                isSaving: flow.isSaving,
                action: submit
            )
            .disabled(!flow.canSubmit(requiresCounterpartAmount: currencies.isExchange))
            .ledgerBottomBar()
            .accessibilityIdentifier("transfer-save")
        }
        // 换汇时按本机汇率自动填到账金额（用户改过就不动）
        .onChange(of: CounterpartSuggestionKey(
            fromAccountID: flow.draft.fromAccountID, toAccountID: flow.draft.toAccountID,
            amountText: flow.draft.amountText, from: currencies.from, to: currencies.to
        ), initial: true) { _, key in
            suggestCounterpartAmount(for: key)
        }
        // 转出账户换了币种：已输入的金额按新币种的小数位重新限一次
        .onChange(of: currencies.from) { _, code in
            flow.limitAmountFractionDigits(BookkeepingCurrency.inputFractionDigits(for: code))
        }
        .task(id: ExchangeRateStore.shared.table?.fetchedAt) {
            suggestCounterpartAmount(for: CounterpartSuggestionKey(
                fromAccountID: flow.draft.fromAccountID, toAccountID: flow.draft.toAccountID,
                amountText: flow.draft.amountText, from: currencies.from, to: currencies.to
            ))
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(text("common.cancel"), systemImage: "xmark") {
                    dismiss()
                }
                .disabled(flow.isSaving)
                .accessibilityIdentifier("transfer-cancel")
            }
            ToolbarItemGroup(placement: .keyboard) {
                if focusedField == .amount {
                    AmountOperatorKeys.keys(
                        identifierPrefix: "transfer",
                        locale: locale,
                        text: amountBinding(currencyCode: currencies.from)
                    )
                } else if focusedField == .counterpartAmount {
                    AmountOperatorKeys.keys(
                        identifierPrefix: "transfer-counterpart",
                        locale: locale,
                        text: counterpartAmountBinding(currencyCode: currencies.to)
                    )
                }
                Spacer()
                Button(text("common.done")) {
                    focusedField = nil
                }
            }
        }
        .task {
            focusedField = .amount
        }
        .paperPage()
    }

    /// 只有启用中、可记账的账户能参与转账；顺序与账户列表一致。
    ///
    /// - Parameters:
    ///   - accounts: 查询到的全部账户。
    ///   - order: 当前账户分类顺序。
    /// - Returns: 可参与转账的账户。
    static func transferableAccounts(_ accounts: [Account], order: AccountDisplayOrder) -> [Account] {
        AccountListPresentation.sorted(accounts, order: order).filter(\.supportsBookkeeping)
    }

    // MARK: - 账户

    /// 转出、转入两行账户和中间的交换按钮。
    private func accountsCard(_ accounts: [Account]) -> some View {
        VStack(spacing: 0) {
            accountRow(
                titleKey: "account.transfer.from",
                selectedID: flow.draft.fromAccountID,
                accounts: accounts,
                identifier: "transfer-from",
                select: flow.selectFromAccount
            )

            ZStack {
                HandDrawnRule(seed: 141)
                    .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .frame(height: 3)
                    .padding(.horizontal, 20)
                    .accessibilityHidden(true)
                Button {
                    // 换汇时两个金额跟着账户互换，先结束算式，免得算式留在另一个币种的框里
                    amountCalculator.finish()
                    counterpartCalculator.finish()
                    flow.swapAccounts()
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(Color(.paperBackground), in: Circle())
                        .overlay {
                            HandDrawnBlob(seed: 142)
                                .stroke(Color.primary.opacity(0.4), lineWidth: 1)
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(flow.isSaving)
                .accessibilityLabel(text("account.transfer.swap"))
                .accessibilityIdentifier("transfer-swap")
            }

            accountRow(
                titleKey: "account.transfer.to",
                selectedID: flow.draft.toAccountID,
                accounts: accounts,
                identifier: "transfer-to",
                select: flow.selectToAccount
            )
        }
        .ledgerFormBorder(seed: 140)
    }

    /// 一行账户选择：左边是「转出 / 转入」，右边是所选账户的图标、名称和余额，点开弹出账户列表换账户。
    private func accountRow(
        titleKey: String,
        selectedID: UUID?,
        accounts: [Account],
        identifier: String,
        select: @escaping @MainActor (UUID) -> Void
    ) -> some View {
        let selected = accounts.first { $0.id == selectedID }
        let presentation = selected.map { AccountListPresentation.row(for: $0, locale: locale) }

        return Button {
            focusedField = nil
            pickingTitleKey = titleKey
        } label: {
            HStack(spacing: 12) {
                Text(text(titleKey))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let presentation {
                    AccountIconView(presentation: presentation.icon)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(presentation.name)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(presentation.formattedAmount)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(text("account.transfer.select_account"))
                        .foregroundStyle(.tint)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .ledgerCardRow()
        }
        .buttonStyle(.plain)
        .disabled(flow.isSaving)
        .accessibilityIdentifier(identifier)
        // 系统菜单只能排一行文字，账户图标和右对齐的余额需要自绘；iPhone 上也保持贴着这一行弹出。
        .popover(
            isPresented: Binding(
                get: { pickingTitleKey == titleKey },
                set: { if !$0, pickingTitleKey == titleKey { pickingTitleKey = nil } }
            ),
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .top
        ) {
            TransferAccountPicker(accounts: accounts, selectedID: selectedID) { accountID in
                select(accountID)
                pickingTitleKey = nil
            }
            .presentationCompactAdaptation(.popover)
            .presentationBackground(Color(.paperBackground))
        }
    }

    // MARK: - 币种

    /// 转出、转入两边余额的币种。
    private struct TransferCurrencies {
        /// 转出账户余额的币种；还没选账户时是账本币种。
        let from: String

        /// 转入账户余额的币种；还没选账户时是账本币种。
        let to: String

        /// 两个账户都选了且币种不同：换汇，要填到账金额。
        let isExchange: Bool
    }

    /// 自动填到账金额要看的输入：两边账户、转出金额和两边币种，任何一个变了都重算。
    /// 账户也要看：换账户会清掉到账金额，换成同币种的账户时币种和金额都不变。
    private struct CounterpartSuggestionKey: Equatable {
        let fromAccountID: UUID?
        let toAccountID: UUID?
        let amountText: String
        let from: String
        let to: String
    }

    /// 当前所选两个账户的币种。
    private func transferCurrencies(in accounts: [Account]) -> TransferCurrencies {
        let from = accounts.first { $0.id == flow.draft.fromAccountID }
        let to = accounts.first { $0.id == flow.draft.toAccountID }
        let fromCode = from?.balanceCurrencyCode ?? currencyCode
        let toCode = to?.balanceCurrencyCode ?? currencyCode
        return TransferCurrencies(from: fromCode, to: toCode, isExchange: from != nil && to != nil && fromCode != toCode)
    }

    /// 按本机汇率算到账金额交给草稿；同币种、没填金额或没有汇率时填空。
    private func suggestCounterpartAmount(for key: CounterpartSuggestionKey) {
        guard key.from != key.to,
              let amount = AccountAmountParser.cnyAmount(fromNormalized: key.amountText), amount > 0,
              let rate = ExchangeRateStore.shared.rate(from: key.from, to: key.to)
        else {
            flow.suggestCounterpartAmount("")
            return
        }
        let converted = ForeignAmount.converting(amount, rate: rate, into: key.to)
        var value = converted
        flow.suggestCounterpartAmount(converted > 0 ? NSDecimalString(&value, Locale(identifier: "en_US_POSIX")) : "")
    }

    // MARK: - 金额、日期与备注

    /// 金额写在横线上，换汇时下面多一行到账金额，再下面是日期和备注。
    private func detailsCard(_ currencies: TransferCurrencies) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(text(currencies.isExchange ? "account.transfer.amount_out" : "account.transfer.amount"))
                    .font(.system(.headline, design: .serif))
                Spacer(minLength: 8)
                // 外币账户转账时写出币种，免得把欧元当成主货币填
                if currencies.from != currencyCode || currencies.isExchange {
                    Text(verbatim: currencies.from)
                        .font(.system(.footnote, design: .serif, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            TextField(
                text("account.transfer.amount"),
                text: amountBinding(currencyCode: currencies.from),
                prompt: Text(verbatim: "0")
            )
            .font(.system(.largeTitle, design: .serif, weight: .medium))
            .monospacedDigit()
            .keyboardType(.decimalPad)
            .focused($focusedField, equals: .amount)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.55)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 56)
            .accessibilityIdentifier("transfer-amount")
            // 离开金额框时算式已经算完，输入框换成结果
            .onChange(of: focusedField) { _, field in
                if field != .amount { amountCalculator.finish() }
                if field != .counterpartAmount { counterpartCalculator.finish() }
            }

            HandDrawnRule(seed: 143)
                .stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                .frame(height: 3)
                .accessibilityHidden(true)

            AmountExpressionResult(
                result: amountCalculator.result,
                currencyCode: currencies.from,
                identifierPrefix: "transfer"
            )

            if currencies.isExchange {
                counterpartAmountRow(currencies)
            }

            DatePicker(
                selection: Binding(
                    get: { transactionDate },
                    set: { flow.updateTransactionDay(TransactionDay.encode($0, calendar: calendar)) }
                ),
                displayedComponents: .date
            ) {
                Text(text("expense.entry.date"))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .disabled(flow.isSaving)
            .accessibilityIdentifier("transfer-date")

            TextField(
                text("account.transfer.note.placeholder"),
                text: Binding(
                    get: { flow.draft.note },
                    set: {
                        isSaveErrorFocused = false
                        flow.updateNote($0)
                    }
                ),
                axis: .vertical
            )
            .focused($focusedField, equals: .note)
            .lineLimit(1...4)
            .frame(minHeight: 44)
            .accessibilityIdentifier("transfer-note")
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .ledgerFormBorder(seed: 144)
    }

    /// 转出金额框的文字：正在输入算式时显示算式，结果实时写进草稿。
    ///
    /// - Parameter currencyCode: 转出账户余额的币种，决定能填几位小数。
    private func amountBinding(currencyCode: String) -> Binding<String> {
        Binding(
            get: { amountCalculator.expression ?? flow.draft.amountText },
            set: { input in
                isSaveErrorFocused = false
                let fractionDigits = BookkeepingCurrency.inputFractionDigits(for: currencyCode)
                guard let amountText = amountCalculator.receive(
                    input,
                    decimalSeparator: locale.decimalSeparator ?? ".",
                    fractionDigits: fractionDigits
                ) else { return }
                flow.updateAmountText(amountText, decimalSeparator: ".", fractionDigits: fractionDigits)
            }
        )
    }

    /// 到账金额框的文字，规则同转出金额。
    ///
    /// - Parameter currencyCode: 转入账户余额的币种，决定能填几位小数。
    private func counterpartAmountBinding(currencyCode: String) -> Binding<String> {
        Binding(
            get: { counterpartCalculator.expression ?? flow.draft.counterpartAmountText },
            set: { input in
                isSaveErrorFocused = false
                let fractionDigits = BookkeepingCurrency.inputFractionDigits(for: currencyCode)
                guard let amountText = counterpartCalculator.receive(
                    input,
                    decimalSeparator: locale.decimalSeparator ?? ".",
                    fractionDigits: fractionDigits
                ) else { return }
                flow.updateCounterpartAmountText(amountText, decimalSeparator: ".", fractionDigits: fractionDigits)
            }
        )
    }

    /// 换汇时的到账金额：按转入账户的币种填，下面写两个金额对出来的汇率。
    private func counterpartAmountRow(_ currencies: TransferCurrencies) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(text("account.transfer.amount_in"))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                TextField(
                    text("account.transfer.amount_in"),
                    text: counterpartAmountBinding(currencyCode: currencies.to),
                    prompt: Text(verbatim: "0")
                )
                .font(.system(.title3, design: .serif, weight: .medium))
                .monospacedDigit()
                .keyboardType(.decimalPad)
                .focused($focusedField, equals: .counterpartAmount)
                .multilineTextAlignment(.trailing)
                .accessibilityIdentifier("transfer-counterpart-amount")
                Text(verbatim: currencies.to)
                    .font(.system(.footnote, design: .serif, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)

            AmountExpressionResult(
                result: counterpartCalculator.result,
                currencyCode: currencies.to,
                identifierPrefix: "transfer-counterpart",
                alignment: .trailing
            )

            Text(exchangeRateHint(currencies))
                .font(.system(.footnote, design: .serif).monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("transfer-exchange-rate")
        }
    }

    /// 到账金额下面的小字：两个金额都填了时写它们对出来的汇率，否则写本机汇率；都没有时提示自己填。
    private func exchangeRateHint(_ currencies: TransferCurrencies) -> String {
        if let amount = flow.draft.amount,
           let received = flow.draft.counterpartAmount,
           let rate = ForeignAmount.rate(from: amount, to: received) {
            return ExchangeRateFormatting.rateText(from: currencies.from, to: currencies.to, rate: rate, locale: locale)
        }
        if let rate = ExchangeRateStore.shared.rate(from: currencies.from, to: currencies.to) {
            return ExchangeRateFormatting.rateText(from: currencies.from, to: currencies.to, rate: rate, locale: locale)
        }
        return text("account.transfer.rate_missing")
    }

    /// 草稿记账日对应的日期；无法解析时退回今天。
    private var transactionDate: Date {
        TransactionDay.date(from: flow.draft.transactionDay, calendar: calendar, locale: locale) ?? .now
    }

    /// 保存失败后保留草稿，并把 VoiceOver 焦点移到错误提示。
    @ViewBuilder
    private var inlineFeedback: some View {
        if flow.hasSaveError {
            Label(text("account.transfer.save_failed"), systemImage: "exclamationmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(Color(.ledgerRed))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityFocused($isSaveErrorFocused)
                .accessibilityIdentifier("transfer-save-error")
        }
    }

    // MARK: - 提交

    /// 提交草稿；成功后给触感和播报，失败后把焦点移到错误提示。
    private func submit() {
        focusedField = nil
        Task {
            await flow.submit {
                AppHaptics.play(.success)
                UIAccessibility.post(notification: .announcement, argument: text("account.transfer.save_succeeded"))
                onSaved()
            }
            if flow.hasSaveError {
                AppHaptics.play(.error)
                await Task.yield()
                isSaveErrorFocused = true
                UIAccessibility.post(notification: .announcement, argument: text("account.transfer.save_failed"))
            }
        }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }

    /// 表单内可唤起系统键盘的输入区域。
    private enum FocusedField: Hashable {
        case amount
        case counterpartAmount
        case note
    }
}

/// 转账表单里弹出的账户列表：每行是账户图标、名称和右对齐的余额，当前选中的打勾。
private struct TransferAccountPicker: View {
    @Environment(\.locale) private var locale

    /// 可参与转账的账户，顺序与账户列表一致。
    let accounts: [Account]

    /// 这一行当前选中的账户。
    let selectedID: UUID?

    /// 选中某个账户。
    let onSelect: (UUID) -> Void

    var body: some View {
        // 账户不多时按内容高度弹出；放不下时才在弹层里滚动。
        ViewThatFits(in: .vertical) {
            list
            ScrollView {
                list
            }
        }
        .frame(minWidth: 300, idealWidth: 320)
    }

    /// 全部账户行。
    private var list: some View {
        VStack(spacing: 0) {
            ForEach(accounts) { account in
                option(for: account)
            }
        }
        .padding(.vertical, 6)
    }

    /// 一个账户选项。
    private func option(for account: Account) -> some View {
        let row = AccountListPresentation.row(for: account, locale: locale)
        let isSelected = account.id == selectedID
        return Button {
            onSelect(account.id)
        } label: {
            HStack(spacing: 12) {
                AccountIconView(presentation: row.icon)
                Text(row.name)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 16)
                // 欠款与账户页一样用负向色，其余余额保持灰色。
                Text(row.formattedAmount)
                    .font(.body.monospacedDigit())
                    .amountTone(row.amountTone)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                // 不论是否选中都占住勾的位置，余额才能上下对齐。
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tint)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("transfer-account-option-\(account.id.uuidString)")
    }
}
