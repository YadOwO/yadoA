import AppIntents
import Testing
import UIKit
import UniformTypeIdentifiers
import UserNotifications
@testable import yadoA

@Suite("截图快捷指令交接")
@MainActor
struct ScreenshotBookkeepingTests {
    @Test("无效和过大文件不生成录入请求")
    func invalidInputDoesNotOpenEntry() {
        let router = ScreenshotBookkeepingRouter()
        #expect(throws: ScreenshotBookkeepingError.invalidImage) {
            try router.receive(Data("not an image".utf8))
        }
        #expect(throws: ScreenshotBookkeepingError.invalidImage) {
            try router.receive(Data())
        }
        #expect(throws: ScreenshotBookkeepingError.imageTooLarge) {
            try router.receive(Data(count: 20 * 1_024 * 1_024 + 1))
        }
        #expect(router.request == nil)
    }

    @Test("引导页的教学视频：中文界面（含繁体）打开官网中文页，其他语言打开英文页；路径和网站约定的一致")
    func tutorialURLFollowsAppLanguage() {
        #expect(ScreenshotShortcutSetupView.tutorialURL(locale: Locale(identifier: "zh-Hans")).absoluteString
            == "https://my.yadoapp.top/zh/works/yadoa/screenshot/")
        #expect(ScreenshotShortcutSetupView.tutorialURL(locale: Locale(identifier: "zh-Hant")).absoluteString
            == "https://my.yadoapp.top/zh/works/yadoa/screenshot/")
        #expect(ScreenshotShortcutSetupView.tutorialURL(locale: Locale(identifier: "en")).absoluteString
            == "https://my.yadoapp.top/works/yadoa/screenshot/")
        #expect(ScreenshotShortcutSetupView.tutorialURL(locale: Locale(identifier: "ja")).absoluteString
            == "https://my.yadoapp.top/works/yadoa/screenshot/")
    }

    @Test("重复触发不能覆盖未完成录入，关闭后允许下一张截图")
    func repeatedInvocationPreservesCurrentEntry() throws {
        let router = ScreenshotBookkeepingRouter()
        try router.receive(imageData())
        let firstID = try #require(router.request?.id)
        #expect(throws: ScreenshotBookkeepingError.alreadyEditing) {
            try router.receive(imageData())
        }
        #expect(router.request?.id == firstID)

        router.request = nil
        try router.receive(imageData())
        #expect(router.request?.id != firstID)
    }

    @Test("因为没同意「AI 记账说明」打开的带上同意这一步，普通手动记账的没有")
    func requestCarriesConsentFlowOnlyWhenAsked() throws {
        let router = ScreenshotBookkeepingRouter()
        try router.receive(imageData(), asksAIConsent: true)
        #expect(router.request?.consentFlow != nil)

        router.request = nil
        try router.receive(imageData())
        #expect(router.request?.consentFlow == nil)
    }

    @Test("没登记 App 状态时后台不记账、不碰账本，改为打开 App 手动记")
    func autoBookkeepingWithoutDependenciesNeedsApp() async throws {
        var didOpenContainer = false
        let outcome = try await ScreenshotAutoBookkeeper.record(
            imageData(),
            dependencies: ScreenshotAutoBookkeepingDependencies(),
            mode: .ai
        ) {
            didOpenContainer = true
            return try AccountDataContainer.inMemory()
        }
        #expect(outcome == .needsApp(nil))
        #expect(!didOpenContainer)
    }

    @Test("截图记账是会员功能：不是会员、免费次数也用完时两种识别方式都不记、不碰账本，改为打开会员页", arguments: [ScreenshotRecognitionMode.ai, .onDevice])
    func autoBookkeepingRequiresMembership(mode: ScreenshotRecognitionMode) async throws {
        let dependencies = ScreenshotAutoBookkeepingDependencies()
        dependencies.membership = makeMembershipStore(entitlements: [])
        dependencies.freeTrial = makeFreeTrial(used: ScreenshotFreeTrial.limit)
        var didOpenContainer = false
        let outcome = try await ScreenshotAutoBookkeeper.record(
            imageData(),
            dependencies: dependencies,
            mode: mode,
            openContainer: {
                didOpenContainer = true
                return try AccountDataContainer.inMemory()
            },
            recognizeText: { _ in
                Issue.record("不是会员时不应读截图里的字")
                return nil
            }
        )
        guard case let .needsMembership(message) = outcome else {
            Issue.record("不是会员应改为打开会员页，实际为 \(outcome)")
            return
        }
        #expect(!message.isEmpty)
        #expect(!didOpenContainer)
    }

    @Test("不是会员、还有免费次数：照常放行；这张没记成，不算次数")
    func freeTrialLetsNonMembersThrough() async throws {
        let dependencies = ScreenshotAutoBookkeepingDependencies()
        dependencies.membership = makeMembershipStore(entitlements: [])
        let freeTrial = makeFreeTrial(used: ScreenshotFreeTrial.limit - 1)
        dependencies.freeTrial = freeTrial
        // 过了会员这一关；AI 识别没登记登录状态，接着按「要打开 App」处理
        let outcome = try await ScreenshotAutoBookkeeper.record(
            imageData(),
            dependencies: dependencies,
            mode: .ai
        ) {
            try AccountDataContainer.inMemory()
        }
        #expect(outcome == .needsApp(nil))
        #expect(freeTrial.remaining == 1)
    }

    @Test("免费试用：记成一张才扣一次，提示下面写还剩几次；最后一次说用完了，没记成的原样返回")
    func freeTrialCountsOnlyRecordedScreenshots() {
        let locale = Locale(identifier: "zh-Hans")
        let freeTrial = makeFreeTrial(used: ScreenshotFreeTrial.limit - 2)
        func count(_ outcome: ScreenshotAutoBookkeepingOutcome) -> ScreenshotAutoBookkeepingOutcome {
            ScreenshotAutoBookkeeper.countingFreeTry(outcome, freeTrial: freeTrial, locale: locale)
        }

        for outcome: ScreenshotAutoBookkeepingOutcome in [
            .duplicate("记过了", transactionID: nil), .replied("不是付款记录"), .failed("网络不通"), .needsApp(nil), .skipped
        ] {
            #expect(count(outcome) == outcome)
        }
        #expect(freeTrial.remaining == 2)

        let id = UUID()
        #expect(count(.recorded("已记 1 笔", transactionID: id, isSingleEntry: true))
            == .recorded("已记 1 笔\n还能免费试 1 次", transactionID: id, isSingleEntry: true))
        #expect(count(.recorded("已记 1 笔", transactionID: id, isSingleEntry: true))
            == .recorded("已记 1 笔\n免费次数用完了", transactionID: id, isSingleEntry: true))
        #expect(freeTrial.remaining == 0)
    }

    @Test("免费次数读不出来时不写回去，免得盖掉存着的数字；读得出来以存着的为准")
    func freeTrialKeepsStoredCountWhenUnreadable() {
        var stored = 4
        var isReadable = false
        let freeTrial = ScreenshotFreeTrial(storage: .init(
            load: { isReadable ? stored : nil },
            save: { stored = $0 }
        ))
        freeTrial.consume()
        #expect(stored == 4)
        #expect(freeTrial.usedCount == 1)

        isReadable = true
        freeTrial.consume()
        #expect(stored == 5)
        #expect(freeTrial.remaining == ScreenshotFreeTrial.limit - 5)
    }

    @Test("未登录开通的会员只记在 StoreKit 里：后台没刷新过会员状态也照常放行")
    func autoBookkeepingReadsStoreKitMembershipBeforeBlocking() async throws {
        let productID = "\(Bundle.main.bundleIdentifier ?? "").\(MembershipStore.sku(for: .year))"
        let store = makeMembershipStore(entitlements: [
            AIStoreSubscriptionEntitlement(
                transactionID: 7,
                productID: productID,
                signedTransaction: "jws-7",
                appAccountToken: nil,
                expiresAt: Date().addingTimeInterval(86_400 * 30),
                willAutoRenew: true
            )
        ])
        #expect(store.isMember == false)
        let dependencies = ScreenshotAutoBookkeepingDependencies()
        dependencies.membership = store
        // 过了会员这一关；AI 识别没登记登录状态，接着按「要打开 App」处理
        let outcome = try await ScreenshotAutoBookkeeper.record(
            imageData(),
            dependencies: dependencies,
            mode: .ai
        ) {
            try AccountDataContainer.inMemory()
        }
        #expect(outcome == .needsApp(nil))
        #expect(store.isMember)
    }

    @Test("没有写入时：AI 回复只提示，追问和要建账户改为打开 App，登录过期去登录，失败带原因")
    func autoBookkeepingOutcomeWithoutChanges() {
        let locale = Locale(identifier: "zh-Hans")
        func turn(_ outcome: VoiceSession.Turn.Outcome) -> VoiceSession.Turn {
            var turn = VoiceSession.Turn(userText: "截图", eventStartIndex: 0)
            turn.outcome = outcome
            return turn
        }

        #expect(ScreenshotAutoBookkeeper.outcome(of: turn(.reply("截图里没有付款记录")), locale: locale)
            == .replied("截图里没有付款记录"))

        let askOutcome = ScreenshotAutoBookkeeper.outcome(
            of: turn(.ask(question: "这笔是支出还是收入？", options: [])), locale: locale
        )
        guard case let .needsApp(askReason) = askOutcome else {
            Issue.record("追问应改为打开 App，实际为 \(askOutcome)")
            return
        }
        #expect(askReason?.contains("这笔是支出还是收入？") == true)

        #expect(ScreenshotAutoBookkeeper.outcome(of: turn(.accountRequired("先建一个账户")), locale: locale)
            == .needsApp("先建一个账户"))

        let failedOutcome = ScreenshotAutoBookkeeper.outcome(of: turn(.failed(.insufficientPoints)), locale: locale)
        guard case let .failed(failedReason) = failedOutcome else {
            Issue.record("失败应只提示，实际为 \(failedOutcome)")
            return
        }
        #expect(failedReason.contains(VoiceSessionFailure.insufficientPoints.message(locale: locale)))

        let expiredOutcome = ScreenshotAutoBookkeeper.outcome(of: turn(.failed(.sessionExpired)), locale: locale)
        guard case .needsSignIn = expiredOutcome else {
            Issue.record("登录过期应改为打开登录页，实际为 \(expiredOutcome)")
            return
        }
    }

    @Test("记上后「查看」打开最后一笔新增或修改的流水，只删了流水时不指定流水")
    func recordedOutcomeCarriesViewedTransaction() {
        func change(_ kind: VoiceEntryChange.Kind, _ id: UUID) -> VoiceChange {
            .entry(VoiceEntryChange(
                kind: kind, transactionID: id, transactionDay: 20261220, row: nil, accountName: "微信", label: "咖啡",
                formattedAmount: "¥18.00", inferredFields: [], inverse: .delete(id), highlight: nil
            ))
        }
        let first = UUID()
        let second = UUID()
        let removed = UUID()
        #expect(ScreenshotAutoBookkeeper.viewedTransactionID(
            in: [change(.created, first), change(.updated, second), change(.deleted, removed)]
        ) == second)
        #expect(ScreenshotAutoBookkeeper.viewedTransactionID(in: [change(.deleted, removed)]) == nil)
        #expect(ScreenshotAutoBookkeeper.viewedTransactionID(in: []) == nil)

        var turn = VoiceSession.Turn(userText: "截图", eventStartIndex: 0)
        turn.changes = [change(.created, first)]
        turn.outcome = .reply("记好了")
        guard case let .recorded(_, transactionID, isSingleEntry) = ScreenshotAutoBookkeeper.outcome(
            of: turn, locale: Locale(identifier: "zh-Hans")
        ) else {
            Issue.record("写入了流水应算记上")
            return
        }
        #expect(transactionID == first)
        // 只新记了一笔：用灵动岛提示这一笔
        #expect(isSingleEntry)

        // 还改了别的：发通知横幅，放得下完整的提示
        turn.changes = [change(.created, first), change(.updated, second)]
        guard case let .recorded(_, _, isSingleAfterUpdate) = ScreenshotAutoBookkeeper.outcome(
            of: turn, locale: Locale(identifier: "zh-Hans")
        ) else {
            Issue.record("写入了流水应算记上")
            return
        }
        #expect(!isSingleAfterUpdate)
    }

    @Test("截图通知的提示里每笔带上账户，聊天页的提示不带")
    func recordedMessageIncludesAccount() {
        let id = UUID()
        let change = VoiceChange.entry(VoiceEntryChange(
            kind: .created, transactionID: id, transactionDay: 20261220, row: nil, accountName: "微信", label: "星巴克",
            formattedAmount: "¥25.00", inferredFields: [], inverse: .delete(id), highlight: nil
        ))
        let locale = Locale(identifier: "zh-Hans")
        var turn = VoiceSession.Turn(userText: "截图", eventStartIndex: 0)
        turn.changes = [change]
        turn.outcome = .reply("记好了")
        guard case let .recorded(message, _, _) = ScreenshotAutoBookkeeper.outcome(of: turn, locale: locale) else {
            Issue.record("写入了流水应算记上")
            return
        }
        #expect(message.contains("星巴克 ¥25.00（微信）"))
        #expect(!VoiceSessionSummary.text(for: [change], locale: locale).contains("微信"))
    }

    @Test("写了备注的带上分类，AI 猜的几项写在后面；没写备注、已经用分类称呼的不重复写")
    func recordedMessageIncludesCategoryAndGuess() {
        let locale = Locale(identifier: "zh-Hans")
        func message(label: String, subtitle: String?, hasSingleAccount: Bool = false) -> String {
            let id = UUID()
            let row = HomeOverviewRowPresentation(
                id: id, title: label, symbolName: "cart", formattedAmount: "-¥46.00", subtitle: subtitle,
                accessibilityLabel: ""
            )
            var turn = VoiceSession.Turn(userText: "截图", eventStartIndex: 0)
            turn.changes = [.entry(VoiceEntryChange(
                kind: .created, transactionID: id, transactionDay: 20261220, row: row, accountName: "微信", label: label,
                formattedAmount: "¥46.00", inferredFields: [.account, .category], inverse: .delete(id), highlight: nil
            ))]
            turn.outcome = .reply("记好了")
            let outcome = ScreenshotAutoBookkeeper.outcome(of: turn, locale: locale, hasSingleAccount: hasSingleAccount)
            guard case let .recorded(message, _, _) = outcome else { return "" }
            return message
        }
        #expect(message(label: "兴发商行", subtitle: "购物") == "已记 1 笔：兴发商行 ¥46.00（购物 · 微信）。分类和账户是猜的，点开可以改。")
        #expect(message(label: "购物", subtitle: nil, hasSingleAccount: true) == "已记 1 笔：购物 ¥46.00（微信）。分类是猜的，点开可以改。")
    }

    @Test("一张截图记了几笔：没认准账户、先不关联的写明一句，不说成账户是猜的；还有别的账户是猜的照样说")
    func multipleEntriesNoteUnlinkedAccounts() {
        let locale = Locale(identifier: "zh-Hans")
        func message(_ fields: [[VoiceInferredField]], pendingCount: Int, ledgerLine: String? = nil) -> String {
            var turn = VoiceSession.Turn(userText: "截图", eventStartIndex: 0)
            turn.changes = fields.map { inferred in
                let id = UUID()
                return .entry(VoiceEntryChange(
                    kind: .created, transactionID: id, transactionDay: 20261220, row: nil, accountName: "不关联账户",
                    label: "早餐店", formattedAmount: "¥2.00", inferredFields: inferred, inverse: .delete(id), highlight: nil
                ))
            }
            turn.outcome = .reply("记好了")
            let outcome = ScreenshotAutoBookkeeper.outcome(
                of: turn, locale: locale, pendingCount: pendingCount, ledgerLine: ledgerLine
            )
            guard case let .recorded(message, _, _) = outcome else { return "" }
            return message
        }
        let note = AccountLocalization.string("shortcut.screenshot.auto.accounts_unlinked", locale: locale)
        let unlinked = message([[.account], []], pendingCount: 1)
        #expect(unlinked.hasSuffix("\n" + note))
        #expect(!unlinked.contains("是猜的"))
        #expect(message([[.account], [.account]], pendingCount: 1).contains("账户是猜的"))
        #expect(!message([[], []], pendingCount: 0).contains(note))
        // 翻开着小账本时写明记到了哪本，写在账户那句前面
        let mentioned = message([[.account], []], pendingCount: 1, ledgerLine: "已记到日本旅行")
        #expect(mentioned.hasSuffix("\n已记到日本旅行\n" + note))
    }

    @Test("截图指纹跳过顶部状态栏：只有状态栏不同算同一张，内容不同就不是同一张")
    func fingerprintIgnoresStatusBarOnly() throws {
        let size = CGSize(width: 40, height: 200)
        let base = try #require(ScreenshotFingerprint.make(imageData(size: size)))
        // 顶部 8% 是 16 行，改前 10 行（时间、电量变了）
        let statusBarChanged = ScreenshotFingerprint.make(imageData(size: size) { context in
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 10))
        })
        #expect(statusBarChanged == base)
        // 中间多一块（金额不同）
        let bodyChanged = ScreenshotFingerprint.make(imageData(size: size) { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 10, y: 100, width: 6, height: 6))
        })
        #expect(bodyChanged != nil)
        #expect(bodyChanged != base)
        #expect(ScreenshotFingerprint.make(Data("not an image".utf8)) == nil)
    }

    @Test("同一张截图：正在记时提示稍等，记上后 24 小时内算重复，没记上的可以再试")
    func duplicateGuardLifecycle() throws {
        let suite = "screenshot-duplicate-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let guardian = ScreenshotDuplicateGuard(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let id = UUID()

        #expect(guardian.begin("a", now: now) == .new)
        #expect(guardian.begin("a", now: now) == .inProgress)
        guardian.finish("a", isRecorded: false, transactionID: nil, now: now)
        #expect(guardian.begin("a", now: now) == .new)
        guardian.finish("a", isRecorded: true, transactionID: id, now: now)

        // 存进偏好设置，换一份实例（App 被关掉重开）也记得
        let reopened = ScreenshotDuplicateGuard(defaults: defaults)
        #expect(reopened.begin("a", now: now.addingTimeInterval(60)) == .recorded(transactionID: id))
        #expect(reopened.begin("b", now: now) == .new)
        #expect(reopened.begin("a", now: now.addingTimeInterval(ScreenshotDuplicateGuard.window + 1)) == .new)

        let forgetting = ScreenshotDuplicateGuard(defaults: defaults)
        forgetting.forget("a")
        #expect(forgetting.begin("a", now: now) == .new)
    }

    @Test("记过的截图：流水还在或没有流水时算重复不再记，流水删了就重新记")
    func duplicateOutcomeChecksTransaction() throws {
        let suite = "screenshot-duplicate-outcome-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let guardian = ScreenshotDuplicateGuard(defaults: defaults)
        let container = try AccountDataContainer.inMemory()
        let locale = Locale(identifier: "zh-Hans")

        #expect(guardian.begin("deleted") == .new)
        guardian.finish("deleted", isRecorded: true, transactionID: UUID())
        #expect(ScreenshotAutoBookkeeper.duplicateOutcome(
            "deleted", duplicates: guardian, container: container, locale: locale
        ) == nil)
        #expect(guardian.begin("deleted") == .inProgress)

        #expect(guardian.begin("accountOnly") == .new)
        guardian.finish("accountOnly", isRecorded: true, transactionID: nil)
        let outcome = ScreenshotAutoBookkeeper.duplicateOutcome(
            "accountOnly", duplicates: guardian, container: container, locale: locale
        )
        #expect(outcome == .duplicate(
            AccountLocalization.string("shortcut.screenshot.auto.duplicate", locale: locale),
            transactionID: nil
        ))
    }

    @Test("截图记账的通知：前台也弹横幅不响铃，点了带流水的弹小票、没带的回记账页")
    func resultNotificationRouting() {
        let identifier = ScreenshotResultNotifier.identifierPrefix + "1"
        #expect(AppNotificationDelegate.foregroundPresentation(forIdentifier: identifier) == [.banner, .list])
        let id = UUID()
        #expect(ScreenshotResultNotifier.link(
            forIdentifier: identifier,
            userInfo: [ScreenshotResultNotifier.transactionKey: id.uuidString]
        ) == .entry(id))
        #expect(ScreenshotResultNotifier.link(forIdentifier: identifier, userInfo: [:]) == .home)
        #expect(ScreenshotResultNotifier.link(forIdentifier: "subscription.1", userInfo: [:]) == nil)
    }

    @Test("只有正式授权且横幅开着才算能弹横幅，临时授权只静默送达")
    func notificationBannerAvailability() {
        #expect(SystemPermission.canShowNotificationBanner(status: .authorized, alertSetting: .enabled))
        #expect(!SystemPermission.canShowNotificationBanner(status: .authorized, alertSetting: .disabled))
        #expect(!SystemPermission.canShowNotificationBanner(status: .provisional, alertSetting: .enabled))
        #expect(!SystemPermission.canShowNotificationBanner(status: .denied, alertSetting: .enabled))
        #expect(!SystemPermission.canShowNotificationBanner(status: .notDetermined, alertSetting: .notSupported))
    }

    @Test("大分辨率图片按比例缩小到预览上限")
    func imageIsDownsampled() throws {
        let request = try ScreenshotBookkeepingRequest(data: imageData(size: CGSize(width: 1_500, height: 3_000)))
        #expect(request.image.size.width == 1_024)
        #expect(request.image.size.height == 2_048)
    }

    /// 生成无账单信息的测试图，验证实际解码和参数传递；`overlay` 在蓝底上再画点东西。
    /// 一个没登录、不联网、没有缓存的会员状态；StoreKit 里的有效订阅由参数给。
    /// 只存在内存里的免费次数。
    private func makeFreeTrial(used: Int) -> ScreenshotFreeTrial {
        var stored = used
        return ScreenshotFreeTrial(storage: .init(load: { stored }, save: { stored = $0 }))
    }

    private func makeMembershipStore(entitlements: [AIStoreSubscriptionEntitlement]) -> MembershipStore {
        let storeKit = FakeMembershipStoreKit()
        storeKit.entitlements = entitlements
        return MembershipStore(
            api: FakeMembershipAPI(page: AIMembershipPage(isEnabled: false, appAccountToken: nil, plans: [], monthlyPoints: 300, membership: nil)),
            storeKit: storeKit,
            deliver: { _ in .deferred(nil) },
            currentUserID: { nil },
            isNetworkAllowed: { false },
            defaults: UserDefaults(suiteName: "screenshot-membership-\(UUID().uuidString)")!
        )
    }

    private func imageData(
        size: CGSize = CGSize(width: 40, height: 80),
        overlay: (UIGraphicsImageRendererContext) -> Void = { _ in }
    ) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            overlay(context)
        }
    }
}
