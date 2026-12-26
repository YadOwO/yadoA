import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 记账提速：预选最近分类、“再记一笔”和首页流水可否删除。
@Suite("记账快捷操作")
@MainActor
struct BookkeepingQuickEntryTests {
    // MARK: - 最近分类

    @Test("账本为空时没有最近分类")
    func emptyLedgerHasNoRecentCategories() throws {
        let container = try AccountDataContainer.inMemory().modelContainer

        let recent = BookkeepingRecentCategories.resolve(in: ModelContext(container))

        #expect(recent == BookkeepingRecentCategories(expenseKey: nil, incomeKey: nil))
    }

    @Test("按保存时间取最近一笔，补记的旧账也算刚用过；收支方向各算各的，余额调整不算")
    func recentCategoryFollowsSavedAt() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let context = ModelContext(container)
        let accountID = UUID()
        context.insert(try AccountTransaction.validatingExpense(
            id: UUID(), accountID: accountID, category: .dining, amount: 10,
            currencyCode: "CNY",
            transactionDay: 20260930, savedAt: Date(timeIntervalSince1970: 100)
        ))
        context.insert(try AccountTransaction.validatingExpense(
            id: UUID(), accountID: accountID, category: .travel, amount: 20,
            currencyCode: "CNY",
            transactionDay: 20260101, savedAt: Date(timeIntervalSince1970: 200)
        ))
        context.insert(try AccountTransaction.validatingIncome(
            id: UUID(), accountID: accountID, category: .salary, amount: 30,
            currencyCode: "CNY",
            transactionDay: 20260930, savedAt: Date(timeIntervalSince1970: 150)
        ))
        context.insert(try AccountTransaction.validatingBalanceAdjustment(
            id: UUID(), accountID: accountID, balanceBefore: 0, balanceAfter: 5,
            currencyCode: "CNY",
            transactionDay: 20260930, savedAt: Date(timeIntervalSince1970: 300)
        ))
        try context.save()

        let recent = BookkeepingRecentCategories.resolve(in: context)

        #expect(recent.expenseKey == ExpenseCategory.travel.rawValue)
        #expect(recent.incomeKey == IncomeCategory.salary.rawValue)
    }

    @Test("最近分类已被删除时不预选")
    func deletedCategoryIsNotPreselected() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let repository = LocalCategoryRepository(container: container)
        try repository.ensurePresets()
        try repository.delete(key: "pets", direction: .expense, transactions: .migrate(to: "other"))
        let context = ModelContext(container)
        context.insert(try AccountTransaction.validatingExpense(
            id: UUID(), accountID: UUID(), categoryKey: "pets", amount: 10, currencyCode: "CNY", transactionDay: 20260930
        ))
        try context.save()

        #expect(BookkeepingRecentCategories.resolve(in: context).expenseKey == nil)
    }

    // MARK: - 草稿流程

    @Test("新草稿预选最近分类，填好金额就能提交")
    func recentCategoryAllowsSubmittingWithoutSelection() {
        let flow = makeFlow()

        flow.applyRecentCategories(BookkeepingRecentCategories(expenseKey: "travel", incomeKey: nil))
        flow.updateAmountText("12", decimalSeparator: ".")

        #expect(flow.selectedCategoryKey == "travel")
        #expect(flow.canSubmit)
    }

    @Test("切到有最近分类的方向直接沿用，切到没有的方向要重新选")
    func switchingDirectionUsesRecentCategoryOfThatDirection() {
        let withIncome = makeFlow()
        withIncome.applyRecentCategories(BookkeepingRecentCategories(expenseKey: "travel", incomeKey: "bonus"))
        withIncome.selectEntryType(.income)
        #expect(withIncome.selectedCategoryKey == "bonus")

        let withoutIncome = makeFlow()
        withoutIncome.applyRecentCategories(BookkeepingRecentCategories(expenseKey: "travel", incomeKey: nil))
        withoutIncome.selectEntryType(.income)
        #expect(withoutIncome.selectedCategoryKey == nil)
        #expect(!withoutIncome.canSubmit)
    }

    @Test("手动改过的分类切换方向再切回来仍然保留")
    func manualSelectionSurvivesDirectionSwitch() {
        let flow = makeFlow()
        flow.applyRecentCategories(BookkeepingRecentCategories(expenseKey: "travel", incomeKey: "bonus"))

        flow.selectCategory(key: "shopping")
        flow.selectEntryType(.income)
        flow.selectEntryType(.expense)

        #expect(flow.selectedCategoryKey == "shopping")
    }

    @Test("预选的分类被删除后要重新选，切换方向再切回来也不会恢复")
    func clearedRecentCategoryRequiresSelection() {
        let flow = makeFlow()
        flow.applyRecentCategories(BookkeepingRecentCategories(expenseKey: "travel", incomeKey: nil))

        flow.clearCategory()
        flow.selectEntryType(.income)
        flow.selectEntryType(.expense)

        #expect(flow.selectedCategoryKey == nil)
    }

    @Test("恢复的草稿不被最近分类覆盖")
    func restoredDraftKeepsItsCategory() {
        let flow = DiningExpenseEntryFlow(
            draft: DiningExpenseDraft(
                accountID: UUID(),
                expenseCategoryKey: "shopping",
                amountText: "8",
                transactionDay: 20260930
            ),
            saveAction: { _ in }
        )

        flow.applyRecentCategories(BookkeepingRecentCategories(expenseKey: "travel", incomeKey: "bonus"))

        #expect(flow.selectedCategoryKey == "shopping")
    }

    // MARK: - 再记一笔

    @Test("再记一笔沿用分类、金额、账户和备注，换新标识和日期")
    func repeatDraftCopiesEntry() throws {
        let account = makeAccount()
        let source = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: account.id, category: .travel, amount: Decimal(string: "35.5")!,
            currencyCode: "CNY",
            transactionDay: 20260101, note: "打车"
        )

        let draft = try #require(DiningExpenseDraft(
            repeating: source, accounts: [account], ledgerCurrencyCode: "CNY", transactionDay: 20260930
        ))

        #expect(draft.id != source.id)
        #expect(draft.accountID == account.id)
        #expect(draft.entryType == .expense)
        #expect(draft.expenseCategoryKey == ExpenseCategory.travel.rawValue)
        #expect(draft.amount == Decimal(string: "35.5"))
        #expect(draft.transactionDay == 20260930)
        #expect(draft.note == "打车")
    }

    @Test("收入也能再记一笔")
    func repeatDraftSupportsIncome() throws {
        let account = makeAccount()
        let source = try AccountTransaction.validatingIncome(
            id: UUID(), accountID: account.id, category: .bonus, amount: 100, currencyCode: "CNY", transactionDay: 20260101
        )

        let draft = try #require(DiningExpenseDraft(
            repeating: source, accounts: [account], ledgerCurrencyCode: "CNY", transactionDay: 20260930
        ))

        #expect(draft.entryType == .income)
        #expect(draft.incomeCategoryKey == IncomeCategory.bonus.rawValue)
    }

    @Test("原账户已停用时不带账户，由记账页面填入默认账户")
    func repeatDraftDropsUnavailableAccount() throws {
        let account = makeAccount(deactivatedAt: .now)
        let source = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: account.id, category: .dining, amount: 10, currencyCode: "CNY", transactionDay: 20260101
        )

        let draft = try #require(DiningExpenseDraft(
            repeating: source, accounts: [account], ledgerCurrencyCode: "CNY", transactionDay: 20260930
        ))

        #expect(draft.accountID == nil)
    }

    @Test("余额调整不能再记一笔")
    func repeatDraftRejectsBalanceAdjustment() throws {
        let account = makeAccount()
        let source = try AccountTransaction.validatingBalanceAdjustment(
            id: UUID(), accountID: account.id, balanceBefore: 0, balanceAfter: 5, currencyCode: "CNY", transactionDay: 20260101
        )

        #expect(DiningExpenseDraft(repeating: source, accounts: [account], ledgerCurrencyCode: "CNY", transactionDay: 20260930) == nil)
    }

    // MARK: - 首页可否删除

    @Test("已停用或已不存在账户下的流水不能从首页删除")
    func onlyActiveAccountTransactionsAreEditable() throws {
        let active = makeAccount()
        let deactivated = makeAccount(deactivatedAt: .now)
        let editable = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: active.id, category: .dining, amount: 1, currencyCode: "CNY", transactionDay: 20260930
        )
        let archived = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: deactivated.id, category: .dining, amount: 1, currencyCode: "CNY", transactionDay: 20260930
        )
        let orphaned = try AccountTransaction.validatingExpense(
            id: UUID(), accountID: UUID(), category: .dining, amount: 1, currencyCode: "CNY", transactionDay: 20260930
        )

        let ids = HomeOverviewPresentation.editableTransactionIDs(
            transactions: [editable, archived, orphaned],
            accounts: [active, deactivated],
            ledgerCurrencyCode: "CNY"
        )

        #expect(ids == [editable.id])
    }

    // MARK: - 聊天入口

    @Test("未登录、免费试用还有次数时点聊天入口：和已登录一样先弹说明，不拦登录")
    func chatOpensForGuestWithTriesLeft() {
        let voice = VoiceBookkeepingState(guestTrial: Self.makeGuestTrial(remaining: 3))

        voice.openChat(isSignedIn: false)

        #expect(voice.input.alert == nil)
        #expect(voice.isAIConsentPresented)
        #expect(!voice.isChatPresented)
    }

    @Test("未登录、免费试用已用完时点聊天入口：弹出试用已用完，不打开聊天页、不弹说明")
    func chatAsksGuestToSignInWhenTrialUsedUp() {
        let voice = VoiceBookkeepingState(guestTrial: Self.makeGuestTrial(remaining: 0))

        voice.openChat(isSignedIn: false)

        #expect(voice.input.alert == .guestTrialExhausted)
        #expect(!voice.isChatPresented)
        #expect(!voice.isAIConsentPresented)
    }

    @Test("已登录时本机记着的试用次数用完也不影响打开聊天页")
    func signedInIgnoresGuestTrial() {
        let voice = VoiceBookkeepingState(guestTrial: Self.makeGuestTrial(remaining: 0))
        voice.isAIProcessingConsented = { true }

        voice.openChat(isSignedIn: true)

        #expect(voice.input.alert == nil)
        #expect(voice.isChatPresented)
    }

    @Test("已登录点聊天入口打开聊天页")
    func chatOpensWhenSignedIn() {
        let voice = VoiceBookkeepingState()
        voice.isAIProcessingConsented = { true }

        voice.openChat(isSignedIn: true)

        #expect(voice.input.alert == nil)
        #expect(!voice.isAIConsentPresented)
        #expect(voice.isChatPresented)
    }

    // MARK: - 订阅页截图导入

    @Test("截图导入：已同意时直接打开聊天页发出去")
    func screenshotImportOpensChat() {
        let voice = VoiceBookkeepingState()
        voice.isAIProcessingConsented = { true }

        voice.sendToChat(VoiceChatDraft(text: "把截图里的订阅都加进来", images: []))

        #expect(voice.isChatPresented)
        #expect(voice.pendingChatDraft == nil)
        #expect(voice.chatReturnRequest == 0)
    }

    @Test("截图导入：没同意时先弹说明，同意并等弹层关掉后才打开聊天页")
    func screenshotImportWaitsForConsent() {
        let voice = VoiceBookkeepingState()

        voice.sendToChat(VoiceChatDraft(text: "把截图里的订阅都加进来", images: []))
        #expect(voice.isAIConsentPresented)
        #expect(!voice.isChatPresented)

        voice.acceptAIConsent()
        voice.finishAIConsent()
        #expect(voice.isChatPresented)
    }

    @Test("截图导入：订阅列表是卡片上的弹层时先关弹层，关好后再打开聊天页")
    func screenshotImportFromCardSheet() {
        let voice = VoiceBookkeepingState()
        voice.isAIProcessingConsented = { true }
        voice.isSubscriptionsPresented = true

        voice.sendToChat(VoiceChatDraft(text: "把截图里的订阅都加进来", images: []))
        #expect(!voice.isSubscriptionsPresented)
        #expect(!voice.isChatPresented)
        #expect(voice.pendingChatDraft != nil)

        voice.sendPendingChatDraft()
        #expect(voice.isChatPresented)
        #expect(voice.pendingChatDraft == nil)
    }

    @Test("截图导入：订阅列表是在聊天页里点开的，请聊天页退回对话")
    func screenshotImportInsideChat() {
        let voice = VoiceBookkeepingState()
        voice.isAIProcessingConsented = { true }
        voice.isChatPresented = true

        voice.sendToChat(VoiceChatDraft(text: "把截图里的订阅都加进来", images: []))

        #expect(voice.chatReturnRequest == 1)
        #expect(voice.isChatPresented)
        #expect(voice.pendingChatDraft == nil)
    }

    // MARK: - AI 记账说明

    @Test("已登录没同意时点聊天入口只弹说明；同意并等弹层关掉后才打开聊天页")
    func chatWaitsForAIConsent() {
        let voice = VoiceBookkeepingState()

        voice.openChat(isSignedIn: true)

        #expect(voice.isAIConsentPresented)
        #expect(!voice.isChatPresented)

        voice.acceptAIConsent()
        #expect(!voice.isAIConsentPresented)
        // 弹层完全关掉前不盖全屏页
        #expect(!voice.isChatPresented)

        voice.finishAIConsent()
        #expect(voice.isChatPresented)
    }

    @Test("点暂不使用或滑掉弹层后不打开聊天页，弹层关闭")
    func declineKeepsChatClosed() {
        let voice = VoiceBookkeepingState()
        voice.openChat(isSignedIn: true)

        voice.declineAIConsent()
        voice.finishAIConsent()

        #expect(!voice.isAIConsentPresented)
        #expect(!voice.isChatPresented)
    }

    @Test("已登录没同意时按住麦克风只弹说明，不开始收音；同意后接着问系统权限，问完提示可以按住说话")
    func pressAsksConsentAndPermissionInOneGo() async {
        let request = FakePermissionRequest(answer: .granted)
        let input = VoiceInputController(permission: { .notDetermined }, requestPermission: { request.ask() })
        let voice = VoiceBookkeepingState(input: input)
        let locale = Locale(identifier: "zh-Hans")

        voice.beginPress(isSignedIn: true, locale: locale)

        #expect(voice.isAIConsentPresented)
        #expect(!voice.input.isPressing)

        voice.acceptAIConsent()
        // 小卡完全关掉前不弹系统授权框
        #expect(request.count == 0)

        voice.finishAIConsent()
        for _ in 0..<100 where voice.input.transientHint == nil {
            await Task.yield()
        }
        #expect(request.count == 1)
        #expect(voice.input.transientHint == AccountLocalization.string("voice.permission.granted", locale: locale))
        #expect(!voice.input.isPressing)
    }

    @Test("暂不使用后按住说话不问系统权限，也不显示可以说话的提示")
    func declineSkipsPermissionAndHint() async {
        let request = FakePermissionRequest(answer: .granted)
        let input = VoiceInputController(permission: { .notDetermined }, requestPermission: { request.ask() })
        let voice = VoiceBookkeepingState(input: input)

        voice.beginPress(isSignedIn: true, locale: Locale(identifier: "zh-Hans"))
        voice.declineAIConsent()
        voice.finishAIConsent()

        #expect(!voice.isAIConsentPresented)
        await Task.yield()
        #expect(request.count == 0)
        #expect(voice.input.transientHint == nil)
    }

    @Test("未登录、免费试用还有次数时按住麦克风：没同意时同样先弹说明")
    func pressAsGuestWaitsForAIConsent() {
        let voice = VoiceBookkeepingState(guestTrial: Self.makeGuestTrial(remaining: 5))

        voice.beginPress(isSignedIn: false, locale: Locale(identifier: "zh-Hans"))

        #expect(voice.isAIConsentPresented)
        #expect(!voice.input.isPressing)
    }

    @Test("未登录、免费试用已用完时按住麦克风：不弹说明、不收音，松手后弹出试用已用完")
    func pressAsGuestWithTrialUsedUpAsksToSignIn() {
        let voice = VoiceBookkeepingState(guestTrial: Self.makeGuestTrial(remaining: 0))

        voice.beginPress(isSignedIn: false, locale: Locale(identifier: "zh-Hans"))
        #expect(!voice.isAIConsentPresented)
        voice.input.pressEnded(onText: { _ in })

        #expect(voice.input.alert == .guestTrialExhausted)
    }

    @Test("未登录、免费试用已用完时发送：只弹试用已用完，不发请求")
    func sendAsGuestWithTrialUsedUpDoesNotCallAPI() throws {
        let voice = VoiceBookkeepingState(guestTrial: Self.makeGuestTrial(remaining: 0))
        voice.isSignedIn = { false }
        voice.isAIProcessingConsented = { true }
        let api = ConsentFakeVoiceAPI()
        voice.session = VoiceSession(
            container: try AccountDataContainer.inMemory().modelContainer,
            api: api,
            locale: Locale(identifier: "zh-Hans"),
            timingStore: VoiceTimingStore(fileURL: nil)
        )

        voice.send("午饭 30")

        #expect(voice.input.alert == .guestTrialExhausted)
        #expect(api.requestCount == 0)
        #expect(voice.session?.turns.isEmpty == true)
    }

    /// 用独立存储建一份免费试用状态，剩余次数是给定的值；不联网，也不碰钥匙串。
    ///
    /// - Parameter remaining: 剩余次数。
    private static func makeGuestTrial(remaining: Int) -> GuestAITrialStore {
        let suite = "BookkeepingQuickEntryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        let trial = GuestAITrialStore(
            defaults: defaults,
            deviceID: { nil },
            makeDeviceCheckToken: { nil },
            resolveRegion: { .global }
        )
        trial.recordRemaining(remaining)
        return trial
    }

    @Test("没同意时发送只弹说明，不发请求")
    func sendWaitsForAIConsent() throws {
        let voice = VoiceBookkeepingState()
        let api = ConsentFakeVoiceAPI()
        voice.session = VoiceSession(
            container: try AccountDataContainer.inMemory().modelContainer,
            api: api,
            locale: Locale(identifier: "zh-Hans"),
            timingStore: VoiceTimingStore(fileURL: nil)
        )

        voice.send("午饭 30")

        #expect(voice.isAIConsentPresented)
        #expect(api.requestCount == 0)
    }

    // MARK: - 辅助

    /// 只统计收到几次请求的假接口；没同意时不应有任何请求。
    @MainActor
    private final class ConsentFakeVoiceAPI: VoiceSessionTurnSending {
        /// 收到的请求数。
        private(set) var requestCount = 0

        func send(
            _ request: VoiceSessionTurnRequest,
            turnID: UUID,
            tier: AIModelTier?,
            trace: VoiceRequestTrace
        ) async throws -> VoiceSessionTurnResponse {
            requestCount += 1
            throw VoiceSessionAPIError.serviceUnavailable
        }
    }

    private func makeFlow() -> DiningExpenseEntryFlow {
        DiningExpenseEntryFlow(
            initialAccountID: UUID(),
            now: Date(timeIntervalSince1970: 0),
            saveAction: { _ in }
        )
    }

    private func makeAccount(deactivatedAt: Date? = nil) -> Account {
        Account(
            id: UUID(),
            typeRawValue: AccountType.cash.rawValue,
            templateID: nil,
            name: "现金",
            note: nil,
            lastFourDigits: nil,
            balance: 0,
            currencyCode: "CNY",
            createdAt: .now,
            updatedAt: .now,
            deactivatedAt: deactivatedAt
        )
    }
}
