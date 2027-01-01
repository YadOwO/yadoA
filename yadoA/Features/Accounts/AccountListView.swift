import Foundation
import SwiftData
import SwiftUI

/// 应用根账户列表，根据 SwiftData 查询结果切换空状态与列表状态。
struct AccountListView: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.calendar) private var calendar
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 语音记账共享状态；预览中没有注入时为 nil。
    @Environment(VoiceBookkeepingState.self) private var voice: VoiceBookkeepingState?
    @Query private var queriedAccounts: [Account]
    @Query private var preferences: [BookkeepingPreference]
    /// 汇总卡片里净资产走势的材料；在数据变化后汇总一次，账户页不再读全部流水。
    @Environment(BalanceHistoryStore.self) private var balanceHistory
    /// 数据联动状态：芽豆有物的物品估值；预览中没有注入时为 nil。
    @Environment(DataLinkStore.self) private var dataLinks: DataLinkStore?
    /// 全局登录状态；读它是为了登录和退出登录时重绘估值。预览中没有注入时为 nil。
    @Environment(AuthStore.self) private var authStore: AuthStore?
    /// 隐私政策同意状态；读它是为了允许或禁止联网时重绘估值。预览中没有注入时为 nil。
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?
    @State private var isPresentingCreation = false
    /// 这次新建账户之前有哪些账户，页面收起后据此找出新的；没保存过时为空。
    @State private var accountIDsBeforeCreation: Set<UUID>?
    /// 转账之后的轻提示。
    @State private var toast: AppToast?
    /// 会员：资产分析页只给会员，非会员点汇总卡片先打开会员功能演示。没注入时不锁。
    @Environment(MembershipStore.self) private var membership: MembershipStore?
    @Environment(\.appSkin) private var skin
    /// 是否打开资产分析的会员功能演示（非会员点汇总卡片时）。
    @State private var isPresentingFeaturePreview = false
    @State private var isPresentingManagement = false
    @State private var isPresentingDeactivated = false
    /// 正在填写的转账；为空时不显示转账表单。
    @State private var transferDraft: TransferDraft?
    /// 账户列表当前是否显示在屏幕上；切到别的 Tab 或进入详情时不播放语音改动提示。
    @State private var isVisible = false
    /// 正在播放的改动提示（语音改了账户、刚新建了账户）；到期后清除。
    @State private var voiceMark: AccountListVoiceMark?
    /// 用户确认过「确实多还了」、不再提示欠款为负的账户，逗号分隔的 UUID。
    @AppStorage(NegativeDebtHint.dismissedStorageKey) private var dismissedNegativeDebtIDs = ""
    /// 云同步生命周期；刚启动、引擎还没建好或预览里没有注入时为 nil。
    @Environment(SyncLifecycle.self) private var syncLifecycle: SyncLifecycle?
    /// 备份提醒用的流水样本：按保存时间升序最多 20 笔，条数即 min(总数, 20)，第一笔就是最早的一笔；记账后自动刷新。
    @Query(BackupReminderPolicy.transactionSampleDescriptor) private var backupReminderSample: [AccountTransaction]
    /// 上次备份时间戳；导出流程写入后卡片随之消失。
    @AppStorage(BackupReminderStore.lastExportedAtKey) private var lastExportedAt: Double?
    /// 提醒暂缓截止时间戳；点「以后再说」后写入。
    @AppStorage(BackupReminderStore.snoozedUntilKey) private var backupSnoozedUntil: Double?
    /// 订阅：账户页是启动页时，3 天内要扣费的在汇总下面写一行。
    @Query private var subscriptions: [UserSubscription]
    /// 周期记账：看订阅的自动记账是不是已经把这一期记进账本。
    @Query private var recurringRules: [RecurringRule]
    /// 用户选的启动页面：订阅那一行只写在启动页上。
    @AppStorage(AppStartPage.storageKey) private var startPage: AppStartPage = .home
    /// 是否打开「账本里像订阅」的候选清单。
    @State private var isLedgerFindingsPresented = false

    /// 语音改动提示从出现到笔迹淡出所需的总时长，之后清除标记。
    private static let voiceMarkLifetime: Duration = .milliseconds(4000)

    var body: some View {
        let order = AccountDisplayOrder(preferences: preferences)
        let accounts = AccountListPresentation.sorted(queriedAccounts, order: order)

        Group {
            if AccountListState.showsInlineAdd(accountCount: accounts.count) {
                emptyContent
            } else {
                accountList(accounts, sections: order.sections(accounts))
            }
        }
        .navigationTitle(AccountLocalization.string("account.list.title", locale: locale))
        // 和记账、图表、「我的」三个一级页面一样用居中的小标题，不用大标题。
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 添加账户是这一页最常要找的操作：有账户时右上角直接放「＋」，一点就打开；没有账户时添加按钮在页面中间。
            if AccountListState.showsToolbarAdd(accountCount: accounts.count) {
                ToolbarItem(placement: .primaryAction) {
                    addButton(identifier: "account-list-toolbar-add")
                }
            }
            // 转账和账户管理收进「更多」菜单，右上角最多两个按钮。至少两个可记账账户才有转账的意义。
            ToolbarItem(placement: .primaryAction) {
                moreMenu(showsTransfer: TransferView.transferableAccounts(queriedAccounts, order: order).count >= 2)
            }
        }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .refreshesBalanceHistory()
        .appToast($toast)
        // 出现时刷新一次物品估值；5 分钟内不重复拉由 store 负责
        .task { await refreshItemValuation() }
        // 用户正看着账户页时语音改了账户：在这些账户的名称和金额下补一道笔迹，并把第一个滚到可见处
        .onChange(of: voice?.session?.latestTurn?.outcome) { _, outcome in
            guard isVisible, outcome != .processing, let turn = voice?.session?.latestTurn else { return }
            let accountIDs = turn.changedAccountIDs
            guard !accountIDs.isEmpty else { return }
            showVoiceMark(AccountListVoiceMark(accountIDs: accountIDs))
        }
        .sheet(isPresented: $isPresentingCreation, onDismiss: markCreatedAccounts) {
            AccountCreationView { draft in
                accountIDsBeforeCreation = Set(queriedAccounts.map(\.id))
                // 独占写入 context 的失败回滚不会影响 SwiftUI 环境中的其他修改。
                let repository = LocalAccountRepository(container: modelContext.container)
                try repository.save(draft, locale: locale)
            }
        }
        .sheet(isPresented: $isPresentingManagement) {
            NavigationStack {
                AccountManagementView()
            }
        }
        .sheet(isPresented: $isPresentingDeactivated) {
            NavigationStack {
                DeactivatedAccountListView()
            }
        }
        .sheet(item: $transferDraft) { draft in
            NavigationStack {
                TransferView(
                    draft: draft,
                    save: { draft in
                        try LocalTransferRepository(container: modelContext.container).save(draft)
                    },
                    onSaved: {
                        transferDraft = nil
                        // 转账不改净资产，变的两个余额可能都在屏幕外，说一声
                        toast = .success(AccountLocalization.string("account.transfer.save_succeeded", locale: locale))
                    }
                )
            }
            .presentationDragIndicator(.visible)
        }
        // 账户页是启动页时在账本里找像订阅的支出，结果写在汇总下面那一行；点开的候选清单也挂在这里
        .startPageSubscriptionHintHost(
            isEnabled: startPage == .accounts,
            subscriptions: subscriptions,
            rules: recurringRules,
            isFindingsPresented: $isLedgerFindingsPresented
        )
        .paperPage()
    }

    /// 汇总下面那一句订阅提示（扣费或账本里像订阅），和记账页汇总框下面的同一个；账户页是启动页时才写。
    ///
    /// 账户页没有藏金额的开关，金额一直写。
    private var subscriptionHint: StartPageSubscriptionHint? {
        guard startPage == .accounts else { return nil }
        let findings = UserSubscriptionLedgerFindingsStore.shared
        let dismissals = HomeHintDismissals.shared
        let today = TransactionDay.encode(.now, calendar: calendar)
        let mainCurrencyCode = currencyCode
        return StartPageSubscriptionHint.make(
            subscriptions: subscriptions,
            rules: recurringRules,
            ledgerCandidates: findings.candidates,
            seenKeys: findings.seenKeys,
            today: today,
            ledgerCurrencyCode: mainCurrencyCode,
            dismissedChargeKeys: dismissals.chargeKeys,
            isQuiet: dismissals.isQuiet(on: today),
            latestRate: { ExchangeRateStore.shared.rate(from: $0, to: mainCurrencyCode) }
        )
    }

    /// 点了那一句右边的「×」：收起它，当天不马上换一句出来。
    ///
    /// - Parameter hint: 正写着的那一句。
    private func dismissSubscriptionHint(_ hint: StartPageSubscriptionHint) {
        AppHaptics.play(.tap)
        withAnimation(HomeHintMotion.dismissal(reduceMotion: reduceMotion)) {
            hint.dismiss(today: TransactionDay.encode(.now, calendar: calendar))
        }
    }

    /// 打开「账本里像订阅」的候选清单；现在的这些都算看过了，汇总下面那一句不再写。
    private func openLedgerFindings() {
        AppHaptics.play(.tap)
        UserSubscriptionLedgerFindingsStore.shared.markAllSeen()
        isLedgerFindingsPresented = true
    }

    /// 物品估值的数据来源：已登录并且允许联网时才是联动状态，否则为 nil，账户页就不出现估值。
    ///
    /// 在这里读登录和联网状态，它们变化时账户页会重绘。
    private var valuationStore: DataLinkStore? {
        guard authStore?.isAuthenticated ?? true, privacyAgreement?.allowsNetwork ?? true else { return nil }
        return dataLinks
    }

    /// 刷新联动列表和物品估值；下拉刷新和页面出现都走这里，不允许联网或没登录时 store 什么都不发。
    private func refreshItemValuation() async {
        await dataLinks?.refreshLinks()
        await dataLinks?.refreshItemValueIfStale()
    }

    /// 新建账户的页面收起后，把新账户滚到看得见的地方，在名称和金额下补一道笔迹；没建成时什么都不做。
    private func markCreatedAccounts() {
        guard let before = accountIDsBeforeCreation else { return }
        accountIDsBeforeCreation = nil
        let created = Set(queriedAccounts.map(\.id)).subtracting(before)
        guard !created.isEmpty else { return }
        showVoiceMark(AccountListVoiceMark(accountIDs: created))
    }

    /// 播放一次语音改动提示，到期后只清除这一次，不影响之后的新提示。
    private func showVoiceMark(_ mark: AccountListVoiceMark) {
        voiceMark = mark
        Task {
            try? await Task.sleep(for: Self.voiceMarkLifetime)
            if voiceMark == mark {
                voiceMark = nil
            }
        }
    }

    /// 是否在列表顶部显示备份提醒卡片，判断规则见 `BackupReminderPolicy`。
    ///
    /// 取不到同步生命周期（刚启动、引擎还没建好）时按已开同步处理，不显示，避免开了同步的用户看到卡片一闪。
    private var showsBackupReminder: Bool {
        BackupReminderPolicy(
            now: .now,
            isSyncEnabled: syncLifecycle?.state.isEnabled ?? true,
            transactionCount: backupReminderSample.count,
            earliestTransactionSavedAt: backupReminderSample.first?.savedAt,
            lastBackupAt: BackupReminderStore.date(fromStored: lastExportedAt),
            snoozedUntil: BackupReminderStore.date(fromStored: backupSnoozedUntil)
        ).showsReminder
    }

    /// 从账户列表发起转账时预选的转出账户：有默认记账账户时用它，否则先不选。
    private var defaultTransferSourceID: UUID? {
        BookkeepingPreference.resolvedAccountID(
            preference: BookkeepingPreference.canonical(in: preferences),
            accounts: queriedAccounts
        )
    }

    /// 右上角的「更多」菜单：可以转账时提供转账，始终提供账户管理。
    ///
    /// 系统菜单不保留菜单项的 identifier，UI 测试按菜单项标题查找。
    /// - Parameter showsTransfer: 是否提供转账；可记账账户不足两个时没有转账的意义。
    private func moreMenu(showsTransfer: Bool) -> some View {
        Menu {
            if showsTransfer {
                Button {
                    transferDraft = TransferDraft(
                        fromAccountID: defaultTransferSourceID,
                        transactionDay: TransactionDay.encode(.now, calendar: calendar)
                    )
                } label: {
                    Label(
                        AccountLocalization.string("account.transfer.title", locale: locale),
                        systemImage: "arrow.left.arrow.right"
                    )
                }
                .accessibilityIdentifier("account-list-transfer")
            }
            Button {
                isPresentingManagement = true
            } label: {
                Label(
                    AccountLocalization.string("account.management.title", locale: locale),
                    systemImage: "gearshape"
                )
            }
            .accessibilityIdentifier("account-list-management")
        } label: {
            Label(
                AccountLocalization.string("account.list.more", locale: locale),
                systemImage: moreSymbolName
            )
        }
        .accessibilityIdentifier("account-list-more")
    }

    /// 「更多」按钮的图标：iOS 26 起导航栏按钮自带圆形玻璃底，用不带圆圈的省略号；更早的系统用带圆圈的样式。
    private var moreSymbolName: String {
        if #available(iOS 26, *) {
            return "ellipsis"
        }
        return "ellipsis.circle"
    }

    /// 干净存储唯一的主要添加入口。
    private var emptyContent: some View {
        ContentUnavailableView {
            // 与首页、账单空状态一致的排版，图标换成手绘卡片。
            Label {
                Text(AccountLocalization.string("account.list.empty.title", locale: locale))
            } icon: {
                HandDrawnCardIllustration()
            }
        } description: {
            Text(AccountLocalization.string("account.list.empty.message", locale: locale))
        } actions: {
            VStack(spacing: 12) {
                addButton(identifier: "account-list-empty-add")
                if queriedAccounts.contains(where: { !$0.isActive && !$0.isUnlinked }) {
                    Button {
                        isPresentingDeactivated = true
                    } label: {
                        Label(
                            AccountLocalization.string("account.deactivated.title", locale: locale),
                            systemImage: "archivebox"
                        )
                    }
                    .accessibilityIdentifier("account-list-empty-deactivated")
                }
            }
        }
    }

    /// 非空状态下使用原生 SwiftUI List 展示账户；汇总是手绘方框，账户按分类分段直接写在纸面上。
    ///
    /// - Parameters:
    ///   - accounts: 按统一顺序排好的启用账户。
    ///   - sections: 同一批账户按分类分好的组。
    private func accountList(_ accounts: [Account], sections: [AccountCategorySection]) -> some View {
        // 估值只在「计入净资产」打开时加进资产。迷你走势不含它，但不用说明：估值每天都一样，
        // 加不加只是整条线平移，没有坐标轴的线走向不变，「较某天」的变化也不变；有坐标的走势在资产分析页另有说明
        let summary = AccountSummaryPresentation.summary(
            for: accounts,
            additionalAssets: valuationStore?.netWorthValuation ?? 0,
            locale: locale,
            currencyCode: currencyCode
        )
        let defaultAccountID = BookkeepingPreference.resolvedAccountID(
            preference: BookkeepingPreference.canonical(in: preferences),
            accounts: accounts
        )
        let negativeDebtAccounts = NegativeDebtHint.accounts(
            in: accounts,
            dismissedIDs: NegativeDebtHint.dismissedIDs(from: dismissedNegativeDebtIDs)
        )
        // 上面紧挨着备份提醒时不挂，装饰会盖住它的按钮
        let summarySkin: AppSkin? = showsBackupReminder ? nil : skin
        let summaryTopInset: CGFloat = AccountSummaryRowLayout.topInset(isFirstRow: !showsBackupReminder)
            + SkinDecorationLayout.topGap(summarySkin)

        return ScrollViewReader { proxy in
            List {
                // 没开云同步、账本有一定量记录又很久没备份时，提醒导出备份；点「以后再说」暂缓 30 天
                if showsBackupReminder {
                    BackupReminderCard(
                        container: modelContext.container,
                        onLater: { BackupReminderStore.snooze(from: .now) }
                    )
                    .listRowInsets(EdgeInsets(top: 12, leading: 2, bottom: 0, trailing: 2))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                Section {
                    summaryCard(
                        summary,
                        history: netWorthHistory(of: accounts),
                        skin: summarySkin,
                        showsBottomDecoration: AccountSummaryRowLayout.includesSectionSpacing
                            && subscriptionHint == nil && negativeDebtAccounts.isEmpty
                    )
                        .listRowInsets(EdgeInsets(
                            top: summaryTopInset,
                            leading: 2,
                            bottom: AccountSummaryRowLayout.bottomInset(isLastRow: subscriptionHint == nil && negativeDebtAccounts.isEmpty),
                            trailing: 2
                        ))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)

                    // 订阅扣费或账本里像订阅的支出：紧跟在汇总下面，一行墨色小字，不垫卡片；扣费那句点开订阅详情（两栏时换掉右栏）
                    if let subscriptionHint {
                        DismissibleHint(
                            identifierPrefix: "account-list",
                            onDismiss: { dismissSubscriptionHint(subscriptionHint) }
                        ) {
                            StartPageSubscriptionHintRow(
                                hint: subscriptionHint,
                                isAmountVisible: true,
                                identifierPrefix: "account-list",
                                chargeRoute: { AccountsRoute.subscription($0) },
                                onOpenLedgerFindings: openLedgerFindings
                            )
                        }
                        .listRowInsets(EdgeInsets(
                            top: 0,
                            leading: 2,
                            bottom: AccountSummaryRowLayout.bottomInset(isLastRow: negativeDebtAccounts.isEmpty),
                            trailing: 2
                        ))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }

                    // 有欠款填成了负数时，净资产会偏高；紧跟在汇总下面提示，点一下打开第一个这样的账户去改。
                    // 两栏时打开的账户会在对应的账户行上标出，提示本身不标
                    if let firstNegativeDebt = negativeDebtAccounts.first {
                        TabRouteLink(value: AccountsRoute.detail(firstNegativeDebt.id), marksSelection: false) {
                            NegativeDebtListHint(
                                names: negativeDebtAccounts.map { AccountListPresentation.row(for: $0, locale: locale).name }
                            )
                        }
                        .navigationLinkIndicatorVisibility(.hidden)
                        .listRowInsets(EdgeInsets(
                            top: 0,
                            leading: 2,
                            bottom: AccountSummaryRowLayout.bottomInset(isLastRow: true),
                            trailing: 2
                        ))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("account-list-negative-debt-hint")
                    }
                }
                .modifier(AccountSummarySectionSpacing())

                ForEach(sections) { section in
                    Section {
                        ForEach(section.accounts) { account in
                            let presentation = AccountListPresentation.row(
                                for: account,
                                locale: locale,
                                isDefault: account.id == defaultAccountID
                            )
                            // 两栏时换掉右栏；行距紧，选中底色往外扩一点
                            TabRouteLink(value: AccountsRoute.detail(account.id), selectionOutset: 6) {
                                AccountListRow(
                                    presentation: presentation,
                                    voiceMarkToken: voiceMark.flatMap { $0.accountIDs.contains(account.id) ? $0.token : nil }
                                )
                                // 列表里的按钮会把标签染成强调色，原来的 NavigationLink 是主文字色
                                .foregroundStyle(Color.primary)
                            }
                            .navigationLinkIndicatorVisibility(.hidden)
                            .ledgerRow(
                                seed: account.id.handDrawnSeed,
                                showsRule: account.id != section.accounts.last?.id
                            )
                            .accessibilityIdentifier("account-list-row-\(account.id.uuidString)")
                            .id(account.id)
                        }
                    } header: {
                        AccountSectionHeader(title: section.title(locale: locale), seed: section.id.handDrawnSeed)
                            .accessibilityIdentifier("account-list-section-\(section.id)")
                    }
                }

                // 芽豆有物的物品估值：账户类型分组后面单独一组，只有一行、只读；只出现在这里和资产分析，空状态页不加
                if let store = valuationStore, store.showsAccountRow, let itemSummary = store.cachedSummary {
                    Section {
                        TabRouteLink(value: AccountsRoute.itemValuation, selectionOutset: 6) {
                            AccountListRow(
                                presentation: ItemValuationPresentation.row(
                                    summary: itemSummary,
                                    settings: store.settings,
                                    locale: locale,
                                    currencyCode: currencyCode
                                )
                            )
                            // 列表里的按钮会把标签染成强调色，原来的 NavigationLink 是主文字色
                            .foregroundStyle(Color.primary)
                        }
                        .navigationLinkIndicatorVisibility(.hidden)
                        .ledgerRow(seed: ItemValuationPresentation.rowID.handDrawnSeed, showsRule: false)
                        .accessibilityIdentifier("account-list-item-valuation")
                    } header: {
                        AccountSectionHeader(
                            title: AccountLocalization.string("itemValuation.section.title", locale: locale),
                            seed: "itemValuation.section".handDrawnSeed
                        )
                        .accessibilityIdentifier("account-list-section-item-valuation")
                    }
                }
            }
            .listStyle(.insetGrouped)
            // 去掉系统在第一段上面留的空白，汇总卡片和首页的汇总框一样靠上；
            // 再把列表往上提，抵掉汇总那一行多伸到标题栏底下的一截
            .contentMargins(.top, showsBackupReminder ? 0 : -AccountSummaryRowLayout.overhang, for: .scrollContent)
            // 下拉刷新联动列表和物品估值；5 分钟内不重复拉由 store 负责
            .refreshable { await refreshItemValuation() }
            // 宽屏单栏时居中排成阅读宽度
            .readableListWidth()
            .onChange(of: voiceMark) { _, mark in
                guard let mark, let first = accounts.first(where: { mark.accountIDs.contains($0.id) }) else { return }
                // 会话卡片压在列表下半部分，把账户滚到偏上的位置；列表一屏放得下时不会移动
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                    proxy.scrollTo(first.id, anchor: UnitPoint(x: 0.5, y: 0.2))
                }
            }
        }
    }

    /// 汇总卡片；整张卡片点进资产分析页（两栏时换掉右栏）。还没记过账、画不出走势时也能进，构成和排行按当前余额就能看。
    ///
    /// - Parameters:
    ///   - summary: 资产、负债和净资产汇总。
    ///   - history: 走势的推算材料；还没汇总好时为 `nil`。记满天数画近三个月的走势，没满时画一排点，还没记过账时都不画。
    ///   - skin: 卡片上挂哪个皮肤的装饰；不挂时为 `nil`。
    ///   - showsBottomDecoration: 框底能不能挂装饰；下面紧挨着提示时为 false。
    private func summaryCard(
        _ summary: AccountSummaryPresentation,
        history: AccountBalanceHistory?,
        skin: AppSkin?,
        showsBottomDecoration: Bool
    ) -> some View {
        let trend = history.flatMap { $0.canDrawLine ? $0.netWorthSeries(.netAssets, range: .threeMonths) : nil }
        let trendDots = history?.netWorthDots(.netAssets)

        return Group {
            if membership?.isMember ?? true {
                // 卡片自带手绘方框，不再垫选中底色
                TabRouteLink(value: AccountsRoute.assetAnalysis, marksSelection: false) {
                    AccountSummaryCard(
                        presentation: summary,
                        trend: trend,
                        trendDots: trendDots,
                        isPageVisible: isVisible,
                        showsDisclosure: true,
                        showsMemberSeal: membership?.showsMemberMark == true,
                        skin: skin,
                        showsBottomDecoration: showsBottomDecoration
                    )
                        // 列表里的按钮会把标签染成强调色，原来的 NavigationLink 是主文字色
                        .foregroundStyle(Color.primary)
                }
                .navigationLinkIndicatorVisibility(.hidden)
            } else {
                // 资产分析只给会员：箭头前加会员标识，点开是会员功能演示
                Button {
                    isPresentingFeaturePreview = true
                } label: {
                    AccountSummaryCard(
                        presentation: summary,
                        trend: trend,
                        trendDots: trendDots,
                        isPageVisible: isVisible,
                        showsDisclosure: true,
                        showsMembershipBadge: true,
                        skin: skin,
                        showsBottomDecoration: showsBottomDecoration
                    )
                        .foregroundStyle(Color.primary)
                }
                .buttonStyle(.plain)
            }
        }
        .membershipFeaturePreview(.assetAnalysis, isPresented: $isPresentingFeaturePreview)
    }

    /// 计入净资产的启用账户的走势推算材料，与汇总卡片同一口径；流水还没汇总好时为 `nil`。
    ///
    /// - Parameter accounts: 列表里的启用账户；关掉「计入净资产」的在这里排除。
    private func netWorthHistory(of accounts: [Account]) -> AccountBalanceHistory? {
        balanceHistory.ledgers.map { ledgers in
            AccountBalanceHistory(
                ledgers: ledgers,
                accountIDs: AccountBalanceHistory.netWorthAccountIDs(in: accounts),
                calendar: calendar
            )
        }
    }

    /// 构造具有稳定自动化标识的主要添加按钮；空状态放在页面中间，有账户时放在右上角。
    private func addButton(identifier: String) -> some View {
        Button {
            isPresentingCreation = true
        } label: {
            Label(
                AccountLocalization.string("account.list.add", locale: locale),
                systemImage: "plus"
            )
        }
        .accessibilityIdentifier(identifier)
    }
}

/// 账户页汇总那一段的边距。
///
/// 列表会裁掉伸出一行的内容，会员印的角和节日装饰又都伸出框外。所以这一行往上多伸 `overhang`，伸到标题栏底下，
/// 列表的内容再往上提同样的高度；往下把和下一段的间距算进这一行。卡片和下面账户的位置都和不多伸时一样，
/// 装饰始终在自己这一行里。挂着皮肤时另外加 `SkinDecorationLayout.topGap(_:)`，整体往下让一点。
nonisolated enum AccountSummaryRowLayout {
    /// 卡片离标题栏的距离。
    static let gap: CGFloat = 12

    /// 这一行多伸到标题栏底下的高度；装饰连同出场时多弹的一截不能超过 `gap + overhang`，`AppSkinTests` 会量。
    static let overhang: CGFloat = 28

    /// 和下一段的间距能不能算进最后一行，也就是框底能不能挂彩灯。
    ///
    /// iOS 18 上给一段设 `listSectionSpacing(0)` 会让整段都不显示（2026-12 在 iOS 18.6 上看到），所以只在 iOS 26 起这样做。
    static var includesSectionSpacing: Bool {
        if #available(iOS 26, *) { return true }
        return false
    }

    /// 汇总那一行的上边距。
    ///
    /// - Parameter isFirstRow: 是不是列表的第一行；上面有备份提醒时不能往上伸，只留够会员印的角。
    static func topInset(isFirstRow: Bool) -> CGFloat {
        isFirstRow ? gap + overhang : 16
    }

    /// 这一段里一行的下边距。
    ///
    /// - Parameter isLastRow: 是不是这一段的最后一行；是的话加上系统两段之间默认的 17.5pt（iOS 26、27 上量的一样）。
    static func bottomInset(isLastRow: Bool) -> CGFloat {
        isLastRow && includesSectionSpacing ? 8 + 17.5 : 8
    }
}

/// 汇总这一段和下一段之间不再另外留空：已经算进最后一行的 `AccountSummaryRowLayout.bottomInset(isLastRow:)`。
private struct AccountSummarySectionSpacing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.listSectionSpacing(0)
        } else {
            content
        }
    }
}

/// 支持动态字体换行的共享账户行；金额语义由“余额/欠款”标签表达，欠款金额的颜色只是轻提示。
struct AccountListRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let presentation: AccountRowPresentation

    /// 语音改动提示的标识；有值时在名称和金额下补一道笔迹，换了新标识会从头再画一次。只有账户页列表会传。
    var voiceMarkToken: UUID?

    /// 提示笔迹的书写进度。
    @State private var markProgress: CGFloat = 0

    /// 提示笔迹是否可见；收尾时整道线淡出，而不是倒着擦掉。
    @State private var isMarkVisible = false

    var body: some View {
        rowContent
            .task(id: voiceMarkToken) {
                await playVoiceMark()
            }
    }

    /// 常规字号左右排列，辅助功能字号上下排列。
    @ViewBuilder
    private var rowContent: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                identityContent
                amountContent
            }
            .padding(.vertical, 6)
        } else {
            HStack(alignment: .center, spacing: 12) {
                identityContent
                Spacer(minLength: 12)
                amountContent
            }
            .padding(.vertical, 4)
        }
    }

    /// 图标、名称和账户类型信息。
    private var identityContent: some View {
        HStack(alignment: .center, spacing: 12) {
            AccountIconView(presentation: presentation.icon)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(presentation.name)
                        .font(.headline)
                        .modifier(voiceUnderline(seed: 3))
                    if presentation.isDefault {
                        Text(AccountLocalization.string("account.default.badge", locale: locale))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.tint.opacity(0.12), in: Capsule())
                            .accessibilityIdentifier("account-default-badge-\(presentation.id.uuidString)")
                    }
                }
                Text(presentation.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 同时可见表达金融语义并完整播报金额的内容。
    private var amountContent: some View {
        VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
            Text(presentation.amountLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(presentation.formattedAmount)
                .font(.system(.body, design: .serif).monospacedDigit())
                .amountTone(presentation.amountTone)
                .modifier(voiceUnderline(seed: 9))
            // 外币账户：余额下面写折成主货币大约多少
            if let approximate = presentation.approximateAmount {
                Text(verbatim: approximate)
                    .font(.system(.caption, design: .serif).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [
                presentation.name,
                presentation.isDefault ? AccountLocalization.string("account.default.badge", locale: locale) : nil,
                presentation.amountAccessibilityLabel,
                presentation.approximateAmount,
            ]
            .compactMap { $0 }
            .joined(separator: ", ")
        )
        .accessibilityIdentifier("account-list-amount-\(presentation.id.uuidString)")
    }

    /// 名称或金额下的提示笔迹。
    ///
    /// - Parameter seed: 区分两处笔迹形状的种子。
    private func voiceUnderline(seed: UInt64) -> AccountRowVoiceUnderline {
        AccountRowVoiceUnderline(
            seed: presentation.id.handDrawnSeed &+ seed,
            progress: markProgress,
            isVisible: isMarkVisible
        )
    }

    /// 播放语音改动提示：等滚动停稳后写出笔迹，停留片刻后淡出；标识清空时复位。
    private func playVoiceMark() async {
        markProgress = 0
        isMarkVisible = false
        guard voiceMarkToken != nil else { return }
        isMarkVisible = true
        do {
            try await Task.sleep(for: .milliseconds(300))
            if reduceMotion {
                markProgress = 1
            } else {
                withAnimation(.easeInOut(duration: 0.4)) { markProgress = 1 }
            }
            try await Task.sleep(for: .milliseconds(1800))
            withAnimation(.easeInOut(duration: reduceMotion ? 0.4 : 0.8)) {
                isMarkVisible = false
            }
        } catch {
            // 行被回收或提示被替换时直接结束，新的提示会从头再播
        }
    }
}

/// 语音改动账户后在名称和金额下补的一道墨色细线，与首页修改提示的下划线一致。
private struct AccountRowVoiceUnderline: ViewModifier {
    /// 笔迹种子。
    let seed: UInt64

    /// 书写进度。
    let progress: CGFloat

    /// 是否可见。
    let isVisible: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                HandDrawnRule(seed: seed)
                    .trim(from: 0, to: progress)
                    .stroke(Color.primary.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    .frame(height: 3)
                    .offset(y: 4)
                    .opacity(isVisible ? 1 : 0)
                    .accessibilityHidden(true)
            }
    }
}

/// 汇总卡片下的一条提示：有账户的欠款填成了负数，被当成多还的钱算进资产，净资产可能偏高。
///
/// 整条点开第一个这样的账户，在详情里一键改成正数，或确认确实多还了。
private struct NegativeDebtListHint: View {
    @Environment(\.locale) private var locale

    /// 欠款为负的账户名称，按显示顺序排列。
    let names: [String]

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.circle")
                .font(.body)
                .foregroundStyle(Color(.ledgerRed))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(AccountLocalization.formatted(
                    "account.negative_debt.list.message",
                    value: NegativeDebtHint.quotedNames(names, locale: locale),
                    locale: locale
                ))
                .font(.subheadline)
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)

                Text(AccountLocalization.string("account.negative_debt.list.action", locale: locale))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(.ledgerRed))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 3)
                .accessibilityHidden(true)
        }
        .padding(14)
        .background(Color(.ledgerRed).opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// 账户页一次语音改动提示：本轮改动过的账户与本次提示标识。
private struct AccountListVoiceMark: Equatable {
    /// 本轮改动过、仍在列表中的账户。
    let accountIDs: Set<UUID>

    /// 每次提示的唯一标识；同一账户连续两轮改动时，旧提示到期不会误删新提示。
    let token = UUID()
}

#Preview {
    NavigationStack {
        AccountListView()
    }
        .environment(BalanceHistoryStore())
        .modelContainer(
            for: [Account.self, AccountTransaction.self, BookkeepingPreference.self],
            inMemory: true
        )
}
