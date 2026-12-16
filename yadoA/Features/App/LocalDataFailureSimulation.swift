#if DEBUG
import Foundation

/// 开发页「下次启动时模拟账本打不开」的开关，只在 DEBUG 包存在。
///
/// 开关只对下一次冷启动生效：启动时读一次就清掉，所以本次启动内无论重试几次都失败（方便看连续失败的文案），
/// 下次启动自动恢复正常，不会把开发包锁在打不开账本、进不了开发页的状态。原账本文件不会被碰。
nonisolated enum LocalDataFailureSimulation {
    /// 开关在 `UserDefaults.standard` 里的键，开发页用 `@AppStorage` 读写。
    static let storageKey = "developer.simulateLocalDataFailure"

    /// 本次启动是否模拟账本打不开；进程内只求值一次，读到后立刻清掉开关。
    static let isActiveForThisLaunch: Bool = {
        let defaults = UserDefaults.standard
        let isActive = defaults.bool(forKey: LocalDataFailureSimulation.storageKey)
        defaults.removeObject(forKey: LocalDataFailureSimulation.storageKey)
        return isActive
    }()

    /// 模拟的初始化错误：迁移失败（134110），下层是磁盘空间不足（640），编号为 `NSCocoa-134110/NSCocoa-640`。
    ///
    /// 不带描述和路径，和真实失败时阻断页能拿到的信息一致。
    /// - Returns: 交给引导流程抛出的错误。
    static func makeSimulatedError() -> NSError {
        NSError(
            domain: NSCocoaErrorDomain,
            code: 134110,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSCocoaErrorDomain, code: 640)]
        )
    }
}
#endif
