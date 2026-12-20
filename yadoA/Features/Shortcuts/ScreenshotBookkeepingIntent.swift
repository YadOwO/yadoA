import AppIntents
import UniformTypeIdentifiers

/// 接收上一步的截屏结果，在后台按用户选的识别方式（AI 识别或本机识别）自动记一笔，不打开 App。
///
/// 只新记了一笔（或这张截图记过了）时用灵动岛提示这一笔，几秒后自己消失（`ScreenshotResultActivity`），
/// 所以遵循 `LiveActivityIntent`：系统只允许在它的 `perform()` 里从后台开始实时活动。
/// 关了实时活动、在 iPad 上，或记了几笔、还改了别的时，用通知横幅提示（「已记 1 笔：星巴克 ¥25.00（微信）」），
/// 几秒后自动收起。点灵动岛或横幅都打开 App 弹出这一笔的小票，下面的明细滚到这一笔。
/// 横幅也弹不出（没开通知等）时退回快捷指令自己的提示框：记上的下面放「查看」「完成」，没记上的作为出错原因显示。
///
/// 后台记不了（没同意「AI 记账说明」、不允许联网、AI 拿不准要追问，或本机没认出、对不上账户）时，
/// 请求打开 App，退回原来的手动记账表单，截图放在表单上方作参考；没登录时请求打开 App 的登录页。
struct ScreenshotBookkeepingIntent: AppIntent, ForegroundContinuableIntent, LiveActivityIntent {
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

    static var parameterSummary: some ParameterSummary {
        Summary("shortcut.screenshot.summary \(\.$screenshot)")
    }

    /// 先校验图片，再按识别方式记账；结果用灵动岛或通知横幅提示，快捷指令本身安静结束。
    ///
    /// 在主线程执行，和界面共用同一份登录状态和账本容器；冷启动时手动记账的请求保留到根视图出现。
    @MainActor
    func perform() async throws -> some IntentResult {
        let data = screenshot.data
        // 坏图、超大图直接报错，不扣点数、不打开 App
        _ = try ScreenshotBookkeepingRequest(data: data)
        let locale = ScreenshotAutoBookkeeper.appLocale()
        switch await ScreenshotAutoBookkeeper.record(data) {
        case let .recorded(message, transactionID, isSingleEntry):
            let activityKind: ScreenshotResultActivity.Kind? = isSingleEntry ? .recorded : nil
            if await announce(message, transactionID: transactionID, activityKind: activityKind, locale: locale) {
                return .result()
            }
            try await offerToView(message: message, transactionID: transactionID, locale: locale)
            return .result()
        case let .duplicate(message, transactionID):
            if await announce(message, transactionID: transactionID, activityKind: .duplicate, locale: locale) {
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
        case let .needsApp(reason):
            // 已经有一张截图在手动记账时不覆盖它，直接提示忙碌，不打开 App
            if ScreenshotBookkeepingRouter.shared.request != nil {
                throw ScreenshotBookkeepingError.alreadyEditing
            }
            throw needsToContinueInForegroundError(reason.map { IntentDialog(stringLiteral: $0) }) {
                // 等待打开期间又有截图进了手动记账时同样不覆盖，这张就不再打开
                try? ScreenshotBookkeepingRouter.shared.receive(data)
            }
        }
    }

    /// 提示记上（或记过）的结果：能用灵动岛时用灵动岛，不能时发通知横幅。
    ///
    /// - Parameters:
    ///   - message: 「已记 1 笔：星巴克 ¥25.00（微信）」这样的提示，发通知横幅时用。
    ///   - transactionID: 点了要弹小票的流水；为 nil 时没有一笔可显示，只发通知横幅。
    ///   - activityKind: 用灵动岛时显示成哪种结果；为 nil 时（记了几笔、还改了别的）只发通知横幅。
    ///   - locale: App 里选的语言。
    /// - Returns: 提示出去了为 true；为 false 时由快捷指令自己提示。
    @MainActor
    private func announce(
        _ message: String,
        transactionID: UUID?,
        activityKind: ScreenshotResultActivity.Kind?,
        locale: Locale
    ) async -> Bool {
        if let transactionID, let activityKind,
           await ScreenshotResultActivity.show(transactionID: transactionID, kind: activityKind, locale: locale) {
            return true
        }
        return await ScreenshotResultNotifier.post(message, transactionID: transactionID, locale: locale)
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

/// 让系统索引截图记账动作；两步工作流通过 `AuthConfig.screenshotShortcutTemplateURL` 的预设模板分发。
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
