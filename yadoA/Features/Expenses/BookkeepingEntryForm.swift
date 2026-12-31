import SwiftData
import SwiftUI
import UIKit

/// 新增与编辑两个入口在同一套票据页面上的差异。
struct BookkeepingEntryFormConfiguration {
    /// 收支方向选择器的自动化标识。
    let typeIdentifier: String

    /// 其余控件自动化标识的稳定前缀。
    let identifierPrefix: String

    /// 票据下方的补充说明文案键；为空时不展示。
    let footnoteKey: String?

    /// 保存失败提示的文案键。
    let saveFailedKey: String

    /// 保存成功后 VoiceOver 播报的文案键。
    let saveSucceededKey: String

    /// 是否按"当前余额减去金额"提示余额不足；编辑时原金额已经入账，这个算法不成立。
    let warnsInsufficientBalance: Bool

    /// 日期一行的项目名文案键。
    var dateLabelKey = "expense.entry.date"

    /// 日期是否只能选今天及以后；周期记账的下一期不能选过去，否则一保存就补记好几笔。
    var startsFromToday = false

    /// 有没有「账本」一行；周期记账到期总是记到日常，不出这一行。
    var showsSmallLedger = true

    /// 页面排版：整页票据，或首页点一行弹出的半屏小票。
    var layout = BookkeepingEntryFormLayout.page

    /// 新增一笔记账。
    static let entry = BookkeepingEntryFormConfiguration(
        typeIdentifier: "bookkeeping-entry-type",
        identifierPrefix: "expense-entry",
        footnoteKey: nil,
        saveFailedKey: "expense.entry.save_failed",
        saveSucceededKey: "bookkeeping.entry.save_succeeded",
        warnsInsufficientBalance: true
    )

    /// 编辑一笔已有流水。
    static let edit = BookkeepingEntryFormConfiguration(
        typeIdentifier: "expense-edit-type",
        identifierPrefix: "expense-edit",
        footnoteKey: "bookkeeping.edit.balance_hint",
        saveFailedKey: "expense.edit.save_failed",
        saveSucceededKey: "expense.edit.save_succeeded",
        warnsInsufficientBalance: false
    )

    /// 首页点一行弹出的半屏小票：直接改金额、备注和分类，保存放在右上角。
    static let quickEdit = BookkeepingEntryFormConfiguration(
        typeIdentifier: "quick-edit-type",
        identifierPrefix: "quick-edit",
        footnoteKey: nil,
        saveFailedKey: "expense.edit.save_failed",
        saveSucceededKey: "expense.edit.save_succeeded",
        warnsInsufficientBalance: false,
        layout: .sheet
    )

    /// 新建或修改一条周期记账。
    static let recurring = BookkeepingEntryFormConfiguration(
        typeIdentifier: "recurring-edit-type",
        identifierPrefix: "recurring-edit",
        footnoteKey: "recurring.edit.footnote",
        saveFailedKey: "recurring.edit.save_failed",
        saveSucceededKey: "recurring.edit.save_succeeded",
        warnsInsufficientBalance: false,
        dateLabelKey: "recurring.edit.next_date",
        startsFromToday: true,
        showsSmallLedger: false
    )
}

/// 票据页面里可唤起系统键盘的输入区域。
enum BookkeepingEntryFormField: Hashable {
    /// 金额。
    case amount

    /// 退款金额。
    case refund

    /// 备注。
    case note
}

/// 票据页面的两种排版。
enum BookkeepingEntryFormLayout {
    /// 整页票据：上方切换收支方向，分类是一个大按钮，底部常驻保存按钮。
    case page

    /// 半屏小票：分类排成一行可以直接点换，收支方向放进「更多」分类面板；
    /// 打开时可以直接停在金额或备注上并整段选中（首页点的是哪一项），否则不弹键盘；保存放在导航栏右上角和键盘上方，不占底部。
    case sheet
}

/// 新增记账与编辑记账共用的票据页面。
///
/// 版式与记账详情的收据一致：上半是分类和金额，一条线之后逐行写备注、账户和日期，
/// 区别只在于这里的每一项都可以填写。备注决定列表主行，所以紧跟金额，账户和日期多用默认值放在后面。导航标题、取消按钮等入口差异由外层页面负责。
/// `Accessory` 是接在日期后面的额外几行，周期记账用它放重复频率和结束日期。
struct BookkeepingEntryForm<Flow: BookkeepingEntryFormFlow, Accessory: View>: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var accounts: [Account]
    @Query private var categories: [BookkeepingCategory]
    /// 全部小账本；一本都没建过时不出「账本」一行，没用多账本的人看到的和以前一样。
    @Query(sort: \SmallLedger.createdAt) private var smallLedgers: [SmallLedger]
    @FocusState private var focusedField: BookkeepingEntryFormField?
    @ObservedObject private var flow: Flow
    @State private var isPresentingCategorySelection = false
    @State private var hasHandledInitialPresentation = false
    @State private var shouldFocusAmountAfterCategorySelection = false
    @State private var isPresentingAccountSelection = false
    @State private var hasAccountCreationError = false
    /// 截图预览默认收起，优先为金额和分类保留可见空间。
    @State private var isScreenshotExpanded = false
    /// 金额框的算式：结果实时写入草稿，离开金额框后输入框换成结果。
    @State private var amountCalculator = AmountCalculator()
    /// 退款框的算式，规则同金额框。
    @State private var refundCalculator = AmountCalculator()
    /// 金额框的选区；从首页点金额打开半屏小票时整段选中，直接输入即替换旧值。
    @State private var amountSelection: TextSelection?
    /// 备注框的选区；从首页点备注打开半屏小票时整段选中。
    @State private var noteSelection: TextSelection?
    /// 打开时要整段选中、但还没等到它真正获得焦点的输入框；选过一次就清掉，之后点输入框按系统默认放光标。
    @State private var pendingInitialSelection: BookkeepingEntryFormField?

    /// 当前入口的标识与文案配置。
    private let configuration: BookkeepingEntryFormConfiguration
    /// 快捷指令传入的临时参考图，不作为流水附件持久化。
    private let screenshot: UIImage?
    /// 进入页面后是否先处理分类：未选分类时弹出选择面板，已选时直接聚焦金额。
    private let startsWithCategorySelection: Bool
    /// 保存成功并完成反馈后的收尾动作。
    private let onSaved: @MainActor () -> Void
    /// 首次进入时、决定是否弹出分类面板之前调用，外层可在这里补全草稿。
    private let prepareInitialDraft: @MainActor () -> Void
    /// 接在日期后面的额外几行。
    private let accessory: Accessory
    /// 半屏小票打开时直接聚焦并整段选中的输入框；为空时不弹键盘。整页票据忽略它。
    private let initialFocus: BookkeepingEntryFormField?

    /// 创建票据页面。
    ///
    /// - Parameters:
    ///   - flow: 外层持有的草稿流程。
    ///   - configuration: 当前入口的标识与文案配置。
    ///   - screenshot: 截图入口的参考图片，为空时不展示预览。
    ///   - startsWithCategorySelection: 进入页面后是否先引导选择分类。
    ///   - onSaved: 保存成功后的收尾动作，通常是关闭页面。
    ///   - prepareInitialDraft: 首次进入时补全草稿的动作，例如预选最近分类。
    ///   - initialFocus: 半屏小票打开时直接聚焦并整段选中的输入框；为空时不弹键盘。
    ///   - accessory: 接在日期后面的额外几行。
    init(
        flow: Flow,
        configuration: BookkeepingEntryFormConfiguration,
        screenshot: UIImage? = nil,
        startsWithCategorySelection: Bool = false,
        onSaved: @escaping @MainActor () -> Void,
        prepareInitialDraft: @escaping @MainActor () -> Void = {},
        initialFocus: BookkeepingEntryFormField? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.initialFocus = initialFocus
        self.flow = flow
        self.configuration = configuration
        self.screenshot = screenshot
        self.startsWithCategorySelection = startsWithCategorySelection
        self.onSaved = onSaved
        self.prepareInitialDraft = prepareInitialDraft
        self.accessory = accessory()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let screenshot {
                    screenshotPreview(screenshot)
                }
                if !isSheet {
                    entryTypePicker
                }
                slip
                if let footnoteKey = configuration.footnoteKey {
                    Text(text(footnoteKey))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                inlineFeedback
            }
            .padding(.horizontal, 20)
            .padding(.top, isSheet ? 4 : 16)
            .padding(.bottom, 16)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .revealsAmountResult()
        .sheet(
            isPresented: $isPresentingCategorySelection,
            onDismiss: focusAmountAfterCategorySelection
        ) {
            categorySelection
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isPresentingAccountSelection) {
            NavigationStack {
                ExpenseAccountSelectionView(
                    onSelectAccount: { accountID in
                        AppHaptics.play(.selection)
                        hasAccountCreationError = false
                        flow.selectFormAccount(id: accountID)
                    },
                    onCreationFailed: {
                        hasAccountCreationError = true
                    }
                )
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isSheet {
                submitButton
            }
        }
        .keyboardBar(isPresented: focusedField != nil, doneTitle: text("common.done"), isDoneDisabled: isSheet && !canSubmit) {
            // 半屏小票里键盘上的「完成」和右上角一样直接保存，不出现两个意思不同的「完成」
            if isSheet {
                submit()
            } else {
                focusedField = nil
            }
        } keys: {
            if focusedField == .amount {
                AmountOperatorKeys.keys(
                    identifierPrefix: configuration.identifierPrefix,
                    locale: locale,
                    text: amountInputBinding,
                    onAppend: moveAmountCursorToEnd
                )
            } else if focusedField == .refund {
                AmountOperatorKeys.keys(
                    identifierPrefix: "\(configuration.identifierPrefix)-refund",
                    locale: locale,
                    text: refundInputBinding
                )
            }
        }
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .confirmationAction) {
                    sheetDoneButton
                }
            }
        }
        .task {
            await handleInitialPresentationIfNeeded()
        }
        // 离开金额框时算式已经算完，输入框换成结果
        .onChange(of: focusedField) { oldField, newField in
            if oldField == .amount, newField != .amount {
                amountCalculator.finish()
            }
            if oldField == .refund, newField != .refund {
                refundCalculator.finish()
            }
            // 打开时要选中的输入框真正获得焦点后再选一次：获得焦点时系统会把光标放到末尾，盖掉先设好的选区。
            // 只做这一次，之后点输入框和普通输入框一样按点的位置放光标。
            if let pending = pendingInitialSelection, newField != nil {
                pendingInitialSelection = nil
                if newField == pending {
                    Task { @MainActor in selectWholeText(of: pending) }
                }
            }
        }
        .onChange(of: selectedCategoryItem?.isDeleted) { _, isDeleted in
            // 已选分类在分类管理里被删除时：流水迁走了就跟随迁移目标，流水一并删除了就撤销选择，
            // 避免保存时引用已删除的分类。
            guard isDeleted == true else { return }
            if let replacementKey = selectedCategoryItem?.replacementKey {
                flow.selectCategory(key: replacementKey)
            } else {
                flow.clearCategory()
            }
        }
        // 余额不足提醒出现的那一刻提示一下，金额继续变化时不再重复
        .appHaptic(.warning, trigger: showsInsufficientBalanceWarning) { _, shows in shows }
        .appHaptic(.error, trigger: flow.hasSaveError) { _, failed in failed }
        .paperPage()
    }

    // MARK: - 票据

    /// 一张手绘方框里的票据：分类与金额在上，各项资料逐行写在下面。
    private var slip: some View {
        VStack(spacing: 0) {
            if isSheet {
                categoryStrip
                    .padding(.bottom, 6)
            }
            categoryAndAmount
                .padding(.bottom, 14)

            noteRow
            fieldRule(seed: 63)
            accountRow
            fieldRule(seed: 64)
            dateRow
            if configuration.showsSmallLedger, !smallLedgers.isEmpty {
                fieldRule(seed: 65)
                smallLedgerRow
            }
            accessory
        }
        .padding(.horizontal, 20)
        .padding(.top, isSheet ? 14 : 24)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .ledgerFormBorder(seed: 59)
    }

    /// 半屏小票顶部的一排分类：当前方向的分类按用户排序横排，点一下就换；末尾的「更多」打开完整分类面板，
    /// 在那里切换收支方向或管理分类。
    private var categoryStrip: some View {
        BookkeepingCategoryStrip(
            categories: catalog.items(for: flow.formEntryType),
            selectedKey: flow.formCategoryKey,
            identifierPrefix: configuration.identifierPrefix,
            onSelect: { item in
                AppHaptics.play(.selection)
                flow.selectCategory(key: item.key)
            },
            onMore: {
                focusedField = nil
                shouldFocusAmountAfterCategorySelection = false
                isPresentingCategorySelection = true
            }
        )
    }

    /// 分类入口和主视觉金额；金额写在一条手绘的横线上。
    private var categoryAndAmount: some View {
        VStack(spacing: 10) {
            // 半屏小票的分类在上面那一排里，这里只留金额
            if !isSheet {
                categoryPickerButton
            }

            amountField
                // 点开退款后这个数是退款之前付的钱，左边写明
                .padding(.horizontal, amountSideInset)
                .overlay(alignment: .leading) {
                    if showsRefund {
                        refundLabel("expense.refund.paid")
                            .transition(.opacity)
                    }
                }

            HandDrawnRule(seed: 61)
                .stroke(Color.primary.opacity(0.6), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                .frame(height: 3)
                .accessibilityHidden(true)

            AmountExpressionResult(
                result: amountCalculator.result,
                currencyCode: inputCurrencyCode,
                identifierPrefix: configuration.identifierPrefix
            )

            EntryCurrencyControls(
                mainCurrencyCode: currencyCode,
                selection: flow.formForeignCurrency,
                amount: AccountAmountParser.cnyAmount(fromNormalized: flow.formAmountText).flatMap { $0 > 0 ? $0 : nil },
                identifierPrefix: configuration.identifierPrefix,
                lockedCurrencyCode: accountCurrencyLock,
                onWillPresent: { focusedField = nil },
                onNeedsAmount: { focusedField = .amount },
                onSelectCurrency: { selection in
                    flow.selectForeignCurrency(
                        selection,
                        fractionDigits: BookkeepingCurrency.inputFractionDigits(for: selection?.currencyCode ?? currencyCode)
                    )
                },
                onUpdateRate: flow.updateExchangeRate,
                onAddRefund: addRefundAction
            )

            if showsRefund {
                refundSection
                    .transition(.opacity)
            }
        }
        // 选了外币但当时本机没汇率（或是「再记一笔」沿用的币种）时，取到汇率后自动补上
        .task(id: ExchangeRateStore.shared.table?.fetchedAt) {
            fillMissingExchangeRate()
        }
        // 记到外币账户上只能用它自己的币种：选中（或默认就是）外币账户时把币种换成它的，换回普通账户时退回主货币
        .onChange(of: accountCurrencyLock, initial: true) { oldLock, newLock in
            alignCurrency(from: oldLock, to: newLock)
        }
    }

    /// 「付了」「退了」两个项目名占的宽度，金额在两者之间居中。
    private static var refundLabelWidth: CGFloat { 60 }

    /// 支出上已经点开退款。
    private var showsRefund: Bool {
        flow.formEntryType == .expense && flow.formRefundText != nil
    }

    /// 金额左右让出的宽度：点开退款后左边要写「付了」，两边一起让，金额仍然居中。
    private var amountSideInset: CGFloat {
        showsRefund ? Self.refundLabelWidth : 0
    }

    /// 「有退款」入口的动作：只在编辑一笔支出、还没点开退款时有，为空时入口不显示。
    private var addRefundAction: (() -> Void)? {
        guard flow.supportsRefund, flow.formEntryType == .expense, flow.formRefundText == nil else { return nil }
        return { openRefund() }
    }

    /// 退款一栏左边的项目名。
    private func refundLabel(_ key: String) -> some View {
        Text(text(key))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: Self.refundLabelWidth, alignment: .leading)
    }

    /// 金额下面的退款：退了多少、一键全退，以及实际花了多少。
    private var refundSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                refundLabel("expense.refund.refunded")
                TextField(
                    text("expense.refund.refunded"),
                    text: refundInputBinding,
                    prompt: Text(verbatim: "0")
                )
                .font(.system(.title2, design: .serif))
                .monospacedDigit()
                .keyboardType(.decimalPad)
                .focused($focusedField, equals: .refund)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.55)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 46)
                .accessibilityLabel(Text(text("expense.refund.refunded")))
                .accessibilityIdentifier("\(configuration.identifierPrefix)-refund")

                Button {
                    AppHaptics.play(.selection)
                    focusedField = nil
                    refundCalculator.finish()
                    flow.updateRefundText(flow.formAmountText, decimalSeparator: ".", fractionDigits: amountFractionDigits)
                } label: {
                    Text(text("expense.refund.all"))
                        .font(.footnote.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: Self.refundLabelWidth, height: 30)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("\(configuration.identifierPrefix)-refund-all")
            }
            fieldRule(seed: 62)
            AmountExpressionResult(
                result: refundCalculator.result,
                currencyCode: inputCurrencyCode,
                identifierPrefix: "\(configuration.identifierPrefix)-refund"
            )
            Text(refundResult.text)
                .font(.subheadline)
                .foregroundStyle(refundResultColor)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 36)
                .accessibilityIdentifier("\(configuration.identifierPrefix)-refund-result")
        }
    }

    /// 退款下面那一行：实际花了多少；全退时说明这笔算 0，退的比付的多时说明最多能退多少。
    private var refundResult: (text: AttributedString, isError: Bool) {
        let paid = AccountAmountParser.cnyAmount(fromNormalized: flow.formAmountText) ?? 0
        let isError = (flow.formRefundedAmount ?? 0) > paid
        let key: String
        let value: Decimal
        if isError {
            key = "expense.refund.exceeds.format"
            value = paid
        } else {
            value = flow.formNetAmount ?? 0
            key = flow.formRefundedAmount != nil && value == 0 ? "expense.refund.full.format" : "expense.refund.net.format"
        }
        let amountText = value.formattedCurrency(locale: locale, currencyCode: inputCurrencyCode)
        var line = AttributedString(AccountLocalization.formatted(key, value: amountText, locale: locale))
        if !isError, let range = line.range(of: amountText) {
            line[range].font = Font.system(.body, design: .serif, weight: .medium)
            line[range].foregroundColor = Color.primary
        }
        return (line, isError)
    }

    /// 退款说明的颜色：不能保存时用账本红。
    private var refundResultColor: Color {
        refundResult.isError ? Color(.ledgerRed) : Color.secondary
    }

    /// 点「有退款」：展开退款一栏，光标直接停在里面。
    private func openRefund() {
        AppHaptics.play(.selection)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
            flow.updateRefundText("", decimalSeparator: ".", fractionDigits: amountFractionDigits)
        }
        // 输入框这一轮刷新后才出现，下一轮再给它焦点
        Task { @MainActor in focusedField = .refund }
    }

    /// 「退了」一栏的文字，可以写算式。
    private var refundInputBinding: Binding<String> {
        amountInput($refundCalculator, text: flow.formRefundText ?? "", update: flow.updateRefundText)
    }

    /// 整页票据的分类入口：图标和名称，点开完整分类面板。
    private var categoryPickerButton: some View {
        Button {
            focusedField = nil
            shouldFocusAmountAfterCategorySelection = false
            isPresentingCategorySelection = true
        } label: {
            VStack(spacing: 8) {
                Image(systemName: selectedCategorySymbolName)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.tint)
                    .frame(width: 52, height: 52)
                    .background {
                        HandDrawnBlob(seed: selectedCategoryTitle.handDrawnSeed)
                            .fill(Color.accentColor.opacity(0.08))
                    }
                HStack(spacing: 6) {
                    Text(selectedCategoryTitle)
                        .font(.system(.headline, design: .serif))
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(Color.primary)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(configuration.identifierPrefix)-category")
    }

    /// 写在横线上的大号金额。
    private var amountField: some View {
        amountTextField
            .font(.system(.largeTitle, design: .serif, weight: .medium))
            .monospacedDigit()
            .keyboardType(.decimalPad)
            .focused($focusedField, equals: .amount)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.55)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 56)
            .accessibilityLabel(Text(text("expense.entry.amount")))
            .accessibilityValue(
                Text(verbatim: flow.formAmountText.isEmpty ? "0" : flow.formAmountText)
            )
            .accessibilityIdentifier("\(configuration.identifierPrefix)-amount")
    }

    /// 金额输入框；半屏小票带选区，从首页点金额打开时能整段选中旧金额。
    @ViewBuilder
    private var amountTextField: some View {
        if isSheet {
            TextField(
                text("expense.entry.amount"),
                text: amountInputBinding,
                selection: $amountSelection,
                prompt: Text(verbatim: "0")
            )
        } else {
            TextField(
                text("expense.entry.amount"),
                text: amountInputBinding,
                prompt: Text(verbatim: "0")
            )
        }
    }

    /// 金额框里填的是哪种币：选了外币时是外币，否则是账本币种。
    private var inputCurrencyCode: String {
        flow.formForeignCurrency?.currencyCode ?? currencyCode
    }

    /// 金额框允许的小数位数：按正在填的币种，无小数的币种（JPY、KRW 等）不能输入小数点。
    private var amountFractionDigits: Int {
        BookkeepingCurrency.inputFractionDigits(for: inputCurrencyCode)
    }

    /// 选中的外币账户的币种：外币账户的余额按它自己的币种增减，记在它上面的收支只能用这个币种，币种按钮锁住。
    private var accountCurrencyLock: String? {
        guard let account = selectedAccount, account.isForeignCurrency else { return nil }
        return account.balanceCurrencyCode
    }

    /// 账户换了以后对齐币种。
    ///
    /// 换成外币账户：币种不是它的就换成它的，汇率取本机最新的（编辑旧记录时币种本来就对，锁定的汇率不动）。
    /// 从外币账户换回普通账户：币种还是那个外币账户的（多半是刚才自动换上的），退回主货币，金额数字不动。
    /// - Parameters:
    ///   - oldLock: 换之前锁住的币种。
    ///   - newLock: 换之后锁住的币种。
    private func alignCurrency(from oldLock: String?, to newLock: String?) {
        if let newLock {
            guard flow.formForeignCurrency?.currencyCode != newLock else { return }
            flow.selectForeignCurrency(
                ForeignCurrencySelection(
                    currencyCode: newLock,
                    rate: ExchangeRateStore.shared.rate(from: newLock, to: currencyCode)
                ),
                fractionDigits: BookkeepingCurrency.inputFractionDigits(for: newLock)
            )
        } else if let oldLock, oldLock != newLock, flow.formForeignCurrency?.currencyCode == oldLock {
            flow.selectForeignCurrency(nil, fractionDigits: BookkeepingCurrency.inputFractionDigits(for: currencyCode))
        }
    }

    /// 选了外币却还没有汇率时，用本机汇率补上；本机也没有就等用户自己填主货币金额。
    private func fillMissingExchangeRate() {
        guard let selection = flow.formForeignCurrency, selection.rate == nil,
              let rate = ExchangeRateStore.shared.rate(from: selection.currencyCode, to: currencyCode)
        else { return }
        flow.updateExchangeRate(rate)
    }

    /// 金额框的文字，可以写算式；算不出结果（如结果不大于零）时金额是空的，保存按钮随之不可用。
    private var amountInputBinding: Binding<String> {
        amountInput($amountCalculator, text: flow.formAmountText, update: flow.updateAmountText)
    }

    /// 金额和退款两个框共用的输入规则。
    ///
    /// - Parameters:
    ///   - calculator: 这个框的算式。
    ///   - text: 草稿里的金额文字。
    ///   - update: 写回草稿的动作，参数依次是金额文字、小数点、小数位数。
    private func amountInput(
        _ calculator: Binding<AmountCalculator>,
        text: @autoclosure @escaping () -> String,
        update: @escaping (String, String, Int) -> Void
    ) -> Binding<String> {
        let fractionDigits = amountFractionDigits
        return calculator.inputText(
            for: Binding(get: text, set: { update($0, locale.decimalSeparator ?? ".", fractionDigits) }),
            locale: locale,
            fractionDigits: fractionDigits
        )
    }

    /// 加了运算符以后把光标挪到末尾：半屏小票的金额框自己管选区，不挪的话光标停在运算符前面，
    /// 「30+」接着输入 12 会变成「3012+」。
    private func moveAmountCursorToEnd() {
        guard isSheet else { return }
        amountSelection = TextSelection(insertionPoint: amountInputBinding.wrappedValue.endIndex)
    }

    /// 选中输入框里的全部文字；框里没字时什么都不做。
    ///
    /// - Parameter field: 要整段选中的输入框。
    private func selectWholeText(of field: BookkeepingEntryFormField) {
        switch field {
        case .amount:
            let amountText = amountCalculator.expression ?? flow.formAmountText
            guard !amountText.isEmpty else { return }
            amountSelection = TextSelection(range: amountText.startIndex..<amountText.endIndex)
        case .note:
            let note = flow.formNote
            guard !note.isEmpty else { return }
            noteSelection = TextSelection(range: note.startIndex..<note.endIndex)
        case .refund:
            // 打开小票时不会直接停在退款上
            break
        }
    }

    /// 当前账户及其余额；点击后弹出账户选择框。
    private var accountRow: some View {
        Button {
            focusedField = nil
            hasAccountCreationError = false
            isPresentingAccountSelection = true
        } label: {
            fieldRow("bookkeeping.search.detail.account", alignment: .center) {
                HStack(spacing: 8) {
                    if let account = selectedAccount {
                        let row = AccountListPresentation.row(for: account, locale: locale)
                        // 图标紧挨在名称前面，一眼认出是哪个账户，不必读字。
                        AccountIconView(presentation: row.icon)
                            .scaleEffect(0.8)
                            .frame(width: 30, height: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name)
                                .foregroundStyle(Color.primary)
                            // 「不关联账户」没有余额，改为说明这笔不影响余额
                            Text(verbatim: account.isUnlinked
                                ? row.detail
                                : "\(row.amountLabel) \(row.formattedAmount)")
                                .font(.system(.caption, design: .serif))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.leading)
                    } else {
                        // 原账户已停用或删除时用账本红提示，尚未选择时只是普通占位。
                        Text(text(accountPlaceholderKey))
                            .foregroundStyle(
                                flow.formAccountID == nil
                                    ? AnyShapeStyle(.tertiary)
                                    : AnyShapeStyle(Color(.ledgerRed))
                            )
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(configuration.identifierPrefix)-account")
    }

    /// 记账日期，沿用系统紧凑日期选择器。
    private var dateRow: some View {
        DatePicker(
            selection: Binding(
                get: { flow.formTransactionDate },
                set: flow.updateTransactionDate
            ),
            in: (configuration.startsFromToday ? calendar.startOfDay(for: .now) : .distantPast)...,
            displayedComponents: .date
        ) {
            Text(text(configuration.dateLabelKey))
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: 50)
        .accessibilityIdentifier("\(configuration.identifierPrefix)-date")
    }

    /// 记到哪本：点开菜单换一本。选的那本刚在别处删了时按日常显示，保存时也会记到日常。
    private var smallLedgerRow: some View {
        let selected = smallLedgers.first { $0.id == flow.formSmallLedgerID }
        return Menu {
            Picker(
                text("smallLedger.form.title"),
                selection: Binding(get: { selected?.id }, set: { flow.selectSmallLedger(id: $0) })
            ) {
                Text(text("smallLedger.daily")).tag(UUID?.none)
                ForEach(smallLedgers) { ledger in
                    Text(ledger.name).tag(UUID?.some(ledger.id))
                }
            }
        } label: {
            fieldRow("smallLedger.form.title", alignment: .center) {
                HStack(spacing: 8) {
                    Text(selected?.name ?? text("smallLedger.daily"))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(configuration.identifierPrefix)-small-ledger")
    }

    /// 可选备注，内容多时向下换行。
    private var noteRow: some View {
        // 多行输入框的基线取在最后一行，按基线对齐会让右边掉下去；同字号下顶对齐即首行对齐。
        fieldRow("expense.entry.note", alignment: .top) {
            noteTextField
                .focused($focusedField, equals: .note)
                .lineLimit(1...4)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(Text(text("expense.entry.note")))
                .accessibilityIdentifier("\(configuration.identifierPrefix)-note")
        }
    }

    /// 备注输入框；半屏小票带选区，从首页点备注打开时能整段选中旧备注。
    @ViewBuilder
    private var noteTextField: some View {
        let note = Binding(
            get: { flow.formNote },
            set: flow.updateNote
        )
        if isSheet {
            TextField(
                text("expense.entry.note.placeholder"),
                text: note,
                selection: $noteSelection,
                axis: .vertical
            )
        } else {
            TextField(
                text("expense.entry.note.placeholder"),
                text: note,
                axis: .vertical
            )
        }
    }

    /// 票据里的一行：左边是灰色的项目名，右边是可填写的内容。
    private func fieldRow<Content: View>(
        _ titleKey: String,
        alignment: VerticalAlignment = .firstTextBaseline,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: alignment, spacing: 16) {
            Text(text(titleKey))
                .foregroundStyle(.secondary)
            content()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 50)
    }

    /// 两行之间的手绘细线。
    private func fieldRule(seed: UInt64) -> some View {
        HandDrawnRule(seed: seed)
            .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            .frame(height: 3)
            .accessibilityHidden(true)
    }

    // MARK: - 票据之外

    /// 明确展示传入图片和手动填写提示，收起时不占用金额输入区域。
    private func screenshotPreview(_ image: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation { isScreenshotExpanded.toggle() }
            } label: {
                HStack {
                    Label(text("shortcut.screenshot.received"), systemImage: "photo")
                    Spacer(minLength: 8)
                    Image(systemName: isScreenshotExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .accessibilityIdentifier("screenshot-entry-preview")

            if isScreenshotExpanded {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 320)
                    .clipShape(.rect(cornerRadius: 12))
                    .accessibilityLabel(text("shortcut.screenshot.input"))
                    .accessibilityIdentifier("screenshot-entry-image")
            }
            Text(text("shortcut.screenshot.manual_hint"))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.leading)
    }

    /// 票据上方手写的"支出 / 收入"两个词，切换记账方向。
    private var entryTypePicker: some View {
        LedgerSwitch(
            label: text("bookkeeping.entry.type"),
            selection: Binding(
                get: { flow.formEntryType },
                set: { entryType in
                    focusedField = nil
                    flow.selectEntryType(entryType)
                    // 新方向下还没有确认过分类时，立即请用户选一个。
                    if !hasSelectedCategory {
                        shouldFocusAmountAfterCategorySelection = false
                        isPresentingCategorySelection = true
                    }
                }
            ),
            options: BookkeepingEntryType.ledgerSwitchOptions(
                identifier: configuration.typeIdentifier,
                locale: locale
            )
        )
        .frame(maxWidth: .infinity)
    }

    /// 不阻断保存的余额提醒、流水已被删除的提示，以及保留草稿后的失败反馈。
    @ViewBuilder
    private var inlineFeedback: some View {
        if showsInsufficientBalanceWarning {
            Label(
                text("expense.entry.insufficient_balance"),
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.footnote)
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        if flow.isEntryRemoved {
            Label(text("expense.edit.removed"), systemImage: "exclamationmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(Color(.ledgerRed))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("\(configuration.identifierPrefix)-removed")
        }

        if flow.hasSaveError {
            Label(text(configuration.saveFailedKey), systemImage: "exclamationmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(Color(.ledgerRed))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("\(configuration.identifierPrefix)-save-error")
        }

        if hasAccountCreationError {
            Label(
                text("expense.entry.account_creation_failed"),
                systemImage: "exclamationmark.circle.fill"
            )
            .font(.footnote)
            .foregroundStyle(Color(.ledgerRed))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("\(configuration.identifierPrefix)-account-creation-error")
        }
    }

    /// 页面底部始终可见的保存动作；系统键盘出现时会自动位于键盘上方。
    private var submitButton: some View {
        Button {
            submit()
        } label: {
            HStack(spacing: 8) {
                if flow.isSaving {
                    ProgressView()
                        .accessibilityHidden(true)
                }
                Text(text(flow.hasSaveError ? "common.retry" : "common.save"))
                    .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .onAccentForeground()
        }
        .buttonStyle(.borderedProminent)
        .disabled(!canSubmit)
        .accessibilityIdentifier("\(configuration.identifierPrefix)-save")
        .ledgerBottomBar()
    }

    /// 半屏小票右上角的保存按钮；保存中换成转圈，失败后可以再点一次重试。
    @ViewBuilder
    private var sheetDoneButton: some View {
        if flow.isSaving {
            ProgressView()
        } else {
            Button(text(flow.hasSaveError ? "common.retry" : "common.done"), systemImage: "checkmark") {
                submit()
            }
            .disabled(!canSubmit)
            .accessibilityIdentifier("\(configuration.identifierPrefix)-save")
        }
    }

    /// 收起键盘后保存一次；只有持久化成功才给成功反馈并执行收尾动作。
    private func submit() {
        guard canSubmit else { return }
        focusedField = nil
        let foreignCode = flow.formForeignCurrency?.currencyCode
        Task {
            await flow.submit {
                // 用过的外币排到币种列表前面
                if let foreignCode {
                    ExchangeRateStore.shared.noteUsed(foreignCode)
                }
                provideSuccessFeedback()
                onSaved()
            }
        }
    }

    /// 是否按半屏小票排版。
    private var isSheet: Bool {
        configuration.layout == .sheet
    }

    // MARK: - 分类

    /// 存储中的分类设置与预置默认值合并后的目录。
    private var catalog: BookkeepingCategoryCatalog {
        BookkeepingCategoryCatalog(categories: categories)
    }

    /// 根据当前收支方向展示对应分类面板。
    private var categorySelection: some View {
        let entryType = flow.formEntryType
        return BookkeepingCategorySelectionView(
            entryType: entryType,
            categories: catalog.items(for: entryType),
            selectedKey: flow.formCategoryKey,
            titleKey: "\(entryType.rawValue).category.selection.title",
            accessibilityPrefix: "\(entryType.rawValue)-category",
            onSelectEntryType: flow.selectEntryType,
            onSelect: { item in
                AppHaptics.play(.selection)
                flow.selectCategory(key: item.key)
                completeCategorySelection()
            }
        )
    }

    /// 当前方向下是否已有确认过的分类。
    private var hasSelectedCategory: Bool {
        flow.formCategoryKey != nil
    }

    /// 当前已确认分类在目录中的快照。
    private var selectedCategoryItem: BookkeepingCategoryItem? {
        flow.formCategoryKey.map {
            catalog.resolvedItem(direction: flow.formEntryType, key: $0)
        }
    }

    /// 当前分类的系统图标；未选择时使用通用的分类图标。
    private var selectedCategorySymbolName: String {
        selectedCategoryItem?.symbolName ?? "square.grid.2x2"
    }

    /// 当前分类的名称；未选择时提示选择分类。
    private var selectedCategoryTitle: String {
        selectedCategoryItem?.title(locale: locale)
            ?? text("\(flow.formEntryType.rawValue).category.selection.title")
    }

    /// 完成分类选择后关闭面板；金额还空着时，返回后直接聚焦金额。
    private func completeCategorySelection() {
        shouldFocusAmountAfterCategorySelection = flow.formAmountText.isEmpty
        isPresentingCategorySelection = false
    }

    /// 只有本次面板完成分类选择后才自动聚焦金额，取消时保持键盘收起。
    private func focusAmountAfterCategorySelection() {
        guard shouldFocusAmountAfterCategorySelection else { return }
        shouldFocusAmountAfterCategorySelection = false
        focusedField = .amount
    }

    /// 新增记账首次进入时，没有可用分类就先要求选择；预选了最近分类或恢复出的草稿已有分类时，直接聚焦金额。
    private func handleInitialPresentationIfNeeded() async {
        guard !hasHandledInitialPresentation else { return }
        hasHandledInitialPresentation = true
        // 放在这里而不是外层的 task：父子视图 task 的先后没有保证，必须先补全草稿再判断是否弹出面板
        prepareInitialDraft()
        // 半屏小票：首页点的是金额或备注，就直接停在那一项并整段选中，输入即替换；点别处打开时不弹键盘
        if isSheet {
            if let initialFocus {
                pendingInitialSelection = initialFocus
                selectWholeText(of: initialFocus)
                focusedField = initialFocus
            }
            return
        }
        guard startsWithCategorySelection else { return }

        if hasSelectedCategory {
            focusedField = .amount
        } else {
            focusedField = nil
            shouldFocusAmountAfterCategorySelection = false
            isPresentingCategorySelection = true
        }
    }

    // MARK: - 账户与提交

    /// 草稿账户 UUID 当前解析出的、仍可用于记账的持久账户。
    private var selectedAccount: Account? {
        guard let accountID = flow.formAccountID else { return nil }
        return accounts.first {
            $0.id == accountID && $0.acceptsBookkeepingEntries(ledgerCurrencyCode: currencyCode)
        }
    }

    /// 未选择和已失效选择使用不同的本地化提示。
    private var accountPlaceholderKey: String {
        flow.formAccountID == nil
            ? "expense.entry.account.select"
            : "expense.entry.account.unavailable"
    }

    /// 页面需同时确认所选账户仍然存在，仓库保存时还会再次校验。
    /// 退款算式算不出结果时草稿里的退款是空的，会被当成没有退款，所以要拦住。
    private var canSubmit: Bool {
        flow.canSubmit && selectedAccount != nil && !(showsRefund && refundCalculator.isUnresolved)
    }

    /// 资产类账户预计扣减后为负时展示轻提醒，但不影响 `canSubmit`。
    private var showsInsufficientBalanceWarning: Bool {
        guard configuration.warnsInsufficientBalance,
              flow.formEntryType == .expense,
              let account = selectedAccount,
              account.accountType?.expenseBalanceEffect == .decreaseValue,
              let amount = account.isForeignCurrency
                ? AccountAmountParser.cnyAmount(fromNormalized: flow.formAmountText)
                : ledgerAmountForBalanceWarning,
              amount > 0
        else { return false }

        // 外币账户的余额和填的金额都是账户的币种（币种锁在账户上），直接比
        return account.balance - amount < 0
    }

    /// 余额提醒用的账本币种金额：外币按汇率折算，没有汇率时不提醒。
    private var ledgerAmountForBalanceWarning: Decimal? {
        guard let amount = AccountAmountParser.cnyAmount(fromNormalized: flow.formAmountText) else { return nil }
        guard let selection = flow.formForeignCurrency else { return amount }
        return selection.rate.map { ForeignAmount.converting(amount, rate: $0, into: currencyCode) }
    }

    /// 保存成功后提供系统触觉和 VoiceOver 可播报反馈。
    private func provideSuccessFeedback() {
        AppHaptics.play(.success)
        UIAccessibility.post(
            notification: .announcement,
            argument: text(configuration.saveSucceededKey)
        )
    }

    /// 按当前应用语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }

}

extension BookkeepingEntryForm where Accessory == EmptyView {
    /// 创建没有额外几行的票据页面。
    ///
    /// - Parameters:
    ///   - flow: 外层持有的草稿流程。
    ///   - configuration: 当前入口的标识与文案配置。
    ///   - screenshot: 截图入口的参考图片，为空时不展示预览。
    ///   - startsWithCategorySelection: 进入页面后是否先引导选择分类。
    ///   - onSaved: 保存成功后的收尾动作，通常是关闭页面。
    ///   - prepareInitialDraft: 首次进入时补全草稿的动作，例如预选最近分类。
    init(
        flow: Flow,
        configuration: BookkeepingEntryFormConfiguration,
        screenshot: UIImage? = nil,
        startsWithCategorySelection: Bool = false,
        onSaved: @escaping @MainActor () -> Void,
        prepareInitialDraft: @escaping @MainActor () -> Void = {}
    ) {
        self.init(
            flow: flow,
            configuration: configuration,
            screenshot: screenshot,
            startsWithCategorySelection: startsWithCategorySelection,
            onSaved: onSaved,
            prepareInitialDraft: prepareInitialDraft,
            accessory: { EmptyView() }
        )
    }
}

/// 票据页面复用的收支分类选择面板；导入账单的分类对应页也用它换分类（收支方向固定，不显示切换）。
struct BookkeepingCategorySelectionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    /// 当前面板对应的收支方向。
    let entryType: BookkeepingEntryType

    /// 当前方向下可选择的分类，已按用户排序。
    let categories: [BookkeepingCategoryItem]

    /// 打开面板时已经选中的分类 key。
    let selectedKey: String?

    /// 面板标题使用的本地化键。
    let titleKey: String

    /// 自动化标识使用的稳定前缀。
    let accessibilityPrefix: String

    /// 用户在面板中切换收支方向后的回调。
    let onSelectEntryType: (BookkeepingEntryType) -> Void

    /// 用户点击分类后的回调。
    let onSelect: (BookkeepingCategoryItem) -> Void

    /// 是否在顶部显示收支切换；方向已经定死的地方（导入账单换分类）传 `false`。
    var showsEntryTypeSwitch = true

    /// 根据可用宽度自动调整列数，兼顾普通字号和辅助功能字号。
    private static let columns = [
        GridItem(.adaptive(minimum: 76, maximum: 112), spacing: 16)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    if showsEntryTypeSwitch {
                        LedgerSwitch(
                            label: AccountLocalization.string("bookkeeping.entry.type", locale: locale),
                            selection: Binding(
                                get: { entryType },
                                set: onSelectEntryType
                            ),
                            options: BookkeepingEntryType.ledgerSwitchOptions(
                                identifier: "bookkeeping-category-entry-type",
                                locale: locale
                            )
                        )
                    }

                    LazyVGrid(columns: Self.columns, spacing: 22) {
                        ForEach(categories) { category in
                            categoryButton(category)
                        }
                        manageButton
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 24)
            }
            .paperPage()
            .navigationTitle(
                AccountLocalization.string(titleKey, locale: locale)
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AccountLocalization.string("common.cancel", locale: locale), systemImage: "xmark") {
                        dismiss()
                    }
                }
            }
        }
    }

    /// 单个分类：系统图标落在随手涂出的色块上，选中的那个涂成实墨色。
    private func categoryButton(_ category: BookkeepingCategoryItem) -> some View {
        let isSelected = category.key == selectedKey

        return Button {
            onSelect(category)
        } label: {
            categoryLabel(
                symbolName: category.symbolName,
                title: category.title(locale: locale),
                seed: category.key.handDrawnSeed,
                isSelected: isSelected
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("\(accessibilityPrefix)-\(category.key)")
    }

    /// 网格末尾的「管理」入口，在面板自己的导航栈里打开分类管理页。
    private var manageButton: some View {
        NavigationLink {
            CategoryManagementView(initialDirection: entryType)
        } label: {
            categoryLabel(
                symbolName: "slider.horizontal.3",
                title: AccountLocalization.string("category.management.entry", locale: locale),
                seed: "category-management".handDrawnSeed,
                isSelected: false
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(accessibilityPrefix)-manage")
    }

    /// 分类按钮与「管理」入口共用的图标加名称样式。
    private func categoryLabel(
        symbolName: String,
        title: String,
        seed: UInt64,
        isSelected: Bool
    ) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbolName)
                .font(.title2.weight(.medium))
                .foregroundStyle(isSelected ? Color(.onAccent) : Color.primary)
                .frame(width: 56, height: 56)
                .background {
                    HandDrawnBlob(seed: seed)
                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.08))
                }

            Text(title)
                .font(.footnote)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .top)
    }
}
