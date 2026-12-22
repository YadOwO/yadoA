import SwiftUI

/// 账户处置确认页的打开请求：预检快照，加上用户点的是停用还是删除。
struct AccountLifecycleRequest: Identifiable {
    /// 用户从菜单里选的操作。
    enum Kind {
        /// 停用账户，保留全部历史。
        case deactivate

        /// 彻底删除账户。
        case delete
    }

    /// 打开时的预检快照。
    let plan: AccountDisposalPlan

    /// 用户选的操作。
    let kind: Kind

    /// `sheet(item:)` 使用目标账户 UUID 作为稳定标识。
    var id: UUID { plan.id }

    /// 确认页的高度：删除页要选流水怎么处理，内容比停用多，直接用全高，按钮不会被挡在下面。
    var detents: Set<PresentationDetent> {
        switch kind {
        case .deactivate: [.medium, .large]
        case .delete: [.large]
        }
    }
}

/// 账户删除/停用的最终确认界面。
///
/// 删除有收支流水的账户时，用户在这里选保留流水（改记到「不关联账户」，默认）还是一并删除；
/// 一并删除会再确认一次。转账、周期记账会怎么处理，只在账户真的有这些数据时说明。
struct AccountLifecycleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @State private var replacementAccountID: UUID?
    @State private var allowsNoDefault = false

    /// 彻底删除时流水的处理方式；默认保留。
    @State private var disposition: AccountTransactionDisposition = .keep

    /// 是否正在二次确认连流水一起删除。
    @State private var isConfirmingTransactionDeletion = false
    @StateObject private var flow: AccountLifecycleFlow

    /// 当前预检快照；提交时仓库会重新读取并验证。
    let plan: AccountDisposalPlan

    /// 停用还是删除。
    let kind: AccountLifecycleRequest.Kind

    /// 提交成功后的上层刷新动作。
    let onSaved: @MainActor () -> Void

    /// 最终状态漂移后的上层清理动作。
    let onNeedsRefresh: @MainActor () -> Void

    /// 创建生命周期确认页。
    init(
        request: AccountLifecycleRequest,
        save: @escaping AccountLifecycleSaveAction,
        onSaved: @escaping @MainActor () -> Void,
        onNeedsRefresh: @escaping @MainActor () -> Void = {}
    ) {
        plan = request.plan
        kind = request.kind
        self.onSaved = onSaved
        self.onNeedsRefresh = onNeedsRefresh
        let action: AccountDisposalAction = switch request.kind {
        case .deactivate: .deactivate
        case .delete: .deletePermanently(transactions: .keep)
        }
        _flow = StateObject(
            wrappedValue: AccountLifecycleFlow(
                expectation: AccountDisposalExpectation(
                    accountID: request.plan.accountID,
                    action: action,
                    expectedDefaultAccountID: request.plan.defaultAccountID,
                    replacementAccountID: nil,
                    allowsNoDefault: false,
                    // 停用不动流水，流水数量变了也不影响；删除前确认过的笔数必须和提交时一致
                    expectedTransactionCount: request.kind == .delete ? request.plan.transactionCount : nil
                ),
                saveAction: save
            )
        )
    }

    var body: some View {
        LedgerFormPage {
            LedgerCard(seed: 115) {
                LedgerFormRow(title: text("account.lifecycle.account")) {
                    Text(plan.accountName)
                }

                if plan.balance != .zero {
                    LedgerFormRow(title: text("account.lifecycle.current_balance")) {
                        Text(plan.balance.formattedCurrency(locale: locale, currencyCode: plan.balanceCurrencyCode ?? currencyCode))
                            .font(.system(.body, design: .serif))
                            .monospacedDigit()
                    }
                }

            }

            if showsTransactionChoice {
                transactionChoice
            }

            // 后果说明写在方框外；余额未归零、不能停用时用账本红说明为什么不能继续。
            Text(consequence)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(isBlocked ? AnyShapeStyle(Color(.ledgerRed)) : AnyShapeStyle(.secondary))
                .padding(.horizontal, 4)
                .accessibilityIdentifier("account-lifecycle-consequence")

            if plan.isCurrentDefault {
                LedgerCard(seed: 116) {
                    if plan.replacementCandidates.isEmpty {
                        Toggle(text("account.lifecycle.confirm_no_default"), isOn: $allowsNoDefault)
                            .ledgerCardRow()
                            .accessibilityIdentifier("account-lifecycle-no-default")
                            .onChange(of: allowsNoDefault) { _, value in
                                flow.update(
                                    replacementAccountID: replacementAccountID,
                                    allowsNoDefault: value
                                )
                            }
                    } else {
                        Text(text("account.lifecycle.choose_replacement"))
                            .font(.system(.subheadline, design: .serif, weight: .semibold))
                            .ledgerCardRow()

                        ForEach(plan.replacementCandidates) { candidate in
                            Button {
                                replacementAccountID = candidate.id
                                flow.update(
                                    replacementAccountID: candidate.id,
                                    allowsNoDefault: false
                                )
                            } label: {
                                HStack {
                                    Text(candidate.name)
                                    Spacer()
                                    if replacementAccountID == candidate.id {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                                .ledgerCardRow()
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(replacementAccountID == candidate.id ? .isSelected : [])
                            .accessibilityIdentifier("account-lifecycle-replacement-\(candidate.id.uuidString)")
                        }
                    }
                }
            }

            if let error = flow.lastError {
                Label(
                    text(error.isStateChanged ? "account.lifecycle.state_changed" : "account.lifecycle.save_error"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.footnote)
                .foregroundStyle(Color(.ledgerRed))
                .accessibilityIdentifier("account-lifecycle-error")
            }

            LedgerSubmitButton(
                title: submitTitle,
                isSaving: flow.isSaving,
                isDestructive: kind == .delete
            ) {
                if deletesTransactions {
                    isConfirmingTransactionDeletion = true
                } else {
                    submit()
                }
            }
            .disabled(!canSubmit)
            .accessibilityIdentifier("account-lifecycle-submit")
        }
        .navigationTitle(
            text(kind == .delete ? "account.lifecycle.delete_account" : "account.lifecycle.deactivate")
        )
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(AccountLocalization.string("common.cancel", locale: locale), systemImage: "xmark") {
                    dismiss()
                }
                .disabled(flow.isSaving)
            }
        }
        .confirmationDialog(
            count("account.lifecycle.delete_with_entries.confirm_title", plan.removalImpact.bookkeepingCount),
            isPresented: $isConfirmingTransactionDeletion,
            titleVisibility: .visible
        ) {
            Button(text("account.lifecycle.delete"), role: .destructive) {
                submit()
            }
            .accessibilityIdentifier("account-lifecycle-confirm-delete-entries")
            Button(text("common.cancel"), role: .cancel) {}
        } message: {
            Text(text("account.lifecycle.delete.irreversible"))
        }
        .interactiveDismissDisabled(flow.isSaving)
        .appHaptic(.error, trigger: flow.lastError != nil) { _, failed in failed }
    }

    /// 按当前应用语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }

    /// 把数量填进本地化文案。
    private func count(_ key: String, _ value: Int) -> String {
        String(format: text(key), locale: locale, value)
    }

    /// 流水的处理方式：保留，或一并删除。
    @ViewBuilder
    private var transactionChoice: some View {
        Text(count("account.lifecycle.entries.header", plan.removalImpact.bookkeepingCount))
            .font(.system(.headline, design: .serif))
            .padding(.horizontal, 4)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)

        LedgerCard(seed: 117) {
            choiceRow(
                .keep,
                title: text("account.lifecycle.entries.keep"),
                detail: text("account.lifecycle.entries.keep.detail"),
                identifier: "account-lifecycle-keep-entries"
            )
            choiceRow(
                .delete,
                title: text("account.lifecycle.entries.delete"),
                detail: text("account.lifecycle.entries.delete.detail"),
                identifier: "account-lifecycle-delete-entries"
            )
        }
    }

    /// 一个处理方式选项；选中的那个在行首显示实心圆点。
    private func choiceRow(
        _ value: AccountTransactionDisposition,
        title: String,
        detail: String,
        identifier: String
    ) -> some View {
        let isSelected = disposition == value
        return Button {
            disposition = value
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .ledgerCardRow()
        }
        .buttonStyle(.plain)
        .disabled(flow.isSaving)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    /// 提交当前选择；成功或状态已变化时关闭本页。
    private func submit() {
        flow.update(
            replacementAccountID: replacementAccountID,
            allowsNoDefault: allowsNoDefault,
            transactions: disposition
        )
        flow.submit(
            onSaved: {
                AppHaptics.play(.destructive)
                onSaved()
                dismiss()
            },
            onNeedsRefresh: {
                onNeedsRefresh()
                dismiss()
            }
        )
    }

    /// 只有删除带收支流水的账户时才需要选流水怎么处理。
    private var showsTransactionChoice: Bool {
        kind == .delete && plan.removalImpact.bookkeepingCount > 0
    }

    /// 当前选择会不会连流水一起删除。
    private var deletesTransactions: Bool {
        showsTransactionChoice && disposition == .delete
    }

    /// 提交按钮的文案；连流水一起删除时写明笔数。
    private var submitTitle: String {
        switch kind {
        case .deactivate:
            text("account.lifecycle.deactivate")
        case .delete:
            deletesTransactions
                ? count("account.lifecycle.delete_with_entries.submit", plan.removalImpact.bookkeepingCount)
                : text("account.lifecycle.delete_account")
        }
    }

    /// 余额不为零时不能停用。
    private var isBlocked: Bool {
        kind == .deactivate && !plan.canDeactivate
    }

    /// 当前操作的后果或受阻原因；删除时逐条写明转账、周期记账会怎么处理，没有的不写。
    private var consequence: String {
        guard kind == .delete else {
            return text(plan.canDeactivate ? "account.lifecycle.deactivate_warning" : "account.lifecycle.deactivate_blocked")
        }
        let impact = plan.removalImpact
        var lines: [String] = []
        if impact.transferCount > 0 {
            lines.append(count("account.lifecycle.delete.transfers", impact.transferCount))
        }
        if impact.recurringRuleCount > 0 {
            lines.append(count("account.lifecycle.delete.recurring", impact.recurringRuleCount))
        }
        lines.append(text("account.lifecycle.delete.irreversible"))
        return lines.joined(separator: "\n")
    }

    /// 只有预检允许且默认处置条件已满足时开放提交。
    private var canSubmit: Bool {
        guard !flow.isSaving, !isBlocked else { return false }
        guard !plan.isCurrentDefault else {
            return plan.replacementCandidates.isEmpty ? allowsNoDefault : replacementAccountID != nil
        }
        return true
    }
}
