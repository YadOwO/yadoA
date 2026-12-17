import Foundation
import Observation
import SwiftData

/// 启动页用的「账本里像订阅」结果缓存：在账本里找到的疑似订阅，和哪些已经在清单里看过。
///
/// 识别要读最近两年多的支出，不能在启动页每次重绘时都算一遍。这里的做法：
/// - 本地数据每保存一次，`dataVersion` 加一；启动页按它、订阅名、周期记账备注、账本币种和今天决定要不要重算；
/// - 重算前先等一小会儿，页面先画出来，连续保存只在停下来之后算一次；新的重算会取消还没开始的旧重算（或正在读流水、
///   算识别的旧重算），只按最新的条件算一次；
/// - 读流水按页读，每页之间让出主线程，读成值类型后识别算法放到后台跑，
///   见 `UserSubscriptionLedgerScan.candidates(container:ledgerCurrencyCode:existingNames:dismissedKeys:today:)`；
/// - 算的时候页面照常显示上一次的结果，算好后整体替换；算完时条件已经变了就作废，等那一次的重算，那一句准备好了才出现。
///
/// 订阅页自己另算一份（打开时同步算），在那里点了「不是」也告诉这里（`resolve(_:)`）。
@Observable
final class UserSubscriptionLedgerFindingsStore {
    /// App 里共用的一份：记账页、账户页和订阅页都读它。
    static let shared = UserSubscriptionLedgerFindingsStore()

    /// 查疑似订阅的实现：默认用 `UserSubscriptionLedgerScan`，测试可替换来数扫描次数。
    typealias Scanner = @MainActor (
        _ container: ModelContainer,
        _ ledgerCurrencyCode: String,
        _ existingNames: [String],
        _ dismissedKeys: Set<String>,
        _ today: Int
    ) async -> [UserSubscriptionLedgerCandidate]?

    /// 数据刚变后等一小会儿再算：让页面先画出来，连续保存只算一次。
    @ObservationIgnored private let settleDelay: Duration

    /// 查疑似订阅的实现。
    @ObservationIgnored private let scan: Scanner

    /// 最近一次要算的条件和容器；新的重算会替换掉还没开始的旧重算。
    @ObservationIgnored private var pendingScan: PendingScan?

    /// 正在等或正在算的那一次重算；来了更新的重算就取消它。
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    /// 账本里找到的疑似订阅，按下一次扣费从近到远；还没算过时为空。
    private(set) var candidates: [UserSubscriptionLedgerCandidate] = []

    /// 在候选清单里看过的备注键。
    private(set) var seenKeys: Set<String>

    /// 本地数据保存一次加一；启动页用它触发重算。
    private(set) var dataVersion = 0

    /// `candidates` 是按哪一次的条件算出来的；条件没变就不再算。
    @ObservationIgnored private var loadedTrigger: Trigger?

    /// 本地数据保存通知的监听；第一次用到时才注册。
    @ObservationIgnored private var saveObserver: (any NSObjectProtocol)?

    /// 「不是」的记录。
    @ObservationIgnored private let dismissals: UserSubscriptionLedgerDismissals

    /// 看过的记录。
    @ObservationIgnored private let seenStore: UserSubscriptionLedgerSeenKeys

    /// 决定要不要重算的条件。
    private struct Trigger: Equatable {
        /// 读的是哪个数据容器。
        let container: ObjectIdentifier

        /// 账本币种。
        let ledgerCurrencyCode: String

        /// 已有订阅的名称和没结束的周期记账备注。
        let existingNames: [String]

        /// 今天的 `YYYYMMDD`。
        let today: Int

        /// 本地数据版本。
        let dataVersion: Int
    }

    /// 一次还没算完的重算：要算的条件，以及读哪份本地数据。
    private struct PendingScan {
        /// 条件。
        let trigger: Trigger

        /// 本地数据容器。
        let container: ModelContainer
    }

    /// 创建缓存。
    ///
    /// - Parameters:
    ///   - defaults: 读写「不是」和「看过」记录的存储，默认是标准的 UserDefaults。
    ///   - settleDelay: 数据刚变后等多久再算，测试可调短。
    ///   - scan: 查疑似订阅的实现，默认用 `UserSubscriptionLedgerScan`。
    init(
        defaults: UserDefaults = .standard,
        settleDelay: Duration = .milliseconds(800),
        scan: @escaping Scanner = { container, ledgerCurrencyCode, existingNames, dismissedKeys, today in
            await UserSubscriptionLedgerScan.candidates(
                container: container,
                ledgerCurrencyCode: ledgerCurrencyCode,
                existingNames: existingNames,
                dismissedKeys: dismissedKeys,
                today: today
            )
        }
    ) {
        dismissals = UserSubscriptionLedgerDismissals(defaults: defaults)
        seenStore = UserSubscriptionLedgerSeenKeys(defaults: defaults)
        seenKeys = seenStore.keys
        self.settleDelay = settleDelay
        self.scan = scan
    }

    /// 条件变了时重新在账本里找；条件没变时什么也不做。
    ///
    /// 由启动页的 `.task(id:)` 调用。连续保存合并成一次：新的调用取消上一次还没算完的重算，
    /// 每次都按最新的条件等 `settleDelay` 后再读和算，只算停下来以后的那一次。
    /// 等结果期间用户可能在清单里点了「不是」，写回前按最新的「不是」记录再过滤一遍，免得划掉的又出现。
    ///
    /// - Parameters:
    ///   - container: 本地数据容器。
    ///   - ledgerCurrencyCode: 账本币种。
    ///   - existingNames: 已有订阅的名称和没结束的周期记账备注。
    ///   - today: 今天的 `YYYYMMDD`。
    func refresh(
        container: ModelContainer,
        ledgerCurrencyCode: String,
        existingNames: [String],
        today: Int
    ) async {
        observeSavesIfNeeded()
        let trigger = Trigger(
            container: ObjectIdentifier(container),
            ledgerCurrencyCode: ledgerCurrencyCode,
            existingNames: existingNames,
            today: today,
            dataVersion: dataVersion
        )
        guard trigger != loadedTrigger else { return }
        pendingScan = PendingScan(trigger: trigger, container: container)
        loadTask?.cancel()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runPendingScan()
        }
        loadTask = task
        await task.value
    }

    /// 等页面画出来、连续保存停下来后，按最新的条件读流水并识别；结果回来时条件没变才写回。
    private func runPendingScan() async {
        do {
            try await Task.sleep(for: settleDelay)
        } catch {
            return
        }
        guard !Task.isCancelled,
              let pending = pendingScan,
              pending.trigger != loadedTrigger
        else { return }
        let found = await scan(
            pending.container,
            pending.trigger.ledgerCurrencyCode,
            pending.trigger.existingNames,
            dismissals.keys,
            pending.trigger.today
        )
        guard let found,
              !Task.isCancelled,
              pending.trigger == pendingScan?.trigger,
              pending.trigger.dataVersion == dataVersion
        else { return }
        // 扫描期间可能又划掉了几个，按最新记录过滤后再写回。
        let dismissedNow = dismissals.keys
        let fresh = found.filter { !dismissedNow.contains($0.key) }
        loadedTrigger = pending.trigger
        if fresh != candidates {
            candidates = fresh
        }
    }

    /// 在启动页打开了候选清单：现在的这些都算看过了，启动页不再写，等账本里找到新的再写。
    func markAllSeen() {
        markSeen(candidates.map(\.key))
    }

    /// 这几个在候选清单里看过了（订阅页打开清单时也记）。
    ///
    /// - Parameter keys: 清单里候选的备注键。
    func markSeen(_ keys: [String]) {
        guard keys.contains(where: { !seenKeys.contains($0) }) else { return }
        seenStore.markSeen(keys)
        seenKeys = seenStore.keys
    }

    /// 用户处理掉了一个候选（点了「不是」，或加成了订阅）：记下来以后不再提，从结果里去掉。
    ///
    /// - Parameter candidate: 处理掉的候选。
    func resolve(_ candidate: UserSubscriptionLedgerCandidate) {
        dismissals.dismiss(candidate.key)
        candidates.removeAll { $0.key == candidate.key }
    }

    /// 监听本地数据保存：任何 context 保存后都把结果标记为过期。
    ///
    /// 这个对象跟着 App 一直存在，监听不需要注销；放在第一次用到时注册。
    private func observeSavesIfNeeded() {
        guard saveObserver == nil else { return }
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dataVersion += 1
            }
        }
    }
}
