import SwiftData
import SwiftUI
import UIKit

/// “我的 › 设置”二级页面：和记账、数据都没关系的项目，语言、外观、密码锁、账号、协议和评分。
///
/// 记账怎么记在 `BookkeepingSettingsView`，数据存在哪、怎么导入导出在 `DataSettingsView`，这里不放。
/// 分组顺序为通用、隐私与安全、关于。登录后「隐私与安全」里多两行：「账号与安全」（登录方式、绑定邮箱、注销芽豆账号）和红色的「退出登录」。
/// 「关于」第一行「给芽豆账本评分」，跳到 App Store 的写评论页，然后是「更多芽豆产品」，后面是协议。
/// 「重看引导」不在这里，在「开发」页（`DeveloperView`，只有从 Xcode 装的包才有）。
struct SettingsView: View {
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    /// 打开 App Store 的评分页。
    @Environment(\.openURL) private var openURL
    /// 全局登录状态；只决定是否显示账号与安全、退出登录两行。
    @Environment(AuthStore.self) private var authStore
    /// 云端同步的绑定状态，退出登录时据此决定是否询问保留本机数据；预览中没有注入时为 nil。
    @Environment(SyncLifecycle.self) private var syncLifecycle: SyncLifecycle?
    /// 隐私政策同意状态；离线模式下隐藏账号与安全、退出登录两行。预览中没有注入时为 nil，按允许联网处理。
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?
    /// 应用锁状态机：开关和上锁时长只由它读写。预览中没有注入时为 nil，不显示密码锁。
    @Environment(AppLockController.self) private var appLock: AppLockController?
    /// 数据联动状态，退出登录时清掉当前账号的物品估值缓存；预览中没有注入时为 nil。
    @Environment(DataLinkStore.self) private var dataLinks: DataLinkStore?
    /// 芽豆系列的产品目录，由「我的」页刷新；预览中没有注入时为 nil。
    @Environment(SeriesCatalogStore.self) private var seriesCatalog: SeriesCatalogStore?
    /// 退出登录后回到「我的」并弹出「已退出登录」；预览里取不到时为 nil，改用 `dismiss()`。
    @Environment(\.profileRootReturn) private var returnToProfile
    @Environment(\.dismiss) private var dismiss

    /// 与窗口根部共享语言偏好，修改后立即更新界面文案。
    @AppStorage(AppLanguage.storageKey) private var language: AppLanguage = .system
    /// 与窗口根部共享外观偏好，修改后立即同步亮暗色。
    @AppStorage(AppAppearance.storageKey) private var appearance: AppAppearance = .system
    /// 全局正负颜色，账单、账户、点数等页面的金额都读同一个键，修改后立即生效。
    @AppStorage(AmountColorConvention.storageKey) private var amountColors: AmountColorConvention = .regionDefault()
    /// 启动页面偏好：底部导航顺序立即更新，落点在下次冷启动时生效。
    @AppStorage(AppStartPage.storageKey) private var startPage: AppStartPage = .home
    /// 全局触感开关，所有 `appHaptic` 与 `AppHaptics.play` 都读同一个键，修改后立即生效。
    @AppStorage(AppHaptics.storageKey) private var isHapticsEnabled = true
    /// 登录时选定的服务器地区（`ServerRegion` 的原始值）；观察它，退出后换个地区重新登录时最底下那一行马上跟着变。
    @AppStorage(ServerRegion.storageKey) private var storedServerRegion: String?
    /// 开发页选的模拟地区；用于同步刷新底部 ICP 备案号的显隐。
    @AppStorage(AppRegion.overrideStorageKey) private var regionOverride: String?
    /// 打开应用锁时发现设备没设置密码，提示先去系统设置里设置。
    @State private var isAppLockPasscodeRequiredPresented = false
    /// 退出登录前的二次确认（本机数据没有同步到当前账号时）。
    @State private var isSignOutConfirmationPresented = false
    /// 退出登录时选择保留还是清除本机数据（本机数据已同步到当前账号时）。
    @State private var isSignOutChoicePresented = false
    /// 退出前处理本机数据失败的提示。
    @State private var isSignOutFailurePresented = false
    /// 正在退出登录（含退出前的最后一次同步）。
    @State private var isSigningOut = false
    /// 从“关于”分组打开的协议，在 App 内用 Safari 视图显示。
    @State private var presentedLegalDocument: LegalDocument?

    var body: some View {
        ScrollView {
            VStack(spacing: ProfileSettingsLayout.sectionSpacing) {
                ProfileSettingsSection("settings.section.general") {
                    pickerRow("profile.language.title", symbol: "globe", selection: $language) {
                        $0.titleLocalizationKey
                    }
                    .accessibilityIdentifier("profile-language")

                    ProfileSettingsRowDivider()

                    pickerRow("profile.appearance.title", symbol: "circle.lefthalf.filled", selection: $appearance) {
                        $0.titleLocalizationKey
                    }
                    .accessibilityIdentifier("profile-appearance")

                    ProfileSettingsRowDivider()

                    amountColorsRow
                        .accessibilityIdentifier("settings-amount-colors")

                    ProfileSettingsRowDivider()

                    pickerRow("profile.start_page.title", symbol: "house", selection: $startPage) {
                        $0.titleLocalizationKey
                    }
                    .accessibilityIdentifier("profile-start-page")

                    ProfileSettingsRowDivider()

                    Toggle(isOn: $isHapticsEnabled) {
                        Label(text("settings.haptics.title"), systemImage: "iphone.radiowaves.left.and.right")
                            .labelStyle(ProfileSettingsLabelStyle())
                    }
                    .profileControlRow()
                    // 打开时轻轻震一下，让用户马上感受到效果
                    .appHaptic(.selection, trigger: isHapticsEnabled) { _, isOn in isOn }
                    .accessibilityIdentifier("settings-haptics")
                }

                securitySection

                ProfileSettingsSection("settings.section.about") {
                    // 跳到 App Store 的写评论页；和系统评分弹窗不同，用户主动点时不受系统次数限制
                    if let reviewURL = AppStoreLink.writeReviewURL(id: AppUpdatePrompt.appStoreID) {
                        Button {
                            openURL(reviewURL)
                        } label: {
                            ProfileSettingsRow(titleKey: "settings.about.rateApp", symbol: "star")
                        }
                        .accessibilityIdentifier("settings-rate-app")

                        ProfileSettingsRowDivider()
                    }

                    // 目录里除了本 App 没有别的产品时不显示入口，避免点进去是空页面；离线模式不联网，也不显示
                    if privacyAgreement?.allowsNetwork ?? true, seriesCatalog?.products.isEmpty == false {
                        NavigationLink(value: ProfileRoute.moreProducts) {
                            ProfileSettingsRow(titleKey: "series.title", symbol: "square.stack.3d.up")
                        }
                        .accessibilityIdentifier("settings-more-products")

                        ProfileSettingsRowDivider()
                    }

                    // 重看引导在「开发」页（只有从 Xcode 装的包有），这里只放评分、更多产品和协议
                    ForEach(LegalDocument.allCases) { document in
                        // 分隔线只画在两行之间，第一份协议上方不画
                        if document != LegalDocument.allCases.first {
                            ProfileSettingsRowDivider()
                        }

                        Button {
                            presentedLegalDocument = document
                        } label: {
                            ProfileSettingsRow(titleKey: document.titleLocalizationKey, symbol: document.systemImage)
                        }
                        .accessibilityIdentifier("settings-legal-\(document.rawValue)")
                    }
                }

                // 账户的银行、钱包和订阅服务用的是别家的名称和标志，在这里声明商标归属
                Text(text("settings.about.trademark_notice"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.top, -8)
                    .accessibilityIdentifier("settings-trademark-notice")

                // 最底下写当前账号的服务器地区与大陆 ICP 备案号；均不显示时不占位
                if authStore.isAuthenticated || showsICPBeian {
                    VStack(spacing: 4) {
                        // 服务器地区在登录时按 App Store 地区定下，退出登录前不变；没登录时还没定，不显示
                        if authStore.isAuthenticated {
                            Text(serverRegionText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 20)
                                .accessibilityIdentifier("settings-server-region")
                        }

                        ICPBeianLink(
                            isSignedIn: authStore.isAuthenticated,
                            font: .footnote,
                            accessibilityIdentifier: "settings-icp-beian"
                        )

                        AIAlgorithmFilingNotice(
                            isSignedIn: authStore.isAuthenticated,
                            font: .footnote,
                            alignment: .center,
                            accessibilityIdentifier: "settings-ai-algorithm-filing"
                        )
                        .padding(.horizontal, 20)
                    }
                    .frame(maxWidth: .infinity)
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
        .navigationTitle(text("settings.title"))
        .navigationBarTitleDisplayMode(.inline)
        .legalDocumentSheet($presentedLegalDocument)
        .alert(text("auth.sign_out.confirm.title"), isPresented: $isSignOutConfirmationPresented) {
            Button(text("auth.sign_out.action"), role: .destructive) {
                Task {
                    // 必须在 signOut 之前、userID 还在时清掉这个账号的联动缓存
                    dataLinks?.clearCurrentUserCache()
                    await authStore.signOut()
                    finishSignOut()
                }
            }
            .accessibilityIdentifier("profile-sign-out-confirm")

            Button(text("common.cancel"), role: .cancel) {}
        } message: {
            Text(text("auth.sign_out.confirm.message"))
        }
        .confirmationDialog(
            text("auth.sign_out.choice.title"),
            isPresented: $isSignOutChoicePresented,
            titleVisibility: .visible
        ) {
            Button(text("auth.sign_out.choice.keep")) {
                Task { await signOut(.keepOnDevice) }
            }
            .accessibilityIdentifier("profile-sign-out-keep")

            Button(text("auth.sign_out.choice.erase"), role: .destructive) {
                Task { await signOut(.eraseFromDevice) }
            }
            .accessibilityIdentifier("profile-sign-out-erase")

            Button(text("common.cancel"), role: .cancel) {}
        } message: {
            Text(text("auth.sign_out.choice.message"))
        }
        .alert(text("auth.sign_out.failed"), isPresented: $isSignOutFailurePresented) {
            Button(text("common.close"), role: .cancel) {}
        }
        .alert(text("settings.app_lock.passcode_required.title"), isPresented: $isAppLockPasscodeRequiredPresented) {
            // 「去设置」文案是通用的，复用提醒权限被拒时的同一个键
            Button(text("reminder.denied.settings")) {
                SystemPermission.openAppSettings()
            }
            Button(text("common.cancel"), role: .cancel) {}
        } message: {
            Text(text("settings.app_lock.passcode_required.message"))
        }
    }

    /// 是否显示「账号与安全」「退出登录」：要读写 Logto、撤销远端凭证，离线模式（没同意隐私政策）下都不显示；已登录用户不会因此退出。
    private var showsAccountRows: Bool {
        authStore.isAuthenticated && privacyAgreement?.allowsNetwork ?? true
    }

    /// 「隐私与安全」分组：应用锁，登录后再加上账号与安全、退出登录；一行都没有时整组不显示。
    @ViewBuilder
    private var securitySection: some View {
        if appLock != nil || showsAccountRows {
            ProfileSettingsSection("settings.section.security") {
                if let appLock {
                    appLockRows(appLock)
                }

                if showsAccountRows {
                    if appLock != nil {
                        ProfileSettingsRowDivider()
                    }
                    accountRows
                }
            }
        }
    }

    /// 应用锁开关，打开后多一行「离开多久后上锁」。
    ///
    /// - Parameter appLock: 应用锁状态机。
    @ViewBuilder
    private func appLockRows(_ appLock: AppLockController) -> some View {
        Toggle(isOn: Binding(get: { appLock.isEnabled }, set: { setAppLockEnabled($0) })) {
            Label(text("settings.app_lock.title"), systemImage: "faceid")
                .labelStyle(ProfileSettingsLabelStyle())
        }
        .profileControlRow()
        .accessibilityIdentifier("settings-app-lock")

        if appLock.isEnabled {
            ProfileSettingsRowDivider()

            pickerRow(
                "settings.app_lock.timeout.title",
                symbol: "timer",
                selection: Binding(get: { appLock.timeout }, set: { appLock.timeout = $0 })
            ) {
                $0.titleLocalizationKey
            }
            .accessibilityIdentifier("settings-app-lock-timeout")
        }
    }

    /// 账号与安全、退出登录两行；注销芽豆账号在「账号与安全」页底部。
    @ViewBuilder
    private var accountRows: some View {
        // 走路径导航（见 `ProfileRoute.accountSecurity`）：退出登录后这一行消失，页面仍留在栈里
        NavigationLink(value: ProfileRoute.accountSecurity) {
            ProfileSettingsRow(titleKey: "account.security.title", symbol: "lock.shield")
        }
        .disabled(isSigningOut)
        .accessibilityIdentifier("settings-account-security")

        ProfileSettingsRowDivider()

        Button {
            beginSignOut()
        } label: {
            Label(text("auth.sign_out.action"), systemImage: "rectangle.portrait.and.arrow.right")
        }
        .labelStyle(ProfileExportLabelStyle(color: .red))
        .disabled(authStore.isBusy || authStore.isDeletingAccount || isSigningOut)
        .accessibilityIdentifier("profile-sign-out")
    }

    /// 打开或关闭应用锁。
    ///
    /// 关闭时直接关，不再验证一次；打开时先验证一次设备主人，通过才真正打开，
    /// 取消或失败时开关保持关闭，设备没设置密码时弹窗说明要先去系统设置里设置。
    ///
    /// - Parameter isEnabled: 用户想要的开关状态。
    private func setAppLockEnabled(_ isEnabled: Bool) {
        guard let appLock else { return }
        guard isEnabled else {
            appLock.disable()
            return
        }
        Task {
            switch await appLock.enable() {
            case .enabled, .notAuthenticated:
                break
            case .passcodeNotSet:
                isAppLockPasscodeRequiredPresented = true
            }
        }
    }

    /// 点击后弹出系统菜单的偏好行，行尾显示当前选项。
    ///
    /// - Parameters:
    ///   - titleKey: 行标题与菜单标题的本地化 key。
    ///   - symbol: 行图标。
    ///   - selection: 绑定的偏好值。
    ///   - optionTitleKey: 取每个选项标题本地化 key 的方法。
    private func pickerRow<Option: CaseIterable & Identifiable & Hashable>(
        _ titleKey: String,
        symbol: String,
        selection: Binding<Option>,
        optionTitleKey: @escaping (Option) -> String
    ) -> some View where Option.AllCases: RandomAccessCollection {
        Menu {
            Picker(text(titleKey), selection: selection) {
                ForEach(Option.allCases) { option in
                    Text(text(optionTitleKey(option))).tag(option)
                }
            }
        } label: {
            ProfileSettingsRow(titleKey: titleKey, symbol: symbol, value: text(optionTitleKey(selection.wrappedValue)))
        }
    }

    /// 正负颜色偏好行；系统菜单不支持给部分文字上色，菜单项用带颜色的加减号示意两种配色。
    private var amountColorsRow: some View {
        Menu {
            Picker(text("settings.amount_colors.title"), selection: $amountColors) {
                ForEach(AmountColorConvention.allCases) { option in
                    Label {
                        Text(text(option.titleLocalizationKey))
                    } icon: {
                        option.swatch(colorScheme: colorScheme)
                    }
                    .tag(option)
                }
            }
        } label: {
            ProfileSettingsRow(
                titleKey: "settings.amount_colors.title",
                symbol: "plusminus",
                value: text(amountColors.titleLocalizationKey)
            )
        }
    }

    /// 点击退出登录：本机数据已同步到当前账号时让用户选择保留还是清除，否则只做二次确认。
    private func beginSignOut() {
        // 兜底：注销进行中（「账号与安全」页的注销弹层盖着整个界面，正常点不到这里）不能退出，凭证一清，服务端的删除就拿不到 token，账号会只删一半
        guard !authStore.isDeletingAccount else { return }
        syncLifecycle?.refreshState()
        if let boundUserID = syncLifecycle?.state.boundUserID, boundUserID == authStore.userID {
            isSignOutChoicePresented = true
        } else {
            isSignOutConfirmationPresented = true
        }
    }

    /// 处理本机数据后退出登录；处理失败时不退出，本机数据和绑定保持原样。
    ///
    /// - Parameter choice: 保留在本机，或从本机清除。
    private func signOut(_ choice: SyncSignOutChoice) async {
        guard let syncLifecycle else { return }
        isSigningOut = true
        defer { isSigningOut = false }
        // 恢复、撤销或清除还在进行时先等它做完，免得清除后又被它写回数据
        await DataOperationActivity.shared.waitUntilIdle()
        do {
            try await syncLifecycle.prepareForSignOut(choice)
        } catch {
            isSignOutFailurePresented = true
            return
        }
        if choice == .eraseFromDevice {
            // 从本机清除是为了不在这台设备上留下数据：撤销快照、上次导入的记录、最近搜索词
            // 和记住的习惯也一并删除
            DataUndoService(container: modelContext.container).discardSnapshot()
            LocalDataResetService(container: modelContext.container).eraseContentOutsideLedger()
        }
        // 必须在 signOut 之前、userID 还在时清掉这个账号的联动缓存
        dataLinks?.clearCurrentUserCache()
        await authStore.signOut()
        finishSignOut()
    }

    /// 退出登录做完后关掉设置页、回到「我的」，在「我的」页顶弹「已退出登录」；不在「我的」Tab 里（预览）时只关掉本页。
    private func finishSignOut() {
        if let returnToProfile {
            returnToProfile(toast: .success(text("auth.sign_out.done"), accessibilityIdentifier: "profile-sign-out-toast"))
        } else {
            dismiss()
        }
    }

    /// 当前是否需要展示中国大陆 ICP 备案号；用来决定底部信息区是否占位。
    private var showsICPBeian: Bool {
        ICPBeian.isShown(
            regionOverride: regionOverride,
            isSignedIn: authStore.isAuthenticated,
            storedServerRegion: storedServerRegion
        )
    }

    /// 设置页最底下那一行，例如「服务器地区：美国」。
    ///
    /// dev 包不管存的地区，始终连 Mac mini 上的 dev 服务，后面标上「dev」，免得误以为连的是线上那台。
    private var serverRegionText: String {
        let region = ServerRegion.stored(rawValue: storedServerRegion)
        let line = AccountLocalization.formatted(
            "settings.serverRegion",
            value: text(region.settingsLocalizationKey),
            locale: locale
        )
        return AppEnvironment.current == .dev ? "\(line) · dev" : line
    }

    /// 按应用当前语言解析已有 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

#Preview {
    NavigationStack {
        SettingsView()
            .navigationDestination(for: ProfileRoute.self) { $0.destination }
    }
        .environment(AuthStore())
        .modelContainer(for: [Account.self, AccountTransaction.self], inMemory: true)
}
