import AppIntents
import UniformTypeIdentifiers

/// 接收上一步的截屏结果，在后台按用户选的识别方式（AI 识别或本机识别）自动记一笔，不打开 App。
///
/// 结果用通知横幅提示（「已记 1 笔：星巴克 ¥25.00（餐饮 · 微信）」，有猜的再写明哪几项），几秒后自动收起，点一下打开 App 弹出这一笔的小票，
/// 下面的明细滚到这一笔；弹不出横幅（没开通知等）时退回快捷指令自己的提示框：记上的下面放「查看」「完成」，
/// 没记上的作为出错原因显示。
/// 灵动岛提示（`ScreenshotResultActivity`）暂时不用：从后台开的第一条常常只有小条不展开，
/// 上一条还在时快捷指令的「截屏」又要多等约 3 秒。
///
/// 认不准的弹窗问，只问缺的那一项（`ScreenshotAsker`）：AI 识别只在不问就会记错或记不了时问，本机识别拿不准就问、答过的记住；
/// 各问哪几项见 `ScreenshotAutoBookkeeper`。
///
/// 后台记不了（不允许联网），或用户选了「打开 App 手动记」时，
/// 请求打开 App，退回原来的手动记账表单，截图放在表单上方作参考；没登录时请求打开 App 的登录页。
/// 没同意「AI 记账说明」时也打开这张表单，上面直接弹出说明，同意了马上把这张截图记上。
/// 截图记账是会员功能：不是会员的先免费记成 10 张（`ScreenshotFreeTrial`），用完后不记，提示一句，点「继续」打开 App 的会员页。
struct ScreenshotBookkeepingIntent: AppIntent, ForegroundContinuableIntent {
    static let title: LocalizedStringResource = "shortcut.screenshot.action"
    static let description = IntentDescription("shortcut.screenshot.description")
    /// 默认在后台执行；要手动记时再通过 `needsToContinueInForegroundError` 打开 App。
    static let openAppWhenRun = false

    /// 要求手机先解锁才能运行：现在在后台执行，不再因为打开 App 而由系统要求解锁，
    /// 不加这条的话锁屏时也能触发，会扣 AI 点数、往账本里记账。
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    /// 使用系统文件参数直接接收图片，不经过相册或剪贴板。
    @Parameter(
        title: "shortcut.screenshot.input",
        supportedContentTypes: [.image],
        inputConnectionBehavior: .connectToPreviousIntentResult
    )
    var screenshot: IntentFile

    /// 弹窗里选的那一项，只在运行时用来弹选项列表；不写进 `parameterSummary`，快捷指令里看不到、也不用填。
    @Parameter(title: "shortcut.screenshot.ask.parameter.choice", inputConnectionBehavior: .never)
    var choice: String?

    /// 弹窗里填的金额，只在运行时用来弹数字输入框；预先填了也不用。
    ///
    /// 和 `choice` 不同，它必须写进 `parameterSummary`：iOS 18 起，没写进去的参数调用 `requestValue`
    /// 不弹窗、直接抛错（苹果开发者论坛帖 762188，反馈号 FB14035016），选了「自己填金额」就没有下文。选项列表用的 `requestDisambiguation` 不受影响。
    @Parameter(
        title: "shortcut.screenshot.ask.parameter.amount",
        controlStyle: .field,
        inputConnectionBehavior: .never
    )
    var amount: Double?

    static var parameterSummary: some ParameterSummary {
        // 金额收在动作的展开区里，标题写明留空
        Summary("shortcut.screenshot.summary \(\.$screenshot)") {
            \.$amount
        }
    }

    /// 用快捷指令自己的弹窗问用户：选项列表和数字输入框，不打开 App；弹不出来时改为打开 App 手动记。
    @MainActor
    private var asker: ScreenshotAsker {
        ScreenshotAsker(
            choose: { question, options in
                try await ScreenshotAsker.detectingNotShown {
                    try await $choice.requestDisambiguation(among: options, dialog: IntentDialog(stringLiteral: question))
                }
            },
            enterAmount: { question in
                try await ScreenshotAsker.detectingNotShown {
                    try await $amount.requestValue(IntentDialog(stringLiteral: question))
                }
            }
        )
    }

    /// 先校验图片，再按识别方式记账，认不准的弹窗问；结果用通知横幅提示，快捷指令本身安静结束。
    ///
    /// 还没记上时用户关掉弹窗，系统抛出的取消照原样交回去，快捷指令安静结束，这张截图不记。
    ///
    /// 在主线程执行，和界面共用同一份登录状态和账本容器；冷启动时手动记账的请求保留到根视图出现。
    @MainActor
    func perform() async throws -> some IntentResult {
        // 已经在用截图记账了，升级后的截图记账介绍不用再弹
        ScreenshotIntroNotice.markSeen()
        let data = screenshot.data
        // 平时进日常，「默认记到这本」开着的那几天进那一本；在这里定下来，处理、弹窗问、转到 App 里手动记都用这一份
        let ledger = SmallLedgerShelf.shared.elsewhereTarget
        // 坏图、超大图直接报错，不扣点数、不打开 App
        _ = try ScreenshotBookkeepingRequest(data: data)
        // 有人只用快捷指令、很少打开 App，识别规则也在这里顺带更新；和记账同时进行，不让用户等，下一张截图起用。
        // 选了只在手机上识别的，这里不联网，等打开 App 时再更新
        let dependencies = ScreenshotAutoBookkeepingDependencies.shared
        if ScreenshotRecognitionMode.current() == .ai, dependencies.privacyAgreement?.allowsNetwork == true {
            let isSignedIn = dependencies.authStore?.isAuthenticated ?? false
            Task { await ScreenshotServerContent.refreshRules(isSignedIn: isSignedIn) }
        }
        let locale = ScreenshotAutoBookkeeper.appLocale()
        let outcome = try await ScreenshotAutoBookkeeper.record(data, asker: asker, ledger: ledger)
        if case .recorded(_, .some, _) = outcome {
            // 记上了流水：给评分弹窗算一天，等用户打开 App 再判断弹不弹
            ReviewPromptStore.shared.recordBackgroundEntry()
            // 翻开着小账本，截图却记进了日常：回到那本的页面时提醒一次
            if ledger.id == nil { SmallLedgerShelf.shared.noteEntryInDaily(.screenshot) }
        }
        switch outcome {
        case .skipped:
            return .result()
        case let .recorded(message, transactionID, _), let .duplicate(message, transactionID):
            if await ScreenshotResultNotifier.post(message, transactionID: transactionID, locale: locale) {
                return .result()
            }
            try await offerToView(message: message, transactionID: transactionID, locale: locale)
            return .result()
        case let .replied(message), let .failed(message):
            if await ScreenshotResultNotifier.post(message, transactionID: nil, locale: locale) {
                return .result()
            }
            throw ScreenshotBookkeepingError.notRecorded(message)
        case let .needsSignIn(reason):
            // 已经有一张截图在手动记账时，登录页会被 UIKit 全屏录入页挡在下面，直接提示忙碌
            if ScreenshotBookkeepingRouter.shared.request != nil {
                throw ScreenshotBookkeepingError.alreadyEditing
            }
            // 点「继续」打开 App 的登录页；这张截图不记，登录后再截一次
            throw needsToContinueInForegroundError(IntentDialog(stringLiteral: reason)) {
                ScreenshotBookkeepingRouter.shared.requestSignIn()
            }
        case let .needsMembership(reason):
            // 已经有一张截图在手动记账时，会员页会被 UIKit 全屏录入页挡在下面，直接提示忙碌
            if ScreenshotBookkeepingRouter.shared.request != nil {
                throw ScreenshotBookkeepingError.alreadyEditing
            }
            // 点「继续」打开 App 的会员页；这张截图不记，开通后再截一次
            throw needsToContinueInForegroundError(IntentDialog(stringLiteral: reason)) {
                ScreenshotBookkeepingRouter.shared.requestMembership()
            }
        case let .needsConsent(reason):
            // 已经有一张截图在手动记账时不覆盖它，直接提示忙碌，不打开 App
            if ScreenshotBookkeepingRouter.shared.request != nil {
                throw ScreenshotBookkeepingError.alreadyEditing
            }
            // 点「继续」打开 App，直接弹出「AI 记账说明」；同意了接着记这张截图，不用再截一次
            throw needsToContinueInForegroundError(IntentDialog(stringLiteral: reason)) {
                try? ScreenshotBookkeepingRouter.shared.receive(data, ledger: ledger, asksAIConsent: true)
            }
        case let .needsApp(reason):
            // 已经有一张截图在手动记账时不覆盖它，直接提示忙碌，不打开 App
            if ScreenshotBookkeepingRouter.shared.request != nil {
                throw ScreenshotBookkeepingError.alreadyEditing
            }
            // 没有说明的是用户自己选了「打开 App 手动记」，iOS 26 起直接打开，不再问一次「继续」
            if #available(iOS 26, *), reason == nil, systemContext.currentMode.canContinueInForeground {
                try ScreenshotBookkeepingRouter.shared.receive(data, ledger: ledger)
                throw needsToContinueInForegroundError(alwaysConfirm: false)
            }
            throw needsToContinueInForegroundError(reason.map { IntentDialog(stringLiteral: $0) }) {
                // 等待打开期间又有截图进了手动记账时同样不覆盖，这张就不再打开
                try? ScreenshotBookkeepingRouter.shared.receive(data, ledger: ledger)
            }
        }
    }

    /// 弹不出通知横幅时，在快捷指令里提示记了什么，下面放「查看」「完成」；点「查看」打开 App，在记账页弹出这一笔的小票。
    ///
    /// 用确认框当提示：点「完成」或点空白处时确认被拒绝，系统抛出取消、快捷指令安静结束，这笔已经记好不受影响。
    /// iOS 26 起打开 App 时不再让系统二次确认（`alwaysConfirm: false`）；更早的系统可能再问一次「继续」。
    /// 打不开 App 的场合（例如不在手机上运行）点「查看」只是收起。
    /// - Parameters:
    ///   - message: 「已记 1 笔：星巴克 ¥25.00（微信）」这样的提示。
    ///   - transactionID: 要弹小票的流水；为 nil 时只打开记账页。
    ///   - locale: App 里选的语言。
    @MainActor
    private func offerToView(message: String, transactionID: UUID?, locale: Locale) async throws {
        try await requestConfirmation(
            actionName: .custom(
                acceptLabel: LocalizedStringResource("shortcut.screenshot.auto.view", locale: locale),
                acceptAlternatives: [],
                denyLabel: LocalizedStringResource("shortcut.screenshot.auto.done", locale: locale),
                denyAlternatives: []
            ),
            dialog: IntentDialog(stringLiteral: message)
        )
        let link = transactionID.map(WidgetLink.entry) ?? .home
        if #available(iOS 26, *) {
            guard systemContext.currentMode.canContinueInForeground else { return }
            // 跳转先存进小组件用的路由：App 已在后台活着时根导航马上切过去，冷启动时等根导航出现再取走
            WidgetLaunchRouter.shared.receive(link)
            throw needsToContinueInForegroundError(alwaysConfirm: false)
        }
        throw needsToContinueInForegroundError {
            WidgetLaunchRouter.shared.receive(link)
        }
    }
}

/// 让系统索引截图记账动作；两步工作流通过 `AuthConfig.screenshotShortcutTemplateURL(for:)` 的预设模板分发（中文、英文各一份）。
struct YadoAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ScreenshotBookkeepingIntent(),
            phrases: ["Record a screenshot with \(.applicationName)"],
            shortTitle: "shortcut.screenshot.action",
            systemImageName: "viewfinder"
        )
    }
}
