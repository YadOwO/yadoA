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

    /// 不是会员的免费试用次数；没登记时按没有免费次数处理。
    var freeTrial: ScreenshotFreeTrial?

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
        freeTrial = .shared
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

    /// 没同意「AI 记账说明」，要打开 App 弹出说明；附带给用户的说明。同意后接着记这张截图，不同意就手动记。
    case needsConsent(String)

    /// 没登录或登录失效，要打开 App 去登录；附带给用户的说明。这张截图不记，登录后再截一次。
    case needsSignIn(String)

    /// 不是会员、免费次数也用完了（`ScreenshotFreeTrial`）：要打开 App 的会员页；附带给用户的说明。这张截图不记，开通后再截一次。
    case needsMembership(String)

    /// 弹窗问怎么记时用户选了「不记了」，什么都不用再提示。
    case skipped
}

/// 后台截图记账：按用户选的识别方式读出金额、商家并记上一笔，不打开 App。
///
/// 截图记账是会员功能，两种识别方式都要会员；不是会员的每台设备能先免费记成 10 张（`ScreenshotFreeTrial`），提示里写还剩几次。
/// 免费次数用完后返回 `needsMembership`，什么都不读、不扣点。
///
/// 选了「本机识别」时用系统文字识别加固定规则（`ScreenshotLocalBookkeeper`），不联网、不扣点、不用登录，
/// 没认出来或对不上账户时问用户，问不了就打开 App 手动记。下面说的是「AI 识别」：
///
/// 和聊天页发图走同一套会话、同一套计费（扣 AI 点数）；每次新开一个会话，记完就丢，
/// 这一轮照常写进 AI 对话记录，用户在聊天记录里能看到，点开记下的流水可以修改或删除
/// （历史记录里没有撤销按钮，撤销只在当场进行的那一轮上有）。
/// 不允许联网，或者 AI 拿不准要追问又问不了用户时，返回 `needsApp`，由快捷指令打开 App 手动记；
/// 没同意「AI 记账说明」时返回 `needsConsent`，由快捷指令打开 App 弹出说明，同意了接着记这一张（`ScreenshotConsentFlow`）；
/// 没登录时返回 `needsSignIn`，由快捷指令打开 App 的登录页。
///
/// 不管「拿不准时交给 AI」开没开，都先在本机按规则读，样样有依据的直接记，图不发出去。拿不准的：
/// - 开着（`ScreenshotRecognitionMode.ai`）：交给 AI。页面读懂了的，认准的几项定死，AI 只补剩下的（`ScreenshotKnownFields`），
///   AI 没帮上忙时改为问用户；页面没读懂的，由 AI 整张看。
/// - 关着（`.onDevice`）：弹窗问用户，图不出手机。
///
/// 带了 `ScreenshotAsker` 时，拿不准的弹窗问，只问缺的那一项。开着和关着问多少不一样：
/// - 交给 AI 的先替用户决定、记完告诉用户，只有不问就会记错或记不了才弹：收支没看准、要不要新建 AI 建议的分类、没认出付款信息。
///   账户、分类拿不准时 AI 挑最可能的，在提示里写明哪几项是猜的。
/// - 不交给 AI 时，本机只会按规则对、不会猜，拿不准就问，但答过的记下来，收进「记住的习惯」（`BookkeepingHabitStore`），一样的不再问：
///   收支没看准、分类落到「其他」、付款方式没对准账户、没认出付款信息。截图没写付款方式的记到默认账户，只在提示里说明。
///
/// 开着关着都会问的一件事：说不准从哪个账户付的（`ScreenshotPendingAccount`），这笔先记在「不关联账户」，不悄悄记到现金：
/// - 截图里的卡或钱包账本里还没有：问要不要添加、记到已有的账户，还是就不关联；每种付款方式选一次就记住。
/// - 认不出是哪个 App，又只剩现金可记：开着时先问 AI，AI 也认不出再问记到哪个账户。
///
/// 用户定过的习惯一定生效：AI 记的也在写进账本前由 App 盖上去（`ScreenshotAIEntryRules`）。
///
/// 收支、分类、账户都是先记上再问，按回答改；用户关掉弹窗，这笔也还在。对不上账户又没有默认账户时才先问再记。
/// 一张截图记了几笔时不问，免得连弹好几次，没认准账户的照样不关联账户，写在提示里。没认出付款信息时让用户选自己填金额、打开 App 手动记，或不记；
/// 本机识别时还能选交给 AI，点数用在明处。
///
/// 还没记上时弹窗弹不出来（`ScreenshotAskerError.notShown`），一律改为打开 App 手动记，不会没有下文。
enum ScreenshotAutoBookkeeper {
    /// 把一张截图记成流水。
    ///
    /// - Parameters:
    ///   - imageData: 快捷指令传来的原始图片。
    ///   - dependencies: App 级状态；为空时取 App 登记的那一份。
    ///   - duplicates: 记过的截图；为空时取 App 共用的那一份。
    ///   - mode: 识别方式；为空时现读用户选的。
    ///   - asker: 缺信息时怎么问用户；为空时不问，改为打开 App 手动记。
    ///   - habits: 「记住的习惯」；为空时取 App 共用的那一份。
    ///   - ledger: 记到哪本；为空时取现在翻开的那本，处理期间翻页不影响。那本已经不在时记到日常。
    ///   - openContainer: 打开账本容器的动作；默认取 App 共用的生产容器，测试可注入。
    ///   - recognizeText: 本机识别读文字的动作；默认用系统文字识别，测试可注入。
    /// - Returns: 这次的结果。
    /// - Throws: 还没记上、正在问用户时弹窗被关掉，抛出系统给的错误；这张截图没有记。
    static func record(
        _ imageData: Data,
        dependencies: ScreenshotAutoBookkeepingDependencies? = nil,
        duplicates: ScreenshotDuplicateGuard? = nil,
        mode: ScreenshotRecognitionMode? = nil,
        asker: ScreenshotAsker? = nil,
        habits: BookkeepingHabitStore? = nil,
        ledger: VoiceLedgerTarget? = nil,
        openContainer: () async throws -> AccountDataContainer = { try await SharedProductionDataContainer.open() },
        recognizeText: @escaping (Data) async -> [ScreenshotTextLine]? = { await ScreenshotTextRecognizer.recognize($0) }
    ) async throws -> ScreenshotAutoBookkeepingOutcome {
        // 上次取到的识别规则从这张起用
        ScreenshotRulesStore.reload()
        // 默认值放到函数体里取：写成参数默认值时，主线程上的共享对象会在调用方的上下文里求值
        let dependencies = dependencies ?? .shared
        let duplicates = duplicates ?? .shared
        let mode = mode ?? .current()
        let habits = habits ?? .shared
        let ledger = ledger ?? SmallLedgerShelf.shared.recordingTarget
        let locale = appLocale()
        func text(_ key: String) -> String { AccountLocalization.string(key, locale: locale) }

        // 会员功能：不是会员的先用免费次数，用完了就不记。没登记会员状态时（单元测试、预览）不拦
        if let membership = dependencies.membership, await !membership.refreshEntitlementsIfNeeded() {
            dependencies.freeTrial?.refresh()
            guard let freeTrial = dependencies.freeTrial, freeTrial.remaining > 0 else {
                return .needsMembership(text("shortcut.screenshot.auto.membership"))
            }
            let outcome = try await recordAllowed(
                imageData,
                dependencies: dependencies,
                duplicates: duplicates,
                mode: mode,
                asker: asker,
                habits: habits,
                ledger: ledger,
                openContainer: openContainer,
                recognizeText: recognizeText,
                locale: locale
            )
            return countingFreeTry(outcome, freeTrial: freeTrial, locale: locale)
        }
        return try await recordAllowed(
            imageData,
            dependencies: dependencies,
            duplicates: duplicates,
            mode: mode,
            asker: asker,
            habits: habits,
            ledger: ledger,
            openContainer: openContainer,
            recognizeText: recognizeText,
            locale: locale
        )
    }

    /// 免费试用的一张记完后：记成了才用掉一次，并在提示下面加一行还剩几次；没记成的原样返回，不算次数。
    ///
    /// - Parameters:
    ///   - outcome: 这次的结果。
    ///   - freeTrial: 免费次数。
    ///   - locale: App 里选的语言。
    /// - Returns: 带上剩余次数的结果。
    static func countingFreeTry(
        _ outcome: ScreenshotAutoBookkeepingOutcome,
        freeTrial: ScreenshotFreeTrial,
        locale: Locale
    ) -> ScreenshotAutoBookkeepingOutcome {
        guard case let .recorded(message, transactionID, isSingleEntry) = outcome else { return outcome }
        freeTrial.consume()
        let left = freeTrial.remaining
        let line = left > 0
            ? AccountLocalization.formatted(
                "shortcut.screenshot.auto.trial.left",
                value: left.formatted(.number.locale(locale)),
                locale: locale
            )
            : AccountLocalization.string("shortcut.screenshot.auto.trial.last", locale: locale)
        return .recorded(message + "\n" + line, transactionID: transactionID, isSingleEntry: isSingleEntry)
    }

    /// 会员，或还有免费次数时，按识别方式记这张截图；参数和 `record` 一样，默认值已经补齐。
    private static func recordAllowed(
        _ imageData: Data,
        dependencies: ScreenshotAutoBookkeepingDependencies,
        duplicates: ScreenshotDuplicateGuard,
        mode: ScreenshotRecognitionMode,
        asker: ScreenshotAsker?,
        habits: BookkeepingHabitStore,
        ledger: VoiceLedgerTarget,
        openContainer: () async throws -> AccountDataContainer,
        recognizeText: @escaping (Data) async -> [ScreenshotTextLine]?,
        locale: Locale,
        triesOnDeviceFirst: Bool = true
    ) async throws -> ScreenshotAutoBookkeepingOutcome {
        func text(_ key: String) -> String { AccountLocalization.string(key, locale: locale) }

        if mode == .onDevice {
            return try await recordOnDevice(
                imageData,
                dependencies: dependencies,
                duplicates: duplicates,
                asker: asker,
                habits: habits,
                ledger: ledger,
                openContainer: openContainer,
                recognizeText: recognizeText,
                locale: locale
            )
        }

        /// 开发版提示里写的：交给了 AI，本机拿不准的是哪一项
        var aiTag = "AI"
        /// 页面读懂了、只是个别项拿不准时，本机读出的内容。
        var reading: LocalReading?
        if triesOnDeviceFirst {
            switch await recordIfCertain(
                imageData,
                dependencies: dependencies,
                duplicates: duplicates,
                asker: asker,
                habits: habits,
                ledger: ledger,
                openContainer: openContainer,
                recognizeText: recognizeText,
                locale: locale
            ) {
            case let .settled(outcome): return outcome
            case let .needsAI(doubt, understood, seen):
                reading = understood
                // 有「+」的是 AI 只补这一项，没有的是整张交给 AI
                aiTag = understood == nil ? "AI: \(doubt.rawValue)" : "on-device + AI: \(doubt.rawValue)"
                if let seen { aiTag += " · \(seen)" }
            }
        }

        guard let authStore = dependencies.authStore,
              let aiPoints = dependencies.aiPoints,
              let privacyAgreement = dependencies.privacyAgreement
        else { return .needsApp(nil) }
        guard privacyAgreement.allowsNetwork else { return .needsApp(text("shortcut.screenshot.auto.offline")) }
        // 未登录的免费试用先不放进后台：试用次数和地区要在界面里引导，这里直接让用户打开 App
        guard authStore.isAuthenticated else { return .needsSignIn(text("shortcut.screenshot.auto.sign_in")) }
        guard aiPoints.isAIProcessingConsented else { return .needsConsent(text("shortcut.screenshot.auto.consent")) }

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
        let job = Job(
            imageData: imageData,
            dependencies: dependencies,
            duplicates: duplicates,
            container: container,
            locale: locale,
            asker: asker,
            habits: habits,
            ledger: ledger,
            recognizeText: recognizeText
        )
        // 同一张截图记过就不再发给 AI：不扣点，提示里照样能「查看」那一笔
        if let duplicate = job.duplicateOutcome() { return duplicate }
        let fileName: String
        do {
            fileName = try AIChatImageStore.production.save(jpeg, isScreenshot: true)
        } catch {
            job.finish(isRecorded: false)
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
            // 截图记账用什么模型由服务端定，不带用户在 AI 点数页选的
            modelTier: { _ in nil },
            isMember: { dependencies.membership?.isMember ?? true },
            locale: locale,
            history: AIChatHistoryStore(container: container.modelContainer),
            habits: habits
        )
        session.observeFeedback(with: dependencies.aiFeedback, container: container.modelContainer)
        /// 先记在「不关联账户」的几笔，记上以后要问用户。
        var pendings: [ScreenshotPendingAccount] = []
        // 发给模型的是服务端自己的默认说明；这里带的一份只给还不认识 `screenshot` 的旧服务端用
        await session.send(
            text("shortcut.screenshot.auto.prompt"),
            images: [VoiceImageUpload(fileName: fileName, data: jpeg)],
            scope: .quickVoice,
            source: .screenshot,
            screenshot: VoiceScreenshotRequest(),
            knownFields: reading?.known,
            adjustingCalls: { calls in
                let adjustment = ScreenshotAIEntryRules.adjust(
                    calls, known: reading?.known, wallet: reading?.wallet,
                    container: container.modelContainer, locale: locale, habits: habits
                )
                pendings += adjustment.pendings
                return adjustment
            },
            ledger: ledger
        )
        guard let turn = session.latestTurn else {
            job.finish(isRecorded: false)
            return .failed(failedText(VoiceSessionFailure.serviceUnavailable.message(locale: locale), locale: locale))
        }
        // 问用户之前先收尾：弹窗开着时 App 被系统收走，也不会一直算「正在记」
        job.finish(isRecorded: !turn.changes.isEmpty, transactionID: viewedTransactionID(in: turn.changes))
        if !turn.changes.isEmpty { job.publishWidgetSnapshot() }
        if turn.changes.count == 1, let change = turn.changes.first?.entryChange, change.kind == .created {
            // AI 已经挑了最可能的分类和账户，只问收支、要不要新建它建议的分类，其他猜的写在提示里
            // 记失败又重来的一步也会留下一条，真记在「不关联账户」的才问
            let isUnlinked = habitEntry(of: change.transactionID, in: container)?.accountID == Account.unlinkedID
            let settled = await settle(change, pending: isUnlinked ? pendings.last : nil, job: job, editor: EntryEditor(
                asksEveryCategory: false,
                update: { change, type, categoryKey in
                    session.confirmInferredCategory(
                        turnID: turn.id, changeID: change.id, type: type, categoryKey: categoryKey
                    )
                },
                move: { change, accountID in
                    guard session.confirmInferredAccount(turnID: turn.id, changeID: change.id, accountID: accountID)
                    else { return nil }
                    return session.latestTurn?.changes.first?.entryChange
                },
                createSuggestedCategory: { change in
                    guard session.createSuggestedCategory(turnID: turn.id, changeID: change.id) else { return nil }
                    return session.latestTurn?.changes.first?.entryChange
                }
            ))
            return tagged(recordedOutcome(settled, job: job), aiTag)
        }
        // 本机读懂了、只差一两项，AI 却没帮上（没网、出错、没看懂）：不浪费已经认准的，记下来，差的那项问用户
        if turn.changes.isEmpty, let reading, !needsApp(turn) {
            let outcome = try await recordLocally(lines: reading.lines, typedAmount: nil, wallet: reading.wallet, job: job)
            return tagged(outcome, "on-device, AI failed")
        }
        if turn.changes.isEmpty, job.asker != nil, let reason = unrecognizedReason(of: turn, locale: locale) {
            return try await askHowToRecord(reason, lines: nil, offersAI: false, job: job)
        }
        return tagged(outcome(
            of: turn, locale: locale, hasSingleAccount: !job.hasSeveralAccounts(), pendingCount: pendings.count,
            ledgerLine: turn.changes.compactMap(\.entryChange).first { $0.kind == .created }
                .flatMap { job.ledgerLine(for: $0.transactionID) }
        ), aiTag)
    }

    /// AI 识别先在本机看一遍的结果。
    private enum LocalFirstResult {
        /// 有结果了，不用再交给 AI：记上了，或这张截图记过。
        case settled(ScreenshotAutoBookkeepingOutcome)

        /// 本机拿不准，交给 AI；附带是哪一项，页面读懂了时本机读出的内容，和没当成付款页时读到了哪些字（只写在开发版提示里）。
        case needsAI(ScreenshotLocalDoubt, LocalReading? = nil, seen: String? = nil)
    }

    /// 本机读懂了的一页。
    private struct LocalReading {
        /// 已经认准的几项，AI 改不了。
        let known: ScreenshotKnownFields

        /// 文字识别的结果，AI 没帮上时接着在本机记。
        let lines: [ScreenshotTextLine]

        /// 看颜色认出的钱包。
        let wallet: ScreenshotWallet?
    }

    /// 这一轮没记上是因为要去 App 里登录或先建账户，这时不能改在本机记。
    private static func needsApp(_ turn: VoiceSession.Turn) -> Bool {
        switch turn.outcome {
        case .accountRequired, .failed(.signInRequired), .failed(.sessionExpired): true
        default: false
        }
    }

    /// 在本机按规则看一遍，样样有依据才记；拿不准的什么都不写，交给 AI。
    ///
    /// 只有账本里还没有这张卡、这个钱包时，记上以后问用户一次：AI 也不知道该记到哪。
    /// 不需要登录、联网和「AI 记账说明」。
    private static func recordIfCertain(
        _ imageData: Data,
        dependencies: ScreenshotAutoBookkeepingDependencies,
        duplicates: ScreenshotDuplicateGuard,
        asker: ScreenshotAsker?,
        habits: BookkeepingHabitStore,
        ledger: VoiceLedgerTarget,
        openContainer: () async throws -> AccountDataContainer,
        recognizeText: @escaping (Data) async -> [ScreenshotTextLine]?,
        locale: Locale
    ) async -> LocalFirstResult {
        // 先只看页面，不碰账本：大多数交给 AI 的在这里就走了
        guard let lines = await recognizeText(imageData) else { return .needsAI(.notPaymentPage, seen: "OCR failed") }
        guard let receipt = ScreenshotReceiptParser.parse(lines) else {
            return .needsAI(.notPaymentPage, seen: lines.prefix(8).map(\.text).joined(separator: " / "))
        }
        if let doubt = ScreenshotReceiptParser.pageDoubt(about: receipt, in: lines) { return .needsAI(doubt) }
        let wallet = await ScreenshotWalletDetector.detect(imageData, lines: lines)
        // 账本打不开时由后面 AI 那一步报错
        guard let container = try? await openContainer() else { return .needsAI(.notSaved) }
        let job = Job(
            imageData: imageData,
            dependencies: dependencies,
            duplicates: duplicates,
            container: container,
            locale: locale,
            asker: asker,
            habits: habits,
            ledger: ledger,
            recognizeText: recognizeText
        )
        if let duplicate = job.duplicateOutcome() { return .settled(duplicate) }
        let result = ScreenshotLocalBookkeeper.record(
            lines: lines,
            wallet: wallet,
            onlyIfCertain: true,
            ledger: ledger,
            habits: habits,
            container: container.modelContainer,
            locale: locale
        )
        guard case let .recorded(change, receipt, pending) = result else {
            // 交给 AI 时会重新标成「正在记」
            job.finish(isRecorded: false)
            if case let .uncertain(doubt, known) = result {
                return .needsAI(doubt, known.map { LocalReading(known: $0, lines: lines, wallet: wallet) })
            }
            return .needsAI(.notSaved)
        }
        job.finish(isRecorded: true, transactionID: change.transactionID)
        job.publishWidgetSnapshot()
        var entry = SettledEntry(change: change)
        if pending != nil {
            entry = await settle(
                change, pending: pending, job: job,
                editor: localEditor(receipt: receipt, job: job, asksOnlyPendingAccount: true)
            )
        }
        return .settled(tagged(recordedOutcome(entry, job: job), "on-device"))
    }

    /// 开发版在提示最后写明这张是本机记的还是交给了 AI、为什么、用的哪份识别规则，方便对着截图试；线上包原样返回。
    ///
    /// - Parameters:
    ///   - outcome: 这次的结果。
    ///   - tag: 谁记的、为什么。
    private static func tagged(
        _ outcome: ScreenshotAutoBookkeepingOutcome,
        _ tag: String
    ) -> ScreenshotAutoBookkeepingOutcome {
        #if ENV_DEV
        guard case let .recorded(message, transactionID, isSingleEntry) = outcome else { return outcome }
        // 用的是服务端发布的规则时写上发布时刻，看得出手机收到新规则没有
        let version = ScreenshotRulesStore.currentVersion
        let rules = version == ScreenshotRules.builtInVersion
            ? ""
            : " · rules " + Date(timeIntervalSince1970: TimeInterval(version)).formatted(date: .numeric, time: .shortened)
        return .recorded("\(message)\n[\(tag)\(rules)]", transactionID: transactionID, isSingleEntry: isSingleEntry)
        #else
        return outcome
        #endif
    }

    /// 本机识别：读文字、按规则记一笔。不需要登录、联网和「AI 记账说明」，也不扣点。
    ///
    /// 没认出付款信息、对不上账户时弹窗问用户，问不了时打开 App 手动记，截图放在表单上方；同一张截图照样只记一次。
    private static func recordOnDevice(
        _ imageData: Data,
        dependencies: ScreenshotAutoBookkeepingDependencies,
        duplicates: ScreenshotDuplicateGuard,
        asker: ScreenshotAsker?,
        habits: BookkeepingHabitStore,
        ledger: VoiceLedgerTarget,
        openContainer: () async throws -> AccountDataContainer,
        recognizeText: @escaping (Data) async -> [ScreenshotTextLine]?,
        locale: Locale
    ) async throws -> ScreenshotAutoBookkeepingOutcome {
        let container: AccountDataContainer
        do {
            container = try await openContainer()
        } catch {
            return .failed(AccountLocalization.string("shortcut.screenshot.auto.ledger_unavailable", locale: locale))
        }
        let job = Job(
            imageData: imageData,
            dependencies: dependencies,
            duplicates: duplicates,
            container: container,
            locale: locale,
            asker: asker,
            habits: habits,
            ledger: ledger,
            recognizeText: recognizeText
        )
        if let duplicate = job.duplicateOutcome() { return duplicate }
        guard let lines = await recognizeText(imageData) else {
            job.finish(isRecorded: false)
            return .failed(job.text("shortcut.screenshot.error.invalid"))
        }
        // 提现、还款不是收支，金额看不准的不能照着记：和没认出来一样，让用户选怎么记
        if ScreenshotReceiptParser.isOwnTransfer(in: lines) || ScreenshotReceiptParser.isAmountUnclear(in: lines) {
            job.finish(isRecorded: false)
            guard asker != nil else { return .needsApp(job.text("shortcut.screenshot.local.unrecognized")) }
            return try await askHowToRecord(
                job.text("shortcut.screenshot.ask.unrecognized"), lines: lines, offersAI: true, job: job
            )
        }
        let wallet = await ScreenshotWalletDetector.detect(imageData, lines: lines)
        return try await recordLocally(lines: lines, typedAmount: nil, wallet: wallet, job: job)
    }

    /// 在本机把一笔写进账本：金额从页面上读，或用户自己填；对不上账户、又没有默认账户时先让用户选。
    ///
    /// - Parameters:
    ///   - lines: 截图的文字识别结果。
    ///   - typedAmount: 用户自己填的金额；为 nil 时从页面上读。
    ///   - wallet: 看颜色认出的钱包。
    ///   - job: 这次截图记账。
    /// - Returns: 这次的结果。
    /// - Throws: 选账户、选怎么记时弹窗被关掉。
    private static func recordLocally(
        lines: [ScreenshotTextLine],
        typedAmount: Decimal?,
        wallet: ScreenshotWallet? = nil,
        job: Job
    ) async throws -> ScreenshotAutoBookkeepingOutcome {
        func attempt(accountID: UUID? = nil) -> ScreenshotLocalResult {
            ScreenshotLocalBookkeeper.record(
                lines: lines,
                typedAmount: typedAmount,
                accountID: accountID,
                wallet: wallet,
                ledger: job.ledger,
                habits: job.habits,
                container: job.container.modelContainer,
                locale: job.locale
            )
        }
        var result = attempt()
        if case let .noAccount(paymentMethod) = result, let asker = job.asker {
            let accounts = job.accountCandidates()
            if !accounts.isEmpty {
                job.finish(isRecorded: false)
                var options = accounts.map { ScreenshotAsker.Option<UUID?>(label: $0.name, value: $0.id) }
                options.append(ScreenshotAsker.Option(label: job.text("shortcut.screenshot.ask.skip"), value: nil))
                // 写了付款方式的选一次就记住；没写的下次还要问，不能说「以后都这样记」
                let question = paymentMethod.map {
                    AccountLocalization.formatted("shortcut.screenshot.ask.account.method", value: $0, locale: job.locale)
                } ?? job.text("shortcut.screenshot.ask.account")
                let picked: UUID?
                do {
                    picked = try await asker.pick(question, from: options)
                } catch ScreenshotAskerError.notShown {
                    return .needsApp(job.text("shortcut.screenshot.local.no_account"))
                }
                guard let picked else { return .skipped }
                result = attempt(accountID: picked)
            }
        }
        switch result {
        case let .recorded(change, receipt, pending):
            job.finish(isRecorded: true, transactionID: change.transactionID)
            job.publishWidgetSnapshot()
            let settled = await settle(
                change, pending: pending, job: job, editor: localEditor(receipt: receipt, job: job)
            )
            return recordedOutcome(settled, job: job)
        case .unrecognized, .uncertain:
            job.finish(isRecorded: false)
            guard job.asker != nil else { return .needsApp(job.text("shortcut.screenshot.local.unrecognized")) }
            return try await askHowToRecord(
                job.text("shortcut.screenshot.ask.unrecognized"), lines: lines, offersAI: true, job: job
            )
        case .noAccount:
            job.finish(isRecorded: false)
            return .needsApp(job.text("shortcut.screenshot.local.no_account"))
        case .exchangeRateUnavailable:
            job.finish(isRecorded: false)
            return .needsApp(job.text("shortcut.screenshot.local.no_rate"))
        case .failed:
            job.finish(isRecorded: false)
            return .failed(failedText(job.text("shortcut.screenshot.auto.ledger_unavailable"), locale: job.locale))
        }
    }

    // MARK: - 问用户

    /// 一次截图记账里各步共用的东西。
    private struct Job {
        /// 快捷指令传来的原始图片。
        let imageData: Data

        /// App 级状态。
        let dependencies: ScreenshotAutoBookkeepingDependencies

        /// 记过的截图。
        let duplicates: ScreenshotDuplicateGuard

        /// 账本容器。
        let container: AccountDataContainer

        /// 截图指纹；不是能读的图片时为 nil。
        let fingerprint: String?

        /// 文案语言。
        let locale: Locale

        /// 缺信息时怎么问用户；为 nil 时不问。
        let asker: ScreenshotAsker?

        /// 「记住的习惯」。
        let habits: BookkeepingHabitStore

        /// 记到哪本，开始处理时就定了。
        let ledger: VoiceLedgerTarget

        /// 本机识别读文字的动作。
        let recognizeText: (Data) async -> [ScreenshotTextLine]?

        init(
            imageData: Data,
            dependencies: ScreenshotAutoBookkeepingDependencies,
            duplicates: ScreenshotDuplicateGuard,
            container: AccountDataContainer,
            locale: Locale,
            asker: ScreenshotAsker?,
            habits: BookkeepingHabitStore,
            ledger: VoiceLedgerTarget,
            recognizeText: @escaping (Data) async -> [ScreenshotTextLine]?
        ) {
            self.imageData = imageData
            self.dependencies = dependencies
            self.duplicates = duplicates
            self.container = container
            fingerprint = ScreenshotFingerprint.make(imageData)
            self.locale = locale
            self.asker = asker
            self.habits = habits
            self.ledger = ledger
            self.recognizeText = recognizeText
        }

        /// 取一条文案。
        func text(_ key: String) -> String { AccountLocalization.string(key, locale: locale) }

        /// 能记进去的账户，按创建先后排列。
        func accountCandidates() -> [ScreenshotAccountCandidate] {
            ScreenshotLocalBookkeeper.accountCandidates(in: container.modelContainer, locale: locale)
        }

        /// 能记进去的账户是不是不止一个；只有一个时没得选，不问，也不说账户是猜的。
        func hasSeveralAccounts() -> Bool { accountCandidates().count > 1 }

        /// 这张截图记过或正在记时的结果；没记过时为 nil，并标成「正在记」。
        func duplicateOutcome() -> ScreenshotAutoBookkeepingOutcome? {
            guard let fingerprint else { return nil }
            return ScreenshotAutoBookkeeper.duplicateOutcome(
                fingerprint, duplicates: duplicates, container: container, locale: locale
            )
        }

        /// 去掉「正在记」；记上了就存下来，24 小时内不再重复记。
        func finish(isRecorded: Bool, transactionID: UUID? = nil) {
            guard let fingerprint else { return }
            duplicates.finish(fingerprint, isRecorded: isRecorded, transactionID: transactionID)
        }

        /// 「已记到日本旅行」：翻开着小账本时写在提示里，旅行回来忘了翻回日常也看得出来；没翻开时为 nil。
        ///
        /// 按这笔实际在哪本写：那本刚在别处删掉时，这笔在日常里。
        func ledgerLine(for transactionID: UUID) -> String? {
            guard ledger.isMentioned else { return nil }
            let context = container.modelContainer.makeManualSaveContext()
            let name = withExtendedLifetime(context) {
                (try? context.transaction(id: transactionID))?.smallLedgerID
                    .flatMap { try? context.smallLedger(id: $0) }?.name
            }
            return AccountLocalization.formatted(
                "shortcut.screenshot.auto.ledger", value: name ?? text("smallLedger.daily"), locale: locale
            )
        }

        /// 账本有改动后重写小组件摘要。
        func publishWidgetSnapshot() {
            ScreenshotAutoBookkeeper.publishWidgetSnapshot(
                container: container,
                locale: locale,
                isVoiceAvailable: dependencies.privacyAgreement?.allowsNetwork ?? false
            )
        }
    }

    /// 按用户的回答改刚记上的那笔；AI 记的走会话，对话记录跟着变，本机记的直接改账本。
    private struct EntryEditor {
        /// 分类没认准时是不是都问；为 false 时只在 AI 建议了新分类时问要不要新建。
        let asksEveryCategory: Bool

        /// 改收支、分类，为 nil 的不改；没改成时返回 nil。
        let update: (VoiceEntryChange, VoiceEntryType?, String?) -> VoiceEntryChange?

        /// 把这笔改到用户定下的账户；没改成时返回 nil。
        let move: (VoiceEntryChange, UUID) -> VoiceEntryChange?

        /// 新建 AI 建议的分类并把这笔移过去；本机识别没有建议，为 nil。
        var createSuggestedCategory: ((VoiceEntryChange) -> VoiceEntryChange?)? = nil

        /// 问哪个账户；不问时为 nil。
        var account: AccountQuestion? = nil
    }

    /// 付款方式没对准账户时怎么问、怎么改。
    private struct AccountQuestion {
        /// 截图里的付款方式，写在问题里。
        let paymentMethod: String

        /// 把这笔改到用户选的账户并记住；没改成时返回 nil。
        let move: (VoiceEntryChange, UUID) -> VoiceEntryChange?
    }

    /// 问完用户之后的一笔。
    private struct SettledEntry {
        /// 这笔现在的样子。
        var change: VoiceEntryChange

        /// 还是猜的、用户没定下来的字段，写在提示里。
        var guessed: Set<VoiceInferredField>

        /// 用户选的有没有存上。
        var isSaved = true

        /// 说不准从哪个账户付的，用户也还没说怎么办；这笔还在「不关联账户」。
        var pending: ScreenshotPendingAccount?

        /// 用户选了添加，账户已经建好；余额从 0 算起，要告诉用户。
        var hasAddedAccount = false

        init(change: VoiceEntryChange) {
            self.change = change
            guessed = Set(change.inferredFields)
        }
    }

    /// 本机识别记的这笔直接改账本；用户给付款方式选的账户记下来，下次不再问。
    ///
    /// `asksOnlyPendingAccount`：交给 AI 的开关开着时，猜的分类、账户只写在提示里，不问。
    private static func localEditor(
        receipt: ScreenshotReceipt,
        job: Job,
        asksOnlyPendingAccount: Bool = false
    ) -> EntryEditor {
        /// 按 `patch` 改这笔，`fields` 是用户这次定下来的字段；没改成时返回 nil。
        func update(
            _ change: VoiceEntryChange,
            _ patch: VoiceTransactionPatch,
            confirming fields: Set<VoiceInferredField>
        ) -> VoiceEntryChange? {
            let container = job.container.modelContainer
            let context = container.makeManualSaveContext()
            let executor = VoiceToolExecutor(
                container: container,
                locale: job.locale,
                calendar: .current,
                currencyCode: BookkeepingCurrency.currentOrFallback(in: context)
            )
            let (output, updated) = executor.update(VoiceUpdateTransactionInput(
                id: change.transactionID.uuidString, patch: patch
            ))
            guard output.isSuccess, let updated else { return nil }
            return change.confirming(fields, with: updated)
        }
        let account = receipt.paymentMethod.map { method in
            AccountQuestion(paymentMethod: method) { change, accountID in
                let patch = VoiceTransactionPatch(accountId: accountID.uuidString)
                guard let updated = update(change, patch, confirming: [.account]) else { return nil }
                job.habits.learnAskedPaymentMethod(
                    method, accountID: accountID, transactionID: change.transactionID
                )
                return updated
            }
        }
        return EntryEditor(
            asksEveryCategory: !asksOnlyPendingAccount,
            update: { change, type, categoryKey in
                var confirmed: Set<VoiceInferredField> = []
                if type != nil { confirmed.insert(.type) }
                if categoryKey != nil { confirmed.insert(.category) }
                return update(change, VoiceTransactionPatch(type: type, categoryId: categoryKey), confirming: confirmed)
            },
            move: { change, accountID in
                update(change, VoiceTransactionPatch(accountId: accountID.uuidString), confirming: [.account])
            },
            account: asksOnlyPendingAccount ? nil : account
        )
    }

    /// 用户给一笔选的分类。
    private enum CategoryAnswer {
        /// 已有的分类。
        case existing(String)

        /// 新建 AI 建议的那个分类。
        case suggested
    }

    /// 账本里还没有这张卡、这个钱包时，用户选的办法。
    private enum NewAccountAnswer {
        /// 照截图添加；附带账户模板。
        case create(String)

        /// 记到已有的账户，接着选哪个。
        case existing

        /// 不关联账户。
        case unlinked
    }

    /// 记上之后，把没认准的收支、分类、账户依次问清楚，按回答改这一笔。
    ///
    /// 先记后问：用户关掉弹窗、弹窗弹不出来，或弹窗开着时 App 被系统收走，这笔都还在，只是没答的几项按猜的记，提示里会写明。
    /// 收支换了方向，原来的分类就对不上了：先按同一商家、关键词找新方向的分类，找不到再问。
    ///
    /// - Parameters:
    ///   - change: 刚记上的这笔。
    ///   - pending: 说不准从哪个账户付的，最后问；不用问时为 nil。
    ///   - job: 这次截图记账。
    ///   - editor: 问哪几项、怎么改这笔。
    /// - Returns: 问完之后的这笔。
    private static func settle(
        _ change: VoiceEntryChange,
        pending: ScreenshotPendingAccount? = nil,
        job: Job,
        editor: EntryEditor
    ) async -> SettledEntry {
        var entry = SettledEntry(change: change)
        entry.pending = pending
        let asksType = change.inferredFields.contains(.type)
        let canAskCategory = editor.asksEveryCategory || change.suggestedCategoryName != nil
        var asksCategory = change.inferredFields.contains(.category) && canAskCategory
        let accountQuestion = pending == nil && change.inferredFields.contains(.account) && job.hasSeveralAccounts()
            ? editor.account
            : nil
        guard let asker = job.asker, asksType || asksCategory || accountQuestion != nil || pending != nil,
              var type = entryType(of: change.transactionID, in: job.container)
        else { return entry }

        /// 按回答改这笔，去掉定下来的那几项「是猜的」；没改成时记下来，不再往下问。
        func apply(_ updated: VoiceEntryChange?, settling fields: Set<VoiceInferredField>) -> Bool {
            guard let updated else {
                entry.isSaved = false
                return false
            }
            entry.change = updated
            entry.guessed.subtract(fields)
            job.publishWidgetSnapshot()
            return true
        }
        /// 问题前面带上「已记 1 笔：星巴克 ¥25.00（微信）」，用户知道已经记上、问的是哪一笔。
        func question(_ key: String) -> String {
            AccountLocalization.formatted(
                key, value: summary(of: entry.change, includesCategory: false, locale: job.locale), locale: job.locale
            )
        }

        do {
            if asksType {
                let answer = try await asker.pick(question("shortcut.screenshot.ask.direction"), from: [
                    ScreenshotAsker.Option(label: job.text("bookkeeping.entry.type.expense"), value: BookkeepingEntryType.expense),
                    ScreenshotAsker.Option(label: job.text("bookkeeping.entry.type.income"), value: BookkeepingEntryType.income)
                ])
                if answer == type {
                    guard apply(editor.update(entry.change, VoiceEntryType(answer), nil), settling: [.type]) else { return entry }
                } else {
                    let categoryKey = knownCategoryKey(for: entry.change, direction: answer, job: job)
                    let updated = editor.update(
                        entry.change, VoiceEntryType(answer), categoryKey ?? BookkeepingCategoryKey.other
                    )
                    guard apply(updated, settling: [.type, .category]) else { return entry }
                    type = answer
                    asksCategory = categoryKey == nil
                    if asksCategory { entry.guessed.insert(.category) }
                }
            }
            if asksCategory {
                var options = categoryOptions(for: type, job: job)
                var questionKey = "shortcut.screenshot.ask.category"
                if let name = entry.change.suggestedCategoryName, editor.createSuggestedCategory != nil {
                    let label = AccountLocalization.formatted(
                        "shortcut.screenshot.ask.category.new", value: name, locale: job.locale
                    )
                    options.insert(ScreenshotAsker.Option(label: label, value: .suggested), at: 0)
                    questionKey = "shortcut.screenshot.ask.category.suggested"
                }
                let updated: VoiceEntryChange?
                switch try await asker.pick(question(questionKey), from: options) {
                case let .existing(key):
                    updated = editor.update(entry.change, nil, key)
                    // 用户亲手选的（包括「其他」），同一个商家下次照着记、不再问
                    if updated != nil, let chosen = habitEntry(of: entry.change.transactionID, in: job.container) {
                        job.habits.learnCategory(of: chosen, source: .asked)
                    }
                case .suggested:
                    updated = editor.createSuggestedCategory?(entry.change)
                }
                guard apply(updated, settling: [.category]) else { return entry }
            }
            if let accountQuestion {
                let picked = try await asker.pick(
                    accountQuestionText(accountQuestion, for: entry.change, locale: job.locale),
                    from: accountOptions(for: entry.change.transactionID, job: job)
                )
                _ = apply(accountQuestion.move(entry.change, picked), settling: [.account])
            }
            if let pending {
                let chosen: UUID?
                var isAdded = false
                switch pending {
                case let .missing(newAccount):
                    let answer = try await asker.pick(
                        newAccountQuestionText(newAccount, for: entry.change, locale: job.locale),
                        from: newAccountOptions(newAccount, job: job)
                    )
                    switch answer {
                    case let .create(templateID):
                        chosen = newAccount.create(
                            templateID: templateID, in: job.container.modelContainer, locale: job.locale
                        )
                        isAdded = true
                    case .existing:
                        chosen = try await asker.pick(
                            job.text("shortcut.screenshot.ask.account"),
                            from: accountOptions(for: entry.change.transactionID, job: job)
                        )
                    case .unlinked:
                        chosen = Account.unlinkedID
                    }
                case let .unknown(method):
                    chosen = try await asker.pick(
                        unknownAccountQuestionText(method, for: entry.change, locale: job.locale),
                        from: accountOptions(for: entry.change.transactionID, job: job)
                            + [ScreenshotAsker.Option(label: job.text("account.unlinked.name"), value: Account.unlinkedID)]
                    )
                }
                guard apply(chosen.flatMap { editor.move(entry.change, $0) }, settling: [.account]), let accountID = chosen
                else { return entry }
                if let settled = habitEntry(of: entry.change.transactionID, in: job.container) {
                    ScreenshotLocalBookkeeper.learnAskedAccount(
                        accountID, method: pending.method, entry: settled, habits: job.habits
                    )
                }
                entry.pending = nil
                entry.hasAddedAccount = isAdded
            }
        } catch {
            // 用户关掉了弹窗或弹不出来：这笔已经记上，照常提示记了什么、哪几项是猜的
        }
        return entry
    }

    /// 「已记 1 笔：瑞幸 ¥18.00（餐饮）」换行，「「招商银行(9999)」记在哪个账户？选一次，以后都这样记。」
    private static func accountQuestionText(
        _ question: AccountQuestion,
        for change: VoiceEntryChange,
        locale: Locale
    ) -> String {
        unknownAccountQuestionText(question.paymentMethod, for: change, locale: locale)
    }

    /// 问记到哪个账户；知道是哪种付款方式的写明「选一次，以后都这样记」，不知道的下次还要问，不能这么说。
    private static func unknownAccountQuestionText(
        _ method: String?,
        for change: VoiceEntryChange,
        locale: Locale
    ) -> String {
        let question = method.map {
            AccountLocalization.formatted("shortcut.screenshot.ask.account.method", value: $0, locale: locale)
        } ?? AccountLocalization.string("shortcut.screenshot.ask.account", locale: locale)
        return "\(summary(of: change, includesAccount: false, locale: locale))\n\(question)"
    }

    /// 「已记 1 笔：美团 ¥26.10（餐饮）」换行，「账本里还没有「招商银行信用卡(4412)」。」换行，「选一次，以后都这样记。」
    private static func newAccountQuestionText(
        _ newAccount: ScreenshotNewAccount,
        for change: VoiceEntryChange,
        locale: Locale
    ) -> String {
        let question = AccountLocalization.formatted(
            "shortcut.screenshot.ask.new_account", value: newAccount.title(locale: locale), locale: locale
        )
        return "\(summary(of: change, includesAccount: false, locale: locale))\n\(question)"
    }

    /// 账本里还没有这个账户时的选项：照截图添加、记到已有的账户、不关联账户；一个账户都没有时没有第二项。
    private static func newAccountOptions(
        _ newAccount: ScreenshotNewAccount,
        job: Job
    ) -> [ScreenshotAsker.Option<NewAccountAnswer>] {
        // 看不出储蓄卡还是信用卡的，两种各给一项
        var options = newAccount.templateIDs.map { templateID in
            let key = if !newAccount.isCard {
                "shortcut.screenshot.ask.new_account.add_wallet"
            } else if newAccount.templateIDs.count == 1 {
                "shortcut.screenshot.ask.new_account.add"
            } else if templateID.hasPrefix(AccountType.creditCard.rawValue) {
                "shortcut.screenshot.ask.new_account.add_credit"
            } else {
                "shortcut.screenshot.ask.new_account.add_debit"
            }
            return ScreenshotAsker.Option(label: job.text(key), value: NewAccountAnswer.create(templateID))
        }
        if !job.accountCandidates().isEmpty {
            options.append(ScreenshotAsker.Option(
                label: job.text("shortcut.screenshot.ask.new_account.existing"), value: .existing
            ))
        }
        options.append(ScreenshotAsker.Option(label: job.text("account.unlinked.name"), value: .unlinked))
        return options
    }

    /// 能记进去的账户，这笔现在记在的那个排在最前面，其余按创建先后。
    private static func accountOptions(for transactionID: UUID, job: Job) -> [ScreenshotAsker.Option<UUID>] {
        let context = job.container.modelContainer.makeManualSaveContext()
        let current = withExtendedLifetime(context) {
            (try? context.transaction(id: transactionID))?.accountID
        }
        let accounts = job.accountCandidates()
        let sorted = accounts.filter { $0.id == current } + accounts.filter { $0.id != current }
        return sorted.map { ScreenshotAsker.Option(label: $0.name, value: $0.id) }
    }

    /// 收支换了方向之后，不用问就知道的分类：用户给这个商家定过的，或称呼里有自建分类名、关键词的；都没有时为 nil。
    private static func knownCategoryKey(
        for change: VoiceEntryChange,
        direction: BookkeepingEntryType,
        job: Job
    ) -> String? {
        let context = job.container.modelContainer.makeManualSaveContext()
        let catalog = VoiceToolExecutor.catalog(in: context)
        let candidates = [
            job.habits.habit(forMerchant: change.label, isIncome: direction == .income)?.categoryKey,
            ScreenshotLocalBookkeeper.customCategoryKey(in: [change.label], direction: direction, catalog: catalog),
            ScreenshotCategoryKeywords.key(for: [change.label], isIncome: direction == .income)
        ]
        return candidates.compactMap { $0 }.first { key in
            key != BookkeepingCategoryKey.other && catalog.item(direction: direction, key: key)?.isDeleted == false
        }
    }

    /// 某个收支方向的全部分类，顺序和记账页一致，「其他」在最后。
    private static func categoryOptions(
        for type: BookkeepingEntryType,
        job: Job
    ) -> [ScreenshotAsker.Option<CategoryAnswer>] {
        let context = job.container.modelContainer.makeManualSaveContext()
        return VoiceToolExecutor.catalog(in: context).items(for: type).map { item in
            ScreenshotAsker.Option(label: item.title(locale: job.locale), value: .existing(item.key))
        }
    }

    /// 这笔流水现在是支出还是收入；读不出来时为 nil。
    private static func entryType(of transactionID: UUID, in container: AccountDataContainer) -> BookkeepingEntryType? {
        let context = container.modelContainer.makeManualSaveContext()
        let type = withExtendedLifetime(context) {
            (try? context.transaction(id: transactionID))?.transactionType
        }
        switch type {
        case .expense: return .expense
        case .income: return .income
        default: return nil
        }
    }

    /// 一笔流水现在的样子，学习惯时用；读不出来时为 nil。
    private static func habitEntry(of transactionID: UUID, in container: AccountDataContainer) -> BookkeepingHabitEntry? {
        let context = container.modelContainer.makeManualSaveContext()
        return withExtendedLifetime(context) {
            (try? context.transaction(id: transactionID)).flatMap { BookkeepingHabitEntry(transaction: $0) }
        }
    }

    /// 没认出付款信息时用户选的办法。
    private enum FallbackChoice {
        /// 自己填金额，其他的照样自动记。
        case typeAmount

        /// 把这张截图交给 AI。
        case useAI

        /// 打开 App 的手动记账表单。
        case openApp

        /// 这张不记。
        case skip
    }

    /// 没认出付款信息时，让用户选怎么记。
    ///
    /// 选「自己填金额」时，截图里还能读出的商家、付款方式、时间照样用上，在本机记，不扣点。
    ///
    /// - Parameters:
    ///   - reason: 为什么没记上，显示在问题前面。
    ///   - lines: 已经读出的文字；还没读过时为 nil，用到时再读。
    ///   - offersAI: 要不要给「交给 AI」；没登录、没同意「AI 记账说明」或不允许联网时不给。
    ///   - job: 这次截图记账。
    /// - Returns: 照用户选的办法记完的结果；弹窗弹不出来时为 `needsApp`，打开 App 手动记。
    /// - Throws: 弹窗被关掉。
    private static func askHowToRecord(
        _ reason: String,
        lines: [ScreenshotTextLine]?,
        offersAI: Bool,
        job: Job
    ) async throws -> ScreenshotAutoBookkeepingOutcome {
        guard let asker = job.asker else { return .needsApp(reason) }
        var options: [ScreenshotAsker.Option<FallbackChoice>] = [
            ScreenshotAsker.Option(label: job.text("shortcut.screenshot.ask.type_amount"), value: .typeAmount)
        ]
        if offersAI, let label = useAILabel(job: job) {
            options.append(ScreenshotAsker.Option(label: label, value: .useAI))
        }
        options.append(ScreenshotAsker.Option(label: job.text("shortcut.screenshot.ask.open_app"), value: .openApp))
        options.append(ScreenshotAsker.Option(label: job.text("shortcut.screenshot.ask.skip"), value: .skip))
        let question = AccountLocalization.formatted("shortcut.screenshot.ask.how", value: reason, locale: job.locale)
        let choice: FallbackChoice
        do {
            choice = try await asker.pick(question, from: options)
        } catch ScreenshotAskerError.notShown {
            return .needsApp(reason)
        }
        switch choice {
        case .typeAmount:
            let currencyCode = BookkeepingCurrency.currentOrFallback(in: job.container.modelContainer.makeManualSaveContext())
            let amountQuestion = AccountLocalization.formatted(
                "shortcut.screenshot.ask.amount",
                value: BookkeepingCurrency.displayName(for: currencyCode, locale: job.locale),
                locale: job.locale
            )
            let amount: Decimal
            do {
                amount = try await asker.amount(amountQuestion, currencyCode: currencyCode)
            } catch ScreenshotAskerError.notShown {
                // 用户已经选了自己填，输入框弹不出来就打开 App 的表单接着填
                return .needsApp(nil)
            }
            var recognized = lines
            if recognized == nil { recognized = await job.recognizeText(job.imageData) }
            return try await recordLocally(lines: recognized ?? [], typedAmount: amount, job: job)
        case .useAI:
            // 会员和免费次数在最外层的 `record` 已经查过，那里也会统一扣一次；这里再走 `record` 会扣两次
            return try await recordAllowed(
                job.imageData,
                dependencies: job.dependencies,
                duplicates: job.duplicates,
                mode: .ai,
                asker: asker,
                habits: job.habits,
                ledger: job.ledger,
                openContainer: { job.container },
                recognizeText: job.recognizeText,
                locale: job.locale,
                // 本机刚看过、没认出来，用户才选的 AI
                triesOnDeviceFirst: false
            )
        case .openApp:
            return .needsApp(nil)
        case .skip:
            return .skipped
        }
    }

    /// 「交给 AI 认（扣 1 点）」；现在用不了 AI 时为 nil，还没取到每张扣几点时只写会扣点数。
    private static func useAILabel(job: Job) -> String? {
        guard let aiPoints = job.dependencies.aiPoints,
              job.dependencies.authStore?.isAuthenticated == true,
              job.dependencies.privacyAgreement?.allowsNetwork == true,
              aiPoints.isAIProcessingConsented
        else { return nil }
        guard let points = aiPoints.pointsPerScreenshot else {
            return job.text("shortcut.screenshot.ask.use_ai")
        }
        return AccountLocalization.formatted(
            "shortcut.screenshot.ask.use_ai.points",
            value: points.formatted(.number.locale(job.locale)),
            locale: job.locale
        )
    }

    /// AI 什么都没记、可以让用户自己填的原因：它的回复或追问；失败、要登录、要先建账户的为 nil。
    ///
    /// 追问不再发回给 AI：回答算新的一轮，会再扣一次点数。
    private static func unrecognizedReason(of turn: VoiceSession.Turn, locale: Locale) -> String? {
        switch turn.outcome {
        case let .reply(reply) where reply.isEmpty:
            AccountLocalization.string("shortcut.screenshot.ask.unrecognized", locale: locale)
        case let .reply(reply):
            reply
        case let .ask(question, _):
            AccountLocalization.formatted("shortcut.screenshot.ask.ai_unsure", value: question, locale: locale)
        case .accountRequired, .failed, .processing:
            nil
        }
    }

    /// 「已记 1 笔：星巴克 ¥25.00（餐饮 · 微信）」；问分类、问账户时不带正要问的那一项。
    private static func summary(
        of change: VoiceEntryChange,
        includesCategory: Bool = true,
        includesAccount: Bool = true,
        locale: Locale
    ) -> String {
        VoiceSessionSummary.text(
            for: [.entry(change)],
            locale: locale,
            includesCategory: includesCategory,
            includesAccount: includesAccount
        )
    }

    /// 一笔记上、问完之后的结果；用户选的没存上时在提示里说清楚，否则写明哪几项还是猜的。
    private static func recordedOutcome(_ entry: SettledEntry, job: Job) -> ScreenshotAutoBookkeepingOutcome {
        let recorded = summary(of: entry.change, locale: job.locale)
        // 没选就关掉弹窗的，账户不是猜的，是还没关联：单独写一行
        let guessed = entry.pending == nil ? entry.guessed : entry.guessed.subtracting([.account])
        var message = entry.isSaved
            ? noting(guessed, in: recorded, hasSingleAccount: !job.hasSeveralAccounts(), locale: job.locale)
            : AccountLocalization.formatted("shortcut.screenshot.ask.save_failed", value: recorded, locale: job.locale)
        if let line = job.ledgerLine(for: entry.change.transactionID) { message += "\n" + line }
        if entry.isSaved, let pending = entry.pending {
            message += "\n" + (pending.newAccount.map {
                AccountLocalization.formatted(
                    "shortcut.screenshot.auto.account_missing", value: $0.title(locale: job.locale), locale: job.locale
                )
            } ?? job.text("shortcut.screenshot.auto.account_unknown"))
        } else if entry.hasAddedAccount {
            message += "\n" + job.text("shortcut.screenshot.auto.account_added")
        }
        return .recorded(message, transactionID: entry.change.transactionID, isSingleEntry: true)
    }

    /// 在提示后面写明哪几项是猜的：「…。分类和账户是猜的，点开可以改。」；都认准了时原样返回。
    ///
    /// - Parameters:
    ///   - guessed: 猜的字段。
    ///   - message: 记了什么。
    ///   - hasSingleAccount: 能记进去的账户是不是只有一个；只有一个时没得选，不说账户是猜的。
    ///   - locale: 文案语言。
    /// - Returns: 给用户的提示。
    static func noting(
        _ guessed: Set<VoiceInferredField>,
        in message: String,
        hasSingleAccount: Bool,
        locale: Locale
    ) -> String {
        let order: [VoiceInferredField] = [.amount, .type, .category, .account]
        let names = order
            .filter { guessed.contains($0) && !(hasSingleAccount && $0 == .account) }
            .map { AccountLocalization.string("voice.inferred.\($0.rawValue)", locale: locale) }
        guard !names.isEmpty else { return message }
        let formatter = ListFormatter()
        formatter.locale = locale
        return String(
            format: AccountLocalization.string("shortcut.screenshot.auto.guessed", locale: locale),
            locale: locale,
            message,
            formatter.string(from: names) ?? names.joined(separator: ", ")
        )
    }

    // MARK: - 结果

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
    ///   - hasSingleAccount: 能记进去的账户是不是只有一个；只有一个时不说账户是猜的。
    ///   - pendingCount: 几笔没认准账户、先不关联；一次记了几笔的不弹窗问，在提示里写明。
    ///   - ledgerLine: 「已记到日本旅行」；没翻开小账本时为 nil。
    /// - Returns: 给快捷指令的结果。
    static func outcome(
        of turn: VoiceSession.Turn,
        locale: Locale,
        hasSingleAccount: Bool = false,
        pendingCount: Int = 0,
        ledgerLine: String? = nil
    ) -> ScreenshotAutoBookkeepingOutcome {
        if !turn.changes.isEmpty {
            let recorded = VoiceSessionSummary.text(
                for: turn.changes, locale: locale, includesCategory: true, includesAccount: true
            )
            let fields = turn.changes.compactMap(\.entryChange).map(\.inferredFields)
            var guessed = Set(fields.joined())
            // 没关联账户的不是猜的；除了它们还有别的才说账户是猜的
            if fields.count(where: { $0.contains(.account) }) <= pendingCount { guessed.remove(.account) }
            var message = noting(guessed, in: recorded, hasSingleAccount: hasSingleAccount, locale: locale)
            if let ledgerLine { message += "\n" + ledgerLine }
            if pendingCount > 0 {
                message += "\n" + AccountLocalization.string("shortcut.screenshot.auto.accounts_unlinked", locale: locale)
            }
            return .recorded(
                message,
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
