import Foundation
import SwiftData
import SwiftUI
import WidgetKit

/// 生成小组件摘要要用到的 App 设置。
struct WidgetSnapshotSettings: Equatable, Hashable {
    /// App 的界面语言。
    var localeIdentifier: String

    /// 账本主货币。
    var currencyCode: String

    /// 能不能用语音记账。
    var isVoiceAvailable: Bool
}

/// 从本机账本算出小组件摘要；口径和首页一致：今天、本月的数字就是首页汇总框和当天分组的数字。
enum WidgetSnapshotBuilder {
    /// 「本月 + 最近」里列几笔。
    static let recentLimit = 3

    /// 「快捷记一笔」里放几个分类。
    static let categoryLimit = 4

    /// 统计常用分类时往前看多少天。
    static let categoryLookbackDays = 90

    /// 生成摘要。
    ///
    /// - Parameters:
    ///   - context: 读取账本的上下文。
    ///   - settings: App 当前的语言、币种和显示设置。
    ///   - now: 当前时间。
    ///   - calendar: 决定时区的日历。
    /// - Returns: 小组件摘要。
    static func make(
        in context: ModelContext,
        settings: WidgetSnapshotSettings,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> WidgetSnapshot {
        let locale = Locale(identifier: settings.localeIdentifier)
        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar)
        let catalog = BookkeepingCategoryCatalog(
            categories: (try? context.fetch(FetchDescriptor<BookkeepingCategory>())) ?? []
        )
        let today = TransactionDay.encode(now, calendar: gregorian)
        let month = HomeMonth.containing(now, calendar: gregorian)

        // 与首页同一套查询和投影，数字和首页对得上
        let monthTransactions = (try? context.fetch(HomeOverviewPresentation.descriptor(for: month))) ?? []
        let monthPresentation = HomeOverviewPresentation(
            transactions: monthTransactions,
            now: now,
            calendar: gregorian,
            locale: locale,
            catalog: catalog
        ).presentation(for: month)
        let todayGroup = monthPresentation.dayGroups.first { $0.transactionDay == today }
        // 预记到之后日期的流水按日带进摘要，到了那天或下个月不打开 App 也能算上
        var upcomingGroups = monthPresentation.dayGroups.filter { $0.transactionDay > today }
        if let nextMonth = month.adding(months: 1, calendar: gregorian) {
            let nextTransactions = (try? context.fetch(HomeOverviewPresentation.descriptor(for: nextMonth))) ?? []
            if !nextTransactions.isEmpty {
                upcomingGroups += HomeOverviewPresentation(
                    transactions: nextTransactions,
                    now: now,
                    calendar: gregorian,
                    locale: locale,
                    catalog: catalog
                ).presentation(for: nextMonth).dayGroups
            }
        }
        let upcoming = upcomingGroups
            .map { group in
                WidgetSnapshot.UpcomingDay(
                    day: group.transactionDay,
                    expense: group.expenseTotal,
                    income: group.incomeTotal,
                    count: group.rows.count
                )
            }
            .sorted { $0.day < $1.day }
        let recent = recentEntries(in: context, locale: locale, calendar: gregorian, catalog: catalog)
        let budgets = (try? context.fetch(FetchDescriptor<SpendingBudget>())) ?? []

        return WidgetSnapshot(
            localeIdentifier: settings.localeIdentifier,
            currencyCode: settings.currencyCode,
            hasEntries: !recent.isEmpty,
            isVoiceAvailable: settings.isVoiceAvailable,
            day: today,
            todayExpense: todayGroup?.expenseTotal ?? 0,
            todayCount: todayGroup?.rows.count ?? 0,
            monthExpense: monthPresentation.expenseTotal,
            monthIncome: monthPresentation.incomeTotal,
            monthlyBudget: budgets.first(where: \.isTotal)?.amount,
            upcoming: upcoming,
            recent: recent,
            categories: quickCategories(in: context, now: now, today: today, calendar: gregorian, locale: locale, catalog: catalog)
        )
    }

    /// 最近几笔收支，顺序和首页列表一致（记账日新的在前，同一天后记的在前）。
    private static func recentEntries(
        in context: ModelContext,
        locale: Locale,
        calendar: Calendar,
        catalog: BookkeepingCategoryCatalog
    ) -> [WidgetSnapshot.Entry] {
        var descriptor = AccountTransaction.bookkeepingEntriesDescriptor(from: 0, through: 99_991_231)
        // 多取几条：字段损坏、首页不显示的流水会被跳过
        descriptor.fetchLimit = recentLimit * 3
        let transactions = (try? context.fetch(descriptor)) ?? []
        var entries: [WidgetSnapshot.Entry] = []
        for transaction in transactions {
            guard let row = HomeOverviewPresentation.row(
                      for: transaction,
                      locale: locale,
                      calendar: calendar,
                      catalog: catalog
                  ),
                  let bookkeeping = (try? transaction.validatedPayload())?.bookkeepingAmount
            else { continue }
            entries.append(
                WidgetSnapshot.Entry(
                    id: transaction.id,
                    title: row.title,
                    symbolName: row.symbolName,
                    amount: bookkeeping.entryType == .expense ? -bookkeeping.amount : bookkeeping.amount,
                    currencyCode: transaction.currencyCode
                )
            )
            if entries.count == recentLimit { break }
        }
        return entries
    }

    /// 快捷记一笔的分类：最近 90 天手动记得最多的支出分类排前面，周期记账自动记的不算；
    /// 不够四个时按记账面板的顺序补齐。已删除的分类不会出现。
    private static func quickCategories(
        in context: ModelContext,
        now: Date,
        today: Int,
        calendar: Calendar,
        locale: Locale,
        catalog: BookkeepingCategoryCatalog
    ) -> [WidgetSnapshot.Category] {
        let startDate = calendar.date(byAdding: .day, value: -categoryLookbackDays, to: now) ?? now
        let descriptor = AccountTransaction.bookkeepingEntriesDescriptor(
            from: TransactionDay.encode(startDate, calendar: calendar),
            through: today,
            entryType: .expense,
            sortBy: []
        )
        var counts: [String: Int] = [:]
        for transaction in (try? context.fetch(descriptor)) ?? [] where transaction.recurringRuleID == nil {
            if let key = transaction.categoryRawValue {
                counts[key, default: 0] += 1
            }
        }
        // 次数相同时保持面板顺序
        let ranked = catalog.items(for: .expense).enumerated().sorted { lhs, rhs in
            let left = counts[lhs.element.key, default: 0]
            let right = counts[rhs.element.key, default: 0]
            return left == right ? lhs.offset < rhs.offset : left > right
        }
        return ranked.prefix(categoryLimit).map { item in
            WidgetSnapshot.Category(
                key: item.element.key,
                title: item.element.title(locale: locale),
                symbolName: item.element.symbolName
            )
        }
    }
}

/// 把摘要写进 App Group 并刷新小组件；连续的保存合并成一次。
@MainActor
final class WidgetSnapshotPublisher {
    /// 应用内唯一的发布者。
    static let shared = WidgetSnapshotPublisher()

    /// 等着执行的一次发布。
    private var pendingTask: Task<Void, Never>?

    /// 是否发布：没配 App Group 时不发；Debug 包跑 UI 自动化、截宣传图、录宣传视频时用的是示例账本，也不发，
    /// 免得开发机桌面上的小组件被换成示例数据。
    static var isEnabled: Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing-in-memory") || AppStoreScreenshotFixture.isEnabled || PromoRecording.isEnabled {
            return false
        }
        #endif
        return WidgetAppGroup.identifier != nil
    }

    /// 过一会儿发布；这期间又有新的变化时重新计时。
    ///
    /// - Parameters:
    ///   - container: 账本容器。
    ///   - settings: App 当前的设置。
    ///   - delay: 等多久。
    func schedule(container: ModelContainer, settings: WidgetSnapshotSettings, after delay: Duration = .milliseconds(600)) {
        guard Self.isEnabled else { return }
        pendingTask?.cancel()
        pendingTask = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            self?.publish(container: container, settings: settings)
        }
    }

    /// 马上发布；内容和上次一样时不刷新小组件。
    ///
    /// - Parameters:
    ///   - container: 账本容器。
    ///   - settings: App 当前的设置。
    func publish(container: ModelContainer, settings: WidgetSnapshotSettings) {
        guard Self.isEnabled else { return }
        pendingTask?.cancel()
        pendingTask = nil
        // 用新的上下文只读已经保存的数据，不带上主上下文里还没保存的改动
        let snapshot = WidgetSnapshotBuilder.make(in: ModelContext(container), settings: settings)
        if (try? WidgetSnapshotStore.write(snapshot)) == true {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

/// 让 App 在账本和设置变化时更新小组件摘要。
private struct WidgetSnapshotPublishing: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    /// 隐私政策同意状态；离线模式下没有语音入口。预览中没有注入时为 nil。
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?

    /// App 当前的设置。
    private var settings: WidgetSnapshotSettings {
        WidgetSnapshotSettings(
            localeIdentifier: locale.identifier,
            currencyCode: ledgerCurrencyCode,
            isVoiceAvailable: privacyAgreement?.allowsNetwork ?? true
        )
    }

    func body(content: Content) -> some View {
        let settings = self.settings
        let container = modelContext.container
        content
            // 首次出现、设置变化（语言、币种、离线模式）时马上写一次；
            // 之后账本的任何保存（手动、语音、同步、恢复备份、周期记账补记）都重写，连续保存合并成一次
            .task(id: settings) {
                WidgetSnapshotPublisher.shared.schedule(container: container, settings: settings, after: .zero)
                for await _ in NotificationCenter.default.notifications(named: ModelContext.didSave) {
                    WidgetSnapshotPublisher.shared.schedule(container: container, settings: settings)
                }
            }
            // 过了零点、改了时区，「今天」换一天
            .task(id: settings) {
                for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged) {
                    WidgetSnapshotPublisher.shared.schedule(container: container, settings: settings)
                }
            }
            .task(id: settings) {
                for await _ in NotificationCenter.default.notifications(named: .NSSystemTimeZoneDidChange) {
                    WidgetSnapshotPublisher.shared.schedule(container: container, settings: settings)
                }
            }
            // 退到后台前把还在等的一次立刻写掉，回到桌面时小组件已经是新的
            .onChange(of: scenePhase) { _, phase in
                guard phase == .background else { return }
                WidgetSnapshotPublisher.shared.publish(container: container, settings: settings)
            }
    }
}

extension View {
    /// 在账本和设置变化时更新小组件摘要；挂在能读到账本容器和账本币种的地方（`ContentView`）。
    func widgetSnapshotPublishing() -> some View {
        modifier(WidgetSnapshotPublishing())
    }
}
