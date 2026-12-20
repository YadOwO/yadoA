import AppIntents
import UniformTypeIdentifiers

/// 接收上一步的截屏结果，在后台交给 AI 自动记一笔，不打开 App；记好后快捷指令在屏幕上方提示记了什么，
/// iOS 26 起提示下面还有「查看」，点了打开 App 看这一笔。
///
/// 后台记不了（没同意「AI 记账说明」、不允许联网，或 AI 拿不准要追问）时，
/// 请求打开 App，退回原来的手动记账表单，截图放在表单上方作参考；没登录时请求打开 App 的登录页。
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

    static var parameterSummary: some ParameterSummary {
        Summary("shortcut.screenshot.summary \(\.$screenshot)")
    }

    /// 先校验图片，再交给 AI 记账；结果作为快捷指令的提示显示。
    ///
    /// 在主线程执行，和界面共用同一份登录状态和账本容器；冷启动时手动记账的请求保留到根视图出现。
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let data = screenshot.data
        // 坏图、超大图直接报错，不扣点数、不打开 App
        _ = try ScreenshotBookkeepingRequest(data: data)
        switch await ScreenshotAutoBookkeeper.record(data) {
        case let .recorded(message, transactionID):
            if #available(iOS 26, *), systemContext.currentMode.canContinueInForeground {
                try await offerToView(message: message, transactionID: transactionID)
            }
            return .result(dialog: IntentDialog(stringLiteral: message))
        case let .replied(message), let .failed(message):
            return .result(dialog: IntentDialog(stringLiteral: message))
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

    /// 记好后的提示下面放「查看」「完成」两个按钮；点「查看」打开 App，在记账页弹出这一笔的小票。
    ///
    /// 用确认框当结果提示：点「完成」或点空白处时确认被拒绝，系统抛出取消、快捷指令安静结束，这笔已经记好不受影响。
    /// 刚点过「查看」，打开 App 时不再让系统二次确认（`alwaysConfirm: false`）。iOS 18 没有这一步，只显示提示和系统的「完成」。
    /// - Parameters:
    ///   - message: 「已记 1 笔：星巴克 ¥25.00」这样的提示。
    ///   - transactionID: 要弹小票的流水；为 nil 时只打开记账页。
    @available(iOS 26, *)
    @MainActor
    private func offerToView(message: String, transactionID: UUID?) async throws {
        let locale = ScreenshotAutoBookkeeper.appLocale()
        try await requestConfirmation(
            actionName: .custom(
                acceptLabel: LocalizedStringResource("shortcut.screenshot.auto.view", locale: locale),
                acceptAlternatives: [],
                denyLabel: LocalizedStringResource("shortcut.screenshot.auto.done", locale: locale),
                denyAlternatives: []
            ),
            dialog: IntentDialog(stringLiteral: message)
        )
        // 跳转先存进小组件用的路由：App 已在后台活着时根导航马上切过去，冷启动时等根导航出现再取走
        WidgetLaunchRouter.shared.receive(transactionID.map(WidgetLink.entry) ?? .home)
        throw needsToContinueInForegroundError(alwaysConfirm: false)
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
