import SwiftData
import SwiftUI

/// “我的 › 数据与同步”二级页面：数据存在哪、怎么备份、怎么搬进搬出。
///
/// 分组顺序为同步、备份、导入与表格；「清除所有数据」单独一组放在最后，红色显示，点了还要二次确认。
/// 能撤销时，「撤销上次恢复 / 清除」出现在备份组末尾，「撤销上次导入」出现在导入那一行下面。
struct DataSettingsView: View {
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext
    /// 全局登录状态；预览中没有注入时为 nil，按未登录处理。
    @Environment(AuthStore.self) private var authStore: AuthStore?
    /// 云端同步的绑定与开关；预览中没有注入时为 nil。
    @Environment(SyncLifecycle.self) private var syncLifecycle: SyncLifecycle?
    /// 数据联动状态；hub 打开了联动来源时才显示「数据联动」入口。预览中没有注入时为 nil。
    @Environment(DataLinkStore.self) private var dataLinks: DataLinkStore?
    /// 隐私政策同意状态；离线模式下不显示「同步」一组。预览中没有注入时为 nil，按允许联网处理。
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?

    /// 页内轻提示：备份、Excel 导出完成后弹出。
    @State private var toast: AppToast?

    var body: some View {
        ScrollView {
            VStack(spacing: ProfileSettingsLayout.sectionSpacing) {
                // 离线模式（没同意隐私政策）下云同步和数据联动都要联网，整组隐藏
                if isNetworkAllowed {
                    syncSection
                }
                backupSection
                filesSection

                // 清除会清空本机全部记账数据：单独一组放在最后、用红色，和导入导出区分开
                ProfileSettingsSection(nil, seed: "settings.data.section.reset") {
                    DataResetEntryView(container: modelContext.container)
                        .labelStyle(ProfileExportLabelStyle(color: .red))
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        // 两栏右栏、iPad 横屏这类宽容器里居中排成一栏，设置项的标题和取值不会隔得太远
        .readableContentWidth()
        .paperPage()
        .appToast($toast)
        .navigationTitle(text("settings.data.title"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { syncLifecycle?.refreshState() }
    }

    /// 是否允许联网；没注入同意状态时按允许处理。
    private var isNetworkAllowed: Bool {
        privacyAgreement?.allowsNetwork ?? true
    }

    /// 当前账号的云端同步是否开着。
    private var isSyncOn: Bool {
        authStore?.isAuthenticated == true && syncLifecycle?.isSyncOn(for: authStore?.userID) == true
    }

    /// 「同步」：云端同步；已登录并且 hub 打开了芽豆有物联动时再加一行数据联动。
    private var syncSection: some View {
        ProfileSettingsSection("sync.section.sync") {
            NavigationLink(value: ProfileRoute.sync) {
                ProfileSettingsRow(
                    titleKey: "sync.title",
                    symbol: "icloud",
                    value: text(isSyncOn ? "sync.row.on" : "sync.row.off"),
                    // 已开启用账本绿表示生效，未开启保持灰色；账本绿已配好浅色与深色两套
                    valueTint: isSyncOn ? Color(.ledgerGreen) : nil
                )
            }
            .accessibilityIdentifier("profile-sync")

            if authStore?.isAuthenticated == true, dataLinks?.isItemValueLinkAvailable == true {
                let isGranted = dataLinks?.isItemValueGranted == true

                ProfileSettingsRowDivider()

                NavigationLink(value: ProfileRoute.dataLinks) {
                    ProfileSettingsRow(
                        titleKey: "dataLink.title",
                        symbol: "link",
                        value: isGranted ? text("dataLink.row.linked") : "",
                        valueTint: isGranted ? Color(.ledgerGreen) : nil
                    )
                }
                .accessibilityIdentifier("profile-data-links")
            }
        }
    }

    /// 「备份」：导出全部数据、从备份恢复；刚恢复或清除过时多一行撤销。
    private var backupSection: some View {
        ProfileSettingsSection("settings.data.section.backup") {
            DataExportEntryView(container: modelContext.container) {
                toast = .success(text("account.management.export.done"))
            }
            .labelStyle(ProfileExportLabelStyle())

            ProfileSettingsRowDivider()

            DataImportEntryView(container: modelContext.container)
                .labelStyle(ProfileExportLabelStyle())

            DataUndoEntryView(container: modelContext.container) { ProfileSettingsRowDivider() }
                .labelStyle(ProfileExportLabelStyle())
        }
    }

    /// 「导入与表格」：从其他 App 导入、导出为 Excel。
    private var filesSection: some View {
        ProfileSettingsSection("settings.data.section.files") {
            // 从其他 App 导入是往现有账本里加，和整份替换的「从备份恢复」分开放
            BillImportEntryView(container: modelContext.container)
                .labelStyle(ProfileExportLabelStyle())

            BillImportUndoEntryView(container: modelContext.container) { ProfileSettingsRowDivider() }
                .labelStyle(ProfileExportLabelStyle())

            ProfileSettingsRowDivider()

            // 导出为 Excel 是会员功能，给人看、能算的表格；上面的备份导出免费
            ExcelExportEntryView(container: modelContext.container) {
                toast = .success(text("excel_export.done"), accessibilityIdentifier: "excel-export-done-toast")
            }
            .labelStyle(ProfileExportLabelStyle())
        }
    }

    /// 按应用当前语言解析已有 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

#Preview {
    NavigationStack {
        DataSettingsView()
            .navigationDestination(for: ProfileRoute.self) { $0.destination }
    }
        .environment(AuthStore())
        .modelContainer(for: [Account.self, AccountTransaction.self], inMemory: true)
}
