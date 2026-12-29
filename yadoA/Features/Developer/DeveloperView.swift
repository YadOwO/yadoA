#if DEBUG
import SwiftData
import SwiftUI

/// 「我的 → 页面最下面 → 开发」：集中查看开发调试信息（AI 过程和耗时、AI 服务、云端同步状态、构建信息），
/// 预览「发现新版本」弹层，以及尚未接入正式流程的线条头像选择原型。dev 包另有签到测试：重置签到引导、清空签到、把连签设成差一天拿礼包、
/// 昨天漏签（测补签卡）；记账礼包与评分测试：当作这个月已记满、重新开一次、让评分弹窗能再弹一次；预算测试：首页的引导和豆子再走一遍；「记住的习惯」测试：填几条示例看页面；还有地区测试：模拟在别的国家或地区使用（见 `AppRegion`），并可把账本币种改成该地区的货币。
/// 「服务器地区」显示线上连美国还是广州（见 `ServerRegion`），未登录时可以手动指定，用 DebugProd 包测大陆那套服务器。
/// 「本地数据」可以让下一次冷启动模拟账本打不开（见 `LocalDataFailureSimulation`），用来看阻断页的错误编号、发邮件和导出。
/// 「会员」可以不买就切换当作会员、当作非会员（见 `MembershipStore.DebugOverride`），看锁住的入口、功能演示和会员页。
/// 「节日装饰」可以不改日期就让圣诞装饰一直显示或一直不显示（见 `ChristmasSeason`）。
/// 「DeepSeek 入场动画」可以随时重播模型选择页的完整版和短版，或把次数清零、照用户的样子从第 1 次看起（见 `DeepSeekEntrance`）。
/// 「App」里有「重看引导」：从开场重新走一遍首次引导（重看模式，不改设置和账户），从 Xcode 装的包（Debug、DebugProd）都有。
///
/// 只在 DEBUG 包存在，入口由 `DeveloperTools.isEnabled` 控制。数值是给开发者看的原始值，不做本地化。
struct DeveloperView: View {
    @Environment(\.locale) private var locale
    @Environment(AuthStore.self) private var authStore
    /// 同步引擎；预览中没有注入时为 nil。
    @Environment(SyncEngine.self) private var syncEngine: SyncEngine?
    /// 同步生命周期，提供本机同步状态快照；预览中没有注入时为 nil。
    @Environment(SyncLifecycle.self) private var syncLifecycle: SyncLifecycle?
    /// 当前账号的 AI 点数与签到状态；预览中没有注入时为 nil，此时不显示签到测试。
    @Environment(AIPointsStore.self) private var aiPoints: AIPointsStore?
    /// 会员状态；预览中没有注入时为 nil，此时不显示会员测试。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 是否正在打开线条头像选择页（原型，尚未接入修改资料）。
    @State private var isPickingLineAvatar = false
    /// 线条头像选择页最近一次选中的头像 ID，只在本页显示，不保存。
    @State private var pickedLineAvatarID: String?

    /// 当作这个月已经记满天数，不用真的记七天就有记账礼包，见 `LedgerGiftDebug`。
    @AppStorage(LedgerGiftDebug.fullMonthKey) private var treatsLedgerMonthAsFull = false

    /// 把这个月当作新年第一罐，见 `BeanJarEditionDebug`。
    @AppStorage(BeanJarEditionDebug.storageKey) private var treatsMonthAsNewYearJar = false

    /// 最近一次封罐测试操作的结果，显示在这一组的脚注里。
    @State private var jarGiftToolResult: String?

    /// 评分弹窗记下的状态文字；评分状态存在 UserDefaults 里，每次操作后重新取。
    @State private var reviewPromptDescription = ""

    /// 最近一次记账礼包、评分测试操作的结果，显示在这一组的脚注里。
    @State private var ledgerGiftToolResult: String?

    /// 是否正在服务端重置签到；期间重置按钮不可点。
    @State private var isResettingCheckIn = false

    /// 最近一次签到测试操作的结果，显示在签到测试的脚注里。
    @State private var checkInToolResult: String?

    /// 模拟地区（两位地区代码）；没存表示跟随手机。只在 dev 环境的开发包里生效，见 `AppRegion`。
    @AppStorage(AppRegion.overrideStorageKey) private var regionOverride: String?

    /// 存下的服务器地区（`ServerRegion.rawValue`）；没存表示美国。只用来让本页随地区变化刷新，取值走 `ServerRegion`。
    @AppStorage(ServerRegion.storageKey) private var storedServerRegion: String?

    /// 开发页手动指定的服务器地区（`ServerRegion.rawValue`）；没存表示登录时按 App Store 地区判断。
    @AppStorage(ServerRegion.debugOverrideStorageKey) private var serverRegionOverride: String?

    /// 下次冷启动时是否模拟账本打不开；启动时读一次就清掉，见 `LocalDataFailureSimulation`。
    @AppStorage(LocalDataFailureSimulation.storageKey) private var simulatesLocalDataFailure = false

    /// 圣诞装饰的手动指定（`ChristmasSeason.DebugOverride`）；没存表示按日期。
    @AppStorage(ChristmasSeason.debugOverrideStorageKey) private var christmasOverride: String?

    /// DeepSeek 完整版入场动画放过几次，见 `DeepSeekEntrance`。
    @AppStorage(DeepSeekEntrance.storageKey) private var entranceCount = 0

    /// 当前账本币种，地区测试里对照显示。
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode

    @Environment(\.modelContext) private var modelContext

    /// 最近一次「把账本币种改成该地区货币」的结果，显示在地区测试的脚注里。
    @State private var regionToolResult: String?

    /// 正在重看的首次引导，每次打开时新建、从开场重新走；不写入数据，也不触发登录和同步。
    @State private var onboardingReplay: OnboardingStore?

    var body: some View {
        Form {
            Section(text("developer.section.ai")) {
                NavigationLink {
                    VoiceTimingHistoryView()
                } label: {
                    LabeledContent(
                        text("voice.timing.history.title"),
                        value: VoiceTimingStore.shared.records.count.formatted()
                    )
                }
                .accessibilityIdentifier("developer-voice-timing")

                NavigationLink {
                    AIServiceSettingsView()
                } label: {
                    LabeledContent(
                        text("debug.aiService.title"),
                        value: AuthConfig.aiServiceURL.host() ?? "—"
                    )
                }
                .accessibilityIdentifier("developer-ai-service")
            }

            deepSeekEntranceSection

            // 签到测试只给连 dev 的包：服务端只有 dev 环境开放重置接口，DebugProd 连的是线上
            if AppEnvironment.current == .dev, let aiPoints {
                checkInToolsSection(aiPoints)
                ledgerGiftToolsSection(aiPoints)
                jarGiftToolsSection(aiPoints)
            }

            budgetToolsSection

            habitToolsSection

            // 模拟地区也只给连 dev 的包：DebugProd 连的是线上数据，改账本币种会同步到线上
            if AppEnvironment.current == .dev {
                regionToolsSection
            }

            localDataSection

            serverRegionSection

            if let membership {
                membershipSection(membership)
            }

            christmasSection

            Section(text("developer.section.sync")) {
                infoRow("developer.sync.endpoint", value: AuthConfig.syncServiceURL.absoluteString)
                infoRow("developer.sync.status", value: syncStatusDescription)
                if let state = syncLifecycle?.state {
                    infoRow("developer.sync.enabled", value: state.isEnabled ? "true" : "false")
                    infoRow("developer.sync.boundUser", value: state.boundUserID ?? "—")
                    infoRow("developer.sync.epoch", value: String(state.epoch))
                    infoRow("developer.sync.since", value: String(state.since))
                    infoRow("developer.sync.deviceID", value: state.deviceID.uuidString.lowercased())
                    infoRow("developer.sync.lastSynced", value: state.lastSyncedAt.map(formatted) ?? "—")
                }
                infoRow("developer.sync.oversized", value: String(syncEngine?.oversizedRecordCount ?? 0))
            }

            Section(text("developer.section.account")) {
                infoRow("developer.account.userID", value: authStore.userID ?? "—")
            }

            Section(text("developer.section.lineAvatar")) {
                Button(text("developer.lineAvatar.open")) {
                    isPickingLineAvatar = true
                }
                .accessibilityIdentifier("developer-line-avatar")

                infoRow("developer.lineAvatar.selected", value: pickedLineAvatarID ?? "—")

                // 全部预制头像的静态效果，方便对照浅色、深色外观检查设计
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 12)], spacing: 12) {
                    ForEach(LineAvatarCatalog.presets) { preset in
                        LineAvatarView(preset: preset, size: 60)
                    }
                }
                .padding(.vertical, 8)
            }

            Section(text("developer.section.app")) {
                infoRow("developer.app.version", value: Self.appVersion)
                infoRow("developer.app.bundleID", value: Bundle.main.bundleIdentifier ?? "—")
                infoRow("developer.app.environment", value: AppEnvironment.current.rawValue)
                // dev 包的 Bundle ID 没上架，查不到新版本；用示例版本看弹层和「我的」页底部那一行的样子
                Button(text("developer.app.previewUpdateNotice")) {
                    AppUpdateNotice.shared.presentPreview()
                }
                .accessibilityIdentifier("developer-preview-update-notice")
                // 升级后弹一次的截图记账介绍；预览不改「看过」标记
                Button(text("developer.app.previewScreenshotIntro")) {
                    ScreenshotIntroNotice.shared.presentPreview()
                }
                .accessibilityIdentifier("developer-preview-screenshot-intro")
                // 截图记账的免费次数存在钥匙串里，卸载重装也不清，只能从这里重置
                Button(text("developer.app.resetScreenshotTrial")) {
                    ScreenshotFreeTrial.shared.resetForTesting()
                }
                .accessibilityIdentifier("developer-reset-screenshot-trial")
                // 首页顶部月份上弹一次的日历引导；这个月记满 3 天才弹
                Button(text("developer.app.resetCalendarGuide")) {
                    UserDefaults.standard.removeObject(forKey: HomeCalendarGuideCard.seenKey)
                    AppToastCenter.shared.show(.success(text("developer.budget.done")))
                }
                .accessibilityIdentifier("developer-reset-calendar-guide")
                // 管理后台发的公告；示例写死在 App 里，不联网、不上报、不真的发礼物
                Button(text("developer.app.previewAnnouncement.feature")) {
                    AnnouncementStore.shared.presentPreview(.previewFeature)
                }
                .accessibilityIdentifier("developer-preview-announcement-feature")
                Button(text("developer.app.previewAnnouncement.gift")) {
                    AnnouncementStore.shared.presentPreview(.previewGift)
                }
                .accessibilityIdentifier("developer-preview-announcement-gift")
                Button(text("settings.onboarding.replay")) {
                    onboardingReplay = OnboardingStore(mode: .replay)
                }
                .accessibilityIdentifier("developer-onboarding-replay")
            }
        }
        .navigationTitle(text("developer.title"))
        .navigationBarTitleDisplayMode(.inline)
        .paperPage()
        .onAppear { syncLifecycle?.refreshState() }
        .sheet(isPresented: $isPickingLineAvatar) {
            LineAvatarPickerView { preset in
                pickedLineAvatarID = preset.id
                isPickingLineAvatar = false
            }
        }
        // 用 item 呈现：同一次点击里先建状态再置 isPresented 时，封面内容会读到旧的空值而白屏
        .fullScreenCover(item: $onboardingReplay) { replay in
            OnboardingView(store: replay) {
                // 纸已经撕走或淡出，底下就是开发页，直接收起封面，不再播一遍下滑
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    onboardingReplay = nil
                }
            }
            .environment(authStore)
            // 封面透明，撕下最后一页时露出底下的开发页
            .presentationBackground(.clear)
        }
    }

    /// 签到测试：重置签到引导、清空签到记录，以及按各档礼包把连签设成差一天，今天一签就拿到礼包。
    ///
    /// 连签天数取服务端下发的礼包规则（周 7 → 设 6 天），规则改了不用改这里。
    ///
    /// - Parameter aiPoints: 当前账号的 AI 点数与签到状态。
    private func checkInToolsSection(_ aiPoints: AIPointsStore) -> some View {
        let isSignedIn = authStore.userID != nil
        return Section {
            infoRow("developer.checkIn.status", value: checkInStatusDescription(aiPoints))

            Button(text("developer.checkIn.resetGuide")) {
                aiPoints.resetCheckInGuide()
                checkInToolResult = text("developer.checkIn.done.guide")
            }
            .disabled(!isSignedIn)
            .accessibilityIdentifier("developer-check-in-reset-guide")

            Button(text("developer.checkIn.clear"), role: .destructive) {
                resetCheckIn(aiPoints, AICheckInResetOptions(streak: 0))
            }
            .disabled(!isSignedIn || isResettingCheckIn)
            .accessibilityIdentifier("developer-check-in-clear")

            ForEach(aiPoints.checkInStatus?.giftTiers ?? [], id: \.self) { rule in
                Button(streakTitle(for: rule)) {
                    resetCheckIn(aiPoints, AICheckInResetOptions(streak: max(rule.everyDays - 1, 0)))
                }
                .disabled(!isSignedIn || isResettingCheckIn)
                .accessibilityIdentifier("developer-check-in-streak-\(rule.tier.rawValue)")
            }

            // 服务端开了补签卡才有：昨天漏签，今天签到时用不用卡；再加上本月的卡已用，测卡用完时照常断签
            if aiPoints.checkInStatus?.protection?.isEnabled == true {
                let streak = protectionTestStreak(aiPoints)
                Button(protectionTitle("developer.checkIn.missedYesterday", streak: streak)) {
                    resetCheckIn(aiPoints, AICheckInResetOptions(streak: streak, missedYesterday: true))
                }
                .disabled(!isSignedIn || isResettingCheckIn)
                .accessibilityIdentifier("developer-check-in-missed-yesterday")

                Button(protectionTitle("developer.checkIn.cardUsed", streak: streak)) {
                    resetCheckIn(aiPoints, AICheckInResetOptions(streak: streak, missedYesterday: true, cardUsed: true))
                }
                .disabled(!isSignedIn || isResettingCheckIn)
                .accessibilityIdentifier("developer-check-in-card-used")
            }
        } header: {
            Text(text("developer.section.checkIn"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let checkInToolResult {
                    Text(checkInToolResult)
                        .foregroundStyle(.primary)
                }
                Text(text("developer.checkIn.footer"))
            }
        }
        // 礼包规则来自签到状态，进本页时拉一次，没拿到时只显示清空
        .task { await aiPoints.refreshCheckInStatus() }
    }

    /// 记账礼包与评分弹窗测试：当作记满、重新开一次、让评分能再弹一次。
    ///
    /// - Parameter aiPoints: 当前账号的 AI 点数与礼包状态。
    private func ledgerGiftToolsSection(_ aiPoints: AIPointsStore) -> some View {
        let isSignedIn = authStore.userID != nil
        return Section {
            infoRow("developer.ledgerGift.status", value: ledgerGiftDescription(aiPoints))
            infoRow("developer.reviewPrompt.status", value: reviewPromptDescription)

            Toggle(text("developer.ledgerGift.full"), isOn: $treatsLedgerMonthAsFull)
                .disabled(!isSignedIn)
                .accessibilityIdentifier("developer-ledger-gift-full")

            Button(text("developer.ledgerGift.reset"), role: .destructive) {
                resetLedgerGift(aiPoints)
            }
            .disabled(!isSignedIn || isResettingCheckIn)
            .accessibilityIdentifier("developer-ledger-gift-reset")

            Button(text("developer.reviewPrompt.reset")) {
                resetReviewPrompt(recordedDayCount: 0, resultKey: "developer.reviewPrompt.done.reset")
            }
            .accessibilityIdentifier("developer-review-prompt-reset")

            // 差一天到保底：再记一笔就弹；这时天数也够看完罐子、分享完月度图就弹
            Button(text("developer.reviewPrompt.almost")) {
                resetReviewPrompt(
                    recordedDayCount: ReviewPromptPolicy.entryDayThreshold - 1,
                    resultKey: "developer.reviewPrompt.done.almost"
                )
            }
            .accessibilityIdentifier("developer-review-prompt-almost")
        } header: {
            Text(text("developer.section.ledgerGift"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let ledgerGiftToolResult {
                    Text(ledgerGiftToolResult)
                        .foregroundStyle(.primary)
                }
                Text(text("developer.ledgerGift.footer"))
            }
        }
        // 进本页、拨动开关后重新数一遍，不沿用已经数过的月份，关掉开关才会变回真实情况
        .task(id: treatsLedgerMonthAsFull) {
            reviewPromptDescription = Self.describeReviewPrompt()
            await recountLedgerGift(aiPoints)
        }
    }

    /// 封罐和赠点测试：把这个月当作新年第一罐，从头再走一遍。
    ///
    /// - Parameter aiPoints: 当前账号的 AI 点数。
    private func jarGiftToolsSection(_ aiPoints: AIPointsStore) -> some View {
        Section {
            Toggle(text("developer.jarGift.newYear"), isOn: $treatsMonthAsNewYearJar)
                .accessibilityIdentifier("developer-jar-gift-new-year")

            Button(text("developer.jarGift.reset"), role: .destructive) {
                resetJarGift(aiPoints)
            }
            .disabled(isResettingCheckIn)
            .accessibilityIdentifier("developer-jar-gift-reset")
        } header: {
            Text(text("developer.section.jarGift"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let jarGiftToolResult {
                    Text(jarGiftToolResult)
                        .foregroundStyle(.primary)
                }
                Text(text("developer.jarGift.footer"))
            }
        }
    }

    /// DeepSeek 入场动画：打开模型选择页重播，不占次数；次数清零后，从正常入口进去又能看 3 次完整版。
    private var deepSeekEntranceSection: some View {
        Section {
            NavigationLink(text("developer.entrance.full")) {
                AIModelTierView(scope: .chat, rehearsal: .full)
            }
            .accessibilityIdentifier("developer-entrance-full")

            NavigationLink(text("developer.entrance.brief")) {
                AIModelTierView(scope: .chat, rehearsal: .brief)
            }
            .accessibilityIdentifier("developer-entrance-brief")

            infoRow("developer.entrance.count", value: "\(entranceCount) / \(DeepSeekEntrance.fullShowLimit)")

            Button(text("developer.entrance.reset")) {
                entranceCount = 0
            }
            .disabled(entranceCount == 0)
            .accessibilityIdentifier("developer-entrance-reset")
        } header: {
            Text(text("developer.section.entrance"))
        } footer: {
            Text(text("developer.entrance.footer"))
        }
    }

    /// 预算测试：首页画圈、引导小卡重新来一遍，豆子再走一格。
    private var budgetToolsSection: some View {
        Section {
            Button(text("developer.budget.resetTips")) {
                HomeBudgetFrameStore.resetTipsForTesting()
                AppToastCenter.shared.show(.success(text("developer.budget.done")))
            }
            .accessibilityIdentifier("developer-budget-reset-tips")

            Button(text("developer.budget.moveBean")) {
                HomeBudgetFrameStore.moveBeanBackForTesting()
                AppToastCenter.shared.show(.success(text("developer.budget.done")))
            }
            .accessibilityIdentifier("developer-budget-move-bean")
        } header: {
            Text(text("developer.section.budget"))
        }
    }

    /// 「记住的习惯」测试：填几条示例看页面，看完清掉。
    private var habitToolsSection: some View {
        Section {
            Button(text("developer.habit.fill")) {
                BookkeepingHabitSamples.fill(.shared, accountIDs: habitSampleAccountIDs())
                AppToastCenter.shared.show(.success(text("developer.habit.filled")))
            }
            .disabled(!BookkeepingHabitStore.shared.isEnabled)
            .accessibilityIdentifier("developer-habit-fill")

            NavigationLink(text("habit.title")) {
                BookkeepingHabitsView()
            }
            .accessibilityIdentifier("developer-habit-open")

            Button(text("developer.habit.clear")) {
                BookkeepingHabitSamples.clear(.shared)
                AppToastCenter.shared.show(.success(text("developer.habit.cleared")))
            }
            .accessibilityIdentifier("developer-habit-clear")
        } header: {
            Text(text("developer.section.habit"))
        } footer: {
            Text(text("developer.habit.footer"))
        }
    }

    /// 示例习惯用的账户：能记账的，不含「不关联账户」。
    private func habitSampleAccountIDs() -> [UUID] {
        let accounts = (try? modelContext.fetch(FetchDescriptor<Account>())) ?? []
        return accounts
            .filter { !$0.isUnlinked && $0.acceptsBookkeepingEntries(ledgerCurrencyCode: ledgerCurrencyCode) }
            .map(\.id)
    }

    /// 重新数哪几个月记满了，再查有没有能开的记账礼包。
    private func recountLedgerGift(_ aiPoints: AIPointsStore) async {
        let earned = await LedgerGift.earnedMonths(known: [], context: modelContext)
        guard !Task.isCancelled else { return }
        await aiPoints.refreshLedgerGift(earnedMonths: earned)
    }

    /// 清掉记账礼包的打开记录，首页重新提示；服务端把它和签到一起清空。
    private func resetLedgerGift(_ aiPoints: AIPointsStore) {
        isResettingCheckIn = true
        ledgerGiftToolResult = nil
        Task {
            let result = await aiPoints.resetCheckInForTesting(AICheckInResetOptions(streak: 0))
            isResettingCheckIn = false
            switch result {
            case .success:
                LedgerGiftHomeHint.resetForTesting()
                await recountLedgerGift(aiPoints)
                ledgerGiftToolResult = text("developer.ledgerGift.done.reset")
            case let .failure(error):
                ledgerGiftToolResult = AccountLocalization.formatted(
                    "developer.checkIn.failed",
                    value: String(describing: error),
                    locale: locale
                )
            }
        }
    }

    /// 封罐动画重新播；登录了的话，服务端的赠点也能再领一次（和签到一起清空）。
    private func resetJarGift(_ aiPoints: AIPointsStore) {
        BeanJarEditionDebug.reset()
        guard authStore.userID != nil else {
            jarGiftToolResult = text("developer.jarGift.done.reset")
            return
        }
        isResettingCheckIn = true
        jarGiftToolResult = nil
        Task {
            let result = await aiPoints.resetCheckInForTesting(AICheckInResetOptions(streak: 0))
            isResettingCheckIn = false
            switch result {
            case .success:
                jarGiftToolResult = text("developer.jarGift.done.reset")
            case let .failure(error):
                jarGiftToolResult = AccountLocalization.formatted(
                    "developer.checkIn.failed",
                    value: String(describing: error),
                    locale: locale
                )
            }
        }
    }

    /// 让评分弹窗能再弹一次。
    ///
    /// - Parameters:
    ///   - recordedDayCount: 记过账的天数设成几天。
    ///   - resultKey: 完成后在脚注里显示的文案。
    private func resetReviewPrompt(recordedDayCount: Int, resultKey: String) {
        ReviewPromptStore.shared.resetForTesting(recordedDayCount: recordedDayCount)
        reviewPromptDescription = Self.describeReviewPrompt()
        ledgerGiftToolResult = text(resultKey)
    }

    /// 记账礼包状态的原始描述：哪几个月记满了、现在能开哪个月的。
    private func ledgerGiftDescription(_ aiPoints: AIPointsStore) -> String {
        let earned = aiPoints.ledgerGiftEarnedMonths.joined(separator: ", ")
        return "earned: \(earned.isEmpty ? "—" : earned), open: \(aiPoints.ledgerGift?.checkInDate ?? "—")"
    }

    /// 评分弹窗状态的原始描述：记过几天账、什么时候弹过。
    private static func describeReviewPrompt() -> String {
        let policy = ReviewPromptStore.shared.policy
        return "days: \(policy.recordedDayCount), prompted: \(policy.promptedAt?.formatted() ?? "—")"
    }

    /// 地区测试：把 App 当成在别的国家或地区使用（语言不变），看默认币种、金额写法、正负颜色等是否正常；
    /// 账本已有账户时币种不会跟着地区变，可以一键把账本币种改成该地区的货币。
    private var regionToolsSection: some View {
        let selectedCode = AppRegion.normalizedCode(regionOverride)
        let effectiveCode = selectedCode ?? Locale.current.region?.identifier
        let regionCurrency = effectiveCode.flatMap(AppRegion.currencyCode(forRegion:))
        return Section {
            Picker(
                text("developer.region.simulated"),
                selection: Binding(
                    get: { selectedCode },
                    set: { code in
                        regionOverride = code
                        regionToolResult = nil
                    }
                )
            ) {
                Text(text("developer.region.followDevice")).tag(String?.none)
                ForEach(AppRegion.simulatedRegionCodes, id: \.self) { code in
                    Text(regionTitle(code)).tag(String?.some(code))
                }
            }
            .accessibilityIdentifier("developer-region")

            infoRow(
                "developer.region.effective",
                value: [effectiveCode, regionCurrency].compactMap(\.self).joined(separator: " · ")
            )
            infoRow("developer.region.ledgerCurrency", value: ledgerCurrencyCode)

            // 账本币种已经是该地区的货币，或者该货币不在可选币种里时不显示
            if let regionCurrency, regionCurrency != ledgerCurrencyCode, BookkeepingCurrency.isSelectable(regionCurrency) {
                Button(
                    AccountLocalization.formatted("developer.region.applyCurrency", value: regionCurrency, locale: locale)
                ) {
                    changeLedgerCurrency(to: regionCurrency)
                }
                .accessibilityIdentifier("developer-region-apply-currency")
            }
        } header: {
            Text(text("developer.section.region"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let regionToolResult {
                    Text(regionToolResult)
                        .foregroundStyle(.primary)
                }
                Text(text("developer.region.footer"))
            }
        }
    }

    /// 本地数据：打开后只有下一次冷启动模拟账本打不开（错误编号 `NSCocoa-134110/NSCocoa-640`），原账本文件不动。
    ///
    /// dev 包和 DebugProd 包都显示；那次启动内重试也一直失败，再下一次启动自动恢复正常。
    private var localDataSection: some View {
        Section {
            Toggle(isOn: $simulatesLocalDataFailure) {
                Text(text("developer.localData.simulateFailure"))
            }
            .accessibilityIdentifier("developer-simulate-local-data-failure")
        } header: {
            Text(text("developer.section.localData"))
        } footer: {
            Text(text("developer.localData.footer"))
        }
    }

    /// 服务器地区：显示线上连哪套服务器；未登录时可手动指定（覆盖 App Store 地区判断），已登录时只读。
    ///
    /// dev 包只有一套 dev 服务，这里选了也不改地址；要测大陆那套用 DebugProd 包。
    private var serverRegionSection: some View {
        let current = ServerRegion(rawValue: storedServerRegion ?? "") ?? .global
        let isSignedIn = authStore.isAuthenticated
        return Section {
            infoRow(
                "developer.serverRegion.current",
                value: "\(text(current.localizationKey)) · \(URL(string: AuthConfig.endpoint)?.host() ?? "—")"
            )

            Picker(
                text("developer.serverRegion.override"),
                selection: Binding(
                    get: { serverRegionOverride.flatMap(ServerRegion.init(rawValue:)) },
                    set: { authStore.setServerRegionOverride($0) }
                )
            ) {
                Text(text("developer.serverRegion.followStorefront")).tag(ServerRegion?.none)
                ForEach(ServerRegion.allCases, id: \.self) { region in
                    Text(text(region.localizationKey)).tag(ServerRegion?.some(region))
                }
            }
            .disabled(isSignedIn)
            .accessibilityIdentifier("developer-server-region")
        } header: {
            Text(text("developer.section.serverRegion"))
        } footer: {
            Text(text(isSignedIn ? "developer.serverRegion.footer.signedIn" : "developer.serverRegion.footer"))
        }
    }

    /// 会员测试：不用真的买，切换跟随账号、当作会员、当作非会员；下面一行是账号真实的会员状态。
    ///
    /// 只改本机判断，所有调试包都有（DebugProd 也不会动线上数据）。
    ///
    /// - Parameter membership: 会员状态。
    private func membershipSection(_ membership: MembershipStore) -> some View {
        Section {
            Picker(
                text("developer.membership.override"),
                selection: Binding(
                    get: { membership.debugOverride },
                    set: { membership.setDebugOverride($0) }
                )
            ) {
                Text(text("developer.membership.followAccount")).tag(MembershipStore.DebugOverride?.none)
                Text(text("developer.membership.member")).tag(MembershipStore.DebugOverride?.some(.member))
                Text(text("developer.membership.notMember")).tag(MembershipStore.DebugOverride?.some(.notMember))
            }
            .accessibilityIdentifier("developer-membership-override")

            infoRow("developer.membership.accountState", value: membershipStateDescription(membership))
        } header: {
            Text(text("developer.section.membership"))
        } footer: {
            Text(text("developer.membership.footer"))
        }
    }

    /// 圣诞装饰：按日期（12/13–1/15）、一直显示或一直不显示，不用改手机日期就能看两种样子。
    private var christmasSection: some View {
        Section {
            Picker(
                text("developer.christmas.override"),
                selection: Binding(
                    get: { christmasOverride.flatMap(ChristmasSeason.DebugOverride.init(rawValue:)) },
                    set: { christmasOverride = $0?.rawValue }
                )
            ) {
                Text(text("developer.christmas.followDate")).tag(ChristmasSeason.DebugOverride?.none)
                Text(text("developer.christmas.shown")).tag(ChristmasSeason.DebugOverride?.some(.shown))
                Text(text("developer.christmas.hidden")).tag(ChristmasSeason.DebugOverride?.some(.hidden))
            }
            .accessibilityIdentifier("developer-christmas-override")
        } header: {
            Text(text("developer.section.christmas"))
        } footer: {
            Text(text("developer.christmas.footer"))
        }
    }

    /// 账号真实会员状态的原始描述，不受手动指定影响，例如 `member, expires: …, sandbox: true`。
    ///
    /// - Parameter membership: 会员状态。
    private func membershipStateDescription(_ membership: MembershipStore) -> String {
        switch membership.state {
        case let .member(info):
            "member, expires: \(info.expiresAt.map(formatted) ?? "—"), sandbox: \(info.isSandbox), points: \(info.pointsRecipient)"
        case .notMember:
            "notMember"
        }
    }

    /// 地区选项的标题：当前语言下的地区名加代码，例如「美国 (US)」。
    ///
    /// - Parameter code: 两位地区代码。
    private func regionTitle(_ code: String) -> String {
        "\(locale.localizedString(forRegionCode: code) ?? code) (\(code))"
    }

    /// 把整个账本换成某个币种（只换符号，金额不换算），和设置里改记账币种走同一个仓库方法。
    ///
    /// - Parameter code: 目标币种代码。
    private func changeLedgerCurrency(to code: String) {
        do {
            try LocalLedgerCurrencyRepository(container: modelContext.container).change(to: code)
            regionToolResult = text("developer.region.applyCurrency.done")
        } catch {
            regionToolResult = AccountLocalization.formatted(
                "developer.region.applyCurrency.failed",
                value: String(describing: error),
                locale: locale
            )
        }
    }

    /// 签到状态的原始描述：今天是否已签、连签天数、待开礼包数；服务端开了补签卡时再加剩余张数和今天能保住的日子。
    ///
    /// - Parameter aiPoints: 当前账号的 AI 点数与签到状态。
    private func checkInStatusDescription(_ aiPoints: AIPointsStore) -> String {
        guard let status = aiPoints.checkInStatus else { return "—" }
        var description = "checkedIn: \(status.checkedIn), streak: \(status.streak), gifts: \(aiPoints.unopenedGifts.count)"
        if let protection = status.protection {
            description += ", cards: \(protection.cardsLeft)/\(protection.cardsPerMonth), pending: \(protection.pendingDate ?? "—")"
        }
        return description
    }

    /// 测补签卡时补出的连签天数：差一天拿周礼包，用卡签到就能顺带看到礼包；没拿到周礼包规则时按 6 天。
    ///
    /// - Parameter aiPoints: 当前账号的 AI 点数与签到状态。
    private func protectionTestStreak(_ aiPoints: AIPointsStore) -> Int {
        max((aiPoints.checkInStatus?.rule(for: .weekly)?.everyDays ?? 7) - 1, 1)
    }

    /// 补签卡测试按钮的文案，例如“连签 6 天、昨天漏签（今天可用补签卡）”。
    ///
    /// - Parameters:
    ///   - key: 文案的本地化键。
    ///   - streak: 补出的连签天数。
    private func protectionTitle(_ key: String, streak: Int) -> String {
        AccountLocalization.formatted(key, value: streak.formatted(.number.locale(locale)), locale: locale)
    }

    /// 把连签设成差一天拿到这档礼包的按钮文案，例如“连签设为 6 天（今天签到得周礼包）”。
    ///
    /// - Parameter rule: 这档礼包的规则。
    private func streakTitle(for rule: AICheckInGiftRule) -> String {
        String(
            format: text("developer.checkIn.streak"),
            locale: locale,
            max(rule.everyDays - 1, 0).formatted(.number.locale(locale)),
            text(rule.tier.titleKey)
        )
    }

    /// 在服务端重置签到，完成后在脚注里显示结果。
    ///
    /// - Parameters:
    ///   - aiPoints: 当前账号的 AI 点数与签到状态。
    ///   - options: 补几天连签（0 为清空）、昨天是否漏签、本月的补签卡是否已用。
    private func resetCheckIn(_ aiPoints: AIPointsStore, _ options: AICheckInResetOptions) {
        isResettingCheckIn = true
        checkInToolResult = nil
        Task {
            let result = await aiPoints.resetCheckInForTesting(options)
            isResettingCheckIn = false
            switch result {
            case .success:
                checkInToolResult = text("developer.checkIn.done.reset")
            case let .failure(error):
                checkInToolResult = AccountLocalization.formatted(
                    "developer.checkIn.failed",
                    value: String(describing: error),
                    locale: locale
                )
            }
        }
    }

    /// 一行只读信息；值用等宽字体，长按可复制。
    ///
    /// - Parameters:
    ///   - titleKey: 标题的本地化键。
    ///   - value: 原始值。
    private func infoRow(_ titleKey: String, value: String) -> some View {
        LabeledContent(text(titleKey)) {
            Text(value)
                .font(.footnote.monospaced())
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    /// 同步引擎当前状态的原始描述，失败时带上具体原因，便于排查。
    private var syncStatusDescription: String {
        guard let syncEngine else { return "—" }
        switch syncEngine.status {
        case .idle: return "idle"
        case .syncing: return "syncing"
        case let .failed(failure): return "failed: \(String(describing: failure))"
        case let .epochMismatch(currentEpoch): return "epochMismatch: \(currentEpoch)"
        }
    }

    /// 按应用当前语言格式化日期时间（精确到秒）。
    private func formatted(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .numeric, time: .standard, locale: locale))
    }

    /// 版本号与构建号，如 `1.0 (12)`。
    private static var appVersion: String {
        AppVersion.string()
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
#endif
