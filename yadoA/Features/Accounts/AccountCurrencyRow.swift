import SwiftUI

/// 新建、编辑账户表单里的「币种」一行：默认是账本币种，点开选别的币种就建成外币账户。
///
/// 外币账户是会员功能：非会员还没选外币时，点这一行先弹外币的会员功能演示，不打开选币种页；
/// 已经是外币账户的（以前开通过会员时建的）照常能改回或换币种。账户有流水以后不能再改，这一行只显示币种、点不开。
/// 规则见 `docs/rules/multi-currency-rules.md`。
struct AccountCurrencyRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    /// 会员状态；预览中没有注入时为 nil，按会员处理、不锁。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 选的外币；为空表示账本币种（普通账户）。
    @Binding var foreignCurrencyCode: String?

    /// 账户已经有流水、不能再改币种时为 `true`。
    var isLocked = false

    /// 自动化标识前缀。
    let identifierPrefix: String

    @State private var isPresentingPicker = false
    /// 是否打开外币的会员功能演示。
    @State private var isPresentingFeaturePreview = false

    var body: some View {
        Button {
            if foreignCurrencyCode == nil, membership?.isMember == false {
                isPresentingFeaturePreview = true
            } else {
                isPresentingPicker = true
            }
        } label: {
            LedgerFormRow(title: text("account.currency.title")) {
                HStack(spacing: 6) {
                    Text(verbatim: valueText)
                        .foregroundStyle(foreignCurrencyCode == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
                    if !isLocked {
                        if foreignCurrencyCode == nil, membership?.isMember == false {
                            MembershipBadge()
                        }
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLocked)
        .accessibilityHint(isLocked ? text("account.currency.locked_hint") : "")
        .accessibilityIdentifier("\(identifierPrefix)-currency")
        .sheet(isPresented: $isPresentingPicker) {
            LedgerCurrencyPicker(
                selection: foreignCurrencyCode ?? ledgerCurrencyCode,
                titleKey: "account.currency.picker.title",
                leadingGroups: [
                    CurrencyPickerGroup(titleKey: "currency.entry.picker.main", codes: [ledgerCurrencyCode]),
                    CurrencyPickerGroup(
                        titleKey: "currency.entry.picker.recent",
                        codes: ExchangeRateStore.shared.recentForeignCodes.filter { $0 != ledgerCurrencyCode }
                    ),
                ],
                identifierPrefix: "\(identifierPrefix)-currency-picker"
            ) { code in
                isPresentingPicker = false
                AppHaptics.play(.selection)
                foreignCurrencyCode = code == ledgerCurrencyCode ? nil : code
            }
            .task { await ExchangeRateStore.shared.refreshIfStale() }
        }
        .membershipFeaturePreview(.foreignCurrency, isPresented: $isPresentingFeaturePreview)
    }

    /// 「EUR · 欧元」；账本币种时后面加「主货币」。
    private var valueText: String {
        let code = foreignCurrencyCode ?? ledgerCurrencyCode
        let name = BookkeepingCurrency.displayName(for: code, locale: locale)
        return foreignCurrencyCode == nil
            ? AccountLocalization.formatted("account.currency.main_format", value: "\(code) · \(name)", locale: locale)
            : "\(code) · \(name)"
    }

    /// 按当前应用语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 外币账户期初余额下面的一行小字：「≈ ¥3,580.00 · 1 EUR = 7.16 CNY」，让用户知道总资产按汇率折算。
struct AccountOpeningConversionHint: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode

    /// 外币账户的币种。
    let currencyCode: String

    /// 填的期初余额；还没填或不合法时为空，只写汇率。
    let amount: Decimal?

    var body: some View {
        Text(verbatim: hintText)
            .font(.system(.footnote, design: .serif).monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .accessibilityIdentifier("account-opening-conversion")
    }

    /// 有汇率时写折算和汇率，没有时提示总资产暂时不算它。
    private var hintText: String {
        guard let rate = ExchangeRateStore.shared.rate(from: currencyCode, to: ledgerCurrencyCode) else {
            return AccountLocalization.string("account.currency.rate_missing", locale: locale)
        }
        let rateText = ExchangeRateFormatting.rateText(from: currencyCode, to: ledgerCurrencyCode, rate: rate, locale: locale)
        guard let amount, amount > 0 else { return rateText }
        let converted = ForeignAmount.converting(amount, rate: rate, into: ledgerCurrencyCode)
        return "≈ \(converted.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode)) · \(rateText)"
    }
}
