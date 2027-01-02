import Foundation
import OSLog
import Observation
import SwiftData

/// 同步失败的原因，界面据此展示提示。
enum SyncFailure: Error, Equatable {
    /// 接口调用失败。
    case api(SyncAPIError)

    /// 读写本地数据失败。
    case storage
}

/// 同步调度器：保证同一时间只有一轮同步，按「先拉后推」执行，失败时按指数退避重试。
///
/// 一轮同步：
/// 1. 本机进度为 0（首次、收到 resetRequired、同步格式升级）时做一轮全量拉取：逐页写入新增和修改，
///    翻完所有页后再应用删除、清理云端已没有的本地记录并记下进度；否则逐页增量拉取并应用；
/// 2. 拉取完成后分批推送待上传的台账，每批 `SyncContractLimits.maxPushChanges` 条；
///    推送被要求先全量拉取时，做一轮全量拉取后继续推送。
///
/// 只有开启了同步、且本机绑定的账号就是当前登录账号时才执行；绑定与开关由 U6 的生命周期流程维护。
@MainActor
@Observable
final class SyncEngine {
    /// 同步状态。
    enum Status: Equatable {
        /// 空闲：未开启同步，或上一轮已成功完成。
        case idle

        /// 正在同步。
        case syncing

        /// 上一轮失败；临时故障会自动重试。
        case failed(SyncFailure)

        /// 云端数据已被其他设备删除，本机代次过期；暂停同步，等待用户处理（U6）。
        case epochMismatch(currentEpoch: Int)
    }

    /// 当前的同步格式版本；以后新增同步类型，或旧版本会跳过、读漏的内容时加 1，旧版本客户端升级后会重新全量同步，补回之前忽略的类型。
    ///
    /// 3：新增每月预算（`SyncEntityType.budget`）。
    /// 4：流水加退款金额。旧版本会跳过全额退款（金额为 0）的流水、读不到退款金额，升级后全量拉一次补回来。
    /// 5：多账本，新增小账本和流水的归属（`SyncEntityType.smallLedger`、`.smallLedgerLink`）。
    static let currentSchemaVersion = 5

    /// 本地修改后等待多久再同步，合并连续的保存。
    static let localChangeDebounce: Duration = .seconds(2)

    /// 自动重试的最长间隔。
    static let maxRetryDelay: Duration = .seconds(300)

    /// 一轮推送最多的批数，防止异常情况下无限循环（250 × 200 = 5 万条）。
    private static let maxPushBatchesPerRun = 200

    /// 当前状态。
    private(set) var status: Status = .idle

    /// 最近一次成功同步的时间。
    private(set) var lastSyncedAt: Date?

    /// 最近一轮发现的、因内容过大而不会上传的记录数。
    private(set) var oversizedRecordCount = 0

    /// 同步接口。
    private let api: any SyncServing

    /// 本地读写边界。
    private let store: SyncStore

    /// 保存同步状态的 UserDefaults。
    private let defaults: UserDefaults

    /// 读取当前登录用户 ID 的动作。
    private let currentUserID: () -> String?

    /// 正在执行的一轮同步。
    private var runTask: Task<Void, Never>?

    /// 同步进行中又有新的触发，本轮结束后再跑一轮。
    private var needsAnotherRun = false

    /// 等待中的防抖或重试。
    private var scheduledTask: Task<Void, Never>?

    /// 连续失败的次数，决定下一次重试的间隔。
    private var retryAttempt = 0

    /// 暂停同步时本机记录的代次；`SyncState.epoch` 被 U6 更新前不再请求。
    private var pausedEpoch: Int?

    /// 本地修改通知的监听。
    private var localChangeObserver: NSObjectProtocol?

    /// 生命周期操作（开启、清空、解除绑定等）进行中的层数；大于 0 时不开始新的一轮。
    private var suspendCount = 0

    /// 创建同步调度器。
    ///
    /// - Parameters:
    ///   - container: 本地财务容器。
    ///   - api: 同步接口。
    ///   - defaults: 保存同步状态的 UserDefaults。
    ///   - currentUserID: 读取当前登录用户 ID 的动作，通常是 `AuthStore.userID`。
    init(
        container: ModelContainer,
        api: any SyncServing,
        defaults: UserDefaults = .standard,
        currentUserID: @escaping () -> String?
    ) {
        self.api = api
        store = SyncStore(container: container, defaults: defaults)
        self.defaults = defaults
        self.currentUserID = currentUserID
        lastSyncedAt = SyncState.load(from: defaults).lastSyncedAt
    }

    /// 开始监听本地修改，并立即同步一次（App 启动）。
    func start() {
        if localChangeObserver == nil {
            localChangeObserver = NotificationCenter.default.addObserver(
                forName: .syncLedgerDidRecordLocalChanges,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleAfterLocalChange()
                }
            }
        }
        syncNow()
    }

    /// 停止监听并取消等待中的同步；正在进行的一轮不中断。
    func stop() {
        if let localChangeObserver {
            NotificationCenter.default.removeObserver(localChangeObserver)
        }
        localChangeObserver = nil
        scheduledTask?.cancel()
        scheduledTask = nil
    }

    /// 立即同步（启动、回到前台、用户手动触发）；正在同步时，本轮结束后再跑一轮。
    func syncNow() {
        scheduledTask?.cancel()
        scheduledTask = nil
        guard suspendCount == 0 else { return }
        guard runTask == nil else {
            needsAnotherRun = true
            return
        }
        runTask = Task { [weak self] in
            await self?.runUntilSettled()
        }
    }

    /// 立即同步并等待完成；测试和「立即同步」按钮使用。
    func synchronize() async {
        syncNow()
        await runTask?.value
    }

    /// 等待正在进行的一轮同步结束，不发起新的同步；周期记账在生成前用它先拿到其他设备的进度。
    func waitUntilIdle() async {
        await runTask?.value
    }

    /// 暂停同步并等待正在进行的一轮结束。
    ///
    /// `SyncLifecycle` 在清空数据、解除绑定、切换代次前调用，避免和同步同时改本地数据或同步状态；
    /// 必须与 `resume()` 成对调用。例外：`SyncLifecycle` 切换服务地址失败时有意不恢复。
    func suspend() async {
        suspendCount += 1
        scheduledTask?.cancel()
        scheduledTask = nil
        needsAnotherRun = false
        await runTask?.value
    }

    /// 结束暂停；所有暂停都结束后立即同步一次，按新的同步状态刷新 `status`。
    func resume() {
        suspendCount = max(suspendCount - 1, 0)
        guard suspendCount == 0 else { return }
        syncNow()
    }

    /// 本地保存后防抖同步。
    func scheduleAfterLocalChange() {
        schedule(after: Self.localChangeDebounce)
    }

    // MARK: - 一轮同步

    /// 连续执行，直到没有新的触发。
    private func runUntilSettled() async {
        repeat {
            needsAnotherRun = false
            await runOnce()
        } while needsAnotherRun && suspendCount == 0
        runTask = nil
    }

    /// 执行一轮同步并处理结果。
    private func runOnce() async {
        // 上次全量拉取写到一半被中断时先补算余额和币种；不管同步是否还开着，失败时下次再试
        do {
            try store.repairInterruptedFullPullIfNeeded()
        } catch {
            SyncRecordApplier.logger.error("补算中断的全量拉取失败：\(String(describing: error), privacy: .public)")
        }
        var state = SyncState.load(from: defaults)
        guard state.isEnabled, let boundUserID = state.boundUserID, boundUserID == currentUserID() else {
            status = .idle
            return
        }
        // 刚换了服务器地区登录、旧绑定还没解除时，不按旧服务的进度请求新服务：
        // 2026-12-03 复制到两边的老账号用户 ID 相同，上面的账号核对拦不住；登录后 SyncLifecycle 会暂停引擎解除绑定
        guard Self.isBoundToCurrentEndpoint(state) else {
            status = .idle
            return
        }
        if let pausedEpoch, pausedEpoch == state.epoch { return }
        pausedEpoch = nil

        status = .syncing
        do {
            if state.syncSchemaVersion < Self.currentSchemaVersion {
                state.since = 0
            }
            try await pull(&state)
            try await push(&state)
            state.lastSyncedAt = .now
            persistProgress(of: state)
            lastSyncedAt = state.lastSyncedAt
            retryAttempt = 0
            status = .idle
        } catch let error as SyncAPIError {
            handle(error, epoch: state.epoch)
        } catch {
            SyncRecordApplier.logger.error("同步写入本地数据失败：\(String(describing: error), privacy: .public)")
            status = .failed(.storage)
        }
    }

    /// 本机记录的同步服务地址是不是当前要连的地址（`AuthConfig.syncServiceURL`，随登录时定下的服务器地区变化）。
    ///
    /// 没记录过时按当前地址算，与 `SyncLifecycle.resetIfEndpointChanged(to:)` 的规则一致。
    ///
    /// - Parameter state: 本机同步状态。
    /// - Returns: 地址一致或没记录过时为 true。
    static func isBoundToCurrentEndpoint(_ state: SyncState) -> Bool {
        state.serverEndpoint.map { $0 == AuthConfig.syncServiceURL.absoluteString } ?? true
    }

    /// 拉取：本机进度为 0 时全量，否则逐页增量；增量时被要求重置则改做全量。
    private func pull(_ state: inout SyncState) async throws {
        guard state.since > 0 else {
            try await fullPull(&state)
            return
        }
        while true {
            let page = try await api.pull(since: state.since, deviceID: state.deviceID, epoch: state.epoch, limit: nil, fullPull: false)
            if page.resetRequired {
                try await fullPull(&state)
                return
            }
            // 还有下一页却没有前移进度：再请求只会拿到同一页，按契约不符停下，不无限循环
            guard !page.hasMore || page.nextSince > state.since else { throw SyncAPIError.invalidContract }
            if !page.changes.isEmpty {
                try store.applyIncremental(page.changes)
            }
            // 每页应用后立刻记下进度，中途失败时下次从这里继续
            state.since = page.nextSince
            persistProgress(of: state)
            guard page.hasMore else { return }
        }
    }

    /// 全量拉取：逐页写入新增和修改，翻完所有页后应用删除、清理云端已没有的本地记录，再记下最后一页的 nextSince。
    ///
    /// 单页不是完整状态：删除和清理要等整轮结束，整轮完成前不推送、不推进进度。
    /// 逐页写入并保存，不把整轮内容留在内存里，见 `SyncStore.applyFullPullPage(_:progress:now:)`。
    ///
    /// 进度只在整轮完成后才记下，不做断点续传：中途失败或 App 被杀时下次从头全量拉取，
    /// 已写入的记录按「本机已是这个版本」跳过；若从中途的进度续拉，就不知道前面几页出现过哪些记录，
    /// 无法判断本地哪些已同步的记录在云端已被删除。
    private func fullPull(_ state: inout SyncState) async throws {
        var progress = SyncFullPullProgress()
        var cursor: Int64 = 0
        while true {
            let page = try await api.pull(since: cursor, deviceID: state.deviceID, epoch: state.epoch, limit: nil, fullPull: true)
            // since = 0 时服务端不会要求重置；出现即契约不符
            guard !page.resetRequired else { throw SyncAPIError.invalidContract }
            // 还有下一页却没有前移进度：再请求只会拿到同一页，按契约不符停下，不无限循环
            guard !page.hasMore || page.nextSince > cursor else { throw SyncAPIError.invalidContract }
            try store.applyFullPullPage(page.changes, progress: &progress)
            cursor = page.nextSince
            guard page.hasMore else { break }
        }
        try store.finishFullPull(progress)
        state.since = cursor
        state.syncSchemaVersion = Self.currentSchemaVersion
        persistProgress(of: state)
    }

    /// 把本轮推进的进度写回，只改引擎负责的字段（进度、同步格式版本、同步时间）。
    ///
    /// 开关、绑定和代次由 U6 的生命周期流程维护，可能在本轮进行中被修改，所以每次重新读取再合并；
    /// 期间绑定、代次或设备标识变了时丢弃本轮进度。
    private func persistProgress(of run: SyncState) {
        var latest = SyncState.load(from: defaults)
        guard latest.boundUserID == run.boundUserID,
              latest.epoch == run.epoch,
              latest.deviceID == run.deviceID
        else { return }
        latest.since = run.since
        latest.syncSchemaVersion = run.syncSchemaVersion
        latest.lastSyncedAt = run.lastSyncedAt
        latest.save(to: defaults)
    }

    /// 分批推送待上传的台账，直到没有待上传的记录。
    private func push(_ state: inout SyncState) async throws {
        var hasResetOnce = false
        for _ in 0 ..< Self.maxPushBatchesPerRun {
            let batch = try store.pendingBatch()
            oversizedRecordCount = batch.oversizedCount
            guard !batch.items.isEmpty else { return }

            let response = try await api.push(
                SyncPushRequest(
                    deviceID: state.deviceID,
                    epoch: state.epoch,
                    since: state.since,
                    changes: batch.items.map(\.change)
                )
            )
            if response.resetRequired {
                // 本机进度落后于墓碑清理边界：全量拉取后用新的进度重推；连续两次仍被要求重置视为异常
                guard !hasResetOnce else { throw SyncAPIError.invalidContract }
                hasResetOnce = true
                try await fullPull(&state)
                continue
            }
            try store.applyPushResults(batch, response: response)
        }
    }

    // MARK: - 失败与重试

    /// 处理接口错误：代次不一致时暂停；临时故障按指数退避重试；其他错误等待下一次触发。
    private func handle(_ error: SyncAPIError, epoch: Int) {
        status = .failed(.api(error))
        if case let .epochMismatch(currentEpoch) = error {
            pausedEpoch = epoch
            status = .epochMismatch(currentEpoch: currentEpoch)
            return
        }
        guard error.isRetryable else { return }
        retryAttempt += 1
        schedule(after: Self.retryDelay(attempt: retryAttempt))
    }

    /// 第 n 次重试前等待的时间：5 秒起翻倍，最长 5 分钟。
    ///
    /// - Parameter attempt: 连续失败次数，从 1 开始。
    /// - Returns: 等待时长。
    static func retryDelay(attempt: Int) -> Duration {
        let exponent = min(max(attempt, 1), 10) - 1
        return min(.seconds(5 << exponent), maxRetryDelay)
    }

    /// 延迟一段时间后同步；新的安排覆盖旧的。
    private func schedule(after delay: Duration) {
        scheduledTask?.cancel()
        scheduledTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.syncNow()
        }
    }
}
