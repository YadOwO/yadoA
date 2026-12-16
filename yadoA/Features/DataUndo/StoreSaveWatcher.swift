import Foundation
import SwiftData

/// 观察一段时间内同一个容器有没有被任何 context 保存过。
///
/// 撤销快照的编码和写盘放到后台执行，期间主线程会空出来，别处（同步引擎、周期记账等）可能保存新数据。
/// 用它判断「快照之后数据有没有变过」：变过就在主线程上同步重拍快照，保证快照就是操作前那一刻的数据。
nonisolated final class StoreSaveWatcher: @unchecked Sendable {
    /// 保护 `observedSave` 的锁；保存通知可能来自任意线程。
    private let lock = NSLock()

    /// 观察期间是否收到过保存通知。
    private var observedSave = false

    /// 通知中心返回的观察者，停止观察时移除。
    private var observer: (any NSObjectProtocol)?

    /// 开始观察。
    ///
    /// - Parameter container: 要观察的容器；其他容器（例如并行运行的测试）的保存不算。
    init(container: ModelContainer) {
        let target = ObjectIdentifier(container)
        observer = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            // 认不出来源时按「保存过」处理，宁可多重拍一次快照
            if let context = notification.object as? ModelContext,
               ObjectIdentifier(context.container) != target {
                return
            }
            self?.markSaved()
        }
    }

    deinit {
        stop()
    }

    /// 观察开始后是否有 context 保存过这个容器。
    var sawSave: Bool {
        lock.lock()
        defer { lock.unlock() }
        return observedSave
    }

    /// 停止观察；重复调用无副作用。
    func stop() {
        lock.lock()
        let observer = observer
        self.observer = nil
        lock.unlock()
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// 记录收到了一次保存。
    private func markSaved() {
        lock.lock()
        observedSave = true
        lock.unlock()
    }
}
