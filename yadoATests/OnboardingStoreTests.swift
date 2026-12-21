import Foundation
import SwiftData
import Testing
@testable import yadoA

@Suite("首次引导", .serialized)
@MainActor
struct OnboardingStoreTests {
    /// 每个用例一份隔离的本机存储。
    private func makeDefaults(_ name: String) throws -> UserDefaults {
        let suiteName = "OnboardingStoreTests.\(name)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        // 账本为空时账本币种取决于模拟器地区；先存好 CNY，用例才不受地区影响
        defaults.set("CNY", forKey: BookkeepingCurrency.storageKey)
        return defaults
    }

    @Test("未登录时只在第一页之前邀请登录一次；已登录时问同步、不再邀请；第一页总是最后一行；云端已有账户时跳过建账户")
    func sequenceFollowsSignInAndCloudAccounts() throws {
        let store = OnboardingStore(defaults: try makeDefaults("sequence"), showsScreenshotDemo: true)

        let signedOut: [OnboardingStep] = [.opening, .privacy, .voiceDemo, .screenshot, .insight, .accounts, .signIn, .plant]
        #expect(store.sequence(isSignedIn: false) == signedOut)
        let signedIn: [OnboardingStep] = [.opening, .privacy, .account, .voiceDemo, .screenshot, .insight, .accounts, .plant]
        #expect(store.sequence(isSignedIn: true) == signedIn)

        store.draft.hasCloudAccounts = true
        #expect(!store.sequence(isSignedIn: true).contains(.accounts))
    }

    @Test("重看引导走完演示、建账户和第一页，跳过账号和登录邀请")
    func replaySkipsAccountAndLanding() throws {
        let store = OnboardingStore(mode: .replay, defaults: try makeDefaults("replay"), showsScreenshotDemo: true)

        let expected: [OnboardingStep] = [.opening, .privacy, .voiceDemo, .screenshot, .insight, .accounts, .plant]
        #expect(store.sequence(isSignedIn: false) == expected)
        #expect(store.sequence(isSignedIn: true) == expected)
    }

    @Test("离线模式（没同意隐私政策）跳过账号和登录邀请，不管是否登录")
    func offlineSkipsAccountAndSignIn() throws {
        let store = OnboardingStore(defaults: try makeDefaults("offline"), showsScreenshotDemo: true)
        store.setOffline(true)

        let expected: [OnboardingStep] = [.opening, .privacy, .voiceDemo, .screenshot, .insight, .accounts, .plant]
        #expect(store.sequence(isSignedIn: false) == expected)
        #expect(store.sequence(isSignedIn: true) == expected)
    }

    @Test("iPad 没有轻点背面：首次引导、重看都不出现截图记账那一行，其余不变")
    func screenshotDemoOnlyOnPhone() throws {
        let store = OnboardingStore(defaults: try makeDefaults("ipad"), showsScreenshotDemo: false)
        let signedOut: [OnboardingStep] = [.opening, .privacy, .voiceDemo, .insight, .accounts, .signIn, .plant]
        #expect(store.sequence(isSignedIn: false) == signedOut)

        let replay = OnboardingStore(mode: .replay, defaults: try makeDefaults("ipad-replay"), showsScreenshotDemo: false)
        #expect(!replay.sequence(isSignedIn: false).contains(.screenshot))
    }

    @Test("截图记账演示的通知和真正截图记账发的同一句：已记 1 笔，后面带账户")
    func screenshotDemoBannerMatchesNotification() {
        let locale = Locale(identifier: "zh-Hans")
        let text = VoiceSessionSummary.text(
            forItems: [OnboardingScreenshotSamples.summaryItem(locale: locale, currencyCode: "CNY")],
            locale: locale
        )

        #expect(text.hasPrefix("已记 1 笔：城市便利店 "))
        #expect(text.hasSuffix("（储蓄卡）"))
    }

    @Test("停在账号这一行时切到离线模式，换到后面第一个没答过的行")
    func offlineMovesAwayFromAccountStep() throws {
        let store = OnboardingStore(defaults: try makeDefaults("offline-account"))
        store.advance(isSignedIn: true)
        store.advance(isSignedIn: true)
        #expect(store.step == .account)

        store.setOffline(true)

        #expect(store.step == .voiceDemo)
    }

    @Test("中途退出后从保存的那一行继续，草稿保留")
    func resumesFromSavedProgress() throws {
        let defaults = try makeDefaults("resume")
        let store = OnboardingStore(defaults: defaults)
        store.advance(isSignedIn: false)
        store.advance(isSignedIn: false)
        store.draft.accounts = [.cash]

        let resumed = OnboardingStore(defaults: defaults)
        #expect(resumed.step == .voiceDemo)
        #expect(resumed.draft.accounts == [.cash])
        #expect(resumed.answered == [.opening, .privacy])
    }

    @Test("旧版本存的进度里有已经去掉的行（启动页面）时解不出来，从开场重来")
    func progressWithRemovedStepRestartsFromOpening() throws {
        let defaults = try makeDefaults("removedStep")
        let json = #"{"step":"startPage","draft":{"accounts":[],"balances":{},"hasAnsweredAccounts":false,"hasCloudAccounts":false},"answered":["opening","privacy"]}"#
        defaults.set(Data(json.utf8), forKey: OnboardingStore.progressKey)

        let store = OnboardingStore(defaults: defaults)

        #expect(store.step == .opening)
        #expect(store.answered.isEmpty)
    }

    @Test("在隐私页登录后往下写到账号那一行问同步，答完接着演示")
    func signInOnPrivacyAsksSyncNext() throws {
        let store = OnboardingStore(defaults: try makeDefaults("privacySignIn"))
        store.advance(isSignedIn: false)
        #expect(store.step == .privacy)

        store.draft.accountOutcome = .signedIn
        store.advance(isSignedIn: true)
        #expect(store.step == .account)

        store.advance(isSignedIn: true)
        #expect(store.step == .voiceDemo)
        #expect(store.answered == [.opening, .privacy, .account])
    }

    @Test("回到前面改完后，直接回到原来写到的那一行")
    func revisionReturnsToFirstUnansweredStep() throws {
        let store = OnboardingStore(defaults: try makeDefaults("revision"))
        while store.step != .plant {
            store.advance(isSignedIn: true)
        }

        store.goBack(to: .insight)
        #expect(store.step == .insight)
        #expect(store.isGoingBack)

        store.advance(isSignedIn: true)
        #expect(store.step == .plant)
    }

    @Test("在登录邀请里登录后跳到账号那一行补问同步（之前没答过这一行），答完直接到第一页")
    func signInRevisitsAccountThenReturnsToFirstPage() throws {
        let store = OnboardingStore(defaults: try makeDefaults("revisit"))
        while store.step != .signIn {
            store.advance(isSignedIn: false)
        }
        #expect(!store.answered.contains(.account))

        store.revisit(.account)
        #expect(store.step == .account)
        #expect(!store.isGoingBack)
        #expect(store.sequence(isSignedIn: true).contains(.account))

        store.advance(isSignedIn: true)
        #expect(store.step == .plant)
    }

    @Test("跳过只标记完成，不写入任何草稿")
    func skipWritesNothing() throws {
        let defaults = try makeDefaults("skip")
        let store = OnboardingStore(defaults: defaults)
        store.draft.accounts = [.cash]

        store.skip()

        #expect(OnboardingStore.isCompleted(in: defaults))
        #expect(defaults.data(forKey: OnboardingStore.progressKey) == nil)
        #expect(defaults.string(forKey: AppStartPage.storageKey) == nil)
    }

    @Test("第一页点按钮时一次写入账户，第一个账户成为默认记账账户；启动页面不写，保持默认")
    func commitWritesEverything() throws {
        let defaults = try makeDefaults("commit")
        let container = try AccountDataContainer.inMemory().modelContainer
        let store = OnboardingStore(defaults: defaults)
        store.draft.accounts = [.wechat, .cash, .huabei]
        store.draft.balances = [
            OnboardingAccountOption.wechat.rawValue: "1050.5",
            OnboardingAccountOption.huabei.rawValue: "2300",
        ]

        try store.commit(container: container, locale: Locale(identifier: "en_US"))

        let repository = LocalAccountRepository(container: container, defaults: LedgerTestDefaults.cny)
        let accounts = try repository.accounts()
        #expect(accounts.count == 3)
        let wechat = try #require(accounts.first { $0.templateID == "virtualAccount.wechat" })
        #expect(wechat.balance == Decimal(string: "1050.5"))
        #expect(accounts.first { $0.typeRawValue == AccountType.cash.rawValue }?.balance == 0)
        #expect(accounts.first { $0.templateID == "creditCard.huabei" }?.balance == 2300)
        #expect(try repository.defaultResolution() == .valid(wechat.id))
        #expect(defaults.string(forKey: AppStartPage.storageKey) == nil)
        #expect(OnboardingStore.isCompleted(in: defaults))
        #expect(defaults.data(forKey: OnboardingStore.progressKey) == nil)
        #expect(store.isCommitted)
    }

    @Test("写入失败时什么都不写，可以再点一次")
    func failedCommitWritesNothing() throws {
        let defaults = try makeDefaults("failedCommit")
        let container = try AccountDataContainer.inMemory().modelContainer
        let store = OnboardingStore(defaults: defaults)
        store.draft.accounts = [.cash, .alipay]
        store.draft.balances = [OnboardingAccountOption.alipay.rawValue: "1.234"]

        #expect(throws: AccountValidationError.invalidAmount) {
            try store.commit(container: container, locale: Locale(identifier: "en_US"))
        }

        #expect(try LocalAccountRepository(container: container, defaults: LedgerTestDefaults.cny).accounts().isEmpty)
        #expect(defaults.string(forKey: AppStartPage.storageKey) == nil)
        #expect(!OnboardingStore.isCompleted(in: defaults))
        #expect(!store.isCommitted)
    }

    @Test("开启同步后云端已有账户时，写入时不再建账户")
    func commitSkipsAccountsWhenCloudHasThem() throws {
        let defaults = try makeDefaults("cloudAccounts")
        let container = try AccountDataContainer.inMemory().modelContainer
        let store = OnboardingStore(defaults: defaults)
        store.draft.syncChoice = .cloud
        store.draft.hasCloudAccounts = true
        store.draft.accounts = [.cash]

        try store.commit(container: container, locale: Locale(identifier: "en_US"))

        #expect(try LocalAccountRepository(container: container, defaults: LedgerTestDefaults.cny).accounts().isEmpty)
        #expect(OnboardingStore.isCompleted(in: defaults))
    }

    @Test("重看引导点按钮时不写入任何数据")
    func replayCommitWritesNothing() throws {
        let defaults = try makeDefaults("replayCommit")
        let container = try AccountDataContainer.inMemory().modelContainer
        let store = OnboardingStore(mode: .replay, defaults: defaults)
        store.draft.accounts = [.cash]

        try store.commit(container: container, locale: Locale(identifier: "en_US"))

        #expect(try LocalAccountRepository(container: container, defaults: LedgerTestDefaults.cny).accounts().isEmpty)
        #expect(!OnboardingStore.isCompleted(in: defaults))
    }

    @Test("余额没填或是合法金额才能继续")
    func validatesBalances() {
        let locale = Locale(identifier: "en_US")
        #expect(OnboardingAccountOption.isValidAmount("", locale: locale))
        #expect(OnboardingAccountOption.isValidAmount("12.5", locale: locale))
        #expect(!OnboardingAccountOption.isValidAmount("1.234", locale: locale))
    }

    @Test("小结写明账本存在哪里，并按回答列出其余各行")
    func summaryListsAnswers() {
        let locale = Locale(identifier: "zh-Hans")
        var draft = OnboardingDraft()
        draft.accountOutcome = .signedIn
        draft.syncChoice = .cloud
        draft.accounts = [.wechat, .cash]
        draft.hasAnsweredAccounts = true

        let items = OnboardingSummary.items(draft: draft, displayName: "小豆", locale: locale)

        let texts: [String] = ["账本：已开启云同步", "芽豆账号：小豆", "账户：微信和现金"]
        #expect(items.map(\.text) == texts)
        let steps: [OnboardingStep] = [.account, .account, .accounts]
        #expect(items.map(\.step) == steps)
    }

    @Test("没登录时小结里「账本只存在本机」点回登录邀请，没有账号那一行")
    func summaryWithoutSignInPointsToInvitation() {
        let locale = Locale(identifier: "zh-Hans")
        var draft = OnboardingDraft()
        draft.hasAnsweredAccounts = true

        let items = OnboardingSummary.items(draft: draft, displayName: nil, locale: locale)

        let texts: [String] = ["账本：只存在本机", "账户：先不建"]
        #expect(items.map(\.text) == texts)
        let steps: [OnboardingStep] = [.signIn, .accounts]
        #expect(items.map(\.step) == steps)
    }

    @Test("草稿选了币种：写入时账户按它建，本机存的值也跟着改")
    func commitCreatesAccountsInDraftCurrency() throws {
        let defaults = try makeDefaults("commitUSD")
        let container = try AccountDataContainer.inMemory().modelContainer
        let store = OnboardingStore(defaults: defaults)
        store.draft.currencyCode = "USD"
        store.draft.accounts = [.cash, .wechat]
        store.draft.balances = [OnboardingAccountOption.wechat.rawValue: "12.5"]

        try store.commit(container: container, locale: Locale(identifier: "en_US"))

        let context = container.makeManualSaveContext()
        let accounts = try context.fetch(FetchDescriptor<Account>())
        #expect(accounts.count == 2)
        #expect(accounts.allSatisfy { $0.currencyCode == "USD" })
        #expect(accounts.first { $0.templateID == "virtualAccount.wechat" }?.balance == Decimal(string: "12.5"))
        #expect(defaults.string(forKey: BookkeepingCurrency.storageKey) == "USD")
        #expect(try BookkeepingCurrency.current(in: context, defaults: defaults) == "USD")
    }

    @Test("草稿选了没有小数的币种：余额带小数时拒绝写入，存的值和账户都不变")
    func commitRejectsDecimalBalanceForZeroDigitCurrency() throws {
        let defaults = try makeDefaults("commitJPYDecimal")
        let container = try AccountDataContainer.inMemory().modelContainer
        let store = OnboardingStore(defaults: defaults)
        store.draft.currencyCode = "JPY"
        store.draft.accounts = [.cash]
        store.draft.balances = [OnboardingAccountOption.cash.rawValue: "100.5"]

        #expect(throws: AccountValidationError.invalidAmount) {
            try store.commit(container: container, locale: Locale(identifier: "en_US"))
        }

        #expect(try container.makeManualSaveContext().fetchCount(FetchDescriptor<Account>()) == 0)
        // 存的值恢复成写入前的样子
        #expect(defaults.string(forKey: BookkeepingCurrency.storageKey) == "CNY")
        #expect(!store.isCommitted)
    }

    @Test("本机已有账户时不写币种：账本币种以已有账户为准")
    func commitKeepsLedgerCurrencyWhenAccountsExist() throws {
        let defaults = try makeDefaults("commitExisting")
        let container = try AccountDataContainer.inMemory().modelContainer
        try LocalAccountRepository(container: container, defaults: defaults).save(
            AccountDraft(id: UUID(), accountType: .cash, name: "已有现金", amountText: "1"),
            locale: Locale(identifier: "en_US")
        )
        let store = OnboardingStore(defaults: defaults)
        store.draft.currencyCode = "USD"
        store.draft.accounts = [.wechat]

        try store.commit(container: container, locale: Locale(identifier: "en_US"))

        let accounts = try container.makeManualSaveContext().fetch(FetchDescriptor<Account>())
        #expect(accounts.count == 2)
        #expect(accounts.allSatisfy { $0.currencyCode == "CNY" })
        #expect(defaults.string(forKey: BookkeepingCurrency.storageKey) == "CNY")
    }

    @Test("云端已有账户时不写币种")
    func commitKeepsStoredCurrencyWhenCloudHasAccounts() throws {
        let defaults = try makeDefaults("commitCloudCurrency")
        let container = try AccountDataContainer.inMemory().modelContainer
        let store = OnboardingStore(defaults: defaults)
        store.draft.syncChoice = .cloud
        store.draft.hasCloudAccounts = true
        store.draft.currencyCode = "USD"

        try store.commit(container: container, locale: Locale(identifier: "en_US"))

        #expect(defaults.string(forKey: BookkeepingCurrency.storageKey) == "CNY")
    }

    @Test("重看引导不写币种")
    func replayCommitDoesNotWriteCurrency() throws {
        let defaults = try makeDefaults("replayCurrency")
        let container = try AccountDataContainer.inMemory().modelContainer
        let store = OnboardingStore(mode: .replay, defaults: defaults)
        store.draft.currencyCode = "USD"
        store.draft.accounts = [.cash]

        try store.commit(container: container, locale: Locale(identifier: "en_US"))

        #expect(try container.makeManualSaveContext().fetchCount(FetchDescriptor<Account>()) == 0)
        #expect(defaults.string(forKey: BookkeepingCurrency.storageKey) == "CNY")
    }

    @Test("旧进度里没有币种字段时能解码，币种为空")
    func oldProgressWithoutCurrencyStillDecodes() throws {
        let json = #"{"step":"accounts","draft":{"accounts":["cash"],"balances":{},"hasAnsweredAccounts":false,"hasCloudAccounts":false},"answered":[]}"#
        let progress = try JSONDecoder().decode(OnboardingProgress.self, from: Data(json.utf8))
        #expect(progress.draft.currencyCode == nil)
        #expect(progress.draft.accounts == [.cash])
    }

    @Test("「要扣多少」的示例：每月约不算试用中的，票据依次是今天扣、已扣章、试用中")
    func subscriptionSamplesMatchSubscriptionPage() throws {
        let locale = Locale(identifier: "zh-Hans")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 10)))

        let samples = OnboardingInsightSamples.subscriptions(locale: locale, calendar: calendar, currencyCode: "CNY", now: now)

        #expect(OnboardingInsightSamples.subscriptionMonthlyTotal == 46)
        #expect(OnboardingInsightSamples.subscriptionYearlyTotal == 552)
        #expect(samples.count == OnboardingInsightSamples.subscriptionCount)
        let titles: [String] = ["视频会员", "云盘", "AI 助手"]
        #expect(samples.map(\.title) == titles)
        let statuses: [SubscriptionTicketVisualStatus] = [
            .dueToday(label: "今天扣"),
            .paidStamp(title: "已扣", dateText: "12.06"),
            .pill(label: "试用中"),
        ]
        #expect(samples.map(\.status) == statuses)
        #expect(samples[0].subtitle.hasPrefix("每月 · "))
        #expect(samples[2].subtitle.hasPrefix("试用至 "))
    }

    @Test("演示的结果提示与语音记账同一套文案")
    func voiceDemoSummaryMatchesVoiceBookkeeping() {
        let locale = Locale(identifier: "zh-Hans")
        let text = VoiceSessionSummary.text(forItems: OnboardingSamples.summaryItems(locale: locale, currencyCode: "CNY"), locale: locale)

        #expect(text.contains("已记 2 笔"))
        #expect(text.contains("已删除"))
    }
}
