import Combine
import SwiftData
import SwiftUI

/// 账户资料编辑流程注入的显式保存动作。
typealias AccountEditSaveAction = @MainActor (AccountEditDraft) async throws -> Void

/// 编辑表单提交期间的状态，用于防止重复保存并保留可重试错误。
enum AccountEditSubmissionState: Equatable {
    /// 用户正在编辑资料。
    case editing

    /// 正在执行显式保存。
    case saving

    /// 最近一次保存失败。
    case failed
}

/// 持有账户资料编辑草稿并串行协调显式保存。
@MainActor
final class AccountEditFlow: ObservableObject {
    /// 当前编辑中的单份账户资料草稿。
    @Published var draft: AccountEditDraft

    /// 当前提交状态；保存进行中时拒绝后续提交。
    @Published private(set) var submissionState: AccountEditSubmissionState = .editing

    /// 由详情页注入的持久化动作。
    private let saveAction: AccountEditSaveAction

    /// 创建一条可测试的账户资料编辑提交流程。
    init(
        draft: AccountEditDraft,
        saveAction: @escaping AccountEditSaveAction
    ) {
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

    /// 提交当前账户资料；仅保存成功后调用关闭回调。
    func submit(
        onFailure: @escaping @MainActor () -> Void = {},
        onSaved: @escaping @MainActor () -> Void
    ) async {
        guard draft.isFormValid, !isSaving else { return }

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

/// 账户详情中的资料编辑页面；余额继续由独立调整流程管理。
struct AccountEditView: View {
    @Environment(\.locale) private var locale

    /// 当前编辑账户的值类型资料快照。
    let draft: AccountEditDraft

    /// 编辑页面注入的显式保存动作。
    private let saveAction: AccountEditSaveAction

    /// 资料保存成功后的上层刷新动作。
    private let onSaved: @MainActor () -> Void

    /// 创建账户资料编辑页面。
    init(
        draft: AccountEditDraft,
        save: @escaping AccountEditSaveAction,
        onSaved: @escaping @MainActor () -> Void = {}
    ) {
        self.draft = draft
        saveAction = save
        self.onSaved = onSaved
    }

    /// 兼容预览和既有调用方，将模型立即转换为值类型草稿。
    init(
        account: Account,
        save: @escaping AccountEditSaveAction,
        onSaved: @escaping @MainActor () -> Void = {}
    ) {
        self.init(draft: AccountEditDraft(account: account), save: save, onSaved: onSaved)
    }

    var body: some View {
        AccountEditFormView(
            draft: draft,
            locale: locale,
            saveAction: saveAction,
            onSaved: onSaved
        )
        .navigationTitle(AccountLocalization.string("account.edit.title", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 编辑账户资料的实际表单，类型和余额均由其他业务流程管理。
private struct AccountEditFormView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @StateObject private var flow: AccountEditFlow

    /// 账户是否已经有流水：有流水的账户不能再改币种。打开页面时查一次，查到之前先当作有，币种这一行点不开。
    @State private var hasTransactions = true

    /// 是否正在选所属机构；选好后置回 `false`，不管进到第几层都直接回到表单。
    @State private var isPickingInstitution = false

    /// 编辑表单与保存动作共用的语言环境。
    let locale: Locale

    /// 显式保存成功后的关闭动作。
    let onSaved: @MainActor () -> Void

    init(
        draft: AccountEditDraft,
        locale: Locale,
        saveAction: @escaping AccountEditSaveAction,
        onSaved: @escaping @MainActor () -> Void
    ) {
        _flow = StateObject(
            wrappedValue: AccountEditFlow(
                draft: draft,
                saveAction: saveAction
            )
        )
        self.locale = locale
        self.onSaved = onSaved
    }

    var body: some View {
        LedgerFormPage {
            LedgerCard(seed: 114) {
                if flow.draft.accountType?.showsInstitution == true {
                    institutionRow
                }

                if flow.draft.accountType?.showsEditableName ?? true {
                    LedgerFormRow(title: text("account.creation.field.name")) {
                        TextField(
                            text("account.creation.field.name"),
                            text: $flow.draft.name,
                            prompt: Text(verbatim: "")
                        )
                        .accessibilityIdentifier("account-edit-name")
                    }
                }

                if flow.draft.accountType?.showsLastFourDigits == true {
                    LedgerFormRow(title: text("account.detail.last_four_digits")) {
                        AccountLastFourDigitsField(
                            locale: locale,
                            text: $flow.draft.lastFourDigits,
                            accessibilityIdentifier: "account-edit-last-four-digits"
                        )
                    }
                }

                LedgerFormRow(title: text("account.detail.note")) {
                    TextField(
                        text("account.creation.field.note"),
                        text: $flow.draft.note,
                        prompt: Text(text("common.optional"))
                    )
                    .accessibilityIdentifier("account-edit-note")
                }

                // 还没有流水时可以改币种（只换符号、不换算）；有流水后只显示
                AccountCurrencyRow(
                    foreignCurrencyCode: $flow.draft.foreignCurrencyCode,
                    isLocked: hasTransactions,
                    identifierPrefix: "account-edit"
                )
            }

            Text(footnote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            // 「计入净资产」单独一张卡片放在最下面，和名称、备注一起保存
            LedgerCard(seed: 115) {
                Toggle(isOn: $flow.draft.countsTowardNetWorth) {
                    Text(text("account.edit.counts_in_net_worth"))
                        .foregroundStyle(.secondary)
                }
                .ledgerCardRow()
                .accessibilityIdentifier("account-edit-counts-in-net-worth")
            }

            Text(text("account.edit.counts_in_net_worth.footnote"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)

            if flow.hasSaveError {
                Label(
                    text("account.edit.save_error.message"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(Color(.ledgerRed))
                .accessibilityIdentifier("account-edit-save-error")
            }

            LedgerSubmitButton(
                title: text(flow.hasSaveError ? "common.retry" : "common.save"),
                isSaving: flow.isSaving
            ) {
                Task {
                    await flow.submit {
                        onSaved()
                        dismiss()
                    }
                }
            }
            .disabled(!flow.draft.isFormValid || flow.isSaving)
            .accessibilityIdentifier("account-edit-save")
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    dismiss()
                } label: {
                    Label(AccountLocalization.string("common.close", locale: locale), systemImage: "xmark")
                }
                .disabled(flow.isSaving)
                .accessibilityLabel(AccountLocalization.string("common.close", locale: locale))
                .accessibilityIdentifier("account-edit-close")
            }
        }
        .interactiveDismissDisabled(flow.isSaving)
        .navigationDestination(isPresented: $isPickingInstitution) {
            if let accountType = flow.draft.accountType {
                AccountInstitutionPickerView(
                    accountType: accountType,
                    selectedTemplateID: flow.draft.templateID
                ) { template in
                    flow.draft.selectInstitution(template, locale: locale)
                    isPickingInstitution = false
                }
            }
        }
        .task {
            hasTransactions = (try? LocalAccountRepository(container: modelContext.container)
                .hasTransactions(accountID: flow.draft.id)) ?? true
        }
    }

    /// 表单下方的说明：能换机构的账户先说明换了不影响余额和流水，再说明哪些内容不在这里改。
    private var footnote: String {
        let immutable = text(hasTransactions ? "account.edit.immutable_message_currency" : "account.edit.immutable_message")
        guard flow.draft.accountType?.showsInstitution == true else { return immutable }
        return [text("account.edit.institution_message"), immutable].joined(separator: "\n")
    }

    /// 所属机构一行，点了去换。机构已经下架、找不到模板时显示存的名称，也能换。
    private var institutionRow: some View {
        let template = AccountTemplate.template(id: flow.draft.templateID, matching: flow.draft.accountType)
        return Button {
            isPickingInstitution = true
        } label: {
            LedgerFormRow(title: text("account.detail.institution")) {
                HStack(spacing: 8) {
                    if let template {
                        AccountTemplateIcon(template: template, size: 22)
                    }
                    Text(template?.name(locale: locale) ?? flow.draft.name)
                    LedgerChevron()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(flow.isSaving)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("account-edit-institution")
    }

    /// 按当前应用语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }

}

#Preview {
    NavigationStack {
        AccountEditView(
            account: Account(
                id: UUID(),
                typeRawValue: AccountType.cash.rawValue,
                templateID: nil,
                name: "现金",
                note: nil,
                lastFourDigits: nil,
                balance: 40,
                currencyCode: BookkeepingCurrency.fallbackCode,
                createdAt: .now,
                updatedAt: .now
            ),
            save: { _ in }
        )
    }
    .modelContainer(
        for: [Account.self, AccountTransaction.self, BookkeepingPreference.self],
        inMemory: true
    )
}
