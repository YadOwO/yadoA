import SwiftData
import SwiftUI

/// 「设置 › 记账 › 记住的习惯」：看记住了哪些、挑要哪些不要哪些，点一条进去改或删。
///
/// 打勾的照着记；去掉勾的不再用，也不会重新学。总开关关掉后既不用也不学，列表留着。
/// 版式照 `docs/prototypes/2026-12-24-habits.html`。
struct BookkeepingHabitsView: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Query private var accounts: [Account]
    @Query private var categories: [BookkeepingCategory]

    /// 记住的习惯；预览可以换成别的一份。
    @State private var store: BookkeepingHabitStore

    /// 正在改的一条。
    @State private var editing: BookkeepingHabit?

    init(store: BookkeepingHabitStore? = nil) {
        _store = State(initialValue: store ?? .shared)
    }

    var body: some View {
        let habits = store.habits
        let content = BookkeepingHabitText(
            catalog: BookkeepingCategoryCatalog(categories: categories),
            accounts: accounts,
            ledgerCurrencyCode: ledgerCurrencyCode,
            locale: locale
        )

        ScrollView {
            VStack(spacing: 24) {
                masterSwitch(showsFootnote: !habits.isEmpty)
                if habits.isEmpty {
                    emptyState
                } else {
                    VStack(spacing: 24) {
                        section(
                            "habit.section.merchant",
                            habits: habits.filter { $0.subject != .paymentMethod },
                            content: content
                        )
                        section(
                            "habit.section.payment",
                            habits: habits.filter { $0.subject == .paymentMethod },
                            content: content
                        )
                    }
                    .opacity(store.isEnabled ? 1 : 0.4)
                    .disabled(!store.isEnabled)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .readableContentWidth()
        .paperPage()
        .navigationTitle(text("habit.title"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { habit in
            NavigationStack {
                BookkeepingHabitEditView(habit: habit, store: store)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    /// 总开关，下面说清记的是什么、存在哪里、什么时候会发出去。
    private func masterSwitch(showsFootnote: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { store.isEnabled }, set: { store.setEnabled($0) })) {
                Text(text("habit.switch"))
                    .fontWeight(.medium)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .ledgerFormBorder(seed: "habit.switch".handDrawnSeed)
            .accessibilityIdentifier("habit-master-switch")

            if showsFootnote {
                Text(text("habit.footnote"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
            }
        }
    }

    /// 还没有习惯时告诉用户怎么会有。
    private var emptyState: some View {
        VStack(spacing: 8) {
            Text(text("habit.empty.title"))
                .font(.system(.title3, design: .serif, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(text("habit.empty.message"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 120)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("habit-empty")
    }

    /// 商家或付款方式一组；没有时不显示。
    @ViewBuilder
    private func section(_ titleKey: String, habits: [BookkeepingHabit], content: BookkeepingHabitText) -> some View {
        if !habits.isEmpty {
            ProfileSettingsSection(titleKey) {
                ForEach(habits) { habit in
                    if habit.id != habits.first?.id {
                        ProfileSettingsRowDivider()
                    }
                    row(habit, summary: content.summary(of: habit))
                }
            }
        }
    }

    /// 一条：左边打勾要不要，右边点进去改。
    private func row(_ habit: BookkeepingHabit, summary: String) -> some View {
        HStack(spacing: 0) {
            Button {
                AppHaptics.play(.selection)
                store.setHabitEnabled(!habit.isEnabled, id: habit.id)
            } label: {
                Image(systemName: habit.isEnabled ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(habit.isEnabled ? Color.primary : Color.secondary)
                    .frame(width: 62)
                    .frame(minHeight: 60)
                    .contentShape(.rect)
            }
            .accessibilityLabel(AccountLocalization.formatted("habit.tick", value: habit.name, locale: locale))
            .accessibilityAddTraits(habit.isEnabled ? .isSelected : [])
            .accessibilityIdentifier("habit-tick-\(habit.id.uuidString)")

            Button {
                editing = habit
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(habit.name)
                            .font(.body.weight(.medium))
                            .lineLimit(1)
                        Text(summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .opacity(habit.isEnabled ? 1 : 0.42)
                    Spacer(minLength: 0)
                    LedgerChevron()
                }
                .padding(.vertical, 11)
                .padding(.trailing, 20)
                .frame(minHeight: 60)
                .contentShape(.rect)
            }
            .accessibilityIdentifier("habit-row-\(habit.id.uuidString)")
        }
    }

    /// 取文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

#Preview {
    NavigationStack { BookkeepingHabitsView() }
}
