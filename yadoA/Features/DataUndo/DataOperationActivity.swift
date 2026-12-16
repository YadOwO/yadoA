import Observation
import UIKit

/// 正在进行的整体数据操作（从备份恢复、清除所有数据、撤销）的全局标记。
///
/// 这几种操作都会整体改写账本，而且现在会在中途让出主线程；同一时间只能进行一个，
/// 否则两个操作的撤销快照会互相覆盖。设置页的几个入口据此一起禁用，正在进行的那一行在图标位置转圈。
@MainActor
@Observable
final class DataOperationActivity {
    /// App 内唯一的实例。
    static let shared = DataOperationActivity()

    /// 是否有整体数据操作正在进行。
    private(set) var isRunning = false

    /// 当前操作向系统申请的后台运行时间；没有申请时为 `.invalid`。
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    /// 只允许通过 `shared` 使用。
    private init() {}

    /// 等正在进行的整体数据操作做完再返回；没有操作在进行时立即返回。
    ///
    /// 退出登录或注销时「从本机清除」要先等它：恢复、撤销会在中途让出主线程，
    /// 若先清除、它们随后再写入，上一个账号的账本会被写回本机。
    func waitUntilIdle() async {
        while isRunning {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// 标记为进行中并执行一次整体数据操作；已有操作在进行时直接返回 `false`，不执行 `work`。
    ///
    /// 执行期间向系统申请后台运行时间：用户中途切到后台时，操作能在挂起前做完并保存；
    /// 时间用完被系统挂起或结束也不会留下半套数据，因为写入只在最后一次保存里提交。
    ///
    /// - Parameter work: 实际的操作。
    /// - Returns: 是否执行了 `work`。
    /// - Throws: `work` 抛出的错误原样抛出。
    @discardableResult
    func run(_ work: () async throws -> Void) async rethrows -> Bool {
        guard !isRunning else { return false }
        isRunning = true
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            // 到时还没做完：只归还后台时间，不打断操作，保存仍是一次性提交
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
        defer {
            endBackgroundTask()
            isRunning = false
        }
        try await work()
        return true
    }

    /// 归还申请到的后台运行时间；没有申请或已归还时不做任何事。
    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// 在开始耗时的主线程工作前让出一小段时间，让转圈等状态先画到屏幕上。
    ///
    /// 只 `Task.yield()` 时 SwiftUI 有时来不及提交这一帧，所以稍等十几毫秒。
    static func letInterfaceUpdate() async {
        try? await Task.sleep(nanoseconds: 16_000_000)
    }
}
