import ActivityKit
import Foundation
import OSLog
import SwiftData
import UIKit

/// 截图记账记好后用灵动岛提示几秒，然后自己消失；点一下打开这一笔的小票。
///
/// 暂时不用，截图记账改回通知横幅（`ScreenshotResultNotifier`）：从后台开的第一条常常只有收起的小条、不展开，
/// 上一条还在时快捷指令的「截屏」每次要多等约 3 秒。要再用时意图重新遵循 `LiveActivityIntent` 并调 `show`。
/// 打开 App 时仍调 `endAll()`，收掉旧版本留下的。
///
/// 后台记账时 App 不在前台，系统只允许在 `LiveActivityIntent` 的 `perform()` 里开始实时活动，所以截图记账的意图遵循它。
/// 用普通样式开始，再带一次提醒：有灵动岛的 iPhone 上展开，没有的从顶部落下卡片；
/// 不用短暂样式（`.transient`）：那是给 App 在前台时临时展开用的，点一下灵动岛外面、离开 App 就结束，
/// 从后台开的常常只剩提醒的一下震动、灵动岛没出来。
/// 提醒不在 `perform()` 里马上发，而是等快捷指令跑完 `alertDelay` 再发：快捷指令运行时灵动岛被它自己的
/// 「正在运行」占着，这时来的提醒系统只给一下震动、不展开，之后只剩收起的小条。
/// 提醒用一段静音，免得每记一笔都响。展开后 `visibleDuration` 结束，灵动岛和锁屏上都立即撤下，不留在锁屏上。
///
/// 用户关了这个 App 的实时活动、在 iPad 上、这笔流水读不出来或系统拒绝开始时返回 false，由调用方改发通知横幅。
enum ScreenshotResultActivity {
    /// 提示的是哪种结果。
    enum Kind {
        /// 刚记上。
        case recorded

        /// 同一张截图记过了，这次没有重复记。
        case duplicate
    }

    /// 开始后多久再发提醒让它展开：等快捷指令跑完、它在灵动岛里的「正在运行」收掉。
    static let alertDelay: Duration = .milliseconds(1500)

    /// 从展开到结束的时长：先展开几秒，再收成小条停一会儿。
    static let visibleDuration: Duration = .seconds(5)

    /// 内容过期的时间：万一 App 在结束前被系统收掉，过了这么久系统把它标成过期；下次截图或打开 App 时再结束它。
    static let staleInterval: TimeInterval = 60

    /// 提醒用的静音文件，放在 App 包里。
    static let silentSoundName = "ScreenshotResultSilence.caf"

    /// 显示一笔。
    ///
    /// 这里只开始（或换内容），马上返回让快捷指令结束；过 `alertDelay` 再发提醒展开。
    ///
    /// 上一张截图的提示还亮着（连着拍了几张）时不收掉再开新的，而是把它换成这一笔、再展开一次，并重新计时：
    /// 刚结束一条就马上开新的，系统有时不显示新的那条；换内容的那条一直在，至少收起的小条上是新金额。
    /// - Parameters:
    ///   - transactionID: 记上（或记过）的流水。
    ///   - kind: 结果种类。
    ///   - locale: App 里选的语言。
    ///   - openContainer: 打开账本容器的动作；默认取 App 共用的生产容器。
    /// - Returns: 显示出来了为 true；为 false 时调用方改发通知横幅。
    static func show(
        transactionID: UUID,
        kind: Kind,
        locale: Locale,
        openContainer: () async throws -> AccountDataContainer = { try await SharedProductionDataContainer.open() }
    ) async -> Bool {
        guard ActivityAuthorizationInfo().areActivitiesEnabled,
              let container = try? await openContainer(),
              let state = contentState(
                  transactionID: transactionID,
                  kind: kind,
                  locale: locale,
                  container: container.modelContainer
              )
        else { return false }

        let content = ActivityContent(state: state, staleDate: Date.now.addingTimeInterval(staleInterval))
        // 带提醒：有灵动岛的展开，没有的从顶部落下卡片。标题和正文是 Apple Watch 上显示的，文字已经写好，不再查文案
        let alertTitle = "\(state.title) \(state.amount)"
        let alert = AlertConfiguration(
            title: LocalizedStringResource(stringLiteral: alertTitle),
            body: LocalizedStringResource(stringLiteral: state.status),
            sound: .named(silentSoundName)
        )

        // App 在前台时系统不在灵动岛里显示它自己的实时活动（提醒的震动照样有），记下来方便对日志
        let appState = UIApplication.shared.applicationState.rawValue
        let timer = ScreenshotResultActivityTimer.shared
        // 正在被收起的那条不再拿来换内容：换完马上被收掉，就只剩一下震动
        let showing = Activity<ScreenshotResultActivityAttributes>.activities.filter {
            ($0.activityState == .active || $0.activityState == .stale) && $0.id != timer.endingActivityID
        }
        if let current = showing.first {
            // 先重新计时再换内容：换内容要等一会儿，旧的计时可能正好到点，把刚换好的收掉
            timer.schedule(activityID: current.id, content: content, alert: alert)
            // 收起的小条先换成新金额，展开等快捷指令跑完
            await current.update(content)
            for extra in showing.dropFirst() {
                await extra.end(nil, dismissalPolicy: .immediate)
            }
            logger.notice("updated showing activity, appState=\(appState, privacy: .public)")
            return true
        }

        let activity: Activity<ScreenshotResultActivityAttributes>
        do {
            activity = try Activity.request(
                attributes: ScreenshotResultActivityAttributes(),
                content: content,
                pushType: nil
            )
        } catch {
            logger.error("request failed: \(String(describing: error), privacy: .public), appState=\(appState, privacy: .public)")
            return false
        }
        timer.schedule(activityID: activity.id, content: content, alert: alert)
        logger.notice("started activity, appState=\(appState, privacy: .public)")
        return true
    }

    /// 发提醒让这一条展开（没有灵动岛的从顶部落下卡片）。
    ///
    /// - Parameters:
    ///   - activityID: 实时活动的标识。
    ///   - content: 显示的内容，和开始时一样。
    ///   - alert: 提醒。
    fileprivate static func expand(
        activityID: String,
        content: ActivityContent<ScreenshotResultActivityAttributes.ContentState>,
        alert: AlertConfiguration
    ) async {
        let appState = UIApplication.shared.applicationState.rawValue
        for activity in Activity<ScreenshotResultActivityAttributes>.activities where activity.id == activityID {
            await activity.update(content, alertConfiguration: alert)
            logger.notice("alerted activity, appState=\(appState, privacy: .public)")
        }
    }

    /// 日志：在「控制台」里看连拍时每次是新开、换内容还是开不出来。
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "yadoA",
        category: "ScreenshotResultActivity"
    )

    /// 结束一条。
    ///
    /// - Parameter activityID: 实时活动的标识。
    static func end(activityID: String) async {
        for activity in Activity<ScreenshotResultActivityAttributes>.activities where activity.id == activityID {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// 结束全部截图记账的提示；回到前台时也调一次，收掉上次被系统打断、没来得及结束的。
    static func endAll() async {
        for activity in Activity<ScreenshotResultActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// 灵动岛里显示的内容；流水不在了或不是收支时为 nil。
    ///
    /// - Parameters:
    ///   - transactionID: 流水。
    ///   - kind: 结果种类。
    ///   - locale: App 里选的语言。
    ///   - container: 账本容器。
    /// - Returns: 显示的内容。
    static func contentState(
        transactionID: UUID,
        kind: Kind,
        locale: Locale,
        container: ModelContainer
    ) -> ScreenshotResultActivityAttributes.ContentState? {
        let context = ModelContext(container)
        guard let transaction = try? context.transaction(id: transactionID),
              let row = HomeOverviewPresentation.row(
                  for: transaction,
                  locale: locale,
                  catalog: VoiceToolExecutor.catalog(in: context)
              )
        else { return nil }
        let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
        // 不计入账户的那笔没有账户可说
        let accountName = transaction.accountID == Account.unlinkedID
            ? nil
            : Account.displayNames(for: accounts, locale: locale)[transaction.accountID]
        // 分类在前、账户在后：账户名长（「招商银行信用卡（4412）」）时截掉的是账户的尾巴
        let subtitle = [row.subtitle, accountName]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        func text(_ key: String) -> String { AccountLocalization.string(key, locale: locale) }
        return ScreenshotResultActivityAttributes.ContentState(
            title: row.title,
            subtitle: subtitle,
            amount: row.formattedAmount,
            symbolName: row.symbolName,
            status: text(kind == .recorded
                ? "shortcut.screenshot.activity.recorded"
                : "shortcut.screenshot.activity.duplicate"),
            appName: text(AccountLocalization.appNameKey),
            isDuplicate: kind == .duplicate,
            transactionID: transactionID
        )
    }
}

/// 到点展开、到点结束正在显示的提示；同一时间只有一条，连着拍时重新计时。
///
/// 意图开始提示后很快就返回，App 回到后台可能马上被挂起，等不到展开和结束；所以申请一小段后台时间撑到结束。
/// 后台时间提前用完时现在就结束，并马上交还后台时间（不交还的话系统会结束 App）。
private final class ScreenshotResultActivityTimer {
    /// App 里唯一的一份。
    static let shared = ScreenshotResultActivityTimer()

    /// 到点要结束的实时活动。
    private var activityID: String?

    /// 正在收起的那条；收起要等一会儿，这期间来的新截图不拿它换内容，另开一条。
    private(set) var endingActivityID: String?

    /// 等着到点的计时；重新计时时取消旧的。
    private var timer: Task<Void, Never>?

    /// 申请到的后台时间；交还后为 `.invalid`。
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    /// 过 `ScreenshotResultActivity.alertDelay` 发提醒展开这一条，展开后再过 `visibleDuration` 结束；之前的计时作废。
    ///
    /// - Parameters:
    ///   - activityID: 要展开、结束的实时活动。
    ///   - content: 展开时的内容。
    ///   - alert: 展开用的提醒。
    func schedule(
        activityID: String,
        content: ActivityContent<ScreenshotResultActivityAttributes.ContentState>,
        alert: AlertConfiguration
    ) {
        timer?.cancel()
        self.activityID = activityID
        if backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "screenshot-result-activity") { [self] in
                expire()
            }
        }
        timer = Task {
            // 被新的计时换掉了：由新的那次展开
            try? await Task.sleep(for: ScreenshotResultActivity.alertDelay)
            guard !Task.isCancelled else { return }
            await ScreenshotResultActivity.expand(activityID: activityID, content: content, alert: alert)
            try? await Task.sleep(for: ScreenshotResultActivity.visibleDuration)
            // 被新的计时换掉了：后台时间留给新的
            guard !Task.isCancelled else { return }
            endingActivityID = activityID
            self.activityID = nil
            await ScreenshotResultActivity.end(activityID: activityID)
            endingActivityID = nil
            // 收起期间又开了新的一条、重新计时了：后台时间留给新的
            guard self.activityID == nil else { return }
            releaseBackgroundTask()
        }
    }

    /// 后台时间用完：现在就结束，马上交还。
    private func expire() {
        timer?.cancel()
        if let activityID {
            Task { await ScreenshotResultActivity.end(activityID: activityID) }
        }
        activityID = nil
        releaseBackgroundTask()
    }

    /// 交还后台时间；交还过的不再交还。
    private func releaseBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
