import SwiftData
import SwiftUI

/// 展示停用账户的只读入口；详情页保留历史，可以恢复或彻底删除。
struct DeactivatedAccountListView: View {
    @Environment(\.locale) private var locale
    @Query private var queriedAccounts: [Account]
    /// 记账偏好，用于读取账户分类顺序。
    @Query private var preferences: [BookkeepingPreference]

    var body: some View {
        // 「不关联账户」不由用户管理，即使同步来的副本是停用状态也不列出
        let accounts = queriedAccounts.filter { !$0.isActive && !$0.isUnlinked }

        Group {
            if accounts.isEmpty {
                // 与账户页的空状态一致，图标换成手绘卡片
                ContentUnavailableView {
                    Label {
                        Text(AccountLocalization.string("account.deactivated.empty", locale: locale))
                    } icon: {
                        HandDrawnCardIllustration()
                    }
                }
            } else {
                LedgerFormPage {
                    // 与账户页同样按分类分组排序。
                    AccountSectionCards(
                        sections: AccountDisplayOrder(preferences: preferences).sections(accounts)
                    ) { account in
                        // 上级通过视图目标进入此列表，详情沿用同一种导航，避免值路由移除上级页面。
                        NavigationLink {
                            AccountDetailView(accountID: account.id)
                                // 本列表可能是右栏根页面；删除账户后只返回列表，不能拿它的关闭动作把整栏关掉
                                .environment(\.tabDetailClose, nil)
                        } label: {
                            AccountListRow(
                                presentation: AccountListPresentation.row(
                                    for: account,
                                    locale: locale
                                )
                            )
                            .ledgerCardRow()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("deactivated-account-row-\(account.id.uuidString)")
                    }
                }
            }
        }
        .navigationTitle(AccountLocalization.string("account.deactivated.title", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .paperPage()
    }
}
