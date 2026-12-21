import Foundation

/// 整个 App 进程共用的那一份生产账本容器。
///
/// 界面启动（`LocalDataBootstrap`）和后台截图记账（快捷指令在后台拉起 App、不显示界面）都从这里取，
/// 同一个进程里只打开一次账本文件：两边写入的是同一个容器，首页列表能马上看到后台记上的流水。
/// 只缓存打开成功的容器；失败不缓存，下次调用（例如阻断页上点「重试」）重新打开。
enum SharedProductionDataContainer {
    /// 已打开的容器。
    private static var cached: AccountDataContainer?

    /// 正在打开的任务；同时有两处来取时共用这一次，不会打开两份。
    private static var opening: Task<AccountDataContainer, any Error>?

    /// 取共用的生产账本容器，还没打开时在后台线程打开。
    ///
    /// - Returns: 生产文件容器。
    /// - Throws: 打开失败时抛出 `LocalDataOpenFailure`（带只读探测结果）；Debug 下模拟打不开时抛模拟错误。
    static func open() async throws -> AccountDataContainer {
        if let cached { return cached }
        if let opening { return try await opening.value }
        let task = Task.detached(priority: .userInitiated) { () throws -> AccountDataContainer in
            #if DEBUG
            // 开发页打开了「下次启动时模拟账本打不开」：本次启动的每次尝试都失败，原文件不碰。
            if LocalDataFailureSimulation.isActiveForThisLaunch {
                throw LocalDataFailureSimulation.makeSimulatedError()
            }
            #endif
            // 失败时只读探测一次账本，把底层错误码一起带出来（SwiftData 只会报 SD-1）。
            return try AccountDataContainer.openProbingOnFailure(
                storeURL: AccountDataContainer.defaultStoreURL()
            )
        }
        opening = task
        defer { opening = nil }
        let container = try await task.value
        cached = container
        return container
    }
}
