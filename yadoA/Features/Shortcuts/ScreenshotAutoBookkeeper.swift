import Foundation
import SwiftData

/// 后台截图记账要用的 App 级状态。
///
/// 快捷指令在后台拉起 App 时不会挂界面，环境里的 store 拿不到；这些 store 在 `yadoAApp.init` 里建好后登记到这里，
/// 截图记账从这里取，和界面用的是同一份（同一个登录账号、同一份点数余额）。没登记时（单元测试、预览）按「要打开 App」处理。
final class ScreenshotAutoBookkeepingDependencies {
    /// App 进程里唯一的一份。
    static let shared = ScreenshotAutoBookkeepingDependencies()

    /// 登录状态，提供 AI 服务的凭证。
    var authStore: AuthStore?

    /// AI 点数：是否同意了「AI 记账说明」、用哪个模型档位、回报扣点后的余额。
    var aiPoints: AIPointsStore?

    /// 赞踩和「帮忙改进 AI」：截图记的只看用户有没有自己改掉、改了哪几项，不留截图。
    var aiFeedback: AIFeedbackStore?

    /// 会员状态：截图记账是会员功能，每次记之前先看是不是会员；AI 新建订阅、周期记账时还据此判断免费版上限。
    var membership: MembershipStore?

    /// 隐私政策同意状态；中国大陆地区同意之前不联网。
    var privacyAgreement: PrivacyAgreementStore?

    /// 登记 App 级状态。
    ///
    /// - Parameters:
    ///   - authStore: 登录状态。
    ///   - aiPoints: AI 点数。
    ///   - aiFeedback: 赞踩和「帮忙改进 AI」。
    ///   - membership: 会员状态。
    ///   - privacyAgreement: 隐私政策同意状态。
    func register(
        authStore: AuthStore,
        aiPoints: AIPointsStore,
        aiFeedback: AIFeedbackStore,
        membership: MembershipStore,
        privacyAgreement: PrivacyAgreementStore
    ) {
        self.authStore = authStore
        self.aiPoints = aiPoints
        self.aiFeedback = aiFeedback
        self.membership = membership
        self.privacyAgreement = privacyAgreement
    }
}

/// 后台截图记账一次的结果，快捷指令据此弹提示或打开 App。
enum ScreenshotAutoBookkeepingOutcome: Equatable {
    /// 记上了；附带「已记 1 笔：星巴克 ¥25.00」这样的提示，和「查看」要弹小票的流水（只改了账户、订阅等时为 nil）。
    ///
    /// `isSingleEntry`：这次只新记了一笔、别的什么都没动；灵动岛提示（暂时不用）只在这时显示这一笔，
    /// 记了几笔或还改了别的时发通知横幅，完整的提示文字放得下。
    case recorded(String, transactionID: UUID?, isSingleEntry: Bool)

    /// 这张截图 24 小时内记过了（或正在记），这次不再记、不扣点；附带提示，和「查看」要弹小票的流水。
    case duplicate(String, transactionID: UUID?)

    /// 没有记，AI 说明了原因（例如截图里不是付款记录）。
    case replied(String)

    /// 没有记上，附带原因（点数不足、网络不通等）；打开 App 也解决不了，只提示。
    case failed(String)

    /// 后台记不了，要打开 App 用截图手动记；附带给用户的说明，为 nil 时不说明直接打开。
    case needsApp(String?)

    /// 没登录或登录失效，要打开 App 去登录；附带给用户的说明。这张截图不记，登录后再截一次。
    case needsSignIn(String)

    /// 不是会员：截图记账是会员功能，要打开 App 的会员页；附带给用户的说明。这张截图不记，开通后再截一次。
    case needsMembership(String)
}

/// 后台截图记账：按用户选的识别方式读出金额、商家并记上一笔，不打开 App。
///
/// 截图记账是会员功能，两种识别方式都要会员：不是会员时先返回 `needsMembership`，什么都不读、不扣点。
///
/// 选了「本机识别」时用系统文字识别加固定规则（`ScreenshotLocalBookkeeper`），不联网、不扣点、不用登录，
/// 没认出来或对不上账户时打开 App 手动记。下面说的是「AI 识别」：
///
/// 和聊天页发图走同一套会话、同一套计费（扣 AI 点数）；每次新开一个会话，记完就丢，
/// 这一轮照常写进 AI 对话记录，用户在聊天记录里能看到，点开记下的流水可以修改或删除
/// （历史记录里没有撤销按钮，撤销只在当场进行的那一轮上有）。
/// 没同意「AI 记账说明」、不允许联网，或者 AI 拿不准要追问时，返回 `needsApp`，由快捷指令打开 App 手动记；
/// 没登录时返回 `needsSignIn`，由快捷指令打开 App 的登录页。
enum ScreenshotAutoBookkeeper {
    /// 把一张截图记成流水。
    ///
    /// - Parameters:
    ///   - imageData: 快捷指令传来的原始图片。
    ///   - dependencies: App 级状态；为空时取 App 登记的那一份。
    ///   - duplicates: 记过的截图；为空时取 App 共用的那一份。
    ///   - mode: 识别方式；为空时现读用户选的。
    ///   - openContainer: 打开账本容器的动作；默认取 App 共用的生产容器，测试可注入。
    ///   - recognizeText: 本机识别读文字的动作；默认用系统文字识别，测试可注入。
    /// - Returns: 这次的结果。
    static func record(
        _ imageData: Data,
        dependencies: ScreenshotAutoBookkeepingDependencies? = nil,
        duplicates: ScreenshotDuplicateGuard? = nil,
        mode: ScreenshotRecognitionMode? = nil,
        openContainer: () async throws -> AccountDataContainer = { try await SharedProductionDataContainer.open() },
        recognizeText: (Data) async -> [ScreenshotTextLine]? = { await ScreenshotTextRecognizer.recognize($0) }
    ) async -> ScreenshotAutoBookkeepingOutcome {
        // 默认值放到函数体里取：写成参数默认值时，主线程上的共享对象会在调用方的上下文里求值
        let dependencies = dependencies ?? .shared
        let duplicates = duplicates ?? .shared
        let mode = mode ?? .current()
        let locale = appLocale()
        func text(_ key: String) -> String { AccountLocalization.string(key, locale: locale) }

        // 会员功能：不是会员就不记。没登记会员状态时（单元测试、预览）不拦
        if let membership = dependencies.membership, await !membership.refreshEntitlementsIfNeeded() {
            return .needsMembership(text("shortcut.screenshot.auto.membership"))
        }

        if mode == .onDevice {
            return await recordOnDevice(
                imageData,
                dependencies: dependencies,
                duplicates: duplicates,
                openContainer: openContainer,
                recognizeText: recognizeText,
                locale: locale
            )
        }

        guard let authStore = dependencies.authStore,
              let aiPoints = dependencies.aiPoints,
              let privacyAgreement = dependencies.privacyAgreement
        else { return .needsApp(nil) }
        guard privacyAgreement.allowsNetwork else { return .needsApp(text("shortcut.screenshot.auto.offline")) }
        // 未登录的免费试用先不放进后台：试用次数和地区要在界面里引导，这里直接让用户打开 App
        guard authStore.isAuthenticated else { return .needsSignIn(text("shortcut.screenshot.auto.sign_in")) }
        guard aiPoints.isAIProcessingConsented else { return .needsApp(text("shortcut.screenshot.auto.consent")) }

        // 和聊天页发图一样压缩成 JPEG，存到本机，AI 对话记录里据此显示这张图
        guard let jpeg = await AIChatImageProcessor.compressedJPEGs(from: [imageData]).first ?? nil else {
            return .failed(text("shortcut.screenshot.error.invalid"))
        }
        let container: AccountDataContainer
        do {
            container = try await openContainer()
        } catch {
            return .failed(text("shortcut.screenshot.auto.ledger_unavailable"))
        }
        // 同一张截图记过就不再发给 AI：不扣点，提示里照样能「查看」那一笔
        let fingerprint = ScreenshotFingerprint.make(imageData)
        if let fingerprint, let duplicate = duplicateOutcome(
            fingerprint, duplicates: duplicates, container: container, locale: locale
        ) {
            return duplicate
        }
        let fileName: String
        do {
            fileName = try AIChatImageStore.production.save(jpeg)
        } catch {
            if let fingerprint { duplicates.finish(fingerprint, isRecorded: false, transactionID: nil) }
            return .failed(text("shortcut.screenshot.error.invalid"))
        }

        let api = VoiceSessionAPI(
            pointsReporter: { aiPoints.balanceReporter() }
        ) {
            try await authStore.accessTokenForAIService()
        }
        let session = VoiceSession(
            container: container.modelContainer,
            api: api,
            modelTier: { aiPoints.requestTier(for: $0) },
            isMember: { dependencies.membership?.isMember ?? true },
            locale: locale,
            history: AIChatHistoryStore(container: container.modelContainer)
        )
        session.observeFeedback(with: dependencies.aiFeedback, container: container.modelContainer)
        await session.send(
            text("shortcut.screenshot.auto.prompt"),
            images: [VoiceImageUpload(fileName: fileName, data: jpeg)],
            scope: .quickVoice,
            source: .screenshot
        )
        guard let turn = session.latestTurn else {
            if let fingerprint { duplicates.finish(fingerprint, isRecorded: false, transactionID: nil) }
            return .failed(failedText(VoiceSessionFailure.serviceUnavailable.message(locale: locale), locale: locale))
        }
        if turn.outcome == .failed(.membershipRequired) {
            // 会员专属的模型用不了：下一张截图换回别的模型
            aiPoints.noteMembersOnlyRefused()
        }
        let result = outcome(of: turn, locale: locale)
        if let fingerprint {
            duplicates.finish(
                fingerprint,
                isRecorded: !turn.changes.isEmpty,
                transactionID: viewedTransactionID(in: turn.changes)
            )
        }
        if !turn.changes.isEmpty {
            publishWidgetSnapshot(
                container: container,
                locale: locale,
                isVoiceAvailable: privacyAgreement.allowsNetwork
            )
        }
        return result
    }

    /// 本机识别：读文字、按规则记一笔。不需要登录、联网和「AI 记账说明」，也不扣点。
    ///
    /// 没认出付款信息、对不上账户时打开 App 手动记，截图放在表单上方；同一张截图照样只记一次。
    private static func recordOnDevice(
        _ imageData: Data,
        dependencies: ScreenshotAutoBookkeepingDependencies,
        duplicates: ScreenshotDuplicateGuard,
        openContainer: () async throws -> AccountDataContainer,
        recognizeText: (Data) async -> [ScreenshotTextLine]?,
        locale: Locale
    ) async -> ScreenshotAutoBookkeepingOutcome {
        func text(_ key: String) -> String { AccountLocalization.string(key, locale: locale) }
        let container: AccountDataContainer
        do {
            container = try await openContainer()
        } catch {
            return .failed(text("shortcut.screenshot.auto.ledger_unavailable"))
        }
        let fingerprint = ScreenshotFingerprint.make(imageData)
        if let fingerprint, let duplicate = duplicateOutcome(
            fingerprint, duplicates: duplicates, container: container, locale: locale
        ) {
            return duplicate
        }
        func finish(_ change: VoiceEntryChange?) {
            guard let fingerprint else { return }
            duplicates.finish(fingerprint, isRecorded: change != nil, transactionID: change?.transactionID)
        }

        guard let lines = await recognizeText(imageData) else {
            finish(nil)
            return .failed(text("shortcut.screenshot.error.invalid"))
        }
        switch ScreenshotLocalBookkeeper.record(lines: lines, container: container.modelContainer, locale: locale) {
        case let .recorded(change):
            finish(change)
            publishWidgetSnapshot(
                container: container,
                locale: locale,
                isVoiceAvailable: dependencies.privacyAgreement?.allowsNetwork ?? false
            )
            return .recorded(
                VoiceSessionSummary.text(for: [.entry(change)], locale: locale, includesAccount: true),
                transactionID: change.transactionID,
                isSingleEntry: true
            )
        case .unrecognized:
            finish(nil)
            return .needsApp(text("shortcut.screenshot.local.unrecognized"))
        case .noAccount:
            finish(nil)
            return .needsApp(text("shortcut.screenshot.local.no_account"))
        case .exchangeRateUnavailable:
            finish(nil)
            return .needsApp(text("shortcut.screenshot.local.no_rate"))
        case .failed:
            finish(nil)
            return .failed(failedText(text("shortcut.screenshot.auto.ledger_unavailable"), locale: locale))
        }
    }

    /// 后台记上流水后马上重写小组件摘要。
    ///
    /// 快捷指令在后台拉起 App 时不挂 `ContentView`，监听保存的 `widgetSnapshotPublishing()` 不会运行，
    /// 所以这里直接发布；设置的取法和根视图（`WidgetSnapshotPublishing`、`LedgerCurrencyModifier`、
    /// `AppDisplayPreferencesModifier`）一致。测试和 UI 测试里 `WidgetSnapshotPublisher.isEnabled` 为假，自动不发。
    /// - Parameters:
    ///   - container: 账本容器。
    ///   - locale: App 的界面语言（未套模拟地区）。
    ///   - isVoiceAvailable: 能不能用语音记账，即是否允许联网。
    private static func publishWidgetSnapshot(
        container: AccountDataContainer,
        locale: Locale,
        isVoiceAvailable: Bool
    ) {
        let regionOverride = AppRegion.effectiveOverride(
            stored: UserDefaults.standard.string(forKey: AppRegion.overrideStorageKey)
        )
        var descriptor = FetchDescriptor<Account>(sortBy: [SortDescriptor(\.createdAt)])
        descriptor.fetchLimit = 1
        let earliestAccount = (try? ModelContext(container.modelContainer).fetch(descriptor))?.first
        let currencyCode = BookkeepingCurrency.resolve(
            earliestAccountCode: earliestAccount?.currencyCode,
            storedCode: UserDefaults.standard.string(forKey: BookkeepingCurrency.storageKey),
            locale: AppRegion.applying(to: .current, overrideCode: regionOverride)
        )
        let settings = WidgetSnapshotSettings(
            localeIdentifier: AppRegion.applying(to: locale, overrideCode: regionOverride).identifier,
            currencyCode: currencyCode,
            isVoiceAvailable: isVoiceAvailable
        )
        WidgetSnapshotPublisher.shared.publish(container: container.modelContainer, settings: settings)
    }

    /// 把这一轮的结果换成给快捷指令的结果。
    ///
    /// 只要写进了流水就算记上（哪怕 AI 后面还想追问，记上的那笔也在），提示里列出记了什么；
    /// 什么都没写、AI 要追问的，打开 App 手动记；登录失效（要重新登录、登录已过期）的，打开 App 去登录。
    /// - Parameters:
    ///   - turn: 截图这一轮。
    ///   - locale: 文案语言。
    /// - Returns: 给快捷指令的结果。
    static func outcome(of turn: VoiceSession.Turn, locale: Locale) -> ScreenshotAutoBookkeepingOutcome {
        if !turn.changes.isEmpty {
            return .recorded(
                VoiceSessionSummary.text(for: turn.changes, locale: locale, includesAccount: true),
                transactionID: viewedTransactionID(in: turn.changes),
                isSingleEntry: turn.changes.count == 1 && turn.changes.first?.entryChange?.kind == .created
            )
        }
        switch turn.outcome {
        case let .reply(reply):
            return .replied(reply)
        case let .ask(question, _):
            let format = AccountLocalization.string("shortcut.screenshot.auto.ask", locale: locale)
            return .needsApp(String(format: format, locale: locale, question))
        case let .accountRequired(reply):
            return .needsApp(reply)
        case .failed(.signInRequired), .failed(.sessionExpired):
            // 凭证失效后已退出登录，和没登录一样打开登录页
            return .needsSignIn(AccountLocalization.string("shortcut.screenshot.auto.sign_in", locale: locale))
        case let .failed(failure):
            return .failed(failedText(failure.message(locale: locale), locale: locale))
        case .processing:
            return .failed(failedText(VoiceSessionFailure.serviceUnavailable.message(locale: locale), locale: locale))
        }
    }

    /// 这张截图记过或正在记时的结果；没记过时为 nil，并已标成「正在记」，记完要调用 `finish`。
    ///
    /// 记过的那笔流水已经删了的，当作新截图重新记。
    /// - Parameters:
    ///   - fingerprint: 截图指纹。
    ///   - duplicates: 记过的截图。
    ///   - container: 账本容器，用来看那笔流水还在不在。
    ///   - locale: 文案语言。
    /// - Returns: 重复时给快捷指令的结果。
    static func duplicateOutcome(
        _ fingerprint: String,
        duplicates: ScreenshotDuplicateGuard,
        container: AccountDataContainer,
        locale: Locale
    ) -> ScreenshotAutoBookkeepingOutcome? {
        switch duplicates.begin(fingerprint) {
        case .new:
            return nil
        case .inProgress:
            return .duplicate(
                AccountLocalization.string("shortcut.screenshot.auto.duplicate_in_progress", locale: locale),
                transactionID: nil
            )
        case let .recorded(transactionID):
            if let transactionID, !transactionExists(transactionID, in: container) {
                duplicates.forget(fingerprint)
                return duplicateOutcome(fingerprint, duplicates: duplicates, container: container, locale: locale)
            }
            return .duplicate(
                AccountLocalization.string("shortcut.screenshot.auto.duplicate", locale: locale),
                transactionID: transactionID
            )
        }
    }

    /// 那笔流水还在不在；读不出来时当作还在，宁可提示重复也不重复记。
    private static func transactionExists(_ id: UUID, in container: AccountDataContainer) -> Bool {
        do {
            return try ModelContext(container.modelContainer).transaction(id: id) != nil
        } catch {
            return true
        }
    }

    /// 「查看」要弹小票的流水：这一轮最后一笔新增或修改的流水；没有（只改了账户、订阅，或只删了流水）时为 nil。
    ///
    /// - Parameter changes: 这一轮写入的改动，按执行顺序。
    /// - Returns: 流水 UUID。
    static func viewedTransactionID(in changes: [VoiceChange]) -> UUID? {
        changes.compactMap(\.entryChange).last { $0.kind != .deleted }?.transactionID
    }

    /// 「没有记上。」加上原因。
    private static func failedText(_ reason: String, locale: Locale) -> String {
        String(format: AccountLocalization.string("shortcut.screenshot.auto.failed", locale: locale), locale: locale, reason)
    }

    /// App 内选的界面语言；后台没有界面环境，和应用锁的验证说明一样现读偏好。
    static func appLocale() -> Locale {
        let language = UserDefaults.standard.string(forKey: AppLanguage.storageKey)
            .flatMap(AppLanguage.init(rawValue:)) ?? .system
        return language.resolvedLocale(systemLocale: .current)
    }
}
