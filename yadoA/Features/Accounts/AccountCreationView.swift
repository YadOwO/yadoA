import Combine
import SwiftUI

/// 账户创建流程注入的显式保存动作。
typealias AccountCreationSaveAction = @MainActor (AccountDraft) async throws -> Void

/// 上下文账户创建关闭前回传给发起页面的结果。
enum ContextualAccountCreationResult: Equatable {
    /// 账户已成功持久化，并携带新账户的稳定标识。
    case saved(UUID)

    /// 账户保存失败；发起页面应保留原有业务草稿。
    case failed
}

/// 上下文账户创建完成后的结果回调。
typealias ContextualAccountCreationResultAction = @MainActor (ContextualAccountCreationResult) -> Void

/// 表单提交期间的状态，用于控制防重与可重试错误展示。
enum AccountCreationSubmissionState: Equatable {
    case editing
    case saving
    case failed
}

/// 持有单份创建草稿并串行协调显式保存。
@MainActor
final class AccountCreationFlow: ObservableObject {
    /// 用户在类型、模板和表单阶段确定的同一份草稿。
    @Published var draft: AccountDraft

    /// 当前提交状态；保存进行中时拒绝任何后续提交。
    @Published private(set) var submissionState: AccountCreationSubmissionState = .editing

    /// 由列表或其他上层注入的持久化动作。
    private let saveAction: AccountCreationSaveAction

    /// 创建一条可测试的账户创建提交流程。
    init(draft: AccountDraft, saveAction: @escaping AccountCreationSaveAction) {
        self.draft = draft
        self.saveAction = saveAction
    }

    /// 当前是否正在执行显式保存。
    var isSaving: Bool {
        submissionState == .saving
    }

    /// 最近一次保存是否失败，需要保留草稿并允许重试。
    var hasSaveError: Bool {
        submissionState == .failed
    }

    /// 校验并提交当前草稿；同一时刻最多执行一次保存。
    ///
    /// - Parameters:
    ///   - locale: 解析期初余额使用的语言环境。
    ///   - fractionDigits: 期初余额允许的小数位数，取 `BookkeepingCurrency.inputFractionDigits(for:)`；默认是存储精度两位。
    ///   - onSaved: 仅在注入的显式保存成功后调用的关闭回调。
    func submit(
        locale: Locale = .current,
        fractionDigits: Int = 2,
        onFailure: @escaping @MainActor () -> Void = {},
        onSaved: @escaping @MainActor () -> Void
    ) async {
        guard draft.isFormValid(locale: locale, fractionDigits: fractionDigits), !isSaving else { return }

        submissionState = .saving
        do {
            try await saveAction(draft)
            submissionState = .editing
            onSaved()
        } catch {
            submissionState = .failed
            onFailure()
        }
    }
}

struct AccountCreationView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var path: [AccountCreationRoute] = []
    @State private var isSaving = false

    /// 手机所在地区（开发包可模拟），决定列出哪些银行和钱包；打开页面时取一次。
    @State private var region = AppRegion.code

    /// 由账户列表注入的显式保存动作。
    private let saveAction: AccountCreationSaveAction

    /// 仅上下文创建使用的成功或失败结果回调。
    private let onContextResult: ContextualAccountCreationResultAction?

    /// 创建账户 sheet；生产调用方应注入真实本地仓库保存动作。
    init(save: @escaping AccountCreationSaveAction) {
        saveAction = save
        onContextResult = nil
    }

    /// 创建由其他业务流程发起的账户 sheet；失败也会关闭并回传结果。
    init(
        save: @escaping AccountCreationSaveAction,
        onContextResult: @escaping ContextualAccountCreationResultAction
    ) {
        saveAction = save
        self.onContextResult = onContextResult
    }

    var body: some View {
        NavigationStack(path: $path) {
            LedgerFormPage {
                LedgerCard(seed: 111) {
                    // 当地最常用的钱包（大陆是微信、支付宝）不用先点进「虚拟账户」再选，直接排在最前面
                    ForEach(AccountTemplate.featured(region: region)) { template in
                        NavigationLink(value: AccountCreationRoute.form(template.accountType, template)) {
                            HStack(spacing: 12) {
                                FeaturedTemplateRow(template: template)
                                Spacer(minLength: 8)
                                LedgerChevron()
                            }
                            .ledgerCardRow()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("account-creation-featured-\(template.id)")
                    }

                    ForEach(AccountType.allCases) { accountType in
                        NavigationLink(value: accountType.nextRoute(region: region)) {
                            HStack(spacing: 12) {
                                AccountTypeRow(accountType: accountType, region: region)
                                Spacer(minLength: 8)
                                LedgerChevron()
                            }
                            .ledgerCardRow()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("account-creation-type-\(accountType.rawValue)")
                    }
                }
            }
            .navigationTitle(AccountLocalization.string("account.creation.title", locale: locale))
            .navigationDestination(for: AccountCreationRoute.self) { route in
                destination(for: route)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AccountLocalization.string("common.cancel", locale: locale), systemImage: "xmark") {
                        dismiss()
                    }
                    .disabled(isSaving)
                    .accessibilityIdentifier("account-creation-cancel")
                }
            }
        }
        .interactiveDismissDisabled(isSaving)
    }

    @ViewBuilder
    private func destination(for route: AccountCreationRoute) -> some View {
        switch route {
        case let .templates(accountType):
            AccountTemplateListView(accountType: accountType, region: region)
        case let .form(accountType, template):
            AccountFormView(
                accountType: accountType,
                template: template,
                locale: locale,
                isSheetSaving: $isSaving,
                saveAction: saveAction,
                onSaved: { accountID in
                    onContextResult?(.saved(accountID))
                    dismiss()
                },
                onFailure: {
                    guard let onContextResult else { return }
                    onContextResult(.failed)
                    dismiss()
                }
            )
        }
    }
}

private enum AccountCreationRoute: Hashable {
    case templates(AccountType)
    case form(AccountType, AccountTemplate?)
}

private extension AccountType {
    /// 点了某个类型之后去哪：不用选机构的直接进表单；该地区只有「其他」一个机构时也直接带上它进表单，不列只有一行的列表。
    ///
    /// - Parameter region: 两位大写地区代码。
    /// - Returns: 下一个页面。
    func nextRoute(region: String?) -> AccountCreationRoute {
        if let directCreationTemplate {
            return .form(self, directCreationTemplate)
        }
        guard requiresTemplateSelection else { return .form(self, nil) }
        let templates = self.templates(region: region)
        if templates.count == 1, let onlyTemplate = templates.first {
            return .form(self, onlyTemplate)
        }
        return .templates(self)
    }
}

#Preview {
    AccountCreationView(save: { _ in })
}

private struct AccountTypeRow: View {
    @Environment(\.locale) private var locale
    let accountType: AccountType

    /// 按哪个地区写类型说明。
    let region: String?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(accountType.title(locale: locale))

                if let subtitle = accountType.subtitle(locale: locale, region: region) {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: accountType.symbolName)
                .foregroundStyle(accountType.tint)
        }
        .padding(.vertical, 4)
    }
}

/// 类型列表最前面的常用账户行（当地常用钱包，大陆是微信、支付宝），点了直接进表单。
private struct FeaturedTemplateRow: View {
    @Environment(\.locale) private var locale

    /// 常用账户模板。
    let template: AccountTemplate

    var body: some View {
        Label {
            Text(template.name(locale: locale))
        } icon: {
            AccountTemplateIcon(template: template, size: 24)
        }
        .padding(.vertical, 4)
    }
}

private struct AccountTemplateListView: View {
    @Environment(\.locale) private var locale
    let accountType: AccountType

    /// 列出哪个地区的机构。
    let region: String?

    var body: some View {
        LedgerFormPage {
            LedgerCard(seed: 112) {
                ForEach(accountType.templates(region: region)) { template in
                    NavigationLink(value: AccountCreationRoute.form(accountType, template)) {
                        HStack(spacing: 12) {
                            AccountTemplateIcon(template: template)
                            Text(template.name(locale: locale))
                            Spacer(minLength: 8)
                            LedgerChevron()
                        }
                        .ledgerCardRow()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("account-creation-template-\(template.id)")
                }
            }
        }
        .navigationTitle(
            AccountLocalization.formatted(
                "account.creation.navigation.title_format",
                value: accountType.title(locale: locale),
                locale: locale
            )
        )
    }
}

private struct AccountTemplateIcon: View {
    let template: AccountTemplate

    /// 图标边长。
    var size: CGFloat = 28

    var body: some View {
        Group {
            if let brandImageName = template.brandImageName {
                Image(brandImageName)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: template.symbolName)
                    .resizable()
                    .scaledToFit()
                    .padding(4)
                    .foregroundStyle(.tint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct AccountFormView: View {
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @StateObject private var flow: AccountCreationFlow
    @Binding private var isSheetSaving: Bool

    /// 期初余额允许的小数位数：按账户的币种（选了外币时是外币），无小数的币种（JPY、KRW 等）不能填小数。
    private var fractionDigits: Int {
        BookkeepingCurrency.inputFractionDigits(for: flow.draft.foreignCurrencyCode ?? currencyCode)
    }

    /// 创建与持久化共同使用的语言环境。
    let locale: Locale

    /// 显式保存成功后由 sheet 执行的关闭动作。
    let onSaved: @MainActor (UUID) -> Void

    /// 显式保存失败后的上下文处理；账户列表模式默认为空操作。
    let onFailure: @MainActor () -> Void

    init(
        accountType: AccountType,
        template: AccountTemplate?,
        locale: Locale,
        isSheetSaving: Binding<Bool>,
        saveAction: @escaping AccountCreationSaveAction,
        onSaved: @escaping @MainActor (UUID) -> Void,
        onFailure: @escaping @MainActor () -> Void
    ) {
        _flow = StateObject(
            wrappedValue: AccountCreationFlow(
                draft: AccountDraft(
                    accountType: accountType,
                    template: template,
                    locale: locale
                ),
                saveAction: saveAction
            )
        )
        _isSheetSaving = isSheetSaving
        self.locale = locale
        self.onSaved = onSaved
        self.onFailure = onFailure
    }

    var body: some View {
        LedgerFormPage {
            LedgerCard(seed: 113) {
                if flow.draft.accountType.showsInstitution, let template = flow.draft.template {
                    LedgerFormRow(title: text("account.creation.field.institution")) {
                        Text(template.name(locale: locale))
                    }
                }

                if flow.draft.accountType.showsEditableName {
                    LedgerFormRow(title: text("account.creation.field.name")) {
                        TextField(
                            text("account.creation.field.name"),
                            text: $flow.draft.name,
                            prompt: Text(verbatim: "")
                        )
                        .accessibilityIdentifier("account-creation-name")
                    }
                }

                if flow.draft.accountType.showsLastFourDigits {
                    LedgerFormRow(title: text("account.detail.last_four_digits")) {
                        AccountLastFourDigitsField(
                            locale: locale,
                            text: $flow.draft.lastFourDigits,
                            accessibilityIdentifier: "account-creation-last-four-digits"
                        )
                    }
                }

                LedgerFormRow(title: text("account.detail.note")) {
                    TextField(
                        text("account.creation.field.note"),
                        text: $flow.draft.note,
                        prompt: Text(text("common.optional"))
                    )
                    .accessibilityIdentifier("account-creation-note")
                }

                // 选了外币就建成外币账户（会员功能），余额按这个币种填
                AccountCurrencyRow(
                    foreignCurrencyCode: $flow.draft.foreignCurrencyCode,
                    identifierPrefix: "account-creation"
                )

                LedgerFormRow(title: flow.draft.accountType.amountLabel(locale: locale)) {
                    TextField(
                        flow.draft.accountType.amountLabel(locale: locale),
                        text: $flow.draft.amountText,
                        prompt: Text(verbatim: "0")
                    )
                    .font(.system(.body, design: .serif))
                    .monospacedDigit()
                    .keyboardType(.decimalPad)
                    .accessibilityIdentifier("account-creation-amount")
                }
            }

            if let foreignCurrencyCode = flow.draft.foreignCurrencyCode {
                AccountOpeningConversionHint(
                    currencyCode: foreignCurrencyCode,
                    amount: AccountDraft.openingBalance(
                        from: flow.draft.amountText, locale: locale, fractionDigits: fractionDigits
                    )
                )
            }

            // 信用卡、负债填的是欠款：说清楚填正数、会从净资产里扣，免得用户按习惯写成负数
            if flow.draft.accountType.expenseBalanceEffect == .increaseDebt {
                Text(text("account.creation.debt_hint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier("account-creation-debt-hint")
            }

            if flow.hasSaveError {
                Label(
                    text("account.creation.save_error.message"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(Color(.ledgerRed))
                .accessibilityIdentifier("account-creation-save-error")
            }

            LedgerSubmitButton(
                title: text(flow.hasSaveError ? "common.retry" : "common.save"),
                isSaving: flow.isSaving
            ) {
                isSheetSaving = true
                Task {
                    await flow.submit(
                        locale: locale,
                        fractionDigits: fractionDigits,
                        onFailure: onFailure
                    ) {
                        onSaved(flow.draft.id)
                    }
                    isSheetSaving = false
                }
            }
            .disabled(!flow.draft.isFormValid(locale: locale, fractionDigits: fractionDigits) || flow.isSaving)
            .accessibilityIdentifier("account-creation-save")
        }
        .navigationTitle(
            AccountLocalization.formatted(
                "account.creation.navigation.title_format",
                value: titleTemplate?.name(locale: locale)
                    ?? flow.draft.accountType.title(locale: locale),
                locale: locale
            )
        )
        .navigationBarBackButtonHidden(flow.isSaving)
    }

    /// 标题里显示的模板：直接新建时自动带上的模板不是用户选的，标题只写类型，如「添加虚拟账户」。
    private var titleTemplate: AccountTemplate? {
        flow.draft.template == flow.draft.accountType.directCreationTemplate ? nil : flow.draft.template
    }

    /// 按表单使用的语言环境解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 账户创建和编辑共用的银行卡号后四位输入项。
struct AccountLastFourDigitsField: View {
    /// 输入项使用的显式语言环境。
    let locale: Locale

    /// 用户输入的银行卡号后四位。
    @Binding var text: String

    /// 自动化与无障碍定位使用的稳定标识。
    let accessibilityIdentifier: String

    var body: some View {
        TextField(
            AccountLocalization.string("account.creation.field.last_four_digits", locale: locale),
            text: $text,
            prompt: Text(
                AccountLocalization.string(
                    "account.creation.field.last_four_digits.placeholder",
                    locale: locale
                )
            )
        )
        .keyboardType(.numberPad)
        .onChange(of: text) { _, newValue in
            let cleanedValue = String(newValue.filter(\.isNumber).prefix(4))
            if cleanedValue != newValue {
                text = cleanedValue
            }
        }
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}
