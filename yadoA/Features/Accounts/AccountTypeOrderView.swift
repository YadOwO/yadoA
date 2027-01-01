import SwiftData
import SwiftUI

/// 账户分类排序页：拖动调整分类顺序，账户页和各处选择账户时都按这个顺序排列。
///
/// 页面打开即处于拖动状态；每次拖动后立即保存，没有单独的保存按钮。
struct AccountTypeOrderView: View {
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    @Query private var queriedAccounts: [Account]
    @Query private var preferences: [BookkeepingPreference]

    /// 最近一次保存是否失败。
    @State private var isSaveFailed = false

    /// 手机所在地区（开发包可模拟），决定分类说明里提哪些钱包和支付产品；打开页面时取一次。
    @State private var region = AppRegion.code

    var body: some View {
        let order = AccountDisplayOrder(preferences: preferences)
        // 当地没有信用支付、账本里也没有时不列；没列的由 AccountDisplayOrder 放回信用卡后面
        let categories = order.categories.filter { category in
            category.isAvailable(region: region) || queriedAccounts.contains { $0.category == category }
        }

        List {
            Section {
                ForEach(Array(categories.enumerated()), id: \.element) { index, category in
                    row(category)
                        .ledgerRow(seed: 330 + UInt64(index), showsRule: index != categories.count - 1)
                        .accessibilityIdentifier("account-type-order-row-\(category.rawValue)")
                }
                .onMove { source, destination in
                    var reordered = categories
                    reordered.move(fromOffsets: source, toOffset: destination)
                    save(AccountDisplayOrder(categories: reordered))
                }
            } footer: {
                Text(text("account.type_order.footer"))
            }
        }
        .contentMargins(.top, 4, for: .scrollContent)
        // 这一页只用来排序，打开即可拖动。
        .environment(\.editMode, .constant(.active))
        .animation(.default, value: categories)
        .paperPage()
        .navigationTitle(text("account.type_order.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(text("account.type_order.reset"), systemImage: "arrow.counterclockwise") {
                    save(.default)
                }
                .disabled(order == .default)
                .accessibilityIdentifier("account-type-order-reset")
            }
        }
        .alert(text("account.type_order.save_error"), isPresented: $isSaveFailed) {
            Button(text("common.close"), role: .cancel) {}
        }
    }

    /// 一个分类：图标、名称、包含哪些账户的说明，以及该分类下启用账户的数量。
    private func row(_ category: AccountCategory) -> some View {
        let count = queriedAccounts.count { $0.isActive && $0.category == category }
        return HStack(spacing: 12) {
            Image(systemName: category.symbolName)
                .font(.body)
                .foregroundStyle(category.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(category.title(locale: locale))
                    .foregroundStyle(.primary)
                if let note = note(for: category) {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if count > 0 {
                Text(count.formatted())
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    /// 分类名下面的一行说明，告诉用户这个分类里有哪些账户；没有说明的分类（现金、储蓄卡、信用卡、自定义资产）为 nil。
    ///
    /// 虚拟账户单独写明包含哪些钱包：新建账户时当地常用钱包是单独的快捷入口，用户不知道排序时要拖「虚拟账户」。
    /// 大陆写明微信、支付宝、云闪付，其他地区只笼统写电子钱包和支付应用。
    /// 新建页里虚拟账户的说明是「其他电子钱包」，因为常用钱包已经列在旁边，这里不能照搬。
    ///
    /// - Parameter category: 要说明的分类。
    private func note(for category: AccountCategory) -> String? {
        if category == .virtualAccount {
            return text(
                region == "CN"
                    ? "account.type_order.virtualAccount.note"
                    : "account.type_order.virtualAccount.note.overseas"
            )
        }
        return category.subtitle(locale: locale, region: region)
    }

    /// 写入新的分类顺序，失败时提示。
    private func save(_ order: AccountDisplayOrder) {
        do {
            try LocalAccountRepository(container: modelContext.container).saveAccountTypeOrder(order)
        } catch {
            AppHaptics.play(.error)
            isSaveFailed = true
        }
    }

    /// 按当前应用语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

#Preview {
    NavigationStack {
        AccountTypeOrderView()
    }
    .modelContainer(try! AccountDataContainer.inMemory().modelContainer)
}
