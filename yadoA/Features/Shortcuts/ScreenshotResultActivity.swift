import ActivityKit
import Foundation
import SwiftData
import UIKit

/// 截图记账记好后用灵动岛提示几秒，然后自己消失；点一下打开这一笔的小票。
///
/// 后台记账时 App 不在前台，系统只允许在 `LiveActivityIntent` 的 `perform()` 里开始实时活动，所以截图记账的意图遵循它。
/// 用短暂样式（`.transient`）开始，再带一次提醒：有灵动岛的 iPhone 上展开，没有的从顶部落下卡片；
/// 提醒用一段静音，免得每记一笔都响。显示 `visibleDuration` 后马上结束，灵动岛和锁屏上都立即撤下，不留在锁屏上。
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

    /// 从出现到结束的时长：先展开几秒，再收成小条停一会儿。
    static let visibleDuration: Duration = .seconds(5)

    /// 内容过期的时间：万一 App 在结束前被系统收掉，过了这么久系统把它标成过期；下次截图或打开 App 时再结束它。
    static let staleInterval: TimeInterval = 60

    /// 提醒用的静音文件，放在 App 包里。
    static let silentSoundName = "ScreenshotResultSilence.caf"

    /// 显示一笔。
    ///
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
        // 上一张截图的提示还没收起时先收起，同一时间只留一条
        await endAll()

        let content = ActivityContent(state: state, staleDate: Date.now.addingTimeInterval(staleInterval))
        let activity: Activity<ScreenshotResultActivityAttributes>
        do {
            activity = try Activity.request(
                attributes: ScreenshotResultActivityAttributes(),
                content: content,
                style: .transient
            )
        } catch {
            return false
        }
        // 带提醒更新一次：有灵动岛的展开，没有的从顶部落下卡片。标题和正文是 Apple Watch 上显示的，文字已经写好，不再查文案
        let alertTitle = "\(state.title) \(state.amount)"
        await activity.update(content, alertConfiguration: AlertConfiguration(
            title: LocalizedStringResource(stringLiteral: alertTitle),
            body: LocalizedStringResource(stringLiteral: state.status),
            sound: .named(silentSoundName)
        ))
        ScreenshotResultActivityEnding(activityID: activity.id).start(after: visibleDuration)
        return true
    }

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
        let subtitle = [accountName, row.subtitle]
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
            action: text(kind == .recorded
                ? "shortcut.screenshot.activity.edit"
                : "shortcut.screenshot.activity.view"),
            isDuplicate: kind == .duplicate,
            transactionID: transactionID
        )
    }
}

/// 到点结束一条提示。
///
/// 意图开始提示后很快就返回，App 回到后台可能马上被挂起，等不到结束；所以申请一小段后台时间撑到结束。
/// 后台时间提前用完时现在就结束，并马上交还后台时间（不交还的话系统会结束 App）。
private final class ScreenshotResultActivityEnding {
    /// 要结束的实时活动。
    private let activityID: String

    /// 申请到的后台时间；交还后为 `.invalid`。
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    init(activityID: String) {
        self.activityID = activityID
    }

    /// 开始计时。
    ///
    /// - Parameter delay: 多久之后结束。
    func start(after delay: Duration) {
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "screenshot-result-activity") { [self] in
            expire()
        }
        Task {
            try? await Task.sleep(for: delay)
            await ScreenshotResultActivity.end(activityID: activityID)
            releaseBackgroundTask()
        }
    }

    /// 后台时间用完：现在就结束，马上交还。
    private func expire() {
        let activityID = activityID
        Task { await ScreenshotResultActivity.end(activityID: activityID) }
        releaseBackgroundTask()
    }

    /// 交还后台时间；交还过的不再交还。
    private func releaseBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
