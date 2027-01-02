//
//  yadoAApp.swift
//  yadoA
//
//  Created by webull_yado on 2026/8/12.
//

import SwiftData
import SwiftUI

@main
struct yadoAApp: App {
    /// 启动时接上通知中心的代理：订阅提醒点了打开详情、App 在前台时也弹横幅，见 `AppNotificationDelegate`。
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// 仅由 UI 自动化参数显式启用的隔离内存容器；生产启动不会创建它。
    private let uiTestingDataContainer: AccountDataContainer?
    /// 隐私政策同意状态：中国大陆地区同意之前不联网，不同意进入离线模式；其他地区不受限制。
    @State private var privacyAgreement: PrivacyAgreementStore
    /// 面容 ID / 密码应用锁：冷启动和从后台回来超时后先验证才能看账本，并在切换器里遮住界面；只在本机完成，不涉及联网。
    @State private var appLock: AppLockController
    /// 全局登录状态，注入环境后由“我的”页读取；不参与本地账本的读写。
    @State private var authStore: AuthStore
    /// 当前账号的 AI 点数，“我的”入口、AI 点数页和语音记账共用；凭证与账号取自 `authStore`。
    @State private var aiPoints: AIPointsStore
    /// 赞踩和「帮忙改进 AI」：记着 AI 刚处理的几轮，用户点赞踩或自己改掉时交给服务端；凭证与账号取自 `authStore`。
    @State private var aiFeedback: AIFeedbackStore
    /// 点数充值：在售商品、购买与交易入账，只在登录后出现；入账后刷新 `aiPoints` 的余额。
    @State private var aiPointsShop: AIPointsShop
    /// 会员：谁是会员、会员页的档位与价格、购买和恢复购买；会员交易经 `aiPointsShop` 上传入账。
    @State private var membership: MembershipStore
    /// 兑换码：打开 Apple 的兑换框，兑换来的会员和点数入账后告诉打开它的页面。
    @State private var offerCodes: OfferCodeRedeemer
    /// App 前后台状态；回到前台时刷新会员状态（可能在别处续费、取消或退款了）。
    @Environment(\.scenePhase) private var scenePhase
    /// 意见反馈的未读回复数，“我的”入口和 Tab 角标共用；凭证与账号取自 `authStore`。
    @State private var feedback: FeedbackStore
    /// 芽豆系列的产品目录，“我的”入口和「更多芽豆产品」页共用；公开数据，与登录状态无关。
    @State private var seriesCatalog: SeriesCatalogStore
    /// 数据联动状态：授权、物品估值汇总缓存和估值设置；授权以 hub 为准，凭证与账号取自 `authStore`。
    @State private var dataLinks: DataLinkStore

    init() {
        // 同意状态最先建好，后面所有会联网的 store 都要靠它判断能不能发请求
        let privacyAgreement = Self.makePrivacyAgreement()
        _privacyAgreement = State(initialValue: privacyAgreement)
        _appLock = State(initialValue: Self.makeAppLock())
        let isNetworkAllowed = { privacyAgreement.allowsNetwork }
        let authStore = AuthStore(isNetworkAllowed: isNetworkAllowed)
        _authStore = State(initialValue: authStore)
        // 建好 AuthStore 再判断：重装后按凭证认回的广州地区也要算上；这时还没发任何请求
        Self.applyMainlandAccountAgreement(privacyAgreement, authStore: authStore)
        let (aiPoints, aiPointsShop) = Self.makeAIPoints(authStore: authStore, isNetworkAllowed: isNetworkAllowed)
        _aiPoints = State(initialValue: aiPoints)
        _aiPointsShop = State(initialValue: aiPointsShop)
        let aiFeedback = AIFeedbackStore(authStore: authStore, isNetworkAllowed: isNetworkAllowed)
        _aiFeedback = State(initialValue: aiFeedback)
        let membership = Self.makeMembership(authStore: authStore, shop: aiPointsShop, isNetworkAllowed: isNetworkAllowed)
        _membership = State(initialValue: membership)
        // 会员专属的模型（DeepSeek）：选模型和每句话取档位时现读会员状态
        aiPoints.membersOnlyAccess = { [weak membership] in membership?.membersOnlyAccess ?? .notMember }
        _offerCodes = State(initialValue: OfferCodeRedeemer(shop: aiPointsShop, membership: membership))
        // 快捷指令在后台拉起 App 截图记账时没有界面环境，从这里取同一份状态
        ScreenshotAutoBookkeepingDependencies.shared.register(
            authStore: authStore,
            aiPoints: aiPoints,
            aiFeedback: aiFeedback,
            membership: membership,
            privacyAgreement: privacyAgreement
        )
        _feedback = State(initialValue: FeedbackStore(authStore: authStore, isNetworkAllowed: isNetworkAllowed))
        _seriesCatalog = State(initialValue: SeriesCatalogStore(isNetworkAllowed: isNetworkAllowed))
        // 汇率是公开数据、不用登录，但同样要等同意隐私协议、不在离线模式才联网
        ExchangeRateStore.shared.isNetworkAllowed = isNetworkAllowed
        _dataLinks = State(initialValue: DataLinkStore(authStore: authStore, isNetworkAllowed: isNetworkAllowed))
        // Release 同样启用；诊断只存本机，只有用户在意见反馈里勾选后才上传
        MetricKitCollector.shared.start()
        LocalDataResetService.removeRetiredContent()
        // 录宣传视频时记录触感和触摸，Release 里是空操作
        PromoRecording.start()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing-in-memory") {
            do {
                // 设计预览沿用隔离启动路径，示例收支不会写入真实账本。
                let container = ProcessInfo.processInfo.arguments.contains("--ui-testing-home-design-preview")
                    ? AccountDataContainer(
                        modelContainer: try HomeDesignPreviewData.makeContainer(),
                        storage: .inMemory
                    )
                    : try AccountDataContainer.inMemory()
                // 最近搜索存在 UserDefaults 里，隔离启动时清掉，避免上一次自动化的搜索词串进来。
                UserDefaults.standard.removeObject(forKey: BookkeepingSearchHistory.storageKey)
                // 上次备份时间存在 UserDefaults 里，隔离启动时清掉，避免上一次自动化的备份记录让提醒卡片不出现。
                UserDefaults.standard.removeObject(forKey: BackupReminderStore.lastExportedAtKey)
                if BackupReminderUITestFixture.isEnabled {
                    // 暂缓记录同样要清掉，保证夹具启动时卡片一定显示；再写入够多、够久的流水。
                    UserDefaults.standard.removeObject(forKey: BackupReminderStore.snoozedUntilKey)
                    try BackupReminderUITestFixture.seed(in: container.modelContainer)
                } else {
                    // 其他用例的夹具流水可能凑够 20 笔，卡片会冒出来干扰原有用例，所以把暂缓期设到无限远。
                    UserDefaults.standard.set(
                        Date.distantFuture.timeIntervalSince1970,
                        forKey: BackupReminderStore.snoozedUntilKey
                    )
                }
                // 首页预算框画过哪个月、预算页手势提示看过没有，隔离启动时都当作第一次。
                HomeBudgetFrameStore.resetTipsForTesting()
                // 「我的」页图标画成过什么样、周期记账和订阅两页什么时候看过，同样当作第一次。
                // 账户页画过点、还没连成线的记号也清掉。
                for key in [
                    ProfileToolsLook.storageKey,
                    RecurringEntryNews.recurringSeenKey,
                    RecurringEntryNews.subscriptionSeenKey,
                    BalanceTrendDots.awaitsConnectionKey,
                ] {
                    UserDefaults.standard.removeObject(forKey: key)
                }
                // 启动页面偏好同样存在 UserDefaults 里，隔离启动时恢复为记账页，保证自动化落点与 Tab 顺序稳定。
                UserDefaults.standard.removeObject(forKey: AppStartPage.storageKey)
                // 首次引导会盖住首页，自动化默认跳过；显式传入参数时从头演示引导
                UserDefaults.standard.removeObject(forKey: OnboardingStore.progressKey)
                UserDefaults.standard.set(
                    !ProcessInfo.processInfo.arguments.contains("--ui-testing-onboarding"),
                    forKey: OnboardingStore.completedKey
                )
                if ProcessInfo.processInfo.arguments.contains("--ui-testing-home-fixture") {
                    if ProcessInfo.processInfo.arguments.contains("--ui-testing-reset-home-summary-visibility") {
                        UserDefaults.standard.set(false, forKey: "home.summary.amountsVisible")
                    }
                    try HomeUITestFixture.seed(in: container.modelContainer)
                }
                if ProcessInfo.processInfo.arguments.contains("--ui-testing-export-fixture") {
                    try HomeUITestFixture.seedExport(in: container.modelContainer)
                }
                if ProcessInfo.processInfo.arguments.contains("--ui-testing-bookkeeping-search-fixture") {
                    try HomeUITestFixture.seedBookkeepingSearch(in: container.modelContainer)
                }
                if BudgetUITestFixture.isEnabled {
                    try BudgetUITestFixture.seed(in: container.modelContainer)
                }
                if AIChatUITestFixture.isEnabled {
                    try AIChatUITestFixture.seed(in: container.modelContainer)
                }
                // App Store 宣传图的演示账本
                if AppStoreScreenshotFixture.isEnabled {
                    try AppStoreScreenshotFixture.seed(in: container.modelContainer)
                }
                uiTestingDataContainer = container
                if ScreenshotShortcutUITestFixture.isEnabled,
                   ProcessInfo.processInfo.arguments.contains("--ui-testing-screenshot-cold-start") {
                    try ScreenshotBookkeepingRouter.shared.receive(ScreenshotShortcutUITestFixture.imageData())
                }
            } catch {
                // UI 自动化绝不能因隔离容器失败而转入生产文件存储。
                fatalError("Unable to create isolated UI testing store: \(error)")
            }
        } else {
            uiTestingDataContainer = nil
        }
        #else
        // Release 构建始终使用生产文件存储，忽略任何自动化启动参数。
        uiTestingDataContainer = nil
        #endif
    }

    /// 创建 AI 点数和充值状态，充值入账后刷新点数余额。
    ///
    /// Debug 构建截内购审核图（`--appstore-scene points`）时换成本地假数据，不联网。
    ///
    /// - Parameters:
    ///   - authStore: 全局登录状态。
    ///   - isNetworkAllowed: 查询当前是否允许联网的动作。
    /// - Returns: 点数状态和充值状态。
    private static func makeAIPoints(
        authStore: AuthStore,
        isNetworkAllowed: @escaping () -> Bool
    ) -> (AIPointsStore, AIPointsShop) {
        #if DEBUG
        if AppStoreScreenshotFixture.signsInDemoAccount {
            let aiPoints = AppStoreScreenshotFixture.makePointsStore()
            return (aiPoints, AppStoreScreenshotFixture.makePointsShop(aiPoints: aiPoints))
        }
        #endif
        let aiPoints = AIPointsStore(authStore: authStore, isNetworkAllowed: isNetworkAllowed)
        return (aiPoints, AIPointsShop(authStore: authStore, aiPoints: aiPoints, isNetworkAllowed: isNetworkAllowed))
    }

    /// 创建会员状态。
    ///
    /// UI 自动化（`--ui-testing-in-memory`）和宣传图模式下默认当作会员，原有用例照常进分类统计、资产分析；
    /// 要测锁住的样子时再加 `--ui-testing-membership-locked`。截订阅审核图（`--appstore-scene membership`）时换成本地假数据，还不是会员。
    ///
    /// - Parameters:
    ///   - authStore: 全局登录状态。
    ///   - shop: 点数充值，负责交易上传。
    ///   - isNetworkAllowed: 查询当前是否允许联网的动作。
    /// - Returns: 会员状态。
    private static func makeMembership(
        authStore: AuthStore,
        shop: AIPointsShop,
        isNetworkAllowed: @escaping () -> Bool
    ) -> MembershipStore {
        #if DEBUG
        if AppStoreScreenshotFixture.opensMembershipSheet {
            return AppStoreScreenshotFixture.makeMembershipStore()
        }
        #endif
        let store = MembershipStore(authStore: authStore, shop: shop, isNetworkAllowed: isNetworkAllowed)
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing-in-memory") || AppStoreScreenshotFixture.isEnabled,
           !arguments.contains("--ui-testing-membership-locked") {
            store.unlocksForTesting()
        }
        #endif
        return store
    }

    /// 创建隐私政策同意状态。
    ///
    /// Debug 构建的 UI 自动化（`--ui-testing-in-memory`）下默认不需要同意，现有用例不会出现同意卡；
    /// 传 `--ui-testing-privacy-agreement` 模拟中国大陆地区，再传 `--ui-testing-privacy-agreement-reset` 清掉上次的选择。
    /// Release 构建忽略这些参数。
    private static func makePrivacyAgreement() -> PrivacyAgreementStore {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing-in-memory") {
            if arguments.contains("--ui-testing-privacy-agreement-reset") {
                PrivacyAgreementStore.reset(in: .standard)
            }
            return PrivacyAgreementStore(requiresAgreement: arguments.contains("--ui-testing-privacy-agreement"))
        }
        #endif
        return PrivacyAgreementStore()
    }

    /// 启动时登录的账号在广州服务器上时，系统地区不是中国大陆也要先同意隐私政策（同意之前不联网）。
    ///
    /// 启动时没读出来的凭证在回到前台时补读成功后，也会再调用一次。
    ///
    /// Debug 构建的 UI 自动化（`--ui-testing-in-memory`）下不管，同意卡只按启动参数出现，见 `makePrivacyAgreement()`。
    ///
    /// - Parameters:
    ///   - privacyAgreement: 隐私政策同意状态。
    ///   - authStore: 刚建好或刚补读过凭证的登录状态。
    private static func applyMainlandAccountAgreement(_ privacyAgreement: PrivacyAgreementStore, authStore: AuthStore) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing-in-memory") { return }
        #endif
        if PrivacyAgreementStore.requiresAgreement(isSignedIn: authStore.isAuthenticated, serverRegion: ServerRegion.current) {
            privacyAgreement.requireAgreementForMainlandAccount()
        }
    }

    /// 创建应用锁状态机。
    ///
    /// Debug 构建的 UI 自动化（`--ui-testing-in-memory`）下改用假验证器，并关闭自动验证，
    /// 靠点「解锁」按钮解锁，锁屏才不会一闪而过；同时清掉上次自动化留下的锁设置，现有 UI 测试不会被锁住。
    /// 其他情况一律用系统设备主人验证，Release 构建忽略这些参数。
    private static func makeAppLock() -> AppLockController {
        // 系统验证界面上的原因说明每次现读语言偏好，用户在 App 内切换语言后立即生效
        let localizedReason: () -> String = {
            AccountLocalization.string(
                "app_lock.reason",
                locale: AppLanguage.stored().resolvedLocale(systemLocale: .current)
            )
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing-in-memory") {
            AppLockUITestFixture.prepare(.standard)
            return AppLockController(
                authenticator: AppLockUITestFixture.Authenticator(),
                autoAuthenticates: false,
                localizedReason: localizedReason
            )
        }
        #endif
        return AppLockController(authenticator: DeviceOwnerAuthenticator(), localizedReason: localizedReason)
    }

    var body: some Scene {
        WindowGroup {
            // 开了锁的冷启动验证通过前不挂载主界面；首次解锁后主界面一直留在视图树里，重新上锁只在独立窗口里盖住
            AppLockGate(controller: appLock) {
                Group {
                    if let uiTestingDataContainer {
                        ContentView()
                            .modelContainer(uiTestingDataContainer.modelContainer)
                    } else {
                        LocalDataBootstrapView {
                            ContentView()
                        }
                    }
                }
            }
            .environment(privacyAgreement)
            .environment(authStore)
            .environment(aiPoints)
            .environment(aiFeedback)
            .environment(aiPointsShop)
            .environment(membership)
            .environment(offerCodes)
            .environment(feedback)
            .environment(seriesCatalog)
            .environment(dataLinks)
            .environment(appLock)
            // 灵动岛下面的落款，截屏时才看得到；挂在显示偏好里面，名字才跟着 App 内选的语言走
            .background { IslandSignatureHost() }
            .modifier(AppDisplayPreferencesModifier())
            // 付了款还没入账的交易：启动时开始监听交易更新，并在启动和每次换账号登录后补传
            // 会员交易也从这里来（例如系统弹出的回归优惠里开通的），上传后马上重新判断会员，不等回到前台；
            // iOS 18～26 兑换码换来的交易也只从这里来，先交给兑换码那边报结果
            .task {
                aiPointsShop.startObservingTransactions { transaction, result in
                    await offerCodes.receive(transaction, result: result)
                    await membership.refresh()
                }
            }
            .task(id: authStore.userID) { await aiPointsShop.processUnfinishedTransactions() }
            // 会员状态：启动、换账号、同意隐私政策后、回到前台时各刷新一次
            .task(id: MembershipRefreshTrigger(userID: authStore.userID, allowsNetwork: privacyAgreement.allowsNetwork)) {
                await membership.refresh()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                // 要在下面几项联网刷新之前：启动时没读出来的登录凭证先补读
                if authStore.reloadCredentialsIfUnread() {
                    // 启动时还不知道登录的是哪个账号，要在发任何请求之前重做一次大陆账号的隐私同意检查
                    Self.applyMainlandAccountAgreement(privacyAgreement, authStore: authStore)
                }
                Task { await membership.refresh() }
                // 控制中心按钮的动作万一在小组件进程里执行，要去的地方记在 App Group 里，这里取走
                WidgetLaunchRouter.shared.collectHandoff()
                // 截图记账的灵动岛提示暂时不用，打开 App 时收掉旧版本留下的
                Task { await ScreenshotResultActivity.endAll() }
            }
            // 点小组件打开 App：挂在最外层，冷启动、应用锁还没解开时也先收下，根导航出现后再跳
            .onOpenURL { url in
                if !WidgetLaunchRouter.shared.receive(url: url) {
                    // App Store 活动页等外部链接
                    AppLinkRouter.shared.receive(url: url)
                }
            }
            // 允许联网后问一次是不是 TestFlight 包，决定显示不显示每句话的耗时（`VoiceTimingFeature.isSummaryVisible`）
            .task(id: privacyAgreement.allowsNetwork) {
                guard privacyAgreement.allowsNetwork else { return }
                await AppDistribution.load()
            }
            // 冷启动、换账号、同意隐私政策后刷新联动列表；没登录或不允许联网时 store 里什么都不发
            .task(
                id: DataLinkRefreshTrigger(
                    isAuthenticated: authStore.isAuthenticated,
                    userID: authStore.userID,
                    isNetworkAllowed: privacyAgreement.allowsNetwork
                )
            ) {
                await dataLinks.refreshLinks()
            }
        }
    }
}

/// 触发刷新联动列表的条件：账号变化，或同意隐私政策后允许联网。
private struct DataLinkRefreshTrigger: Hashable {
    /// 本地是否持有有效凭证；读它是为了登录状态一变就重新求值。
    let isAuthenticated: Bool

    /// 当前登录账号；退出登录时为 nil。
    let userID: String?

    /// 是否允许联网；同意隐私政策后变为 true，立即重新刷新一次。
    let isNetworkAllowed: Bool
}
