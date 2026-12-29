import UIKit

/// 向系统申请的一段后台运行时间：从创建到 `release()`，App 切到后台也不会马上被挂起（通常约 30 秒）。
///
/// 时间用完时自动归还，不打断正在做的事；用户手动划掉 App 时没有用。
@MainActor
final class BackgroundTimeHold {
    /// 申请到的后台时间；归还后为 `.invalid`。
    private var identifier = UIBackgroundTaskIdentifier.invalid

    /// - Parameter name: 用途，只在调试时看得到。
    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // 系统在主线程回调；不归还会被系统结束掉
            MainActor.assumeIsolated { self?.release() }
        }
    }

    /// 归还后台时间；归还过的不再归还。
    func release() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
