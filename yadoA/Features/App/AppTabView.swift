import SwiftData
import SwiftUI

/// 应用当前提供的一级导航入口。
enum AppTab: String, CaseIterable, Hashable {
    /// 记账页入口：按月展示收支总览与流水记录。
    case home

    /// 周、月、年支出图表入口。
    case charts

    /// 本地账户管理入口。
    case accounts

    /// “我的”入口：承载账户、显示、备份等本机设置。
    case profile

    /// Tab 标题对应的稳定本地化键。
    var titleLocalizationKey: String {
        switch self {
        case .home:
            "app.tab.home"
        case .charts:
            "app.tab.charts"
        case .accounts:
            "account.list.title"
        case .profile:
            "profile.title"
        }
    }

    /// Tab 使用的系统语义图标。
    var symbolName: String {
        switch self {
        case .home:
            "book"
        case .charts:
            "chart.bar.xaxis"
        case .accounts:
            "creditcard"
        case .profile:
            "person.crop.circle"
        }
    }

    /// 按启动页面重排底部导航：启动页面排第一，其余保持原有相对顺序，“我的”始终在最右。
    ///
    /// - Parameter first: 用户选择的启动页面对应的 Tab。
    /// - Returns: 底部导航从左到右的 Tab 顺序。
    static func ordered(startingWith first: AppTab) -> [AppTab] {
        guard first != .profile else { return allCases }
        return [first] + allCases.filter { $0 != first }
    }

    /// 当前语言环境下的 Tab 标题。
    func title(locale: Locale = .current) -> String {
        AccountLocalization.string(titleLocalizationKey, locale: locale)
    }
}

/// 记账页导航支持的二级页面；宽屏两栏时显示在右栏，见 `TabSplitNavigation`。
enum HomeRoute: Hashable, TabSplitRoute {
    /// 新增支出页面。
    case expenseEntry

    /// 从一笔已有流水“再记一笔”：带着预填好的草稿进入新增页面。
    case repeatEntry(DiningExpenseDraft)

    /// 跨账户记账搜索页面；搜索只针对记账流水，因此归在记账页下。
    case search

    /// 统一收支详情入口。
    case transactionDetail(UUID)

    /// 两栏展开时点了一笔能改的流水：右栏直接打开它的编辑小票，不再弹半屏小票（单栏时照旧弹）。
    ///
    /// 带着点开时从流水生成的草稿；`focus` 是行上点的金额或备注，打开后停在那一项，为空时不弹键盘。
    case editEntry(DiningExpenseEditDraft, focus: BookkeepingEntryFormField?)

    /// 豆架上某个月的一罐：月初汇总框下面「11月这一罐盖好了」那一行点进来，见 `BeanShelfHomeHint`。
    case beanJar(HomeMonth)

    /// 每月预算：设了预算以后点首页的汇总框进来，或点预算小组件进来（没设过时进去就是定预算）。
    case budget

    /// 打开一个订阅：记账页是启动页时，汇总框下面「明天扣费」「3 天后扣费」那一行点进来。去处见 `AppTabView.homeDestination(_:)`。
    case subscription(UUID)

    /// 记一笔、改一笔的票据铺满右栏，两栏时右栏是它就收起语音麦克风：
    /// 记一笔底部有保存栏；编辑小票末尾的「查看详情」也贴着底，都会被语音附属栏盖住。点开的一罐底部有「分享」，定预算时底部有「就这么定」。
    var hasOwnBottomBar: Bool {
        switch self {
        case .expenseEntry, .repeatEntry, .editEntry, .beanJar, .budget:
            true
        case .search, .transactionDetail, .subscription:
            false
        }
    }

    /// 这一页对应的流水：详情或编辑小票；记账页左栏据此标出右栏正在看、正在改的那一行。
    var transactionID: UUID? {
        switch self {
        case let .transactionDetail(transactionID):
            transactionID
        case let .editEntry(draft, _):
            draft.id
        case .expenseEntry, .repeatEntry, .search, .subscription, .beanJar, .budget:
            nil
        }
    }
}

/// 图表导航栈支持的二级页面。
enum ChartsRoute: Hashable {
    /// 分类统计页面，沿用图表当前的收支类型、周期与业务日锚点。
    case categoryBreakdown(entryType: BookkeepingEntryType, period: ChartPeriod, anchorDay: Int)

    /// 分类明细：在图表页或分类统计页的排行榜里点一个分类进入，沿用当时的收支类型、周期与业务日锚点。
    /// `categoryID` 含收支方向前缀，与排行榜的分类标识相同，例如 `expense.dining`。
    case categoryEntries(entryType: BookkeepingEntryType, categoryID: String, period: ChartPeriod, anchorDay: Int)

    /// 路由对应的页面。
    @MainActor @ViewBuilder
    var destination: some View {
        switch self {
        case let .categoryBreakdown(entryType, period, anchorDay):
            CategoryBreakdownView(entryType: entryType, period: period, anchorDay: anchorDay)
        case let .categoryEntries(entryType, categoryID, period, anchorDay):
            CategoryEntriesView(entryType: entryType, categoryID: categoryID, period: period, anchorDay: anchorDay)
        }
    }
}

/// 账户导航支持的二级页面；宽屏两栏时显示在右栏，见 `TabSplitNavigation`。
enum AccountsRoute: Hashable, TabSplitRoute {
    /// 指定账户的详情页面。
    case detail(UUID)

    /// 账户历史中的统一收支详情入口。
    case transactionDetail(UUID)

    /// 资产分析：从账户页汇总卡片进入，按净资产、资产、负债三个 tab 看走势、资产负债率、构成和排行。
    case assetAnalysis

    /// 芽豆有物的物品估值详情：从账户页「芽豆有物」那一行或资产分析的排行进入；只有已授权数据联动、有估值时才有入口。
    case itemValuation

    /// 打开一个订阅：账户页是启动页时，汇总下面「明天扣费」「3 天后扣费」那一行点进来。
    case subscription(UUID)

    /// 账户的二级页面都没有自己的底栏，两栏时语音麦克风常显。
    var hasOwnBottomBar: Bool {
        false
    }
}

/// “我的”导航支持的二级页面；宽屏两栏时显示在右栏，见 `TabSplitNavigation`。
///
/// 根页面进入的二级页面都走路径导航：根导航据路径判断是否停在一级页面，决定语音入口是否显示；
/// 在设置页修改启动页面会重建 TabView，路径保存在根导航，重建后仍停留在原处。
enum ProfileRoute: Hashable, TabSplitRoute {
    /// 账单页面。
    case bills

    /// 账单报告：账单里点一个月份进月度报告，点年度报告入口进年度报告（会员功能，入口处已判断）。
    case billReport(BillReportScope)

    /// 每月预算：没设过时进去就是定预算。
    case budget

    /// 豆架：每个月一罐，从账单页进来。
    case beanShelf

    /// 豆架上某个月的一罐，左右滑动看别的月份。
    case beanJar(HomeMonth)

    /// 账单报告里点一个分类，看它在这一期的每一笔；沿用图表的分类明细页。
    /// `categoryID` 含收支方向前缀，例如 `expense.dining`。
    case billCategoryEntries(entryType: BookkeepingEntryType, categoryID: String, period: ChartPeriod, anchorDay: Int)

    /// 分类管理页面，从「记账设置」页进来。
    case categories

    /// 周期记账页面。
    case recurringRules

    /// 订阅页面：每月合计、按分类的饼图和全部订阅。
    case subscriptions

    /// 一条订阅的详情：从订阅页、周期记账「来自订阅」那行或订阅提醒点进来，推在它们上面。
    ///
    /// `expandsCancelGuide` 为 `true` 时「怎么退订」一打开就展开（点了试用提醒上的「去取消」）。
    case subscriptionDetail(UUID, expandsCancelGuide: Bool = false)

    /// 云端同步页面，从「数据与同步」页进来。
    case sync

    /// 数据联动，从「数据与同步」页进来：授权芽豆有物的物品购入价汇总、查看估值、调整估值设置；登录、联网、hub 打开了来源时才有入口。
    case dataLinks

    /// AI 点数页面：余额、明细与设置入口、扣点规则。
    case aiPoints

    /// AI 点数的到期明细：从 AI 点数页的到期提示进入，列出每批点数的来源与到期时间。
    case aiPointLots

    /// AI 点数的明细：从 AI 点数页进入，分页列出每一笔点数的增减。
    case aiCreditEntries

    /// 快捷语音的模型选择：从 AI 点数页进入，介绍各模型档位的特点与每句扣的点数，点选后保存在本机；AI 对话的模型在聊天页选。
    case aiModelTier

    /// 「帮忙改进 AI」：从 AI 点数页进入，开关和说明在同一页。
    case aiImprove

    /// AI 记账说明：从 AI 点数页进入，查看发给 AI 的内容、撤回或重新同意。
    case aiProcessingConsent

    /// 每日签到：连签天数、待开礼包、各档礼包进度和签到日历；登录后才有入口。
    case checkIn

    /// 记账设置：分类管理、默认账户、币种、截图记账、记住的习惯和每日提醒。
    case bookkeepingSettings

    /// 数据与同步：云端同步、数据联动、备份、导入导出和清除数据。
    case dataSettings

    /// 设置页面：语言、外观、密码锁、账号和协议。
    case settings

    /// 账号与安全：从设置页「账号」分组进入，登录方式、绑定邮箱和注销芽豆账号；登录后才有入口。
    ///
    /// 必须走路径导航：退出登录后设置页的入口会消失，若用 `NavigationLink { }` 直接包页面，页面会随入口一起被移除，
    /// 注销弹层、登录了另一个账号的提示都会被一起关掉；走路径时页面留在栈里，由页面自己在弹层和提示关掉后返回。
    case accountSecurity

    /// 意见反馈：与芽豆团队的对话，登录后才有入口。
    case feedback

    /// 更多芽豆产品：芽豆系列其他 App 的列表；目录里有其他产品时才有入口。
    case moreProducts

    /// 开发调试页面；只在 DEBUG 包有入口和页面。
    case developer

    /// 意见反馈底部有输入栏、AI 记账说明底部有同意按钮、点开的一罐底部有「分享」、定预算时底部有「就这么定」，两栏时右栏最上面是它们就收起语音麦克风。
    var hasOwnBottomBar: Bool {
        switch self {
        case .feedback, .aiProcessingConsent, .beanJar, .budget:
            true
        case .bills, .billReport, .beanShelf, .billCategoryEntries, .categories, .recurringRules, .subscriptions, .subscriptionDetail, .sync,
             .dataLinks, .aiPoints, .aiPointLots, .aiCreditEntries, .aiModelTier, .aiImprove, .checkIn, .bookkeepingSettings, .dataSettings, .settings,
             .accountSecurity, .moreProducts, .developer:
            false
        }
    }

    /// 路由对应的页面。
    @MainActor @ViewBuilder
    var destination: some View {
        switch self {
        case .bills:
            BillView()
        case let .billReport(scope):
            BillReportView(scope: scope)
        case .budget:
            BudgetView()
        case .beanShelf:
            BeanShelfView()
        case let .beanJar(month):
            BeanJarPage(month: month)
        case let .billCategoryEntries(entryType, categoryID, period, anchorDay):
            CategoryEntriesView(entryType: entryType, categoryID: categoryID, period: period, anchorDay: anchorDay)
        case .categories:
            CategoryManagementView()
        case .recurringRules:
            RecurringRuleListView()
        case .subscriptions:
            UserSubscriptionListView()
        case let .subscriptionDetail(subscriptionID, expandsCancelGuide):
            UserSubscriptionDetailView(subscriptionID: subscriptionID, expandsCancelGuide: expandsCancelGuide)
        case .sync:
            SyncSettingsView()
        case .dataLinks:
            DataLinksView()
        case .aiPoints:
            AIPointsView()
        case .aiPointLots:
            AIPointLotsView()
        case .aiCreditEntries:
            AICreditEntriesView()
        case .aiModelTier:
            AIModelTierView(scope: .quickVoice)
        case .aiImprove:
            AIImproveView()
        case .aiProcessingConsent:
            AIProcessingConsentView()
        case .checkIn:
            CheckInView()
        case .bookkeepingSettings:
            BookkeepingSettingsView()
        case .dataSettings:
            DataSettingsView()
        case .settings:
            SettingsView()
        case .accountSecurity:
            AccountSecurityView()
        case .feedback:
            FeedbackView()
        case .moreProducts:
            SeriesProductsView()
        case .developer:
            #if DEBUG
            DeveloperView()
            #else
            EmptyView()
            #endif
        }
    }
}

/// 应用根级导航：记账、图表、账户与“我的”四个一级入口。
///
/// 记账、账户、“我的”在宽屏（例如 iPhone Duo 打开横拿）上是列表 + 详情两栏，其余情况与原来的导航栈一致，见 `TabSplitNavigation`。
struct AppTabView: View {
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    /// 通知点进来要打开的页面（目前是订阅提醒对应的订阅详情）；看到后切到「我的」打开并清空。
    @State private var notificationRouter = AppNotificationRouter.shared
    /// 后台指定的皮肤（节日装饰）。
    @State private var skinStore = AppSkinStore.shared
    /// 判断皮肤到没到期用的「今天」；回到前台和跨过午夜时刷新，到期了不用重启 App 就收起。
    @State private var skinCheckDate = Date.now
    /// 开发页手动指定的皮肤（`AppSkinDebugOverride`）；没存表示听后台的。
    @AppStorage(AppSkinDebugOverride.storageKey) private var skinDebugOverride: String?
    /// 全局登录状态；换账号或退出登录时重新查询意见反馈的未读数。
    @Environment(AuthStore.self) private var authStore
    /// 意见反馈的未读回复数，显示在「我的」Tab 的角标上；预览中没有注入时为 nil。
    @Environment(FeedbackStore.self) private var feedback: FeedbackStore?
    /// 当前账号的签到状态：今天还没签时「我的」Tab 上显示一个小圆点；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var aiPoints: AIPointsStore?
    /// 当前账号已经在「我的」页看过签到气泡的那一天（服务端日期 `YYYY-MM-DD`）；这一天 Tab 上不再显示签到圆点。
    /// 按账号分别记在本机，换账号后读那个账号自己的记录。
    @State private var checkInDotSeenDate = ""
    /// 隐私政策同意状态；离线模式下不显示语音入口，也不刷新未读数。预览中没有注入时为 nil，按允许联网处理。
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?
    /// 用户选择的启动页面；对应 Tab 排在底部导航第一位，修改后立即重建并重排。
    @AppStorage(AppStartPage.storageKey) private var startPage: AppStartPage = .home
    /// 冷启动时落在用户选择的启动页面；之后在设置里修改不会打断当前所在 Tab。
    @State private var selectedTab: AppTab = Self.launchTab
    /// 首次引导是否已完成；引导写入或跳过时变为 true，此时落到引导里选的启动页面。
    @AppStorage(OnboardingStore.completedKey) private var isOnboardingCompleted = false
    @State private var homePath: [HomeRoute] = []
    @State private var chartsPath: [ChartsRoute] = []
    @State private var accountsPath: [AccountsRoute] = []
    @State private var profilePath: [ProfileRoute] = Self.launchProfilePath
    /// 弹在「我的」一级页面上的轻提示，例如在设置里退出登录之后；由 `ProfileRootReturnAction` 设置。
    @State private var profileToast: AppToast?
    /// 语音记账的共享状态；麦克风可能在 Tab Bar 附属栏里，与各一级页面的会话卡片分属两处，由这里统一持有。
    @State private var voice = VoiceBookkeepingState()
    /// 手指按着附属栏里的麦克风时，底部导航先不更新，见 `TabViewHold`。
    @State private var tabViewHold = TabViewHold()
    /// 松手后补上按住期间没做的更新时加一。
    @State private var tabViewVersion = 0
    /// 余额走势的数据缓存，账户页、资产分析页和账户详情共用；切 Tab 时保留，回来不用重新汇总流水。
    @State private var balanceHistory = BalanceHistoryStore()
    /// 记账、账户、“我的”是否展开成两栏；由当前显示的两栏容器按可用宽度回报，几个 Tab 宽度相同，共用一个值。
    @State private var isSplitExpanded = false
    /// 从小组件、控制中心按钮打开 App 时要去的地方。
    @State private var widgetRouter = WidgetLaunchRouter.shared
    /// 从 App Store 活动页等外部链接打开 App 时要去的地方。
    @State private var linkRouter = AppLinkRouter.shared

    /// 冷启动落在哪个 Tab：用户选的启动页面；Debug 构建截 App Store 宣传图时按截图场景指定。
    private static var launchTab: AppTab {
        #if DEBUG
        if let tab = AppStoreScreenshotFixture.initialTab { return tab }
        #endif
        return AppStartPage.stored().tab
    }

    /// 冷启动时「我的」Tab 已经打开的页面：平时为空；Debug 构建截内购审核图时直接停在 AI 点数页。
    private static var launchProfilePath: [ProfileRoute] {
        #if DEBUG
        return AppStoreScreenshotFixture.initialProfilePath
        #else
        return []
        #endif
    }

    /// 现在显示的皮肤；nil 时什么都不挂。
    private var visibleSkin: AppSkin? {
        skinStore.visibleSkin(at: skinCheckDate, debugOverride: skinDebugOverride)
    }

    /// 是否允许联网；没注入同意状态时按允许处理。
    private var isNetworkAllowed: Bool {
        privacyAgreement?.allowsNetwork ?? true
    }

    /// 「我的」Tab 现在该显示的角标。
    private var profileTabBadge: ProfileTabBadge {
        ProfileTabBadge.resolve(
            unreadFeedbackCount: feedback?.unreadCount ?? 0,
            checkInStatus: isNetworkAllowed && authStore.isAuthenticated ? aiPoints?.checkInStatus : nil,
            checkInSeenDate: checkInDotSeenDate
        )
    }

    /// 当前 Tab 的一级页面是否露在外面；语音入口和会话卡片只在一级页面出现。
    ///
    /// 各一级页面进入二级页面都走路径导航：单栏时路径为空即停在一级页面；两栏时左栏一直是一级页面，
    /// 只有右栏最上面的页面自带底栏时收起，规则见 `TabSplitLayout.showsRootAccessory(path:isExpanded:)`。图表始终是单栏。
    private var isAtTabRoot: Bool {
        switch selectedTab {
        case .home:
            TabSplitLayout.showsRootAccessory(path: homePath, isExpanded: isSplitExpanded)
        case .charts:
            chartsPath.isEmpty
        case .accounts:
            TabSplitLayout.showsRootAccessory(path: accountsPath, isExpanded: isSplitExpanded)
        case .profile:
            TabSplitLayout.showsRootAccessory(path: profilePath, isExpanded: isSplitExpanded)
        }
    }

    /// 「我的」Tab 上要显示的角标文字；其他 Tab 不显示角标。
    ///
    /// - Parameter tab: 要取角标的 Tab。
    /// - Returns: 交给 `.badge(_:)` 的文字；不显示时为 nil。
    private func tabBadge(for tab: AppTab) -> Text? {
        tab == .profile ? profileTabBadge.label : nil
    }

    /// 「我的」页根页面正露在外面、能看到签到气泡时，当前签到状态的服务端日期；否则为 nil。
    ///
    /// 要求当前选中「我的」Tab，且 `ProfileView` 根页面可见：单栏时路径为空，两栏时左栏一直是根页面；
    /// 同时允许联网、已经登录（签到气泡只在这时出现）。停在「我的」二级页面或从通知直接打开订阅详情时为 nil，不算看过。
    private var profileCheckInDateOnScreen: String? {
        guard selectedTab == .profile,
              profilePath.isEmpty || isSplitExpanded,
              isNetworkAllowed,
              authStore.isAuthenticated
        else { return nil }
        return aiPoints?.checkInStatus?.date
    }

    /// 刷新意见反馈未读数和签到状态的时机。
    private var feedbackUnreadTrigger: FeedbackUnreadTrigger {
        FeedbackUnreadTrigger(
            userID: authStore.userID,
            isActive: scenePhase == .active,
            isNetworkAllowed: isNetworkAllowed
        )
    }

    /// 底部导航本身：各 Tab 的页面、角标、麦克风附属栏，以及按启动页面重排时整体重建的 `.id`。
    ///
    /// 语音弹层等挂在 `body` 里、这里的 `.id` 外面，重排 Tab 时不会重建。
    private var tabView: some View {
        TabView(selection: $selectedTab) {
            ForEach(AppTab.ordered(startingWith: startPage.tab), id: \.self) { tab in
                Tab(value: tab) {
                    content(for: tab)
                        // iPad 上麦克风在整个 Tab 的右下角，两栏时横跨左右两栏；iPhone 上由各一级页面自己挂
                        .voiceCornerDock(isShown: tab == selectedTab && isAtTabRoot)
                } label: {
                    Label(tab.title(locale: locale), systemImage: tab.symbolName)
                }
                // 「我的」上的角标：意见反馈未读条数优先，没有时今天还没签到就显示一个小圆点
                .badge(tabBadge(for: tab))
            }
        }
        .tabBarMinimizeOnScrollDownIfAvailable()
        // 麦克风在四个一级页面常显，进入二级页面时收起；离线模式（没同意隐私政策）下不显示
        .voiceMicAccessoryIfAvailable(isEnabled: isAtTabRoot && isNetworkAllowed, voice: voice)
        // 系统 Tab Bar 原地重排时图标与标题会错位，顺序变化时整体重建；
        // 同意隐私政策、允许联网后也整体重建：iOS 26 上附属栏要是后来才补上，第一次按住麦克风时系统会把它拆掉重建，按着的这一下就断了。
        // 各导航路径保存在本视图，重建后仍然保留。
        .id(TabViewIdentity(startPage: startPage, isNetworkAllowed: isNetworkAllowed))
    }

    var body: some View {
        HeldTabView(content: tabView, hold: tabViewHold, version: tabViewVersion)
            .equatable()
            .modifier(TabViewHoldRelease(hold: tabViewHold, input: voice.input) { tabViewVersion += 1 })
        // 页面关掉以后才弹的轻提示，见 `AppToastCenter`
        .appToastCenterHost()
        // 会话、计时与弹层挂在 .id 外面，重排 Tab 时不会重建
        .voiceBookkeepingHost(voice)
        // 只有在记账页说的话才跟着翻开的小账本走
        .modifier(VoiceHomeSelectionModifier(voice: voice, isHomeSelected: selectedTab == .home))
        // 走势缓存挂在语音弹层外面：账户 Tab 和语音卡片、AI 对话里弹出的账户详情都要读它
        .environment(balanceHistory)
        // 各页挂上后台指定的节日装饰
        .environment(\.appSkin, visibleSkin)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                skinCheckDate = .now
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            skinCheckDate = .now
            // 跨过零点后服务端的「今天」也换了，重新看今天签没签
            Task { await aiPoints?.refreshCheckInStatus() }
        }
        // App 启动、回到前台、换账号或退出登录时刷新意见反馈未读数、签到状态、截图识别规则和皮肤
        .modifier(ProfileBadgeRefreshModifier(trigger: feedbackUnreadTrigger, feedback: feedback, aiPoints: aiPoints))
        // 换账号或退出登录时读那个账号自己的记录；退出登录时清空
        .onChange(of: authStore.userID, initial: true) { _, userID in
            checkInDotSeenDate = userID.map { ProfileTabBadge.checkInSeenDate(for: ServerRegion.current.accountKey(for: $0)) } ?? ""
        }
        // 到了「我的」根页面就看到签到气泡了，记下这一天，之后 Tab 上不再催；第二天没签再出现
        .onChange(of: profileCheckInDateOnScreen, initial: true) { _, date in
            guard let date, let userID = authStore.userID else { return }
            ProfileTabBadge.markCheckInSeen(date, for: ServerRegion.current.accountKey(for: userID))
            checkInDotSeenDate = date
        }
        // 当前 Tab 往下进页面时收起会话卡片；只按导航路径变深判断，切到停在二级页面的 Tab 不算
        .onChange(of: homePath.count) { oldDepth, newDepth in
            closeVoiceCardIfPushed(on: .home, from: oldDepth, to: newDepth)
        }
        .onChange(of: chartsPath.count) { oldDepth, newDepth in
            closeVoiceCardIfPushed(on: .charts, from: oldDepth, to: newDepth)
        }
        .onChange(of: accountsPath.count) { oldDepth, newDepth in
            closeVoiceCardIfPushed(on: .accounts, from: oldDepth, to: newDepth)
        }
        .onChange(of: profilePath.count) { oldDepth, newDepth in
            closeVoiceCardIfPushed(on: .profile, from: oldDepth, to: newDepth)
        }
        // 卡片上点了一笔流水：回到记账页根页面，由记账页取走请求并定位；路径变浅不会收起卡片。
        // 两栏时记账页一直在左栏，右栏（可能是填到一半的记一笔）不用动
        .onChange(of: voice.pendingLocate) { _, change in
            guard change != nil else { return }
            if !isSplitExpanded {
                homePath = []
            }
            selectedTab = .home
        }
        // 引导盖在首页上，写入时首页不整棵重建，只在这里切到选好的启动页面；挂在 .id 外面，重排 Tab 时不会漏掉。
        // 引导期间存着的外部链接在切完之后再打开，落点以链接为准
        .onChange(of: isOnboardingCompleted) { _, isCompleted in
            guard isCompleted else { return }
            selectedTab = startPage.tab
            openPendingAppLink()
        }
        // 点了订阅提醒：冷启动时代理比这里先收到，出现时也看一次
        .onChange(of: notificationRouter.pendingSubscription, initial: true) { _, request in
            guard let request else { return }
            notificationRouter.pendingSubscription = nil
            openSubscriptionFromNotification(request)
        }
        // 点了小组件或控制中心按钮：冷启动时跳转先存着，根导航出现时（initial）取走
        .onChange(of: widgetRouter.pending, initial: true) { _, link in
            guard link != nil, let link = widgetRouter.takePending() else { return }
            openFromWidget(link)
        }
        // 点了外部链接（App Store 活动页）：同样先存着，根导航出现时取走；首次引导还没结束就等结束后再取
        .onChange(of: linkRouter.pending, initial: true) { _, _ in
            openPendingAppLink()
        }
    }

    /// 打开存着的外部链接；首次引导没结束时先不取，避免落点被启动页面盖掉。
    private func openPendingAppLink() {
        guard isOnboardingCompleted, let link = linkRouter.pending else { return }
        linkRouter.pending = nil
        openAppLink(link)
    }

    /// 从外部链接打开豆架或某一罐：切到「我的」，路径里带上账单和豆架，返回时能看到它们。
    ///
    /// - Parameter link: 要去的地方。
    private func openAppLink(_ link: AppLink) {
        voice.isChatPresented = false
        // 多账本在首页左上角，不在「我的」里
        if case .announcementPage(.smallLedgers) = link {
            selectedTab = .home
            returnHomeToRoot()
            SmallLedgerShelf.shared.isPresentationRequested = true
            return
        }
        selectedTab = .profile
        switch link {
        case .beanShelf:
            profilePath = [.bills, .beanShelf]
        case let .beanJar(month):
            profilePath = [.bills, .beanShelf, .beanJar(month)]
        case let .announcementPage(page):
            profilePath = Self.profilePath(for: page)
        }
    }

    /// 公告里的页面在「我的」里的路径；会员页是弹层，不在这里打开，路径为空。
    ///
    /// - Parameter page: 公告里填的页面。
    private static func profilePath(for page: AnnouncementPage) -> [ProfileRoute] {
        switch page {
        case .budget: [.budget]
        case .beanShelf: [.bills, .beanShelf]
        case .bills: [.bills]
        case .subscriptions: [.subscriptions]
        case .aiPoints: [.aiPoints]
        case .checkIn: [.checkIn]
        // 会员页是弹层，多账本在首页，都不在「我的」里
        case .membership, .smallLedgers: []
        }
    }

    /// 豆架里点「看 11 月的报告」：在「我的」里接着往下推；从首页点开的一罐切到「我的」打开，报告里的分类明细只有那边有。
    ///
    /// - Parameters:
    ///   - month: 哪个月。
    ///   - tab: 这一罐开在哪个 Tab。
    private func openBeanJarReport(_ month: HomeMonth, from tab: AppTab) {
        let route = ProfileRoute.billReport(.month(month))
        if tab == .profile {
            guard profilePath.last != route else { return }
            profilePath.append(route)
        } else {
            selectedTab = .profile
            profilePath = [.bills, route]
        }
    }

    /// 活动页里点「记一笔」：切到记账页打开表单；表单已经开着时只切过去。从首页点开的一罐换成表单。
    private func openEntryFromBeanShelf() {
        selectedTab = .home
        guard !isEditingHomeEntry else { return }
        homePath = TabSplitPath.opening(HomeRoute.expenseEntry)
    }

    /// 豆架里去别的页面的动作。
    ///
    /// - Parameter tab: 豆架开在哪个 Tab。
    private func beanShelfNavigation(from tab: AppTab) -> BeanShelfNavigationAction {
        BeanShelfNavigationAction(
            openReport: { openBeanJarReport($0, from: tab) },
            openEntry: { openEntryFromBeanShelf() }
        )
    }

    /// 点订阅提醒进来：切到「我的」，打开订阅页再推入这条订阅的详情；订阅已经删了就停在订阅页。
    ///
    /// 盖在最上面的聊天页先收起，不然详情被它挡住。两栏时右栏换成订阅页、详情推在它上面。
    ///
    /// - Parameter request: 打开请求。
    private func openSubscriptionFromNotification(_ request: UserSubscriptionOpenRequest) {
        voice.isChatPresented = false
        let exists = (try? modelContext.userSubscription(id: request.subscriptionID)) != nil
        selectedTab = .profile
        profilePath = exists
            ? [.subscriptions, .subscriptionDetail(request.subscriptionID, expandsCancelGuide: request.expandsCancelGuide)]
            : [.subscriptions]
    }

    /// 记账页上是不是开着记一笔表单（单栏时推进去的，或两栏时的右栏）；开着时小组件不替换它，免得填到一半的内容没了。
    private var isEditingHomeEntry: Bool {
        homePath.contains { route in
            switch route {
            case .beanJar, .budget:
                // 点开的一罐、预算页也有底栏，但没有填到一半会丢的账
                false
            default:
                route.hasOwnBottomBar
            }
        }
    }

    /// 按小组件、控制中心按钮的意思打开记账页。
    ///
    /// 都先切到记账页。记一笔表单开着时只切过去，不动表单；其他二级页面在单栏时收回一级页面（两栏时一级页面一直在左栏）。
    /// 预算小组件在记账页里打开预算页，和点首页的汇总框一样。
    /// - Parameter link: 要去的地方。
    private func openFromWidget(_ link: WidgetLink) {
        selectedTab = .home
        // 记一笔表单开着时只切过去，不动表单
        guard !isEditingHomeEntry else { return }
        switch link {
        case .voice, .newEntry: openDefaultLedger()
        case .home, .entry, .budget: break
        }
        switch link {
        case .home:
            // 盖在最上面的聊天页先收起，不然记账页被它挡住（截图记账「查看」没有流水时也走这里）
            voice.isChatPresented = false
            returnHomeToRoot()
        case .voice:
            returnHomeToRoot()
            // 离线模式没有语音入口，停在记账页即可
            guard isNetworkAllowed else { return }
            // 小组件不能录音，App 也是按住说话：等麦克风出现后让它跳一下、浮出「按住说话」的提示
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                VoiceEntryBeacon.shared.pulse()
                VoiceEntryBeacon.shared.showHint()
            }
        case let .newEntry(categoryKey):
            homePath = TabSplitPath.opening(newEntryRoute(categoryKey: categoryKey))
        case let .entry(transactionID):
            returnHomeToRoot()
            // 小票由记账页弹出，等它可见时取走（截图记账提示里的「查看」也走这里）。
            // 聊天页盖在最上面时先收起它，等全屏页关完（onDismiss）再交给记账页：同时关全屏页、弹小票会弹不出来
            if voice.isChatPresented {
                voice.quickEditAfterChatDismiss = transactionID
                voice.isChatPresented = false
            } else {
                widgetRouter.pendingQuickEdit = transactionID
            }
        case .budget:
            // 盖在最上面的聊天页先收起，不然预算页被它挡住；已经在预算页时路径不变，停在原处
            voice.isChatPresented = false
            homePath = TabSplitPath.opening(HomeRoute.budget)
        }
    }

    /// 从小组件、控制中心按钮来记一笔：「默认记到这本」开着时先翻到那本，眼前看的就是要记的，记完也在那里。
    private func openDefaultLedger() {
        guard let ledger = SmallLedgerShelf.shared.activeDefault,
              // 可能在别的设备上刚删掉
              (try? modelContext.smallLedger(id: ledger.id)) != nil
        else { return }
        SmallLedgerShelf.shared.open(ledger)
    }

    /// 单栏时把记账页收回一级页面；两栏时一级页面一直在左栏，右栏不用动。
    private func returnHomeToRoot() {
        if !isSplitExpanded {
            homePath = []
        }
    }

    /// 记一笔的路由：带着还存在的支出分类时分类已选好、直接输金额，否则和右上角「＋」一样。
    ///
    /// - Parameter categoryKey: 小组件上点的分类；分类可能已经被删了。
    private func newEntryRoute(categoryKey: String?) -> HomeRoute {
        let catalog = BookkeepingCategoryCatalog(
            categories: (try? modelContext.fetch(FetchDescriptor<BookkeepingCategory>())) ?? []
        )
        guard let categoryKey,
              catalog.items(for: .expense).contains(where: { $0.key == categoryKey })
        else { return .expenseEntry }
        let draft = DiningExpenseDraft(
            entryType: .expense,
            expenseCategoryKey: categoryKey,
            transactionDay: TransactionDay.encode(.now, calendar: .current),
            smallLedgerID: SmallLedgerShelf.shared.openLedger?.id
        )
        return .repeatEntry(draft)
    }

    /// 当前 Tab 往下进了页面时收起语音卡片；对话段不结束，内容仍在聊天页。
    ///
    /// 只是切到一个停在二级页面的 Tab 时路径不变，卡片保留：卡片和麦克风随页面收起，回到一级页面时卡片还在，
    /// 闲置计时照常进行。从图表点“记一笔”会同时切到记账页并进入记账表单，这时记账页路径变深，同样收起卡片。
    /// - Parameters:
    ///   - tab: 路径发生变化的 Tab。
    ///   - oldDepth: 变化前的导航深度。
    ///   - newDepth: 变化后的导航深度。
    private func closeVoiceCardIfPushed(on tab: AppTab, from oldDepth: Int, to newDepth: Int) {
        guard tab == selectedTab, newDepth > oldDepth else { return }
        voice.closeCard()
    }

    /// 记账页路由对应的页面；右栏根页面和右栏里推入的页面共用。
    ///
    /// - Parameter route: 记账页路由。
    @ViewBuilder
    private func homeDestination(_ route: HomeRoute) -> some View {
        switch route {
        case .expenseEntry:
            HomeExpenseEntryPage(draft: nil, isSplitExpanded: isSplitExpanded)
        case let .repeatEntry(draft):
            HomeExpenseEntryPage(draft: draft, isSplitExpanded: isSplitExpanded)
        case .search:
            // 搜索页里点开的详情在右栏里往下推
            BookkeepingSearchView { transactionID in
                homePath.append(.transactionDetail(transactionID))
            }
        case let .transactionDetail(transactionID):
            BookkeepingTransactionDetailView(transactionID: transactionID)
        case let .editEntry(draft, focus):
            // 小票里的「查看详情」换掉右栏，与长按流水选「查看详情」一致
            HomeEntryEditPage(draft: draft, initialFocus: focus) {
                homePath = TabSplitPath.opening(HomeRoute.transactionDetail(draft.id))
            }
        case let .beanJar(month):
            BeanJarPage(month: month)
        case .budget:
            BudgetView()
        case let .subscription(subscriptionID):
            // 首页「今天/明天/几天后扣费」那行点开的订阅详情；看过就算知道了，回来时那行收起
            UserSubscriptionDetailView(subscriptionID: subscriptionID)
                .dismissesChargeHintOnLeave(subscriptionID: subscriptionID)
        }
    }

    /// 各一级 Tab 的根页面及其导航。
    ///
    /// 记账、账户、“我的”用两栏容器：窄屏收成一栏，与原来的导航栈一致；宽屏左栏是一级页面、右栏是二级页面。图表始终是单栏导航栈。
    @ViewBuilder
    private func content(for tab: AppTab) -> some View {
        switch tab {
        case .home:
            TabSplitNavigation(path: $homePath, onExpandedChange: { isSplitExpanded = $0 }) {
                HomeView { draft in
                    // 长按流水选「再记一笔」：两栏时换掉右栏
                    homePath = TabSplitPath.opening(HomeRoute.repeatEntry(draft))
                }
            } placeholder: {
                TabDetailPlaceholder(messageKey: "app.split.placeholder.home") {
                    HandDrawnSlipIllustration()
                }
            } destination: { route in
                homeDestination(route)
            }
            .environment(\.beanShelfNavigation, beanShelfNavigation(from: .home))
            .environment(\.profileRouteOpen, ProfileRouteOpenAction { route in
                selectedTab = .profile
                profilePath = [route]
            })
        case .charts:
            NavigationStack(path: $chartsPath) {
                ChartView {
                    // 记账入口只在记账页导航栈里，切过去后直接进入记一笔页面。
                    selectedTab = .home
                    homePath = [.expenseEntry]
                }
                .voiceBookkeepingDock()
                .navigationDestination(for: ChartsRoute.self) { route in
                    route.destination
                }
            }
        case .accounts:
            TabSplitNavigation(path: $accountsPath, onExpandedChange: { isSplitExpanded = $0 }) {
                AccountListView()
                    .voiceBookkeepingDock()
            } placeholder: {
                TabDetailPlaceholder(messageKey: "app.split.placeholder.accounts") {
                    HandDrawnCardIllustration()
                }
            } destination: { route in
                switch route {
                case let .detail(accountID):
                    AccountDetailView(accountID: accountID)
                case let .transactionDetail(transactionID):
                    BookkeepingTransactionDetailView(transactionID: transactionID)
                case .assetAnalysis:
                    AssetAnalysisView()
                case .itemValuation:
                    ItemValuationDetailView()
                case let .subscription(subscriptionID):
                    // 账户页是启动页时，汇总下面「几天后扣费」那行点开的订阅详情；回来时那行收起
                    UserSubscriptionDetailView(subscriptionID: subscriptionID)
                        .dismissesChargeHintOnLeave(subscriptionID: subscriptionID)
                }
            }
        case .profile:
            TabSplitNavigation(path: $profilePath, onExpandedChange: { isSplitExpanded = $0 }) {
                ProfileView()
                    .appToast($profileToast)
                    .voiceBookkeepingDock()
            } placeholder: {
                TabDetailPlaceholder(messageKey: "app.split.placeholder.profile") {
                    // 与“我的”页末尾的品牌落款同一个标记，深浅色各有一份
                    Image(.brandMark)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 56, height: 56)
                        .accessibilityHidden(true)
                }
            } destination: { route in
                route.destination
            }
            .environment(\.beanShelfNavigation, beanShelfNavigation(from: .profile))
            // 二级页面拿它回到「我的」：单栏时返回，两栏时右栏换回占位
            .environment(\.profileRootReturn, ProfileRootReturnAction { toast in
                profilePath = []
                profileToast = toast
            })
            // 订阅页、周期记账「来自订阅」那行点开订阅：详情推在当前页面上面，两栏时在右栏里往下推
            .environment(\.subscriptionDetailOpen, UserSubscriptionDetailOpenAction { subscriptionID in
                let route = ProfileRoute.subscriptionDetail(subscriptionID)
                guard profilePath.last != route else { return }
                profilePath.append(route)
            })
            // 周期记账「从订阅带来的」标题右边去订阅页
            .environment(\.subscriptionListOpen, UserSubscriptionListOpenAction {
                guard profilePath.last != .subscriptions else { return }
                profilePath.append(.subscriptions)
            })
        }
    }
}

/// 底部导航的身份：其中一项变了就整体重建，见 `AppTabView.tabView`。
private struct TabViewIdentity: Hashable {
    /// 启动页面，决定 Tab 的顺序。
    let startPage: AppStartPage

    /// 是否允许联网，决定有没有麦克风附属栏。
    let isNetworkAllowed: Bool
}

/// 手指按着附属栏里的麦克风时，让底部导航先不更新，松手后再补上。
///
/// iOS 26 上底部导航每更新一次（回到前台、点数或未读数刷新等），系统就把附属栏拆掉重建，按着的这一下随之中断；
/// iOS 27 起附属栏一直是同一个，不用管。
@MainActor
private final class TabViewHold {
    /// 按住说话的交互逻辑；由 `TabViewHoldRelease` 放进来。
    weak var input: VoiceInputController?

    /// 按住期间有没有跳过更新；松手后据此决定要不要补。
    private(set) var hasSkippedUpdate = false

    /// 这次更新要不要跳过。
    func shouldSkipUpdate() -> Bool {
        if #available(iOS 27, *) { return false }
        guard VoiceMicPlacement.usesTabBarAccessory, input?.isPressing == true else { return false }
        hasSkippedUpdate = true
        return true
    }

    /// 取走跳过标记。
    ///
    /// - Returns: 按住期间跳过过更新时为 true。
    func takeSkippedUpdate() -> Bool {
        defer { hasSkippedUpdate = false }
        return hasSkippedUpdate
    }
}

/// 更新前先问 `TabViewHold` 的底部导航；只挡住 `AppTabView` 传下来的更新，各页面自己的状态和数据照常刷新。
private struct HeldTabView<Content: View>: View, Equatable {
    /// 底部导航本身。
    let content: Content

    /// 决定要不要先不更新。
    let hold: TabViewHold

    /// 松手后补更新时加一，让 `AppTabView` 重新算一遍内容。
    let version: Int

    var body: some View { content }

    /// SwiftUI 据此决定要不要更新：按着麦克风时当作没变，其他时候一律更新。
    ///
    /// 在这里现查是否按着，不让 `AppTabView` 的 `body` 去读：否则按下本身就会引起一次更新。
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        guard Thread.isMainThread else { return false }
        let hold = rhs.hold
        return MainActor.assumeIsolated { hold.shouldSkipUpdate() }
    }
}

/// 松开麦克风时，把按住期间跳过的更新补上。单独一个修饰符读按住状态，不牵动 `AppTabView`。
///
/// 不要改成垫在底部导航后面的视图（`background`）：iOS 27 上那样点 Tab 会切到旁边的页面。
private struct TabViewHoldRelease: ViewModifier {
    /// 记着有没有跳过更新。
    let hold: TabViewHold

    /// 按住说话的交互逻辑。
    let input: VoiceInputController

    /// 需要补更新时调用。
    let onRelease: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { hold.input = input }
            .onChange(of: input.isPressing) { _, isPressing in
                guard !isPressing, hold.takeSkippedUpdate() else { return }
                onRelease()
            }
    }
}

/// 回到「我的」一级页面、在页顶弹一条轻提示的动作；设置页退出登录后用它。
///
/// 由 `AppTabView` 提供给「我的」Tab 里的页面：清空这个 Tab 的路径（单栏时返回、两栏时右栏换回占位），
/// 提示挂在「我的」页上，因为发起的页面这时已经关掉了。其他 Tab 和预览里取到 nil。
struct ProfileRootReturnAction {
    /// 清空路径并弹出提示的处理。
    fileprivate let handler: (AppToast) -> Void

    /// 回到「我的」一级页面并弹出提示。
    ///
    /// - Parameter toast: 要在「我的」页顶弹出的提示。
    func callAsFunction(toast: AppToast) {
        handler(toast)
    }
}

/// `ProfileRootReturnAction` 的环境键。
private nonisolated struct ProfileRootReturnKey: EnvironmentKey {
    static var defaultValue: ProfileRootReturnAction? { nil }
}

extension EnvironmentValues {
    /// 回到「我的」一级页面并弹出提示的动作；只在「我的」Tab 里有值。
    nonisolated var profileRootReturn: ProfileRootReturnAction? {
        get { self[ProfileRootReturnKey.self] }
        set { self[ProfileRootReturnKey.self] = newValue }
    }
}

/// 记账页导航里的新增页面，保存到本地账本。
///
/// 作为右栏根页面时，保存或关闭后用容器的关闭动作清空路径：两栏展开时 `dismiss()` 对右栏根页面没有效果。
/// 不是右栏根页面时（取不到关闭动作）沿用页面自己的 `dismiss()`。
/// 两栏展开时右栏根页面没有系统返回按钮，因此左上角额外显示关闭按钮；单栏时有系统返回按钮，不显示。
private struct HomeExpenseEntryPage: View {
    @Environment(\.modelContext) private var modelContext
    /// 右栏根页面关掉自己的动作；不是右栏根页面时为 nil。
    @Environment(\.tabDetailClose) private var closeDetail
    /// 右栏根页面报告有没有没保存内容的动作；不是右栏根页面时为 nil。
    @Environment(\.tabDetailUnsavedChanges) private var reportUnsavedChanges

    /// 预填好的草稿；为空时新建一笔。
    let draft: DiningExpenseDraft?

    /// 记账 Tab 当前是否为两栏展开。
    let isSplitExpanded: Bool

    var body: some View {
        // 单栏时根页面也能取到关闭动作，所以必须同时判断两栏展开
        DiningExpenseEntryView(
            draft: draft,
            // 「＋」跟着首页翻开的那本走；带着草稿进来的（再记一笔、小组件）草稿里已经写好
            smallLedgerID: SmallLedgerShelf.shared.openLedger?.id,
            onFinish: finishAction,
            showsCloseButton: isSplitExpanded && closeDetail != nil,
            onUnsavedChangesChange: { reportUnsavedChanges?($0) }
        ) { draft in
            let repository = LocalExpenseRepository(
                container: modelContext.container
            )
            try repository.save(draft)
        }
        // 关闭动作已经交给 onFinish、报告交给表单，表单里的弹层不再继承
        .environment(\.tabDetailClose, nil)
        .environment(\.tabDetailUnsavedChanges, nil)
    }

    /// 保存或关闭后的收尾：右栏根页面清空路径，其他情况交给页面自己的 `dismiss()`。
    private var finishAction: (@MainActor () -> Void)? {
        guard let closeDetail else { return nil }
        return { closeDetail() }
    }
}

/// 「我的」Tab 上的角标：意见反馈有未读回复时显示条数；没有未读、今天还没签到、今天也还没去过「我的」页时显示一个小圆点。
///
/// 圆点只是轻轻提醒一下：去过「我的」页（看到了签到气泡）当天就不再出现，不签也不会一直挂着；第二天还没签再出现。
/// 未读条数比签到要紧，两个同时有时只显示条数，进了「我的」页签到气泡照样在。
enum ProfileTabBadge: Equatable {
    /// 不显示角标。
    case none

    /// 意见反馈的未读回复条数。
    case count(Int)

    /// 今天还没签到的小圆点。
    case checkInDot

    /// 「哪一天已经在“我的”页看过签到气泡」的本机偏好键前缀；后面接账号键“服务器地区:用户 ID”，每个账号分开记。
    ///
    /// 两套服务器上的老账号用户 ID 相同，只接用户 ID 会让一边看过的日期压掉另一边的圆点，所以带上地区。
    static let checkInSeenDateKeyPrefix = "checkIn.tabDotSeenDate."

    /// 某个账号记录签到圆点看过日期的本机偏好键。
    ///
    /// - Parameter accountKey: 带服务器地区的账号键“服务器地区:用户 ID”，用 `ServerRegion.accountKey(for:)` 生成。
    /// - Returns: 这个账号专用的 `UserDefaults` 键。
    static func checkInSeenDateKey(for accountKey: String) -> String {
        "\(checkInSeenDateKeyPrefix)\(accountKey)"
    }

    /// 某个账号已经在「我的」页看过签到气泡的那一天（服务端日期 `YYYY-MM-DD`）。
    ///
    /// - Parameters:
    ///   - accountKey: 带服务器地区的账号键“服务器地区:用户 ID”，用 `ServerRegion.accountKey(for:)` 生成。
    ///   - defaults: 读写偏好的存储，默认是标准的 `UserDefaults`。
    /// - Returns: 看过的日期；没看过时为空字符串。
    static func checkInSeenDate(for accountKey: String, defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: checkInSeenDateKey(for: accountKey)) ?? ""
    }

    /// 记下某个账号已在「我的」页看过这一天的签到气泡；只影响这个账号。
    ///
    /// - Parameters:
    ///   - date: 服务端的签到日期 `YYYY-MM-DD`。
    ///   - accountKey: 带服务器地区的账号键“服务器地区:用户 ID”，用 `ServerRegion.accountKey(for:)` 生成。
    ///   - defaults: 读写偏好的存储，默认是标准的 `UserDefaults`。
    static func markCheckInSeen(_ date: String, for accountKey: String, defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: checkInSeenDateKey(for: accountKey))
    }

    /// 按未读条数和签到状态决定角标。
    ///
    /// - Parameters:
    ///   - unreadFeedbackCount: 意见反馈未读回复数。
    ///   - checkInStatus: 当前账号的签到状态；未登录、离线或还没拿到时为 nil，不显示圆点。
    ///   - checkInSeenDate: 已在「我的」页看过签到气泡的那一天（服务端日期），没看过时为空字符串。
    /// - Returns: 要显示的角标。
    static func resolve(unreadFeedbackCount: Int, checkInStatus: AICheckInStatus?, checkInSeenDate: String) -> ProfileTabBadge {
        if unreadFeedbackCount > 0 {
            return .count(unreadFeedbackCount)
        }
        if let checkInStatus, !checkInStatus.checkedIn, checkInStatus.date != checkInSeenDate {
            return .checkInDot
        }
        return .none
    }

    /// 交给 `.badge(_:)` 的文字；不显示时为 nil。
    ///
    /// 圆点用一个空格：系统 Tab Bar 把它画成不带数字的红点；不用空字符串，免得被当成没有角标。
    var label: Text? {
        switch self {
        case .none:
            nil
        case let .count(count):
            Text(count, format: .number)
        case .checkInDot:
            Text(verbatim: " ")
        }
    }
}

/// 意见反馈未读数和签到状态的刷新时机：App 启动、回到前台、换账号或退出登录、同意隐私政策后。
private struct FeedbackUnreadTrigger: Equatable {
    /// 当前登录账号；退出登录时为 nil。
    let userID: String?

    /// App 是否在前台。
    let isActive: Bool

    /// 是否允许联网；同意隐私政策后变为 true，立即重新刷新一次。
    let isNetworkAllowed: Bool
}

/// 按 `FeedbackUnreadTrigger` 的时机刷新「我的」Tab 角标用到的数据：意见反馈未读数和签到状态；顺带更新截图识别规则。
///
/// 从 `AppTabView.body` 拆出来，缩短修饰符链；只在 App 处于前台时刷新。
private struct ProfileBadgeRefreshModifier: ViewModifier {
    /// 刷新时机；变化时重新执行两个任务。
    let trigger: FeedbackUnreadTrigger

    /// 意见反馈的未读数；预览中没有注入时为 nil。
    let feedback: FeedbackStore?

    /// 签到状态；预览中没有注入时为 nil。
    let aiPoints: AIPointsStore?

    func body(content: Content) -> some View {
        content
            // App 启动、回到前台、换账号或退出登录时刷新意见反馈的未读数；退出登录时清零
            .task(id: trigger) {
                guard trigger.isActive else { return }
                await feedback?.refreshUnread()
            }
            // 同样的时机刷新签到状态，决定「我的」上要不要显示签到圆点；未登录时 store 自己清空状态
            .task(id: trigger) {
                guard trigger.isActive else { return }
                await aiPoints?.refreshCheckInStatus()
            }
            // 顺带更新截图记账的识别规则，下一张截图起用；一小时内取过的不再取
            .task(id: trigger) {
                guard trigger.isActive, trigger.isNetworkAllowed else { return }
                await ScreenshotServerContent.refreshRules(isSignedIn: trigger.userID != nil)
            }
            // 顺带更新新建账户时能选的银行、钱包；一小时内取过的不再取
            .task(id: trigger) {
                guard trigger.isActive, trigger.isNetworkAllowed else { return }
                await AccountInstitutionCatalog.shared.refresh(isSignedIn: trigger.userID != nil)
            }
            // 顺带更新订阅「怎么退订」的做法；一小时内取过的不再取
            .task(id: trigger) {
                guard trigger.isActive, trigger.isNetworkAllowed else { return }
                await UserSubscriptionCancelGuideCatalog.shared.refresh(isSignedIn: trigger.userID != nil)
            }
            // 问一次后台现在用哪个皮肤
            .task(id: trigger) {
                guard trigger.isActive, trigger.isNetworkAllowed else { return }
                await AppSkinStore.shared.refresh(isSignedIn: trigger.userID != nil)
            }
    }
}

#Preview {
    AppTabView()
        .environment(AuthStore())
        .environment(SignInPresentation())
        .modelContainer(
            for: [Account.self, AccountTransaction.self, BookkeepingPreference.self],
            inMemory: true
        )
}

/// 告诉语音会话现在是不是停在记账页；从 `AppTabView.body` 拆出来，免得那一串修饰编译器算不动。
private struct VoiceHomeSelectionModifier: ViewModifier {
    /// 语音会话。
    let voice: VoiceBookkeepingState

    /// 当前选中的是不是记账页。
    let isHomeSelected: Bool

    func body(content: Content) -> some View {
        content.onChange(of: isHomeSelected, initial: true) { _, isSelected in
            voice.isHomeSelected = isSelected
        }
    }
}
