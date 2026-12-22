import Foundation
import Observation
import OSLog
import SwiftData
import SwiftUI

/// 豆架的数据缓存：架上有哪些罐子、每罐哪些豆。豆架和点开的一罐共用，进出这两页不用重读整本账。
///
/// 流水可能有几万笔，一次读完会卡住界面。这里从这个月往前一个月一个月地读，每读完一个月让出一次主线程：
/// - 第一次打开时边读边上架，最新的几罐马上能看，早的月份随后接在下面；
/// - 本地数据保存后（或跨到下个月）重读，读完之前照常显示上一次的结果，算好后整体替换；
/// - 读到一半本地数据又保存了，这次就作废，由下一次接上。
///
/// 只留在内存里，不另外存。`@Model` 类型随工程默认隔离在 MainActor 上，读流水只能在主线程，
/// 做法和 `BalanceHistoryStore` 一样；页面通过 `refreshesBeanShelf()` 触发重读。
@Observable
final class BeanShelfStore {
    /// App 里共用的一份。
    static let shared = BeanShelfStore()

    /// 读取失败时写日志，在 Xcode 控制台按「BeanShelf」筛选可以看到。
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "yadoA", category: "BeanShelf")

    /// 数据刚保存后等一小会儿再重读，连续保存只读一次。
    private static let debounce: Duration = .milliseconds(300)

    /// 第一次读时每多出几罐就先上架。
    private static let publishingStep = 6

    /// 架上的罐子；还没读出第一批时为 `nil`。
    private(set) var shelf: BeanShelfPresentation?

    /// 是否整本账都读过了；还没读完时架上可能少了早的月份。
    private(set) var isComplete = false

    /// 本地数据保存一次加一；页面用它触发重读。
    private(set) var dataVersion = 0

    /// 一次读取的依据：哪个容器、哪一版数据、哪个月是「这个月」。
    private struct Source: Equatable {
        let container: ObjectIdentifier
        let version: Int
        let currentMonth: HomeMonth
    }

    /// `shelf` 读完时的依据；没读完过为 `nil`。
    @ObservationIgnored private var loadedSource: Source?

    /// 正在读的依据；同一份不重复开始。
    @ObservationIgnored private var loadingSource: Source?

    /// `shelf` 读自哪个容器；换了容器（例如测试）时先清空。
    @ObservationIgnored private var shelfContainer: ObjectIdentifier?

    /// 正在进行的读取；有更新的要读时取消它。
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    /// 本地数据保存通知的监听；第一次用到时才注册，跟着 App 一直存在。
    @ObservationIgnored private var saveObserver: (any NSObjectProtocol)?

    /// 最近一次本地数据保存的时间，用来判断是不是还在连续保存。
    @ObservationIgnored private var lastSaveAt: ContinuousClock.Instant?

    /// 页面出现、数据保存、回到前台时调用：结果已是最新、或正在读同一份时什么也不做。
    ///
    /// - Parameters:
    ///   - container: 本地数据容器。
    ///   - calendar: 提供时区的日历，决定哪个月是「这个月」。
    ///   - now: 现在。
    func refresh(container: ModelContainer, calendar: Calendar, now: Date = .now) {
        observeSavesIfNeeded()
        let source = Source(
            container: ObjectIdentifier(container),
            version: dataVersion,
            currentMonth: HomeMonth.containing(now, calendar: calendar)
        )
        guard loadedSource != source, loadingSource != source else { return }

        loadTask?.cancel()
        loadingSource = source
        let quietAt = shelf == nil ? nil : lastSaveAt.map { $0 + BeanShelfStore.debounce }
        loadTask = Task { [weak self] in
            if let quietAt {
                try? await Task.sleep(until: quietAt, clock: .continuous)
            }
            guard !Task.isCancelled else { return }
            await self?.load(container: container, calendar: calendar, source: source)
        }
    }

    /// 立即重读，读完才返回；测试用。
    ///
    /// - Parameters:
    ///   - container: 本地数据容器。
    ///   - calendar: 提供时区的日历。
    ///   - now: 现在。
    func reload(container: ModelContainer, calendar: Calendar, now: Date = .now) async {
        refresh(container: container, calendar: calendar, now: now)
        await loadTask?.value
    }

    /// 从这个月往前读到最早有支出的月份。
    private func load(container: ModelContainer, calendar: Calendar, source: Source) async {
        defer {
            if loadingSource == source { loadingSource = nil }
        }
        if shelfContainer != source.container {
            shelfContainer = source.container
            shelf = nil
            isComplete = false
        }
        // 临时 context：读出的流水只挂在它上面，算完一起释放，不留在界面的 context 里
        let context = ModelContext(container)
        context.autosaveEnabled = false
        defer { withExtendedLifetime(context) {} }

        var dayCache = TransactionDay.DateCache(calendar: TransactionDay.gregorianCalendar(basedOn: calendar))
        var jars: [BeanShelfJar] = []
        do {
            var next: HomeMonth? = source.currentMonth
            while let month = next {
                let scope = BillReportScope.month(month)
                let jar = BeanShelfJar(
                    month: month,
                    transactions: try context.fetch(
                        AccountTransaction.bookkeepingEntriesDescriptor(from: scope.startDay, through: scope.endDay)
                    ),
                    isCurrent: month == source.currentMonth,
                    dayCache: &dayCache
                )
                if jar.belongsOnShelf {
                    jars.append(jar)
                    if !isComplete, jars.count.isMultiple(of: Self.publishingStep), jars.count > (shelf?.jars.count ?? 0) {
                        shelf = BeanShelfPresentation(jars: jars)
                    }
                }
                // 让出主线程，界面在这时照常响应；被取消或数据又变了就放弃这一次
                await Task.yield()
                guard !Task.isCancelled, dataVersion == source.version else { return }
                next = try Self.latestExpenseMonth(before: scope.startDay, in: context)
            }
            let result = BeanShelfPresentation(jars: jars)
            if shelf != result { shelf = result }
            isComplete = true
            loadedSource = source
        } catch {
            let message = String(describing: error)
            Self.logger.error("Failed to load the bean shelf: \(message, privacy: .public)")
            // 只用于展示：读不出来时继续用上一次的结果；第一次就失败时按没有流水处理，页面不会一直空着
            if shelf == nil {
                shelf = BeanShelfPresentation(transactions: [], calendar: calendar)
            }
            isComplete = true
        }
    }

    /// 某一天之前最近一个有支出的月份，跳过中间没记账的月份；没有更早的支出时为 `nil`。
    ///
    /// - Parameters:
    ///   - startDay: 刚读完的那个月的第一天 `YYYYMMDD`。
    ///   - context: 读取用的 context。
    private static func latestExpenseMonth(before startDay: Int, in context: ModelContext) throws -> HomeMonth? {
        var day = startDay
        while let entry = try context.fetch(
            AccountTransaction.latestBookkeepingEntryDescriptor(before: day, entryType: .expense)
        ).first {
            // 损坏的业务日（例如 0 号、13 月）不能让月份停在原地，接着往前找
            if let month = HomeMonth(value: entry.transactionDay / 100),
               BillReportScope.month(month).startDay < startDay {
                return month
            }
            day = entry.transactionDay
        }
        return nil
    }

    /// 监听本地数据保存：任何 context 保存后都把结果标记为过期。
    private func observeSavesIfNeeded() {
        guard saveObserver == nil else { return }
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.lastSaveAt = ContinuousClock.now
                self.dataVersion += 1
            }
        }
    }
}

extension View {
    /// 页面出现、本地数据保存、回到前台时，请求 `BeanShelfStore` 重读架上的罐子。
    ///
    /// 要挂在一直显示的视图上，挂在罐子还没读出来时不显示的视图上就触发不了。
    func refreshesBeanShelf() -> some View {
        modifier(BeanShelfRefreshModifier())
    }
}

/// 按数据版本、日历和前后台状态触发重读。
private struct BeanShelfRefreshModifier: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase

    /// 什么变了要重新看一眼。
    private struct Trigger: Equatable {
        let version: Int
        let calendar: Calendar
        /// 隔了一夜回到前台，可能已经是下个月。
        let isInBackground: Bool
    }

    func body(content: Content) -> some View {
        let store = BeanShelfStore.shared
        let trigger = Trigger(version: store.dataVersion, calendar: calendar, isInBackground: scenePhase == .background)
        content.task(id: trigger) {
            guard !trigger.isInBackground else { return }
            store.refresh(container: modelContext.container, calendar: calendar)
        }
    }
}
