import SwiftUI

/// 记账金额下面的币种按钮和折算说明，记账、编辑流水、周期记账、订阅共用。
///
/// - 平时只有一个小小的币种代码按钮（例如「USD ⌄」），点开选币种。
/// - 选了外币后多一行「≈ US$21.63 · 1 EUR = 1.0815 USD」，点它可以填卡上实际扣的主货币金额；
///   本机没有这个币的汇率时这一行改成提示，点它同样去填主货币金额。
/// 选币种和填金额的弹层由这个视图自己管，结果通过回调交给调用方的草稿。
/// 外币是会员功能：非会员还按主货币记时，点币种按钮先弹外币记账的会员功能演示；已经是外币的记录照常能换币种、改金额。
/// 记到外币账户上时币种跟着账户走（`lockedCurrencyCode`）：按钮只显示币种、点不开，折算那一行照常能改。
struct EntryCurrencyControls: View {
    @Environment(\.locale) private var locale
    /// 会员状态；预览中没有注入时为 nil，按会员处理、不锁。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 主货币（账本币种）代码。
    let mainCurrencyCode: String

    /// 选的外币和汇率；为空表示按主货币记。
    let selection: ForeignCurrencySelection?

    /// 已填的金额（选了外币时是原币金额）；还没填或不合法时为空。
    let amount: Decimal?

    /// 自动化标识前缀，沿用所在表单的前缀。
    let identifierPrefix: String

    /// 选的是外币账户时它的币种：币种按钮锁住，不能换；为空时照常可选。
    var lockedCurrencyCode: String? = nil

    /// 打开选币种或填金额前调用，表单借此收起键盘、结束算式。
    var onWillPresent: () -> Void = {}

    /// 用户点了金额框，没填金额就想填折算金额时调用，让表单把焦点放回金额框。
    var onNeedsAmount: () -> Void = {}

    /// 选了币种：`nil` 表示回到主货币，否则是外币和本机算出的汇率（可能为空）。
    let onSelectCurrency: (ForeignCurrencySelection?) -> Void

    /// 用户填了主货币金额，反算出的新汇率。
    let onUpdateRate: (Decimal) -> Void

    /// 点「有退款」；为空时不显示这个入口。
    var onAddRefund: (() -> Void)? = nil

    @State private var isPresentingPicker = false
    /// 是否打开外币记账的会员功能演示。
    @State private var isPresentingFeaturePreview = false
    /// 正在填主货币金额；为空时不弹出。
    @State private var convertedAmountRequest: ConvertedAmountRequest?

    /// 本机汇率；读它的 `table` 会让汇率更新后这一行跟着刷新。
    private var rates: ExchangeRateStore { .shared }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                currencyButton
                if let onAddRefund {
                    Rectangle()
                        .fill(Color.primary.opacity(0.2))
                        .frame(width: 1, height: 11)
                        .accessibilityHidden(true)
                    refundButton(onAddRefund)
                }
            }
            if let selection {
                conversionLine(selection)
            }
        }
        .sheet(isPresented: $isPresentingPicker) {
            LedgerCurrencyPicker(
                selection: selection?.currencyCode ?? mainCurrencyCode,
                titleKey: "currency.entry.picker.title",
                leadingGroups: [
                    CurrencyPickerGroup(titleKey: "currency.entry.picker.main", codes: [mainCurrencyCode]),
                    CurrencyPickerGroup(
                        titleKey: "currency.entry.picker.recent",
                        codes: rates.recentForeignCodes.filter { $0 != mainCurrencyCode }
                    ),
                ],
                identifierPrefix: "\(identifierPrefix)-currency-picker"
            ) { code in
                isPresentingPicker = false
                AppHaptics.play(.selection)
                if code == mainCurrencyCode {
                    onSelectCurrency(nil)
                } else {
                    onSelectCurrency(
                        ForeignCurrencySelection(
                            currencyCode: code,
                            rate: rates.rate(from: code, to: mainCurrencyCode)
                        )
                    )
                }
            }
            .task { await rates.refreshIfStale() }
        }
        .membershipFeaturePreview(.foreignCurrency, isPresented: $isPresentingFeaturePreview)
        .sheet(item: $convertedAmountRequest) { request in
            ConvertedAmountSheet(
                message: convertedAmountMessage,
                currencyCode: mainCurrencyCode,
                identifierPrefix: identifierPrefix,
                initialText: request.initialText,
                rate: { converted in amount.flatMap { ForeignAmount.rate(from: $0, to: converted) } },
                onSave: onUpdateRate
            )
        }
    }

    /// 币种代码加一个向下的小箭头；平时是灰色小字，不抢金额的位置。锁在外币账户的币种上时没有箭头、点不开。
    private var currencyButton: some View {
        Button {
            onWillPresent()
            if selection == nil, membership?.isMember == false {
                isPresentingFeaturePreview = true
            } else {
                isPresentingPicker = true
            }
        } label: {
            HStack(spacing: 3) {
                Text(verbatim: lockedCurrencyCode ?? selection?.currencyCode ?? mainCurrencyCode)
                if lockedCurrencyCode == nil {
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
            }
            .font(.system(.footnote, design: .serif, weight: .medium))
            .foregroundStyle(selection == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
            .frame(minWidth: 44, minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(lockedCurrencyCode != nil)
        .featureDemoTapTarget("\(identifierPrefix)-currency")
        .accessibilityLabel(text("currency.entry.button"))
        .accessibilityValue(
            BookkeepingCurrency.displayName(
                for: lockedCurrencyCode ?? selection?.currencyCode ?? mainCurrencyCode,
                locale: locale
            )
        )
        .accessibilityHint(lockedCurrencyCode == nil ? "" : text("currency.entry.locked_hint"))
        .accessibilityIdentifier("\(identifierPrefix)-currency")
    }

    /// 「有退款」：和币种按钮一样的灰色小字，用不到的人不会被它打扰。
    private func refundButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text("expense.refund.add"))
                .font(.system(.footnote, design: .serif, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .frame(minWidth: 44, minHeight: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(identifierPrefix)-add-refund")
    }

    /// 折算说明：有汇率时是「≈ 主货币金额 · 1 外币 = 汇率 主货币」，没有时是提示。点它填主货币金额。
    private func conversionLine(_ selection: ForeignCurrencySelection) -> some View {
        Button {
            guard let amount else {
                onNeedsAmount()
                return
            }
            onWillPresent()
            // 按当前语言的小数点写，不加千分位，用户可以直接改
            let digits = BookkeepingCurrency.inputFractionDigits(for: mainCurrencyCode)
            let initialText = selection.rate.map {
                ForeignAmount.converting(amount, rate: $0, into: mainCurrencyCode)
                    .formatted(.number.precision(.fractionLength(0 ... digits)).grouping(.never).locale(locale))
            } ?? ""
            convertedAmountRequest = ConvertedAmountRequest(initialText: initialText)
        } label: {
            Group {
                if let rate = selection.rate {
                    Text(verbatim: conversionText(code: selection.currencyCode, rate: rate))
                        .foregroundStyle(.secondary)
                } else {
                    Text(
                        String(
                            format: text("currency.entry.rate_missing"),
                            locale: locale,
                            BookkeepingCurrency.displayName(for: selection.currencyCode, locale: locale),
                            BookkeepingCurrency.displayName(for: mainCurrencyCode, locale: locale)
                        )
                    )
                    .foregroundStyle(Color(.ledgerRed))
                }
            }
            .font(.system(.footnote, design: .serif).monospacedDigit())
            .multilineTextAlignment(.center)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(text("currency.entry.converted.hint"))
        .accessibilityIdentifier("\(identifierPrefix)-conversion")
    }

    /// 「≈ US$21.63 · 1 EUR = 1.0815 USD」；还没填金额时只有汇率那一半。
    private func conversionText(code: String, rate: Decimal) -> String {
        let rateText = ExchangeRateFormatting.rateText(from: code, to: mainCurrencyCode, rate: rate, locale: locale)
        guard let amount else { return rateText }
        let converted = ForeignAmount.converting(amount, rate: rate, into: mainCurrencyCode)
        return "≈ \(converted.formattedCurrency(locale: locale, currencyCode: mainCurrencyCode)) · \(rateText)"
    }

    /// 填主货币金额弹层的说明：现在按哪个汇率折算、什么时候该改。
    private var convertedAmountMessage: String {
        guard let selection else { return "" }
        guard let rate = selection.rate else {
            return String(
                format: text("currency.entry.converted.message_no_rate"),
                locale: locale,
                BookkeepingCurrency.displayName(for: mainCurrencyCode, locale: locale)
            )
        }
        return String(
            format: text("currency.entry.converted.message"),
            locale: locale,
            ExchangeRateFormatting.rateText(from: selection.currencyCode, to: mainCurrencyCode, rate: rate, locale: locale)
        )
    }

    /// 按当前应用语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 打开一次「记入金额」弹层。
private struct ConvertedAmountRequest: Identifiable {
    /// 每次打开都是新的一份。
    let id = UUID()

    /// 预填的主货币金额，用当前语言的小数点；没有汇率时为空字符串。
    let initialText: String
}

/// 「记入金额」弹层：填卡上实际扣的主货币金额，和其他金额框一样能写算式。
///
/// 系统弹窗里的输入框放不了键盘上方的加减乘除，所以用半屏弹层。
private struct ConvertedAmountSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    /// 说明：现在按哪个汇率折算、什么时候该改。
    let message: String

    /// 主货币代码。
    let currencyCode: String

    /// 自动化标识前缀，沿用所在表单的前缀。
    let identifierPrefix: String

    /// 按填的主货币金额反算汇率；算不出来时为空。
    let rate: (Decimal) -> Decimal?

    /// 保存反算出的汇率。
    let onSave: (Decimal) -> Void

    /// 金额文字，使用当前语言的小数点。
    @State private var amountText: String
    /// 金额框的算式。
    @State private var calculator = AmountCalculator()
    @FocusState private var isFocused: Bool

    init(
        message: String,
        currencyCode: String,
        identifierPrefix: String,
        initialText: String,
        rate: @escaping (Decimal) -> Decimal?,
        onSave: @escaping (Decimal) -> Void
    ) {
        self.message = message
        self.currencyCode = currencyCode
        self.identifierPrefix = identifierPrefix
        self.rate = rate
        self.onSave = onSave
        _amountText = State(initialValue: initialText)
    }

    var body: some View {
        NavigationStack {
            LedgerFormPage {
                VStack(spacing: 10) {
                    amountField
                    HandDrawnRule(seed: 151)
                        .stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                        .frame(height: 3)
                        .accessibilityHidden(true)
                    AmountExpressionResult(
                        result: calculator.result,
                        currencyCode: currencyCode,
                        identifierPrefix: "\(identifierPrefix)-converted"
                    )
                }
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .navigationTitle(text("currency.entry.converted.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.cancel"), systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(text("common.save"), systemImage: "checkmark", action: save)
                        .disabled(newRate == nil)
                        .accessibilityIdentifier("\(identifierPrefix)-converted-save")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    AmountOperatorKeys.keys(
                        identifierPrefix: "\(identifierPrefix)-converted",
                        locale: locale,
                        text: amountBinding
                    )
                    Spacer()
                    Button(text("common.done")) { isFocused = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task { isFocused = true }
    }

    /// 写在横线上的大号金额。
    private var amountField: some View {
        TextField(
            text("currency.entry.converted.placeholder"),
            text: amountBinding,
            prompt: Text(verbatim: "0")
        )
        .font(.system(.largeTitle, design: .serif, weight: .medium))
        .monospacedDigit()
        .keyboardType(.decimalPad)
        .focused($isFocused)
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.55)
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 56)
        .accessibilityIdentifier("\(identifierPrefix)-converted-input")
        // 收起键盘时算式已经算完，输入框换成结果
        .onChange(of: isFocused) { _, isFocused in
            if !isFocused { calculator.finish() }
        }
    }

    /// 主货币允许的小数位数。
    private var fractionDigits: Int {
        BookkeepingCurrency.inputFractionDigits(for: currencyCode)
    }

    /// 金额框的文字：正在输入算式时显示算式，结果实时写进 `amountText`。
    private var amountBinding: Binding<String> {
        let decimalSeparator = locale.decimalSeparator ?? "."
        return Binding(
            get: {
                calculator.expression.map {
                    AmountExpression.localizedText($0, decimalSeparator: decimalSeparator)
                } ?? amountText
            },
            set: { input in
                guard let received = calculator.receive(
                    input, decimalSeparator: decimalSeparator, fractionDigits: fractionDigits
                ),
                    let normalized = AccountAmountParser.normalizedLiveAmountText(
                        received, decimalSeparator: ".", fractionDigits: fractionDigits
                    )
                else { return }
                amountText = AmountExpression.localizedText(normalized, decimalSeparator: decimalSeparator)
            }
        )
    }

    /// 按现在填的金额反算出的汇率；金额不合法时为空，不能保存。
    private var newRate: Decimal? {
        AccountAmountParser.amount(from: amountText, locale: locale, fractionDigits: fractionDigits)
            .flatMap(rate)
    }

    /// 保存汇率并关掉弹层。
    private func save() {
        guard let newRate else { return }
        AppHaptics.play(.selection)
        onSave(newRate)
        dismiss()
    }

    /// 按当前应用语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 汇率和原币金额的显示写法，表单、列表、详情共用。
enum ExchangeRateFormatting {
    /// 「1 EUR = 1.0815 USD」：汇率最多显示 6 位有效数字，太小的汇率（例如 1 JPY）也看得清。
    ///
    /// - Parameters:
    ///   - from: 原币代码。
    ///   - to: 主货币代码。
    ///   - rate: 1 原币折合多少主货币。
    ///   - locale: 决定小数点写法的语言环境。
    /// - Returns: 汇率说明。
    static func rateText(from: String, to: String, rate: Decimal, locale: Locale) -> String {
        let value = rate.formatted(.number.precision(.significantDigits(1 ... 6)).locale(locale))
        return "1 \(from) = \(value) \(to)"
    }

    /// 原币金额，例如「€20.00」「¥3,000」，列表小字和详情用。
    ///
    /// - Parameters:
    ///   - foreign: 原币信息。
    ///   - locale: 语言环境。
    /// - Returns: 带原币符号的金额。
    static func originalAmountText(_ foreign: ForeignAmount, locale: Locale) -> String {
        foreign.amount.formattedCurrency(locale: locale, currencyCode: foreign.currencyCode)
    }
}
