import SwiftData
import SwiftUI

/// 改一条记住的习惯：写着哪天、怎么记住的，可以换分类、换账户，或整条删掉。
///
/// 右上角保存才算数，关掉不存。在这里选定的直接固定下来，不用等选第二次。
struct BookkeepingHabitEditView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Query private var accounts: [Account]
    /// 记账偏好，用于读取账户的显示顺序。
    @Query private var preferences: [BookkeepingPreference]
    @Query private var categories: [BookkeepingCategory]

    /// 打开时的样子。
    let habit: BookkeepingHabit

    /// 改完存到哪里。
    let store: BookkeepingHabitStore

    /// 选中的分类；没定过或不固定时为 nil。
    @State private var categoryKey: String?

    /// 选中的账户；没定过时为 nil。
    @State private var accountID: UUID?

    /// 正展开着候选项的一行。
    @State private var expandedField: Field?

    /// 可以改的两项。
    private enum Field {
        case category
        case account
    }

    init(habit: BookkeepingHabit, store: BookkeepingHabitStore) {
        self.habit = habit
        self.store = store
        _categoryKey = State(initialValue: habit.categoryKey)
        _accountID = State(initialValue: habit.accountID)
    }

    var body: some View {
        let catalog = BookkeepingCategoryCatalog(categories: categories)
        let content = BookkeepingHabitText(
            catalog: catalog, accounts: accounts, ledgerCurrencyCode: ledgerCurrencyCode, locale: locale
        )

        LedgerFormPage {
            VStack(alignment: .leading, spacing: 6) {
                Text(habit.name)
                    .font(.system(.title2, design: .serif, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(content.origin(of: habit))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)

            LedgerCard(seed: habit.key.handDrawnSeed) {
                if case let .merchant(isIncome) = habit.subject {
                    fieldRow(.category, titleKey: "habit.field.category", value: categoryValue(isIncome: isIncome, content: content)) {
                        ForEach(catalog.items(for: isIncome ? .income : .expense)) { item in
                            chip(item.title(locale: locale), isSelected: item.key == categoryKey) { categoryKey = item.key }
                        }
                    }
                }
                fieldRow(.account, titleKey: "habit.field.account", value: accountValue(content: content)) {
                    // 付款方式不指定账户就没有意义了，要去掉用「删除」
                    if habit.subject != .paymentMethod {
                        chip(text("habit.account.unset"), isSelected: accountID == nil) { accountID = nil }
                    }
                    ForEach(accountOptions(content: content), id: \.id) { option in
                        chip(option.name, isSelected: option.id == accountID) { accountID = option.id }
                    }
                }
            }

            deleteButton
        }
        .navigationTitle(text("habit.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    dismiss()
                } label: {
                    Label(text("common.cancel"), systemImage: "xmark")
                }
                .accessibilityIdentifier("habit-edit-cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    save()
                } label: {
                    Label(text("common.save"), systemImage: "checkmark")
                }
                .disabled(!hasChanges)
                .accessibilityIdentifier("habit-edit-save")
            }
        }
    }

    /// 一行：左边名称、右边现在的值，点开在下面排出候选项。
    private func fieldRow<Options: View>(
        _ field: Field,
        titleKey: String,
        value: String,
        @ViewBuilder options: () -> Options
    ) -> some View {
        let isExpanded = expandedField == field
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy) { expandedField = isExpanded ? nil : field }
            } label: {
                HStack(spacing: 12) {
                    Text(text(titleKey))
                    Spacer(minLength: 8)
                    Text(value)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                    LedgerChevron()
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .ledgerCardRow()
            }
            .buttonStyle(.plain)

            if isExpanded {
                LedgerFlowLayout(spacing: 8) { options() }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
            }
        }
    }

    /// 一个候选项，选中的涂成实墨色。
    private func chip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            AppHaptics.play(.selection)
            withAnimation(.snappy) {
                action()
                expandedField = nil
            }
        } label: {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(isSelected ? Color(.paperBackground) : Color.primary)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background {
                    if isSelected {
                        Capsule().fill(Color.primary)
                    } else {
                        Capsule().strokeBorder(Color.primary.opacity(0.24), lineWidth: 1)
                    }
                }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// 红字删除，下面说清删了以后还能重新记住。
    private var deleteButton: some View {
        VStack(spacing: 4) {
            Button(role: .destructive) {
                AppHaptics.play(.destructive)
                store.delete(id: habit.id)
                dismiss()
            } label: {
                Text(text("habit.delete"))
                    .foregroundStyle(Color(.ledgerRed))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("habit-edit-delete")
            Text(text("habit.delete.note"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    /// 分类现在的值：没定过的写「不指定」，不固定的写「不固定」。
    private func categoryValue(isIncome: Bool, content: BookkeepingHabitText) -> String {
        if let categoryKey {
            return content.categoryTitle(categoryKey, isIncome: isIncome) ?? text("habit.category.missing")
        }
        return text(habit.isCategoryVarying ? "habit.category.varying" : "habit.account.unset")
    }

    /// 账户现在的值。
    private func accountValue(content: BookkeepingHabitText) -> String {
        guard let accountID else { return text("habit.account.unset") }
        return content.accountNames[accountID] ?? text("habit.account.missing")
    }

    /// 能选的账户，顺序和账户页一致。
    private func accountOptions(content: BookkeepingHabitText) -> [(id: UUID, name: String)] {
        AccountListPresentation.sorted(accounts, order: AccountDisplayOrder(preferences: preferences))
            .compactMap { account in content.accountNames[account.id].map { (id: account.id, name: $0) } }
    }

    /// 有没有改过。
    private var hasChanges: Bool {
        categoryKey != habit.categoryKey || accountID != habit.accountID
    }

    /// 存下改过的那几项；没动的保持原样，以前选过的次数也留着。
    private func save() {
        var updated = habit
        if categoryKey != habit.categoryKey { updated.setCategory(categoryKey) }
        if accountID != habit.accountID { updated.setAccount(accountID) }
        updated.source = .page
        updated.updatedAt = .now
        store.replace(updated)
        AppHaptics.play(.success)
        dismiss()
    }

    /// 取文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
